// Тезлик аудити 2-тўлқин (эга 2026-12-15), 5-банд — AI ёрдамчи чати: «ёзилаётгандек» эффект ҳар 30 мс да
// БУТУН экранни қайта қурарди; эски суҳбат 400 та хабар билан очиларди. Энди эффект ўз виджетида; хабарлар
// 50 тадан, «Олдинги хабарлар» ойнани бир бетга кенгайтиради ва экранни пастга сакратмайди.

import 'dart:async';

import 'package:ava_gurlan/features/assistant/models/assistant_chat_context.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_conversation.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_message.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_status.dart';
import 'package:ava_gurlan/features/assistant/screens/assistant_chat_screen.dart';
import 'package:ava_gurlan/features/assistant/services/assistant_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

const _reply = 'Салом! Бугун об-ҳаво яхши, ёмғир кутилмайди. Яна савол бўлса — ёзинг.';

class _FakeService implements AssistantService {
  _FakeService(this.status);
  final AssistantStatus status;
  final limits = <int>[];
  final _messages = StreamController<List<AssistantMessage>>.broadcast();

  void emit(List<AssistantMessage> list) => _messages.add(list);

  @override
  Future<AssistantReply> send(String text,
          {String? conversationId, String? lang, AssistantChatContext? context}) async =>
      AssistantReply(reply: _reply, messageId: 'm2', conversationId: 'c1', status: status);

  @override
  Stream<List<AssistantMessage>> watchMessages(String uid, String conversationId, {int limit = 50}) {
    limits.add(limit);
    return _messages.stream;
  }

  @override
  Stream<AssistantConversation?> watchConversation(String uid, String conversationId) => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

AssistantStatus _pro() => AssistantStatus.fromMap({
      'pro': true,
      'paidUntil': DateTime(2026, 12, 31).millisecondsSinceEpoch,
      'dailyLimit': 10,
      'packages': const [],
    });

AssistantMessage _msg(String id, String role, String text, int minute) =>
    AssistantMessage(id: id, role: role, text: text, createdAt: DateTime(2026, 12, 15, 10, minute));

Future<_FakeService> _openAndSend(WidgetTester tester) async {
  tester.view.physicalSize = const Size(420 * 2, 900 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final svc = _FakeService(_pro());
  await tester.pumpWidget(MaterialApp(
    home: AssistantChatScreen(phone: '998901234567', service: svc, initialStatus: Future.value(_pro())),
  ));
  await tester.pump();
  await tester.enterText(find.byType(TextField), 'Об-ҳаво қандай?');
  await tester.pump();
  await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
  await tester.pump();
  await tester.pump();
  return svc;
}

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    for (final w in const [FontWeight.w400, FontWeight.w500, FontWeight.w600, FontWeight.w700, FontWeight.w800]) {
      GoogleFonts.inter(fontWeight: w);
    }
    await GoogleFonts.pendingFonts();
  });

  test('бет ҳажми — 50 (аввал 400)', () {
    expect(AssistantService.messagesPageSize, 50);
  });

  testWidgets('ёзиш эффекти бутун экранни қайта қурмайди — фақат битта хабар', (tester) async {
    var screenBuilds = 0;
    var typewriterBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is AssistantChatScreen) screenBuilds++;
      if (element.widget.runtimeType.toString() == '_TypewriterMessage') typewriterBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    final svc = await _openAndSend(tester);
    expect(svc.limits, [50], reason: 'суҳбат 50 та хабар билан очилади');

    svc.emit([_msg('u1', 'user', 'Об-ҳаво қандай?', 0), _msg('m2', 'assistant', _reply, 1)]);
    await tester.pump();
    final screenBefore = screenBuilds;
    final typewriterBefore = typewriterBuilds;

    // Эффект: ~70 белги, қадам 1 → ~70 та 30 мс лик тиқ.
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(typewriterBuilds - typewriterBefore, greaterThanOrEqualTo(30), reason: 'эффект давом этмоқда');
    expect(screenBuilds - screenBefore, 0, reason: 'аввал ҳар 30 мс да бутун экран қайта қуриларди');

    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pump();
    expect(screenBuilds - screenBefore, lessThanOrEqualTo(2), reason: 'фақат эффект тугагач бир марта');
    expect(find.textContaining('ёмғир кутилмайди', findRichText: true), findsOneWidget);
    expect(svc.limits, [50], reason: 'listener қайта очилмади');
  });

  testWidgets('«Олдинги хабарлар»: ойна 50 → 100, экран пастга сакрамайди', (tester) async {
    final svc = await _openAndSend(tester);
    final page = [
      for (var i = 0; i < 48; i++) _msg('h$i', i.isEven ? 'user' : 'assistant', 'Хабар $i', i),
      _msg('u1', 'user', 'Об-ҳаво қандай?', 50),
      _msg('m2', 'assistant', _reply, 51),
    ];
    svc.emit(page);
    await tester.pump();
    // Ёзиш эффекти тугайди, кейин охирги хабарга сурилади.
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pumpAndSettle();

    final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
    final position = tester.state<ScrollableState>(list).position;
    expect(position.pixels, closeTo(position.maxScrollExtent, 1), reason: 'жавоб очилгач — суҳбат охирида');
    expect(find.textContaining('ёмғир кутилмайди', findRichText: true), findsOneWidget);
    final older = find.byKey(const ValueKey('assistant_load_older'));
    await tester.scrollUntilVisible(older, -500, scrollable: list);
    await tester.pumpAndSettle();
    final atTop = position.pixels;

    await tester.tap(older);
    await tester.pump();
    expect(svc.limits, [50, 100]);

    svc.emit([
      for (var i = 0; i < 50; i++) _msg('o$i', 'user', 'Эски $i', i),
      ...page,
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(position.pixels, atTop, reason: 'эски хабарлар юклангач экран пастга сакрамайди');
    expect(find.text('Эски 0'), findsOneWidget);
  });
}
