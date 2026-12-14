import 'dart:async';
import 'dart:math' as math;

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/assistant/assistant_entry.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_messages.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_overlay.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_toggle.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_quick_sheet.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_robot.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_conversation.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_message.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_status.dart';
import 'package:ava_gurlan/features/assistant/screens/assistant_chat_screen.dart';
import 'package:ava_gurlan/features/assistant/services/assistant_service.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Эга 2026-12-13: AI пуфакча — робот (4 ҳолат), ҳамма экранда.
// Эга 2026-12-14 (пуфакча v2): 72 px; ҳар 7 с сакраш + тик ўқ атрофида айланиш; 3 сакрашдан кейин ёки экран
// айлантирилса — четдан мўралайди (45°, ≈ярми, иккита қўл); мўралаётганга тегилса — сакраб чиқади ва салом;
// илова очилганда ҳақиқий маълумотдан хабарлар (ҳар сакрашда биттадан, гап 6 с).

class _FakeService implements AssistantService {
  _FakeService([this.status]);
  AssistantStatus? status;
  int statusCalls = 0;
  final sent = <String>[];
  final _messages = StreamController<List<AssistantMessage>>.broadcast();

  @override
  Future<AssistantStatus> getStatus() async {
    statusCalls++;
    final s = status;
    if (s == null) throw const AssistantException('upstream_unavailable');
    return s;
  }

  @override
  Future<AssistantReply> send(String text, {String? conversationId}) async {
    sent.add(text);
    return AssistantReply(reply: 'ok', messageId: 'm2', conversationId: 'c1', status: status!);
  }

  @override
  Stream<List<AssistantMessage>> watchMessages(String uid, String conversationId, {int limit = 400}) =>
      _messages.stream;

  @override
  Stream<AssistantConversation?> watchConversation(String uid, String conversationId) => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

AssistantStatus _status({bool pro = false, int used = 0}) => AssistantStatus.fromMap({
      'pro': pro,
      'dailyLimit': 10,
      'usedToday': used,
      'packages': const [],
    });

final _navKey = GlobalKey<NavigatorState>();
final _opened = <String>[];

/// Босилган пайтдаги экран ҳолати (тур, белгиланганми, мавзу, гуруҳ очувчи) — варақага шу узатилади.
final _targets = <AvaBubbleTarget>[];

/// Пуфакча ҳодисалари ([AvaBubbleOverlay.onEvent]): `cycle`, `hop`, `peek`, `out`, `balloon:<id>`, ...
final _events = <String>[];

/// Босилган хабарлар ([AvaBubbleOverlay.onMessage]).
final _acted = <AvaBubbleMessage>[];

/// Ҳодисалар вақти билан (мс, сохта соат) — хато бўлса ҳисоботда кўринади.
final _timeline = <String>[];
var _t0 = DateTime(2000);

/// Илова каби: илдиз — бош саҳифа белгиси; пуфакча [MaterialApp.builder] да. Хабарлар сукут бўйича — йўқ
/// (тармоқсиз); [reduceMotion] — тизимда «анимацияни камайтириш»; [ticker] — пуфакча устидаги TickerMode.
Future<void> _pumpApp(
  WidgetTester tester, {
  AvaBubbleController? controller,
  bool rootScope = true,
  Widget? home,
  AvaBubbleMessagesLoader? messages,
  bool reduceMotion = false,
  ValueListenable<bool>? ticker,
  Duration hopEvery = const Duration(seconds: 7),
  DateTime Function()? now,
}) async {
  tester.view.physicalSize = const Size(400 * 2, 800 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  _t0 = tester.binding.clock.now();
  _timeline.clear();
  final c = controller ?? AvaBubbleController.instance;
  final body = home ??
      Scaffold(
        appBar: AppBar(title: const Text('home')),
        body: ListView(key: const ValueKey('home_list'), children: [
          for (var i = 0; i < 60; i++) SizedBox(height: 60, child: Text('row $i')),
        ]),
      );
  await tester.pumpWidget(MaterialApp(
    navigatorKey: _navKey,
    navigatorObservers: [c.tracker],
    builder: (context, child) {
      Widget w = AvaBubbleOverlay(
        controller: c,
        navigator: () => _navKey.currentState,
        animateRobot: false,
        messages: messages ?? (_) async => const [],
        onMessage: (nav, m, openGroup) async => _acted.add(m),
        onEvent: (e) {
          _events.add(e);
          _timeline.add('${tester.binding.clock.now().difference(_t0).inMilliseconds}:$e');
        },
        hopEvery: hopEvery,
        now: now,
        // Ишлаб чиқаришдаги йўл: overlay [AvaBubbleTarget] майдонларини ўзи узатади — тест фақат [openAvaBubbleAssistant]
        // ни алмаштиради (review bubble-nav-2: аввал бутун узатиш қатори тестда алмаштирилиб, текширилмасди).
        open: (nav, {required module, scoped = false, subject, openGroup}) async {
          _opened.add(module);
          _targets.add((module: module, scoped: scoped, subject: subject, openGroup: openGroup));
        },
        child: child!,
      );
      if (ticker != null) {
        final inner = w;
        w = ValueListenableBuilder<bool>(
          valueListenable: ticker,
          builder: (_, on, __) => TickerMode(enabled: on, child: inner),
        );
      }
      if (reduceMotion) w = MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: w);
      return w;
    },
    home: rootScope ? AvaBubbleScope(controller: c, root: true, module: AvaBubbleModules.home, child: body) : body,
  ));
  await tester.pump();
  await tester.pump();
}

/// Сохта соат бўйича вақт ўтказиш (кадрлар билан — анимациялар ҳам юради).
Future<void> _advance(WidgetTester t, Duration d, {Duration step = const Duration(milliseconds: 100)}) async {
  var left = d;
  while (left > Duration.zero) {
    final s = left < step ? left : step;
    await t.pump(s);
    left -= s;
  }
}

/// [ok] бажарилгунча (энг кўпи [max]) вақт ўтказади; ўтган вақтни қайтаради.
Future<Duration> _until(WidgetTester t, bool Function() ok, {Duration max = const Duration(seconds: 30)}) async {
  var spent = Duration.zero;
  while (!ok() && spent < max) {
    await t.pump(const Duration(milliseconds: 100));
    spent += const Duration(milliseconds: 100);
  }
  expect(ok(), isTrue, reason: 'кутилган ҳолат $max ичида келмади; ${_timeline.join(' ')}');
  return spent;
}

int _count(String e) => _events.where((x) => x == e).length;

Duration _s(num seconds) => Duration(milliseconds: (seconds * 1000).round());

/// Хабар (сохта манба учун; матн — оддий).
AvaBubbleMessage _msg(
  String id, {
  AvaBubbleMessageKind kind = AvaBubbleMessageKind.realty,
  Future<void> Function()? onActed,
}) =>
    AvaBubbleMessage(
      kind: kind,
      id: id,
      target: AvaBubbleMessageTarget.smGroup,
      targetId: 'onion',
      text: (_) => 'TXT $id',
      onActed: onActed,
    );

/// Ҳодиса вақти (мс, [_timeline] дан; биринчи ёки [last] — охирги учраши).
int _at(String e, {bool last = false}) {
  bool match(String x) => x.substring(x.indexOf(':') + 1) == e;
  final x = last ? _timeline.lastWhere(match, orElse: () => '') : _timeline.firstWhere(match, orElse: () => '');
  expect(x, isNotEmpty, reason: '$e йўқ; ${_timeline.join(' ')}');
  return int.parse(x.substring(0, x.indexOf(':')));
}

/// Бош саҳифа рўйхатини айлантириш (фойдаланувчи бармоғи); айлантирилган пайт (мс, [_timeline] соати) қайтади.
Future<int> _scroll(WidgetTester tester) async {
  await tester.drag(find.byKey(const ValueKey('home_list')), const Offset(0, -300));
  final at = tester.binding.clock.now().difference(_t0).inMilliseconds;
  await tester.pumpAndSettle();
  return at;
}

/// Мўралаётган робот билан гап ёнма-ён: гап ички томонда, экранда, роботга ва қўлларга тегмайди, баландлиги роботникидек.
void _expectBalloonBesidePeek(WidgetTester tester, {required bool right}) {
  final robot = tester.getRect(_robot);
  final balloon = tester.getRect(_balloonF);
  if (right) {
    expect(balloon.right, lessThanOrEqualTo(robot.left), reason: 'ички томон (робот ўнг четда)');
  } else {
    expect(balloon.left, greaterThanOrEqualTo(robot.right), reason: 'ички томон (робот чап четда)');
  }
  expect(balloon.left, greaterThanOrEqualTo(0), reason: 'тўлиқ экранда');
  expect(balloon.right, lessThanOrEqualTo(400), reason: 'тўлиқ экранда');
  expect(balloon.top, greaterThanOrEqualTo(0));
  expect(balloon.bottom, lessThanOrEqualTo(800));
  expect((balloon.center.dy - robot.center.dy).abs(), lessThan(20), reason: 'роботнинг ёнида (баландлиги)');
  for (final k in const ['ava_bubble_hand_top', 'ava_bubble_hand_bottom']) {
    expect(balloon.overlaps(tester.getRect(find.byKey(ValueKey(k)))), isFalse, reason: '$k устига тушмайди');
  }
}

Finder get _bubble => find.byKey(const ValueKey('ava_bubble'));
Finder get _open => find.byKey(const ValueKey('ava_bubble_open'));
Finder get _peekF => find.byKey(const ValueKey('ava_bubble_peek'));
Finder get _robot => find.byKey(const ValueKey('ava_bubble_robot'));
Finder get _balloonF => find.byKey(const ValueKey('ava_bubble_balloon'));

/// Мўралаш қиялиги (радиан) — `ava_bubble_tilt` трансформидан.
double _tilt(WidgetTester t) {
  final m = t.widget<Transform>(find.byKey(const ValueKey('ava_bubble_tilt'))).transform;
  return math.atan2(m.entry(1, 0), m.entry(0, 0));
}

AvaRobot _robotWidget(WidgetTester t) => t.widget<AvaRobot>(find.descendant(of: _bubble, matching: find.byType(AvaRobot)));

/// Ўчиқ — созланмаган (бугунги production: модул ҳеч қайси қатламда йўқ → яширин).
void _moduleOn([bool on = true]) => on
    ? ServiceConfigHolder.setForTest(defaults: const ServiceModuleConfig({kAvaBubbleModuleId: ModuleStatus.enabled}))
    : ServiceConfigHolder.setForTest();

Future<void> _push(WidgetTester tester, Widget screen) async {
  unawaited(_navKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => screen)));
  await tester.pumpAndSettle();
}

Future<void> _pop(WidgetTester tester) async {
  _navKey.currentState!.pop();
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    for (final w in const [FontWeight.w400, FontWeight.w500, FontWeight.w600, FontWeight.w700, FontWeight.w800]) {
      GoogleFonts.inter(fontWeight: w);
    }
    await GoogleFonts.pendingFonts();
    // Рўйхатдан ўтмаган йўл ҳозирги кириш варақасини очади — у `AssistantService()` яратади (Firebase).
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AvaBubbleController.instance.debugReset();
    AvaBubbleSession.resetForTest();
    _opened.clear();
    _targets.clear();
    _events.clear();
    _acted.clear();
    _moduleOn();
  });

  tearDown(ServiceConfigHolder.resetForTest);

  group('модул (админ «Ҳудудлар ва хизматлар»)', () {
    test('ai_bubble рўйхатда; созлама йўқ — ЎЧИҚ (42-банд: OFF → пилот → ҳамма)', () {
      expect(kKnownModuleIds, contains(kAvaBubbleModuleId));
      expect(unsetModuleStatus(kAvaBubbleModuleId), ModuleStatus.hidden);
      ServiceConfigHolder.resetForTest();
      expect(ServiceConfigHolder.isVisible(kAvaBubbleModuleId), isFalse);
    });

    testWidgets('модул ўчиқ — пуфакча йўқ; ёқилса — чиқади', (tester) async {
      _moduleOn(false);
      await _pumpApp(tester);
      expect(_bubble, findsNothing);
      _moduleOn();
      ServiceConfigHolder.revision.value++;
      await tester.pump();
      await tester.pump();
      expect(_bubble, findsOneWidget);
      expect(_open, findsOneWidget, reason: 'кўринганда ўз жойида (мўраламайди)');
    });
  });

  group('қаерда кўринади', () {
    testWidgets('илдиз бош саҳифа эмас (онбординг, кириш) — йўқ', (tester) async {
      await _pumpApp(tester, rootScope: false);
      expect(_bubble, findsNothing);
    });

    testWidgets('фойдаланувчи билан юради: оддий экран очилса — бор; AI чат каби яширин экранда — йўқ', (tester) async {
      await _pumpApp(tester);
      await _push(tester, const Scaffold(body: Text('screen')));
      expect(_bubble, findsOneWidget);
      await _push(tester, const AvaBubbleScope(hidden: true, child: Scaffold(body: Text('video'))));
      expect(_bubble, findsNothing);
      await _pop(tester);
      expect(_bubble, findsOneWidget);
    });

    testWidgets('AI чат экранининг ўзида — йўқ', (tester) async {
      await _pumpApp(tester);
      await _push(tester, AssistantChatScreen(phone: '998901234567', service: _FakeService(_status())));
      expect(find.byType(AssistantChatScreen), findsOneWidget);
      expect(_bubble, findsNothing);
    });

    testWidgets('варақа ёки диалог устида — йўқ (тўлов тасдиғи ва ҳ.к. ёпилмасин)', (tester) async {
      await _pumpApp(tester);
      unawaited(
          showDialog<void>(context: _navKey.currentContext!, builder: (_) => const AlertDialog(title: Text('pay'))));
      await tester.pumpAndSettle();
      expect(_bubble, findsNothing);
      await _pop(tester);
      expect(_bubble, findsOneWidget);
    });

    testWidgets('клавиатура очиқ — йўқ', (tester) async {
      await _pumpApp(tester);
      expect(_bubble, findsOneWidget);
      tester.view.viewInsets = const FakeViewPadding(bottom: 600);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      expect(_bubble, findsNothing);
    });

    testWidgets('бош саҳифанинг яширин табидаги белги (AVAGram танланмаган) таъсир қилмайди', (tester) async {
      final tabOn = ValueNotifier(false);
      await _pumpApp(
        tester,
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: tabOn,
            builder: (_, on, __) => TickerMode(
              enabled: on,
              child: const AvaBubbleScope(hidden: true, child: Text('avagram')),
            ),
          ),
        ),
      );
      expect(_bubble, findsOneWidget, reason: 'AVAGram таби яширин');
      tabOn.value = true;
      await tester.pump();
      await tester.pump();
      expect(_bubble, findsNothing, reason: 'AVAGram танланди — тўлиқ экран видео');
      tabOn.value = false;
      await tester.pump();
      await tester.pump();
      expect(_bubble, findsOneWidget);
    });
  });

  group('ҳаракат', () {
    testWidgets('72 px ҳамма экранда; ҳит-майдон роботдан кичик эмас', (tester) async {
      await _pumpApp(tester);
      expect(tester.getSize(_robot), const Size(72, 72));
      final hit = tester.getSize(_open);
      expect(hit.width, greaterThanOrEqualTo(72));
      expect(hit.height, greaterThanOrEqualTo(72));
      await _push(tester, const AvaBubbleScope(module: AvaBubbleModules.supermarket, child: Scaffold(body: Text('sm'))));
      expect(tester.getSize(_robot), const Size(72, 72));
    });

    testWidgets('ҳар 7 с да сакраш (айланиш билан); 3 тасидан кейин (≈21 с) четдан мўралайди', (tester) async {
      await _pumpApp(tester);
      await _advance(tester, _s(6.9));
      expect(_count('hop'), 0);
      await _advance(tester, _s(0.2));
      expect(_count('hop'), 1);
      await _advance(tester, _s(7));
      expect(_count('hop'), 2);
      expect(_open, findsOneWidget);
      await _advance(tester, _s(6.5));
      expect(_count('peek'), 0, reason: '2 та сакрашда ҳали мўраламайди');
      await _advance(tester, _s(1.5));
      expect(_count('hop'), 3);
      expect(_count('peek'), 1);
      await tester.pumpAndSettle();
      expect(_peekF, findsOneWidget);
      // 45° қия (ўнг четда — бош ичкарига эгилган), ≈ярми кўринади, иккита қўл чети ушлаган.
      expect(_tilt(tester), closeTo(-math.pi / 4, 1e-6));
      final r = tester.getRect(_robot);
      expect((400 - r.left) / r.width, inInclusiveRange(0.45, 0.65));
      for (final k in const ['ava_bubble_hand_top', 'ava_bubble_hand_bottom']) {
        final h = tester.getRect(find.byKey(ValueKey(k)));
        expect(h.left, lessThan(400), reason: '$k экранда');
        expect(h.right, greaterThanOrEqualTo(400), reason: '$k чет ортидан ушлаган');
      }
      // Мўралаётганда сакрамайди.
      await _advance(tester, _s(15));
      expect(_count('hop'), 3);
    });

    testWidgets('айланишда орқаси қараганда — юзсиз дубулға орқаси; бошида ва охирида — юз', (tester) async {
      await _pumpApp(tester);
      await _advance(tester, _s(7));
      expect(_count('hop'), 1);
      final backs = <bool>[];
      final tops = <double>[];
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (find.byKey(const ValueKey('ava_bubble_spin')).evaluate().isNotEmpty) {
          final spin = tester.widget<Transform>(find.byKey(const ValueKey('ava_bubble_spin'))).transform;
          // rotateY: entry(0,0) = cos(θ) — манфий бўлса орқаси томошабинга қараган.
          expect(_robotWidget(tester).back, spin.entry(0, 0) < 0);
        }
        backs.add(_robotWidget(tester).back);
        tops.add(tester.getRect(_robot).top);
      }
      expect(backs, contains(true), reason: 'ярим айланишда — орқаси');
      expect(backs.last, isFalse, reason: 'айланиш тугади — юзи');
      final rest = tops.last;
      expect(rest - tops.reduce(math.min), inInclusiveRange(10, 14), reason: '≈10–14 px сакраш');
    });

    testWidgets('анимация камайтирилган: сакраш/айланиш йўқ, лекин 3 даврдан кейин мўралаш (анимациясиз)', (tester) async {
      await _pumpApp(tester, reduceMotion: true);
      await _advance(tester, _s(21.2));
      expect(_count('cycle'), 3);
      expect(_count('hop'), 0);
      expect(find.byKey(const ValueKey('ava_bubble_spin')), findsNothing);
      expect(_count('peek'), 1);
      await tester.pump();
      expect(_peekF, findsOneWidget);
      expect(_tilt(tester), closeTo(-math.pi / 4, 1e-6), reason: 'дарҳол, анимациясиз');
    });

    testWidgets('экран айлантирилса — дарҳол мўралашга', (tester) async {
      await _pumpApp(tester);
      await tester.drag(find.byKey(const ValueKey('home_list')), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(_peekF, findsOneWidget);
      expect(_events, contains('peek'));
    });

    testWidgets('мўралаётганга тегилса — хурсанд, сакраб жойига қайтади ва экранга мос салом; варақа очилмайди',
        (tester) async {
      await _pumpApp(tester);
      await tester.drag(find.byKey(const ValueKey('home_list')), const Offset(0, -300));
      await tester.pumpAndSettle();
      final r = tester.getRect(_robot);
      await tester.tapAt(Offset(394, r.center.dy));
      await tester.pump();
      expect(_events.last, 'out');
      expect(_robotWidget(tester).mood, AvaRobotMood.happy);
      await _advance(tester, _s(0.8));
      expect(_open, findsOneWidget);
      expect(tester.getRect(_robot).left, closeTo(400 - 12 - 72, 0.5), reason: 'ўз жойида');
      expect(_balloonF, findsOneWidget);
      expect(find.text('ava_greet_home'), findsOneWidget);
      expect(_opened, isEmpty, reason: 'мўралаётганга тегиш — фақат чиқаради');
      // Салом 6 с, кейин йўқолади.
      await _advance(tester, _s(6.5));
      expect(_balloonF, findsNothing);
      // Ташқаридаги роботга тегилса — мини-варақа.
      await tester.tap(_open);
      await tester.pump();
      expect(_opened, [AvaBubbleModules.home]);
    });

    testWidgets('салом экранга мос: Супермаркет; белгисиз экран — «Нима ёрдам керак?»', (tester) async {
      await _pumpApp(tester);
      await _push(
          tester, const AvaBubbleScope(module: AvaBubbleModules.supermarket, child: Scaffold(body: Text('sm'))));
      await _advance(tester, _s(21.8));
      expect(_peekF, findsOneWidget);
      await tester.pumpAndSettle();
      await tester.tapAt(Offset(394, tester.getRect(_robot).center.dy));
      await _until(tester, () => _balloonF.evaluate().isNotEmpty, max: _s(1.5));
      expect(find.text('ava_greet_supermarket'), findsOneWidget);
      await tester.tap(_balloonF);
      await tester.pump();
      expect(_opened, [AvaBubbleModules.supermarket], reason: 'саломга тегилса — мини-варақа');
      _navKey.currentState!.pop();
      await tester.pumpAndSettle();
      await _push(tester, const Scaffold(body: Text('plain')));
      // Белгисиз экран: 3 сакрашдан кейин мўралайди.
      await _advance(tester, _s(22.5));
      expect(_peekF, findsOneWidget);
      await tester.pumpAndSettle();
      await tester.tapAt(Offset(394, tester.getRect(_robot).center.dy));
      await _until(tester, () => _balloonF.evaluate().isNotEmpty, max: _s(1.5));
      expect(find.text('ava_greet_default'), findsOneWidget);
    });

    testWidgets('суриш пайтида сакрамайди; қўйиб юборилгач 7 с дан кейин', (tester) async {
      await _pumpApp(tester);
      final g = await tester.startGesture(tester.getCenter(_open));
      await g.moveBy(const Offset(-40, -20));
      await tester.pump();
      await g.moveBy(const Offset(-40, -20));
      await tester.pump();
      await _advance(tester, _s(16));
      expect(_count('hop'), 0, reason: 'бармоқ роботда');
      await g.up();
      await tester.pump();
      await _advance(tester, _s(6.8));
      expect(_count('hop'), 0);
      await _advance(tester, _s(0.4));
      expect(_count('hop'), 1);
    });

    testWidgets('суриб чапга қўйилса — чап четга ёпишади, жойи сақланади', (tester) async {
      await _pumpApp(tester);
      await tester.drag(_open, const Offset(-300, -100));
      await tester.pumpAndSettle();
      final p = await SharedPreferences.getInstance();
      expect(p.getString(AvaBubbleController.kPrefSide), 'l');
      expect(p.getDouble(AvaBubbleController.kPrefDy), lessThan(1));
      expect(tester.getRect(_open).left, lessThan(20));
    });

    testWidgets('тепа 120 px (AppBar тугмалари) ва пастки 150 px ни ёпмайди — сакраганда ҳам', (tester) async {
      await _pumpApp(tester);
      await tester.drag(_open, const Offset(0, 700));
      await tester.pumpAndSettle();
      expect(tester.getRect(_robot).bottom, lessThanOrEqualTo(800 - 150), reason: 'пастки 150 px — меню ва «Буюртма бериш»');
      await tester.drag(_open, const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(tester.getRect(_robot).top, greaterThanOrEqualTo(kAvaBubbleTopBand));
      // Тепада турганда сакраш ҳам 120 px га кирмайди.
      var minTop = double.infinity;
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        minTop = math.min(minTop, tester.getRect(_robot).top);
      }
      expect(_count('hop'), 1);
      expect(minTop, greaterThanOrEqualTo(kAvaBubbleTopBand));
    });

    testWidgets('босилса — шу экран тури билан очилади (Супермаркетда — Супермаркет саволлари)', (tester) async {
      await _pumpApp(tester);
      await tester.tap(_open);
      await tester.pump();
      expect(_opened, [AvaBubbleModules.home]);
      await _push(
        tester,
        const AvaBubbleScope(module: AvaBubbleModules.supermarket, child: Scaffold(body: Text('sm'))),
      );
      await tester.tap(_open);
      await tester.pump();
      expect(_opened.last, AvaBubbleModules.supermarket);
      await _push(tester, const Scaffold(body: Text('sub')));
      await tester.tap(_open);
      await tester.pump();
      expect(_opened.last, AvaBubbleModules.home, reason: 'белгисиз экран — умумий саволлар');
      // Нарх воситалари фақат белгили экранда (review app-logic-5): бош саҳифа ва Супермаркет — ҳа, белгисиз — йўқ.
      expect(_targets.map((t) => t.scoped), [true, true, false]);
    });

    testWidgets('босилса — Супермаркет мавзуси ва гуруҳ очувчиси варақага узатилади (ўша сават; review app-logic-1)',
        (tester) async {
      final opened = <String>[];
      await _pumpApp(tester);
      await _push(
        tester,
        AvaBubbleScope(
          module: AvaBubbleModules.supermarket,
          subject: 'onion',
          openSubject: (id) async => opened.add(id),
          child: const Scaffold(body: Text('onion')),
        ),
      );
      await tester.tap(_open);
      await tester.pump();
      final t = _targets.single;
      expect((t.module, t.scoped, t.subject), (AvaBubbleModules.supermarket, true, 'onion'));
      await t.openGroup!('potato');
      expect(opened, ['potato']);
    });

    testWidgets('узоқ босиш → «Бугунга яшириш»: бугун йўқ, эртага яна бор', (tester) async {
      var now = DateTime(2026, 12, 13, 18);
      final c = AvaBubbleController(now: () => now, moduleOn: () => true);
      await _pumpApp(tester, controller: c);
      await tester.longPress(_open);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ava_bubble_hide_today')));
      await tester.pumpAndSettle();
      expect(_bubble, findsNothing);
      expect((await SharedPreferences.getInstance()).getString(AvaBubbleController.kPrefHiddenDay), isNotEmpty);
      now = DateTime(2026, 12, 14, 8);
      c.refresh();
      await tester.pump();
      await tester.pump();
      expect(_bubble, findsOneWidget);
    });

    testWidgets('узоқ босиш → «Ўчириш»: йўқолади; Профилдаги тугма билан қайта ёқилади', (tester) async {
      await _pumpApp(
        tester,
        home: const Scaffold(body: Column(children: [AvaBubbleToggle()])),
      );
      final toggle = find.byKey(const ValueKey('ava_bubble_toggle'));
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      await tester.longPress(_open);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ava_bubble_turn_off')));
      await tester.pumpAndSettle();
      expect(_bubble, findsNothing);
      expect((await SharedPreferences.getInstance()).getBool(AvaBubbleController.kPrefOff), isTrue);
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(_bubble, findsOneWidget);
      expect((await SharedPreferences.getInstance()).getBool(AvaBubbleController.kPrefOff), isFalse);
    });

    testWidgets('Профил тугмаси — модул туманда ўчиқ бўлса кўринмайди', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: AvaBubbleToggle(moduleOn: () => false))));
      await tester.pump();
      expect(find.byKey(const ValueKey('ava_bubble_toggle')), findsNothing);
    });

    testWidgets('сақланган жой ва «ўчиқ» ҳолати қайта очилганда тикланади', (tester) async {
      SharedPreferences.setMockInitialValues({AvaBubbleController.kPrefSide: 'l', AvaBubbleController.kPrefDy: 0.0});
      await _pumpApp(tester);
      expect(tester.getRect(_open).left, lessThan(20));
      AvaBubbleController.instance.debugReset();
      SharedPreferences.setMockInitialValues({AvaBubbleController.kPrefOff: true});
      await _pumpApp(tester);
      expect(_bubble, findsNothing);
    });
  });

  group('хабарлар (ҳақиқий маълумотдан)', () {
    testWidgets('пуфакча модули ўчиқ — ҳеч нарса ўқилмайди; ёқилгач — бир марта', (tester) async {
      var loads = 0;
      _moduleOn(false);
      await _pumpApp(tester, messages: (_) async {
        loads++;
        return const [];
      });
      await _advance(tester, _s(10));
      expect(loads, 0);
      _moduleOn();
      ServiceConfigHolder.revision.value++;
      await tester.pump();
      await tester.pump();
      expect(_bubble, findsOneWidget);
      expect(loads, 1);
      await _advance(tester, _s(10));
      expect(loads, 1);
    });

    testWidgets('бўш манбалар — гап йўқ, одатдаги сакраш/мўралаш', (tester) async {
      await _pumpApp(tester);
      await _advance(tester, _s(22));
      expect(_events.where((e) => e.startsWith('balloon:')), isEmpty);
      expect(_balloonF, findsNothing);
      expect(_count('peek'), 1);
    });

    testWidgets('a → e тартибида, ҳар сакрашда биттадан (6 с); кейин 3 та бўш сакраш — мўралаш', (tester) async {
      var loads = 0;
      await _pumpApp(tester, messages: (lang) async {
        loads++;
        return [_msg('a'), _msg('c', kind: AvaBubbleMessageKind.priceDrop), _msg('e', kind: AvaBubbleMessageKind.basket)];
      });
      expect(loads, 1, reason: 'илова очилганда БИР марта');
      // Биринчи сакраш (7 с) — биринчи хабар.
      final first = await _until(tester, () => find.text('TXT a').evaluate().isNotEmpty, max: _s(8));
      expect(first.inMilliseconds, inInclusiveRange(7000, 8000));
      expect(_count('hop'), 1);
      expect(find.text('ava_msg_view'), findsOneWidget, reason: '«Кўриш →» амали');
      await _advance(tester, _s(5.8));
      expect(find.text('TXT a'), findsOneWidget, reason: '6 с кўринади');
      await _until(tester, () => _balloonF.evaluate().isEmpty, max: _s(1));
      // Кейинги сакрашда — кейингиси (гап тугагач; бир вақтда фақат битта гап).
      await _until(tester, () => find.text('TXT c').evaluate().isNotEmpty, max: _s(2));
      expect(_count('hop'), 2);
      expect(find.text('TXT a'), findsNothing);
      await _until(tester, () => find.text('TXT e').evaluate().isNotEmpty, max: _s(8));
      expect(_count('hop'), 3);
      expect(_events.where((e) => e.startsWith('balloon:')), ['balloon:a', 'balloon:c', 'balloon:e']);
      expect(_count('peek'), 0);
      // Хабарлар тугади — 3 та бўш сакраш (охирги хабар сакрашидан ≈21 с) дан кейин мўралайди.
      await _until(tester, () => _balloonF.evaluate().isEmpty, max: _s(7));
      await _until(tester, () => _count('peek') == 1, max: _s(25));
      final afterLast = _events.sublist(_events.lastIndexOf('balloon_end'));
      expect(afterLast.where((e) => e == 'hop'), hasLength(3));
      expect(afterLast.last, 'peek');
      expect(_count('hop'), 6, reason: '3 та хабар + 3 та бўш сакраш');
      expect(loads, 1, reason: 'қайта ўқилмайди');
    });

    testWidgets('гап кўринганда сакрамайди (гап тугагач)', (tester) async {
      await _pumpApp(tester, hopEvery: _s(3), messages: (_) async => [_msg('x')]);
      await _advance(tester, _s(3.8));
      expect(_balloonF, findsOneWidget);
      final shownAt = _events.indexOf('balloon:x');
      await _advance(tester, _s(6.5));
      final endAt = _events.indexOf('balloon_end');
      expect(endAt, greaterThan(shownAt));
      expect(_events.sublist(shownAt, endAt), isNot(contains('hop')), reason: 'гап пайтида сакраш йўқ');
      await _advance(tester, _s(0.6));
      expect(_events.sublist(endAt), contains('hop'), reason: 'гап тугагач — сакраш');
    });

    testWidgets('гапга тегилса — хабар амали (бир марта); гапдан ташқарига тегиш эътиборсиз', (tester) async {
      await _pumpApp(tester, messages: (_) async => [_msg('a'), _msg('b')]);
      await _advance(tester, _s(7.8));
      expect(find.text('TXT a'), findsOneWidget);
      await tester.tapAt(const Offset(40, 400));
      await tester.pump();
      expect(find.text('TXT a'), findsOneWidget, reason: 'ташқарига тегиш — гап қолади');
      expect(_acted, isEmpty);
      await tester.tap(_balloonF);
      await tester.pump();
      expect(_acted.map((m) => m.id), ['a']);
      expect(AvaBubbleSession.acted('a'), isTrue);
      expect(_balloonF, findsNothing);
      expect(_opened, isEmpty, reason: 'хабар амали — мини-варақа эмас');
    });

    testWidgets('босилган хабар шу сессияда қайтарилмайди; фонда ≥ 30 дақ — қайта очилиш (хабарлар яна)', (tester) async {
      var now = DateTime(2026, 12, 14, 10);
      var loads = 0;
      addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      await _pumpApp(tester, now: () => now, messages: (_) async {
        loads++;
        return [_msg('a'), _msg('b')];
      });
      await _advance(tester, _s(7.8));
      await tester.tap(_balloonF);
      await tester.pump();
      expect(_acted.map((m) => m.id), ['a']);
      // Фон: 10 дақ — қайта очилиш эмас.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = now.add(const Duration(minutes: 10));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(loads, 1);
      // Фон: 31 дақ — илова қайта очилди: хабарлар қайта ўқилади, «a» (босилган) — йўқ.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = now.add(const Duration(minutes: 31));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(loads, 2);
      _events.clear();
      await _advance(tester, _s(7.8));
      expect(_events.where((e) => e.startsWith('balloon:')), ['balloon:b']);
      expect(find.text('TXT a'), findsNothing);
    });

    testWidgets('яширин экранда / варақа устида гап йўқ; қайтилганда хабар навбатга қайтган', (tester) async {
      await _pumpApp(tester, messages: (_) async => [_msg('a')]);
      await _advance(tester, _s(7.8));
      expect(find.text('TXT a'), findsOneWidget);
      await _push(tester, const AvaBubbleScope(hidden: true, child: Scaffold(body: Text('video'))));
      expect(_bubble, findsNothing);
      expect(_balloonF, findsNothing);
      await _pop(tester);
      expect(_balloonF, findsNothing);
      await _advance(tester, _s(7.8));
      expect(find.text('TXT a'), findsOneWidget, reason: 'узилган хабар қайта кўрсатилади');
    });

    testWidgets('айлантирилса — гап ёпилади, робот мўралайди', (tester) async {
      await _pumpApp(tester, messages: (_) async => [_msg('a')]);
      await _advance(tester, _s(7.8));
      expect(_balloonF, findsOneWidget);
      await tester.drag(find.byKey(const ValueKey('home_list')), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(_balloonF, findsNothing);
      expect(_peekF, findsOneWidget);
    });

    testWidgets('кутилган маҳсулот хабари босилса — onActed (кутиш рўйхатидан ўчириш) бир марта; босилмаганида — йўқ '
        '(эга 2026-12-14, #3)', (tester) async {
      final forgotten = <String>[];
      await _pumpApp(tester, messages: (_) async => [
            _msg('w1', kind: AvaBubbleMessageKind.waitlist, onActed: () async => forgotten.add('w1')),
            _msg('w2', kind: AvaBubbleMessageKind.waitlist, onActed: () async => forgotten.add('w2')),
          ]);
      await _until(tester, () => find.text('TXT w1').evaluate().isNotEmpty, max: _s(8));
      expect(forgotten, isEmpty, reason: 'кўрсатишнинг ўзи ўчирмайди');
      await tester.tap(_balloonF);
      await tester.pump();
      expect(forgotten, ['w1']);
      expect(_acted.map((m) => m.id), ['w1']);
      // w2 кўрсатилади, лекин босилмайди — ўчирилмайди (кейинги очилишда яна чиқиши мумкин).
      await _until(tester, () => find.text('TXT w2').evaluate().isNotEmpty, max: _s(9));
      await _until(tester, () => _balloonF.evaluate().isEmpty, max: _s(7));
      expect(forgotten, ['w1']);
    });

    testWidgets('onActed хатоси — хабар амали барибир бажарилади', (tester) async {
      await _pumpApp(tester, messages: (_) async => [
            _msg('w', kind: AvaBubbleMessageKind.waitlist, onActed: () async => throw Exception('prefs offline')),
          ]);
      await _until(tester, () => find.text('TXT w').evaluate().isNotEmpty, max: _s(8));
      await tester.tap(_balloonF);
      await tester.pump();
      expect(_acted.map((m) => m.id), ['w']);
      expect(tester.takeException(), isNull);
    });
  });

  group('мўралаётганда хабарлар (эга 2026-12-14, #2)', () {
    testWidgets(
        'эрта айлантирилди: кутилаётган хабарлар ҳар 7 с да биттадан роботнинг ёнида (6 с); робот мўралаб қолади; '
        'гапга тегилса — амал, робот чиқмайди', (tester) async {
      final forgotten = <String>[];
      await _pumpApp(tester, messages: (_) async => [
            _msg('a'),
            _msg('b', kind: AvaBubbleMessageKind.waitlist, onActed: () async => forgotten.add('b')),
            _msg('c'),
          ]);
      await _advance(tester, _s(2));
      final scrolledAt = await _scroll(tester);
      expect(_peekF, findsOneWidget);
      expect(_balloonF, findsNothing, reason: 'айлантирилганда гап йўқ');
      // Биринчи хабар — айлантириш тўхтагандан 7 с дан кейин, мўралаётган роботнинг ёнида.
      await _until(tester, () => find.text('TXT a').evaluate().isNotEmpty, max: _s(8));
      expect(_at('balloon:a') - scrolledAt, inInclusiveRange(7000, 7600));
      expect(_peekF, findsOneWidget, reason: 'робот мўралаб қолади');
      expect(_open, findsNothing);
      _expectBalloonBesidePeek(tester, right: true);
      // 6 с кўринади, кейин йўқолади.
      await _advance(tester, _s(5.8));
      expect(find.text('TXT a'), findsOneWidget);
      await _until(tester, () => _balloonF.evaluate().isEmpty, max: _s(1));
      // Кейингиси — шу оҳангда (7 с); бир вақтда битта гап.
      await _until(tester, () => find.text('TXT b').evaluate().isNotEmpty, max: _s(2));
      expect(_at('balloon:b') - _at('balloon:a'), inInclusiveRange(6900, 7500));
      expect(find.text('TXT a'), findsNothing);
      expect(_peekF, findsOneWidget);
      // Гапга тегилди — хабар амали; робот мўралаб қолади (сакраб чиқмайди, салом йўқ, варақа йўқ).
      await tester.tap(_balloonF);
      await tester.pump();
      expect(_acted.map((m) => m.id), ['b']);
      expect(forgotten, ['b']);
      expect(_balloonF, findsNothing);
      await _advance(tester, _s(1.5));
      expect(_peekF, findsOneWidget);
      expect(_count('out'), 0);
      expect(_events.where((e) => e.startsWith('greeting:')), isEmpty);
      expect(_opened, isEmpty);
      // Учинчиси; навбат тугагач — гап ҳам, сакраш ҳам йўқ, робот мўралаб туради.
      await _until(tester, () => find.text('TXT c').evaluate().isNotEmpty, max: _s(8));
      await _advance(tester, _s(30));
      expect(_events.where((e) => e.startsWith('balloon:')), ['balloon:a', 'balloon:b', 'balloon:c']);
      expect(_count('hop'), 0);
      expect(_peekF, findsOneWidget);
      expect(_acted.map((m) => m.id), ['b']);
    });

    testWidgets('чап четда — гап роботнинг ўнг (ички) томонида, тўлиқ экранда', (tester) async {
      SharedPreferences.setMockInitialValues({AvaBubbleController.kPrefSide: 'l', AvaBubbleController.kPrefDy: 0.5});
      await _pumpApp(tester, messages: (_) async => [_msg('a')]);
      await _scroll(tester);
      expect(_peekF, findsOneWidget);
      await _until(tester, () => find.text('TXT a').evaluate().isNotEmpty, max: _s(8));
      expect(_peekF, findsOneWidget);
      _expectBalloonBesidePeek(tester, right: false);
    });

    testWidgets('мўралаётган гап — айлантирилса ёпилади (навбатга қайтади), айлантириш тўхтагач 7 с дан кейин яна',
        (tester) async {
      await _pumpApp(tester, messages: (_) async => [_msg('a'), _msg('b')]);
      await _scroll(tester);
      await _until(tester, () => find.text('TXT a').evaluate().isNotEmpty, max: _s(8));
      await _advance(tester, _s(2));
      final scrolledAt = await _scroll(tester);
      expect(_balloonF, findsNothing, reason: 'айлантириш пайтида гап йўқ');
      expect(_peekF, findsOneWidget);
      await _until(tester, () => _count('balloon:a') == 2, max: _s(8));
      expect(_at('balloon:a', last: true) - scrolledAt, inInclusiveRange(7000, 7600));
      expect(_events.where((e) => e.startsWith('balloon:')), ['balloon:a', 'balloon:a'], reason: 'узилгани — биринчи');
      expect(_peekF, findsOneWidget);
    });

    testWidgets('гап кўриниб турганда мўралаётган роботга тегилса — сакраб чиқади ва салом; хабар йўқолмайди',
        (tester) async {
      await _pumpApp(tester, messages: (_) async => [_msg('a')]);
      await _scroll(tester);
      await _until(tester, () => find.text('TXT a').evaluate().isNotEmpty, max: _s(8));
      await tester.tapAt(Offset(394, tester.getRect(_robot).center.dy));
      await tester.pump();
      expect(_events.last, 'out');
      await _until(tester, () => find.text('ava_greet_home').evaluate().isNotEmpty, max: _s(1.5));
      expect(find.text('TXT a'), findsNothing);
      expect(_open, findsOneWidget);
      // Салом тугагач, кейинги сакрашда — ўша хабар (ташқарида, одатдагидек).
      await _until(tester, () => find.text('TXT a').evaluate().isNotEmpty, max: _s(10));
      expect(_open, findsOneWidget);
      expect(_events.where((e) => e.startsWith('balloon:') || e.startsWith('greeting:')),
          ['balloon:a', 'greeting:ava_greet_home', 'balloon:a']);
      expect(_acted, isEmpty);
    });

    testWidgets('хабарлар робот мўралагандан кейин келса — мўралаган ҳолда кўрсатилади', (tester) async {
      final load = Completer<List<AvaBubbleMessage>>();
      await _pumpApp(tester, messages: (_) => load.future);
      await _until(tester, () => _count('peek') == 1, max: _s(23));
      await tester.pumpAndSettle();
      load.complete([_msg('late')]);
      await tester.pump();
      await _until(tester, () => find.text('TXT late').evaluate().isNotEmpty, max: _s(8));
      expect(_peekF, findsOneWidget);
      expect(_count('out'), 0);
      _expectBalloonBesidePeek(tester, right: true);
    });

    testWidgets('фонда / яширин экранда мўралаётган гап тўхтайди; қайтгач 7 с дан кейин (робот мўралаб қолади)',
        (tester) async {
      addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      await _pumpApp(tester, messages: (_) async => [_msg('a')]);
      await _scroll(tester);
      await _until(tester, () => find.text('TXT a').evaluate().isNotEmpty, max: _s(8));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(_balloonF, findsNothing);
      _events.clear();
      await _advance(tester, _s(30));
      expect(_events.where((e) => e.startsWith('balloon:')), isEmpty, reason: 'фонда вақт ҳисоби йўқ');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(_peekF, findsOneWidget);
      await _advance(tester, _s(6.8));
      expect(_balloonF, findsNothing);
      await _until(tester, () => find.text('TXT a').evaluate().isNotEmpty, max: _s(0.5));
      expect(_peekF, findsOneWidget);
      // Яширин экран (масалан, видео) — гап ва робот йўқ; қайтилганда — мўралаган ҳолда, 7 с дан кейин.
      await _push(tester, const AvaBubbleScope(hidden: true, child: Scaffold(body: Text('video'))));
      expect(_bubble, findsNothing);
      expect(_balloonF, findsNothing);
      await _pop(tester);
      expect(_peekF, findsOneWidget);
      expect(_balloonF, findsNothing);
      await _until(tester, () => find.text('TXT a').evaluate().isNotEmpty, max: _s(8));
      expect(_peekF, findsOneWidget);
    });

    testWidgets('анимация камайтирилган — мўралаётган гап анимациясиз (дарҳол тўлиқ)', (tester) async {
      await _pumpApp(tester, reduceMotion: true, messages: (_) async => [_msg('a')]);
      await _scroll(tester);
      expect(_peekF, findsOneWidget);
      await _until(tester, () => find.text('TXT a').evaluate().isNotEmpty, max: _s(8));
      final fade =
          tester.widget<FadeTransition>(find.ancestor(of: _balloonF, matching: find.byType(FadeTransition)).first);
      expect(fade.opacity.value, 1);
      expect(_peekF, findsOneWidget);
      expect(_count('hop'), 0);
    });
  });

  group('тўхтаб туриш (фон, TickerMode)', () {
    testWidgets('илова фонда — сакраш ва вақт ҳисоби йўқ; қайтса (< 30 дақ) — давом этади', (tester) async {
      addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      await _pumpApp(tester);
      await _advance(tester, _s(3));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await _advance(tester, _s(30));
      expect(_count('cycle'), 0);
      expect(_count('peek'), 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(_count('app_open'), 1, reason: 'фақат биринчи очилиш');
      await _advance(tester, _s(7.2));
      expect(_count('hop'), 1);
    });

    testWidgets('TickerMode ўчиқ — сакраш йўқ; ёқилса — 7 с дан кейин', (tester) async {
      final on = ValueNotifier(false);
      await _pumpApp(tester, ticker: on);
      await _advance(tester, _s(25));
      expect(_count('cycle'), 0);
      on.value = true;
      await tester.pump();
      await _advance(tester, _s(7.2));
      expect(_count('hop'), 1);
    });
  });

  group('мини-варақа', () {
    Future<void> pumpSheet(WidgetTester tester, String module,
        {Future<AssistantStatus?>? status, List<AvaQuickResult?>? out}) async {
      tester.view.physicalSize = const Size(400 * 2, 800 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  final r = await showModalBottomSheet<AvaQuickResult>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => AvaQuickSheet(module: module, status: status, animateRobot: false),
                  );
                  out?.add(r);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('экранга мос саволлар: Супермаркет — «Палов учун рўйхат»; савол танланса — шу савол', (tester) async {
      final out = <AvaQuickResult?>[];
      await pumpSheet(tester, AvaBubbleModules.supermarket, out: out);
      expect(find.text('ava_q_plov_list'), findsOneWidget);
      expect(find.text('ava_q_what_can'), findsOneWidget);
      expect(find.text('ava_q_letter'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('ava_quick_q0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ava_quick_sheet')), findsNothing);
      expect(out.single?.prompt, 'ava_q_plov_list');
    });

    test('ҳар экран турида 2 та савол; номаълум — умумий', () {
      for (final m in kAvaQuickQuestions.keys) {
        expect(avaQuickQuestionsFor(m), hasLength(2), reason: m);
      }
      expect(avaQuickQuestionsFor('unknown'), avaQuickQuestionsFor(AvaBubbleModules.home));
    });

    test('«Бугун N та савол қолди» — фақат 3 та ва камида; Pro/чексиз — йўқ', () {
      expect(avaQuickRemaining(null), isNull);
      expect(avaQuickRemaining(_status(used: 6)), isNull, reason: '4 та қолди');
      expect(avaQuickRemaining(_status(used: 7)), 3);
      expect(avaQuickRemaining(_status(used: 10)), 0);
      expect(avaQuickRemaining(_status(pro: true, used: 10)), isNull);
    });

    testWidgets('қолган савол 3 тадан кам — ёзув бор; кўп — йўқ', (tester) async {
      await pumpSheet(tester, AvaBubbleModules.home, status: Future.value(_status(used: 8)));
      expect(find.byKey(const ValueKey('ava_quick_left')), findsOneWidget);
    });

    testWidgets('кўп қолган — ёзув йўқ', (tester) async {
      await pumpSheet(tester, AvaBubbleModules.home, status: Future.value(_status(used: 1)));
      expect(find.byKey(const ValueKey('ava_quick_left')), findsNothing);
    });
  });

  group('очиш йўли (openAvaBubbleAssistant)', () {
    Future<NavigatorState> pumpNav(WidgetTester tester) async {
      tester.view.physicalSize = const Size(400 * 2, 800 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      // Тизимда «анимацияни камайтириш» ёқиқ — робот қимирламайди (pumpAndSettle тугайди; қулайлик созламаси ҳам).
      await tester.pumpWidget(MaterialApp(
        navigatorKey: _navKey,
        builder: (context, child) =>
            MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
        home: const Scaffold(body: Text('home')),
      ));
      return _navKey.currentState!;
    }

    testWidgets('рўйхатдан ўтган: савол танланса — AVA чат шу савол ва ўша ҳолат билан (иккинчи сўров йўқ)',
        (tester) async {
      final nav = await pumpNav(tester);
      final svc = _FakeService(_status());
      final pushed = <Widget>[];
      unawaited(openAvaBubbleAssistant(
        nav,
        module: AvaBubbleModules.wallet,
        phone: () async => '+998 90 123 45 67',
        service: svc,
        push: (w) async => pushed.add(w),
      ));
      await tester.pumpAndSettle();
      expect(find.text('ava_q_topup'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ava_quick_q0')));
      await tester.pumpAndSettle();
      final chat = pushed.single as AssistantChatScreen;
      expect(chat.initialPrompt, 'ava_q_topup');
      expect(chat.phone, '998901234567');
      expect(chat.initialStatus, isNotNull);
      expect(svc.statusCalls, 1);
    });

    testWidgets('«Тўлиқ чат» — савол юборилмайди; варақа ёпилса — ҳеч нарса', (tester) async {
      final nav = await pumpNav(tester);
      final pushed = <Widget>[];
      unawaited(openAvaBubbleAssistant(nav,
          module: AvaBubbleModules.home,
          phone: () async => '998901234567',
          service: _FakeService(_status()),
          push: (w) async => pushed.add(w)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ava_quick_full')));
      await tester.pumpAndSettle();
      expect((pushed.single as AssistantChatScreen).initialPrompt, isNull);

      unawaited(openAvaBubbleAssistant(nav,
          module: AvaBubbleModules.home,
          phone: () async => '998901234567',
          service: _FakeService(_status()),
          push: (w) async => pushed.add(w)));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(200, 40));
      await tester.pumpAndSettle();
      expect(pushed, hasLength(1));
    });

    testWidgets('ёзилган савол — юбориш тугмаси билан', (tester) async {
      final nav = await pumpNav(tester);
      final pushed = <Widget>[];
      unawaited(openAvaBubbleAssistant(nav,
          module: AvaBubbleModules.home,
          phone: () async => '998901234567',
          service: _FakeService(_status()),
          push: (w) async => pushed.add(w)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('ava_quick_input')), '  Гуруч қаерда арзон?  ');
      await tester.tap(find.byKey(const ValueKey('ava_quick_send')));
      await tester.pumpAndSettle();
      expect((pushed.single as AssistantChatScreen).initialPrompt, 'Гуруч қаерда арзон?');
    });

    testWidgets('рўйхатдан ўтмаган — ҳозирги кириш варақаси (тарифлар, рўйхатдан ўтиш), ҳолат сўралмайди',
        (tester) async {
      // ChatGPT иловаси йўқ (платформа канали — синов жавоби).
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('uz.ava.gurlan/external_app'), (call) async => false);
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('uz.ava.gurlan/external_app'), null));
      final nav = await pumpNav(tester);
      final svc = _FakeService(_status());
      unawaited(openAvaBubbleAssistant(nav, module: AvaBubbleModules.home, phone: () async => '', service: svc));
      await tester.pumpAndSettle();
      expect(find.byType(AssistantEntrySheet), findsOneWidget);
      expect(find.byKey(const ValueKey('ava_quick_sheet')), findsNothing);
      expect(svc.statusCalls, 0);
    });
  });

  group('AVA чат: пуфакчадан келган савол', () {
    Future<void> pumpChat(WidgetTester tester, Widget screen) async {
      tester.view.physicalSize = const Size(420 * 2, 900 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: screen));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('ҳолат келгач БИР марта ўзи юборилади', (tester) async {
      final svc = _FakeService(_status());
      final status = Completer<AssistantStatus?>();
      await pumpChat(
        tester,
        AssistantChatScreen(phone: '998901234567', service: svc, initialStatus: status.future, initialPrompt: 'Салом'),
      );
      expect(svc.sent, isEmpty, reason: 'ҳолат ҳали йўқ');
      status.complete(_status());
      await tester.pump();
      await tester.pump();
      expect(svc.sent, ['Салом']);
      await tester.pump(const Duration(seconds: 3));
      expect(svc.sent, hasLength(1));
      expect(svc.statusCalls, 0, reason: 'пуфакча сўраган ҳолат ишлатилади');
    });

    testWidgets('лимит тугаган — юборилмайди (одатдагидек Pro таклифи)', (tester) async {
      final svc = _FakeService(_status(used: 10));
      await pumpChat(
        tester,
        AssistantChatScreen(
            phone: '998901234567',
            service: svc,
            initialStatus: Future.value(_status(used: 10)),
            initialPrompt: 'Салом'),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(svc.sent, isEmpty);
    });

    testWidgets('савол йўқ — аввалгидек бўш суҳбат', (tester) async {
      final svc = _FakeService(_status());
      await pumpChat(
          tester, AssistantChatScreen(phone: '998901234567', service: svc, initialStatus: Future.value(_status())));
      await tester.pump(const Duration(milliseconds: 500));
      expect(svc.sent, isEmpty);
    });
  });

  group('робот', () {
    for (final mood in AvaRobotMood.values) {
      testWidgets('${mood.name}: чизилади ва жонли (хатосиз)', (tester) async {
        await tester.pumpWidget(MaterialApp(home: Center(child: AvaRobot(mood: mood, size: 120))));
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 350));
        }
        expect(tester.takeException(), isNull);
        expect(find.byType(AvaRobot), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });
    }

    test('давр фазаси 0…1 оралиғида, кечикиш билан ҳам', () {
      for (final t in [0.0, 0.3, 4.19, 4.2, 100.7]) {
        for (final d in [0.0, 0.2, 0.4]) {
          final p = avaPhase(t, 4.2, d);
          expect(p, inInclusiveRange(0, 1));
        }
      }
    });
  });
}
