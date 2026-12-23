// «Бозор» кўриниши (FOOD City / йўналиш бозори, гуруҳ таклифлари, солиштириш) — ҳар хил экран ва шрифтда ТОШМАЙДИ
// (эга 2026-12-23: релиз 157 даги гуруҳ экрани кенг экранда (800×600) карта пастидан 102 px тошарди).
import 'package:ava_gurlan/features/supermarket/domain/sm_cart.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_department_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_food_city_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_group_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_offer_compare_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ev_charging/ev_test_support.dart' show evL10nApp, evUzCyrl;
import 'sm_fixture.dart';

SupermarketController _c() => SupermarketController(api: FakeSupermarketApi())
  ..setCatalogForTest(smTaxonomyFixture, smOffersFixture(), access: smAccessFixture, cart: SmCart.empty);

/// (номи, эни, бўйи, шрифт)
const _sizes = <(String, double, double, double)>[
  ('360×640', 360, 640, 1.0),
  ('360×800', 360, 800, 1.0),
  ('800×600', 800, 600, 1.0),
  ('360×800 ×1.3', 360, 800, 1.3),
  ('360×800 ×2.0', 360, 800, 2.0),
];

Future<void> _pump(WidgetTester t, (String, double, double, double) s, Widget home) async {
  await t.binding.setSurfaceSize(Size(s.$2, s.$3));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(evL10nApp(locale: evUzCyrl, textScale: s.$4, home: home));
  await t.pumpAndSettle();
}

/// Барча тошишлар (RenderFlex overflow ва бошқа layout хатолари) — биттаси ҳам бўлмасин.
void _noErrors(WidgetTester t, String what) {
  final errors = <Object>[];
  Object? e;
  while ((e = t.takeException()) != null) {
    errors.add(e!);
  }
  expect(errors, isEmpty, reason: what);
}

void main() {
  for (final s in _sizes) {
    group(s.$1, () {
      testWidgets('гуруҳ таклифлари (SmGroupScreen bazaar) — карталар, саралаш, «Кейинги», пастки панель', (t) async {
        final c = _c();
        await _pump(
          t,
          s,
          SmGroupScreen(controller: c, group: smTaxonomyFixture.group('onion')!, bazaar: true, ordersLoader: () async => const []),
        );
        _noErrors(t, 'очилиш');
        expect(find.byKey(const ValueKey('sm_bz_offer_o_white')), findsOneWidget);
        // Солиштириш панели ҳам (2 та танланган): карта рўйхатда сурилиб кўринадиган жойга келтирилади.
        for (final id in ['o_white', 'o_red_cheap']) {
          final f = find.byKey(ValueKey('sm_bz_cmp_$id'));
          await t.scrollUntilVisible(f, 120, scrollable: find.byType(Scrollable).first);
          await t.ensureVisible(f);
          await t.pumpAndSettle();
          await t.tap(f);
          await t.pumpAndSettle();
        }
        expect(find.byKey(const ValueKey('sm_bz_compare_open')), findsOneWidget);
        _noErrors(t, 'солиштириш панели');
        // Охиригача суриш (охирги қатор ва «Кейинги»).
        await t.drag(find.byType(CustomScrollView).first, const Offset(0, -3000));
        await t.pumpAndSettle();
        _noErrors(t, 'охири');
      });

      testWidgets('FOOD City бозори (бўлимлар каруселлари)', (t) async {
        await _pump(t, s, SmFoodCityScreen(controller: _c(), ordersLoader: () async => const [], storageBucket: ''));
        _noErrors(t, 'очилиш');
        await t.drag(find.byType(Scrollable).first, const Offset(0, -2000));
        await t.pumpAndSettle();
        _noErrors(t, 'суриш');
      });

      testWidgets('йўналиш бозори (SmDepartmentScreen bazaar)', (t) async {
        final c = _c();
        final dept = c.taxonomy.departments.firstWhere((d) => d.categoryIds.isNotEmpty);
        await _pump(t, s, SmDepartmentScreen(controller: c, department: dept, bazaar: true, storageBucket: ''));
        _noErrors(t, 'очилиш');
      });

      testWidgets('солиштириш экрани (SmOfferCompareScreen)', (t) async {
        final c = _c();
        final g = smTaxonomyFixture.group('onion')!;
        final offers = [for (final o in c.offers.values) if (o.groupId == 'onion') o].take(3).toList();
        await _pump(
          t,
          s,
          SmOfferCompareScreen(controller: c, group: g, offers: offers, qtyMilli: {for (final o in offers) o.id: 1000}),
        );
        _noErrors(t, 'очилиш');
        await t.drag(find.byType(Scrollable).first, const Offset(0, -2000));
        await t.pumpAndSettle();
        _noErrors(t, 'суриш');
      });
    });
  }
}
