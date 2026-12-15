import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:ava_gurlan/core/utils/idempotent_create.dart';
import 'package:ava_gurlan/core/utils/user_error.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';

/// Тезлик аудити 2026-12-15, C: такрорсиз яратиш (ID форма очилганда, `set` + таймаут, қайта уринишда текширув).
void main() {
  FirebaseException fs(String code) => FirebaseException(plugin: 'cloud_firestore', code: code);

  group('newFirestoreAutoId', () {
    test('20 белги, фақат ҳарф/рақам (`collection.doc().id` шакли), такрорланмайди', () {
      final ids = {for (var i = 0; i < 2000; i++) newFirestoreAutoId()};
      expect(ids.length, 2000);
      for (final id in ids.take(50)) {
        expect(id, matches(RegExp(r'^[A-Za-z0-9]{20}$')));
      }
      expect(newFirestoreAutoId(Random(7)), newFirestoreAutoId(Random(7)), reason: 'тасодиф манбаи берилса — детерминистик');
    });
  });

  group('IdempotentCreator', () {
    test('биринчи уриниш: текширувсиз (ортиқча ўқиш йўқ) битта ёзув', () async {
      final c = IdempotentCreator();
      var writes = 0, checks = 0;
      final wrote = await c.create(
        id: 'id1',
        write: () async => writes++,
        check: () async {
          checks++;
          return CreateCheck.missing;
        },
      );
      expect((wrote, writes, checks), (true, 1, 0));
    });

    test('таймаутдан кейин қайта уриниш: ҳужжат бор ва ўзиники — иккинчи ёзув ЮБОРИЛМАЙДИ, ID ўша', () async {
      final c = IdempotentCreator(timeout: const Duration(milliseconds: 20));
      final writtenIds = <String>[];
      final checkedIds = <String>[];
      final server = <String>{};
      // 1-уриниш: ёзув SDK навбатида «осилиб» қолади (жавоб йўқ), кейин барибир серверга етиб боради.
      final stuck = Completer<void>();
      await expectLater(
        c.create(
          id: 'item42',
          write: () {
            writtenIds.add('item42');
            return stuck.future;
          },
          check: () async => CreateCheck.missing,
        ),
        throwsA(isA<TimeoutException>()),
      );
      server.add('item42'); // кечикиб етиб келди
      final wrote = await c.create(
        id: 'item42',
        write: () async => writtenIds.add('item42'),
        check: () async {
          checkedIds.add('item42');
          return server.contains('item42') ? CreateCheck.mine : CreateCheck.missing;
        },
      );
      expect(wrote, isFalse);
      expect(writtenIds, ['item42'], reason: 'битта ёзув — такрорий ҳужжат йўқ');
      expect(checkedIds, ['item42'], reason: 'қайта уринишда ўша ID текширилди');
    });

    test('қайта уриниш: ҳужжат йўқ — ўша ID билан қайта ёзилади', () async {
      final c = IdempotentCreator();
      final writtenIds = <String>[];
      await expectLater(
        c.create(id: 'x1', write: () async => throw fs('unavailable'), check: () async => CreateCheck.missing),
        throwsA(isA<FirebaseException>()),
      );
      final wrote = await c.create(
        id: 'x1',
        write: () async => writtenIds.add('x1'),
        check: () async => CreateCheck.missing,
      );
      expect(wrote, isTrue);
      expect(writtenIds, ['x1']);
    });

    test('таймаут фойдаланувчига тушунарли матн беради (err_timeout, уч тилда)', () async {
      final c = IdempotentCreator(timeout: const Duration(milliseconds: 10));
      Object? error;
      try {
        await c.create(id: 'slow', write: () => Completer<void>().future, check: () async => CreateCheck.missing);
      } catch (e) {
        error = e;
      }
      expect(error, isA<TimeoutException>());
      expect(userErrorKeyPure(error!, fallbackKey: 'bizprod_err_generic'), 'err_timeout');
      for (final lang in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = jsonDecode(File('assets/lang/$lang.json').readAsStringSync()) as Map<String, dynamic>;
        expect((m['err_timeout'] as String?)?.isNotEmpty, isTrue, reason: lang);
      }
    });

    test('қайта уринишдаги текширув ҳам таймаут билан', () async {
      final c = IdempotentCreator(timeout: const Duration(milliseconds: 10));
      await expectLater(
        c.create(id: 'a', write: () => Completer<void>().future, check: () async => CreateCheck.missing),
        throwsA(isA<TimeoutException>()),
      );
      var writes = 0;
      await expectLater(
        c.create(id: 'a', write: () async => writes++, check: () => Completer<CreateCheck>().future),
        throwsA(isA<TimeoutException>()),
      );
      expect(writes, 0, reason: 'текширув тугамаса — ёзилмайди');
    });

    test('бўш ID — хато', () {
      expect(
        () => IdempotentCreator().create(id: '', write: () async {}, check: () async => CreateCheck.missing),
        throwsArgumentError,
      );
    });
  });

  group('текширув натижаси', () {
    test('йўқ → missing; бор ва ўзиники → mine; бошқаники → CREATE_ID_TAKEN', () {
      bool mine(Map<String, dynamic> d) => d['ownerPhone'] == '998901111111';
      expect(createCheckOf(exists: false, isMine: mine), CreateCheck.missing);
      expect(createCheckOf(exists: true, data: {'ownerPhone': '998901111111'}, isMine: mine), CreateCheck.mine);
      expect(
        () => createCheckOf(exists: true, data: {'ownerPhone': '998909999999'}, isMine: mine),
        throwsA(isA<StateError>().having((e) => e.message, 'message', 'CREATE_ID_TAKEN')),
      );
    });

    test('ўқиш рад этилди (wholesale_products: йўқ ҳужжат) — фақат permission-denied', () {
      expect(createReadDenied(fs('permission-denied')), isTrue);
      expect(createReadDenied(fs('unavailable')), isFalse);
      expect(createReadDenied(TimeoutException('x')), isFalse);
    });

    test('АНИҚ рад ва НОМАЪЛУМ натижа ажратилади (файл ўчириш шунга боғлиқ)', () {
      expect(isDefiniteWriteRejection(fs('permission-denied')), isTrue);
      expect(isDefiniteWriteRejection(fs('invalid-argument')), isTrue);
      expect(
        isDefiniteWriteRejection(FirebaseFunctionsException(code: 'failed-precondition', message: 'insufficient_balance')),
        isTrue,
      );
      expect(isDefiniteWriteRejection(fs('unavailable')), isFalse);
      expect(isDefiniteWriteRejection(FirebaseFunctionsException(code: 'deadline-exceeded', message: 'x')), isFalse);
      expect(isDefiniteWriteRejection(FirebaseFunctionsException(code: 'internal', message: 'x')), isFalse);
      expect(isDefiniteWriteRejection(TimeoutException('x')), isFalse);
      expect(isDefiniteWriteRejection(StateError('x')), isFalse);
    });
  });

  test('репозиторийлар ID берилса `set` + IdempotentCreator ишлатади (аввалги `.add()` фақат ID бўш бўлса)', () {
    final shop = File('lib/features/tv_market/repositories/tv_shop_repository.dart').readAsStringSync();
    final create = shop.substring(shop.indexOf('Future<String> createItem('));
    expect(create.contains('_creator.create('), isTrue);
    // Махфийлик 2-қисм (эга 2026-12-15): ҳужжат `createItemData` (toMap + ownerUid) — шу `set` қилинади.
    expect(create.contains('createItemData(item'), isTrue);
    expect(create.contains('ref.set(data)'), isTrue);

    final ws = File('lib/features/wholesale/repositories/wholesale_products_repository.dart').readAsStringSync();
    final wsCreate = ws.substring(ws.indexOf('Future<String> create(WholesaleProduct'));
    expect(wsCreate.contains('deniedMeansMissing: true'), isTrue, reason: 'rules йўқ ҳужжатни ўқишни рад этади');

    final rest = File('lib/features/restaurants/data/restaurants_repository.dart').readAsStringSync();
    expect(rest.contains('_menuItemCreator.create('), isTrue);

    final pub = File('lib/features/tv_market/screens/tv_publish_screen.dart').readAsStringSync();
    expect(pub.contains(".collection('tv_clips')\n          .add("), isFalse);
    expect(pub.contains('_clipCreator.create('), isTrue);
  });
}
