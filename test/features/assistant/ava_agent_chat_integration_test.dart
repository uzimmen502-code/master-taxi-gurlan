// AVA AI агент (эга 2026-12-15, B-босқич): чат карточкаларни хабар остида кўрсатади (ҳужжатдан ва жавобдан),
// сўровга тил ва экран контекстини қўшади; робот варақаси агент очиқ бўлсагина восита саволларини (Қ3) кўрсатади
// ва экран контекстини чатга узатади; кириш нуқтасида ташқи ChatGPT танлови йўқ (С5).

import 'dart:async';

import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/features/assistant/agent/ava_agent_runtime.dart';
import 'package:ava_gurlan/features/assistant/agent/ava_ai_contract.dart';
import 'package:ava_gurlan/features/assistant/assistant_entry.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_quick_sheet.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_chat_context.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_conversation.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_message.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_status.dart';
import 'package:ava_gurlan/features/assistant/screens/assistant_chat_screen.dart';
import 'package:ava_gurlan/features/assistant/services/assistant_service.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

class _FakeNav implements AvaNavigatorApi {
  final opened = <String>[];

  @override
  bool canHandle(AvaTarget target) => true;

  @override
  Future<bool> open(BuildContext context, AvaTarget target) async {
    opened.add(target.id);
    return true;
  }
}

class _FakeExec implements AvaActionExecutorApi {
  final runs = <AvaCardRef>[];

  @override
  bool canHandle(AvaCardAction action) => true;

  @override
  Future<AvaActionResult> run(BuildContext context, AvaCardRef ref, AvaCardAction action) async {
    runs.add(ref);
    return const AvaActionResult(ok: true, refId: 'bk_1');
  }
}

class _FakeService implements AssistantService {
  _FakeService(this.status, {this.replyCards = const []});
  final AssistantStatus status;
  final List<AvaCard> replyCards;
  int statusCalls = 0;
  final sentLang = <String?>[];
  final sentContext = <Map<String, String>?>[];
  final cardResults = <(AvaCardRef, String, String?)>[];
  final _messages = StreamController<List<AssistantMessage>>.broadcast();

  void emit(List<AssistantMessage> list) => _messages.add(list);

  @override
  Future<AssistantStatus> getStatus() async {
    statusCalls++;
    return status;
  }

  @override
  Future<AssistantReply> send(String text,
      {String? conversationId, String? lang, AssistantChatContext? context}) async {
    sentLang.add(lang);
    sentContext.add(context?.toPayload());
    return AssistantReply(reply: 'Тайёр', messageId: 'm2', conversationId: 'c1', status: status, cards: replyCards);
  }

  @override
  Future<void> cardResult(AvaCardRef ref, String result, {String? refId, String? errorCode}) async =>
      cardResults.add((ref, result, refId));

  @override
  Stream<List<AssistantMessage>> watchMessages(String uid, String conversationId, {int limit = 50}) =>
      _messages.stream;

  @override
  Stream<AssistantConversation?> watchConversation(String uid, String conversationId) => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

AssistantStatus _status({bool agent = false}) => AssistantStatus.fromMap({
      'pro': true,
      'dailyLimit': 10,
      'packages': const [],
      if (agent) 'agent': {'enabled': true, 'stage': 'internal'},
    });

const _bookCard = {
  'id': 'k1',
  'type': 'confirm',
  'module': 'intercity',
  'title': 'Гурлан → Тошкент, 2 жой',
  'lines': [
    {'label': 'Жой нархи × 2', 'amount': 240000},
  ],
  'total': {'amount': 240000, 'currency': 'UZS'},
  'action': {'id': 'intercity.book', 'idemKey': 'ai_0123456789abcdef'},
};

AssistantMessage _assistant({List<Map<String, dynamic>> cards = const []}) => AssistantMessage.fromMap('m2', {
      'role': 'assistant',
      'text': 'Тайёр',
      if (cards.isNotEmpty) 'cards': cards,
    });

final _user = AssistantMessage(id: 'u1', role: 'user', text: 'Тошкентга', createdAt: DateTime(2026, 12, 15, 10));

Future<void> _pumpChat(WidgetTester tester, _FakeService svc, {AssistantChatContext? initialContext}) async {
  tester.view.physicalSize = const Size(420 * 2, 1000 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: AssistantChatScreen(
      phone: '998901234567',
      service: svc,
      initialStatus: Future.value(svc.status),
      initialContext: initialContext,
    ),
  ));
  await tester.pump();
  await tester.enterText(find.byType(TextField), 'Тошкентга');
  await tester.pump();
  await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
  await tester.pump();
  await tester.pump();
}

/// Жавоб «ёзилиши» (typewriter) тугагунча.
Future<void> _finishReveal(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 30));
  }
  await tester.pump();
}

final _navKey = GlobalKey<NavigatorState>();

Future<NavigatorState> _pumpNav(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400 * 2, 800 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    navigatorKey: _navKey,
    builder: (context, child) =>
        MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
    home: const Scaffold(body: Text('home')),
  ));
  return _navKey.currentState!;
}

void main() {
  late AvaNavigatorApi origNav;
  late AvaActionExecutorApi origExec;
  late _FakeExec exec;

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    for (final w in const [FontWeight.w400, FontWeight.w500, FontWeight.w600, FontWeight.w700, FontWeight.w800]) {
      GoogleFonts.inter(fontWeight: w);
    }
    await GoogleFonts.pendingFonts();
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  setUp(() {
    origNav = AvaAgentRuntime.navigator;
    origExec = AvaAgentRuntime.executor;
    exec = _FakeExec();
    AvaAgentRuntime.navigator = _FakeNav();
    AvaAgentRuntime.executor = exec;
    GeoContext.resetForTest();
    GeoContext.homeOverride = () => const GeoArea(regionId: 'xorazm', districtId: 'gurlan');
  });

  tearDown(() {
    AvaAgentRuntime.navigator = origNav;
    AvaAgentRuntime.executor = origExec;
    GeoContext.resetForTest();
  });

  group('чат', () {
    testWidgets('сўровда тил ва контекст (экран модули/мавзуси + фаол туман)', (tester) async {
      final svc = _FakeService(_status());
      await _pumpChat(tester, svc,
          initialContext: const AssistantChatContext(module: 'supermarket', subject: 'g_rice'));
      expect(svc.sentLang, ['uz_Cyrl']);
      expect(svc.sentContext.single, {'module': 'supermarket', 'subject': 'g_rice', 'activeDistrictId': 'gurlan'});
    });

    testWidgets('бош экрандан (контекстсиз) — фақат фаол туман', (tester) async {
      final svc = _FakeService(_status());
      await _pumpChat(tester, svc);
      expect(svc.sentContext.single, {'activeDistrictId': 'gurlan'});
    });

    testWidgets('хабар ҳужжатидаги карточка жавоб остида; тугма → бажарувчи → cardResult бир марта', (tester) async {
      final svc = _FakeService(_status());
      await _pumpChat(tester, svc);
      svc.emit([_user, _assistant(cards: [_bookCard])]);
      await tester.pump();
      expect(find.byKey(const ValueKey('ava_card_k1')), findsNothing, reason: 'жавоб «ёзилаётганда» карточка йўқ');
      await _finishReveal(tester);
      expect(find.byKey(const ValueKey('ava_card_k1')), findsOneWidget);
      expect(find.text('240 000 currency_sum'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const ValueKey('ava_card_action_k1')));
      await tester.tap(find.byKey(const ValueKey('ava_card_action_k1')));
      await tester.pump();
      await tester.pump();
      expect(exec.runs.single.cardId, 'k1');
      expect(svc.cardResults, hasLength(1));
      final (ref, result, refId) = svc.cardResults.single;
      expect((ref.conversationId, ref.messageId, ref.cardId), ('c1', 'm2', 'k1'));
      expect(result, 'done');
      expect(refId, 'bk_1');
    });

    testWidgets('ҳужжатда карточка йўқ — жавобдаги (live) карточка кўрсатилади; матн (Markdown) жойида', (tester) async {
      final svc = _FakeService(_status(), replyCards: AvaCard.listFrom([_bookCard]));
      await _pumpChat(tester, svc);
      svc.emit([_user, _assistant()]);
      await tester.pump();
      await _finishReveal(tester);
      expect(find.byKey(const ValueKey('ava_card_k1')), findsOneWidget);
      expect(find.textContaining('Тайёр', findRichText: true), findsOneWidget);
    });
  });

  group('робот варақаси', () {
    Future<void> pumpSheet(WidgetTester tester, String module, AssistantStatus status) async {
      tester.view.physicalSize = const Size(400 * 2, 800 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: AvaQuickSheet(module: module, status: Future.value(status), animateRobot: false),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('агент ўчиқ — восита саволлари йўқ, одатдагилари ўзгармаган', (tester) async {
      await pumpSheet(tester, AvaBubbleModules.supermarket, _status());
      expect(find.byKey(const ValueKey('ava_quick_agent_q0')), findsNothing);
      expect(find.text('ava_q_sm_weekly'), findsNothing);
      expect(find.text('ava_q_plov_list'), findsOneWidget);
      expect(find.byKey(const ValueKey('ava_quick_q0')), findsOneWidget);
    });

    testWidgets('агент очиқ — восита саволлари олдин (Супермаркет: ҳафталик сават, буюртмам қаерда)', (tester) async {
      await pumpSheet(tester, AvaBubbleModules.supermarket, _status(agent: true));
      expect(find.text('ava_q_sm_weekly'), findsOneWidget);
      expect(find.text('ava_q_orders_where'), findsOneWidget);
      expect(find.text('ava_q_plov_list'), findsOneWidget, reason: 'одатдагилари ҳам қолади');
    });

    test('восита саволлари рўйхати: бош саҳифа сукути, бозорларда йўқ, калитлар такрорсиз', () {
      expect(avaAgentQuickQuestionsFor(AvaBubbleModules.wallet), ['ava_q_money_why']);
      expect(avaAgentQuickQuestionsFor(AvaBubbleModules.markets), isEmpty);
      expect(avaAgentQuickQuestionsFor('unknown'), avaAgentQuickQuestionsFor(AvaBubbleModules.home));
      for (final m in kAvaQuickQuestions.keys) {
        final all = [...avaAgentQuickQuestionsFor(m), ...avaQuickQuestionsFor(m)];
        expect(all.toSet().length, all.length, reason: m);
      }
    });

    testWidgets('савол танланса — чатга экран контексти (модул, мавзу, фаол туман) узатилади', (tester) async {
      final nav = await _pumpNav(tester);
      final svc = _FakeService(_status(agent: true));
      final pushed = <Widget>[];
      unawaited(openAvaBubbleAssistant(
        nav,
        module: AvaBubbleModules.supermarket,
        subject: 'g_rice',
        phone: () async => '998901234567',
        service: svc,
        push: (w) async => pushed.add(w),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ava_quick_agent_q0')));
      await tester.pumpAndSettle();
      final chat = pushed.single as AssistantChatScreen;
      expect(chat.initialPrompt, 'ava_q_sm_weekly');
      expect(chat.initialContext!.toPayload(),
          {'module': 'supermarket', 'subject': 'g_rice', 'activeDistrictId': 'gurlan'});
    });

    testWidgets('бош саҳифадан — модул юборилмайди (бир модулга тенг эмас), туман бор', (tester) async {
      final nav = await _pumpNav(tester);
      final pushed = <Widget>[];
      unawaited(openAvaBubbleAssistant(
        nav,
        module: AvaBubbleModules.home,
        phone: () async => '998901234567',
        service: _FakeService(_status()),
        push: (w) async => pushed.add(w),
      ));
      await tester.pumpAndSettle();
      // Эга 2026-12-23: тепада «AVA ёрдамчиси» блоки — чат кириши пастда, варақ сурилади.
      await tester.ensureVisible(find.byKey(const ValueKey('ava_quick_full')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ava_quick_full')));
      await tester.pumpAndSettle();
      expect((pushed.single as AssistantChatScreen).initialContext!.toPayload(), {'activeDistrictId': 'gurlan'});
    });
  });

  group('кириш нуқтаси (С5)', () {
    late List<MethodCall> externalCalls;

    setUp(() => externalCalls = []);

    void mockExternalApp(WidgetTester tester) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('uz.ava.gurlan/external_app'),
        (call) async {
          externalCalls.add(call);
          return true;
        },
      );
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('uz.ava.gurlan/external_app'), null));
    }

    testWidgets('рўйхатдан ўтган — танловсиз тўғридан AVA AI чат (ChatGPT иловаси текширилмайди)', (tester) async {
      mockExternalApp(tester);
      final nav = await _pumpNav(tester);
      final pushed = <Widget>[];
      unawaited(openAssistantEntry(nav.context, phone: '998901234567', push: (w) async => pushed.add(w)));
      await tester.pumpAndSettle();
      expect(pushed.single, isA<AssistantChatScreen>());
      expect((pushed.single as AssistantChatScreen).initialStatus, isNotNull);
      expect(find.byType(AssistantEntrySheet), findsNothing);
      expect(externalCalls, isEmpty);
    });

    testWidgets('рўйхатдан ўтмаган — тарифлар ва рўйхатдан ўтиш; ChatGPT иловаси қатори йўқ', (tester) async {
      mockExternalApp(tester);
      final nav = await _pumpNav(tester);
      final pushed = <Widget>[];
      unawaited(openAssistantEntry(nav.context, phone: '', push: (w) async => pushed.add(w)));
      await tester.pumpAndSettle();
      expect(find.byType(AssistantEntrySheet), findsOneWidget);
      expect(find.text('assistant_guest_register'), findsOneWidget);
      expect(find.text('home_module_chatgpt'), findsOneWidget, reason: 'сарлавҳа — плитка номи (энди «AVA AI»)');
      expect(find.text('assistant_choose_gpt_title'), findsNothing);
      expect(externalCalls, isEmpty);
      expect(pushed, isEmpty);
    });
  });
}
