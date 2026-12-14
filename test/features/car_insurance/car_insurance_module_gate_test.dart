// Эга 2026-12-06: «Суғурта»ни ҳам «Ҳудудлар ва хизматлар» рўйхатидан бошқариш — модул `car_insurance`.
// Кўриниш = сервер босқичи (`insuranceGetMyState.available`) ВА модул очиқ. Созлама йўқ — бугунги ҳолат (фақат босқич):
// `kModulesOpenWhenUnset` (бошқа модуллардаги «янги модул OFF» қоидаси ўрнига).
import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/car_insurance/car_insurance_service.dart';
import 'package:ava_gurlan/features/car_insurance/widgets/car_insurance_home_section.dart';
import 'package:ava_gurlan/features/home/home_module_gate.dart';
import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../restaurants/restaurants_l10n_harness.dart';

const _id = 'car_insurance';
final _adult = '${DateTime.now().year - 30}-01-01';

ServiceModuleConfig _cfg(Map<String, ModuleStatus> m) => ServiceModuleConfig(m);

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
  Object? reply = const {'ok': true, 'available': true};

  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) => _FakeCallable(name, this);
}

/// Бош экран: «Эълон ва хизматлар» тартибида суғурта карточкаси борми (ҳақиқий [HomeModuleGate.showInGrid] билан).
bool _cardShown({required bool stage}) => homeAdsServicesCardIds(
      isVisible: HomeModuleGate.showInGrid,
      viewerBirthDate: _adult,
      restaurantsAllowed: false,
      insuranceAvailable: stage,
    ).contains(_id);

void main() {
  setUp(ServiceConfigHolder.resetForTest);
  tearDown(ServiceConfigHolder.resetForTest);

  group('модул ID ва «созлама йўқ» қоидаси', () {
    test('car_insurance — kKnownModuleIds да (бир марта); созлама йўқ — фақат у очиқ, бошқалар OFF', () {
      expect(kKnownModuleIds.where((x) => x == _id).length, 1);
      expect(kModulesOpenWhenUnset, {_id});
      expect(unsetModuleStatus(_id), ModuleStatus.enabled);
      expect(unsetModuleStatus('tutors'), ModuleStatus.hidden);
      expect(kCarInsuranceHomeCardId, _id, reason: 'карточка id = модул id');
    });

    test('ServiceConfigHolder.statusOf(car_insurance) — ҳамма қатламлар', () {
      ModuleStatus s({
        Map<String, ModuleStatus> d = const {},
        Map<String, ModuleStatus> district = const {},
        Map<String, ModuleStatus> area = const {},
        Map<String, ModuleStatus> active = const {},
        bool enforce = true,
        String activeDistrictId = '',
      }) {
        ServiceConfigHolder.setForTest(
          defaults: _cfg(d),
          districtOverride: _cfg(district),
          areaOverride: _cfg(area),
          districtId: 'gurlan',
          enforce: enforce,
          activeDistrictId: activeDistrictId,
          activeDistrictOverride: _cfg(active),
        );
        return ServiceConfigHolder.statusOf(_id);
      }

      // Созлама йўқ (prod: enforce=true, Global'да бошқа модуллар бор) → очиқ — бугунги ҳолат.
      expect(s(d: {'jobs': ModuleStatus.enabled}), ModuleStatus.enabled);
      expect(s(), ModuleStatus.enabled, reason: 'module_defaults бўш/йўқ');
      expect(s(enforce: false), ModuleStatus.enabled, reason: 'enforce=false, созлама йўқ');
      // Бошқа янги модул — аввалгидек OFF (регрессия).
      ServiceConfigHolder.setForTest(defaults: _cfg({'jobs': ModuleStatus.enabled}), enforce: true);
      expect(ServiceConfigHolder.statusOf('tutors'), ModuleStatus.hidden);
      // Созлама бор — оддий модул каби.
      expect(s(d: {_id: ModuleStatus.hidden}), ModuleStatus.hidden);
      expect(s(d: {_id: ModuleStatus.soon}), ModuleStatus.soon);
      expect(s(d: {_id: ModuleStatus.hidden}, district: {_id: ModuleStatus.enabled}), ModuleStatus.enabled);
      expect(s(d: {_id: ModuleStatus.enabled}, district: {_id: ModuleStatus.hidden}), ModuleStatus.hidden);
      expect(s(district: {_id: ModuleStatus.hidden}), ModuleStatus.hidden, reason: 'фақат туман override');
      expect(s(district: {_id: ModuleStatus.enabled}, area: {_id: ModuleStatus.hidden}), ModuleStatus.hidden);
      // Фаол туман (тепада бошқа туман танланган) — ўша туман override'и.
      expect(s(district: {_id: ModuleStatus.hidden}, activeDistrictId: 'xiva'), ModuleStatus.enabled);
      expect(s(activeDistrictId: 'xiva', active: {_id: ModuleStatus.hidden}), ModuleStatus.hidden);
      // enforce=false (kill-switch): конфигда бор — очиқ.
      expect(s(d: {_id: ModuleStatus.hidden}, enforce: false), ModuleStatus.enabled);
    });
  });

  group('бош экран карточкаси: босқич × модул (ҳақиқий дарвоза)', () {
    test('ҳақиқат жадвали', () {
      // Созлама йўқ (бугунги ҳолат): босқич ҳал қилади.
      ServiceConfigHolder.setForTest(defaults: _cfg({'jobs': ModuleStatus.enabled}), enforce: true);
      expect(_cardShown(stage: true), isTrue);
      expect(_cardShown(stage: false), isFalse);
      // Модул «Очиқ».
      ServiceConfigHolder.setForTest(defaults: _cfg({_id: ModuleStatus.enabled}), enforce: true);
      expect(_cardShown(stage: true), isTrue);
      expect(_cardShown(stage: false), isFalse, reason: 'модул очиқ, лекин босқич ёпиқ — йўқ');
      // Модул «Ёпиқ».
      ServiceConfigHolder.setForTest(defaults: _cfg({_id: ModuleStatus.hidden}), enforce: true);
      expect(_cardShown(stage: true), isFalse);
      expect(_cardShown(stage: false), isFalse);
      // Туман «Ёпиқ», Global очиқ.
      ServiceConfigHolder.setForTest(
          defaults: _cfg({_id: ModuleStatus.enabled}),
          districtOverride: _cfg({_id: ModuleStatus.hidden}),
          districtId: 'gurlan',
          enforce: true);
      expect(_cardShown(stage: true), isFalse);
    });

    testWidgets('«Тез кунда»: босилса экран очилмайди — «Тез кунда» хабари', (t) async {
      ServiceConfigHolder.setForTest(defaults: _cfg({_id: ModuleStatus.soon}), enforce: true);
      final d = JsonL10nDelegate();
      late HomeLiteCardData card;
      await t.pumpWidget(l10nApp(
        delegate: d,
        home: Scaffold(body: Builder(builder: (ctx) {
          card = carInsuranceHomeCard(ctx, phone: '998901234567');
          return const SizedBox();
        })),
      ));
      await t.pumpAndSettle();
      expect(card.title, d.tr('ins_home_title'));
      card.onTap();
      await t.pump();
      expect(find.text(d.tr('home_soon')), findsOneWidget);
      expect(find.byType(Scaffold), findsOneWidget, reason: 'суғурта экрани очилмади');
    });
  });

  group('сервер билан: фаол туман', () {
    setUp(resetCarInsuranceStateCache);

    test('кеш калити фаол туманли: туман алмашса қайта сўралади, қайтса — кешдан', () async {
      var n = 0;
      Future<InsuranceState> load() async {
        n++;
        return const InsuranceState(available: true);
      }

      ServiceConfigHolder.setForTest(districtId: 'gurlan', enforce: true);
      expect(await carInsuranceHomeVisible('998901234567', loader: load), isTrue);
      expect(await carInsuranceHomeVisible('998901234567', loader: load), isTrue);
      expect(n, 1);
      ServiceConfigHolder.setForTest(districtId: 'gurlan', activeDistrictId: 'xiva', enforce: true);
      await carInsuranceHomeVisible('998901234567', loader: load);
      expect(n, 2, reason: 'бошқа туман — янги сўров');
      ServiceConfigHolder.setForTest(districtId: 'gurlan', enforce: true);
      await carInsuranceHomeVisible('998901234567', loader: load);
      expect(n, 2, reason: 'яшаш жойига қайтди — кешдан');
      await carInsuranceHomeVisible('998901234567', loader: load, refresh: true);
      expect(n, 3, reason: 'refresh — шу телефоннинг ҳамма туман кеши тозаланади');
    });

    test('callable тўловлари: ҳолат / ариза / муддат / рағбат — geoDistrictId (фаол туман); туман йўқ — майдон йўқ', () async {
      final fns = _FakeFunctions();
      final svc = CarInsuranceService(functions: fns);
      ServiceConfigHolder.setForTest(districtId: 'gurlan', activeDistrictId: 'xiva', enforce: true);
      expect((await svc.myState()).available, isTrue);
      await svc.createRequest(policyType: 'osago', vehicleType: 'car', termMonths: 12, idempotencyKey: 'k-00000001', driverScope: 'limited');
      await svc.setExpiry(expiresOn: '2027-01-10', policyType: 'osago');
      await svc.chooseCarOffer('oil');
      // Ҳолат — бош экран callable'и, Европа нусхаси `…Eu` (эга 2026-12-15); қолганлари — аввалгидек.
      expect(fns.calls.map((c) => c.$1).toList(),
          ['insuranceGetMyStateEu', 'insuranceCreateRequest', 'insuranceSetMyExpiry', 'insuranceChooseCarOffer']);
      expect(fns.calls[3].$2, {'option': 'oil', 'geoDistrictId': 'xiva'});
      expect(fns.calls[0].$2, {'geoDistrictId': 'xiva'});
      expect(fns.calls[1].$2, {
        'policyType': 'osago',
        'vehicleType': 'car',
        'termMonths': 12,
        'idempotencyKey': 'k-00000001',
        'driverScope': 'limited',
        'geoDistrictId': 'xiva',
      });
      expect(fns.calls[2].$2, {'expiresOn': '2027-01-10', 'policyType': 'osago', 'geoDistrictId': 'xiva'});
      ServiceConfigHolder.resetForTest();
      await svc.myState();
      expect(fns.calls.last.$1, 'insuranceGetMyStateEu');
      expect(fns.calls.last.$2, isEmpty, reason: 'туман маълум эмас — сервер профил туманини олади');
    });
  });
}
