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

Offset _at(WidgetTester t) => t.getTopLeft(_robot);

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

  group('ҳаракат танлови (соф)', () {
    const lane = (top: 200.0, bottom: 560.0);
    const robot = 83.0;

    test('85 / 15: периметр ва сузиш (seed 42, 20 000 марта); периметр ичида 35/35/15/15', () {
      final rng = math.Random(42);
      final n = <AvaWanderKind, int>{for (final k in AvaWanderKind.values) k: 0};
      const total = 20000;
      for (var i = 0; i < total; i++) {
        final s = avaWanderPick(rng, size: _size, lane: lane, robot: robot);
        n[s.kind] = n[s.kind]! + 1;
      }
      final edges = total - n[AvaWanderKind.float]!;
      expect(edges / total, closeTo(0.85, 0.01));
      expect(n[AvaWanderKind.float]! / total, closeTo(0.15, 0.01));
      expect(n[AvaWanderKind.edgeLeft]! / edges, closeTo(0.35, 0.015));
      expect(n[AvaWanderKind.edgeRight]! / edges, closeTo(0.35, 0.015));
      expect(n[AvaWanderKind.edgeTop]! / edges, closeTo(0.15, 0.015));
      expect(n[AvaWanderKind.edgeBottom]! / edges, closeTo(0.15, 0.015));
    });

    test('бир хил seed — бир хил йўл (детерминистик)', () {
      List<AvaWanderStep> run() {
        final r = math.Random(5);
        return [for (var i = 0; i < 20; i++) avaWanderPick(r, size: _size, lane: lane, robot: robot)];
      }

      expect(run().map((s) => '${s.kind}${s.at}'), run().map((s) => '${s.kind}${s.at}'));
    });

    test('хавфсиз оралиқ: ҳамма нуқта тепа/паст чегара ичида; чапда/ўнгда — ярим чиқиб, қия', () {
      final rng = math.Random(3);
      const hidden = (1 - kAvaWanderEdgeVisible) * robot;
      for (var i = 0; i < 5000; i++) {
        final s = avaWanderPick(rng, size: _size, lane: lane, robot: robot);
        expect(s.at.dy, inInclusiveRange(lane.top, lane.bottom), reason: '$s');
        switch (s.kind) {
          case AvaWanderKind.edgeLeft:
            expect(s.at.dx, -hidden);
            expect(s.tilt, kAvaWanderEdgeTilt);
          case AvaWanderKind.edgeRight:
            expect(s.at.dx, _size.width - robot + hidden);
            expect(s.tilt, -kAvaWanderEdgeTilt);
          case AvaWanderKind.edgeTop:
            expect(s.at.dy, lane.top);
            expect(s.at.dx, inInclusiveRange(12, _size.width - 12 - robot));
          case AvaWanderKind.edgeBottom:
            expect(s.at.dy, lane.bottom);
            expect(s.at.dx, inInclusiveRange(12, _size.width - 12 - robot));
          case AvaWanderKind.float:
            expect(s.tilt, 0);
            expect(s.at.dx, inInclusiveRange(12, _size.width - 12 - robot));
        }
      }
    });

    test('оралиқ нолга тенг (ётқизилган экран) — ҳамма нуқта ўша баландликда', () {
      final rng = math.Random(9);
      for (var i = 0; i < 500; i++) {
        final s = avaWanderPick(rng, size: const Size(640, 360), lane: (top: 140, bottom: 140), robot: robot);
        expect(s.at.dy, 140);
      }
    });

    test('тўхташ 2–5,5 с', () {
      final rng = math.Random(11);
      final all = [for (var i = 0; i < 2000; i++) avaWanderPause(rng).inMilliseconds];
      expect(all.every((ms) => ms >= 2000 && ms <= 5500), isTrue);
      expect(all.reduce(math.min), lessThan(2100));
      expect(all.reduce(math.max), greaterThan(5400));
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
    testWidgets('аввал тўхташ (≥ 2 с), кейин ҳаракатлар; ҳар нуқта хавфсиз оралиқда', (t) async {
      await _pump(t);
      final lane = _lane(t);
      await _until(t, () => _count('patrol') == 1);
      await _seconds(t, 1.9);
      expect(_moves(), 0, reason: 'биринчи тўхташ 2 с дан кам эмас');
      await _seconds(t, 3.7);
      expect(_moves(), 1, reason: '5,5 с ичида биринчи ҳаракат');
      final xs = <double>{};
      for (var i = 0; i < 400; i++) {
        await t.pump(const Duration(milliseconds: 100));
        final r = t.getRect(_robot);
        xs.add(r.left.roundToDouble());
        expect(r.top, greaterThanOrEqualTo(lane.top - 0.5), reason: 'тепа чегара ($i)');
        expect(r.top, lessThanOrEqualTo(lane.bottom + 0.5), reason: 'пастки чегара ($i)');
        expect(r.left, greaterThanOrEqualTo(-(1 - kAvaWanderEdgeVisible) * kAvaBubbleSize - 0.5));
        expect(r.right, lessThanOrEqualTo(_size.width + (1 - kAvaWanderEdgeVisible) * kAvaBubbleSize + 0.5));
      }
      expect(_moves(), greaterThanOrEqualTo(6), reason: '40 с да бир неча ҳаракат; $_events');
      expect(xs.length, greaterThan(10), reason: 'ён томонга ҳам юради');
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
