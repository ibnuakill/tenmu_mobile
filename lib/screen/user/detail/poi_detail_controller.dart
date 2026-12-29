import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/error_reporter.dart';
import '../../../core/haversine.dart';
import '../../../core/place_product.dart';
import '../../../core/theme_provider.dart';
import '../../../data/place_products_repository.dart';

/// State + side-effects untuk PoiDetailScreen — favorite, distance/duration,
/// rating average, address, hours. UI lihat ini via AnimatedBuilder.
class PoiDetailController extends ChangeNotifier {
  PoiDetailController({required this.context, required this.place});

  final BuildContext context;
  final Map<String, dynamic> place;

  bool _isFavorite = false;
  bool _isLoadingFavorite = true;
  String? _distanceText; // e.g. "3.2 km"
  String? _durationText; // e.g. "15 mnt"
  double _avgRating = 0.0;
  int _reviewCount = 0;
  List<PlaceProduct> _products = [];
  bool _isLoadingProducts = true;

  bool get isFavorite => _isFavorite;
  bool get isLoadingFavorite => _isLoadingFavorite;
  String? get distanceText => _distanceText;
  String? get durationText => _durationText;
  double get avgRating => _avgRating;
  int get reviewCount => _reviewCount;
  List<PlaceProduct> get products => _products;
  bool get isLoadingProducts => _isLoadingProducts;

  bool get isFeatured => place['is_featured'] == true;
  String? get address => place['alamat']?.toString();
  String get placeName => (place['nama_tempat'] ?? 'Tanpa Nama').toString();
  String? get category {
    final raw = place['kategori'] ?? place['category'];
    final text = raw?.toString().trim();
    return (text == null || text.isEmpty) ? null : text;
  }
  String? get phoneNumber => place['nomor_telepon']?.toString();
  bool get hasPhone => phoneNumber != null && phoneNumber!.isNotEmpty;
  String? get jamBuka => place['jam_buka']?.toString();
  String? get jamTutup => place['jam_tutup']?.toString();

  double? get lat => _maybeDouble(place['latitude']);
  double? get lng => _maybeDouble(place['longitude']);
  bool get hasLocation => lat != null && lng != null;

  double? _maybeDouble(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v);
    return null;
  }

  bool get isOpenNow {
    if (jamBuka == null || jamTutup == null) return false;
    try {
      final now = TimeOfDay.now();
      final cur = now.hour * 60 + now.minute;
      final op = jamBuka!.split(':');
      final cl = jamTutup!.split(':');
      final openMin = int.parse(op[0]) * 60 + int.parse(op[1]);
      final closeMin = int.parse(cl[0]) * 60 + int.parse(cl[1]);
      return closeMin < openMin
          ? (cur >= openMin || cur <= closeMin)
          : (cur >= openMin && cur <= closeMin);
    } catch (_) {
      return false;
    }
  }

  // ═══════════════════════════════════════
  // Bootstrap
  // ═══════════════════════════════════════

  Future<void> bootstrap(ThemeProvider theme) async {
    // Semua berjalan paralel — jarak/durasi tidak lagi menunggu query favorit.
    await Future.wait([
      checkFavoriteStatus(),
      fetchDistance(),
      fetchReviewStats(),
      fetchProducts(),
    ]);
  }

  // ═══════════════════════════════════════
  // Favorite
  // ═══════════════════════════════════════

  Future<void> checkFavoriteStatus() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      _isLoadingFavorite = false;
      notifyListeners();
      return;
    }
    try {
      final response = await Supabase.instance.client
          .from('favorites')
          .select('id')
          .eq('user_id', user.id)
          .eq('umkm_id', place['id'])
          .maybeSingle();
      _isFavorite = response != null;
      _isLoadingFavorite = false;
      notifyListeners();
    } catch (e) {
      debugPrint('Error checking favorite: $e');
      _isLoadingFavorite = false;
      notifyListeners();
    }
  }

  Future<void> toggleFavorite() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.showSnackBar(
        const SnackBar(content: Text('Silakan login untuk menyimpan favorit.')),
      );
      return;
    }
    _isFavorite = !_isFavorite;
    notifyListeners();
    try {
      if (_isFavorite) {
        await Supabase.instance.client.from('favorites').insert({
          'user_id': user.id,
          'umkm_id': place['id'],
        });
      } else {
        await Supabase.instance.client
            .from('favorites')
            .delete()
            .eq('user_id', user.id)
            .eq('umkm_id', place['id']);
      }
    } catch (e) {
      _isFavorite = !_isFavorite;
      notifyListeners();
      if (context.mounted) {
        final messenger = ScaffoldMessenger.of(context);
        final theme = Provider.of<ThemeProvider>(context, listen: false);
        messenger.showSnackBar(
          SnackBar(
            content: Text('Gagal memperbarui favorit: $e'),
            backgroundColor: theme.snackError,
          ),
        );
      }
    }
  }

  // ═══════════════════════════════════════
  // Distance / duration
  // ═══════════════════════════════════════

  // Cache rute per tempat (memori, 10 menit) — buka ulang POI = angka instan.
  static final Map<String, _CachedRoute> _routeCache = {};
  static const Duration _routeCacheTtl = Duration(minutes: 10);

  Future<void> fetchDistance() async {
    final toLat = lat;
    final toLng = lng;
    if (toLat == null || toLng == null) return;

    final cacheKey = '${place['id'] ?? '$toLat,$toLng'}';

    // 1) Cache: langsung tampil tanpa GPS/network.
    final cached = _routeCache[cacheKey];
    final cacheFresh =
        cached != null && DateTime.now().difference(cached.at) < _routeCacheTtl;
    if (cacheFresh) {
      _distanceText = cached.distance;
      _durationText = cached.duration;
      notifyListeners();
      if (cached.fromRoute) return; // sudah akurat, tak perlu hitung ulang
    }

    final pos = await _resolvePosition();
    if (pos == null) return;

    // 2) Garis lurus (Haversine) — tampilan awal, instan.
    _applyStraightLine(pos, toLat, toLng, cacheKey);

    // 3) Rute asli OSRM — hanya menyempurnakan angka yang sudah tampil.
    _fetchOsmRoute(pos, toLat, toLng, cacheKey);
  }

  Future<Position?> _resolvePosition() async {
    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return null;
    }

    Position? pos;
    try {
      pos = await Geolocator.getLastKnownPosition();
    } catch (e, s) {
      ErrorReporter.reportCaught(e, s, 'poi_detail_controller:200');
    }

    if (pos == null) {
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.low,
            timeLimit: Duration(seconds: 4),
          ),
        );
      } catch (e, s) {
        ErrorReporter.reportCaught(e, s, 'poi_detail_controller:210');
      }
    }
    return pos;
  }

  Future<void> _fetchOsmRoute(
    Position pos,
    double toLat,
    double toLng,
    String cacheKey,
  ) async {
    try {
      final url = Uri.parse(
        'https://router.project-osrm.org/route/v1/driving/'
        '${pos.longitude},${pos.latitude};$toLng,$toLat?overview=false',
      );
      final res = await http.get(url).timeout(const Duration(seconds: 3));
      if (res.statusCode == 200) {
        final data = json.decode(res.body);
        if (data['code'] == 'Ok' && (data['routes'] as List).isNotEmpty) {
          final route = data['routes'][0];
          final double distanceMeters = (route['distance'] as num).toDouble();
          final double durationSeconds = (route['duration'] as num).toDouble();

          final dist = Haversine.formatDistance(distanceMeters / 1000.0);
          final dur = _formatDuration((durationSeconds / 60.0).round());

          _distanceText = dist;
          _durationText = dur;
          _routeCache[cacheKey] = _CachedRoute(
            dist,
            dur,
            DateTime.now(),
            fromRoute: true,
          );
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('OSRM fetch fallback to Haversine: $e');
    }
  }

  /// Isi angka jarak/durasi dari garis lurus (Haversine) — cepat, tanpa network.
  void _applyStraightLine(
    Position pos,
    double toLat,
    double toLng,
    String cacheKey,
  ) {
    final km = Haversine.distance(pos.latitude, pos.longitude, toLat, toLng);
    final dist = Haversine.formatDistance(km);
    final dur = _formatDuration((km / 40.0 * 60).round());
    _distanceText = dist;
    _durationText = dur;
    _routeCache[cacheKey] = _CachedRoute(dist, dur, DateTime.now());
    notifyListeners();
  }

  String _formatDuration(int minutes) {
    if (minutes < 60) return '${minutes > 0 ? minutes : 1} mnt';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m > 0 ? '$h jam $m mnt' : '$h jam';
  }

  // ═══════════════════════════════════════
  // Reviews stats
  // ═══════════════════════════════════════

  Future<void> fetchReviewStats() async {
    try {
      final id = place['id'];
      if (id == null) return;
      final data = await Supabase.instance.client
          .from('reviews')
          .select('rating')
          .eq('umkm_id', id);
      final list = List<Map<String, dynamic>>.from(data);
      if (list.isEmpty) {
        notifyListeners();
        return;
      }
      final avg =
          list
              .map((r) => (r['rating'] as num).toDouble())
              .reduce((a, b) => a + b) /
          list.length;
      _avgRating = avg;
      _reviewCount = list.length;
      notifyListeners();
    } catch (e, s) {
      ErrorReporter.reportCaught(e, s, 'poi_detail_controller:298');
    }
  }

  // ═══════════════════════════════════════
  // Product catalog
  // ═══════════════════════════════════════

  Future<void> fetchProducts() async {
    try {
      final rawId = place['id'];
      final placeId = rawId is int ? rawId : int.tryParse('$rawId');
      if (placeId == null) {
        _isLoadingProducts = false;
        notifyListeners();
        return;
      }
      final repo = PlaceProductsRepository(Supabase.instance.client);
      _products = await repo.fetchByPlace(placeId);
    } catch (e) {
      debugPrint('Error fetching place_products: $e');
    } finally {
      _isLoadingProducts = false;
      notifyListeners();
    }
  }
}

/// Hasil jarak/durasi yang di-cache sebentar supaya buka ulang POI instan.
class _CachedRoute {
  _CachedRoute(this.distance, this.duration, this.at, {this.fromRoute = false});

  final String distance;
  final String duration;
  final DateTime at;
  final bool fromRoute;
}
