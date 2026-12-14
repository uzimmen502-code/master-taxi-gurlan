import 'dart:async';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/assistant/assistant_entry.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart';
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
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Эга 2026-12-13: AI пуфакча — робот (48 px, 4 ҳолат), ҳамма экранда, четга кириб қулоғи кўриниб туради.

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

/// Илова каби: илдиз — бош саҳифа белгиси; пуфакча [MaterialApp.builder] да.
Future<void> _pumpApp(
  WidgetTester tester, {
  AvaBubbleController? controller,
  bool rootScope = true,
  Widget? home,
}) async {
  tester.view.physicalSize = const Size(400 * 2, 800 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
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
    builder: (context, child) => AvaBubbleOverlay(
      controller: c,
      navigator: () => _navKey.currentState,
      animateRobot: false,
      // Ишлаб чиқаришдаги йўл: overlay [AvaBubbleTarget] майдонларини ўзи узатади — тест фақат [openAvaBubbleAssistant] ни
      // алмаштиради (review bubble-nav-2: аввал бутун узатиш қатори тестда алмаштирилиб, текширилмасди).
      open: (nav, {required module, scoped = false, subject, openGroup}) async {
        _opened.add(module);
        _targets.add((module: module, scoped: scoped, subject: subject, openGroup: openGroup));
      },
      child: child!,
    ),
    home: rootScope ? AvaBubbleScope(controller: c, root: true, module: AvaBubbleModules.home, child: body) : body,
  ));
  await tester.pump();
  await tester.pump();
}

Finder get _bubble => find.byKey(const ValueKey('ava_bubble'));
Finder get _open => find.byKey(const ValueKey('ava_bubble_open'));
Finder get _docked => find.byKey(const ValueKey('ava_bubble_docked'));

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
    _opened.clear();
    _targets.clear();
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
      expect(_open, findsOneWidget, reason: 'кўринганда очиқ, 4 с дан кейин четга');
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
    testWidgets('4 с тегилмаса — четга (қулоғи); қулоққа тегилса — чиқади', (tester) async {
      await _pumpApp(tester);
      expect(_open, findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(_docked, findsOneWidget);
      final rect = tester.getRect(_docked);
      expect(400 - rect.left, inInclusiveRange(20, 30), reason: 'экранда фақат қулоқ ва бош чети (≈ 24 px ҳит-майдон)');
      await tester.tapAt(Offset(398, rect.center.dy));
      await tester.pumpAndSettle();
      expect(_open, findsOneWidget);
      expect(_opened, isEmpty, reason: 'четдаги қулоққа тегиш — фақат чиқаради, варақа очмайди');
    });

    testWidgets('экран айлантирилса — дарров четга', (tester) async {
      await _pumpApp(tester);
      await tester.drag(find.byKey(const ValueKey('home_list')), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(_docked, findsOneWidget);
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

    testWidgets('тепа қатор ва пастки менюни ёпмайди (пастга сурилса ҳам)', (tester) async {
      await _pumpApp(tester);
      await tester.drag(_open, const Offset(0, 700));
      await tester.pumpAndSettle();
      final r = tester.getRect(_open);
      expect(r.bottom, lessThanOrEqualTo(800 - 150 + 8), reason: 'пастки 150 px — меню ва «Буюртма бериш»');
      await tester.drag(_open, const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(tester.getRect(_open).top, greaterThanOrEqualTo(kToolbarHeight));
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
