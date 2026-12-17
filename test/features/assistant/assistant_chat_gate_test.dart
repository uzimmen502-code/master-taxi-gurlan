// Эга 2026-12-17: эркин AI савол-жавоби APK 149 кунидан ёпилади. Робот варақасидан ташқари иккита кириш нуқтаси —
// «＋» менюсидаги «AVA AI» ва «Барча хизматлар»даги «chatgpt» плиткаси — робот варақасидаги ЎША сервер калитига
// (`assistantGetStatus.enabled` = `settings/assistant.enabled`) қарайди: калит ўчиқ — кўринмайди («ўчирилган» эмас).
import 'dart:io';

import 'package:ava_gurlan/core/utils/payment_provider_launcher.dart';
import 'package:ava_gurlan/features/assistant/assistant_entry.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_quick_sheet.dart' show avaQuickAiVisible;
import 'package:ava_gurlan/features/assistant/models/assistant_status.dart';
import 'package:ava_gurlan/features/home/home_services_catalog.dart';
import 'package:ava_gurlan/features/home/widgets/ava_bottom_nav.dart';
import 'package:ava_gurlan/features/home/widgets/service_spotlight_item.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AssistantStatus _st(bool enabled) => AssistantStatus.fromMap({'enabled': enabled});

const _phone = '998901234567';

HomeServiceActions _actions({bool? aiChatTileVisible}) => aiChatTileVisible == null
    ? HomeServiceActions(
        push: (_) async {},
        openModule: (_) async {},
        openYukModule: (_, __) async {},
        openPayment: (PaymentProviderApp _) async {},
        openDating: () async {},
        showComingSoon: () {},
      )
    : HomeServiceActions(
        push: (_) async {},
        openModule: (_) async {},
        openYukModule: (_, __) async {},
        openPayment: (PaymentProviderApp _) async {},
        openDating: () async {},
        showComingSoon: () {},
        aiChatTileVisible: aiChatTileVisible,
      );

Future<List<ServiceSpotlightItem>> _catalog(WidgetTester t, HomeServiceActions a) async {
  late List<ServiceSpotlightItem> items;
  await t.pumpWidget(MaterialApp(
    home: Builder(builder: (context) {
      items = buildHomeServices(context, a: a);
      return const SizedBox.shrink();
    }),
  ));
  return items;
}

void main() {
  group('assistantChatOpen — ягона қоида (робот варақаси ҳам шу)', () {
    test('фақат enabled == true очиқ; ҳолат йўқ (меҳмон/хато) — ёпиқ', () {
      expect(assistantChatOpen(null), isFalse);
      expect(assistantChatOpen(_st(false)), isFalse);
      expect(assistantChatOpen(_st(true)), isTrue);
      for (final s in [null, _st(false), _st(true)]) {
        expect(avaQuickAiVisible(s), assistantChatOpen(s));
      }
    });
  });

  group('AssistantChatGate — сеансда бир марта', () {
    setUp(AssistantChatGate.resetForTest);

    // Эга 2026-12-17 («кўрсатилаверсин»): меҳмонга ҳам калит ёқиқ бўлса кўринади (аввал — сўралмасди, доим ёпиқ).
    test('меҳмон (телефонсиз) — ўша калит сўралади (сеансда бир марта): ёқиқ — очиқ, ўчиқ — ёпиқ', () async {
      var calls = 0;
      Future<AssistantStatus?> on() async {
        calls++;
        return _st(true);
      }

      expect(await AssistantChatGate.load('', fetch: on), isTrue);
      expect(AssistantChatGate.open, isTrue);
      expect(AssistantChatGate.loadedFor(''), isTrue);
      expect(AssistantChatGate.loadedFor('12345'), isTrue, reason: '< 9 рақам — ҳам меҳмон');
      expect(await AssistantChatGate.load('12345', fetch: on), isTrue);
      expect(calls, 1, reason: 'меҳмон ҳолати сеансда бир марта');
      expect(AssistantChatGate.loadedFor(_phone), isFalse, reason: 'рўйхатдан ўтгач — ўз ҳолати сўралади');
      expect(await AssistantChatGate.load('', force: true, fetch: () async => _st(false)), isFalse);
      expect(AssistantChatGate.open, isFalse, reason: 'калит ўчиқ — меҳмонга ҳам йўқ');
    });

    test('меҳмон: сервер ҳолат бермади (эски сервер — permission-denied) — ёпиқ, кейин қайта сўралади', () async {
      expect(await AssistantChatGate.load('', fetch: () async => throw StateError('permission-denied')), isFalse);
      expect(AssistantChatGate.open, isFalse);
      expect(AssistantChatGate.loadedFor(''), isFalse);
      expect(await AssistantChatGate.load('', fetch: () async => _st(true)), isTrue);
    });

    test('калит ёқиқ — очиқ; иккинчи чақирувда callable йўқ; force — қайта сўрайди', () async {
      var calls = 0;
      Future<AssistantStatus?> fetch() async {
        calls++;
        return _st(true);
      }

      expect(AssistantChatGate.open, isFalse, reason: 'ҳолат келгунча — кўринмайди');
      expect(await AssistantChatGate.load(_phone, fetch: fetch), isTrue);
      expect(AssistantChatGate.open, isTrue);
      expect(AssistantChatGate.loadedFor(_phone), isTrue);
      expect(await AssistantChatGate.load('+$_phone', fetch: fetch), isTrue);
      expect(calls, 1);
      expect(await AssistantChatGate.load(_phone, force: true, fetch: fetch), isTrue);
      expect(calls, 2);
    });

    test('калит ўчиқ — ёпиқ (APK 149 куни)', () async {
      expect(await AssistantChatGate.load(_phone, fetch: () async => _st(false)), isFalse);
      expect(AssistantChatGate.open, isFalse);
    });

    test('тортиб янгилашда калит ўчирилган — ёпилади', () async {
      expect(await AssistantChatGate.load(_phone, fetch: () async => _st(true)), isTrue);
      expect(await AssistantChatGate.load(_phone, force: true, fetch: () async => _st(false)), isFalse);
      expect(AssistantChatGate.open, isFalse);
    });

    test('хато (null ёки ташлади) — охирги маълум ҳолат бузилмайди; ҳеч ҳолат йўқ — ёпиқ, кейин қайта сўралади', () async {
      expect(await AssistantChatGate.load(_phone, fetch: () async => null), isFalse);
      expect(AssistantChatGate.loadedFor(_phone), isFalse);
      expect(await AssistantChatGate.load(_phone, fetch: () async => throw StateError('offline')), isFalse);
      expect(await AssistantChatGate.load(_phone, fetch: () async => _st(true)), isTrue);
      expect(await AssistantChatGate.load(_phone, force: true, fetch: () async => null), isTrue);
    });

    test('бир вақтдаги чақирувлар — битта сўров', () async {
      var calls = 0;
      Future<AssistantStatus?> fetch() async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        return _st(true);
      }

      final r = await Future.wait([
        AssistantChatGate.load(_phone, fetch: fetch),
        AssistantChatGate.load(_phone, fetch: fetch),
      ]);
      expect(r, [true, true]);
      expect(calls, 1);
    });

    test('рақам алмашди — аввалги ҳолат унутилади', () async {
      expect(await AssistantChatGate.load(_phone, fetch: () async => _st(true)), isTrue);
      expect(AssistantChatGate.loadedFor('998907654321'), isFalse);
      expect(await AssistantChatGate.load('998907654321', fetch: () async => _st(false)), isFalse);
      expect(AssistantChatGate.loadedFor(''), isFalse, reason: 'чиқиб кетди — меҳмон ҳолати алоҳида');
      expect(await AssistantChatGate.load('', fetch: () async => null), isFalse);
      expect(AssistantChatGate.open, isFalse, reason: 'чиқиб кетди — меҳмон, ҳолат йўқ');
    });
  });

  group('«＋» «AVA AI» банди', () {
    ModuleStatus Function(String) only(Map<String, ModuleStatus> m) => (id) => m[id] ?? ModuleStatus.enabled;

    test('калит ўчиқ — модул очиқ бўлса ҳам банд ЯШИРИН (ёпиқ/«Тез кунда» эмас)', () {
      final g = AvaCreateGates.compute(statusOf: only({}), isWeb: false, aiChatOpen: false);
      expect(g.hidden, {AvaCreateAction.assistant});
      expect(g.locked, isEmpty);
      final soon = AvaCreateGates.compute(
          statusOf: only({'chatgpt': ModuleStatus.soon}), isWeb: false, aiChatOpen: false);
      expect(soon.hidden, contains(AvaCreateAction.assistant));
      expect(soon.locked.containsKey(AvaCreateAction.assistant), isFalse);
    });

    test('калит ёқиқ ёки сукут — аввалгидек (модул ҳолати ҳал қилади)', () {
      expect(AvaCreateGates.compute(statusOf: only({}), isWeb: false, aiChatOpen: true).hidden, isEmpty);
      expect(AvaCreateGates.compute(statusOf: only({}), isWeb: false).hidden, isEmpty);
      expect(
        AvaCreateGates.compute(statusOf: only({'chatgpt': ModuleStatus.soon}), isWeb: false, aiChatOpen: true)
            .locked[AvaCreateAction.assistant],
        AvaRowLock.soon,
      );
    });

    test('бошқа бандларга таъсир йўқ', () {
      final g = AvaCreateGates.compute(
        statusOf: only({'restaurants': ModuleStatus.soon, 'tv_market': ModuleStatus.hidden}),
        isWeb: false,
        aiChatOpen: false,
      );
      expect(g.hidden, {AvaCreateAction.video, AvaCreateAction.assistant});
      expect(g.locked, {AvaCreateAction.homeCook: AvaRowLock.soon, AvaCreateAction.cafe: AvaRowLock.soon});
    });
  });

  group('«chatgpt» плиткаси', () {
    testWidgets('сукут — бор; aiChatTileVisible:false — йўқ, қолганлари ўзгармайди', (t) async {
      final all = await _catalog(t, _actions());
      final on = await _catalog(t, _actions(aiChatTileVisible: true));
      final off = await _catalog(t, _actions(aiChatTileVisible: false));
      expect(all.any((e) => e.moduleId == 'chatgpt'), isTrue);
      expect(on.any((e) => e.moduleId == 'chatgpt'), isTrue);
      expect(off.any((e) => e.moduleId == 'chatgpt'), isFalse);
      expect([for (final e in off) e.moduleId], [
        for (final e in all)
          if (e.moduleId != 'chatgpt') e.moduleId,
      ]);
    });
  });

  test('home_screen уланган: «＋» ва плитка — AssistantChatGate.open; ҳолат сеансда, тортиб янгилашда қайта', () {
    final src = File('lib/features/home/home_screen.dart').readAsStringSync();
    expect(src.contains('aiChatOpen: AssistantChatGate.open,'), isTrue);
    expect(src.contains('aiChatTileVisible: AssistantChatGate.open,'), isTrue);
    expect(src.contains('_resolveAiChatGate(force: true),'), isTrue);
    // «＋» менюси ва «Бугун AVA'да» таклифлари — битта дарвоза ҳисоби.
    final i = src.indexOf('Future<bool> _openCreateSheetInner() async {');
    expect(i, greaterThan(0));
    final body = src.substring(i, src.indexOf('return _runCreateAction(action, gates, hasPhone: hasPhone);', i));
    expect(body.contains('final gates = _createGates();'), isTrue);
    expect(body.contains('AvaCreateGates.compute('), isFalse);
    // Бошқа жойда AI чат очувчиси йўқ (робот варақаси — ўз калити билан).
    final catalog = File('lib/features/home/home_services_catalog.dart').readAsStringSync();
    expect(RegExp(r'if \(a\.aiChatTileVisible\)\s+ServiceSpotlightItem\(\s+moduleId: .chatgpt.').hasMatch(catalog), isTrue);
  });
}
