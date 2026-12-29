import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:provider/provider.dart';

import '../../../core/error_reporter.dart';
import '../../../core/maptiler_style.dart';
import '../../../core/poi_category.dart';
import '../../../core/theme_provider.dart';
import 'route_map_controller.dart';
import 'widgets/map_marker_painter.dart';
import 'widgets/map_navigation_sheet.dart';

class RouteMapScreen extends StatefulWidget {
  const RouteMapScreen({
    super.key,
    this.placesList,
    this.destinationLat,
    this.destinationLng,
    this.destinationName,
    this.destinationCategory,
  });

  final List<Map<String, dynamic>>? placesList;
  final double? destinationLat;
  final double? destinationLng;
  final String? destinationName;
  final String? destinationCategory;

  @override
  State<RouteMapScreen> createState() => _RouteMapScreenState();
}

class _RouteMapScreenState extends State<RouteMapScreen> {
  late final RouteMapController _ctrl;
  final List<Line> _altRouteLines = [];
  int? _routeSig;
  bool _drawingRoute = false;
  bool _routeDirty = false;

  @override
  void initState() {
    super.initState();
    _ctrl = RouteMapController(
      context: context,
      placesList: widget.placesList,
      initialDestinationLat: widget.destinationLat,
      initialDestinationLng: widget.destinationLng,
      initialDestinationName: widget.destinationName,
      initialDestinationCategory: widget.destinationCategory,
    );
    _ctrl.bootstrap();
    _ctrl.addListener(_onControllerChanged);
    _ctrl.initLocationAndRoute();
    _ctrl.startCompass();
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onControllerChanged);
    _ctrl.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(systemNavigationBarColor: Colors.transparent),
    );
    super.dispose();
  }

  /// Gambar ulang polyline hanya saat rute/pilihan/mode berubah —
  /// bukan tiap update GPS (60Hz-an).
  void _onControllerChanged() {
    final sig = Object.hash(
      _ctrl.routePoints,
      _ctrl.selectedRouteIndex,
      _ctrl.travelMode.index,
      _ctrl.isShowingRoute,
      _ctrl.useFallback,
    );
    if (sig == _routeSig) return;
    _routeSig = sig;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _drawRoute();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeProvider>();

    return Scaffold(
      backgroundColor: theme.bgBase,
      body: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          if (_ctrl.isLoading) {
            return Center(
              child: CircularProgressIndicator(color: theme.iconColor),
            );
          }
          if (_ctrl.errorMessage != null || _ctrl.currentPosition == null) {
            return LocationRequiredView(
              onRetry: _ctrl.retryInit,
              message: _ctrl.errorMessage,
            );
          }

          final initialTarget = _ctrl.currentPosition != null
              ? LatLng(
                  _ctrl.currentPosition!.latitude,
                  _ctrl.currentPosition!.longitude,
                )
              : const LatLng(-6.2088, 106.8456);

          return Stack(
            children: [
              // --- Base map ---
              MapLibreMap(
                styleString: MapTilerStyle.hasKey
                    ? MapTilerStyle.url(MapTilerStyle.streets)
                    : 'https://demotiles.maplibre.org/style.json',
                initialCameraPosition: CameraPosition(
                  target: initialTarget,
                  zoom: 15.0,
                ),
                minMaxZoomPreference: const MinMaxZoomPreference(4, 22),
                onMapCreated: _onMapCreated,
                onStyleLoadedCallback: _onStyleLoaded,
                onMapClick: _onMapTap,
              ),

              // --- Fallback banner ---
              if (_ctrl.useFallback)
                Positioned(
                  top: MediaQuery.paddingOf(context).top + 12,
                  left: 16,
                  right: 16,
                  child: const MapFallbackBanner(),
                ),

              // --- Compass + Recenter FABs ---
              Positioned(
                right: 16,
                bottom: 200 + MediaQuery.paddingOf(context).bottom,
                child: MapFabStack(controller: _ctrl),
              ),

              // --- Bottom sheet / panel ---
              _buildBottomPanel(theme),
            ],
          );
        },
      ),
    );
  }

  // ═══════════════════════════════════════════
  // Map callbacks
  // ═══════════════════════════════════════════

  void _onMapCreated(MapLibreMapController controller) {
    _ctrl.mapController = controller;
    if (!_ctrl.mapReady.isCompleted) _ctrl.mapReady.complete(controller);
    controller.onSymbolTapped.add(_onSymbolTapped);
  }

  Future<void> _onStyleLoaded() async {
    _ctrl.mapStyleLoaded = true;
    debugPrint('[MAP] Style loaded — starting marker registration');
    await _registerMarkerImages();
    debugPrint('[MAP] Marker registration done — drawing overlays');
    await _drawAllOverlays();
    if (_ctrl.isShowingRoute) {
          await _ctrl.fitRouteToCamera();
        } else {
          // Tanpa rute: utamakan sebaran UMKM supaya marker benar-benar terlihat.
          // recenterMap() hanya fallback saat tidak ada tempat berkoordinat —
          // kalau tidak, kamera selalu di GPS user dan marker di kota lain
          // tak pernah tampil sehingga tak bisa ditap (temuan EP-13/EP-14).
          final fitted = await _ctrl.fitPlacesToCamera();
          if (!fitted && _ctrl.currentPosition != null) {
            _ctrl.recenterMap();
          }
        }
    debugPrint('[MAP] _drawAllOverlays from onStyleLoaded done');
  }

  Future<void> _onMapTap(math.Point<double> point, LatLng latlng) async {
    if (!_ctrl.isShowingRoute || _ctrl.routeOptions.length < 2) return;
    // Tap dekat salah satu garis rute → pilih rute itu (toleransi 80 m).
    var bestIndex = -1;
    var bestDist = double.infinity;
    for (var i = 0; i < _ctrl.routeOptions.length; i++) {
      final pts = _ctrl.routeOptions[i].points;
      if (pts.length < 2) continue;
      final d = _ctrl.distanceToRoute(latlng, pts);
      if (d < bestDist) {
        bestDist = d;
        bestIndex = i;
      }
    }
    if (bestIndex >= 0 && bestDist < 80) {
      _ctrl.selectRoute(bestIndex);
    }
  }

  void _onSymbolTapped(Symbol symbol) {
    if (_ctrl.isShowingRoute) return;
    final placeId = symbol.data?['placeId'] as String?;
    if (placeId == null || placeId.isEmpty) return;
    if (widget.placesList == null) return;

    final place = widget.placesList!.firstWhere(
      (p) => p['id']?.toString() == placeId,
      orElse: () => {},
    );
    if (place.isEmpty) return;

    _ctrl.selectPlace(place);
    _drawPlaceMarkers();
    _ctrl.recenterMap();
  }

  // ═══════════════════════════════════════════
  // Marker registration
  // ═══════════════════════════════════════════

  Future<void> _registerMarkerImages() async {
    final c = _ctrl.mapController;
    if (c == null) return;

    // Current position marker (Gmaps style arrow)
    final currentPosImg = await MapMarkerPainter.buildNavArrowImage(
      color: const Color(0xFF4285F4),
    );
    await c.addImage('marker_current', currentPosImg);

    // Material icon codepoints per kategori (5 sektor)
    final Map<String, int> categoryIcons = {
      PoiCategory.kuliner: Icons.restaurant_outlined.codePoint,
      PoiCategory.kriya: Icons.palette_outlined.codePoint,
      PoiCategory.ritel: Icons.storefront_outlined.codePoint,
      PoiCategory.agribisnis: Icons.grass_outlined.codePoint,
      PoiCategory.jasa: Icons.build_outlined.codePoint,
    };

    final Map<String, Color> categoryColors = {
      PoiCategory.kuliner: const Color(0xFFFF7043),
      PoiCategory.kriya: const Color(0xFF9C27B0),
      PoiCategory.ritel: const Color(0xFFFFC107),
      PoiCategory.agribisnis: const Color(0xFF4CAF50),
      PoiCategory.jasa: const Color(0xFF009688),
    };

    for (final cat in PoiCategory.allCategories) {
      final color = categoryColors[cat] ?? const Color(0xFF607D8B);
      final iconCode = categoryIcons[cat] ?? Icons.place_outlined.codePoint;
      final svgPath = PoiCategory.getCategorySvgPath(cat);
      final key = RouteMapController.catKey(cat);
      debugPrint('[MAP] Registering marker: $key (svgPath=$svgPath)');
      try {
        final img = await MapMarkerPainter.buildCircleMarkerImage(
          bgColor: color,
          iconCode: iconCode,
          svgAssetPath: svgPath,
        );
        await c.addImage(key, img);
        debugPrint('[MAP] Registered OK: $key');
      } catch (e) {
        debugPrint('[MAP] ERROR registering $key: $e');
      }
    }

    // Selected marker
    final selectedImg = await MapMarkerPainter.buildCircleMarkerImage(
      bgColor: const Color(0xFF3366FF),
      iconCode: Icons.star_rounded.codePoint,
      size: 120,
    );
    await c.addImage('marker_selected', selectedImg);

    // Destination marker
    final destImg = await MapMarkerPainter.buildCircleMarkerImage(
      bgColor: const Color(0xFFFF4444),
      iconCode: Icons.flag_rounded.codePoint,
      size: 120,
    );
    await c.addImage('marker_destination', destImg);
  }

  // ═══════════════════════════════════════════
  // Overlay drawing
  // ═══════════════════════════════════════════

  Future<void> _drawAllOverlays() async {
    await _drawRoute();
    await _drawPlaceMarkers();
    await _drawCurrentPositionMarker();
    if (_ctrl.destinationLat != null &&
        _ctrl.destinationLng != null &&
        _ctrl.isShowingRoute) {
      await _drawDestinationMarker();
    }
  }

  Future<void> _drawRoute() async {
    // Serialisasi: kalau user ganti rute cepat-cepat, jangan sampai dua
    // proses gambar jalan bareng dan nyisain polyline nyangkut.
    if (_drawingRoute) {
      _routeDirty = true;
      return;
    }
    _drawingRoute = true;
    try {
      do {
        _routeDirty = false;
        await _drawRouteNow();
      } while (_routeDirty);
    } finally {
      _drawingRoute = false;
    }
  }

  Future<void> _drawRouteNow() async {
    final c = _ctrl.mapController;
    if (c == null || !_ctrl.mapStyleLoaded) return;

    if (_ctrl.routeLine != null) {
      try {
        await c.removeLine(_ctrl.routeLine!);
      } catch (e, s) {
        ErrorReporter.reportCaught(e, s, 'route_map_screen:298');
      }
      _ctrl.routeLine = null;
    }

    for (final line in _altRouteLines) {
      try {
        await c.removeLine(line);
      } catch (e, s) {
        ErrorReporter.reportCaught(e, s, 'route_map_screen:altRoute');
      }
    }
    _altRouteLines.clear();

    if (_ctrl.routePoints.length < 2) return;

    final c32 = _ctrl.routeColor.toARGB32();
    final colorHex = '#${c32.toRadixString(16).padLeft(8, '0').substring(2)}';

    // Rute alternatif digambar dulu (di bawah): abu-abu tipis, non-aktif.
    if (!_ctrl.useFallback && _ctrl.routeOptions.length > 1) {
      for (var i = 0; i < _ctrl.routeOptions.length; i++) {
        if (i == _ctrl.selectedRouteIndex) continue;
        final pts = _ctrl.routeOptions[i].points;
        if (pts.length < 2) continue;
        try {
          final line = await c.addLine(
            LineOptions(
              geometry: pts,
              lineColor: '#C026D3',
              lineWidth: 4.5,
              lineOpacity: 0.8,
            ),
          );
          _altRouteLines.add(line);
        } catch (e, s) {
          ErrorReporter.reportCaught(e, s, 'route_map_screen:altLine');
        }
      }
    }

    try {
      _ctrl.routeLine = await c.addLine(
        LineOptions(
          geometry: _ctrl.routePoints,
          lineColor: _ctrl.useFallback ? '#888888' : colorHex,
          lineWidth: _ctrl.useFallback ? 3.0 : 5.0,
          lineOpacity: 0.9,
        ),
      );
    } catch (e, s) {
      ErrorReporter.reportCaught(e, s, 'route_map_screen:316');
    }
  }

  Future<void> _drawPlaceMarkers() async {
    final c = _ctrl.mapController;
    if (c == null || !_ctrl.mapStyleLoaded) return;

    for (final sym in _ctrl.placeSymbols) {
      try {
        await c.removeSymbol(sym);
      } catch (e, s) {
        ErrorReporter.reportCaught(e, s, 'route_map_screen:326');
      }
    }
    _ctrl.placeSymbols.clear();

    if (widget.placesList == null) return;

    for (final place in widget.placesList!) {
      final isSelected = _ctrl.selectedPlace?['id'] == place['id'];
      if (_ctrl.isShowingRoute && !isSelected) continue;
      final rawLat = place['latitude'];
      final rawLng = place['longitude'];
      if (rawLat == null || rawLng == null) continue;
      final lat = (rawLat as num).toDouble();
      final lng = (rawLng as num).toDouble();
      final cat = _ctrl.resolveCategory(place);
      final imageId = RouteMapController.catKey(cat);

      try {
        final sym = await c.addSymbol(
          SymbolOptions(
            geometry: LatLng(lat, lng),
            iconImage: imageId,
            iconSize: isSelected ? 1.4 : 1.0,
            iconAnchor: 'center',
            zIndex: isSelected ? 2 : 1,
          ),
          {'placeId': place['id']?.toString() ?? ''},
        );
        _ctrl.placeSymbols.add(sym);
      } catch (e, s) {
        ErrorReporter.reportCaught(e, s, 'route_map_screen:355');
      }
    }
  }

  Future<void> _drawCurrentPositionMarker() async {
    final c = _ctrl.mapController;
    if (c == null || !_ctrl.mapStyleLoaded || _ctrl.currentPosition == null) {
      return;
    }
    if (_ctrl.isUpdatingMarker) return;

    _ctrl.isUpdatingMarker = true;
    try {
      final heading = _ctrl.currentSpeedKmh > 3.0
          ? _ctrl.currentPosition!.heading
          : _ctrl.compassHeading;

      final geometry = LatLng(
        _ctrl.currentPosition!.latitude,
        _ctrl.currentPosition!.longitude,
      );

      if (_ctrl.currentPosSymbol != null) {
        try {
          await c.updateSymbol(
            _ctrl.currentPosSymbol!,
            SymbolOptions(geometry: geometry, iconRotate: heading),
          );
          return;
        } catch (_) {
          _ctrl.currentPosSymbol = null;
        }
      }

      _ctrl.currentPosSymbol = await c.addSymbol(
        SymbolOptions(
          geometry: geometry,
          iconImage: 'marker_current',
          iconSize: 1.2,
          iconAnchor: 'center',
          iconRotate: heading,
          zIndex: 100,
        ),
      );
    } catch (_) {
    } finally {
      _ctrl.isUpdatingMarker = false;
    }
  }

  Future<void> _drawDestinationMarker() async {
    final c = _ctrl.mapController;
    if (c == null || !_ctrl.mapStyleLoaded) return;

    if (_ctrl.destinationSymbol != null) {
      try {
        await c.removeSymbol(_ctrl.destinationSymbol!);
      } catch (e, s) {
        ErrorReporter.reportCaught(e, s, 'route_map_screen:415');
      }
      _ctrl.destinationSymbol = null;
    }

    if (_ctrl.destinationLat == null || _ctrl.destinationLng == null) return;

    // Normalisasi kategori agar legacy values (misal "Makanan") tetap match
    final rawCat = _ctrl.destinationCategory ?? '';
    final cat = rawCat.isNotEmpty
        ? PoiCategory.normalizeCategory(rawCat)
        : PoiCategory.ritel;
    // Use category image if available, otherwise fallback to destination marker
    final imageId = PoiCategory.allCategories.contains(cat)
        ? RouteMapController.catKey(cat)
        : 'marker_destination';

    debugPrint(
      '[MAP] _drawDestinationMarker: rawCat="$rawCat" cat="$cat" imageId="$imageId"',
    );

    try {
      _ctrl.destinationSymbol = await c.addSymbol(
        SymbolOptions(
          geometry: LatLng(_ctrl.destinationLat!, _ctrl.destinationLng!),
          iconImage: imageId,
          iconSize: 1.4,
          iconAnchor: 'center',
          zIndex: 5,
        ),
      );
    } catch (e, s) {
      ErrorReporter.reportCaught(e, s, 'route_map_screen:445');
    }
  }

  // ═══════════════════════════════════════════
  // Bottom panel builder
  // ═══════════════════════════════════════════

  Widget _buildBottomPanel(ThemeProvider theme) {
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final isPreviewing = _ctrl.selectedPlace != null && !_ctrl.isShowingRoute;
    final isNavigating = _ctrl.isShowingRoute;

    return Positioned(
      left: isNavigating ? 0 : 16,
      right: isNavigating ? 0 : 16,
      bottom: isNavigating ? 0 : 16 + bottomPadding,
      child: isNavigating
          ? MapNavigationSheet(controller: _ctrl)
          : isPreviewing
          ? MapUmkmPreview(
              place: _ctrl.selectedPlace!,
              onClose: () {
                _ctrl.clearSelection();
                _drawPlaceMarkers();
              },
              onStartRoute: () {
                _ctrl.startRoute();
                _ctrl.initLocationAndRoute();
              },
            )
          : MapBrowseInfo(),
    );
  }
}
