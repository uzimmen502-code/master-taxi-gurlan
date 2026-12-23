// Эга 2026-12-13 (2b): бозорда Супермаркет ҳамкори Супермаркет шаклини олади.
// - Деҳқон ва Гўшт → «Озиқ-овқат» (эга: «тўғри»); Маиший техника → «Майда маиший техника» турган йўналиш (эга: «текшир
//   аниқла» → prod v9: `home_goods`). Шартлар: фаол (сервер ҳолати), шу йўналиш танланган, тўхтатилмаган; тумани ёпиқ — йўқ.
// - Аралаш «+» — ўз шаклида (эга: «қолсин»); унда Деҳқон/Гўшт/Маиший техника танланса — «Супермаркет шаклида қўшиш»
//   картаси: ном, нарх, расм битта босишда ўтади (эга: «розиман»).
// - Супермаркетда йўқ маҳсулот (музлаткич) — «Бозор шаклида қўшиш» йўли.
import 'dart:async';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/business_map/domain/business.dart';
import 'package:ava_gurlan/features/business_map/screens/business_product_form_screen.dart';
import 'package:ava_gurlan/features/my_shop/my_shop_entry.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_registration.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_screen.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';
import 'package:ava_gurlan/features/tv_market/domain/price_unit.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_shop.dart';
import 'package:ava_gurlan/features/tv_market/repositories/tv_shop_repository.dart';
import 'package:ava_gurlan/features/tv_market/services/product_video_access.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../markets/taxonomy_fixture.dart';
import '../restaurants/restaurants_l10n_harness.dart';
import 'sm_partner_fakes.dart';

Map<String, String> _n(String c) => {'uz_Cyrl': c, 'uz_Latn': c, 'ru': c};
Finder _k(String k) => find.byKey(ValueKey(k));

Map<String, dynamic> _cat(String id, String group) => {
      'id': id, 'order': 1, 'names': _n(id),
      'groups': [
        {'id': group, 'order': 1, 'names': _n(group), 'unit': 'kg', 'step': 1, 'varieties': [
          {'id': 'v1', 'names': _n('$group v1')},
        ]},
      ],
    };

/// prod v9 (2026-12-07) тузилиши: food + home_goods (майда маиший техника шу ерда).
SmTaxonomy _tx({List<Map<String, dynamic>>? departments}) => SmTaxonomy.fromMap({
      'version': 1,
      'categories': [_cat('vegetables', 'potato'), _cat('meat_fish', 'beef'), _cat('cookware', 'kazan'), _cat('small_appliances', 'irons')],
      'departments': departments ??
          [
            {'id': 'food', 'order': 0, 'names': _n('Озиқ-овқат'), 'categoryIds': ['vegetables', 'meat_fish']},
            {'id': 'home_goods', 'order': 3, 'names': _n('Уй-рўзғор'), 'categoryIds': ['cookware', 'small_appliances']},
          ],
    });

SmPartnerRegInfo _reg({String state = 'active', List<String>? dirs = const ['food'], bool? open = true}) => SmPartnerRegInfo.fromMap({
      'offerVersion': 'v1',
      'state': state,
      'partner': {'partnerId': '998901111111', if (dirs != null) 'directions': dirs},
      'supermarketOpen': open,
    });

class _Svc extends FakeSmPartnerService {
  _Svc({super.state = 'active', super.supermarketOpen, this.dirs = const ['food'], this.failReg});
  final List<String> dirs;
  final Object? failReg;
  int regCalls = 0;
  final upserts = <Map<String, dynamic>>[];

  @override
  Future<SmPartnerRegInfo> registration({String? districtId, String? businessId}) async {
    regCalls++;
    if (failReg != null && regCalls == 1) throw failReg!;
    final r = await super.registration(districtId: districtId, businessId: businessId);
    return SmPartnerRegInfo.fromMap({
      'offerVersion': r.offerVersion,
      'state': r.state,
      'partner': r.partner == null ? null : {...r.partner!, 'directions': dirs},
      'supermarketOpen': r.supermarketOpen,
    });
  }

  @override
  Future<String> upsert(String sku, Map<String, dynamic> offer, {bool createOnly = false, num? stockSeen}) async {
    upserts.add(offer);
    return 'ps_$sku';
  }
}

/// Бозор шакли ўрнида — қайси ном билан очилганини кўрсатади.
class _MarketFormMarker extends StatelessWidget {
  const _MarketFormMarker(this.title);
  final String title;
  @override
  Widget build(BuildContext context) => Scaffold(body: Text('market_form:$title', key: const ValueKey('market_form_marker')));
}

Future<void> _openQuick(WidgetTester t, _Svc svc,
    {String market = 'farm', void Function(bool?)? onResult, Widget Function(SmOfferPrefill)? copyForm}) async {
  await t.binding.setSurfaceSize(const Size(800, 2400));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(l10nApp(
    delegate: JsonL10nDelegate(),
    home: Builder(
      builder: (ctx) => Scaffold(
        body: Center(
          child: TextButton(
            key: const ValueKey('go'),
            onPressed: () async {
              final r = await Navigator.push<bool>(
                ctx,
                MaterialPageRoute(
                  builder: (_) => SmPartnerQuickAddScreen(
                    market: market,
                    marketForm: _MarketFormMarker.new,
                    marketCopyForm: copyForm,
                    service: svc,
                    loadTaxonomy: () async => _tx(),
                    loadFarmerGroups: () async => const {},
                    loadCatalog: () async => const [],
                    addPhotos: () async => ['https://x/p.jpg'],
                  ),
                ),
              );
              onResult?.call(r);
            },
            child: const Text('go'),
          ),
        ),
      ),
    ),
  ));
  await t.tap(_k('go'));
  await t.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('бозор → йўналиш (ягона манба)', () {
    test('Деҳқон ва Гўшт → food; Маиший техника → майда техника турган йўналиш (prod: home_goods)', () {
      final tx = _tx();
      expect(tx.departmentForMarket('farm'), 'food');
      expect(tx.departmentForMarket('meat'), 'food');
      expect(tx.departmentForMarket('appliances'), 'home_goods');
    });

    test('Аралаш, Электроника, Мол бозори — Супермаркет шакли йўқ', () {
      final tx = _tx();
      for (final m in ['', 'electronics', 'livestock', 'auto', 'business_map']) {
        expect(tx.departmentForMarket(m), isNull, reason: m);
      }
    });

    test('админ майда техникани бошқа йўналишга кўчирса — янгиси (id эмас, категория бўйича)', () {
      final tx = _tx(departments: [
        {'id': 'food', 'order': 0, 'names': _n('О'), 'categoryIds': ['vegetables', 'meat_fish']},
        {'id': 'home_goods', 'order': 1, 'names': _n('У'), 'categoryIds': ['cookware']},
        {'id': 'tech', 'order': 2, 'names': _n('Т'), 'categoryIds': ['small_appliances']},
      ]);
      expect(tx.departmentForMarket('appliances'), 'tech');
    });

    test('майда техника ҳеч бир йўналишда йўқ / food йўналиши йўқ — null (бозор шакли)', () {
      final tx = _tx(departments: [
        {'id': 'home_goods', 'order': 1, 'names': _n('У'), 'categoryIds': ['cookware']},
      ]);
      expect(tx.departmentForMarket('appliances'), isNull);
      expect(tx.departmentForMarket('farm'), isNull);
    });

    test('сервер йўналишлари йўқ — сукут рўйхат (эга 2026-12-01): майда техника → home_goods', () {
      final tx = _tx(departments: const []);
      expect(tx.departmentForMarket('appliances'), 'home_goods');
      expect(tx.departmentForMarket('meat'), 'food');
    });
  });

  group('ҳамкор Супермаркет шаклини оладими (сервер ҳолати)', () {
    final tx = _tx();
    test('фаол + шу йўналиш → ҳа', () {
      expect(_reg().usesSmFormFor('farm', tx), isTrue);
      expect(_reg().usesSmFormFor('meat', tx), isTrue);
      expect(_reg(dirs: ['home_goods']).usesSmFormFor('appliances', tx), isTrue);
    });

    test('йўналиш танланмаган → йўқ (сервер DIRECTION_NOT_SELECTED билан рад этарди)', () {
      expect(_reg().usesSmFormFor('appliances', tx), isFalse);
      expect(_reg(dirs: ['home_goods']).usesSmFormFor('farm', tx), isFalse);
      expect(_reg(dirs: null).usesSmFormFor('farm', tx), isFalse, reason: 'directions йўқ эски ҳужжат');
      expect(_reg(dirs: const []).usesSmFormFor('farm', tx), isFalse);
    });

    test('тўхтатилган, янги оферта, чиққан, ҳамкор эмас → йўқ', () {
      for (final s in ['suspended', 'offer_update', 'left', 'none']) {
        expect(_reg(state: s).usesSmFormFor('farm', tx), isFalse, reason: s);
      }
    });

    test('туманида Супермаркет ёпиқ → йўқ (маҳсулот кўринмай қолмасин); номаълум (null) → ҳа', () {
      expect(_reg(open: false).usesSmFormFor('farm', tx), isFalse);
      expect(_reg(open: null).usesSmFormFor('farm', tx), isTrue);
    });

    test('Аралаш ва Электроника — ҳеч қачон', () {
      expect(_reg(dirs: ['food', 'home_goods']).usesSmFormFor('', tx), isFalse);
      expect(_reg(dirs: ['food', 'home_goods']).usesSmFormFor('electronics', tx), isFalse);
    });
  });

  group('бозор «+» → тез йўл экрани', () {
    testWidgets('мос ҳамкор: Супермаркет шакли; «Бозор шаклида қўшиш» ёзилган ном билан бозор шаклига', (t) async {
      final svc = _Svc();
      await _openQuick(t, svc);
      expect(find.byType(SmPartnerOfferDialog), findsOneWidget);
      expect(svc.regCalls, 1, reason: 'қарор сервердан');
      await t.enterText(_k('smp_f_what'), 'Музлаткич Artel');
      await t.pumpAndSettle();
      await t.ensureVisible(_k('smp_market_form'));
      await t.tap(_k('smp_market_form'));
      await t.pumpAndSettle();
      expect(find.text('market_form:Музлаткич Artel'), findsOneWidget);
      expect(find.byType(SmPartnerOfferDialog), findsNothing);
    });

    testWidgets('Маиший техника, йўналиш танланмаган → бозор шакли дарров (кабинет эмас)', (t) async {
      final svc = _Svc();
      await _openQuick(t, svc, market: 'appliances');
      expect(find.text('market_form:'), findsOneWidget);
      expect(find.byType(SmPartnerOfferDialog), findsNothing);
      expect(find.byType(SmPartnerScreen), findsNothing);
    });

    testWidgets('Маиший техника, home_goods танланган → Супермаркет шакли', (t) async {
      await _openQuick(t, _Svc(dirs: const ['home_goods']), market: 'appliances');
      expect(find.byType(SmPartnerOfferDialog), findsOneWidget);
    });

    testWidgets('кеш «фаол», сервер «тўхтатилган» → бозор шакли (кабинет эмас)', (t) async {
      await _openQuick(t, _Svc(state: 'suspended'));
      expect(find.text('market_form:'), findsOneWidget);
      expect(find.byType(SmPartnerScreen), findsNothing);
    });

    testWidgets('туманида Супермаркет ёпиқ → бозор шакли', (t) async {
      await _openQuick(t, _Svc(supermarketOpen: false));
      expect(find.text('market_form:'), findsOneWidget);
    });

    testWidgets('ҳолат ўқилмади → хато, «Қайта» ва «Бозор шаклида қўшиш»', (t) async {
      final svc = _Svc(failReg: Exception('offline'));
      await _openQuick(t, svc);
      expect(_k('smp_quick_error'), findsOneWidget);
      expect(_k('smp_quick_retry'), findsOneWidget);
      await t.tap(_k('smp_quick_market_form'));
      await t.pumpAndSettle();
      expect(find.text('market_form:'), findsOneWidget);
    });

    testWidgets('Супермаркет шаклида сақланса — `true` билан ёпилади', (t) async {
      final svc = _Svc();
      bool? result;
      await _openQuick(t, svc, onResult: (r) => result = r);
      await t.enterText(_k('smp_f_what'), 'potato v1');
      await t.pumpAndSettle();
      await t.tap(_k('smp_what_hit_potato_v1'));
      await t.pumpAndSettle();
      await t.tap(_k('smp_f_photos'));
      await t.pumpAndSettle();
      await t.enterText(_k('smp_f_price'), '5000');
      await t.enterText(_k('smp_f_stock'), '100');
      await t.pumpAndSettle();
      await t.ensureVisible(_k('smp_f_save'));
      await t.tap(_k('smp_f_save'));
      await t.pumpAndSettle();
      expect(svc.upserts, hasLength(1));
      expect(result, isTrue);
    });
  });

  // Эга 2026-12-22 («маҳсулот қўшиш секин очилади»): дискдаги охирги ҳолат «фаол» — шакл сервер жавобини кутмай очилади,
  // сервер фонда текширади ва қарор ўзгарса саҳифа аввалгидек алмаштирилади; кеш йўқ — спиннер (аввалгидек).
  group('тез йўл: кешдан дарров, сервер фонда', () {
    Future<({Completer<SmPartnerRegInfo> reg, List<SmPartnerRegInfo> saved})> open(WidgetTester t,
        {SmPartnerRegInfo? cached, String market = 'farm', Future<Set<String>> Function()? farmer}) async {
      await t.binding.setSurfaceSize(const Size(800, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final reg = Completer<SmPartnerRegInfo>();
      final saved = <SmPartnerRegInfo>[];
      await t.pumpWidget(const SizedBox()); // циклда — ҳар сафар янги навигатор
      await t.pumpWidget(l10nApp(
        delegate: JsonL10nDelegate(),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey('go'),
                onPressed: () => Navigator.push<bool>(
                  ctx,
                  MaterialPageRoute(
                    builder: (_) => SmPartnerQuickAddScreen(
                      market: market,
                      marketForm: _MarketFormMarker.new,
                      service: _Svc(),
                      registration: reg.future,
                      loadCachedRegistration: () async => cached,
                      saveCachedRegistration: (r) async => saved.add(r),
                      loadTaxonomy: () async => _tx(),
                      loadFarmerGroups: farmer ?? () async => const {},
                      loadCatalog: () async => const [],
                    ),
                  ),
                ),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(_k('go'));
      // Спиннер айланиб туради (сервер кутилмоқда) — pumpAndSettle эмас.
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      return (reg: reg, saved: saved);
    }

    testWidgets('кеш «фаол» + шу йўналиш — шакл сервер жавобисиз; сервер ҳам «фаол» — шакл қолади, кеш янгиланади', (t) async {
      final r = await open(t, cached: _reg());
      expect(find.byType(SmPartnerOfferDialog), findsOneWidget, reason: 'partnerGetSmRegistration кутилмади');
      expect(_k('smp_quick_loading'), findsNothing);
      final server = _reg();
      r.reg.complete(server);
      await t.pumpAndSettle();
      expect(find.byType(SmPartnerOfferDialog), findsOneWidget);
      expect(r.saved, [same(server)]);
    });

    testWidgets('кеш «фаол», сервер «тўхтатилган» — бозор шаклига алмаштирилади', (t) async {
      final r = await open(t, cached: _reg());
      expect(find.byType(SmPartnerOfferDialog), findsOneWidget);
      r.reg.complete(_reg(state: 'suspended'));
      await t.pumpAndSettle();
      expect(find.text('market_form:'), findsOneWidget);
      expect(find.byType(SmPartnerOfferDialog), findsNothing);
      expect(find.byType(SmPartnerScreen), findsNothing);
    });

    testWidgets('кеш «фаол», серверда йўналиш бошқа / туман ёпиқ — бозор шакли', (t) async {
      for (final server in [_reg(dirs: ['home_goods']), _reg(open: false)]) {
        final r = await open(t, cached: _reg());
        r.reg.complete(server);
        await t.pumpAndSettle();
        expect(find.text('market_form:'), findsOneWidget);
      }
    });

    testWidgets('кеш «фаол», сервер жавоб бермади — шакл қолади (сақлашни сервер текширади)', (t) async {
      final r = await open(t, cached: _reg());
      r.reg.completeError(Exception('offline'));
      await t.pumpAndSettle();
      expect(find.byType(SmPartnerOfferDialog), findsOneWidget);
      expect(_k('smp_quick_error'), findsNothing);
      expect(r.saved, isEmpty, reason: 'хато кешланмайди');
    });

    testWidgets('кеш йўқ / «фаол» эмас / бу бозорда Супермаркет шакли йўқ — аввалгидек сервер кутилади (спиннер)', (t) async {
      for (final cached in [null, _reg(state: 'suspended'), _reg(dirs: ['home_goods'])]) {
        final r = await open(t, cached: cached);
        expect(_k('smp_quick_loading'), findsOneWidget, reason: '$cached');
        expect(find.byType(SmPartnerOfferDialog), findsNothing);
        r.reg.complete(_reg());
        await t.pumpAndSettle();
        expect(find.byType(SmPartnerOfferDialog), findsOneWidget);
        expect(r.saved, hasLength(1));
      }
    });

    testWidgets('деҳқон гуруҳлари шаклни тўсмайди (кейин келади)', (t) async {
      final farmer = Completer<Set<String>>();
      final r = await open(t, farmer: () => farmer.future);
      r.reg.complete(_reg());
      await t.pumpAndSettle();
      expect(find.byType(SmPartnerOfferDialog), findsOneWidget, reason: 'деҳқон гуруҳлари ҳали келмаган');
    });
  });

  group('openNewProduct: бозор «+»и', () {
    Future<List<Widget>> run(WidgetTester t, String? market, String state, {List<String>? asked, String? title}) async {
      final pushed = <Widget>[];
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => openNewProduct(
                  context,
                  market: market,
                  title: title,
                  ownPhone: () async => '998901111111',
                  loadName: (_) async => 'Дўкон',
                  push: (s) async => pushed.add(s),
                  smPartnerState: () async {
                    asked?.add(market ?? '');
                    return state;
                  },
                ),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      return pushed;
    }

    testWidgets('Деҳқон, Гўшт, Маиший техника + кеш «фаол» → тез йўл (бозор билан)', (t) async {
      for (final m in ['farm', 'meat', 'appliances']) {
        final s = (await run(t, m, 'active')).single;
        expect(s, isA<SmPartnerQuickAddScreen>(), reason: m);
        final q = s as SmPartnerQuickAddScreen;
        expect(q.market, m);
        final form = q.marketForm!('Музлаткич') as BusinessProductFormScreen;
        expect(form.initialMarket, m);
        expect(form.initialOffer?.title, 'Музлаткич');
        expect((q.marketForm!('') as BusinessProductFormScreen).initialOffer, isNull);
      }
    });

    testWidgets('ҳамкор эмас / тўхтатилган → бозор шакли дарров', (t) async {
      for (final st in ['none', 'suspended', 'offer_update']) {
        final s = (await run(t, 'farm', st)).single;
        expect(s, isA<BusinessProductFormScreen>(), reason: st);
        expect((s as BusinessProductFormScreen).initialMarket, 'farm');
      }
    });

    testWidgets('Аралаш, Электроника, Мол бозори → ҳолат сўралмайди, бозор шакли (эга: Аралаш «қолсин»)', (t) async {
      final asked = <String>[];
      for (final m in [null, 'electronics', 'livestock']) {
        expect((await run(t, m, 'active', asked: asked)).single, isA<BusinessProductFormScreen>(), reason: '$m');
      }
      expect(asked, isEmpty, reason: 'ортиқча сервер чақируви йўқ');
    });

    // Эга 2026-12-23 («AVA ёрдамчиси»): ном олдиндан ёзилади, шакл нашр қилмайди.
    testWidgets('title → бозор шаклида initialOffer.title; ҳамкор шаклида prefill.name; бўш — йўқ', (t) async {
      final form = (await run(t, 'livestock', 'none', title: 'Сигир')).single as BusinessProductFormScreen;
      expect(form.initialMarket, 'livestock');
      expect(form.initialOffer?.title, 'Сигир');
      final aralash = (await run(t, null, 'none', title: 'Нон')).single as BusinessProductFormScreen;
      expect(aralash.initialOffer?.title, 'Нон');
      final sm = (await run(t, 'farm', 'active', title: 'Картошка')).single as SmPartnerQuickAddScreen;
      expect(sm.prefill?.name, 'Картошка');
      expect((await run(t, 'farm', 'active')).single, isA<SmPartnerQuickAddScreen>());
      expect(((await run(t, 'farm', 'active')).single as SmPartnerQuickAddScreen).prefill, isNull);
      expect(((await run(t, 'livestock', 'none', title: '  ')).single as BusinessProductFormScreen).initialOffer, isNull);
    });
  });

  group('Аралаш шакли: «Супермаркет шаклида қўшиш» картаси', () {
    setUpAll(() async {
      setupFirebaseCoreMocks();
      await Firebase.initializeApp();
    });
    setUp(() {
      ServiceConfigHolder.setForTest(defaults: const ServiceModuleConfig({'supermarket': ModuleStatus.enabled}));
      // Мавжуд «Ҳамкор бўлинг» картаси кешдан ўқийди (фаол — кўрсатилмайди), тармоққа чиқмайди.
      SupermarketAccessCache.resetForTest(const SmAccess(allowed: true, partnerState: 'active'));
      ProductVideoAccessService.debugSet(ProductVideoAccess.disabled);
    });
    tearDown(() {
      ServiceConfigHolder.setForTest();
      SupermarketAccessCache.resetForTest();
      ProductVideoAccessService.debugReset();
    });

    final own = Business.ownShop(ownerId: '998901111111', name: 'Дўкон', districtId: 'gurlan');

    Future<void> pump(
      WidgetTester t, {
      required Future<({SmPartnerRegInfo reg, SmTaxonomy tx})?> Function() load,
      Future<List<String>> Function(List<String>)? upload,
      Future<bool?> Function(BuildContext, SmOfferPrefill)? open,
      TvShopItem? existing,
      void Function(bool?)? onResult,
    }) async {
      t.view.physicalSize = const Size(420 * 2, 2600 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(l10nApp(
        delegate: JsonL10nDelegate(),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey('go'),
                onPressed: () async {
                  final r = await Navigator.push<bool>(
                    ctx,
                    MaterialPageRoute(
                      builder: (_) => BusinessProductFormScreen(
                        business: own,
                        existing: existing,
                        repository: _NoShop(),
                        ownerPhone: '998901111111',
                        loadTaxonomy: () async => kTaxonomyV3,
                        isModuleOpenable: (_) => true,
                        pickPhotos: (_) async => ['/tmp/a.jpg', '/tmp/b.jpg'],
                        uploadPhotos: (_, __) async => ['https://x/a.jpg'],
                        loadSmPartner: load,
                        uploadSmPhotos: upload,
                        openSmForm: open,
                      ),
                    ),
                  );
                  onResult?.call(r);
                },
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(_k('go'));
      await t.pumpAndSettle();
    }

    Future<void> pick(WidgetTester t, String market) async {
      await t.ensureVisible(_k('market_choice_$market'));
      await t.tap(_k('market_choice_$market'));
      await t.pumpAndSettle();
    }

    testWidgets('Деҳқон танланса — карта; Аралашга қайтса — йўқ; ҳолат БИР марта ўқилади', (t) async {
      var loads = 0;
      await pump(t, load: () async {
        loads++;
        return (reg: _reg(), tx: _tx());
      });
      expect(_k('bizprod_sm_form_card'), findsNothing);
      expect(loads, 0, reason: 'Аралашда ҳолат сўралмайди');
      await pick(t, 'farm');
      expect(_k('bizprod_sm_form_card'), findsOneWidget);
      await pick(t, 'aralash');
      expect(_k('bizprod_sm_form_card'), findsNothing);
      await pick(t, 'meat');
      expect(_k('bizprod_sm_form_card'), findsOneWidget);
      expect(loads, 1);
    });

    testWidgets('Маиший техника — фақат шу йўналиш танланган бўлса; Электроника — ҳеч қачон', (t) async {
      await pump(t, load: () async => (reg: _reg(), tx: _tx()));
      await pick(t, 'appliances');
      expect(_k('bizprod_sm_form_card'), findsNothing, reason: 'йўналиши food');
      await pick(t, 'electronics');
      expect(_k('bizprod_sm_form_card'), findsNothing);
      await pick(t, 'farm');
      expect(_k('bizprod_sm_form_card'), findsOneWidget);
    });

    testWidgets('ҳамкор эмас — карта йўқ', (t) async {
      await pump(t, load: () async => null);
      await pick(t, 'farm');
      expect(_k('bizprod_sm_form_card'), findsNothing);
    });

    testWidgets('ҳолат хатоси — карта йўқ, шакл ишлайверади', (t) async {
      await pump(t, load: () async => throw Exception('offline'));
      await pick(t, 'farm');
      expect(_k('bizprod_sm_form_card'), findsNothing);
      expect(_k('bizprod_save'), findsOneWidget);
    });

    testWidgets('битта босиш: ном, нарх, тавсиф, расм Супермаркет шаклига; сақланса, «Кейинроқ» — шакл ҳам ёпилади', (t) async {
      final uploads = <List<String>>[];
      final opened = <SmOfferPrefill>[];
      bool? result;
      await pump(
        t,
        load: () async => (reg: _reg(), tx: _tx()),
        upload: (p) async {
          uploads.add(p);
          return [for (final x in p) 'https://sm/${x.split('/').last}'];
        },
        open: (_, p) async {
          opened.add(p);
          return true;
        },
        onResult: (r) => result = r,
      );
      await pick(t, 'farm');
      await t.enterText(_k('bizprod_name'), 'Картошка');
      await t.enterText(_k('bizprod_price'), '4 500');
      await t.enterText(_k('bizprod_desc'), 'Янги ҳосил');
      await t.ensureVisible(_k('bizprod_add_photos'));
      await t.tap(_k('bizprod_add_photos'));
      await t.pumpAndSettle();
      await t.ensureVisible(_k('bizprod_sm_form_btn'));
      await t.tap(_k('bizprod_sm_form_btn'));
      await t.pumpAndSettle();
      expect(uploads.single, ['/tmp/a.jpg', '/tmp/b.jpg']);
      final p = opened.single;
      expect(p.name, 'Картошка');
      expect(p.price, 4500);
      expect(p.description, 'Янги ҳосил');
      expect(p.imageUrls, ['https://sm/a.jpg', 'https://sm/b.jpg']);
      expect(_k('smp_market_copy_sheet'), findsOneWidget, reason: '2c: «Бозорга ҳам эълон бериш»');
      await t.tap(_k('smp_market_copy_later'));
      await t.pumpAndSettle();
      expect(result, isTrue);
      expect(find.byType(BusinessProductFormScreen), findsNothing);
    });

    testWidgets('2c: «Бозорга ҳам эълон бериш» — шакл маълумотлари билан қолади, карта йўқолади; сақланса Супермаркетга қайта таклиф йўқ', (t) async {
      final shop = _NoShop();
      t.view.physicalSize = const Size(420 * 2, 2600 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(l10nApp(
        delegate: JsonL10nDelegate(),
        home: BusinessProductFormScreen(
          business: own,
          repository: shop,
          ownerPhone: '998901111111',
          loadTaxonomy: () async => kTaxonomyV3,
          isModuleOpenable: (_) => true,
          resolveRegionId: (_) async => 'xorazm',
          pickPhotos: (_) async => ['/tmp/a.jpg'],
          uploadPhotos: (_, __) async => ['https://tv/a.jpg'],
          loadSmPartner: () async => (reg: _reg(), tx: _tx()),
          uploadSmPhotos: (p) async => [for (final x in p) 'https://sm/${x.split('/').last}'],
          openSmForm: (_, __) async => true,
        ),
      ));
      await t.pumpAndSettle();
      await pick(t, 'farm');
      await t.tap(_k('market_cat_vegetables'));
      await t.pumpAndSettle();
      await t.enterText(_k('bizprod_name'), 'Картошка');
      await t.enterText(_k('bizprod_price'), '4500');
      await t.ensureVisible(_k('bizprod_add_photos'));
      await t.tap(_k('bizprod_add_photos'));
      await t.pumpAndSettle();
      await t.ensureVisible(_k('bizprod_sm_form_btn'));
      await t.tap(_k('bizprod_sm_form_btn'));
      await t.pumpAndSettle();
      await t.tap(_k('smp_market_copy_yes'));
      await t.pumpAndSettle();
      expect(find.byType(BusinessProductFormScreen), findsOneWidget);
      expect(_k('bizprod_sm_form_card'), findsNothing, reason: 'Супермаркетга қўшилди — карта қайта чиқмайди');
      expect(t.widget<TextField>(_k('bizprod_name')).controller!.text, 'Картошка');
      await t.ensureVisible(_k('bizprod_save'));
      await t.tap(_k('bizprod_save'));
      await t.pumpAndSettle();
      expect((shop.created!.market, shop.created!.title, shop.created!.price), ('farm', 'Картошка', 4500));
      expect(find.byKey(const ValueKey('bizprod_sm_copy')), findsNothing, reason: 'такрор Супермаркет таклифи йўқ');
    });

    testWidgets('Супермаркет шакли ёпилса — бозор шакли қолади; қайта босилса расм қайта юкланмайди', (t) async {
      final uploads = <List<String>>[];
      var opens = 0;
      await pump(
        t,
        load: () async => (reg: _reg(), tx: _tx()),
        upload: (p) async {
          uploads.add(p);
          return [for (final x in p) 'https://sm/${x.split('/').last}'];
        },
        open: (_, p) async {
          opens++;
          return false;
        },
      );
      await pick(t, 'farm');
      await t.ensureVisible(_k('bizprod_add_photos'));
      await t.tap(_k('bizprod_add_photos'));
      await t.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        await t.ensureVisible(_k('bizprod_sm_form_btn'));
        await t.tap(_k('bizprod_sm_form_btn'));
        await t.pumpAndSettle();
      }
      expect(opens, 2);
      expect(uploads, hasLength(1), reason: 'юкланган расм эслаб қолинади');
      expect(find.byType(BusinessProductFormScreen), findsOneWidget);
    });

    testWidgets('расм юкланмаса — хато, Супермаркет шакли очилмайди', (t) async {
      var opens = 0;
      await pump(
        t,
        load: () async => (reg: _reg(), tx: _tx()),
        upload: (_) async => throw Exception('storage'),
        open: (_, __) async {
          opens++;
          return true;
        },
      );
      await pick(t, 'farm');
      await t.ensureVisible(_k('bizprod_add_photos'));
      await t.tap(_k('bizprod_add_photos'));
      await t.pumpAndSettle();
      await t.ensureVisible(_k('bizprod_sm_form_btn'));
      await t.tap(_k('bizprod_sm_form_btn'));
      await t.pumpAndSettle();
      expect(opens, 0);
      expect(find.byType(BusinessProductFormScreen), findsOneWidget);
      expect(_k('bizprod_sm_form_error'), findsOneWidget, reason: 'хато картанинг ўзида (smp_err_photo)');
      expect(t.widget<Text>(_k('bizprod_sm_form_error')).data, isNot('smp_err_photo'));
    });

    testWidgets('нарх тоннада — Супермаркетга ўтмайди (2 000 000 сўм/т «1 кг» нархи бўлиб қолмасин); кг — ўтади', (t) async {
      final opened = <SmOfferPrefill>[];
      await pump(
        t,
        load: () async => (reg: _reg(), tx: _tx()),
        upload: (p) async => [for (final x in p) 'https://sm/${x.split('/').last}'],
        open: (_, p) async {
          opened.add(p);
          return false;
        },
      );
      await pick(t, 'farm');
      await t.enterText(_k('bizprod_name'), 'Буғдой');
      await t.enterText(_k('bizprod_price'), '2000000');
      await t.ensureVisible(_k('bizprod_unit_ton'));
      await t.tap(_k('bizprod_unit_ton'));
      await t.pumpAndSettle();
      await t.ensureVisible(_k('bizprod_sm_form_btn'));
      await t.tap(_k('bizprod_sm_form_btn'));
      await t.pumpAndSettle();
      expect(opened.last.price, 0);
      expect(opened.last.name, 'Буғдой');
      await t.ensureVisible(_k('bizprod_unit_kg'));
      await t.tap(_k('bizprod_unit_kg'));
      await t.enterText(_k('bizprod_price'), '3000');
      await t.pumpAndSettle();
      await t.ensureVisible(_k('bizprod_sm_form_btn'));
      await t.tap(_k('bizprod_sm_form_btn'));
      await t.pumpAndSettle();
      expect(opened.last.price, 3000);
    });

    testWidgets('бозор олдиндан танланган шакл (бозор «+», «Бозор шаклида қўшиш») — карта йўқ', (t) async {
      var loads = 0;
      t.view.physicalSize = const Size(420 * 2, 2600 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(l10nApp(
        delegate: JsonL10nDelegate(),
        home: BusinessProductFormScreen(
          business: own,
          repository: _NoShop(),
          ownerPhone: '998901111111',
          initialMarket: 'farm',
          loadTaxonomy: () async => kTaxonomyV3,
          isModuleOpenable: (_) => true,
          loadSmPartner: () async {
            loads++;
            return (reg: _reg(), tx: _tx());
          },
        ),
      ));
      await t.pumpAndSettle();
      expect(_k('bizprod_sm_form_card'), findsNothing);
      expect(loads, 0);
    });
  });

  group('2c: «Бозорга ҳам эълон бериш»', () {
    test('нарх бирлиги: маъноси айнан сақланса ўтади, акс ҳолда йўқ', () {
      const farm = [PriceUnit.kg, PriceUnit.ton, PriceUnit.piece];
      const meat = [PriceUnit.kg];
      const appliances = [PriceUnit.fixed, PriceUnit.piece];
      expect(smPriceUnitInMarket('kg', farm), PriceUnit.kg);
      expect(smPriceUnitInMarket('kg', meat), PriceUnit.kg);
      expect(smPriceUnitInMarket('kg', appliances), isNull);
      expect(smPriceUnitInMarket('piece', farm), PriceUnit.piece);
      expect(smPriceUnitInMarket('piece', appliances), PriceUnit.piece);
      expect(smPriceUnitInMarket('piece', const [PriceUnit.fixed]), PriceUnit.fixed);
      expect(smPriceUnitInMarket('piece', meat), isNull);
      for (final u in ['pack', 'l', 'g', 'ml', 'bunch', '']) {
        expect(smPriceUnitInMarket(u, farm), isNull, reason: '«$u» — 5 кг қоп нархи «1 кг» бўлиб қолмасин');
      }
    });

    testWidgets('бозор «+» → Супермаркетда сақланди → таклиф; рози — бозор шакли ном, нарх (бирлиги), расм билан', (t) async {
      final svc = _Svc();
      final copies = <SmOfferPrefill>[];
      await _openQuick(t, svc, copyForm: (c) {
        copies.add(c);
        return const _MarketFormMarker('copy');
      });
      await _saveSm(t);
      expect(svc.upserts, hasLength(1), reason: 'Супермаркетга аввал сақланади');
      expect(_k('smp_market_copy_sheet'), findsOneWidget);
      await t.tap(_k('smp_market_copy_yes'));
      await t.pumpAndSettle();
      expect(find.text('market_form:copy'), findsOneWidget);
      final c = copies.single;
      expect(c.name, 'potato potato v1');
      expect(c.price, 5000);
      expect(c.unit, 'kg');
      expect(c.imageUrls, ['https://x/p.jpg']);
    });

    testWidgets('«Кейинроқ» — шакл `true` билан ёпилади, бозор шакли очилмайди', (t) async {
      bool? result;
      var built = 0;
      await _openQuick(t, _Svc(), onResult: (r) => result = r, copyForm: (_) {
        built++;
        return const _MarketFormMarker('copy');
      });
      await _saveSm(t);
      await t.tap(_k('smp_market_copy_later'));
      await t.pumpAndSettle();
      expect(result, isTrue);
      expect(built, 0);
    });

    testWidgets('таклиф берилмаган (завод/бозор маҳсулотидан кўчириш) — ойна чиқмайди', (t) async {
      bool? result;
      await _openQuick(t, _Svc(), onResult: (r) => result = r);
      await _saveSm(t);
      expect(_k('smp_market_copy_sheet'), findsNothing);
      expect(result, isTrue);
    });

    Future<_NoShop> pumpCopy(WidgetTester t, SmOfferPrefill copy, {String market = 'farm', List<List<String>>? uploads}) async {
      final shop = _NoShop();
      t.view.physicalSize = const Size(420 * 2, 2600 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(l10nApp(
        delegate: JsonL10nDelegate(),
        home: BusinessProductFormScreen(
          business: Business.ownShop(ownerId: '998901111111', name: 'Дўкон', districtId: 'gurlan'),
          repository: shop,
          ownerPhone: '998901111111',
          initialMarket: market,
          initialCategory: market == 'farm' ? 'vegetables' : null,
          loadTaxonomy: () async => kTaxonomyV3,
          isModuleOpenable: (_) => true,
          resolveRegionId: (_) async => 'xorazm',
          pickPhotos: (_) async => ['/tmp/local.jpg'],
          uploadPhotos: (_, paths) async {
            uploads?.add(paths);
            return [for (final p in paths) 'https://tv/${p.split('/').last}'];
          },
          copyFrom: copy,
        ),
      ));
      await t.pumpAndSettle();
      return shop;
    }

    Future<void> saveMarket(WidgetTester t) async {
      await t.ensureVisible(_k('bizprod_save'));
      await t.tap(_k('bizprod_save'));
      await t.pumpAndSettle();
    }

    testWidgets('бозор шакли: ном, тавсиф, нарх (кг) тўлдирилган; расм қайта юкланмайди; Супермаркетга қайта таклиф йўқ', (t) async {
      final uploads = <List<String>>[];
      final shop = await pumpCopy(
        t,
        const SmOfferPrefill(name: 'Картошка Санте', description: 'Янги', price: 5000, unit: 'kg', imageUrls: ['https://sm/p.jpg']),
        uploads: uploads,
      );
      expect(t.widget<TextField>(_k('bizprod_name')).controller!.text, 'Картошка Санте');
      expect(t.widget<TextField>(_k('bizprod_price')).controller!.text, '5000');
      expect(t.widget<TextField>(_k('bizprod_desc')).controller!.text, 'Янги');
      await saveMarket(t);
      final c = shop.created!;
      expect(c.photoUrls, ['https://sm/p.jpg']);
      expect(c.photoUrl, 'https://sm/p.jpg');
      expect((c.market, c.category, c.priceUnit, c.price), ('farm', 'vegetables', PriceUnit.kg, 5000));
      expect(uploads, isEmpty);
      expect(find.byKey(const ValueKey('bizprod_sm_copy')), findsNothing, reason: 'маҳсулот Супермаркетда бор');
    });

    testWidgets('қадоқ нархи (5 кг қоп) — бозорга ўтмайди, сотувчи ўзи ёзади', (t) async {
      await pumpCopy(t, const SmOfferPrefill(name: 'Гуруч', price: 60000, unit: 'pack', imageUrls: ['https://sm/p.jpg']));
      expect(t.widget<TextField>(_k('bizprod_price')).controller!.text, '');
      expect(t.widget<TextField>(_k('bizprod_name')).controller!.text, 'Гуруч');
    });

    testWidgets('Маиший техника: дона нархи ўтади; кг нархи ўтмайди', (t) async {
      await pumpCopy(t, const SmOfferPrefill(name: 'Дазмол', price: 250000, unit: 'piece', imageUrls: ['https://sm/i.jpg']),
          market: 'appliances');
      expect(t.widget<TextField>(_k('bizprod_price')).controller!.text, '250000');
    });

    testWidgets('тайёр URL + янги расм: фақат янгиси юкланади, тартиб сақланади', (t) async {
      final uploads = <List<String>>[];
      final shop = await pumpCopy(
        t,
        const SmOfferPrefill(name: 'Картошка', price: 5000, unit: 'kg', imageUrls: ['https://sm/p.jpg']),
        uploads: uploads,
      );
      await t.ensureVisible(_k('bizprod_add_photos'));
      await t.tap(_k('bizprod_add_photos'));
      await t.pumpAndSettle();
      await saveMarket(t);
      expect(uploads.single, ['/tmp/local.jpg']);
      expect(shop.created!.photoUrls, ['https://sm/p.jpg', 'https://tv/local.jpg']);
    });
  });
}

class _NoShop implements TvShopRepository {
  TvShopItem? created;

  @override
  Future<void> ensureShop({required String ownerPhone, required String name}) async {}

  @override
  Future<String> createItem(TvShopItem item) async {
    created = item;
    return 'item1';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

/// Супермаркетда сақлаш (тез йўл шакли): «potato v1» нави, 1 расм, нарх, миқдор.
Future<void> _saveSm(WidgetTester t, {String price = '5000'}) async {
  await t.enterText(_k('smp_f_what'), 'potato v1');
  await t.pumpAndSettle();
  await t.tap(_k('smp_what_hit_potato_v1'));
  await t.pumpAndSettle();
  await t.tap(_k('smp_f_photos'));
  await t.pumpAndSettle();
  await t.enterText(_k('smp_f_price'), price);
  await t.enterText(_k('smp_f_stock'), '100');
  await t.pumpAndSettle();
  await t.ensureVisible(_k('smp_f_save'));
  await t.tap(_k('smp_f_save'));
  await t.pumpAndSettle();
}
