import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/place_product.dart';
import 'write_helpers.dart';

/// Repository untuk katalog produk/menu tempat (`place_products`).
class PlaceProductsRepository {
  PlaceProductsRepository(this._client);
  final SupabaseClient _client;

  /// Ambil daftar produk untuk satu tempat, diurutkan sesuai `sort_order`.
  Future<List<PlaceProduct>> fetchByPlace(int placeId) async {
    final res = await _client
        .from('place_products')
        .select(
          'id, place_id, name, price, description, image_url, is_available, sort_order',
        )
        .eq('place_id', placeId)
        .order('sort_order', ascending: true)
        .order('id', ascending: true)
        .timeout(const Duration(seconds: 15));

    return (res as List)
        .cast<Map<String, dynamic>>()
        .map(PlaceProduct.fromMap)
        .toList();
  }

  /// Tambah satu produk baru. Return `id` baris yang dibuat.
  Future<int> insertProduct(PlaceProduct product, {required int placeId}) async {
    final rows = await verifiedInsert(
      _client
          .from('place_products')
          .insert(product.toPayload(overridePlaceId: placeId)),
      label: 'insertProduct:$placeId',
    );
    return (rows.first['id'] as num).toInt();
  }

  /// Tambah banyak produk sekaligus (dipakai setelah membuat tempat baru).
  Future<void> insertMany(
    List<PlaceProduct> products, {
    required int placeId,
  }) async {
    if (products.isEmpty) return;
    final payloads = <Map<String, dynamic>>[];
    for (var i = 0; i < products.length; i++) {
      payloads.add(
        products[i].copyWith(sortOrder: i).toPayload(overridePlaceId: placeId),
      );
    }
    await verifiedInsert(
      _client.from('place_products').insert(payloads),
      label: 'insertManyProducts:$placeId',
    );
  }

  /// Perbarui satu produk yang sudah ada.
  Future<void> updateProduct(PlaceProduct product) async {
    final id = product.id;
    if (id == null) {
      throw ArgumentError('PlaceProduct.id wajib ada untuk update');
    }
    final payload = product.toPayload()
      ..remove('place_id')
      ..['updated_at'] = DateTime.now().toIso8601String();
    await verifiedUpdate(
      _client.from('place_products').update(payload).eq('id', id),
      label: 'updateProduct:$id',
    );
  }

  /// Hapus satu produk berdasarkan id.
  Future<void> deleteProduct(int productId) async {
    await verifiedDelete(
      _client.from('place_products').delete().eq('id', productId),
      label: 'deleteProduct:$productId',
      requireRows: true,
    );
  }
}
