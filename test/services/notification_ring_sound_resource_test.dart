// Қўнғироқ овози ресурси (эга 2026-12-18, APK ҳажми): `incoming_ring.wav` (498 420 B) → `incoming_ring.ogg`
// (Ogg Vorbis, ўша 22 050 Гц стерео, 5,65 с). Android ресурсни НОМ бўйича топади (`raw/incoming_ring`:
// `RawResourceAndroidNotificationSound('incoming_ring')`, сервер FCM `sound: 'incoming_ring'`) — кенгайтма аҳамиятсиз.
// Бу тест: ресурс БИТТА (иккита бир номли файл aapt'да хато), формати OGG, ҳажми кичик, код номи ўзгармаган.
//
//   flutter test test/services/notification_ring_sound_resource_test.dart

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const raw = 'android/app/src/main/res/raw';

  test('raw/incoming_ring — битта OGG файл (WAV йўқ), Ogg сарлавҳаси, ≤ 120 КБ', () {
    final same = Directory(raw)
        .listSync()
        .whereType<File>()
        .where((f) => f.uri.pathSegments.last.startsWith('incoming_ring.'))
        .map((f) => f.uri.pathSegments.last)
        .toList();
    expect(same, ['incoming_ring.ogg']);
    final bytes = File('$raw/incoming_ring.ogg').readAsBytesSync();
    expect(String.fromCharCodes(bytes.take(4)), 'OggS');
    // Vorbis оқими (Opus эмас — Android 5+ бўлмаган қурилмалар ҳам ўқийди).
    expect(String.fromCharCodes(bytes.take(64)).contains('vorbis'), isTrue);
    expect(bytes.length, lessThan(120 * 1024));
  });

  test('код ресурсни ўша ном билан чақиради', () {
    final src = File('lib/services/notification_delivery.dart').readAsStringSync();
    expect(src.contains("RawResourceAndroidNotificationSound('incoming_ring')"), isTrue);
    expect(src.contains('incoming_ring.wav'), isFalse);
  });
}
