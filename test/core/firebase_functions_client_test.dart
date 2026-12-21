// Бош экран callable'лари — Европа нусхаси `<ном>Eu` (europe-west1) ва Auth тайёрлиги (эга 2026-12-15, 3-тўлқин B).
// Сервер: functions/home_callables_eu.js (рўйхат бир хил бўлиши шарт; сервер тести иккаласини солиштиради).
import 'dart:async';

import 'package:ava_gurlan/core/auth_ready.dart';
import 'package:ava_gurlan/core/firebase_functions_client.dart';
import 'package:ava_gurlan/features/car_insurance/car_insurance_service.dart';
import 'package:ava_gurlan/features/incentives/incentive_service.dart';
import 'package:ava_gurlan/features/supermarket/data/holiday_repository.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';
import 'package:ava_gurlan/models/customer_confirm.dart';
import 'package:ava_gurlan/services/customer_confirm_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    final err = fns.errors[name];
    if (err != null) throw err;
    return _FakeResult<T>(fns.reply);
  }
}

class _FakeFunctions extends Fake implements FirebaseFunctions {
  _FakeFunctions([this.label = '']);
  final String label;
  final calls = <(String, Object?)>[];
  final errors = <String, Object>{};
  Object? reply = const <String, dynamic>{};

  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) => _FakeCallable(name, this);
}

class _FakeDb extends Fake implements FirebaseFirestore {}

FirebaseFunctionsException _err(String code) => FirebaseFunctionsException(code: code, message: code);

void main() {
  late _FakeFunctions eu;
  late _FakeFunctions us;
  final regions = <String>[];

  setUp(() {
    eu = _FakeFunctions('eu');
    us = _FakeFunctions('us');
    regions.clear();
    AvaFunctions.debugInstanceFor = (r) {
      regions.add(r);
      return eu;
    };
    AvaFunctions.debugDefaultInstance = () => us;
    AuthReady.resetForTest();
  });

  tearDown(() {
    AvaFunctions.resetForTest();
    AuthReady.resetForTest();
  });

  group('рўйхат ва номлар', () {
    test('Европа минтақаси, 6 та бош экран + 2 та ҳамкор callable (эга 2026-12-22), ном `<ном>Eu`', () {
      expect(AvaFunctions.homeRegion, 'europe-west1');
      expect(AvaFunctions.homeCallables, {
        'getSupermarketAccess',
        'getHolidayCatalog',
        'insuranceGetMyState',
        'getMyIncentiveOffers',
        'getCustomerPendingConfirmations',
        'recordSplashImpressions',
        'partnerGetSmRegistration',
        'partnerListSupermarketOffers',
      });
      for (final n in AvaFunctions.homeCallables) {
        expect(AvaFunctions.isHome(n), isTrue);
        expect(AvaFunctions.homeName(n), '${n}Eu');
      }
    });

    test('рўйхатда йўқ callable — номи ўзгармайди (Америка, аввалгидек)', () {
      for (final n in ['placeSupermarketOrder', 'insuranceCreateRequest', 'claimIncentive', 'customerConfirmHandover']) {
        expect(AvaFunctions.isHome(n), isFalse, reason: n);
        expect(AvaFunctions.homeName(n), n);
      }
    });
  });

  group('callHome', () {
    test('ҳар бир бош экран callable — europe-west1 нусхасида `<ном>Eu`, маълумот ўзгармайди', () async {
      for (final n in AvaFunctions.homeCallables) {
        await AvaFunctions.callHome<Object?>(n, {'k': n});
      }
      expect(regions.toSet(), {'europe-west1'});
      expect(eu.calls.map((c) => c.$1).toList(), [for (final n in AvaFunctions.homeCallables) '${n}Eu']);
      expect(eu.calls.first.$2, {'k': AvaFunctions.homeCallables.first});
      expect(us.calls, isEmpty);
    });

    test('Европа нусхаси йўқ (not-found) → Америка нусхаси асл номи билан, бир марта', () async {
      eu.errors['getHolidayCatalogEu'] = _err('not-found');
      us.reply = const {'ok': 'us'};
      final r = await AvaFunctions.callHome<Object?>('getHolidayCatalog', const {'a': 1});
      expect(r.data, {'ok': 'us'});
      expect(eu.calls.map((c) => c.$1), ['getHolidayCatalogEu']);
      expect(us.calls.map((c) => c.$1), ['getHolidayCatalog']);
      expect(us.calls.single.$2, {'a': 1});
    });

    test('бошқа хатолар (internal / unauthenticated) — Америкага ҚАЙТА ЮБОРИЛМАЙДИ (ёзувчи функция икки марта ишламасин)', () async {
      for (final code in ['internal', 'unauthenticated', 'unavailable', 'deadline-exceeded']) {
        eu.errors['recordSplashImpressionsEu'] = _err(code);
        await expectLater(
          AvaFunctions.callHome<Object?>('recordSplashImpressions', const {}),
          throwsA(isA<FirebaseFunctionsException>().having((e) => e.code, 'code', code)),
        );
      }
      expect(us.calls, isEmpty);
    });

    test('берилган (тест) нусха — Европа номи шу нусхада; not-found бўлса — шу нусхада асл ном', () async {
      final injected = _FakeFunctions('inj');
      await AvaFunctions.callHome<Object?>('getMyIncentiveOffers', const {}, injected);
      injected.errors['getSupermarketAccessEu'] = _err('not-found');
      await AvaFunctions.callHome<Object?>('getSupermarketAccess', const {}, injected);
      expect(injected.calls.map((c) => c.$1), ['getMyIncentiveOffersEu', 'getSupermarketAccessEu', 'getSupermarketAccess']);
      expect(regions, isEmpty);
      expect(eu.calls, isEmpty);
    });

    test('Auth тайёр бўлмагунча чақирилмайди; биринчи authStateChanges ҳодисасидан кейин кетади', () async {
      final changes = StreamController<Object?>.broadcast();
      AuthReady.arm(changes: changes.stream, hasUser: () => false);
      final f = AvaFunctions.callHome<Object?>('getSupermarketAccess', const {});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(eu.calls, isEmpty, reason: 'сессия тикланмаган — токенсиз чақирув 401 беради');
      changes.add(Object());
      await f;
      expect(eu.calls.map((c) => c.$1), ['getSupermarketAccessEu']);
      await changes.close();
    });
  });

  group("сервислар бош экран callable'ини Европа нусхаси орқали чақиради", () {
    test('CarInsuranceService.myState → insuranceGetMyStateEu; ариза — Америка номи', () async {
      final fns = _FakeFunctions()..reply = const {'ok': true, 'available': true};
      final svc = CarInsuranceService(functions: fns);
      expect((await svc.myState()).available, isTrue);
      await svc.chooseCarOffer('oil');
      expect(fns.calls.map((c) => c.$1), ['insuranceGetMyStateEu', 'insuranceChooseCarOffer']);
    });

    test('IncentiveService.myOffers → getMyIncentiveOffersEu; claim — Америка номи', () async {
      final fns = _FakeFunctions()..reply = const {'offers': <Object>[], 'amount': 0};
      final svc = IncentiveService(functions: fns);
      expect(await svc.myOffers(), isEmpty);
      await svc.claim('p1');
      expect(fns.calls.map((c) => c.$1), ['getMyIncentiveOffersEu', 'claimIncentive']);
    });

    test('CustomerConfirmService.listPending → getCustomerPendingConfirmationsEu', () async {
      final fns = _FakeFunctions()..reply = const {'items': <Object>[]};
      expect(await CustomerConfirmService(functions: fns).listPending(), isEmpty);
      expect(fns.calls.map((c) => c.$1), ['getCustomerPendingConfirmationsEu']);
    });

    test('FirebaseSupermarketApi.getAccess → getSupermarketAccessEu (маълумот ўзгармайди)', () async {
      final fns = _FakeFunctions()..reply = const {'allowed': false, 'reason': 'MODULE_CLOSED'};
      final api = FirebaseSupermarketApi(db: _FakeDb(), functions: fns);
      await api.getAccess(districtId: 'gurlan', withDates: true);
      expect(fns.calls.single.$1, 'getSupermarketAccessEu');
      expect(fns.calls.single.$2, {'districtId': 'gurlan', 'withDates': true});
    });

    test('SmPartnerService: ҳолат ва маҳсулотлар → `<ном>Eu` (эга 2026-12-22); сақлаш ва буюртмалар — Америка номи', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final fns = _FakeFunctions()..reply = const {'ok': true, 'state': 'active', 'offers': <Object>[], 'orders': <Object>[]};
      final svc = SmPartnerService(functions: fns);
      expect((await svc.registration(districtId: 'gurlan')).state, 'active');
      await svc.myOffers();
      await svc.myOrders();
      await svc.deleteOffer('s1');
      expect(fns.calls.map((c) => c.$1),
          ['partnerGetSmRegistrationEu', 'partnerListSupermarketOffersEu', 'partnerListSupermarketOrders', 'partnerDeleteSupermarketOffer']);
      expect(fns.calls.first.$2, {'districtId': 'gurlan'}, reason: 'маълумот ўзгармайди');
      fns.calls.clear();
      fns.errors['partnerGetSmRegistrationEu'] = _err('not-found');
      await svc.registration();
      expect(fns.calls.map((c) => c.$1), ['partnerGetSmRegistrationEu', 'partnerGetSmRegistration'],
          reason: 'Европа нусхаси ҳали деплой қилинмаган — Америка нусхаси');
    });

    test('FirebaseHolidayApi.loadCatalog → getHolidayCatalogEu; claimRelativesBonus — Америка номи', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final fns = _FakeFunctions()..reply = const {'occasions': <Object>[], 'baskets': <Object>[]};
      final api = FirebaseHolidayApi(functions: fns);
      await api.loadCatalog();
      await api.claimRelativesBonus();
      expect(fns.calls.map((c) => c.$1), ['getHolidayCatalogEu', 'claimRelativesBonus']);
    });
  });

  // Аноним (телефонсиз) сессия — телефон шарт callable'лар чақирилмайди (эга 2026-12-15, «ҳа, қил»; production
  // логида 401). Натижа — сервер 401 и билан бир хил хато: чақирувчилар аввалги «муваффақиятсиз» йўлидан ўтади.
  group('аноним сессия', () {
    // Сервер 401 (supermarket/holiday/car_insurance `fail('unauthenticated', 'UNAUTHENTICATED')` шакли).
    FirebaseFunctionsException server401() => FirebaseFunctionsException(
        code: 'unauthenticated', message: 'UNAUTHENTICATED', details: const {'code': 'UNAUTHENTICATED'});

    test('рўйхат: телефон шарт = бош экран рўйхати − recordSplashImpressions (сервер аноним калитни қабул қилади)', () {
      expect(AvaFunctions.phoneOnlyHomeCallables,
          AvaFunctions.homeCallables.difference({'recordSplashImpressions'}));
      expect(AvaFunctions.phoneOnlyHomeCallables.every(AvaFunctions.isHome), isTrue);
    });

    test('аноним: телефон шарт callable — тармоққа чиқмайди, `unauthenticated` (401 каби), Америкага ҳам йўқ', () async {
      AvaFunctions.debugIsAnonymousSession = () => true;
      for (final n in AvaFunctions.phoneOnlyHomeCallables) {
        await expectLater(
          AvaFunctions.callHome<Object?>(n, const {}),
          throwsA(isA<FirebaseFunctionsException>()
              .having((e) => e.code, 'code', 'unauthenticated')
              .having((e) => e.message, 'message', AvaFunctions.anonSkippedMessage)
              .having((e) => (e.details as Map)['code'], 'details.code', 'UNAUTHENTICATED')),
          reason: n,
        );
      }
      expect(eu.calls, isEmpty);
      expect(us.calls, isEmpty);
      expect(regions, isEmpty);
    });

    test('аноним: recordSplashImpressions — чақирилади (аввалгидек)', () async {
      AvaFunctions.debugIsAnonymousSession = () => true;
      await AvaFunctions.callHome<Object?>('recordSplashImpressions', const {'days': <String, Object>{}});
      expect(eu.calls.map((c) => c.$1), ['recordSplashImpressionsEu']);
    });

    test('аноним эмас (телефонли) — ҳаммаси аввалгидек чақирилади', () async {
      AvaFunctions.debugIsAnonymousSession = () => false;
      for (final n in AvaFunctions.homeCallables) {
        await AvaFunctions.callHome<Object?>(n, const {});
      }
      expect(eu.calls.length, AvaFunctions.homeCallables.length);
    });

    test('текширув Auth тайёр бўлгач: сессия тиклангач аноним чиқса — чақирилмайди', () async {
      var anon = false;
      AvaFunctions.debugIsAnonymousSession = () => anon;
      final changes = StreamController<Object?>.broadcast();
      AuthReady.arm(changes: changes.stream, hasUser: () => false);
      final f = AvaFunctions.callHome<Object?>('getHolidayCatalog', const {});
      await Future<void>.delayed(const Duration(milliseconds: 10));
      anon = true; // сақланган аноним сессия тикланди
      changes.add(Object());
      await expectLater(f, throwsA(isA<FirebaseFunctionsException>()));
      expect(eu.calls, isEmpty);
      await changes.close();
    });

    test('сервислар: ўтказиб юбориш натижаси = сервер 401 натижаси (бир хил хато йўли, чақирув йўқ)', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      // 1) Ҳақиқий 401 (аноним эмас деб, сохта сервер 401 беради).
      AvaFunctions.debugIsAnonymousSession = () => false;
      final real = _FakeFunctions();
      for (final n in AvaFunctions.phoneOnlyHomeCallables) {
        real.errors[AvaFunctions.homeName(n)] = server401();
      }
      // 2) Аноним — тармоқсиз.
      final skipped = _FakeFunctions();

      Future<Object> errorOf(Future<Object?> Function(FirebaseFunctions f) run, FirebaseFunctions f) async {
        try {
          await run(f);
        } catch (e) {
          return e;
        }
        fail('хато кутилган эди');
      }

      Future<List<Object>> both(Future<Object?> Function(FirebaseFunctions f) run) async {
        AvaFunctions.debugIsAnonymousSession = () => false;
        final a = await errorOf(run, real);
        AvaFunctions.debugIsAnonymousSession = () => true;
        final b = await errorOf(run, skipped);
        return [a, b];
      }

      final sm = await both((f) => FirebaseSupermarketApi(db: _FakeDb(), functions: f).getAccess(districtId: 'g'));
      expect([for (final e in sm) ((e as SmCallError).key, e.code)],
          [('sm_err_not_allowed', 'UNAUTHENTICATED'), ('sm_err_not_allowed', 'UNAUTHENTICATED')]);

      final hol = await both((f) => FirebaseHolidayApi(functions: f).loadCatalog());
      expect([for (final e in hol) ((e as SmCallError).key, e.code)],
          [('sm_err_not_allowed', 'UNAUTHENTICATED'), ('sm_err_not_allowed', 'UNAUTHENTICATED')]);

      final cc = await both((f) => CustomerConfirmService(functions: f).listPending());
      expect([for (final e in cc) (e as CustomerConfirmException).code], ['unauthenticated', 'unauthenticated']);

      for (final run in <Future<Object?> Function(FirebaseFunctions)>[
        (f) => CarInsuranceService(functions: f).myState(),
        (f) => IncentiveService(functions: f).myOffers(),
      ]) {
        final r = await both(run);
        expect([for (final e in r) (e as FirebaseFunctionsException).code], ['unauthenticated', 'unauthenticated']);
      }

      expect(skipped.calls, isEmpty, reason: 'аноним — тармоққа чиқилмади');
      expect(real.calls.length, 5);
    });
  });
}
