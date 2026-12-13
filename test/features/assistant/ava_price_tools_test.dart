// AI пуфакча — «Нарх воситалари» 1-босқич (эга 2026-12-13; канвас BubblePrice / BubbleTools):
// «Бугун нима арзонлашди?» ва «Вилоятларда нарх» — фақат сервер индексидан (AI нарх ўйлаб топмайди).
//
//   flutter test test/features/assistant/ava_price_tools_test.dart
import 'dart:async';

import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_price_tools.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_quick_sheet.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_status.dart';
import 'package:ava_gurlan/features/assistant/screens/assistant_chat_screen.dart';
import 'package:ava_gurlan/features/assistant/services/assistant_service.dart';
import 'package:ava_gurlan/features/supermarket/data/sm_price_index_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart' show smTashkentDateKey;
import 'package:ava_gurlan/features/supermarket/domain/sm_price_index.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_widgets.dart' show smPricePerUnit;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../supermarket/sm_fixture.dart';

class _FakeApi implements SmPriceIndexApi {
  _FakeApi({this.region, this.group, this.fail = false});

  SmPriceIndex? region;
  SmPriceIndex? group;
  bool fail;
  final calls = <String>[];

  @override
  Future<SmPriceIndex?> loadRegion(String regionId) async {
    calls.add('region:$regionId');
    if (fail) throw Exception('offline');
    return region;
  }

  @override
  Future<SmPriceIndex?> loadGroup(String groupId) async {
    calls.add('group:$groupId');
    if (fail) throw Exception('offline');
    return group;
  }
}

/// Мини-варақа учун: фақат ҳолат (бошқаси чақирилмаслиги керак).
class _Svc implements AssistantService {
  @override
  Future<AssistantStatus> getStatus() async =>
      AssistantStatus.fromMap({'pro': false, 'dailyLimit': 10, 'usedToday': 0, 'packages': const []});

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

final _now = DateTime.utc(2026, 12, 13, 6); // Тошкент 11:00
const _today = '2026-12-13';

SmPriceRow _row(String g, int p, {int? p1, String u = 'kg', int n = 3, String r = ''}) =>
    SmPriceRow(groupId: g, unit: u, price: p, count: n, prevPrice: p1, regionId: r);

/// Хоразм: пиёз 11 %, картошка 2 % арзонлашди (маълумот кам), сут — ўзгармаган.
SmPriceIndex _regionIdx({String day = _today}) => SmPriceIndex(id: 'xorazm', day: day, rows: [
      _row('potato', 4000, p1: 4100, n: 1),
      _row('onion', 3200, p1: 3636),
      _row('milk', 9000, p1: 9000, u: 'l'),
    ]);

/// Пиёз вилоятлар бўйича: Тошкент энг арзон, лекин маълумот кам; Самарқанд — «энг арзон»; Хоразм — фойдаланувчи.
SmPriceIndex _groupIdx({String day = _today}) => SmPriceIndex(id: 'onion', day: day, rows: [
      _row('onion', 3500, r: 'xorazm'),
      _row('onion', 3000, r: 'tashkent', n: 1),
      _row('onion', 3200, r: 'samarkand', n: 5),
    ]);

const _names = {'xorazm': 'Хоразм', 'tashkent': 'Тошкент', 'samarkand': 'Самарқанд'};

Finder _k(String k) => find.byKey(ValueKey(k));

class _Probe {
  final opened = <String>[];
  var taxCalls = 0;
  final nameLangs = <String>[];
}

Future<_Probe> _pumpTools(
  WidgetTester tester, {
  required _FakeApi api,
  String regionId = 'xorazm',
  String? groupId,
  SmTaxonomy? taxonomy,
  bool taxFails = false,
  Map<String, String> names = _names,
  DateTime? now,
}) async {
  tester.view.physicalSize = const Size(400 * 2, 800 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final p = _Probe();
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: AvaPriceTools(
          regionId: regionId,
          groupId: groupId,
          api: api,
          loadTaxonomy: () async {
            p.taxCalls++;
            if (taxFails) throw Exception('offline');
            return taxonomy ?? smTaxonomyFixture;
          },
          loadRegionNames: (lang) async {
            p.nameLangs.add(lang);
            return names;
          },
          onOpenGroup: p.opened.add,
          now: () => now ?? _now,
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return p;
}

void main() {
  group('қачон кўринади', () {
    testWidgets('индекс йўқ (ҳисоб ҳали бўлмаган) — восита йўқ, бўш жой ҳам йўқ', (tester) async {
      final api = _FakeApi();
      await _pumpTools(tester, api: api, groupId: 'onion');
      expect(_k('ava_price_tools'), findsNothing);
      expect(api.calls, ['region:xorazm', 'group:onion'], reason: 'ҳар бири БИР ўқиш');
    });

    testWidgets('ўқиш хатоси (тармоқ, рухсат) — восита йўқ, илова йиқилмайди', (tester) async {
      await _pumpTools(tester, api: _FakeApi(region: _regionIdx(), fail: true));
      expect(_k('ava_price_tools'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('эски индекс (ҳисоб тўхтаган) — «Бугун арзонлашди» эски маълумот билан кўрсатилмайди', (tester) async {
      await _pumpTools(tester,
          api: _FakeApi(region: _regionIdx(day: '2026-12-11'), group: _groupIdx(day: '2026-12-11')), groupId: 'onion');
      expect(_k('ava_price_tools'), findsNothing);
    });

    testWidgets('кечаги индекс (тунги ҳисобгача) — кўрсатилади', (tester) async {
      await _pumpTools(tester, api: _FakeApi(region: _regionIdx(day: '2026-12-12')));
      expect(_k('ava_price_drops_chip'), findsOneWidget);
    });

    testWidgets('арзонлашган йўқ — «Бугун арзонлашди» чипи йўқ', (tester) async {
      final flat = SmPriceIndex(id: 'xorazm', day: _today, rows: [_row('onion', 3200, p1: 3200)]);
      await _pumpTools(tester, api: _FakeApi(region: flat));
      expect(_k('ava_price_drops_chip'), findsNothing);
      expect(_k('ava_price_tools'), findsNothing);
    });

    testWidgets('гуруҳ мавзуси йўқ — «Вилоятларда нарх» йўқ, гуруҳ ҳужжати ўқилмайди', (tester) async {
      final api = _FakeApi(region: _regionIdx(), group: _groupIdx());
      await _pumpTools(tester, api: api);
      expect(_k('ava_price_drops_chip'), findsOneWidget);
      expect(_k('ava_price_regions_chip'), findsNothing);
      expect(api.calls, ['region:xorazm']);
    });
  });

  group('«Бугун нима арзонлашди?»', () {
    testWidgets('чип → карта: энг кўп арзонлашгани биринчи, нарх, ▼ %, «маълумот кам»; изоҳ', (tester) async {
      final p = await _pumpTools(tester, api: _FakeApi(region: _regionIdx()));
      expect(p.taxCalls, 0, reason: 'номлар восита очилгандагина');
      await tester.tap(_k('ava_price_drops_chip'));
      await tester.pumpAndSettle();
      expect(_k('ava_price_drops_card'), findsOneWidget);
      final ctx = tester.element(_k('ava_price_drops_card'));
      final first = find.descendant(of: _k('ava_price_drop_0'), matching: find.byType(Text));
      expect(tester.widgetList<Text>(first).map((t) => t.data), ['Пиёз', smPricePerUnit(ctx, 3200, 'kg'), '▼ 11%']);
      final second = find.descendant(of: _k('ava_price_drop_1'), matching: find.byType(Text));
      expect(tester.widgetList<Text>(second).map((t) => t.data),
          ['Картошка', 'ava_price_low_data', smPricePerUnit(ctx, 4000, 'kg'), '▼ 2%']);
      expect(_k('ava_price_drop_2'), findsNothing, reason: 'сут арзонлашмаган');
      expect(find.text('ava_price_drops_note'), findsOneWidget);
      // Ёпиб қайта очиш — номлар қайта ўқилмайди.
      await tester.tap(_k('ava_price_drops_chip'));
      await tester.pumpAndSettle();
      expect(_k('ava_price_drops_card'), findsNothing);
      await tester.tap(_k('ava_price_drops_chip'));
      await tester.pumpAndSettle();
      expect(p.taxCalls, 1);
    });

    testWidgets('қатор босилса — шу гуруҳ (Супермаркетда очиш учун)', (tester) async {
      final p = await _pumpTools(tester, api: _FakeApi(region: _regionIdx()));
      await tester.tap(_k('ava_price_drops_chip'));
      await tester.pumpAndSettle();
      await tester.tap(_k('ava_price_drop_1'));
      expect(p.opened, ['potato']);
    });

    testWidgets('номсиз гуруҳ (таксономияда йўқ) — хом id кўрсатилмайди; ҳаммаси номсиз — «Ҳозирча маълумот йўқ»',
        (tester) async {
      final idx = SmPriceIndex(id: 'xorazm', day: _today, rows: [
        _row('deleted_group', 1000, p1: 2000),
        _row('onion', 3200, p1: 3636),
      ]);
      await _pumpTools(tester, api: _FakeApi(region: idx));
      await tester.tap(_k('ava_price_drops_chip'));
      await tester.pumpAndSettle();
      expect(find.textContaining('deleted_group'), findsNothing);
      expect(_k('ava_price_drop_0'), findsOneWidget);
      expect(_k('ava_price_drop_1'), findsNothing);
    });

    testWidgets('таксономия ўқилмади — «Ҳозирча маълумот йўқ», йиқилмайди', (tester) async {
      await _pumpTools(tester, api: _FakeApi(region: _regionIdx()), taxFails: true);
      await tester.tap(_k('ava_price_drops_chip'));
      await tester.pumpAndSettle();
      expect(_k('ava_price_none'), findsOneWidget);
      expect(_k('ava_price_drops_card'), findsNothing);
    });
  });

  group('«Вилоятларда нарх»', () {
    testWidgets('арзонидан қимматига; «сиз»; «энг арзон» — маълумоти етарлилар ичида; кам — нарх ўрнида белги',
        (tester) async {
      final p = await _pumpTools(tester, api: _FakeApi(region: _regionIdx(), group: _groupIdx()), groupId: 'onion');
      await tester.tap(_k('ava_price_regions_chip'));
      await tester.pumpAndSettle();
      expect(_k('ava_price_regions_card'), findsOneWidget);
      expect(p.nameLangs, ['uz_Cyrl']);
      final ctx = tester.element(_k('ava_price_regions_card'));
      Iterable<String?> texts(String key) =>
          tester.widgetList<Text>(find.descendant(of: _k(key), matching: find.byType(Text))).map((t) => t.data);
      final order = tester
          .widgetList<InkWell>(find.descendant(of: _k('ava_price_regions_card'), matching: find.byType(InkWell)))
          .map((w) => (w.key! as ValueKey<String>).value)
          .toList();
      expect(order, ['ava_price_region_tashkent', 'ava_price_region_samarkand', 'ava_price_region_xorazm']);
      expect(texts('ava_price_region_tashkent'), ['Тошкент', 'ava_price_offers', 'ava_price_low_data'],
          reason: '1 та таклиф — нарх эмас, «маълумот кам»; «энг арзон» белгиси ЙЎҚ');
      expect(texts('ava_price_region_samarkand'),
          ['Самарқанд', 'ava_price_offers', smPricePerUnit(ctx, 3200, 'kg'), 'sm_cheapest_badge']);
      expect(texts('ava_price_region_xorazm'), ['Хоразм · ava_price_you', 'ava_price_offers', smPricePerUnit(ctx, 3500, 'kg')]);
      expect(find.text('ava_price_regions_title'), findsOneWidget, reason: 'гуруҳ номи билан (тестда калит)');
      expect(find.text('ava_price_regions_note'), findsOneWidget);
    });

    testWidgets('фақат ўз вилояти қатори босилади (бошқа вилоятдан етказиш йўқ — фақат маълумот)', (tester) async {
      final p = await _pumpTools(tester, api: _FakeApi(region: _regionIdx(), group: _groupIdx()), groupId: 'onion');
      await tester.tap(_k('ava_price_regions_chip'));
      await tester.pumpAndSettle();
      await tester.tap(_k('ava_price_region_samarkand'));
      await tester.tap(_k('ava_price_region_tashkent'));
      expect(p.opened, isEmpty);
      await tester.tap(_k('ava_price_region_xorazm'));
      expect(p.opened, ['onion']);
    });

    testWidgets('вилоят номи ўқилмади — id; барча қаторлар маълумот кам — «энг арзон» белгиси йўқ', (tester) async {
      final g = SmPriceIndex(id: 'onion', day: _today, rows: [
        _row('onion', 3000, r: 'tashkent', n: 1),
        _row('onion', 3500, r: 'xorazm', n: 1),
      ]);
      await _pumpTools(tester, api: _FakeApi(group: g), groupId: 'onion', names: const {});
      await tester.tap(_k('ava_price_regions_chip'));
      await tester.pumpAndSettle();
      expect(find.text('tashkent'), findsOneWidget);
      expect(find.text('sm_cheapest_badge'), findsNothing);
    });

    testWidgets('14 вилоят — варақада сиғади (айланади), overflow йўқ', (tester) async {
      final g = SmPriceIndex(id: 'onion', day: _today, rows: [
        for (var i = 0; i < 14; i++) _row('onion', 3000 + i * 100, r: 'r$i'),
      ]);
      tester.view.physicalSize = const Size(400 * 2, 800 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(navigatorKey: navKey, home: const Scaffold(body: Text('home'))));
      unawaited(showModalBottomSheet<AvaQuickResult>(
        context: navKey.currentContext!,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheetCtx) => AvaQuickSheet(
          module: AvaBubbleModules.supermarket,
          animateRobot: false,
          tools: AvaPriceTools(
            regionId: 'r0',
            groupId: 'onion',
            api: _FakeApi(group: g),
            loadTaxonomy: () async => smTaxonomyFixture,
            loadRegionNames: (_) async => const {},
            onOpenGroup: (_) {},
            now: () => _now,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(_k('ava_price_regions_chip'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final scroll = find.descendant(of: find.byType(AvaQuickSheet), matching: find.byType(SingleChildScrollView));
      expect(scroll, findsOneWidget);
      await tester.dragUntilVisible(_k('ava_quick_full'), scroll, const Offset(0, -200));
      expect(_k('ava_quick_full').hitTestable(), findsOneWidget, reason: '«Тўлиқ чат» тугмасига етиш мумкин');
    });
  });

  group('пуфакчадан очиш (openAvaBubbleAssistant)', () {
    final today = smTashkentDateKey(DateTime.now());

    Future<NavigatorState> pumpNav(WidgetTester tester) async {
      tester.view.physicalSize = const Size(400 * 2, 800 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: navKey,
        builder: (context, child) =>
            MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
        home: const Scaffold(body: Text('home')),
      ));
      return navKey.currentState!;
    }

    Future<void> open(
      NavigatorState nav, {
      required String module,
      String? subject,
      required _FakeApi api,
      String regionId = 'xorazm',
      bool smOpen = true,
      List<String>? groups,
      List<Widget>? pushed,
    }) =>
        openAvaBubbleAssistant(
          nav,
          module: module,
          subject: subject,
          phone: () async => '998901234567',
          service: _Svc(),
          push: (w) async => pushed?.add(w),
          regionId: regionId,
          supermarketOpen: () => smOpen,
          priceApi: api,
          loadTaxonomy: () async => smTaxonomyFixture,
          loadRegionNames: (_) async => _names,
          openGroup: (id) async => groups?.add(id),
        );

    testWidgets('Супермаркет гуруҳида: ўз вилояти қатори → варақа ёпилади, шу экранда қолади (устига Супермаркет йўқ)',
        (tester) async {
      final nav = await pumpNav(tester);
      final api = _FakeApi(region: _regionIdx(day: today), group: _groupIdx(day: today));
      final groups = <String>[];
      final pushed = <Widget>[];
      unawaited(open(nav,
          module: AvaBubbleModules.supermarket, subject: 'onion', api: api, groups: groups, pushed: pushed));
      await tester.pumpAndSettle();
      expect(find.text('ava_q_plov_list'), findsOneWidget, reason: 'одатий саволлар ҳам жойида');
      expect(api.calls, ['region:xorazm', 'group:onion']);
      await tester.tap(_k('ava_price_regions_chip'));
      await tester.pumpAndSettle();
      await tester.tap(_k('ava_price_region_xorazm'));
      await tester.pumpAndSettle();
      expect(_k('ava_quick_sheet'), findsNothing);
      expect(groups, isEmpty, reason: 'фойдаланувчи аллақачон «Пиёз» экранида');
      expect(pushed, isEmpty, reason: 'чат ҳам эмас');
    });

    testWidgets('Супермаркет гуруҳида: «Бугун арзонлашди»даги БОШҚА гуруҳ → Супермаркетда ўша гуруҳ', (tester) async {
      final nav = await pumpNav(tester);
      final groups = <String>[];
      unawaited(open(nav,
          module: AvaBubbleModules.supermarket,
          subject: 'onion',
          api: _FakeApi(region: _regionIdx(day: today), group: _groupIdx(day: today)),
          groups: groups));
      await tester.pumpAndSettle();
      await tester.tap(_k('ava_price_drops_chip'));
      await tester.pumpAndSettle();
      await tester.tap(_k('ava_price_drop_1')); // картошка
      await tester.pumpAndSettle();
      expect(groups, ['potato']);
    });

    testWidgets('бош саҳифада: «Бугун арзонлашди» қатори → Супермаркетда шу гуруҳ; гуруҳ ҳужжати ўқилмайди',
        (tester) async {
      final nav = await pumpNav(tester);
      final api = _FakeApi(region: _regionIdx(day: today), group: _groupIdx(day: today));
      final groups = <String>[];
      unawaited(open(nav, module: AvaBubbleModules.home, subject: 'onion', api: api, groups: groups));
      await tester.pumpAndSettle();
      expect(api.calls, ['region:xorazm'], reason: 'мавзу фақат Супермаркет экранида ишлатилади');
      expect(_k('ava_price_regions_chip'), findsNothing);
      await tester.tap(_k('ava_price_drops_chip'));
      await tester.pumpAndSettle();
      await tester.tap(_k('ava_price_drop_0'));
      await tester.pumpAndSettle();
      expect(groups, ['onion']);
    });

    testWidgets('савол танланса — аввалгидек чат (нарх воситаси халал бермайди)', (tester) async {
      final nav = await pumpNav(tester);
      final pushed = <Widget>[];
      final groups = <String>[];
      unawaited(open(nav,
          module: AvaBubbleModules.markets, api: _FakeApi(region: _regionIdx(day: today)), pushed: pushed, groups: groups));
      await tester.pumpAndSettle();
      expect(_k('ava_price_drops_chip'), findsOneWidget, reason: 'бозорларда ҳам');
      await tester.tap(_k('ava_quick_q0'));
      await tester.pumpAndSettle();
      expect((pushed.single as AssistantChatScreen).initialPrompt, 'ava_q_post_ad');
      expect(groups, isEmpty);
    });

    for (final (why, module, region, smOpen) in [
      ('Такси экрани', AvaBubbleModules.taxi, 'xorazm', true),
      ('Ҳамён экрани', AvaBubbleModules.wallet, 'xorazm', true),
      ('вилоят номаълум', AvaBubbleModules.home, '', true),
      ('Супермаркет ҳудудда ўчиқ (қатор ўчиқ модулни очмасин)', AvaBubbleModules.home, 'xorazm', false),
    ]) {
      testWidgets('$why — восита йўқ ва индекс ЎҚИЛМАЙДИ', (tester) async {
        final nav = await pumpNav(tester);
        final api = _FakeApi(region: _regionIdx(day: today));
        unawaited(open(nav, module: module, api: api, regionId: region, smOpen: smOpen));
        await tester.pumpAndSettle();
        expect(_k('ava_quick_sheet'), findsOneWidget);
        expect(_k('ava_price_tools'), findsNothing);
        expect(api.calls, isEmpty);
      });
    }
  });

  group('экран мавзуси (AvaBubbleScope.subject)', () {
    testWidgets('юқори экраннинг фаол белгисидан; белгисиз/мавзусиз экран — йўқ', (tester) async {
      final c = AvaBubbleController();
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: navKey,
        navigatorObservers: [c.tracker],
        home: AvaBubbleScope(controller: c, root: true, module: AvaBubbleModules.home, child: const Text('home')),
      ));
      await tester.pump();
      expect(c.subject, isNull);
      unawaited(navKey.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => AvaBubbleScope(
          controller: c,
          module: AvaBubbleModules.supermarket,
          subject: 'onion',
          child: const Scaffold(body: Text('group')),
        ),
      )));
      await tester.pumpAndSettle();
      expect(c.module, AvaBubbleModules.supermarket);
      expect(c.subject, 'onion');
      unawaited(navKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('x')))));
      await tester.pumpAndSettle();
      expect(c.subject, isNull, reason: 'бошқа экран — эски мавзу ишлатилмайди');
      navKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(c.subject, 'onion');
      navKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(c.subject, isNull);
    });

    test('AvaQuickResult.openGroup — савол эмас, гуруҳ', () {
      const r = AvaQuickResult.openGroup('onion');
      expect(r.groupId, 'onion');
      expect(r.prompt, isNull);
      expect(const AvaQuickResult('x').groupId, isNull);
    });
  });
}
