import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/utils/photo_upload_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

/// Тезлик аудити 2026-12-15, B: расм танлаш аргументлари ва умумий юклаш навбати.
class _FakeUploader {
  final started = <String>[];
  final calls = <String, int>{};
  final pending = <String, Completer<String>>{};
  int running = 0;
  int maxRunning = 0;

  /// Йўл → шу чақирувда хато (бир марта).
  final failOnce = <String>{};

  Future<String> call(String path) async {
    started.add(path);
    calls[path] = (calls[path] ?? 0) + 1;
    running++;
    if (running > maxRunning) maxRunning = running;
    final c = Completer<String>();
    pending[path] = c;
    try {
      return await c.future;
    } finally {
      running--;
    }
  }

  void finish(String path) {
    final c = pending.remove(path)!;
    if (failOnce.remove(path)) {
      c.completeError(StateError('network $path'));
    } else {
      c.complete('https://cdn/$path');
    }
  }
}

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('расм танлаш аргументлари', () {
    test('limit: 2 дан кичик бўлса — чекловсиз (плагин limit<2 ни рад этади)', () {
      expect(photoPickLimit(0), isNull);
      expect(photoPickLimit(1), isNull);
      expect(photoPickLimit(2), 2);
      expect(photoPickLimit(7), 7);
      expect(kPhotoPickMaxSide, 1600);
    });

    test('pickGalleryPhotos: 1600×1600, сифат ва limit узатилади; ортиғи кесилади', () async {
      final args = <Map<String, Object?>>[];
      Future<List<XFile>> fake({double? maxWidth, double? maxHeight, int? imageQuality, int? limit}) async {
        args.add({'w': maxWidth, 'h': maxHeight, 'q': imageQuality, 'limit': limit});
        return [for (var i = 0; i < 9; i++) XFile('p$i.jpg')];
      }

      final five = await pickGalleryPhotos(room: 5, imageQuality: 88, pick: fake);
      expect(five.map((f) => f.path), ['p0.jpg', 'p1.jpg', 'p2.jpg', 'p3.jpg', 'p4.jpg']);
      expect(args.single, {'w': 1600.0, 'h': 1600.0, 'q': 88, 'limit': 5});

      final one = await pickGalleryPhotos(room: 1, imageQuality: 85, pick: fake);
      expect(one.length, 1, reason: '1 та жой — биттаси олинади');
      expect(args.last['limit'], isNull, reason: 'limit: 1 плагинда ArgumentError берарди');

      expect(await pickGalleryPhotos(room: 0, imageQuality: 85, pick: fake), isEmpty);
      expect(args.length, 2, reason: 'жой йўқ — танлагич очилмайди');
    });

    test('ҳамма формалар умумий танлагични ишлатади (limit: room тўғридан-тўғри берилмайди)', () {
      for (final f in [
        'lib/features/business_map/screens/business_product_form_screen.dart',
        'lib/features/realty/screens/add_realty_listing_screen.dart',
        'lib/features/wholesale/screens/wholesale_product_form_screen.dart',
        'lib/features/tv_market/screens/tv_publish_screen.dart',
        'lib/features/tv_market/screens/tv_shop_item_photos_screen.dart',
      ]) {
        final src = File(f).readAsStringSync();
        expect(src.contains('pickGalleryPhotos('), isTrue, reason: f);
        expect(src.contains('pickMultiImage('), isFalse, reason: f);
      }
      for (final f in [
        'lib/features/wholesale/screens/wholesale_product_form_screen.dart',
        'lib/features/restaurants/merchant/menu_item_form_screen.dart',
      ]) {
        final src = File(f).readAsStringSync();
        final call = src.substring(src.indexOf('pickImage('));
        expect(call.substring(0, call.indexOf(')')).contains('maxHeight: kPhotoPickMaxSide'), isTrue, reason: f);
      }
    });

    test('превьюлар катак ўлчамида декод қилинади (cacheWidth)', () {
      for (final f in [
        'lib/features/business_map/screens/business_product_form_screen.dart',
        'lib/features/realty/screens/add_realty_listing_screen.dart',
        'lib/features/tv_market/screens/tv_publish_screen.dart',
        'lib/features/tv_market/screens/tv_shop_item_photos_screen.dart',
        'lib/features/wholesale/widgets/wholesale_xfile_image.dart',
        'lib/features/restaurants/merchant/menu_item_form_screen.dart',
      ]) {
        expect(File(f).readAsStringSync().contains('cacheWidth: '), isTrue, reason: f);
      }
    });
  });

  group('PhotoUploadQueue', () {
    test('бир вақтда 3 та юкланади; прогресс 2/5', () async {
      final up = _FakeUploader();
      var changes = 0;
      final q = PhotoUploadQueue(upload: up.call, onChanged: () => changes++);
      final paths = ['a', 'b', 'c', 'd', 'e'];
      q.start(paths);
      await _settle();
      expect(up.started, ['a', 'b', 'c'], reason: 'қолган 2 таси навбатда');
      expect(q.isUploading(paths), isTrue);
      expect(q.progress(paths), (done: 0, total: 5));

      up.finish('a');
      up.finish('b');
      await _settle();
      expect(q.progress(paths), (done: 2, total: 5));
      expect(up.started, ['a', 'b', 'c', 'd', 'e']);
      expect(up.maxRunning, 3);
      expect(changes, greaterThan(0));

      for (final p in ['c', 'd', 'e']) {
        up.finish(p);
      }
      expect(await q.urlsFor(paths), [for (final p in paths) 'https://cdn/$p']);
      expect(q.isUploading(paths), isFalse);
      expect(up.maxRunning, 3);
    });

    test('сақлаш тугамаганларини кутади, тайёрларини қайта юкламайди; тартиб сақланади', () async {
      final up = _FakeUploader();
      final q = PhotoUploadQueue(upload: up.call);
      q.start(['a', 'b']);
      await _settle();
      up.finish('b');
      await _settle();
      final f = q.urlsFor(['b', 'a', 'c']);
      await _settle();
      up.finish('a');
      up.finish('c');
      expect(await f, ['https://cdn/b', 'https://cdn/a', 'https://cdn/c']);
      expect(up.calls, {'a': 1, 'b': 1, 'c': 1});
    });

    test('ярим йиқилса: юкланганлари сақланади, қайта уриниш фақат йиқилганини юклайди', () async {
      final up = _FakeUploader()..failOnce.add('b');
      final deleted = <String>[];
      final q = PhotoUploadQueue(upload: up.call, delete: (u) async => deleted.add(u));
      final paths = ['a', 'b', 'c'];
      final first = q.urlsFor(paths);
      await _settle();
      for (final p in paths) {
        up.finish(p);
      }
      await expectLater(first, throwsA(isA<StateError>()));
      expect(q.urlOf('a'), 'https://cdn/a');
      expect(q.urlOf('b'), isNull);
      expect(q.urlOf('c'), 'https://cdn/c');
      expect(deleted, isEmpty, reason: 'аввал (Кўчмас мулк) юкланганлари ўчириб юбориларди');

      final retry = q.urlsFor(paths);
      await _settle();
      up.finish('b');
      expect(await retry, ['https://cdn/a', 'https://cdn/b', 'https://cdn/c']);
      expect(up.calls, {'a': 1, 'b': 2, 'c': 1}, reason: 'фақат йиқилгани қайта юкланди');
    });

    test('close: ёзувга юборилмаганлари ўчади, юборилганлари (commit) — ҲЕЧ ҚАЧОН', () async {
      final up = _FakeUploader();
      final deleted = <String>[];
      final q = PhotoUploadQueue(upload: up.call, delete: (u) async => deleted.add(u));
      final f = q.urlsFor(['a', 'b', 'c']);
      await _settle();
      for (final p in ['a', 'b', 'c']) {
        up.finish(p);
      }
      final urls = await f;
      q.commit([urls[0], urls[2]]);
      await q.close();
      expect(deleted, ['https://cdn/b']);
      expect(q.isClosed, isTrue);
    });

    test('close: ҳали юкланаётгани тугагач ўчади; навбатдагиси умуман юкланмайди', () async {
      final up = _FakeUploader();
      final deleted = <String>[];
      final q = PhotoUploadQueue(upload: up.call, delete: (u) async => deleted.add(u), maxParallel: 1);
      q.start(['a', 'b']);
      await _settle();
      await q.close();
      expect(deleted, isEmpty);
      up.finish('a');
      await _settle();
      expect(deleted, ['https://cdn/a'], reason: 'форма ёпилгандан кейин юкланган — эгасиз қолмасин');
      expect(up.started, ['a'], reason: 'навбатдаги b бошланмайди');
    });

    test('discardAll (сервер аниқ рад этди): ҳаммаси ўчади, кейинги уриниш қайта юклайди', () async {
      final up = _FakeUploader();
      final deleted = <String>[];
      final q = PhotoUploadQueue(upload: up.call, delete: (u) async => deleted.add(u));
      final f = q.urlsFor(['a']);
      await _settle();
      up.finish('a');
      q.commit(await f);
      await q.discardAll();
      expect(deleted, ['https://cdn/a']);
      final again = q.urlsFor(['a']);
      await _settle();
      up.finish('a');
      expect(await again, ['https://cdn/a']);
      expect(up.calls['a'], 2);
    });

    test('орқа фондаги хато кутилмаса ҳам «ушланмаган хато» бўлмайди', () async {
      final up = _FakeUploader()..failOnce.add('a');
      final q = PhotoUploadQueue(upload: up.call);
      q.start(['a']);
      await _settle();
      up.finish('a');
      await _settle();
      expect(q.urlOf('a'), isNull);
      expect(q.isUploading(['a']), isFalse);
    });
  });

  test('прогресс матни уч тилда бор ({done}/{total})', () {
    for (final lang in ['uz_Cyrl', 'uz_Latn', 'ru']) {
      final m = jsonDecode(File('assets/lang/$lang.json').readAsStringSync()) as Map<String, dynamic>;
      final s = m['photos_upload_progress'] as String?;
      expect(s, isNotNull, reason: lang);
      expect(s!.contains('{done}') && s.contains('{total}'), isTrue, reason: lang);
    }
  });
}
