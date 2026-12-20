// Робот варақаси AI'сиз (эга 2026-12-17): 5 тугма — «Буюртмаларим», «Пулим нимага ечилди», «Бугун нима арзон»,
// «Бугун AVA'да», «Иловани таништир»; ҳар бири мавжуд экранни очади, AI модели чақирилмайди. Эркин савол-жавоб
// (саволлар, ёзиш майдони, «Тўлиқ чат») — фақат сервер калити `settings/assistant.enabled` ёқиқ бўлса (чат коди
// ўша калит ортида ухлаб туради).
import 'dart:async';
import 'dart:io';

import 'package:ava_gurlan/features/assistant/agent/ava_agent_runtime.dart';
import 'package:ava_gurlan/features/assistant/agent/ava_ai_contract.dart';
import 'package:ava_gurlan/features/assistant/assistant_entry.dart' show AssistantChatGate;
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart' show AvaBubbleModules;
import 'package:ava_gurlan/features/assistant/floating/ava_quick_sheet.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_status.dart';
import 'package:ava_gurlan/features/assistant/screens/assistant_chat_screen.dart';
import 'package:ava_gurlan/features/assistant/screens/price_search_screen.dart';
import 'package:ava_gurlan/features/assistant/services/assistant_service.dart';
import 'package:ava_gurlan/features/assistant/tour/ava_tour_model.dart' show AvaTourHub;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../restaurants/restaurants_l10n_harness.dart' show loadLang;

AssistantStatus _status({bool? enabled}) => AssistantStatus.fromMap({
      if (enabled != null) 'enabled': enabled,
      'pro': false,
      'dailyLimit': 10,
      'usedToday': 0,
      'packages': const [],
    });

class _Svc implements AssistantService {
  _Svc(this.status);
  final AssistantStatus? status;
  int calls = 0;

  @override
  Future<AssistantStatus> getStatus() async {
    calls++;
    final s = status;
    if (s == null) throw Exception('unavailable');
    return s;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

class _Nav implements AvaNavigatorApi {
  final opened = <String>[];

  @override
  bool canHandle(AvaTarget target) => true;

  @override
  Future<bool> open(BuildContext context, AvaTarget target) async {
    opened.add(target.id);
    return true;
  }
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
  group('тугмалар ва AI кириши', () {
    test('тартиб — тур ⑦ матнидагидек; калитлар 3 тилда (батч 153: «Ҳудудингиздаги янгиликлар» биринчи, '
        '«AVA\'да мени имкониятларим», «Бугун нима арзон» йўқ)', () {
      expect(AvaRobotButton.values, [
        AvaRobotButton.news,
        AvaRobotButton.orders,
        AvaRobotButton.money,
        AvaRobotButton.where,
        AvaRobotButton.today,
        AvaRobotButton.tour,
      ]);
      final cyr = loadLang('uz_Cyrl');
      expect([for (final b in AvaRobotButton.values) cyr[kAvaRobotButtonKeys[b]]], [
        'Ҳудудингиздаги янгиликлар',
        'Буюртмаларим',
        'Пулим нимага ечилди',
        'Қаердан олсам арзон?',
        "AVA'да мени имкониятларим",
        'Иловани таништир',
      ]);
      for (final (l, news, today) in [
        ('uz_Cyrl', 'Ҳудудингиздаги янгиликлар', "AVA'да мени имкониятларим"),
        ('uz_Latn', 'Hududingizdagi yangiliklar', "AVA'da meni imkoniyatlarim"),
        ('ru', 'Новое в вашем районе', 'Мои возможности в AVA'),
      ]) {
        final m = loadLang(l);
        expect(m[kAvaRobotButtonKeys[AvaRobotButton.news]], news, reason: '$l: тугма = дайжест бўлими сарлавҳаси');
        expect(m['robot_btn_today'], today, reason: l);
        expect(m['robot_btn_cheap'], isNull, reason: '$l: эски тугма калити олиб ташланди');
        expect(m.values.any((v) => v.contains('«Бугун нима арзон»') || v.contains('«Bugun nima arzon»') ||
            v.contains('«Что сегодня дешевле»')), isFalse, reason: '$l: йўқ тугмага ҳавола қолмасин');
      }
      // Нарх қидируви экрани сарлавҳаси — тугма номи билан бир хил (учала тилда).
      for (final (l, want) in [('uz_Cyrl', 'Қаердан олсам арзон?'), ('uz_Latn', 'Qayerdan olsam arzon?'), ('ru', 'Где купить дешевле?')]) {
        final m = loadLang(l);
        expect(m['robot_btn_where'], want, reason: l);
        expect(m['ps_title'], want, reason: '$l: ps_title');
      }
      for (final l in ['uz_Latn', 'ru']) {
        final m = loadLang(l);
        for (final k in [...kAvaRobotButtonKeys.values, 'robot_sheet_sub']) {
          expect(m[k]?.trim().isNotEmpty, isTrue, reason: '$l: $k');
        }
      }
    });

    test('AI фақат сервер калити ёқиқ бўлса: ўчиқ / ҳолат йўқ — яширин', () {
      expect(avaQuickAiVisible(null), isFalse);
      expect(avaQuickAiVisible(_status(enabled: false)), isFalse);
      expect(avaQuickAiVisible(_status(enabled: true)), isTrue);
      expect(avaQuickAiVisible(_status()), isTrue, reason: 'эски сервер (майдон йўқ) — аввалгидек ёқиқ');
    });

    for (final (label, status) in [('калит ўчиқ', _status(enabled: false)), ('ҳолат олинмади', null)]) {
      testWidgets('$label — 6 тугма бор («Қаердан олсам арзон?» ҳам); саволлар, ёзиш майдони, «Тўлиқ чат» ЙЎҚ',
          (tester) async {
        final nav = await _pumpNav(tester);
        final svc = _Svc(status);
        final pushed = <Widget>[];
        unawaited(openAvaBubbleAssistant(nav,
            module: AvaBubbleModules.supermarket,
            phone: () async => '998901234567',
            service: svc,
            push: (w) async => pushed.add(w)));
        await tester.pumpAndSettle();
        for (final b in AvaRobotButton.values) {
          expect(find.byKey(ValueKey('ava_robot_btn_${b.name}')), findsOneWidget, reason: b.name);
        }
        expect(AvaRobotButton.values, hasLength(6));
        expect(find.text('robot_btn_where'), findsOneWidget, reason: 'чат калити ўчиқ — нарх қидируви тугмаси бор');
        expect(find.text('robot_sheet_sub'), findsOneWidget);
        for (final k in ['ava_quick_ai', 'ava_quick_q0', 'ava_quick_agent_q0', 'ava_quick_input', 'ava_quick_full']) {
          expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
        }
        expect(svc.calls, 1, reason: 'ҳолат бир марта сўралади (AI калити учун)');
        expect(pushed, isEmpty);
      });
    }

    testWidgets('калит ёқиқ — тугмалар остида AI саволлари ҳам (ухлаб турган чат йўли ишлайди)', (tester) async {
      final nav = await _pumpNav(tester);
      final pushed = <Widget>[];
      unawaited(openAvaBubbleAssistant(nav,
          module: AvaBubbleModules.home,
          phone: () async => '998901234567',
          service: _Svc(_status(enabled: true)),
          push: (w) async => pushed.add(w)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ava_robot_buttons')), findsOneWidget);
      expect(find.byKey(const ValueKey('ava_quick_input')), findsOneWidget);
      expect(find.text('ava_bubble_sub'), findsOneWidget);
      final buttonsY = tester.getTopLeft(find.byKey(const ValueKey('ava_robot_btn_tour'))).dy;
      expect(tester.getTopLeft(find.byKey(const ValueKey('ava_quick_q0'))).dy, greaterThan(buttonsY));
      await tester.tap(find.byKey(const ValueKey('ava_quick_q0')));
      await tester.pumpAndSettle();
      expect(pushed.single, isA<AssistantChatScreen>());
    });
  });

  // Эга 2026-12-17: «учала жойда ҳам номлари бир хил бўлсин» — робот варақасидаги чат кириши, «＋» банди ва «chatgpt»
  // плиткаси — «AVA AI» (бир калит); варақа сарлавҳаси ҳам «AVA AI» (тур ⑦ «AVA AI — мен доим шу ердаман»).
  // Меҳмонга ҳам кўринади (калит ёқиқ бўлса), босилса — рўйхатдан ўтиш варақаси, чат эмас.
  group('«AVA AI» номи ва меҳмон (эга 2026-12-17)', () {
    test('3 тилда: кириш номи (home_module_chatgpt) ва варақа сарлавҳаси (ava_bubble_title) — «AVA AI»', () {
      for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = loadLang(l);
        expect(m['home_module_chatgpt'], 'AVA AI', reason: '$l: «＋», плитка ва робот варақаси кириши');
        expect(m['ava_bubble_title'], 'AVA AI', reason: '$l: робот варақаси сарлавҳаси');
        expect(m['tour_ai_title'], startsWith('AVA AI — '), reason: '$l: тур ⑦ (v2)');
      }
    });

    testWidgets('рўйхатдан ўтган, калит ёқиқ: сарлавҳа ва чат кириши — «AVA AI» калитлари; босилса — чат', (tester) async {
      final nav = await _pumpNav(tester);
      final pushed = <Widget>[];
      unawaited(openAvaBubbleAssistant(nav,
          module: AvaBubbleModules.home,
          phone: () async => '998901234567',
          service: _Svc(_status(enabled: true)),
          push: (w) async => pushed.add(w)));
      await tester.pumpAndSettle();
      expect(find.text('ava_bubble_title'), findsOneWidget);
      final entry = find.byKey(const ValueKey('ava_quick_full'));
      expect(find.descendant(of: entry, matching: find.text('home_module_chatgpt')), findsOneWidget);
      expect(find.text('ava_bubble_full_chat'), findsNothing, reason: '«Тўлиқ чат» эмас');
      await tester.dragUntilVisible(entry, find.byType(SingleChildScrollView).last, const Offset(0, -200));
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(pushed.single, isA<AssistantChatScreen>(), reason: 'хулқ ўзгармади');
    });

    testWidgets('меҳмон, калит ёқиқ: 6 тугма + «AVA AI» (саволлар/ёзиш майдонисиз); босилса — рўйхатдан ўтиш варақаси',
        (tester) async {
      final nav = await _pumpNav(tester);
      final pushed = <Widget>[];
      var guestEntry = 0;
      unawaited(openAvaBubbleAssistant(nav,
          module: AvaBubbleModules.home,
          phone: () async => '',
          push: (w) async => pushed.add(w),
          guestChat: () async => true,
          openGuestEntry: (_) async => guestEntry++));
      await tester.pumpAndSettle();
      for (final b in AvaRobotButton.values) {
        expect(find.byKey(ValueKey('ava_robot_btn_${b.name}')), findsOneWidget, reason: b.name);
      }
      for (final k in ['ava_quick_ai', 'ava_quick_q0', 'ava_quick_input']) {
        expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
      }
      final entry = find.byKey(const ValueKey('ava_quick_full'));
      expect(find.descendant(of: entry, matching: find.text('home_module_chatgpt')), findsOneWidget);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ava_quick_sheet')), findsNothing);
      expect(guestEntry, 1, reason: 'рўйхатдан ўтиш варақаси (openAssistantEntry меҳмон йўли)');
      expect(pushed, isEmpty, reason: 'чат очилмайди');
    });

    // Сукут йўли — AssistantChatGate (сеанс ҳолати): калит ўчиқ ёки сервер меҳмонга ҳолат бермади (эски сервер).
    for (final (label, AssistantStatus? Function() st) in [
      ('калит ўчиқ', () => _status(enabled: false)),
      ('ҳолат олинмади', () => throw StateError('permission-denied')),
    ]) {
      testWidgets('меҳмон, $label: «AVA AI» йўқ, фақат 6 тугма («Қаердан олсам арзон?» бор)', (tester) async {
        AssistantChatGate.resetForTest();
        addTearDown(AssistantChatGate.resetForTest);
        final nav = await _pumpNav(tester);
        unawaited(openAvaBubbleAssistant(nav,
            module: AvaBubbleModules.home,
            phone: () async => '',
            push: (_) async {},
            guestChat: () => AssistantChatGate.load('', fetch: () async => st())));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('ava_robot_buttons')), findsOneWidget);
        expect(find.byKey(const ValueKey('ava_robot_btn_where')), findsOneWidget);
        expect(find.byKey(const ValueKey('ava_quick_full')), findsNothing);
      });
    }

    test('меҳмон йўли — openAssistantEntry (＋ ва плиткадагидек); ҳолат — AssistantChatGate', () {
      final src = File('lib/features/assistant/floating/ava_quick_sheet.dart').readAsStringSync();
      expect(src.contains('openAssistantEntry(c, phone: p, push: pushScreen)'), isTrue);
      expect(src.contains('AssistantChatGate.load(p)'), isTrue);
    });
  });

  group("тугма → мавжуд нишон (AI'сиз, чат очилмайди)", () {
    late AvaNavigatorApi saved;
    setUp(() => saved = AvaAgentRuntime.navigator);
    tearDown(() => AvaAgentRuntime.navigator = saved);

    for (final b in AvaRobotButton.values) {
      testWidgets('${b.name}: варақа ёпилади, тугма бажарилади, чат йўқ', (tester) async {
        final nav = await _pumpNav(tester);
        final run = <AvaRobotButton>[];
        final pushed = <Widget>[];
        final svc = _Svc(_status(enabled: false));
        unawaited(openAvaBubbleAssistant(nav,
            module: AvaBubbleModules.home,
            phone: () async => '998901234567',
            service: svc,
            push: (w) async => pushed.add(w),
            runButton: (_, x) async => run.add(x)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('ava_robot_btn_${b.name}')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('ava_quick_sheet')), findsNothing);
        expect(run, [b]);
        expect(pushed, isEmpty);
      });
    }

    testWidgets('нишонлар: янгиликлар → дайжест туман янгиликлари бўлими, буюртмалар → orders.all, пул → wallet.home, '
        'қаердан → нарх қидируви, имкониятларим → тўлиқ экран, таништир → тур', (tester) async {
      await _pumpNav(tester);
      final fake = _Nav();
      AvaAgentRuntime.navigator = fake;
      final digest = <bool>[];
      var priceSearch = 0;
      Future<void> openDigest(BuildContext _, {bool scrollToNews = false}) async => digest.add(scrollToNews);
      final ctx = _navKey.currentContext!;
      final tour = AvaTourHub.requests.value;
      for (final b in AvaRobotButton.values) {
        await runAvaRobotButton(ctx, b, openDigest: openDigest, openPriceSearch: (_) async => priceSearch++);
      }
      expect(fake.opened, ['orders.all', 'wallet.home'], reason: '«Қаердан олсам арзон?» навигатор нишони эмас');
      expect(digest, [true, false]);
      expect(priceSearch, 1);
      expect(AvaTourHub.requests.value, tour + 1);
      expect(kAvaTargetIds.containsAll(fake.opened), isTrue, reason: 'шартномадаги мавжуд нишонлар');
    });
  });

  // Эга 2026-12-18: «Қаердан олсам арзон?» — мавжуд нарх қидируви; AI чат калитига боғлиқ ЭМАС (чат ёпилса ҳам очиқ).
  group('«Қаердан олсам арзон?» (нарх қидируви)', () {
    testWidgets('рўйхатдан ўтган — PriceSearchScreen очилади (телефони билан), рўйхатдан ўтиш таклифи йўқ', (tester) async {
      await _pumpNav(tester);
      final pushed = <Widget>[];
      var prompted = 0;
      await openAvaPriceSearch(_navKey.currentContext!,
          phone: () async => '+998 90 123 45 67',
          push: (w) async => pushed.add(w),
          promptPhone: (_) => prompted++);
      expect(prompted, 0);
      final screen = pushed.single as PriceSearchScreen;
      expect(screen.phone, '998901234567');
      expect(screen.onPlusRequired, isNotNull, reason: 'Plus талаб қилинса — хабар (навигатордагидек)');
    });

    testWidgets('меҳмон (рақамсиз) — рўйхатдан ўтиш таклифи, экран очилмайди (сервер телефон талаб қилади)', (tester) async {
      await _pumpNav(tester);
      final pushed = <Widget>[];
      var prompted = 0;
      for (final p in ['', '99890']) {
        await openAvaPriceSearch(_navKey.currentContext!,
            phone: () async => p, push: (w) async => pushed.add(w), promptPhone: (_) => prompted++);
      }
      expect(prompted, 2);
      expect(pushed, isEmpty);
    });

    testWidgets('чат калити ўчиқ — варақада тугма бор ва босилса нарх қидируви очилади (чат эмас)', (tester) async {
      AssistantChatGate.resetForTest();
      addTearDown(AssistantChatGate.resetForTest);
      final nav = await _pumpNav(tester);
      final run = <AvaRobotButton>[];
      final pushed = <Widget>[];
      unawaited(openAvaBubbleAssistant(nav,
          module: AvaBubbleModules.home,
          phone: () async => '998901234567',
          service: _Svc(_status(enabled: false)),
          push: (w) async => pushed.add(w),
          runButton: (_, x) async => run.add(x)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ava_robot_btn_where')));
      await tester.pumpAndSettle();
      expect(run, [AvaRobotButton.where]);
      expect(pushed.whereType<AssistantChatScreen>(), isEmpty);
    });

    test('манба: AI чат калити, «chatgpt» модул дарвозаси ва `price_search.home` нишони ишлатилмайди', () {
      final src = File('lib/features/assistant/floating/ava_quick_sheet.dart').readAsStringSync();
      final start = src.indexOf('Future<void> openAvaPriceSearch(');
      final end = src.indexOf(RegExp(r'\r?\n\}\r?\n'), start);
      expect(start, greaterThan(0));
      final body = src.substring(start, end);
      for (final bad in ['assistantChatOpen(', 'AssistantChatGate', 'avaQuickAiVisible(', "'price_search.home'", "'chatgpt'",
        'HomeModuleGate']) {
        expect(body.contains(bad), isFalse, reason: bad);
      }
      expect(body.contains('PriceSearchScreen('), isTrue);
    });
  });
}
