import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/assistant/agent/ava_agent_runtime.dart';
import 'package:ava_gurlan/features/assistant/agent/ava_ai_contract.dart' show AvaTarget;
import 'package:ava_gurlan/features/assistant/agent/ava_navigator.dart' show avaNavSpecOf, avaTargetParamsValid;
import 'package:ava_gurlan/features/assistant/digest/ava_digest_hub.dart';
import 'package:ava_gurlan/features/assistant/digest/ava_digest_model.dart' show AvaDigestAction;
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_messages.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_overlay.dart';
import 'package:ava_gurlan/features/assistant/guide/ava_guide.dart';
import 'package:ava_gurlan/features/assistant/tips/ava_tips.dart';
import 'package:ava_gurlan/features/assistant/tips/ava_usage.dart';
import 'package:ava_gurlan/features/assistant/tour/ava_tour_model.dart' show AvaTourPersona;
import 'package:ava_gurlan/features/home/widgets/ava_business_sheet.dart' show AvaCreateAction;
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Робот «илова имкониятлари» хабарлари (эга 2026-12-26): хабарлар рўйхати илова ичида, навбат телефонда
// тузилади (сервер чақируви йўқ); бош экран кўрингач 2 с дан кейин биринчи хабар, кейин ҳар 6 с да биттадан;
// фақат бош экранда; бўлим очилишлари ҳисоби фақат қурилмада.

final _navKey = GlobalKey<NavigatorState>();
final _events = <String>[];
final _timeline = <String>[];
final _acted = <AvaBubbleMessage>[];
final _shown = <String>[];
var _t0 = DateTime(2000);

// Бўлим хабарлари (ҳар бири ўз гуруҳи) — навбатнинг асосий қоидалари. Эга рўйхати (55 хабар, гуруҳлар, аудитория)
// — `ava_tips_list_2026_12_26_test.dart`.
const _a = AvaTipSpec.section('a', AvaDigestAction.nav('realty.home'));
const _b = AvaTipSpec.section('b', AvaDigestAction.nav('vacancies.home'), {AvaTourPersona.job});
const _c = AvaTipSpec.section('c', AvaDigestAction.nav('wholesale.home'), {AvaTourPersona.save});
const _d = AvaTipSpec.section('d', AvaDigestAction.screen('business_map'));
const _cat = [_a, _b, _c, _d];

List<String> _ids(List<AvaTipSpec> l) => [for (final t in l) t.group];

List<String> _queue({
  Map<String, AvaSectionUse> usage = const {},
  Map<String, int> seen = const {},
  int today = 1000,
  bool Function(AvaTipSpec)? available,
  AvaTourPersona? persona,
}) =>
    _ids(avaTipQueue(
      usage: usage,
      seen: seen,
      today: today,
      available: available ?? (_) => true,
      persona: persona,
      catalog: _cat,
    ));

AvaBubbleMessage _tip(String id) => AvaBubbleMessage(
      kind: AvaBubbleMessageKind.tip,
      id: 'tip:$id',
      target: AvaBubbleMessageTarget.action,
      targetId: id,
      action: const AvaDigestAction.nav('realty.home'),
      text: (_) => 'TIP $id',
      onShown: () async => _shown.add(id),
    );

AvaBubbleMessage _data(String id) => AvaBubbleMessage(
      kind: AvaBubbleMessageKind.realty,
      id: id,
      target: AvaBubbleMessageTarget.realtyMatches,
      text: (_) => 'DATA $id',
    );

/// Илова каби: илдиз — бош саҳифа; ичида «Бош» таби белгиси ([AvaBubbleScope.patrol] — робот шу ерда бош экранда).
Future<void> _pumpHome(
  WidgetTester tester, {
  AvaBubbleMessagesLoader? messages,
  AvaBubbleMessagesLoader? tips,
  bool reduceMotion = false,
  Duration hopEvery = const Duration(seconds: 7),
}) async {
  tester.view.physicalSize = const Size(400 * 2, 800 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  _t0 = tester.binding.clock.now();
  final c = AvaBubbleController.instance;
  await tester.pumpWidget(MaterialApp(
    navigatorKey: _navKey,
    navigatorObservers: [c.tracker],
    builder: (context, child) {
      Widget w = AvaBubbleOverlay(
        controller: c,
        navigator: () => _navKey.currentState,
        animateRobot: false,
        messages: messages ?? (_) async => const [],
        tips: tips ?? (_) async => const [],
        hopEvery: hopEvery,
        onMessage: (nav, m, openGroup) async => _acted.add(m),
        onEvent: (e) {
          _events.add(e);
          _timeline.add('${tester.binding.clock.now().difference(_t0).inMilliseconds}:$e');
        },
        open: (nav, {required module, scoped = false, subject, openGroup}) async {},
        newsCount: () async => 0,
        holidayToday: (_) => false,
        child: child!,
      );
      if (reduceMotion) w = MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: w);
      return w;
    },
    home: AvaBubbleScope(
      root: true,
      module: AvaBubbleModules.home,
      child: Scaffold(
        body: AvaBubbleScope(
          patrol: true,
          child: ListView(key: const ValueKey('home_list'), children: [
            for (var i = 0; i < 60; i++) SizedBox(height: 60, child: Text('row $i')),
          ]),
        ),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump();
}

Future<void> _advance(WidgetTester t, num seconds) async {
  for (var i = 0; i < (seconds * 20).round(); i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

/// Ҳодиса вақти (мс; биринчи учраши).
int _at(String e) {
  final x = _timeline.firstWhere((x) => x.substring(x.indexOf(':') + 1) == e, orElse: () => '');
  expect(x, isNotEmpty, reason: '$e йўқ; ${_timeline.join(' ')}');
  return int.parse(x.substring(0, x.indexOf(':')));
}

List<String> _balloons() => [
      for (final e in _events)
        if (e.startsWith('balloon:')) e.substring(8),
    ];

class _FakeNav implements AvaNavigatorApi {
  final opened = <AvaTarget>[];

  @override
  bool canHandle(AvaTarget target) => true;

  @override
  Future<bool> open(BuildContext context, AvaTarget target) async {
    opened.add(target);
    return true;
  }
}

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    for (final w in const [FontWeight.w400, FontWeight.w500, FontWeight.w600, FontWeight.w700, FontWeight.w800]) {
      GoogleFonts.inter(fontWeight: w);
    }
    await GoogleFonts.pendingFonts();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AvaBubbleController.instance.debugReset();
    AvaBubbleSession.resetForTest();
    AvaBubbleHello.resetForTest();
    _events.clear();
    _timeline.clear();
    _acted.clear();
    _shown.clear();
    ServiceConfigHolder.setForTest(defaults: const ServiceModuleConfig({kAvaBubbleModuleId: ModuleStatus.enabled}));
  });

  tearDown(() {
    ServiceConfigHolder.resetForTest();
    AvaDigestHub.resetForTest();
  });

  group('Тошкент куни', () {
    test('кун 00:00 Тошкент (19:00 UTC) да алмашади', () {
      final before = avaTashkentDay(DateTime.utc(2026, 12, 25, 18, 59, 59));
      final after = avaTashkentDay(DateTime.utc(2026, 12, 25, 19, 0, 0));
      expect(after, before + 1);
      expect(avaTashkentDay(DateTime.utc(2026, 12, 26, 18, 59)), after, reason: 'бир кун ичида ўзгармайди');
    });
  });

  group('навбат қоидалари (соф)', () {
    test('ҳеч нарса очилмаган ва кўрсатилмаган — ҳамма хабар, каталог тартибида', () {
      expect(_queue(), ['a', 'b', 'c', 'd']);
    });

    test('очилган бўлим таклиф қилинмайди; 30 кундан бери очилмагани — «унутилган», яна чиқади (чегара: 29 / 30)', () {
      expect(_queue(usage: const {'a': AvaSectionUse(3, 1000)}), ['b', 'c', 'd'], reason: 'бугун очилган');
      expect(_queue(usage: const {'a': AvaSectionUse(3, 971)}), ['b', 'c', 'd'], reason: '29 кун — ҳали йўқ');
      expect(_queue(usage: const {'a': AvaSectionUse(3, 970)}), ['b', 'c', 'd', 'a'],
          reason: '30 кун — унутилган; ҳеч очилмаганлардан кейин');
      expect(kAvaTipForgottenDays, 30);
    });

    test('қурилма санаси орқага сурилган (охирги очилиш «келажакда») — унутилган эмас', () {
      expect(_queue(usage: const {'a': AvaSectionUse(1, 1500)}), ['b', 'c', 'd']);
    });

    test('кўрсатилган хабар 7 кун қайта чиқмайди (чегара: 6 / 7); кейин — ҳеч кўрсатилмаганлардан сўнг', () {
      expect(_queue(seen: const {'tip:a': 1000}), ['b', 'c', 'd'], reason: 'бугун кўрсатилган');
      expect(_queue(seen: const {'tip:a': 994}), ['b', 'c', 'd'], reason: '6 кун — ҳали йўқ');
      expect(_queue(seen: const {'tip:a': 993}), ['b', 'c', 'd', 'a'], reason: '7 кун — яна чиқади, охирида');
      expect(kAvaTipRestDays, 7);
    });

    test('«келажакда кўрсатилган» (қурилма соати нотўғри бўлган) — кўрсатилмаган деб олинади', () {
      expect(_queue(seen: const {'tip:a': 5000}), ['a', 'b', 'c', 'd']);
    });

    test('шу ҳудудда очилмайдиган бўлим — йўқ', () {
      expect(_queue(available: (t) => t.group != 'b'), ['a', 'c', 'd']);
      expect(_queue(available: (_) => false), isEmpty);
    });

    test('қизиқишга яқини — биринчи; қолгани ўз тартибида', () {
      expect(_queue(persona: AvaTourPersona.save), ['c', 'a', 'b', 'd']);
      expect(_queue(persona: AvaTourPersona.job), ['b', 'a', 'c', 'd']);
      expect(_queue(persona: AvaTourPersona.ai), ['a', 'b', 'c', 'd'], reason: 'мос бўлим йўқ — тартиб ўзгармайди');
    });

    test('тартиб: қизиқиш → ҳеч кўрсатилмаган → ҳеч очилмаган → каталог', () {
      expect(
        _queue(
          persona: AvaTourPersona.job,
          usage: const {'a': AvaSectionUse(2, 900)}, // унутилган
          seen: const {'tip:c': 900}, // аввал кўрсатилган
        ),
        ['b', 'd', 'a', 'c'],
      );
    });
  });

  group('каталог яхлитлиги', () {
    Map<String, dynamic> lang(String code) =>
        jsonDecode(File('assets/lang/$code.json').readAsStringSync()) as Map<String, dynamic>;

    test('ҳар хабар: матн калити 3 тилда бор; бўлими (бўлса) мавжуд; id такрорланмайди', () {
      final langs = {for (final c in const ['uz_Cyrl', 'uz_Latn', 'ru']) c: lang(c)};
      final ids = <String>{};
      for (final t in kAvaTips) {
        expect(ids.add(t.id), isTrue, reason: 'такрор: ${t.id}');
        final section = t.section;
        if (section != null) expect(kAvaGuideSections[section], isNotNull, reason: 'бўлим йўқ: $section');
        // Бўлим хабари (рўйхатда йўқ) — бўлими шарт: матни унинг таништирув сарлавҳаси.
        if (t.no.isEmpty) expect(section, isNotNull, reason: t.id);
        final key = avaTipTextKey(t);
        expect(key, isNotEmpty, reason: 'матн калити йўқ: ${t.id}');
        for (final e in langs.entries) {
          final v = e.value[key];
          expect(v is String && v.trim().isNotEmpty, isTrue, reason: '${e.key}: $key');
        }
      }
      expect(kAvaTips, isNotEmpty);
    });

    test('ҳар амал — МАВЖУД йўл: навигатор нишони (параметрлари тўғри), «＋» банди, Иш панели ёки бош саҳифа йўли', () {
      final home = File('lib/features/home/home_screen.dart').readAsStringSync();
      for (final t in kAvaTips) {
        final a = t.action;
        switch (a.kind) {
          case 'nav':
            final spec = avaNavSpecOf(a.id);
            expect(spec, isNotNull, reason: 'навигатор нишони йўқ: ${a.id}');
            expect(avaTargetParamsValid(spec!, AvaTarget(a.id, a.params)), isTrue, reason: 'параметр: ${a.id}');
          case 'create':
            expect(AvaCreateAction.values.map((x) => x.name), contains(a.id), reason: '«＋» банди йўқ: ${a.id}');
          case 'work':
            // Иш панели турлари — бош саҳифа `_workTarget` (номаълум тур маҳаллий таксига тушади — шунинг учун қулф).
            expect(const ['intercity', 'local', 'marshrut'], contains(a.id), reason: t.id);
          case 'screen':
            expect(home.contains("case '${a.id}':"), isTrue, reason: 'бош саҳифа йўли йўқ: ${a.id}');
          default:
            fail('номаълум амал тури: ${a.kind} (${t.id})');
        }
      }
      expect(home.contains("'marshrut' => (WorkChoice.marshrut, 'marshrut'),"), isTrue);
      expect(home.contains("'intercity' => (WorkChoice.intercity, 'intercity'),"), isTrue);
      expect(home.contains("_ => (WorkChoice.local, 'local_taxi'),"), isTrue);
    });

    test('мос келиш: бўлим модули шу ҳудудда очиқ бўлсагина', () {
      const realty = AvaTipSpec.section(AvaGuideSections.realty, AvaDigestAction.nav('realty.home'));
      ServiceConfigHolder.setForTest(defaults: const ServiceModuleConfig({'realty': ModuleStatus.enabled}));
      expect(avaTipAvailable(realty), isTrue);
      // Созламада йўқ модул — яширин (`enforce` ўчиқ тест ҳолатида созланган модул ҳар доим очиқ).
      ServiceConfigHolder.setForTest(defaults: const ServiceModuleConfig({'gold_market': ModuleStatus.enabled}));
      expect(avaTipAvailable(realty), isFalse, reason: 'ҳудудда ёпиқ модул таклиф қилинмайди');
      ServiceConfigHolder.setForTest(defaults: const ServiceModuleConfig({'realty': ModuleStatus.enabled}));
      AvaDigestHub.available = (_) => false;
      expect(avaTipAvailable(realty), isFalse, reason: 'бош саҳифа дарвозаси «йўқ» деса — йўқ');
    });
  });

  group('қурилмадаги ҳисоб (сервер йўқ)', () {
    test('бўлим очилиши: ҳисоб +1 ва охирги кун; бошқа бўлимларга тегмайди', () async {
      const store = AvaUsageStore();
      final day1 = DateTime.utc(2026, 12, 26, 6);
      await store.opened('realty', day1);
      await store.opened('realty', day1.add(const Duration(days: 2)));
      await store.opened('gold', day1);
      final m = await store.load();
      expect(m['realty'], AvaSectionUse(2, avaTashkentDay(day1) + 2));
      expect(m['gold'], AvaSectionUse(1, avaTashkentDay(day1)));
      expect(m.length, 2);
    });

    test('кетма-кет чақирувлар бир-бирини йўқотмайди', () async {
      const store = AvaUsageStore();
      final now = DateTime.utc(2026, 12, 26, 6);
      await Future.wait([for (var i = 0; i < 5; i++) store.opened('realty', now)]);
      expect((await store.load())['realty']!.count, 5);
    });

    test('бузилган ёзув — бўш (илова тўхтамайди); бўш ном ёзилмайди; чегара — 64 бўлим', () async {
      SharedPreferences.setMockInitialValues({AvaUsageStore.kKey: '{not json'});
      const store = AvaUsageStore();
      expect(await store.load(), isEmpty);
      expect(AvaUsageStore.decode('{"a":[1],"b":"x","c":[0,5],"d":[2,7]}'), {'d': const AvaSectionUse(2, 7)});
      await store.opened('', DateTime.utc(2026));
      final now = DateTime.utc(2026, 12, 26);
      for (var i = 0; i < AvaUsageStore.kMaxSections + 5; i++) {
        await store.opened('s$i', now);
      }
      expect((await store.load()).length, AvaUsageStore.kMaxSections);
    });

    test('кўрсатилган хабар белгиси: кун ёзилади; каталогда йўқ эски id тозаланади', () async {
      SharedPreferences.setMockInitialValues({AvaTipStore.kKey: '{"tip:old_removed":5}'});
      const store = AvaTipStore();
      final now = DateTime.utc(2026, 12, 26, 6);
      await store.shown(kAvaTips.first.id, now);
      expect(await store.load(), {kAvaTips.first.id: avaTashkentDay(now)});
    });

    test('рўйхат хабарлари (tip:nNN) ва қолган бўлим хабарлари белгиси сақланади; олиб ташланган бўлим id — тозаланади',
        () async {
      // `tip:supermarket` — аввалги каталог id'си (энди рўйхатнинг 1–3-хабарлари): тозаланади.
      SharedPreferences.setMockInitialValues(
          {AvaTipStore.kKey: '{"tip:n55":5,"tip:mixed":6,"tip:wallet":7,"tip:supermarket":8,"tip:realty":9}'});
      const store = AvaTipStore();
      final now = DateTime.utc(2026, 12, 26, 6);
      await store.shown('tip:n01', now);
      await store.shown('tip:n37', now);
      expect(await store.load(), {
        'tip:n55': 5,
        'tip:mixed': 6,
        'tip:wallet': 7,
        'tip:n01': avaTashkentDay(now),
        'tip:n37': avaTashkentDay(now),
      });
    });

    testWidgets('бўлимга кириш ([AvaGuideHub.enter]) — ҳисобга ёзади (ягона ёзувчи)', (tester) async {
      final now = DateTime.utc(2026, 12, 26, 6);
      final hub = AvaGuideHub(now: () => now, moduleOpen: (_) => true);
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      await tester.runAsync(() async {
        await hub.enter(ctx, AvaGuideSections.realty);
        await hub.enter(ctx, AvaGuideSections.realty);
        await hub.enter(ctx, 'unknown_section');
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      final m = await const AvaUsageStore().load();
      expect(m[AvaGuideSections.realty], AvaSectionUse(2, avaTashkentDay(now)));
      expect(m.containsKey('unknown_section'), isFalse, reason: 'номаълум бўлим ҳисобга кирмайди');
    });

    testWidgets('модул ёпиқ ҳудудда ҳам кириш ҳисобланади (таништирув таклифи эса йўқ)', (tester) async {
      final now = DateTime.utc(2026, 12, 26, 6);
      final hub = AvaGuideHub(now: () => now, moduleOpen: (_) => false);
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      await tester.runAsync(() async {
        await hub.enter(ctx, AvaGuideSections.gold);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      expect((await const AvaUsageStore().load())[AvaGuideSections.gold]?.count, 1);
      expect(hub.hasWaiting, isFalse);
    });

    testWidgets('кириш модул билан (тоифали бозор) — бўлим ҳисоби ВА шу модулнинг ўз ҳисоби; модулсиз — фақат бўлим',
        (tester) async {
      final now = DateTime.utc(2026, 12, 26, 6);
      final hub = AvaGuideHub(now: () => now, moduleOpen: (_) => true);
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      await tester.runAsync(() async {
        await hub.enter(ctx, AvaGuideSections.markets, moduleId: 'farm_market');
        await hub.enter(ctx, AvaGuideSections.markets, moduleId: 'farm_market');
        await hub.enter(ctx, AvaGuideSections.markets, moduleId: 'meat_market');
        await hub.enter(ctx, AvaGuideSections.realty);
        await hub.enter(ctx, AvaGuideSections.gold, moduleId: '');
        await hub.enter(ctx, 'unknown_section', moduleId: 'farm_market');
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      final day = avaTashkentDay(now);
      expect(await const AvaUsageStore().load(), {
        // Умумий бўлим ёзуви — аввалгидек (ҳар киришда).
        'markets': AvaSectionUse(3, day),
        // Ҳар бозорнинг ўз ёзуви — робот хабарлари шундан фойдаланади ([AvaTipSpec.usageKey]).
        'markets:farm_market': AvaSectionUse(2, day),
        'markets:meat_market': AvaSectionUse(1, day),
        // Модулсиз ёки бўш модул — фақат бўлим ёзуви; номаълум бўлим — ҳеч нарса.
        'realty': AvaSectionUse(1, day),
        'gold': AvaSectionUse(1, day),
      });
      expect(avaUsageKey(AvaGuideSections.markets, 'farm_market'), 'markets:farm_market');
    });

    test('ҳисоб калитлари чегарага сиғади: 28 бўлим + ҳар тоифали бозор калити — 64 дан анча кам', () {
      // Умумий бўлим калитлари + робот хабарлари ишлатадиган бозор калитлари (ёзувчи — [AvaGuideHub.enter]).
      final keys = {...kAvaGuideSections.keys, for (final t in kAvaTips) if (t.usageKey != null) t.usageKey!};
      // Ҳозир 34 (28 бўлим + 6 бозор); таксономияга янги бозор қўшилса ҳам жой қолади.
      expect(keys.length, lessThanOrEqualTo(AvaUsageStore.kMaxSections - 16), reason: '${keys.length} калит');
    });
  });

  group('манба: навбат → робот хабарлари', () {
    AvaTipSources sources({
      Map<String, AvaSectionUse> usage = const {},
      Map<String, int> seen = const {},
      AvaTourPersona? persona,
      List<String>? marked,
      Future<Map<String, int>> Function()? seenLoader,
    }) =>
        AvaTipSources(
          usage: () async => usage,
          seen: seenLoader ?? () async => seen,
          markShown: (id, now) async => marked?.add(id),
          persona: () async => persona,
          available: (_) => true,
          now: () => DateTime.utc(2026, 12, 26, 6),
          textKey: (t) => t.group == 'd' ? '' : 'key_${t.group}',
          catalog: _cat,
        );

    test('хабарлар: тури — имконият, амал — каталогдаги; матн калити йўқ бўлим ташланади', () async {
      final list = await sources(persona: AvaTourPersona.job).load('uz_Cyrl');
      expect([for (final m in list) m.id], ['tip:b', 'tip:a', 'tip:c']);
      for (final m in list) {
        expect(m.kind, AvaBubbleMessageKind.tip);
        expect(m.target, AvaBubbleMessageTarget.action);
        expect(m.action, isNotNull);
      }
      expect(list.first.action!.id, 'vacancies.home');
    });

    test('кўрсатилганда — қурилмага белгиланади', () async {
      final marked = <String>[];
      final list = await sources(marked: marked).load('ru');
      await list.first.onShown!();
      expect(marked, ['tip:a']);
    });

    test('манба хатоси — бўш рўйхат (робот тўхтамайди)', () async {
      final list = await sources(seenLoader: () async => throw StateError('prefs')).load('ru');
      expect(list, isEmpty);
    });

    test('ишлаб чиқариш манбаси: фақат қурилма — очилган бўлим ва кўрсатилган хабар навбатда йўқ', () async {
      ServiceConfigHolder.setForTest(
          defaults: const ServiceModuleConfig({'realty': ModuleStatus.enabled, 'gold_market': ModuleStatus.enabled}));
      final now = DateTime.now();
      var list = await AvaTipSources.production.load('uz_Cyrl');
      // [AvaBubbleMessage.targetId] — гуруҳ; ҳар гуруҳдан биттадан (рўйхатдаги биринчиси).
      final groups = [for (final m in list) m.targetId];
      expect(groups, containsAll(['realty', 'gold']));
      expect(groups.toSet().length, groups.length, reason: 'бир очилишда ҳар гуруҳдан кўпи билан битта');
      expect(groups.contains('supermarket'), isFalse, reason: 'шу ҳудудда ёпиқ модул');
      final ids = [for (final m in list) m.id];
      expect(ids, containsAll(['tip:n16', 'tip:n18']));
      // Бош саҳифа уланмаган: унинг йўллари (танишув, пул ўтказмалари, поезд, авиа, ҳайдовчи) ва суғурта таклиф
      // қилинмайди.
      for (final m in list) {
        expect(m.action!.kind, 'nav', reason: m.id);
        expect(m.action!.id, isNot('car_insurance.home'));
      }
      await const AvaUsageStore().opened(AvaGuideSections.realty, now);
      await list.firstWhere((m) => m.id == 'tip:n18').onShown!();
      list = await AvaTipSources.production.load('uz_Cyrl');
      var after = [for (final m in list) m.id];
      expect(after.where((id) => id == 'tip:n16' || id == 'tip:n17'), isEmpty, reason: 'очилган бўлим');
      expect(after.contains('tip:n18'), isFalse, reason: 'ҳозиргина кўрсатилган');
      expect(after.contains('tip:n19'), isTrue, reason: 'кейинги очилишда — шу гуруҳнинг навбатдаги хабари');
      await list.firstWhere((m) => m.id == 'tip:n19').onShown!();
      list = await AvaTipSources.production.load('uz_Cyrl');
      after = [for (final m in list) m.id];
      expect(after.where((id) => id == 'tip:n18' || id == 'tip:n19'), isEmpty, reason: 'гуруҳ хабарлари тугади');
    });
  });

  group('амал: «Кўриш →» — мавжуд навигатор йўли', () {
    testWidgets('имконият хабари босилса — навигаторга ўша нишон узатилади', (tester) async {
      final fake = _FakeNav();
      final old = AvaAgentRuntime.navigator;
      AvaAgentRuntime.navigator = fake;
      addTearDown(() => AvaAgentRuntime.navigator = old);
      await tester.pumpWidget(MaterialApp(navigatorKey: _navKey, home: const SizedBox()));
      final m = AvaBubbleMessage(
        kind: AvaBubbleMessageKind.tip,
        id: 'tip:services',
        target: AvaBubbleMessageTarget.action,
        action: const AvaDigestAction.nav('jobs.home', {'kind': 'service'}),
        text: (_) => 'x',
      );
      await avaRunBubbleMessage(_navKey.currentState!, m);
      expect(fake.opened, hasLength(1));
      expect(fake.opened.single.id, 'jobs.home');
      expect(fake.opened.single.param('kind'), 'service');
    });
  });

  group('бош экран: 2 с дан кейин биринчи хабар, кейин ҳар 6 с да биттадан', () {
    testWidgets('биринчи хабар 2,0 с да (сакраш 1,55 с да); кейингилари 8,0 ва 14,0 с да', (tester) async {
      await _pumpHome(tester, tips: (_) async => [_tip('a'), _tip('b'), _tip('c')]);
      await _advance(tester, 15);
      expect(_balloons(), ['tip:a', 'tip:b', 'tip:c']);
      expect(_at('hop'), closeTo(1550, 60));
      expect(_at('balloon:tip:a'), closeTo(2000, 60), reason: _timeline.join(' '));
      // Тест кадри 50 мс: ҳар анимация (эриш, сакраш) бир кадрга узаяди — ҳақиқий қурилмада 16 мс.
      expect(_at('balloon:tip:b') - _at('balloon:tip:a'), closeTo(6000, 150), reason: 'ҳар 6 с');
      expect(_at('balloon:tip:c') - _at('balloon:tip:b'), closeTo(6000, 150), reason: 'ҳар 6 с');
      // Хабарлар орасидаги қисқа оралиқда юриш қайта бошланмайди (робот ҳар хабар орасида силкинмайди).
      final first = _events.indexOf('balloon:tip:a');
      final last = _events.indexOf('balloon:tip:c');
      expect(_events.sublist(first, last).where((e) => e == 'patrol'), isEmpty, reason: _timeline.join(' '));
      expect(_shown, ['a', 'b', 'c'], reason: 'ҳар бири кўрсатилганда бир марта белгиланади');
      expect(kAvaFirstMessageAfter, const Duration(seconds: 2));
      expect(kAvaTipShow + kAvaBalloonFade + kAvaNextGap + kAvaHopDuration, const Duration(seconds: 6));
    });

    testWidgets('хабарлар тугагач — робот жим (такрорламайди), одатдаги сакраш давом этади', (tester) async {
      await _pumpHome(tester, tips: (_) async => [_tip('a')]);
      await _advance(tester, 30);
      expect(_balloons(), ['tip:a']);
      expect(_events.where((e) => e == 'hop').length, greaterThan(2));
    });

    testWidgets('маълумот хабари (ҳақиқий воқеа) имконият хабаридан ОЛДИН', (tester) async {
      await _pumpHome(tester, messages: (_) async => [_data('r1')], tips: (_) async => [_tip('a')]);
      await _advance(tester, 10);
      expect(_balloons(), ['r1', 'tip:a']);
      expect(_at('balloon:r1'), closeTo(2000, 60));
      // Маълумот хабари 6 с туради (ўзгармаган) → кейингиси 7 с дан кейин.
      expect(_at('balloon:tip:a') - _at('balloon:r1'), closeTo(7000, 150));
    });

    testWidgets('навбат кеч юкланса (2 с дан кейин) — юкланиши билан', (tester) async {
      await _pumpHome(tester, tips: (_) async {
        await Future<void>.delayed(const Duration(seconds: 3));
        return [_tip('a')];
      });
      await _advance(tester, 2.5);
      expect(_balloons(), isEmpty);
      await _advance(tester, 1.5);
      expect(_balloons(), ['tip:a']);
      expect(_at('balloon:tip:a'), closeTo(3450, 110), reason: '3 с юкланди + 0,45 с сакраш');
    });

    testWidgets('«анимацияни камайтириш»: сакрашсиз, биринчи хабар 2 с да', (tester) async {
      await _pumpHome(tester, reduceMotion: true, tips: (_) async => [_tip('a'), _tip('b')]);
      await _advance(tester, 9);
      expect(_events.contains('hop'), isFalse);
      expect(_at('balloon:tip:a'), closeTo(2000, 60));
      expect(_balloons(), ['tip:a', 'tip:b']);
    });

    testWidgets('совуқ очилиш саломи кутаётган бўлса — аввал салом, кейин имконият хабари', (tester) async {
      await _pumpHome(tester, tips: (_) async => [_tip('a')]);
      AvaBubbleHello.request(firstName: 'Ali', news: 0, now: DateTime.now());
      await _advance(tester, 20);
      final hello = _events.indexWhere((e) => e.startsWith('hello:'));
      expect(hello, greaterThanOrEqualTo(0));
      expect(_events.indexOf('balloon:tip:a'), greaterThan(hello));
    });

    testWidgets('босилган хабар: амал чақирилади, шу очилишда қайта чиқмайди', (tester) async {
      await _pumpHome(tester, tips: (_) async => [_tip('a'), _tip('b')]);
      await _advance(tester, 2.5);
      await tester.tap(find.text('TIP a'));
      await tester.pump();
      expect([for (final m in _acted) m.id], ['tip:a']);
      await _advance(tester, 20);
      expect(_balloons().where((x) => x == 'tip:a'), hasLength(1));
      expect(_balloons(), contains('tip:b'));
    });
  });

  group('фақат бош экранда', () {
    testWidgets('бошқа экранда имконият хабари чиқмайди (маълумот хабари — чиқади); бош экранга қайтгач — давом этади',
        (tester) async {
      await _pumpHome(tester,
          messages: (_) async => [_data('r1')], tips: (_) async => [_tip('a'), _tip('b')]);
      // Бош экран кўриниши биланоқ бошқа экран очилди.
      _navKey.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => const AvaBubbleScope(
              module: AvaBubbleModules.supermarket, child: Scaffold(body: Text('other screen')))));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await _advance(tester, 30);
      expect(_balloons(), ['r1'], reason: 'имконият хабарлари — фақат бош экранда; ${_timeline.join(' ')}');
      _navKey.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await _advance(tester, 16);
      expect(_balloons(), ['r1', 'tip:a', 'tip:b']);
    });

    testWidgets('бош экрандан кетиб қайтилса — биринчи хабар қайтгандан камида 2 с кейин (қайтадан саналади)',
        (tester) async {
      // Одатдаги сакраш даври узоқ — фақат «биринчи хабар» таймери текширилади.
      await _pumpHome(tester, hopEvery: const Duration(hours: 1), tips: (_) async => [_tip('a')]);
      await _advance(tester, 1);
      _navKey.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => const AvaBubbleScope(
              module: AvaBubbleModules.supermarket, child: Scaffold(body: Text('other screen')))));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await _advance(tester, 5);
      expect(_balloons(), isEmpty, reason: 'бошқа экранда саноқ тўхтаган');
      _navKey.currentState!.pop();
      await tester.pump();
      final back = tester.binding.clock.now().difference(_t0).inMilliseconds;
      await _advance(tester, 1.5);
      expect(_balloons(), isEmpty, reason: 'қайтгандан 1,5 с — ҳали йўқ (аввалги 1 с ҳисобга кирмайди)');
      await _advance(tester, 1.5);
      expect(_balloons(), ['tip:a']);
      // Қайтганда робот четдан чиқиб келади (сакраш + қўл силкитиш) — хабар шу ҳаракат тугагач: 2 с дан эрта эмас.
      expect(_at('balloon:tip:a') - back, inInclusiveRange(1950, 2700), reason: _timeline.join(' '));
    });
  });
}
