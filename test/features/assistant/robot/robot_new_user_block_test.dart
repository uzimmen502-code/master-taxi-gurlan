// Робот варағи тепаси (эга 2026-12-23 «Маъқул, 7 кун етарли»): ЯНГИ фойдаланувчи (тур охиригача кўрилмаган ЁКИ
// биринчи очилишдан 7 кун ўтмаган) — «Сизга AVA'ни таништирайми ёки эълон берасизми?» [AVA'ни таништир] [Эълон бераман]
// + «Бошқа ёрдам ▾»; ҚАЙТГАН — одатий блок. Белгилар: тур — `ava_tour_done_v1`, биринчи очилиш — `ava_digest_first_open_v1`.
import 'dart:async';

import 'package:ava_gurlan/features/assistant/digest/ava_digest_repository.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart' show AvaBubbleModules;
import 'package:ava_gurlan/features/assistant/floating/ava_quick_sheet.dart';
import 'package:ava_gurlan/features/assistant/robot/ava_helper_screen.dart';
import 'package:ava_gurlan/features/assistant/robot/robot_resolver.dart' show RobotMode;
import 'package:ava_gurlan/features/assistant/tour/ava_tour_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../restaurants/restaurants_l10n_harness.dart';

final _now = DateTime(2026, 12, 23, 12);

void main() {
  group('соф қоида', () {
    test('тур кўрилмаган — ҳар доим янги', () {
      expect(avaRobotIsNewUser(tourDone: false, firstOpen: _now.subtract(const Duration(days: 300)), now: _now), isTrue);
    });

    test('6-кун ↔ 7-кун чегараси (тур кўрилган)', () {
      expect(avaRobotIsNewUser(tourDone: true, firstOpen: _now.subtract(const Duration(days: 6, hours: 23)), now: _now),
          isTrue);
      expect(avaRobotIsNewUser(tourDone: true, firstOpen: _now.subtract(const Duration(days: 7)), now: _now), isFalse);
    });

    test('тур кўрилган, 7 кундан кўп — одатий блок', () {
      expect(avaRobotIsNewUser(tourDone: true, firstOpen: _now.subtract(const Duration(days: 30)), now: _now), isFalse);
    });
  });

  group('қурилмадаги белгилар', () {
    test('йўқ — янги, биринчи очилиш вақти ёзилади', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await avaRobotNewUserNow(now: _now), isTrue);
      final p = await SharedPreferences.getInstance();
      expect(p.getInt(AvaDigestStore.kFirstOpen), _now.millisecondsSinceEpoch);
    });

    test('бузуқ (бошқа турдаги қиймат) — янги, вақт қайта ёзилади', () async {
      SharedPreferences.setMockInitialValues({AvaTourStore.kDone: 'yes', AvaDigestStore.kFirstOpen: 'broken'});
      expect(await avaRobotNewUserNow(now: _now), isTrue);
      final p = await SharedPreferences.getInstance();
      expect(p.getInt(AvaDigestStore.kFirstOpen), _now.millisecondsSinceEpoch);
    });

    test('тур кўрилган ва биринчи очилиш 8 кун олдин — қайтган', () async {
      SharedPreferences.setMockInitialValues({
        AvaTourStore.kDone: true,
        AvaDigestStore.kFirstOpen: _now.subtract(const Duration(days: 8)).millisecondsSinceEpoch,
      });
      expect(await avaRobotNewUserNow(now: _now), isFalse);
    });

    test('тур кўрилган, лекин 6-кун — ҳали янги', () async {
      SharedPreferences.setMockInitialValues({
        AvaTourStore.kDone: true,
        AvaDigestStore.kFirstOpen: _now.subtract(const Duration(days: 6)).millisecondsSinceEpoch,
      });
      expect(await avaRobotNewUserNow(now: _now), isTrue);
    });
  });

  group('варақ', () {
    final navKey = GlobalKey<NavigatorState>();

    Future<({List<Widget> pushed, List<AvaRobotButton> buttons})> open(WidgetTester t, {required bool isNew, double scale = 1}) async {
      t.view.physicalSize = const Size(360 * 2, 800 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        navigatorKey: navKey,
        localizationsDelegates: [JsonL10nDelegate('uz_Cyrl')],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true, textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: const Scaffold(body: Text('home')),
      ));
      final pushed = <Widget>[];
      final buttons = <AvaRobotButton>[];
      unawaited(openAvaBubbleAssistant(navKey.currentState!,
          module: AvaBubbleModules.home,
          phone: () async => '',
          push: (w) async => pushed.add(w),
          guestChat: () async => false,
          runButton: (_, b) async => buttons.add(b),
          newUser: () async => isNew));
      await t.pumpAndSettle();
      return (pushed: pushed, buttons: buttons);
    }

    testWidgets('янги: савол ва 2 катта тугма; 4 тугма ёпиқ; мавжуд кичик қаторлар остида', (t) async {
      await open(t, isNew: true);
      expect(find.text("Сизга AVA'ни таништирайми ёки эълон берасизми?"), findsOneWidget);
      expect(find.text("AVA'ни таништир"), findsOneWidget);
      expect(find.text('Эълон бераман'), findsOneWidget);
      expect(find.byKey(const ValueKey('robot_mode_btn_sell')), findsNothing);
      expect(find.text('Сизга қандай ёрдам берай?'), findsNothing);
      for (final b in AvaRobotButton.values) {
        expect(find.byKey(ValueKey('ava_robot_btn_${b.name}')), findsOneWidget, reason: b.name);
      }
      expect(find.textContaining(RegExp(r'\bAI\b')), findsNothing);
    });

    testWidgets('«Бошқа ёрдам ▾» — ёзиш майдони ва 4 тугма очилади', (t) async {
      await open(t, isNew: true);
      await t.tap(find.byKey(const ValueKey('robot_more_help')));
      await t.pumpAndSettle();
      for (final m in RobotMode.values) {
        expect(find.byKey(ValueKey('robot_mode_btn_${m.name}')), findsOneWidget, reason: m.name);
      }
      expect(find.byKey(const ValueKey('robot_nav_input')), findsOneWidget);
    });

    testWidgets('[AVA\'ни таништир] — мавжуд тур амали (Иловани таништир тугмаси билан бир хил)', (t) async {
      final r = await open(t, isNew: true);
      await t.tap(find.byKey(const ValueKey('robot_new_tour')));
      await t.pumpAndSettle();
      expect(r.buttons, [AvaRobotButton.tour]);
      expect(r.pushed, isEmpty);
    });

    testWidgets('[Эълон бераман] — тўлиқ экран «Эълон бермоқчиман» оқимида', (t) async {
      final r = await open(t, isNew: true);
      await t.tap(find.byKey(const ValueKey('robot_new_announce')));
      await t.pumpAndSettle();
      expect((r.pushed.single as AvaHelperScreen).mode, RobotMode.announce);
    });

    testWidgets('қайтган: одатий блок («Сизга қандай ёрдам берай?», 4 тугма)', (t) async {
      await open(t, isNew: false);
      expect(find.text('Сизга қандай ёрдам берай?'), findsOneWidget);
      expect(find.byKey(const ValueKey('robot_new_block')), findsNothing);
      expect(find.byKey(const ValueKey('robot_mode_btn_service')), findsOneWidget);
    });

    testWidgets('катта шрифт 2.0 — тошмайди (янги блок ва очилган «Бошқа ёрдам»)', (t) async {
      await open(t, isNew: true, scale: 2);
      expect(t.takeException(), isNull);
      await t.ensureVisible(find.byKey(const ValueKey('robot_more_help')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('robot_more_help')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('robot_mode_btn_service')), findsOneWidget);
    });
  });
}
