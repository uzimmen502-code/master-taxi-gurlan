// Бошқа фойдаланувчига push — фақат сервер callable орқали (эга 2026-12-06).
// Аввал клиент `notifications` га ўзи ёзарди (исталган сессия исталган рақамга
// ихтиёрий матн). Энди: `sendUserNotification` га фақат {type, bookingId};
// Firestore'га тегилмайди, матн/рақам юборилмайди, хато брон қабулини бузмайди.
import 'package:ava_gurlan/repositories/intercity_bookings_repository.dart';
import 'package:ava_gurlan/services/notification_delivery.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';

/// Ҳар қандай Firestore чақируви — `UnimplementedError` (тест йиқилади).
class _NoDb extends Fake implements FirebaseFirestore {}

class _Result<T> extends Fake implements HttpsCallableResult<T> {
  _Result(this._data);
  final Object? _data;
  @override
  T get data => _data as T;
}

class _Callable extends Fake implements HttpsCallable {
  _Callable(this.name, this.fns);
  final String name;
  final _Fns fns;

  @override
  Future<HttpsCallableResult<T>> call<T>([dynamic parameters]) async {
    fns.calls.add((name, Map<String, dynamic>.from(parameters as Map)));
    final err = fns.error;
    if (err != null) throw err;
    return _Result<T>(<String, dynamic>{
      'ok': true,
      'duplicate': false,
      'notificationId': 'un_x',
    });
  }
}

class _Fns extends Fake implements FirebaseFunctions {
  final calls = <(String, Map<String, dynamic>)>[];
  Object? error;

  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) =>
      _Callable(name, this);
}

FirebaseFunctionsException _fnErr(String status, String code) =>
    FirebaseFunctionsException(
      code: status,
      message: 'x',
      details: {
        'code': code,
        'messages': {'uz_Cyrl': 'а', 'uz_Latn': 'a', 'ru': 'а'},
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NotificationDelivery.write', () {
    test('faqat sendUserNotification callable: {type, bookingId}; matn/raqam yo\'q',
        () async {
      final fns = _Fns();
      await NotificationDelivery.write(
        functions: fns,
        type: 'intercity_pickup_request',
        bookingId: 'B1',
      );
      expect(fns.calls, hasLength(1));
      expect(fns.calls.single.$1, 'sendUserNotification');
      expect(fns.calls.single.$2,
          {'type': 'intercity_pickup_request', 'bookingId': 'B1'});
    });

    test('server xatosi chaqiruvchiga o\'tadi (FirebaseFunctionsException)',
        () async {
      final fns = _Fns()..error = _fnErr('permission-denied', 'NOT_ALLOWED');
      await expectLater(
        NotificationDelivery.write(
            functions: fns, type: 'intercity_pickup_request', bookingId: 'B1'),
        throwsA(isA<FirebaseFunctionsException>()),
      );
    });

    test('errorCodeOf: details.code > status kodi > tip nomi', () {
      expect(
          NotificationDelivery.errorCodeOf(
              _fnErr('resource-exhausted', 'RATE_LIMITED')),
          'RATE_LIMITED');
      expect(
          NotificationDelivery.errorCodeOf(FirebaseFunctionsException(
              code: 'unavailable', message: 'x')),
          'unavailable');
      expect(NotificationDelivery.errorCodeOf(StateError('x')), 'StateError');
    });
  });

  group('IntercityBookingsRepository.notifyPassengerAccepted', () {
    test('callable chaqiriladi, notifications ga Firestore yozuvi YO\'Q', () async {
      final fns = _Fns();
      final repo = IntercityBookingsRepository(db: _NoDb(), functions: fns);
      await repo.notifyPassengerAccepted('BK1');
      expect(fns.calls.map((c) => c.$1), ['sendUserNotification']);
      expect(fns.calls.single.$2,
          {'type': 'intercity_pickup_request', 'bookingId': 'BK1'});
    });

    test('server rad etsa ham (NOT_ALLOWED / RATE_LIMITED / unavailable) xato tashlanmaydi',
        () async {
      for (final err in <Object>[
        _fnErr('permission-denied', 'NOT_ALLOWED'),
        _fnErr('resource-exhausted', 'RATE_LIMITED'),
        FirebaseFunctionsException(code: 'unavailable', message: 'x'),
        StateError('network'),
      ]) {
        final fns = _Fns()..error = err;
        final repo = IntercityBookingsRepository(db: _NoDb(), functions: fns);
        await repo.notifyPassengerAccepted('BK1');
        expect(fns.calls, hasLength(1));
      }
    });
  });
}
