// Робот варақаси AI'сиз (эга 2026-12-17): 5 тугма — «Буюртмаларим», «Пулим нимага ечилди», «Бугун нима арзон»,
// «Бугун AVA'да», «Иловани таништир»; ҳар бири мавжуд экранни очади, AI модели чақирилмайди. Эркин савол-жавоб
// (саволлар, ёзиш майдони, «Тўлиқ чат») — фақат сервер калити `settings/assistant.enabled` ёқиқ бўлса (чат коди
// ўша калит ортида ухлаб туради).
import 'dart:async';

import 'package:ava_gurlan/features/assistant/agent/ava_agent_runtime.dart';
import 'package:ava_gurlan/features/assistant/agent/ava_ai_contract.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart' show AvaBubbleModules;
import 'package:ava_gurlan/features/assistant/floating/ava_quick_sheet.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_status.dart';
import 'package:ava_gurlan/features/assistant/screens/assistant_chat_screen.dart';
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
    test('тартиб — тур ⑦ матнидагидек; калитлар 3 тилда', () {
      expect(AvaRobotButton.values, [
        AvaRobotButton.orders,
        AvaRobotButton.money,
        AvaRobotButton.cheap,
        AvaRobotButton.today,
        AvaRobotButton.tour,
      ]);
      final cyr = loadLang('uz_Cyrl');
      expect([for (final b in AvaRobotButton.values) cyr[kAvaRobotButtonKeys[b]]],
          ['Буюртмаларим', 'Пулим нимага ечилди', 'Бугун нима арзон', "Бугун AVA'да", 'Иловани таништир']);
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
      testWidgets('$label — 5 тугма бор; саволлар, ёзиш майдони, «Тўлиқ чат» ЙЎҚ', (tester) async {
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

    testWidgets('нишонлар: буюртмалар → orders.all, пул → wallet.home, арзон → нархлар бўлими, бугун → тўлиқ экран, '
        'таништир → тур', (tester) async {
      await _pumpNav(tester);
      final fake = _Nav();
      AvaAgentRuntime.navigator = fake;
      final digest = <bool>[];
      Future<void> openDigest(BuildContext _, {bool scrollToPrices = false}) async => digest.add(scrollToPrices);
      final ctx = _navKey.currentContext!;
      final tour = AvaTourHub.requests.value;
      for (final b in AvaRobotButton.values) {
        await runAvaRobotButton(ctx, b, openDigest: openDigest);
      }
      expect(fake.opened, ['orders.all', 'wallet.home']);
      expect(digest, [true, false]);
      expect(AvaTourHub.requests.value, tour + 1);
      expect(kAvaTargetIds.containsAll(fake.opened), isTrue, reason: 'шартномадаги мавжуд нишонлар');
    });
  });
}
