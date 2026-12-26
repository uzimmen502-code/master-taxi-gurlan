import 'dart:async';
import 'dart:math' as math;

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/assistant/assistant_entry.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_balloon.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_messages.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_overlay.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_toggle.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_quick_sheet.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_robot.dart';
import 'package:ava_gurlan/features/assistant/robot/robot_resolver.dart' show RobotMode;
import 'package:ava_gurlan/features/assistant/models/assistant_chat_context.dart';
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
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Эга 2026-12-13: AI пуфакча — робот (4 ҳолат), ҳамма экранда.
// Эга 2026-12-14 (пуфакча v2): 72 px (2026-12-17 дан 83 px, +15 %); ҳар 7 с сакраш + тик ўқ атрофида айланиш; экран айлантирилса — четдан
// мўралайди (45°, 75 %, иккита қўл); мўралаётганга тегилса — сакраб чиқади ва салом; илова очилганда ҳақиқий
// маълумотдан хабарлар (ҳар сакрашда биттадан, гап 6 с).
// Эга 2026-12-14 (кейинги қарор): ўзича мўралаш (3 сакрашдан кейин) БЕКОР — фақат айлантирилганда; айлантириш
// тўхтагач ≈2 с — ўзи сакраб чиқади, кулади ва кўзини қисади (саломсиз); остида «сузиб юргандек» ер сояси.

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
  Future<AssistantReply> send(String text,
      {String? conversationId, String? lang, AssistantChatContext? context}) async {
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

/// Совуқ очилиш саломидаги [Кўриш] (туман янгиликлари) очилди (батч 153 7-банд).
final _newsOpened = <String>[];

/// Саломдаги белгидан очилган ёрдамчи контекстлари ([AvaBubbleOverlay.openHelper]).
final _helperModes = <RobotMode>[];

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
  bool animateRobot = false,
  double textScale = 1.0,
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
        // Сукут — робот ўз тикерисиз (pumpAndSettle тугасин); тебраниш тестлари — ёқиқ.
        animateRobot: animateRobot,
        messages: messages ?? (_) async => const [],
        tips: (_) async => const [],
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
        openNews: (_) async => _newsOpened.add('news'),
        openHelper: (_, m) async => _helperModes.add(m),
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
      if (textScale != 1.0) {
        w = MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)), child: w);
      }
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

/// Бош саҳифа рўйхатини (ёки [list] калитли рўйхатни) айлантириш (фойдаланувчи бармоғи, fling йўқ); айлантирилган
/// пайт (мс, [_timeline] соати) қайтади.
Future<int> _scroll(WidgetTester tester, {String list = 'home_list'}) async {
  await tester.drag(find.byKey(ValueKey(list)), const Offset(0, -300));
  final at = tester.binding.clock.now().difference(_t0).inMilliseconds;
  await tester.pumpAndSettle();
  return at;
}

/// Айлантириладиган оддий экран мазмуни (калит — [key]).
Widget _list(String key) => ListView(key: ValueKey(key), children: [
      for (var i = 0; i < 60; i++) SizedBox(height: 60, child: Text('$key $i')),
    ]);

/// Мўралаш кўриниши: 45° қия (ўнг четда — бош ичкарига эгилган), 75 % кўринади, иккита қўл чети ушлаган.
void _expectPeekPose(WidgetTester tester) {
  expect(_peekF, findsOneWidget);
  expect(_tilt(tester), closeTo(-math.pi / 4, 1e-6));
  final r = tester.getRect(_robot);
  expect((400 - r.left) / r.width, closeTo(kAvaPeekVisible, 0.01));
  for (final k in const ['ava_bubble_hand_top', 'ava_bubble_hand_bottom']) {
    final h = tester.getRect(find.byKey(ValueKey(k)));
    expect(h.left, lessThan(400), reason: '$k экранда');
    expect(h.right, greaterThanOrEqualTo(400), reason: '$k чет ортидан ушлаган');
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

/// Робот ҳолати (тебраниш ва кулги юзи — чизувчи айнан шуни чизади).
AvaRobotState _robotState(WidgetTester t) =>
    t.state<AvaRobotState>(find.descendant(of: _bubble, matching: find.byType(AvaRobot)));

Finder get _shadowF => find.byKey(const ValueKey('ava_bubble_shadow'));

/// Ер сояси (кўтарилиш, ўлчам, тўқлик — чизувчи шундан чизади).
({double rise, double scale, double alpha}) _shadow(WidgetTester t) =>
    t.widget<AvaRobotGroundShadow>(_shadowF).debugShadow;

/// Ҳозирги сохта вақт (мс, [_timeline] соати).
int _nowMs(WidgetTester t) => t.binding.clock.now().difference(_t0).inMilliseconds;

/// Кадрма-кадр (10 мс) [ok] бажарилгунча; ўтган вақт (мс).
Future<int> _frames(WidgetTester t, bool Function() ok, {int maxMs = 2000}) async {
  var spent = 0;
  while (!ok() && spent < maxMs) {
    await t.pump(const Duration(milliseconds: 10));
    spent += 10;
  }
  expect(ok(), isTrue, reason: 'кутилган ҳолат $maxMs мс ичида келмади; ${_timeline.join(' ')}');
  return spent;
}

/// Репейнт чегарасининг чизилиш ҳисоби (ўзи ёки ота-онаси чизилганда ошади).
int _paints(RenderRepaintBoundary b) => b.debugSymmetricPaintCount + b.debugAsymmetricPaintCount;

const _deg = math.pi / 180;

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
    _newsOpened.clear();
    _helperModes.clear();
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
    testWidgets('83 px (эга 2026-12-17: 72 + 15 %) ҳамма экранда; ҳит-майдон роботдан кичик эмас', (tester) async {
      await _pumpApp(tester);
      expect(kAvaBubbleSize, 83);
      expect(tester.getSize(_robot), const Size(kAvaBubbleSize, kAvaBubbleSize));
      final hit = tester.getSize(_open);
      expect(hit.width, greaterThanOrEqualTo(kAvaBubbleSize));
      expect(hit.height, greaterThanOrEqualTo(kAvaBubbleSize));
      await _push(tester, const AvaBubbleScope(module: AvaBubbleModules.supermarket, child: Scaffold(body: Text('sm'))));
      expect(tester.getSize(_robot), const Size(kAvaBubbleSize, kAvaBubbleSize));
    });

    testWidgets('ҳар 7 с да сакраш (айланиш билан); ўзича МЎРАЛАМАЙДИ — 3, 5, 10 сакрашдан кейин ҳам (эга 2026-12-14)',
        (tester) async {
      await _pumpApp(tester);
      await _advance(tester, _s(6.9));
      expect(_count('hop'), 0);
      await _advance(tester, _s(0.2));
      expect(_count('hop'), 1);
      await _advance(tester, _s(7));
      expect(_count('hop'), 2);
      for (final n in const [3, 5, 10]) {
        await _until(tester, () => _count('hop') == n, max: _s(40));
        // Сакраш тугагач (аввал шу пайтда мўралашга кетарди).
        await _advance(tester, _s(1.5));
        expect(_count('peek'), 0, reason: '$n сакрашдан кейин ҳам мўраламайди');
        expect(_open, findsOneWidget);
        expect(_tilt(tester), 0);
        expect(tester.getRect(_robot).left, closeTo(400 - 12 - kAvaBubbleSize, 0.5), reason: 'ўз жойида');
      }
      expect(_count('hop'), 10);
    });

    testWidgets('экран айлантирилса — мўралайди: 45° қия, 75 % кўринади, иккита қўл чети ушлаган; айлантириш пайтида '
        'сакрамайди', (tester) async {
      await _pumpApp(tester);
      await _advance(tester, _s(1));
      await _scroll(tester);
      // 75 % (эга 2026-12-14: «яна 15% кўпроқ»; аввал 60 %).
      expect(kAvaPeekVisible, 0.75);
      _expectPeekPose(tester);
      final hit = tester.getRect(_peekF);
      expect(400 - hit.left, greaterThanOrEqualTo(0.75 * kAvaBubbleSize), reason: 'ҳит-майдон кўринган қисмни тўлиқ қоплайди');
      // Айлантириш давом этса — мўралаб туради, сакраш йўқ.
      final g = await tester.startGesture(tester.getCenter(find.byKey(const ValueKey('home_list'))));
      for (var i = 0; i < 40; i++) {
        await g.moveBy(const Offset(0, -15));
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(_count('hop'), 0, reason: '10 с айлантирилди — сакраш йўқ');
      expect(_count('return'), 0);
      _expectPeekPose(tester);
      await g.up();
      await tester.pump();
    });

    testWidgets('айланишда орқаси қараганда — юзсиз шар орқаси; бошида ва охирида — юз; силуэт доира (қисилмайди)',
        (tester) async {
      await _pumpApp(tester);
      final restSize = tester.getSize(_robot);
      await _advance(tester, _s(7));
      expect(_count('hop'), 1);
      final backs = <bool>[];
      final tops = <double>[];
      final yaws = <double>[];
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        final r = _robotWidget(tester);
        if (find.byKey(const ValueKey('ava_bubble_spin')).evaluate().isNotEmpty) {
          // Шар (эга 2026-12-17): айланиш виджетни буриб қисмайди — робот ўзи чизади ([AvaRobot.yaw]).
          expect(find.ancestor(of: _robot, matching: find.byType(Transform)).evaluate().every((e) {
            final m = (e.widget as Transform).transform;
            return m.entry(0, 0) > 0;
          }), isTrue, reason: 'тик ўқ атрофида буриш (rotateY) йўқ');
          expect(r.facingAway, math.cos(r.yaw) < 0);
        }
        expect(tester.getSize(_robot), restSize, reason: 'силуэт ўлчами ўзгармайди');
        yaws.add(r.yaw);
        backs.add(r.facingAway);
        tops.add(tester.getRect(_robot).top);
      }
      expect(backs, contains(true), reason: 'ярим айланишда — орқаси');
      expect(backs.last, isFalse, reason: 'айланиш тугади — юзи');
      expect(yaws.reduce(math.max), greaterThan(math.pi), reason: 'тўлиқ айланиш');
      expect(yaws.last, 0);
      final rest = tops.last;
      expect(rest - tops.reduce(math.min), inInclusiveRange(10, 14), reason: '≈10–14 px сакраш');
    });

    testWidgets('ёнга суриш (карусель) мўралатмайди; тепага/пастга — мўралатади (эга 2026-12-14)', (tester) async {
      await _pumpApp(
        tester,
        home: Scaffold(
          body: Column(children: [
            SizedBox(
              height: 120,
              child: ListView(key: const ValueKey('h_list'), scrollDirection: Axis.horizontal, children: [
                for (var i = 0; i < 30; i++) SizedBox(width: 120, child: Text('card $i')),
              ]),
            ),
            Expanded(child: _list('v_list')),
          ]),
        ),
      );
      await tester.drag(find.byKey(const ValueKey('h_list')), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(_count('peek'), 0, reason: 'ёнга суриш ҳисобга олинмайди');
      expect(_peekF, findsNothing);
      await _scroll(tester, list: 'v_list');
      expect(_count('peek'), 1);
      expect(_peekF, findsOneWidget);
    });

    testWidgets(
        'анимация камайтирилган: сакраш/айланиш йўқ, ўзича мўраламайди; айлантирилса — дарҳол мўралайди (анимациясиз); '
        '2 с дан кейин анимациясиз ва кулгисиз жойига (саломсиз)', (tester) async {
      await _pumpApp(tester, reduceMotion: true);
      final rest = tester.getRect(_robot);
      await _advance(tester, _s(21.2));
      expect(_count('cycle'), 3);
      expect(_count('hop'), 0);
      expect(find.byKey(const ValueKey('ava_bubble_spin')), findsNothing);
      expect(_count('peek'), 0, reason: 'ўзича мўраламайди');
      await tester.drag(find.byKey(const ValueKey('home_list')), const Offset(0, -300));
      final at = _nowMs(tester);
      await tester.pump();
      expect(_peekF, findsOneWidget);
      expect(_tilt(tester), closeTo(-math.pi / 4, 1e-6), reason: 'дарҳол, анимациясиз');
      await _advance(tester, Duration(milliseconds: at + 1900 - _nowMs(tester)));
      expect(_peekF, findsOneWidget, reason: '1,9 с да ҳали мўралайди');
      await _frames(tester, () => _count('return') == 1, maxMs: 300);
      expect(_at('return') - at, inInclusiveRange(2000, 2010));
      await tester.pump();
      // Дарҳол жойида, қиялик йўқ; кулги, хурсанд юз ва салом йўқ.
      expect(_open, findsOneWidget);
      expect(tester.getRect(_robot).left, closeTo(rest.left, 0.5));
      expect(tester.getRect(_robot).top, closeTo(rest.top, 0.5));
      expect(_tilt(tester), 0);
      expect(_robotWidget(tester).mood, AvaRobotMood.idle);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(_robotState(tester).debugFace, isNull);
        expect(tester.getRect(_robot).top, closeTo(rest.top, 0.5), reason: 'сакраш йўқ');
      }
      await _advance(tester, _s(3));
      expect(_balloonF, findsNothing);
      expect(_events.where((e) => e.startsWith('greeting:')), isEmpty);
      expect(_count('out'), 0);
      expect(_count('hop'), 0);
    });

    testWidgets('экран айлантирилса — дарҳол мўралашга', (tester) async {
      await _pumpApp(tester);
      await tester.drag(find.byKey(const ValueKey('home_list')), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(_peekF, findsOneWidget);
      expect(_events, contains('peek'));
    });

    testWidgets('мўралаётганга тегилса — хурсанд, сакраб жойига қайтади ва экранга мос салом (2 с кутмасдан); варақа '
        'очилмайди', (tester) async {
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
      expect(tester.getRect(_robot).left, closeTo(400 - 12 - kAvaBubbleSize, 0.5), reason: 'ўз жойида');
      expect(_balloonF, findsOneWidget);
      expect(find.text('ava_greet_home'), findsOneWidget);
      expect(_opened, isEmpty, reason: 'мўралаётганга тегиш — фақат чиқаради');
      await _advance(tester, _s(2));
      expect(_count('return'), 0, reason: 'тегилиб чиқди — ўзи қайтиш таймери йўқ');
      // Салом 6 с, кейин йўқолади.
      await _advance(tester, _s(4.5));
      expect(_balloonF, findsNothing);
      // Ташқаридаги роботга тегилса — мини-варақа.
      await tester.tap(_open);
      await tester.pump();
      expect(_opened, [AvaBubbleModules.home]);
    });

    testWidgets('салом экранга мос: Супермаркет; белгисиз экран — «Нима ёрдам керак?»', (tester) async {
      await _pumpApp(tester);
      await _push(tester, AvaBubbleScope(module: AvaBubbleModules.supermarket, child: Scaffold(body: _list('sm_list'))));
      await _scroll(tester, list: 'sm_list');
      expect(_peekF, findsOneWidget);
      await tester.tapAt(Offset(394, tester.getRect(_robot).center.dy));
      await _until(tester, () => _balloonF.evaluate().isNotEmpty, max: _s(1.5));
      expect(find.text('ava_greet_supermarket'), findsOneWidget);
      await tester.tap(_balloonF);
      await tester.pump();
      expect(_opened, [AvaBubbleModules.supermarket], reason: 'саломга тегилса — мини-варақа');
      _navKey.currentState!.pop();
      await tester.pumpAndSettle();
      await _push(tester, Scaffold(body: _list('plain_list')));
      // Белгисиз экран: айлантирилса мўралайди.
      await _scroll(tester, list: 'plain_list');
      expect(_peekF, findsOneWidget);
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

  // Тур v2 9-банд (эга 2026-12-19): совуқ очилишда (тур ва дайжест чиқмаганда) робот саломи — мавжуд гап механизми.
  group('совуқ очилиш саломи', () {
    setUp(AvaBubbleHello.resetForTest);
    tearDown(AvaBubbleHello.resetForTest);

    testWidgets('янгилик йўқ — дарҳол, ~6 с, 2-қатор (ёруғ балон), тугмасиз; босилса — робот варағи', (tester) async {
      await _pumpApp(tester);
      AvaBubbleHello.request(firstName: 'Ali', news: 0, now: DateTime.now());
      await tester.pump();
      expect(_events.where((e) => e.startsWith('hello:')), hasLength(1));
      expect(_balloonF, findsOneWidget);
      // Эга 2026-12-23: ёруғ балонда 2-қатор — оддий матн (амал ёзуви эмас).
      expect(find.byKey(const ValueKey('ava_bubble_balloon_body')), findsOneWidget, reason: '2-қатор');
      expect(find.text('ava_hello_cheap'), findsOneWidget);
      expect(find.byKey(const ValueKey('ava_hello_view')), findsNothing, reason: 'N = 0 — тугмалар йўқ');
      expect(find.byKey(const ValueKey('ava_bubble_balloon_action')), findsNothing);
      expect(find.byKey(const ValueKey('ava_bubble_balloon_close')), findsNothing);
      expect(AvaBubbleHello.pending.value, isNull, reason: 'бир марта');
      await _advance(tester, _s(5.8));
      expect(_balloonF, findsOneWidget);
      await _until(tester, () => _balloonF.evaluate().isEmpty, max: _s(1));
      // Қайта сўралса ҳам — фақат янги сўров; босилса мини-варақа (салом каби).
      AvaBubbleHello.request(firstName: '', news: 0, now: DateTime.now());
      await tester.pump();
      await tester.tap(_balloonF);
      await tester.pump();
      expect(_opened, [AvaBubbleModules.home]);
    });

    // Эга 2026-12-23: «Туманингизда {N} та янгилик бор. Кўрасизми?» [Кўриш] [Кейин] + [×]; ўқиб улгуриш учун ~10 с.
    testWidgets('янгилик бор — савол + [Кўриш] (туман янгиликлари), [Кейин] ва [×] (ёпади), ~10 с', (tester) async {
      await _pumpApp(tester);
      AvaBubbleHello.request(firstName: 'Ali', news: 3, now: DateTime.now());
      await tester.pump();
      expect(find.byKey(const ValueKey('ava_bubble_balloon_body')), findsOneWidget);
      expect(find.byKey(const ValueKey('ava_bubble_balloon_action')), findsNothing, reason: 'савол — матн, амал ёзуви эмас');
      expect(find.byKey(const ValueKey('ava_hello_view')), findsOneWidget);
      expect(find.byKey(const ValueKey('ava_hello_later')), findsOneWidget);
      expect(find.text('ava_hello_later'), findsOneWidget);
      expect(find.byKey(const ValueKey('ava_hello_help')), findsNothing, reason: '«Бошқа ёрдам» олинди');
      expect(find.byKey(const ValueKey('ava_bubble_balloon_close')), findsOneWidget);
      // Балон эни 262 дан ошмайди (+ дум).
      expect(tester.getSize(_balloonF).width, lessThanOrEqualTo(kAvaBalloonMaxWidth + 8.5));
      await _advance(tester, _s(9.5));
      expect(_balloonF, findsOneWidget, reason: '6 с да йўқолмайди');
      await _until(tester, () => _balloonF.evaluate().isEmpty, max: _s(1.5));
      // [Кўриш] → туман янгиликлари (варақ очилмайди).
      AvaBubbleHello.request(firstName: 'Ali', news: 3, now: DateTime.now());
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ava_hello_view')));
      await tester.pump();
      expect(_newsOpened, ['news']);
      expect(_opened, isEmpty);
      expect(_balloonF, findsNothing);
      // [Кейин] → фақат ёпади (варақ ҳам, янгиликлар ҳам очилмайди).
      AvaBubbleHello.request(firstName: 'Ali', news: 3, now: DateTime.now());
      await _until(tester, () => find.byKey(const ValueKey('ava_hello_later')).evaluate().isNotEmpty, max: _s(12));
      await tester.tap(find.byKey(const ValueKey('ava_hello_later')));
      await tester.pump();
      expect(_balloonF, findsNothing);
      expect(_events, contains('hello_later'));
      // [×] → фақат ёпади.
      AvaBubbleHello.request(firstName: 'Ali', news: 3, now: DateTime.now());
      await _until(tester, () => find.byKey(const ValueKey('ava_bubble_balloon_close')).evaluate().isNotEmpty,
          max: _s(12));
      await tester.tap(find.byKey(const ValueKey('ava_bubble_balloon_close')));
      await tester.pump();
      expect(_balloonF, findsNothing);
      expect(_events, contains('hello_close'));
      expect(_opened, isEmpty);
      expect(_newsOpened, ['news']);
    });

    // Эга 2026-12-23: шу куни қайта очилганда — тўлиқ салом эмас. «Ўрта йўл»: иккала шаклда битта [Нима истайсиз?];
    // қисқа ибора ҳам энди тугмали — янгиликли салом каби ~10 с (аввал 3 с); белгилар қатори йўқ.
    testWidgets('«Сиз йўқлигингизда» — [Кўриш] [Нима истайсиз?] [Кейин], ~10 с; қисқа ибора — [Нима истайсиз?], ~10 с',
        (tester) async {
      await _pumpApp(tester);
      AvaBubbleHello.request(firstName: 'Ali', news: 5, since: 2, kind: AvaHelloKind.since, now: DateTime.now());
      await tester.pump();
      expect(find.text('ava_hello_since'), findsOneWidget);
      // Ўқиш тартиби (қатор, кейин чапдан): сиғмаса кейинги қаторга ўтади.
      bool before(String a, String b) {
        final pa = tester.getTopLeft(find.byKey(ValueKey(a)));
        final pb = tester.getTopLeft(find.byKey(ValueKey(b)));
        return pa.dy < pb.dy - 1 || ((pa.dy - pb.dy).abs() <= 1 && pa.dx < pb.dx);
      }

      expect(before('ava_hello_view', 'ava_hello_what'), isTrue, reason: '[Кўриш] [Нима истайсиз?] [Кейин]');
      expect(before('ava_hello_what', 'ava_hello_later'), isTrue);
      expect(find.text('robot_hello_what'), findsOneWidget);
      expect(find.byKey(const ValueKey('ava_hello_modes')), findsNothing, reason: 'қайта очилишда белгилар йўқ');
      await _advance(tester, _s(9.5));
      expect(_balloonF, findsOneWidget);
      await _until(tester, () => _balloonF.evaluate().isEmpty, max: _s(1.5));
      AvaBubbleHello.request(firstName: 'Ali', news: 5, kind: AvaHelloKind.again, now: DateTime.now());
      await _until(tester, () => find.text('ava_hello_again').evaluate().isNotEmpty, max: _s(12));
      expect(find.byKey(const ValueKey('ava_hello_view')), findsNothing);
      expect(find.byKey(const ValueKey('ava_hello_later')), findsNothing);
      expect(find.byKey(const ValueKey('ava_hello_what')), findsOneWidget);
      expect(find.byKey(const ValueKey('ava_hello_modes')), findsNothing);
      expect(find.byKey(const ValueKey('ava_bubble_balloon_body')), findsNothing);
      await _advance(tester, _s(9.5));
      expect(_balloonF, findsOneWidget, reason: '3 с эмас — янгиликли салом билан бир хил');
      await _until(tester, () => _balloonF.evaluate().isEmpty, max: _s(1.5));
    });

    test('кўриниш вақти қоидаси: тугмали салом — 10 с; биринчи салом янгиликсиз — 6 с', () {
      final at = DateTime(2026, 12, 23, 12);
      AvaHelloRequest r(AvaHelloKind k, {int news = 0, int since = 0}) =>
          AvaHelloRequest(firstName: 'A', news: news, at: at, kind: k, since: since);
      expect(avaHelloShowFor(r(AvaHelloKind.again)), kAvaHelloActionsShow);
      expect(avaHelloShowFor(r(AvaHelloKind.since, since: 2)), kAvaHelloActionsShow);
      expect(avaHelloShowFor(r(AvaHelloKind.full, news: 3)), kAvaHelloActionsShow);
      expect(avaHelloShowFor(r(AvaHelloKind.full)), kAvaBalloonShow);
      expect(avaHelloHasWhat(r(AvaHelloKind.full)), isFalse);
      expect(avaHelloHasModes(r(AvaHelloKind.full)), isTrue);
      expect(avaHelloHasModes(r(AvaHelloKind.again)), isFalse);
    });

    testWidgets('[Нима истайсиз?] — балон ёпилади, робот варағи очилади (робот босилгандек)', (tester) async {
      await _pumpApp(tester);
      AvaBubbleHello.request(firstName: 'Ali', news: 5, kind: AvaHelloKind.again, now: DateTime.now());
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ava_hello_what')));
      await tester.pump();
      expect(_balloonF, findsNothing);
      expect(_opened, [AvaBubbleModules.home]);
      expect(_events, contains('hello_what'));
    });

    testWidgets('кунинг биринчи саломи — 5 белги (бир қатор), ҳар бири ўз контекстида ёрдамчини очади', (tester) async {
      await _pumpApp(tester);
      for (final m in RobotMode.values) {
        AvaBubbleHello.request(firstName: 'Ali', news: 3, now: DateTime.now());
        await _until(tester, () => find.byKey(ValueKey('ava_hello_mode_${m.name}')).evaluate().isNotEmpty, max: _s(12));
        final row = find.byKey(const ValueKey('ava_hello_modes'));
        expect(row, findsOneWidget);
        final icons = [for (final x in RobotMode.values) tester.getRect(find.byKey(ValueKey('ava_hello_mode_${x.name}')))];
        final tops = icons.map((r) => r.top);
        expect(tops.reduce(math.max) - tops.reduce(math.min), lessThan(2), reason: 'бир қатор');
        expect(icons.every((r) => r.height >= 36 && r.width >= 36), isTrue, reason: 'босиш майдони ≥ 36 px');
        final sem = tester.ensureSemantics();
        // Балон хиралашиб кириши тугасин (шаффоф қисм экран ўқувчисига берилмайди).
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.bySemanticsLabel('robot_mode_${m.name}'), findsOneWidget, reason: 'экран ўқувчиси учун тўлиқ ном');
        sem.dispose();
        await tester.tap(find.byKey(ValueKey('ava_hello_mode_${m.name}')));
        await tester.pump();
        expect(_balloonF, findsNothing);
      }
      expect(_helperModes, RobotMode.values);
      expect(_opened, isEmpty);
    });

    for (final scale in [1.3, 2.0]) {
      testWidgets('тугмали салом катта шрифтда ($scale×) ва робот пастда — экрандан чиқмайди, тугмалар кўринади',
          (tester) async {
        SharedPreferences.setMockInitialValues({AvaBubbleController.kPrefSide: 'r', AvaBubbleController.kPrefDy: 1.0});
        AvaBubbleController.instance.debugReset();
        await _pumpApp(tester, textScale: scale);
        await tester.pump();
        AvaBubbleHello.request(firstName: 'Дилноза', news: 12, now: DateTime.now());
        await tester.pump();
        final card = tester.getRect(_balloonF);
        final screen = tester.getRect(find.byType(MaterialApp));
        expect(card.bottom, lessThanOrEqualTo(screen.bottom));
        expect(card.top, greaterThanOrEqualTo(screen.top));
        expect(tester.getRect(find.byKey(const ValueKey('ava_hello_later'))).bottom, lessThanOrEqualTo(screen.bottom));
        expect(tester.takeException(), isNull);
      });
    }

    // Ҳақиқий матн (uz_Cyrl), тор жой ва 2,0× шрифт — ёруғ балон тошмайди (эга 2026-12-23).
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('ёруғ салом балони ҳақиқий матн билан $scale× — тошмайди, [Кўриш] [Кейин] [×] бор', (tester) async {
        tester.view.physicalSize = const Size(360 * 2, 800 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        var later = 0;
        var closed = 0;
        await tester.pumpWidget(MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: const Size(360, 800), textScaler: TextScaler.linear(scale)),
            child: Stack(children: [
              Positioned(
                right: 70,
                bottom: 100,
                child: AvaBubbleBalloon(
                  text: 'Хайрли тун, Дилноза! Уйқунгиз келмаяптими? 🙂',
                  body: 'Туманингизда 12 та янгилик бор. Кўрасизми?',
                  bodyEmphasis: '12',
                  buttons: [
                    AvaBalloonButton(key: const ValueKey('v'), label: 'Кўриш', primary: true, onTap: () {}),
                    AvaBalloonButton(key: const ValueKey('l'), label: 'Кейин', onTap: () => later++),
                  ],
                  onClose: () => closed++,
                  tailOnRight: true,
                  tailAtBottom: true,
                  maxLines: 3,
                  onTap: () {},
                  maxWidth: 262,
                ),
              ),
            ]),
          ),
        ));
        expect(tester.takeException(), isNull, reason: 'RenderFlex overflow йўқ');
        expect(find.text('Кўриш'), findsOneWidget);
        expect(find.text('Кейин'), findsOneWidget);
        expect(tester.getSize(_balloonF).width, lessThanOrEqualTo(262 + 8.5));
        expect(tester.getRect(_balloonF).top, greaterThanOrEqualTo(0));
        if (scale == 1.0) {
          // Оддий шрифтда тугмалар бир қаторда.
          expect((tester.getRect(find.byKey(const ValueKey('v'))).top - tester.getRect(find.byKey(const ValueKey('l'))).top)
              .abs(), lessThan(4));
        }
        await tester.tap(find.byKey(const ValueKey('l')));
        await tester.tap(find.byKey(const ValueKey('ava_bubble_balloon_close')));
        expect((later, closed), (1, 1));
      });
    }

    // Эга 2026-12-23 («ўрта йўл»): 3 тугма ҳақиқий матн билан — 262 px га сиғмаса тартибли кейинги қаторга, тошмайди.
    for (final scale in [1.0, 2.0]) {
      testWidgets('«Сиз йўқлигингизда» [Кўриш] [Нима истайсиз?] [Кейин] ҳақиқий матн $scale× — тошмайди, карточка ичида',
          (tester) async {
        tester.view.physicalSize = const Size(360 * 2, 800 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: const Size(360, 800), textScaler: TextScaler.linear(scale)),
            child: Stack(children: [
              Positioned(
                right: 70,
                top: 100,
                child: AvaBubbleBalloon(
                  text: 'Сиз йўқлигингизда 4 та янгилик бор',
                  buttons: [
                    AvaBalloonButton(key: const ValueKey('v'), label: 'Кўриш', primary: true, onTap: () {}),
                    AvaBalloonButton(key: const ValueKey('w'), label: 'Нима истайсиз?', onTap: () {}),
                    AvaBalloonButton(key: const ValueKey('l'), label: 'Кейин', onTap: () {}),
                  ],
                  onClose: () {},
                  tailOnRight: true,
                  maxLines: 3,
                  onTap: () {},
                  maxWidth: 262,
                ),
              ),
            ]),
          ),
        ));
        expect(tester.takeException(), isNull);
        final card = tester.getRect(_balloonF);
        expect(card.width, lessThanOrEqualTo(262 + 8.5));
        for (final k in ['v', 'w', 'l']) {
          final r = tester.getRect(find.byKey(ValueKey(k)));
          expect(r.right, lessThanOrEqualTo(card.right + 0.5), reason: k);
          expect(r.bottom, lessThanOrEqualTo(card.bottom + 0.5), reason: k);
        }
      });
    }

    for (final kind in AvaHelloKind.values) {
      testWidgets('салом ${kind.name} 2,0× шрифт — тошмайди, экран ичида', (tester) async {
        await _pumpApp(tester, textScale: 2);
        AvaBubbleHello.request(firstName: 'Дилноза', news: 12, since: 3, kind: kind, now: DateTime.now());
        await tester.pump();
        expect(_balloonF, findsOneWidget);
        expect(tester.takeException(), isNull);
        final card = tester.getRect(_balloonF);
        final screen = tester.getRect(find.byType(MaterialApp));
        expect(card.top, greaterThanOrEqualTo(screen.top));
        expect(card.bottom, lessThanOrEqualTo(screen.bottom));
        expect(find.byKey(const ValueKey('ava_hello_modes')), kind == AvaHelloKind.full ? findsOneWidget : findsNothing);
      });
    }

    // Йўриқнома балони ҳам шу ёруғ кўринишда (эга 2026-12-23): узун матн 2,0× — карточка ичида айланади, тошмайди.
    testWidgets('ёруғ йўриқнома балони: узун матн, 3 тугма, 2,0× — тошмайди, баландлик чекланган, × жойида',
        (tester) async {
      tester.view.physicalSize = const Size(360 * 2, 640 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(360, 640), textScaler: TextScaler.linear(2.0)),
          child: Stack(children: [
            Positioned(
              left: 70,
              top: 80,
              child: AvaBubbleBalloon(
                text: '① Қидирув',
                body: List.filled(12, 'Бу ерда керакли эълонни номи ёки тури бўйича топасиз.').join(' '),
                buttons: [
                  AvaBalloonButton(key: const ValueKey('g1'), label: 'Кейинги', primary: true, onTap: () {}),
                  AvaBalloonButton(key: const ValueKey('g2'), label: 'Кўрсат', onTap: () {}),
                  AvaBalloonButton(key: const ValueKey('g3'), label: 'Тушунарли', onTap: () {}),
                ],
                onClose: () {},
                tailOnRight: false,
                maxLines: 20,
                maxHeight: 300,
                onTap: () {},
                maxWidth: 262,
              ),
            ),
          ]),
        ),
      ));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(_balloonF).height, lessThanOrEqualTo(300 + 0.5));
      expect(find.byKey(const ValueKey('ava_bubble_balloon_scroll')), findsOneWidget);
      expect(find.byKey(const ValueKey('ava_bubble_balloon_close')).hitTestable(), findsOneWidget);
    });

    testWidgets('хабар кўриниб турганда — кутади, кейинги бўш пайтда (хабардан олдин навбатда)', (tester) async {
      await _pumpApp(tester, hopEvery: _s(3), messages: (_) async => [_msg('x'), _msg('y')]);
      await _until(tester, () => _events.contains('balloon:x'), max: _s(4));
      AvaBubbleHello.request(firstName: 'Ali', news: 0, now: DateTime.now());
      await tester.pump();
      expect(_events.where((e) => e.startsWith('hello:')), isEmpty, reason: 'гап устига гап йўқ');
      await _until(tester, () => _events.any((e) => e.startsWith('hello:')), max: _s(12));
      final hello = _events.indexWhere((e) => e.startsWith('hello:'));
      final y = _events.indexOf('balloon:y');
      expect(y < 0 || y > hello, isTrue, reason: 'салом навбатдаги хабардан олдин');
    });

    testWidgets('робот ўчиқ (ai_bubble) — салом йўқ; эскирган сўров кейин кўрсатилмайди', (tester) async {
      _moduleOn(false);
      await _pumpApp(tester);
      AvaBubbleHello.request(firstName: 'Ali', news: 1, now: DateTime.now());
      await _advance(tester, _s(2));
      expect(_balloonF, findsNothing);
      expect(_events.where((e) => e.startsWith('hello:')), isEmpty);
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

    testWidgets('бўш манбалар — гап йўқ, одатдаги сакраш (ўзича мўралаш йўқ)', (tester) async {
      await _pumpApp(tester);
      await _advance(tester, _s(22));
      expect(_events.where((e) => e.startsWith('balloon:')), isEmpty);
      expect(_balloonF, findsNothing);
      expect(_count('hop'), 3);
      expect(_count('peek'), 0);
    });

    testWidgets('a → e тартибида, ҳар сакрашда биттадан (6 с); кейин бўш сакрашлар давом этади (мўраламайди)',
        (tester) async {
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
      // Хабарлар тугади — бўш сакрашлар давом этади; ўзича мўраламайди (эга 2026-12-14).
      await _until(tester, () => _balloonF.evaluate().isEmpty, max: _s(7));
      await _until(tester, () => _count('hop') == 6, max: _s(25));
      await _advance(tester, _s(1.5));
      expect(_count('peek'), 0);
      expect(_open, findsOneWidget);
      expect(_events.where((e) => e.startsWith('balloon:')), hasLength(3), reason: '3 та хабар + 3 та бўш сакраш');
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

  group('айлантириш тўхтагач ўзи қайтиш (эга 2026-12-14: «экранга сакраб чиқсин»)', () {
    testWidgets(
        'айлантириш тўхтагач 2 с (1,9 с да ҳали мўралайди) — сакраб жойига чиқади, кулади ва кўзини қисади; салом ЙЎҚ; '
        'сакраш даври 7 с дан кейин давом этади', (tester) async {
      expect(kAvaPeekReturnDelay, const Duration(seconds: 2));
      await _pumpApp(tester);
      final rest = tester.getRect(_robot);
      await _advance(tester, _s(1));
      final at = await _scroll(tester);
      _expectPeekPose(tester);
      await _advance(tester, Duration(milliseconds: at + 1900 - _nowMs(tester)));
      expect(_peekF, findsOneWidget, reason: '1,9 с да ҳали мўралайди');
      expect(_count('return'), 0);
      await _frames(tester, () => _count('return') == 1, maxMs: 300);
      final returnAt = _at('return');
      expect(returnAt - at, inInclusiveRange(2000, 2010));
      expect(_robotWidget(tester).mood, AvaRobotMood.happy);
      // Сакраб чиқиш (айланишсиз), кулги (^ ^) ва кўз қисиш.
      var minTop = rest.top;
      var laughed = false, winked = false, spun = false;
      while (_nowMs(tester) - returnAt < 1000) {
        await tester.pump(const Duration(milliseconds: 10));
        minTop = math.min(minTop, tester.getRect(_robot).top);
        final f = _robotState(tester).debugFace;
        laughed |= f?.left == AvaRobotEye.laugh && f?.right == AvaRobotEye.laugh;
        winked |= f?.left == AvaRobotEye.open && f?.right == AvaRobotEye.closed;
        spun |= find.byKey(const ValueKey('ava_bubble_spin')).evaluate().isNotEmpty;
      }
      expect(rest.top - minTop, inInclusiveRange(10, 13), reason: 'сакраб чиқди (≈12 px)');
      expect(spun, isFalse, reason: 'қайтиш сакраши — айланишсиз');
      expect((laughed, winked), (true, true), reason: 'кулди ва кўзини қисди');
      // Аввалги жойида, қиялик ва қўллар йўқ, юз одатдагидек.
      expect(_open, findsOneWidget);
      expect(tester.getRect(_robot).left, closeTo(rest.left, 0.5));
      expect(tester.getRect(_robot).top, closeTo(rest.top, 0.5));
      expect(_tilt(tester), closeTo(0, 1e-9));
      expect(find.byKey(const ValueKey('ava_bubble_hand_top')), findsNothing);
      expect(_robotWidget(tester).mood, AvaRobotMood.idle);
      expect(_robotState(tester).debugFace, isNull);
      // Салом йўқ (фақат босилганда), варақа ҳам йўқ.
      await _advance(tester, _s(5));
      expect(_balloonF, findsNothing);
      expect(_events.where((e) => e.startsWith('greeting:')), isEmpty);
      expect(_count('out'), 0);
      expect(_opened, isEmpty);
      // Сакраш даври — қайтгандан 7 с дан кейин.
      await _until(tester, () => _count('hop') == 1, max: _s(2));
      expect(_at('hop') - returnAt, inInclusiveRange(7000, 7010));
      expect(_count('peek'), 1);
    });

    testWidgets('кутиш пайтида яна айлантирилса — 2 с қайтадан; узоқ айлантирилса — мўралаб туради', (tester) async {
      await _pumpApp(tester);
      await _scroll(tester);
      await _advance(tester, _s(1.5));
      expect(_peekF, findsOneWidget);
      final second = await _scroll(tester);
      expect(_count('peek'), 1, reason: 'мўралаётганда айлантириш — қайта мўраламайди');
      await _advance(tester, Duration(milliseconds: second + 1900 - _nowMs(tester)));
      expect(_peekF, findsOneWidget, reason: 'иккинчи айлантиришдан 1,9 с');
      expect(_count('return'), 0);
      await _frames(tester, () => _count('return') == 1, maxMs: 300);
      expect(_at('return') - second, inInclusiveRange(2000, 2010));
      // Узоқ (5 с) айлантириш: мўралаб туради; бармоқ қўйиб юборилгач 2 с.
      await _advance(tester, _s(1));
      await _scroll(tester);
      final g = await tester.startGesture(tester.getCenter(find.byKey(const ValueKey('home_list'))));
      for (var i = 0; i < 20; i++) {
        await g.moveBy(const Offset(0, -15));
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(_count('return'), 1, reason: '5 с айлантирилди — мўралаб турди');
      expect(_peekF, findsOneWidget);
      await g.up();
      final upAt = _nowMs(tester);
      await _until(tester, () => _count('return') == 2, max: _s(3));
      expect(_at('return', last: true) - upAt, inInclusiveRange(2000, 2100));
    });

    testWidgets('бармоқ қўйиб юборилгач рўйхат ўзи айланса (fling) — 2 с рўйхат тўхтагандан', (tester) async {
      final ends = <int>[];
      await _pumpApp(
        tester,
        home: Scaffold(
          body: NotificationListener<ScrollEndNotification>(
            onNotification: (_) {
              ends.add(_nowMs(tester));
              return false;
            },
            child: _list('home_list'),
          ),
        ),
      );
      await tester.fling(find.byKey(const ValueKey('home_list')), const Offset(0, -200), 2500);
      final flungAt = _nowMs(tester);
      await _until(tester, () => ends.isNotEmpty, max: _s(5));
      expect(ends.single - flungAt, greaterThanOrEqualTo(300), reason: 'рўйхат ўзи айланди');
      await _until(tester, () => _count('return') == 1, max: _s(3));
      expect(_at('return') - ends.single, inInclusiveRange(2000, 2010), reason: 'рўйхат тўхтагандан 2 с');
    });

    testWidgets('сакраб чиқаётганда яна айлантирилса — тоза мўралашга (кулги, хурсанд юз, сакраш узилади)',
        (tester) async {
      await _pumpApp(tester);
      final rest = tester.getRect(_robot);
      await _scroll(tester);
      await _frames(tester, () => _count('return') == 1, maxMs: 2500);
      await _advance(tester, const Duration(milliseconds: 100), step: const Duration(milliseconds: 10));
      expect(_open, findsOneWidget);
      expect(_robotState(tester).debugFace, isNotNull, reason: 'кулаётган эди');
      expect(tester.getRect(_robot).top, lessThan(rest.top - 5), reason: 'сакраб чиқаётган эди');
      await tester.drag(find.byKey(const ValueKey('home_list')), const Offset(0, -200));
      await tester.pump();
      expect(_peekF, findsOneWidget);
      expect(_robotState(tester).debugFace, isNull);
      expect(_robotWidget(tester).mood, AvaRobotMood.idle);
      await tester.pumpAndSettle();
      _expectPeekPose(tester);
      expect(tester.getRect(_robot).top, closeTo(rest.top, 0.5), reason: 'сакраш узилди');
      expect(_count('peek'), 2);
      await _advance(tester, _s(2.2));
      expect(_count('return'), 2, reason: 'янги 2 с дан кейин яна чиқади');
      await _advance(tester, _s(2));
      expect(_open, findsOneWidget);
      expect(_events.where((e) => e.startsWith('greeting:')), isEmpty);
    });

    testWidgets('чап четда ҳам: мўралаш 75 %, кейин чап жойига қайтади', (tester) async {
      SharedPreferences.setMockInitialValues({AvaBubbleController.kPrefSide: 'l', AvaBubbleController.kPrefDy: 0.5});
      await _pumpApp(tester);
      final rest = tester.getRect(_robot);
      expect(rest.left, closeTo(12, 0.5));
      await _scroll(tester);
      expect(_peekF, findsOneWidget);
      expect(tester.getRect(_robot).right / kAvaBubbleSize, closeTo(kAvaPeekVisible, 0.01), reason: 'чап четда ҳам 75 %');
      expect(_tilt(tester), closeTo(math.pi / 4, 1e-6));
      await _until(tester, () => _count('return') == 1, max: _s(3));
      await _advance(tester, _s(1));
      expect(_open, findsOneWidget);
      expect(tester.getRect(_robot).left, closeTo(rest.left, 0.5));
      expect(tester.getRect(_robot).top, closeTo(rest.top, 0.5));
    });

    testWidgets('хабарлар қайтгач давом этади: айлантиришда узилган гап кейинги сакрашда яна, кейин навбатдагиси',
        (tester) async {
      await _pumpApp(tester, messages: (_) async => [_msg('a'), _msg('b')]);
      await _until(tester, () => find.text('TXT a').evaluate().isNotEmpty, max: _s(8));
      await _advance(tester, _s(1));
      await _scroll(tester);
      expect(_balloonF, findsNothing, reason: 'айлантириш пайтида гап йўқ');
      expect(_peekF, findsOneWidget);
      await _until(tester, () => _count('return') == 1, max: _s(3));
      // Қайтганда салом ҳам, гап ҳам йўқ — гап кейинги сакрашда.
      await _advance(tester, _s(1.5));
      expect(_balloonF, findsNothing);
      await _until(tester, () => _count('balloon:a') == 2, max: _s(8));
      expect(_at('balloon:a', last: true) - _at('return'), inInclusiveRange(7000, 7700));
      expect(_open, findsOneWidget);
      await _until(tester, () => find.text('TXT b').evaluate().isNotEmpty, max: _s(15));
      expect(_events.where((e) => e.startsWith('balloon:') || e.startsWith('greeting:')),
          ['balloon:a', 'balloon:a', 'balloon:b'], reason: 'узилгани — биринчи; салом йўқ');
      expect(_acted, isEmpty);
    });

    testWidgets('гап кўриниб турганда айлантирилиб, мўралаётганга тегилса — сакраб чиқади ва салом; хабар йўқолмайди',
        (tester) async {
      await _pumpApp(tester, messages: (_) async => [_msg('a')]);
      await _until(tester, () => find.text('TXT a').evaluate().isNotEmpty, max: _s(8));
      await _scroll(tester);
      expect(_balloonF, findsNothing);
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
      expect(_count('return'), 0);
      expect(_acted, isEmpty);
    });

    testWidgets('хабарлар мўралаётганда келса — мўралаётганда гап йўқ; ўзи қайтгач, сакрашда кўрсатилади',
        (tester) async {
      final load = Completer<List<AvaBubbleMessage>>();
      await _pumpApp(tester, messages: (_) => load.future);
      await _advance(tester, _s(1));
      await _scroll(tester);
      load.complete([_msg('late')]);
      await tester.pump();
      await _advance(tester, _s(1.5));
      expect(find.text('TXT late'), findsNothing, reason: 'мўралаётганда гап йўқ');
      expect(_peekF, findsOneWidget);
      await _until(tester, () => find.text('TXT late').evaluate().isNotEmpty, max: _s(9));
      expect(_open, findsOneWidget);
      expect(_at('balloon:late') - _at('return'), inInclusiveRange(7000, 7700));
      expect(_count('out'), 0);
    });

    testWidgets('фонда / яширин экранда кутиш тўхтайди; қайтгач 2 с дан кейин ўзи чиқади', (tester) async {
      addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      await _pumpApp(tester);
      await _scroll(tester);
      await _advance(tester, _s(1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await _advance(tester, _s(10));
      expect(_count('return'), 0, reason: 'фонда вақт ҳисоби йўқ');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      final resumedAt = _nowMs(tester);
      expect(_peekF, findsOneWidget);
      await _until(tester, () => _count('return') == 1, max: _s(3));
      expect(_at('return') - resumedAt, inInclusiveRange(2000, 2100));
      // Яширин экран (масалан, видео) — робот йўқ, кутиш тўхтайди; қайтилганда — мўралаган ҳолда, 2 с дан кейин.
      await _advance(tester, _s(1));
      await _scroll(tester);
      await _push(tester, const AvaBubbleScope(hidden: true, child: Scaffold(body: Text('video'))));
      expect(_bubble, findsNothing);
      await _advance(tester, _s(5));
      expect(_count('return'), 1);
      await _pop(tester);
      final backAt = _nowMs(tester);
      expect(_peekF, findsOneWidget);
      await _until(tester, () => _count('return') == 2, max: _s(3));
      expect(_at('return', last: true) - backAt, inInclusiveRange(1000, 2100));
    });

    testWidgets('анимация камайтирилган — қайтгач хабар гапи анимациясиз (дарҳол тўлиқ)', (tester) async {
      await _pumpApp(tester, reduceMotion: true, messages: (_) async => [_msg('a')]);
      await _scroll(tester);
      expect(_peekF, findsOneWidget);
      await _until(tester, () => find.text('TXT a').evaluate().isNotEmpty, max: _s(10));
      final fade =
          tester.widget<FadeTransition>(find.ancestor(of: _balloonF, matching: find.byType(FadeTransition)).first);
      expect(fade.opacity.value, 1);
      expect(_open, findsOneWidget);
      expect(_count('return'), 1);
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

  group('илдам ҳаракат, кулги ва кўз қисиш, тебраниш (эга 2026-12-14)', () {
    Finder robotPaint() => find.descendant(
        of: find.descendant(of: _bubble, matching: find.byType(AvaRobot)), matching: find.byType(CustomPaint));

    /// Чизилган очиқ кўзлар (20 бирлик энли юмалоқ тўртбурчак) сони — чизувчидан ўқилади.
    int openEyes(WidgetTester tester) {
      var n = 0;
      expect(
        tester.renderObject(robotPaint()),
        paints
          ..everything((m, args) {
            if (m == #drawRRect && (args[0] as RRect).width == 20) n++;
            return true;
          }),
      );
      return n;
    }

    double fade(WidgetTester tester) =>
        tester.widget<FadeTransition>(find.ancestor(of: _balloonF, matching: find.byType(FadeTransition)).first).opacity.value;

    testWidgets('сакраш + айланиш ≈0,45 с (≤ 0,5); 7 с даври ўзгармаган', (tester) async {
      expect(kAvaHopDuration, const Duration(milliseconds: 450));
      await _pumpApp(tester);
      await _advance(tester, _s(6.9));
      final rest = tester.getRect(_robot).top;
      await _frames(tester, () => _count('hop') == 1, maxMs: 200);
      final hopAt = _at('hop');
      expect(hopAt, inInclusiveRange(6990, 7010), reason: '7 с даври');
      var sawBack = false;
      var minTop = rest;
      await _frames(tester, () {
        sawBack |= _robotWidget(tester).facingAway;
        minTop = math.min(minTop, tester.getRect(_robot).top);
        return _nowMs(tester) > hopAt + 20 &&
            find.byKey(const ValueKey('ava_bubble_spin')).evaluate().isEmpty &&
            tester.getRect(_robot).top == rest;
      });
      expect(_nowMs(tester) - hopAt, inInclusiveRange(400, 500), reason: 'сакраш ва айланиш тугади');
      expect(sawBack, isTrue, reason: 'тўлиқ айланиш (орқаси кўринди)');
      expect(rest - minTop, inInclusiveRange(10, 14), reason: 'баландлиги ўзгармаган');
    });

    testWidgets('четга ўтиш ва мўралашдан қайтиш ≈0,25 с (≤ 0,3); гап хиралашиши ≈0,15 с', (tester) async {
      expect(kAvaPeekDuration, const Duration(milliseconds: 250));
      expect(kAvaBalloonFade, const Duration(milliseconds: 150));
      await _pumpApp(tester);
      final rest = tester.getRect(_robot);
      await tester.drag(find.byKey(const ValueKey('home_list')), const Offset(0, -300));
      final toEdge = await _frames(
          tester, () => _peekF.evaluate().isNotEmpty && _tilt(tester) <= -math.pi / 4 + 1e-9,
          maxMs: 1000);
      expect(toEdge, lessThanOrEqualTo(300), reason: 'четга ўтиш');
      await tester.pumpAndSettle();
      await tester.tapAt(Offset(394, tester.getRect(_robot).center.dy));
      final back = await _frames(tester, () {
        if (_open.evaluate().isEmpty) return false;
        final r = tester.getRect(_robot);
        return _tilt(tester).abs() < 1e-9 && (r.left - rest.left).abs() < 0.5 && (r.top - rest.top).abs() < 0.5;
      }, maxMs: 1000);
      expect(back, lessThanOrEqualTo(300), reason: 'мўралашдан қайтиш');
      // Салом гапи — кулгидан кейин; кўриниши ва йўқолиши ≈0,15 с.
      await _frames(tester, () => _balloonF.evaluate().isNotEmpty, maxMs: 1000);
      final fadeIn = await _frames(tester, () => fade(tester) == 1.0, maxMs: 500);
      expect(fadeIn, inInclusiveRange(130, 170));
      await _until(tester, () => _count('balloon_end') == 1, max: _s(7));
      final fadeOut = _at('balloon_end') - _at('greeting:ava_greet_home') - kAvaBalloonShow.inMilliseconds;
      expect(fadeOut, inInclusiveRange(140, 260), reason: 'хиралашиб йўқолиш (100 мс қадам билан ўлчанди)');
    });

    testWidgets(
        'мўралашдан қайтганда: кулади (≈0,75 с — оғиз «ҳа-ҳа-ҳа», бош сакраб чайқалади) ва кўзини қисади (бир кўз '
        '≈285 мс юмуқ, кейин очилади), кейин салом', (tester) async {
      await _pumpApp(tester);
      await _scroll(tester);
      expect(_peekF, findsOneWidget);
      expect(_robotState(tester).debugFace, isNull, reason: 'мўралаётганда кулги йўқ');
      expect(openEyes(tester), 2);
      const restLeft = 400 - 12 - kAvaBubbleSize;
      await tester.tapAt(Offset(394, tester.getRect(_robot).center.dy));
      final tapAt = _nowMs(tester);
      await tester.pump();
      expect(_robotWidget(tester).mood, AvaRobotMood.happy);
      final frames = <(int, AvaRobotFace?, double)>[];
      int? winkEyes;
      while (_nowMs(tester) - tapAt < 1200) {
        await tester.pump(const Duration(milliseconds: 10));
        final f = _robotState(tester).debugFace;
        frames.add((_nowMs(tester) - tapAt, f, tester.getRect(_robot).left));
        if (winkEyes == null && f?.right == AvaRobotEye.closed) winkEyes = openEyes(tester);
      }
      final laughing = [for (final f in frames) if (f.$2 != null) f];
      expect(laughing.last.$1 - laughing.first.$1 + 10, inInclusiveRange(600, 800), reason: 'кулги ≈0,75 с');
      // Кулги: кўзлар ^ ^, оғиз очиқ ва очилиб-ёпилади, бош ≈3 px сакраб, ≈5° чайқалади.
      expect(laughing.where((f) => f.$2!.left == AvaRobotEye.laugh && f.$2!.right == AvaRobotEye.laugh), isNotEmpty);
      final mouths = [for (final f in laughing) if (f.$2!.mouth > 0) f.$2!.mouth];
      expect(mouths.reduce(math.max) - mouths.reduce(math.min), greaterThan(0.4));
      expect(laughing.map((f) => f.$2!.bounce).reduce(math.min), lessThan(-2.5));
      expect(laughing.map((f) => f.$2!.shake.abs()).reduce(math.max), greaterThan(4 * _deg));
      // Кўз қисиш: чап кўз очиқ, ўнг кўз юмуқ — 250–300 мс узлуксиз; робот аллақачон жойида.
      final wink = [
        for (final f in laughing)
          if (f.$2!.left == AvaRobotEye.open && f.$2!.right == AvaRobotEye.closed) f,
      ];
      final winkMs = wink.last.$1 - wink.first.$1 + 10;
      expect(winkMs, inInclusiveRange(250, 300));
      expect(wink.length * 10, winkMs, reason: 'узлуксиз');
      expect(wink.first.$3, closeTo(restLeft, 0.5), reason: 'жойига қайтгач қисади');
      expect(winkEyes, 1, reason: 'чизувчи: битта очиқ кўз, иккинчиси юмуқ');
      // Кейин кўз қайта очилади (кулги охирида иккала кўз очиқ).
      final after = laughing.where((f) => f.$1 > wink.last.$1).toList();
      expect(after, isNotEmpty);
      expect(after.every((f) => f.$2!.left == AvaRobotEye.open && f.$2!.right == AvaRobotEye.open), isTrue);
      // Салом — кулгидан кейин (аввалгидек ≈0,75 с да); юз — одатдаги.
      final greetAt = _at('greeting:ava_greet_home') - tapAt;
      expect(greetAt, greaterThanOrEqualTo(laughing.last.$1));
      expect(greetAt, lessThanOrEqualTo(800));
      expect(_balloonF, findsOneWidget);
      expect(_robotWidget(tester).mood, AvaRobotMood.idle);
      expect(_robotState(tester).debugFace, isNull);
      expect(openEyes(tester), 2);
      expect(_opened, isEmpty);
    });

    testWidgets('кулги узилса (сурилди) — салом йўқ, юз одатдагидек', (tester) async {
      await _pumpApp(tester);
      await _scroll(tester);
      await tester.tapAt(Offset(394, tester.getRect(_robot).center.dy));
      await _advance(tester, const Duration(milliseconds: 300), step: const Duration(milliseconds: 10));
      expect(_robotState(tester).debugFace, isNotNull);
      final g = await tester.startGesture(tester.getCenter(_open));
      await g.moveBy(const Offset(-40, -20));
      await tester.pump();
      expect(_robotState(tester).debugFace, isNull);
      await _advance(tester, _s(1.5));
      await g.up();
      await tester.pump();
      expect(_events.where((e) => e.startsWith('greeting:')), isEmpty);
      expect(_robotWidget(tester).mood, AvaRobotMood.idle);
    });

    testWidgets('анимация камайтирилган — кулги ва кўз қисиш йўқ, салом дарҳол (аввалгидек)', (tester) async {
      await _pumpApp(tester, reduceMotion: true);
      await _scroll(tester);
      await tester.tapAt(Offset(394, tester.getRect(_robot).center.dy));
      await tester.pump();
      expect(_balloonF, findsOneWidget);
      expect(_robotWidget(tester).mood, AvaRobotMood.happy);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(_robotState(tester).debugFace, isNull);
      }
    });

    testWidgets('экранда тинч турганда енгил тебранади (±3°, ±2 px, 2,4 с); фақат робот қатлами қайта чизилади',
        (tester) async {
      await _pumpApp(tester, animateRobot: true);
      expect(_robotWidget(tester).sway, isTrue);
      await _advance(tester, _s(0.6), step: const Duration(milliseconds: 16));
      final angles = <double>[], dys = <double>[];
      for (var i = 0; i < 160; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final s = _robotState(tester).debugSway;
        angles.add(s.angle);
        dys.add(s.dy);
      }
      expect(angles.reduce(math.max), closeTo(3 * _deg, 0.1 * _deg));
      expect(angles.reduce(math.min), closeTo(-3 * _deg, 0.1 * _deg));
      expect(dys.reduce(math.max), closeTo(2, 0.1));
      expect(dys.reduce(math.min), closeTo(-2, 0.1));
      // Давр 2,4 с: 2,56 с да қиялик ишораси 2 марта ўзгаради.
      var flips = 0;
      for (var i = 1; i < angles.length; i++) {
        if (angles[i].sign != angles[i - 1].sign) flips++;
      }
      expect(flips, 2);
      // Аудит P1: тебранишда пуфакча қатлами (ва overlay, остидаги экран) қайта чизилмайди — фақат робот.
      final layer = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('ava_bubble_layer')));
      final robot = tester.renderObject<RenderRepaintBoundary>(find.descendant(
          of: find.descendant(of: _bubble, matching: find.byType(AvaRobot)), matching: find.byType(RepaintBoundary)));
      final l0 = _paints(layer), r0 = _paints(robot);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(_paints(layer), l0, reason: 'пуфакча қатлами ва ундан юқориси қайта чизилмади');
      expect(_paints(robot) - r0, greaterThanOrEqualTo(30), reason: 'робот ҳар кадрда');
    });

    testWidgets('сакраш/айланишда пуфакча қатлами қайта чизилади, overlay — йўқ (сакраш — Transform)', (tester) async {
      await _pumpApp(tester);
      await _advance(tester, _s(6.9));
      // Пуфакча қатламининг ота-онаси (overlay Stack) чизилса — қатлам ҳисоби «ота-она билан» ошади (symmetric эмас).
      final layer = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('ava_bubble_layer')));
      layer.debugResetMetrics();
      await _frames(tester, () => _count('hop') == 1, maxMs: 200);
      for (var i = 0; i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(layer.debugAsymmetricPaintCount, greaterThan(20), reason: 'қатлам ўзи қайта чизилди');
      expect(layer.debugSymmetricPaintCount, 0, reason: 'ота-она (overlay) у билан бирга чизилмади');
    });

    testWidgets('тебраниш йўқ: сакраш/айланиш ва суриш пайтида (силлиқ тўхтайди), кейин қайтади', (tester) async {
      await _pumpApp(tester, animateRobot: true);
      await _advance(tester, _s(6.9), step: const Duration(milliseconds: 20));
      expect(_robotWidget(tester).sway, isTrue);
      expect(_robotState(tester).debugSway.angle, isNot(0.0));
      await _frames(tester, () => _count('hop') == 1, maxMs: 200);
      await _advance(tester, const Duration(milliseconds: 200), step: const Duration(milliseconds: 10));
      expect(_robotWidget(tester).sway, isFalse);
      expect(_robotState(tester).debugSway, (angle: 0.0, dy: 0.0), reason: 'сакраш/айланишда');
      await _advance(tester, _s(1), step: const Duration(milliseconds: 20));
      expect(_robotWidget(tester).sway, isTrue, reason: 'сакрашдан кейин қайтади');
      expect(_robotState(tester).debugSway.angle, isNot(0.0));
      final g = await tester.startGesture(tester.getCenter(_open));
      await g.moveBy(const Offset(-40, -20));
      await tester.pump();
      await g.moveBy(const Offset(-40, -20));
      await _advance(tester, const Duration(milliseconds: 200), step: const Duration(milliseconds: 10));
      expect(_robotWidget(tester).sway, isFalse);
      expect(_robotState(tester).debugSway, (angle: 0.0, dy: 0.0), reason: 'сурилаётганда');
      await g.up();
      await _advance(tester, _s(1), step: const Duration(milliseconds: 20));
      expect(_robotWidget(tester).sway, isTrue, reason: 'қўйиб юборилгач қайтади');
    });

    testWidgets('тебраниш йўқ: мўралаганда ва кулгида; салом кўриниб турганда — бор; фонда — робот тикери тўхтайди',
        (tester) async {
      addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      await _pumpApp(tester, animateRobot: true);
      await _advance(tester, _s(1), step: const Duration(milliseconds: 20));
      expect(_robotState(tester).debugSway.dy, isNot(0.0));
      await tester.drag(find.byKey(const ValueKey('home_list')), const Offset(0, -300));
      await _advance(tester, const Duration(milliseconds: 400), step: const Duration(milliseconds: 10));
      expect(_peekF, findsOneWidget);
      expect(_robotWidget(tester).sway, isFalse);
      // 2 с ичида (кейин ўзи қайтади — [kAvaPeekReturnDelay]).
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(_robotState(tester).debugSway, (angle: 0.0, dy: 0.0), reason: 'мўралаётганда');
      }
      await tester.tapAt(Offset(394, tester.getRect(_robot).center.dy));
      await _advance(tester, const Duration(milliseconds: 600), step: const Duration(milliseconds: 10));
      expect(_robotWidget(tester).sway, isFalse, reason: 'кулги пайтида');
      await _advance(tester, const Duration(milliseconds: 800), step: const Duration(milliseconds: 10));
      expect(_balloonF, findsOneWidget);
      expect(_robotWidget(tester).sway, isTrue, reason: 'салом кўриниб турганда ҳам тебранади');
      expect(_robotState(tester).debugSway.dy, isNot(0.0));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(_robotWidget(tester).animate, isFalse);
      expect(_robotState(tester).debugSway, (angle: 0.0, dy: 0.0), reason: 'фонда');
    });

    testWidgets('тебраниш йўқ: анимация камайтирилганда', (tester) async {
      await _pumpApp(tester, animateRobot: true, reduceMotion: true);
      expect(_robotWidget(tester).sway, isFalse);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(_robotState(tester).debugSway, (angle: 0.0, dy: 0.0));
      }
    });

    testWidgets('тебраниш йўқ: TickerMode ўчиқда (ёқилгач — бор)', (tester) async {
      final on = ValueNotifier(false);
      await _pumpApp(tester, animateRobot: true, ticker: on);
      await _advance(tester, _s(2), step: const Duration(milliseconds: 20));
      expect(_robotState(tester).debugSway, (angle: 0.0, dy: 0.0), reason: 'TickerMode ўчиқ');
      on.value = true;
      await tester.pump();
      await _advance(tester, _s(1), step: const Duration(milliseconds: 20));
      expect(_robotState(tester).debugSway.dy, isNot(0.0));
    });
  });

  group('ер сояси (эга 2026-12-14: «Роботни сузиб юрганга ўхшатсин»)', () {
    Finder shadowPaint() => find.descendant(of: _shadowF, matching: find.byType(CustomPaint));

    /// Ер сояси чизувчисининг `scale` чақируви (бирлик эллипс → ярим ўқлар, px).
    Offset paintedRadii(WidgetTester tester) {
      Offset? r;
      expect(
        tester.renderObject(shadowPaint()),
        paints
          ..everything((m, args) {
            if (m == #scale) r = Offset(args[0] as double, args[1] as double);
            for (final a in args) {
              if (a is Paint && a.maskFilter != null) throw 'blur: $m';
            }
            return true;
          }),
      );
      expect(r, isNotNull, reason: 'соя чизилди');
      return r!;
    }

    testWidgets('роботдан пастда, кўринадиган оралиқ билан, ўртада; дубулға ортидаги соя йўқ; blur йўқ; босилмайди',
        (tester) async {
      await _pumpApp(tester);
      final robot = tester.getRect(_robot);
      final shadow = tester.getRect(_shadowF);
      expect(shadow.center.dx, closeTo(robot.center.dx, 0.01), reason: 'роботнинг тагида');
      // Дубулға пасти — робот ўлчамининг 0,88 қисми (канвас 176/200).
      final helmetBottom = robot.top + 0.88 * kAvaBubbleSize;
      expect(shadow.top - helmetBottom, greaterThanOrEqualTo(5), reason: 'роботдан ажралган, оралиқ кўринади');
      expect(shadow.width, lessThan(robot.width * 0.75), reason: 'роботдан торроқ — ер сояси');
      expect(shadow.height, lessThan(shadow.width / 4), reason: 'ясси эллипс');
      expect(_robotWidget(tester).dropShadow, isFalse, reason: 'дубулға ортидаги соя пуфакчада йўқ');
      final s = _shadow(tester);
      expect((s.rise, s.scale, s.alpha), (0.0, 1.0, kAvaShadowAlpha), reason: 'тинч');
      final radii = paintedRadii(tester);
      expect(radii.dx, closeTo(kAvaBubbleSize * kAvaShadowWidth / 2, 0.01));
      expect(radii.dy, closeTo(kAvaBubbleSize * kAvaShadowHeight / 2, 0.01));
      // Соя пастига тегилса — остидаги экранга ўтади (пуфакча очилмайди).
      await tester.tapAt(Offset(shadow.center.dx, shadow.bottom - 1));
      await tester.pump();
      expect(_opened, isEmpty);
    });

    testWidgets(
        'тебранишда: робот юқорида — соя кичикроқ ва очроқ, пастда — каттароқ ва тўқроқ; фақат соя ва робот '
        'қатламлари қайта чизилади', (tester) async {
      await _pumpApp(tester, animateRobot: true);
      await _advance(tester, _s(0.6), step: const Duration(milliseconds: 16));
      final frames = <({double rise, double scale, double alpha, double swayDy})>[];
      for (var i = 0; i < 220; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final s = _shadow(tester);
        frames.add((rise: s.rise, scale: s.scale, alpha: s.alpha, swayDy: _robotState(tester).debugSway.dy));
      }
      // Тебраниш чўққиси (робот 2 px юқорида) ва туби (2 px пастда).
      final top = frames.reduce((a, b) => a.swayDy <= b.swayDy ? a : b);
      final bottom = frames.reduce((a, b) => a.swayDy >= b.swayDy ? a : b);
      expect(top.swayDy, closeTo(-2, 0.1));
      expect(bottom.swayDy, closeTo(2, 0.1));
      expect(top.rise, greaterThan(bottom.rise + 2.5), reason: 'робот юқорида (тебраниш ±2 px + «нафас»)');
      expect(top.scale, lessThan(bottom.scale), reason: 'юқорида — кичикроқ');
      expect(top.alpha, lessThan(bottom.alpha), reason: 'юқорида — очроқ');
      expect(bottom.scale / top.scale, greaterThan(1.08), reason: 'фарқ кўринади (≈±6 %)');
      // Ҳар кадрда: юқорироқ — кичикроқ ва очроқ (бир хил қоида).
      final byRise = [...frames]..sort((a, b) => a.rise.compareTo(b.rise));
      for (var i = 1; i < byRise.length; i++) {
        expect(byRise[i].scale, lessThanOrEqualTo(byRise[i - 1].scale));
        expect(byRise[i].alpha, lessThanOrEqualTo(byRise[i - 1].alpha));
      }
      // Чизилгани ҳам шу ўлчамда.
      final s = _shadow(tester);
      expect(paintedRadii(tester).dx, closeTo(kAvaBubbleSize * kAvaShadowWidth / 2 * s.scale, 0.01));
      // Аудит P1: пуфакча қатлами (ва ундан юқориси) қайта чизилмайди — фақат соя ва робот ўз қатламларида.
      final layer = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('ava_bubble_layer')));
      final shadowLayer =
          tester.renderObject<RenderRepaintBoundary>(find.descendant(of: _shadowF, matching: find.byType(RepaintBoundary)));
      final l0 = _paints(layer), s0 = _paints(shadowLayer);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(_paints(layer), l0, reason: 'пуфакча қатлами қайта чизилмади');
      expect(_paints(shadowLayer) - s0, greaterThanOrEqualTo(30), reason: 'соя ҳар кадрда (бош билан бирга)');
    });

    testWidgets('сакрашда соя ерда қолади (кўтарилмайди), кичраяди ва очаради; кейин аввалгидек', (tester) async {
      await _pumpApp(tester);
      await _advance(tester, _s(6.9));
      final rest = tester.getRect(_shadowF);
      final robotRest = tester.getRect(_robot).top;
      var minScale = 1.0, minAlpha = 1.0, minRobotTop = robotRest;
      await _frames(tester, () => _count('hop') == 1, maxMs: 200);
      for (var i = 0; i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        expect(tester.getRect(_shadowF), rest, reason: 'соя ерда қолади');
        final s = _shadow(tester);
        minScale = math.min(minScale, s.scale);
        minAlpha = math.min(minAlpha, s.alpha);
        minRobotTop = math.min(minRobotTop, tester.getRect(_robot).top);
      }
      expect(robotRest - minRobotTop, inInclusiveRange(10, 14), reason: 'робот сакради');
      expect(minScale, inInclusiveRange(0.6, 0.7), reason: 'энг юқорида ≈0,64');
      expect(minAlpha, lessThan(0.55 * kAvaShadowAlpha), reason: 'энг юқорида — анча оч');
      expect(_shadow(tester), (rise: 0.0, scale: 1.0, alpha: kAvaShadowAlpha), reason: 'ерга қайтди');
    });

    testWidgets('мўралаганда соя йўқ; ўзи қайтганда сакраш билан пайдо бўлади', (tester) async {
      await _pumpApp(tester);
      await _scroll(tester);
      expect(_shadow(tester).alpha, 0);
      expect(tester.renderObject(shadowPaint()), paintsNothing);
      await _frames(tester, () => _count('return') == 1, maxMs: 2500);
      await _advance(tester, const Duration(milliseconds: 120), step: const Duration(milliseconds: 10));
      final mid = _shadow(tester);
      expect(mid.alpha, inExclusiveRange(0, kAvaShadowAlpha), reason: 'сакраб чиқаётганда — оч');
      expect(mid.scale, lessThan(0.8), reason: 'робот юқорида — кичик');
      await tester.pumpAndSettle();
      expect(_shadow(tester).alpha, kAvaShadowAlpha);
    });

    testWidgets('анимация камайтирилган — соя қимирламайди (тинч ўлчамда); мўралаганда — дарҳол йўқ', (tester) async {
      await _pumpApp(tester, animateRobot: true, reduceMotion: true);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(_shadow(tester), (rise: 0.0, scale: 1.0, alpha: kAvaShadowAlpha));
      }
      await tester.drag(find.byKey(const ValueKey('home_list')), const Offset(0, -300));
      await tester.pump();
      expect(_shadow(tester).alpha, 0);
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
      // Саволлар — фақат сервер калити ёқиқ бўлса (эга 2026-12-17; `_status()` — enabled).
      await pumpSheet(tester, AvaBubbleModules.supermarket, status: Future.value(_status()), out: out);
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
      // Эга 2026-12-23: тепада ёрдамчи блоки (5 тугма) — саволлар пастда, варақ сурилади.
      await tester.ensureVisible(find.byKey(const ValueKey('ava_quick_q0')));
      await tester.pumpAndSettle();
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
      // Эга 2026-12-23: тепада «AVA ёрдамчиси» блоки — чат кириши пастда, варақ сурилади.
      await tester.ensureVisible(find.byKey(const ValueKey('ava_quick_full')));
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
      await tester.ensureVisible(find.byKey(const ValueKey('ava_quick_send')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ava_quick_send')));
      await tester.pumpAndSettle();
      expect((pushed.single as AssistantChatScreen).initialPrompt, 'Гуруч қаерда арзон?');
    });

    testWidgets('рўйхатдан ўтмаган — AI\'сиз тугмалар варақаси (тарифлар варақаси эмас), ҳолат сўралмайди, AI йўқ',
        (tester) async {
      final nav = await pumpNav(tester);
      final svc = _FakeService(_status());
      final pushed = <Widget>[];
      unawaited(openAvaBubbleAssistant(nav,
          module: AvaBubbleModules.home, phone: () async => '', service: svc, push: (w) async => pushed.add(w)));
      await tester.pumpAndSettle();
      expect(find.byType(AssistantEntrySheet), findsNothing);
      expect(find.byKey(const ValueKey('ava_quick_sheet')), findsOneWidget);
      expect(find.byKey(const ValueKey('ava_robot_buttons')), findsOneWidget);
      expect(find.byKey(const ValueKey('ava_quick_input')), findsNothing);
      expect(find.byKey(const ValueKey('ava_quick_full')), findsNothing);
      expect(svc.statusCalls, 0);
      expect(pushed, isEmpty);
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

    testWidgets('аудит P1: робот ҳеч бир ҳолатда blur (MaskFilter) ишлатмайди — кулги, кўз қисиш, тебраниш, орқаси ҳам',
        (tester) async {
      final laugh = ValueNotifier<double>(0);
      for (final (mood, back, p, sway) in [
        for (final m in AvaRobotMood.values) (m, false, 0.0, false),
        (AvaRobotMood.happy, false, 0.2, true),
        (AvaRobotMood.happy, false, 0.5, true),
        (AvaRobotMood.happy, false, 0.9, true),
        (AvaRobotMood.idle, true, 0.0, true),
      ]) {
        laugh.value = p;
        await tester.pumpWidget(MaterialApp(
          home: Center(
            child: AvaRobot(key: UniqueKey(), mood: mood, back: back, sway: sway, laugh: laugh, size: 120),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 700));
        var calls = 0;
        expect(
          tester.renderObject(find.descendant(of: find.byType(AvaRobot), matching: find.byType(CustomPaint))),
          paints
            ..everything((m, args) {
              calls++;
              for (final a in args) {
                if (a is Paint && a.maskFilter != null) throw 'blur: $m ($mood, back=$back, laugh=$p)';
              }
              return true;
            }),
        );
        expect(calls, greaterThan(10));
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    test('кулги юзи: аввал ^ ^ ва очиқ оғиз, кейин кўз қисиш (≈285 мс), охирида иккала кўз очиқ ва табассум', () {
      expect(avaLaughFace(0), isNull);
      expect(avaLaughFace(1), isNull);
      expect(kAvaLaughDuration.inMilliseconds, inInclusiveRange(600, 800));
      expect((kAvaWinkTo - kAvaWinkFrom) * kAvaLaughDuration.inMilliseconds, inInclusiveRange(250, 300));
      final a = avaLaughFace(0.1)!;
      expect((a.left, a.right), (AvaRobotEye.laugh, AvaRobotEye.laugh));
      expect(a.mouth, greaterThan(0));
      final w = avaLaughFace(0.5)!;
      expect((w.left, w.right), (AvaRobotEye.open, AvaRobotEye.closed));
      expect(w.mouth, greaterThan(0), reason: 'кўз қисганда ҳали кулади');
      final e = avaLaughFace(0.9)!;
      expect((e.left, e.right), (AvaRobotEye.open, AvaRobotEye.open));
      expect((e.mouth, e.bounce, e.shake), (0.0, 0.0, 0.0));
      // Чегараларда сакраш/чайқалиш 0 — бош сакраб кетмайди.
      for (final p in [1e-6, kAvaWinkTo - 1e-6]) {
        expect(avaLaughFace(p)!.bounce, closeTo(0, 1e-3));
        expect(avaLaughFace(p)!.shake, closeTo(0, 1e-3));
      }
    });

    test('тебраниш: ±3°, ±2 px (четларда кўтарилади), давр 2,4 с; амплитуда 0 — қимирламайди', () {
      expect(avaSway(0.6).angle, closeTo(3 * _deg, 1e-9), reason: 'чорак давр — ўнг чет');
      expect(avaSway(0.6).dy, closeTo(-2, 1e-9));
      expect(avaSway(1.8).angle, closeTo(-3 * _deg, 1e-9), reason: 'чап чет');
      expect(avaSway(1.8).dy, closeTo(-2, 1e-9));
      expect(avaSway(0).angle, 0);
      expect(avaSway(0).dy, closeTo(2, 1e-9));
      expect(avaSway(2.4).angle, closeTo(0, 1e-9), reason: 'давр');
      expect(avaSway(0.6, 0.5).angle, closeTo(1.5 * _deg, 1e-9));
      expect(avaSway(0.6, 0), (angle: 0.0, dy: 0.0));
    });

    test('ер сояси: юқорида — кичик ва оч, пастда — катта ва тўқроқ; чегаралар; аввалги сояданоч (0,25)', () {
      expect(avaGroundShadowScale(0), 1);
      expect(avaGroundShadowAlpha(0), kAvaShadowAlpha);
      // Тебраниш (±2 px): юқорида кичик ва оч, пастда катта ва тўқроқ.
      expect(avaGroundShadowScale(2), lessThan(1));
      expect(avaGroundShadowScale(-2), greaterThan(1));
      expect(avaGroundShadowAlpha(2), lessThan(kAvaShadowAlpha));
      expect(avaGroundShadowAlpha(-2), greaterThan(kAvaShadowAlpha));
      // Сакраш чўққиси (12 px).
      expect(avaGroundShadowScale(kAvaHopHeight), closeTo(0.64, 1e-9));
      expect(avaGroundShadowAlpha(kAvaHopHeight), closeTo(0.46 * kAvaShadowAlpha, 1e-9));
      // Чегаралар: жуда баланд — йўқолиб кетмайди; жуда паст — ҳаддан катта/тўқ эмас.
      expect(avaGroundShadowScale(1000), 0.55);
      expect(avaGroundShadowAlpha(1000), closeTo(0.3 * kAvaShadowAlpha, 1e-12));
      expect(avaGroundShadowScale(-1000), 1.1);
      expect(avaGroundShadowAlpha(-1000), closeTo(1.15 * kAvaShadowAlpha, 1e-12));
      expect(avaGroundShadowAlpha(-1000), lessThan(0.25), reason: 'энг тўқи ҳам аввалги сояданоч');
    });

    test('бош ҳаракати (соя шундан): тинч — 0; тебраниш чўққисида юқорида, ўртасида пастда; кулгида юқорида', () {
      expect(avaRobotHeadDy(0, AvaRobotMood.idle, 72), 0);
      // Тебраниш: 0,6 с — чет (2 px юқорида), 9,6 с — ўрта (2 px пастда, «нафас» ҳам 0); «нафас» 3,2 с даврли
      // (≤ 3/200 ўлчам, юқорига).
      expect(avaRobotHeadDy(0.6, AvaRobotMood.idle, 72, sway: 1), lessThan(-2));
      expect(avaRobotHeadDy(9.6, AvaRobotMood.idle, 72, sway: 1), closeTo(2, 1e-9));
      expect(avaRobotHeadDy(0.6, AvaRobotMood.idle, 72, sway: 1) - avaRobotHeadDy(0.6, AvaRobotMood.idle, 72),
          closeTo(avaSway(0.6).dy, 1e-9));
      // Кулги сакраши — avaLaughFace билан бир хил.
      expect(avaRobotHeadDy(0, AvaRobotMood.idle, 72, laugh: 0.1), closeTo(avaLaughFace(0.1)!.bounce, 1e-9));
      expect(avaRobotHeadDy(0, AvaRobotMood.idle, 72, laugh: 0.9), 0);
    });

    testWidgets('ер сояси blur (MaskFilter) ишлатмайди; мўралаганда (fade 0) — чизилмайди', (tester) async {
      final motion = AvaRobotMotion();
      addTearDown(motion.dispose);
      for (final (fade, elevation) in const [(1.0, 0.0), (1.0, 12.0), (0.4, 6.0), (0.0, 0.0)]) {
        await tester.pumpWidget(MaterialApp(
          home: Center(
            child: AvaRobotGroundShadow(
                key: UniqueKey(), robotSize: 120, motion: motion, elevation: elevation, fade: fade),
          ),
        ));
        final paint = find.descendant(of: find.byType(AvaRobotGroundShadow), matching: find.byType(CustomPaint));
        if (fade == 0) {
          expect(tester.renderObject(paint), paintsNothing);
          continue;
        }
        var ovals = 0;
        expect(
          tester.renderObject(paint),
          paints
            ..everything((m, args) {
              if (m == #drawOval) ovals++;
              for (final a in args) {
                if (a is Paint && a.maskFilter != null) throw 'blur: $m';
              }
              return true;
            }),
        );
        expect(ovals, 1);
      }
      await tester.pumpWidget(const SizedBox());
    });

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
