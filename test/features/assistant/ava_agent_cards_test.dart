// AVA AI агент (эга 2026-12-15, B-босқич, шартнома v1): карточкалар модели, `assistantChat` сўрови, агент ҳолати,
// `assistantCardResult` (идемпотент, хатоси кўрсатилмайди) ва 5 та карточка виджети (очиш, солиштириш, тасдиқ,
// ҳолат, режа): тугмалар сохта навигатор/бажарувчини чақиради, натижа БИР марта кетади, бажарилган ёки муддати
// ўтганда тугма ўчиқ, номаълум нишон/амал яширилади.

import 'dart:async';

import 'package:ava_gurlan/features/assistant/agent/ava_agent_runtime.dart';
import 'package:ava_gurlan/features/assistant/agent/ava_ai_contract.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_chat_context.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_message.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_status.dart';
import 'package:ava_gurlan/features/assistant/services/assistant_service.dart';
import 'package:ava_gurlan/features/assistant/widgets/cards/ava_cards_view.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

class _FakeNav implements AvaNavigatorApi {
  final opened = <String>[];
  Set<String> cannot = {};

  @override
  bool canHandle(AvaTarget target) => !cannot.contains(target.id);

  @override
  Future<bool> open(BuildContext context, AvaTarget target) async {
    opened.add(target.id);
    return true;
  }
}

class _FakeExec implements AvaActionExecutorApi {
  final runs = <(AvaCardRef, AvaCardAction)>[];
  Set<String> cannot = {};
  AvaActionResult result = const AvaActionResult(ok: true, refId: 'ord_123');
  Completer<AvaActionResult>? pending;

  @override
  bool canHandle(AvaCardAction action) => !cannot.contains(action.id);

  @override
  Future<AvaActionResult> run(BuildContext context, AvaCardRef ref, AvaCardAction action) {
    runs.add((ref, action));
    return pending?.future ?? Future.value(result);
  }
}

class _Result {
  _Result(this.ref, this.result, this.refId, this.errorCode);
  final AvaCardRef ref;
  final String result;
  final String? refId;
  final String? errorCode;
}

final _results = <_Result>[];

Future<void> _onResult(AvaCardRef ref, String result, {String? refId, String? errorCode}) async =>
    _results.add(_Result(ref, result, refId, errorCode));

AvaCard _card(Map<String, dynamic> m) => AvaCard.fromMap(m)!;

Future<void> _pump(
  WidgetTester tester,
  List<AvaCard> cards, {
  DateTime Function()? now,
  Brightness brightness = Brightness.light,
  double textScale = 1,
}) async {
  tester.view.physicalSize = const Size(400 * 2, 1400 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(brightness: brightness),
    home: MediaQuery(
      data: MediaQueryData(size: const Size(400, 1400), textScaler: TextScaler.linear(textScale)),
      child: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: AvaCardsView(
            cards: cards,
            conversationId: 'c1',
            messageId: 'm2',
            onResult: _onResult,
            now: now,
          ),
        ),
      ),
    ),
  ));
  await tester.pump();
}

const _intercityOpen = {
  'id': 'c1',
  'type': 'open',
  'module': 'intercity',
  'title': 'Гурлан → Тошкент',
  'subtitle': 'Йўналиш тўлдирилган ҳолда очилади',
  'note': 'Ҳеч нарса банд қилинмайди',
  'target': {
    'id': 'intercity.search',
    'params': {'from': 'Гурлан', 'to': 'Тошкент'},
  },
};

Map<String, dynamic> _confirm({String action = 'intercity.book', String state = 'new', int? expiresAt}) => {
      'id': 'k1',
      'type': 'confirm',
      'module': 'supermarket',
      'title': 'FOOD City · буюртма',
      'lines': [
        {'label': 'Лазер гуруч 5 кг × 1', 'value': '62 000', 'amount': 62000},
        {'label': 'Етказиш', 'value': '8 000', 'amount': 8000},
      ],
      'total': {'amount': 70000, 'currency': 'UZS'},
      'action': {'id': action, 'payload': const {}, 'idemKey': 'ai_0123456789abcdef'},
      'target': {'id': 'supermarket.basket'},
      'state': state,
      if (expiresAt != null) 'expiresAt': expiresAt,
      'note': 'Пул фақат тасдиқдан кейин',
    };

void main() {
  late AvaNavigatorApi origNav;
  late AvaActionExecutorApi origExec;
  late _FakeNav nav;
  late _FakeExec exec;

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    for (final w in const [FontWeight.w400, FontWeight.w500, FontWeight.w600, FontWeight.w700, FontWeight.w800]) {
      GoogleFonts.inter(fontWeight: w);
    }
    await GoogleFonts.pendingFonts();
  });

  setUp(() {
    origNav = AvaAgentRuntime.navigator;
    origExec = AvaAgentRuntime.executor;
    nav = _FakeNav();
    exec = _FakeExec();
    AvaAgentRuntime.navigator = nav;
    AvaAgentRuntime.executor = exec;
    _results.clear();
  });

  tearDown(() {
    AvaAgentRuntime.navigator = origNav;
    AvaAgentRuntime.executor = origExec;
  });

  group('модел', () {
    test("хабар: карточкалар ўқилади, номаълум тур ва id'сиз карточка ташланади; эски хабар — бўш", () {
      final m = AssistantMessage.fromMap('m2', {
        'role': 'assistant',
        'text': 'Тайёр',
        'cardsVersion': 1,
        'cards': [
          _intercityOpen,
          {'id': 'x1', 'type': 'hologram', 'title': 'келажак тури'},
          {'type': 'open', 'title': 'id йўқ'},
          {
            'id': 's1',
            'type': 'status',
            'rows': [
              {'id': 'r1', 'title': 'FOOD City', 'subtitle': 'Йиғилмоқда', 'badge': 'warn', 'state': 'done',
                'target': {'id': 'order.supermarket', 'params': {'orderId': 'o1'}}},
            ],
            'state': 'failed',
            'refId': 'ord_1',
          },
        ],
      });
      expect(m.cards.map((c) => c.id), ['c1', 's1']);
      expect(m.cards.first.target!.param('to'), 'Тошкент');
      expect(m.cards.last.rows.single.state, 'done');
      expect(m.cards.last.rows.single.badge, 'warn');
      expect(m.cards.last.state, 'failed');
      expect(m.cards.last.refId, 'ord_1');
      expect(AssistantMessage.fromMap('u1', {'role': 'user', 'text': 'салом'}).cards, isEmpty);
      expect(AssistantMessage.fromMap('m3', {'cards': 'бузуқ'}).cards, isEmpty);
    });

    test('агент ҳолати: майдон йўқ (эски сервер) / бузуқ — ўчиқ; бор — ўқилади', () {
      expect(AssistantStatus.fromMap(const {}).agent.enabled, isFalse);
      expect(AssistantStatus.fromMap(const {}).agent.stage, 'off');
      expect(AssistantStatus.fromMap(const {'agent': 'on'}).agent.enabled, isFalse);
      final s = AssistantStatus.fromMap(const {
        'agent': {'enabled': true, 'stage': 'internal'},
      });
      expect(s.agent.enabled, isTrue);
      expect(s.agent.stage, 'internal');
      expect(s.copyWith(pro: true).agent.enabled, isTrue, reason: 'copyWith агентни йўқотмайди');
      expect(AssistantStatus.fromMap(const {'agent': {'enabled': 'yes'}}).agent.enabled, isFalse);
    });

    test('assistantChat сўрови: cardsVersion=1, тил (сукут uz_Cyrl), context бўш майдонсиз, мавзу ≤ 80', () {
      final p = AssistantService.chatPayload('  салом  ');
      expect(p, {'text': 'салом', 'cardsVersion': 1, 'lang': 'uz_Cyrl'});
      expect(AssistantService.chatPayload('a', lang: 'ru')['lang'], 'ru');
      expect(AssistantService.chatPayload('a', lang: 'en')['lang'], 'uz_Cyrl');
      expect(AssistantService.chatPayload('a', conversationId: '')['conversationId'], isNull);
      expect(
        AssistantService.chatPayload('a', context: const AssistantChatContext(module: ' ', subject: '')),
        isNot(contains('context')),
      );
      final ctx = AssistantService.chatPayload(
        'a',
        conversationId: 'c9',
        lang: 'uz_Latn',
        context: AssistantChatContext(module: 'supermarket', subject: 'g' * 120, activeDistrictId: 'gurlan'),
      );
      expect(ctx['conversationId'], 'c9');
      expect(ctx['lang'], 'uz_Latn');
      expect(ctx['context'], {'module': 'supermarket', 'subject': 'g' * 80, 'activeDistrictId': 'gurlan'});
    });

    test('assistantCardResult сўрови: rowId/refId/errorCode фақат бор ва тўғри бўлса', () {
      const ref = AvaCardRef(conversationId: 'c1', messageId: 'm2', cardId: 'k1');
      expect(AssistantService.cardResultPayload(ref, 'done', refId: 'ord_123'), {
        'conversationId': 'c1',
        'messageId': 'm2',
        'cardId': 'k1',
        'result': 'done',
        'refId': 'ord_123',
      });
      final bad = AssistantService.cardResultPayload(
        const AvaCardRef(conversationId: 'c1', messageId: 'm2', cardId: 'p1', rowId: 's2'),
        'failed',
        refId: 'ord/../1',
        errorCode: 'price_changed',
      );
      expect(bad['rowId'], 's2');
      expect(bad.containsKey('refId'), isFalse, reason: 'шартнома: [A-Za-z0-9_-]{1,64}');
      expect(bad['errorCode'], 'price_changed');
    });
  });

  group('cardResult (сервис)', () {
    test('бир хил натижа — бир марта; хато — ташланмайди ва кейин қайта уринилади', () async {
      final fns = _FakeFunctions();
      final svc = AssistantService(functions: fns, db: _FakeDb());
      const ref = AvaCardRef(conversationId: 'c1', messageId: 'm2', cardId: 'k1');
      fns.fail = true;
      await svc.cardResult(ref, 'done', refId: 'ord_1');
      expect(fns.calls, hasLength(1));
      fns.fail = false;
      await svc.cardResult(ref, 'done', refId: 'ord_1');
      await svc.cardResult(ref, 'done', refId: 'ord_1');
      expect(fns.calls, hasLength(2), reason: 'муваффақиятдан кейин такрор юборилмайди');
      expect(fns.calls.last.$1, 'assistantCardResult');
      expect(fns.calls.last.$2['result'], 'done');
      await svc.cardResult(const AvaCardRef(conversationId: 'c1', messageId: 'm2', cardId: 'k1', rowId: 'r1'), 'done');
      expect(fns.calls, hasLength(3), reason: 'бошқа қатор — алоҳида натижа');
    });
  });

  group('«Очиш» карточкаси', () {
    testWidgets('модул номи, сарлавҳа, изоҳ; «Очиш» — навигатор; натижа юборилмайди', (tester) async {
      await _pump(tester, [_card(_intercityOpen)]);
      expect(find.text('HOME_MODULE_INTERCITY'), findsOneWidget, reason: 'модул номи (бош экран ёрлиғи)');
      expect(find.text('Гурлан → Тошкент'), findsOneWidget);
      expect(find.text('Ҳеч нарса банд қилинмайди'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ava_card_target_c1')));
      await tester.pump();
      expect(nav.opened, ['intercity.search']);
      expect(exec.runs, isEmpty);
      expect(_results, isEmpty, reason: 'навигация натижа эмас');
    });

    testWidgets('номаълум нишон ёки навигатор билмайди — карточка яширилади (йиқилмайди)', (tester) async {
      await _pump(tester, [
        _card({..._intercityOpen, 'target': {'id': 'rocket.launch'}}),
      ]);
      expect(find.byKey(const ValueKey('ava_card_c1')), findsNothing);
      nav.cannot = {'intercity.search'};
      await _pump(tester, [_card(_intercityOpen)]);
      expect(find.byKey(const ValueKey('ava_card_c1')), findsNothing);
    });
  });

  group('«Тасдиқ» карточкаси', () {
    testWidgets('сатрлар бутун сўмда, «Жами … сўм»; «Тасдиқлайман» → бажарувчи → натижа БИР марта → ✓ ва «Кўриш»',
        (tester) async {
      exec.result = const AvaActionResult(
        ok: true,
        refId: 'ord_123',
        followUp: AvaTarget('order.supermarket', {'orderId': 'ord_123'}),
      );
      await _pump(tester, [_card(_confirm())]);
      expect(find.text('62 000'), findsOneWidget);
      expect(find.text('8 000'), findsOneWidget);
      expect(find.text('70 000 currency_sum'), findsOneWidget);
      expect(find.text('ava_card_confirm'), findsOneWidget, reason: 'call амали');
      expect(find.text('ava_card_open'), findsOneWidget, reason: 'нишон — иккинчи тугма');

      await tester.tap(find.byKey(const ValueKey('ava_card_action_k1')));
      await tester.pump();
      await tester.pump();
      expect(exec.runs, hasLength(1));
      final (ref, action) = exec.runs.single;
      expect((ref.conversationId, ref.messageId, ref.cardId, ref.rowId), ('c1', 'm2', 'k1', null));
      expect(action.idemKey, 'ai_0123456789abcdef');
      expect(_results, hasLength(1));
      expect(_results.single.result, 'done');
      expect(_results.single.refId, 'ord_123');
      expect(find.text('ava_card_done'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('ava_card_action_k1')));
      await tester.pump();
      expect(exec.runs, hasLength(1), reason: 'бажарилган — тугма ўчиқ');
      expect(_results, hasLength(1));

      await tester.tap(find.byKey(const ValueKey('ava_card_follow_up_k1')));
      await tester.pump();
      expect(nav.opened, ['order.supermarket'], reason: 'муваффақиятдан кейинги экран таклиф қилинади');
    });

    testWidgets('prefill амали — «Кўриш ва тасдиқлаш»', (tester) async {
      await _pump(tester, [_card(_confirm(action: 'sm.checkout'))]);
      expect(find.text('ava_card_prefill'), findsOneWidget);
      expect(find.text('ava_card_confirm'), findsNothing);
    });

    testWidgets('ишлаётганда иккинчи босиш йўқ; бекор қилинса — «cancelled» бир марта, тугма яна ёқиқ', (tester) async {
      exec.pending = Completer<AvaActionResult>();
      await _pump(tester, [_card(_confirm())]);
      await tester.tap(find.byKey(const ValueKey('ava_card_action_k1')));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ava_card_action_k1')));
      await tester.tap(find.byKey(const ValueKey('ava_card_target_k1')));
      await tester.pump();
      expect(exec.runs, hasLength(1), reason: 'иккинчи босиш эътиборсиз');
      expect(nav.opened, isEmpty, reason: 'ишлаётганда бошқа тугма ҳам ўчиқ');

      exec.pending!.complete(const AvaActionResult.cancelled());
      await tester.pump();
      await tester.pump();
      expect(_results.map((r) => r.result), ['cancelled']);
      expect(find.text('ava_card_cancelled'), findsOneWidget);

      exec.pending = null;
      await tester.tap(find.byKey(const ValueKey('ava_card_action_k1')));
      await tester.pump();
      await tester.pump();
      expect(exec.runs, hasLength(2), reason: 'бекор қилинган — қайта уриниш мумкин');
      expect(_results.map((r) => r.result), ['cancelled', 'done']);
    });

    testWidgets('бажарилмади — «failed» + хато коди; қайта уриниш мумкин', (tester) async {
      exec.result = const AvaActionResult(ok: false, errorCode: 'price_changed');
      await _pump(tester, [_card(_confirm())]);
      await tester.tap(find.byKey(const ValueKey('ava_card_action_k1')));
      await tester.pump();
      await tester.pump();
      expect(_results.single.result, 'failed');
      expect(_results.single.errorCode, 'price_changed');
      expect(find.text('ava_card_failed'), findsOneWidget);
      final btn = tester.widget<FilledButton>(
          find.descendant(of: find.byKey(const ValueKey('ava_card_action_k1')), matching: find.byType(FilledButton)));
      expect(btn.onPressed, isNotNull);
    });

    testWidgets('хабар ҳужжатида done — тугмалар ўчиқ, ✓ кўринади', (tester) async {
      await _pump(tester, [_card(_confirm(state: 'done'))]);
      expect(find.text('ava_card_done'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ava_card_action_k1')));
      await tester.tap(find.byKey(const ValueKey('ava_card_target_k1')));
      await tester.pump();
      expect(exec.runs, isEmpty);
      expect(nav.opened, isEmpty);
      expect(_results, isEmpty);
    });

    testWidgets('муддати ўтган (expiresAt) — тугмалар ўчиқ, «Муддати ўтди»', (tester) async {
      final now = DateTime(2026, 12, 15, 12);
      await _pump(
        tester,
        [_card(_confirm(expiresAt: now.subtract(const Duration(minutes: 1)).millisecondsSinceEpoch))],
        now: () => now,
      );
      expect(find.text('ava_card_expired'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ava_card_action_k1')));
      await tester.pump();
      expect(exec.runs, isEmpty);

      await _pump(
        tester,
        [_card(_confirm(expiresAt: now.add(const Duration(minutes: 5)).millisecondsSinceEpoch))],
        now: () => now,
      );
      expect(find.text('ava_card_expired'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('ava_card_action_k1')));
      await tester.pump();
      await tester.pump();
      expect(exec.runs, hasLength(1), reason: 'муддати ўтмаган — ишлайди');
    });

    testWidgets('бажарувчи билмайдиган амал — амал тугмаси йўқ, «Очиш» қолади', (tester) async {
      exec.cannot = {'intercity.book'};
      await _pump(tester, [_card(_confirm())]);
      expect(find.byKey(const ValueKey('ava_card_action_k1')), findsNothing);
      expect(find.byKey(const ValueKey('ava_card_target_k1')), findsOneWidget);
    });

    testWidgets('қоронғи режим ва катта шрифт (×2) — хатосиз чизилади', (tester) async {
      await _pump(tester, [_card(_confirm())], brightness: Brightness.dark, textScale: 2);
      expect(tester.takeException(), isNull);
      expect(find.text('70 000 currency_sum'), findsOneWidget);
    });
  });

  group('«Солиштириш» карточкаси', () {
    final compare = {
      'id': 'p1',
      'type': 'compare',
      'title': 'Гуруч 5 кг',
      'rows': [
        {'id': 'r1', 'title': 'FOOD City', 'subtitle': 'Лазер, 5 кг', 'value': '62 000 + 8 000', 'amount': 70000,
          'badge': 'best', 'target': {'id': 'food_city.home'}},
        {'id': 'r2', 'title': 'Бозорлар', 'subtitle': 'Девзира, 5 кг', 'amount': 85000,
          'target': {'id': 'market.home', 'params': {'marketId': 'farm_market'}}},
        {'id': 'r3', 'title': 'Улгуржи', 'value': '5 кг йўқ'},
        {'id': 'r4', 'title': 'Яширин', 'amount': 1, 'target': {'id': 'unknown.screen'}},
      ],
      'action': {'id': 'sm.checkout', 'idemKey': 'ai_00000000000000aa'},
      'note': 'Нарх — сотувчиларнинг жорий нархи',
    };

    testWidgets('қаторлар: сумма + изоҳ, номаълум нишонли қатор яширилган, сони ёзувда; қатор босилади', (tester) async {
      await _pump(tester, [_card(compare)]);
      expect(find.text('70 000'), findsOneWidget);
      expect(find.text('62 000 + 8 000'), findsOneWidget);
      expect(find.text('85 000'), findsOneWidget);
      expect(find.text('5 кг йўқ'), findsOneWidget, reason: 'тугмасиз қатор — маълумот');
      expect(find.text('Яширин'), findsNothing);
      expect(find.text('AVA_CARD_COMPARE'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ava_card_row_target_p1_r2')));
      await tester.pump();
      expect(nav.opened, ['market.home']);
      await tester.tap(find.byKey(const ValueKey('ava_card_action_p1')));
      await tester.pump();
      await tester.pump();
      expect(exec.runs.single.$2.id, 'sm.checkout');
      expect(_results.single.ref.rowId, isNull);
    });
  });

  group('«Ҳолат» карточкаси', () {
    testWidgets('ҳар буюртма — нуқта, ҳолат матни ва «Очиш»; номаълум амалли қатор яширилган', (tester) async {
      await _pump(tester, [
        _card({
          'id': 's1',
          'type': 'status',
          'title': 'Фаол буюртмалар',
          'rows': [
            {'id': 'a', 'title': 'Маҳаллий такси', 'subtitle': 'Ҳайдовчи қабул қилди', 'badge': 'info',
              'target': {'id': 'order.local_taxi', 'params': {'tripId': 't1'}}},
            {'id': 'b', 'title': 'FOOD City', 'subtitle': 'Йиғилмоқда', 'badge': 'warn',
              'target': {'id': 'order.supermarket', 'params': {'orderId': 'o1'}},
              'action': {'id': 'order.cancel', 'idemKey': 'ai_00000000000000bb'}},
            {'id': 'c', 'title': 'Номаълум', 'action': {'id': 'wallet.withdraw'}},
          ],
          'note': 'Фақат сизнинг буюртмаларингиз',
        }),
      ]);
      expect(find.text('AVA_CARD_STATUS'), findsOneWidget);
      expect(find.text('Ҳайдовчи қабул қилди'), findsOneWidget);
      expect(find.text('Номаълум'), findsNothing, reason: 'рўйхатда йўқ амал — қатор кўрсатилмайди');
      await tester.tap(find.byKey(const ValueKey('ava_card_row_target_s1_a')));
      await tester.pump();
      expect(nav.opened, ['order.local_taxi']);

      await tester.tap(find.byKey(const ValueKey('ava_card_row_action_s1_b')));
      await tester.pump();
      await tester.pump();
      expect(exec.runs.single.$1.rowId, 'b');
      expect(_results.single.ref.rowId, 'b');
      expect(find.byKey(const ValueKey('ava_card_state_s1_b_done')), findsOneWidget);
    });
  });

  group('«Режа» карточкаси', () {
    testWidgets('рақамли қадамлар, чип, ҳар қадам ўз тугмаси; бажарилган қадам ўчиқ', (tester) async {
      await _pump(tester, [
        _card({
          'id': 'pl',
          'type': 'plan',
          'title': 'Шанба',
          'rows': [
            {'id': 's1', 'title': 'Совға сават', 'subtitle': '«Туғилган кун» тўплами', 'amount': 180000,
              'value': 'Тайёр', 'badge': 'ok', 'state': 'done',
              'action': {'id': 'holiday.checkout', 'idemKey': 'ai_00000000000000c1'}},
            {'id': 's2', 'title': 'Ресторанда стол', 'subtitle': '19:00 · 6 киши', 'value': 'Тасдиқ кутмоқда',
              'badge': 'warn', 'action': {'id': 'restaurant.book', 'idemKey': 'ai_00000000000000c2'}},
            {'id': 's3', 'title': 'Такси', 'value': 'Ўзингиз чақирасиз', 'badge': 'gray',
              'target': {'id': 'local_taxi.home'}},
          ],
        }),
      ]);
      expect(find.text('AVA_CARD_PLAN'), findsOneWidget);
      expect(find.text('Тасдиқ кутмоқда'), findsOneWidget);
      expect(find.textContaining('180 000 currency_sum'), findsOneWidget);
      expect(find.text('2'), findsOneWidget, reason: 'қадам рақами');

      await tester.tap(find.byKey(const ValueKey('ava_card_row_action_pl_s1')));
      await tester.pump();
      expect(exec.runs, isEmpty, reason: 's1 серверда бажарилган');

      await tester.tap(find.byKey(const ValueKey('ava_card_row_action_pl_s2')));
      await tester.pump();
      await tester.pump();
      expect(exec.runs.single.$1.rowId, 's2');
      expect(exec.runs.single.$2.id, 'restaurant.book');
      expect(_results.single.ref.rowId, 's2');

      await tester.tap(find.byKey(const ValueKey('ava_card_row_target_pl_s3')));
      await tester.pump();
      expect(nav.opened, ['local_taxi.home']);
    });
  });
}

/// `assistantCardResult` учун сохта Cloud Functions (тармоқсиз).
class _FakeFunctions implements FirebaseFunctions {
  final calls = <(String, Map<String, dynamic>)>[];
  bool fail = false;

  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) => _FakeCallable(this, name);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

class _FakeCallable implements HttpsCallable {
  _FakeCallable(this.fns, this.name);
  final _FakeFunctions fns;
  final String name;

  @override
  Future<HttpsCallableResult<T>> call<T>([dynamic parameters]) async {
    fns.calls.add((name, Map<String, dynamic>.from(parameters as Map)));
    if (fns.fail) throw FirebaseFunctionsException(message: 'unavailable', code: 'unavailable');
    return _FakeResult<T>({'ok': true, 'state': 'done'} as T);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

class _FakeResult<T> implements HttpsCallableResult<T> {
  _FakeResult(this.data);

  @override
  final T data;
}

class _FakeDb implements FirebaseFirestore {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}
