// AI карточка амалларини бажарувчи (шартнома v1 §4, эга 2026-12-15).
//
// call (L4): ҲАҚИҚИЙ репозиторийлар ([FirebaseAvaExecBackend]) сохта FirebaseFunctions билан — callable номи, оқ
// рўйхатдаги юклама ва идемпотентлик майдони (карточка `idemKey`и) текширилади. prefill (L3): мавжуд экранлар
// ўрнида сохта саҳифа ([AvaPrefillHooks]) — сават ҳолати ва натижа (буюртма / қайтиш). Локализация делегати йўқ —
// `context.tr` калитнинг ўзини қайтаради.
import 'dart:async';

import 'package:ava_gurlan/features/assistant/agent/ava_action_backend.dart';
import 'package:ava_gurlan/features/assistant/agent/ava_action_executor.dart';
import 'package:ava_gurlan/features/assistant/agent/ava_ai_contract.dart';
import 'package:ava_gurlan/features/restaurants/data/restaurants_repository.dart';
import 'package:ava_gurlan/features/restaurants/domain/restaurant_models.dart';
import 'package:ava_gurlan/features/restaurants/screens/restaurant_screen.dart';
import 'package:ava_gurlan/features/supermarket/data/holiday_repository.dart';
import 'package:ava_gurlan/features/supermarket/data/sm_lists_repository.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_holiday.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_list.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_checkout_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_waitlist.dart';
import 'package:ava_gurlan/features/wholesale/models/wholesale_product.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../supermarket/sm_fixture.dart';

// ─── Сохта Firebase ───────────────────────────────────────────────────

class _NoDb extends Fake implements FirebaseFirestore {}

class _Result<T> extends Fake implements HttpsCallableResult<T> {
  _Result(this._data);
  final Object? _data;
  @override
  T get data => _data as T;
}

class _Callable extends Fake implements HttpsCallable {
  _Callable(this.name, this.fns);
  final String name;
  final _Fns fns;

  @override
  Future<HttpsCallableResult<T>> call<T>([dynamic parameters]) async {
    fns.calls.add((name, Map<String, dynamic>.from(parameters as Map)));
    final q = fns.replies[name];
    final Object r = q == null || q.isEmpty ? <String, dynamic>{'ok': true} : (q.length > 1 ? q.removeAt(0) : q.first);
    if (r is Exception) throw r;
    if (r is Completer<Map<String, dynamic>>) return _Result<T>(await r.future);
    return _Result<T>(r);
  }
}

class _Fns extends Fake implements FirebaseFunctions {
  final calls = <(String, Map<String, dynamic>)>[];

  /// Callable → навбатдаги жавоблар (охиргиси такрорланади): `Map` — жавоб, `Exception` — хато, `Completer` — кутиш.
  final replies = <String, List<Object>>{};

  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) => _Callable(name, this);
}

FirebaseFunctionsException _fnErr(String grpc, String message, [Map<String, dynamic>? details]) =>
    FirebaseFunctionsException(code: grpc, message: message, details: details);

class _Lists implements SmListsStore {
  final lists = <SmList>[];
  final created = <SmList>[];

  @override
  Future<List<SmList>> load() async => List.of(lists);

  @override
  Future<String> create(SmList list) async {
    created.add(list);
    lists.add(list);
    return list.id;
  }

  @override
  Future<void> update(SmList list) async {}

  @override
  Future<void> delete(String listId) async {}
}

const _me = AvaExecProfile(signedIn: true, phone: '901234567', name: 'Али', gender: 'male', birthDate: '1990-05-01');
const _key = 'ai_0123456789abcdef';
const _ref = AvaCardRef(conversationId: 'c1', messageId: 'm1', cardId: 'card1');

class _Obs extends NavigatorObserver {
  final pushed = <Route<dynamic>>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => pushed.add(route);
}

/// Мавжуд экран ўрнидаги саҳифа.
class _Stub extends StatelessWidget {
  const _Stub(this.label, {this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          Text(label),
          if (onTap != null) TextButton(key: const ValueKey('stub_tap'), onPressed: onTap, child: const Text('tap')),
        ]),
      );
}

Future<BuildContext> _host(WidgetTester t, {_Obs? obs}) async {
  late BuildContext ctx;
  await t.pumpWidget(MaterialApp(
    navigatorObservers: [if (obs != null) obs],
    home: Scaffold(body: Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    })),
  ));
  return ctx;
}

AvaCardAction _a(String id, Map<String, dynamic> payload, {String idemKey = _key}) =>
    AvaCardAction(id: id, payload: payload, idemKey: idemKey);

void main() {
  late _Fns fns;
  late _Fns demandFns;
  late _Lists lists;
  late List<(String, String)> orderCancels;
  int? intercityPrice;

  AvaActionExecutor exec({AvaExecProfile profile = _me, AvaPrefillHooks? prefill}) => AvaActionExecutor(
        backend: FirebaseAvaExecBackend(
          db: _NoDb(),
          functions: fns,
          demandFunctions: demandFns,
          lists: lists,
          waitlist: SmWaitlistService(functions: fns),
          loadProfile: () async => profile,
          readIntercityPrice: (_) async => intercityPrice,
          cancelOrderCall: (id, reason) async {
            orderCancels.add((id, reason));
            return {'ok': true};
          },
        ),
        prefill: prefill,
        clock: () => DateTime(2026, 12, 15, 10),
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({'user_phone': '+998901234567'});
    SupermarketAccessCache.resetForTest();
    SupermarketController.warmImages = false;
    fns = _Fns();
    demandFns = _Fns();
    lists = _Lists();
    orderCancels = [];
    intercityPrice = null;
  });

  group('canHandle', () {
    test('маълум амал + мажбурий майдонлар; идемпотентлик шарт амалда калитсиз — йўқ', () {
      final e = exec();
      expect(e.canHandle(_a('sm.waitlist', {'productId': 'o1'}, idemKey: '')), isTrue);
      expect(e.canHandle(_a('restaurant.book', {'restaurantId': 'r1', 'guests': 2, 'startAtMs': 1}, idemKey: '')),
          isFalse);
      expect(e.canHandle(_a('restaurant.book', {'restaurantId': 'r1', 'guests': 2, 'startAtMs': 1})), isTrue);
      expect(e.canHandle(_a('restaurant.book', {'restaurantId': 'r1'})), isFalse);
      expect(e.canHandle(_a('wallet.topup', {'amount': 1000})), isFalse, reason: 'шартномада йўқ амал');
    });

    testWidgets('нотўғри амал run — INVALID_ACTION, ҳеч нарса чақирилмайди', (t) async {
      final ctx = await _host(t);
      final r = await exec().run(ctx, _ref, _a('order.cancel', {'orderId': 'a/b'}));
      expect(r.ok, isFalse);
      expect(r.errorCode, 'INVALID_ACTION');
      expect(orderCancels, isEmpty);
      expect(fns.calls, isEmpty);
    });
  });

  group('intercity.book', () {
    final payload = {
      'driverId': '998907654321',
      'passengers': 2,
      'pricePerSeat': 120000,
      'fromCity': 'Гурлан',
      'toCity': 'Тошкент',
      'departureTimeMs': DateTime(2026, 12, 16, 8).millisecondsSinceEpoch,
      'district': 'gurlan',
      // Сервер юкламасига тушиб қолган бегона майдонлар — ишлатилмаслиги керак.
      'userName': 'Бошқа',
      'userGender': 'female',
      'idempotencyKey': 'server-key',
    };

    testWidgets('профилдан исм/жинс/сана; калит = idemKey; followUp = order.intercity', (t) async {
      fns.replies['intercityCreateBooking'] = [
        <String, dynamic>{'bookingId': 'bk1', 'status': 'pending'},
      ];
      final ctx = await _host(t);
      final r = await exec().run(ctx, _ref, _a('intercity.book', payload));
      expect(r.ok, isTrue);
      expect(r.refId, 'bk1');
      expect(r.followUp?.id, 'order.intercity');
      expect(r.followUp?.params, {'bookingId': 'bk1'});
      expect(fns.calls.single.$1, 'intercityCreateBooking');
      expect(fns.calls.single.$2, {
        'driverId': '998907654321',
        'passengers': 2,
        'pricePerSeat': 120000,
        'userName': 'Али',
        'userGender': 'male',
        'userBirthDate': '1990-05-01',
        'fromCity': 'Гурлан',
        'toCity': 'Тошкент',
        'district': 'gurlan',
        'departureTimeMs': DateTime(2026, 12, 16, 8).millisecondsSinceEpoch,
        'idempotencyKey': _key,
      });
    });

    testWidgets('price_changed → янги нарх кўрсатилади → рози → ЎША калит билан янги нархда', (t) async {
      intercityPrice = 130000;
      fns.replies['intercityCreateBooking'] = [
        _fnErr('failed-precondition', 'price_changed'),
        <String, dynamic>{'bookingId': 'bk2', 'status': 'confirmed'},
      ];
      final ctx = await _host(t);
      final f = exec().run(ctx, _ref, _a('intercity.book', payload));
      await t.pumpAndSettle();
      expect(find.text('ava_exec_price_changed_title'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('ava_exec_price_yes')));
      await t.pumpAndSettle();
      final r = await f;
      expect(r.ok, isTrue);
      expect(r.refId, 'bk2');
      expect(fns.calls.length, 2);
      expect(fns.calls[0].$2['pricePerSeat'], 120000);
      expect(fns.calls[1].$2['pricePerSeat'], 130000);
      expect(fns.calls[0].$2['idempotencyKey'], _key);
      expect(fns.calls[1].$2['idempotencyKey'], _key, reason: 'қайта уриниш ўша калит билан');
    });

    testWidgets('price_changed → рад этди — бекор, иккинчи чақирув йўқ', (t) async {
      intercityPrice = 130000;
      fns.replies['intercityCreateBooking'] = [_fnErr('failed-precondition', 'price_changed')];
      final ctx = await _host(t);
      final f = exec().run(ctx, _ref, _a('intercity.book', payload));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('ava_exec_price_no')));
      await t.pumpAndSettle();
      final r = await f;
      expect(r.cancelled, isTrue);
      expect(r.ok, isFalse);
      expect(fns.calls.length, 1);
    });

    testWidgets('нарх яна-яна ўзгарса — кўпи билан $kAvaMaxPriceReconfirms марта сўралади, кейин хато', (t) async {
      intercityPrice = 130000;
      fns.replies['intercityCreateBooking'] = [_fnErr('failed-precondition', 'price_changed')];
      final ctx = await _host(t);
      final f = exec().run(ctx, _ref, _a('intercity.book', payload));
      for (var i = 0; i < kAvaMaxPriceReconfirms; i++) {
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('ava_exec_price_yes')));
      }
      await t.pumpAndSettle();
      final r = await f;
      expect(r.errorCode, 'price_changed');
      expect(fns.calls.length, kAvaMaxPriceReconfirms + 1);
      expect(find.text('ic_ux_price_changed'), findsOneWidget, reason: 'мавжуд хабар калити');
    });

    testWidgets('рейс кетиб бўлган / тизимга кирмаган — серверга чиқилмайди', (t) async {
      final ctx = await _host(t);
      final past = {...payload, 'departureTimeMs': DateTime(2026, 12, 15, 9).millisecondsSinceEpoch};
      expect((await exec().run(ctx, _ref, _a('intercity.book', past))).errorCode, 'RIDE_DEPARTED');
      const guest = AvaExecProfile(signedIn: false, phone: '901234567');
      expect((await exec(profile: guest).run(ctx, _ref, _a('intercity.book', payload))).errorCode, 'AUTH_REQUIRED');
      expect(fns.calls, isEmpty);
    });

    testWidgets('сервер рад этди (already_active) — мавжуд хабар, ички код', (t) async {
      fns.replies['intercityCreateBooking'] = [_fnErr('already-exists', 'already_active')];
      final ctx = await _host(t);
      final r = await exec().run(ctx, _ref, _a('intercity.book', payload));
      await t.pump();
      expect(r.errorCode, 'alreadyActive');
      expect(find.text('booking_already_active'), findsOneWidget);
    });
  });

  group('бошқа call амаллари', () {
    testWidgets('restaurant.book — оқ рўйхат + idempotencyKey; бронь ID', (t) async {
      fns.replies['placeRestaurantBooking'] = [
        <String, dynamic>{'bookingId': 'bk_x', 'feeAmount': 0},
      ];
      final ctx = await _host(t);
      final r = await exec().run(
        ctx,
        _ref,
        _a('restaurant.book', {'restaurantId': 'r1', 'guests': 4, 'startAtMs': 1765900000000, 'note': 'дераза ёни', 'fee': 1}),
      );
      expect(r.ok, isTrue);
      expect(r.refId, 'bk_x');
      expect(fns.calls.single.$1, 'placeRestaurantBooking');
      expect(fns.calls.single.$2, {
        'idempotencyKey': _key,
        'restaurantId': 'r1',
        'guests': 4,
        'startAtMs': 1765900000000,
        'note': 'дераза ёни',
      });
    });

    testWidgets('restaurant.book хатоси — мавжуд restaurantsErrorText, ички код details.code', (t) async {
      fns.replies['placeRestaurantBooking'] = [
        _fnErr('failed-precondition', 'x', {'code': 'BOOKINGS_OFF'}),
      ];
      final ctx = await _host(t);
      final r = await exec().run(ctx, _ref, _a('restaurant.book', {'restaurantId': 'r1', 'guests': 2, 'startAtMs': 1}));
      await t.pump();
      expect(r.ok, isFalse);
      expect(r.errorCode, 'BOOKINGS_OFF');
      expect(find.text('restaurants_err_generic'), findsOneWidget, reason: 'калит таржимаси йўқ — умумий матн');
    });

    testWidgets('demand.create — europe-west1 нусхаси, clientRequestId = idemKey, бегона майдонлар йўқ', (t) async {
      demandFns.replies['createDemand'] = [
        <String, dynamic>{'demandId': 'dm1', 'matchingState': 'pending'},
      ];
      final ctx = await _host(t);
      final r = await exec().run(
        ctx,
        _ref,
        _a('demand.create', {
          'module': 'service',
          'input': {'type': 'text', 'rawText': 'Сантехник керак'},
          'title': 'Сантехник',
          'budget': {'max': 200000},
          'contact': {'recipientPhone': '998901112233'},
          'termsAcceptedAt': '2026-12-15T00:00:00Z',
          'clientRequestId': 'server-key',
        }),
      );
      expect(r.ok, isTrue);
      expect(r.refId, 'dm1');
      expect(fns.calls, isEmpty, reason: 'us-central1 нусхаси ишлатилмайди');
      expect(demandFns.calls.single.$1, 'createDemand');
      expect(demandFns.calls.single.$2, {
        'module': 'service',
        'clientRequestId': _key,
        'source': 'module',
        'input': {'type': 'text', 'rawText': 'Сантехник керак'},
        'title': 'Сантехник',
        'budget': {'max': 200000, 'currency': 'UZS'},
      });
    });

    testWidgets('sm.waitlist / realty.alert / order.cancel / intercity.cancel / restaurant.cancel', (t) async {
      fns.replies['createRealtyAlert'] = [
        <String, dynamic>{'alertId': '998901234567_$_key', 'matches': <String>[]},
      ];
      final ctx = await _host(t);
      final e = exec();

      expect((await e.run(ctx, _ref, _a('sm.waitlist', {'productId': 'o1'}, idemKey: ''))).ok, isTrue);
      expect(fns.calls.last.$1, 'smWaitlistSubscribe');
      expect(fns.calls.last.$2, {'productId': 'o1'});

      final alert = await e.run(ctx, _ref, _a('realty.alert', {'deal': 'rent', 'lat': 41.5, 'lng': 60.6, 'radiusKm': 5}));
      expect(alert.ok, isTrue);
      expect(alert.refId, isNull, reason: "хабарнома ID'сида телефон — карточкага ёзилмайди");
      expect(fns.calls.last.$1, 'createRealtyAlert');
      expect(fns.calls.last.$2, {
        'deal': 'rent',
        'lat': 41.5,
        'lng': 60.6,
        'radiusKm': 5,
        'roomsMin': null,
        'roomsMax': null,
        'priceMax': null,
        'idempotencyKey': _key,
      });

      expect((await e.run(ctx, _ref, _a('order.cancel', {'orderId': 'o9', 'reason': 'free text'}, idemKey: ''))).ok,
          isTrue);
      expect(orderCancels, [('o9', 'ai_user')]);

      expect((await e.run(ctx, _ref, _a('intercity.cancel', {'bookingId': 'b1'}, idemKey: ''))).ok, isTrue);
      expect(fns.calls.last.$1, 'intercityCancelBooking');
      expect(fns.calls.last.$2, {'bookingId': 'b1', 'reason': 'passenger_cancel'});

      expect((await e.run(ctx, _ref, _a('restaurant.cancel', {'orderId': 'ro1'}, idemKey: ''))).ok, isTrue);
      expect(fns.calls.last.$1, 'customerCancelRestaurantOrder');
      expect(fns.calls.last.$2, {'orderId': 'ro1', 'reason': ''});
    });

    testWidgets('order.cancel хатоси (SM фақат new) — order_cancel_fail, ички код', (t) async {
      final e = AvaActionExecutor(
        backend: FirebaseAvaExecBackend(
          db: _NoDb(),
          functions: fns,
          cancelOrderCall: (id, reason) async => throw _fnErr('failed-precondition', 'SUPERMARKET_CANCEL_ONLY_NEW'),
        ),
      );
      final ctx = await _host(t);
      final r = await e.run(ctx, _ref, _a('order.cancel', {'orderId': 'o9'}, idemKey: ''));
      await t.pump();
      expect(r.errorCode, 'SUPERMARKET_CANCEL_ONLY_NEW');
      expect(find.text('order_cancel_fail'), findsOneWidget);
    });

    testWidgets('sm.list_save — ҳужжат ai_<idemKey>; қайта босиш ўша; ≤10 рўйхат', (t) async {
      final ctx = await _host(t);
      final e = exec();
      final payload = {
        'name': 'Ҳафталик',
        'items': [
          {'groupId': 'onion', 'qty': 1.5, 'offerId': 'o_red_cheap'},
        ],
      };
      final r1 = await e.run(ctx, _ref, _a('sm.list_save', payload));
      expect(r1.ok, isTrue);
      expect(r1.refId, 'ai_$_key');
      expect(lists.created.single.id, 'ai_$_key');
      expect(lists.created.single.items.single.qtyMilli, 1500);
      expect(lists.created.single.items.single.offerId, 'o_red_cheap');

      final r2 = await e.run(ctx, _ref, _a('sm.list_save', payload));
      expect(r2.ok, isTrue);
      expect(lists.created.length, 1, reason: 'иккинчи рўйхат яратилмади');

      lists.lists
        ..clear()
        ..addAll([for (var i = 0; i < kSmMaxLists; i++) SmList(id: 'l$i', name: 'L$i')]);
      final r3 = await e.run(ctx, _ref, _a('sm.list_save', payload, idemKey: 'ai_fedcba9876543210'));
      await t.pump();
      expect(r3.errorCode, 'LIST_LIMIT');
      expect(find.text('sm_err_list_limit'), findsOneWidget);
      expect(lists.created.length, 1);
    });

    testWidgets('бир калит — бир вақтда бир марта: иккинчи босиш ўша натижани кутади', (t) async {
      final gate = Completer<Map<String, dynamic>>();
      fns.replies['placeRestaurantBooking'] = [gate];
      final ctx = await _host(t);
      final e = exec();
      final action = _a('restaurant.book', {'restaurantId': 'r1', 'guests': 2, 'startAtMs': 1});
      final f1 = e.run(ctx, _ref, action);
      final f2 = AvaActionExecutor().run(ctx, _ref, action);
      await t.pump();
      expect(identical(f1, f2), isTrue, reason: 'бошқа нусха ҳам ўша жараённи қайтаради (статик қулф)');
      expect(fns.calls.length, 1);
      gate.complete(<String, dynamic>{'bookingId': 'bk_lock'});
      final r = await f1;
      expect(r.refId, 'bk_lock');
      expect(AvaActionExecutor.inFlightCount, 0, reason: 'тугагач қулф очилади');
    });
  });

  group('prefill: supermarket / holiday', () {
    testWidgets('sm.checkout — мавжуд контроллерга қаторлар, origin ai, мавжуд расмийлаштириш; сават тозаланса — ok',
        (t) async {
      final obs = _Obs();
      late SupermarketController ctrl;
      SmHolidayCheckout? shownHoliday;
      final hooks = AvaPrefillHooks(
        smController: () => ctrl = SupermarketController(api: FakeSupermarketApi()),
        smCheckout: (c, h) {
          shownHoliday = h;
          return const _Stub('checkout');
        },
      );
      final ctx = await _host(t, obs: obs);
      final f = exec(prefill: hooks).run(
        ctx,
        _ref,
        _a('sm.checkout', {
          'items': [
            {'productId': 'o_red_cheap', 'qtyMilli': 1500},
            {'productId': 'm1', 'qtyMilli': 2000},
          ],
          'origin': 'catalog',
        }),
      );
      await t.pumpAndSettle();
      expect(find.text('checkout'), findsOneWidget);
      expect(shownHoliday, isNull);
      expect([for (final l in ctrl.cart.lines) (l.productId, l.qtyMilli)], [('o_red_cheap', 1500), ('m1', 2000)]);
      expect(ctrl.cartOrigin, smOriginAi);
      ctrl.clearCart(); // SmCheckoutScreen муваффақиятдан кейин айнан шуни қилади
      final r = await f;
      expect(r.ok, isTrue);
      expect(r.refId, isNull, reason: "мавжуд экран буюртма ID'сини қайтармайди (PROPOSED onPlaced)");
    });

    testWidgets('sm.checkout — фойдаланувчи қайтди → cancelled', (t) async {
      final hooks = AvaPrefillHooks(
        smController: () => SupermarketController(api: FakeSupermarketApi()),
        smCheckout: (c, h) => const _Stub('checkout'),
      );
      final ctx = await _host(t);
      final f = exec(prefill: hooks).run(ctx, _ref, _a('sm.checkout', {
        'items': [
          {'productId': 'p1', 'qtyMilli': 1000},
        ],
      }));
      await t.pumpAndSettle();
      Navigator.of(t.element(find.text('checkout'))).pop();
      await t.pumpAndSettle();
      final r = await f;
      expect(r.cancelled, isTrue);
    });

    test('сукут қурувчилар — МАВЖУД экранлар', () {
      final c = SupermarketController(api: FakeSupermarketApi());
      final h = AvaPrefillHooks();
      final sm = h.smCheckout(c, const SmHolidayCheckout(basketId: 'b1'));
      expect(sm, isA<SmCheckoutScreen>());
      expect((sm as SmCheckoutScreen).controller, same(c));
      expect(sm.holiday?.basketId, 'b1');
      final r = Restaurant.fromMap('r1', {'name': 'Osh', 'status': 'approved'});
      final repo = RestaurantsRepository(firestore: _NoDb(), functions: fns);
      final cart = RestaurantCart();
      final rs = h.restaurantScreen(r, repo, cart);
      expect(rs, isA<RestaurantScreen>());
      expect((rs as RestaurantScreen).openCartOnStart, isTrue, reason: 'сават варағи → мавжуд расмийлаштириш');
      expect(rs.repository, same(repo));
      expect(rs.cart, same(cart));
    });

    testWidgets('holiday.checkout — buildHolidayBasket, ўзгаришларга розилик, байрам расмийлаштириши', (t) async {
      late SupermarketController ctrl;
      SmHolidayCheckout? shown;
      final api = _HolidayApi(const HolidayBuildResult(
        lines: [
          HolidayLine(productId: 'o_red_cheap', groupId: 'onion', qtyMilli: 3000, price: 5000, total: 15000),
          HolidayLine(productId: 'p1', groupId: 'potato', qtyMilli: 2000, price: 6000, total: 12000),
        ],
        changes: [
          HolidayChange(type: 'swap', groupId: 'onion', fromOfferId: 'o_red_exp', toOfferId: 'o_red_cheap', saving: 2000),
        ],
      ));
      final hooks = AvaPrefillHooks(
        smController: () => ctrl = SupermarketController(api: FakeSupermarketApi()),
        holidayApi: api,
        smCheckout: (c, h) {
          shown = h;
          return const _Stub('checkout');
        },
      );
      final ctx = await _host(t);
      final f = exec(prefill: hooks).run(ctx, _ref, _a('holiday.checkout', {'basketId': 'b_new_year', 'guests': 6}));
      await t.pumpAndSettle();
      expect(api.calls.single, ('b_new_year', 6, null));
      expect(find.text('hb_changes_title'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('ava_exec_holiday_approve')));
      await t.pumpAndSettle();
      expect(find.text('checkout'), findsOneWidget);
      expect(shown?.basketId, 'b_new_year');
      expect(shown?.origin, 'holiday');
      expect([for (final l in ctrl.cart.lines) (l.productId, l.qtyMilli)], [('o_red_cheap', 3000), ('p1', 2000)]);
      ctrl.clearCart();
      expect((await f).ok, isTrue);
    });

    testWidgets('holiday.checkout — ўзгаришни рад этди → сават ўзгармайди, экран очилмайди', (t) async {
      late SupermarketController ctrl;
      final obs = _Obs();
      final hooks = AvaPrefillHooks(
        smController: () => ctrl = SupermarketController(api: FakeSupermarketApi()),
        holidayApi: _HolidayApi(const HolidayBuildResult(
          lines: [HolidayLine(productId: 'p1', groupId: 'potato', qtyMilli: 1000, price: 6000, total: 6000)],
          changes: [HolidayChange(type: 'drop', groupId: 'onion', saving: 7000)],
        )),
        smCheckout: (c, h) => const _Stub('checkout'),
      );
      final ctx = await _host(t, obs: obs);
      final f = exec(prefill: hooks).run(ctx, _ref, _a('holiday.checkout', {'basketId': 'b1'}));
      await t.pumpAndSettle();
      await t.tap(find.text('cancel'));
      await t.pumpAndSettle();
      final r = await f;
      expect(r.cancelled, isTrue);
      expect(ctrl.cart.isEmpty, isTrue);
      expect(find.text('checkout'), findsNothing);
      expect(obs.pushed.whereType<DialogRoute<dynamic>>().length, 1, reason: 'фақат розилик диалоги');
    });
  });

  group('prefill: restaurant', () {
    final r1 = Restaurant.fromMap('r1', {'name': 'Osh markazi', 'status': 'approved'});
    MenuItem item(String id, {bool available = true}) =>
        MenuItem.fromMap(id, {'name': 'Taom $id', 'price': 25000, 'available': available});

    AvaPrefillHooks hooks(RestaurantCart cart, {Restaurant? restaurant, Map<String, MenuItem>? menu, bool gate = true}) =>
        AvaPrefillHooks(
          restaurantCart: cart,
          restaurantsGate: () async => gate,
          loadRestaurant: (_) async => restaurant ?? r1,
          loadMenuItem: (_, id) async => (menu ?? {'i1': item('i1'), 'i2': item('i2')})[id],
          restaurantsRepo: (cb) => AvaObservedRestaurantsRepository(onPlaced: cb, firestore: _NoDb(), functions: fns),
          restaurantScreen: (r, repo, c) => _Stub(
            'restaurant ${r.id}',
            onTap: () => repo.placeOrder(
              idempotencyKey: 'rest_k',
              restaurantId: r.id,
              items: c.toOrderItems(),
              fulfillmentMode: 'pickup',
              foodPaymentMethod: 'prepay',
              deliveryPaymentMethod: 'none',
            ),
          ),
        );

    final payload = {
      'restaurantId': 'r1',
      'items': [
        {'itemId': 'i1', 'qty': 2},
        {'itemId': 'i2', 'qty': 1},
      ],
    };

    testWidgets('сават тўлдирилади → мавжуд экран; буюртма берилса — refId + order.restaurant', (t) async {
      fns.replies['placeRestaurantOrder'] = [
        <String, dynamic>{'orderId': 'ro1', 'itemsTotal': 75000, 'deliveryFee': 0, 'total': 75000},
      ];
      final cart = RestaurantCart();
      final ctx = await _host(t);
      final f = exec(prefill: hooks(cart)).run(ctx, _ref, _a('restaurant.checkout', payload));
      await t.pumpAndSettle();
      expect(find.text('restaurant r1'), findsOneWidget);
      expect(cart.restaurantId, 'r1');
      expect(cart.qtyOf('i1'), 2);
      expect(cart.qtyOf('i2'), 1);
      await t.tap(find.byKey(const ValueKey('stub_tap')));
      await t.pumpAndSettle();
      final r = await f;
      expect(r.ok, isTrue);
      expect(r.refId, 'ro1');
      expect(r.followUp?.id, 'order.restaurant');
      expect(r.followUp?.params, {'orderId': 'ro1'});
      expect(fns.calls.single.$2['items'], [
        {'itemId': 'i1', 'qty': 2},
        {'itemId': 'i2', 'qty': 1},
      ]);
    });

    testWidgets('сават бошқа ресторанники — мавжуд «алмаштирамизми?» диалоги; рад → cancelled, сават ўзгармайди',
        (t) async {
      final other = Restaurant.fromMap('r2', {'name': 'Boshqa', 'status': 'approved'});
      final cart = RestaurantCart()..add(item('x1'), restaurant: other);
      final ctx = await _host(t);
      final f = exec(prefill: hooks(cart)).run(ctx, _ref, _a('restaurant.checkout', payload));
      await t.pumpAndSettle();
      expect(find.text('restaurants_cart_switch_title'), findsOneWidget);
      await t.tap(find.text('cancel'));
      await t.pumpAndSettle();
      expect((await f).cancelled, isTrue);
      expect(cart.restaurantId, 'r2');
      expect(cart.qtyOf('x1'), 1);
    });

    testWidgets('таом тўхтатилган — сават тўлдирилмайди, ITEM_UNAVAILABLE', (t) async {
      final cart = RestaurantCart();
      final ctx = await _host(t);
      final r = await exec(prefill: hooks(cart, menu: {'i1': item('i1'), 'i2': item('i2', available: false)}))
          .run(ctx, _ref, _a('restaurant.checkout', payload));
      expect(r.errorCode, 'ITEM_UNAVAILABLE');
      expect(cart.isEmpty, isTrue);
    });

    testWidgets('модул ёпиқ — MODULE_CLOSED', (t) async {
      final ctx = await _host(t);
      final r = await exec(prefill: hooks(RestaurantCart(), gate: false)).run(ctx, _ref, _a('restaurant.checkout', payload));
      expect(r.errorCode, 'MODULE_CLOSED');
    });
  });

  group('prefill: wholesale', () {
    WholesaleProduct product({String seller = '998907777777', String status = 'active'}) => WholesaleProduct.fromMap('w1', {
          'title': 'Un 1-nav',
          'sellerId': seller,
          'status': status,
          'priceTiers': [
            {'minQty': 1, 'price': 200000},
          ],
          'packs': [
            {
              'id': 'p1',
              'label': '25 kg',
              'priceTiers': [
                {'minQty': 1, 'price': 200000},
              ],
            },
            {
              'id': 'p2',
              'label': '50 kg',
              'priceTiers': [
                {'minQty': 1, 'price': 390000},
              ],
            },
          ],
        });

    testWidgets('товар саҳифаси + мавжуд варақ (қадоқ, миқдор); буюртма ID → order.wholesale', (t) async {
      final sheets = <(String, String, int)>[];
      final opened = <(String, String)>[];
      final obs = _Obs();
      final hooks = AvaPrefillHooks(
        myUid: () async => '998901234567',
        loadWholesaleProduct: (_) async => product(),
        wholesaleGate: (_) async => true,
        wholesaleDetail: (p) => _Stub('detail ${p.id}'),
        wholesaleSheet: (ctx, p, pack, qty) async {
          sheets.add((p.id, pack.id, qty));
          return 'wo1';
        },
        openWholesaleOrder: (ctx, id, viewer) => opened.add((id, viewer)),
      );
      final ctx = await _host(t, obs: obs);
      final r = await exec(prefill: hooks).run(ctx, _ref, _a('wholesale.checkout', {'productId': 'w1', 'packId': 'p2', 'qty': 10}));
      await t.pumpAndSettle();
      expect(find.text('detail w1'), findsOneWidget);
      expect(sheets, [('w1', 'p2', 10)]);
      expect(opened, [('wo1', '998901234567')]);
      expect(r.ok, isTrue);
      expect(r.refId, 'wo1');
      expect(r.followUp?.id, 'order.wholesale');
    });

    testWidgets('ўз товари / варақ ёпилди / қадоқ йўқ', (t) async {
      AvaPrefillHooks h(WholesaleProduct p, {String? sheetResult}) => AvaPrefillHooks(
            myUid: () async => '998901234567',
            loadWholesaleProduct: (_) async => p,
            wholesaleGate: (_) async => true,
            wholesaleDetail: (p) => const _Stub('detail'),
            wholesaleSheet: (ctx, p, pack, qty) async => sheetResult,
          );
      final ctx = await _host(t);
      final own = await exec(prefill: h(product(seller: '+998 90 123 45 67')))
          .run(ctx, _ref, _a('wholesale.checkout', {'productId': 'w1', 'packId': 'p1', 'qty': 1}));
      expect(own.errorCode, 'UNAVAILABLE');
      final noPack = await exec(prefill: h(product()))
          .run(ctx, _ref, _a('wholesale.checkout', {'productId': 'w1', 'packId': 'p3', 'qty': 1}));
      expect(noPack.errorCode, 'UNAVAILABLE', reason: 'бошқа қадоққа жимгина ўтилмайди');
      final closed = await exec(prefill: h(product()))
          .run(ctx, _ref, _a('wholesale.checkout', {'productId': 'w1', 'packId': 'p1', 'qty': 1}));
      expect(closed.cancelled, isTrue);
    });
  });
}

class _HolidayApi implements HolidayApi {
  _HolidayApi(this.result);
  final HolidayBuildResult result;
  final calls = <(String, int?, int?)>[];

  @override
  Future<HolidayBuildResult> build({required String basketId, int? guests, int? budget}) async {
    calls.add((basketId, guests, budget));
    return result;
  }

  @override
  Future<HolidayCatalog> loadCatalog() async => HolidayCatalog.empty;

  @override
  Future<Object?> claimRelativesBonus() async => null;
}
