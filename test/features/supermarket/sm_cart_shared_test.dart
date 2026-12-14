import 'dart:async';
import 'dart:convert';

import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/core/utils/formatters.dart';
import 'package:ava_gurlan/core/utils/idempotency_keys.dart';
import 'package:ava_gurlan/features/supermarket/data/sm_address_book.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart' show SmPlaceResult;
import 'package:ava_gurlan/features/supermarket/domain/sm_cart.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_checkout_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/supermarket_home_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_widgets.dart' show kSmHomeRouteName;
import 'package:ava_gurlan/models/user_address.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sm_fixture.dart';

/// Устма-уст очилган иккита Супермаркет — сават битта (2026-12-14; CLAUDE.md 6, 7, 22, 32-банд).
///
/// * Symptom: Супермаркет (A) очиқ, саватда маҳсулот бор. Push ёки «Янгиликлар» устига иккинчи Супермаркетни (B)
///   очади; B'да X қўшилади, «Орқага» — A'да Y қўшилади: X саватдан йўқолади.
/// * Root cause: Супермаркет экрани контроллер берилмаса ўз [SupermarketController]ини яратади (`openSupermarketWith`,
///   `openFoodCity`, `openSmGroupDirect`, `openSmBasket`). Ҳар контроллер саватни [SupermarketController.load]да бир
///   марта ўқиб, ўз нусхасида сақлайди ва ҳар ўзгаришда БУТУН нусхасини қайта ёзади — охирги ёзган ютади (lost update).
/// * Бу файлдаги тестлар фақат аввалдан бор API'ни ишлатади: эски кодда компиляция бўлади ва йиқилади.
///
/// Контроллерлар production каби: ҳар экраннинг ўз контроллери ва ўз [SmCartStore] нусхаси — умумий фақат қурилмадаги
/// ёзув (бир хил сохта омбор нусхасини иккала контроллерга бериш production'даги ҳолатни такрорламасди).

const _cartKey = 'sm_cart_v1_998901234567';
const _gurlan = GeoArea(regionId: 'xorazm', districtId: 'gurlan', districtLabel: 'Гурлан');

Finder _k(String k) => find.byKey(ValueKey(k));

List<String> _ids(SmCart c) => [for (final l in c.lines) l.productId];

/// Манзиллар дафтари — Firebase'сиз (бўш; эслаб қолиш — ҳеч нарса).
class _NoBook extends SmAddressBook {
  @override
  Future<({List<SmSavedAddress> saved, UserAddress? profile})> load() async => (saved: const <SmSavedAddress>[], profile: null);

  @override
  Future<void> remember(List<SmSavedAddress> current, SmSavedAddress a) async {}
}

/// «Бугунги нархлар» карточкасидаги «＋» (ёнга суриладиган қаторда — аввал кўринадиган қилинади, акс ҳолда босилмайди).
Future<void> _tapAdd(WidgetTester t, String offerId) async {
  await t.ensureVisible(_k('sm_today_add_$offerId'));
  await t.pumpAndSettle();
  await t.tap(_k('sm_today_add_$offerId'));
  await t.pumpAndSettle();
}

/// Супермаркет экрани каби: янги контроллер, [SupermarketController.load] (сават қурилмадан).
Future<SupermarketController> _screenController(FakeSupermarketApi api) async {
  final c = SupermarketController(api: api)..deliveryArea = _gurlan;
  await c.load();
  return c;
}

void main() {
  setUp(() {
    // A очилганда саватда аллақачон маҳсулот бор (p1).
    SharedPreferences.setMockInitialValues({
      'user_phone': '+998901234567',
      _cartKey: jsonEncode([
        {'p': 'p1', 'q': 1000},
      ]),
    });
    SupermarketController.warmImages = false;
    SmCatalogCache.resetForTest();
    SupermarketAccessCache.resetForTest();
  });

  group('иккита контроллер (иккита Супермаркет экрани)', () {
    test('B устида X, A\'да Y — X йўқолмайди (lost update)', () async {
      final api = FakeSupermarketApi();
      final a = await _screenController(api); // 1. A очиқ, саватда p1
      addTearDown(a.dispose);
      final b = await _screenController(api); // 2. push: B A'нинг устида, ўша саватни ўқийди
      expect(_ids(b.cart), ['p1']);
      b.addToCart('m1', 1000); // 3. B'да X
      b.dispose(); //               «Орқага» — B ёпилди
      a.addToCart('o_white', 500); // 4. A'да Y
      await pumpEventQueue();
      expect(_ids(await SmCartStore().load()), ['p1', 'm1', 'o_white'], reason: 'X (m1) A\'нинг эски нусхаси билан ўчмасин');
      expect(_ids(a.cart), ['p1', 'm1', 'o_white']);
    });

    test('B\'да қўшилган маҳсулот A\'га қайтганда дарров кўринади (A қайта очилмайди)', () async {
      final api = FakeSupermarketApi();
      final a = await _screenController(api);
      addTearDown(a.dispose);
      var notified = 0;
      a.addListener(() => notified++);
      final b = await _screenController(api);
      addTearDown(b.dispose);
      b.addToCart('m1', 1000);
      expect(_ids(a.cart), ['p1', 'm1']);
      expect(notified, greaterThan(0), reason: 'A экранлари (нишон, миқдор) қайта чизилади');
    });

    test('B\'да буюртма берилди (сават тозаланди) — A эски нусхаси билан қаторларни қайта тикламайди', () async {
      final api = FakeSupermarketApi();
      final a = await _screenController(api);
      addTearDown(a.dispose);
      final b = await _screenController(api);
      b.clearCart(); // SmCheckoutScreen буюртма муваффақиятли бўлгач шундай қилади
      b.dispose();
      a.addToCart('o_white', 500);
      await pumpEventQueue();
      expect(_ids(await SmCartStore().load()), ['o_white'], reason: 'p1 буюртма қилинган — яна саватга тушса, иккинчи марта олинади');
      expect(_ids(a.cart), ['o_white']);
    });

    test('ёпилган экран контроллери кузатмайди: бошқасидаги ўзгариш хатосиз', () async {
      final api = FakeSupermarketApi();
      final a = await _screenController(api);
      final b = await _screenController(api);
      addTearDown(b.dispose);
      a.dispose();
      b.addToCart('m1', 1000);
      b.removeLine('p1');
      await pumpEventQueue();
      expect(_ids(b.cart), ['m1']);
      expect(_ids(await SmCartStore().load()), ['m1']);
    });
  });

  group('иккита Супермаркет маршрути устма-уст (openSupermarketWith)', () {
    Future<void> tall(WidgetTester t) async {
      await t.binding.setSurfaceSize(const Size(420, 2600));
      addTearDown(() => t.binding.setSurfaceSize(null));
    }

    testWidgets('B\'да X, «Орқага», A\'да Y — сават p1 + X + Y; A экрани X\'ни кўрсатади', (t) async {
      await tall(t);
      final api = FakeSupermarketApi();
      final a = await _screenController(api);
      addTearDown(a.dispose);
      final b = await _screenController(api);
      addTearDown(b.dispose);
      final nav = GlobalKey<NavigatorState>();
      await t.pumpWidget(MaterialApp(navigatorKey: nav, home: const SizedBox.shrink()));
      unawaited(openSupermarketWith(nav.currentState!, controller: a));
      await t.pumpAndSettle();
      unawaited(openSupermarketWith(nav.currentState!, controller: b)); // push иккинчи Супермаркетни очди
      await t.pumpAndSettle();
      expect(
        find.byWidgetPredicate((w) => w is SupermarketHomeScreen, skipOffstage: false),
        findsNWidgets(2),
      );
      expect(ModalRoute.of(t.element(find.byType(SupermarketHomeScreen)))!.settings.name, kSmHomeRouteName);
      await _tapAdd(t, 'm1'); // B'да X
      expect(_ids(b.cart), ['p1', 'm1'], reason: 'B\'даги «＋» ҳақиқатан босилди');
      nav.currentState!.pop(); // «Орқага» — A
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const ValueKey('sm_today_m1')));
      await t.pumpAndSettle();
      expect(_k('sm_today_incart_m1'), findsOneWidget, reason: 'A экрани X\'ни кўрсатади');
      await _tapAdd(t, 'o_white'); // A'да Y
      expect(_ids(await SmCartStore().load()), ['p1', 'm1', 'o_white'], reason: 'X (m1) A\'нинг эски нусхаси билан ўчмасин');
    });

    testWidgets(
        'A\'да расмийлаштириш очиқ (матн ёзилган), устига B: X — қайтганда матн жойида, жами ва буюртма X билан',
        (t) async {
      await tall(t);
      final api = FakeSupermarketApi();
      final a = await _screenController(api);
      addTearDown(a.dispose);
      final b = await _screenController(api);
      addTearDown(b.dispose);
      final nav = GlobalKey<NavigatorState>();
      await t.pumpWidget(MaterialApp(
        navigatorKey: nav,
        home: SmCheckoutScreen(
          initialPin: kSmTestPin,
          controller: a,
          balance: Stream.value(1000000),
          incentive: Stream.value(0),
          addressBook: _NoBook(),
          keys: IdempotencyKeys(generator: () => 'key-1'),
          pickArea: (_) async => null,
        ),
      ));
      await t.pumpAndSettle();
      // Тугалланмаган киритиш.
      await t.enterText(_k('sm_addr_phone'), '+998 90 123 45 67');
      await t.enterText(_k('sm_addr_street'), 'Navoiy 5');
      await t.pump();
      final holdBefore = t.widget<Text>(_k('sm_hold')).data;
      unawaited(openSupermarketWith(nav.currentState!, controller: b)); // push расмийлаштириш устига
      await t.pumpAndSettle();
      await _tapAdd(t, 'm1'); // B'да X
      expect(_ids(b.cart), ['p1', 'm1'], reason: 'B\'даги «＋» ҳақиқатан босилди');
      nav.currentState!.pop(); // «Орқага» — A'нинг расмийлаштириши
      await t.pumpAndSettle();
      expect(t.widget<TextField>(_k('sm_addr_street')).controller!.text, 'Navoiy 5', reason: 'киритилган матн йўқолмайди');
      expect(t.widget<TextField>(_k('sm_addr_phone')).controller!.text, '+998 90 123 45 67');
      final holdAfter = t.widget<Text>(_k('sm_hold')).data;
      expect(holdAfter, isNot(holdBefore), reason: 'жами янгиланди (X қўшилди)');
      expect(holdAfter, formatMoney(a.totals.holdEstimate), reason: 'кўрсатилган жами = жорий сават');
      await t.ensureVisible(_k('sm_confirm'));
      await t.tap(_k('sm_confirm'));
      await t.pumpAndSettle();
      expect(
        [for (final i in api.payloads.single['items'] as List) (i as Map)['productId']],
        ['p1', 'm1'],
        reason: 'буюртма — экранда кўрсатилган сават',
      );
      expect(_ids(await SmCartStore().load()), isEmpty, reason: 'буюртмадан кейин сават бўш');
    });

    testWidgets(
        'буюртма юборилаётганда устига B: X — буюртма тугагач фақат юборилган қаторлар чиқади, X саватда қолади',
        (t) async {
      await tall(t);
      final api = FakeSupermarketApi();
      final placed = Completer<SmPlaceResult>();
      api.placeResults.add(placed.future); // сервер жавоби кечикади (секин тармоқ)
      final a = await _screenController(api);
      addTearDown(a.dispose);
      final b = await _screenController(api);
      addTearDown(b.dispose);
      final nav = GlobalKey<NavigatorState>();
      await t.pumpWidget(MaterialApp(
        navigatorKey: nav,
        home: SmCheckoutScreen(
          initialPin: kSmTestPin,
          controller: a,
          balance: Stream.value(1000000),
          incentive: Stream.value(0),
          addressBook: _NoBook(),
          keys: IdempotencyKeys(generator: () => 'key-1'),
          pickArea: (_) async => null,
        ),
      ));
      await t.pumpAndSettle();
      await t.enterText(_k('sm_addr_phone'), '+998 90 123 45 67');
      await t.enterText(_k('sm_addr_street'), 'Navoiy 5');
      await t.pump();
      await t.ensureVisible(_k('sm_confirm'));
      await t.tap(_k('sm_confirm')); // A: буюртма юборилди, жавоб кутиляпти
      await t.pump();
      await t.pump();
      expect([for (final i in api.payloads.single['items'] as List) (i as Map)['productId']], ['p1']);
      unawaited(openSupermarketWith(nav.currentState!, controller: b)); // шу пайт push: устига B
      await t.pumpAndSettle();
      await _tapAdd(t, 'm1'); // B'да X
      expect(_ids(b.cart), ['p1', 'm1'], reason: 'B\'даги «＋» ҳақиқатан босилди');
      placed.complete(const SmPlaceResult(orderId: 'ord1', goodsTotal: 1, fee: 1, hold: 2)); // A'нинг буюртмаси тугади
      await t.pumpAndSettle();
      expect(_ids(await SmCartStore().load()), ['m1'], reason: 'p1 буюртма қилинди — чиқади; X (m1) буюртмада йўқ — қолади');
      expect(_ids(b.cart), ['m1'], reason: 'B экрани ҳам шуни кўрсатади');
      expect(api.payloads, hasLength(1));
    });
  });
}
