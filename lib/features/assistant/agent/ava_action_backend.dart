// AI карточка амаллари учун МАВЖУД репозиторий/сервис ва экранларга уланиш (шартнома v1 §4, эга 2026-12-15).
//
// Бу ерда янги callable ёки янги пул экрани ЙЎҚ: ҳар амал иловадаги ўша репозиторий методини (ўша FirebaseFunctions
// нусхаси/региони) ёки ўша checkout экранини ишлатади. Тестда [AvaExecBackend] ва [AvaPrefillHooks] алмаштирилади.

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/utils/formatters.dart';
import '../../../models/intercity_ride.dart';
import '../../../models/realty_listing.dart';
import '../../../repositories/intercity_bookings_repository.dart';
import '../../../repositories/realty_repository.dart';
import '../../../services/order_payment_service.dart';
import '../../demand_offer/data/demand_repository.dart';
import '../../demand_offer/domain/demand.dart';
import '../../demand_offer/domain/demand_enums.dart';
import '../../restaurants/data/restaurants_repository.dart';
import '../../restaurants/domain/restaurant_models.dart';
import '../../restaurants/domain/restaurants_access.dart';
import '../../restaurants/screens/restaurant_screen.dart';
import '../../supermarket/data/holiday_repository.dart';
import '../../supermarket/data/sm_lists_repository.dart';
import '../../supermarket/domain/sm_holiday.dart';
import '../../supermarket/domain/sm_list.dart';
import '../../supermarket/screens/sm_checkout_screen.dart';
import '../../supermarket/supermarket_controller.dart';
import '../../supermarket/widgets/sm_waitlist.dart';
import '../../wholesale/models/wholesale_product.dart';
import '../../wholesale/repositories/wholesale_orders_repository.dart';
import '../../wholesale/repositories/wholesale_products_repository.dart';
import '../../wholesale/screens/wholesale_order_detail_screen.dart';
import '../../wholesale/screens/wholesale_product_detail_screen.dart';
import '../../wholesale/widgets/wholesale_checkout_sheet.dart';

/// Фойдаланувчининг ЎЗ профили (intercity брони учун) — [IntercityTaxiController.bookRide] билан бир хил манба:
/// `SharedPreferences` (`user_phone`, `user_name`, `user_gender`, `user_birth_date`) + аноним бўлмаган Firebase Auth.
class AvaExecProfile {
  const AvaExecProfile({
    required this.signedIn,
    this.phone = '',
    this.name = '',
    this.gender = 'male',
    this.birthDate = '',
  });

  final bool signedIn;
  final String phone;
  final String name;
  final String gender;
  final String birthDate;
}

Future<AvaExecProfile> avaLoadExecProfile() async {
  final user = FirebaseAuth.instance.currentUser;
  var signedIn = false;
  if (user != null && !user.isAnonymous) {
    try {
      await user.getIdToken(true);
      signedIn = true;
    } catch (_) {
      signedIn = false;
    }
  }
  final prefs = await SharedPreferences.getInstance();
  return AvaExecProfile(
    signedIn: signedIn,
    phone: prefs.getString('user_phone') ?? '',
    name: (prefs.getString('user_name') ?? '').trim(),
    gender: prefs.getString('user_gender') ?? 'male',
    birthDate: prefs.getString('user_birth_date') ?? '',
  );
}

/// L4 «call» амаллари — ҳар бири мавжуд репозиторий методи. Хатолар — ўша репозиторий истисноси
/// ([IntercityBookingException], [RestaurantsException], [DemandException], [RealtyException],
/// [FirebaseFunctionsException]); ижрочи уларни мавжуд хабар жадвали билан матнга айлантиради.
abstract class AvaExecBackend {
  Future<AvaExecProfile> profile();

  /// `intercityCreateBooking` → бронь ID. [idempotencyKey] — карточка калити (қайта уринишда ЎША калит).
  Future<String> intercityBook(
    Map<String, dynamic> p, {
    required AvaExecProfile profile,
    required String userName,
    required String idempotencyKey,
  });

  /// Ҳайдовчи эълонидаги жорий нарх (`intercity_drivers/{id}.price`, [IntercityRide.fromDoc] қоидаси); йўқ — `null`.
  Future<int?> intercityPrice(String driverId);
  Future<void> intercityCancel(String bookingId, String reason);

  /// `placeRestaurantBooking` → бронь ID.
  Future<String> restaurantBook(Map<String, dynamic> p, {required String idempotencyKey});
  Future<void> restaurantCancel(String orderId, String reason);

  /// `createDemand` (europe-west1) → талаб ID.
  Future<String> createDemand(Map<String, dynamic> p, {required String clientRequestId});
  Future<void> smWaitlist(String productId);

  /// `createRealtyAlert` → хабарнома ID.
  Future<String> realtyAlert(Map<String, dynamic> p, {required String idempotencyKey});
  Future<List<SmList>> smLists();
  Future<String> smListCreate(SmList list);

  /// `customerCancelOrder` (SM фақат `new`да; ресторан/бизнес — ўз callable'и).
  Future<void> cancelOrder(String orderId, String reason);
}

class FirebaseAvaExecBackend implements AvaExecBackend {
  FirebaseAvaExecBackend({
    FirebaseFirestore? db,
    FirebaseFunctions? functions,
    FirebaseFunctions? demandFunctions,
    SmListsStore? lists,
    SmWaitlistService? waitlist,
    Future<AvaExecProfile> Function()? loadProfile,
    Future<int?> Function(String driverId)? readIntercityPrice,
    Future<Map<String, dynamic>> Function(String orderId, String reason)? cancelOrderCall,
  })  : _dbArg = db,
        _fnsArg = functions,
        _demandFnsArg = demandFunctions,
        _listsArg = lists,
        _waitlistArg = waitlist,
        _loadProfile = loadProfile ?? avaLoadExecProfile,
        _readPrice = readIntercityPrice,
        _cancelOrderCall = cancelOrderCall ??
            ((id, reason) => OrderPaymentService.customerCancelOrder(orderId: id, reason: reason));

  final FirebaseFirestore? _dbArg;
  final FirebaseFunctions? _fnsArg;
  final FirebaseFunctions? _demandFnsArg;
  final SmListsStore? _listsArg;
  final SmWaitlistService? _waitlistArg;
  final Future<AvaExecProfile> Function() _loadProfile;
  final Future<int?> Function(String driverId)? _readPrice;
  final Future<Map<String, dynamic>> Function(String orderId, String reason) _cancelOrderCall;

  // Ленивый: Firebase фақат биринчи чақирувда (тестда сохта берилади).
  late final IntercityBookingsRepository _intercity = IntercityBookingsRepository(db: _dbArg, functions: _fnsArg);
  late final RestaurantsRepository _restaurants = RestaurantsRepository(firestore: _dbArg, functions: _fnsArg);
  late final DemandRepository _demand = DemandRepository(firestore: _dbArg, functions: _demandFnsArg);
  late final RealtyRepository _realty = RealtyRepository(db: _dbArg, functions: _fnsArg);
  late final SmListsStore _lists = _listsArg ?? FirestoreSmListsStore(db: _dbArg);
  late final SmWaitlistService _waitlist = _waitlistArg ?? SmWaitlistService(functions: _fnsArg);

  @override
  Future<AvaExecProfile> profile() => _loadProfile();

  @override
  Future<String> intercityBook(
    Map<String, dynamic> p, {
    required AvaExecProfile profile,
    required String userName,
    required String idempotencyKey,
  }) async {
    final booking = await _intercity.createBooking(
      driverId: p['driverId'] as String,
      // Ҳайдовчи телефони/исми/рақами фақат маҳаллий объект учун (серверга юборилмайди) — карточкадан олинмайди.
      driverPhone: '',
      driverName: '',
      carNumber: '',
      userPhone: profile.phone,
      userName: userName,
      userGender: profile.gender,
      userBirthDate: profile.birthDate,
      fromCity: p['fromCity'] as String,
      toCity: p['toCity'] as String,
      district: (p['district'] as String?) ?? '',
      passengers: p['passengers'] as int,
      pricePerSeat: p['pricePerSeat'] as int,
      departureTime: DateTime.fromMillisecondsSinceEpoch(p['departureTimeMs'] as int),
      idempotencyKey: idempotencyKey,
    );
    return booking.id;
  }

  @override
  Future<int?> intercityPrice(String driverId) async {
    final read = _readPrice;
    if (read != null) return read(driverId);
    final snap = await (_dbArg ?? FirebaseFirestore.instance).collection('intercity_drivers').doc(driverId).get();
    if (!snap.exists) return null;
    final ride = IntercityRide.fromDoc(snap, fromCity: '', toCity: '', district: '', baseDate: DateTime.now());
    return ride.price > 0 ? ride.price : null;
  }

  @override
  Future<void> intercityCancel(String bookingId, String reason) =>
      _intercity.cancelBooking(bookingId: bookingId, reason: reason);

  @override
  Future<String> restaurantBook(Map<String, dynamic> p, {required String idempotencyKey}) async {
    final r = await _restaurants.placeBooking(
      idempotencyKey: idempotencyKey,
      restaurantId: p['restaurantId'] as String,
      guests: p['guests'] as int,
      startAt: DateTime.fromMillisecondsSinceEpoch(p['startAtMs'] as int),
      note: (p['note'] as String?) ?? '',
    );
    return r.bookingId;
  }

  @override
  Future<void> restaurantCancel(String orderId, String reason) => _restaurants.cancel(orderId, reason: reason);

  static DemandPoint? _point(Object? v) {
    if (v is! Map) return null;
    return DemandPoint(
      lat: (v['lat'] as num?)?.toDouble(),
      lng: (v['lng'] as num?)?.toDouble(),
      addressText: (v['addressText'] as String?) ?? '',
    );
  }

  @override
  Future<String> createDemand(Map<String, dynamic> p, {required String clientRequestId}) async {
    final module = DemandModule.tryParse(p['module'] as String?);
    if (module == null) throw const DemandException('invalid-argument', '');
    final b = p['budget'];
    final res = await _demand.createDemand(
      module: module,
      clientRequestId: clientRequestId,
      categoryId: p['categoryId'] as String?,
      input: Map<String, dynamic>.from(p['input'] as Map),
      title: p['title'] as String?,
      description: p['description'] as String?,
      location: _point(p['location']),
      destination: _point(p['destination']),
      timeWindow: p['timeWindow'] is Map ? Map<String, dynamic>.from(p['timeWindow'] as Map) : null,
      budget: b is Map ? DemandBudget(min: b['min'] as num?, max: b['max'] as num?, priceType: b['priceType'] as String?) : null,
      quantity: p['quantity'] as int?,
      attributes: p['attributes'] is Map ? Map<String, dynamic>.from(p['attributes'] as Map) : null,
    );
    return res.demandId;
  }

  @override
  Future<void> smWaitlist(String productId) => _waitlist.subscribe(productId);

  @override
  Future<String> realtyAlert(Map<String, dynamic> p, {required String idempotencyKey}) async {
    final r = await _realty.createAlert(
      deal: RealtyDealX.parse(p['deal']),
      lat: (p['lat'] as num).toDouble(),
      lng: (p['lng'] as num).toDouble(),
      radiusKm: p['radiusKm'] as int,
      roomsMin: p['roomsMin'] as int?,
      roomsMax: p['roomsMax'] as int?,
      priceMax: p['priceMax'] as int?,
      idempotencyKey: idempotencyKey,
    );
    return r.alertId;
  }

  @override
  Future<List<SmList>> smLists() => _lists.load();

  @override
  Future<String> smListCreate(SmList list) => _lists.create(list);

  @override
  Future<void> cancelOrder(String orderId, String reason) async {
    await _cancelOrderCall(orderId, reason);
  }
}

/// Мавжуд ресторан экрани ва расмийлаштириш варағи ЎЗГАРМАЙДИ: [RestaurantScreen.repository] (мавжуд параметр)
/// орқали шу репозиторий берилади — `placeOrder` муваффақиятидан кейин буюртма ID'си AI карточкасига қайтади.
/// Ҳамма бошқа методлар — ота класс (экран сукутда ҳам `RestaurantsRepository()` яратарди).
class AvaObservedRestaurantsRepository extends RestaurantsRepository {
  AvaObservedRestaurantsRepository({required this.onPlaced, super.firestore, super.functions});

  final void Function(String orderId) onPlaced;

  @override
  Future<PlaceOrderResult> placeOrder({
    required String idempotencyKey,
    required String restaurantId,
    required List<Map<String, dynamic>> items,
    required String fulfillmentMode,
    required String foodPaymentMethod,
    required String deliveryPaymentMethod,
    String address = '',
    double? lat,
    double? lng,
    String note = '',
    int utensils = 0,
    String userName = '',
    DateTime? scheduledFor,
  }) async {
    final r = await super.placeOrder(
      idempotencyKey: idempotencyKey,
      restaurantId: restaurantId,
      items: items,
      fulfillmentMode: fulfillmentMode,
      foodPaymentMethod: foodPaymentMethod,
      deliveryPaymentMethod: deliveryPaymentMethod,
      address: address,
      lat: lat,
      lng: lng,
      note: note,
      utensils: utensils,
      userName: userName,
      scheduledFor: scheduledFor,
    );
    if (r.orderId.isNotEmpty) onPlaced(r.orderId);
    return r;
  }
}

/// L3 «prefill» — мавжуд сават/экранлар. Сукут — ҳақиқий экранлар; тестда сохта қурувчилар.
class AvaPrefillHooks {
  AvaPrefillHooks({
    SupermarketController Function()? smController,
    HolidayApi? holidayApi,
    Widget Function(SupermarketController controller, SmHolidayCheckout? holiday)? smCheckout,
    RestaurantCart? restaurantCart,
    Future<bool> Function()? restaurantsGate,
    Future<Restaurant?> Function(String restaurantId)? loadRestaurant,
    Future<MenuItem?> Function(String restaurantId, String itemId)? loadMenuItem,
    RestaurantsRepository Function(void Function(String orderId) onPlaced)? restaurantsRepo,
    Widget Function(Restaurant restaurant, RestaurantsRepository repository, RestaurantCart cart)? restaurantScreen,
    Future<WholesaleProduct?> Function(String productId)? loadWholesaleProduct,
    Future<bool> Function(String uid)? wholesaleGate,
    Future<String> Function()? myUid,
    Widget Function(WholesaleProduct product)? wholesaleDetail,
    Future<String?> Function(BuildContext context, WholesaleProduct product, WholesalePack pack, int qty)?
        wholesaleSheet,
    void Function(BuildContext context, String orderId, String viewerId)? openWholesaleOrder,
  })  : smController = smController ?? SupermarketController.new,
        _holidayApi = holidayApi,
        smCheckout = smCheckout ?? _defaultSmCheckout,
        _restaurantCart = restaurantCart,
        _restaurantsGate = restaurantsGate,
        _loadRestaurant = loadRestaurant,
        _loadMenuItem = loadMenuItem,
        restaurantsRepo = restaurantsRepo ?? ((cb) => AvaObservedRestaurantsRepository(onPlaced: cb)),
        restaurantScreen = restaurantScreen ?? _defaultRestaurantScreen,
        _loadWholesale = loadWholesaleProduct,
        _wholesaleGate = wholesaleGate,
        myUid = myUid ?? _defaultMyUid,
        wholesaleDetail = wholesaleDetail ?? ((p) => WholesaleProductDetailScreen(product: p)),
        _wholesaleSheet = wholesaleSheet,
        _openWholesaleOrder = openWholesaleOrder;

  final SupermarketController Function() smController;
  final HolidayApi? _holidayApi;
  final Widget Function(SupermarketController controller, SmHolidayCheckout? holiday) smCheckout;
  final RestaurantCart? _restaurantCart;
  final Future<bool> Function()? _restaurantsGate;
  final Future<Restaurant?> Function(String restaurantId)? _loadRestaurant;
  final Future<MenuItem?> Function(String restaurantId, String itemId)? _loadMenuItem;
  final RestaurantsRepository Function(void Function(String orderId) onPlaced) restaurantsRepo;
  final Widget Function(Restaurant restaurant, RestaurantsRepository repository, RestaurantCart cart)
      restaurantScreen;
  final Future<WholesaleProduct?> Function(String productId)? _loadWholesale;
  final Future<bool> Function(String uid)? _wholesaleGate;
  final Future<String> Function() myUid;
  final Widget Function(WholesaleProduct product) wholesaleDetail;
  final Future<String?> Function(BuildContext context, WholesaleProduct product, WholesalePack pack, int qty)?
      _wholesaleSheet;
  final void Function(BuildContext context, String orderId, String viewerId)? _openWholesaleOrder;

  late final HolidayApi holidayApi = _holidayApi ?? FirebaseHolidayApi();

  /// Илова бўйлаб ягона сават ([RestaurantCart.instance]) — ресторан экрани ҳам шуни ишлатади.
  RestaurantCart get restaurantCart => _restaurantCart ?? RestaurantCart.instance;

  late final RestaurantsRepository _restaurantsReader = RestaurantsRepository();
  late final WholesaleOrdersRepository _wholesaleOrders = WholesaleOrdersRepository();

  /// [openRestaurantChecked] билан бир хил дарвоза ([resolveRestaurantsAccess]).
  Future<bool> restaurantsGate() =>
      (_restaurantsGate ?? () => resolveRestaurantsAccess(accessCheck: _restaurantsReader.hasAccess))();

  Future<Restaurant?> loadRestaurant(String id) => (_loadRestaurant ?? _restaurantsReader.getRestaurant)(id);

  Future<MenuItem?> loadMenuItem(String restaurantId, String itemId) =>
      (_loadMenuItem ?? _restaurantsReader.getMenuItem)(restaurantId, itemId);

  Future<WholesaleProduct?> loadWholesaleProduct(String id) =>
      (_loadWholesale ?? WholesaleProductsRepository().fetchById)(id);

  /// Товар саҳифасидаги «Буюртма бериш» дарвозаси билан бир хил ([WholesaleOrdersRepository.gate]).
  Future<bool> wholesaleGate(String uid) async {
    final gate = _wholesaleGate;
    if (gate != null) return gate(uid);
    return (await _wholesaleOrders.gate()).allows(uid);
  }

  Future<String?> wholesaleSheet(BuildContext context, WholesaleProduct p, WholesalePack pack, int qty) {
    final sheet = _wholesaleSheet;
    if (sheet != null) return sheet(context, p, pack, qty);
    return showWholesaleCheckoutSheet(context, product: p, pack: pack, qty: qty, repository: _wholesaleOrders);
  }

  /// Товар саҳифасидаги муваффақиятдан кейинги йўл билан бир хил: буюртма экрани.
  void openWholesaleOrder(BuildContext context, String orderId, String viewerId) {
    final open = _openWholesaleOrder;
    if (open != null) return open(context, orderId, viewerId);
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => WholesaleOrderDetailScreen(orderId: orderId, viewerId: viewerId, repository: _wholesaleOrders),
    )));
  }

  static Widget _defaultSmCheckout(SupermarketController c, SmHolidayCheckout? holiday) =>
      SmCheckoutScreen(controller: c, holiday: holiday);

  /// [RestaurantScreen.openCartOnStart] — мавжуд «лентадан Буюртма бериш» йўли: экран очилгач сават варағи ўзи
  /// очилади, ундаги «Расмийлаштириш» — мавжуд [showRestaurantCheckoutSheet].
  static Widget _defaultRestaurantScreen(Restaurant r, RestaurantsRepository repo, RestaurantCart cart) =>
      RestaurantScreen(restaurant: r, repository: repo, cart: cart, openCartOnStart: true);

  static Future<String> _defaultMyUid() async {
    final prefs = await SharedPreferences.getInstance();
    return canonicalPhoneId(prefs.getString('user_phone') ?? '');
  }
}
