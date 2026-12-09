import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/place_product.dart';
import '../../../data/place_products_repository.dart';
import 'place_form_style.dart';

/// Bagian Katalog Produk untuk form Tambah/Edit Tempat.
///
/// Jika [placeId] != null (Edit Tempat), perubahan langsung disimpan ke tabel
/// `place_products` di Supabase. Jika [placeId] == null (Tambah Tempat baru),
/// item disimpan sementara di memori dan dikirim lewat [onDraftChanged] setelah
/// tempat berhasil dibuat.
class ProductCatalogSection extends StatefulWidget {

  const ProductCatalogSection({
    super.key,
    this.placeId,
    this.initialDrafts = const [],
    this.onDraftChanged,
  });
  final int? placeId;
  final List<PlaceProduct> initialDrafts;
  final ValueChanged<List<PlaceProduct>>? onDraftChanged;

  @override
  State<ProductCatalogSection> createState() => _ProductCatalogSectionState();
}

class _ProductCatalogSectionState extends State<ProductCatalogSection> {
  final _repo = PlaceProductsRepository(Supabase.instance.client);
  late List<PlaceProduct> _items;
  bool _isLoading = false;
  bool _isMutating = false;

  bool get _isLiveMode => widget.placeId != null;

  @override
  void initState() {
    super.initState();
    _items = List<PlaceProduct>.from(widget.initialDrafts);
    if (_isLiveMode) {
      _loadProducts();
    }
  }

  Future<void> _loadProducts() async {
    setState(() => _isLoading = true);
    try {
      final rows = await _repo.fetchByPlace(widget.placeId!);
      if (!mounted) return;
      setState(() => _items = rows);
    } catch (e) {
      debugPrint('Error loading place_products: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _openForm({int? editIndex}) async {
    final existing = editIndex != null ? _items[editIndex] : null;
    final result = await showModalBottomSheet<PlaceProduct>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ProductFormSheet(existing: existing),
    );
    if (result == null || !mounted) return;

    if (!_isLiveMode) {
      setState(() {
        if (editIndex != null) {
          _items[editIndex] = result;
        } else {
          _items.add(result.copyWith(sortOrder: _items.length));
        }
      });
      widget.onDraftChanged?.call(List<PlaceProduct>.unmodifiable(_items));
      return;
    }

    setState(() => _isMutating = true);
    try {
      if (existing?.id != null) {
        final updated = result.copyWith(
          id: existing!.id,
          placeId: widget.placeId,
          sortOrder: existing.sortOrder,
        );
        await _repo.updateProduct(updated);
        if (!mounted) return;
        setState(() => _items[editIndex!] = updated);
      } else {
        final toInsert = result.copyWith(
          placeId: widget.placeId,
          sortOrder: _items.length,
        );
        final newId = await _repo.insertProduct(
          toInsert,
          placeId: widget.placeId!,
        );
        if (!mounted) return;
        setState(() => _items.add(toInsert.copyWith(id: newId)));
      }
      _toast(
        existing != null
            ? 'Produk berhasil diperbarui.'
            : 'Produk berhasil ditambahkan ke katalog.',
      );
    } catch (e) {
      _toast('Gagal menyimpan produk: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  Future<void> _deleteItem(int index) async {
    final item = _items[index];
    if (!_isLiveMode || item.id == null) {
      setState(() => _items.removeAt(index));
      widget.onDraftChanged?.call(List<PlaceProduct>.unmodifiable(_items));
      return;
    }

    setState(() => _isMutating = true);
    try {
      await _repo.deleteProduct(item.id!);
      if (!mounted) return;
      setState(() => _items.removeAt(index));
      _toast('Produk dihapus dari katalog.');
    } catch (e) {
      _toast('Gagal menghapus produk: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    final theme = PlaceFormStyle.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? theme.snackError : theme.snackSuccess,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = PlaceFormStyle.of(context);

    return PlaceSection(
      title: 'Katalog Produk / Menu',
      icon: Icons.shopping_bag_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Pisahkan foto produk atau menu beserta nama dan harganya di sini agar lebih rapi bagi pengunjung.',
            style: TextStyle(
              fontSize: 12,
              color: theme.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          if (_isLoading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: theme.btnPrimary,
                  ),
                ),
              ),
            )
          else if (_items.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
              decoration: BoxDecoration(
                color: theme.bgElevated,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: theme.border),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.inventory_2_outlined,
                    size: 20,
                    color: theme.textHint,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Belum ada produk ditambahkan.',
                      style: TextStyle(fontSize: 13, color: theme.textHint),
                    ),
                  ),
                ],
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) => _ProductTile(
                theme: theme,
                product: _items[index],
                onEdit: _isMutating ? null : () => _openForm(editIndex: index),
                onDelete: _isMutating ? null : () => _deleteItem(index),
              ),
            ),
          const SizedBox(height: 12),
          PlaceSecondaryButton(
            label: _isMutating ? 'Menyimpan...' : 'Tambah Produk / Menu',
            icon: Icons.add_shopping_cart_outlined,
            loading: _isMutating,
            onPressed: _openForm,
          ),
        ],
      ),
    );
  }
}

class _ProductTile extends StatelessWidget {

  const _ProductTile({
    required this.theme,
    required this.product,
    this.onEdit,
    this.onDelete,
  });
  final PlaceFormStyle theme;
  final PlaceProduct product;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final hasImage =
        product.imageUrl != null && product.imageUrl!.trim().isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.bgElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.border),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: hasImage
                ? CachedNetworkImage(
                    imageUrl: product.imageUrl!,
                    width: 56,
                    height: 56,
                    fit: BoxFit.cover,
                    errorWidget: (_, _, _) => _thumbPlaceholder(),
                  )
                : _thumbPlaceholder(),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        product.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: theme.textPrimary,
                        ),
                      ),
                    ),
                    if (!product.isAvailable)
                      Container(
                        margin: const EdgeInsets.only(left: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: theme.snackError.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Habis',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: theme.snackError,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  product.formattedPrice ?? 'Harga belum diisi',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: product.formattedPrice != null
                        ? theme.btnPrimary
                        : theme.textHint,
                  ),
                ),
                if (product.description != null &&
                    product.description!.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    product.description!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: theme.textSecondary),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            onPressed: onEdit,
            tooltip: 'Edit produk',
            icon: Icon(
              Icons.edit_outlined,
              size: 18,
              color: theme.textSecondary,
            ),
            visualDensity: VisualDensity.compact,
          ),
          IconButton(
            onPressed: onDelete,
            tooltip: 'Hapus produk',
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 18,
              color: theme.snackError,
            ),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  Widget _thumbPlaceholder() {
    return Container(
      width: 56,
      height: 56,
      color: theme.bgSurface,
      child: Icon(
        Icons.shopping_bag_outlined,
        size: 22,
        color: theme.textHint,
      ),
    );
  }
}

class _ProductFormSheet extends StatefulWidget {

  const _ProductFormSheet({this.existing});
  final PlaceProduct? existing;

  @override
  State<_ProductFormSheet> createState() => _ProductFormSheetState();
}

class _ProductFormSheetState extends State<_ProductFormSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _priceController;
  late final TextEditingController _descController;
  String? _imageUrl;
  bool _isAvailable = true;
  bool _isUploading = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameController = TextEditingController(text: e?.name ?? '');
    _priceController = TextEditingController(
      text: e?.price != null ? e!.price.toString() : '',
    );
    _descController = TextEditingController(text: e?.description ?? '');
    _imageUrl = e?.imageUrl;
    _isAvailable = e?.isAvailable ?? true;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _priceController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1024,
      maxHeight: 1024,
      imageQuality: 80,
    );
    if (picked == null) return;

    setState(() => _isUploading = true);
    try {
      final fileName =
          'products/${DateTime.now().millisecondsSinceEpoch}_${picked.name}';
      final bytes = await picked.readAsBytes();
      await Supabase.instance.client.storage.from('umkm_images').uploadBinary(
            fileName,
            bytes,
            fileOptions: FileOptions(contentType: picked.mimeType),
          );
      final url = Supabase.instance.client.storage
          .from('umkm_images')
          .getPublicUrl(fileName);
      if (!mounted) return;
      setState(() => _imageUrl = url);
    } catch (e) {
      if (!mounted) return;
      final theme = PlaceFormStyle.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal mengunggah foto produk: $e'),
          backgroundColor: theme.snackError,
        ),
      );
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  void _save() {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      final theme = PlaceFormStyle.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Nama produk wajib diisi.'),
          backgroundColor: theme.snackError,
        ),
      );
      return;
    }

    final rawPrice = _priceController.text.trim();
    final price = rawPrice.isEmpty ? null : int.tryParse(rawPrice);

    Navigator.pop(
      context,
      PlaceProduct(
        id: widget.existing?.id,
        placeId: widget.existing?.placeId,
        name: name,
        price: price,
        description: _descController.text.trim().isEmpty
            ? null
            : _descController.text.trim(),
        imageUrl: _imageUrl,
        isAvailable: _isAvailable,
        sortOrder: widget.existing?.sortOrder ?? 0,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = PlaceFormStyle.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Container(
      decoration: BoxDecoration(
        color: theme.bgSurface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              widget.existing == null ? 'Tambah Produk' : 'Edit Produk',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: theme.textPrimary,
              ),
            ),
            const SizedBox(height: 16),
            GestureDetector(
              onTap: _isUploading ? null : _pickImage,
              child: Container(
                height: 140,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: theme.bgElevated,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: theme.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: _isUploading
                    ? Center(
                        child: CircularProgressIndicator(
                          color: theme.btnPrimary,
                          strokeWidth: 2.5,
                        ),
                      )
                    : (_imageUrl != null && _imageUrl!.isNotEmpty)
                        ? Stack(
                            fit: StackFit.expand,
                            children: [
                              CachedNetworkImage(
                                imageUrl: _imageUrl!,
                                fit: BoxFit.cover,
                              ),
                              Positioned(
                                top: 8,
                                right: 8,
                                child: GestureDetector(
                                  onTap: () => setState(() => _imageUrl = null),
                                  child: Container(
                                    padding: const EdgeInsets.all(6),
                                    decoration: BoxDecoration(
                                      color:
                                          theme.bgBase.withValues(alpha: 0.8),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      Icons.close_rounded,
                                      size: 16,
                                      color: theme.textPrimary,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          )
                        : Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.add_a_photo_outlined,
                                size: 28,
                                color: theme.textSecondary,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Upload Foto Produk',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: theme.textSecondary,
                                ),
                              ),
                            ],
                          ),
              ),
            ),
            const SizedBox(height: 14),
            _sheetField(
              theme: theme,
              controller: _nameController,
              label: 'Nama Produk / Menu *',
              hint: 'Contoh: Kopi Susu Gula Aren',
            ),
            const SizedBox(height: 12),
            _sheetField(
              theme: theme,
              controller: _priceController,
              label: 'Harga (Rp)',
              hint: 'Contoh: 18000 (opsional)',
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            ),
            const SizedBox(height: 12),
            _sheetField(
              theme: theme,
              controller: _descController,
              label: 'Deskripsi Singkat',
              hint: 'Komposisi, ukuran, atau catatan produk (opsional)',
              maxLines: 2,
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                'Produk Tersedia',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: theme.textPrimary,
                ),
              ),
              value: _isAvailable,
              activeThumbColor: theme.btnPrimary,
              onChanged: (v) => setState(() => _isAvailable = v),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: _isUploading ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.btnPrimary,
                  foregroundColor: theme.btnLabel,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(
                  widget.existing == null ? 'Tambahkan' : 'Simpan Perubahan',
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sheetField({
    required PlaceFormStyle theme,
    required TextEditingController controller,
    required String label,
    required String hint,
    TextInputType keyboardType = TextInputType.text,
    List<TextInputFormatter>? inputFormatters,
    int maxLines = 1,
  }) {
    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: c, width: w),
        );
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      maxLines: maxLines,
      style: TextStyle(color: theme.textPrimary, fontSize: 14),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: theme.textSecondary, fontSize: 13),
        hintText: hint,
        hintStyle: TextStyle(color: theme.textHint, fontSize: 13),
        filled: true,
        fillColor: theme.bgElevated,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: border(theme.border),
        enabledBorder: border(theme.border),
        focusedBorder: border(theme.btnPrimary, 1.5),
      ),
    );
  }
}
