// «Эълонлар модерацияси» → «Тилла бозори» таби (эга 2026-12-18, 2-тур D): соф мантиқ (фильтр, сервер ШАРТНОМАСИ
// payload, амаллар, саҳифаларни қўшиш) ва экран (фақат тилла, карточка майдонлари, амаллар шартнома бўйича, сабабсиз
// рад/блок юборилмайди, саҳифалаш, фильтр); «Аралаш / дўкон» табида ID ўрнида номлар (D3).
import 'package:ava_gurlan/features/admin_web/screens/listing_moderation_screen.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_callable.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_listing_moderation_service.dart';
import 'package:ava_gurlan/features/admin_web/utils/gold_listing_moderation.dart';
import 'package:ava_gurlan/features/admin_web/utils/listing_moderation.dart';
import 'package:ava_gurlan/features/markets/domain/market_taxonomy.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_shop.dart';
import 'package:ava_gurlan/l10n/app_localizations.dart';
import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

TvShopItem _gold(
  String id, {
  String status = 'pending',
  String category = 'earrings',
  DateTime? at,
  String market = 'gold',
  Map<String, Object?> attrs = const {'weight_mg': 3240, 'purity': '585', 'stone': 'cubic_zirconia', 'gold_color': 'yellow'},
  String landmark = '',
  String reason = '',
}) =>
    TvShopItem.fromMap(id, {
      'ownerPhone': '998907654321',
      'ownerName': 'Дўкон',
      'sellerName': 'Дилноза',
      'title': 'Тилла $id',
      'price': 4860000,
      'photoUrls': ['https://s/${id}_1_m.jpg', 'https://s/${id}_2_m.jpg'],
      'photoThumbs': ['https://s/${id}_1_t.jpg', 'https://s/${id}_2_t.jpg'],
      'photoZoom': ['https://s/${id}_1_z.jpg', 'https://s/${id}_2_z.jpg'],
      'kind': 'product',
      'districtId': 'gurlan',
      'districtLabel': 'Гурлан тумани',
      'market': market,
      'category': category,
      'attrs': attrs,
      'landmark': landmark,
      'status': status,
      'rejectReason': reason,
      if (at != null) 'createdAt': Timestamp.fromDate(at),
    });

void main() {
  // Тил файли кеши — fake-async зонасидан ташқарида (админ табидаги uz_Cyrl делегати кейин дарҳол юкланади).
  setUpAll(() async {
    expect(await AppLocalizations.strings('uz_Cyrl'), isNotNull);
  });

  group('соф мантиқ', () {
    test('фильтр: сукут «Янги ва актив» = pending+active; қолганлари — битта ҳолат', () {
      expect(GoldModFilter.values.first, GoldModFilter.fresh);
      expect(GoldModFilter.fresh.statuses, ['pending', 'active']);
      expect({for (final f in GoldModFilter.values.skip(1)) f.statuses.single},
          {'pending', 'active', 'rejected', 'blocked', 'sold', 'archived'});
    });

    test('амаллар (ШАРТНОМА): pending — тасдиқ/рад; active — рад/блок; бошқа ҳолат — йўқ', () {
      expect(goldModActionsFor('pending'), [GoldModDecision.approve, GoldModDecision.reject]);
      expect(goldModActionsFor('active'), [GoldModDecision.reject, GoldModDecision.block]);
      for (final s in ['rejected', 'blocked', 'sold', 'archived', 'expired', 'deleted', '']) {
        expect(goldModActionsFor(s), isEmpty, reason: s);
      }
      expect(goldModNextStatus(GoldModDecision.approve), 'active');
      expect(goldModNextStatus(GoldModDecision.reject), 'rejected');
      expect(goldModNextStatus(GoldModDecision.block), 'blocked');
    });

    test('payload: adminModerateListing {collection, id, decision, reason trim}; approve — сабабсиз', () {
      expect(goldModPayload(id: 'g1', decision: GoldModDecision.block, reason: '  Сохта  '),
          {'collection': 'tv_shop_items', 'id': 'g1', 'decision': 'block', 'reason': 'Сохта'});
      expect(goldModPayload(id: 'g1', decision: GoldModDecision.reject, reason: 'x'),
          {'collection': 'tv_shop_items', 'id': 'g1', 'decision': 'reject', 'reason': 'x'});
      expect(goldModPayload(id: 'g1', decision: GoldModDecision.approve, reason: 'ignored'),
          {'collection': 'tv_shop_items', 'id': 'g1', 'decision': 'approve'});
    });

    test('сабаб: рад/блок — 1..300 мажбурий (чегаралар); тасдиқ — керак эмас', () {
      for (final d in [GoldModDecision.reject, GoldModDecision.block]) {
        expect(goldModReasonOk(d, null), isFalse);
        expect(goldModReasonOk(d, '  '), isFalse);
        expect(goldModReasonOk(d, 'x'), isTrue);
        expect(goldModReasonOk(d, 'x' * 300), isTrue);
        expect(goldModReasonOk(d, 'x' * 301), isFalse);
      }
      expect(goldModReasonOk(GoldModDecision.approve, null), isTrue);
    });

    test('сервис: сабабсиз рад/блок — callable чақирилмасдан REASON_REQUIRED', () async {
      final s = AdminListingModerationService();
      for (final d in [GoldModDecision.reject, GoldModDecision.block]) {
        await expectLater(
          s.moderateGold(id: 'g1', decision: d, reason: ' '),
          throwsA(isA<AdminCallableException>().having((e) => e.reason, 'reason', 'REASON_REQUIRED')),
        );
      }
    });

    test('саҳифаларни қўшиш: такрор ID ва бошқа бозор ташланади; энг янгиси олдин, санасиз — охирида', () {
      final a = _gold('a', at: DateTime(2026, 12, 10));
      final b = _gold('b', at: DateTime(2026, 12, 18));
      final c = _gold('c');
      final farm = _gold('f', market: 'farm', at: DateTime(2026, 12, 19));
      expect(mergeGoldModPages([a], [b, a, c, farm]).map((e) => e.id), ['b', 'a', 'c']);
      expect(mergeGoldModPages(const [], const []), isEmpty);
    });

    test('хато матнлари: янги кодлар кўринади', () {
      expect(listingModErrorText(const AdminCallableException('failed-precondition', 'DECISION_NOT_SUPPORTED', 'raw')),
          contains('(DECISION_NOT_SUPPORTED)'));
      expect(listingModErrorText(const AdminCallableException('failed-precondition', 'LISTING_NOT_PENDING', 'raw')),
          contains('аллақачон'));
    });

    test('Аралаш эълони: attrs ўқилади (тилла қатори учун); бузилган — бўш', () {
      final it = listingModItemFromRaw(ListingModSource.shop, 's1', {
        'market': 'gold',
        'category': 'earrings',
        'attrs': {'weight_mg': 3240, 'purity': '585'},
      });
      expect(it.attrs, {'weight_mg': 3240, 'purity': '585'});
      expect(listingModItemFromRaw(ListingModSource.shop, 's2', {'attrs': 'bad'}).attrs, isEmpty);
    });
  });

  group('экран — «Тилла бозори» таби', () {
    late List<String> calls;
    late List<String> loads;
    late Map<GoldModFilter, List<GoldModPage>> pages;
    Object? failWith;

    setUp(() {
      calls = [];
      loads = [];
      pages = {};
      failWith = null;
    });

    Future<void> pump(WidgetTester t, {List<ListingModItem> shop = const [], MarketTaxonomy? taxonomy}) async {
      t.view.physicalSize = const Size(1200, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ListingModerationScreen(
            loadPending: (s) async => s == ListingModSource.shop ? List.of(shop) : const [],
            moderate: (s, id, {required approve, reason}) async {},
            editApprove: (s, id, edits) async {},
            loadCategories: () async => const {},
            watchShopAutoApprove: () => Stream.value(false),
            setShopAutoApprove: (_) async {},
            loadTaxonomy: () async => taxonomy ?? MarketTaxonomy.empty,
            loadGold: (f, cursor) async {
              loads.add('${f.name}:${cursor ?? '-'}');
              final list = pages[f] ?? const [];
              final i = cursor == null ? 0 : int.parse('$cursor');
              return i < list.length ? list[i] : const GoldModPage([]);
            },
            moderateGold: (id, d, reason) async {
              calls.add('$id:${d.name}:${reason ?? '-'}');
              final f = failWith;
              if (f != null) throw f;
              return goldModNextStatus(d);
            },
          ),
        ),
      ));
      await t.pumpAndSettle();
    }

    Future<void> openGoldTab(WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey('lmod_tab_gold')));
      await t.pumpAndSettle();
    }

    Finder k(String key) => find.byKey(ValueKey(key));
    String text(WidgetTester t, String key) => t.widget<Text>(k(key)).data!;

    testWidgets('фақат тилла; карточка: расмлар 320, №, бўлим НОМИ, «3,24 г · 585 · Циркон · Сариқ», нарх, сотувчи, мўлжал',
        (t) async {
      pages[GoldModFilter.fresh] = [
        GoldModPage([
          _gold('abcdefgh1234', at: DateTime(2026, 12, 18, 9), landmark: 'Марказий бозор олди', attrs: const {
            'weight_mg': 3240,
            'purity': '585',
            'stone': 'cubic_zirconia',
            'gold_color': 'yellow',
            'has_docs': 'yes',
            'bargain': 'yes',
          }),
          _gold('r2', status: 'active', category: 'rings', at: DateTime(2026, 12, 17), attrs: const {'weight_mg': 2000, 'ring_size': '17.5'}),
          _gold('farm1', market: 'farm', at: DateTime(2026, 12, 19)),
        ]),
      ];
      await pump(t);
      await openGoldTab(t);
      expect(loads, ['fresh:-']);
      expect(k('gmod_card_farm1'), findsNothing, reason: 'бошқа бозор аралашмайди');
      expect(k('gmod_card_abcdefgh1234'), findsOneWidget);
      expect(k('gmod_card_r2'), findsOneWidget);
      // Энг янгиси олдин.
      expect(t.getTopLeft(k('gmod_card_abcdefgh1234')).dy, lessThan(t.getTopLeft(k('gmod_card_r2')).dy));

      expect(text(t, 'gmod_no_abcdefgh1234'), '№ ABCDEFGH');
      expect(text(t, 'gmod_cat_abcdefgh1234'), 'Сирғалар', reason: 'ID эмас — ном');
      expect(text(t, 'gmod_summary_abcdefgh1234'), '3,24 г · 585 · Циркон · Сариқ');
      expect(text(t, 'gmod_price_abcdefgh1234'), allOf(contains('4 860 000'), contains('Савдолашиш: Мумкин'), contains('Ҳужжатлари: Бор')));
      expect(text(t, 'gmod_seller_abcdefgh1234'), 'Сотувчи: Дилноза · Гурлан тумани');
      expect(find.text('Мўлжал: Марказий бозор олди'), findsOneWidget);
      expect(find.text('Ўлчами: 17,5'), findsOneWidget, reason: 'узук ўлчами');
      // Ҳамма расмлар — 320 px нусха.
      final imgs = t.widgetList<Image>(find.descendant(of: k('gmod_card_abcdefgh1234'), matching: find.byType(Image)));
      expect([for (final i in imgs) (i.image as NetworkImage).url],
          ['https://s/abcdefgh1234_1_t.jpg', 'https://s/abcdefgh1234_2_t.jpg']);
      // Расм босилса — 1600 px.
      await t.tap(k('gmod_photo_abcdefgh1234_1'));
      await t.pumpAndSettle();
      final zoom = t.widget<Image>(find.descendant(of: k('gmod_zoom'), matching: find.byType(Image)));
      expect((zoom.image as NetworkImage).url, 'https://s/abcdefgh1234_2_z.jpg');
    });

    testWidgets('тугмалар шартнома бўйича: текширувда — тасдиқ/рад; актив — рад/блок; сотилган — йўқ', (t) async {
      pages[GoldModFilter.fresh] = [
        GoldModPage([_gold('p1'), _gold('a1', status: 'active')]),
      ];
      pages[GoldModFilter.sold] = [
        GoldModPage([_gold('s1', status: 'sold')]),
      ];
      await pump(t);
      await openGoldTab(t);
      expect(k('gmod_block_p1'), findsNothing);
      expect(k('gmod_approve_p1'), findsOneWidget);
      expect(k('gmod_reject_p1'), findsOneWidget);
      expect(k('gmod_approve_a1'), findsNothing);
      expect(k('gmod_reject_a1'), findsOneWidget);
      expect(k('gmod_block_a1'), findsOneWidget);
      expect(find.descendant(of: k('gmod_status_p1'), matching: find.text('Текширувда')), findsOneWidget);
      expect(find.descendant(of: k('gmod_status_a1'), matching: find.text('Актив')), findsOneWidget);

      await t.tap(k('gmod_filter_sold'));
      await t.pumpAndSettle();
      expect(loads, ['fresh:-', 'sold:-']);
      expect(k('gmod_card_s1'), findsOneWidget);
      expect(k('gmod_card_p1'), findsNothing);
      for (final a in ['approve', 'reject', 'block']) {
        expect(k('gmod_${a}_s1'), findsNothing);
      }
    });

    testWidgets('рад этиш: сабабсиз юборилмайди; сабаб билан — шартнома чақируви, «Янги ва актив»дан олинади', (t) async {
      pages[GoldModFilter.fresh] = [
        GoldModPage([_gold('p1')]),
      ];
      await pump(t);
      await openGoldTab(t);
      await t.tap(k('gmod_reject_p1'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      // Бўш сабаб — тасдиқ тугмаси ўчиқ.
      final confirm = find.widgetWithText(FilledButton, 'Рад этиш');
      expect(t.widget<FilledButton>(confirm).onPressed, isNull);
      await t.tap(find.text('Бекор'));
      await t.pumpAndSettle();
      expect(calls, isEmpty);

      await t.tap(k('gmod_reject_p1'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '  Расм бошқа буюмники ');
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, 'Рад этиш'));
      await t.pumpAndSettle();
      expect(calls, ['p1:reject:Расм бошқа буюмники']);
      expect(k('gmod_card_p1'), findsNothing, reason: 'рад этилган — фильтрда йўқ');
    });

    testWidgets('блоклаш (актив) — сабаб билан; тасдиқлаш (текширувда) — карточка «Актив» бўлиб қолади', (t) async {
      pages[GoldModFilter.fresh] = [
        GoldModPage([_gold('p1'), _gold('a1', status: 'active')]),
      ];
      await pump(t);
      await openGoldTab(t);
      await t.tap(k('gmod_block_a1'));
      await t.pumpAndSettle();
      expect(find.textContaining('блокланади'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'Сохта эълон');
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, 'Блоклаш').last);
      await t.pumpAndSettle();
      expect(calls, ['a1:block:Сохта эълон']);
      expect(k('gmod_card_a1'), findsNothing);

      await t.tap(k('gmod_approve_p1'));
      await t.pumpAndSettle();
      expect(calls.last, 'p1:approve:-');
      expect(k('gmod_card_p1'), findsOneWidget, reason: '«Янги ва актив»да қолади');
      expect(find.descendant(of: k('gmod_status_p1'), matching: find.text('Актив')), findsOneWidget);
      expect(k('gmod_approve_p1'), findsNothing);
      expect(k('gmod_block_p1'), findsOneWidget, reason: 'энди актив — рад/блок');
    });

    testWidgets('сервер хатоси — карточка жойида, код кўринади', (t) async {
      pages[GoldModFilter.fresh] = [
        GoldModPage([_gold('a1', status: 'active')]),
      ];
      failWith = const AdminCallableException('failed-precondition', 'LISTING_NOT_PENDING', 'raw');
      await pump(t);
      await openGoldTab(t);
      await t.tap(k('gmod_reject_a1'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'x');
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, 'Рад этиш'));
      await t.pumpAndSettle();
      expect(k('gmod_card_a1'), findsOneWidget);
      expect(find.textContaining('(LISTING_NOT_PENDING)'), findsOneWidget);
      expect(find.descendant(of: k('gmod_status_a1'), matching: find.text('Актив')), findsOneWidget);
    });

    testWidgets('саҳифалаш: «Яна юклаш» курсор билан, такрор йўқ; охирги саҳифадан кейин тугма йўқ', (t) async {
      pages[GoldModFilter.fresh] = [
        GoldModPage([_gold('n1', at: DateTime(2026, 12, 18)), _gold('n2', at: DateTime(2026, 12, 17))], cursor: 1, hasMore: true),
        GoldModPage([_gold('n2', at: DateTime(2026, 12, 17)), _gold('n3', at: DateTime(2026, 12, 16))], cursor: 2),
      ];
      await pump(t);
      await openGoldTab(t);
      expect(text(t, 'gmod_count'), 'Янги ва актив: 2+');
      await t.ensureVisible(k('gmod_more'));
      await t.pumpAndSettle();
      await t.tap(k('gmod_more'));
      await t.pumpAndSettle();
      expect(loads, ['fresh:-', 'fresh:1']);
      expect(k('gmod_more'), findsNothing);
      expect(text(t, 'gmod_count'), 'Янги ва актив: 3');
      for (final id in ['n1', 'n2', 'n3']) {
        expect(k('gmod_card_$id'), findsOneWidget, reason: id);
      }
    });

    testWidgets('бўш ҳолат', (t) async {
      await pump(t);
      await openGoldTab(t);
      expect(k('gmod_empty'), findsOneWidget);
    });
  });

  group('экран — «Аралаш / дўкон» табида номлар (D3)', () {
    testWidgets('тилла: «Тилла бозори · Сирғалар» + «3,24 г · 585 · Циркон»; бошқа бозор — таксономия номи', (t) async {
      t.view.physicalSize = const Size(1200, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final shop = [
        listingModItemFromRaw(ListingModSource.shop, 'g1', {
          'title': 'Сирға',
          'market': 'gold',
          'category': 'earrings',
          'attrs': {'weight_mg': 3240, 'purity': '585', 'stone': 'cubic_zirconia'},
        }),
        listingModItemFromRaw(ListingModSource.shop, 'f1', {'title': 'Олма', 'market': 'farm', 'category': 'apple'}),
      ];
      final taxonomy = MarketTaxonomy.fromMap({
        'version': 7,
        'markets': {
          'farm': {
            'moduleId': 'farm_market',
            'names': {'uz_Cyrl': 'Деҳқон бозори'},
            'categories': [
              {'id': 'apple', 'names': {'uz_Cyrl': 'Мевалар'}},
            ],
          },
        },
      });
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ListingModerationScreen(
            loadPending: (s) async => s == ListingModSource.shop ? shop : const [],
            moderate: (s, id, {required approve, reason}) async {},
            editApprove: (s, id, edits) async {},
            loadCategories: () async => const {},
            watchShopAutoApprove: () => Stream.value(false),
            setShopAutoApprove: (_) async {},
            loadTaxonomy: () async => taxonomy,
            loadGold: (f, c) async => const GoldModPage([]),
            moderateGold: (id, d, r) async => 'active',
          ),
        ),
      ));
      await t.pumpAndSettle();
      final gold = find.byKey(const ValueKey('lmod_gold_g1'));
      expect(find.descendant(of: gold, matching: find.text('Тилла бозори · Сирғалар')), findsOneWidget);
      expect(find.descendant(of: gold, matching: find.text('3,24 г · 585 · Циркон')), findsOneWidget);
      expect(find.textContaining('earrings'), findsNothing, reason: 'хом ID кўринмайди');
      expect(find.textContaining('Деҳқон бозори · Мевалар'), findsOneWidget);
      expect(find.byKey(const ValueKey('lmod_gold_f1')), findsNothing);
      // Бозор фильтри чиплари — номлар.
      expect(find.descendant(of: find.byKey(const ValueKey('lmod_market_farm')), matching: find.text('Деҳқон бозори')),
          findsOneWidget);
      // Таксономияда тилла бўлмаса ҳам чипда хом «gold» эмас.
      expect(find.descendant(of: find.byKey(const ValueKey('lmod_market_gold')), matching: find.text('Тилла бозори')),
          findsOneWidget);
    });
  });
}
