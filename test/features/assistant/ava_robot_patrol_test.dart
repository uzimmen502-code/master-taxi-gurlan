import 'dart:async';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_messages.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_overlay.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_quick_sheet.dart' show AvaBubbleAssistantOpen;
import 'package:ava_gurlan/features/assistant/floating/ava_robot.dart';
import 'package:ava_gurlan/features/home/widgets/ava_bottom_nav.dart' show AvaNavTab;
import 'package:ava_gurlan/features/home/widgets/ava_tab_shell.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Эга 2026-12-18: «Робот бош экранда секин экран пастигача ва яна тепагача ҳаракатланиб турсин, секин
// ҳаракатлансин», тезлик — «20 секунд маъқул». ФАҚАТ бош экранда: жорий чети бўйлаб қидирув майдончаси остидан
// пастки меню устигача ва қайтиб, бир томонга 20 с (секин бошланиб/тўхтаб), учларида 2 с. Гап, тур, варақа, бошқа
// таб/экран, фон — жойида туради ва шу жойидан давом этади; «анимацияни камайтириш» — патрул йўқ.

final _navKey = GlobalKey<NavigatorState>();
final _events = <String>[];
const _searchKey = ValueKey('patrol_search');

int _count(String e) => _events.where((x) => x == e).length;

/// Бош экрандагидек: тепада сарлавҳа ([header]), қидирув майдончаси, остида рўйхат; «Бош» таби патрул белгиси билан,
/// йўл тепаси — қидирув пасти + айлантирилган масофа (бет тепада турганда).
class _FakeHome extends StatefulWidget {
  const _FakeHome({this.header = 160});
  final double header;

  @override
  State<_FakeHome> createState() => _FakeHomeState();
}

class _FakeHomeState extends State<_FakeHome> {
  final _scroll = ScrollController();
  final _search = GlobalKey();

  double? _top() {
    final box = _search.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset(0, box.size.height)).dy + (_scroll.hasClients ? _scroll.offset : 0);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AvaBubbleScope(
        patrol: true,
        patrolTop: _top,
        child: SafeArea(
          bottom: false,
          child: ListView(key: const ValueKey('home_list'), controller: _scroll, children: [
            SizedBox(height: widget.header, child: const Text('top')),
            KeyedSubtree(
              key: _search,
              child: Container(key: _searchKey, padding: const EdgeInsets.all(12), child: const Text('Search AVA')),
            ),
            for (var i = 0; i < 60; i++) SizedBox(height: 60, child: Text('row $i')),
          ]),
        ),
      );
}

Future<void> _pump(
  WidgetTester tester, {
  Size size = const Size(400, 800),
  EdgeInsets padding = EdgeInsets.zero,
  double textScale = 1,
  bool reduceMotion = false,
  Duration hopEvery = const Duration(hours: 1),
  AvaBubbleMessagesLoader? messages,
  ValueNotifier<AvaNavTab>? tab,
  AvaBubbleAssistantOpen? open,
  double header = 160,
  bool patrolScope = true,
}) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  tester.view.padding = FakeViewPadding(top: padding.top * 2, bottom: padding.bottom * 2);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final c = AvaBubbleController.instance;
  final current = tab ?? ValueNotifier(AvaNavTab.home);
  final Widget homeTab = patrolScope ? _FakeHome(header: header) : const Text('no patrol');
  await tester.pumpWidget(MaterialApp(
    navigatorKey: _navKey,
    navigatorObservers: [c.tracker],
    builder: (context, child) {
      Widget w = AvaBubbleOverlay(
        controller: c,
        navigator: () => _navKey.currentState,
        animateRobot: false,
        messages: messages ?? (_) async => const [],
        onMessage: (nav, m, openGroup) async {},
        onEvent: _events.add,
        hopEvery: hopEvery,
        open: open ?? (nav, {required module, scoped = false, subject, openGroup}) async {},
        child: child!,
      );
      if (reduceMotion) w = MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: w);
      return w;
    },
    home: AvaBubbleScope(
      root: true,
      module: AvaBubbleModules.home,
      // Бош экрандагидек: «Бош» таби ҳамиша тирик, бошқа таб танланса — Offstage + TickerMode ўчиқ.
      child: Scaffold(
        body: ValueListenableBuilder<AvaNavTab>(
          valueListenable: current,
          builder: (_, t, __) => AvaTabShell(
            current: t,
            home: homeTab,
            tabBuilder: (_, t) => Text('tab ${t.name}'),
            onBackToHome: () => current.value = AvaNavTab.home,
          ),
        ),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump();
}

Finder get _robot => find.byKey(const ValueKey('ava_bubble_robot'));
Finder get _bubble => find.byKey(const ValueKey('ava_bubble'));

/// Робот тепаси (экранда; патрул силжиши билан).
double _y(WidgetTester t) => t.getTopLeft(_robot).dy;

/// Патрул йўли — шу экран ва ўлчанган қидирув майдончаси бўйича (бет тепада).
({double top, double bottom}) _lane(WidgetTester t, {Size size = const Size(400, 800), EdgeInsets pad = EdgeInsets.zero}) =>
    avaPatrolLane(size, pad, searchBottom: t.getRect(find.byKey(_searchKey)).bottom);

double _expected(({double top, double bottom}) lane, double seconds) =>
    lane.top + avaPatrolFraction(seconds) * (lane.bottom - lane.top);

/// Патрул [n]-марта бошлангунча (ёки давом этгунча) кутади; кейинги кадр — давра соатининг боши (робот ҳали жойида).
Future<void> _untilPatrol(WidgetTester t, [int n = 1]) async {
  var spent = 0;
  while (_count('patrol') < n && spent < 3000) {
    await t.pump(const Duration(milliseconds: 20));
    spent += 20;
  }
  expect(_count('patrol'), greaterThanOrEqualTo(n), reason: 'патрул бошланмади; $_events');
  await t.pump();
}

Future<void> _seconds(WidgetTester t, double s) => t.pump(Duration(milliseconds: (s * 1000).round()));

/// Экран очилади (робот юрмайдиган ҳолатга ўтади — pumpAndSettle тугайди).
Future<void> _push(WidgetTester tester, Route<void> route) async {
  unawaited(_navKey.currentState!.push(route));
  await tester.pumpAndSettle();
}

/// Бош экранга қайтиш — патрул давом этгунча (pumpAndSettle эмас: патрул доим юради).
Future<void> _popToPatrol(WidgetTester tester) async {
  final n = _count('patrol') + 1;
  _navKey.currentState!.pop();
  await _untilPatrol(tester, n);
}

void _moduleOn() =>
    ServiceConfigHolder.setForTest(defaults: const ServiceModuleConfig({kAvaBubbleModuleId: ModuleStatus.enabled}));

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    for (final w in const [FontWeight.w400, FontWeight.w500, FontWeight.w600, FontWeight.w700, FontWeight.w800]) {
      GoogleFonts.inter(fontWeight: w);
    }
    await GoogleFonts.pendingFonts();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AvaBubbleController.instance.debugReset();
    AvaBubbleSession.resetForTest();
    _events.clear();
    _moduleOn();
  });

  tearDown(ServiceConfigHolder.resetForTest);

  group('давра (эга 2026-12-18: 20 с бир томонга, учларида 2 с)', () {
    test('ўрин: 0 с тепа, 10 с ўрта, 20 с паст, 21 с паст (тўхтаган), 42 с тепа; секин бошланиб секин тўхтайди', () {
      expect(kAvaPatrolLeg, const Duration(seconds: 20));
      expect(kAvaPatrolPause, const Duration(seconds: 2));
      expect(kAvaPatrolCycle, const Duration(seconds: 44));
      expect(avaPatrolFraction(0), 0);
      expect(avaPatrolFraction(10), closeTo(0.5, 1e-9));
      expect(avaPatrolFraction(20), 1);
      expect(avaPatrolFraction(21), 1);
      expect(avaPatrolFraction(32), closeTo(0.5, 1e-9), reason: 'тепага кетаётиб ўртада');
      expect(avaPatrolFraction(42), 0);
      expect(avaPatrolFraction(43), 0);
      expect(avaPatrolFraction(44), 0, reason: 'давра такрорланади');
      expect(avaPatrolFraction(54), closeTo(0.5, 1e-9));
      // Ease in/out: бошида ва охирида секин, ўртада тез.
      expect(avaPatrolFraction(1), lessThan(0.02));
      expect(avaPatrolFraction(11) - avaPatrolFraction(9), greaterThan(0.1));
      expect(1 - avaPatrolFraction(19), lessThan(0.02));
    });

    test('тескари: ўриндан давра пайти — аниқ (йўналиш сақланади)', () {
      for (final f in [0.0, 0.1, 0.37, 0.5, 0.9]) {
        final s = avaPatrolSecondsFor(f, down: true);
        expect(avaPatrolFraction(s), closeTo(f, 1e-9), reason: 'пастга $f');
        expect(avaPatrolGoingDown(s), isTrue);
      }
      expect(avaPatrolSecondsFor(1, down: true), 20, reason: 'пастда — пастки тўхташ боши');
      for (final f in [0.1, 0.5, 0.63, 0.9, 1.0]) {
        final s = avaPatrolSecondsFor(f, down: false);
        expect(avaPatrolFraction(s), closeTo(f, 1e-9), reason: 'тепага $f');
        expect(avaPatrolGoingDown(s), isFalse);
      }
      expect(avaPatrolSecondsFor(0, down: false), 42, reason: 'тепада — тепадаги тўхташ боши');
    });
  });

  group('бош экранда юради', () {
    testWidgets('тепадан: 0 / 10 / 20 / 21 / 42 с — тепа, ўрта, паст, паст, тепа (жорий ўнг чет)', (t) async {
      SharedPreferences.setMockInitialValues({AvaBubbleController.kPrefDy: 0.0});
      await _pump(t);
      final lane = _lane(t);
      expect(lane.top, greaterThan(t.getRect(find.byKey(_searchKey)).bottom + kAvaHopHeight),
          reason: 'йўл қидирув майдончасидан пастда (сакраганда ҳам тегмайди)');
      expect(lane.bottom, avaBubbleBand(const Size(400, 800), EdgeInsets.zero).bottom, reason: 'пастки меню устигача');
      // Сақланган жой (тепа оралиқ) йўлдан юқорида — аввал йўлга силлиқ ёпишади, кейин тепадан пастга.
      await _untilPatrol(t);
      final x = t.getTopLeft(_robot).dx;
      expect(x, 400 - 12 - kAvaBubbleSize, reason: 'ўнг четда');
      expect(_y(t), closeTo(lane.top, 0.5), reason: '0 с — тепа');
      await _seconds(t, 10);
      expect(_y(t), closeTo(_expected(lane, 10), 0.5));
      expect(_y(t), closeTo((lane.top + lane.bottom) / 2, 0.5), reason: '10 с — ўрта');
      await _seconds(t, 10);
      expect(_y(t), closeTo(lane.bottom, 0.5), reason: '20 с — паст');
      await _seconds(t, 1);
      expect(_y(t), closeTo(lane.bottom, 0.5), reason: '21 с — пастда тўхтаб турибди');
      await _seconds(t, 10);
      expect(_y(t), closeTo(_expected(lane, 31), 0.5), reason: '31 с — тепага кетмоқда');
      await _seconds(t, 11);
      expect(_y(t), closeTo(lane.top, 0.5), reason: '42 с — тепа');
      expect(t.getTopLeft(_robot).dx, x, reason: 'чет бўйлаб (ён томонга юрмайди)');
      await _seconds(t, 12);
      expect(_y(t), closeTo(_expected(lane, 54), 0.5), reason: '54 с — яна пастга (доим)');
    });

    testWidgets('сукут жой (пастда) — сакрамасдан пастдан бошлайди: 2 с тўхтаб, 20 с да тепага', (t) async {
      await _pump(t);
      final lane = _lane(t);
      await _untilPatrol(t);
      expect(_y(t), closeTo(lane.bottom, 0.5));
      await _seconds(t, 2);
      expect(_y(t), closeTo(lane.bottom, 0.5));
      await _seconds(t, 10);
      expect(_y(t), closeTo((lane.top + lane.bottom) / 2, 0.5));
      await _seconds(t, 10);
      expect(_y(t), closeTo(lane.top, 0.5));
    });

    testWidgets('ҳар кадрда фақат қатлам жойи: пуфакча виджетлари қайта қурилмайди', (t) async {
      await _pump(t);
      await _untilPatrol(t);
      await _seconds(t, 5);
      final robot = t.widget<AvaRobot>(find.descendant(of: _bubble, matching: find.byType(AvaRobot)));
      final y0 = _y(t);
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(_y(t), isNot(closeTo(y0, 0.5)), reason: 'юраяпти');
      expect(identical(t.widget<AvaRobot>(find.descendant(of: _bubble, matching: find.byType(AvaRobot))), robot), isTrue,
          reason: 'робот виджети қайта яратилмади');
    });

    testWidgets('сакраш + айланиш (7 с) патрул пайтида ҳам; сакраш тугагач ўша йўлда', (t) async {
      await _pump(t, hopEvery: const Duration(seconds: 7));
      final lane = _lane(t);
      await _untilPatrol(t);
      await _seconds(t, 7); // сакраш бошланди
      await _seconds(t, 0.2); // сакраш ўртаси
      expect(find.byKey(const ValueKey('ava_bubble_spin')), findsOneWidget, reason: 'айланяпти');
      await _seconds(t, 0.8); // 8 с — сакраш тугади
      expect(find.byKey(const ValueKey('ava_bubble_spin')), findsNothing);
      expect(_y(t), closeTo(_expected(lane, 28), 0.5));
    });
  });

  group('жойида туради ва ўша жойидан давом этади', () {
    testWidgets('гап кўринганда', (t) async {
      final m = AvaBubbleMessage(
        kind: AvaBubbleMessageKind.realty,
        id: 'm1',
        target: AvaBubbleMessageTarget.smGroup,
        targetId: 'onion',
        text: (_) => 'TXT m1',
      );
      await _pump(t, hopEvery: const Duration(seconds: 7), messages: (_) async => [m]);
      await _untilPatrol(t);
      while (_count('balloon:m1') == 0) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(_count('patrol_stop'), 1, reason: 'гап чиқди — тўхтади');
      final y = _y(t);
      await _seconds(t, 4);
      expect(_y(t), y, reason: 'гап пайтида жойида');
      final slot = t.getTopLeft(find.byKey(const ValueKey('ava_bubble_balloon_slot')));
      expect(slot.dy, closeTo(y + 6, 0.5), reason: 'гап роботнинг ёнида');
      while (_count('balloon_end') == 0) {
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pump();
      expect(_count('patrol'), 2, reason: 'гап тугагач давом этди');
      expect(_y(t), closeTo(y, 0.5), reason: 'ўша жойидан (сакрамасдан)');
      await _seconds(t, 3);
      expect(_y(t), lessThan(y - 5), reason: 'тепага кетмоқда');
    });

    testWidgets('тур (шаффоф route) — робот яширин, тур шу жойни ёритади; ёпилгач ўша жойидан', (t) async {
      await _pump(t);
      await _untilPatrol(t);
      await _seconds(t, 9);
      final y = _y(t);
      await _push(t, PageRouteBuilder<void>(opaque: false, pageBuilder: (_, __, ___) => const SizedBox.expand()));
      expect(_bubble, findsNothing);
      final c = AvaBubbleController.instance;
      expect(avaBubbleRestRect(const Size(400, 800), EdgeInsets.zero, right: c.onRight, dy: c.dy).top, closeTo(y, 0.5),
          reason: 'тур ⑦ қадами роботнинг ҳозирги жойини ёритади');
      await _seconds(t, 30);
      await _popToPatrol(t);
      expect(_y(t), closeTo(y, 0.5), reason: 'ўша жойида');
      await _seconds(t, 3);
      expect(_y(t), lessThan(y - 5), reason: 'давом этмоқда');
    });

    testWidgets('робот варақаси (мини-варақа) очиқ — яширин, ёпилгач ўша жойидан', (t) async {
      await _pump(
        t,
        open: (nav, {required module, scoped = false, subject, openGroup}) =>
            showModalBottomSheet<void>(context: nav.context, builder: (_) => const SizedBox(height: 200, child: Text('sheet'))),
      );
      await _untilPatrol(t);
      await _seconds(t, 9);
      await t.tap(find.byKey(const ValueKey('ava_bubble_open')));
      await t.pumpAndSettle();
      expect(find.text('sheet'), findsOneWidget);
      expect(_bubble, findsNothing);
      // Тўхтаган жой (варақа очилган пайт) — контроллерда.
      final c = AvaBubbleController.instance;
      final y = avaBubbleRestRect(const Size(400, 800), EdgeInsets.zero, right: c.onRight, dy: c.dy).top;
      await _seconds(t, 20);
      await _popToPatrol(t);
      expect(_y(t), closeTo(y, 0.5));
      await _seconds(t, 3);
      expect(_y(t), lessThan(y - 5));
    });

    testWidgets('бошқа таб — робот кўринади, жойида туради; «Бош»га қайтганда ўша жойидан', (t) async {
      final tab = ValueNotifier(AvaNavTab.home);
      addTearDown(tab.dispose);
      await _pump(t, tab: tab);
      await _untilPatrol(t);
      await _seconds(t, 9);
      final y = _y(t);
      tab.value = AvaNavTab.cabinet;
      await t.pump();
      await t.pump();
      expect(find.text('tab cabinet'), findsOneWidget);
      expect(_bubble, findsOneWidget, reason: 'бошқа табда ҳам робот бор');
      expect(AvaBubbleController.instance.patrolHere, isFalse);
      await _seconds(t, 20);
      expect(_y(t), closeTo(y, 0.5), reason: 'бошқа табда юрмайди');
      tab.value = AvaNavTab.home;
      await t.pump();
      await t.pump();
      expect(_y(t), closeTo(y, 0.5));
      await _seconds(t, 3);
      expect(_y(t), lessThan(y - 5), reason: 'давом этмоқда');
    });

    testWidgets('бошқа экран (Супермаркет) — юрмайди (фақат бош экран); қайтганда ўша жойидан', (t) async {
      await _pump(t);
      await _untilPatrol(t);
      await _seconds(t, 9);
      final y = _y(t);
      final starts = _count('patrol');
      await _push(
        t,
        MaterialPageRoute<void>(
          builder: (_) => const AvaBubbleScope(module: AvaBubbleModules.supermarket, child: Scaffold(body: Text('sm'))),
        ),
      );
      expect(_bubble, findsOneWidget);
      expect(_y(t), closeTo(y, 0.5), reason: 'ўша жойида');
      await _seconds(t, 25);
      expect(_y(t), closeTo(y, 0.5), reason: 'бошқа экранда юрмайди');
      expect(_count('patrol'), starts);
      await _popToPatrol(t);
      expect(_y(t), closeTo(y, 0.5));
      await _seconds(t, 3);
      expect(_y(t), lessThan(y - 5));
    });

    testWidgets('илова фонда — тўхтайди; қайтганда ўша жойидан', (t) async {
      addTearDown(() => t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      await _pump(t);
      await _untilPatrol(t);
      await _seconds(t, 9);
      final y = _y(t);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await _seconds(t, 60);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      await t.pump();
      expect(_y(t), closeTo(y, 0.5));
      await _seconds(t, 3);
      expect(_y(t), lessThan(y - 5));
    });

    testWidgets('айлантирилса — мўралайди (ўша баландликда), тўхтагач қайтиб ЎША жойидан давом этади', (t) async {
      await _pump(t);
      final lane = _lane(t);
      await _untilPatrol(t);
      await _seconds(t, 9);
      final y = _y(t);
      await t.drag(find.byKey(const ValueKey('home_list')), const Offset(0, -300));
      await t.pump();
      expect(_count('peek'), 1);
      final peekY = _y(t);
      expect(peekY, closeTo(y, 1), reason: 'мўралаш ўша баландликда');
      await t.pumpAndSettle();
      await _seconds(t, 1);
      expect(_y(t), closeTo(peekY, 0.5), reason: 'мўралаётганда юрмайди');
      while (_count('return') == 0) {
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pump();
      expect(_y(t), closeTo(peekY, 0.5), reason: 'ўша жойидан');
      await _seconds(t, 3);
      expect(_y(t), lessThan(peekY - 5), reason: 'йўл ўзгармади (бет айлантирилган бўлса ҳам) — давом этмоқда');
      expect(_y(t), greaterThanOrEqualTo(lane.top - 0.5));
    });

    testWidgets('сурилса — қўйилган жойидан давом этади', (t) async {
      await _pump(t);
      final lane = _lane(t);
      await _untilPatrol(t);
      await _seconds(t, 2.5);
      final y = _y(t);
      final n = _count('patrol') + 1;
      // Ҳақиқий суришдек — ҳар ҳаракатдан кейин кадр.
      final g = await t.startGesture(t.getCenter(find.byKey(const ValueKey('ava_bubble_open'))));
      for (var i = 0; i < 6; i++) {
        await g.moveBy(const Offset(0, -20));
        await t.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await t.pump();
      final dropped = _y(t);
      expect(dropped, lessThan(y - 60), reason: 'сурилди');
      expect(dropped, greaterThan(lane.top));
      await _untilPatrol(t, n);
      expect(_y(t), closeTo(dropped, 0.5), reason: 'қўйилган жойидан');
      await _seconds(t, 3);
      expect(_y(t), lessThan(dropped - 1), reason: 'ўша йўналишда (тепага) давом этмоқда');
    });
  });

  group('патрул йўқ', () {
    testWidgets('«анимацияни камайтириш» ёқиқ — робот жойида', (t) async {
      await _pump(t, reduceMotion: true);
      final y = _y(t);
      await _seconds(t, 30);
      expect(_y(t), y);
      expect(_count('patrol'), 0);
    });

    testWidgets('бош экран эмас (патрул белгиси йўқ) — робот жойида', (t) async {
      await _pump(t, patrolScope: false);
      final y = _y(t);
      await _seconds(t, 30);
      expect(_y(t), y);
      expect(_count('patrol'), 0);
    });
  });

  group('экран чегаралари (қидирув остида, пастки меню устида)', () {
    Future<void> sweep(WidgetTester t, Size size, EdgeInsets pad, {double textScale = 1, double header = 160}) async {
      await _pump(t, size: size, padding: pad, textScale: textScale, header: header);
      final search = t.getRect(find.byKey(_searchKey)).bottom;
      final band = avaBubbleBand(size, pad);
      final lane = _lane(t, size: size, pad: pad);
      await _untilPatrol(t);
      var lo = double.infinity, hi = -double.infinity;
      for (var s = 0.0; s <= 44; s += 0.5) {
        final r = t.getRect(_robot);
        lo = r.top < lo ? r.top : lo;
        hi = r.top > hi ? r.top : hi;
        expect(r.top, greaterThanOrEqualTo(band.top - 0.5), reason: '$size $s');
        expect(r.top, lessThanOrEqualTo(band.bottom + 0.5), reason: '$size $s');
        if (lane.bottom > lane.top) {
          expect(r.top - kAvaHopHeight, greaterThanOrEqualTo(search + kAvaPatrolGap - 0.5),
              reason: '$size $s — сакраганда ҳам қидирувга тегмайди');
          expect(r.bottom, lessThanOrEqualTo(size.height - pad.bottom - kAvaBubbleBottomBand + 0.5),
              reason: '$size $s — пастки меню устида');
        }
        expect(r.right, lessThanOrEqualTo(size.width), reason: 'экранда');
        await _seconds(t, 0.5);
      }
      expect(lo, closeTo(lane.top, 0.5), reason: '$size — йўл тепасигача');
      expect(hi, closeTo(lane.bottom, 0.5), reason: '$size — йўл пастигача');
    }

    testWidgets('360×640, катта шрифт 1,3', (t) async {
      await sweep(t, const Size(360, 640), const EdgeInsets.only(top: 24, bottom: 16), textScale: 1.3);
    });

    testWidgets('412×915', (t) async {
      await sweep(t, const Size(412, 915), const EdgeInsets.only(top: 24));
    });

    testWidgets('ётқизилган (640×360) — йўл нолга тенг: робот ўрнида, чегарадан чиқмайди', (t) async {
      await sweep(t, const Size(640, 360), EdgeInsets.zero);
    });

    testWidgets('қидирув майдончаси паст (360×640) — йўл нолга тенг: робот пастда, қидирувни ёпмайди', (t) async {
      await sweep(t, const Size(360, 640), const EdgeInsets.only(top: 24, bottom: 16), header: 420);
    });
  });
}
