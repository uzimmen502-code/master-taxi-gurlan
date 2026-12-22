// FOOD City «Виртуал бозор» (эга 2026-12-22, 1-босқич): бозор бўлимлари, гуруҳ картаси нархи/расми, фақат бор таклифлар,
// саралаш (Арзони / Кўп олинган / Янги / Аввал олгансиз), «Кейинги» тартиби, ақлли белгилар (≤ 2, «Янги» = 7 кун),
// солиштириш ғолиби ва жадвали, «Бозор | Каталог» режими (сават сақланади).
import 'package:ava_gurlan/features/supermarket/data/sm_address_book.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_bazaar.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_cart.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_list.dart' show SmOrderLineRef;
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_checkout_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_department_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_food_city_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_group_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_offer_compare_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/supermarket_home_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_bazaar_widgets.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_widgets.dart';
import 'package:ava_gurlan/models/order_model.dart';
import 'package:ava_gurlan/models/user_address.dart';
import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ev_charging/ev_test_support.dart' show evL10nApp, evUzCyrl;
import 'sm_fixture.dart';

Finder _k(String k) => find.byKey(ValueKey(k));

class _Book extends SmAddressBook {
  _Book(this.saved);

  final List<SmSavedAddress> saved;

  @override
  Future<({List<SmSavedAddress> saved, UserAddress? profile})> load() async => (saved: saved, profile: null);

  @override
  Future<void> remember(List<SmSavedAddress> current, SmSavedAddress a) async {}
}

Map<String, String> _n(String s) => {'uz_Cyrl': s, 'uz_Latn': s, 'ru': s};

SmOffer _o(String id, {String group = 'g1', int price = 5000, num? stock = 100, String status = 'active', int sold = 0, DateTime? created, Map<String, dynamic> extra = const {}}) =>
    SmOffer.fromMap(id, {
      'name': 'N $id',
      'smGroupId': group,
      'unit': 'kg',
      'qtyStep': 1,
      'smStatus': status,
      'price': price,
      if (stock != null) 'stock': stock,
      if (sold > 0) 'smSoldMilli': sold,
      if (created != null) 'createdAt': Timestamp.fromDate(created),
      ...extra,
    });

final _tx = SmTaxonomy.fromMap({
  'version': 1,
  'categories': [
    {
      'id': 'veg',
      'order': 1,
      'names': _n('Сабзавот'),
      'imageUrl': 'https://img/cat_veg.jpg',
      'groups': [
        {'id': 'potato', 'order': 1, 'names': _n('Картошка'), 'unit': 'kg', 'pairs': ['dill', 'onion']},
        {'id': 'onion', 'order': 2, 'names': _n('Пиёз'), 'unit': 'kg', 'imageV': 1766400000000},
        {'id': 'empty', 'order': 3, 'names': _n('Бўш'), 'unit': 'kg'},
        {'id': 'carrot', 'order': 4, 'names': _n('Сабзи'), 'unit': 'kg', 'imageUrl': 'https://img/old_carrot.jpg', 'imageV': 5},
      ],
    },
    {
      'id': 'herbs',
      'order': 2,
      'names': _n('Кўкат'),
      'groups': [
        {'id': 'dill', 'order': 1, 'names': _n('Шивит'), 'unit': 'bunch'},
      ],
    },
  ],
});

void main() {
  final now = DateTime.utc(2026, 12, 22, 12);

  group('соф қоидалар', () {
    test('SmOffer: smSoldMilli/createdAt ўқилади; йўқ/манфий — 0/null; майдонлар рўйхатида', () {
      final o = _o('a', sold: 2500, created: now);
      expect([o.soldMilli, o.createdAt?.toUtc()], [2500, now]);
      final old = SmOffer.fromMap('b', {'smGroupId': 'g', 'price': 1, 'smSoldMilli': -3});
      expect([old.soldMilli, old.createdAt], [0, null]);
      expect(SmOffer.fields, containsAll(['smSoldMilli', 'createdAt']));
    });

    test('бўлимлар: бор таклифи йўқ гуруҳ ва гуруҳсиз категория кўрсатилмайди', () {
      final by = {
        'potato': [_o('p', group: 'potato')],
        'onion': [_o('x', group: 'onion', status: 'out_of_stock')],
        'carrot': [_o('c', group: 'carrot', stock: 0)],
        'dill': [_o('d', group: 'dill', stock: 0)],
      };
      final d = SmDepartment(id: 'food', order: 0, categoryIds: const ['veg', 'herbs']);
      final s = smBazaarSections(_tx, d, by);
      expect([for (final x in s) x.category.id], ['veg']);
      expect([for (final g in s.single.groups) g.id], ['potato']);
    });

    test('карта нархи: энг арзон БОР таклиф, қадоқда — 1 бирлик нархи; бор йўқ — null', () {
      final pack = _o('pk', price: 38000, extra: {'unit': 'pack', 'packQty': 5, 'packUnit': 'kg'}); // 7 600/кг
      expect(smBazaarGroupPrice([_o('a', price: 8000), pack, _o('z', price: 1000, stock: 0)]), (price: 7600, unit: 'kg'));
      expect(smBazaarGroupPrice([_o('z', price: 1000, status: 'out_of_stock')]), isNull);
    });

    test('карта расми: эски тўлиқ imageUrl устун → imageV (bucket) → категория расми → матнли', () {
      final veg = _tx.category('veg');
      expect(smBazaarCardImage(_tx.group('carrot')!, veg, 'b.app'), 'https://img/old_carrot.jpg');
      expect(smBazaarCardImage(_tx.group('onion')!, veg, 'b.app'), contains('sm_grp_onion_1766400000000.jpg'));
      expect(smBazaarCardImage(_tx.group('onion')!, veg, ''), 'https://img/cat_veg.jpg', reason: 'bucket йўқ — категория');
      expect(smBazaarCardImage(_tx.group('potato')!, veg, 'b.app'), 'https://img/cat_veg.jpg');
      expect(smBazaarCardImage(_tx.group('dill')!, _tx.category('herbs'), 'b.app'), '');
    });

    test('саралаш: фақат бор; Арзони / Кўп олинган / Янги (санасиз — охирида) / Аввал олгансиз; тенгликда — арзони', () {
      final list = [
        _o('a', price: 6000, sold: 1000, created: now.subtract(const Duration(days: 1))),
        _o('b', price: 5000, sold: 9000),
        _o('c', price: 7000, sold: 9000, created: now),
        _o('oos', price: 100, stock: 0, sold: 99999),
      ];
      ids(SmBazaarSort s, {Set<String> bought = const {}}) => [for (final o in smBazaarOffers(list, sort: s, bought: bought)) o.id];
      expect(ids(SmBazaarSort.cheap), ['b', 'a', 'c']);
      expect(ids(SmBazaarSort.popular), ['b', 'c', 'a'], reason: 'тенг 9000 — арзони аввал');
      expect(ids(SmBazaarSort.newest), ['c', 'a', 'b']);
      expect(ids(SmBazaarSort.boughtBefore, bought: {'c'}), ['c', 'b', 'a']);
      expect(ids(SmBazaarSort.boughtBefore), ['b', 'a', 'c'], reason: 'тарих бўш — арзони');
    });

    test('«Кейинги»: аввал pairs (бор таклифлиси), кейин категориядаги кейингиси; охирида — null', () {
      final by = {
        'potato': [_o('p', group: 'potato')],
        'onion': [_o('o', group: 'onion')],
        'carrot': [_o('c', group: 'carrot')],
        'dill': [_o('d', group: 'dill', stock: 0)],
      };
      final potato = _tx.group('potato')!;
      expect(smNextGroup(_tx, potato, by)?.id, 'onion', reason: 'dill тугаган — pairs ичида кейингиси');
      expect(smNextGroup(_tx, potato, {...by, 'dill': [_o('d', group: 'dill')]})?.id, 'dill', reason: 'pairs биринчиси');
      expect(smNextGroup(_tx, _tx.group('onion')!, by)?.id, 'carrot', reason: 'empty ўтказилди');
      expect(smNextGroup(_tx, _tx.group('carrot')!, by), isNull);
    });

    test('белгилар: тартиб, энг кўпи 2; «Янги» — 7 кун (чегара), келажак санаси — йўқ', () {
      final fresh = _o('a', created: now.subtract(const Duration(days: 6, hours: 23)));
      expect(smOfferBadges(fresh, cheapestId: 'a', bought: {'a'}, farmer: true, now: now), [SmBadge.cheapest, SmBadge.boughtBefore]);
      expect(smOfferBadges(fresh, cheapestId: null, bought: const {}, farmer: true, now: now), [SmBadge.newOffer, SmBadge.farmer]);
      final week = _o('b', created: now.subtract(const Duration(days: 7)));
      expect(smOfferBadges(week, cheapestId: null, bought: const {}, farmer: false, now: now), isEmpty);
      final future = _o('c', created: now.add(const Duration(hours: 1)));
      expect(smOfferBadges(future, cheapestId: null, bought: const {}, farmer: false, now: now), isEmpty);
      expect(kSmNewDays, 7);
    });

    test('«Энг арзон»: бирлик нархи аниқ энг кичиги; тенг — йўқ', () {
      expect(smBazaarCheapestId([_o('a', price: 5000), _o('b', price: 4000)]), 'b');
      expect(smBazaarCheapestId([_o('a', price: 4000), _o('b', price: 4000)]), isNull);
    });

    test('солиштириш ғолиби: бирлик нархи ва танланган миқдор жами алоҳида; тенг — null', () {
      final a = _o('a', price: 5500);
      final b = _o('b', price: 6000);
      expect(smCompareBest([a, b], {'a': 5000, 'b': 1000}), (perUnit: 'a', total: 'b'));
      expect(smCompareTotal(a, 5000), 27500);
      expect(smCompareBest([a, _o('c', price: 5500)], const {}), (perUnit: null, total: null));
    });

    test('«Аввал олгансиз»: бекор/рад буюртма ва олинган қатор ҳисобланмайди', () {
      SmOrderLineRef l(String id, {bool removed = false}) =>
          (productId: id, groupId: 'g', varietyId: '', price: 1, qtyMilli: 1000, removed: removed);
      final ids = smBoughtBeforeIds([
        (at: now, status: 'delivered', lines: [l('a'), l('r', removed: true)]),
        (at: now, status: 'cancelled', lines: [l('x')]),
        (at: now, status: 'rejected', lines: [l('y')]),
      ]);
      expect(ids, {'a'});
    });
  });

  group('экранлар', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    SupermarketController controller() =>
        SupermarketController(api: FakeSupermarketApi())..setCatalogForTest(smTaxonomyFixture, smOffersFixture(), access: smAccessFixture, cart: SmCart.empty);

    Future<void> tall(WidgetTester t) async {
      await t.binding.setSurfaceSize(const Size(420, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
    }

    testWidgets('FOOD City: сукут «Бозор» — карталар (нарх «сўмдан/кг»), «Каталог» ↔ «Бозор», сават сақланади', (t) async {
      await tall(t);
      final c = controller();
      await t.pumpWidget(evL10nApp(
        locale: evUzCyrl,
        home: SmFoodCityScreen(controller: c, ordersLoader: () async => const [], storageBucket: ''),
      ));
      await t.pumpAndSettle();
      expect(find.byType(SmBazaarView), findsOneWidget);
      expect(_k('sm_bz_group_onion'), findsOneWidget);
      expect(_k('sm_bz_group_empty'), findsNothing, reason: 'таклифсиз гуруҳ кўрсатилмайди');
      expect(t.widget<Text>(_k('sm_bz_price_onion')).data, '4 000 сўмдан/кг');
      expect(_k('sm_bz_chip_dairy'), findsOneWidget);

      c.addToCart('p1', 2000);
      await t.tap(_k('foodcity_mode_catalog'));
      await t.pumpAndSettle();
      expect(find.byType(SmDepartmentScreen), findsOneWidget);
      expect(_k('sm_dept_cat_vegetables'), findsOneWidget);
      expect(c.cart.qtyOf('p1'), 2000);
      await t.tap(_k('foodcity_mode_bazaar'));
      await t.pumpAndSettle();
      expect(find.byType(SmBazaarView), findsOneWidget);
      expect(c.cart.qtyOf('p1'), 2000, reason: 'сават режимлар орасида битта');

      await t.tap(_k('sm_bz_group_onion'));
      await t.pumpAndSettle();
      final gs = t.widget<SmGroupScreen>(find.byType(SmGroupScreen));
      expect([gs.bazaar, gs.group.id], [true, 'onion']);
    });

    testWidgets('таклифлар: фақат бор, белгилар, саралаш, «Кейинги», солиштириш (2 → жадвал, 3 → сурилади)', (t) async {
      await tall(t);
      final c = controller();
      await t.pumpWidget(evL10nApp(
        locale: evUzCyrl,
        home: SmGroupScreen(
          controller: c,
          group: smTaxonomyFixture.group('onion')!,
          bazaar: true,
          ordersLoader: () async => const [],
        ),
      ));
      await t.pumpAndSettle();
      expect(_k('sm_bz_offer_o_white'), findsOneWidget);
      expect(_k('sm_bz_offer_o_red_oos'), findsNothing, reason: 'тугаган кўрсатилмайди');
      expect(_k('sm_bz_offer_o_red_hidden'), findsNothing);
      expect(_k('sm_bz_badge_cheapest_o_white'), findsOneWidget);
      expect(_k('sm_bz_sort_cheap'), findsOneWidget);
      expect(_k('sm_bz_sort_popular'), findsOneWidget);
      // Арзони аввал: o_white (4000) → o_red_cheap (5000) → o_red_exp (7000).
      double y(String id) => t.getTopLeft(_k('sm_bz_offer_$id')).dy;
      double x(String id) => t.getTopLeft(_k('sm_bz_offer_$id')).dx;
      expect(x('o_white'), lessThan(x('o_red_cheap')), reason: '2 устун');
      expect(y('o_red_exp'), greaterThan(y('o_white')));

      expect(t.widget<Text>(find.descendant(of: _k('sm_bz_next'), matching: find.byType(Text))).data, 'Кейинги: Картошка →');

      // Миқдор танлагич → саватга шу миқдор.
      await t.tap(_k('sm_bz_inc_o_white'));
      await t.pump();
      await t.tap(_k('sm_bz_add_o_white'));
      await t.pumpAndSettle();
      expect(c.cart.qtyOf('o_white'), 1000);
      expect(_k('sm_bz_incart_o_white'), findsOneWidget);

      expect(_k('sm_bz_compare_open'), findsNothing);
      await t.tap(_k('sm_bz_cmp_o_white'));
      await t.pump();
      expect(_k('sm_bz_compare_open'), findsNothing, reason: '1 та — тугма йўқ');
      await t.tap(_k('sm_bz_cmp_o_red_cheap'));
      await t.pump();
      await t.tap(_k('sm_bz_compare_open'));
      await t.pumpAndSettle();
      expect(find.byType(SmOfferCompareScreen), findsOneWidget);
      expect(_k('sm_cmp_col_o_white'), findsOneWidget);
      expect(_k('sm_cmp_col_o_red_cheap'), findsOneWidget);
      expect(_k('sm_cmp_unit_o_white_best'), findsOneWidget, reason: 'энг яхши бирлик нархи — яшил');
      final box = t.getSize(_k('sm_cmp_scroll'));
      final cols = t.getSize(_k('sm_cmp_col_o_white')).width * 2;
      expect(cols, lessThanOrEqualTo(box.width + 0.5), reason: '2 устун экранга сиғади');
      await t.pageBack();
      await t.pumpAndSettle();

      await t.tap(_k('sm_bz_cmp_o_red_exp'));
      await t.pump();
      expect(find.text('Солиштириш (3)'), findsOneWidget);
      await t.tap(_k('sm_bz_compare_open'));
      await t.pumpAndSettle();
      final scroll = t.widget<SingleChildScrollView>(_k('sm_cmp_scroll'));
      expect(scroll.scrollDirection, Axis.horizontal);
      expect(t.getSize(_k('sm_cmp_col_o_white')).width * 3, greaterThan(t.getSize(_k('sm_cmp_scroll')).width), reason: '3-си — сурилади');
      await t.pageBack();
      await t.pumpAndSettle();

      // «Кейинги» — шу экран ўрнига кейинги гуруҳ.
      await t.tap(_k('sm_bz_next'));
      await t.pumpAndSettle();
      expect(t.widget<SmGroupScreen>(find.byType(SmGroupScreen)).group.id, 'potato');
      expect(_k('sm_bz_next'), findsNothing, reason: 'категорияда кейинги бор таклифли гуруҳ йўқ');
    });

    testWidgets('«Аввал олгансиз»: буюртмалар тарихидан белги ва саралаш', (t) async {
      await tall(t);
      final c = controller();
      await t.pumpWidget(evL10nApp(
        locale: evUzCyrl,
        home: SmGroupScreen(
          controller: c,
          group: smTaxonomyFixture.group('onion')!,
          bazaar: true,
          ordersLoader: () async => [
            OrderModel(id: 'A', type: 'platform', subtype: 'supermarket', total: 1, status: 'delivered', items: [
              OrderItem.fromMap(const {'productId': 'o_red_exp', 'groupId': 'onion', 'qty': 1, 'price': 7000}),
            ]),
          ],
        ),
      ));
      await t.pumpAndSettle();
      expect(_k('sm_bz_badge_boughtBefore_o_red_exp'), findsOneWidget);
      await t.ensureVisible(_k('sm_bz_sort_boughtBefore'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_bz_sort_boughtBefore'));
      await t.pumpAndSettle();
      expect(t.getTopLeft(_k('sm_bz_offer_o_red_exp')).dy, lessThanOrEqualTo(t.getTopLeft(_k('sm_bz_offer_o_white')).dy));
      expect(t.getTopLeft(_k('sm_bz_offer_o_red_exp')).dx, lessThan(t.getTopLeft(_k('sm_bz_offer_o_white')).dx), reason: 'биринчи ўрин');
    });

    test('storage bucket: Firebase йўқ — бўш (тест муҳити)', () => expect(smStorageBucket(), ''));

    Future<void> checkout(WidgetTester t, SupermarketController c, List<SmSavedAddress> saved) async {
      await tall(t);
      await t.pumpWidget(evL10nApp(
        locale: evUzCyrl,
        home: SmCheckoutScreen(controller: c, balance: Stream.value(500000), incentive: Stream.value(0), addressBook: _Book(saved)),
      ));
      await t.pumpAndSettle();
    }

    testWidgets('расмийлаштириш 2 босиш: охирги манзил тўлиқ — ихчам қатор, тугмада жами; «Ўзгартириш» — тўлиқ форма', (t) async {
      final c = controller()..addToCart('p1', 2000);
      await checkout(t, c, const [
        SmSavedAddress(districtId: 'gurlan', regionId: 'xorazm', districtLabel: 'Гурлан', mahalla: 'Навоий МФЙ', street: 'Мустақиллик', house: '12', phone: '+998 90 123 45 67', lat: 41.84, lng: 60.39),
      ]);
      expect(_k('sm_co_summary_address'), findsOneWidget);
      expect(_k('sm_pin_field'), findsNothing);
      expect(t.widget<Text>(_k('sm_confirm_label')).data, startsWith('Буюртма бериш — '));
      expect(t.widget<FilledButton>(_k('sm_confirm')).onPressed, isNotNull, reason: 'битта босиш билан буюртма');
      await t.tap(_k('sm_co_change_address'));
      await t.pumpAndSettle();
      expect(_k('sm_co_summary_address'), findsNothing);
      expect(_k('sm_saved_addr_0'), findsOneWidget);
      await t.scrollUntilVisible(_k('sm_confirm_label'), 300, scrollable: find.byType(Scrollable).first);
      expect(t.widget<Text>(_k('sm_confirm_label')).data, 'Буюртмани тасдиқлаш');
    });

    testWidgets('расмийлаштириш: манзилда нуқта йўқ — ихчам эмас (тўлиқ форма)', (t) async {
      final c = controller()..addToCart('p1', 2000);
      await checkout(t, c, const [
        SmSavedAddress(districtId: 'gurlan', regionId: 'xorazm', districtLabel: 'Гурлан', mahalla: 'Навоий МФЙ', phone: '+998 90 123 45 67'),
      ]);
      expect(_k('sm_co_summary_address'), findsNothing);
      expect(_k('sm_pin_field'), findsOneWidget);
    });
  });

  test('SmBottomBar ёнида «Кейинги» — калит ва lang калитлари мавжуд', () {
    expect(kSmBazaarSortKeys.length, SmBazaarSort.values.length);
    expect(kSmBadgeKeys.length, SmBadge.values.length);
    expect(SmBottomBar, isNotNull);
  });

  // Эга 2026-12-23: «Бозор» бошқа йўналишларда ҳам (сукут рўйхат: laundry_care / home_cleaning — household_chem).
  group('бошқа йўналишлар', () {
    setUp(() => SharedPreferences.setMockInitialValues({'user_phone': '+998901234567'}));

    final tx = SmTaxonomy.fromMap({
      'version': 1,
      'categories': [
        {
          'id': 'veg',
          'order': 1,
          'names': _n('Сабзавот'),
          'groups': [
            {'id': 'onion', 'order': 1, 'names': _n('Пиёз'), 'unit': 'kg'},
            {'id': 'dill', 'order': 2, 'names': _n('Шивит'), 'unit': 'bunch'},
          ],
        },
        {
          'id': 'laundry_care',
          'order': 2,
          'names': _n('Кир ювиш'),
          'groups': [
            {'id': 'gel', 'order': 1, 'names': _n('Гель'), 'unit': 'l'},
            {'id': 'soap', 'order': 2, 'names': _n('Совун'), 'unit': 'piece'},
            {'id': 'powder', 'order': 3, 'names': _n('Кукун'), 'unit': 'pack'},
          ],
        },
        {
          'id': 'home_cleaning',
          'order': 3,
          'names': _n('Тозалаш'),
          'groups': [
            {'id': 'sponge', 'order': 1, 'names': _n('Губка'), 'unit': 'pack'},
          ],
        },
      ],
    });
    final offers = [
      _o('on1', group: 'onion', price: 4000),
      _o('dl1', group: 'dill', price: 2000, extra: {'unit': 'bunch'}),
      _o('gel1', group: 'gel', price: 25000, extra: {'unit': 'l'}),
      _o('soap1', group: 'soap', price: 4000, extra: {'unit': 'piece'}),
      _o('pw1', group: 'powder', price: 30000, extra: {'unit': 'pack'}),
      // 3 донали қадоқ — бирлик нархи 1 дона учун (3 000).
      _o('sp1', group: 'sponge', price: 9000, extra: {'unit': 'pack', 'packQty': 3, 'packUnit': 'piece'}),
    ];
    SupermarketController ctl(List<SmOffer> list) =>
        SupermarketController(api: FakeSupermarketApi())..setCatalogForTest(tx, list, access: const SmAccess(allowed: true));
    SmDepartment dept(String id) => tx.departments.firstWhere((d) => d.id == id);

    Future<void> tall(WidgetTester t) async {
      await t.binding.setSurfaceSize(const Size(420, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
    }

    String text(WidgetTester t, String key) => t.widget<Text>(_k(key)).data!;

    test('«Деҳқондан» белгиси шарти — фақат «Озиқ-овқат» гуруҳлари ([SmTaxonomy.isFoodGroup])', () {
      expect(tx.isFoodGroup('onion'), isTrue);
      expect(tx.isFoodGroup('gel'), isFalse);
      expect(tx.isFoodGroup('sponge'), isFalse);
    });

    testWidgets('Супермаркетдан: сукут «Бозор» (бирлик ёрлиқлари), «Каталог» — категориялар, сават сақланади; гуруҳ → бозор таклифлари',
        (t) async {
      await tall(t);
      final c = ctl(offers);
      await t.pumpWidget(evL10nApp(locale: evUzCyrl, home: SupermarketHomeScreen(controller: c, ordersLoader: () async => const [])));
      await t.pumpAndSettle();
      await t.ensureVisible(_k('sm_dept_household_chem'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_dept_household_chem'));
      await t.pumpAndSettle();
      expect(t.widget<SmDepartmentScreen>(find.byType(SmDepartmentScreen)).bazaar, isTrue);
      expect(find.byType(SmBazaarView), findsOneWidget);
      expect(_k('sm_bz_section_laundry_care'), findsOneWidget);
      expect(_k('sm_bz_section_home_cleaning'), findsOneWidget);
      expect(_k('sm_bz_section_veg'), findsNothing, reason: 'бошқа йўналиш категорияси йўқ');
      expect(text(t, 'sm_bz_price_gel'), '25 000 сўмдан/л');
      expect(text(t, 'sm_bz_price_soap'), '4 000 сўмдан/дона');
      expect(text(t, 'sm_bz_price_powder'), '30 000 сўмдан/қадоқ');
      expect(text(t, 'sm_bz_price_sponge'), '3 000 сўмдан/дона', reason: 'қадоқ — ичидаги 1 дона нархи');

      c.addToCart('soap1', 1000);
      await t.tap(_k('foodcity_mode_catalog'));
      await t.pumpAndSettle();
      expect(find.byType(SmBazaarView), findsNothing);
      expect(_k('sm_dept_cat_laundry_care'), findsOneWidget);
      expect(_k('sm_dept_cat_home_cleaning'), findsOneWidget);
      await t.tap(_k('foodcity_mode_bazaar'));
      await t.pumpAndSettle();
      expect(find.byType(SmBazaarView), findsOneWidget);
      expect(c.cart.qtyOf('soap1'), 1000, reason: 'сават режимлар орасида битта');

      await t.tap(_k('sm_bz_group_gel'));
      await t.pumpAndSettle();
      final gs = t.widget<SmGroupScreen>(find.byType(SmGroupScreen));
      expect([gs.bazaar, gs.group.id], [true, 'gel']);
      expect(_k('sm_bz_offer_gel1'), findsOneWidget);
      expect(t.widget<Text>(find.descendant(of: _k('sm_bz_next'), matching: find.byType(Text))).data, 'Кейинги: Совун →');
      expect(
          find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('sm_bz_badge_farmer')),
          findsNothing);
    });

    testWidgets('озиқ-овқат гуруҳи: «/боғ» ёрлиғи', (t) async {
      await tall(t);
      await t.pumpWidget(evL10nApp(
        locale: evUzCyrl,
        home: SmDepartmentScreen(controller: ctl(offers), department: dept('food'), bazaar: true, storageBucket: ''),
      ));
      await t.pumpAndSettle();
      expect(text(t, 'sm_bz_price_dill'), '2 000 сўмдан/боғ');
      expect(text(t, 'sm_bz_price_onion'), '4 000 сўмдан/кг');
    });

    testWidgets('бор таклиф йўқ йўналиш — «тез орада» хабари', (t) async {
      await tall(t);
      final onlyFood = [for (final o in offers) if (o.groupId == 'onion' || o.groupId == 'dill') o];
      await t.pumpWidget(evL10nApp(
        locale: evUzCyrl,
        home: SmDepartmentScreen(controller: ctl(onlyFood), department: dept('household_chem'), bazaar: true, storageBucket: ''),
      ));
      await t.pumpAndSettle();
      expect(find.byType(SmBazaarView), findsOneWidget);
      expect(text(t, 'sm_bz_empty'), 'Бу бўлим тез орада очилади');
      expect(_k('foodcity_mode_catalog'), findsOneWidget);
    });
  });
}
