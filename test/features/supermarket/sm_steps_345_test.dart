// 3-5-қадамлар (эга 2026-12-01): таклиф саҳифаси, гуруҳ хусусиятлари, ёнма-ён солиштириш.
import 'package:ava_gurlan/features/admin_web/services/admin_supermarket_service.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_showcase.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_group_compare_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_group_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_offer_detail_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sm_fixture.dart';

Map<String, String> _n(String s) => {'uz_Cyrl': s, 'uz_Latn': s, 'ru': s};

final _attrs = [
  {'key': 'cut', 'names': _n('Қисми'), 'type': 'select', 'required': true, 'options': [
    {'id': 'leg', 'names': _n('Сон')},
    {'id': 'ribs', 'names': _n('Қовурға')},
  ]},
  {'key': 'fat_pct', 'names': _n('Ёғлилиги'), 'type': 'number', 'unit': '%'},
  {'key': 'slaughter_date', 'names': _n('Сўйилган санаси'), 'type': 'date'},
  {'key': 'origin', 'names': _n('Келиб чиқиши'), 'type': 'text'},
];

final _tx = SmTaxonomy.fromMap({
  'categories': [
    {'id': 'meat_fish', 'order': 1, 'icon': 'meat', 'names': _n('Гўшт'), 'groups': [
      {'id': 'beef', 'order': 1, 'names': _n('Мол гўшти'), 'unit': 'kg', 'step': 0.5, 'weighed': true, 'attrs': _attrs},
      {'id': 'fish', 'order': 2, 'names': _n('Балиқ'), 'unit': 'kg', 'step': 0.5, 'weighed': true},
    ]},
  ],
});

SmOffer _o(String id, int price, {Map<String, Object> attrs = const {}, List<String> imgs = const ['https://x/1.jpg'], String status = 'active', bool sample = false, num stock = 40, String group = 'beef'}) =>
    SmOffer.fromMap(id, {
      'name': 'Лаҳм $id',
      'smGroupId': group,
      'smVariety': {'id': 'lean', 'names': _n('Лаҳм')},
      'smQuality': _n('Олий'),
      'smHarvestYear': 2026,
      'unit': 'kg',
      'qtyStep': 0.5,
      'weighed': true,
      'smStatus': status,
      'stock': stock,
      'price': price,
      'imageUrls': imgs,
      'description': 'Янги сўйилган, маҳаллий.',
      if (sample) 'smSample': true,
      'smAttrs': attrs,
    });

final _offers = [
  _o('b1', 90000, attrs: {'cut': 'leg', 'fat_pct': 12.5, 'slaughter_date': '2026-12-01', 'origin': 'Гурлан'}, imgs: const ['https://x/1.jpg', 'https://x/2.jpg', 'https://x/3.jpg']),
  _o('b2', 85000, attrs: {'cut': 'ribs'}),
  _o('b3', 95000, attrs: {'cut': 'leg', 'origin': 'Урганч'}),
  _o('b4', 99000, attrs: {'cut': 'ribs'}),
  _o('f1', 40000, group: 'fish'),
];

SupermarketController _ctl() {
  final c = SupermarketController(api: FakeSupermarketApi());
  c.setCatalogForTest(_tx, _offers, access: const SmAccess(allowed: true, weighHoldPercent: 10));
  return c;
}

Finder _k(String k) => find.byKey(ValueKey(k));

Future<void> _big(WidgetTester t) async {
  await t.binding.setSurfaceSize(const Size(420, 2600));
  addTearDown(() => t.binding.setSurfaceSize(null));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'user_phone': '+998901234567'}));

  test('йўриқнома ② (эга 2026-12-20, «кўриб қидириш»): «Бугунги нархлар»даги ≥ 2 таклифли биринчи гуруҳ', () {
    Map<String, List<SmOffer>> by(List<SmOffer> l) {
      final m = <String, List<SmOffer>>{};
      for (final o in l) {
        (m[o.groupId] ??= []).add(o);
      }
      return m;
    }

    expect(smGuideCompareGroup(_tx, by(_offers))?.id, 'beef');
    expect(smGuideCompareGroup(_tx, by([_o('b1', 90000), _o('f1', 40000, group: 'fish'), _o('f2', 41000, group: 'fish')]))?.id,
        'fish', reason: 'биринчи гуруҳда 1 та — кейингиси');
    expect(smGuideCompareGroup(_tx, by([_o('b1', 90000), _o('f1', 40000, group: 'fish')])), isNull,
        reason: 'ҳар гуруҳда 1 тадан — таққослаш йўқ');
    expect(smGuideCompareGroup(_tx, const {}), isNull);
  });

  group('4-қадам: хусусиятлар (соф)', () {
    test('SmGroupAttr: таъриф ўқилади; кўрсатиш — вариант номи, сон+бирлик, сана dd.MM.yyyy, бўш — ""', () {
      final a = {for (final x in _tx.group('beef')!.attrs) x.key: x};
      expect(a.keys, ['cut', 'fat_pct', 'slaughter_date', 'origin']);
      expect(a['cut']!.required, isTrue);
      expect(a['cut']!.display('ribs', 'uz_Cyrl'), 'Қовурға');
      expect(a['cut']!.display('neck', 'uz_Cyrl'), '', reason: 'номаълум вариант кўрсатилмайди');
      expect(a['fat_pct']!.display(12.5, 'uz_Cyrl'), '12,5 %');
      expect(a['fat_pct']!.display(3, 'uz_Cyrl'), '3 %');
      expect(a['slaughter_date']!.display('2026-12-01', 'uz_Cyrl'), '01.12.2026');
      expect(a['origin']!.display('  ', 'uz_Cyrl'), '');
      expect(_tx.group('fish')!.attrs, isEmpty);
      expect(SmGroupAttr.fromMap({'key': 'x', 'type': 'select', 'options': [{'id': 'a', 'names': _n('A')}]}), isNull, reason: '≥2 вариант');
    });

    test('SmOffer.attrs — сервер smAttrs; ҳамкор формаси: мажбурийси бўш — хато, бўшлари юборилмайди', () {
      expect(_offers.first.attrs['fat_pct'], 12.5);
      final defs = _tx.group('beef')!.attrs;
      ({Map<String, dynamic> offer, List<String> problems}) f(Map<String, String> attrs) => smPartnerOfferFromForm(
            sku: 'b-1', groupId: 'beef', varietyId: 'lean', varietyNames: _n('Лаҳм'), qualityNames: const {},
            packLabel: '', price: '90000', stock: '5', status: 'active', imageUrls: const ['https://x/1.jpg'],
            attrs: attrs, groupAttrs: defs,
          );
      expect(f({'origin': 'Гурлан'}).problems, contains('smp_err_attr_required'));
      final ok = f({'cut': 'leg', 'origin': ' Гурлан ', 'fat_pct': '', 'zzz': 'x'});
      expect(ok.problems, isEmpty);
      expect(ok.offer['smAttrs'], {'cut': 'leg', 'origin': 'Гурлан'}, reason: 'бўш ва номаълум калит юборилмайди');
    });

    test('админ таклифи: мажбурий хусусият текшируви; smAttrs фақат тўлдирилганлар', () {
      SmOfferDraft d(Map<String, String> attrs) => SmOfferDraft(
            groupId: 'beef', varietyId: 'lean', varietyNames: _n('Лаҳм'), qualityNames: const {}, packLabel: '',
            unit: 'kg', qtyStep: 0.5, weighed: true, stock: 5, status: 'active', price: 90000,
            imageUrls: const ['https://x/1.jpg'], attrs: attrs);
      expect(d(const {}).validate(_tx), contains('Мажбурий хусусият: Қисми'));
      expect(d(const {'cut': 'leg'}).validate(_tx), isEmpty);
      expect(d(const {'cut': 'leg', 'origin': ' '}).toOffer()['smAttrs'], {'cut': 'leg'});
      expect(d(const {}).toOffer().containsKey('smAttrs'), isFalse);
    });

    test('«Етиштирилган жой» битта қатор: таклифдаги region устун, бўлмаса профилдаги grownArea; гуруҳда region йўқ — профил', () {
      final g = SmGroup.fromMap({'id': 'onion', 'names': _n('Пиёз'), 'unit': 'kg', 'attrs': [
        {'key': kSmAreaAttrKey, 'names': _n('Етиштирилган жойи'), 'type': 'text'},
      ]}, 'vegetables')!;
      SmOffer o(Map<String, Object> attrs) => SmOffer.fromMap('o', {
            'smGroupId': 'onion', 'unit': 'kg', 'price': 3000, 'smAttrs': attrs,
            'smSeller': {'farmName': 'Фермер', 'type': 'farmer', 'grownArea': 'Гурлан'},
          });
      expect(smOfferArea(o({kSmAreaAttrKey: 'Шовот'}), g, 'uz_Cyrl'), 'Шовот');
      expect(smOfferArea(o(const {}), g, 'uz_Cyrl'), 'Гурлан');
      expect(smOfferArea(o({kSmAreaAttrKey: 'Шовот'}), _tx.group('fish'), 'uz_Cyrl'), 'Гурлан', reason: 'гуруҳда таъриф йўқ');
    });
  });

  group('3-қадам: таклиф саҳифаси', () {
    testWidgets('гуруҳ карточкаси босилса — саҳифа: расмлар (1/3), нарх, «Маҳсулот ҳақида» + хусусиятлар, тавсиф, саватга', (t) async {
      await _big(t);
      final c = _ctl();
      await t.pumpWidget(MaterialApp(home: SmGroupScreen(controller: c, group: _tx.group('beef')!)));
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: _k('sm_card_b1'), matching: find.byType(InkWell)).first);
      await t.pumpAndSettle();
      expect(find.byType(SmOfferDetailScreen), findsOneWidget);
      expect(find.text('1 / 3'), findsOneWidget);
      expect(_k('sm_detail_row_variety'), findsOneWidget);
      expect(_k('sm_detail_row_harvest'), findsOneWidget);
      expect(find.descendant(of: _k('sm_detail_row_attr_cut'), matching: find.text('Сон')), findsOneWidget);
      expect(find.descendant(of: _k('sm_detail_row_attr_fat_pct'), matching: find.text('12,5 %')), findsOneWidget);
      expect(find.descendant(of: _k('sm_detail_row_attr_slaughter_date'), matching: find.text('01.12.2026')), findsOneWidget);
      expect(_k('sm_detail_desc'), findsOneWidget);
      expect(_k('sm_weighed_note'), findsOneWidget);
      await t.tap(_k('sm_qty_inc'));
      await t.pump();
      await t.tap(_k('sm_detail_add'));
      await t.pump();
      expect(c.cart.qtyOf('b1'), 1000);
      expect(_k('sm_added_snack'), findsOneWidget);
    });

    testWidgets('намуна — «Намуна», саватга тугмаси йўқ; хусусиятсиз гуруҳ — хусусият қаторлари йўқ', (t) async {
      await _big(t);
      final c = _ctl();
      await t.pumpWidget(MaterialApp(home: SmOfferDetailScreen(controller: c, offer: _o('s1', 1000, sample: true))));
      await t.pumpAndSettle();
      expect(_k('sm_detail_unavailable'), findsOneWidget);
      expect(_k('sm_detail_add'), findsNothing);
      await t.pumpWidget(MaterialApp(home: SmOfferDetailScreen(key: const ValueKey('f'), controller: c, offer: _offers.last)));
      await t.pumpAndSettle();
      expect(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('sm_detail_row_attr_')), findsNothing);
    });
  });

  // Эга 2026-12-02: ⇄ — гуруҳнинг БАРЧА таклифлари арзонидан; қўшилгач солиштириш ёпилади; саватдагиси «✓ N».
  group('солиштириш (гуруҳ)', () {
    test('тартиб: сотиладиганлар аввал, қадоқда 1 бирлик нархи бўйича; «энг арзон» — фақат якка энг арзон', () {
      SmOffer p(String id, int price, {num? packQty, String status = 'active'}) => SmOffer.fromMap(id, {
            'smGroupId': 'rice', 'unit': packQty == null ? 'kg' : 'pack', 'qtyStep': 1, 'smStatus': status, 'stock': 50,
            'price': price, if (packQty != null) 'packQty': packQty, if (packQty != null) 'packUnit': 'kg',
          });
      final list = smCompareGroupOffers([p('kg24', 24000), p('bag5', 110000, packQty: 5), p('oos', 1000, status: 'out_of_stock'), p('kg27', 27000)]);
      expect(list.map((o) => o.id), ['bag5', 'kg24', 'kg27', 'oos'], reason: '5 кг қоп = 22 000/кг — энг арзон; тугагани охирида');
      expect(smCheapestComparableId(list), 'bag5');
      expect(smCheapestComparableId(smCompareGroupOffers([p('a', 1000), p('b', 1000)])), isNull, reason: 'тенг — белги йўқ');
      expect(smCheapestComparableId(smCompareGroupOffers([p('a', 1000)])), isNull, reason: 'битта таклиф — белги йўқ');
    });

    testWidgets('⇄ → барча таклифлар арзонидан, бошқа гуруҳ йўқ; «+» → миқдор → саватга → экран ёпилади, карточкада «✓»', (t) async {
      await _big(t);
      final c = _ctl();
      await t.pumpWidget(MaterialApp(home: SmGroupScreen(controller: c, group: _tx.group('beef')!)));
      await t.pumpAndSettle();
      await t.tap(_k('sm_card_compare_b3'));
      await t.pumpAndSettle();
      expect(find.byType(SmGroupCompareScreen), findsOneWidget);
      final rows = t.widgetList<Material>(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('sm_gc_row_')));
      expect(rows.map((w) => '${(w.key as ValueKey).value}'), ['sm_gc_row_b2', 'sm_gc_row_b1', 'sm_gc_row_b3', 'sm_gc_row_b4'],
          reason: 'танланган (b3) тепага чиқмайди; f1 — бошқа гуруҳ');
      expect(_k('sm_gc_cheapest_b2'), findsOneWidget);
      // Эга 2026-12-03: қаторда гуруҳ хусусиятларидан биринчи 2 таси (b1: Қисми = Сон, Ёғлилиги = 12,5 %).
      expect(t.widget<Text>(_k('sm_gc_attrs_b1')).data, contains('Сон · 12,5 %'));
      expect(t.widget<Text>(_k('sm_gc_attrs_b1')).data, isNot(contains('01.12.2026')), reason: 'фақат 2 таси');
      await t.tap(_k('sm_gc_add_b3'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_offer_add_b3'));
      await t.pumpAndSettle();
      expect(c.cart.qtyOf('b3'), 500);
      expect(find.byType(SmGroupCompareScreen), findsNothing, reason: 'қўшилгач олдинги экранга');
      expect(_k('sm_added_snack'), findsOneWidget);
      expect(_k('sm_card_incart_b3'), findsOneWidget);
      expect(_k('sm_card_add_b3'), findsNothing);
    });

    testWidgets('саватдагиси яширилмайди — «✓ 1 кг»; босилса миқдор алмаштирилади (қўшилмайди), экран қолади', (t) async {
      await _big(t);
      final c = _ctl()..addToCart('b1', 1000);
      await t.pumpWidget(MaterialApp(home: SmGroupCompareScreen(controller: c, group: _tx.group('beef')!)));
      await t.pumpAndSettle();
      expect(find.descendant(of: _k('sm_gc_incart_b1'), matching: find.textContaining('1')), findsOneWidget);
      await t.tap(_k('sm_gc_incart_b1'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_qty_inc'));
      await t.pump();
      await t.tap(_k('sm_offer_add_b1'));
      await t.pumpAndSettle();
      expect(c.cart.qtyOf('b1'), 1500);
      expect(find.byType(SmGroupCompareScreen), findsOneWidget);
    });

    testWidgets('қатор → таклиф саҳифаси → «Саватга» → саҳифа ҳам, солиштириш ҳам ёпилади', (t) async {
      await _big(t);
      final c = _ctl();
      await t.pumpWidget(MaterialApp(home: SmGroupScreen(controller: c, group: _tx.group('beef')!)));
      await t.pumpAndSettle();
      await t.tap(_k('sm_card_compare_b1'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_gc_row_b2'));
      await t.pumpAndSettle();
      expect(find.byType(SmOfferDetailScreen), findsOneWidget);
      await t.tap(_k('sm_detail_add'));
      await t.pumpAndSettle();
      expect(c.cart.qtyOf('b2'), 500);
      expect(find.byType(SmOfferDetailScreen), findsNothing);
      expect(find.byType(SmGroupCompareScreen), findsNothing);
      expect(find.byType(SmGroupScreen), findsOneWidget);
    });

    testWidgets('расм тўлиқ экранда: ← , сават, «＋ Саватга» — қўшилгач расм ёпилади', (t) async {
      await _big(t);
      final c = _ctl();
      await t.pumpWidget(MaterialApp(home: SmOfferDetailScreen(controller: c, offer: _offers.first)));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('sm_detail_photos')));
      await t.pumpAndSettle();
      expect(_k('sm_photo_viewer'), findsOneWidget);
      expect(find.byType(BackButton), findsOneWidget);
      expect(find.byType(SmCartAction), findsWidgets);
      await t.tap(_k('sm_photo_add'));
      await t.pumpAndSettle();
      expect(_k('sm_photo_viewer'), findsNothing);
      expect(c.cart.qtyOf('b1'), 500);
    });

    testWidgets('катта шрифт 1.5 / 320 px — солиштириш экранида overflow йўқ', (t) async {
      await t.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final c = _ctl()..addToCart('b1', 1000);
      await t.pumpWidget(MaterialApp(
        builder: (context, child) =>
            MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)), child: child!),
        home: SmGroupCompareScreen(controller: c, group: _tx.group('beef')!),
      ));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  });
}
