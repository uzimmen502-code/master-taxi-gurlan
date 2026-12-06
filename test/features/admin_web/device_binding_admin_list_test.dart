// Admin «Қурилмалар» (ega 2026-12-06): `device_bindings` Firestore `list` o'rniga
// `adminListDeviceBindings` callable; to'liq hash ko'rsatilmaydi (faqat keyPrefix), eski format
// qatorlarida amallar o'chiq, «Кўп қурилмали» — telefon bo'yicha.
import 'dart:io';

import 'package:ava_gurlan/features/admin_web/services/device_binding_admin_service.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeResult<T> extends Fake implements HttpsCallableResult<T> {
  _FakeResult(this._data);
  final Object? _data;
  @override
  T get data => _data as T;
}

class _FakeCallable extends Fake implements HttpsCallable {
  _FakeCallable(this.name, this.fns);
  final String name;
  final _FakeFunctions fns;

  @override
  Future<HttpsCallableResult<T>> call<T>([dynamic parameters]) async {
    fns.calls.add((name, Map<String, dynamic>.from(parameters as Map)));
    return _FakeResult<T>(fns.reply);
  }
}

class _FakeFunctions extends Fake implements FirebaseFunctions {
  final calls = <(String, Map<String, dynamic>)>[];
  Object? reply = const {'items': [], 'total': 0, 'legacyCount': 0};

  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) => _FakeCallable(name, this);
}

final _hash = 'a' * 64;

Map<String, Object?> _row({
  String? ref,
  String keyPrefix = 'aaaaaaaa',
  bool legacy = false,
  String phone = '998901112233',
  int? updatedAtMs,
  int? lastSeenAtMs,
  int? firstRegisteredAtMs,
}) =>
    {
      'ref': ref ?? _hash,
      'keyPrefix': keyPrefix,
      'legacy': legacy,
      'phone': phone,
      'verifiedMethod': 'sms',
      'platform': 'android',
      'label': 'Samsung A52',
      'isBlocked': false,
      'failedAttempts': 0,
      'firstRegisteredAtMs': firstRegisteredAtMs,
      'lastSeenAtMs': lastSeenAtMs,
      'updatedAtMs': updatedAtMs,
    };

void main() {
  group('listBindings — so\'rov', () {
    test('callable nomi, limit (1..300) va telefon', () async {
      final fns = _FakeFunctions();
      final svc = DeviceBindingAdminService(functions: fns);
      await svc.listBindings();
      await svc.listBindings(limit: 1000, phone: ' 998901112233 ');
      await svc.listBindings(limit: 0, phone: '  ');
      expect(fns.calls.map((c) => c.$1).toSet(), {'adminListDeviceBindings'});
      expect(fns.calls[0].$2, {'limit': 300});
      expect(fns.calls[1].$2, {'limit': 300, 'phone': '998901112233'});
      expect(fns.calls[2].$2, {'limit': 1});
    });

    test('server xatosi chaqiruvchiga o\'tadi (ekran ko\'rsatadi)', () async {
      final svc = DeviceBindingAdminService(functions: _ThrowingFunctions());
      expect(svc.listBindings(), throwsA(isA<FirebaseFunctionsException>()));
    });
  });

  group('javobni o\'qish', () {
    test('to\'liq qator', () async {
      final fns = _FakeFunctions()
        ..reply = {
          'items': [
            {
              ..._row(updatedAtMs: 3000, lastSeenAtMs: 2000, firstRegisteredAtMs: 1000),
              'isBlocked': true,
              'failedAttempts': 4,
            },
          ],
          'total': 7,
          'legacyCount': 2,
        };
      final page = await DeviceBindingAdminService(functions: fns).listBindings();
      expect(page.total, 7);
      expect(page.legacyCount, 2);
      final it = page.items.single;
      expect(it.ref, _hash);
      expect(it.keyPrefix, 'aaaaaaaa');
      expect(it.phone, '998901112233');
      expect(it.verifiedMethod, 'sms');
      expect(it.platform, 'android');
      expect(it.label, 'Samsung A52');
      expect(it.isBlocked, isTrue);
      expect(it.failedAttempts, 4);
      expect(it.firstRegisteredAtMs, 1000);
      expect(it.lastSeenAtMs, 2000);
      expect(it.updatedAtMs, 3000);
      expect(it.actionable, isTrue);
    });

    test('eski format: ref bo\'sh yoki legacy — amallar o\'chiq', () {
      expect(AdminDeviceBindingItem.fromMap(_row(ref: '', legacy: true)).actionable, isFalse);
      expect(AdminDeviceBindingItem.fromMap(_row(ref: '')).actionable, isFalse);
      expect(AdminDeviceBindingItem.fromMap(_row(legacy: true)).actionable, isFalse);
    });

    test('yetishmagan maydonlar, Map bo\'lmagan qatorlar, total yo\'q', () {
      final page = AdminDeviceBindingsPage.fromMap({
        'items': [
          {'ref': _hash, 'keyPrefix': 'aaaaaaaa'},
          'junk',
          null,
        ],
      });
      expect(page.items.length, 1);
      expect(page.total, 1);
      expect(page.legacyCount, 0);
      final it = page.items.single;
      expect(it.phone, '');
      expect(it.isBlocked, isFalse);
      expect(it.failedAttempts, 0);
      expect(it.lastSeenAtMs, isNull);
      expect(AdminDeviceBindingsPage.fromMap(null).items, isEmpty);
    });

    test('saralash: eng yangisi tepada (updated → lastSeen → firstRegistered), vaqtsiz oxirida', () {
      final page = AdminDeviceBindingsPage.fromMap({
        'items': [
          _row(keyPrefix: 'none0000'),
          _row(keyPrefix: 'old00000', firstRegisteredAtMs: 10),
          _row(keyPrefix: 'new00000', updatedAtMs: 300),
          _row(keyPrefix: 'mid00000', lastSeenAtMs: 200),
        ],
      });
      expect(page.items.map((e) => e.keyPrefix), ['new00000', 'mid00000', 'old00000', 'none0000']);
    });
  });

  group('«Кўп қурилмали» — telefon bo\'yicha', () {
    test('faqat 2+ qurilmali raqamlar; bo\'sh raqam hisobga olinmaydi; ko\'pi tepada', () {
      final items = [
        for (final r in [
          _row(phone: '998900000001', keyPrefix: 'a1', updatedAtMs: 1),
          _row(phone: '998900000001', keyPrefix: 'a2', updatedAtMs: 2),
          _row(phone: '998900000002', keyPrefix: 'b1'),
          _row(phone: '998900000003', keyPrefix: 'c1'),
          _row(phone: '998900000003', keyPrefix: 'c2'),
          _row(phone: '998900000003', keyPrefix: 'c3'),
          _row(phone: '', keyPrefix: 'e1'),
          _row(phone: '', keyPrefix: 'e2'),
        ])
          AdminDeviceBindingItem.fromMap(r),
      ];
      final groups = groupAdminDeviceBindingsByPhone(items);
      expect(groups.map((g) => g.phone), ['998900000003', '998900000001']);
      expect(groups.first.devices.length, 3);
      expect(groups.last.devices.map((d) => d.keyPrefix), ['a2', 'a1']);
      expect(groupAdminDeviceBindingsByPhone(const []), isEmpty);
    });
  });

  test('ekran: Firestore device_bindings o\'qilmaydi, to\'liq hash ko\'rsatilmaydi', () {
    final src = File('lib/features/admin_web/screens/users_devices_screen.dart').readAsStringSync();
    expect(src.contains("collection('device_bindings')"), isFalse);
    expect(src.contains("_InfoRow('Hash'"), isFalse);
    expect(src.contains('adminListDeviceBindings') || src.contains('listBindings('), isTrue);
    // `item.ref` faqat admin amaliga uzatiladi (yoki eski formatni aniqlash uchun), matnda emas.
    for (final line in src.split('\n').where((l) => l.contains('item.ref'))) {
      expect(line.contains('deviceFingerprintHash: item.ref') || line.contains('item.ref.isEmpty'), isTrue,
          reason: line.trim());
    }
  });
}

class _ThrowingCallable extends Fake implements HttpsCallable {
  @override
  Future<HttpsCallableResult<T>> call<T>([dynamic parameters]) async =>
      throw FirebaseFunctionsException(code: 'permission-denied', message: 'ADMIN_ONLY');
}

class _ThrowingFunctions extends Fake implements FirebaseFunctions {
  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) => _ThrowingCallable();
}
