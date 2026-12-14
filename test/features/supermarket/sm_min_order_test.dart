// Энг кам буюртма ва «сотувда» (вазифа 2026-12-14): илова сервер ҲАҚИҚАТАН қабул қиладиган буюртма билан бир хил.
// Сервер (feat/sm-simplify-srv 32b8c6da, functions/supermarket.js — CONFIRMED, коддан):
//  - priceSupermarketOrder: қадам = stepOk(qtyStep) ? qtyStep : 1; q % қадам ≠ 0 → QTY_STEP_INVALID; q > stock → OUT_OF_STOCK.
//  - placeSupermarketOrder: q < smMinQty → MIN_QTY ФАҚАТ smPartnerKey бор таклифда (деҳқон қатори ҳам ҳамкор таклифи —
//    planFarmerOrder smPartnerKey талаб қилади). Ҳамкорсиз таклифдаги smMinQty текширилмайди.
//  - smWaitlistSubscribe: active ВА stock > 0 → ALREADY_AVAILABLE (навбатга ёзилмайди).
// Тунги нарх индекси (sm_price_index_srv.patch: minOrderMilliOf / orderableNow; ҳали merge қилинмаган) — шу қоида.
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_showcase.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_offer_detail_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_farmer_offer_card.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_showcase_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';
import 'sm_fixture.dart';

Map<String, String> _n(String s) => {'uz_Cyrl': s, 'uz_Latn': s, 'ru': s};

/// Сервер ёзадиган шаклдаги таклиф (upsertOfferTx `qtyStep`ни доим ёзади). [partner] бўш — ҳамкорсиз (админ) таклифи.
SmOffer _offer(
  String id, {
  String partner = 'k1',
  num? min,
  num step = 1,
  num? stock = 100,
  String status = 'active',
  bool sample = false,
  bool contract = false,
}) =>
    SmOffer.fromMap(id, {
      'name': 'Гуруч $id',
      'smGroupId': 'rice',
      'smVariety': {'id': 'lazer', 'names': _n('Лазер')},
      'unit': 'kg',
      'qtyStep': step,
      'weighed': false,
      'smStatus': status,
      'price': 15000,
      'imageUrls': ['https://x/a.jpg'],
      if (stock != null) 'stock': stock,
      if (partner.isNotEmpty) 'smPartnerKey': partner,
      if (min != null) 'smMinQty': min,
      if (sample) 'smSample': true,
      if (contract)
        'smSeller': {'type': 'farmer', 'farmName': 'Олтин Шоли', 'regionId': 'xorazm', 'districtId': 'gurlan', 'contract': true},
    });

final _tx = SmTaxonomy.fromMap({
  'categories': [
    {'id': 'grain_flour', 'order': 1, 'names': _n('Ёрма ва ун'), 'groups': [
      {'id': 'rice', 'order': 1, 'names': _n('Гуруч'), 'unit': 'kg', 'step': 1, 'weighed': false},
    ]},
  ],
});

SupermarketController _ctl(List<SmOffer> offers) => SupermarketController(api: FakeSupermarketApi())
  ..setCatalogForTest(_tx, offers, access: const SmAccess(allowed: true, weighHoldPercent: 10));

Finder _k(String k) => find.byKey(ValueKey(k));

Future<void> _big(WidgetTester t) async {
  await t.binding.setSurfaceSize(const Size(420, 2600));
  addTearDown(() => t.binding.setSurfaceSize(null));
}

void main() {
  group('SmOffer.available — ҳамкор минимуми (сервер MIN_QTY)', () {
    test('манфий: қолдиқ минимумдан кам — сотувда ЭМАС (5 кг дан кам — MIN_QTY, 5 кг дан — OUT_OF_STOCK)', () {
      expect(_offer('a', min: 5, stock: 4).available, isFalse);
      expect(_offer('b', min: 5, stock: 4.999).available, isFalse, reason: 'минимумдан 1 г кам');
    });

    test('чегара: қолдиқ = минимум — сотувда', () {
      final o = _offer('a', min: 5, stock: 5);
      expect(o.minOrderMilli, 5000);
      expect(o.available, isTrue);
    });

    test('мусбат: қолдиқ минимумдан кўп — сотувда', () {
      expect(_offer('a', min: 5, stock: 5.001).available, isTrue);
      expect(_offer('b', min: 5, stock: 100).available, isTrue);
    });

    test('минимум йўқ — қадам қоидаси ўзгармаган (чегара = бир қадам)', () {
      expect(_offer('a', stock: 1).available, isTrue);
      expect(_offer('b', stock: 0.999).available, isFalse);
      expect(_offer('c', step: 0.5, stock: 0.5).available, isTrue);
      expect(_offer('d', step: 0.5, stock: 0.499).available, isFalse);
      expect(_offer('e', step: 0.5).minOrderMilli, 500);
    });

    test('минимум бир қадамдан катта эмас — энг кичик миқдор бир қадам', () {
      expect(_offer('a', min: 0.5).minOrderMilli, 1000);
      expect(_offer('b', min: 1).minOrderMilli, 1000);
      expect(_offer('c', min: 1, stock: 1).available, isTrue);
    });

    test('минимум қадамга каррали эмас (ҳамкор формаси кг таклифда қадам юбормайди) — юқорига энг яқин қадам', () {
      // Сервер: 1 кг — MIN_QTY, 1,2 кг — QTY_STEP_INVALID → энг кичик қабул қилинадигани 1,5 кг.
      expect(_offer('a', min: 1.2, step: 0.5).minOrderMilli, 1500);
      expect(_offer('b', min: 1.2, step: 0.5, stock: 1.4).available, isFalse);
      expect(_offer('c', min: 1.2, step: 0.5, stock: 1.5).available, isTrue);
      expect(_offer('d', min: 2.5).minOrderMilli, 3000);
    });

    test('ҳамкорсиз таклифдаги smMinQty серверда текширилмайди — минимум ҳисобга олинмайди', () {
      final o = _offer('a', partner: '', min: 5, stock: 4);
      expect(o.minQtyMilli, 5000, reason: 'ҳужжат қиймати ўқилади');
      expect(o.minOrderMilli, 1000);
      expect(o.available, isTrue, reason: 'сервер 1–4 кг буюртмани қабул қилади');
    });

    test('намуна / яширин / тугаган — минимумдан қатъи назар сотувда эмас', () {
      expect(_offer('s', min: 5, stock: 10, sample: true).available, isFalse);
      final h = _offer('h', min: 5, stock: 10, status: 'hidden');
      expect(h.visible, isFalse);
      expect(h.available, isFalse);
      expect(_offer('o', min: 5, stock: 10, status: 'out_of_stock').available, isFalse);
    });
  });

  group('сервер шартлари кўзгуси', () {
    test('enforcedMinQtyMilli: фақат ҳамкор таклифида ва m > 0 (minQtyProblem)', () {
      expect(_offer('a', min: 5).enforcedMinQtyMilli, 5000);
      expect(_offer('b', min: 0.001).enforcedMinQtyMilli, 1, reason: 'чегара: энг кичик мусбат');
      expect(_offer('c', min: 0).enforcedMinQtyMilli, isNull, reason: 'чегара: 0 — сервер текширмайди');
      expect(_offer('d').enforcedMinQtyMilli, isNull);
      expect(_offer('e', partner: '', min: 5).enforcedMinQtyMilli, isNull, reason: 'ҳамкорсиз');
    });

    test('waitlistOpen: active + stock > 0 — ёпиқ (ALREADY_AVAILABLE); stock 0 / йўқ / out_of_stock — очиқ; намуна — ёпиқ', () {
      expect(_offer('a', min: 5, stock: 4).waitlistOpen, isFalse, reason: 'сотувда эмас, лекин сервер навбатга ёзмайди');
      expect(_offer('b', stock: 0.001).waitlistOpen, isFalse, reason: 'чегара: 0 дан катта');
      expect(_offer('c', stock: 0).waitlistOpen, isTrue, reason: 'чегара: 0');
      expect(_offer('d', stock: null).waitlistOpen, isTrue);
      expect(_offer('e', stock: 5, status: 'out_of_stock').waitlistOpen, isTrue);
      expect(_offer('f', stock: 0, sample: true).waitlistOpen, isFalse);
      expect(_offer('g', stock: 100).available && _offer('g', stock: 100).waitlistOpen, isFalse, reason: 'сотувдаги — навбатсиз');
    });
  });

  group('smQuickAddQty («＋ Саватга») — сервер минимуми билан', () {
    test('каррали бўлмаган минимум — тугма йўқолмайди: юқорига яхлитланган миқдор', () {
      expect(smQuickAddQty(_offer('a', min: 1.2, step: 0.5)), 1500);
    });

    test('ҳамкорсиз таклиф — бир қадам (минимум текширилмайди)', () {
      expect(smQuickAddQty(_offer('a', partner: '', min: 2, step: 0.5)), 500);
      expect(smQuickAddQty(_offer('b', partner: '', min: 5, stock: 4)), 1000);
    });

    test('қолдиқ минимумдан кам — йўқ (сотувда эмас)', () {
      expect(smQuickAddQty(_offer('a', min: 5, stock: 4)), isNull);
    });
  });

  group('экранлар', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('батафсил: «Энг кам харид» = сервер минимуми (1,2 → 1,5 кг); миқдор шундан, «Саватга» ёқиқ', (t) async {
      await _big(t);
      final d = JsonL10nDelegate();
      final kg = d.tr('sm_unit_kg');
      final o = _offer('p', min: 1.2, step: 0.5);
      await t.pumpWidget(l10nApp(delegate: d, home: SmOfferDetailScreen(controller: _ctl([o]), offer: o)));
      await t.pump();
      expect(find.descendant(of: _k('sm_detail_row_min'), matching: find.text('1,5 $kg')), findsOneWidget);
      expect(t.widget<Text>(_k('sm_qty_value')).data, '1,5 $kg');
      expect(t.widget<FilledButton>(_k('sm_detail_add')).onPressed, isNotNull);
    });

    testWidgets('батафсил: ҳамкорсиз таклифдаги smMinQty — «Энг кам харид» қатори йўқ, миқдор бир қадамдан', (t) async {
      await _big(t);
      final d = JsonL10nDelegate();
      final o = _offer('a', partner: '', min: 5);
      await t.pumpWidget(l10nApp(delegate: d, home: SmOfferDetailScreen(controller: _ctl([o]), offer: o)));
      await t.pump();
      expect(_k('sm_detail_row_min'), findsNothing);
      expect(t.widget<Text>(_k('sm_qty_value')).data, '1 ${d.tr('sm_unit_kg')}');
    });

    testWidgets('батафсил: қолдиқ минимумдан кам — «Ҳозир мавжуд эмас», «Саватга» йўқ; навбат тугмаси ҳам йўқ (сервер ALREADY_AVAILABLE)',
        (t) async {
      await _big(t);
      final o = _offer('p', min: 5, stock: 4);
      await t.pumpWidget(l10nApp(home: SmOfferDetailScreen(controller: _ctl([o]), offer: o)));
      await t.pump();
      expect(_k('sm_detail_unavailable'), findsOneWidget);
      expect(_k('sm_detail_add'), findsNothing);
      expect(_k('sm_wait_p'), findsNothing);
    });

    testWidgets('батафсил: тугаган (қолдиқ 0) — навбат тугмаси бор (сервер навбатга ёзади)', (t) async {
      await _big(t);
      final o = _offer('z', min: 5, stock: 0, status: 'out_of_stock');
      await t.pumpWidget(l10nApp(home: SmOfferDetailScreen(controller: _ctl([o]), offer: o)));
      await t.pump();
      expect(_k('sm_detail_unavailable'), findsOneWidget);
      expect(_k('sm_wait_z'), findsOneWidget);
    });

    Widget card(SmOffer o, {ValueChanged<int>? onQuickAdd}) => l10nApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 190,
                height: 330,
                child: SmShowcaseOfferCard(
                  offer: o,
                  groupName: 'Гуруч',
                  lang: 'uz_Latn',
                  now: DateTime(2026, 12, 14),
                  onOpen: () {},
                  onQuickAdd: onQuickAdd ?? (_) {},
                ),
              ),
            ),
          ),
        );

    testWidgets('витрина карточкаси: қолдиқ минимумдан кам — «Ҳозир мавжуд эмас»; «＋ Саватга» ва навбат йўқ', (t) async {
      await t.pumpWidget(card(_offer('p', min: 5, stock: 4)));
      await t.pump();
      expect(_k('sm_card_na_p'), findsOneWidget);
      expect(_k('sm_card_add_p'), findsNothing);
      expect(_k('sm_wait_p'), findsNothing);
    });

    testWidgets('витрина карточкаси: тугаган — навбат тугмаси бор; ҳамкорсиз smMinQty — «＋ Саватга» бир қадам', (t) async {
      await t.pumpWidget(card(_offer('z', min: 5, stock: 0, status: 'out_of_stock')));
      await t.pump();
      expect(_k('sm_card_na_z'), findsOneWidget);
      expect(_k('sm_wait_z'), findsOneWidget);

      int? added;
      await t.pumpWidget(card(_offer('a', partner: '', min: 5, stock: 4), onQuickAdd: (q) => added = q));
      await t.pump();
      expect(_k('sm_card_na_a'), findsNothing);
      expect(_k('sm_card_add_a'), findsOneWidget, reason: 'сервер 1 кг ни қабул қилади');
      await t.tap(_k('sm_card_add_a'));
      expect(added, 1000);
    });

    testWidgets('деҳқон карточкаси: «Энг кам буюртма» ва бошланғич миқдор — сервер минимуми (1,2 кг, қадам 1 → 2 кг)', (t) async {
      await _big(t);
      final d = JsonL10nDelegate();
      final kg = d.tr('sm_unit_kg');
      int? added;
      await t.pumpWidget(l10nApp(
        delegate: d,
        home: Scaffold(
          body: SingleChildScrollView(
            child: SmFarmerOfferCard(
              offer: _offer('f', min: 1.2, contract: true),
              lang: 'uz_Latn',
              farmer: const SmFarmerDirect(enabled: true, groupIds: {'rice'}, feePercent: 10, prepHours: 24),
              deliverable: true,
              onAdd: (q) => added = q,
            ),
          ),
        ),
      ));
      await t.pump();
      expect(find.text(d.tr('sm_farmer_min').replaceAll('{qty}', '2 $kg')), findsOneWidget);
      expect(t.widget<Text>(_k('sm_qty_value')).data, '2 $kg');
      await t.tap(_k('sm_offer_add_f'));
      expect(added, 2000);
    });
  });
}
