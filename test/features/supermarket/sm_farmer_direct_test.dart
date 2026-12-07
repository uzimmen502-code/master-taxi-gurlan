import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_cart.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';
import 'package:ava_gurlan/core/utils/idempotency_keys.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_farmer_offer_dialog.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_checkout_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_group_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/supermarket_home_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_farmer_offer_card.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_showcase_widgets.dart' show SmShowcaseOfferCard;
import 'package:ava_gurlan/models/order_model.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';
import 'sm_fixture.dart';

/// «Гуруч — деҳқондан тўғридан-тўғри» (эга 2026-11-29) — клиент: модел, тартиб, дарвоза, аралаш сават, 10 %, экран.

final _tx = SmTaxonomy.fromMap({
  'version': 2,
  'categories': [
    {
      'id': 'grain_flour',
      'order': 1,
      'icon': 'grain',
      'names': n('Дон ва ун'),
      'groups': [
        {'id': 'rice', 'order': 1, 'names': n('Гуруч'), 'unit': 'kg', 'step': 1, 'weighed': false},
        {'id': 'flour', 'order': 2, 'names': n('Ун'), 'unit': 'kg', 'step': 1, 'weighed': false},
      ],
    },
  ],
});

final _future = DateTime.now().add(const Duration(days: 300)).toIso8601String().substring(0, 10);

SmOffer _rice(String id,
        {int price = 18000,
        String variety = 'lazer',
        String partner = 'k1',
        String farm = 'Олтин Шоли',
        String region = 'xorazm',
        String type = 'farmer',
        bool contract = true,
        String until = '',
        num stock = 500,
        Map<String, dynamic>? special}) =>
    SmOffer.fromMap(id, {
      'name': 'Гуруч $id',
      'smGroupId': 'rice',
      'smVariety': {'id': variety, 'names': n(variety == 'lazer' ? 'Лазер' : 'Аланга')},
      'unit': 'kg',
      'qtyStep': 1,
      'weighed': false,
      'smStatus': 'active',
      'price': price,
      'stock': stock,
      'smPartnerKey': partner,
      'smPacks': [1, 2, 3, 5, 10],
      'smMinQty': 2,
      'smHarvestYear': 2026,
      'description': 'Саралаган, синган дон 2 %',
      'imageUrls': ['https://x/a.jpg'],
      'smSeller': {
        'type': type,
        'farmName': farm,
        'regionId': region,
        'districtId': 'gurlan',
        'grownArea': 'Гурлан, Навбаҳор',
        'contractUntil': until.isEmpty ? _future : until,
        'contract': contract,
      },
      if (special != null) 'smSpecial': special,
    });

/// Шартномасиз ҳамкор гуручи (эга 2026-12-07: оддий маҳсулот) — smSeller йўқ, деҳқон қўшимчаларисиз.
SmOffer _plainRice(String id) => SmOffer.fromMap(id, {
      'name': 'Гуруч $id',
      'smGroupId': 'rice',
      'smVariety': {'id': 'lazer', 'names': n('Лазер')},
      'unit': 'kg',
      'qtyStep': 1,
      'smStatus': 'active',
      'price': 15000,
      'stock': 100,
      'smPartnerKey': 'k7',
    });

final _flour = SmOffer.fromMap('flour1', {
  'name': 'Ун',
  'smGroupId': 'flour',
  'smVariety': {'id': 'oliy', 'names': n('Олий')},
  'unit': 'kg',
  'qtyStep': 1,
  'smStatus': 'active',
  'price': 9000,
  'stock': 100,
});

const _fdOn = SmFarmerDirect(enabled: true, groupIds: {'rice'}, feePercent: 10, priceGraceMin: 30, prepHours: 24);
const _accessOn = SmAccess(allowed: true, feePercent: 2, farmerDirect: _fdOn);
const _accessOff = SmAccess(allowed: true, feePercent: 2, farmerDirect: SmFarmerDirect(groupIds: {'rice'}));

List<SmOffer> _offers() => [
      _rice('r_exp', price: 21000),
      _rice('r_cheap', price: 17000, partner: 'k2', farm: 'Навбаҳор ф/х'),
      _rice('r_far', price: 15000, partner: 'k3', farm: 'Тошкент ф/х', region: 'toshkent'),
      _rice('r_oos', price: 16000, partner: 'k4', stock: 0),
      _rice('r_alanga', price: 19000, variety: 'alanga'),
      _rice('r_nocontract', price: 14000, partner: 'k5', contract: false),
      _flour,
    ];

SupermarketController _ctl({SmAccess access = _accessOn, SmCart? cart}) {
  final c = SupermarketController(api: FakeSupermarketApi(access: access));
  c.setCatalogForTest(_tx, _offers(), access: access, cart: cart);
  c.deliveryArea = const GeoArea(regionId: 'xorazm', districtId: 'gurlan', districtLabel: 'Гурлан');
  return c;
}

Finder _k(String k) => find.byKey(ValueKey(k));

List<String> _showcaseIds(WidgetTester t) =>
    t.widgetList<SmShowcaseOfferCard>(find.byType(SmShowcaseOfferCard)).map((w) => w.offer.id).toList();

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'user_phone': '+998901234567'});
    SupermarketAccessCache.resetForTest();
  });

  group('модел', () {
    test('SmAccess.farmerDirect: feeBps → %, йўқ — off', () {
      final a = SmAccess.fromMap({
        'allowed': true,
        'farmerDirect': {'enabled': true, 'groupIds': ['rice'], 'feeBps': 1000, 'priceGraceMin': 30, 'prepHours': 24},
      });
      expect([a.farmerDirect.enabled, a.farmerDirect.feePercent, a.farmerDirect.isFarmerGroup('rice'), a.farmerDirect.prepHours],
          [true, 10, true, 24]);
      expect(SmAccess.fromMap({'allowed': true}).farmerDirect.enabled, false);
    });

    test('SmOffer: сотувчи, қадоқлар, минимум, ҳосил, махсус; шартнома муддати ўтса — кучда эмас', () {
      final o = _rice('a', special: {'untilMs': DateTime.now().add(const Duration(days: 3)).millisecondsSinceEpoch, 'volume': 300, 'price': 18000});
      expect([o.seller!.farmName, o.seller!.isFarmer, o.packsMilli, o.minQtyMilli, o.minOrderMilli, o.harvestYear, o.partnerKey],
          ['Олтин Шоли', true, [1000, 2000, 3000, 5000, 10000], 2000, 2000, 2026, 'k1']);
      expect(o.special!.activeAt(DateTime.now()), true);
      expect(o.special!.volumeMilli, 300000);
      final today = smTashkentDateKey(DateTime.now());
      expect(o.isContracted(today), true);
      expect(_rice('b', until: '2020-01-01').isContracted(today), false, reason: 'муддат ўтган');
      expect(_rice('c', contract: false).isContracted(today), false);
      expect(_flour.seller, isNull);
    });

    test('тартиб (CONFIRMED): вилоятга етказиладиган + мавжуд → нарх ўсиши; тугаган, кейин бошқа вилоят', () {
      final ids = smSortFarmerOffers(_offers().where((o) => o.varietyId == 'lazer'), buyerRegionId: 'xorazm').map((o) => o.id).toList();
      expect(ids, ['r_nocontract', 'r_cheap', 'r_exp', 'r_oos', 'r_far']);
    });
  });

  group('контроллер', () {
    test('дарвоза ёпиқ — шартномали деҳқон таклифлари каталогда йўқ, шартномасиз гуруч (эга 2026-12-07) — бор; очиқ — ҳаммаси', () {
      expect(_ctl(access: _accessOff).offersByGroup['rice']!.map((o) => o.id).toList(), ['r_nocontract']);
      expect(_ctl().offersByGroup['rice']!.length, 6);
      expect(_ctl(access: _accessOff).offersByGroup['flour']!.length, 1, reason: 'оддий гуруҳ ўзгармайди');
    });

    test('эга 2026-12-07 «гуруч ҳам оддий маҳсулот»: шартномасиз / муддати ўтган гуруч — деҳқон таклифи ЭМАС', () {
      final c = _ctl();
      expect(c.isFarmerOffer(c.offers['r_cheap']), true);
      expect(c.isFarmerOffer(c.offers['r_nocontract']), false);
      expect(c.isFarmerOffer(c.offers['flour1']), false);
      // Чегара: шартнома муддати кеча тугаган — оддий.
      final yesterday = smTashkentDateKey(DateTime.now().subtract(const Duration(days: 1)));
      final exp = SupermarketController(api: FakeSupermarketApi(access: _accessOn))
        ..setCatalogForTest(_tx, [_rice('r_old', until: yesterday)], access: _accessOn);
      expect(exp.isFarmerOffer(exp.offers['r_old']), false);
      expect(exp.hasFarmerOffers('rice'), false);
      expect(c.hasFarmerOffers('rice'), true);
    });

    test('эга 2026-12-07: шартномасиз гуруч — ОДДИЙ бўлак (мавжуд 2 %), нарх кафолати йўқ', () {
      final c = _ctl(cart: SmCart.empty.add('r_nocontract', 2000).add('r_cheap', 2000));
      final parts = c.cartParts;
      expect(parts.map((p) => p.key).toList(), ['', 'farmer']);
      expect(parts[0].cart.lines.map((l) => l.productId).toList(), ['r_nocontract']);
      expect([parts[0].feePercent, parts[1].feePercent], [2, 10]);
      // r_nocontract 2 × 14 000 = 28 000 → 2 % = 560; r_cheap 2 × 17 000 = 34 000 → 10 % = 3 400.
      expect(c.totals.feeEstimate, 3960);
      final now = DateTime.now();
      final h = c.honoredFarmerPrices({
        'r_nocontract': (was: 14000, now: 15000),
        'r_cheap': (was: 17000, now: 18000),
      }, now: now);
      expect(h.containsKey('r_nocontract'), false, reason: 'оддий қатор — сервер эски нархни қабул қилмайди');
    });

    test('ҳақ бўлаклари (эга: сават бўлинмайди): оддий қаторлар + БАРЧА деҳқон қаторлари бирга (сервер computeCharge кўзгуси)', () {
      final c = _ctl(cart: SmCart.empty.add('r_exp', 2000).add('flour1', 1000).add('r_cheap', 2000).add('r_alanga', 3000));
      final parts = c.cartParts;
      expect(parts.map((p) => p.key).toList(), ['', 'farmer']);
      expect(parts[1].cart.lines.map((l) => l.productId).toList(), ['r_exp', 'r_cheap', 'r_alanga']);
      expect([parts[0].feePercent, parts[1].feePercent, parts[1].isFarmer], [2, 10, true]);
      expect(parts[1].farmers.map((o) => o.seller!.farmName).toList(), ['Олтин Шоли', 'Навбаҳор ф/х']);
      expect(_ctl().cartParts, isEmpty);
    });

    test('хизмат ҳақи ҳар бўлакда: гуруч 5 кг × 21 000 → 10 % = 10 500; ун 2 кг × 9 000 → 2 % = 360; жами 10 860', () {
      final c = _ctl(cart: SmCart.empty.add('r_exp', 5000).add('flour1', 2000));
      expect([c.totals.goodsTotal, c.totals.feeEstimate], [123000, 10860]);
      expect(_ctl(cart: SmCart.empty.add('r_exp', 5000)).totals.feeEstimate, 10500);
      expect(_ctl(cart: SmCart.empty.add('flour1', 2000)).totals.feeEstimate, 360);
    });

    test('payload: деҳқон таклифига seenPrice (мажбурият 4), оддийга йўқ', () {
      final p = smOrderPayload(
        clientRequestId: 'req-test-0001',
        cart: SmCart.empty.add('r_exp', 2000).add('flour1', 1000),
        address: const {},
        seenPrices: const {'r_exp': 21000},
      );
      final items = (p['items'] as List).cast<Map>();
      expect(items[0]['seenPrice'], 21000);
      expect(items[1].containsKey('seenPrice'), false);
    });
  });

  group('экран', () {
    Future<void> tall(WidgetTester t) async {
      await t.binding.setSurfaceSize(const Size(420, 3200));
      addTearDown(() => t.binding.setSurfaceSize(null));
    }

    testWidgets('гуруҳ: сарлавҳа, изоҳ, фақат шартномалилар, тартиб, бошқа вилоят — етказилмайди, «Бошқа сотувчилар»', (t) async {
      await tall(t);
      final c = _ctl();
      await t.pumpWidget(MaterialApp(home: SmGroupScreen(controller: c, group: _tx.group('rice')!)));
      await t.pumpAndSettle();
      expect(find.text('sm_farmer_group_title'), findsOneWidget, reason: 'тестда lang йўқ — калит');
      expect(_k('sm_farmer_group_note'), findsOneWidget);
      final order = t.widgetList<SmFarmerOfferCard>(find.byType(SmFarmerOfferCard)).map((w) => w.offer.id).toList();
      expect(order, ['r_cheap', 'r_exp', 'r_oos', 'r_far']);
      expect(t.widget<SmFarmerOfferCard>(_k('sm_farmer_offer_r_far')).deliverable, false);
      // Эга 2026-12-01: супермаркетда сотувчи кўрсатилмайди (хўжалик номи ҳам, деҳқон/қайта сотувчи белгиси ҳам).
      expect(_k('sm_farmer_name_r_cheap'), findsNothing);
      expect(_k('sm_farmer_type_r_cheap'), findsNothing);
      final farm = _offers().firstWhere((o) => o.id == 'r_cheap').seller!.farmName;
      expect(find.textContaining(farm), findsNothing);
      expect(_k('sm_farmer_pack_r_cheap_5000'), findsOneWidget);
      expect(_k('sm_farmer_others_title'), findsOneWidget, reason: 'шартномасиз — алоҳида');
      expect(_k('sm_offer_r_nocontract'), findsOneWidget);
      await t.tap(_k('sm_variety_alanga'));
      await t.pumpAndSettle();
      expect(t.widgetList<SmFarmerOfferCard>(find.byType(SmFarmerOfferCard)).map((w) => w.offer.id).toList(), ['r_alanga']);
    });

    testWidgets('қадоқ танлаш → саватга; аралаш сават — сўрамайди, иккаласи қолади (расмийлаштиришда бўлинади)', (t) async {
      await tall(t);
      final c = _ctl(cart: SmCart.empty.add('flour1', 1000));
      await t.pumpWidget(MaterialApp(home: SmGroupScreen(controller: c, group: _tx.group('rice')!)));
      await t.pumpAndSettle();
      await t.tap(_k('sm_farmer_pack_r_cheap_5000'));
      await t.pump();
      await t.tap(_k('sm_offer_add_r_cheap'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(c.cart.lines.map((l) => (l.productId, l.qtyMilli)).toList(), [('flour1', 1000), ('r_cheap', 5000)]);
    });

    testWidgets('расмийлаштириш (эга: сават бўлинмайди): аралаш сават → БИТТА буюртма; деҳқон қаторида seenPrice; ҳақ бўлаклаб кўринади', (t) async {
      await tall(t);
      final api = FakeSupermarketApi(access: _accessOn);
      final c = SupermarketController(api: api);
      c.setCatalogForTest(_tx, _offers(), access: _accessOn, cart: SmCart.empty.add('flour1', 1000).add('r_cheap', 2000));
      c.deliveryArea = const GeoArea(regionId: 'xorazm', districtId: 'gurlan', districtLabel: 'Гурлан');
      var n = 0;
      await t.pumpWidget(MaterialApp(
        home: SmCheckoutScreen(initialPin: kSmTestPin, 
          controller: c,
          balance: Stream.value(1000000),
          keys: IdempotencyKeys(generator: () => 'key-${++n}'),
          pickArea: (_) async => null,
        ),
      ));
      await t.pumpAndSettle();
      expect(_k('sm_farmer_fee'), findsOneWidget);
      expect(_k('sm_farmer_seller_line'), findsNothing, reason: 'эга 2026-12-01: сотувчи номи кўрсатилмайди');
      await t.tap(_k('sm_confirm'));
      await t.pumpAndSettle();
      expect(api.payloads.length, 1);
      final items = (api.payloads.single['items'] as List).cast<Map>();
      // Эга 2026-12-03: харидор кўрган нарх БАРЧА қаторларда (нарх ошса сервер PRICE_CHANGED, жимгина ечилмайди).
      expect(items.map((m) => [m['productId'], m['seenPrice']]).toList(), [
        ['flour1', 9000],
        ['r_cheap', 17000],
      ]);
      expect(c.cart.isEmpty, true);
    });
    testWidgets('дарвоза ёпиқ — оддий гуруҳ экрани (деҳқон карточкаси йўқ); шартномасиз гуруч сотувда (эга 2026-12-07)', (t) async {
      await tall(t);
      // Витрина карточкаси тест шрифтида (Ahem) деҳқон қўшимчалари билан сиғмайди — оддий шаклдаги гуруч.
      final c = SupermarketController(api: FakeSupermarketApi(access: _accessOff))
        ..setCatalogForTest(_tx, [_rice('r_cheap'), _plainRice('r_nocontract')], access: _accessOff);
      await t.pumpWidget(l10nApp(home: SmGroupScreen(controller: c, group: _tx.group('rice')!)));
      await t.pumpAndSettle();
      expect(find.byType(SmFarmerOfferCard), findsNothing);
      expect(_k('sm_group_soon'), findsNothing);
      expect(_showcaseIds(t), ['r_nocontract'], reason: 'шартномали деҳқонлар — бўлим ёпиқ');
    });

    testWidgets('эга 2026-12-07: бўлим очиқ, лекин шартномали деҳқон йўқ — оддий гуруҳ экрани, «деҳқондан» сарлавҳа/изоҳ/ёзуви йўқ', (t) async {
      await tall(t);
      final c = SupermarketController(api: FakeSupermarketApi(access: _accessOn))
        ..setCatalogForTest(_tx, [_plainRice('r_plain'), _flour], access: _accessOn);
      final d = JsonL10nDelegate();
      await t.pumpWidget(l10nApp(delegate: d, home: SmGroupScreen(controller: c, group: _tx.group('rice')!)));
      await t.pumpAndSettle();
      expect(find.textContaining(d.tr('sm_farmer_row_caption')), findsNothing);
      expect(_k('sm_farmer_group_note'), findsNothing);
      expect(find.byType(SmFarmerOfferCard), findsNothing);
      expect(_showcaseIds(t), ['r_plain']);
      await t.pumpWidget(l10nApp(home: Scaffold(body: SmGroupRow(controller: c, group: _tx.group('rice')!, lang: 'uz_Cyrl'))));
      expect(_k('sm_farmer_row_rice'), findsNothing);
    });

    testWidgets('категория қатори: «Деҳқондан тўғридан-тўғри» изоҳи фақат очиқ бўлганда', (t) async {
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SmGroupRow(controller: _ctl(), group: _tx.group('rice')!, lang: 'uz_Cyrl'))));
      expect(_k('sm_farmer_row_rice'), findsOneWidget);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SmGroupRow(controller: _ctl(access: _accessOff), group: _tx.group('rice')!, lang: 'uz_Cyrl'))));
      expect(_k('sm_farmer_row_rice'), findsNothing);
    });

    testWidgets('катта шрифт 1.5 / 320 px — деҳқон карточкаси overflow йўқ', (t) async {
      await t.binding.setSurfaceSize(const Size(320, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(MaterialApp(
        builder: (context, child) =>
            MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)), child: child!),
        home: SmGroupScreen(controller: _ctl(), group: _tx.group('rice')!),
      ));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  });

  group('ҳамкор шакли', () {
    Map<String, dynamic>? form({String packs = '', String harvest = '', String minQty = ''}) {
      final r = smPartnerOfferFromForm(
        sku: 'rice-1',
        groupId: 'rice',
        varietyId: 'lazer',
        varietyNames: n('Лазер'),
        qualityNames: const {},
        packLabel: '',
        price: '18000',
        stock: '500',
        status: 'active',
        packs: packs,
        harvestYear: harvest,
        minQty: minQty,
        description: 'Саралаган',
        imageUrls: const ['https://x/a.jpg'],
      );
      return r.problems.isEmpty ? r.offer : {'problems': r.problems};
    }

    test('қадоқлар/ҳосил/минимум/сурат/тавсиф — offer га', () {
      final o = form(packs: '1, 2, 3, 5, 10', harvest: '2026', minQty: '2')!;
      expect([o['smPacks'], o['smHarvestYear'], o['smMinQty'], o['imageUrls'], o['description']],
          [[1, 2, 3, 5, 10], 2026, 2, ['https://x/a.jpg'], 'Саралаган']);
    });

    test('нотўғри: камаювчи қадоқ, 1999 йил, 0 минимум', () {
      expect(form(packs: '5, 2')!['problems'], contains('smp_err_packs'));
      expect(form(harvest: '1999')!['problems'], contains('smp_err_harvest_year'));
      expect(form(minQty: '0')!['problems'], contains('smp_err_min_qty'));
    });
  });

  group('оммавий оферта (ҳамкор)', () {
    final info = SmFarmerOfferInfo.fromMap(const {
      'offerVersion': 'rice-offer-v1',
      'text': {
        'uz_Cyrl': ['Оферта матни', '1. Ҳажм'],
        'uz_Latn': ['Oferta matni', '1. Hajm'],
        'ru': ['Текст оферты', '1. Объём'],
      },
      'contract': null,
    });

    test('модел: шартнома йўқ / жорий версия / тўхтатилган', () {
      expect([info.contract, info.active, info.acceptedCurrent, info.textFor('ru').first], [null, false, false, 'Текст оферты']);
      final on = SmFarmerOfferInfo.fromMap(const {
        'offerVersion': 'rice-offer-v1',
        'text': {},
        'contract': {'active': true, 'status': 'active', 'offerVersion': 'rice-offer-v1', 'contractNo': 'OF-1'},
      });
      expect([on.active, on.acceptedCurrent], [true, true]);
    });

    testWidgets('ойна (эга: маълумот профилдан): форма йўқ, профил кўринади; розилик → тасдиқ фақат версия билан', (t) async {
      await t.binding.setSurfaceSize(const Size(800, 2000));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final svc = _FakePartnerSvc();
      final withProfile = SmFarmerOfferInfo.fromMap(const {
        'offerVersion': 'rice-offer-v1',
        'text': {'uz_Cyrl': ['Оферта матни']},
        'profile': {
          'farmName': 'Олтин Шоли',
          'sellerType': 'farmer',
          'grownArea': 'Гурлан тумани, Хоразм вилояти',
          'pickup': {'address': 'Навбаҳор МФЙ, омбор'},
          'missing': [],
        },
      });
      String? result;
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async =>
                result = await showDialog<String>(context: ctx, builder: (_) => SmFarmerOfferDialog(service: svc, info: withProfile)),
            child: const Text('open'),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.byType(TextField), findsNothing, reason: 'деҳқон ҳеч нарса киритмайди');
      expect(find.textContaining('Олтин Шоли'), findsOneWidget);
      bool enabled() => t.widget<FilledButton>(_k('smp_farm_accept')).onPressed != null;
      expect(enabled(), false, reason: 'розилик белгисиз');
      await t.tap(_k('smp_farm_agree'));
      await t.pump();
      expect(enabled(), true);
      await t.tap(_k('smp_farm_accept'));
      await t.pumpAndSettle();
      expect([result, svc.accepted], ['OF-TEST', 'rice-offer-v1']);
    });

    testWidgets('ойна: профилда етишмаса — «тўлдиринг», тасдиқ тугмаси ўчиқ', (t) async {
      final missing = SmFarmerOfferInfo.fromMap(const {
        'offerVersion': 'rice-offer-v1',
        'text': {'uz_Cyrl': ['Оферта']},
        'profile': {'farmName': 'X', 'missing': ['address', 'location']},
      });
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SmFarmerOfferDialog(service: _FakePartnerSvc(), info: missing))));
      await t.pumpAndSettle();
      expect(_k('smp_farm_missing'), findsOneWidget);
      expect(_k('smp_farm_agree'), findsNothing);
      expect(t.widget<FilledButton>(_k('smp_farm_accept')).onPressed, isNull);
    });  });

  test('курьер: OrderModel.smPickups — бир нечта олиш жойи', () {
    final fs = FakeFirebaseFirestoreDoc({
      'type': 'platform',
      'items': const [],
      'smPickups': [
        {'label': 'Олтин Шоли', 'address': 'Навбаҳор МФЙ, омбор', 'lat': 41.85, 'lng': 60.4},
        {'label': 'Янги Ҳаёт', 'address': 'Янгиобод МФЙ'},
      ],
    });
    final o = OrderModel.fromDoc(fs);
    expect([o.hasPickup, o.pickups.length, o.firstPickup!.text, o.firstPickup!.lat, o.hasPickupCoordinates, o.pickups[1].hasCoordinates],
        [true, 2, 'Олтин Шоли — Навбаҳор МФЙ, омбор', 41.85, true, false]);
    expect(OrderModel.fromDoc(FakeFirebaseFirestoreDoc(const {'type': 'platform', 'items': []})).hasPickup, false);
  });
}

class _FakePartnerSvc extends SmPartnerService {
  String? accepted;

  @override
  Future<String> acceptFarmerOffer(String offerVersion) async {
    accepted = offerVersion;
    return 'OF-TEST';
  }
}

/// Минимал DocumentSnapshot (OrderModel.fromDoc фақат id ва data() ўқийди).
// ignore: subtype_of_sealed_class
class FakeFirebaseFirestoreDoc implements DocumentSnapshot<Map<String, dynamic>> {
  FakeFirebaseFirestoreDoc(this._data);
  final Map<String, dynamic> _data;
  @override
  String get id => 'o1';
  @override
  Map<String, dynamic>? data() => _data;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
