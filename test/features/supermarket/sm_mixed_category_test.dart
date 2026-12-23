// Аралаш категориялар (эга 2026-12-01): ҳамкор аниқ гуруҳни танлайди, харидорга категория ичида аралаш + гуруҳ чиплари.
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_showcase.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_department_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_mixed_category_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_products_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/supermarket_home_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_bazaar_widgets.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_showcase_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ev_charging/ev_test_support.dart' show evL10nApp, evUzCyrl;
import 'sm_fixture.dart';

Map<String, String> _n(String s) => {'uz_Cyrl': s, 'uz_Latn': s, 'ru': s};

Map<String, dynamic> _g(String id, String name, {String unit = 'piece', List<String> syn = const []}) =>
    {'id': id, 'order': 1, 'names': _n(name), 'unit': unit, 'step': 1, 'weighed': false, 'synonyms': syn};

final _tx = SmTaxonomy.fromMap({
  'version': 3,
  'categories': [
    {'id': 'vegetables', 'order': 1, 'icon': 'vegetable', 'names': _n('Сабзавотлар'), 'groups': [_g('onion', 'Пиёз', unit: 'kg')]},
    {
      'id': 'personal_hygiene', 'order': 11, 'icon': 'hygiene', 'mixed': true, 'names': _n('Шахсий гигиена'),
      'groups': [_g('soap', 'Совунлар'), _g('toothpaste', 'Тиш пасталари', syn: ['паста']), _g('deodorant', 'Дезодорантлар')],
    },
    {'id': 'baby_care', 'order': 12, 'icon': 'baby', 'mixed': true, 'names': _n('Болалар парвариши'), 'groups': [_g('diapers', 'Тагликлар', unit: 'pack')]},
    {'id': 'laundry_care', 'order': 13, 'icon': 'laundry', 'mixed': true, 'names': _n('Кир ювиш'), 'groups': [_g('laundry', 'Кукунлар', unit: 'pack')]},
    {'id': 'cookware', 'order': 16, 'icon': 'cookware', 'mixed': true, 'names': _n('Идиш-товоқлар'), 'groups': [_g('kazan', 'Қозонлар')]},
  ],
});

SmOffer _o(String id, String group, int price, {String name = '', String status = 'active'}) => SmOffer.fromMap(id, {
      'name': name.isEmpty ? id : name,
      'smGroupId': group,
      'unit': 'piece',
      'qtyStep': 1,
      'smStatus': status,
      'stock': 20,
      'price': price,
    });

final _offers = [
  _o('s1', 'soap', 6500, name: 'Хўжалик совуни'),
  _o('s2', 'soap', 4000, name: 'Атир совун'),
  _o('t1', 'toothpaste', 12000, name: 'Тиш пастаси 100 мл'),
  _o('t2', 'toothpaste', 9000, name: 'Болалар пастаси', status: 'out_of_stock'),
  _o('o1', 'onion', 3000, name: 'Пиёз'),
];

SupermarketController _ctl() {
  final c = SupermarketController(api: FakeSupermarketApi());
  c.setCatalogForTest(_tx, _offers, access: const SmAccess(allowed: true));
  return c;
}

Widget _app(Widget w) => MaterialApp(home: w);
Finder _k(String k) => find.byKey(ValueKey(k));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'user_phone': '+998901234567'}));

  group('соф ҳисоб', () {
    test('SmCategory.mixed — сервер белгиси; йўқ бўлса false', () {
      expect(_tx.category('personal_hygiene')!.mixed, isTrue);
      expect(_tx.category('vegetables')!.mixed, isFalse);
    });

    test('сукут йўналишлар — Б вариант: гигиена+болалар, кир+тозалаш, қолганлари уй-рўзғор; қолгани озиқ-овқат', () {
      final d = {for (final x in _tx.departments) x.id: x.categoryIds};
      expect(d['food'], ['vegetables']);
      expect(d['hygiene_kids'], ['personal_hygiene', 'baby_care']);
      expect(d['household_chem'], ['laundry_care']);
      expect(d['home_goods'], ['cookware']);
      expect(d['perfume'], isEmpty);
    });

    test('smMixedOffers: барча гуруҳлар бирга, сотиладиганлар аввал арзонидан; чип; қидирув (синоним ҳам)', () {
      final cat = _tx.category('personal_hygiene')!;
      final by = _ctl().offersByGroup;
      expect(smMixedOffers(cat, by).map((o) => o.id), ['s2', 's1', 't1', 't2']);
      expect(smMixedOffers(cat, by, sort: SmOfferSort.priceDesc).map((o) => o.id), ['t1', 's1', 's2', 't2']);
      expect(smMixedOffers(cat, by, groupId: 'toothpaste').map((o) => o.id), ['t1', 't2']);
      expect(smMixedOffers(cat, by, query: 'хўжалик').map((o) => o.id), ['s1']);
      expect(smMixedOffers(cat, by, query: 'паста').map((o) => o.id).toSet(), {'t1', 't2'});
      expect(smGroupsWithOffers(cat, by).map((g) => g.id), ['soap', 'toothpaste'], reason: 'дезодорантда таклиф йўқ');
      final s = smCategorySummary(cat, by);
      expect([s.count, s.cheapest], [4, 4000]);
    });
  });

  group('йўналиш бутунича аралаш (эга 2026-12-02)', () {
    test('ҳамма категорияси аралаш — битта виртуал категория, гуруҳлар тартибда', () {
      final d = _tx.departments.firstWhere((x) => x.id == 'hygiene_kids');
      final m = _tx.departmentMixed(d)!;
      expect(m.id, 'dept_hygiene_kids');
      expect(m.mixed, isTrue);
      expect(m.groups.map((g) => g.id), ['soap', 'toothpaste', 'deodorant', 'diapers']);
    });

    test('аралаш бўлмаган категорияси бор (Озиқ-овқат) ва бўш йўналиш — null', () {
      expect(_tx.departmentMixed(_tx.departments.firstWhere((x) => x.id == 'food')), isNull);
      expect(_tx.departmentMixed(_tx.departments.firstWhere((x) => x.id == 'perfume')), isNull);
      final tx = SmTaxonomy.fromMap({
        'categories': [
          {'id': 'personal_hygiene', 'order': 1, 'icon': 'h', 'mixed': true, 'names': _n('Г'), 'groups': [_g('soap', 'С')]},
          {'id': 'misc', 'order': 2, 'icon': 'm', 'names': _n('Аралаш эмас'), 'groups': [_g('x', 'Х')]},
        ],
        'departments': [
          {'id': 'd', 'order': 0, 'names': _n('Д'), 'categoryIds': ['personal_hygiene', 'misc']},
        ],
      });
      expect(tx.departmentMixed(tx.departments.single), isNull, reason: 'битта категория аралаш эмас — эски экран');
    });

    test('isFoodGroup: озиқ-овқат гуруҳи — true, бошқа йўналиш — false, номаълум — true', () {
      expect(_tx.isFoodGroup('onion'), isTrue);
      expect(_tx.isFoodGroup('soap'), isFalse);
      expect(_tx.isFoodGroup('kazan'), isFalse);
      expect(_tx.isFoodGroup('nope'), isTrue);
    });

    testWidgets('аралаш йўналиш: йўналиш расми банер (бўлса), йўқ бўлса — банер йўқ', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final m = _tx.departmentMixed(_tx.departments.firstWhere((d) => d.id == 'hygiene_kids'))!;
      await t.pumpWidget(_app(SmMixedCategoryScreen(controller: _ctl(), category: m, heroImageUrl: 'https://img.test/dept.jpg')));
      await t.pump();
      expect(_k('sm_mixed_hero'), findsOneWidget);
      await t.pumpWidget(_app(SmMixedCategoryScreen(key: const ValueKey('b'), controller: _ctl(), category: m)));
      await t.pump();
      expect(_k('sm_mixed_hero'), findsNothing);
    });

    testWidgets('бош экрандан йўналиш — категория плиткасисиз, иккала категория таклифлари битта рўйхатда', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final c = SupermarketController(api: FakeSupermarketApi())
        ..setCatalogForTest(_tx, [..._offers, _o('d1', 'diapers', 90000, name: 'Тагликлар')], access: const SmAccess(allowed: true));
      // Ҳақиқий матнлар (хом калитлар «Бозор | Каталог» тугмасини сарлавҳага сиғдирмайди).
      await t.pumpWidget(evL10nApp(locale: evUzCyrl, home: SupermarketHomeScreen(controller: c)));
      await t.pumpAndSettle();
      await t.tap(_k('sm_dept_hygiene_kids'));
      await t.pumpAndSettle();
      // Эга 2026-12-23: бошқа йўналишлар — сукут «Бозор»; «Каталог» — аввалги аралаш рўйхат.
      expect(find.byType(SmBazaarView), findsOneWidget);
      expect(find.byType(SmMixedCategoryScreen), findsNothing);
      await t.tap(_k('foodcity_mode_catalog'));
      await t.pumpAndSettle();
      expect(find.byType(SmMixedCategoryScreen), findsOneWidget);
      expect(_k('foodcity_mode_bazaar'), findsOneWidget, reason: 'алмаштиргич каталогда ҳам');
      expect(find.byType(SmProductsScreen), findsNothing);
      expect(_k('sm_tile_cat_personal_hygiene'), findsNothing, reason: 'категория плиткаси йўқ');
      final ids = t.widgetList<SmShowcaseOfferCard>(find.byType(SmShowcaseOfferCard)).map((w) => w.offer.id).toSet();
      expect(ids, {'s1', 's2', 't1', 't2', 'd1'});
      expect(_k('sm_mixed_group_diapers'), findsOneWidget);
      expect(_k('sm_mixed_group_deodorant'), findsNothing, reason: 'таклифсиз гуруҳ чипи йўқ');
      await t.ensureVisible(_k('sm_mixed_group_diapers')); // чиплар ёнга сурилади
      await t.pumpAndSettle();
      await t.tap(_k('sm_mixed_group_diapers'));
      await t.pumpAndSettle();
      expect(t.widgetList<SmShowcaseOfferCard>(find.byType(SmShowcaseOfferCard)).map((w) => w.offer.id), ['d1']);
    });

    testWidgets('Озиқ-овқат (эга 2026-12-02) — категориялар рўйхати → категория: таклифлар, ихчам гуруҳ чиплари', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(_app(SupermarketHomeScreen(controller: _ctl())));
      await t.pumpAndSettle();
      await t.tap(_k('sm_dept_food'));
      await t.pumpAndSettle();
      expect(find.byType(SmDepartmentScreen), findsOneWidget);
      expect(find.byType(SmMixedCategoryScreen), findsNothing);
      // Эга 2026-12-23: Супермаркет ичидаги «Озиқ-овқат» ҳам сукут «Бозор» — категориялар «Каталог»да.
      await t.tap(_k('foodcity_mode_catalog'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_dept_cat_vegetables'));
      await t.pumpAndSettle();
      expect(find.byType(SmMixedCategoryScreen), findsOneWidget);
      expect(t.widgetList<SmShowcaseOfferCard>(find.byType(SmShowcaseOfferCard)).map((w) => w.offer.id), ['o1']);
    });

    testWidgets('«Бошқалар ▾»: кўп чипда йиғилган, босилса ҳаммаси; танлангани йиғилганда ҳам кўринади', (t) async {
      String? sel;
      Widget host(String? s) => MaterialApp(
            home: Scaffold(
              body: SmCompactChips(
                collapsedCount: 3,
                items: [(null, 'Ҳаммаси'), for (var i = 0; i < 8; i++) ('g$i', 'Г$i')],
                selectedId: s,
                onSelected: (id) => sel = id,
              ),
            ),
          );
      await t.pumpWidget(host('g6'));
      expect(_k('sm_chip_g1'), findsOneWidget);
      expect(_k('sm_chip_g4'), findsNothing);
      expect(_k('sm_chip_g6'), findsOneWidget, reason: 'танланган');
      await t.tap(_k('sm_chip_more'));
      await t.pump();
      expect(_k('sm_chip_g4'), findsOneWidget);
      expect(_k('sm_chip_more'), findsNothing);
      await t.tap(_k('sm_chip_g4'));
      expect(sel, 'g4');
    });
  });

  group('экранлар', () {
    testWidgets('аралаш экран: гуруҳ ёзуви, чиплар, қидирув, «＋ Саватга»', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final c = _ctl();
      await t.pumpWidget(_app(SmMixedCategoryScreen(controller: c, category: _tx.category('personal_hygiene')!)));
      await t.pumpAndSettle();
      List<String> ids() => t.widgetList<SmShowcaseOfferCard>(find.byType(SmShowcaseOfferCard)).map((w) => w.offer.id).toList();
      expect(ids(), ['s2', 's1', 't1', 't2']);
      expect(t.widget<Text>(_k('sm_card_group_t1')).data, 'Тиш пасталари');
      expect(_k('sm_mixed_group_deodorant'), findsNothing, reason: 'таклифсиз гуруҳ чипи йўқ');
      await t.tap(_k('sm_mixed_group_toothpaste'));
      await t.pumpAndSettle();
      expect(ids(), ['t1', 't2']);
      await t.tap(_k('sm_mixed_group_all'));
      await t.pumpAndSettle();
      await t.enterText(_k('sm_mixed_search'), 'хўжалик');
      await t.pumpAndSettle();
      expect(ids(), ['s1']);
      await t.tap(_k('sm_card_add_s1'));
      await t.pump();
      expect(_k('sm_added_snack'), findsOneWidget);
      expect(c.cart.qtyOf('s1'), 1000);
      await t.enterText(_k('sm_mixed_search'), 'zzz');
      await t.pumpAndSettle();
      expect(_k('sm_mixed_empty'), findsOneWidget);
    });

    testWidgets('қидирувдан гуруҳ — аралаш экран шу чип билан очилади', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final c = _ctl();
      final dep = _tx.departments.firstWhere((d) => d.id == 'hygiene_kids');
      await t.pumpWidget(_app(SmProductsScreen(controller: c, department: dep)));
      await t.pumpAndSettle();
      // Аралаш категориялар — битта категория плиткаси (гуруҳ плиткалари эмас).
      expect(_k('sm_tile_cat_personal_hygiene'), findsOneWidget);
      expect(_k('sm_tile_soap'), findsNothing);
      expect(_k('sm_products_section_personal_hygiene'), findsNothing);
      await t.enterText(_k('sm_products_search'), 'паста');
      await t.pumpAndSettle();
      await t.tap(_k('sm_tile_toothpaste'));
      await t.pumpAndSettle();
      expect(find.byType(SmMixedCategoryScreen), findsOneWidget);
      final ids = t.widgetList<SmShowcaseOfferCard>(find.byType(SmShowcaseOfferCard)).map((w) => w.offer.id).toList();
      expect(ids, ['t1', 't2']);
    });

    testWidgets('категория плиткаси босилса — аралаш рўйхат', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final c = _ctl();
      final dep = _tx.departments.firstWhere((d) => d.id == 'hygiene_kids');
      await t.pumpWidget(_app(SmProductsScreen(controller: c, department: dep)));
      await t.pumpAndSettle();
      await t.tap(_k('sm_tile_cat_personal_hygiene'));
      await t.pumpAndSettle();
      expect(find.byType(SmMixedCategoryScreen), findsOneWidget);
      expect(find.byType(SmShowcaseOfferCard), findsNWidgets(4));
    });

    testWidgets('катта шрифт 1.5 / 320 px — аралаш экранда overflow йўқ', (t) async {
      await t.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: SmMixedCategoryScreen(controller: _ctl(), category: _tx.category('personal_hygiene')!),
      ));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.drag(find.byType(Scrollable).first, const Offset(0, -3000));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });

    testWidgets('плитка расми (эга 2026-12-01): таксономия imageUrl бўлса — шу, бўлмаса таклиф расми', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final tx = SmTaxonomy.fromMap({
        'categories': [
          {'id': 'vegetables', 'order': 1, 'icon': 'v', 'names': _n('Сабзавотлар'), 'groups': [
            {..._g('onion', 'Пиёз', unit: 'kg'), 'imageUrl': 'https://img.test/grp_onion.jpg'},
            _g('potato', 'Картошка', unit: 'kg'),
          ]},
          {'id': 'personal_hygiene', 'order': 11, 'icon': 'h', 'mixed': true, 'imageUrl': 'https://img.test/cat_ph.jpg',
           'names': _n('Шахсий гигиена'), 'groups': [_g('soap', 'Совунлар')]},
        ],
      });
      expect(tx.group('onion')!.imageUrl, 'https://img.test/grp_onion.jpg');
      expect(tx.category('personal_hygiene')!.imageUrl, 'https://img.test/cat_ph.jpg');
      final c = SupermarketController(api: FakeSupermarketApi());
      c.setCatalogForTest(tx, _offers, access: const SmAccess(allowed: true));
      await t.pumpWidget(_app(SmProductsScreen(controller: c)));
      await t.pump();
      String url(String tile) => t.widget<SmCoverImage>(find.descendant(of: _k(tile), matching: find.byType(SmCoverImage))).url;
      expect(url('sm_tile_onion'), 'https://img.test/grp_onion.jpg');
      expect(url('sm_tile_potato'), '', reason: 'расм ҳам, таклиф ҳам йўқ — ўрин');
      expect(url('sm_tile_cat_personal_hygiene'), 'https://img.test/cat_ph.jpg');
    });
  });
}
