import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';

/// Бош экран банери расми (эга 2026-11-29: «1120×400», нисбат 2,8 : 1 — карусел картаси билан бир хил).
const int kHomeBannerImageWidth = 1120;
const int kHomeBannerImageHeight = 400;
const double kHomeBannerImageAspect = kHomeBannerImageWidth / kHomeBannerImageHeight;

/// Манба расмдан марказий 2,8 : 1 кесим (расм чўзилмайди): кенг расм — ён томонлари, баланд расм — тепа/пасти кесилади.
ui.Rect homeBannerCropRect(int width, int height) {
  if (width <= 0 || height <= 0) return ui.Rect.zero;
  final w = width.toDouble(), h = height.toDouble();
  if (w / h > kHomeBannerImageAspect) {
    final cw = h * kHomeBannerImageAspect;
    return ui.Rect.fromLTWH((w - cw) / 2, 0, cw, h);
  }
  final ch = w / kHomeBannerImageAspect;
  return ui.Rect.fromLTWH(0, (h - ch) / 2, w, ch);
}

/// Расмни марказдан 2,8 : 1 кесиб, 1120×400 га келтиради ва JPEG қилади (сиқиш ишламаса — PNG). Хато — `null`.
Future<Uint8List?> cropHomeBannerImage(Uint8List source) async {
  try {
    final codec = await ui.instantiateImageCodec(source);
    final frame = await codec.getNextFrame();
    final img = frame.image;
    final src = homeBannerCropRect(img.width, img.height);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      img,
      src,
      ui.Rect.fromLTWH(0, 0, kHomeBannerImageWidth.toDouble(), kHomeBannerImageHeight.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    final out = await recorder.endRecording().toImage(kHomeBannerImageWidth, kHomeBannerImageHeight);
    final png = await out.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    out.dispose();
    if (png == null) return null;
    final pngBytes = png.buffer.asUint8List();
    try {
      final jpeg = await FlutterImageCompress.compressWithList(pngBytes, quality: 85, format: CompressFormat.jpeg);
      if (jpeg.isNotEmpty) return jpeg;
    } catch (e) {
      debugPrint('[HomeBannerImage] HOME_BANNER_JPEG_FAILED: $e');
    }
    return pngBytes;
  } catch (e) {
    debugPrint('[HomeBannerImage] HOME_BANNER_CROP_FAILED: $e');
    return null;
  }
}
