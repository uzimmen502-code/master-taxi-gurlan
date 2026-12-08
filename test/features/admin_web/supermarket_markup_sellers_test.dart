// «AVA устамаси» → «Сотувчилар» (эга 2026-12-08): рўйхатда телефон фақат охирги 4 рақам (uid = телефон кўринмайди),
// тафсилотда тўлиқ телефон/СТИР (adminGetSmSeller), сақлаш — {level:'seller', sellerUid, pct, expectedVersion},
// превью маҳсулот `sellerKey` бўйича («N маҳсулотга · масалан A → B», юқорига 100), чегара 1000 %.
import 'package:ava_gurlan/features/admin_web/screens/supermarket_markup_admin_tab.dart';
import 'package:ava_gurlan/features/admin_web/screens/supermarket_markup_sellers_view.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_supermarket_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _k(String k) => find.byKey(ValueKey(k));

class _Fake extends AdminSupermarketService {
  final sets = <(String, num?, int)>[];
  final gets = <String>[];
  final queries = <String?>[];
  Object? failSet;

  static Map<String, dynamic> _row(String id, int p, String lvl, int bps, String sellerKey) => {
        'productId': id, 'name': 'Маҳсулот $id', 'groupId': 'rice', 'categoryId': 'grains', 'unit': 'kg', 'weighed': false,
        'partnerPrice': p, 'markupBps': bps, 'markupLevel': lvl, 'markupAmount': 0, 'finalPrice': p, 'stale': false, 'sellerKey': sellerKey,
      };

  @override
  Future<Map<String, dynamic>> getSmMarkup() async => {
        'markup': {'version': 7, 'products': {'p3': 500}, 'groups': {'rice': 300}, 'categories': <String, int>{}},
        'maxBps': 100000,
        'categories': [
          {'id': 'grains', 'names': {'uz_Cyrl': 'Ёрма'}, 'groups': [{'id': 'rice', 'names': {'uz_Cyrl': 'Гуруч'}}]},
        ],
        'products': [
          _row('p1', 18000, 'group', 300, 'pk_a'),
          _row('p2', 32000, 'seller', 750, 'pk_a'),
          _row('p3', 16000, 'product', 500, 'pk_a'), // ўз устамаси — сотувчи даражаси таъсир қилмайди
          _row('p4', 9000, 'group', 300, 'pk_b'),
        ],
      };

  @override
  Future<Map<String, dynamic>> listSmSellers({String? cursor, String? query}) async {
    queries.add(query);
    return {
      'sellers': [
        {'uid': '998901234567', 'sellerKey': 'pk_a', 'name': 'Олтин Шоли', 'legalForm': 'farm', 'districtId': 'gurlan', 'phoneLast4': '4567',
          'productsCount': 3, 'ordersCount': 14, 'status': 'active', 'markupPct': null},
        {'uid': '998909990012', 'sellerKey': 'pk_b', 'name': 'Хоразм савдо', 'legalForm': 'legal_entity', 'districtId': 'urganch',
          'phoneLast4': '0012', 'productsCount': 1, 'ordersCount': 0, 'status': 'suspended', 'markupPct': 7.5},
      ],
      'nextCursor': null,
    };
  }

  @override
  Future<Map<String, dynamic>> getSmSeller(String uid) async {
    gets.add(uid);
    return {'uid': uid, 'phone': '+998 90 123 45 67', 'stir': '305 123 456'};
  }

  @override
  Future<Map<String, dynamic>> setSmSellerMarkup({required String sellerUid, required num? pct, required int expectedVersion}) async {
    if (failSet != null) throw failSet!;
    sets.add((sellerUid, pct, expectedVersion));
    return {'ok': true, 'version': expectedVersion + 1};
  }
}

Future<_Fake> _open(WidgetTester t) async {
  await t.binding.setSurfaceSize(const Size(1300, 900));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final f = _Fake();
  await t.pumpWidget(MaterialApp(home: Scaffold(body: SmMarkupAdminTab(service: f))));
  await t.pumpAndSettle();
  await t.tap(_k('smmk_view_sellers'));
  await t.pumpAndSettle();
  return f;
}

void main() {
  test('pct ↔ bps; таъсир: sellerKey бўйича, ўз (маҳсулот) устамасилар чиқарилади; калит йўқ — null', () {
    expect(smSellerPctToBps(7.5), 750);
    expect(smSellerPctToBps(null), isNull);
    expect(smSellerBpsToPct(1500), 15);
    expect(smSellerBpsToPct(250), 2.5);
    expect(smSellerBpsToPct(null), isNull);
    final rows = [
      {'productId': 'a', 'sellerKey': 'k1', 'markupLevel': 'group'},
      {'productId': 'b', 'sellerKey': 'k1', 'markupLevel': 'product'},
      {'productId': 'c', 'sellerKey': 'k2', 'markupLevel': 'none'},
    ];
    expect([for (final r in smSellerAffectedRows(rows, 'k1')!) r['productId']], ['a']);
    expect(smSellerAffectedRows([{'productId': 'x'}], 'k1'), isNull, reason: 'эски сервер — sellerKey йўқ');
    expect(smSellerAffectedRows(rows, ''), isNull);
    expect(smMarkupPercentToBps('1000'), 100000);
    expect(smMarkupPercentToBps('1001'), -1);
  });

  testWidgets('рўйхат: ном + мақом, туман, ••4567, сонлар, ҳолат, устама %; телефон (uid) ҳеч қаерда кўринмайди', (t) async {
    await _open(t);
    expect(_k('smmk_seller_order'), findsOneWidget);
    expect(find.text('Тартиб: маҳсулот → сотувчи → гуруҳ → категория'), findsWidgets);
    expect(find.text('Олтин Шоли'), findsOneWidget);
    expect(find.text('Фермер хўжалиги'), findsOneWidget);
    expect(find.text('••4567'), findsOneWidget);
    expect(find.text('3 / 14'), findsOneWidget);
    expect(find.text('Тўхтатилган'), findsOneWidget);
    expect(t.widget<TextField>(_k('smmk_seller_pct_pk_b')).controller!.text, '7,5');
    expect(t.widget<TextField>(_k('smmk_seller_pct_pk_a')).controller!.text, '', reason: 'бўш — гуруҳ/категорияга қайтади');
    expect(find.textContaining('998901234567'), findsNothing);
    expect(find.textContaining('+998'), findsNothing);
  });

  testWidgets('тафсилот: тўлиқ телефон ва СТИР — adminGetSmSeller; сақлаш олдидан превью (sellerKey), кейин сервер чақируви', (t) async {
    final f = await _open(t);
    await t.tap(_k('smmk_seller_pk_a'));
    await t.pumpAndSettle();
    expect(f.gets, ['998901234567']);
    expect(t.widget<Text>(_k('smmk_seller_phone')).data, '+998 90 123 45 67');
    expect(t.widget<Text>(_k('smmk_seller_stir')).data, '305 123 456');
    await t.enterText(_k('smmk_seller_detail_pct'), '5');
    await t.pump();
    await t.tap(_k('smmk_seller_detail_save'));
    await t.pumpAndSettle();
    // pk_a: p1 (гуруҳ) + p2 (сотувчи) — 2 та; p3 ўз устамаси билан — йўқ. Мисол: 18 000 → 18 900.
    final preview = t.widget<Text>(_k('smmk_seller_preview')).data!;
    expect(preview, startsWith('2 маҳсулотга таъсир қилади'));
    expect(preview, contains('18 000'));
    expect(preview, contains('18 900'));
    await t.tap(_k('smmk_seller_confirm_ok'));
    await t.pumpAndSettle();
    expect(f.sets.single, ('998901234567', 5, 7));
  });

  testWidgets('қатордан: бўшатиш — pct null (олиб ташлаш превьюси); нотўғри фоиз — сақлаш тугмаси йўқ', (t) async {
    final f = await _open(t);
    await t.enterText(_k('smmk_seller_pct_pk_b'), '');
    await t.pump();
    await t.tap(_k('smmk_seller_save_pk_b'));
    await t.pumpAndSettle();
    expect(t.widget<Text>(_k('smmk_seller_preview')).data, '1 маҳсулот гуруҳ/категория устамасига қайтади');
    await t.tap(_k('smmk_seller_confirm_ok'));
    await t.pumpAndSettle();
    expect(f.sets.single, ('998909990012', null, 7));
    await t.enterText(_k('smmk_seller_pct_pk_a'), '1001');
    await t.pump();
    expect(_k('smmk_seller_save_pk_a'), findsNothing);
  });

  testWidgets('версия тўқнашуви — «Бошқа админ ўзгартирди», қайта юкланади', (t) async {
    final f = await _open(t);
    f.failSet = Exception('SETTINGS_VERSION_CONFLICT');
    await t.enterText(_k('smmk_seller_pct_pk_a'), '4');
    await t.pump();
    await t.tap(_k('smmk_seller_save_pk_a'));
    await t.pumpAndSettle();
    await t.tap(_k('smmk_seller_confirm_ok'));
    await t.pumpAndSettle();
    expect(find.text('Бошқа админ ўзгартирди — қайта юкланди.'), findsOneWidget);
  });
}
