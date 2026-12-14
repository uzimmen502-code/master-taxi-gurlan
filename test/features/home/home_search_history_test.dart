// AI пуфакча v2 (эга 2026-12-14, 4d): бош саҳифа қидируви тарихи — фақат қурилмада, сўров ЮБОРИЛГАНДА ёзилади
// (ҳар ҳарфда эмас).
//   flutter test test/features/home/home_search_history_test.dart
import 'package:ava_gurlan/features/home/controllers/home_search_history.dart';
import 'package:ava_gurlan/features/home/widgets/home_global_search.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('ёзиш пайтида — йўқ; «Қидириш» босилса — тарихга (такрорсиз, янгиси биринчи)', (t) async {
    final history = HomeSearchHistory();
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HomeGlobalSearchBar(onOpenEntry: (_) async {}, onOpenClip: (_) async {}, history: history),
      ),
    ));
    final field = find.byKey(const ValueKey('home_search_field'));
    await t.enterText(field, 'пи');
    await t.pump(const Duration(milliseconds: 300));
    await t.enterText(field, 'пиёз');
    await t.pump(const Duration(milliseconds: 300));
    expect(await history.load(), isEmpty, reason: 'ҳар ҳарфда ёзилмайди');

    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pump(const Duration(milliseconds: 300));
    expect(await history.load(), ['пиёз']);

    await t.enterText(field, 'сут');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pump(const Duration(milliseconds: 300));
    await t.enterText(field, 'ПИЁЗ');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pump(const Duration(milliseconds: 300));
    expect(await history.load(), ['ПИЁЗ', 'сут']);
    await t.pumpWidget(const SizedBox());
  });
}
