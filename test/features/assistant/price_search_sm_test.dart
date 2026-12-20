// «Қаердан олсам арзон?» — релиз 154 (эга 2026-12-20: «қидирув майдони ва унга алоқадорларини ўчириб ташла»):
//   - экранда фақат эга матни (AVA Супермаркет ва FOOD City нега арзон) ва [Супермаркетга ўтиш] [FOOD City'га ўтиш];
//   - қидирув майдони, «Қидириш» тугмаси, натижа/бўш/хато ҳолатлари, изоҳ матни ва сервер чақируви — ЙЎҚ;
//   - дарвоза — `supermarket` модули (FOOD City ҳам шу); ёпиқ — «мавжуд эмас» хабари;
//   - ишлатилмай қолган `ps_*` калитлари учала тилдан олиб ташланган.
//
//   flutter test test/features/assistant/price_search_sm_test.dart
//
// Локализация делегати атайлаб йўқ (катта шрифт тестидан ташқари): `context.tr(key)` калитнинг ўзини қайтаради.

import 'dart:io';

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/assistant/screens/price_search_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../restaurants/restaurants_l10n_harness.dart' show JsonL10nDelegate, l10nApp, loadLang;

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(412 * 2, 915 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: home));
  await tester.pumpAndSettle();
}

void main() {
  Widget screen({bool smOpen = true, List<String>? opened}) => PriceSearchScreen(
        supermarketOpen: () => smOpen,
        openSupermarket: (_) async => opened?.add('sm'),
        openFoodCityFn: (_) async => opened?.add('food_city'),
      );

  testWidgets('фақат изоҳ ва иккита тугма — мавжуд очиш оқимлари; қидирув майдони/тугмаси/изоҳ матни йўқ', (tester) async {
    final opened = <String>[];
    await _pump(tester, screen(opened: opened));
    expect(find.byKey(const ValueKey('ps_sm_note')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('ps_sm_text'))).data, 'ps_sm_note');
    expect(find.text('ps_title'), findsOneWidget, reason: 'сарлавҳа сақланди');
    expect(find.byType(TextField), findsNothing, reason: 'қидирув майдони йўқ');
    expect(find.byType(FilledButton), findsNothing, reason: '«Қидириш» тугмаси йўқ');
    expect(find.text('ps_intro'), findsNothing);
    expect(find.byType(ActionChip), findsNothing, reason: 'охирги/кўп қидирилганлар йўқ');
    await tester.tap(find.byKey(const ValueKey('ps_sm_go')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ps_fc_go')));
    await tester.pumpAndSettle();
    expect(opened, ['sm', 'food_city']);
  });

  testWidgets('`supermarket` модули ёпиқ — изоҳ ва иккала тугма йўқ, «мавжуд эмас» хабари', (tester) async {
    await _pump(tester, screen(smOpen: false));
    expect(find.byKey(const ValueKey('ps_sm_note')), findsNothing);
    expect(find.byKey(const ValueKey('ps_sm_go')), findsNothing);
    expect(find.byKey(const ValueKey('ps_fc_go')), findsNothing);
    expect(tester.widget<Text>(find.byKey(const ValueKey('ps_closed'))).data, 'home_not_available');
  });

  testWidgets('катта шрифт (1,3×, ҳақиқий uz_Cyrl) — тўлиқ матн, тошиш йўқ, иккала тугма изоҳ ичида', (tester) async {
    tester.view.physicalSize = const Size(412 * 2, 915 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(l10nApp(home: screen(), delegate: JsonL10nDelegate('uz_Cyrl'), textScale: 1.3));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('улгуржи савдогарлардан'), findsOneWidget);
    final note = tester.getRect(find.byKey(const ValueKey('ps_sm_note')));
    for (final k in ['ps_sm_go', 'ps_fc_go']) {
      final b = tester.getRect(find.byKey(ValueKey(k)));
      expect(b.bottom, lessThanOrEqualTo(note.bottom), reason: k);
      expect(b.bottom, lessThan(915), reason: '$k экранда');
    }
  });

  test('калитлар: қолганлари учала тилда; ишлатилмай қолганлари олиб ташланган; эга матни сўзма-сўз', () {
    const kept = ['ps_title', 'ps_sm_note', 'ps_sm_go', 'ps_fc_go'];
    const removed = ['ps_hint', 'ps_search', 'ps_intro', 'ps_empty', 'ps_partial', 'ps_recent', 'ps_popular',
      'ps_badge_retail', 'ps_badge_supermarket', 'ps_err_generic', 'ps_open', 'ps_write'];
    for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
      final m = loadLang(l);
      for (final k in kept) {
        expect(m[k]?.trim().isNotEmpty, isTrue, reason: '$l: $k');
      }
      for (final k in removed) {
        expect(m.containsKey(k), isFalse, reason: '$l: $k');
      }
    }
    expect(
      loadLang('uz_Cyrl')['ps_sm_note'],
      "AVA Супермаркет ва FOOD City'дан харид қилиш анча арзон — ҳам вақт, ҳам пул тежайсиз, бозорма-бозор "
      'юришингиз шарт эмас. Сабаби: маҳсулотлар улгуржи савдогарлардан улгуржи нархларда олинади ва AVA '
      'харидорлари ўртасида тақсимланади — кўпчилик биргаликда олгани учун ҳар бир харидорга нарх арзонроқ тушади.',
    );
  });

  test('манба: экран ва AssistantService сервер нарх қидирувини чақирмайди', () {
    final screenSrc = File('lib/features/assistant/screens/price_search_screen.dart').readAsStringSync();
    final svcSrc = File('lib/features/assistant/services/assistant_service.dart').readAsStringSync();
    expect(screenSrc.contains('priceSearch('), isFalse);
    expect(screenSrc.contains('TextField'), isFalse);
    expect(svcSrc.contains("_call('assistantPriceSearch'"), isFalse);
  });
}
