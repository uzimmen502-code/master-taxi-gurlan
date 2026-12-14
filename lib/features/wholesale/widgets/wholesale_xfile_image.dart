import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/utils/photo_upload_queue.dart' show thumbCacheWidth;

/// Танланган (ҳали юкланмаган) расм превьюси — Улгуржи маҳсулот ва қадоқ расмлари.
///
/// Аввал `build` ичида `FutureBuilder(future: file.readAsBytes())` эди — ҳар қайта қуришда (ҳар ҳарф
/// киритилганда) файл қайта ўқилиб, тўлиқ ўлчамда қайта декод қилинарди (тезлик аудити 2026-12-15). Энди байтлар
/// файл учун БИР марта ўқилади ва катак ўлчамида декод қилинади; `Image.memory` бўлгани учун вебда ҳам ишлайди
/// (у ерда `XFile.path` — `blob:` манзил).
class WholesaleXFileImage extends StatefulWidget {
  const WholesaleXFileImage(this.file, {super.key, required this.size, this.fit = BoxFit.contain});

  final XFile file;

  /// Катак ўлчами (мантиқий px) — декод кенглиги шундан.
  final double size;
  final BoxFit fit;

  @override
  State<WholesaleXFileImage> createState() => _WholesaleXFileImageState();
}

class _WholesaleXFileImageState extends State<WholesaleXFileImage> {
  late Future<Uint8List> _bytes = widget.file.readAsBytes();

  @override
  void didUpdateWidget(WholesaleXFileImage old) {
    super.didUpdateWidget(old);
    // Рўйхатдан расм олиб ташланса катак бошқа файлга ўтади — фақат шунда қайта ўқилади.
    if (old.file.path != widget.file.path) _bytes = widget.file.readAsBytes();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _bytes,
      builder: (context, snap) {
        if (!snap.hasData) return Container(color: Colors.grey.shade200);
        return Image.memory(snap.data!, fit: widget.fit, cacheWidth: thumbCacheWidth(context, widget.size));
      },
    );
  }
}
