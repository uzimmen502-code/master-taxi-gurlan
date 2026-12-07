import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../services/my_circle_photos_service.dart';

/// «Менинг давра суратларим» (эга 2026-12-07): ўзим юклаган албом суратлари барча давраларда — даврадан
/// чиққан бўлсам ҳам — ва уларни ўчириш. Бошқа аъзолар суратлари бу ерда кўринмайди (сервер фақат ўзиникини беради).
class MyCirclePhotosScreen extends StatefulWidget {
  const MyCirclePhotosScreen({super.key, this.service});

  /// Тест учун алмаштирилади.
  final MyCirclePhotosService? service;

  static const _accent = Color(0xFF6A4C93);

  @override
  State<MyCirclePhotosScreen> createState() => _MyCirclePhotosScreenState();
}

class _MyCirclePhotosScreenState extends State<MyCirclePhotosScreen> {
  late final MyCirclePhotosService _service = widget.service ?? MyCirclePhotosService();
  List<MyCirclePhoto>? _items;
  bool _failed = false;
  final Set<String> _deleting = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final items = await _service.list();
      if (mounted) setState(() => _items = items);
    } catch (e) {
      debugPrint('[MyCirclePhotos] list: ${myCirclePhotoErrorCode(e)}');
      if (mounted) setState(() => _failed = true);
    }
  }

  String _key(MyCirclePhoto p) => '${p.circleId}/${p.photoId}';

  Future<void> _delete(MyCirclePhoto p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('circ_my_photos_delete_title')),
        content: Text(ctx.tr('circ_my_photos_delete_body')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('no'))),
          ElevatedButton(
            key: const ValueKey('my_circle_photo_delete_ok'),
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            child: Text(ctx.tr('delete')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final k = _key(p);
    setState(() => _deleting.add(k));
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await _service.delete(p);
      if (!mounted) return;
      setState(() => _items = (_items ?? const []).where((x) => _key(x) != k).toList(growable: false));
      messenger?.showSnackBar(SnackBar(content: Text(context.tr('circ_my_photos_deleted'))));
    } catch (e) {
      if (!mounted) return;
      messenger?.showSnackBar(SnackBar(content: Text(context.tr(myCirclePhotoErrorKey(e)))));
    } finally {
      if (mounted) setState(() => _deleting.remove(k));
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    Widget body;
    if (_failed) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(context.tr('err_network'), textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _load, child: Text(context.tr('circ_my_photos_retry'))),
          ],
        ),
      );
    } else if (items == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (items.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(context.tr('circ_my_photos_empty'), textAlign: TextAlign.center),
        ),
      );
    } else {
      body = ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Text(context.tr('circ_my_photos_hint'), style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700)),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 0.82,
            ),
            itemCount: items.length,
            itemBuilder: (_, i) => _tile(items[i]),
          ),
        ],
      );
    }
    return Scaffold(
      backgroundColor: const Color(0xFFF5F4F8),
      appBar: AppBar(
        title: Text(context.tr('circ_my_photos_title')),
        backgroundColor: MyCirclePhotosScreen._accent,
        foregroundColor: Colors.white,
      ),
      body: body,
    );
  }

  Widget _tile(MyCirclePhoto p) {
    final busy = _deleting.contains(_key(p));
    return Card(
      key: ValueKey('my_circle_photo_${p.photoId}'),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Image.network(
              p.url,
              fit: BoxFit.cover,
              errorBuilder: (c, e, s) => Container(
                color: Colors.grey.shade200,
                child: const Icon(Icons.broken_image, color: Colors.grey),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 2, 4),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        p.circleTitle.isEmpty ? context.tr('circ_my_photos_circle') : p.circleTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                      if (!p.member)
                        Text(
                          context.tr('circ_my_photos_left'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  key: ValueKey('my_circle_photo_delete_${p.photoId}'),
                  tooltip: context.tr('delete'),
                  visualDensity: VisualDensity.compact,
                  onPressed: busy ? null : () => _delete(p),
                  icon: busy
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.delete_outline, color: Colors.red),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
