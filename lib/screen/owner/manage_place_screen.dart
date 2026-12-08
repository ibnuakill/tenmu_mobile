import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:provider/provider.dart';
import '../../data/places_repository.dart';
import '../../core/theme_provider.dart';
import '../../core/poi_image_helper.dart';
import 'add_place_screen.dart';
import 'edit_place_screen.dart';

class ManagePlaceScreen extends StatefulWidget {
  final bool isOwnerView;

  const ManagePlaceScreen({super.key, this.isOwnerView = false});

  @override
  State<ManagePlaceScreen> createState() => _ManagePlaceScreenState();
}

class _ManagePlaceScreenState extends State<ManagePlaceScreen> {
  late final Stream<List<Map<String, dynamic>>> _umkmStream;

  // Ringkasan usaha (hanya owner): rating rata-rata & jumlah ulasan seluruh
  // tempat milik owner. Diambil dari view `places_with_ratings` supaya
  // penghitungan tidak dilakukan di client (O(N) review per fetch).
  double _avgRating = 0;
  int _reviewCount = 0;
  bool _statsLoading = false;
  String _statsKey = '';

  @override
  void initState() {
    super.initState();
    final userId = Supabase.instance.client.auth.currentUser?.id;
    final baseQuery = Supabase.instance.client
        .from('places')
        .stream(primaryKey: ['id']);

    if (widget.isOwnerView && userId != null) {
      _umkmStream = baseQuery
          .eq('owner_id', userId)
          .order('created_at', ascending: false);
    } else {
      _umkmStream = baseQuery.order('created_at', ascending: false);
    }
  }

  /// Ambil rating & jumlah ulasan agregat untuk semua tempat milik owner.
  /// Dipanggil dari build lewat post-frame callback, dan di-cache per set id
  /// supaya tidak query berulang tiap rebuild.
  void _maybeLoadStats(List<Map<String, dynamic>> places) {
    if (!widget.isOwnerView) return;
    final ids = places.map((p) => p['id']).toList();
    final key = ids.map((e) => e.toString()).join(',');
    if (ids.isEmpty || key == _statsKey || _statsLoading) return;
    _statsKey = key;
    _statsLoading = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final rows = await Supabase.instance.client
            .from('places_with_ratings')
            .select('avg_rating, review_count')
            .inFilter('id', ids);
        double weighted = 0;
        int total = 0;
        for (final row in rows as List) {
          final count = (row['review_count'] as num?)?.toInt() ?? 0;
          final avg = (row['avg_rating'] as num?)?.toDouble() ?? 0;
          weighted += avg * count;
          total += count;
        }
        if (!mounted) return;
        setState(() {
          _avgRating = total == 0 ? 0 : weighted / total;
          _reviewCount = total;
          _statsLoading = false;
        });
      } catch (_) {
        if (!mounted) return;
        setState(() => _statsLoading = false);
      }
    });
  }

  Future<void> _hapusData(int id, String nama) async {
    final theme = Provider.of<ThemeProvider>(context, listen: false);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: theme.bgSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: theme.border),
        ),
        title: Text(
          'Hapus Data?',
          style: TextStyle(
            color: theme.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          'Kamu yakin ingin menghapus "$nama"? Tindakan ini tidak bisa dibatalkan.',
          style: TextStyle(color: theme.textSecondary, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Batal', style: TextStyle(color: theme.textSecondary)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF8B0000),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        final userId = Supabase.instance.client.auth.currentUser?.id ?? '';
        await PlacesRepository(Supabase.instance.client).deletePlace(
          placeId: id,
          ownerId: userId,
          // Admin view boleh menghapus tempat siapa pun; owner view dibatasi.
          allowAdmin: !widget.isOwnerView,
        );
        if (mounted) {
          final theme = Provider.of<ThemeProvider>(context, listen: false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Data berhasil dihapus.',
                style: TextStyle(color: theme.textPrimary),
              ),
              backgroundColor: theme.snackSuccess,
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: theme.snackSuccessBorder),
              ),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          final theme = Provider.of<ThemeProvider>(context, listen: false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Gagal menghapus: $e',
                style: TextStyle(color: theme.textPrimary),
              ),
              backgroundColor: theme.snackError,
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: theme.snackErrorBorder),
              ),
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);
    return Scaffold(
      backgroundColor: theme.bgBase,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const AddPlaceScreen()),
        ),
        backgroundColor: theme.btnPrimary,
        foregroundColor: theme.btnLabel,
        elevation: 4,
        icon: const Icon(Icons.add_rounded),
        label: const Text(
          'Tambah Tempat',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
        ),
      ),
      appBar: AppBar(
        backgroundColor: theme.bgBase,
        elevation: 0,
        leading: GestureDetector(
          onTap: () => Navigator.pop(context),
          child: Container(
            margin: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: theme.bgElevated,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: theme.border),
            ),
            child: Icon(
              Icons.arrow_back_ios_new,
              color: theme.textPrimary,
              size: 16,
            ),
          ),
        ),
        title: Text(
          widget.isOwnerView ? 'Tempat Saya' : 'Kelola Data UMKM',
          style: TextStyle(
            color: theme.textPrimary,
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
      ),
      body: StreamBuilder<List<Map<String, dynamic>>>(
        stream: _umkmStream,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return Center(
              child: CircularProgressIndicator(color: theme.iconColor),
            );
          }

          if (snapshot.hasError) {
            return Center(
              child: Text(
                'Error: ${snapshot.error}',
                style: TextStyle(color: theme.textSecondary),
              ),
            );
          }

          final umkmList = snapshot.data ?? [];

          if (widget.isOwnerView) _maybeLoadStats(umkmList);

          // Tanpa header (mode admin): perilaku lama, layar kosong penuh.
          if (umkmList.isEmpty && !widget.isOwnerView) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.inbox_outlined, size: 56, color: theme.textHint),
                  const SizedBox(height: 12),
                  Text(
                    'Belum ada data.',
                    style: TextStyle(color: theme.textSecondary),
                  ),
                ],
              ),
            );
          }

          // Mode owner: header ringkasan selalu tampil, walau belum ada tempat.
          final header = widget.isOwnerView
              ? _ownerHeader(theme, umkmList)
              : null;

          if (umkmList.isEmpty) {
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
              children: [
                header!,
                const SizedBox(height: 48),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.inbox_outlined,
                        size: 56,
                        color: theme.textHint,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Belum ada tempat.\nTekan tombol Tambah Tempat untuk mulai.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: theme.textSecondary,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          }

          final extra = header == null ? 0 : 1;

          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
            itemCount: umkmList.length + extra,
            itemBuilder: (context, index) {
              if (header != null && index == 0) return header;
              final place = umkmList[index - extra];
              final imageUrl = PoiImageHelper.primaryImageUrl(place);
              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: theme.bgSurface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: theme.border),
                ),
                child: ListTile(
                  contentPadding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: imageUrl != null
                        ? CachedNetworkImage(
                            imageUrl: imageUrl,
                            width: 58,
                            height: 58,
                            fit: BoxFit.cover,
                            errorWidget: (_, _, _) => Container(
                              width: 58,
                              height: 58,
                              color: theme.bgElevated,
                              child: Icon(
                                Icons.image_not_supported_outlined,
                                color: theme.textHint,
                                size: 24,
                              ),
                            ),
                          )
                        : Container(
                            width: 58,
                            height: 58,
                            color: theme.bgElevated,
                            child: Icon(
                              Icons.storefront_outlined,
                              color: theme.iconColor,
                              size: 26,
                            ),
                          ),
                  ),
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(
                          place['nama_tempat'] ?? 'Tanpa Nama',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: theme.textPrimary,
                            fontSize: 15,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _statusBadge(
                        theme,
                        place['verification_status'] ?? 'pending',
                      ),
                    ],
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      place['alamat'] ?? '-',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: theme.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _iconBtn(
                        icon: Icons.edit_outlined,
                        color: theme.borderFocus,
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => EditPlaceScreen(place: place),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (!widget.isOwnerView)
                        _iconBtn(
                          icon: Icons.delete_outline,
                          color: const Color(0xFF8B2020),
                          onTap: () =>
                              _hapusData(place['id'], place['nama_tempat']),
                        ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  /// Ringkasan usaha owner: jumlah tempat, status verifikasi, dan rating
  /// gabungan. Dua baris x dua kartu supaya tetap nyaman di layar sempit.
  Widget _ownerHeader(ThemeProvider theme, List<Map<String, dynamic>> places) {
    final verified = places
        .where((p) => p['verification_status'] == 'verified')
        .length;
    final pending = places
        .where((p) => (p['verification_status'] ?? 'pending') == 'pending')
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: _statCard(
                theme: theme,
                label: 'Tempat',
                value: '${places.length}',
                icon: Icons.storefront_outlined,
                color: theme.iconColor,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _statCard(
                theme: theme,
                label: 'Rating',
                value: _statsLoading
                    ? '…'
                    : (_reviewCount == 0 ? '-' : _avgRating.toStringAsFixed(1)),
                icon: Icons.star_outline_rounded,
                color: const Color(0xFFF59E0B),
                sub: _reviewCount == 0 ? null : '$_reviewCount ulasan',
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _statCard(
                theme: theme,
                label: 'Terverifikasi',
                value: '$verified',
                icon: Icons.verified_outlined,
                color: const Color(0xFF28A745),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _statCard(
                theme: theme,
                label: 'Menunggu Review',
                value: '$pending',
                icon: Icons.schedule_outlined,
                color: const Color(0xFFFFB800),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Text(
          'Daftar Tempat',
          style: TextStyle(
            color: theme.textPrimary,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
      ],
    );
  }

  Widget _statCard({
    required ThemeProvider theme,
    required String label,
    required String value,
    required IconData icon,
    required Color color,
    String? sub,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: theme.bgSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: theme.textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              color: theme.textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.w800,
              height: 1.1,
            ),
          ),
          if (sub != null)
            Text(sub, style: TextStyle(color: theme.textHint, fontSize: 10.5)),
        ],
      ),
    );
  }

  Widget _iconBtn({
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Icon(icon, color: color, size: 18),
      ),
    );
  }

  Widget _statusBadge(ThemeProvider theme, String status) {
    Color bgColor;
    Color textColor;
    String label;
    IconData icon;

    switch (status) {
      case 'verified':
        bgColor = const Color(0xFF28A745).withValues(alpha: 0.2);
        textColor = const Color(0xFF28A745);
        label = 'Verified';
        icon = Icons.check_circle;
        break;
      case 'rejected':
        bgColor = const Color(0xFF8B2020).withValues(alpha: 0.2);
        textColor = const Color(0xFF8B2020);
        label = 'Rejected';
        icon = Icons.cancel;
        break;
      case 'pending':
      default:
        bgColor = const Color(0xFFFFB800).withValues(alpha: 0.2);
        textColor = const Color(0xFFFFB800);
        label = 'Pending';
        icon = Icons.schedule;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: textColor.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: textColor),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: textColor,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
