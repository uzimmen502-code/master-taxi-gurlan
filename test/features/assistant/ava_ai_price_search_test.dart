// AVA AI (эга 2026-11-17): Plus = 25 000 сўм / 24 соат ва «Нарх қидириш» 1-босқич (клиент — фақат кўрсатиш),
// маҳсулот формасидаги ихтиёрий «тахминий вазн» (unitWeightG).

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/core/utils/formatters.dart';
import 'package:ava_gurlan/features/assistant/models/assistant_status.dart';
import 'package:ava_gurlan/features/assistant/services/assistant_service.dart';
import 'package:ava_gurlan/features/assistant/widgets/assistant_pro_sheet.dart';
import 'package:ava_gurlan/features/business_map/domain/business.dart';
import 'package:ava_gurlan/features/business_map/domain/business_category.dart';
import 'package:ava_gurlan/features/business_map/screens/business_product_form_screen.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_shop.dart';
import 'package:ava_gurlan/features/tv_market/repositories/tv_shop_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Релиз 154 (эга 2026-12-20): «Қаердан олсам арзон?» экранида қидирув йўқ — нарх қидируви модели/экран тестлари
// олиб ташланди (клиент `assistantPriceSearch` чақирмайди); Plus ҳолати ва варағи тестлари қолди.
class _FakeService implements AssistantService {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

class _FakeShop implements TvShopRepository {
  TvShopItem? created;
  Map<String, dynamic>? patch;
  @override
  Future<void> ensureShop({required String ownerPhone, required String name}) async {}
  @override
  Future<String> createItem(TvShopItem item) async {
    created = item;
    return 'item1';
  }

  @override
  Future<void> updateItem(String itemId, Map<String, dynamic> p) async => patch = p;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(420 * 2, 1600 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: home));
  await tester.pumpAndSettle();
}

void main() {
  group('AssistantStatus — 24 соатлик пасс ва нарх қидириш ҳолати', () {
    test('d10 пакети (10 кун): passPackage, isPass; priceSearch майдонлари', () {
      final s = AssistantStatus.fromMap({
        'pro': true,
        'paidUntil': DateTime(2026, 11, 18, 9, 30).millisecondsSinceEpoch,
        'packages': [
          {'id': 'd10', 'days': 10, 'price': 25000, 'promo': false, 'oneTime': false},
        ],
        'priceSearch': {'enabled': true, 'dailyLimit': 30, 'usedToday': 2},
      });
      expect(s.passPackage!.id, 'd10');
      expect(s.passPackage!.days, 10);
      expect(s.passPackage!.isPass, isTrue);
      expect(s.lifetime, isFalse, reason: '10 кун — «чекловсиз» эмас');
      expect(s.priceSearchEnabled, isTrue);
      expect(s.priceSearchDailyLimit, 30);
      expect(s.priceSearchUsedToday, 2);
    });

    test('эски сервер жавоби (priceSearch йўқ) — ёпиқ; эски once пакети isPass эмас', () {
      final s = AssistantStatus.fromMap({
        'packages': [
          {'id': 'once', 'days': 3650, 'price': 25000, 'oneTime': true},
        ],
      });
      expect(s.priceSearchEnabled, isFalse);
      expect(s.passPackage!.isPass, isFalse);
    });

    test('buyPackage pricingAck сервер PRICING_ACK билан бир хил', () {
      expect(AssistantService.pricingAck, 'pass_v3');
    });
  });

  group('AssistantProSheet — 10 кунлик пасс', () {
    testWidgets('пакет «Plus — {days} кун», нарх; нарх қидириш изоҳи', (tester) async {
      final status = AssistantStatus.fromMap({
        'packages': [
          {'id': 'd10', 'days': 10, 'price': 25000},
        ],
        'balance': 1000,
      });
      await _pump(tester, Scaffold(
        body: AssistantProSheet(status: status, service: _FakeService(), onTopUp: () {}, priceSearchRequired: true),
      ));
      expect(find.text('assistant_pass_label'), findsOneWidget);
      expect(find.text('assistant_pass_sub'), findsOneWidget);
      expect(find.text(formatMoney(25000)), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const ValueKey('assistant_pro_note_title'))).data, 'ps_plus_title');
      expect(find.text('assistant_onetime_label'), findsNothing, reason: 'доимий пакет матни йўқ');
    });
  });

  group('Тахминий вазн (unitWeightG)', () {
    test('модел: round-trip; йўқ/нотўғри → null, toMap ёзмайди (эски шакл)', () {
      TvShopItem base({int? w}) => TvShopItem(
          id: 'a', ownerPhone: '1', ownerName: 'x', title: 't', price: 1, photoUrl: '', kind: 'product',
          districtId: 'gurlan', districtLabel: '', unitWeightG: w);
      expect(base().toMap().containsKey('unitWeightG'), isFalse);
      expect(base(w: 1500).toMap()['unitWeightG'], 1500);
      expect(TvShopItem.fromMap('a', {'unitWeightG': 1500}).unitWeightG, 1500);
      expect(TvShopItem.fromMap('a', {'unitWeightG': 0}).unitWeightG, isNull);
      expect(TvShopItem.fromMap('a', {'unitWeightG': '500'}).unitWeightG, isNull);
      expect(TvShopItem.fromMap('a', {'unitWeightG': 10000001}).unitWeightG, isNull);
      expect(TvShopItem.fromMap('a', {}).unitWeightG, isNull);
    });

    Business biz() => Business(
          id: 'b1', ownerId: '998901111111', name: 'Дўкон', category: BusinessCategory.retail,
          phone: '998901234567', lat: 41.3, lng: 69.2, districtId: 'gurlan');

    testWidgets('форма: «1,5» кг → 1500 г сақланади; бўш — майдон йўқ', (tester) async {
      final shop = _FakeShop();
      await _pump(tester, BusinessProductFormScreen(
        business: biz(),
        repository: shop,
        ownerPhone: '998901111111',
        showMarketChoice: false,
        pickPhotos: (room) async => ['a.jpg'],
        uploadPhotos: (phone, paths) async => ['https://cdn/a.jpg'],
      ));
      await tester.enterText(find.byKey(const ValueKey('bizprod_name')), 'Олма');
      await tester.enterText(find.byKey(const ValueKey('bizprod_price')), '12000');
      await tester.enterText(find.byKey(const ValueKey('bizprod_weight')), '1,5');
      await tester.tap(find.byKey(const ValueKey('bizprod_add_photos')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('bizprod_save')));
      await tester.tap(find.byKey(const ValueKey('bizprod_save')));
      await tester.pumpAndSettle();
      expect(shop.created!.unitWeightG, 1500);
      expect(shop.created!.toMap()['unitWeightG'], 1500);
    });

    testWidgets('форма: нотўғри вазн — хато, сақланмайди', (tester) async {
      final shop = _FakeShop();
      await _pump(tester, BusinessProductFormScreen(
        business: biz(),
        repository: shop,
        ownerPhone: '998901111111',
        showMarketChoice: false,
        pickPhotos: (room) async => ['a.jpg'],
        uploadPhotos: (phone, paths) async => ['https://cdn/a.jpg'],
      ));
      await tester.enterText(find.byKey(const ValueKey('bizprod_name')), 'Олма');
      await tester.enterText(find.byKey(const ValueKey('bizprod_price')), '12000');
      await tester.enterText(find.byKey(const ValueKey('bizprod_weight')), '0');
      await tester.tap(find.byKey(const ValueKey('bizprod_add_photos')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('bizprod_save')));
      await tester.tap(find.byKey(const ValueKey('bizprod_save')));
      await tester.pumpAndSettle();
      expect(shop.created, isNull);
      expect(find.text('bizprod_err_weight'), findsOneWidget);
    });

    testWidgets('таҳрир: вазн ўчирилса — FieldValue.delete()', (tester) async {
      final shop = _FakeShop();
      final existing = TvShopItem(
          id: 'i1', ownerPhone: '998901111111', ownerName: 'x', title: 'Олма', price: 12000, photoUrl: 'https://x/a.jpg',
          photoUrls: const ['https://x/a.jpg'], kind: 'product', districtId: 'gurlan', districtLabel: '', businessId: 'b1',
          unitWeightG: 2000);
      await _pump(tester, BusinessProductFormScreen(business: biz(), repository: shop, ownerPhone: '998901111111', existing: existing));
      expect(find.text('2'), findsOneWidget, reason: 'мавжуд вазн кг да кўрсатилади');
      await tester.enterText(find.byKey(const ValueKey('bizprod_weight')), '');
      await tester.ensureVisible(find.byKey(const ValueKey('bizprod_save')));
      await tester.tap(find.byKey(const ValueKey('bizprod_save')));
      await tester.pumpAndSettle();
      expect(shop.patch!['unitWeightG'], isA<FieldValue>());
    });
  });
}
