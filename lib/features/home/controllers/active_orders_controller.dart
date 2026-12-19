import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/utils/formatters.dart' show canonicalPhoneId;
import '../../../models/active_trip.dart';
import '../../../models/intercity_booking.dart';
import '../../../models/order_model.dart';
import '../../restaurants/domain/restaurant_models.dart' show RestaurantOrderStatus;
import '../../../repositories/intercity_bookings_repository.dart';
import '../../../repositories/rides_repository.dart';

/// Фаол буюртманинг кўринадиган ҳолати.
enum ActiveOrderStage {
  /// Ҳайдовчи қидирилмоқда.
  searching,

  /// Йўлда — ҳайдовчи топилди, келмоқда.
  onWay,

  /// Етиб келди (қаранг: `ActiveTrip.arrivedAt`).
  arrived,
}

/// Фаол буюртманинг тури — босилганда қайси экран очилишини аниқлайди.
/// `restaurant` — кафе-ресторан буюртмаси (эга 2026-11-29: мижоз экранга доим қайта кира олсин).
enum ActiveOrderKind { localTaxi, marshrut, intercity, restaurant }

/// Мижознинг фаол ресторан буюртмалари манбаи (`RestaurantsRepository.watchMyActiveOrders`).
typedef WatchActiveRestaurantOrders = Stream<List<OrderModel>> Function(String uid);

/// Бош саҳифадаги карточка учун бир хилга келтирилган буюртма.
@immutable
class HomeActiveOrder {
  const HomeActiveOrder({
    required this.id,
    required this.kind,
    required this.stage,
    required this.title,
    required this.sortAt,
    this.subtitle = '',
    this.trip,
    this.labelKey,
  });

  /// Ҳолат ёрлиғи калити (ресторан: `restaurants_status_*`); `null` — [stage] бўйича такси ёрлиғи.
  final String? labelKey;

  final String id;
  final ActiveOrderKind kind;
  final ActiveOrderStage stage;

  /// Йўналиш — «Гурлан → Урганч».
  final String title;
  final String subtitle;

  /// Саралаш вақти — «энг яқин вақтдагиси» биринчи бўлиши учун.
  final DateTime sortAt;

  /// Такси сафари (кузатиш экранига ўтиш учун); бронда `null`.
  final ActiveTrip? trip;

  /// Ҳозир кетаётган сафар режалаштирилган брондан устун туради.
  int get priority => kind == ActiveOrderKind.intercity ? 1 : 0;
}

/// Бош саҳифадаги фаол буюртмаларни реал вақтда кузатади.
///
/// Манбалар: `trips` (маҳаллий), `trips` (маршрут), `intercity_bookings` ва (берилса) мижознинг
/// фаол кафе-ресторан буюртмалари (`orders`, эга 2026-11-29).
/// Ҳеч нарса топилмаса [orders] бўш — карточка бутунлай кўринмайди.
///
/// Эслатма: илгари бош саҳифа фаол буюртма топилса ДАРҲОЛ кузатиш
/// экранига ўтиб кетарди. Эга қарори бўйича у олиб ташланди — энди
/// фақат карточка кўринади, ўтиш фойдаланувчи босганда бўлади.
class ActiveOrdersController extends ChangeNotifier {
  ActiveOrdersController({
    required RidesRepository rides,
    IntercityBookingsRepository? intercity,
    WatchActiveRestaurantOrders? restaurantOrders,
  })  : _rides = rides,
        _intercity = intercity ?? IntercityBookingsRepository(),
        _watchRestaurant = restaurantOrders;

  final RidesRepository _rides;
  final IntercityBookingsRepository _intercity;
  final WatchActiveRestaurantOrders? _watchRestaurant;

  StreamSubscription<List<ActiveTrip>>? _localSub;
  StreamSubscription<List<ActiveTrip>>? _marshrutSub;
  StreamSubscription<List<IntercityBooking>>? _intercitySub;
  StreamSubscription<List<OrderModel>>? _restaurantSub;

  List<ActiveTrip> _local = const [];
  List<ActiveTrip> _marshrut = const [];
  List<IntercityBooking> _bookings = const [];
  List<OrderModel> _restaurant = const [];

  bool _disposed = false;
  String _phone = '';

  /// Ҳали биринчи маълумот келмаган — карточка ўрнида скелет.
  bool _loading = false;
  bool get loading => _loading;

  List<HomeActiveOrder> _orders = const [];

  /// Энг яқин вақтдагиси биринчи.
  List<HomeActiveOrder> get orders => _orders;

  /// Карточкада кўрсатиладиган буюртма; йўқ бўлса `null`.
  HomeActiveOrder? get primary => _orders.isEmpty ? null : _orders.first;

  /// «+1» белгиси учун — қолганлари сони.
  int get extraCount => _orders.isEmpty ? 0 : _orders.length - 1;

  /// Бош саҳифа кўринадими (эга 2026-12-19): `false` — тингловчилар ёпилади (охирги ҳолат карточкада қолади),
  /// `true` — БИР марта қайта уланади. Қаранг: `HomeLiveProbe`.
  bool _live = true;
  bool get live => _live;

  /// Обуналар сони (тест ва ўлчов учун).
  @visibleForTesting
  int get activeSubscriptions =>
      [_localSub, _marshrutSub, _intercitySub, _restaurantSub].where((s) => s != null).length;

  void setLive(bool live) {
    if (_disposed || live == _live) return;
    _live = live;
    if (!live) {
      _cancel();
    } else if (_phone.isNotEmpty) {
      _subscribe(_phone);
    }
  }

  /// Телефон ўзгарса (кириш/чиқиш) — обуналар қайта уланади.
  void bind(String phone) {
    final p = phone.trim();
    if (p == _phone) return;
    _phone = p;
    _cancel();
    _local = const [];
    _marshrut = const [];
    _bookings = const [];
    _restaurant = const [];
    if (p.isEmpty) {
      _loading = false;
      _recompute();
      return;
    }
    _loading = true;
    _notify();
    if (_live) _subscribe(p);
  }

  void _subscribe(String p) {
    _cancel();
    _localSub = _rides.watchActiveLocalTripsForUser(p).listen((v) {
      _local = v;
      _loading = false;
      _recompute();
    }, onError: (_) {
      _loading = false;
      _recompute();
    });

    _marshrutSub = _rides.watchActiveMarshrutTripsForUser(p).listen((v) {
      _marshrut = v;
      _loading = false;
      _recompute();
    }, onError: (_) {
      _loading = false;
      _recompute();
    });

    _intercitySub = _intercity.watchByUser(p).listen((v) {
      _bookings = v;
      _loading = false;
      _recompute();
    }, onError: (_) {
      _loading = false;
      _recompute();
    });

    // Ресторан буюртмалари `userPhone` да канон (998…) шаклда сақланади.
    final watchRestaurant = _watchRestaurant;
    if (watchRestaurant != null) {
      // Карточка — қўшимча: хато бўлса ресторан қатори йўқ, бошқалари ишлайди.
      try {
        _restaurantSub = watchRestaurant(canonicalPhoneId(p)).listen((v) {
          _restaurant = v;
          _recompute();
        }, onError: (Object e) {
          debugPrint('[ActiveOrders] restaurant stream failed: $e');
        });
      } catch (e) {
        debugPrint('[ActiveOrders] restaurant stream unavailable: $e');
      }
    }
  }

  static ActiveOrderStage _restaurantStage(String s) => switch (s) {
        RestaurantOrderStatus.placed => ActiveOrderStage.searching,
        RestaurantOrderStatus.arrived => ActiveOrderStage.arrived,
        _ => ActiveOrderStage.onWay,
      };

  static ActiveOrderStage _stageOf(ActiveTrip t) {
    if (t.status == 'searching' || t.status == 'pending') {
      return ActiveOrderStage.searching;
    }
    return t.hasArrived ? ActiveOrderStage.arrived : ActiveOrderStage.onWay;
  }

  static String _route(String from, String to) {
    final f = from.trim();
    final s = to.trim();
    if (f.isEmpty && s.isEmpty) return '';
    if (s.isEmpty) return f;
    if (f.isEmpty) return s;
    return '$f → $s';
  }

  void _recompute() {
    final out = <HomeActiveOrder>[];

    for (final t in _local) {
      out.add(HomeActiveOrder(
        id: t.id,
        kind: ActiveOrderKind.localTaxi,
        stage: _stageOf(t),
        title: _route(t.fromAddr, t.toAddr),
        sortAt: t.createdAt ?? DateTime.now(),
        trip: t,
      ));
    }
    for (final t in _marshrut) {
      out.add(HomeActiveOrder(
        id: t.id,
        kind: ActiveOrderKind.marshrut,
        stage: _stageOf(t),
        title: _route(
          t.pickupMfy.isNotEmpty ? t.pickupMfy : t.fromAddr,
          t.dropoffMfy.isNotEmpty ? t.dropoffMfy : t.toAddr,
        ),
        sortAt: t.createdAt ?? DateTime.now(),
        trip: t,
      ));
    }
    for (final b in _bookings) {
      // Моделнинг ўз рўйхати — статуслар иккита жойда такрорланмасин.
      if (!IntercityBookingStatus.active.contains(b.status)) continue;
      out.add(HomeActiveOrder(
        id: b.id,
        kind: ActiveOrderKind.intercity,
        stage: ActiveOrderStage.onWay,
        title: _route(b.fromCity, b.toCity),
        sortAt: b.createdAt,
      ));
    }
    for (final o in _restaurant) {
      // Манба аллақачон филтрлайди; бу ерда — иккинчи қулф (ҳолат жадвали ягона манба).
      if (!o.isRestaurant || !RestaurantOrderStatus.isActive(o.restaurantStatus)) continue;
      out.add(HomeActiveOrder(
        id: o.id,
        kind: ActiveOrderKind.restaurant,
        stage: _restaurantStage(o.restaurantStatus),
        title: o.restaurantName,
        sortAt: o.createdAt ?? DateTime.now(),
        labelKey: RestaurantOrderStatus.labelKey(o.restaurantStatus),
      ));
    }

    out.sort((a, b) {
      final byPriority = a.priority.compareTo(b.priority);
      if (byPriority != 0) return byPriority;
      // Энг яқин вақтдагиси — яъни энг янги ҳаракат.
      return b.sortAt.compareTo(a.sortAt);
    });

    _orders = List.unmodifiable(out);
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _cancel() {
    _localSub?.cancel();
    _marshrutSub?.cancel();
    _intercitySub?.cancel();
    _restaurantSub?.cancel();
    _localSub = null;
    _marshrutSub = null;
    _intercitySub = null;
    _restaurantSub = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _cancel();
    super.dispose();
  }
}
