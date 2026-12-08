import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/theme_provider.dart';

/// Palet & komponen form tempat (tambah/edit).
///
/// Semua warna diambil dari [ThemeProvider] aktif, jadi form ikut tema:
/// gelap saat dark mode, terang saat light mode. Jangan tulis `AppColors.*`
/// langsung di sini — itu mengunci form ke palet gelap.
class PlaceFormStyle {
  final ThemeProvider _t;
  const PlaceFormStyle._(this._t);

  /// Palet sesuai tema aktif (ikut rebuild saat tema di-toggle).
  static PlaceFormStyle of(BuildContext context) =>
      PlaceFormStyle._(context.watch<ThemeProvider>());

  Color get bgBase => _t.bgBase;
  Color get bgSurface => _t.bgSurface;
  Color get bgElevated => _t.bgElevated;
  Color get border => _t.border;
  Color get borderFocus => _t.borderFocus;
  Color get textPrimary => _t.textPrimary;
  Color get textSecondary => _t.textSecondary;
  Color get textHint => _t.textHint;
  Color get iconColor => _t.iconColor;
  Color get btnPrimary => _t.btnPrimary;
  Color get btnLabel => _t.btnLabel;
  Color get snackError => _t.snackError;
  Color get snackErrorBorder => _t.snackErrorBorder;
  Color get snackSuccess => _t.snackSuccess;
  Color get snackSuccessBorder => _t.snackSuccessBorder;

  /// AppBar transparan dengan tombol back bulat — sama seperti Login/Register.
  static PreferredSizeWidget appBar(BuildContext context) {
    final s = of(context);
    return AppBar(
      backgroundColor: s.bgBase,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      automaticallyImplyLeading: false,
      leadingWidth: 64,
      leading: Padding(
        padding: const EdgeInsets.only(left: 16),
        child: Center(
          child: GestureDetector(
            onTap: () => Navigator.of(context).maybePop(),
            behavior: HitTestBehavior.opaque,
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: s.bgElevated,
                shape: BoxShape.circle,
                border: Border.all(color: s.border),
              ),
              child: Icon(
                Icons.arrow_back_rounded,
                size: 20,
                color: s.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Judul besar + subjudul, persis pola header Login/Register.
class PlaceFormHeader extends StatelessWidget {
  final String title;
  final String subtitle;

  const PlaceFormHeader({
    super.key,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final s = PlaceFormStyle.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            color: s.textPrimary,
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          subtitle,
          style: TextStyle(
            color: s.textSecondary,
            fontSize: 13.5,
            height: 1.45,
          ),
        ),
      ],
    );
  }
}

/// Kartu pengelompokan field dengan judul kecil di atasnya.
class PlaceSection extends StatelessWidget {
  final String title;
  final IconData icon;
  final Widget child;

  const PlaceSection({
    super.key,
    required this.title,
    required this.icon,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final s = PlaceFormStyle.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: s.bgSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: s.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: s.textSecondary),
              const SizedBox(width: 8),
              Text(
                title,
                style: TextStyle(
                  color: s.textPrimary,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.1,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

/// Tombol utama hijau — sama dengan tombol "Masuk"/"Daftar" di halaman auth.
class PlacePrimaryButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool loading;
  final VoidCallback? onPressed;

  const PlacePrimaryButton({
    super.key,
    required this.label,
    this.icon,
    this.loading = false,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final s = PlaceFormStyle.of(context);
    final enabled = onPressed != null && !loading;
    return SizedBox(
      width: double.infinity,
      height: 54,
      child: ElevatedButton(
        onPressed: enabled ? onPressed : null,
        style: ElevatedButton.styleFrom(
          backgroundColor: s.btnPrimary,
          disabledBackgroundColor: s.btnPrimary.withValues(alpha: 0.35),
          foregroundColor: s.btnLabel,
          disabledForegroundColor: s.btnLabel.withValues(alpha: 0.6),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: loading
            ? SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: s.btnLabel,
                ),
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 19, color: s.btnLabel),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: s.btnLabel,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// Tombol sekunder bergaris (mis. "Peta Manual", "Upload Foto").
class PlaceSecondaryButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool loading;
  final VoidCallback? onPressed;

  const PlaceSecondaryButton({
    super.key,
    required this.label,
    required this.icon,
    this.loading = false,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final s = PlaceFormStyle.of(context);
    return SizedBox(
      width: double.infinity,
      height: 46,
      child: OutlinedButton(
        onPressed: loading ? null : onPressed,
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: s.border),
          backgroundColor: s.bgElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: loading
            ? SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: s.textSecondary,
                ),
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 18, color: s.textSecondary),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: s.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
