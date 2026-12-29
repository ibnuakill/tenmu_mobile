import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../../core/error_reporter.dart';
import '../../../core/location_permission_helper.dart';
import '../../../core/poi_category.dart';

enum TravelMode {
  walking,
  motorcycle,
  car;

  String get osrmProfile => switch (this) {
    TravelMode.walking => 'walking',
    TravelMode.motorcycle => 'driving',
    TravelMode.car => 'driving',
  };

  double get speedKmh => switch (this) {
    TravelMode.walking => 5,
    TravelMode.motorcycle => 40,
    TravelMode.car => 30,
  };

  String get label => switch (this) {
    TravelMode.walking => 'Jalan Kaki',
    TravelMode.motorcycle => 'Motor',
    TravelMode.car => 'Mobil',
  };
}

/// Satu opsi rute dari OSRM (rute utama atau rute alternatif).
class RouteOption {
  const RouteOption({
    required this.points,
    required this.distanceM,
    required this.durationS,
  });

  final List<LatLng> points;
  final double distanceM;
  final double durationS;

  double get distanceKm => distanceM / 1000;
  int get durationMins => (durationS / 60).round();
}

/// Owns all non-widget state: position, route, markers, GPS stream,
/// compass, arrival, reroute. Notifies on changes that need rebuild.
class RouteMapController extends ChangeNotifier {
  RouteMapController({
    required this.context,
    this.placesList,
    this.initialDestinationLat,
    this.initialDestinationLng,
    this.initialDestinationName,
    this.initialDestinationCategory,
  });

  final BuildContext context;
  final List<Map<String, dynamic>>? placesList;
  final double? initialDestinationLat;
  final double? initialDestinationLng;
  final String? initialDestinationName;
  final String? initialDestinationCategory;

  // --- Map controller (set setelah onMapCreated) ---
  MapLibreMapController? mapController;
  final Completer<MapLibreMapController> mapReady =
      Completer<MapLibreMapController>();
  bool mapStyleLoaded = false;

  // --- GPS & route ---
  Position? currentPosition;
  List<LatLng> routePoints = [];
  /// Semua opsi rute dari OSRM (index 0 = tercepat). Kosong = fallback.
  List<RouteOption> routeOptions = [];
  int selectedRouteIndex = 0;
  double? distanceInKm;
  int? estimatedTimeInMins;
  double _currentSpeedMs = 0.0;
  double osrmTotalDistance = 0;
  double originalStraightDistance = 0;
  bool isLoading = true;
  String? errorMessage;
  bool useFallback = false;

  // --- Selection ---
  Map<String, dynamic>? selectedPlace;
  bool isShowingRoute = false;
  TravelMode travelMode = TravelMode.motorcycle;

  // --- Arrival ---
  bool hasArrived = false;
  double totalTripDistanceKm = 0;
  int totalTripMinutes = 0;

  // --- Compass ---
  StreamSubscription<CompassEvent>? _compassSubscription;
  double compassHeading = 0.0;
  double get currentSpeedKmh => _currentSpeedMs * 3.6;

  // --- Live tracking ---
  StreamSubscription<Position>? _positionStreamSubscription;

  // --- Auto-reroute ---
  DateTime _lastReroute = DateTime(2000);
  bool _isRerouting = false;
  static const double _rerouteThresholdM = 60.0;
  static const Duration _rerouteCooldown = Duration(seconds: 15);

  // --- Destination ---
  double? destinationLat;
  double? destinationLng;
  String? destinationName;
  String? destinationCategory;

  // --- Native symbol refs ---
  final List<Symbol> placeSymbols = [];
  Symbol? currentPosSymbol;
  Symbol? destinationSymbol;
  Line? routeLine;
  bool isUpdatingMarker = false;

  Color get routeColor => switch (travelMode) {
    TravelMode.walking => Colors.green,
    TravelMode.motorcycle => Colors.blue,
    TravelMode.car => Colors.orange,
  };

  // ═══════════════════════════════════════════
  // Bootstrap
  // ═══════════════════════════════════════════

  void bootstrap() {
    if (initialDestinationLat != null && initialDestinationLng != null) {
      destinationLat = initialDestinationLat;
      destinationLng = initialDestinationLng;
      destinationName = initialDestinationName;
      destinationCategory = initialDestinationCategory;
      isShowingRoute = true;
    }
  }

  // ═══════════════════════════════════════════
  // GPS / route
  // ═══════════════════════════════════════════

  Future<void> initLocationAndRoute() async {
    try {
      if (!await _ensureGpsPermission()) return;

      currentPosition = await _resolveCurrentPosition();
      if (currentPosition == null) {
        isLoading = false;
        errorMessage =
            'GPS belum bisa menentukan lokasi.\nPastikan lokasi aktif dan coba lagi.';
        notifyListeners();
        return;
      }

      if (destinationLat != null && destinationLng != null) {
        await _fetchRouteOrFallback(currentPosition!);
      } else {
        isLoading = false;
        notifyListeners();
      }

      try {
        await mapReady.future.timeout(const Duration(seconds: 3));
      } catch (e, s) {
        ErrorReporter.reportCaught(e, s, 'route_map_controller:155');
      }

      _startLiveTracking();
    } catch (e) {
      isLoading = false;
      errorMessage =
          'Gagal mengambil lokasi GPS.\nPastikan izin lokasi sudah diaktifkan.';
      notifyListeners();
    }
  }

  Future<bool> _ensureGpsPermission() async {
    final accessStatus = await LocationPermissionHelper.ensureAccess(
      context,
      featureLabel: 'melihat rute lokasi',
    );
    if (accessStatus != LocationAccessStatus.granted) {
      errorMessage = switch (accessStatus) {
        LocationAccessStatus.serviceDisabled =>
          'GPS belum aktif.\nAktifkan lokasi lalu coba lagi.',
        LocationAccessStatus.permissionDenied =>
          'Izin lokasi belum diberikan.\nIzinkan akses lokasi lalu coba lagi.',
        LocationAccessStatus.permissionDeniedForever =>
          'Izin lokasi ditolak permanen.\nBuka pengaturan aplikasi lalu aktifkan izin lokasi.',
        LocationAccessStatus.granted => null,
      };
      isLoading = false;
      notifyListeners();
      return false;
    }
    return true;
  }

  Future<Position?> _resolveCurrentPosition() async {
    // Pertama coba last known position — instan, nggak nunggu GPS warm-up.
    try {
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) return last;
    } catch (e, s) {
      ErrorReporter.reportCaught(e, s, 'route_map_controller:193');
    }

    // Kalau masih belum ada, ambil fix baru dengan timeout biar nggak nge-hang.
    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 10,
        ),
      ).timeout(const Duration(seconds: 8));
    } catch (_) {
      return null;
    }
  }

  Future<void> _fetchRouteOrFallback(Position position) async {
    final options = await fetchRoutes(position);
    if (options != null && options.isNotEmpty) {
      originalStraightDistance = Geolocator.distanceBetween(
        position.latitude,
        position.longitude,
        destinationLat!,
        destinationLng!,
      );
      _applyRouteOptions(options);
      isLoading = false;
      hasArrived = false;
    } else {
      applyFallbackRoute(position);
    }
    notifyListeners();
  }

  /// Terapkan daftar opsi rute. Opsi tercepat (index 0) jadi pilihan aktif.
  void _applyRouteOptions(List<RouteOption> options) {
    routeOptions = options;
    selectedRouteIndex = 0;
    _applyRouteOption(options.first);
  }

  void _applyRouteOption(RouteOption option) {
    routePoints = option.points;
    osrmTotalDistance = option.distanceM;
    distanceInKm = option.distanceKm;
    estimatedTimeInMins = option.durationMins;
    useFallback = false;
  }

  /// Ganti rute aktif (chip rute di bottom sheet / tap garis rute di peta).
  /// Jarak, waktu, dan polyline ikut berubah.
  void selectRoute(int index) {
    if (index < 0 || index >= routeOptions.length) return;
    if (index == selectedRouteIndex) return;
    selectedRouteIndex = index;
    _applyRouteOption(routeOptions[index]);
    hasArrived = false;
    notifyListeners();
  }

  /// Ambil rute dari OSRM. `alternatives=3` bikin OSRM ikut kirim rute
  /// alternatif kalau ada. Hasil diurut tercepat dulu (index 0).
  /// Kalau OSRM cuma punya 1 rute, ya cuma 1 — tidak dikarang rute via.
  Future<List<RouteOption>?> fetchRoutes(
    Position position, {
    int retry = 1,
  }) async {
    if (destinationLat == null || destinationLng == null) return null;
    final origin = LatLng(position.latitude, position.longitude);
    final dest = LatLng(destinationLat!, destinationLng!);

    final options = await _requestRoutes([origin, dest], retry: retry);
    if (options.isEmpty) return null;
    return options;
  }

  /// Satu request OSRM untuk daftar waypoint. Kosong = semua server gagal.
  Future<List<RouteOption>> _requestRoutes(
    List<LatLng> waypoints, {
    int retry = 1,
  }) async {
    const servers = <String>['https://router.project-osrm.org/route/v1', ''];
    final coords = waypoints
        .map((p) => '${p.longitude},${p.latitude}')
        .join(';');

    for (int i = 0; i < servers.length; i++) {
      final baseUrl = i == 1 ? 'https://routing.openstreetmap.de' : servers[i];
      final profile = _profileUrl(baseUrl, travelMode);
      for (int attempt = 0; attempt <= retry; attempt++) {
        try {
          final url = Uri.parse(
            '$profile/$coords'
            '?geometries=geojson&overview=full&alternatives=3',
          );
          final response = await http
              .get(url)
              .timeout(const Duration(seconds: 6));
          if (response.statusCode != 200) continue;
          final data = json.decode(response.body);
          if ((data['code'] as String?) != 'Ok') continue;
          final rawRoutes = (data['routes'] as List?) ?? const [];
          final parsed = <RouteOption>[];
          for (final raw in rawRoutes) {
            final route = raw as Map<String, dynamic>;
            final geometry = route['geometry']['coordinates'] as List;
            if (geometry.length < 2) continue;
            parsed.add(
              RouteOption(
                points: geometry
                    .map(
                      (c) => LatLng(
                        (c[1] as num).toDouble(),
                        (c[0] as num).toDouble(),
                      ),
                    )
                    .toList(),
                distanceM: (route['distance'] as num).toDouble(),
                durationS: (route['duration'] as num).toDouble(),
              ),
            );
          }
          if (parsed.isEmpty) continue;
          parsed.sort((a, b) => a.durationS.compareTo(b.durationS));
          // Buang alternatif yang cuma muter balik / memutar jauh.
          final best = parsed.first;
          parsed.removeWhere(
            (o) =>
                o.distanceM > best.distanceM * 1.8 ||
                o.durationS > best.durationS * 2.0,
          );
          // OSRM kadang kirim geometri kembar — buang biar chip tidak dobel.
          final unique = <RouteOption>[];
          for (final o in parsed) {
            if (unique.any((u) => _sameGeometry(u.points, o.points))) continue;
            unique.add(o);
          }
          return unique;
        } catch (e, s) {
          ErrorReporter.reportCaught(e, s, 'route_map_controller:_requestRoutes');
        }
      }
    }
    return const [];
  }

  /// Geometri dianggap sama kalau jumlah titik sama dan ujung-ujungnya dekat.
  bool _sameGeometry(List<LatLng> a, List<LatLng> b) {
    if (a.length != b.length) return false;
    const eps = 1e-5;
    return (a.first.latitude - b.first.latitude).abs() < eps &&
        (a.first.longitude - b.first.longitude).abs() < eps &&
        (a.last.latitude - b.last.latitude).abs() < eps &&
        (a.last.longitude - b.last.longitude).abs() < eps;
  }

  void applyFallbackRoute(Position position) {
    if (destinationLat == null || destinationLng == null) return;
    final m = Geolocator.distanceBetween(
      position.latitude,
      position.longitude,
      destinationLat!,
      destinationLng!,
    );
    currentPosition = position;
    routeOptions = [];
    selectedRouteIndex = 0;
    routePoints = [
      LatLng(position.latitude, position.longitude),
      LatLng(destinationLat!, destinationLng!),
    ];
    osrmTotalDistance = m;
    originalStraightDistance = m;
    distanceInKm = m / 1000;
    estimatedTimeInMins = ((m / 1000) / travelMode.speedKmh * 60).round();
    useFallback = true;
    isLoading = false;
    notifyListeners();
  }

  // ═══════════════════════════════════════════
  // Live tracking
  // ═══════════════════════════════════════════

  void _startLiveTracking() {
    _positionStreamSubscription?.cancel();
    const settings = LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 5,
    );
    _positionStreamSubscription =
        Geolocator.getPositionStream(locationSettings: settings).listen((p) {
          currentPosition = p;
          _currentSpeedMs = p.speed;
          _syncCurrentMarker();

          if (destinationLat == null ||
              destinationLng == null ||
              _isRerouting) {
            return;
          }

          final remaining = Geolocator.distanceBetween(
            p.latitude,
            p.longitude,
            destinationLat!,
            destinationLng!,
          );

          if (!hasArrived && remaining < 50) {
            _onArrival();
            return;
          }

          final ratio = osrmTotalDistance > 0 && originalStraightDistance > 0
              ? osrmTotalDistance / originalStraightDistance
              : 1.0;
          final road = remaining * ratio;
          distanceInKm = road / 1000;
          estimatedTimeInMins = ((road / travelMode.speedKmh) / 1000 * 60)
              .round();

          if (!useFallback && routePoints.length > 1) {
            final here = LatLng(p.latitude, p.longitude);
            // Off-route hanya kalau posisi jauh dari SEMUA opsi rute —
            // kalau user pilih rute alternatif, rute itu juga dihitung.
            var deviation = distanceToRoute(here, routePoints);
            if (routeOptions.length > 1) {
              for (var i = 0; i < routeOptions.length; i++) {
                if (i == selectedRouteIndex) continue;
                final pts = routeOptions[i].points;
                if (pts.length < 2) continue;
                final d = distanceToRoute(here, pts);
                if (d < deviation) deviation = d;
              }
            }
            final now = DateTime.now();
            if (deviation > _rerouteThresholdM &&
                now.difference(_lastReroute) > _rerouteCooldown) {
              _lastReroute = now;
              _doReroute(p);
            }
          }
          notifyListeners();
        });
  }

  void _onArrival() {
    hasArrived = true;
    totalTripDistanceKm = distanceInKm ?? 0;
    totalTripMinutes = estimatedTimeInMins ?? 0;
    distanceInKm = 0;
    estimatedTimeInMins = 0;
    notifyListeners();
  }

  // ═══════════════════════════════════════════
  // Auto-reroute helpers
  // ═══════════════════════════════════════════

  double distanceToRoute(LatLng point, List<LatLng> route) {
    double minDist = double.infinity;
    for (int i = 0; i < route.length - 1; i++) {
      final d = pointToLineDistance(
        point.latitude,
        point.longitude,
        route[i].latitude,
        route[i].longitude,
        route[i + 1].latitude,
        route[i + 1].longitude,
      );
      if (d < minDist) minDist = d;
    }
    return minDist;
  }

  double pointToLineDistance(
    double px,
    double py,
    double l1x,
    double l1y,
    double l2x,
    double l2y,
  ) {
    final dx = l2x - l1x;
    final dy = l2y - l1y;
    final lenSq = dx * dx + dy * dy;
    if (lenSq == 0) return Geolocator.distanceBetween(px, py, l1x, l1y);
    var t = ((px - l1x) * dx + (py - l1y) * dy) / lenSq;
    t = t.clamp(0.0, 1.0);
    return Geolocator.distanceBetween(px, py, l1x + t * dx, l1y + t * dy);
  }

  Future<void> _doReroute(Position p) async {
    _isRerouting = true;
    if (!useFallback) {
      final options = await fetchRoutes(p);
      if (options != null && options.isNotEmpty) {
        originalStraightDistance = Geolocator.distanceBetween(
          p.latitude,
          p.longitude,
          destinationLat!,
          destinationLng!,
        );
        _applyRouteOptions(options);
        hasArrived = false;
        _isRerouting = false;
        notifyListeners();
        return;
      }
    }
    applyFallbackRoute(p);
    _isRerouting = false;
  }

  // ═══════════════════════════════════════════
  // Travel mode change
  // ═══════════════════════════════════════════

  Future<void> setTravelMode(TravelMode mode) async {
    if (travelMode == mode) return;
    travelMode = mode;
    isLoading = true;
    notifyListeners();
    if (currentPosition == null || destinationLat == null) {
      isLoading = false;
      notifyListeners();
      return;
    }
    final options = await fetchRoutes(currentPosition!);
    if (options != null && options.isNotEmpty) {
      originalStraightDistance = Geolocator.distanceBetween(
        currentPosition!.latitude,
        currentPosition!.longitude,
        destinationLat!,
        destinationLng!,
      );
      _applyRouteOptions(options);
      isLoading = false;
      hasArrived = false;
      notifyListeners();
    } else if (currentPosition != null) {
      applyFallbackRoute(currentPosition!);
    }
  }

  // ═══════════════════════════════════════════
  // Selection / start route
  // ═══════════════════════════════════════════

  void selectPlace(Map<String, dynamic> place) {
    selectedPlace = place;
    destinationLat = place['latitude'] as double?;
    destinationLng = place['longitude'] as double?;
    destinationName = place['nama_tempat'];
    destinationCategory = _resolveCategory(place);
    isShowingRoute = false;
    notifyListeners();
  }

  void clearSelection() {
    selectedPlace = null;
    destinationLat = null;
    destinationLng = null;
    destinationName = null;
    destinationCategory = null;
    notifyListeners();
  }

  void startRoute() {
    isShowingRoute = true;
    isLoading = true;
    notifyListeners();
    initLocationAndRoute();
  }

  void closeRoute() {
    isShowingRoute = false;
    routePoints = [];
    routeOptions = [];
    selectedRouteIndex = 0;
    hasArrived = false;
    notifyListeners();
  }

  void finishTrip() {
    final dist = totalTripDistanceKm;
    final mins = totalTripMinutes;
    final name = destinationName ?? 'Tujuan';
    isShowingRoute = false;
    routePoints = [];
    hasArrived = false;
    notifyListeners();

    if (dist > 0 || mins > 0) {
      showDialog(
        context: context,
        builder: (ctx) =>
            _TripSummaryDialog(name: name, distKm: dist, mins: mins),
      );
    }
  }

  void retryInit() {
    isLoading = true;
    errorMessage = null;
    notifyListeners();
    initLocationAndRoute();
  }

  // ═══════════════════════════════════════════
  // Compass
  // ═══════════════════════════════════════════

  void startCompass() {
    _compassSubscription = FlutterCompass.events?.listen((event) {
      final heading = event.heading;
      if (heading == null) return;
      double diff = (heading - compassHeading) % 360;
      if (diff > 180) {
        diff -= 360;
      } else if (diff < -180) {
        diff += 360;
      }
      if (diff.abs() < 1.0) return;
      compassHeading = (compassHeading + diff * 0.15) % 360;
      if (compassHeading < 0) compassHeading += 360;
      // Rotate marker langsung (tanpa notifyListeners → hindari rebuild 60Hz).
      _syncCurrentMarker();
    });
  }

  bool _syncingMarker = false;
  DateTime _lastMarkerSync = DateTime(2000);

  /// Geser + putar panah posisi sekarang mengikuti GPS/kompas.
  Future<void> _syncCurrentMarker() async {
    final c = mapController;
    final symbol = currentPosSymbol;
    final pos = currentPosition;
    if (c == null || symbol == null || pos == null || _syncingMarker) return;
    final now = DateTime.now();
    if (now.difference(_lastMarkerSync) < const Duration(milliseconds: 80)) {
      return;
    }
    _lastMarkerSync = now;
    _syncingMarker = true;
    try {
      final heading = currentSpeedKmh > 3.0 ? pos.heading : compassHeading;
      await c.updateSymbol(
        symbol,
        SymbolOptions(
          geometry: LatLng(pos.latitude, pos.longitude),
          iconRotate: heading,
        ),
      );
    } catch (e, s) {
      ErrorReporter.reportCaught(e, s, 'route_map_controller:_syncMarker');
    } finally {
      _syncingMarker = false;
    }
  }

  // ═══════════════════════════════════════════
  // Helpers
  // ═══════════════════════════════════════════

  String _resolveCategory(Map<String, dynamic> place) {
    final c = place['category']?.toString().trim();
    if (c == null || c.isEmpty) return PoiCategory.ritel;
    return PoiCategory.normalizeCategory(c);
  }

  /// Convert kategori string → safe MapLibre image key
  /// e.g. 'Kuliner & Cafe' → 'marker_kuliner_cafe'
  static String catKey(String cat) {
    return 'marker_${cat.toLowerCase().replaceAll(RegExp(r'[&\\s]+'), '_').replaceAll(RegExp(r'_+'), '_').replaceAll(RegExp(r'^_|_$'), '')}';
  }

  static String _profileUrl(String baseUrl, TravelMode mode) {
    final profile = mode.osrmProfile;
    if (baseUrl.contains('routing.openstreetmap.de')) {
      final sub = switch (mode) {
        TravelMode.walking => 'foot',
        TravelMode.motorcycle => 'car',
        TravelMode.car => 'car',
      };
      final osmProfile = switch (mode) {
        TravelMode.walking => 'foot',
        TravelMode.motorcycle => 'driving',
        TravelMode.car => 'driving',
      };
      return 'https://routing.openstreetmap.de/routed-$sub/route/v1/$osmProfile';
    }
    return '$baseUrl/$profile';
  }

  String formatEstimate(int mins) {
    if (mins < 1) return '<1 mnt';
    if (mins < 60) return '$mins mnt';
    final h = mins ~/ 60;
    final m = mins % 60;
    return m > 0 ? '${h}j ${m}mnt' : '$h jam';
  }

  String resolveCategory(Map<String, dynamic> place) {
    return _resolveCategory(place);
  }

  Future<void> fitRouteToCamera() async {
    if (routePoints.length < 2 || mapController == null) return;
    // Bounds = min/max lat & lng seluruh titik. `first`/`last` bukan bounds —
    // kalau rute mengarah ke barat/selatan, LatLngBounds-nya jadi terbalik dan
    // animateCamera melempar error.
    var minLat = routePoints.first.latitude;
    var maxLat = minLat;
    var minLng = routePoints.first.longitude;
    var maxLng = minLng;
    for (final p in routePoints) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    // Bounds nol luas (semua titik praktis sama, rute super pendek) bikin
    // `newLatLngBounds` menghitung zoom tak terhingga → peta mentok/error.
    // Untuk kasus itu cukup geser kamera ke titiknya dengan zoom tetap.
    if ((maxLat - minLat).abs() < 1e-6 && (maxLng - minLng).abs() < 1e-6) {
      try {
        await mapController!.animateCamera(
          CameraUpdate.newLatLngZoom(LatLng(minLat, minLng), 17),
        );
      } catch (_) {
        // abaikan — peta mungkin belum siap
      }
      return;
    }
    try {
      const padding = EdgeInsets.fromLTRB(40, 80, 40, 220);
      await mapController!.animateCamera(
        CameraUpdate.newLatLngBounds(
          LatLngBounds(
            southwest: LatLng(minLat, minLng),
            northeast: LatLng(maxLat, maxLng),
          ),
          left: padding.left,
          top: padding.top,
          right: padding.right,
          bottom: padding.bottom,
        ),
      );
    } catch (_) {
      try {
        await mapController!.animateCamera(
          CameraUpdate.newLatLngZoom(routePoints.first, 14.0),
        );
      } catch (e, s) {
        ErrorReporter.reportCaught(e, s, 'route_map_controller:606');
      }
    }
  }

  /// Geser kamera supaya seluruh UMKM yang punya koordinat terlihat.
  ///
  /// Tanpa ini peta selalu dibuka di posisi GPS user (zoom 16), sehingga
  /// marker tempat yang jauh dari user (mis. beda kota) tidak pernah tampil
  /// dan tidak bisa ditap. Return `false` kalau tidak ada koordinat valid,
  /// supaya pemanggil bisa fallback ke `recenterMap()`.
  Future<bool> fitPlacesToCamera() async {
    if (mapController == null) return false;
    final pts = <LatLng>[];
    for (final p in placesList ?? const <Map<String, dynamic>>[]) {
      final la = p['latitude'];
      final ln = p['longitude'];
      if (la is num && ln is num) {
        pts.add(LatLng(la.toDouble(), ln.toDouble()));
      }
    }
    if (pts.isEmpty) return false;

    var minLat = pts.first.latitude;
    var maxLat = minLat;
    var minLng = pts.first.longitude;
    var maxLng = minLng;
    for (final p in pts) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }

    // Bounds nol luas (semua tempat praktis di titik yang sama) bikin zoom
    // tak terhingga, jadi cukup geser kamera dengan zoom tetap.
    if ((maxLat - minLat).abs() < 1e-6 && (maxLng - minLng).abs() < 1e-6) {
      try {
        await mapController!.animateCamera(
          CameraUpdate.newLatLngZoom(pts.first, 15),
        );
      } catch (_) {
        // peta mungkin belum siap
      }
      return true;
    }

    try {
      const padding = EdgeInsets.fromLTRB(48, 96, 48, 220);
      await mapController!.animateCamera(
        CameraUpdate.newLatLngBounds(
          LatLngBounds(
            southwest: LatLng(minLat, minLng),
            northeast: LatLng(maxLat, maxLng),
          ),
          left: padding.left,
          top: padding.top,
          right: padding.right,
          bottom: padding.bottom,
        ),
      );
      return true;
    } catch (e, s) {
      ErrorReporter.reportCaught(e, s, 'route_map_controller:fitPlacesToCamera');
      return false;
    }
  }

  void recenterMap() {
    if (currentPosition == null || mapController == null) return;
    mapController!.animateCamera(
      CameraUpdate.newLatLngZoom(
        LatLng(currentPosition!.latitude, currentPosition!.longitude),
        16.0,
      ),
    );
  }

  @override
  void dispose() {
    _positionStreamSubscription?.cancel();
    _compassSubscription?.cancel();
    super.dispose();
  }
}

/// Stat kecil di ringkasan perjalanan.
class _SummaryStat extends StatelessWidget {
  const _SummaryStat({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 24, color: Colors.blue.shade600),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 2),
        Text(label, style: const TextStyle(fontSize: 11, color: Colors.grey)),
      ],
    );
  }
}

/// Dialog ringkasan perjalanan saat selesai (diekstrak dari finishTrip).\n
class _TripSummaryDialog extends StatelessWidget {
  const _TripSummaryDialog({
    required this.name,
    required this.distKm,
    required this.mins,
  });

  final String name;
  final double distKm;
  final int mins;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Text(
        'Perjalanan Selesai',
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Kamu telah sampai di $name',
            style: const TextStyle(fontSize: 14, color: Colors.grey),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _SummaryStat(
                icon: Icons.route,
                label: 'Jarak',
                value: '${distKm.toStringAsFixed(1)} km',
              ),
              Container(width: 1, height: 40, color: Colors.grey.shade300),
              _SummaryStat(
                icon: Icons.access_time,
                label: 'Waktu',
                value: mins < 60 ? '$mins mnt' : '${(mins / 60).round()} jam',
              ),
            ],
          ),
          if (mins > 0 && distKm > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Rata-rata kecepatan: ${(distKm / (mins / 60)).toStringAsFixed(1)} km/jam',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.grey.shade600,
                  fontStyle: FontStyle.italic,
                ),
                textAlign: TextAlign.center,
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Selesai'),
        ),
      ],
    );
  }
}
