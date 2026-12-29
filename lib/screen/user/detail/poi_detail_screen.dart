import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/poi_image_helper.dart';
import '../../../core/theme_provider.dart';
import '../map/route_map_screen.dart';
import 'poi_detail_controller.dart';
import 'widgets/detail_bottom_bar.dart';
import 'widgets/detail_fade_appbar.dart';
import 'widgets/detail_hero.dart';
import 'widgets/detail_image_preview.dart';
import 'widgets/detail_stats_tab.dart';
import 'widgets/detail_tabs.dart';

/// Composer: hero image + stats + tabs + bottom action bar.
/// Business logic (favorite, distance, stats) lives in [PoiDetailController].
class PoiDetailScreen extends StatefulWidget {
  const PoiDetailScreen({super.key, required this.place});

  final Map<String, dynamic> place;

  @override
  State<PoiDetailScreen> createState() => _PoiDetailScreenState();
}

class _PoiDetailScreenState extends State<PoiDetailScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final ScrollController _scrollController;
  late final PoiDetailController _ctrl;

  double _appBarOpacity = 0.0;
  static const double _appBarFadeStart = 200.0;
  static const double _appBarFadeEnd = 280.0;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _scrollController = ScrollController();
    _scrollController.addListener(_onScroll);
    _ctrl = PoiDetailController(context: context, place: widget.place);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final theme = Provider.of<ThemeProvider>(context, listen: false);
      _ctrl.bootstrap(theme);
    });
  }

  void _onScroll() {
    final offset = _scrollController.offset;
    double opacity = 0.0;
    if (offset > _appBarFadeStart) {
      opacity =
          ((offset - _appBarFadeStart) / (_appBarFadeEnd - _appBarFadeStart))
              .clamp(0.0, 1.0);
    }
    if (opacity != _appBarOpacity) {
      setState(() => _appBarOpacity = opacity);
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _onBack() => Navigator.pop(context);

  Future<void> _launchWhatsApp(ThemeProvider theme) async {
    final num = _ctrl.phoneNumber;
    if (num == null) return;
    String normalized = num;
    if (normalized.startsWith('0')) normalized = '62${normalized.substring(1)}';
    final waUri = Uri.parse('https://wa.me/$normalized');
    final telUri = Uri.parse('tel:$num');
    try {
      if (await canLaunchUrl(waUri)) {
        await launchUrl(waUri, mode: LaunchMode.externalApplication);
      } else if (await canLaunchUrl(telUri)) {
        await launchUrl(telUri);
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Tidak dapat membuka WhatsApp untuk $num'),
            backgroundColor: theme.snackError,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e'), backgroundColor: theme.snackError),
      );
    }
  }

  Future<void> _sharePlace(ThemeProvider theme) async {
    final name = _ctrl.placeName;
    final buffer = StringBuffer(name);
    final category = _ctrl.category;
    if (category != null) buffer.write('\nKategori: $category');
    final address = _ctrl.address;
    if (address != null && address.isNotEmpty) {
      buffer.write('\nAlamat: $address');
    }
    final id = widget.place['id']?.toString();
    if (id != null && id.isNotEmpty) {
      // Halaman redirect di GitHub Pages (link https bisa di-tap di WhatsApp):
      // coba buka tenmu://place/<id>, kalau app belum terpasang arahkan ke
      // halaman unduh APK TenMu.
      buffer.write(
        '\nBuka di TenMu: https://ibnuakill.github.io/tenmu_lp/place/?id=$id',
      );
    }
    buffer.write('\n\nDibagikan dari aplikasi TenMu');

    // iPad butuh titik jangkar popover share sheet.
    final box = context.findRenderObject() as RenderBox?;
    final origin = box != null && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;

    try {
      await SharePlus.instance.share(
        ShareParams(
          text: buffer.toString(),
          subject: name,
          sharePositionOrigin: origin,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal membagikan: $e'),
          backgroundColor: theme.snackError,
        ),
      );
    }
  }

  void _goToRoute() {
    if (!_ctrl.hasLocation) return;
    final lat = _ctrl.lat;
    final lng = _ctrl.lng;
    if (lat == null || lng == null) return;
    final categoryStr = (widget.place['kategori'] ?? widget.place['category'])
        ?.toString();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RouteMapScreen(
          destinationLat: lat,
          destinationLng: lng,
          destinationName: widget.place['nama_tempat'] ?? '',
          destinationCategory: categoryStr,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeProvider>();
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final imageUrls = PoiImageHelper.extractImageUrls(widget.place);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: theme.bgBase,
        extendBodyBehindAppBar: true,
        body: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) {
            return Stack(
              children: [
                CustomScrollView(
                  controller: _scrollController,
                  slivers: [
                    SliverToBoxAdapter(
                      child: DetailHero(
                        theme: theme,
                        imageUrls: imageUrls,
                        placeName: _ctrl.placeName,
                        address: _ctrl.address,
                        isFeatured: _ctrl.isFeatured,
                        isFavorite: _ctrl.isFavorite,
                        isLoadingFavorite: _ctrl.isLoadingFavorite,
                        topPadding: topPad,
                        onBack: _onBack,
                        onTapFavorite: _ctrl.toggleFavorite,
                        hasPhone: _ctrl.hasPhone,
                        onWhatsApp: () => _launchWhatsApp(theme),
                        onShare: () => _sharePlace(theme),
                        onShowImagePreview: (i) => DetailImagePreview.show(
                          context,
                          imageUrls: imageUrls,
                          initialIndex: i,
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.only(bottom: 100 + bottomPad),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                              child: DetailStatsRow(
                                theme: theme,
                                durationText: _ctrl.durationText,
                                distanceText: _ctrl.distanceText,
                                avgRating: _ctrl.avgRating,
                                reviewCount: _ctrl.reviewCount,
                              ),
                            ),
                            const SizedBox(height: 20),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              child: DetailPillTabBar(
                                controller: _tabController,
                                theme: theme,
                                tabs: const ['Produk', 'Detail', 'Ulasan'],
                              ),
                            ),
                            const SizedBox(height: 24),
                            DetailTabContent(
                              tabController: _tabController,
                              theme: theme,
                              place: widget.place,
                              products: _ctrl.products,
                              isLoadingProducts: _ctrl.isLoadingProducts,
                              placeId: widget.place['id'],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                if (_appBarOpacity > 0)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: DetailFadeAppBar(
                      theme: theme,
                      opacity: _appBarOpacity,
                      topPadding: topPad,
                      title: _ctrl.placeName,
                      isFavorite: _ctrl.isFavorite,
                      isLoadingFavorite: _ctrl.isLoadingFavorite,
                      onBack: _onBack,
                      onTapFavorite: _ctrl.toggleFavorite,
                      hasPhone: _ctrl.hasPhone,
                      onWhatsApp: () => _launchWhatsApp(theme),
                      onShare: () => _sharePlace(theme),
                    ),
                  ),
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: DetailBottomActionBar(
                    theme: theme,
                    bottomPad: bottomPad,
                    hasLocation: _ctrl.hasLocation,
                    onRoute: _goToRoute,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
