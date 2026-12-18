import 'dart:convert';
import 'dart:typed_data';

import 'package:ava_gurlan/core/utils/user_error.dart';
import 'package:ava_gurlan/features/tv_market/services/shop_photo_pipeline.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// «Тилла бозори» расм қувури (эга 2026-12-18): 3 ўлчам, ориентация, EXIF йўқ; сиқиш хатосида АСЛ файл юкланмайди
/// (барча бозорлар — аудит 1-хавф).

/// Камерадан келгандек JPEG: [w]×[h], EXIF'да Orientation, қурилма номи ва GPS.
Uint8List _cameraJpeg(int w, int h, {int orientation = 1}) {
  final image = img.Image(width: w, height: h);
  // Чап ярми қизил, ўнг ярми кўк — бурилишни текшириш учун.
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      image.setPixelRgb(x, y, x < w ~/ 2 ? 255 : 0, 0, x < w ~/ 2 ? 0 : 255);
    }
  }
  image.exif.imageIfd.orientation = orientation;
  image.exif.imageIfd['Make'] = 'AvaTestCamMake';
  image.exif.imageIfd['Model'] = 'AvaSecretModel';
  image.exif.gpsIfd.gpsLatitudeRef = 'N';
  image.exif.gpsIfd.gpsLatitude = 41.8443;
  image.exif.gpsIfd.gpsLongitudeRef = 'E';
  image.exif.gpsIfd.gpsLongitude = 60.3934;
  return img.encodeJpg(image, quality: 90);
}

bool _contains(Uint8List hay, String needle) {
  final n = ascii.encode(needle);
  outer:
  for (var i = 0; i + n.length <= hay.length; i++) {
    for (var j = 0; j < n.length; j++) {
      if (hay[i + j] != n[j]) continue outer;
    }
    return true;
  }
  return false;
}

/// JPEG'да APP1 «Exif\0\0» блоки борми (FF E1 .. 'Exif').
bool _hasExifApp1(Uint8List jpeg) {
  for (var i = 0; i + 10 < jpeg.length; i++) {
    if (jpeg[i] == 0xFF && jpeg[i + 1] == 0xE1 && jpeg[i + 4] == 0x45 && jpeg[i + 5] == 0x78 && jpeg[i + 6] == 0x69 && jpeg[i + 7] == 0x66) {
      return true;
    }
  }
  return false;
}

img.Image _decode(Uint8List b) => img.decodeJpg(b)!;

void main() {
  group('fitWithin — асл нисбат, катталаштирилмайди', () {
    test('узун томон чегарага тушади', () {
      expect(fitWithin(4000, 3000, 1600), (width: 1600, height: 1200));
      expect(fitWithin(3000, 4000, 960), (width: 720, height: 960));
      expect(fitWithin(1000, 1000, 320), (width: 320, height: 320));
    });
    test('кичик расм ўзгармайди; чегарада — ўзи', () {
      expect(fitWithin(300, 200, 1600), (width: 300, height: 200));
      expect(fitWithin(1600, 900, 1600), (width: 1600, height: 900));
    });
    test('жуда ингичка расм — ҳеч бир томон 0 эмас', () {
      expect(fitWithin(20000, 3, 320).height, 1);
    });
  });

  group('buildShopPhotoSizes', () {
    test('манба фикстураси ҳақиқатан EXIF ва GPS билан (тест ўзини алдамасин)', () {
      final src = _cameraJpeg(400, 300);
      expect(_hasExifApp1(src), isTrue);
      expect(_contains(src, 'AvaTestCamMake'), isTrue);
      expect(img.decodeJpg(src)!.exif.gpsIfd.hasGPSLatitude, isTrue);
    });

    test('3 ўлчам: 320 / 960 / 1600 узун томон, асл нисбат (4:3)', () {
      final s = buildShopPhotoSizes(_cameraJpeg(2000, 1500));
      final z = _decode(s.zoom), c = _decode(s.card), t = _decode(s.thumb);
      expect([z.width, z.height], [1600, 1200]);
      expect([c.width, c.height], [960, 720]);
      expect([t.width, t.height], [320, 240]);
      expect(s.thumb.length, lessThan(s.card.length));
      expect(s.card.length, lessThan(s.zoom.length));
    });

    test('EXIF бутунлай олиб ташланади (қурилма, GPS) — учала ўлчамда', () {
      final s = buildShopPhotoSizes(_cameraJpeg(1800, 1200));
      for (final b in [s.thumb, s.card, s.zoom]) {
        expect(_hasExifApp1(b), isFalse);
        expect(_contains(b, 'AvaTestCamMake'), isFalse);
        expect(_contains(b, 'AvaSecretModel'), isFalse);
        final d = _decode(b);
        expect(d.exif.isEmpty, isTrue);
        expect(d.exif.gpsIfd.hasGPSLatitude, isFalse);
      }
    });

    test('ориентация пиширилади: Orientation=6 (90°) — эни ва бўйи алмашади, белги қолмайди', () {
      final s = buildShopPhotoSizes(_cameraJpeg(1200, 600, orientation: 6));
      final z = _decode(s.zoom);
      expect([z.width, z.height], [600, 1200]);
      expect(z.exif.imageIfd.hasOrientation, isFalse);
      // 90° соат йўналишида: чап (қизил) ярми тепага чиқади.
      final top = z.getPixel(300, 50), bottom = z.getPixel(300, 1150);
      expect(top.r, greaterThan(200));
      expect(bottom.b, greaterThan(200));
    });

    test('кичик расм катталаштирилмайди (300×200 — учаласи ҳам ≤ асл)', () {
      final s = buildShopPhotoSizes(_cameraJpeg(300, 200));
      expect([_decode(s.zoom).width, _decode(s.card).width, _decode(s.thumb).width], [300, 300, 300]);
    });

    test('PNG ҳам қабул қилинади → JPEG', () {
      final png = img.encodePng(img.Image(width: 500, height: 500));
      final s = buildShopPhotoSizes(png);
      expect(img.findDecoderForData(s.card), isA<img.JpegDecoder>());
      expect(_decode(s.thumb).width, 320);
    });

    test('бузилган / бўш / жуда катта файл — ShopPhotoProcessException (асл файл қайтарилмайди)', () {
      expect(() => buildShopPhotoSizes(Uint8List(0)),
          throwsA(isA<ShopPhotoProcessException>().having((e) => e.code, 'code', 'PHOTO_EMPTY')));
      expect(() => buildShopPhotoSizes(Uint8List.fromList(utf8.encode('not an image at all'))),
          throwsA(isA<ShopPhotoProcessException>().having((e) => e.code, 'code', 'PHOTO_DECODE_FAILED')));
      expect(() => buildShopPhotoSizes(Uint8List(kShopPhotoMaxInputBytes + 1)),
          throwsA(isA<ShopPhotoProcessException>().having((e) => e.code, 'code', 'PHOTO_TOO_LARGE')));
    });

    test('хато фойдаланувчига — photo_process_failed (умумий «сақлаб бўлмади» эмас)', () {
      expect(userErrorKeyPure(const ShopPhotoProcessException('PHOTO_DECODE_FAILED'), fallbackKey: 'bizprod_err_generic'),
          'photo_process_failed');
    });
  });

  group('TvStorageService — сиқиш хатосида асл файл ЮКЛАНМАЙДИ (барча бозорлар)', () {
    final original = Uint8List.fromList(List.filled(64, 7));

    TvStorageService svc({
      required Future<List<int>> Function(Uint8List) compressor,
      required List<String> puts,
      Future<ShopPhotoSizes> Function(Uint8List)? buildSizes,
      Future<String> Function(String name, Uint8List bytes)? put,
    }) =>
        TvStorageService(
          authPhone: () => '+998901234567',
          compressor: compressor,
          readBytes: (_) async => original,
          buildSizes: buildSizes,
          putShopBytes: put ??
              (name, bytes) async {
                puts.add(name);
                return 'https://storage.test/$name';
              },
        );

    test('сиқувчи хато берди — ShopPhotoProcessException, Storage\'га ҳеч нарса ёзилмайди', () async {
      final puts = <String>[];
      final s = svc(compressor: (_) async => throw StateError('codec'), puts: puts);
      await expectLater(s.uploadShopPhotoFromPath(ownerPhone: '998901234567', path: 'a.jpg'),
          throwsA(isA<ShopPhotoProcessException>().having((e) => e.code, 'code', 'PHOTO_COMPRESS_FAILED')));
      expect(puts, isEmpty);
    });

    test('сиқувчи бўш натижа берди — ҳам хато (аввал асл байтлар юкланарди)', () async {
      final puts = <String>[];
      final s = svc(compressor: (_) async => const <int>[], puts: puts);
      await expectLater(s.compressShopPhoto(original), throwsA(isA<ShopPhotoProcessException>()));
      await expectLater(s.uploadShopPhotoFromPath(ownerPhone: '998901234567', path: 'a.jpg'),
          throwsA(isA<ShopPhotoProcessException>()));
      expect(puts, isEmpty);
    });

    test('муваффақият — сиқилган байтлар битта файл бўлиб юкланади (бошқа бозорлар ўлчами ўзгармаган)', () async {
      final puts = <String>[];
      Uint8List? uploaded;
      final s = svc(
        compressor: (_) async => [1, 2, 3],
        puts: puts,
        put: (name, bytes) async {
          puts.add(name);
          uploaded = bytes;
          return 'https://storage.test/$name';
        },
      );
      final url = await s.uploadShopPhotoFromPath(ownerPhone: '998901234567', path: 'a.jpg');
      expect(puts, hasLength(1));
      expect(puts.single, matches(RegExp(r'^item_\d+_[0-9a-f]{8}\.jpg$')));
      expect(uploaded, [1, 2, 3]);
      expect(url, 'https://storage.test/${puts.single}');
    });

    test('тилла: 3 ўлчам — учта файл _t/_m/_z, URL\'лар тартибда; EXIF\'сиз', () async {
      final puts = <String, Uint8List>{};
      final s = TvStorageService(
        authPhone: () => '+998901234567',
        readBytes: (_) async => _cameraJpeg(1700, 1000),
        buildSizes: (b) async => buildShopPhotoSizes(b),
        putShopBytes: (name, bytes) async {
          puts[name] = bytes;
          return 'https://storage.test/$name';
        },
      );
      final set = await s.uploadShopPhotoSetFromPath(ownerPhone: '998901234567', path: 'a.jpg');
      expect(puts, hasLength(3));
      expect(set.thumb, endsWith('_t.jpg'));
      expect(set.card, endsWith('_m.jpg'));
      expect(set.zoom, endsWith('_z.jpg'));
      final base = set.card.substring(0, set.card.length - '_m.jpg'.length);
      expect(set.thumb, '${base}_t.jpg');
      for (final b in puts.values) {
        expect(_hasExifApp1(b), isFalse);
      }
      expect(_decode(puts[set.zoom.split('/').last]!).width, 1600);
      expect(_decode(puts[set.card.split('/').last]!).width, 960);
      expect(_decode(puts[set.thumb.split('/').last]!).width, 320);
    });

    test('тилла: қувур хатоси (бузилган файл) — БИРОР файл юкланмайди', () async {
      final puts = <String>[];
      final s = TvStorageService(
        authPhone: () => '+998901234567',
        readBytes: (_) async => Uint8List.fromList(utf8.encode('broken')),
        buildSizes: (b) async => buildShopPhotoSizes(b),
        putShopBytes: (name, bytes) async {
          puts.add(name);
          return 'u';
        },
      );
      await expectLater(s.uploadShopPhotoSetFromPath(ownerPhone: '998901234567', path: 'a.jpg'),
          throwsA(isA<ShopPhotoProcessException>()));
      expect(puts, isEmpty);
    });
  });
}
