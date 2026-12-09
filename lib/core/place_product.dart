import 'package:intl/intl.dart';

/// Model item produk/menu di katalog sebuah tempat (tabel `place_products`).
class PlaceProduct {

  const PlaceProduct({
    this.id,
    this.placeId,
    required this.name,
    this.price,
    this.description,
    this.imageUrl,
    this.isAvailable = true,
    this.sortOrder = 0,
  });

  factory PlaceProduct.fromMap(Map<String, dynamic> map) {
    return PlaceProduct(
      id: (map['id'] as num?)?.toInt(),
      placeId: (map['place_id'] as num?)?.toInt(),
      name: (map['name'] ?? '').toString(),
      price: (map['price'] as num?)?.toInt(),
      description: map['description']?.toString(),
      imageUrl: map['image_url']?.toString(),
      isAvailable: map['is_available'] as bool? ?? true,
      sortOrder: (map['sort_order'] as num?)?.toInt() ?? 0,
    );
  }
  final int? id;
  final int? placeId;
  final String name;
  final int? price;
  final String? description;
  final String? imageUrl;
  final bool isAvailable;
  final int sortOrder;

  static final NumberFormat _idrFormat = NumberFormat.currency(
    locale: 'id_ID',
    symbol: 'Rp ',
    decimalDigits: 0,
  );

  /// Harga terformat (mis. `Rp 15.000`), atau null jika harga tidak diisi.
  String? get formattedPrice => price == null ? null : _idrFormat.format(price);

  Map<String, dynamic> toPayload({int? overridePlaceId}) {
    final pid = overridePlaceId ?? placeId;
    return {
      if (pid != null) 'place_id': pid,
      'name': name.trim(),
      'price': price,
      'description':
          (description != null && description!.trim().isNotEmpty)
              ? description!.trim()
              : null,
      'image_url':
          (imageUrl != null && imageUrl!.trim().isNotEmpty)
              ? imageUrl!.trim()
              : null,
      'is_available': isAvailable,
      'sort_order': sortOrder,
    };
  }

  PlaceProduct copyWith({
    int? id,
    int? placeId,
    String? name,
    int? price,
    bool clearPrice = false,
    String? description,
    bool clearDescription = false,
    String? imageUrl,
    bool clearImageUrl = false,
    bool? isAvailable,
    int? sortOrder,
  }) {
    return PlaceProduct(
      id: id ?? this.id,
      placeId: placeId ?? this.placeId,
      name: name ?? this.name,
      price: clearPrice ? null : (price ?? this.price),
      description:
          clearDescription ? null : (description ?? this.description),
      imageUrl: clearImageUrl ? null : (imageUrl ?? this.imageUrl),
      isAvailable: isAvailable ?? this.isAvailable,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }
}
