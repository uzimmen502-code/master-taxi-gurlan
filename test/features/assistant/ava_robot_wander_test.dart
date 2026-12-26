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
        tips: (_) async => const [],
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

// Давра 20 с (эга 2026-12-22): биринчи сакраш ≈19 с дан кейин — кутиш чегараси давранинг 1,5 баравари.
Future<void> _until(WidgetTester t, bool Function() ok, {int maxMs = 30000}) async {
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

  group('давра (соф): деворда ≈9 с (жонли), ≈1 с сакраш (итарилиш → учиш → қўниш)', () {
    const lane = (top: 200.0, bottom: 560.0);
    const robot = 83.0;
    AvaWanderWalls walls0() => AvaWanderWalls(size: _size, lane: lane, robot: robot);
    const hidden = (1 - kAvaWanderEdgeVisible) * robot;

    List<AvaWanderCycle> chain(int seed, int n) {
      final rng = math.Random(seed);
      final w = walls0();
      final out = <AvaWanderCycle>[avaWanderCycle(rng, w, rightWall: true, startY: 400)];
      for (var i = 1; i < n; i++) {
        final p = out.last;
        out.add(avaWanderCycle(rng, w, rightWall: !p.rightWall, startY: p.jumpToY));
      }
      return out;
    }

    test('ном берилган константалар (эга 2026-12-22): давра 20 с, девор 19 с / сакраш 1 с — сакраш аввалгидан 2× кам',
        () {
      expect(kAvaWanderCycle, const Duration(seconds: 20));
      expect(kAvaWanderWallShare, 0.95);
      expect(kAvaWanderWallSeconds, closeTo(19, 1e-9));
      expect(kAvaWanderJumpSeconds, closeTo(1, 1e-9));
      // Дақиқасига сакрашлар: аввал 6 (10 с давра), энди 3.
      expect(60 / kAvaWanderCycleSeconds, closeTo(3, 1e-9));
      expect(kAvaWanderPushShare + kAvaWanderLandShare, lessThan(0.5));
    });

    test('деворда юриш тезлиги аввалгидан 30 % секин (эга 2026-12-22): 26…42 → 18,2…29,4 px/с', () {
      expect(kAvaWanderClimbSpeedMin, closeTo(26 * 0.7, 1e-9));
      expect(kAvaWanderClimbSpeedMax, closeTo(42 * 0.7, 1e-9));
      // Ҳақиқий ҳаракат ҳам шу чегарадан ошмайди (силлиқ бошланиш/тўхташда ўртача тезлик ≤ энг катта).
      for (final c in chain(5, 20)) {
        for (final s in c.segs.where((s) => !s.pause && s.t1 > s.t0)) {
          final v = (s.y1 - s.y0).abs() / (s.t1 - s.t0);
          expect(v, lessThanOrEqualTo(kAvaWanderClimbSpeedMax + 1e-9));
        }
      }
    });

    test('вақт тақсимоти: 95 % деворда, 5 % сакраш; сакраш ичида итарилиш → учиш → қўниш', () {
      var wall = 0, all = 0;
      for (var s = 0.0; s < 20; s += 0.001) {
        all++;
        if (avaJumpPhase(s) == null) wall++;
      }
      expect(wall / all, closeTo(0.95, 0.002));
      expect(avaJumpPhase(18.99), isNull);
      expect(avaJumpPhase(19.05), AvaJumpPhase.push);
      expect(avaJumpPhase(19.5), AvaJumpPhase.flight);
      expect(avaJumpPhase(19.95), AvaJumpPhase.land);
    });

    test('деворда 75 % кўринади, 25 % экран четида яширин (эга 2026-12-20) — иккала деворда ва четдан чиқиб келишда',
        () {
      expect(kAvaWanderEdgeVisible, 0.75);
      final w = walls0();
      // Чап девор: кўринадиган қисм 0 … left + robot; ўнг: right … эни.
      expect((w.left + robot) / robot, closeTo(0.75, 1e-9));
      expect((_size.width - w.right) / robot, closeTo(0.75, 1e-9));
      expect(-w.left / robot, closeTo(0.25, 1e-9));
      expect((w.right + robot - _size.width) / robot, closeTo(0.25, 1e-9));
      for (final right in [false, true]) {
        final e = avaWanderEntrance(size: _size, right: right, top: 300, robot: robot);
        final visible = right ? _size.width - e.from.at.dx : e.from.at.dx + robot;
        expect(visible / robot, closeTo(0.75, 1e-9), reason: 'right=$right');
      }
      // Деворда ҳамма пайтда (итарилишдан ташқари) 75 % — давра бўйлаб.
      for (final c in chain(11, 10)) {
        for (var s = 0.0; s < kAvaWanderWallSeconds; s += 0.25) {
          final x = avaWanderPose(c, s).at.dx;
          final visible = c.rightWall ? _size.width - x : x + robot;
          expect(visible / robot, closeTo(0.75, 1e-9));
        }
      }
    });

    test('фақат чап ва ўнг деворда (тепа/паст бўйлаб юриш йўқ): 25 % яширин ва ичкарига қия', () {
      final w = walls0();
      for (final c in chain(7, 30)) {
        for (var s = 0.0; s < kAvaWanderWallSeconds; s += 0.05) {
          final p = avaWanderPose(c, s);
          expect(p.at.dx, c.rightWall ? w.right : w.left, reason: '$s');
          expect(p.kind, c.rightWall ? AvaWanderKind.edgeRight : AvaWanderKind.edgeLeft);
          expect(p.tilt, c.rightWall ? -kAvaWanderEdgeTilt : kAvaWanderEdgeTilt);
        }
        expect(w.left, -hidden);
        expect(w.right + robot, _size.width + hidden);
      }
    });

    test('кафтлар: ушлаб турган кафт экранда қимирламайди, иккинчиси янги жойга ўтади (навбат билан)', () {
      var anchored = 0, reaching = 0, switches = 0;
      for (final c in chain(3, 20)) {
        var prevY = avaClimbY(c, 0);
        var prevA = avaClimbGripA(prevY);
        for (var s = 1 / 120; s < kAvaWanderWallSeconds; s += 1 / 120) {
          final y = avaClimbY(c, s);
          final a = avaClimbGripA(y);
          if (a != prevA) switches++;
          if (a == prevA && (y - prevY).abs() > 1e-6) {
            final h0 = avaClimbHands(prevY), h1 = avaClimbHands(y);
            final grip0 = a ? prevY + h0.a : prevY + h0.b;
            final grip1 = a ? y + h1.a : y + h1.b;
            expect(grip1, closeTo(grip0, 1e-9), reason: 'ушлаган кафт маҳкам ($s)');
            anchored++;
            final free0 = a ? prevY + h0.b : prevY + h0.a;
            final free1 = a ? y + h1.b : y + h1.a;
            if ((free1 - free0).abs() > 1e-6) reaching++;
          }
          prevY = y;
          prevA = a;
        }
      }
      expect(anchored, greaterThan(1000));
      expect(reaching, greaterThan(1000), reason: 'иккинчи кафт янги жойга ўтади');
      expect(switches, greaterThan(20), reason: 'навбат билан алмашади');
    });

    test('сакраш: қўллар билан итарилади (деворга босилиб), учади, бошқа деворни ушлаб юмшоқ тўхтайди', () {
      final w = walls0();
      for (final c in chain(5, 20)) {
        final push = avaWanderPose(c, kAvaWanderWallSeconds + kAvaWanderJumpSeconds * kAvaWanderPushShare / 2);
        // Итарилишда девор томонга босилади (экран четидан чуқурроқ).
        expect(c.rightWall ? push.at.dx > w.right : push.at.dx < w.left, isTrue, reason: '$push');
        final h = avaClimbHandsAt(c, kAvaWanderWallSeconds + 0.05);
        expect(h, isNotNull, reason: 'итарилишда кафтлар бор');
        expect(h!.rightWall, c.rightWall);
        expect(avaClimbHandsAt(c, kAvaWanderWallSeconds + 0.5), isNull, reason: 'учишда кафтлар йўқ');
        final cyc = kAvaWanderCycleSeconds;
        final land = avaClimbHandsAt(c, cyc - 0.05);
        expect(land, isNotNull, reason: 'қўнишда деворни ушлайди');
        expect(land!.rightWall, !c.rightWall);
        // Қўниш юмшоқ: охирги кадрларда тезлик камайиб нолга яқинлашади.
        final a = avaWanderPose(c, cyc - 0.10).at, b = avaWanderPose(c, cyc - 0.05).at, e = avaWanderPose(c, cyc).at;
        expect((e - b).distance, lessThan((b - a).distance + 1e-9));
        expect((e - Offset(c.rightWall ? w.left : w.right, c.jumpToY)).distance, lessThan(1e-9));
      }
    });

    test('табиий хилма-хиллик: баландлик, йўналиш, масофа, тезлик ва тўхташлар ҳар сафар бошқача', () {
      final cs = chain(42, 200);
      final takeoffs = cs.map((c) => c.takeoffY.round()).toSet();
      final landings = cs.map((c) => c.jumpToY.round()).toSet();
      final segCounts = cs.map((c) => c.segs.length).toSet();
      var up = 0, down = 0, pauses = 0;
      final durations = <int>{};
      for (final c in cs) {
        for (final s in c.segs) {
          if (s.pause) {
            pauses++;
          } else {
            s.y1 > s.y0 ? down++ : up++;
          }
          durations.add(((s.t1 - s.t0) * 100).round());
        }
      }
      expect(takeoffs.length, greaterThan(120));
      expect(landings.length, greaterThan(120));
      expect(segCounts.length, greaterThanOrEqualTo(3));
      expect(up, greaterThan(100));
      expect(down, greaterThan(100));
      expect(pauses, greaterThan(200));
      expect(durations.length, greaterThan(50));
      // Бир хил seed — бир хил йўл (тестлар учун детерминистик).
      expect(chain(42, 5).map((c) => c.takeoffY), cs.take(5).map((c) => c.takeoffY));
    });

    test('хавфсиз оралиқ: ҳамма пайтда тепа/паст чегара ичида (ёй ҳам тепадан чиқмайди)', () {
      final w = walls0();
      for (final c in chain(11, 40)) {
        for (var s = 0.0; s <= kAvaWanderCycleSeconds; s += 0.01) {
          final p = avaWanderPose(c, s).at;
          expect(p.dy, inInclusiveRange(lane.top - 1e-6, lane.bottom + 1e-6), reason: '$s');
          expect(p.dx, inInclusiveRange(w.left - kAvaWanderPushDepth - 1e-6, w.right + kAvaWanderPushDepth + 1e-6));
        }
      }
    });

    test('ҳаракат узилмайди: кадрлар орасида катта сакраш йўқ, давралар чегарасида ҳам', () {
      final cs = chain(9, 10);
      var prev = avaWanderPose(cs.first, 0);
      for (var i = 0; i < cs.length; i++) {
        final c = cs[i];
        if (i > 0) expect((avaWanderPose(c, 0).at - prev.at).distance, lessThan(1e-6), reason: 'давра чегараси');
        for (var s = 1 / 60; s <= kAvaWanderCycleSeconds + 1e-9; s += 1 / 60) {
          final p = avaWanderPose(c, s);
          expect((p.at - prev.at).distance, lessThan(30), reason: 'i=$i s=$s');
          prev = p;
        }
      }
    });

    test('оралиқ нолга тенг (ётқизилган экран) — деворда ҳамма нуқта ўша баландликда', () {
      final w = AvaWanderWalls(size: const Size(640, 360), lane: (top: 140, bottom: 140), robot: robot);
      final c = avaWanderCycle(math.Random(9), w, rightWall: false, startY: 140);
      for (var s = 0.0; s <= 10; s += 0.1) {
        expect(avaWanderPose(c, s).at.dy, closeTo(140, 1e-9));
      }
    });

    test('бурчакни қисқа йўл билан айлантириш', () {
      expect(avaLerpAngle(math.pi, -kAvaWanderEdgeTilt, 0.5), closeTo(math.pi + (math.pi - kAvaWanderEdgeTilt) / 2, 1e-9));
    });

    test('четдан чиқиб келиш: ўз томонидан, 75 % чиқиб қия → оддий жойига, ўша баландликда', () {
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
    testWidgets('давра: деворга кириш → ≈9 с деворда (кафтлар билан) → ≈1 с сакраш → бошқа девор; хавфсиз оралиқда',
        (t) async {
      await _pump(t);
      final lane = _lane(t);
      await _until(t, () => _count('wander:wall') == 1);
      expect(_count('patrol'), 1);
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('ava_bubble_grip_a')), findsOneWidget, reason: 'деворда кафтлар');
      expect(find.byKey(const ValueKey('ava_bubble_grip_b')), findsOneWidget);
      final wallX = _at(t).dx;
      var spent = 0.1;
      while (_count('wander:jump') == 0) {
        await t.pump(const Duration(milliseconds: 50));
        spent += 0.05;
        expect(_at(t).dx, closeTo(wallX, 0.5), reason: 'фақат деворда (тепа/паст бўйлаб юриш йўқ)');
      }
      expect(spent, closeTo(kAvaWanderWallSeconds, 0.15), reason: '19 с деворда');
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('ava_bubble_grip_a')), findsNothing, reason: 'учишда кафтлар йўқ');
      spent = 0.5;
      while (_count('wander:wall') == 1) {
        await t.pump(const Duration(milliseconds: 50));
        spent += 0.05;
      }
      expect(spent, closeTo(1, 0.15), reason: '1 с сакраш');
      expect((_at(t).dx - wallX).abs(), greaterThan(_size.width / 2), reason: 'бошқа деворга ўтди');
      const hidden = (1 - kAvaWanderEdgeVisible) * kAvaBubbleSize;
      final ys = <double>{};
      for (var i = 0; i < 450; i++) {
        await t.pump(const Duration(milliseconds: 100));
        final at = _at(t);
        ys.add(at.dy.roundToDouble());
        expect(at.dy, greaterThanOrEqualTo(lane.top - 0.5), reason: 'тепа чегара ($i)');
        expect(at.dy, lessThanOrEqualTo(lane.bottom + 0.5), reason: 'пастки чегара ($i)');
        expect(at.dx, greaterThanOrEqualTo(-hidden - kAvaWanderPushDepth - 0.5));
        expect(at.dx + kAvaBubbleSize, lessThanOrEqualTo(_size.width + hidden + kAvaWanderPushDepth + 0.5));
      }
      expect(_count('wander:jump'), greaterThanOrEqualTo(3), reason: '45 с да ≥ 2 давра (давра 20 с); $_events');
      expect(ys.length, greaterThan(10), reason: 'деворда тепа/паст юради');
    });

    testWidgets('жонли юз: робот lively; ишора — деворда жойи, сакрашда фаза/йўналиш, қўнгач табассум вақти', (t) async {
      await _pump(t);
      await _until(t, () => _count('wander:wall') == 1);
      await t.pump(const Duration(milliseconds: 100));
      final r = _robotWidget(t);
      expect(r.lively, isTrue);
      final cue = r.faceCue!;
      final wallRight = _at(t).dx > _size.width / 2;
      expect(cue.value.jump, isNull);
      expect(cue.value.where.dx.sign, wallRight ? 1 : -1);
      expect(cue.value.where.dx.abs(), greaterThan(0.6), reason: 'деворда — экран четида');
      expect(cue.value.tilt, wallRight ? -kAvaWanderEdgeTilt : kAvaWanderEdgeTilt);
      expect(cue.value.sinceLand, double.infinity, reason: 'биринчи девор — сакрашсиз');
      await _until(t, () => _count('wander:jump') == 1);
      await t.pump(const Duration(milliseconds: 400));
      expect(cue.value.jump, AvaJumpPhase.flight);
      expect(cue.value.jumpDir, wallRight ? -1 : 1, reason: 'бошқа девор томонга');
      await _until(t, () => _count('wander:wall') == 2);
      await t.pump(const Duration(milliseconds: 300));
      expect(cue.value.jump, isNull);
      expect(cue.value.sinceLand, inInclusiveRange(0.2, 0.5), reason: 'қўнгач табассум вақти');
      expect(cue.value.where.dx.sign, wallRight ? -1 : 1);
    });

    testWidgets('кафт деворни маҳкам ушлайди: экранда қимирламайди, робот юраётганда', (t) async {
      await _pump(t);
      await _until(t, () => _count('wander:wall') == 1);
      var checked = 0;
      Offset? prevA, prevB;
      double? prevY;
      for (var i = 0; i < 200 && checked < 20; i++) {
        await t.pump(const Duration(milliseconds: 16));
        if (_count('wander:jump') > 0) break;
        final a = t.getTopLeft(find.byKey(const ValueKey('ava_bubble_grip_a')));
        final b = t.getTopLeft(find.byKey(const ValueKey('ava_bubble_grip_b')));
        final y = _at(t).dy;
        if (prevY != null && (y - prevY).abs() > 0.05) {
          // Иккаласидан бири (ушлагани) жойида — иккинчиси юради.
          final aStill = (a - prevA!).distance < 0.01;
          final bStill = (b - prevB!).distance < 0.01;
          if (aStill != bStill) checked++;
        }
        prevA = a;
        prevB = b;
        prevY = y;
      }
      expect(checked, greaterThanOrEqualTo(20), reason: 'бир кафт маҳкам, иккинчиси юради');
    });

    testWidgets('ҳар кадрда фақат қатлам Transform\'и: робот виджети қайта қурилмайди', (t) async {
      await _pump(t);
      await _until(t, () => _count('wander:wall') == 1);
      await t.pump(const Duration(milliseconds: 300));
      final robot = _robotWidget(t);
      final a = _at(t);
      for (var i = 0; i < 60; i++) {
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
