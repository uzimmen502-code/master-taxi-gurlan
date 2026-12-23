// «AVA ёрдамчиси» экранлари (эга 2026-12-23, намуна v2): варақдаги блок (ёзиш + 4 тугма), тўлиқ экран суҳбати,
// «Эълон бермоқчиман» 4 танлови, 2 сониялик хабар, тасдиқлаш ойнаси йўқлиги, катта шрифт (2.0) — тошмайди.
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

final _cyr = JsonL10nDelegate('uz_Cyrl');
late RobotResolver _resolver;

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360 * 2, 720 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
}

class _Opened {
  final targets = <AvaTarget>[];
  final unknown = <String>[];
  Future<bool> open(BuildContext _, AvaTarget t) async {
    targets.add(t);
    return true;
  }
}

Future<_Opened> _screen(WidgetTester tester, {RobotMode? mode, String? text, double scale = 1}) async {
  _phone(tester);
  final o = _Opened();
  await tester.pumpWidget(l10nApp(
    delegate: _cyr,
    textScale: scale,
    home: AvaHelperScreen(
      mode: mode,
      initialText: text,
      resolver: _resolver,
      open: o.open,
      reportUnknown: o.unknown.add,
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return o;
}

void main() {
  setUpAll(() {
    _resolver = RobotResolver(
      RobotDictionary.parse(jsonDecode(File(kRobotDictionaryAsset).readAsStringSync()) as Map<String, dynamic>),
    );
  });

  group('робот варағи — янги блок биринчи', () {
    Future<List<Widget>> openSheet(WidgetTester tester) async {
      _phone(tester);
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: key,
        localizationsDelegates: [_cyr],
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
          newUser: () async => false));
      await tester.pumpAndSettle();
      return pushed;
    }

    testWidgets('сарлавҳа «AVA ёрдамчиси», савол, ёзиш майдони, 4 тугма; мавжуд бандлар остида; микрофон йўқ',
        (tester) async {
      await openSheet(tester);
      expect(find.text('AVA ёрдамчиси'), findsOneWidget);
      expect(find.text('Сизга қандай ёрдам берай?'), findsOneWidget);
      expect(find.text('Нима кераклигини ёзинг.'), findsOneWidget);
      expect(find.byKey(const ValueKey('robot_nav_input')), findsOneWidget);
      for (final t in ['Маҳсулот сотмоқчиман', 'Сотиб олмоқчиман', 'Эълон бермоқчиман', 'Хизмат керак']) {
        expect(find.text(t), findsOneWidget, reason: t);
      }
      final blockBottom = tester.getBottomLeft(find.byKey(const ValueKey('robot_nav_block'))).dy;
      for (final k in ['ava_robot_btn_news', 'ava_robot_btn_today', 'ava_robot_btn_where']) {
        expect(tester.getTopLeft(find.byKey(ValueKey(k))).dy, greaterThanOrEqualTo(blockBottom), reason: k);
      }
      expect(find.byIcon(Icons.mic), findsNothing);
      expect(find.byIcon(Icons.mic_none_rounded), findsNothing);
      expect(find.textContaining(RegExp(r'\bAI\b')), findsNothing, reason: '«AI» сўзи йўқ');
    });

    testWidgets('тугма → тўлиқ экран шу контекст билан; ёзилган матн → тўлиқ экран шу матн билан', (tester) async {
      var pushed = await openSheet(tester);
      await tester.tap(find.byKey(const ValueKey('robot_mode_btn_announce')));
      await tester.pumpAndSettle();
      expect((pushed.single as AvaHelperScreen).mode, RobotMode.announce);

      pushed = await openSheet(tester);
      await tester.enterText(find.byKey(const ValueKey('robot_nav_input')), 'сигир сотаман');
      await tester.tap(find.byKey(const ValueKey('robot_nav_send')));
      await tester.pumpAndSettle();
      final s = pushed.single as AvaHelperScreen;
      expect(s.initialText, 'сигир сотаман');
      expect(s.mode, isNull);
    });

    testWidgets('катта шрифт (2.0) — варақ тошмайди', (tester) async {
      _phone(tester);
      await tester.pumpWidget(l10nApp(
        delegate: _cyr,
        textScale: 2,
        home: const Scaffold(body: AvaQuickSheet(module: AvaBubbleModules.home, animateRobot: false)),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('robot_nav_block')), findsOneWidget);
    });
  });

  group('тўлиқ экран', () {
    testWidgets('«Эълон бермоқчиман» — 4 тез танлов; «Ходим керак» → вакансия шакли дарров + 2 с хабар', (tester) async {
      final o = await _screen(tester, mode: RobotMode.announce);
      expect(find.text('Эълон бериш'), findsOneWidget, reason: 'сарлавҳа');
      expect(find.text('Қандай эълон?'), findsOneWidget);
      final labels = ['Хизматимни таклиф қиламан', 'Ходим керак', 'Ижарага бераман', 'Бошқа'];
      for (final (i, l) in labels.indexed) {
        expect(find.descendant(of: find.byKey(ValueKey('robot_choice_$i')), matching: find.text(l)), findsOneWidget);
      }
      await tester.tap(find.byKey(const ValueKey('robot_choice_1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(o.targets.single.id, 'vacancy.add');
      expect(find.byType(AlertDialog), findsNothing, reason: 'тасдиқлаш ойнаси йўқ');
      expect(find.byKey(const ValueKey('ava_helper_toast')), findsOneWidget);
      expect(find.text('Вакансиялар очилди'), findsWidgets);
      // Кириш анимацияси тугагач 2 с таймер.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 1900));
      expect(find.byKey(const ValueKey('ava_helper_toast')), findsOneWidget, reason: '2 сонияча кўринади');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ava_helper_toast')), findsNothing, reason: '2 сониядан кейин йўқолади');
    });

    testWidgets('«Сигир» → битта савол; [Сотиб оламан] → бозор «сигир» бўйича; кейинги «нон» — контекст эсда',
        (tester) async {
      final o = await _screen(tester, text: 'Сигир');
      expect(o.targets, isEmpty, reason: 'тахмин йўқ — аввал савол');
      expect(find.text('Сигир сотмоқчимисиз ёки сотиб олмоқчимисиз?'), findsOneWidget);
      expect(find.text('Сотаман'), findsOneWidget);
      await tester.tap(find.text('Сотиб оламан'));
      await tester.pump();
      expect(o.targets.single.id, 'market.search');
      expect(o.targets.single.param('query'), 'сигир');
      expect(find.text('Мол бозори: «Сигир» бўйича очдим'), findsWidgets);
      expect(find.text('Сотиб олиш'), findsOneWidget, reason: 'контекст «Сотиб олмоқчиман» эсда');
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('robot_screen_input')), 'нон');
      // Хабар (toast) майдон устида турибди — клавиатуранинг «юбориш» тугмаси.
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      expect(o.targets.last.id, 'bread.home', reason: 'олдинги жавоб контексти: савол берилмайди');
    });

    testWidgets('«Сантехник» → савол; [Сантехник керак] → хизматлар рўйхати', (tester) async {
      final o = await _screen(tester, text: 'Сантехник');
      expect(find.text('Сантехник керакми ёки ўз хизматингизни эълон қилмоқчимисиз?'), findsOneWidget);
      expect(find.text('Хизматимни эълон қиламан'), findsOneWidget);
      await tester.tap(find.text('Сантехник керак'));
      await tester.pump();
      expect(o.targets.single.id, 'services.search');
    });

    testWidgets('«сигир сотаман» → Мол бозори шакли ДАРРОВ, ном ёзилган; хабар «номни ёзиб қўйдим»', (tester) async {
      final o = await _screen(tester, text: 'сигир сотаман');
      final t = o.targets.single;
      expect(t.id, 'market.add');
      expect(t.param('marketId'), 'livestock');
      expect(t.param('title'), 'Сигир');
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Мол бозори · номни ёзиб қўйдим'), findsWidgets);
    });

    testWidgets('«нон» → битта савол, тугмалар; «Сотиб оламан» → нон буюртма', (tester) async {
      final o = await _screen(tester, text: 'нон');
      expect(o.targets, isEmpty);
      expect(find.text('Сотмоқчимисиз ёки сотиб олмоқчимисиз?'), findsOneWidget);
      expect(find.text('Сотаман'), findsOneWidget);
      await tester.tap(find.text('Сотиб оламан'));
      await tester.pump();
      expect(o.targets.single.id, 'bread.home');
    });

    testWidgets('контекст: «Сотиб олмоқчиман» → «Нон» чипи — савол йўқ', (tester) async {
      final o = await _screen(tester, mode: RobotMode.buy);
      expect(find.text('Нима сотиб олмоқчисиз?'), findsOneWidget);
      await tester.tap(find.text('Нон'));
      await tester.pump();
      expect(o.targets.single.id, 'bread.home');
    });

    testWidgets('«Хизмат керак» + «сантехник» → хизматлар рўйхати фильтр билан', (tester) async {
      final o = await _screen(tester, mode: RobotMode.service);
      await tester.enterText(find.byKey(const ValueKey('robot_screen_input')), 'сантехник');
      await tester.tap(find.byKey(const ValueKey('robot_nav_send')));
      await tester.pump();
      expect(o.targets.single.id, 'services.search');
      expect(o.targets.single.param('query'), 'сантехник');
      expect(find.text('Сантехник хизматларини очдим'), findsWidgets);
    });

    testWidgets('тушунмаса — бозор ва бўлимлар тугмада, сўз серверга (фақат сўз)', (tester) async {
      final o = await _screen(tester, text: 'фывапролдж');
      expect(o.unknown, ['фывапролдж']);
      expect(find.text('Тушунмадим. Қаерга ўтамиз?'), findsOneWidget);
      expect(find.text('Мол бозори'), findsOneWidget);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('robot_place_0')));
      await tester.pump();
      expect(o.targets.single.id, 'market.home');
    });

    for (final mode in [null, ...RobotMode.values]) {
      testWidgets('катта шрифт (2.0) — тошмайди (${mode?.name ?? 'матн'})', (tester) async {
        await _screen(tester, mode: mode, text: mode == null ? 'нон' : null, scale: 2);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('robot_screen_input')), findsOneWidget);
      });
    }
  });
}
