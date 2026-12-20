// «Қаердан олсам арзон?» + AVA Супермаркет (эга 2026-12-18; сервер feat/price-search-sm-srv f1496537):
//   - сўровда `includeSupermarket: true`;
//   - SM таклифи: `qtyMilli` (0,5 кг — 0 эмас), `unitPrice`, `smGroupId`; ҳамкор исми ва телефони ҲЕЧ ҚАЧОН йўқ;
//   - плитка: фақат «AVA Супермаркет» белгиси (ҳамкор ва жойи йўқ), ёзиш тугмаси йўқ, ҳақи йўқ — «буюртмада»;
//   - очиш: Супермаркетнинг ўз таклиф саҳифаси (гуруҳ + таклиф);
//   - майдон фокусда; «Охирги қидирувлар» (қурилмада, 6) ва «Кўп қидириладиганлар» (нарх индекси, top-6).
//
//   flutter test test/features/assistant/price_search_sm_test.dart
//
// Локализация делегати атайлаб йўқ: `context.tr(key)` калитнинг ўзини қайтаради.

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/core/utils/formatters.dart';
import 'package:ava_gurlan/features/assistant/models/price_offer.dart';
import 'package:ava_gurlan/features/assistant/screens/price_search_screen.dart';
import 'package:ava_gurlan/features/assistant/services/assistant_service.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_price_index.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart' show JsonL10nDelegate, l10nApp, loadLang;

class _FakeResult<T> extends Fake implements HttpsCallableResult<T> {
  _FakeResult(this._data);
  final Object? _data;
  @override
  T get data => _data as T;
}

class _FakeCallable extends Fake implements HttpsCallable {
  _FakeCallable(this.name, this.fns);
  final String name;
  final _FakeFunctions fns;

  @override
  Future<HttpsCallableResult<T>> call<T>([dynamic parameters]) async {
    fns.calls.add((name, Map<String, dynamic>.from(parameters as Map)));
    return _FakeResult<T>(const {'offers': [], 'partial': false, 'supermarketStatus': 'ok'});
  }
}

class _FakeFunctions extends Fake implements FirebaseFunctions {
  final calls = <(String, Map<String, dynamic>)>[];

  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) => _FakeCallable(name, this);
}

class _FakeDb extends Fake implements FirebaseFirestore {}

class _Svc implements AssistantService {
  _Svc(this.result);
  final PriceSearchResult result;
  final queries = <String>[];

  @override
  Future<PriceSearchResult> priceSearch({required String query, required String districtId, double? lat, double? lng}) async {
    queries.add(query);
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

Map<String, dynamic> _sm(String id, {int? fee = 1200, int qtyMilli = 500, Map<String, dynamic>? unitPrice}) => {
      'id': id,
      'source': 'platform_products',
      'kind': 'supermarket',
      'title': 'Олма Голден $id',
      'photoUrl': '',
      'sellerName': 'Ҳамкор Фермер', // сервер бермайди — бермаса ҳам, берса ҳам кўрсатилмаслиги керак
      'ownerPhone': '998907777777',
      'sellerDistrictId': null,
      'sellerRegionId': 'xorazm',
      'smGroupId': 'apple',
      'price': 12000,
      'priceUnit': '',
      'unit': 'kg',
      'qty': 0.5,
      'qtyMilli': qtyMilli,
      'goodsTotal': 6000,
      'unitPrice': unitPrice ?? {'unit': 'kg', 'price': 12000},
      'weighed': true,
      'delivery': {'fee': fee, 'method': 'supermarket', 'fromPrice': false, 'reason': null, 'tariffVersion': 3},
      'total': fee == null ? null : 6000 + fee,
      'totalFrom': false,
      'listedAt': DateTime(2026, 12, 17).millisecondsSinceEpoch,
      'sponsored': false,
    };

Map<String, dynamic> _retail(String id) => {
      'id': id,
      'source': 'tv_shop_items',
      'kind': 'retail',
      'title': 'Олма $id',
      'photoUrl': '',
      'sellerName': 'Сотувчи',
      'ownerPhone': '998901111111',
      'sellerDistrictId': 'gurlan',
      'sellerRegionId': 'xorazm',
      'price': 10000,
      'priceUnit': '',
      'qty': 1,
      'goodsTotal': 10000,
      'delivery': {'fee': 5000, 'fromPrice': false, 'reason': null, 'tariffVersion': 1},
      'total': 15000,
      'totalFrom': false,
      'sponsored': false,
    };

class _MemRecent extends PriceSearchRecentStore {
  _MemRecent([List<String>? init]) : list = [...?init];
  List<String> list;
  @override
  Future<List<String>> load() async => list;
  @override
  Future<List<String>> add(String query) async => list = priceSearchRecentAdd(list, query);
}

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(420 * 2, 1600 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: home));
  await tester.pumpAndSettle();
}

void main() {
  group('модел ва сўров', () {
    test('SM таклифи: qtyMilli 500 (0 эмас), unitPrice, гуруҳ; ҳамкор исми ва телефони йўқ; supermarketStatus', () {
      final r = PriceSearchResult.fromMap({'offers': [_sm('s1'), _retail('r1')], 'partial': false, 'supermarketStatus': 'ok'});
      final sm = r.offers.first;
      expect(sm.supermarket, isTrue);
      expect(sm.wholesale, isFalse);
      expect(sm.qtyMilli, 500);
      expect(sm.smGroupId, 'apple');
      expect((sm.unitPrice!.unit, sm.unitPrice!.price), ('kg', 12000));
      expect(sm.weighed, isTrue);
      expect(sm.sellerName, '');
      expect(sm.ownerPhone, '');
      expect(r.supermarketStatus, 'ok');
      // Чакана/улгуржи — ўзгармаган.
      final rt = r.offers.last;
      expect((rt.supermarket, rt.smGroupId, rt.qtyMilli, rt.unitPrice), (false, '', null, null));
      expect(rt.sellerName, 'Сотувчи');
      // Эски сервер — ҳолат майдони йўқ.
      expect(PriceSearchResult.fromMap(const {'offers': []}).supermarketStatus, '');
      // Бузуқ unitPrice — null (йиқилмайди).
      expect(PriceOffer.fromMap(_sm('s2', unitPrice: {'unit': '', 'price': 0})).unitPrice, isNull);
    });

    test('AssistantService.priceSearch — includeSupermarket: true юборилади', () async {
      final fns = _FakeFunctions();
      final r = await AssistantService(functions: fns, db: _FakeDb()).priceSearch(query: ' олма ', districtId: 'gurlan');
      expect(fns.calls.single.$1, 'assistantPriceSearch');
      expect(fns.calls.single.$2, {'query': 'олма', 'districtId': 'gurlan', 'includeSupermarket': true});
      expect(r.supermarketStatus, 'ok');
    });

    test('етказиш матни: SM ҳақи йўқ — «буюртмада»; бор — сўм; чакана ҳақи йўқ — аввалгидек «ҳали йўқ»', () {
      String km(String k, Map<String, String> p) => '$k:${p.values.join(',')}';
      expect(priceOfferDeliveryText((k) => k, km, PriceOffer.fromMap(_sm('a', fee: null))), 'ps_delivery_at_order');
      expect(priceOfferDeliveryText((k) => k, km, PriceOffer.fromMap(_sm('b', fee: 1200))), formatMoney(1200));
      final retail = PriceOffer.fromMap({..._retail('c'), 'delivery': {'fee': null, 'fromPrice': false}});
      expect(priceOfferDeliveryText((k) => k, km, retail), 'ps_delivery_none');
    });

    test('янги калитлар учала тилда', () {
      for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = loadLang(l);
        for (final k in ['ps_badge_supermarket', 'ps_sm_qty', 'ps_delivery_at_order', 'ps_recent', 'ps_popular']) {
          expect(m[k]?.trim().isNotEmpty, isTrue, reason: '$l: $k');
        }
        expect(m['ps_badge_supermarket'], startsWith('AVA '), reason: l);
      }
    });
  });

  group('охирги қидирувлар (қурилмада)', () {
    test('энг янгиси биринчи, такрор (ҳарф катталигидан қатъи назар) йўқ, энг кўпи 6; қисқа сўз қўшилмайди', () {
      var l = <String>[];
      for (final q in ['олма', 'гуруч', 'ОЛМА', 'пиёз', 'сабзи', 'ун', 'шакар', 'туз']) {
        l = priceSearchRecentAdd(l, q);
      }
      expect(l, ['туз', 'шакар', 'ун', 'сабзи', 'пиёз', 'ОЛМА']);
      expect(priceSearchRecentAdd(l, 'а'), l, reason: '1 ҳарф — қўшилмайди');
      expect(priceSearchRecentAdd(const [' ', 'x y'], ''), ['x y']);
    });

    test('SharedPreferences: сақланади ва ўқилади; хотира ишламаса — бўш (йиқилмайди)', () async {
      SharedPreferences.setMockInitialValues({});
      final s = PriceSearchRecentStore();
      expect(await s.load(), isEmpty);
      await s.add('олма');
      await s.add('гуруч');
      expect(await PriceSearchRecentStore().load(), ['гуруч', 'олма']);
      final broken = PriceSearchRecentStore(prefs: () async => throw StateError('no prefs'));
      expect(await broken.load(), isEmpty);
      expect(await broken.add('олма'), isEmpty);
    });
  });

  group('кўп қидириладиганлар (нарх индекси)', () {
    SmPriceIndex idx(List<Map<String, Object>> rows) =>
        SmPriceIndex.fromMap('xorazm', {'day': '2026-12-18', 'rows': rows}, region: true)!;

    test('барча навлар қатори бўйича, бир гуруҳнинг бирликлари қўшилади, top-6, тенгда id; номсиз — лимитдан олдин', () {
      final i = idx([
        {'g': 'apple', 'v': '', 'u': 'kg', 'p': 9000, 'n': 7},
        {'g': 'apple', 'v': 'golden', 'u': 'kg', 'p': 9000, 'n': 50}, // нав қатори — саналмайди
        {'g': 'milk', 'v': '', 'u': 'l', 'p': 9000, 'n': 4},
        {'g': 'milk', 'v': '', 'u': 'piece', 'p': 9000, 'n': 4}, // 4 + 4 = 8
        {'g': 'rice', 'v': '', 'u': 'kg', 'p': 9000, 'n': 6},
        {'g': 'onion', 'v': '', 'u': 'kg', 'p': 9000, 'n': 6},
        {'g': 'egg', 'v': '', 'u': 'piece', 'p': 9000, 'n': 3},
        {'g': 'oil', 'v': '', 'u': 'l', 'p': 9000, 'n': 2},
        {'g': 'salt', 'v': '', 'u': 'kg', 'p': 9000, 'n': 1},
        {'g': 'noname', 'v': '', 'u': 'kg', 'p': 9000, 'n': 99},
      ]);
      expect(priceSearchPopularGroups(i, named: (g) => g != 'noname'), ['milk', 'apple', 'onion', 'rice', 'egg', 'oil']);
      expect(priceSearchPopularGroups(null), isEmpty);
      expect(priceSearchPopularGroups(idx(const [])), isEmpty);
    });
  });

  group('экран', () {
    Widget screen(_Svc s, {PriceSearchRecentStore? recent, List<String> popular = const [],
            List<PriceOffer>? opened, bool smOpen = true, List<String>? smOpened}) =>
        PriceSearchScreen(
          phone: '998901234567',
          service: s,
          coords: () async => null,
          area: () => (districtId: 'gurlan', regionId: 'xorazm'),
          recent: recent ?? _MemRecent(),
          popular: (_) async => popular,
          openSupermarketOffer: (_, o) async => opened?.add(o),
          supermarketOpen: () => smOpen,
          openSupermarket: (_) async => smOpened?.add('sm'),
          openFoodCityFn: (_) async => smOpened?.add('food_city'),
        );

    testWidgets('батч 153: тепада изоҳ + [Супермаркетга ўтиш] [FOOD City\'га ўтиш] — мавжуд очиш оқимлари', (tester) async {
      final svc = _Svc(PriceSearchResult.fromMap(const {'offers': [], 'partial': false}));
      final smOpened = <String>[];
      await _pump(tester, screen(svc, smOpened: smOpened));
      expect(find.byKey(const ValueKey('ps_sm_note')), findsOneWidget);
      // Эга матни доим ТЎЛИҚ (координатор 2026-12-20: «Нега арзон?» йиғиш бекор).
      expect(tester.widget<Text>(find.byKey(const ValueKey('ps_sm_text'))).data, 'ps_sm_note');
      expect(find.byKey(const ValueKey('ps_sm_why_btn')), findsNothing);
      // Изоҳ қидирув майдонидан ТЕПАДА.
      expect(tester.getTopLeft(find.byKey(const ValueKey('ps_sm_note'))).dy,
          lessThan(tester.getTopLeft(find.byKey(const ValueKey('ps_query'))).dy));
      await tester.tap(find.byKey(const ValueKey('ps_sm_go')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ps_fc_go')));
      await tester.pumpAndSettle();
      expect(smOpened, ['sm', 'food_city']);
      expect(svc.queries, isEmpty, reason: 'тугмалар қидирувни бошламайди');
    });

    testWidgets('батч 153: `supermarket` модули ёпиқ — изоҳ ва иккала тугма йўқ (FOOD City ҳам шу дарвоза)', (tester) async {
      final svc = _Svc(PriceSearchResult.fromMap(const {'offers': [], 'partial': false}));
      await _pump(tester, screen(svc, smOpen: false));
      expect(find.byKey(const ValueKey('ps_sm_note')), findsNothing);
      expect(find.byKey(const ValueKey('ps_sm_go')), findsNothing);
      expect(find.byKey(const ValueKey('ps_fc_go')), findsNothing);
    });

    testWidgets('батч 153: катта шрифт (1,3×, ҳақиқий uz_Cyrl матни) — тошмайди, иккала тугма кўринади', (tester) async {
      final svc = _Svc(PriceSearchResult.fromMap(const {'offers': [], 'partial': false}));
      tester.view.physicalSize = const Size(412 * 2, 915 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(l10nApp(home: screen(svc), delegate: JsonL10nDelegate('uz_Cyrl'), textScale: 1.3));
      await tester.pumpAndSettle();
      expect(find.textContaining('улгуржи савдогарлардан'), findsOneWidget, reason: 'тўлиқ ҳақиқий матн («Сабаби»)');
      expect(tester.takeException(), isNull);
      final note = tester.getRect(find.byKey(const ValueKey('ps_sm_note')));
      for (final k in ['ps_sm_go', 'ps_fc_go']) {
        final b = tester.getRect(find.byKey(ValueKey(k)));
        expect(b.bottom, lessThanOrEqualTo(note.bottom), reason: k);
        expect(b.right, lessThanOrEqualTo(note.right), reason: k);
      }
      // Клавиатура ёпиқ: бўш жойнинг 60 % идан ошмайди (+ тепадаги 12 px ҳошия) — қидирув майдони доим кўринади.
      expect(note.height, lessThanOrEqualTo((915 - kToolbarHeight) * 0.6 + 12 + 0.5));
      expect(tester.getRect(find.byKey(const ValueKey('ps_query'))).bottom, lessThan(915));
    });

    testWidgets('батч 153: клавиатура очиқ (1,3×) — изоҳ кичраяди (ичида айланади), тошиш йўқ', (tester) async {
      final svc = _Svc(PriceSearchResult.fromMap(const {'offers': [], 'partial': false}));
      tester.view.physicalSize = const Size(412 * 2, 915 * 2);
      tester.view.devicePixelRatio = 2;
      tester.view.viewInsets = const FakeViewPadding(bottom: 330 * 2);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(l10nApp(
        home: screen(svc, recent: _MemRecent(['гуруч']), popular: ['Олма']),
        delegate: JsonL10nDelegate('uz_Cyrl'),
        textScale: 1.3,
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getRect(find.byKey(const ValueKey('ps_query'))).bottom, lessThan(915 - 330));
      // Матн ичида айланади, тугмалар изоҳ ичида кўринади.
      final note = tester.getRect(find.byKey(const ValueKey('ps_sm_note')));
      for (final k in ['ps_sm_go', 'ps_fc_go']) {
        expect(tester.getRect(find.byKey(ValueKey(k))).bottom, lessThanOrEqualTo(note.bottom), reason: k);
      }
    });

    test('батч 153: изоҳ калитлари учала тилда (эга матни 2026-12-20)', () {
      for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = loadLang(l);
        for (final k in ['ps_sm_note', 'ps_sm_go', 'ps_fc_go']) {
          expect(m[k]?.trim().isNotEmpty, isTrue, reason: '$l: $k');
        }
        expect(m['ps_sm_note'], contains('FOOD City'), reason: l);
        expect(m['ps_fc_go'], contains('FOOD City'), reason: l);
        expect(m.containsKey('ps_sm_why'), isFalse, reason: '$l: йиғиш бекор — бир калит');
        expect(m.containsKey('ps_sm_why_btn'), isFalse, reason: l);
      }
      // Эга матни сўзма-сўз.
      final cyr = loadLang('uz_Cyrl');
      expect(
        cyr['ps_sm_note'],
        "AVA Супермаркет ва FOOD City'дан харид қилиш анча арзон — ҳам вақт, ҳам пул тежайсиз, бозорма-бозор "
        'юришингиз шарт эмас. Сабаби: маҳсулотлар улгуржи савдогарлардан улгуржи нархларда олинади ва AVA '
        'харидорлари ўртасида тақсимланади — кўпчилик биргаликда олгани учун ҳар бир харидорга нарх арзонроқ тушади.',
      );
    });

    testWidgets('SM плиткаси: «AVA Супермаркет», ҳамкор/жой йўқ, ёзиш йўқ, энг кам миқдор 0,5 кг; чаканада ёзиш бор',
        (tester) async {
      final svc = _Svc(PriceSearchResult.fromMap({'offers': [_sm('s1'), _retail('r1')], 'partial': false}));
      final opened = <PriceOffer>[];
      await _pump(tester, screen(svc, opened: opened));
      await tester.enterText(find.byKey(const ValueKey('ps_query')), 'олма');
      await tester.tap(find.byKey(const ValueKey('ps_go')));
      await tester.pumpAndSettle();
      final badge = find.byKey(const ValueKey('ps_badge_s1'));
      expect(find.descendant(of: badge, matching: find.text('ps_badge_supermarket')), findsOneWidget);
      expect(find.text('Ҳамкор Фермер'), findsNothing);
      expect(find.textContaining('998907777777'), findsNothing);
      expect(find.byKey(const ValueKey('ps_write_s1')), findsNothing, reason: 'Супермаркет — сотувчига ёзиш йўқ');
      expect(find.byKey(const ValueKey('ps_write_r1')), findsOneWidget);
      final qty = tester.widget<Text>(find.byKey(const ValueKey('ps_sm_qty_s1'))).data!;
      expect(qty, contains('0,5'));
      expect(qty, contains(formatMoney(6000)));
      expect(find.byKey(const ValueKey('ps_sm_qty_r1')), findsNothing);
      // Очиш — Супермаркетнинг таклиф саҳифаси (Firestore'дан ўқимайди).
      await tester.tap(find.byKey(const ValueKey('ps_open_s1')));
      await tester.pumpAndSettle();
      expect(opened.single.id, 's1');
      expect(opened.single.smGroupId, 'apple');
    });

    testWidgets('майдон фокусда (клавиатура); тугмачалар: босилса — майдонга ёзилади ва қидирилади; бўш қатор йўқ',
        (tester) async {
      final svc = _Svc(PriceSearchResult.fromMap(const {'offers': [], 'partial': false}));
      final recent = _MemRecent(['гуруч']);
      await _pump(tester, screen(svc, recent: recent, popular: ['Олма', 'Сут']));
      final field = tester.widget<TextField>(find.byKey(const ValueKey('ps_query')));
      expect(field.autofocus, isTrue);
      final editable = find.descendant(of: find.byKey(const ValueKey('ps_query')), matching: find.byType(EditableText));
      expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue, reason: 'очилганда фокусда');
      expect(find.byKey(const ValueKey('ps_recent_chips')), findsOneWidget);
      expect(find.byKey(const ValueKey('ps_popular_chips')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ps_popular_1')));
      await tester.pumpAndSettle();
      expect(svc.queries, ['Сут']);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('ps_query'))).controller!.text, 'Сут');
      expect(recent.list, ['Сут', 'гуруч'], reason: 'сўров қурилмадаги рўйхат бошига');
      await tester.tap(find.byKey(const ValueKey('ps_recent_1')));
      await tester.pumpAndSettle();
      expect(svc.queries, ['Сут', 'гуруч']);
    });

    testWidgets('тугмачалар бўш — қаторлар кўрсатилмайди', (tester) async {
      final svc = _Svc(PriceSearchResult.fromMap(const {'offers': [], 'partial': false}));
      await _pump(tester, screen(svc));
      expect(find.byKey(const ValueKey('ps_recent_chips')), findsNothing);
      expect(find.byKey(const ValueKey('ps_popular_chips')), findsNothing);
    });
  });
}
