import 'package:ava_gurlan/core/utils/order_receipt_format.dart';
import 'package:ava_gurlan/features/courier/controllers/courier_controller.dart';
import 'package:ava_gurlan/features/supermarket/data/sm_address_book.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart' show SmPlaceResult;
import 'package:ava_gurlan/features/supermarket/domain/sm_showcase.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_order_placed_screen.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_delivery_code.dart';
import 'package:ava_gurlan/models/order_model.dart';
import 'package:ava_gurlan/services/push_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sm_fixture.dart';

/// Эга 2026-12-03: харидор оқими — сақланган манзиллар, чек (тортиш/олиш/қайтим), курьерда «тугаган»,
/// совға коди push'и, топшириш коди кўриниши, «N та маҳсулот» намунасиз.
void main() {
  group('сақланган манзиллар (5 тагача)', () {
    SmSavedAddress a(String house, {double? lat, double? lng}) =>
        SmSavedAddress(districtId: 'gurlan', street: 'Мустақиллик', house: house, lat: lat, lng: lng);

    test('янги — бошига; бир хил (нуқта ~30 м ичида) — такрорланмайди, бошига ўтади', () {
      var list = <SmSavedAddress>[];
      list = smRememberAddress(list, a('1', lat: 41.84, lng: 60.39));
      list = smRememberAddress(list, a('2', lat: 41.85, lng: 60.40));
      list = smRememberAddress(list, a('1b', lat: 41.84001, lng: 60.39001));
      expect(list.map((x) => x.house).toList(), ['1b', '2']);
    });

    test('нуқтасиз — туман + маҳалла + кўча + уй матни бўйича; 6-чиси — энг эскиси тушади', () {
      var list = <SmSavedAddress>[];
      for (var i = 1; i <= 6; i++) {
        list = smRememberAddress(list, a('$i'));
      }
      expect(list.length, kSmAddressesMax);
      expect(list.first.house, '6');
      expect(list.any((x) => x.house == '1'), isFalse);
      list = smRememberAddress(list, a('4'));
      expect(list.map((x) => x.house).toList(), ['4', '6', '5', '3', '2']);
    });

    test('toMap / fromMap: туман, вилоят, нуқта; туман бўлмаса — null', () {
      const x = SmSavedAddress(districtId: 'gurlan', regionId: 'xorazm', districtLabel: 'Гурлан', mahalla: 'Навоий', lat: 41.8, lng: 60.3);
      final y = SmSavedAddress.fromMap(x.toMap())!;
      expect([y.districtId, y.regionId, y.districtLabel, y.mahalla, y.lat, y.lng, y.hasPin], ['gurlan', 'xorazm', 'Гурлан', 'Навоий', 41.8, 60.3, true]);
      expect(SmSavedAddress.fromMap({'street': 'x'}), isNull);
      expect(y.area.districtId, 'gurlan');
    });
  });

  group('чек якуний суммага мос (эга 2026-12-03)', () {
    OrderModel order(List<Map<String, dynamic>> items) => OrderModel(
          id: 'o1',
          type: 'platform',
          subtype: 'supermarket',
          total: 33000,
          status: 'ready',
          itemsTotal: 30000,
          deliveryFee: 600,
          smRefundedTotal: 4400,
          items: [for (final m in items) OrderItem.fromMap(m)],
        );

    test('тортилган — ҳақиқий вазн ва сумма (буюртма миқдори билан); олинган — «олиб ташланди»; қайтим қатори', () {
      final lines = OrderReceiptFormat.lines(order([
        {'name': 'Картошка', 'qty': 2, 'unit': 'кг', 'total': 20000, 'weighed': true, 'actualQty': 1.8, 'finalTotal': 18000},
        {'name': 'Сут', 'qty': 1, 'unit': 'дона', 'total': 12000, 'removed': {'reason': 'shortage'}},
        {'name': 'Нон', 'qty': 3, 'unit': 'дона', 'total': 12000},
      ]));
      expect(lines[0], contains('rcpt_sm_weighed'));
      expect(lines[1], contains('rcpt_sm_removed'));
      expect(lines[2], contains('Нон: 3 дона'));
      expect(lines.any((l) => l.startsWith('rcpt_sm_refunded:')), isTrue);
      expect(lines.any((l) => l.startsWith('delivery:')), isTrue);
    });

    test('параметрлар таржимага узатилади (вазн, сумма, буюртма миқдори)', () {
      final got = <String, Map<String, String>>{};
      OrderReceiptFormat.lines(
        order([
          {'name': 'Картошка', 'qty': 2, 'unit': 'кг', 'total': 20000, 'weighed': true, 'actualQty': 1.8, 'finalTotal': 18000},
        ]),
        tr: (k, {params = const {}}) {
          got[k] = params;
          return k;
        },
      );
      expect(got['rcpt_sm_weighed'], {'name': 'Картошка', 'qty': '1.8 кг', 'sum': '18 000 сўм', 'ordered': '2 кг'});
    });
  });

  group('курьер: олдиндан тўланган супермаркет буюртмаси (эга 2026-12-03)', () {
    OrderModel sm({String status = 'in_delivery', String fs = 'arrived'}) => OrderModel(
          id: 'o',
          type: 'platform',
          subtype: 'supermarket',
          total: 10000,
          status: status,
          fulfillmentStatus: fs,
          paymentStatus: 'paid',
          items: const [],
        );

    test('тўланган, лекин топширилмаган — тугалланмаган; топширилгач — тугалланган', () {
      expect(CourierController.isOrderFinalized(sm()), isFalse, reason: 'аввал paid = «тугаган» эди');
      expect(CourierController.isOrderFinalized(sm(fs: 'courier_picked')), isFalse);
      expect(CourierController.isOrderFinalized(sm(status: 'delivered', fs: 'completed')), isTrue);
      expect(CourierController.isOrderFinalized(sm(status: 'cancelled')), isTrue);
    });

    test('нон / AVA дўкони ҳамёндан тўлиқ тўланган (эга 2026-12-03 аудит) — ҳам топширилгунча очиқ; нақд — тўловдан кейин тугайди', () {
      const bread = OrderModel(id: 'b', type: 'bread', total: 1, status: 'in_delivery', fulfillmentStatus: 'arrived', paymentStatus: 'paid', items: []);
      expect(CourierController.isOrderFinalized(bread), isFalse);
      expect(CourierController.isPrepaidOpen(bread), isTrue);
      const platform = OrderModel(id: 'p', type: 'platform', total: 1, status: 'in_delivery', paymentStatus: 'paid', items: []);
      expect(CourierController.isOrderFinalized(platform), isFalse);
      const cashDone = OrderModel(id: 'c', type: 'bread', total: 1, status: 'delivered', fulfillmentStatus: 'completed', paymentStatus: 'paid', items: []);
      expect(CourierController.isOrderFinalized(cashDone), isTrue);
      expect(CourierController.isPrepaidOpen(cashDone), isFalse);
      const cashOpen = OrderModel(id: 'u', type: 'bread', total: 1, status: 'in_delivery', fulfillmentStatus: 'arrived', paymentStatus: 'unpaid', items: []);
      expect([CourierController.isOrderFinalized(cashOpen), CourierController.isPrepaidOpen(cashOpen)], [false, false], reason: 'нақд — тўлов варағи');
    });
  });

  group('push ва код', () {
    test('совға олувчи push → код экрани; тортиш/олинди → буюртма тафсилоти', () {
      final g = PushNavigation.supermarketPushTarget({'type': 'sm_gift_received', 'orderId': 'ord123'});
      expect([g!.kind, g.id], [SmPushKind.giftCode, 'ord123']);
      expect(PushNavigation.supermarketPushTarget({'type': 'sm_gift_received'}), isNull, reason: 'эски хабар (orderId йўқ) — ўзгармайди');
      expect(PushNavigation.supermarketPushTarget({'type': 'supermarket_weighed', 'orderId': 'ord1'})!.kind, SmPushKind.orderDetail);
      expect(PushNavigation.supermarketPushTarget({'type': 'supermarket_line_removed', 'orderId': 'ord1'})!.kind, SmPushKind.orderDetail);
    });

    test('код кўриниши: етказилгунча; «123 456»', () {
      for (final s in ['new', 'accepted', 'ready', 'in_delivery']) {
        expect(smDeliveryCodeVisible(s), isTrue, reason: s);
      }
      for (final s in ['delivered', 'cancelled', 'rejected']) {
        expect(smDeliveryCodeVisible(s), isFalse, reason: s);
      }
      expect(smCodeSpaced('123456'), '123 456');
    });

    testWidgets('код карточкаси: сервер коди; null — кўрсатилмайди', (t) async {
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SmDeliveryCodeCard(orderId: 'o', loader: (_) async => '482913'))));
      await t.pumpAndSettle();
      expect(find.text('482 913'), findsOneWidget);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SmDeliveryCodeCard(key: const ValueKey('x'), orderId: 'o', loader: (_) async => null))));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('sm_delivery_code')), findsNothing);
    });
  });

  testWidgets('тасдиқ экрани: қаторлар нархи билан, сервер суммаси, «кузатиш» — буюртма id, «давом» — бош экран', (t) async {
    String? opened;
    var cont = 0;
    await t.binding.setSurfaceSize(const Size(400, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
      home: SmOrderPlacedScreen(
        result: const SmPlaceResult(orderId: 'zzABC123', goodsTotal: 36000, fee: 720, hold: 36720),
        lines: const [SmPlacedLine(name: 'Гуруч', qtyText: '2 кг × 18 000 сўм', total: 36000)],
        onContinue: () => cont++,
        openOrder: (_, id) => opened = id,
      ),
    ));
    expect(find.text('Гуруч'), findsOneWidget);
    expect(find.text('36 000 сўм'), findsNWidgets(2), reason: 'қатор суммаси + «Маҳсулотлар»');
    expect(find.text('36 720 сўм'), findsOneWidget, reason: 'сервер «Жами ушланади»');
    expect(SmOrderPlacedScreen.orderNo('zzABC123'), 'ABC123', reason: '№ — id охирги 6 белги (ҳамкор экранидаги каби)');
    await t.tap(find.byKey(const ValueKey('sm_placed_track')));
    expect(opened, 'zzABC123');
    await t.tap(find.byKey(const ValueKey('sm_placed_continue')));
    expect(cont, 1);
  });

  test('«N та маҳсулот» — намуна ва тугаганлар саналмайди', () {
    final tx = smTaxonomyFixture;
    final dept = tx.departments.isNotEmpty ? tx.departments.first : null;
    if (dept == null) return; // фикстурада йўналиш йўқ — бошқа тестлар ёпади
    final offers = smOffersFixture();
    final by = <String, List<dynamic>>{};
    for (final o in offers) {
      by.putIfAbsent(o.groupId, () => []).add(o);
    }
    final n = smDepartmentOfferCount(tx, dept, {for (final e in by.entries) e.key: e.value.cast()});
    expect(n, offers.where((o) => o.available && tx.categoriesOf(dept).any((c) => c.groups.any((g) => g.id == o.groupId))).length);
  });
}
