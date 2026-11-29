// Ега қарорлари 2026-11-29 (ресторан аудити):
//   (1) мижоз ресторан буюртма экранига доим қайта киради: «Хабарлар» тафсилоти, бош саҳифа фаол
//       буюртма карточкаси, push (мижоз / «курьер етиб келди» / курьер панели);
//   (3) рад сабаби — КОД, клиентда 3 тилда; ресторан рад ойнасида код танлайди.
import 'package:ava_gurlan/features/home/controllers/active_orders_controller.dart';
import 'package:ava_gurlan/features/home/widgets/active_order_card.dart';
import 'package:ava_gurlan/features/profile/screens/order_news_detail_screen.dart';
import 'package:ava_gurlan/features/profile/widgets/order_card.dart';
import 'package:ava_gurlan/features/restaurants/data/restaurants_repository.dart';
import 'package:ava_gurlan/features/restaurants/domain/restaurant_models.dart';
import 'package:ava_gurlan/features/restaurants/merchant/merchant_orders_tab.dart';
import 'package:ava_gurlan/features/restaurants/screens/restaurant_order_screen.dart';
import 'package:ava_gurlan/models/active_trip.dart';
import 'package:ava_gurlan/models/intercity_booking.dart';
import 'package:ava_gurlan/models/order_model.dart';
import 'package:ava_gurlan/models/order_news_group.dart';
import 'package:ava_gurlan/repositories/intercity_bookings_repository.dart';
import 'package:ava_gurlan/repositories/orders_repository.dart';
import 'package:ava_gurlan/repositories/rides_repository.dart';
import 'package:ava_gurlan/services/push_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'restaurants_l10n_harness.dart';

const _me = '998901234567';

OrderModel _order({
  String id = 'o1',
  String status = 'accepted',
  String code = '',
  String reason = '',
  String phone = _me,
}) =>
    OrderModel(
      id: id,
      type: 'restaurant',
      total: 48000,
      status: 'accepted',
      items: const [],
      userPhone: phone,
      restaurantId: 'r1',
      restaurantName: 'Osh markazi',
      restaurantStatus: status,
      rejectReasonCode: code,
      rejectReason: reason,
      deliveryMode: 'ava_courier',
      foodPaymentMethod: 'cash_to_restaurant',
      createdAt: DateTime(2026, 11, 29, 12),
    );

class _FakeRestRepo implements RestaurantsRepository {
  _FakeRestRepo(this.order);

  final OrderModel order;

  @override
  Stream<OrderModel?> watchOrder(String orderId) => Stream.value(order.id == orderId ? order : null);

  @override
  Future<Restaurant?> getRestaurant(String id) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

class _FakeOrdersRepo implements OrdersRepository {
  _FakeOrdersRepo(this.order);

  final OrderModel order;

  @override
  Future<OrderModel?> getById(String id) async => order;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

class _FakeRides implements RidesRepository {
  @override
  Stream<List<ActiveTrip>> watchActiveLocalTripsForUser(String phone) => Stream.value(const []);

  @override
  Stream<List<ActiveTrip>> watchActiveMarshrutTripsForUser(String phone) => Stream.value(const []);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

class _FakeIntercity implements IntercityBookingsRepository {
  @override
  Stream<List<IntercityBooking>> watchByUser(String phone, {int limit = 10}) => Stream.value(const []);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

void main() {
  final l10n = JsonL10nDelegate();

  group('push → ресторан буюртма экрани (restaurantPushTarget)', () {
    test('мижоз: type restaurant_order + screen orders → буюртма экрани', () {
      final t = PushNavigation.restaurantPushTarget({'type': 'restaurant_order', 'screen': 'orders', 'orderId': 'abc123'});
      expect(t?.target, RestaurantPushTarget.customerOrder);
      expect(t?.orderId, 'abc123');
    });
    test('«курьер етиб келди» (module restaurants) → буюртма экрани; бошқа модул — йўқ', () {
      expect(
        PushNavigation.restaurantPushTarget({'type': 'courier_arrived', 'module': 'restaurants', 'screen': 'orders', 'orderId': 'o9'})?.target,
        RestaurantPushTarget.customerOrder,
      );
      expect(PushNavigation.restaurantPushTarget({'type': 'courier_arrived', 'screen': 'orders', 'orderId': 'o9'}), isNull);
    });
    test('курьер: screen courier → курьер панели (мижоз экрани эмас)', () {
      expect(
        PushNavigation.restaurantPushTarget({'type': 'restaurant_order', 'screen': 'courier', 'orderId': 'o1'})?.target,
        RestaurantPushTarget.courierPanel,
      );
    });
    test('ресторан а\'зоси, курьер таклифи, ёмон/бўш orderId — бу йўлдан эмас', () {
      expect(PushNavigation.restaurantPushTarget({'type': 'restaurant_order', 'screen': 'restaurant_orders', 'orderId': 'o1'}), isNull);
      expect(PushNavigation.restaurantPushTarget({'type': 'restaurant_courier_offer', 'screen': 'courier', 'orderId': 'o1'}), isNull);
      expect(PushNavigation.restaurantPushTarget({'type': 'restaurant_order', 'screen': 'orders', 'orderId': '../x'}), isNull);
      expect(PushNavigation.restaurantPushTarget({'type': 'restaurant_order', 'screen': 'orders'}), isNull);
      expect(PushNavigation.restaurantPushTarget({'type': 'restaurant_booking', 'screen': 'orders', 'orderId': 'o1'}), isNull);
    });
  });

  group('рад сабаби коди (RestaurantRejectReason)', () {
    String t(String code, String reason) => RestaurantRejectReason.text(code: code, reason: reason, tr: l10n.tr);

    test('янги ҳужжат: код таржима + изоҳ «…»; изоҳсиз — фақат таржима', () {
      expect(t('busy', 'Bugun to\'y'), '${l10n.tr('restaurants_reject_code_busy')}: «Bugun to\'y»');
      expect(t('out_of_stock', ''), l10n.tr('restaurants_reject_code_out_of_stock'));
      expect(t('customer_cancelled', ''), l10n.tr('restaurants_reject_code_customer_cancelled'));
    });
    test('эски ҳужжат: код rejectReason ичида ва эски стандарт матнлар хом кўринмайди', () {
      expect(t('', 'timeout'), l10n.tr('restaurants_reject_code_timeout'));
      expect(t('', 'no_courier_after_return'), l10n.tr('restaurants_reject_code_no_courier_after_return'));
      expect(t('', 'delivery_failed:customer_absent'), l10n.tr('restaurants_courier_fail_customer_absent'));
      expect(t('', 'delivery_failed:other'), '', reason: 'ҳолат ёрлиғи етарли');
      expect(t('', 'Mijoz bekor qildi'), l10n.tr('restaurants_reject_code_customer_cancelled'));
      expect(t('', 'Restoran rad etdi'), l10n.tr('restaurants_reject_code_other'));
      expect(t('', 'Gaz yo\'q'), '«Gaz yo\'q»', reason: 'эски одам ёзган изоҳ — сақланади');
      expect(t('hack', ''), '', reason: 'номаълум код — кўрсатилмайди');
    });
    test('ҳар бир код 3 тилда бор', () {
      for (final lang in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = loadLang(lang);
        for (final c in [...RestaurantRejectReason.restaurantChoices, 'customer_cancelled', 'admin_cancelled', 'timeout', 'no_courier_after_return']) {
          expect(m['restaurants_reject_code_$c'], isNotNull, reason: '$lang: $c');
        }
        for (final k in ['restaurants_m_reject_other', 'restaurants_m_reject_pick', 'restaurants_order_open', 'restaurants_courier_route',
          'restaurants_courier_open_map', 'restaurants_courier_drop_after_claim', 'restaurants_courier_map_failed']) {
          expect(m[k], isNotNull, reason: '$lang: $k');
        }
      }
    });
  });

  testWidgets('буюртма экрани: рад — ҳолат + таржима қилинган сабаб, хом код йўқ', (tester) async {
    final o = _order(status: 'rejected', code: 'busy', reason: 'Bugun to\'y');
    await tester.pumpWidget(l10nApp(home: RestaurantOrderScreen(orderId: o.id, repository: _FakeRestRepo(o)), delegate: l10n));
    await tester.pumpAndSettle();
    final text = tester.widget<Text>(find.descendant(of: find.byKey(const ValueKey('order-reject-reason')), matching: find.byType(Text))).data!;
    expect(text, '${l10n.tr('restaurants_status_rejected')} · ${l10n.tr('restaurants_reject_code_busy')}: «Bugun to\'y»');
    expect(find.textContaining('busy'), findsNothing);
  });

  testWidgets('буюртма экрани: эски тайм-аут ҳужжати — махсус матн', (tester) async {
    final o = _order(status: 'rejected', reason: 'timeout');
    await tester.pumpWidget(l10nApp(home: RestaurantOrderScreen(orderId: o.id, repository: _FakeRestRepo(o)), delegate: l10n));
    await tester.pumpAndSettle();
    expect(find.text(l10n.tr('restaurants_status_rejected_timeout')), findsOneWidget);
  });

  testWidgets('буюртмалар рўйхати карточкаси: ресторан сабаби таржима; хом «Mijoz bekor qildi» йўқ', (tester) async {
    // Рус тилида: uz_Latn таржимаси эски матн билан бир хил ёзилади, фарқ кўринмайди.
    final ru = JsonL10nDelegate('ru');
    await tester.pumpWidget(l10nApp(
      home: Scaffold(body: OrderCard(order: _order(status: 'cancelled', reason: 'Mijoz bekor qildi'))),
      delegate: ru,
    ));
    await tester.pumpAndSettle();
    expect(find.text('❌ ${ru.tr('restaurants_reject_code_customer_cancelled')}'), findsOneWidget);
    expect(find.textContaining('Mijoz bekor qildi'), findsNothing);
  });

  testWidgets('ресторан рад ойнаси: код танланмагунча «Рад этиш» ўчиқ; код + изоҳ қайтади', (tester) async {
    ({String code, String note})? result;
    await tester.pumpWidget(l10nApp(
      delegate: l10n,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await showDialog<({String code, String note})>(context: context, builder: (_) => const MerchantRejectDialog());
          },
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('reject-confirm'))).onPressed, isNull);
    for (final c in RestaurantRejectReason.restaurantChoices) {
      expect(find.byKey(ValueKey('reject-code-$c')), findsOneWidget);
    }
    expect(find.text(l10n.tr('restaurants_m_reject_other')), findsOneWidget, reason: '`other` ресторанга «Бошқа сабаб»');
    await tester.tap(find.byKey(const ValueKey('reject-code-out_of_stock')));
    await tester.enterText(find.byKey(const ValueKey('reject-note')), '  Palov tugadi  ');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reject-confirm')));
    await tester.pumpAndSettle();
    expect(result, (code: 'out_of_stock', note: 'Palov tugadi'));
  });

  group('«Хабарлар» тафсилоти → ресторан буюртма экрани', () {
    Future<void> pumpDetail(WidgetTester tester, OrderModel o, {String me = _me}) async {
      await tester.pumpWidget(Provider<OrdersRepository>.value(
        value: _FakeOrdersRepo(o),
        child: l10nApp(
          delegate: l10n,
          home: OrderNewsDetailScreen(
            group: OrderNewsGroup(orderId: o.id, messages: const [], orderType: 'restaurant'),
            currentPhone: me,
            restaurantsRepository: _FakeRestRepo(o),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('мижоз: «Буюртмани очиш» → RestaurantOrderScreen (9 рақамли телефон ҳам)', (tester) async {
      await pumpDetail(tester, _order(), me: '901234567');
      expect(find.byKey(const ValueKey('news-open-restaurant-order')), findsOneWidget);
      expect(find.text(l10n.tr('restaurants_order_open')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('news-open-restaurant-order')));
      await tester.pumpAndSettle();
      expect(find.byType(RestaurantOrderScreen), findsOneWidget);
      expect(find.text('Osh markazi'), findsWidgets);
    });

    testWidgets('курьер / ресторан а\'зоси (буюртма эгаси эмас) — тугма йўқ', (tester) async {
      await pumpDetail(tester, _order(), me: '998913000001');
      expect(find.byKey(const ValueKey('news-open-restaurant-order')), findsNothing);
    });
  });

  group('бош саҳифа фаол буюртма карточкаси', () {
    test('фаол ресторан буюртмаси қўшилади; якуний ҳолат — йўқ; телефон канонга келтирилади', () async {
      String? asked;
      final ctl = ActiveOrdersController(
        rides: _FakeRides(),
        intercity: _FakeIntercity(),
        restaurantOrders: (uid) {
          asked = uid;
          return Stream.value([_order(id: 'a', status: 'picked'), _order(id: 'b', status: 'delivered')]);
        },
      );
      ctl.bind('901234567');
      await pumpEventQueue();
      expect(asked, _me);
      expect(ctl.orders.map((o) => o.id), ['a']);
      final p = ctl.primary!;
      expect(p.kind, ActiveOrderKind.restaurant);
      expect(p.labelKey, 'restaurants_status_picked');
      expect(p.title, 'Osh markazi');
      ctl.dispose();
    });

    test('манба хато берса — бошқа манбалар ишлайди, карточка йўқ', () async {
      final ctl = ActiveOrdersController(
        rides: _FakeRides(),
        intercity: _FakeIntercity(),
        restaurantOrders: (_) => throw StateError('no firebase'),
      );
      ctl.bind(_me);
      await pumpEventQueue();
      expect(ctl.primary, isNull);
      ctl.dispose();
    });

    for (final s in RestaurantOrderStatus.active) {
      testWidgets('карточка: ресторан ҳолати ёрлиғи ($s), такси ёрлиғи эмас; босилганда onTap', (tester) async {
        var tapped = 0;
        final order = HomeActiveOrder(
          id: 'a',
          kind: ActiveOrderKind.restaurant,
          stage: ActiveOrderStage.onWay,
          title: 'Osh markazi',
          sortAt: DateTime(2026),
          labelKey: RestaurantOrderStatus.labelKey(s),
        );
        await tester.pumpWidget(l10nApp(
          delegate: l10n,
          home: Scaffold(body: ActiveOrderCard(order: order, extraCount: 0, onTap: () => tapped++)),
        ));
        expect(find.text(l10n.tr('restaurants_status_$s')), findsOneWidget);
        expect(find.text(l10n.tr('home_active_order_on_way')), findsNothing);
        expect(find.byIcon(Icons.restaurant_rounded), findsOneWidget);
        await tester.tap(find.text('Osh markazi'));
        expect(tapped, 1);
      });
    }
  });
}
