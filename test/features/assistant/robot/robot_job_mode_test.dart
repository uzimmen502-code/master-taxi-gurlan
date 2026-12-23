// «Менга иш керак» (эга 2026-12-23): 5-тугма (одатий ва янги фойдаланувчи блокида), тўлиқ экран «Қандай иш қила
// оласиз?» + касблар чиплари; касб → хизмат эълони шакли, сарлавҳа шу касб; топилмаса — ўша шакл, ёзилган матн билан
// ва сўз серверга. Ёзилган «иш керак» ҳам — шу иш контексти (эга 2026-12-23 «бу очилмасин»: вакансиялар рўйхати эмас).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/assistant/agent/ava_ai_contract.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart' show AvaBubbleModules;
import 'package:ava_gurlan/features/assistant/floating/ava_quick_sheet.dart';
import 'package:ava_gurlan/features/assistant/robot/ava_helper_screen.dart';
import 'package:ava_gurlan/features/assistant/robot/robot_dictionary.dart';
import 'package:ava_gurlan/features/assistant/robot/robot_resolver.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../restaurants/restaurants_l10n_harness.dart';

late RobotResolver _r;

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(360 * 2, 800 * 2);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
}

void main() {
  setUpAll(() {
    _r = RobotResolver(
      RobotDictionary.parse(jsonDecode(File(kRobotDictionaryAsset).readAsStringSync()) as Map<String, dynamic>),
    );
  });

  group('аниқловчи (job контексти)', () {
    test('касб → хизмат эълони, сарлавҳа шу касб (луғатдаги шакл; қўшимча / лотин / рус)', () {
      for (final (t, title) in [
        ('ҳайдовчи', 'Ҳайдовчи'),
        ('ҳайдовчиман', 'Ҳайдовчи'),
        ('сантехник', 'Сантехник'),
        ('santexnik', 'Santexnik'),
        ('водитель', 'Водитель'),
        ('ошпаз', 'Ошпаз'),
      ]) {
        final o = _r.resolve(t, mode: RobotMode.job) as RobotOpen;
        expect(o.target.id, 'jobs.add', reason: t);
        expect(o.target.param('kind'), 'service', reason: t);
        expect(o.target.param('title'), title, reason: t);
        expect(o.reportText, isNull, reason: t);
      }
    });

    test('топилмаган касб → ЎША шакл, ёзилган матн сарлавҳада, сўз серверга (бошқа экран тахмин қилинмайди)', () {
      final o = _r.resolve('дрон учираман', mode: RobotMode.job) as RobotOpen;
      expect(o.target.id, 'jobs.add');
      expect(o.target.param('title'), 'Дрон учираман');
      expect(o.reportText, 'дрон учираман');
    });

    // Эга 2026-12-23 «бу очилмасин»: ёзилган иш излаш иборалари — тугма билан бир хил иш контексти.
    test('ёзилган «иш керак» / «Менга иш керак» / «ищу работу» — иш контексти, вакансиялар рўйхати эмас', () {
      for (final t in ['иш керак', 'Менга иш керак', 'ish qidiryapman', 'ищу работу', 'ишга кирмоқчиман']) {
        expect((_r.resolve(t) as RobotPrompt).mode, RobotMode.job, reason: t);
      }
    });

    test('чиплар 3 тилда; «Бошқа» — сарлавҳасиз шакл', () {
      for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = loadLang(l);
        for (final k in [...kRobotModeChips[RobotMode.job]!, 'robot_mode_job', 'robot_ask_job', 'robot_hint_job']) {
          expect(m[k]?.trim().isNotEmpty, isTrue, reason: '$l $k');
          expect(RegExp(r'\bAI\b').hasMatch(m[k]!), isFalse, reason: '$l $k');
        }
      }
      expect(kRobotModeChips[RobotMode.job]!.last, kRobotJobOtherChip);
      expect(robotJobAd('').target.param('title'), isNull);
      expect(robotJobAd('сварщик').target.param('title'), 'Сварщик');
    });
  });

  group('варақ: 5-тугма', () {
    for (final isNew in [false, true]) {
      testWidgets('${isNew ? 'янги фойдаланувчи' : 'одатий'} блокида «Менга иш керак» → тўлиқ экран job контекстида',
          (t) async {
        _phone(t);
        final key = GlobalKey<NavigatorState>();
        await t.pumpWidget(MaterialApp(
          navigatorKey: key,
          localizationsDelegates: [JsonL10nDelegate('uz_Cyrl')],
          builder: (context, child) =>
              MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
          home: const Scaffold(body: Text('home')),
        ));
        final pushed = <Widget>[];
        unawaited(openAvaBubbleAssistant(key.currentState!,
            module: AvaBubbleModules.home,
            phone: () async => '',
            push: (w) async => pushed.add(w),
            guestChat: () async => false,
            newUser: () async => isNew));
        await t.pumpAndSettle();
        expect(find.byKey(ValueKey(isNew ? 'robot_new_block' : 'robot_nav_block')), findsOneWidget);
        final tile = find.byKey(const ValueKey('robot_mode_btn_job'));
        expect(tile, findsOneWidget);
        expect(find.descendant(of: tile, matching: find.text('Менга иш керак')), findsOneWidget);
        expect(find.descendant(of: tile, matching: find.byIcon(Icons.work_outline)), findsOneWidget);
        // Бутун эни (2×2 тўрнинг иккала устуни остида).
        final sell = t.getRect(find.byKey(const ValueKey('robot_mode_btn_sell')));
        final buy = t.getRect(find.byKey(const ValueKey('robot_mode_btn_buy')));
        final job = t.getRect(tile);
        expect(job.left, closeTo(sell.left, 1));
        expect(job.right, closeTo(buy.right, 1));
        expect(job.top, greaterThan(sell.bottom));
        await t.ensureVisible(tile);
        await t.pumpAndSettle();
        await t.tap(tile);
        await t.pumpAndSettle();
        expect((pushed.single as AvaHelperScreen).mode, RobotMode.job);
      });
    }
  });

  group('тўлиқ экран (job)', () {
    Future<({List<AvaTarget> opened, List<String> unknown})> screen(WidgetTester t, {double scale = 1}) async {
      _phone(t);
      final opened = <AvaTarget>[];
      final unknown = <String>[];
      await t.pumpWidget(l10nApp(
        delegate: JsonL10nDelegate('uz_Cyrl'),
        textScale: scale,
        home: AvaHelperScreen(
          mode: RobotMode.job,
          resolver: _r,
          open: (_, target) async {
            opened.add(target);
            return true;
          },
          reportUnknown: unknown.add,
        ),
      ));
      await t.pumpAndSettle();
      return (opened: opened, unknown: unknown);
    }

    testWidgets('савол «Қандай иш қила оласиз?», касб чиплари ва «Бошқа»; пастда ёзиш майдони', (t) async {
      await screen(t);
      expect(find.text('Менга иш керак'), findsOneWidget, reason: 'сарлавҳа');
      expect(find.text('Қандай иш қила оласиз?'), findsOneWidget);
      for (final c in ['Ҳайдовчи', 'Сотувчи', 'Курьер', 'Қурилишчи', 'Электрик', 'Сантехник', 'Ошпаз', 'Тикувчи', 'Ўқитувчи',
        'Фаррош', 'Ҳамшира', 'Қоровул', 'Бошқа']) {
        expect(find.text(c), findsOneWidget, reason: c);
      }
      expect(find.byKey(const ValueKey('robot_screen_input')), findsOneWidget);
    });

    testWidgets('чип «Қурилишчи» → хизмат эълони, сарлавҳа «Қурилишчи»; «Бошқа» → сарлавҳасиз', (t) async {
      final r = await screen(t);
      await t.tap(find.text('Қурилишчи'));
      await t.pumpAndSettle();
      expect(r.opened.single.id, 'jobs.add');
      expect(r.opened.single.param('kind'), 'service');
      expect(r.opened.single.param('title'), 'Қурилишчи');
      expect(r.unknown, isEmpty, reason: 'чип — луғат сўзи эмас бўлса ҳам юборилмайди');
    });

    testWidgets('ёзилган номаълум касб → ўша шакл, ёзилган матн билан; сўз серверга', (t) async {
      final r = await screen(t);
      await t.enterText(find.byKey(const ValueKey('robot_screen_input')), 'дрон учираман');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pumpAndSettle();
      expect(r.opened.single.id, 'jobs.add');
      expect(r.opened.single.param('title'), 'Дрон учираман');
      expect(r.unknown, ['дрон учираман']);
    });

    testWidgets('катта шрифт 2.0 — тошмайди', (t) async {
      await screen(t, scale: 2);
      expect(t.takeException(), isNull);
      await t.drag(find.byType(Scrollable).first, const Offset(0, -1500));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  });

  testWidgets('варақ катта шрифтда (2.0) 5 тугма билан тошмайди', (t) async {
    _phone(t);
    await t.pumpWidget(l10nApp(
      delegate: JsonL10nDelegate('uz_Cyrl'),
      textScale: 2,
      home: Scaffold(body: AvaQuickSheet(module: AvaBubbleModules.home, animateRobot: false, newUser: Future.value(true))),
    ));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('robot_mode_btn_job')), findsOneWidget);
  });
}
