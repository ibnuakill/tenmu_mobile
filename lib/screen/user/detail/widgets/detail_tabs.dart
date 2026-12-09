import 'package:flutter/material.dart';

import '../../../../core/lucide_icons.dart';
import '../../../../core/place_product.dart';
import '../../../../core/poi_category.dart';
import '../../../../core/poi_facility.dart';
import '../../../../core/theme_provider.dart';
import '../../review/review_section.dart';
import 'detail_products_tab.dart';

/// Tab content (Produk / Detail / Ulasan) — memilih tab via TabController.
class DetailTabContent extends StatelessWidget {
  const DetailTabContent({
    super.key,
    required this.tabController,
    required this.theme,
    required this.place,
    required this.products,
    required this.isLoadingProducts,
    required this.placeId,
  });

  final TabController tabController;
  final ThemeProvider theme;
  final Map<String, dynamic> place;
  final List<PlaceProduct> products;
  final bool isLoadingProducts;
  final dynamic placeId;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: tabController,
      builder: (context, _) {
        switch (tabController.index) {
          case 0:
            return DetailProductsTab(
              theme: theme,
              products: products,
              isLoading: isLoadingProducts,
            );
          case 1:
            return _DetailsTab(
              theme: theme,
              place: place,
              placeId: placeId,
            );
          case 2:
            return _ReviewsTab(theme: theme, placeId: placeId);
          default:
            return const SizedBox.shrink();
        }
      },
    );
  }
}

class _DetailsTab extends StatelessWidget {
  const _DetailsTab({
    required this.theme,
    required this.place,
    required this.placeId,
  });

  final ThemeProvider theme;
  final Map<String, dynamic> place;
  final dynamic placeId;

  @override
  Widget build(BuildContext context) {
    final facilities = PoiFacility.fromList(place['fasilitas']);
    final category = PoiCategory.normalizeCategory(
      place['category']?.toString().trim() ?? '',
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Kategori sektor (satu tingkat)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: theme.bgElevated,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: theme.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LucideIcon(
                      PoiCategory.getCategoryLucide(category),
                      size: 13,
                      color: theme.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      category,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: theme.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // About
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Tentang ${place['nama_tempat'] ?? 'Tempat Ini'}',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: theme.textPrimary,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                place['deskripsi'] ?? 'Tidak ada deskripsi yang tersedia.',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.75,
                  color: theme.textSecondary,
                ),
              ),
            ],
          ),
        ),

        // Facilities
        if (facilities.isNotEmpty) ...[
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
            child: Text(
              'Fasilitas',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: theme.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: facilities
                  .map(
                    (f) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: theme.bgSurface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: theme.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(f.icon, size: 15, color: theme.btnPrimary),
                          const SizedBox(width: 6),
                          Text(
                            f.label,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: theme.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
      ],
    );
  }
}

class _ReviewsTab extends StatelessWidget {
  const _ReviewsTab({required this.theme, required this.placeId});

  final ThemeProvider theme;
  final dynamic placeId;

  @override
  Widget build(BuildContext context) {
    if (placeId == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Text(
          'Ulasan tidak tersedia.',
          style: TextStyle(color: theme.textHint),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
      child: ReviewSection(umkmId: placeId as int),
    );
  }
}
