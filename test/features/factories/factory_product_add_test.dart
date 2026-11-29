import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/business_map/domain/business.dart';
import 'package:ava_gurlan/features/business_map/screens/business_product_form_screen.dart';
import 'package:ava_gurlan/features/factories/screens/factory_manage_screen.dart';
import 'package:ava_gurlan/features/factories/screens/factory_page_screen.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_shop.dart';
import 'package:ava_gurlan/features/tv_market/repositories/tv_shop_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../markets/taxonomy_fixture.dart';

// Эга 2026-11-29: «Ҳозир маҳсулот қўшиб бўлмаяпти, тузат».
// Symptom: завод эгаси «Заводлар» → ўз заводи саҳифасида маҳсулот қўша олмасди.
// Root cause: FactoryPageScreen ва FactoryManageScreen'да каталогга (BusinessProductsScreen) ҲЕЧ ҚАНДАЙ йўл йўқ эди;
// ягона йўл «Менинг бизнесим» → қаторнинг ўзи (завод тугмаси эмас) → «Кейинги қадам» эди. Қўшилган маҳсулот эса
// `pending` (олдиндан модерация) бўлгани учун саҳифада (фақат active) кўринмасди — «қўшилмади» деб туюларди.
// Форма ва rules'нинг ўзи ишлайди (пастдаги 1-гуруҳ; rules: functions/test/tv_shop_items_rules.test.js A2).

const _owner = '998901110001';
const _visitor = '998901110002';

class _FakeShop implements TvShopRepository {
  TvShopItem? created;
  final calls = <String>[];
  @override
  Future<void> ensureShop({required String ownerPhone, required String name}) async => calls.add('ensureShop');
  @override
  Future<String> createItem(TvShopItem item) async {
    created = item;
    calls.add('create');
    return 'it1';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

Business _factory(String subtype) => Business.tryFromMap('fab1', {
      'ownerId': _owner,
      'name': 'Non zavodi',
      'category': 'manufacturing',
      'subtype': subtype,
      'phone': _owner,
      'lat': 41.5,
      'lng': 60.5,
      'districtId': 'gurlan',
      'factory': {'sellWholesale': true, 'showVideos': true},
      'producerVerification': {'status': 'approved'},
    })!;

TvShopItem _item(String id, String status) => TvShopItem.fromMap(id, {
      'ownerPhone': _owner,
      'title': 'Non $id',
      'price': 5000,
      'priceUnit': 'piece',
      'photoUrls': ['https://x/$id.jpg'],
      'businessId': 'fab1',
      'status': status,
    });

Future<_FakeShop> _fillAndSave(WidgetTester tester, String subtype, {String? category}) async {
  tester.view.physicalSize = const Size(420 * 2, 1800 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final shop = _FakeShop();
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: BusinessProductFormScreen(
      business: _factory(subtype),
      repository: shop,
      ownerPhone: _owner,
      pickPhotos: (room) async => ['p0.jpg'],
      uploadPhotos: (phone, paths) async => [for (final p in paths) 'https://cdn/$p'],
      loadTaxonomy: () async => kTaxonomyV3,
      isModuleOpenable: (_) => true,
      resolveRegionId: (_) async => 'xorazm',
    ),
  ));
  await tester.pumpAndSettle();
  if (category != null) {
    final chip = find.byKey(ValueKey('market_cat_$category'));
    if (chip.evaluate().isNotEmpty) {
      await tester.tap(chip);
      await tester.pumpAndSettle();
    }
  }
  await tester.enterText(find.byKey(const ValueKey('bizprod_name')), 'Non');
  await tester.enterText(find.byKey(const ValueKey('bizprod_price')), '5 000');
  final add = find.byKey(const ValueKey('bizprod_add_photos'));
  await tester.scrollUntilVisible(add, 200, scrollable: find.byType(Scrollable).first);
  await tester.tap(add);
  await tester.pumpAndSettle();
  final save = find.byKey(const ValueKey('bizprod_save'));
  await tester.scrollUntilVisible(save, 200, scrollable: find.byType(Scrollable).first);
  await tester.tap(save);
  await tester.pumpAndSettle();
  return shop;
}

void main() {
  group('Форма (завод каталоги) — ёзув шакли тўғри', () {
    for (final sub in ['Нонвойхона', '', 'Ўз матним']) {
      testWidgets('subtype «$sub»: pending, businessId, ensureShop → create', (tester) async {
        final shop = await _fillAndSave(tester, sub);
        expect(shop.calls, ['ensureShop', 'create']);
        final m = shop.created!.toMap();
        expect(m['businessId'], 'fab1');
        expect(m['ownerPhone'], _owner);
        expect(m['status'], 'pending');
        expect(m['price'], 5000);
        expect((m['photoUrls'] as List).length, 1);
      });
    }

    testWidgets('«Гўштни қайта ишлаш» — Гўшт бозори: бўлимсиз сақлаш рад (хабар); бўлим танланса ёзилади', (tester) async {
      final none = await _fillAndSave(tester, 'Гўштни қайта ишлаш');
      expect(none.calls, isEmpty);
      expect(find.text('market_err_category'), findsOneWidget);
    });

    testWidgets('«Гўштни қайта ишлаш» + бўлим «Мол» → ёзилади (market meat, kg)', (tester) async {
      final shop = await _fillAndSave(tester, 'Гўштни қайта ишлаш', category: 'beef');
      expect(shop.calls, ['ensureShop', 'create']);
      final m = shop.created!.toMap();
      expect(m['market'], 'meat');
      expect(m['category'], 'beef');
      expect(m['priceUnit'], 'kg');
    });
  });

  group('Регрессия: завод саҳифасидан маҳсулот қўшиш йўли', () {
    testWidgets('эга: «Маҳсулот қўшиш» → каталог, бўш бўлса форма дарҳол (openForm=true)', (tester) async {
      final opened = <bool>[];
      await tester.pumpWidget(MaterialApp(
        home: FactoryPageScreen(
          business: _factory('Нонвойхона'),
          myUid: _owner,
          loadProducts: (_, owner) async => const [],
          loadSeller: (_) async => null,
          openProducts: (_, __, openForm) async => opened.add(openForm),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('factory_no_products_owner'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('factory_add_product')));
      await tester.pumpAndSettle();
      expect(opened, [true]);
    });

    testWidgets('эга текширувдаги маҳсулотини белги билан кўради (аввал умуман кўринмасди); меҳмонга — фақат фаол', (tester) async {
      final asked = <bool>[];
      Future<List<TvShopItem>> load(Business b, bool owner) async {
        asked.add(owner);
        return owner ? [_item('a', 'active'), _item('p', 'pending')] : [_item('a', 'active')];
      }

      await tester.pumpWidget(MaterialApp(
        home: FactoryPageScreen(business: _factory('Нонвойхона'), myUid: _owner, loadProducts: load, loadSeller: (_) async => null),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('factory_tile_p_p')), findsOneWidget);
      expect(find.text('listing_mod_status_pending'), findsOneWidget);
      expect(find.byKey(const ValueKey('factory_manage_products')), findsNothing); // фақат manage экранида
      expect(find.text('factory_manage_products'), findsOneWidget); // тугма матни (маҳсулот бор)

      await tester.pumpWidget(MaterialApp(
        home: FactoryPageScreen(key: const ValueKey('visitor'), business: _factory('Нонвойхона'), myUid: _visitor, loadProducts: load, loadSeller: (_) async => null),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('factory_tile_p_a')), findsOneWidget);
      expect(find.byKey(const ValueKey('factory_tile_p_p')), findsNothing);
      expect(find.byKey(const ValueKey('factory_add_product')), findsNothing);
      expect(asked, [true, false]);
    });

    testWidgets('«Заводни бошқариш»да ҳам «Маҳсулотлар» қатори бор', (tester) async {
      var opened = 0;
      await tester.pumpWidget(MaterialApp(
        home: FactoryManageScreen(
          business: _factory('Нонвойхона'),
          loadSeller: (_) async => null,
          openProducts: (_, __) async => opened++,
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('factory_manage_products')));
      await tester.pumpAndSettle();
      expect(opened, 1);
    });
  });
}
