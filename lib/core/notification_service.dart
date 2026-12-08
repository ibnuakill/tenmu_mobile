import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:onesignal_flutter/onesignal_flutter.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_update_service.dart';
import 'notification_center.dart' show sendNotifications;

/// Service for OneSignal push notifications.
///
/// - `init()` — call once after Supabase init (auto-attach).
/// - `attachUser(userId)` / `detachUser()` — call when auth state changes.
/// - `sendNewPlaceNotification(placeId, placeName)` — call from admin after approving.
///
/// Note: OneSignal only supports Android & iOS. On Windows/macOS/Linux,
/// all methods are no-ops.
class NotificationService {
  NotificationService._();

  static final _appId = dotenv.env['ONESIGNAL_APP_ID'] ?? '';

  static bool _sdkInitialized = false;
  static bool get _isSupported => !kIsWeb;

  /// Initialize OneSignal SDK (one-time). Safe to call multiple times.
  static Future<void> init() async {
    if (_sdkInitialized) return;
    if (!_isSupported) {
      debugPrint('[NotificationService] OneSignal not supported on web');
      _sdkInitialized = true; // mark initialized to avoid retry
      return;
    }
    if (_appId.isEmpty) {
      debugPrint('[NotificationService] ONESIGNAL_APP_ID not set in .env');
      return;
    }

    try {
      OneSignal.initialize(_appId);

      // Request notification permission
      final result = await OneSignal.Notifications.requestPermission(true);
      debugPrint('[NotificationService] permission: $result');

      // Wajib di v5 — explicit opt-in biar device terdaftar
      debugPrint('[NotificationService] events registered: $result');

      // Display notifications while app is in foreground
      OneSignal.Notifications.addForegroundWillDisplayListener((event) {
        event.notification.display();
      });

      // Klik notifikasi → jalankan aksinya (mis. buka unduhan APK baru).
      // Tanpa ini, mengetuk notifikasi "update tersedia" cuma membuka app.
      OneSignal.Notifications.addClickListener(_handleNotificationClick);

      _sdkInitialized = true;
    } catch (e) {
      debugPrint(
        '[NotificationService] init error (likely unsupported platform): $e',
      );
      _sdkInitialized = true;
    }
  }

  /// Menangani ketukan pada notifikasi.
  ///
  /// - Data `url` / `apk_url` / `link` → dibuka di browser.
  /// - `type: update` (atau judul/isi menyebut pembaruan) tanpa URL → ambil
  ///   versi aktif dari `app_versions`, lalu buka APK sesuai ABI perangkat.
  /// - Notifikasi biasa (tanpa maksud pembaruan) → cukup buka aplikasi.
  static void _handleNotificationClick(OSNotificationClickEvent event) {
    _openNotificationAction(event).catchError((Object e) {
      debugPrint('[NotificationService] click handler error: $e');
    });
  }

  static Future<void> _openNotificationAction(
    OSNotificationClickEvent event,
  ) async {
    final data = event.notification.additionalData;
    final text =
        '${event.notification.title ?? ''} ${event.notification.body ?? ''}'
            .toLowerCase();

    String? url =
        _stringOf(data, 'url') ??
        _stringOf(data, 'apk_url') ??
        _stringOf(data, 'link');
    final type = _stringOf(data, 'type') ?? '';

    final isUpdate =
        type == 'update' ||
        url != null ||
        text.contains('update') ||
        text.contains('pembaruan') ||
        text.contains('versi baru');

    if (!isUpdate) return;

    // Notifikasi pembaruan tanpa URL eksplisit → cari rilis aktif di DB.
    url ??= await _latestApkUrl();
    if (url == null || url.isEmpty) {
      debugPrint('[NotificationService] click: tidak ada URL untuk dibuka');
      return;
    }

    final uri = Uri.tryParse(url);
    if (uri == null) return;

    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    debugPrint('[NotificationService] click → buka $url (berhasil: $ok)');
  }

  static String? _stringOf(Map<dynamic, dynamic>? data, String key) {
    final value = data?[key];
    return value is String && value.isNotEmpty ? value : null;
  }

  static Future<String?> _latestApkUrl() async {
    try {
      final latest = await AppUpdateService().fetchLatestVersion();
      if (latest == null) return null;
      return await latest.resolveApkUrl();
    } catch (e) {
      debugPrint('[NotificationService] gagal ambil versi terbaru: $e');
      return null;
    }
  }

  /// Register push subscription (panggil manual setelah login).
  static Future<void> registerPush() async {
    if (!_isSupported || _appId.isEmpty) return;
    try {
      await OneSignal.User.pushSubscription.optIn();
      debugPrint('[NotificationService] optIn completed');
    } catch (e) {
      debugPrint('[NotificationService] registerPush error: $e');
    }
  }

  /// Link device to a Supabase user — call on login / session restore.
  static Future<void> attachUser(String userId) async {
    if (!_isSupported || _appId.isEmpty) return;
    try {
      await OneSignal.login(userId);
      debugPrint('[NotificationService] attached user: $userId');
    } catch (e) {
      debugPrint('[NotificationService] attachUser error: $e');
    }
  }

  /// Unlink device — call on logout.
  static Future<void> detachUser() async {
    if (!_isSupported || _appId.isEmpty) return;
    try {
      await OneSignal.logout();
      debugPrint('[NotificationService] detached user');
    } catch (e) {
      debugPrint('[NotificationService] detachUser error: $e');
    }
  }

  /// Send push notification via Supabase Edge Function.
  ///
  /// Calls the `send-notification` Edge Function which proxies to OneSignal API.
  /// OneSignal REST API key stays on the server — never exposed to client.
  static Future<bool> sendNewPlaceNotification({
    required int placeId,
    required String placeName,
  }) async {
    try {
      final res = await Supabase.instance.client.functions.invoke(
        'send-notification',
        body: {'placeId': placeId, 'placeName': placeName, 'type': 'new_place'},
      );
      debugPrint('[NotificationService] edge function OK: ${res.data}');
      return true;
    } catch (e) {
      debugPrint('[NotificationService] edge function error: $e');
      return false;
    }
  }

  /// Notify all admin/superadmin users that a new place needs verification.
  ///
  /// Wajib DUA jalur: baris di tabel `notifications` (biar tampil di daftar
  /// notifikasi in-app) + push OneSignal (biar muncul pop-up). Dulu hanya push
  /// yang dikirim, jadi pop-up muncul tapi daftar notifikasi admin tetap kosong.
  static Future<bool> notifyAdminsNewSubmission({
    required int placeId,
    required String placeName,
  }) async {
    try {
      // Fetch all admin & superadmin user IDs
      final adminProfiles = await Supabase.instance.client
          .from('profiles')
          .select('id')
          .inFilter('role', ['admin', 'superadmin']);

      final adminIds = adminProfiles
          .map<String>((p) => p['id'] as String)
          .toList();

      if (adminIds.isEmpty) {
        debugPrint('[NotificationService] no admin found to notify');
        return false;
      }

      final sent = await sendNotifications(
        userIds: adminIds,
        title: 'Pengajuan UMKM baru',
        body: '"$placeName" menunggu verifikasi.',
        type: 'info',
      );
      debugPrint('[NotificationService] admin notified: $sent baris (id=$placeId)');
      return sent > 0;
    } catch (e) {
      debugPrint('[NotificationService] notify admins error: $e');
      return false;
    }
  }
}
