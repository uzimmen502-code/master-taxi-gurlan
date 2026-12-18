import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/photo_upload_queue.dart';
import '../domain/gold_market.dart';
import '../domain/gold_photos.dart';

/// Тилла эълони расмлари (эга 2026-12-18, §5.3): камера ва галерея (бир нечта), тартибни суриб ўзгартириш, «асосий
/// қилиш» (биринчи = муқова) ва ўчириш; 1–7 та. Рўйхат ҳолати чақирувчида ([photos] / [onChanged]); бу виджет фақат
/// кўрсатади ва амални билдиради (44-банд).
class GoldPhotoEditor extends StatelessWidget {
  const GoldPhotoEditor({
    super.key,
    required this.photos,
    required this.onChanged,
    required this.onCamera,
    required this.onGallery,
    this.uploads,
    this.enabled = true,
  });

  final List<GoldPhoto> photos;
  final ValueChanged<List<GoldPhoto>> onChanged;
  final VoidCallback onCamera;
  final VoidCallback onGallery;

  /// Юклаш ҳолати (маҳаллий расм устида айлана).
  final PhotoUploadQueue? uploads;
  final bool enabled;

  static const double tile = 92;

  /// Расм кўриниши: эълондаги — кичик нусха ([large] да 960 px), янгиси — маҳаллий файл (вебда `blob:` манзил).
  /// [logical] — декод кенглиги (мантиқий px).
  static Widget photoImage(BuildContext context, GoldPhoto p, {double logical = tile, bool large = false}) {
    Widget broken(BuildContext _, Object __, StackTrace? ___) =>
        const ColoredBox(color: Color(0x11000000), child: Icon(Icons.broken_image_outlined));
    final w = thumbCacheWidth(context, logical);
    // Таҳрирда — 320 px нусха (трафик), янгида — маҳаллий файл.
    if (!p.isLocal) {
      return Image.network(large ? p.remote!.card : p.remote!.thumb, fit: BoxFit.cover, errorBuilder: broken, cacheWidth: w);
    }
    final path = p.localPath!;
    return kIsWeb
        ? Image.network(path, fit: BoxFit.cover, errorBuilder: broken, cacheWidth: w)
        : Image.file(File(path), fit: BoxFit.cover, errorBuilder: broken, cacheWidth: w);
  }

  Widget _tile(BuildContext context, int i) {
    final p = photos[i];
    final c = context.ava;
    final uploading = p.isLocal && (uploads?.isUploading([p.localPath!]) ?? false);
    return Padding(
      key: ValueKey('gold-photo-${p.id}'),
      padding: const EdgeInsets.only(right: 8),
      child: SizedBox(
        width: tile,
        height: tile,
        child: Stack(fit: StackFit.expand, children: [
          ClipRRect(borderRadius: BorderRadius.circular(10), child: photoImage(context, p)),
          if (uploading)
            const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
          // Биринчи — муқова; бошқасида «асосий қилиш» юлдузчаси.
          Positioned(
            left: 4,
            bottom: 4,
            child: i == 0
                ? Container(
                    key: const ValueKey('gold-photo-cover-badge'),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: c.brand, borderRadius: BorderRadius.circular(8)),
                    child: Text(context.tr('gold_photo_cover'),
                        style: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.w700)),
                  )
                : InkWell(
                    key: ValueKey('gold-photo-make-cover-$i'),
                    onTap: enabled ? () => onChanged(movedToFront(photos, i)) : null,
                    child: Tooltip(
                      message: context.tr('gold_photo_make_cover'),
                      child: const CircleAvatar(
                        radius: 12,
                        backgroundColor: Colors.black54,
                        child: Icon(Icons.star_border_rounded, size: 16, color: Colors.white),
                      ),
                    ),
                  ),
          ),
          Positioned(
            top: 2,
            right: 2,
            child: InkWell(
              key: ValueKey('gold-photo-remove-$i'),
              onTap: enabled ? () => onChanged([...photos]..removeAt(i)) : null,
              child: Tooltip(
                message: context.tr('gold_photo_remove'),
                child: const CircleAvatar(
                  radius: 11,
                  backgroundColor: Colors.black54,
                  child: Icon(Icons.close, size: 14, color: Colors.white),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _addTile(BuildContext context, {required Key key, required IconData icon, required String label, required VoidCallback onTap}) {
    final c = context.ava;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        key: key,
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: tile,
          height: tile,
          decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(10)),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 22, color: c.ink2),
            const SizedBox(height: 4),
            Text(label, textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: c.ink2)),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final full = photos.length >= kGoldMaxPhotos;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context
              .tr('gold_photos_count')
              .replaceAll('{n}', '${photos.length}')
              .replaceAll('{max}', '$kGoldMaxPhotos'),
          key: const ValueKey('gold-photos-count'),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Text(context.tr('gold_photos_hint'), style: TextStyle(fontSize: 12, color: context.ava.ink2)),
        const SizedBox(height: 8),
        SizedBox(
          height: tile,
          child: Row(children: [
            if (!full) ...[
              _addTile(context,
                  key: const ValueKey('gold-photo-camera'),
                  icon: Icons.photo_camera_outlined,
                  label: context.tr('gold_photo_camera'),
                  onTap: onCamera),
              _addTile(context,
                  key: const ValueKey('gold-photo-gallery'),
                  icon: Icons.photo_library_outlined,
                  label: context.tr('gold_photo_gallery'),
                  onTap: onGallery),
            ],
            Expanded(
              child: ReorderableListView.builder(
                key: const ValueKey('gold-photo-list'),
                scrollDirection: Axis.horizontal,
                buildDefaultDragHandles: enabled,
                itemCount: photos.length,
                onReorder: (from, to) => onChanged(reordered(photos, from, to)),
                itemBuilder: (context, i) => _tile(context, i),
              ),
            ),
          ]),
        ),
        if (uploads != null)
          PhotoUploadProgressLine(queue: uploads!, paths: [for (final p in photos) if (p.isLocal) p.localPath!]),
      ],
    );
  }
}
