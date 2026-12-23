// AI пуфакча — «Нарх воситалари» 1-босқич (эга 2026-12-13; канвас BubblePrice / BubbleTools):
// «Бугун нима арзонлашди?» ва «Вилоятларда нарх» — фақат сервер индексидан (AI нарх ўйлаб топмайди).
//
//   flutter test test/features/assistant/ava_price_tools_test.dart
import 'dart:async';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_price_tools.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_quick_sheet.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_status.dart';
import 'package:ava_gurlan/features/assistant/screens/assistant_chat_screen.dart';
import 'package:ava_gurlan/features/assistant/services/assistant_service.dart';
import 'package:ava_gurlan/features/supermarket/data/sm_price_index_repository.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart' show smTashkentDateKey;
import 'package:ava_gurlan/features/supermarket/domain/sm_price_index.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_group_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/supermarket_home_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_widgets.dart' show smPricePerUnit;
import 'package:ava_gurlan/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// Супермаркет каталоги тест бошқарадиган пайтда келади ([gate]).
class _GatedSmApi extends FakeSupermarketApi {
  final gate = Completer<void>();

  @override
  Future<SmCatalogData> loadCatalog() async {
    await gate.future;
    return super.loadCatalog();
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

/// Хоразм: пиёз 11 %, картошка 2 % арзонлашди (2 та таклиф — айнан чегара, маълумот ЕТАРЛИ); «Бўш» 20 %
/// арзонлашди, лекин 1 та таклиф — маълумот кам, «Бугун арзонлашди»да йўқ (эга 2026-12-14, Q10); сут — ўзгармаган.
SmPriceIndex _regionIdx({String day = _today}) => SmPriceIndex(id: 'xorazm', day: day, rows: [
      _row('potato', 4000, p1: 4100, n: 2),
      _row('onion', 3200, p1: 3636),
      _row('empty', 800, p1: 1000, n: 1),
      _row('milk', 9000, p1: 9000, u: 'l'),
    ]);

/// Пиёз вилоятлар бўйича: Тошкент энг арзон, лекин маълумот кам; Самарқанд — «энг арзон»; Хоразм — фойдаланувчи.
SmPriceIndex _groupIdx({String day = _today}) => SmPriceIndex(id: 'onion', day: day, rows: [
      _row('onion', 3500, r: 'xorazm'),
      _row('onion', 3000, r: 'tashkent', n: 1),
      _row('onion', 3200, r: 'samarkand', n: 5),
    ]);

const _names = {'xorazm': 'Хоразм', 'tashkent': 'Тошкент', 'samarkand': 'Самарқанд'};

/// Озиқ-овқат v10 каби: ҳар категорияда «Бошқалар» гуруҳи (номлар тўқнашуви — critic 1, 39f74167 қолипи).
final _txOther = SmTaxonomy.fromMap({
  'version': 10,
  'categories': [
    {
      'id': 'vegetables',
      'order': 1,
      'icon': 'vegetable',
      'names': n('Сабзавотлар'),
      'groups': [
        {'id': 'onion', 'order': 1, 'names': n('Пиёз'), 'unit': 'kg', 'step': 0.5},
        {'id': 'potato', 'order': 2, 'names': n('Картошка'), 'unit': 'kg', 'step': 1},
        {'id': 'carrot', 'order': 3, 'names': n('Сабзи'), 'unit': 'kg', 'step': 1},
        {'id': 'vegetables_other', 'order': 9, 'names': n('Бошқалар'), 'unit': 'kg', 'step': 1},
      ],
    },
    {
      'id': 'dairy',
      'order': 2,
      'icon': 'dairy',
      'names': n('Сут маҳсулотлари'),
      'groups': [
        {'id': 'milk', 'order': 1, 'names': n('Сут'), 'unit': 'l', 'step': 1},
        {'id': 'kefir', 'order': 2, 'names': n('Кефир'), 'unit': 'l', 'step': 1},
        {'id': 'dairy_other', 'order': 9, 'names': n('Бошқалар'), 'unit': 'kg', 'step': 1},
      ],
    },
  ],
});

Finder _k(String k) => find.byKey(ValueKey(k));

/// Қатор ичидаги матнлар (тартиб билан).
Iterable<String?> _texts(WidgetTester tester, String key) =>
    tester.widgetList<Text>(find.descendant(of: _k(key), matching: find.byType(Text))).map((t) => t.data);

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
  Locale? locale,
}) async {
  tester.view.physicalSize = const Size(400 * 2, 800 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final p = _Probe();
  if (locale != null) {
    // rootBundle кеши олдинги тест зонасидаги (FakeAsync) Future'ни сақлайди — унинг callback'и кейинги тестда ҳеч
    // қачон ишламайди. Ҳар тест тил файлини ўз зонасида қайта ўқисин.
    for (final f in const ['uz_Cyrl', 'uz_Latn', 'ru']) {
      rootBundle.evict('assets/lang/$f.json');
    }
  }
  await tester.pumpWidget(MaterialApp(
    // [locale] берилса — ҲАҚИҚИЙ матнлар (assets/lang): параметр ({date}, {count}) ва таржима текширилади.
    locale: locale,
    supportedLocales: locale == null ? const [Locale('en', 'US')] : [locale],
    localizationsDelegates: locale == null
        ? null
        : const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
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
  // Тил файли (rootBundle) ҳақиқий async.
  if (locale != null) await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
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

    testWidgets('фақат маълумоти кам қатор арзонлашган — «Бугун арзонлашди» чипи йўқ (эга 2026-12-14, Q10)',
        (tester) async {
      final low = SmPriceIndex(id: 'xorazm', day: _today, rows: [_row('onion', 3200, p1: 3636, n: 1)]);
      await _pumpTools(tester, api: _FakeApi(region: low));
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
    testWidgets('чип → карта: энг кўп арзонлашгани биринчи, нарх, ▼ %, таклифлар сони; маълумоти кам йўқ; изоҳ',
        (tester) async {
      final p = await _pumpTools(tester, api: _FakeApi(region: _regionIdx()));
      expect(p.taxCalls, 0, reason: 'номлар восита очилгандагина');
      await tester.tap(_k('ava_price_drops_chip'));
      await tester.pumpAndSettle();
      expect(_k('ava_price_drops_card'), findsOneWidget);
      final ctx = tester.element(_k('ava_price_drops_card'));
      // Эга (CONFIRMED): таклифлар сони ҳар рақам ёнида (review app-logic-3).
      expect(_texts(tester, 'ava_price_drop_0'),
          ['Пиёз', 'ava_price_offers', smPricePerUnit(ctx, 3200, 'kg'), '▼ 11%']);
      // 2 та таклиф = чегара (lowDataBelow 2) — маълумот етарли, белгисиз.
      expect(_texts(tester, 'ava_price_drop_1'),
          ['Картошка', 'ava_price_offers', smPricePerUnit(ctx, 4000, 'kg'), '▼ 2%']);
      expect(_k('ava_price_drop_2'), findsNothing, reason: 'сут арзонлашмаган; «Бўш» — маълумот кам (Q10)');
      expect(find.text('Бўш'), findsNothing, reason: '20 % арзонлашган, лекин 1 та таклиф — «Бугун арзонлашди»да йўқ');
      expect(find.textContaining('ava_price_low_data'), findsNothing);
      expect(find.text('ava_price_drops_title'), findsOneWidget, reason: 'индекс бугунники');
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

    testWidgets('номсиз гуруҳ юқорида бўлса ҳам — 5 та НОМЛИ қатор (сузгич лимитдан олдин; review app-logic-2)',
        (tester) async {
      final idx = SmPriceIndex(id: 'xorazm', day: _today, rows: [
        _row('deleted_group', 1000, p1: 3000), // 66 % — таксономияда йўқ
        _row('onion', 3200, p1: 3636), // 11
        _row('potato', 4000, p1: 4400), // 9
        _row('carrot', 1000, p1: 1075), // 6
        _row('milk', 9600, p1: 10000, u: 'l'), // 4
        _row('kefir', 2000, p1: 2062, u: 'l'), // 3
      ]);
      await _pumpTools(tester, api: _FakeApi(region: idx), taxonomy: _txOther);
      await tester.tap(_k('ava_price_drops_chip'));
      await tester.pumpAndSettle();
      final titles = [for (var i = 0; i < 6; i++) if (_k('ava_price_drop_$i').evaluate().isNotEmpty) _texts(tester, 'ava_price_drop_$i').first];
      expect(titles, ['Пиёз', 'Картошка', 'Сабзи', 'Сут', 'Кефир'], reason: '«Кефир» (6-ўрин) номсиз қатор ўрнига');
    });

    testWidgets('бир хил номли гуруҳлар («Бошқалар» ҳар категорияда) — «Категория → Гуруҳ»; ноёб ном — ўзи (critic 1)',
        (tester) async {
      final idx = SmPriceIndex(id: 'xorazm', day: _today, rows: [
        _row('vegetables_other', 800, p1: 1000), // 20
        _row('dairy_other', 900, p1: 1000), // 10
        _row('onion', 3200, p1: 3400), // 5
      ]);
      await _pumpTools(tester, api: _FakeApi(region: idx), taxonomy: _txOther);
      await tester.tap(_k('ava_price_drops_chip'));
      await tester.pumpAndSettle();
      expect(_texts(tester, 'ava_price_drop_0').first, 'Сабзавотлар → Бошқалар');
      expect(_texts(tester, 'ava_price_drop_1').first, 'Сут маҳсулотлари → Бошқалар');
      expect(_texts(tester, 'ava_price_drop_2').first, 'Пиёз');
    });

    testWidgets('тунги ҳисобгача (кечаги индекс) — «Вчера подешевело» ва ҳисоб санаси; таклифлар сони (ҳақиқий матн)',
        (tester) async {
      // Тошкент 2026-12-15 01:00: бугунги ҳисоб (02:50) ҳали йўқ — индекс 14.12 ники (critic 4).
      await _pumpTools(tester,
          api: _FakeApi(region: _regionIdx(day: '2026-12-14')),
          now: DateTime.utc(2026, 12, 14, 20),
          locale: const Locale('ru'));
      await tester.tap(_k('ava_price_drops_chip'));
      await tester.pumpAndSettle();
      expect(find.text('Вчера подешевело'), findsOneWidget);
      expect(find.text('Сегодня подешевело'), findsNothing);
      expect(find.textContaining('14.12'), findsOneWidget, reason: 'изоҳда ҳисоб санаси');
      expect(_texts(tester, 'ava_price_drop_0').take(2), ['Пиёз-ru', 'Предложений: 3']);
      expect(_texts(tester, 'ava_price_drop_1').take(2), ['Картошка-ru', 'Предложений: 2']);
      expect(find.textContaining('мало данных'), findsNothing, reason: 'маълумоти кам қатор бу рўйхатда йўқ (Q10)');
    });

    testWidgets('бугунги индекс — «Сегодня подешевело» ва бугунги сана (ҳақиқий матн)', (tester) async {
      await _pumpTools(tester, api: _FakeApi(region: _regionIdx()), locale: const Locale('ru'));
      await tester.tap(_k('ava_price_drops_chip'));
      await tester.pumpAndSettle();
      expect(find.text('Сегодня подешевело'), findsOneWidget);
      expect(find.textContaining('13.12'), findsOneWidget);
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

    testWidgets('барча қаторлар маълумот кам — «энг арзон» белгиси йўқ', (tester) async {
      final g = SmPriceIndex(id: 'onion', day: _today, rows: [
        _row('onion', 3000, r: 'tashkent', n: 1),
        _row('onion', 3500, r: 'xorazm', n: 1),
      ]);
      await _pumpTools(tester, api: _FakeApi(group: g), groupId: 'onion');
      await tester.tap(_k('ava_price_regions_chip'));
      await tester.pumpAndSettle();
      expect(_k('ava_price_region_tashkent'), findsOneWidget);
      expect(find.text('sm_cheapest_badge'), findsNothing);
    });

    testWidgets('энг арзон нарх икки вилоятда тенг — «энг арзон» белгиси йўқ (Супермаркетдаги қоида билан бир хил)',
        (tester) async {
      // Review tie-cheapest-badge: аввал тенгликда белги id бўйича биринчисига берилиб, «дешевле всех» ёлғон чиқарди.
      final g = SmPriceIndex(id: 'onion', day: _today, rows: [
        _row('onion', 3200, r: 'samarkand', n: 5),
        _row('onion', 3200, r: 'xorazm', n: 3),
        _row('onion', 3500, r: 'tashkent', n: 4),
      ]);
      await _pumpTools(tester, api: _FakeApi(group: g), groupId: 'onion');
      await tester.tap(_k('ava_price_regions_chip'));
      await tester.pumpAndSettle();
      expect(_k('ava_price_region_samarkand'), findsOneWidget);
      expect(_k('ava_price_region_xorazm'), findsOneWidget);
      expect(find.text('sm_cheapest_badge'), findsNothing, reason: 'тенг — белги йўқ (smCheapestComparableId каби)');
    });

    testWidgets('номи йўқ вилоят — қатор йўқ (хом id чиқмайди); номлар ўқилмади — «Ҳозирча маълумот йўқ» (critic 5)',
        (tester) async {
      await _pumpTools(tester,
          api: _FakeApi(group: _groupIdx()), groupId: 'onion', names: const {'xorazm': 'Хоразм', 'samarkand': 'Самарқанд'});
      await tester.tap(_k('ava_price_regions_chip'));
      await tester.pumpAndSettle();
      expect(_k('ava_price_region_tashkent'), findsNothing);
      expect(find.textContaining('tashkent'), findsNothing);
      expect(_k('ava_price_region_samarkand'), findsOneWidget);
      expect(_k('ava_price_region_xorazm'), findsOneWidget);
    });

    testWidgets('вилоят номлари ўқилмади (бўш) — хом id эмас, «Ҳозирча маълумот йўқ»', (tester) async {
      await _pumpTools(tester, api: _FakeApi(group: _groupIdx()), groupId: 'onion', names: const {});
      await tester.tap(_k('ava_price_regions_chip'));
      await tester.pumpAndSettle();
      expect(_k('ava_price_none'), findsOneWidget);
      for (final id in ['tashkent', 'samarkand', 'xorazm']) {
        expect(find.textContaining(id), findsNothing);
      }
    });

    testWidgets('харидор вилояти озчиликдаги бирликда — ўз қатори («сиз», босилади) йўқолмайди (review app-logic-4)',
        (tester) async {
      final g = SmPriceIndex(id: 'onion', day: _today, rows: [
        _row('onion', 1500, u: 'piece', r: 'tashkent'),
        _row('onion', 1400, u: 'piece', r: 'samarkand'),
        _row('onion', 3500, r: 'xorazm'),
      ]);
      final p = await _pumpTools(tester, api: _FakeApi(group: g), groupId: 'onion');
      await tester.tap(_k('ava_price_regions_chip'));
      await tester.pumpAndSettle();
      expect(_k('ava_price_region_xorazm'), findsOneWidget);
      expect(_texts(tester, 'ava_price_region_xorazm').first, 'Хоразм · ava_price_you');
      expect(_k('ava_price_region_tashkent'), findsNothing, reason: 'дона нархи кг нархи билан солиштирилмайди');
      expect(find.text('sm_cheapest_badge'), findsNothing, reason: 'битта вилоят — солиштириш йўқ, «энг арзон» эмас');
      await tester.tap(_k('ava_price_region_xorazm'));
      expect(p.opened, ['onion']);
    });

    testWidgets('«Бошқалар» гуруҳи — сарлавҳада «Категория → Гуруҳ» (ҳақиқий матн)', (tester) async {
      final g = SmPriceIndex(id: 'dairy_other', day: _today, rows: [
        _row('dairy_other', 3000, r: 'xorazm'),
        _row('dairy_other', 2500, r: 'samarkand'),
      ]);
      await _pumpTools(tester, api: _FakeApi(group: g), groupId: 'dairy_other', taxonomy: _txOther, locale: const Locale('ru'));
      await tester.tap(_k('ava_price_regions_chip'));
      await tester.pumpAndSettle();
      expect(find.text('Сут маҳсулотлари-ru → Бошқалар-ru — самая низкая цена'), findsOneWidget);
      expect(find.textContaining('13.12'), findsOneWidget);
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
          // AI сервер калити ёқиқ — варақа энг узун ҳолатида (тугмалар + саволлар + восита + «Тўлиқ чат»).
          status: _Svc().getStatus(),
          tools: AvaPriceTools(
            regionId: 'r0',
            groupId: 'onion',
            api: _FakeApi(group: g),
            loadTaxonomy: () async => smTaxonomyFixture,
            loadRegionNames: (_) async => {for (var i = 0; i < 14; i++) 'r$i': 'Вилоят $i'},
            onOpenGroup: (_) {},
            now: () => _now,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      // Эга 2026-12-23: тепада «AVA ёрдамчиси» блоки — восита пастда, варақ сурилади.
      await tester.ensureVisible(_k('ava_price_regions_chip'));
      await tester.pumpAndSettle();
      await tester.tap(_k('ava_price_regions_chip'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(_k('ava_price_region_r0'), findsOneWidget);
      expect(_k('ava_price_region_r13'), findsOneWidget, reason: '14 та қатор ҳаммаси қурилган');
      final scroll = find.descendant(of: find.byType(AvaQuickSheet), matching: find.byType(SingleChildScrollView));
      expect(scroll, findsOneWidget);
      await tester.dragUntilVisible(_k('ava_quick_full'), scroll, const Offset(0, -200));
      expect(_k('ava_quick_full').hitTestable(), findsOneWidget, reason: '«Тўлиқ чат» тугмасига етиш мумкин');
    });
  });

  group('пуфакчадан очиш (openAvaBubbleAssistant)', () {
    final today = smTashkentDateKey(DateTime.now());

    // Номлар кеши сессия бўйича (статик) — ҳар тест тоза бошлансин.
    setUp(AvaPriceNamesCache.resetForTest);
    tearDown(ServiceConfigHolder.resetForTest);

    Future<NavigatorState> pumpNav(WidgetTester tester) async {
      // Варақа тепасида 5 та AI'сиз тугма (эга 2026-12-17) — восита қаторлари экранга сиғиши учун баландроқ экран.
      tester.view.physicalSize = const Size(400 * 2, 1000 * 2);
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
      String? regionId = 'xorazm',
      bool scoped = true,
      bool smOpen = true,
      List<String>? groups,
      List<Widget>? pushed,
      SmAccess? Function()? peekAccess,
      Future<SmAccess> Function()? loadAccess,
      Future<SmTaxonomy?> Function()? loadTaxonomy,
      Future<Map<String, String>> Function(String lang)? loadRegionNames,
    }) =>
        openAvaBubbleAssistant(
          nav,
          module: module,
          scoped: scoped,
          subject: subject,
          phone: () async => '998901234567',
          service: _Svc(),
          push: (w) async => pushed?.add(w),
          regionId: regionId,
          peekAccess: peekAccess,
          loadAccess: loadAccess,
          supermarketOpen: () => smOpen,
          priceApi: api,
          loadTaxonomy: loadTaxonomy ?? () async => smTaxonomyFixture,
          loadRegionNames: loadRegionNames ?? (_) async => _names,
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
      // Робот варағида 6-тугма («Қаердан олсам арзон?», эга 2026-12-18) — варақа узайди, қатор пастроқда: сурилади.
      await tester.ensureVisible(_k('ava_price_region_xorazm'));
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
      // Эга 2026-12-23: тепада «AVA ёрдамчиси» блоки — восита пастда, варақ сурилади.
      await tester.ensureVisible(_k('ava_price_drops_chip'));
      await tester.pumpAndSettle();
      await tester.tap(_k('ava_price_drops_chip'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(_k('ava_price_drop_1'));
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

    // Эга 2026-12-14 (қарор 1 = B): стекда Супермаркет йўқ ([openGroup] `null`) — сукут йўли янги Супермаркетни
    // бошланғич гуруҳ ПУФАКЧАДАН белгиси билан очади (юклаш пайтида устида бошқа экран очилса — гуруҳ очилмайди;
    // белгининг маъноси — sm_screens_test.dart «пуфакчадан бошланғич гуруҳ»).
    testWidgets('стекда Супермаркет йўқ: «Бугун арзонлашди» қатори → янги Супермаркет, initialFromBubble = true',
        (tester) async {
      final nav = await pumpNav(tester);
      final calls = <(bool, String?, bool)>[];
      unawaited(openAvaBubbleAssistant(nav,
          module: AvaBubbleModules.home,
          scoped: true,
          phone: () async => '998901234567',
          service: _Svc(),
          regionId: 'xorazm',
          supermarketOpen: () => true,
          priceApi: _FakeApi(region: _regionIdx(day: today)),
          loadTaxonomy: () async => smTaxonomyFixture,
          loadRegionNames: (_) async => _names,
          openSupermarket: (n, {initialGroupId, initialFromBubble = false}) async =>
              calls.add((identical(n, nav), initialGroupId, initialFromBubble))));
      await tester.pumpAndSettle();
      await tester.tap(_k('ava_price_drops_chip'));
      await tester.pumpAndSettle();
      await tester.tap(_k('ava_price_drop_0')); // пиёз
      await tester.pumpAndSettle();
      expect(_k('ava_quick_sheet'), findsNothing, reason: 'варақа ёпилди');
      expect(calls, [(true, 'onion', true)], reason: 'бир марта, ўша навигаторда, пуфакча белгиси билан');
    });

    // Review bubble-from-above-moved-on-stale-push (олтинчи текширув, A19): Супермаркет очувчиси сўров пайтидаги энг
    // юқори экранни эслайди. Ҳақиқий варақа йўли: қатор босилгач варақа ёпилади (Navigator.pop), очувчи ундан КЕЙИН
    // чақирилади — юқори экран варақа эмас, Супермаркет. Варақа олинса, кутишдан кейин ҳар бир сўров ташланарди.
    testWidgets('Супермаркет каталоги юкланаётганда: «Бугун арзонлашди» қатори → юклангач ўша Супермаркетда гуруҳ',
        (tester) async {
      SharedPreferences.setMockInitialValues({'user_phone': '+998901234567'});
      SupermarketAccessCache.resetForTest();
      SmCatalogCache.resetForTest();
      addTearDown(SmCatalogCache.resetForTest);
      final nav = await pumpNav(tester);
      final sm = _GatedSmApi();
      final c = SupermarketController(api: sm);
      addTearDown(c.dispose);
      unawaited(c.load());
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => SupermarketHomeScreen(controller: c))));
      Future<void> settle() async {
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 300));
        }
      }

      await settle();
      expect(c.loading, isTrue);
      final opener = tester
          .widget<AvaBubbleScope>(
              find.byWidgetPredicate((w) => w is AvaBubbleScope && w.module == AvaBubbleModules.supermarket).last)
          .openSubject!;
      unawaited(openAvaBubbleAssistant(nav,
          module: AvaBubbleModules.supermarket,
          scoped: true,
          phone: () async => '998901234567',
          service: _Svc(),
          regionId: 'xorazm',
          supermarketOpen: () => true,
          priceApi: _FakeApi(region: _regionIdx(day: today)),
          loadTaxonomy: () async => smTaxonomyFixture,
          loadRegionNames: (_) async => _names,
          openGroup: opener));
      await settle();
      // Эга 2026-12-23: тепада ёрдамчи блоки (5 тугма) — восита пастда, варақ сурилади.
      await tester.ensureVisible(_k('ava_price_drops_chip'));
      await settle();
      await tester.tap(_k('ava_price_drops_chip'));
      await settle();
      await tester.ensureVisible(_k('ava_price_drop_0'));
      await settle();
      await tester.tap(_k('ava_price_drop_0')); // пиёз
      await settle();
      expect(_k('ava_quick_sheet'), findsNothing, reason: 'варақа ёпилди');
      expect(find.byType(SmGroupScreen, skipOffstage: false), findsNothing, reason: 'каталог ҳали йўқ — кутади');
      sm.gate.complete();
      await tester.pumpAndSettle();
      final g = tester.widget<SmGroupScreen>(find.byType(SmGroupScreen));
      expect(g.group.id, 'onion');
      expect(identical(g.controller, c), isTrue, reason: 'ўша Супермаркет (ягона сават)');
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

    for (final (why, module, region, smOpen, scoped) in [
      ('Такси экрани', AvaBubbleModules.taxi, 'xorazm', true, true),
      ('Ҳамён экрани', AvaBubbleModules.wallet, 'xorazm', true, true),
      ('вилоят номаълум', AvaBubbleModules.home, '', true, true),
      ('Супермаркет ҳудудда ўчиқ (қатор ўчиқ модулни очмасин)', AvaBubbleModules.home, 'xorazm', false, true),
      // Review app-logic-5: белгисиз экран (шаҳар такси, сават, профил…) — саволлар учун сукут «home», восита эмас.
      ('белгисиз экран (сукут home)', AvaBubbleModules.home, 'xorazm', true, false),
    ]) {
      testWidgets('$why — восита йўқ ва индекс ЎҚИЛМАЙДИ', (tester) async {
        final nav = await pumpNav(tester);
        final api = _FakeApi(region: _regionIdx(day: today));
        unawaited(open(nav, module: module, api: api, regionId: region, smOpen: smOpen, scoped: scoped));
        await tester.pumpAndSettle();
        expect(_k('ava_quick_sheet'), findsOneWidget);
        expect(_k('ava_price_tools'), findsNothing);
        expect(api.calls, isEmpty);
      });
    }

    group('харидор вилояти — Супермаркет билан бир хил манба (review contract-parity-3)', () {
      // Илова ҳудуди (география): Хоразм. Админ туманни бошқа вилоят марказига улаган — хизмат вилояти бошқа.
      setUp(() => ServiceConfigHolder.setForTest(regionId: 'xorazm'));

      testWidgets('рухсат кешда йўқ (30 дақ ўтган) — сервер рухсатидаги хизмат вилояти, илова ҳудуди ЭМАС', (tester) async {
        final nav = await pumpNav(tester);
        final api = _FakeApi(region: _regionIdx(day: today));
        var loads = 0;
        // Жавоб кечикади (совуқ callable 3–5 с): варақа ва одатий саволлар ДАРҲОЛ, восита — жавобдан кейин (review
        // a7-test-does-not-prove-nonblocking: аввалги тест жавобни дарҳол қайтарарди ва кутишни ушламасди).
        final access = Completer<SmAccess>();
        unawaited(open(nav,
            module: AvaBubbleModules.home,
            api: api,
            regionId: null,
            peekAccess: () => null,
            loadAccess: () {
              loads++;
              return access.future;
            }));
        await tester.pumpAndSettle();
        expect(_k('ava_quick_sheet'), findsOneWidget, reason: 'варақа рухсатни кутмай очилади');
        expect(find.text('ava_q_what_can'), findsOneWidget, reason: 'одатий саволлар ҳам дарҳол');
        expect(loads, 1);
        expect(api.calls, isEmpty, reason: 'вилоят ҳали маълум эмас — индекс ўқилмайди');
        expect(_k('ava_price_drops_chip'), findsNothing);
        access.complete(const SmAccess(allowed: true, regionId: 'karakalpak'));
        await tester.pumpAndSettle();
        expect(api.calls, ['region:karakalpak']);
        expect(_k('ava_price_drops_chip'), findsOneWidget);
      });

      testWidgets('рухсат кешда (≤ 30 дақ) — тармоқсиз ўша вилоят', (tester) async {
        final nav = await pumpNav(tester);
        final api = _FakeApi(region: _regionIdx(day: today));
        var loads = 0;
        unawaited(open(nav,
            module: AvaBubbleModules.home,
            api: api,
            regionId: null,
            peekAccess: () => const SmAccess(allowed: true, regionId: 'karakalpak'),
            loadAccess: () async {
              loads++;
              return SmAccess.denied;
            }));
        await tester.pumpAndSettle();
        expect(loads, 0);
        expect(api.calls, ['region:karakalpak']);
      });

      testWidgets('рухсат сўрови хато (denied) — илова ҳудуди (Супермаркет контроллери қоидаси, smBuyerRegionOf)',
          (tester) async {
        final nav = await pumpNav(tester);
        final api = _FakeApi(region: _regionIdx(day: today));
        unawaited(open(nav,
            module: AvaBubbleModules.home,
            api: api,
            regionId: null,
            peekAccess: () => null,
            loadAccess: () async => SmAccess.denied));
        await tester.pumpAndSettle();
        expect(api.calls, ['region:xorazm']);
        expect(_k('ava_price_drops_chip'), findsOneWidget);
      });

      testWidgets('рухсат сўрови ташлади ва илова ҳудуди ҳам йўқ — восита йўқ, йиқилмайди', (tester) async {
        ServiceConfigHolder.setForTest();
        final nav = await pumpNav(tester);
        final api = _FakeApi(region: _regionIdx(day: today));
        unawaited(open(nav,
            module: AvaBubbleModules.home,
            api: api,
            regionId: null,
            peekAccess: () => null,
            loadAccess: () async => throw Exception('offline')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(_k('ava_quick_sheet'), findsOneWidget);
        expect(_k('ava_price_tools'), findsNothing);
        expect(api.calls, isEmpty);
      });
    });

    testWidgets('номлар сессияда эсда: иккинчи варақада таксономия ва вилоят номлари қайта ЎҚИЛМАЙДИ (review app-logic-6)',
        (tester) async {
      final nav = await pumpNav(tester);
      var tax = 0;
      final langs = <String>[];
      Future<void> openAndShowRegions() async {
        unawaited(open(nav,
            module: AvaBubbleModules.supermarket,
            subject: 'onion',
            api: _FakeApi(region: _regionIdx(day: today), group: _groupIdx(day: today)),
            loadTaxonomy: () async {
              tax++;
              return smTaxonomyFixture;
            },
            loadRegionNames: (lang) async {
              langs.add(lang);
              return _names;
            }));
        await tester.pumpAndSettle();
        await tester.tap(_k('ava_price_regions_chip'));
        await tester.pumpAndSettle();
        expect(_k('ava_price_regions_card'), findsOneWidget);
        nav.pop(); // варақа ёпилади (фойдаланувчи пастга суриб ёпгандек)
        await tester.pumpAndSettle();
        expect(_k('ava_quick_sheet'), findsNothing);
      }

      await openAndShowRegions();
      await openAndShowRegions();
      expect(tax, 1, reason: 'taxonomy/supermarket (~158 KB) бир марта');
      expect(langs, ['uz_Cyrl'], reason: 'geo_regions бир марта (шу тил учун)');
    });

    testWidgets('хато ва бўш жавоб эсда қолмайди — кейинги варақада қайта уринилади', (tester) async {
      final nav = await pumpNav(tester);
      var tax = 0;
      var names = 0;
      Future<void> openRegions() async {
        unawaited(open(nav,
            module: AvaBubbleModules.supermarket,
            subject: 'onion',
            api: _FakeApi(region: _regionIdx(day: today), group: _groupIdx(day: today)),
            loadTaxonomy: () async {
              tax++;
              if (tax == 1) throw Exception('offline');
              return smTaxonomyFixture;
            },
            loadRegionNames: (_) async => ++names == 1 ? const <String, String>{} : _names));
        await tester.pumpAndSettle();
        await tester.tap(_k('ava_price_regions_chip'));
        await tester.pumpAndSettle();
      }

      await openRegions();
      expect(_k('ava_price_none'), findsOneWidget, reason: 'номлар йўқ — хом id эмас');
      nav.pop();
      await tester.pumpAndSettle();
      await openRegions();
      expect(_k('ava_price_region_xorazm'), findsOneWidget);
      expect((tax, names), (2, 2));
    });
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

    testWidgets('белгили экран — scoped; белгисиз экран — сукут home, scoped ЭМАС (нарх воситаси йўқ; review app-logic-5)',
        (tester) async {
      final c = AvaBubbleController();
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: navKey,
        navigatorObservers: [c.tracker],
        home: AvaBubbleScope(controller: c, root: true, module: AvaBubbleModules.home, child: const Text('home')),
      ));
      await tester.pump();
      expect((c.target.module, c.target.scoped), (AvaBubbleModules.home, true));
      unawaited(navKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('taxi')))));
      await tester.pumpAndSettle();
      expect((c.target.module, c.target.scoped), (AvaBubbleModules.home, false), reason: 'саволлар — умумий');
      unawaited(navKey.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => AvaBubbleScope(controller: c, module: AvaBubbleModules.markets, child: const Text('bozor')),
      )));
      await tester.pumpAndSettle();
      expect((c.target.module, c.target.scoped), (AvaBubbleModules.markets, true));
    });

    testWidgets(
        'гуруҳ очувчи — стекдаги энг юқори Супермаркет белгисиники (устида бозор бўлса ҳам; ўша сават); йўқ — null '
        '(review app-logic-1)', (tester) async {
      final c = AvaBubbleController();
      final navKey = GlobalKey<NavigatorState>();
      final opened = <String>[];
      await tester.pumpWidget(MaterialApp(
        navigatorKey: navKey,
        navigatorObservers: [c.tracker],
        home: AvaBubbleScope(controller: c, root: true, module: AvaBubbleModules.home, child: const Text('home')),
      ));
      await tester.pump();
      expect(c.target.openGroup, isNull, reason: 'Супермаркет очилмаган — умумий йўл (янги Супермаркет)');
      Future<void> push(Widget w) async {
        unawaited(navKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => w)));
        await tester.pumpAndSettle();
      }

      await push(AvaBubbleScope(
        controller: c,
        module: AvaBubbleModules.supermarket,
        openSubject: (id) async => opened.add('home:$id'),
        child: const Scaffold(body: Text('sm')),
      ));
      await c.target.openGroup!('potato');
      await push(AvaBubbleScope(
        controller: c,
        module: AvaBubbleModules.supermarket,
        subject: 'onion',
        openSubject: (id) async => opened.add('group:$id'),
        child: const Scaffold(body: Text('onion')),
      ));
      await c.target.openGroup!('rice');
      // Байрам → «Мол бозори» каби: Супермаркет устида бозор экрани.
      await push(AvaBubbleScope(controller: c, module: AvaBubbleModules.markets, child: const Scaffold(body: Text('bozor'))));
      expect(c.target.subject, isNull);
      await c.target.openGroup!('milk');
      expect(opened, ['home:potato', 'group:rice', 'group:milk']);
      for (var i = 0; i < 3; i++) {
        navKey.currentState!.pop();
        await tester.pumpAndSettle();
      }
      expect(c.target.openGroup, isNull, reason: 'Супермаркет ёпилди — эски очувчи ишлатилмайди');
    });

    test('номлар кеши: 30 дақиқа эсда (Супермаркет каталоги чегараси), кейин қайта; бўш/хато эсда қолмайди; тил бўйича',
        () async {
      AvaPriceNamesCache.resetForTest();
      addTearDown(AvaPriceNamesCache.resetForTest);
      final t0 = DateTime(2026, 12, 14, 10);
      var tax = 0;
      Future<SmTaxonomy?> load() async {
        tax++;
        return smTaxonomyFixture;
      }

      await AvaPriceNamesCache.taxonomy(load, now: t0);
      await AvaPriceNamesCache.taxonomy(load, now: t0.add(const Duration(minutes: 29)));
      expect(tax, 1);
      await AvaPriceNamesCache.taxonomy(load, now: t0.add(const Duration(minutes: 30)));
      expect(tax, 2, reason: 'SmCatalogCache.maxStale дан эски — қайта ўқилади');
      AvaPriceNamesCache.resetForTest();
      var empty = 0;
      Future<SmTaxonomy?> loadEmpty() async {
        empty++;
        return SmTaxonomy.empty;
      }

      await AvaPriceNamesCache.taxonomy(loadEmpty, now: t0);
      await AvaPriceNamesCache.taxonomy(loadEmpty, now: t0);
      expect(empty, 2, reason: 'бўш таксономия эсда қолмайди');
      await expectLater(AvaPriceNamesCache.taxonomy(() async => throw Exception('offline'), now: t0), throwsException);

      final langs = <String>[];
      Future<Map<String, String>> names(String lang) async {
        langs.add(lang);
        return lang == 'ru' ? const {} : _names;
      }

      await AvaPriceNamesCache.regionNames('uz_Cyrl', names, now: t0);
      await AvaPriceNamesCache.regionNames('uz_Cyrl', names, now: t0);
      await AvaPriceNamesCache.regionNames('ru', names, now: t0);
      await AvaPriceNamesCache.regionNames('ru', names, now: t0);
      expect(langs, ['uz_Cyrl', 'ru', 'ru'], reason: 'тил бўйича; бўш жавоб эсда қолмайди');
    });

    test('AvaQuickResult.openGroup — савол эмас, гуруҳ', () {
      const r = AvaQuickResult.openGroup('onion');
      expect(r.groupId, 'onion');
      expect(r.prompt, isNull);
      expect(const AvaQuickResult('x').groupId, isNull);
    });
  });
}
