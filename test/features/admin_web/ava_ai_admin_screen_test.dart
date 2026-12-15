// Админ «AVA AI» созламалари (эга 2026-12-15, С7): жорий қийматлар, текширув, тасдиқ, фақат ўзгарган
// майдонлар юборилади, сервер хато коди кўрсатилади. Callable — фейк (Firebase'сиз).
import 'package:ava_gurlan/features/admin_web/screens/ava_ai_admin_screen.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_assistant_service.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_callable.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ev_charging/ev_test_support.dart';

class _FakeCallable implements AdminCallable {
  _FakeCallable(this.settings);

  Map<String, dynamic> settings;
  Object? loadError;
  Object? updateError;
  bool echoSettings = true;
  final calls = <({String name, Map<String, dynamic> payload})>[];

  Iterable<Map<String, dynamic>> get updates => calls
      .where((c) => c.name == AdminAssistantService.updateName)
      .map((c) => c.payload);

  @override
  Future<Map<String, dynamic>> call(String name, Map<String, dynamic> payload) async {
    calls.add((name: name, payload: payload));
    if (name == AdminAssistantService.getName) {
      if (loadError != null) throw loadError!;
      return {'settings': settings};
    }
    if (name == AdminAssistantService.updateName) {
      if (updateError != null) throw updateError!;
      settings = {...settings, ...(payload['settings'] as Map<String, dynamic>)};
      return echoSettings ? {'ok': true, 'settings': settings} : {'ok': true};
    }
    throw StateError('unexpected callable $name');
  }
}

Map<String, dynamic> _current() => {
      'enabled': true,
      'model': 'gpt-6.1-terra',
      'utilityModel': 'gpt-6-luna',
      'reasoningEffort': 'low',
      'utilityReasoningEffort': 'none',
      'agentStage': 'internal',
      'agentTesterIds': ['998901112233'],
      'agentPilotDistrictIds': <String>[],
      'dailyBudgetUsd': 3,
      'priceSearchStage': 'off',
      'freeDailyLimit': 10,
      'proDailyLimit': 300,
    };

String t(String key) => evTr(evUzCyrl, key);

Future<_FakeCallable> _pump(WidgetTester tester, {_FakeCallable? fake, Locale locale = evUzCyrl}) async {
  tester.view.physicalSize = const Size(1200, 4000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final f = fake ?? _FakeCallable(_current());
  await tester.pumpWidget(evL10nApp(
    locale: locale,
    home: AvaAiAdminScreen(service: AdminAssistantService(callable: f)),
  ));
  await tester.pumpAndSettle();
  return f;
}

Future<void> _tapSave(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('ai_admin_save')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('жорий қийматлар кўрсатилади (callable ўқилади)', (tester) async {
    final f = await _pump(tester);
    expect(f.calls.single.name, 'assistantAdminGetSettings');
    expect(find.text(t('ai_admin_title')), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'gpt-6.1-terra'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'gpt-6-luna'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '998901112233'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '3'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '300'), findsOneWidget);
    expect(find.text(t('ai_admin_stage_internal')), findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byKey(const ValueKey('ai_admin_enabled'))).value, isTrue);
  });

  testWidgets('ўзгаришсиз сақлаш — callable чақирилмайди', (tester) async {
    final f = await _pump(tester);
    await _tapSave(tester);
    expect(find.text(t('ai_admin_no_changes')), findsOneWidget);
    expect(f.updates, isEmpty);
  });

  testWidgets('нотўғри қийматлар — хато, тасдиқ ойнаси ва callable йўқ', (tester) async {
    final f = await _pump(tester);
    await tester.enterText(find.byKey(const ValueKey('ai_admin_testers')), '998901112233\nabc123');
    await tester.enterText(find.byKey(const ValueKey('ai_admin_pilot_districts')), 'gurlan district');
    await tester.enterText(find.byKey(const ValueKey('ai_admin_budget')), '-1');
    await tester.enterText(find.byKey(const ValueKey('ai_admin_model')), 'gpt 7');
    await tester.enterText(find.byKey(const ValueKey('ai_admin_free_limit')), '');
    await _tapSave(tester);
    expect(find.text(t('ai_admin_err_phones').replaceAll('{value}', 'abc123')), findsOneWidget);
    expect(find.text(t('ai_admin_err_districts').replaceAll('{value}', 'gurlan district')), findsOneWidget);
    expect(find.text(t('ai_admin_err_usd')), findsOneWidget);
    expect(find.text(t('ai_admin_err_model')), findsOneWidget);
    expect(find.text(t('ai_admin_err_required')), findsOneWidget);
    expect(find.text(t('ai_admin_confirm_title')), findsNothing);
    expect(f.updates, isEmpty);
  });

  testWidgets('тасдиқдан кейин фақат ўзгарган майдонлар юборилади', (tester) async {
    final f = await _pump(tester);
    await tester.enterText(find.byKey(const ValueKey('ai_admin_model')), 'gpt-7-terra');
    await tester.enterText(find.byKey(const ValueKey('ai_admin_testers')), '+998 90 111 22 33\n901234567, 901234567');
    await tester.enterText(find.byKey(const ValueKey('ai_admin_pilot_districts')), 'd_gurlan\nd_urganch');
    await tester.enterText(find.byKey(const ValueKey('ai_admin_budget')), '2,5');
    await tester.tap(find.byKey(const ValueKey('ai_admin_agent_stage')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t('ai_admin_stage_pilot')).last);
    await tester.pumpAndSettle();
    await _tapSave(tester);

    expect(find.text(t('ai_admin_confirm_title')), findsOneWidget);
    expect(find.byKey(const ValueKey('ai_admin_change_model')), findsOneWidget);
    expect(find.byKey(const ValueKey('ai_admin_change_agentStage')), findsOneWidget);
    expect(find.byKey(const ValueKey('ai_admin_change_enabled')), findsNothing);
    expect(f.updates, isEmpty, reason: 'тасдиқсиз юборилмайди');

    await tester.tap(find.byKey(const ValueKey('ai_admin_confirm')));
    await tester.pumpAndSettle();
    expect(f.updates.single, {
      'settings': {
        'model': 'gpt-7-terra',
        'agentStage': 'pilot',
        'agentTesterIds': ['998901112233', '998901234567'],
        'agentPilotDistrictIds': ['d_gurlan', 'd_urganch'],
        'dailyBudgetUsd': 2.5,
      },
    });
    expect(find.text(t('ai_admin_saved')), findsOneWidget);
    // Жавобдаги янги қийматлар экранда.
    expect(find.text(t('ai_admin_stage_pilot')), findsOneWidget);
  });

  testWidgets('тасдиқ ойнасида «Бекор» — юборилмайди', (tester) async {
    final f = await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('ai_admin_enabled')));
    await tester.pumpAndSettle();
    await _tapSave(tester);
    expect(find.byKey(const ValueKey('ai_admin_change_enabled')), findsOneWidget);
    await tester.tap(find.text(t('ai_admin_cancel')));
    await tester.pumpAndSettle();
    expect(f.updates, isEmpty);
  });

  testWidgets('сервер хатоси — код кўрсатилади, қийматлар сақланиб қолади', (tester) async {
    final fake = _FakeCallable(_current())
      ..updateError = const AdminCallableException('invalid-argument', 'AI_SETTINGS_INVALID', 'bad');
    final f = await _pump(tester, fake: fake);
    await tester.enterText(find.byKey(const ValueKey('ai_admin_pro_limit')), '500');
    await _tapSave(tester);
    await tester.tap(find.byKey(const ValueKey('ai_admin_confirm')));
    await tester.pumpAndSettle();
    expect(f.updates.single, {
      'settings': {'proDailyLimit': 500},
    });
    expect(find.text(t('ai_admin_save_failed').replaceAll('{code}', 'AI_SETTINGS_INVALID')), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '500'), findsOneWidget);
  });

  testWidgets('жавобда settings бўлмаса — қайта ўқилади', (tester) async {
    final fake = _FakeCallable(_current())..echoSettings = false;
    final f = await _pump(tester, fake: fake);
    await tester.enterText(find.byKey(const ValueKey('ai_admin_free_limit')), '12');
    await _tapSave(tester);
    await tester.tap(find.byKey(const ValueKey('ai_admin_confirm')));
    await tester.pumpAndSettle();
    expect(f.calls.map((c) => c.name).toList(), [
      'assistantAdminGetSettings',
      'assistantAdminUpdateSettings',
      'assistantAdminGetSettings',
    ]);
    expect(find.widgetWithText(TextFormField, '12'), findsOneWidget);
  });

  testWidgets('ўқиш хатоси — код ва «Қайта юклаш»', (tester) async {
    final fake = _FakeCallable(_current())
      ..loadError = const AdminCallableException('permission-denied', '', 'denied');
    await _pump(tester, fake: fake);
    expect(find.text(t('ai_admin_load_failed').replaceAll('{code}', 'permission-denied')), findsOneWidget);
    fake.loadError = null;
    await tester.tap(find.text(t('ai_admin_reload')).last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, 'gpt-6.1-terra'), findsOneWidget);
  });

  for (final locale in [evUzLatn, evRu]) {
    testWidgets('уч тил: ${locale.toLanguageTag()} матнлари файлдан', (tester) async {
      await _pump(tester, locale: locale);
      expect(find.text(evTr(locale, 'ai_admin_title')), findsOneWidget);
      expect(find.text(evTr(locale, 'ai_admin_agent_stage')), findsOneWidget);
      expect(evTr(locale, 'ai_admin_title'), isNot('ai_admin_title'));
    });
  }

  testWidgets("админ панел бўлими: AppLocalizations'сиз иловада ҳам кирилл матн", (tester) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final f = _FakeCallable(_current());
    await tester.pumpWidget(MaterialApp(home: AvaAiAdminSection(service: AdminAssistantService(callable: f))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(t('ai_admin_title')), findsOneWidget);
  });

  test('ёрдамчилар: телефон, туман, USD (цент, бутун арифметика)', () {
    expect(parseAvaAiPhones('+998 (90) 111-22-33\n901112233; 998907777777').ids, ['998901112233', '998907777777']);
    expect(parseAvaAiPhones('12345').bad, '12345');
    expect(parseAvaAiPhones('9989011122334').bad, '9989011122334');
    expect(parseAvaAiDistricts('a_1, b-2\na_1').ids, ['a_1', 'b-2']);
    expect(parseAvaAiDistricts('a b').bad, 'a b');
    expect(parseAvaAiUsdCents('3'), 300);
    expect(parseAvaAiUsdCents('2,5'), 250);
    expect(parseAvaAiUsdCents('0.07'), 7);
    expect(parseAvaAiUsdCents('1.234'), isNull);
    expect(parseAvaAiUsdCents('-1'), isNull);
    expect(AvaAiSettings.usdWire(300), 3);
    expect(AvaAiSettings.usdWire(250), 2.5);
    expect(AvaAiSettings.usdText(705), '7.05');
    expect(AvaAiSettings.fromMap(const {'dailyBudgetUsd': 2.5}).dailyBudgetCents, 250);
    // Рўйхат тартиби ўзгарса — ўзгариш эмас.
    const a = AvaAiSettings(agentTesterIds: ['998901112233', '998907777777']);
    const b = AvaAiSettings(agentTesterIds: ['998907777777', '998901112233']);
    expect(a.changesFrom(b), isEmpty);
  });
}
