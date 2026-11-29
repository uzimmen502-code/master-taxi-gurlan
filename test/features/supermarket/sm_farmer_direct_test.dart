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
import 'package:ava_gurlan/models/order_model.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    test('дарвоза ёпиқ — деҳқон гуруҳидаги ҳамкор таклифлари каталогда йўқ; очиқ — бор', () {
      expect(_ctl(access: _accessOff).offersByGroup['rice'], isNull);
      expect(_ctl().offersByGroup['rice']!.length, 6);
      expect(_ctl(access: _accessOff).offersByGroup['flour']!.length, 1, reason: 'оддий гуруҳ ўзгармайди');
    });

    test('сават бўлаклари (эга «тузат»): оддий + ҳар деҳқон алоҳида; шу деҳқоннинг икки нави — битта бўлак', () {
      final c = _ctl(cart: SmCart.empty.add('r_exp', 2000).add('flour1', 1000).add('r_cheap', 2000).add('r_alanga', 3000));
      final parts = c.cartParts;
      expect(parts.map((p) => p.key).toList(), ['', 'k1', 'k2']);
      expect(parts[1].cart.lines.map((l) => l.productId).toList(), ['r_exp', 'r_alanga']);
      expect([parts[0].feePercent, parts[1].feePercent, parts[1].isFarmer, parts[1].farmer!.seller!.farmName], [2, 10, true, 'Олтин Шоли']);
      expect(_ctl().cartParts, isEmpty);
    });

    test('хизмат ҳақи ҳар бўлакда: гуруч 5 кг × 21 000 → 10 % = 10 500; ун 2 кг × 9 000 → 2 % = 360; жами 10 860', () {
      final c = _ctl(cart: SmCart.empty.add('r_exp', 5000).add('flour1', 2000));
      expect([c.totals.goodsTotal, c.totals.feeEstimate], [123000, 10860]);
      expect(_ctl(cart: SmCart.empty.add('r_exp', 5000)).totals.feeEstimate, 10500);
      expect(_ctl(cart: SmCart.empty.add('flour1', 2000)).totals.feeEstimate, 360);
    });

    test('бўлакни олиш: removeLines фақат шу қаторларни олади', () {
      final c = _ctl(cart: SmCart.empty.add('r_exp', 2000).add('flour1', 1000));
      c.removeLines(['r_exp']);
      expect(c.cart.lines.map((l) => l.productId).toList(), ['flour1']);
    });

    test('smSumPlaceResults: йиғинди', () {
      final r = smSumPlaceResults(const [
        SmPlaceResult(orderId: 'a', goodsTotal: 18000, fee: 360, hold: 18360),
        SmPlaceResult(orderId: 'b', goodsTotal: 105000, fee: 10500, hold: 115500),
      ]);
      expect([r.goodsTotal, r.fee, r.hold], [123000, 10860, 133860]);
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
      expect(_k('sm_farmer_name_r_cheap'), findsOneWidget);
      expect(_k('sm_farmer_type_r_cheap'), findsOneWidget);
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

    testWidgets('расмийлаштириш: аралаш сават → 2 буюртма (ҳар бирининг ўз калити; деҳқонда seenPrice); 2-си хато — 1-си саватдан олинган, қисман хабар', (t) async {
      await tall(t);
      final api = FakeSupermarketApi(access: _accessOn);
      final c = SupermarketController(api: api);
      c.setCatalogForTest(_tx, _offers(), access: _accessOn, cart: SmCart.empty.add('flour1', 1000).add('r_cheap', 2000));
      c.deliveryArea = const GeoArea(regionId: 'xorazm', districtId: 'gurlan', districtLabel: 'Гурлан');
      api.placeResults.addAll([
        const SmPlaceResult(orderId: 'o1', goodsTotal: 9000, fee: 180, hold: 9180),
        const SmCallError('sm_err_price_changed', 'PRICE_CHANGED'),
      ]);
      var n = 0;
      await t.pumpWidget(MaterialApp(
        home: SmCheckoutScreen(
          controller: c,
          balance: Stream.value(1000000),
          keys: IdempotencyKeys(generator: () => 'key-${++n}'),
          pickArea: (_) async => null,
        ),
      ));
      await t.pumpAndSettle();
      expect(_k('sm_orders_will_split'), findsOneWidget);
      expect(_k('sm_farmer_fee_k2'), findsOneWidget);
      await t.tap(_k('sm_confirm'));
      await t.pumpAndSettle();
      expect(api.payloads.length, 2);
      expect(api.payloads[0]['clientRequestId'] != api.payloads[1]['clientRequestId'], true);
      final i0 = (api.payloads[0]['items'] as List).cast<Map>();
      final i1 = (api.payloads[1]['items'] as List).cast<Map>();
      expect([i0.single['productId'], i0.single.containsKey('seenPrice')], ['flour1', false]);
      expect([i1.single['productId'], i1.single['seenPrice']], ['r_cheap', 17000]);
      expect(c.cart.lines.map((l) => l.productId).toList(), ['r_cheap'], reason: '1-буюртма саватдан олинди');
      expect(_k('sm_orders_partial'), findsOneWidget);
    });

    testWidgets('дарвоза ёпиқ — оддий гуруҳ экрани (деҳқон карточкаси йўқ)', (t) async {
      final c = _ctl(access: _accessOff);
      await t.pumpWidget(MaterialApp(home: SmGroupScreen(controller: c, group: _tx.group('rice')!)));
      await t.pumpAndSettle();
      expect(find.byType(SmFarmerOfferCard), findsNothing);
      expect(_k('sm_group_soon'), findsOneWidget);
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

    testWidgets('ойна: матн кўринади; маълумот + GPS + розилик бўлмаса — тугма ўчиқ; тасдиқ → сервисга тўғри маълумот', (t) async {
      await t.binding.setSurfaceSize(const Size(800, 2000));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final svc = _FakePartnerSvc();
      String? result;
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async => result = await showDialog<String>(
              context: ctx,
              builder: (_) => SmFarmerOfferDialog(service: svc, info: info, locate: () async => (lat: 41.85, lng: 60.4)),
            ),
            child: const Text('open'),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.text('Оферта матни'), findsOneWidget);
      bool enabled() => t.widget<FilledButton>(_k('smp_farm_accept')).onPressed != null;
      expect(enabled(), false);
      await t.enterText(_k('smp_farm_name'), 'Олтин Шоли');
      await t.enterText(_k('smp_farm_grown'), 'Гурлан, Навбаҳор');
      await t.enterText(_k('smp_farm_volume'), '3000');
      await t.enterText(_k('smp_farm_address'), 'Навбаҳор МФЙ, омбор');
      await t.enterText(_k('smp_farm_district'), 'gurlan');
      await t.tap(_k('smp_farm_gps'));
      await t.pumpAndSettle();
      expect(_k('smp_farm_gps_ok'), findsOneWidget);
      expect(enabled(), false, reason: 'розилик белгисиз');
      await t.tap(_k('smp_farm_agree'));
      await t.pump();
      expect(enabled(), true);
      await t.tap(_k('smp_farm_accept'));
      await t.pumpAndSettle();
      expect(result, 'OF-TEST');
      expect(svc.accepted!.$1, 'rice-offer-v1');
      expect(svc.accepted!.$2, {
        'sellerType': 'farmer',
        'farmName': 'Олтин Шоли',
        'grownArea': 'Гурлан, Навбаҳор',
        'committedKg': 3000,
        'pickup': {'districtId': 'gurlan', 'address': 'Навбаҳор МФЙ, омбор', 'lat': 41.85, 'lng': 60.4},
      });
    });
  });

  test('курьер: OrderModel.smPickup — олиш жойи', () {
    final fs = FakeFirebaseFirestoreDoc({
      'type': 'platform',
      'items': const [],
      'smPickup': {'label': 'Олтин Шоли', 'address': 'Навбаҳор МФЙ, омбор', 'lat': 41.85, 'lng': 60.4},
    });
    final o = OrderModel.fromDoc(fs);
    expect([o.hasPickup, o.pickupLabel, o.pickupAddress, o.pickupLat, o.hasPickupCoordinates], [true, 'Олтин Шоли', 'Навбаҳор МФЙ, омбор', 41.85, true]);
    expect(OrderModel.fromDoc(FakeFirebaseFirestoreDoc(const {'type': 'platform', 'items': []})).hasPickup, false);
  });
}

class _FakePartnerSvc extends SmPartnerService {
  (String, Map<String, dynamic>)? accepted;

  @override
  Future<String> acceptFarmerOffer(String offerVersion, Map<String, dynamic> details) async {
    accepted = (offerVersion, details);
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
