// Тезлик аудити 2026-12-14 (эга 2026-12-15, 2-тўлқин): бош экран қидируви майдони — ~200 мс кутиш (ҳар ҳарфда
// қидирув/ўқиш йўқ), Супермаркет гуруҳлари натижада (ТЕПАДА, ўз белгиси билан — эга 2026-12-15 «ҳа»; кечикса
// бошқалари кутмайди, гуруҳлар кейин тепага очилиб киради), натижалар очиқ бўлса одамчалар анимацияси тўхтайди.
//   flutter test test/features/home/home_global_search_test.dart
import 'dart:async';
import 'dart:io';

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/home/controllers/home_search_engine.dart';
import 'package:ava_gurlan/features/home/widgets/home_cards_crowd_overlay.dart';
import 'package:ava_gurlan/features/home/widgets/home_global_search.dart';
import 'package:ava_gurlan/features/home/widgets/home_markets_block.dart';
import 'package:ava_gurlan/features/markets/domain/market_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_clip.dart';
import 'package:ava_gurlan/models/search_index_entry.dart';
import 'package:ava_gurlan/repositories/search_index_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../supermarket/sm_fixture.dart';

class _CountingEngine extends HomeSearchEngine {
  _CountingEngine({
    required super.index,
    required super.loadClipPool,
    super.loadSupermarket,
    super.supermarketEnabled,
  });

  final queries = <String>[];

  @override
  Future<HomeSearchResult> search(String query, {required String districtId, bool supermarket = true}) {
    queries.add(query);
    return super.search(query, districtId: districtId, supermarket: supermarket);
  }
}

void main() {
  late int poolReads, clipReads, tokenReads, smLoads;
  late SupermarketController sm;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SearchIndexRepository.resetCacheForTest();
    poolReads = clipReads = tokenReads = smLoads = 0;
    sm = SupermarketController(api: FakeSupermarketApi())
      ..setCatalogForTest(smTaxonomyFixture, smOffersFixture(), access: smAccessFixture);
  });

  /// [smGate] — Супермаркет каталоги шу тугагач юкланади (кечикиш); [entries] — индекс ҳовузи (сукут — 2 та).
  _CountingEngine engine({bool smOn = true, Future<void>? smGate, List<SearchIndexEntry>? entries}) => _CountingEngine(
        index: SearchIndexRepository(
          loadActive: () async {
            poolReads++;
            return entries ??
                const [
                  SearchIndexEntry(id: 'e1', type: SearchIndexEntry.typeMarketAd, moduleId: 'cheap_products_home',
                      title: 'Пиёз қизил', subtitle: 'Онлайн бозор', price: 4000),
                  SearchIndexEntry(id: 'e2', type: SearchIndexEntry.typeJob, moduleId: 'jobs', title: 'Гуруч тозаловчи'),
                ];
          },
          loadByToken: (_) async {
            tokenReads++;
            return const [];
          },
        ),
        loadClipPool: (d) async {
          clipReads++;
          return (
            clips: [
              TvClip(
                id: 'v1',
                videoUrl: '',
                posterUrl: '',
                title: 'Пиёз видео',
                price: 0,
                districtId: d,
                districtLabel: '',
                ownerPhone: '',
                ownerName: '',
                category: 'product',
                createdAt: DateTime(2026, 12, 1),
              ),
            ],
            complete: true,
          );
        },
        loadSupermarket: ({required bool refresh}) async {
          smLoads++;
          if (smGate != null) await smGate;
          return (taxonomy: sm.taxonomy, offersByGroup: sm.offersByGroup);
        },
        supermarketEnabled: () => smOn,
      );

  Future<({List<SmGroup> opened, ValueNotifier<bool> open})> pump(WidgetTester t, HomeSearchEngine e,
      {bool withSm = true}) async {
    final opened = <SmGroup>[];
    final open = ValueNotifier(false);
    addTearDown(open.dispose);
    await t.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: SingleChildScrollView(
          child: HomeGlobalSearchBar(
            engine: e,
            resultsOpen: open,
            onOpenEntry: (_) async {},
            onOpenClip: (_) async {},
            onOpenSupermarket: withSm ? (g) async => opened.add(g) : null,
          ),
        ),
      ),
    ));
    return (opened: opened, open: open);
  }

  final field = find.byKey(const ValueKey('home_search_field'));

  testWidgets('тез ёзилса — битта қидирув (≈200 мс кутиш), ҳовузлар бир марта, токен сўрови йўқ', (t) async {
    final e = engine(smOn: false);
    await pump(t, e, withSm: false);
    for (final s in ['g', 'gu', 'gur', 'guru', 'guruc', 'guruch']) {
      await t.enterText(field, s);
      await t.pump(const Duration(milliseconds: 60));
    }
    expect(e.queries, isEmpty, reason: 'ёзиш давом этаётганда қидирув йўқ');
    await t.pump(const Duration(milliseconds: 199));
    await t.pump(const Duration(milliseconds: 2));
    expect(e.queries, ['guruch']);
    expect((poolReads, clipReads, tokenReads), (1, 1, 0));

    // Кейинги сўровлар — 0 ўқиш (кеш).
    for (final s in ['пиёз', 'пиёз қизил', 'гуруч']) {
      await t.enterText(field, s);
      await t.pump(const Duration(milliseconds: 250));
    }
    expect(e.queries, ['guruch', 'пиёз', 'пиёз қизил', 'гуруч']);
    expect((poolReads, clipReads, tokenReads), (1, 1, 0));
    expect(find.text('Гуруч тозаловчи'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Супермаркет гуруҳи натижада: тартиб — Супермаркет ТЕПАДА, кейин индекс, видео; босилса — шу гуруҳ',
      (t) async {
    final e = engine();
    final p = await pump(t, e);
    await t.enterText(field, 'пиёз');
    await t.pump(const Duration(milliseconds: 250));
    await t.pump();
    expect(smLoads, 1, reason: 'тегинишда бир марта');
    final entry = find.text('Пиёз қизил');
    final video = find.text('Пиёз видео');
    final group = find.text('Пиёз');
    expect(entry, findsOneWidget);
    expect(video, findsOneWidget);
    expect(group, findsOneWidget);
    // Эга 2026-12-15 «ҳа»: Супермаркет тепада; индекс ва видео ўзаро аввалгидек.
    expect(t.getTopLeft(group).dy, lessThan(t.getTopLeft(entry).dy));
    expect(t.getTopLeft(entry).dy, lessThan(t.getTopLeft(video).dy));
    // Каталог тайёр эди — кечикиб кириш анимацияси йўқ.
    expect(find.byKey(const ValueKey('home_search_late_sm_onion')), findsNothing);
    // Белги — модул номи (мавжуд калит `sm_title`), категория номи — изоҳ.
    expect(find.text('sm_title'), findsOneWidget);
    expect(find.text('Сабзавотлар'), findsOneWidget);
    await t.tap(group);
    await t.pump();
    expect(p.opened.map((g) => g.id), ['onion']);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Супермаркет кечикса: бошқалари кутмай чиқади; гуруҳ кейин ТЕПАГА очилиб киради, қолганлари ўзгармайди',
      (t) async {
    final gate = Completer<void>();
    final e = engine(smGate: gate.future);
    await pump(t, e);
    await t.enterText(field, 'пиёз');
    await t.pump(const Duration(milliseconds: 250));
    await t.pump();
    final entry = find.text('Пиёз қизил');
    final video = find.text('Пиёз видео');
    final group = find.text('Пиёз');
    expect(entry, findsOneWidget, reason: 'Супермаркет кутилмайди');
    expect(video, findsOneWidget);
    expect(group, findsNothing);
    final entryY = t.getTopLeft(entry).dy;

    gate.complete(); // каталог тайёр → шу сўров бир марта қайта ҳисобланади (тармоқсиз)
    // Гуруҳ қурилган БИРИНЧИ кадрда тўхтаймиз (1 мс қадам).
    for (var k = 0; k < 100 && group.evaluate().isEmpty; k++) {
      await t.pump(const Duration(milliseconds: 1));
    }
    expect(e.queries, ['пиёз', 'пиёз'], reason: 'кечиккан Супермаркет учун бир марта қайта ҳисоб');
    expect(group, findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing, reason: 'рўйхат спиннерга алмашмайди');
    final late = find.byKey(const ValueKey('home_search_late_sm_onion'));
    expect(late, findsOneWidget);
    // Биринчи кадрда баландлик ~0 (тўлиқ қатор ~59 px) — остидаги натижалар сакрамайди (1 px ажратувчи + ≤2 px).
    expect(t.getSize(late).height, lessThan(2));
    expect(t.getTopLeft(entry).dy, lessThan(entryY + 3));
    await t.pump(const Duration(milliseconds: 100));
    final mid = t.getSize(late).height;
    expect(mid, greaterThan(0));
    expect(t.getTopLeft(entry).dy, greaterThan(entryY + 1), reason: 'остидагилар силлиқ пастга сурилмоқда');
    await t.pumpAndSettle();
    expect(t.getSize(late).height, greaterThan(mid));
    expect(t.getTopLeft(group).dy, lessThan(t.getTopLeft(entry).dy));
    expect(t.getTopLeft(entry).dy, lessThan(t.getTopLeft(video).dy));
    expect(smLoads, 1);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Супермаркет кечикса ва рўйхат пастга сурилган бўлса — қаторлар сакрамайди; тепага қайтганда киради',
      (t) async {
    final gate = Completer<void>();
    final e = engine(smGate: gate.future, entries: [
      for (var i = 0; i < 12; i++)
        SearchIndexEntry(id: 'p$i', type: SearchIndexEntry.typeMarketAd, moduleId: 'cheap_products_home',
            title: 'Пиёз нави $i', price: 4000),
    ]);
    await pump(t, e);
    await t.enterText(field, 'пиёз');
    await t.pump(const Duration(milliseconds: 250));
    await t.pump();
    final list = find.byType(ListView);
    await t.drag(list, const Offset(0, -120));
    await t.pumpAndSettle();
    final pos = t.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable)).first).position;
    expect(pos.pixels, greaterThan(0));
    final row = find.text('Пиёз нави 4');
    final rowY = t.getTopLeft(row).dy;

    gate.complete();
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 300));
    expect(e.queries, ['пиёз', 'пиёз'], reason: 'кечиккан Супермаркет қайта ҳисоби бажарилди');
    expect(find.text('Пиёз'), findsNothing, reason: 'пастга сурилган — ҳали киритилмайди');
    expect(t.getTopLeft(row).dy, rowY, reason: 'ўқилаётган қатор жойида');

    await t.drag(list, const Offset(0, 400));
    await t.pumpAndSettle();
    expect(pos.pixels, 0);
    final group = find.text('Пиёз');
    expect(group, findsOneWidget, reason: 'тепага қайтди — гуруҳ киритилди');
    expect(t.getTopLeft(group).dy, lessThan(t.getTopLeft(find.text('Пиёз нави 0')).dy));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('onOpenSupermarket йўқ — Супермаркет қидирилмайди ва юкланмайди', (t) async {
    final e = engine();
    await pump(t, e, withSm: false);
    await t.enterText(field, 'пиёз');
    await t.pump(const Duration(milliseconds: 250));
    expect(smLoads, 0);
    expect(find.text('sm_title'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('натижалар панели очиқ — resultsOpen true; тозаланса/1 ҳарф — false', (t) async {
    final p = await pump(t, engine(smOn: false), withSm: false);
    expect(p.open.value, isFalse);
    await t.enterText(field, 'п');
    await t.pump(const Duration(milliseconds: 250));
    expect(p.open.value, isFalse);
    await t.enterText(field, 'пи');
    await t.pump(const Duration(milliseconds: 250));
    expect(p.open.value, isTrue);
    await t.tap(find.byIcon(Icons.close_rounded));
    await t.pump();
    expect(p.open.value, isFalse);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('HomeMarketsBlock — crowdPaused одамчалар қатламига узатилади', (t) async {
    final paused = ValueNotifier(false);
    addTearDown(paused.dispose);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: HomeMarketsBlock(
          onOpen: (_) {},
          isVisible: (_) => true,
          supermarketBasketCard: foodCityHomeCard(context, birthday: false, onTap: () {}),
          loadSupermarketAccess: () async => true,
          loadTaxonomy: () async => MarketTaxonomy.fromMap(const {'version': 1, 'markets': {}}),
          crowdPaused: paused,
        ),
      ),
    )))));
    await t.pumpAndSettle();
    expect(t.widget<HomeCardsCrowdOverlay>(find.byType(HomeCardsCrowdOverlay)).paused, same(paused));
  });

  test('бош экран: қидирув ва одамчалар бир белгидан (натижалар очиқ — анимация тўхтайди)', () {
    final src = File('lib/features/home/home_screen.dart').readAsStringSync();
    expect(src.contains('resultsOpen: _searchResultsOpen,'), isTrue);
    // Тур (эга 2026-12-17): одамчалар қидирув натижалари очиқ ЁКИ тур очиқ бўлганда тўхтайди — битта белги.
    expect(src.contains('crowdPaused: _crowdPaused,'), isTrue);
    expect(src.contains('_crowdPaused.value = _searchResultsOpen.value || _tourActive.value'), isTrue);
    expect(src.contains('_searchResultsOpen.addListener(_syncCrowdPaused)'), isTrue);
    expect(src.contains('onOpenSupermarket: _openSearchSmGroup,'), isTrue);
    final open = src.substring(src.indexOf('Future<void> _openSearchSmGroup('), src.indexOf('openSmGroupDirect(Navigator.of(context), groupId: group.id)'));
    expect(open.contains("HomeModuleGate.canOpen('supermarket')"), isTrue, reason: 'Супермаркет карточкасининг ўша дарвозаси');
  });
}
