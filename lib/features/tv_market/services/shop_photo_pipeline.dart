import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, debugPrint;
import 'package:image/image.dart' as img;

import '../../../core/utils/user_error.dart' show UserFacingError;

/// Маҳсулот расми қувури — «Тилла бозори» (эга 2026-12-18, топшириқ §5.3): ҳар расмдан 3 ўлчам —
/// кичик (рўйхат, 320), карточка (960, `photoUrls`) ва катталаштириш (1600) — асл нисбат сақланади, кичик расм
/// катталаштирилмайди, ориентация «пиширилади» (EXIF Orientation бўйича буриб), EXIF (GPS, қурилма, вақт) БУТУНЛАЙ
/// олиб ташланади. JPEG (`image` пакети WebP ёза олмайди). Соф Dart — тестда исботланади; телефонда алоҳида изолятда
/// ([buildShopPhotoSizesAsync]), UI қотмайди.
///
/// Хато бўлса (бузилган/ўқилмайдиган файл, ўлчамдан катта) — [ShopPhotoProcessException]: чақирувчи асл файлни
/// ЮКЛАМАЙДИ (аудит 2026-12-18 1-хавф: аввал сиқиш хатосида асл файл EXIF/GPS билан юкланарди).

/// Узун томон (px).
const int kShopPhotoThumbSide = 320;
const int kShopPhotoCardSide = 960;
const int kShopPhotoZoomSide = 1600;

/// JPEG сифати: катта/карточка — 85, кичик — 78 (рўйхатда кичик кўринади, ҳажм муҳим).
const int kShopPhotoQuality = 85;
const int kShopPhotoThumbQuality = 78;

/// Кириш файли чегараси (танлагич 1600 px гача кичрайтиради; 25 MB — ҳимоя).
const int kShopPhotoMaxInputBytes = 25 * 1024 * 1024;

/// Чиқиш файли чегараси — storage.rules `tv_shop/`: `< 8 MB`.
const int kShopPhotoMaxOutputBytes = 8 * 1024 * 1024;

/// Қувур хатоси. [code] — диагностика (лог, 25-банд); фойдаланувчига — `photo_process_failed` матни
/// ([userErrorMessage] уни ўзи танийди — барча формаларда умумий «сақлаб бўлмади» ўрнига).
class ShopPhotoProcessException implements Exception, UserFacingError {
  const ShopPhotoProcessException(this.code);

  /// `PHOTO_EMPTY` · `PHOTO_TOO_LARGE` · `PHOTO_DECODE_FAILED` · `PHOTO_ENCODE_FAILED` · `PHOTO_COMPRESS_FAILED`.
  final String code;

  @override
  String get userMessageKey => 'photo_process_failed';

  @override
  String toString() => 'ShopPhotoProcessException($code)';
}

/// Бир расмнинг 3 ўлчами (JPEG байтлари, EXIF'сиз).
class ShopPhotoSizes {
  const ShopPhotoSizes({required this.thumb, required this.card, required this.zoom});

  final Uint8List thumb;
  final Uint8List card;
  final Uint8List zoom;
}

/// Асл нисбатда узун томони [side] дан ошмайдиган ўлчам (кичик расм ўзгармайди).
({int width, int height}) fitWithin(int width, int height, int side) {
  final long = math.max(width, height);
  if (long <= side || long <= 0) return (width: width, height: height);
  final scale = side / long;
  return (
    width: math.max(1, (width * scale).round()),
    height: math.max(1, (height * scale).round()),
  );
}

img.Image _resized(img.Image src, int side) {
  final t = fitWithin(src.width, src.height, side);
  if (t.width == src.width && t.height == src.height) return img.Image.from(src);
  return img.copyResize(src, width: t.width, height: t.height, interpolation: img.Interpolation.average);
}

Uint8List _encode(img.Image image, int quality) {
  // EXIF ўчирилади: `encodeJpg` `image.exif` бўш бўлмаса APP1 блокини ёзади (GPS ҳам), `bakeOrientation` эса
  // Orientation'дан бошқа барча EXIF'ни сақлайди.
  image.exif = img.ExifData();
  image.textData = null;
  final Uint8List out;
  try {
    out = img.encodeJpg(image, quality: quality);
  } catch (_) {
    throw const ShopPhotoProcessException('PHOTO_ENCODE_FAILED');
  }
  if (out.isEmpty || out.length >= kShopPhotoMaxOutputBytes) {
    throw const ShopPhotoProcessException('PHOTO_ENCODE_FAILED');
  }
  return out;
}

/// Соф ва синхрон (изолятда чақирилади): ўқиш → ориентация → 1600 → 960 → 320, ҳар бири EXIF'сиз JPEG.
ShopPhotoSizes buildShopPhotoSizes(Uint8List src) {
  if (src.isEmpty) throw const ShopPhotoProcessException('PHOTO_EMPTY');
  if (src.length > kShopPhotoMaxInputBytes) throw const ShopPhotoProcessException('PHOTO_TOO_LARGE');
  img.Image? decoded;
  try {
    decoded = img.decodeImage(src);
  } catch (_) {
    decoded = null;
  }
  if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
    throw const ShopPhotoProcessException('PHOTO_DECODE_FAILED');
  }
  final upright = img.bakeOrientation(decoded);
  // Кетма-кет кичрайтириш: ҳар кейинги ўлчам олдингисидан (тезроқ, сифат етарли).
  final zoom = _resized(upright, kShopPhotoZoomSide);
  final card = _resized(zoom, kShopPhotoCardSide);
  final thumb = _resized(card, kShopPhotoThumbSide);
  return ShopPhotoSizes(
    zoom: _encode(zoom, kShopPhotoQuality),
    card: _encode(card, kShopPhotoQuality),
    thumb: _encode(thumb, kShopPhotoThumbQuality),
  );
}

/// Битта ўлчам (эга 2026-12-22, админ — супермаркет гуруҳи расми): узун томони ≤ [side] (кичик расм
/// катталаштирилмайди), ориентация пиширилади, EXIF'сиз JPEG ([quality]). Хато — [ShopPhotoProcessException].
Uint8List buildSinglePhotoJpeg(Uint8List src, {int side = 800, int quality = 80}) {
  if (src.isEmpty) throw const ShopPhotoProcessException('PHOTO_EMPTY');
  if (src.length > kShopPhotoMaxInputBytes) throw const ShopPhotoProcessException('PHOTO_TOO_LARGE');
  img.Image? decoded;
  try {
    decoded = img.decodeImage(src);
  } catch (_) {
    decoded = null;
  }
  if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
    throw const ShopPhotoProcessException('PHOTO_DECODE_FAILED');
  }
  return _encode(_resized(img.bakeOrientation(decoded), side), quality);
}

ShopPhotoSizes _buildInIsolate(Uint8List src) => buildShopPhotoSizes(src);

/// [buildShopPhotoSizes] алоҳида изолятда (вебда — асосий оқимда). Хато — [ShopPhotoProcessException].
Future<ShopPhotoSizes> buildShopPhotoSizesAsync(Uint8List src) async {
  try {
    return await compute(_buildInIsolate, src);
  } on ShopPhotoProcessException {
    rethrow;
  } catch (e) {
    // Изолят хатоси бошқа турга ўралиб келса ҳам — асл файл юкланмайди.
    debugPrint('[ShopPhoto] PHOTO_PROCESS_FAILED: ${e.runtimeType}');
    throw const ShopPhotoProcessException('PHOTO_DECODE_FAILED');
  }
}
