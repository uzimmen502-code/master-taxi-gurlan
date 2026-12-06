// `createTelegramLinkCode` umumiy chaqiruvi (hamyon paneli + raqamni tasdiqlash, ega 2026-12-06).
import 'package:ava_gurlan/core/utils/telegram_link_code.dart';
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
  Object? reply = const {};

  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) => _FakeCallable(name, this);
}

void main() {
  group('requestTelegramLinkCode', () {
    test('raqamni tasdiqlash: faqat purpose yuboriladi, javob o\'qiladi', () async {
      final fns = _FakeFunctions()
        ..reply = const {'code': '123456', 'deepLink': 'https://t.me/Bot?start=link_123456', 'botUsername': 'Bot'};
      final link = await requestTelegramLinkCode(purpose: 'phone_verify', functions: fns);
      expect(fns.calls.single.$1, 'createTelegramLinkCode');
      expect(fns.calls.single.$2, {'purpose': 'phone_verify'});
      expect(link.code, '123456');
      expect(link.deepLink, 'https://t.me/Bot?start=link_123456');
      expect(link.botUrl, 'https://t.me/Bot');
    });

    test('hamyon: avvalgi tana (phone + amount), purpose yo\'q', () async {
      final fns = _FakeFunctions();
      await requestTelegramLinkCode(phone: '998901234567', amount: 50000, functions: fns);
      expect(fns.calls.single.$2, {'phone': '998901234567', 'amount': 50000});
    });

    test('bo\'sh / Map bo\'lmagan javob — xatosiz, maydonlar null', () async {
      final fns = _FakeFunctions()..reply = null;
      final link = await requestTelegramLinkCode(functions: fns);
      expect(link.code, isNull);
      expect(link.deepLink, isNull);
      expect(link.botUrl, isNull);
    });
  });

  group('openTelegramLink', () {
    test('avval deepLink', () async {
      final opened = <String?>[];
      final ok = await openTelegramLink(
        const TelegramLinkCode(deepLink: 'https://t.me/Bot?start=link_1', botUsername: 'Bot'),
        openUrl: (u) async {
          opened.add(u);
          return true;
        },
      );
      expect(ok, isTrue);
      expect(opened, ['https://t.me/Bot?start=link_1']);
    });

    test('deepLink ochilmasa — bot sahifasi; ikkalasi ham bo\'lmasa false', () async {
      final opened = <String?>[];
      Future<bool> open(String? u) async {
        opened.add(u);
        return u == 'https://t.me/Bot';
      }

      expect(await openTelegramLink(const TelegramLinkCode(deepLink: 'x', botUsername: 'Bot'), openUrl: open), isTrue);
      expect(opened, ['x', 'https://t.me/Bot']);
      expect(await openTelegramLink(const TelegramLinkCode(), openUrl: open), isFalse);
    });
  });
}
