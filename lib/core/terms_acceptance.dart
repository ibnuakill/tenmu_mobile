import 'package:shared_preferences/shared_preferences.dart';

/// Penanda persetujuan Ketentuan Layanan.
///
/// Checkbox T&C sengaja hanya muncul SEKALI — saat aplikasi baru dipasang.
/// Setelah disetujui, login/daftar berikutnya tidak perlu centang lagi.
/// Key diberi versi (`V1`) supaya kalau teks ketentuan berubah, persetujuan
/// bisa diminta ulang cukup dengan menaikkan versinya.
class TermsAcceptance {
  TermsAcceptance._();

  static const String _key = 'termsAcceptedV1';

  static Future<bool> isAccepted() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_key) ?? false;
  }

  static Future<void> accept() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, true);
  }
}
