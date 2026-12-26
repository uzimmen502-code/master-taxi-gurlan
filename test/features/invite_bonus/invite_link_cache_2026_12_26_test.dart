// «Таклиф бонуси» (эга 2026-12-26): `getMyInviteLink` модели, callable'лар минтақаси (us-central1 — Европа нусхаси йўқ)
// ва қурилма кеши (24 соат; бош саҳифадан кўпи билан кунда бир марта, варақ ҳар очилганда).
import 'dart:async';
import 'dart:convert';

import 'package:ava_gurlan/core/auth_ready.dart';
import 'package:ava_gurlan/core/firebase_functions_client.dart';
import 'package:ava_gurlan/features/invite_bonus/data/invite_bonus_api.dart';
import 'package:ava_gurlan/features/invite_bonus/data/invite_link_cache.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _phone = '998901234567';
const _url = 'https://master-taxi-gurlan.web.app/r/abcdefghjk';
final _t0 = DateTime.utc(2026, 12, 26, 10);

Map<String, dynamic> _reply({bool enabled = true, Object? amount = 5000, Object? max = 20, Object? rewarded = 3}) => {
      'ok': true,
      'code': 'abcdefghjk',
      'url': _url,
      'enabled': enabled,
      'amount': amount,
      'maxPerInviter': max,
      'rewardedCount': rewarded,
    };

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
    fns.calls.add((name, parameters));
    final err = fns.error;
    if (err != null) throw err;
    return _FakeResult<T>(fns.reply);
  }
}

class _FakeFunctions extends Fake implements FirebaseFunctions {
  final calls = <(String, Object?)>[];
  Object? error;
  Object? reply = _reply();

  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) => _FakeCallable(name, this);
}

class _Api implements InviteBonusApi {
  int calls = 0;
  Object? error;
  InviteLinkState state = InviteLinkState.fromMap(_reply())!;
  Completer<void>? gate;

  @override
  Future<InviteLinkState> getMyInviteLink() async {
    calls++;
    final g = gate;
    if (g != null) await g.future;
    final e = error;
    if (e != null) throw e;
    return state;
  }

  @override
  Future<Object?> claimInvite(String code) => throw UnimplementedError();
}

void main() {
  group('InviteLinkState', () {
    test('ёқилган: сумма, чегара, сон — бутун сон; bonusOn', () {
      final s = InviteLinkState.fromMap(_reply())!;
      expect([s.code, s.url, s.enabled, s.amount, s.maxPerInviter, s.rewardedCount],
          ['abcdefghjk', _url, true, 5000, 20, 3]);
      expect(s.bonusOn, isTrue);
    });

    test('ўчиқ: сумма ва чегара ҲЕЧ ҚАЧОН олинмайди (жавобда бўлса ҳам); ҳавола барибир бор', () {
      final s = InviteLinkState.fromMap(_reply(enabled: false))!;
      expect(s.url, _url);
      expect([s.enabled, s.amount, s.maxPerInviter], [false, null, null]);
      expect(s.bonusOn, isFalse);
      final nulls = InviteLinkState.fromMap(_reply(enabled: false, amount: null, max: null, rewarded: 0))!;
      expect([nulls.amount, nulls.maxPerInviter, nulls.rewardedCount, nulls.bonusOn], [null, null, 0, false]);
    });

    test('ёқилган, лекин сумма йўқ / каср / ноль / матн — бонус кўрсатилмайди', () {
      for (final amount in <Object?>[null, 0, -5, 1500.5, '5000', double.nan]) {
        final s = InviteLinkState.fromMap(_reply(amount: amount))!;
        expect(s.amount, isNull, reason: '$amount');
        expect(s.bonusOn, isFalse, reason: '$amount');
      }
      expect(InviteLinkState.fromMap(_reply(amount: 5000.0))!.amount, 5000, reason: 'бутун қийматли сон қабул қилинади');
    });

    test('ҳавола ёки код йўқ / https эмас / Map эмас — null', () {
      expect(InviteLinkState.fromMap(null), isNull);
      expect(InviteLinkState.fromMap('x'), isNull);
      expect(InviteLinkState.fromMap({..._reply(), 'url': ''}), isNull);
      expect(InviteLinkState.fromMap({..._reply(), 'url': 'http://master-taxi-gurlan.web.app/r/abcdefghjk'}), isNull);
      expect(InviteLinkState.fromMap({..._reply(), 'code': ' '}), isNull);
    });

    test('toMap → fromMap бир хил; withoutBonus — ҳавола қолади, бонус йўқ', () {
      final s = InviteLinkState.fromMap(_reply())!;
      final back = InviteLinkState.fromMap(jsonDecode(jsonEncode(s.toMap())))!;
      expect([back.code, back.url, back.enabled, back.amount, back.maxPerInviter, back.rewardedCount],
          [s.code, s.url, s.enabled, s.amount, s.maxPerInviter, s.rewardedCount]);
      final off = s.withoutBonus();
      expect([off.url, off.code, off.enabled, off.amount, off.maxPerInviter, off.bonusOn],
          [_url, 'abcdefghjk', false, null, null, false]);
    });
  });

  group('callable минтақаси: us-central1, Европа нусхасисиз', () {
    late _FakeFunctions us;
    final regions = <String>[];

    setUp(() {
      us = _FakeFunctions();
      regions.clear();
      AuthReady.resetForTest();
      AvaFunctions.debugIsAnonymousSession = () => false;
      AvaFunctions.debugDefaultInstance = () => us;
      AvaFunctions.debugInstanceFor = (region) {
        regions.add(region);
        return _FakeFunctions();
      };
    });
    tearDown(() {
      AvaFunctions.resetForTest();
      AuthReady.resetForTest();
    });

    test('рўйхат: иккита фойдаланувчи callable\'и; бош экран (Европа) рўйхатида ЙЎҚ', () {
      expect(AvaFunctions.usPhoneOnlyCallables, {'getMyInviteLink', 'claimInvite'});
      for (final name in AvaFunctions.usPhoneOnlyCallables) {
        expect(AvaFunctions.isHome(name), isFalse, reason: name);
        expect(AvaFunctions.homeName(name), name, reason: 'Eu қўшимчасиз');
      }
    });

    test('getMyInviteLink: us-central1 `getMyInviteLink` ({}), Европага сўров йўқ', () async {
      final s = await const FirebaseInviteBonusApi().getMyInviteLink();
      expect(s.amount, 5000);
      expect(us.calls, hasLength(1));
      expect(us.calls.single.$1, 'getMyInviteLink');
      expect(us.calls.single.$2, isEmpty);
      expect(regions, isEmpty);
    });

    test('claimInvite: {code} юборилади, хом жавоб қайтади', () async {
      us.reply = const {'ok': true, 'status': 'pending', 'reason': 'INVITEE_NOT_VERIFIED'};
      final data = await const FirebaseInviteBonusApi().claimInvite('abcdefghjk');
      expect(us.calls.single.$1, 'claimInvite');
      expect(us.calls.single.$2, {'code': 'abcdefghjk'});
      expect(data, {'ok': true, 'status': 'pending', 'reason': 'INVITEE_NOT_VERIFIED'});
      expect(regions, isEmpty);
    });

    test('аноним (телефонсиз) сессия: тармоққа чиқилмайди, PHONE_REQUIRED', () async {
      AvaFunctions.debugIsAnonymousSession = () => true;
      Object? caught;
      try {
        await const FirebaseInviteBonusApi().getMyInviteLink();
      } catch (e) {
        caught = e;
      }
      expect(caught, isA<FirebaseFunctionsException>());
      expect((caught! as FirebaseFunctionsException).code, 'unauthenticated');
      expect(inviteErrorIsPhoneRequired(caught), isTrue);
      expect(inviteErrorIsLocalSkip(caught), isTrue);
      expect(us.calls, isEmpty);
    });

    test('кутилмаган жавоб (ҳавола йўқ) → InviteBonusBadResponse; сервер хатоси ўзгармай ўтади', () async {
      us.reply = const {'ok': true};
      await expectLater(const FirebaseInviteBonusApi().getMyInviteLink(), throwsA(isA<InviteBonusBadResponse>()));
      us.error = FirebaseFunctionsException(code: 'unavailable', message: 'x', details: const {'code': 'INVITE_CODE_COLLISION'});
      await expectLater(
        const FirebaseInviteBonusApi().getMyInviteLink(),
        throwsA(isA<FirebaseFunctionsException>().having(inviteErrorCode, 'code', 'INVITE_CODE_COLLISION')),
      );
    });

    test('Auth тайёр бўлмагунча чақирилмайди; сессия тиклангач аноним чиқса — тармоққа чиқилмайди', () async {
      var anon = false;
      AvaFunctions.debugIsAnonymousSession = () => anon;
      final changes = StreamController<Object?>.broadcast();
      AuthReady.arm(changes: changes.stream, hasUser: () => false);
      final f = AvaFunctions.callUsPhoneOnly<Object?>('claimInvite', const {'code': 'abcdefghjk'});
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(us.calls, isEmpty, reason: 'сессия ҳали тикланмаган');
      anon = true; // сақланган аноним сессия тикланди
      changes.add(Object());
      await expectLater(f, throwsA(isA<FirebaseFunctionsException>().having(inviteErrorIsLocalSkip, 'localSkip', isTrue)));
      expect(us.calls, isEmpty);
      await changes.close();
    });

    test('рўйхатда йўқ ном — callUsPhoneOnly рад этади (бошқа callable шу йўлдан кетмайди)', () async {
      await expectLater(AvaFunctions.callUsPhoneOnly<Object?>('getSupermarketAccess'), throwsA(isA<AssertionError>()));
      expect(us.calls, isEmpty);
    });

    test('берилган functions нусхаси ишлатилади', () async {
      final own = _FakeFunctions();
      await FirebaseInviteBonusApi(functions: own).getMyInviteLink();
      expect(own.calls.single.$1, 'getMyInviteLink');
      expect(us.calls, isEmpty);
    });
  });

  group('InviteLinkCache', () {
    late _Api api;
    var now = _t0;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      InviteLinkCache.resetForTest();
      api = _Api();
      now = _t0;
    });
    tearDown(InviteLinkCache.resetForTest);

    Future<bool> home({String phone = _phone}) => InviteLinkCache.refreshIfStale(phone: phone, api: api, now: () => now);

    test('24 соат чегараси: 1 мс кам — янги; роппа-роса 24 соат — эскирган; соат орқага — эскирган', () {
      const at = 1000000;
      final ttl = InviteLinkCache.ttl.inMilliseconds;
      expect(InviteLinkCache.ttl, const Duration(hours: 24));
      expect(InviteLinkCache.isFresh(at, at), isTrue);
      expect(InviteLinkCache.isFresh(at, at + ttl - 1), isTrue);
      expect(InviteLinkCache.isFresh(at, at + ttl), isFalse);
      expect(InviteLinkCache.isFresh(at, at - 1), isFalse);
    });

    test('эга калити: 9 ва 12 рақамли ёзув — бир одам; меҳмон — бўш', () {
      expect(InviteLinkCache.ownerOf('901234567'), _phone);
      expect(InviteLinkCache.ownerOf('+998 90 123-45-67'), _phone);
      expect(InviteLinkCache.ownerOf(''), '');
      expect(InviteLinkCache.ownerOf('12345'), '');
    });

    test('refresh: хотира + prefs га вақт билан ёзилади; load қайта тиклайди', () async {
      final prefs = await SharedPreferences.getInstance();
      final s = await InviteLinkCache.refresh(phone: _phone, api: api, now: () => now);
      expect(s.amount, 5000);
      final snap = InviteLinkCache.current.value!;
      expect([snap.owner, snap.atMs, snap.state.url], [_phone, _t0.millisecondsSinceEpoch, _url]);
      final raw = jsonDecode(prefs.getString(InviteLinkCache.prefsKey)!) as Map<String, dynamic>;
      expect(raw['owner'], _phone);
      expect(raw['atMs'], _t0.millisecondsSinceEpoch);
      expect((raw['state'] as Map)['amount'], 5000);

      // Илова қайта очилди.
      InviteLinkCache.resetForTest();
      expect(InviteLinkCache.current.value, isNull);
      await InviteLinkCache.load();
      final restored = InviteLinkCache.visibleFor(_phone, now: _t0.add(const Duration(hours: 1)))!;
      expect([restored.bonusOn, restored.amount, restored.maxPerInviter, restored.rewardedCount], [true, 5000, 20, 3]);
    });

    test('visibleFor: бошқа рақам / меҳмон — null; янги — ўзи; эскирган — ҳавола бор, бонус ЙЎҚ', () async {
      await InviteLinkCache.refresh(phone: _phone, api: api, now: () => now);
      expect(InviteLinkCache.visibleFor('998911111111', now: _t0), isNull);
      expect(InviteLinkCache.visibleFor('', now: _t0), isNull);
      expect(InviteLinkCache.visibleFor('901234567', now: _t0)!.bonusOn, isTrue, reason: 'бир хил рақам, бошқа ёзув');
      final almost = _t0.add(InviteLinkCache.ttl).subtract(const Duration(milliseconds: 1));
      expect(InviteLinkCache.visibleFor(_phone, now: almost)!.bonusOn, isTrue);
      final stale = InviteLinkCache.visibleFor(_phone, now: _t0.add(InviteLinkCache.ttl))!;
      expect([stale.url, stale.bonusOn, stale.enabled, stale.amount], [_url, false, false, null]);
    });

    test('бузуқ prefs — кеш йўқ (хато йўқ)', () async {
      SharedPreferences.setMockInitialValues({InviteLinkCache.prefsKey: '{not json'});
      await InviteLinkCache.load();
      expect(InviteLinkCache.current.value, isNull);
      SharedPreferences.setMockInitialValues({InviteLinkCache.prefsKey: jsonEncode({'owner': _phone, 'atMs': 1})});
      await InviteLinkCache.load();
      expect(InviteLinkCache.current.value, isNull);
    });

    test('бош саҳифа: кеш йўқ → бир чақирув; янги кешда — чақирув йўқ; 24 соатдан кейин — яна бир марта', () async {
      expect(await home(), isTrue);
      expect(api.calls, 1);
      expect(await home(), isFalse);
      now = _t0.add(InviteLinkCache.ttl).subtract(const Duration(milliseconds: 1));
      expect(await home(), isFalse);
      expect(api.calls, 1, reason: '24 соат ичида бош саҳифа тармоққа чиқмайди');
      now = _t0.add(InviteLinkCache.ttl);
      expect(await home(), isTrue);
      expect(api.calls, 2);
      expect(await home(), isFalse);
      expect(api.calls, 2);
    });

    test('бош саҳифа: муваффақиятсиз уриниш шу очилишда такрорланмайди; кейинги очилишда — қайта', () async {
      api.error = Exception('socket');
      expect(await home(), isTrue);
      expect(await home(), isFalse);
      expect(await home(), isFalse);
      expect(api.calls, 1);
      expect(InviteLinkCache.current.value, isNull, reason: 'хато кешга ёзилмайди');

      InviteLinkCache.resetForTest();
      await InviteLinkCache.load();
      api.error = null;
      expect(await home(), isTrue);
      expect(api.calls, 2);
      expect(InviteLinkCache.visibleFor(_phone, now: now)!.bonusOn, isTrue);
    });

    test('меҳмон: бош саҳифадан чақирув йўқ; refresh — тармоқсиз PHONE_REQUIRED', () async {
      expect(await home(phone: ''), isFalse);
      expect(await home(phone: '123'), isFalse);
      await expectLater(
        InviteLinkCache.refresh(phone: '', api: api),
        throwsA(isA<FirebaseFunctionsException>().having(inviteErrorIsPhoneRequired, 'phoneRequired', isTrue)),
      );
      expect(api.calls, 0);
    });

    test('аноним сессия (тармоқсиз ўтказиб юбориш) бош саҳифа уринишини сарфламайди', () async {
      api.error = FirebaseFunctionsException(
        code: 'unauthenticated',
        message: AvaFunctions.anonSkippedMessage,
        details: const <String, dynamic>{'code': AvaFunctions.phoneRequiredCode},
      );
      expect(await home(), isFalse);
      api.error = null;
      expect(await home(), isTrue);
      expect(InviteLinkCache.current.value, isNotNull);
    });

    test('варақ (refresh): кеш янги бўлса ҳам ҲАР сафар сервердан; ўчирилган дастур дарҳол кешга тушади', () async {
      await InviteLinkCache.refresh(phone: _phone, api: api, now: () => now);
      api.state = InviteLinkState.fromMap(_reply(enabled: false, amount: null, max: null))!;
      final s = await InviteLinkCache.refresh(phone: _phone, api: api, now: () => now);
      expect(api.calls, 2);
      expect(s.bonusOn, isFalse);
      expect(InviteLinkCache.visibleFor(_phone, now: now)!.bonusOn, isFalse);
    });

    test('бир вақтдаги икки сўров — битта тармоқ чақируви', () async {
      api.gate = Completer<void>();
      final a = InviteLinkCache.refresh(phone: _phone, api: api, now: () => now);
      final b = InviteLinkCache.refresh(phone: '901234567', api: api, now: () => now);
      api.gate!.complete();
      expect((await a).url, _url);
      expect((await b).url, _url);
      expect(api.calls, 1);
      // Тугагач навбатдаги сўров яна тармоққа чиқади.
      api.gate = null;
      await Future<void>.delayed(Duration.zero);
      await InviteLinkCache.refresh(phone: _phone, api: api, now: () => now);
      expect(api.calls, 2);
    });

    test('кеш ўзгарса тингловчилар хабардор бўлади', () async {
      var ticks = 0;
      void listener() => ticks++;
      InviteLinkCache.current.addListener(listener);
      addTearDown(() => InviteLinkCache.current.removeListener(listener));
      await InviteLinkCache.refresh(phone: _phone, api: api, now: () => now);
      expect(ticks, 1);
    });
  });
}
