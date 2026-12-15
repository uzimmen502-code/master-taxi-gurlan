// AVA AI (аудит 12-07, V3): `assistantGetStatus` БИР МАРТА (варақа ва чат бўлишади); ҳолат юкланаётганда
// ТЎЛАГАН фойдаланувчига «Plus – 25 000 сўм · Тўлаш» кўрсатилмайди — «Юкланмоқда…».

import 'dart:async';

import 'package:ava_gurlan/features/assistant/assistant_entry.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_chat_context.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_conversation.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_message.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_status.dart';
import 'package:ava_gurlan/features/assistant/screens/assistant_chat_screen.dart';
import 'package:ava_gurlan/features/assistant/services/assistant_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

class _FakeService implements AssistantService {
  _FakeService([this.status]);
  AssistantStatus? status;
  int statusCalls = 0;
  int messageStreams = 0;
  int conversationStreams = 0;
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
          {String? conversationId, String? lang, AssistantChatContext? context}) async =>
      AssistantReply(
        reply: 'Салом, қандай ёрдам керак?',
        messageId: 'm2',
        conversationId: 'c1',
        status: status!,
      );

  @override
  Stream<List<AssistantMessage>> watchMessages(String uid, String conversationId, {int limit = 400}) {
    messageStreams++;
    return _messages.stream;
  }

  @override
  Stream<AssistantConversation?> watchConversation(String uid, String conversationId) {
    conversationStreams++;
    return const Stream.empty();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

AssistantStatus _status({required bool pro}) => AssistantStatus.fromMap({
      'pro': pro,
      if (pro) 'paidUntil': DateTime(2026, 12, 15).millisecondsSinceEpoch,
      'dailyLimit': 10,
      'packages': [
        {'id': 'd10', 'days': 10, 'price': 25000},
      ],
    });

Future<void> _pumpSheet(WidgetTester tester, Widget sheet) async {
  tester.view.physicalSize = const Size(420 * 2, 1200 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: Align(alignment: Alignment.bottomCenter, child: sheet))));
}

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    // Flutter 3.50: GoogleFonts шрифтни биринчи ишлатилганда асинхрон юклайди; «шрифт ўзгарди» хабари тест охирида
    // келиб, ёпилмаган кадр қолдирарди («An animation is still running…»). Иловага бириктирилган Inter вазнлари
    // тестлардан олдин бир марта юкланади (экранлар шу вазнларни ишлатади).
    for (final w in const [FontWeight.w400, FontWeight.w500, FontWeight.w600, FontWeight.w700, FontWeight.w800]) {
      GoogleFonts.inter(fontWeight: w);
    }
    await GoogleFonts.pendingFonts();
  });

  group('AssistantEntrySheet — ҳолат юкланаётганда тўлов таклифи йўқ', () {
    testWidgets('юкланяпти: «Юкланмоқда…», «Тўлаш» ва тариф матни ЙЎҚ; тўлаган — «фаол», тугмасиз', (tester) async {
      final pending = Completer<AssistantStatus?>();
      final svc = _FakeService();
      await _pumpSheet(
        tester,
        AssistantEntrySheet(registered: true, status: pending.future, service: svc),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('assistant_entry_status_loading')), findsOneWidget);
      expect(find.byKey(const ValueKey('assistant_entry_pay')), findsNothing);
      expect(find.byKey(const ValueKey('assistant_entry_plan_text')), findsNothing,
          reason: 'нарх («25 000 сўм») ҳолат маълум бўлгунча кўрсатилмайди');

      pending.complete(_status(pro: true));
      await tester.pump();
      expect(find.byKey(const ValueKey('assistant_entry_status_loading')), findsNothing);
      expect(find.byKey(const ValueKey('assistant_entry_pay')), findsNothing, reason: 'тўлаган — «Тўлаш» йўқ');
      expect(find.text('assistant_active'), findsOneWidget);
      expect(svc.statusCalls, 0, reason: 'варақа кириш нуқтасининг натижасини ишлатади — ўзи чақирмайди');
    });

    testWidgets('тўламаган — ҳолат келгач «Тўлаш» чиқади', (tester) async {
      final pending = Completer<AssistantStatus?>();
      await _pumpSheet(
        tester,
        AssistantEntrySheet(registered: true, status: pending.future, service: _FakeService()),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('assistant_entry_pay')), findsNothing);
      pending.complete(_status(pro: false));
      await tester.pump();
      expect(find.byKey(const ValueKey('assistant_entry_pay')), findsOneWidget);
      expect(find.byKey(const ValueKey('assistant_entry_plan_text')), findsOneWidget);
    });

    testWidgets('ҳолат олинмади (хато) — тариф қатори ва «Тўлаш» йўқ (тўлаганга янглиш таклиф чиқмайди)', (tester) async {
      await _pumpSheet(
        tester,
        AssistantEntrySheet(
            registered: true, status: Future.value(null), service: _FakeService()),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('assistant_entry_status_loading')), findsNothing);
      expect(find.byKey(const ValueKey('assistant_entry_pay')), findsNothing);
      expect(find.byKey(const ValueKey('assistant_entry_plan_text')), findsNothing);
    });

    testWidgets('рўйхатдан ўтмаган — ҳолат сўралмайди, тариф матни (маълумот) бор, «Тўлаш» йўқ', (tester) async {
      final svc = _FakeService(_status(pro: false));
      await _pumpSheet(tester, AssistantEntrySheet(registered: false, service: svc));
      await tester.pump();
      expect(svc.statusCalls, 0);
      expect(find.byKey(const ValueKey('assistant_entry_status_loading')), findsNothing);
      expect(find.byKey(const ValueKey('assistant_entry_plan_text')), findsOneWidget);
      expect(find.byKey(const ValueKey('assistant_entry_pay')), findsNothing);
    });

    testWidgets('кириш нуқтаси натижа бермаса (null future эмас) — варақа ўзи БИР марта сўрайди', (tester) async {
      final svc = _FakeService(_status(pro: false));
      await _pumpSheet(tester, AssistantEntrySheet(registered: true, service: svc));
      await tester.pump();
      await tester.pump();
      expect(svc.statusCalls, 1);
      expect(find.byKey(const ValueKey('assistant_entry_pay')), findsOneWidget);
    });
  });

  group('AssistantChatScreen — ҳолат иккинчи марта сўралмайди', () {
    Future<void> pumpChat(WidgetTester tester, Widget screen) async {
      tester.view.physicalSize = const Size(420 * 2, 900 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: screen));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('initialStatus берилса — getStatus чақирилмайди, ҳолат кўрсатилади', (tester) async {
      final svc = _FakeService(_status(pro: false));
      await pumpChat(
        tester,
        AssistantChatScreen(phone: '998901234567', service: svc, initialStatus: Future.value(_status(pro: false))),
      );
      expect(svc.statusCalls, 0);
      expect(find.text('assistant_pro_button'), findsOneWidget, reason: 'тўламаган — Plus тугмаси (ҳолат келди)');
    });

    testWidgets('initialStatus хато (null) — экран БИР марта қайта сўрайди', (tester) async {
      final svc = _FakeService(_status(pro: true));
      await pumpChat(
        tester,
        AssistantChatScreen(phone: '998901234567', service: svc, initialStatus: Future.value(null)),
      );
      expect(svc.statusCalls, 1);
      expect(find.text('assistant_pro_button'), findsNothing, reason: 'тўлаган — Plus тугмаси йўқ');
    });

    testWidgets('initialStatus йўқ (эски йўл) — бир марта сўрайди', (tester) async {
      final svc = _FakeService(_status(pro: false));
      await pumpChat(tester, AssistantChatScreen(phone: '998901234567', service: svc));
      expect(svc.statusCalls, 1);
    });

    testWidgets('REGRESSION: ҳар ҳарф ва typewriter қадамида хабарлар listener\'и ҚАЙТА ОЧИЛМАЙДИ', (tester) async {
      final svc = _FakeService(_status(pro: true));
      await pumpChat(
        tester,
        AssistantChatScreen(phone: '998901234567', service: svc, initialStatus: Future.value(_status(pro: true))),
      );
      await tester.enterText(find.byType(TextField), 'Салом');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pump();
      await tester.pump();
      expect(svc.messageStreams, 1, reason: 'суҳбат очилди — битта listener');
      // Typewriter (~30 мс қадам) ва ёзиш — экран кўп марта қайта чизилади.
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 30));
      }
      await tester.enterText(find.byType(TextField), 'Яна савол');
      await tester.pump();
      expect(svc.messageStreams, 1, reason: 'аввал ҳар қайта чизишда янги Firestore listener очиларди');
      expect(svc.conversationStreams, lessThanOrEqualTo(1), reason: 'сарлавҳа — битта ҳужжат, 300 та рўйхат эмас');
    });
  });
}
