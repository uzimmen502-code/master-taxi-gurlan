// Android манифест рухсатлари (эга 2026-12-18: «видео олишда микрофон керак бўлмаса олиб ташла»).
// RECORD_AUDIO фақат бизнинг манифестдан келарди (APK 148 manifest-merger report: main/AndroidManifest.xml:19);
// видео тизим камера иловаси орқали (image_picker ACTION_VIDEO_CAPTURE) — овозни камера иловаси ёзади.
//
//   flutter test test/core/android_manifest_permissions_test.dart

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
  final tags = RegExp(r'<uses-permission[^>]*>', dotAll: true).allMatches(manifest).map((m) => m.group(0)!).toList();

  List<String> tagsFor(String perm) => tags.where((t) => t.contains('"android.permission.$perm"')).toList();

  test('RECORD_AUDIO — фақат tools:node="remove" билан (сўралмайди, кутубхонадан ҳам тушмайди)', () {
    final mic = tagsFor('RECORD_AUDIO');
    expect(mic, hasLength(1));
    expect(mic.single.contains('tools:node="remove"'), isTrue);
  });

  test('иловада овоз ёзиш коди йўқ (image_picker pickVideo — тизим камераси)', () {
    final hits = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final s = f.readAsStringSync();
      for (final bad in ['RECORD_AUDIO', 'AudioRecord', 'MediaRecorder', 'CameraController', 'speech_to_text', 'package:record/']) {
        if (s.contains(bad)) hits.add('${f.path}: $bad');
      }
    }
    expect(hits, isEmpty);
  });

  test('бошқа керакли рухсатлар ўзгармаган (чегара)', () {
    for (final p in ['ACCESS_FINE_LOCATION', 'POST_NOTIFICATIONS', 'VIBRATE', 'INTERNET']) {
      expect(tagsFor(p).where((t) => !t.contains('tools:node="remove"')), hasLength(1), reason: p);
    }
  });
}
