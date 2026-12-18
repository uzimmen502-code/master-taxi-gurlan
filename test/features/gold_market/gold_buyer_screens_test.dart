// «Тилла бозори» харидор экранлари 1–5 (P3, эга 2026-12-18 тасдиқлаган дизайн, 5-экран — А вариант).
// Манбалар сохта (GoldDeps): Firebase'сиз. Матнлар — lang калитлари (тестда таржима юкланмайди → калитнинг ўзи).
import 'dart:async';

import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/core/geo/geo_names.dart';
import 'package:ava_gurlan/models/geo_area.dart' show GeoDistrict, GeoRegion;
import 'package:ava_gurlan/core/geo/module_geo_policy.dart';
import 'package:ava_gurlan/core/geo/ring_query.dart';
import 'package:ava_gurlan/features/favorites/data/favorites_repository.dart';
import 'package:ava_gurlan/features/favorites/domain/favorite_ref.dart';
import 'package:ava_gurlan/features/favorites/favorites_controller.dart';
import 'package:ava_gurlan/features/gold_market/data/gold_deps.dart';
import 'package:ava_gurlan/features/gold_market/data/gold_market_stats.dart';
import 'package:ava_gurlan/features/gold_market/domain/gold_market.dart';
import 'package:ava_gurlan/features/gold_market/screens/gold_item_screen.dart';
import 'package:ava_gurlan/features/gold_market/screens/gold_market_entry_screen.dart';
import 'package:ava_gurlan/features/gold_market/screens/gold_search_screen.dart';
import 'package:ava_gurlan/features/gold_market/screens/gold_selected_screen.dart';
import 'package:ava_gurlan/features/gold_market/screens/gold_seller_screen.dart';
import 'package:ava_gurlan/features/gold_market/screens/gold_showcase_screen.dart';
import 'package:ava_gurlan/features/gold_market/widgets/gold_widgets.dart' show GoldAddButton, goldSplitTwoLines;
import 'package:ava_gurlan/features/markets/data/market_listings_source.dart';
import 'package:ava_gurlan/features/markets/data/market_search.dart';
import 'package:ava_gurlan/features/markets/domain/market_taxonomy.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_shop.dart';
import 'package:ava_gurlan/features/tv_market/services/shop_stats_recorder.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_clip_owner.dart';
import 'package:ava_gurlan/l10n/app_localizations.dart';
import 'package:ava_gurlan/services/contact_reveal_service.dart';
import 'package:ava_gurlan/utils/locale_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

const _me = '998901234567';

Map<String, dynamic> _doc(String cat, String title, int price, Map<String, Object> attrs,
        {String status = 'active', String landmark = '', String ownerUid = 'seller-uid'}) =>
    {
      'ownerPhone': '998907654321',
      'ownerUid': ownerUid,
      'ownerName': 'Дўкон',
      'sellerName': 'Дилноза',
      'title': title,
      'price': price,
      'photoUrls': ['https://img.test/$title.jpg'],
      'photoThumbs': ['https://img.test/$title-t.jpg'],
      'photoZoom': ['https://img.test/$title-z.jpg'],
      'market': 'gold',
      'category': cat,
      'attrs': attrs,
      'status': status,
      'districtId': 'gurlan',
      'districtLabel': 'Гурлан',
      'kind': 'product',
      if (landmark.isNotEmpty) 'landmark': landmark,
    };

Map<String, Map<String, dynamic>> _seed() => {
      'abcdefgh1234': _doc('earrings', 'E1', 4860000, {'weight_mg': 3240, 'purity': '585', 'stone': 'cubic_zirconia'},
          landmark: 'Бозор ёнида'),
      'e2': _doc('earrings', 'E2', 5240000, {'weight_mg': 3500, 'purity': '750', 'stone': 'diamond'}),
      'e3': _doc('earrings', 'E3', 4520000, {'weight_mg': 2980, 'purity': 'unknown', 'stone': 'none'}),
      'e4': _doc('earrings', 'E4', 7980000, {'weight_mg': 3100, 'purity': '585'}),
      'e5': _doc('earrings', 'E5', 5360000, {'weight_mg': 3360, 'purity': '585', 'stone': 'pearl'}),
      'r1': _doc('rings', 'R1', 5420000, {'weight_mg': 2500, 'purity': '585', 'stone': 'diamond'}),
      'sold': _doc('earrings', 'S1', 3900000, {'weight_mg': 2000}, status: 'sold'),
    };

class _Source implements MarketListingSource {
  _Source(this.docs);
  final Map<String, Map<String, dynamic>> docs;
  final calls = <String>[];

  @override
  RingFetcher<TvShopItem> fetcher(MarketFilter filter) => (districts, startAfter, limit) async {
        calls.add('${filter.market}/${filter.category}/$limit');
        final all = [
          for (final e in docs.entries)
            if (e.value['status'] == 'active' &&
                e.value['market'] == filter.market &&
                e.value['category'] == filter.category &&
                districts.contains(e.value['districtId']))
              TvShopItem.fromMap(e.key, e.value),
        ];
        final from = startAfter is int ? startAfter : 0;
        final page = all.skip(from).take(limit).toList();
        return RingFetchResult(page, from + page.length);
      };

  @override
  Future<List<String>> districtsOf(String regionId) async => regionId == 'xorazm' ? ['gurlan'] : const [];

  @override
  Future<MarketSearchPage> search(MarketSearchRequest request, {Object? startAfter}) async => MarketSearchPage.empty;
}

class _FavRepo implements FavoritesRepository {
  _FavRepo(this.docs);
  final Map<String, Map<String, dynamic>> docs;
  final ctrl = StreamController<List<FavoriteRef>>.broadcast();
  final List<FavoriteRef> list = [];
  int adds = 0;
  int removes = 0;

  /// Берилса — ёзув шу тугагунча «кутади» (тез қайта босиш синови).
  Completer<void>? gate;

  void emit() => ctrl.add(List.of(list));

  @override
  Stream<List<FavoriteRef>> watch(String uid) => ctrl.stream;

  @override
  Future<void> add(String uid, FavoriteRef ref) async {
    adds++;
    final g = gate;
    if (g != null) await g.future;
    list.insert(0, ref);
    emit();
  }

  @override
  Future<void> remove(String uid, String key) async {
    removes++;
    list.removeWhere((f) => f.key == key);
    emit();
  }

  @override
  Future<Map<String, Map<String, dynamic>?>> fetchSources(List<FavoriteRef> refs) async =>
      {for (final r in refs) r.key: docs[r.itemId]};
}

class _Reveal extends ContactRevealService {
  _Reveal(this.handler);
  final Future<ContactRevealResult> Function() handler;
  int calls = 0;

  @override
  Future<ContactRevealResult> reveal({required String kind, required String id}) {
    calls++;
    return handler();
  }
}

class _Env {
  _Env({Map<String, Map<String, dynamic>>? docs, GoldMarketStats? stats, ContactRevealService? reveal})
      : docs = docs ?? _seed() {
    source = _Source(this.docs);
    repo = _FavRepo(this.docs);
    fav = FavoritesController(repository: repo, uidStream: uid.stream)..ensureStarted();
    uid.add(_me);
    deps = GoldDeps(
      source: source,
      loadTaxonomy: () async => MarketTaxonomy.empty,
      loadStats: () async => stats ?? GoldMarketStats.empty,
      loadItem: (id) async => this.docs.containsKey(id) ? TvShopItem.fromMap(id, this.docs[id]!) : null,
      favorites: fav,
      revealService: reveal,
      scope: () => const GeoScope(level: GeoLevel.nation, area: GeoArea(regionId: 'xorazm', districtId: 'gurlan')),
      dial: (p) async {
        dialed.add(p);
        return true;
      },
      openUrl: (u) async {
        urls.add(u);
        return true;
      },
      openChat: (_, item) async {
        chats.add(item.id);
        return true;
      },
      openAdd: (_, category) async {
        adds++;
        addCategories.add(category);
      },
      myPhone: () async => _me,
    );
  }

  final Map<String, Map<String, dynamic>> docs;
  final uid = StreamController<String>(sync: true);
  late final _Source source;
  late final _FavRepo repo;
  late final FavoritesController fav;
  late final GoldDeps deps;
  final dialed = <String>[];
  final urls = <String>[];
  final chats = <String>[];
  var adds = 0;

  /// Қизил «+» қайси бўлим билан босилди (1-экран — `null`, витрина — кўринаётган бўлим).
  final addCategories = <String?>[];

  TvShopItem item(String id) => TvShopItem.fromMap(id, docs[id]!);

  void favorite(List<String> ids) {
    repo.list
      ..clear()
      ..addAll([for (final id in ids) FavoriteRef.fromShopItem(item(id))]);
    repo.emit();
  }
}

/// Ҳеч бир экранда сават белгиси йўқ (§18).
void _expectNoCart() {
  for (final icon in const [
    Icons.shopping_cart,
    Icons.shopping_cart_outlined,
    Icons.shopping_cart_rounded,
    Icons.add_shopping_cart,
    Icons.add_shopping_cart_rounded,
    Icons.remove_shopping_cart_outlined,
    Icons.shopping_basket_outlined,
    Icons.shopping_bag_outlined,
  ]) {
    expect(find.byIcon(icon), findsNothing, reason: 'сават белгиси: $icon');
  }
}

/// Ҳақиқий таржималар билан (uz_Cyrl): 3 тилли калитлар ва `{param}` шаблонлари ҳам текширилади.
Future<void> _pump(WidgetTester t, Widget screen) async {
  await t.binding.setSurfaceSize(const Size(400, 860));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(
    locale: LocaleUtils.uzCyrl,
    supportedLocales: LocaleUtils.supportedAppLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: screen,
  ));
  await t.pumpAndSettle();
}

String _badge(WidgetTester t) {
  final texts = find.descendant(of: find.byKey(const ValueKey('gold-fav-count')), matching: find.byType(Text));
  return texts.evaluate().isEmpty ? '' : (texts.evaluate().first.widget as Text).data ?? '';
}

void main() {
  // Тил файли кеши — биринчи юклаш fake-async зонасидан ташқарида (ҳақиқий async); кейин делегат синхрон.
  setUpAll(() async {
    expect(await AppLocalizations.strings('uz_Cyrl'), isNotNull);
  });

  setUp(() {
    ShopStatsRecorder.sink = (_) async {};
    ShopStatsRecorder.resetForTest();
    tvMyAuthUidOverride = () => 'buyer-uid';
    GoldShowcaseScreen.liveCount = 0;
  });
  tearDown(() {
    ShopStatsRecorder.sink = null;
    tvMyAuthUidOverride = null;
  });

  group('соф қоидалар', () {
    test('эълон рақами — ID нинг 8 белгиси, катта ҳарф (D16); қисқа ID — ўзи', () {
      expect(goldListingNumber('abcdefgh1234'), 'ABCDEFGH');
      expect(goldListingNumber(' xy9 '), 'XY9');
      expect(goldListingNumber('12345678'), '12345678');
      expect(goldListingNumber(''), '');
    });

    test('3+2 тўр: ёлғиз карточка қолмайди', () {
      expect(goldGridRows(0), isEmpty);
      expect(goldGridRows(1), [1]);
      expect(goldGridRows(2), [2]);
      expect(goldGridRows(3), [3]);
      expect(goldGridRows(4), [2, 2]);
      expect(goldGridRows(5), [3, 2]);
      expect(goldGridRows(6), [3, 3]);
      expect(goldGridRows(7), [3, 2, 2]);
      expect(goldGridRows(9), [3, 2, 2, 2]);
      for (var n = 1; n <= 30; n++) {
        final rows = goldGridRows(n);
        expect(rows.fold<int>(0, (a, b) => a + b), n, reason: 'n=$n');
        expect(rows.every((r) => r >= 2 && r <= 3) || n == 1, isTrue, reason: 'n=$n $rows');
      }
    });

    test('бўлим номи сўз бўйича 2 қаторга (сўз бўлинмайди)', () {
      expect(goldSplitTwoLines('Сирғалар'), ['Сирғалар']);
      expect(goldSplitTwoLines('Бўйин занжирлари'), ['Бўйин', 'занжирлари']);
      expect(goldSplitTwoLines('Бошқа тилла буюмлар'), ['Бошқа тилла', 'буюмлар']);
      expect(goldSplitTwoLines('  a   b  '), ['a', 'b']);
      expect(goldSplitTwoLines(''), ['']);
    });

    test('солиштириш танлови: 2 тагача, учинчиси энг эскисини алмаштиради, қайта босилса бекор, такрор йўқ', () {
      var p = <String>[];
      p = goldTogglePick(p, 'a');
      p = goldTogglePick(p, 'b');
      expect(p, ['a', 'b']);
      p = goldTogglePick(p, 'c');
      expect(p, ['b', 'c']);
      p = goldTogglePick(p, 'c');
      expect(p, ['b']);
      p = goldTogglePick(p, 'b');
      expect(p, isEmpty);
    });

    test('таксономия v7: бўлим imageUrl (фақат https) ва subtitle; эски ҳужжат — бўш', () {
      Map<String, String> n(String s) => {'uz_Cyrl': s, 'uz_Latn': s, 'ru': s};
      final t = MarketTaxonomy.fromMap({
        'version': 7,
        'markets': {
          'gold': {
            'moduleId': 'gold_market',
            'order': 70,
            'names': n('Тилла'),
            'categories': [
              {'id': 'earrings', 'names': n('Сирғалар'), 'imageUrl': 'https://cdn.test/e.webp', 'subtitle': n('Изоҳ')},
              {'id': 'rings', 'names': n('Узуклар'), 'imageUrl': 'http://bad/e.webp'},
              {'id': 'sets', 'names': n('Комплектлар')},
            ],
          },
        },
      });
      final g = t.market('gold')!;
      expect(g.category('earrings')!.imageUrl, 'https://cdn.test/e.webp');
      expect(g.category('earrings')!.subtitleText('ru'), 'Изоҳ');
      expect(g.category('rings')!.imageUrl, '', reason: 'https бўлмаса — ассет');
      expect(g.category('sets')!.subtitleText('uz_Cyrl'), '');
    });
  });

  group('1-экран', () {
    testWidgets('10 бўлим тартибда, нарх/вазн йўқ, сават йўқ; бўлим → витрина; «+» → форма', (t) async {
      final env = _Env();
      await _pump(t, GoldMarketEntryScreen(deps: env.deps));
      final tops = <Offset>[];
      for (final id in kGoldCategoryIds) {
        final f = find.byKey(ValueKey('gold-cat-$id'));
        await t.scrollUntilVisible(f, 80, scrollable: find.byType(Scrollable).first);
        expect(f, findsOneWidget, reason: id);
        tops.add(t.getTopLeft(f) + Offset(0, t.state<ScrollableState>(find.byType(Scrollable).first).position.pixels));
      }
      // Қатор-қатор, чапдан ўнгга (2 устун × 5 қатор).
      for (var i = 0; i < tops.length; i += 2) {
        expect(tops[i].dy, moreOrLessEquals(tops[i + 1].dy, epsilon: 1), reason: 'бир қатор $i');
        expect(tops[i].dx, lessThan(tops[i + 1].dx));
        if (i > 0) expect(tops[i].dy, greaterThan(tops[i - 2].dy));
      }
      expect(find.textContaining('сўм'), findsNothing, reason: '1-экранда нарх йўқ');
      expect(find.textContaining(' г'), findsNothing, reason: '1-экранда вазн йўқ');
      expect(find.textContaining('585'), findsNothing, reason: '1-экранда проба йўқ');
      expect(find.text('Сирғалар'), findsOneWidget, reason: 'APK калити (таксономия v7 ҳали йўқ)');
      _expectNoCart();
      await t.tap(find.byKey(const ValueKey('gold-add')));
      expect(env.adds, 1);
      await t.scrollUntilVisible(find.byKey(const ValueKey('gold-cat-rings')), -80,
          scrollable: find.byType(Scrollable).first);
      await t.tap(find.byKey(const ValueKey('gold-cat-rings')));
      await t.pumpAndSettle();
      expect(find.byType(GoldShowcaseScreen), findsOneWidget);
      expect(find.text('2/10'), findsOneWidget, reason: 'Узуклар — 2-бўлим');
    });
  });

  group('1-экран баннер (лид 2026-12-18): матн фақат чап ярмида, расм устига чиқмайди', () {
    for (final width in const [320.0, 360.0, 412.0]) {
      for (final scale in const [1.0, 1.15]) {
        testWidgets('кенглик $width, шрифт ×$scale', (t) async {
          final env = _Env();
          await t.binding.setSurfaceSize(Size(width, 800));
          addTearDown(() => t.binding.setSurfaceSize(null));
          await t.pumpWidget(MaterialApp(
            locale: LocaleUtils.uzCyrl,
            supportedLocales: LocaleUtils.supportedAppLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            builder: (c, child) =>
                MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
            home: GoldMarketEntryScreen(deps: env.deps),
          ));
          await t.pumpAndSettle();
          final banner = t.getRect(find.byKey(const ValueKey('gold-banner')));
          final title = t.getRect(find.byKey(const ValueKey('gold-banner-title')));
          final sub = t.getRect(find.byKey(const ValueKey('gold-banner-subtitle')));
          expect(banner.width / banner.height, moreOrLessEquals(3, epsilon: 0.05), reason: 'ассет нисбати 3:1');
          expect(title.right, lessThanOrEqualTo(banner.center.dx), reason: 'сарлавҳа чап ярмида');
          expect(sub.right, lessThanOrEqualTo(banner.center.dx), reason: 'шиор чап ярмида');
          expect(title.top, greaterThanOrEqualTo(banner.top));
          expect(sub.bottom, lessThanOrEqualTo(banner.bottom));
          expect(t.takeException(), isNull, reason: 'тошиб кетиш йўқ');
        });
      }
    }
  });

  group('2-экран витрина', () {
    testWidgets('бўлим чипи «1/10», катта расм пейжери, «3,24 г · 585 · …», нарх; кейинги бўлим «…сўмдан»', (t) async {
      final env = _Env(stats: GoldMarketStats.fromMap({
        'categories': {
          'rings': {'minPrice': 5420000, 'count': 1},
        },
      }));
      await _pump(t, GoldShowcaseScreen(initialCategory: 'earrings', deps: env.deps));
      expect(find.text('1/10'), findsOneWidget);
      expect(find.byKey(const ValueKey('gold-pager-earrings')), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('gold-summary-abcdefgh1234'))).data, '3,24 г · 585 · Циркон');
      expect(t.widget<Text>(find.byKey(const ValueKey('gold-price-abcdefgh1234'))).data, contains('4 860 000'));
      expect(find.text('Аёллар ва қизлар учун зеб-зийнат'), findsOneWidget, reason: 'бўлим изоҳи (APK калити)');
      // Кейинги бўлим (Узуклар) — сервер статистикаси бор.
      expect(t.widget<Text>(find.byKey(const ValueKey('gold-from-rings'))).data, '5 420 000 сўмдан');
      // Сотилган эълон витринада йўқ.
      expect(find.byKey(const ValueKey('gold-item-photo-sold')), findsNothing);
      _expectNoCart();
      // Горизонтал суриш — кейинги эълон.
      await t.drag(find.byKey(const ValueKey('gold-pager-earrings')), const Offset(-380, 0));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('gold-summary-e2')), findsOneWidget);
    });

    testWidgets('статистика йўқ — «…сўмдан» қатори кўрсатилмайди; бўш бўлим — дўстона ҳолат', (t) async {
      final env = _Env();
      await _pump(t, GoldShowcaseScreen(initialCategory: 'neck_chains', deps: env.deps));
      expect(find.text('3/10'), findsOneWidget);
      expect(find.byKey(const ValueKey('gold-empty-neck_chains')), findsOneWidget);
      expect(find.byKey(const ValueKey('gold-next-sets')), findsOneWidget);
      expect(find.byKey(const ValueKey('gold-from-sets')), findsNothing);
    });

    testWidgets('охирги бўлим (10/10) — кейинги бўлим карточкаси йўқ', (t) async {
      final env = _Env();
      await _pump(t, GoldShowcaseScreen(initialCategory: 'other_gold', deps: env.deps));
      expect(find.text('10/10'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('gold-next-')),
          findsNothing);
    });

    testWidgets('❤ ҳисоблагични янгилайди, икки марта қўшилмайди, қайта босилса чиқади', (t) async {
      final env = _Env();
      await _pump(t, GoldShowcaseScreen(initialCategory: 'earrings', deps: env.deps));
      expect(_badge(t), '');
      final heart = find.byKey(const ValueKey('gold-heart-tv_shop_items_abcdefgh1234'));
      await t.tap(heart);
      await t.pumpAndSettle();
      expect(_badge(t), '1');
      expect(env.repo.adds, 1);
      expect(env.fav.countForMarket('gold'), 1);
      await t.tap(heart);
      await t.pumpAndSettle();
      expect(_badge(t), '');
      expect(env.repo.removes, 1);
      expect(env.repo.adds, 1, reason: 'қайта босиш = олиб ташлаш, янги қўшиш эмас');
      // Сервер жавоби кутилаётганда яна босиш — ўтказиб юборилади (контроллер «band» ҳолати): битта ёзув.
      final gate = Completer<void>();
      env.repo.gate = gate;
      await t.tap(heart);
      await t.pump();
      expect(_badge(t), '1', reason: 'оптимистик');
      await t.tap(heart);
      await t.pump();
      gate.complete();
      await t.pumpAndSettle();
      expect(env.repo.adds, 2);
      expect(env.repo.removes, 1, reason: 'иккинчи тез босиш ўтказиб юборилди');
      expect(env.fav.countForMarket('gold'), 1);
      expect(_badge(t), '1');
    });

    testWidgets('→ батафсил; батафсилда «Вариантлар» — шу бўлимнинг бошқа эълонлари (янги ўқишсиз)', (t) async {
      final env = _Env();
      await _pump(t, GoldShowcaseScreen(initialCategory: 'earrings', deps: env.deps));
      final calls = env.source.calls.length;
      await t.tap(find.byKey(const ValueKey('gold-open-abcdefgh1234')));
      await t.pumpAndSettle();
      expect(find.byType(GoldItemScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('gold-crumb')), findsOneWidget);
      await t.scrollUntilVisible(find.byKey(const ValueKey('gold-variants')), 200,
          scrollable: find.byType(Scrollable).last);
      expect(find.byKey(const ValueKey('gold-variant-e2')), findsOneWidget);
      expect(find.byKey(const ValueKey('gold-variant-abcdefgh1234')), findsNothing, reason: 'ўзи эмас');
      expect(find.byKey(const ValueKey('gold-variant-r1')), findsNothing, reason: 'бошқа бўлим эмас');
      expect(env.source.calls.length, calls, reason: 'вариантлар витрина пулидан');
      _expectNoCart();
    });
  });

  group('3-экран батафсил', () {
    testWidgets('Проба / Вазн / Тош қатори, нарх, «сотувчи киритган» изоҳи, боғланиш → 5-экран', (t) async {
      final env = _Env();
      await _pump(t, GoldItemScreen(item: env.item('abcdefgh1234'), deps: env.deps));
      String cell(String key) => find
          .descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text))
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .join('|');
      expect(cell('gold-row-purity'), 'Проба|585');
      expect(cell('gold-row-weight'), 'Вазн|3,24 г');
      expect(cell('gold-row-stone'), 'Тош|Циркон');
      expect(t.widget<Text>(find.byKey(const ValueKey('gold-item-price'))).data, contains('4 860 000'));
      expect(find.byKey(const ValueKey('gold-seller-note')), findsOneWidget);
      expect(find.text('Проба, вазн ва тош — сотувчи киритган, AVA текширмаган.'), findsOneWidget);
      expect(find.text('Тилла бозори'), findsOneWidget, reason: 'нон ушоғи');
      expect(t.widget<Text>(find.byKey(const ValueKey('gold-crumb'))).data, 'Сирғалар');
      expect(find.byKey(const ValueKey('gold-report')), findsOneWidget, reason: 'мавжуд шикоят варағи');
      _expectNoCart();
      await t.tap(find.byKey(const ValueKey('gold-contact')));
      await t.pumpAndSettle();
      expect(find.byType(GoldSellerScreen), findsOneWidget);
    });

    testWidgets('номаълум проба / тошсиз — ёзилади; йўқ майдон — «—»', (t) async {
      final env = _Env();
      await _pump(t, GoldItemScreen(item: env.item('e3'), deps: env.deps));
      expect(find.descendant(of: find.byKey(const ValueKey('gold-row-purity')), matching: find.text('Номаълум')),
          findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('gold-row-stone')), matching: find.text('Тошсиз')),
          findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await _pump(t, GoldItemScreen(item: env.item('e4'), deps: env.deps));
      expect(find.descendant(of: find.byKey(const ValueKey('gold-row-stone')), matching: find.text('—')), findsOneWidget);
    });

    testWidgets('рўйхатда фаол, лекин аслида сотилган — «сотувда эмас», боғланиш тугмаси йўқ', (t) async {
      final docs = _seed();
      final env = _Env(docs: docs);
      final stale = env.item('e2');
      docs['e2'] = {...docs['e2']!, 'status': 'sold'};
      await _pump(t, GoldItemScreen(item: stale, deps: env.deps));
      expect(find.byKey(const ValueKey('gold-not-for-sale')), findsOneWidget);
      expect(find.byKey(const ValueKey('gold-contact')), findsNothing);
    });
  });

  group('4-экран танланган дизайнлар', () {
    testWidgets('фақат тилла ❤, 3+2, вазн ва нарх, ×, «Мавжуд эмас»; сават йўқ', (t) async {
      final env = _Env();
      await _pump(t, GoldSelectedScreen(deps: env.deps));
      env.favorite(['abcdefgh1234', 'e2', 'e3', 'e4', 'e5']);
      env.repo.list.add(const FavoriteRef(collection: 'tv_shop_items', itemId: 'meat1', market: 'meat'));
      env.repo.emit();
      await t.pumpAndSettle();
      expect(find.text('Танланган дизайнлар (5)'), findsOneWidget, reason: 'тепа қатор: фақат тилла ❤ сони');
      expect(_badge(t), '5');
      for (final id in ['abcdefgh1234', 'e2', 'e3', 'e4', 'e5']) {
        expect(find.byKey(ValueKey('gold-sel-tv_shop_items_$id')), findsOneWidget, reason: id);
      }
      expect(find.byKey(const ValueKey('gold-sel-tv_shop_items_meat1')), findsNothing, reason: 'бошқа бозор ❤');
      // 3+2: биринчи 3 таси бир қаторда.
      final y = [for (final id in ['abcdefgh1234', 'e2', 'e3', 'e4', 'e5']) t.getTopLeft(find.byKey(ValueKey('gold-sel-tv_shop_items_$id'))).dy];
      expect(y[0], y[1]);
      expect(y[1], y[2]);
      expect(y[3], greaterThan(y[2]));
      expect(y[3], y[4]);
      expect(t.widget<Text>(find.byKey(const ValueKey('gold-sel-weight-tv_shop_items_abcdefgh1234'))).data, '3,24 г');
      expect(t.widget<Text>(find.byKey(const ValueKey('gold-sel-price-tv_shop_items_abcdefgh1234'))).data,
          contains('4 860 000'));
      _expectNoCart();
      // ×
      await t.tap(find.byKey(const ValueKey('gold-remove-tv_shop_items_e5')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('gold-sel-tv_shop_items_e5')), findsNothing);
      expect(env.repo.removes, 1);
      // Сотилиб кетган ❤ — «Мавжуд эмас».
      env.repo.list.insert(0, FavoriteRef.fromShopItem(env.item('sold')));
      env.repo.emit();
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('gold-unavailable-tv_shop_items_sold')), findsOneWidget);
    });

    testWidgets('солиштириш: 2 тасини танлаш → ёнма-ён; «Шу маҳсулотни танлаш» → 5-экран; орқага — танлов сақланган',
        (t) async {
      final env = _Env();
      await _pump(t, GoldSelectedScreen(deps: env.deps));
      env.favorite(['abcdefgh1234', 'e2', 'e3']);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('gold-compare')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('gold-pick-hint')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('gold-sel-photo-tv_shop_items_abcdefgh1234')));
      await t.pumpAndSettle();
      expect(find.byType(GoldCompareScreen), findsNothing);
      await t.tap(find.byKey(const ValueKey('gold-sel-photo-tv_shop_items_e3')));
      await t.pumpAndSettle();
      expect(find.byType(GoldCompareScreen), findsOneWidget);
      final a = t.getTopLeft(find.byKey(const ValueKey('gold-compare-abcdefgh1234')));
      final b = t.getTopLeft(find.byKey(const ValueKey('gold-compare-e3')));
      expect(a.dy, b.dy, reason: 'ёнма-ён');
      expect(a.dx, lessThan(b.dx));
      _expectNoCart();
      // Орқага — танлов сақланган (2/2).
      await t.tap(find.byKey(const ValueKey('gold-back')).last);
      await t.pumpAndSettle();
      expect(find.byType(GoldCompareScreen), findsNothing);
      expect(find.byKey(const ValueKey('gold-pick-hint')), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(2));
      // Қайта солиштириш → танлаш → сотувчи.
      await t.tap(find.byKey(const ValueKey('gold-compare')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('gold-choose-e3')));
      await t.pumpAndSettle();
      expect(find.byType(GoldSellerScreen), findsOneWidget);
    });

    testWidgets('2 тадан кам мавжуд дизайн — хабар; роппа-роса 2 та — дарҳол солиштириш', (t) async {
      final env = _Env();
      await _pump(t, GoldSelectedScreen(deps: env.deps));
      env.favorite(['abcdefgh1234']);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('gold-compare')));
      await t.pump();
      expect(find.text('Солиштириш учун камида 2 та дизайн танланг'), findsOneWidget);
      env.favorite(['abcdefgh1234', 'e2']);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('gold-compare')));
      await t.pumpAndSettle();
      expect(find.byType(GoldCompareScreen), findsOneWidget);
    });

    testWidgets('«Яна дизайнлар» → витрина (стекда бўлмаса — ўрнида очилади), ❤ лар сақланади', (t) async {
      final env = _Env();
      await _pump(t, GoldSelectedScreen(deps: env.deps));
      env.favorite(['r1']);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('gold-more')));
      await t.pumpAndSettle();
      expect(find.byType(GoldShowcaseScreen), findsOneWidget);
      expect(find.text('2/10'), findsOneWidget, reason: 'биринчи танланган дизайн бўлими — Узуклар');
      expect(_badge(t), '1');
    });

    testWidgets('витринадан келинган бўлса «Яна дизайнлар» — витринага ҚАЙТАДИ (янги нусха эмас)', (t) async {
      final env = _Env();
      await _pump(t, GoldShowcaseScreen(initialCategory: 'earrings', deps: env.deps));
      env.favorite(['abcdefgh1234']);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('gold-fav-count')));
      await t.pumpAndSettle();
      expect(find.byType(GoldSelectedScreen), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('gold-more')));
      await t.pumpAndSettle();
      expect(find.byType(GoldSelectedScreen), findsNothing);
      expect(find.byType(GoldShowcaseScreen), findsOneWidget);
      expect(GoldShowcaseScreen.liveCount, 1);
    });
  });

  group('5-экран маҳсулот эгаси (А вариант)', () {
    late List<MethodCall> clip;
    setUp(() {
      clip = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform,
          (call) async {
        if (call.method == 'Clipboard.setData') clip.add(call);
        return null;
      });
    });
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    // Эга 2026-12-18: «Рақамни нусхалаш» олиб ташланди — ўрнида ихчам қатор «Манзилни кўриш» + «Ёзиш».
    testWidgets('ниқоб → «Қўнғироқ» (revealContact) → рақам кўринади ва терилади; нусхалаш тугмаси йўқ; қаторда харита + ёзиш', (t) async {
      final reveal = _Reveal(() async => const ContactRevealResult(phone: '998907654321', used: 1, limit: 50));
      final env = _Env(reveal: reveal);
      await _pump(t, GoldSellerScreen(item: env.item('abcdefgh1234'), deps: env.deps));
      expect(t.widget<Text>(find.byKey(const ValueKey('gold-phone'))).data, kGoldMaskedPhone);
      expect(t.widget<Text>(find.byKey(const ValueKey('gold-listing-no'))).data, 'Эълон № ABCDEFGH');
      expect(t.widget<Text>(find.byKey(const ValueKey('gold-seller-place'))).data, contains('Гурлан'));
      expect(find.text('Мўлжал: Бозор ёнида'), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('gold-seller-name'))).data, 'Дилноза');
      expect(find.byKey(const ValueKey('gold-seller-landmark')), findsOneWidget);
      expect(find.byKey(const ValueKey('gold-map')), findsOneWidget);
      expect(find.byKey(const ValueKey('gold-reveal-hint')), findsOneWidget);
      expect(find.text('Рақам «Қўнғироқ қилиш» босилганда очилади'), findsOneWidget);
      expect(find.byKey(const ValueKey('gold-seller-note-full')), findsOneWidget);
      expect(find.byKey(const ValueKey('gold-copy')), findsNothing);
      // «Манзилни кўриш» ва «Ёзиш» — бир қаторда, бир хил баландликда.
      final mapBox = t.getRect(find.byKey(const ValueKey('gold-map')));
      final writeBox = t.getRect(find.byKey(const ValueKey('gold-write')));
      expect(mapBox.top, writeBox.top);
      expect(mapBox.right, lessThan(writeBox.left));
      _expectNoCart();
      await t.tap(find.byKey(const ValueKey('gold-call')));
      await t.pumpAndSettle();
      expect(reveal.calls, 1);
      expect(env.dialed, ['998907654321']);
      expect(t.widget<Text>(find.byKey(const ValueKey('gold-phone'))).data, '+998 90 765 43 21');
      expect(find.byKey(const ValueKey('gold-reveal-hint')), findsNothing);
      await t.tap(find.byKey(const ValueKey('gold-call')));
      await t.pumpAndSettle();
      expect(reveal.calls, 1, reason: 'очилган рақам қайта сўралмайди');
      expect(env.dialed, ['998907654321', '998907654321']);
      expect(clip, isEmpty, reason: 'нусхалаш йўқ');
      await t.tap(find.byKey(const ValueKey('gold-write')));
      await t.pumpAndSettle();
      expect(env.chats, ['abcdefgh1234']);
      await t.tap(find.byKey(const ValueKey('gold-map')));
      await t.pumpAndSettle();
      expect(env.urls.single, startsWith('https://www.google.com/maps/search/?api=1&query='));
      expect(Uri.decodeComponent(env.urls.single), contains('Бозор ёнида'));
    });

    testWidgets('кунлик чеклов — хабар, рақам ниқобда қолади, терилмайди', (t) async {
      final reveal = _Reveal(() async => throw const ContactRevealException('REVEAL_LIMIT', limit: 50));
      final env = _Env(reveal: reveal);
      await _pump(t, GoldSellerScreen(item: env.item('e2'), deps: env.deps));
      expect(find.byKey(const ValueKey('gold-map')), findsNothing, reason: 'мўлжал йўқ — «Манзилни кўриш» йўқ');
      // Қаторда фақат «Ёзиш» қолади — тўлиқ эн (қўнғироқ тугмаси билан бир хил).
      expect(t.getRect(find.byKey(const ValueKey('gold-write'))).width,
          t.getRect(find.byKey(const ValueKey('gold-call'))).width);
      await t.tap(find.byKey(const ValueKey('gold-call')));
      await t.pumpAndSettle();
      expect(find.text('Бугунги чеклов тугади (50 та рақам). Эртага қайта уриниб кўринг.'), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('gold-phone'))).data, kGoldMaskedPhone);
      expect(clip, isEmpty);
      expect(env.dialed, isEmpty);
    });

    testWidgets('сотилган эълон — «сотувда эмас», рақам тугмалари йўқ, «Ёзиш» қолади', (t) async {
      final reveal = _Reveal(() async => const ContactRevealResult(phone: '998907654321'));
      final env = _Env(reveal: reveal);
      await _pump(t, GoldSellerScreen(item: env.item('sold'), deps: env.deps));
      expect(find.byKey(const ValueKey('gold-seller-not-for-sale')), findsOneWidget);
      expect(find.byKey(const ValueKey('gold-call')), findsNothing);
      expect(find.byKey(const ValueKey('gold-copy')), findsNothing);
      expect(find.byKey(const ValueKey('gold-phone')), findsNothing);
      expect(find.byKey(const ValueKey('gold-write')), findsOneWidget);
      expect(reveal.calls, 0);
    });

    testWidgets('ҳудуд номи маълум бўлса — «Хоразм вилояти, Гурлан тумани» (эълондаги ID бўйича)', (t) async {
      GeoNames.remember(
        regions: const [GeoRegion(id: 'xorazm', name: 'Хоразм вилояти')],
        districts: const [GeoDistrict(id: 'gurlan', regionId: 'xorazm', name: 'Гурлан тумани')],
      );
      addTearDown(GeoNames.reset);
      final docs = _seed();
      docs['e2'] = {...docs['e2']!, 'regionId': 'xorazm'};
      final env = _Env(docs: docs);
      await _pump(t, GoldSellerScreen(item: env.item('e2'), deps: env.deps));
      expect(t.widget<Text>(find.byKey(const ValueKey('gold-seller-place'))).data, 'Хоразм вилояти, Гурлан тумани');
      expect(find.byKey(const ValueKey('gold-seller-landmark')), findsNothing, reason: 'мўлжал йўқ — ўйлаб топилмайди');
    });

    testWidgets('ўз эълони — «Ёзиш» йўқ (мавжуд қоида: эгалик uid бўйича)', (t) async {
      tvMyAuthUidOverride = () => 'seller-uid';
      final env = _Env();
      await _pump(t, GoldSellerScreen(item: env.item('e2'), deps: env.deps));
      expect(find.byKey(const ValueKey('gold-write')), findsNothing);
      expect(find.byKey(const ValueKey('gold-call')), findsOneWidget);
    });
  });

  // Эга 2026-12-18 (2-тур C): қизил «+» витринада ҳам — 1-экрандаги билан бир хил виджет; форма КЎРИНАЁТГАН бўлим
  // билан очилади. 3–5-экранлар, солиштириш ва қидирувда «+» йўқ.
  group('қизил «+» (2-тур)', () {
    Finder add() => find.byKey(const ValueKey('gold-add'));

    testWidgets('1-экран «+» — бўлимсиз (форма бўлим қадамидан)', (t) async {
      final env = _Env();
      await _pump(t, GoldMarketEntryScreen(deps: env.deps));
      expect(t.widget(add()), isA<GoldAddButton>());
      await t.tap(add());
      await t.pumpAndSettle();
      expect(env.addCategories, [null]);
    });

    testWidgets('витрина: «+» бор (1-экрандаги виджет), кўринаётган бўлим билан; бўлим алмашса — янги бўлим', (t) async {
      final env = _Env();
      await _pump(t, GoldShowcaseScreen(initialCategory: 'earrings', deps: env.deps));
      expect(add(), findsOneWidget);
      expect(t.widget(add()), isA<GoldAddButton>());
      _expectNoCart();
      await t.tap(add());
      await t.pumpAndSettle();
      expect(env.addCategories, ['earrings']);
      // Вертикал суриш — кейинги бўлим (Узуклар, 2/10).
      await t.drag(find.byKey(const ValueKey('gold-showcase-categories')), const Offset(0, -700));
      await t.pumpAndSettle();
      expect(find.text('2/10'), findsOneWidget);
      await t.tap(add());
      await t.pumpAndSettle();
      expect(env.addCategories, ['earrings', 'rings']);
    });

    testWidgets('витрина бошқа бўлимдан очилса — шу бўлим (чегара: охирги 10/10)', (t) async {
      final env = _Env();
      await _pump(t, GoldShowcaseScreen(initialCategory: 'other_gold', deps: env.deps));
      expect(find.text('10/10'), findsOneWidget);
      await t.tap(add());
      await t.pumpAndSettle();
      expect(env.addCategories, ['other_gold']);
    });

    testWidgets('3-, 4-, 5-экран, солиштириш ва қидирувда «+» йўқ', (t) async {
      final env = _Env();
      await _pump(t, GoldItemScreen(item: env.item('abcdefgh1234'), deps: env.deps));
      expect(add(), findsNothing, reason: '3-экран');
      await _pump(t, GoldSelectedScreen(deps: env.deps));
      expect(add(), findsNothing, reason: '4-экран');
      await _pump(t, GoldSellerScreen(item: env.item('abcdefgh1234'), deps: env.deps));
      expect(add(), findsNothing, reason: '5-экран');
      await _pump(t, GoldCompareScreen(a: env.item('abcdefgh1234'), b: env.item('e2'), deps: env.deps));
      expect(add(), findsNothing, reason: 'солиштириш');
      await _pump(t, GoldSearchScreen(deps: env.deps));
      expect(add(), findsNothing, reason: 'қидирув');
      expect(env.addCategories, isEmpty);
    });
  });
}
