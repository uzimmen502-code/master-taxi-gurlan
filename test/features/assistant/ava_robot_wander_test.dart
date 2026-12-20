import 'dart:async';
import 'dart:math' as math;

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/core/theme/ava_tokens.dart' show AvaLight;
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_messages.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_overlay.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_robot.dart';
import 'package:ava_gurlan/features/home/widgets/ava_bottom_nav.dart' show AvaNavTab;
import 'package:ava_gurlan/features/home/widgets/ava_tab_shell.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_holiday.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderClipRect;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Робот 1-босқичи (эга 2026-12-20, «маъқул, роботни биринчи босқичдан бошла»; намуна `ava_robot_live.html`):
// бош экранда эркин юриш (85 % — периметр бўйлаб мўралаш, 15 % — экран устида сузиш, тўхташ 2–5,5 с, хавфсиз
// оралиқ ўзгармайди), бош экранга қайтганда четдан чиқиб келиш + сакраш + қўл силкитиш, янгилик белгиси (антенна),
// кун вақтига кўра кўриниш (Тошкент), байрам қалпоғи; айлантириш/гап/варақа/бошқа таб — тўхтайди; «камроқ ҳаракат» —
// жойида; dispose — таймерлар тўхтайди.

final _navKey = GlobalKey<NavigatorState>();
final _events = <String>[];
const _searchKey = ValueKey('wander_search');
const _size = Size(400, 800);

int _count(String e) => _events.where((x) => x == e).length;
int _moves() => _events.where((x) => x.startsWith('wander:')).length;

/// Тошкент вақти ([h]:[m]) — UTC + 5.
DateTime _tk(int h, int m) => DateTime.utc(2026, 12, 20, h, m).subtract(const Duration(hours: 5));

class _FakeHome extends StatefulWidget {
  const _FakeHome();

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
        child: ListView(key: const ValueKey('home_list'), controller: _scroll, children: [
          const SizedBox(height: 160, child: Text('top')),
          KeyedSubtree(
            key: _search,
            child: Container(key: _searchKey, padding: const EdgeInsets.all(12), child: const Text('Search AVA')),
          ),
          for (var i = 0; i < 60; i++) SizedBox(height: 60, child: Text('row $i')),
        ]),
      );
}

Future<void> _pump(
  WidgetTester tester, {
  bool reduceMotion = false,
  Duration hopEvery = const Duration(hours: 1),
  AvaBubbleMessagesLoader? messages,
  ValueNotifier<AvaNavTab>? tab,
  bool home = true,
  DateTime Function()? now,
  Future<int> Function()? news,
  bool Function(DateTime)? holiday,
  int seed = 7,
}) async {
  tester.view.physicalSize = _size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final c = AvaBubbleController.instance;
  final current = tab ?? ValueNotifier(AvaNavTab.home);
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
        open: (nav, {required module, scoped = false, subject, openGroup}) async {},
        now: now ?? () => _tk(13, 0),
        random: math.Random(seed),
        newsCount: news ?? () async => 0,
        holidayToday: holiday ?? (_) => false,
        child: child!,
      );
      if (reduceMotion) w = MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: w);
      return w;
    },
    home: AvaBubbleScope(
      root: true,
      module: AvaBubbleModules.home,
      child: Scaffold(
        body: ValueListenableBuilder<AvaNavTab>(
          valueListenable: current,
          builder: (_, t, __) => AvaTabShell(
            current: t,
            home: home ? const _FakeHome() : const Text('no wander'),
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

/// Роботнинг жойи (чап-юқори) — марказдан: юриш қиялиги марказ атрофида, марказ ўзгармайди.
Offset _at(WidgetTester t) => t.getCenter(_robot) - const Offset(kAvaBubbleSize / 2, kAvaBubbleSize / 2);

({double top, double bottom}) _lane(WidgetTester t) =>
    avaPatrolLane(_size, EdgeInsets.zero, searchBottom: t.getRect(find.byKey(_searchKey)).bottom);

Future<void> _until(WidgetTester t, bool Function() ok, {int maxMs = 15000}) async {
  var spent = 0;
  while (!ok() && spent < maxMs) {
    await t.pump(const Duration(milliseconds: 50));
    spent += 50;
  }
  expect(ok(), isTrue, reason: 'кутилган ҳодиса йўқ; $_events');
}

Future<void> _seconds(WidgetTester t, double s) => t.pump(Duration(milliseconds: (s * 1000).round()));

AvaRobot _robotWidget(WidgetTester t) =>
    t.widget<AvaRobot>(find.descendant(of: _bubble, matching: find.byType(AvaRobot)));

/// Илова олиб ташланади ва пуфакча ҳолати янгидан (кейинги _pump учун).
Future<void> _unmount(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  AvaBubbleController.instance.debugReset();
  _events.clear();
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
    AvaBubbleHello.resetForTest();
    _events.clear();
    _moduleOn();
  });

  tearDown(ServiceConfigHolder.resetForTest);

  group('давра (соф): 8 с периметрда доим мўралаб, 2 с сузиш', () {
    const lane = (top: 200.0, bottom: 560.0);
    const robot = 83.0;
    AvaWanderLoop loop0() => AvaWanderLoop(size: _size, lane: lane, robot: robot);
    const hidden = (1 - kAvaWanderEdgeVisible) * robot;

    // Эга 2026-12-20: тепа томон йўқ — «U» йўл (чап, паст, ўнг).
    bool onPerimeter(AvaWanderLoop l, Offset p) =>
        (p.dx - l.left).abs() < 1e-6 ||
        (p.dx - l.right).abs() < 1e-6 ||
        (p.dy - l.bottom).abs() < 1e-6;

    test('ном берилган константалар: давра 10 с, 8 с / 2 с', () {
      expect(kAvaWanderCycle, const Duration(seconds: 10));
      expect(kAvaWanderEdgeShare, 0.8);
      expect(kAvaWanderEdgeSeconds, closeTo(8, 1e-9));
      expect(kAvaWanderFloatSeconds, closeTo(2, 1e-9));
    });

    test('вақт тақсимоти: даврнинг 80 % — периметр (мўралаш), 20 % — сузиш (seed 42, 50 давра)', () {
      final rng = math.Random(42);
      var edge = 0, all = 0;
      var c = avaWanderCycle(rng, loop0(), start: 0);
      for (var k = 0; k < 50; k++) {
        for (var s = 0.0; s < 10; s += 0.01) {
          all++;
          if (avaWanderPose(c, s).edge) edge++;
        }
        c = avaWanderCycle(rng, c.loop, start: c.floatTo);
      }
      expect(edge / all, closeTo(0.8, 0.002));
    });

    test('периметр қисмида доим периметрда ва мўралаш ҳолатида: чап/ўнгда ярим яширинган ва қия', () {
      final rng = math.Random(7);
      final l = loop0();
      for (var k = 0; k < 20; k++) {
        final c = avaWanderCycle(rng, l, start: rng.nextDouble() * l.length);
        for (var s = 0.0; s < kAvaWanderEdgeSeconds; s += 0.05) {
          final p = avaWanderPose(c, s);
          expect(p.edge, isTrue, reason: '$s');
          expect(onPerimeter(l, p.at), isTrue, reason: '$s $p');
          if (p.kind == AvaWanderKind.edgeLeft) {
            expect(p.at.dx, -hidden, reason: 'ярим яширинган');
          }
          if (p.kind == AvaWanderKind.edgeRight) {
            expect(p.at.dx + robot, _size.width + hidden, reason: 'ярим яширинган');
          }
          expect(p.kind, isNot(AvaWanderKind.edgeTop), reason: 'тепа томон йўқ (эга 12-20)');
          expect(p.at.dy, greaterThanOrEqualTo(lane.top - 1e-9), reason: 'экраннинг тепа қисмида юрмайди');
        }
      }
    });

    test('«U» йўл: чап 18°, паст −8°, ўнг −18°; тепа томон йўқ; учида орқага қайтади', () {
      final l = loop0();
      final w = l.right - l.left, h = l.bottom - l.top;
      expect(l.length, closeTo(2 * h + w, 1e-9));
      expect(l.point(h / 2).tilt, closeTo(kAvaWanderEdgeTilt, 1e-9));
      expect(l.point(h + w / 2).tilt, closeTo(kAvaWanderBottomTilt, 1e-9));
      expect(l.point(h + w + h / 2).tilt, closeTo(-kAvaWanderEdgeTilt, 1e-9));
      for (var d = -l.length; d < 3 * l.length; d += 5) {
        final p = l.point(d);
        expect(p.tilt.abs(), lessThan(math.pi / 4), reason: 'ҳеч қаерда тескари эмас');
        expect(p.kind, isNot(AvaWanderKind.edgeTop));
        expect(p.at.dy, greaterThanOrEqualTo(lane.top - 1e-9), reason: '$d');
      }
      // Ўнг четнинг тепасига етгач — тепадан ўтмай орқага қайтади.
      expect((l.point(l.length + 10).at - l.point(l.length - 10).at).distance, lessThan(1e-6));
      expect((l.point(-10).at - l.point(10).at).distance, lessThan(1e-6));
    });

    test('ҳаракат тўхтовсиз ва силлиқ: кадрлар орасида сакраш йўқ (давра чегарасида ҳам)', () {
      final rng = math.Random(3);
      final l = loop0();
      var c = avaWanderCycle(rng, l, start: 100);
      var prev = avaWanderPose(c, 0);
      for (var k = 0; k < 10; k++) {
        for (var s = 1 / 60; s <= 10 + 1e-9; s += 1 / 60) {
          final p = avaWanderPose(c, s);
          expect((p.at - prev.at).distance, lessThan(25), reason: 'k=$k s=$s');
          expect((avaLerpAngle(prev.tilt, p.tilt, 1) - prev.tilt).abs(), lessThan(0.25), reason: 'k=$k s=$s');
          prev = p;
        }
        c = avaWanderCycle(rng, l, start: c.floatTo);
        expect((avaWanderPose(c, 0).at - prev.at).distance, lessThan(1e-6), reason: 'давра чегараси');
      }
    });

    test('хавфсиз оралиқ: ҳамма пайтда тепа/паст чегара ичида (120 / 150 px га кирмайди)', () {
      final rng = math.Random(11);
      final l = loop0();
      for (var k = 0; k < 40; k++) {
        final c = avaWanderCycle(rng, l, start: rng.nextDouble() * l.length);
        for (var s = 0.0; s <= 10; s += 0.05) {
          final p = avaWanderPose(c, s).at;
          // Эга 12-20: тепа томон йўқ — робот [lane.top] дан юқорига чиқмайди; пастки чегара — қатъий.
          expect(p.dy, inInclusiveRange(lane.top - 1e-6, lane.bottom + 1e-6));
          expect(p.dx, inInclusiveRange(l.left - 1e-6, l.right + 1e-6));
        }
      }
    });

    test('сузиш: робот тўлиқ кўринади (ўртасида), бошқа томонга ўтади', () {
      final rng = math.Random(5);
      final l = loop0();
      for (var k = 0; k < 20; k++) {
        final c = avaWanderCycle(rng, l, start: rng.nextDouble() * l.length);
        final mid = avaWanderPose(c, 9);
        expect(mid.kind, AvaWanderKind.float);
        final a = avaWanderPose(c, kAvaWanderEdgeSeconds - 0.01).at;
        final b = avaWanderPose(c, 10).at;
        expect((b - a).distance, greaterThan(100), reason: 'бошқа жойга');
      }
    });

    test('оралиқ нолга тенг (ётқизилган экран) — ҳамма нуқта ўша баландликда', () {
      final l = AvaWanderLoop(size: const Size(640, 360), lane: (top: 140, bottom: 140), robot: robot);
      final c = avaWanderCycle(math.Random(9), l, start: 50);
      for (var s = 0.0; s <= 10; s += 0.1) {
        expect(avaWanderPose(c, s).at.dy, inInclusiveRange(140 - 1e-9, 140 + 1e-9));
      }
    });

    test('энг яқин периметр нуқтаси ва бурчакни қисқа йўл билан айлантириш', () {
      final l = loop0();
      for (final d in [30.0, 250.0, 500.0, 800.0, 1200.0]) {
        expect(l.nearest(l.point(d).at), closeTo(l.wrap(d), 1e-6), reason: '$d');
      }
      // π → −18°: 180° орқага эмас, олдинга (қисқа йўл) айланади.
      expect(avaLerpAngle(math.pi, -kAvaWanderEdgeTilt, 0.5), closeTo(math.pi + (math.pi - kAvaWanderEdgeTilt) / 2, 1e-9));
    });

    test('четдан чиқиб келиш: ўз томонидан, ярим чиқиб қия → оддий жойига, ўша баландликда', () {
      final r = avaWanderEntrance(size: _size, right: true, top: 300, robot: robot);
      expect(r.from.at.dx, greaterThan(_size.width - robot));
      expect(r.from.tilt, -kAvaWanderEdgeTilt);
      expect(r.to.at, const Offset(400 - 12 - robot, 300));
      expect(r.to.tilt, 0);
      final l = avaWanderEntrance(size: _size, right: false, top: 300, robot: robot);
      expect(l.from.at.dx, lessThan(0));
      expect(l.to.at.dx, 12);
    });
  });

  group('кун вақти (Тошкент)', () {
    test('чегаралар 03:59/04:00/10:59/11:00/17:59/18:00/22:59/23:00', () {
      expect(avaRobotLookAt(_tk(3, 59)), AvaRobotLook.night);
      expect(avaRobotLookAt(_tk(4, 0)), AvaRobotLook.morning);
      expect(avaRobotLookAt(_tk(10, 59)), AvaRobotLook.morning);
      expect(avaRobotLookAt(_tk(11, 0)), AvaRobotLook.day);
      expect(avaRobotLookAt(_tk(17, 59)), AvaRobotLook.day);
      expect(avaRobotLookAt(_tk(18, 0)), AvaRobotLook.evening);
      expect(avaRobotLookAt(_tk(22, 59)), AvaRobotLook.evening);
      expect(avaRobotLookAt(_tk(23, 0)), AvaRobotLook.night);
      expect(avaRobotLookAt(_tk(0, 0)), AvaRobotLook.night);
    });

    test('қурилма соат минтақаси эмас — Тошкент (UTC+5)', () {
      // 23:30 UTC = 04:30 Тошкент.
      expect(avaRobotLookAt(DateTime.utc(2026, 12, 20, 23, 30)), AvaRobotLook.morning);
    });

    test('белгилар — Material иконкалари, AVA ранглари (эмодзи эмас): тонг қуёш, кун — йўқ, кеч ой, тун уйқу', () {
      expect(avaRobotLookBadge(AvaRobotLook.morning), (icon: Icons.wb_sunny_rounded, color: AvaLight.brand));
      expect(avaRobotLookBadge(AvaRobotLook.day), isNull);
      expect(avaRobotLookBadge(AvaRobotLook.evening), (icon: Icons.nightlight_round, color: AvaLight.brandText));
      expect(avaRobotLookBadge(AvaRobotLook.night), (icon: Icons.bedtime_rounded, color: AvaLight.ink2));
    });

    testWidgets('тонг — нур ва қуёш; кеч — ой; тун — уйқусираган кўз ва уйқу белгиси; кун — оддий', (t) async {
      for (final (h, look, badge, sleepy) in [
        (8, 'morning', Icons.wb_sunny_rounded, false),
        (13, 'day', null, false),
        (20, 'evening', Icons.nightlight_round, false),
        (1, 'night', Icons.bedtime_rounded, true),
      ]) {
        _events.clear();
        await _pump(t, now: () => _tk(h, 15), home: false);
        expect(find.byKey(ValueKey('ava_bubble_look_$look')), findsOneWidget, reason: '$h');
        expect(find.byKey(const ValueKey('ava_bubble_glow')), look == 'morning' ? findsOneWidget : findsNothing);
        if (badge == null) {
          expect(find.byKey(const ValueKey('ava_bubble_look_badge')), findsNothing);
        } else {
          expect(
              find.descendant(of: find.byKey(const ValueKey('ava_bubble_look_badge')), matching: find.byIcon(badge)),
              findsOneWidget);
          // Белги кичик ва роботни ёпмайди: бурчакда, бош доирасидан ташқарида.
          final b = t.getRect(find.byKey(const ValueKey('ava_bubble_look_badge')));
          final r = t.getRect(_robot);
          expect(b.width * b.height, lessThan(r.width * r.height * 0.06));
          final head = Offset(r.left + r.width * 0.5, r.top + r.height * 107 / 200);
          expect((b.center - head).distance, greaterThan(r.width * 69 / 200), reason: 'бошни ёпмайди');
        }
        expect(_robotWidget(t).sleepy, sleepy);
        await _unmount(t);
      }
    });
  });

  group('янгилик белгиси ва байрам қалпоғи (янги ўқишсиз)', () {
    testWidgets('дайжест кэшида туман янгиликлари > 0 — антенна қизил; 0 — оддий', (t) async {
      await _pump(t, news: () async => 3, home: false);
      await t.pump();
      expect(_robotWidget(t).alert, isTrue);
      await _unmount(t);
      await _pump(t, news: () async => 0, home: false);
      await t.pump();
      expect(_robotWidget(t).alert, isFalse);
    });

    testWidgets('бош экран саломи янгиликлар сонини олиб келса — белги ёнади', (t) async {
      await _pump(t, home: false);
      expect(_robotWidget(t).alert, isFalse);
      AvaBubbleHello.request(firstName: '', news: 2);
      await t.pump();
      expect(_robotWidget(t).alert, isTrue);
    });

    testWidgets('байрам куни — қалпоқ; оддий кун — йўқ', (t) async {
      await _pump(t, holiday: (_) => true, home: false);
      expect(find.byKey(const ValueKey('ava_bubble_hat')), findsOneWidget);
      await _unmount(t);
      await _pump(t, holiday: (_) => false, home: false);
      expect(find.byKey(const ValueKey('ava_bubble_hat')), findsNothing);
    });

    test('байрам календари: бугун (Тошкент) — ҳа; эртага/туғилган кун/ўчиқ — йўқ', () {
      HolidayOccasion o(String id, String md, {String kind = kHolidayKindHoliday, String stage = ''}) =>
          HolidayOccasion(id: id, names: const {'uz_Cyrl': 'Б'}, kind: kind, ruleType: 'fixed', md: md, stage: stage);
      // 2026-03-21 00:30 Тошкент = 2026-03-20 19:30 UTC.
      final now = DateTime.utc(2026, 3, 20, 19, 30);
      expect(avaHolidayToday([o('navruz', '03-21')], now), isTrue);
      expect(avaHolidayToday([o('navruz', '03-22')], now), isFalse);
      expect(avaHolidayToday([o('bd', '03-21', kind: kHolidayKindBirthday)], now), isFalse);
      expect(avaHolidayToday([o('navruz', '03-21', stage: 'off')], now), isFalse);
      expect(avaHolidayToday(const [], now), isFalse);
    });
  });

  group('бош экранда эркин юриш', () {
    testWidgets('давра: периметрга кириш → 8 с мўралаш → 2 с сузиш → яна периметр; ҳар пайт хавфсиз оралиқда',
        (t) async {
      await _pump(t);
      final lane = _lane(t);
      await _until(t, () => _count('wander:edge') == 1);
      expect(_count('patrol'), 1);
      // Периметрда мўралаётганда ер сояси йўқ.
      await t.pump(const Duration(milliseconds: 100));
      var spent = 0.1;
      while (_count('wander:float') == 0) {
        await t.pump(const Duration(milliseconds: 50));
        spent += 0.05;
      }
      expect(spent, closeTo(8, 0.15), reason: '8 с периметр');
      spent = 0;
      while (_count('wander:edge') == 1) {
        await t.pump(const Duration(milliseconds: 50));
        spent += 0.05;
      }
      expect(spent, closeTo(2, 0.15), reason: '2 с сузиш');
      final xs = <double>{};
      const hidden = (1 - kAvaWanderEdgeVisible) * kAvaBubbleSize;
      for (var i = 0; i < 250; i++) {
        await t.pump(const Duration(milliseconds: 100));
        final at = _at(t);
        xs.add(at.dx.roundToDouble());
        expect(at.dy, greaterThanOrEqualTo(lane.top - hidden - 0.5), reason: 'тепа чегара ($i)');
        // Чизилган қисм хавфсиз оралиқ тепасидан юқорига чиқмайди: кесиш чизиғи — оралиқ тепаси.
        final clip = t.renderObject<RenderClipRect>(find.byKey(const ValueKey('ava_bubble_safe_clip')));
        expect(clip.clipBehavior, Clip.hardEdge);
        expect(clip.localToGlobal(Offset(0, clip.clipper!.getClip(clip.size).top)).dy, closeTo(lane.top, 0.5));
        expect(at.dy, lessThanOrEqualTo(lane.bottom + 0.5), reason: 'пастки чегара ($i)');
        expect(at.dx, greaterThanOrEqualTo(-hidden - 0.5));
        expect(at.dx + kAvaBubbleSize, lessThanOrEqualTo(_size.width + hidden + 0.5));
      }
      expect(_count('wander:float'), greaterThanOrEqualTo(3), reason: '25 с да ≥ 2 давра; $_events');
      expect(xs.length, greaterThan(20), reason: 'тўхтовсиз юради');
    });

    testWidgets('ҳар кадрда фақат қатлам Transform\'и: робот виджети қайта қурилмайди', (t) async {
      await _pump(t);
      await _until(t, () => _count('wander:edge') == 1);
      await t.pump(const Duration(milliseconds: 500));
      final robot = _robotWidget(t);
      final a = _at(t);
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(_at(t), isNot(a), reason: 'юраяпти');
      expect(identical(_robotWidget(t), robot), isTrue, reason: 'робот виджети қайта яратилмади');
    });

    testWidgets('салом балонида ҳам қўл силкитади (қулоқ эмас — қўл виджети)', (t) async {
      await _pump(t, home: false);
      AvaBubbleHello.request(firstName: '', news: 0);
      await t.pump();
      expect(_count('wave'), 1);
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('ava_bubble_wave')), findsOneWidget);
      expect(find.byType(AvaRobotWaveHand), findsOneWidget);
      // Танага уланмаган: кафт роботдан четда (оралиқ билан), қулоқдан эмас.
      final hand = t.getRect(find.byType(AvaRobotWaveHand));
      final body = t.getRect(_robot);
      final head = Offset(body.left + body.width * 0.5, body.top + body.height * 107 / 200);
      expect((hand.center - head).distance, greaterThan(body.width * 69 / 200 + hand.width / 2), reason: 'бошдан ташқарида $hand $body');
      expect(hand.center.dy, lessThan(body.top + body.height * 0.4), reason: 'қулоқ баландлигида эмас');
      await t.pump(const Duration(seconds: 2));
      expect(find.byType(AvaRobotWaveHand), findsNothing, reason: 'бошқа пайт яширин');
    });

    testWidgets('«камроқ ҳаракат» ёқиқ — жойида туради', (t) async {
      await _pump(t, reduceMotion: true);
      final at = _at(t);
      await _seconds(t, 30);
      expect(_at(t), at);
      expect(_count('patrol'), 0);
      expect(_moves(), 0);
    });

    testWidgets('бош экран эмас (белги йўқ) — юрмайди', (t) async {
      await _pump(t, home: false);
      final at = _at(t);
      await _seconds(t, 30);
      expect(_at(t), at);
      expect(_moves(), 0);
    });

    testWidgets('робот модули ёпиқ — ҳеч нарса', (t) async {
      ServiceConfigHolder.setForTest();
      await _pump(t);
      await _seconds(t, 20);
      expect(_bubble, findsNothing);
      expect(_count('patrol'), 0);
    });
  });

  group('тўхтайди', () {
    testWidgets('айлантирилганда — мўралайди, юрмайди; тўхтагач қайтиб яна юради', (t) async {
      await _pump(t);
      await _until(t, () => _moves() >= 2);
      final n = _moves();
      await t.drag(find.byKey(const ValueKey('home_list')), const Offset(0, -300));
      await t.pump();
      expect(_count('peek'), 1);
      expect(_count('patrol_stop'), greaterThanOrEqualTo(1));
      await t.pumpAndSettle();
      expect(_moves(), n, reason: 'айлантириш пайтида ҳаракат йўқ');
      await _until(t, () => _count('return') == 1);
      await _until(t, () => _moves() > n, maxMs: 7000);
    });

    testWidgets('гап кўринганда — яқин четда, жойида; гап тугагач давом этади', (t) async {
      final m = AvaBubbleMessage(
        kind: AvaBubbleMessageKind.realty,
        id: 'm1',
        target: AvaBubbleMessageTarget.smGroup,
        targetId: 'onion',
        text: (_) => 'TXT m1',
      );
      await _pump(t, hopEvery: const Duration(seconds: 9), messages: (_) async => [m]);
      await _until(t, () => _count('balloon:m1') == 1);
      expect(_count('patrol_stop'), greaterThanOrEqualTo(1));
      await _seconds(t, 0.4);
      final at = _at(t);
      expect([12.0, 400 - 12 - kAvaBubbleSize], contains(closeTo(at.dx, 0.5)), reason: 'яқин четда');
      final n = _moves();
      await _seconds(t, 4);
      expect(_at(t), at, reason: 'гап пайтида жойида');
      expect(_moves(), n);
      final slot = t.getTopLeft(find.byKey(const ValueKey('ava_bubble_balloon_slot')));
      expect(slot.dy, closeTo(at.dy + 6, 0.5), reason: 'гап роботнинг ёнида');
      await _until(t, () => _count('balloon_end') == 1);
      await _until(t, () => _moves() > n, maxMs: 7000);
    });

    testWidgets('тур (шаффоф route) — яширин; тур роботнинг ҳозирги жойини ёритади', (t) async {
      await _pump(t);
      await _until(t, () => _moves() >= 1);
      await _seconds(t, 0.6); // ҳаракат ўртасида
      final y = _at(t).dy;
      unawaited(_navKey.currentState!.push(
          PageRouteBuilder<void>(opaque: false, pageBuilder: (_, __, ___) => const SizedBox.expand())));
      await t.pumpAndSettle();
      expect(_bubble, findsNothing);
      final c = AvaBubbleController.instance;
      final band = avaBubbleBand(_size, EdgeInsets.zero);
      expect(avaBubbleRestRect(_size, EdgeInsets.zero, right: c.onRight, dy: c.dy).top,
          closeTo(y.clamp(band.top, band.bottom), 1));
      final n = _moves();
      await _seconds(t, 20);
      expect(_moves(), n, reason: 'тур пайтида юрмайди');
      _navKey.currentState!.pop();
      await _until(t, () => _moves() > n, maxMs: 8000);
    });

    testWidgets('бошқа таб — кўринади, юрмайди; «Бош»га қайтганда четдан чиқиб келади, сакрайди, қўл силкитади',
        (t) async {
      final tab = ValueNotifier(AvaNavTab.home);
      addTearDown(tab.dispose);
      await _pump(t, tab: tab);
      await _until(t, () => _moves() >= 1);
      tab.value = AvaNavTab.cabinet;
      await t.pump();
      await t.pump();
      expect(_bubble, findsOneWidget);
      await _seconds(t, 1);
      final at = _at(t);
      final n = _moves();
      await _seconds(t, 20);
      expect(_at(t), at, reason: 'бошқа табда жойида');
      expect(_moves(), n);
      tab.value = AvaNavTab.home;
      await t.pump();
      await t.pump();
      expect(_count('entrance'), 1);
      await t.pump(const Duration(milliseconds: 16));
      final start = _at(t);
      final c = AvaBubbleController.instance;
      expect(c.onRight ? start.dx > _size.width - kAvaBubbleSize : start.dx < 0, isTrue, reason: 'четдан ($start)');
      await _until(t, () => _count('wave') == 1, maxMs: 3000);
      await t.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('ava_bubble_wave')), findsOneWidget, reason: 'қўл силкитяпти');
      final inside = _at(t);
      expect(inside.dx, c.onRight ? closeTo(400 - 12 - kAvaBubbleSize, 0.5) : closeTo(12, 0.5));
      await _seconds(t, 1.5);
      expect(find.byKey(const ValueKey('ava_bubble_wave')), findsNothing);
    });

    testWidgets('бош экрандаги биринчи кўриниш — четдан чиқиб келиш ЙЎҚ (фақат қайтганда)', (t) async {
      await _pump(t);
      await _until(t, () => _moves() >= 2);
      expect(_count('entrance'), 0);
    });

    testWidgets('dispose — таймер ва анимациялар тўхтайди (кутилаётган таймер йўқ)', (t) async {
      await _pump(t);
      await _until(t, () => _moves() >= 1);
      await t.pump(const Duration(milliseconds: 300)); // ҳаракат ўртасида
      await t.pumpWidget(const SizedBox());
      await _seconds(t, 10);
      final n = _moves();
      await _seconds(t, 10);
      expect(_moves(), n);
    });
  });
}
