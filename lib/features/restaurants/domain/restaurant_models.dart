// Кафе-ресторанлар — моделлар (D-REST-1…14, docs/kafe_restoran_taklifi_uz.md §11.4).
//
// Firestore ҳужжатларининг ЎҚИШ томони. Нарх, статус, 2 % — серверда
// (`functions/restaurant_orders.js`); бу ерда фақат кўрсатиш учун
// ҳисоблар (масофа, очиқ/ёпиқ, сават йиғиндиси). Пул — бутун сўм.

import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'dish_facts.dart';
import 'menu_category_names.dart';
import 'qty_tiers.dart';
import 'venue_type.dart';

/// `restaurantStatus` қийматлари — сервердаги жадвал билан бир хил.
abstract final class RestaurantOrderStatus {
  static const placed = 'placed';
  static const accepted = 'accepted';
  static const ready = 'ready';
  static const picked = 'picked';
  static const arrived = 'arrived';
  static const delivered = 'delivered';
  static const rejected = 'rejected';
  static const cancelled = 'cancelled';
  static const deliveryFailed = 'delivery_failed';

  /// Мижоз кузатув босқичлари (тартиб билан). Якуний салбий ҳолатлар
  /// босқич эмас — улар алоҳида кўрсатилади.
  static const steps = [placed, accepted, ready, picked, arrived, delivered];

  static bool isTerminal(String s) =>
      s == delivered || s == rejected || s == cancelled || s == deliveryFailed;

  static bool isFailed(String s) =>
      s == rejected || s == cancelled || s == deliveryFailed;

  /// Босқич индекси (0..5); якуний салбий ҳолатда — охирги етилган босқич
  /// номаълум, шунинг учун `-1`.
  static int stepIndex(String s) => steps.indexOf(s);

  /// Матн калити — 3 тилда (`restaurants_status_*`).
  static String labelKey(String s) => 'restaurants_status_$s';

  /// Мижоз учун ҳали тугамаган ҳолатлар — бош саҳифадаги «фаол буюртма» карточкаси (эга 2026-11-29).
  static const active = [placed, accepted, ready, picked, arrived];

  static bool isActive(String s) => active.contains(s);
}

/// Рад/бекор сабаби (эга 2026-11-29: «сабаблар код сифатида сақлансин, клиентда таржима қилинсин»).
/// Сервер `orders.rejectReasonCode` ёзади (functions/restaurant_orders.js `REJECT_REASON_CODES` + тизим
/// кодлари); `rejectReason` — фақат ихтиёрий изоҳ. Эски ҳужжатларда код йўқ: `timeout`,
/// `no_courier_after_return`, `delivery_failed:<сабаб>` `rejectReason`нинг ўзида код эди — шулар танилади,
/// қолган эски матн изоҳ сифатида кўрсатилади.
class RestaurantRejectReason {
  RestaurantRejectReason._();

  /// Ресторан рад этганда танлайдиган сабаблар (тартиб — UI'да).
  static const restaurantChoices = ['busy', 'out_of_stock', 'closing', 'no_delivery_area', 'other'];

  static const _systemCodes = {'customer_cancelled', 'admin_cancelled', 'timeout', 'no_courier_after_return', 'delivery_failed'};
  static const _failReasons = {'customer_absent', 'customer_refused', 'courier_problem'};

  /// Эски сервер `rejectReason`га ёзган стандарт матнлар (эски лотин) — код сифатида танилади.
  static const _legacyDefaults = {
    'Mijoz bekor qildi': 'customer_cancelled',
    'Restoran rad etdi': 'other',
    'Admin bekor qildi': 'admin_cancelled',
  };

  static bool _known(String code) => restaurantChoices.contains(code) || _systemCodes.contains(code);

  static bool _isLegacyCode(String r) =>
      r == 'timeout' || r == 'no_courier_after_return' || r.startsWith('delivery_failed:') || _legacyDefaults.containsKey(r);

  /// Код: аввал `rejectReasonCode`, бўлмаса эски `rejectReason` ичидаги код; номаълум — бўш.
  static String codeOf({required String code, required String reason}) {
    final c = code.trim();
    if (_known(c)) return c;
    final legacy = reason.trim();
    if (legacy == 'timeout' || legacy == 'no_courier_after_return') return legacy;
    if (legacy.startsWith('delivery_failed:')) return 'delivery_failed';
    return _legacyDefaults[legacy] ?? '';
  }

  /// Таржима калити (`restaurants_reject_code_*`) ёки `null`. `delivery_failed` — курьер сабаби
  /// маълум бўлса ўша калит (`restaurants_courier_fail_*`).
  static String? labelKey({required String code, required String reason}) {
    final c = codeOf(code: code, reason: reason);
    if (c.isEmpty) return null;
    if (c == 'delivery_failed') {
      final r = reason.trim();
      final part = r.startsWith('delivery_failed:') ? r.substring('delivery_failed:'.length) : '';
      return _failReasons.contains(part) ? 'restaurants_courier_fail_$part' : null;
    }
    return 'restaurants_reject_code_$c';
  }

  /// Одам ёзган изоҳ (таржима қилинмайди); код бўлган эски қийматлар — бўш.
  static String noteOf(String reason) {
    final r = reason.trim();
    return r.isEmpty || _isLegacyCode(r) ? '' : r;
  }

  /// Тайёр матн: `Сабаб: «изоҳ»` / `Сабаб` / `«изоҳ»` / бўш. [tr] — `context.tr`.
  static String text({required String code, required String reason, required String Function(String key) tr}) {
    final k = labelKey(code: code, reason: reason);
    final label = k == null ? '' : tr(k);
    final note = noteOf(reason);
    if (label.isNotEmpty && note.isNotEmpty) return '$label: «$note»';
    if (label.isNotEmpty) return label;
    return note.isEmpty ? '' : '«$note»';
  }
}

DateTime? _ts(dynamic v) {
  if (v is Timestamp) return v.toDate();
  if (v is DateTime) return v;
  if (v is String && v.isNotEmpty) return DateTime.tryParse(v);
  return null;
}

int _int(dynamic v, [int def = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return def;
}

double? _dbl(dynamic v) => v is num ? v.toDouble() : null;

String _str(dynamic v) => v is String ? v : '';

/// Икки нуқта орасидаги тўғри чизиқ (метр) — серверники билан бир хил.
int haversineMeters(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1);
  final dLng = rad(lng2 - lng1);
  final a = math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLng / 2), 2);
  return (2 * r * math.asin(math.sqrt(a))).round();
}

/// `restaurants.delivery.ownFee` — ўз курьери нархи (серверда ҳам шу формула).
class RestaurantOwnFee {
  const RestaurantOwnFee({
    this.type = 'fixed',
    this.fixed = 0,
    this.base = 0,
    this.perKm = 0,
    this.freeAbove,
    this.maxKm,
  });

  final String type;
  final int fixed;
  final int base;
  final int perKm;
  final int? freeAbove;
  final int? maxKm;

  factory RestaurantOwnFee.fromMap(Map<String, dynamic>? m) {
    if (m == null) return const RestaurantOwnFee();
    return RestaurantOwnFee(
      type: _str(m['type']) == 'distance' ? 'distance' : 'fixed',
      fixed: _int(m['fixed']),
      base: _int(m['base']),
      perKm: _int(m['perKm']),
      freeAbove: m['freeAbove'] is num ? _int(m['freeAbove']) : null,
      maxKm: m['maxKm'] is num ? _int(m['maxKm']) : null,
    );
  }

  Map<String, dynamic> toMap() => {
        'type': type,
        'fixed': fixed,
        'base': base,
        'perKm': perKm,
        'freeAbove': freeAbove,
        'maxKm': maxKm,
      };

  /// Кўрсатиш учун тахмин; `null` — чегарадан узоқ. Ҳал қилувчи — сервер.
  int? feeFor({required int distanceMeters, required int itemsTotal}) {
    final m = math.max(0, distanceMeters);
    if (maxKm != null && m > maxKm! * 1000) return null;
    if (freeAbove != null && itemsTotal >= freeAbove!) return 0;
    if (type == 'distance') {
      final extra = math.max(0, m - 1000);
      return base + ((extra * perKm + 500) ~/ 1000);
    }
    return fixed;
  }
}

class RestaurantDelivery {
  const RestaurantDelivery({
    this.mode = 'none',
    this.pickup = false,
    this.ownFee = const RestaurantOwnFee(),
  });

  /// `ava_courier` · `own_courier` · `none`.
  final String mode;
  final bool pickup;
  final RestaurantOwnFee ownFee;

  bool get hasDelivery => mode == 'ava_courier' || mode == 'own_courier';
  bool get isAvaCourier => mode == 'ava_courier';
  bool get isOwnCourier => mode == 'own_courier';

  factory RestaurantDelivery.fromMap(Map<String, dynamic>? m) {
    if (m == null) return const RestaurantDelivery();
    final mode = _str(m['mode']);
    return RestaurantDelivery(
      mode: const ['ava_courier', 'own_courier'].contains(mode) ? mode : 'none',
      pickup: m['pickup'] == true,
      ownFee: RestaurantOwnFee.fromMap(
        m['ownFee'] is Map ? Map<String, dynamic>.from(m['ownFee'] as Map) : null,
      ),
    );
  }

  Map<String, dynamic> toMap() =>
      {'mode': mode, 'pickup': pickup, 'ownFee': ownFee.toMap()};
}

class RestaurantPaymentOptions {
  const RestaurantPaymentOptions({this.prepay = true, this.cash = true});

  final bool prepay;
  final bool cash;

  factory RestaurantPaymentOptions.fromMap(Map<String, dynamic>? m) {
    if (m == null) return const RestaurantPaymentOptions();
    return RestaurantPaymentOptions(
      prepay: m['prepay'] != false,
      cash: m['cash'] != false,
    );
  }
}

/// Иш вақти `HH:mm` — `open == close` ёки йўқ → доим очиқ.
class OpeningHours {
  const OpeningHours({required this.open, required this.close});

  final String open;
  final String close;

  static int? _min(String s) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(s.trim());
    if (m == null) return null;
    final h = int.parse(m.group(1)!);
    final mi = int.parse(m.group(2)!);
    if (h > 23 || mi > 59) return null;
    return h * 60 + mi;
  }

  static OpeningHours? fromMap(Map<String, dynamic>? m) {
    if (m == null) return null;
    final o = _str(m['open']);
    final c = _str(m['close']);
    if (_min(o) == null || _min(c) == null) return null;
    return OpeningHours(open: o, close: c);
  }

  /// Ярим тундан ўтадиган оралиқ (`20:00–02:00`) ҳам қўлланади.
  bool isOpenAt(DateTime at) {
    final o = _min(open);
    final c = _min(close);
    if (o == null || c == null || o == c) return true;
    final n = at.hour * 60 + at.minute;
    return o < c ? (n >= o && n < c) : (n >= o || n < c);
  }

  String get label => '$open–$close';
}

/// `restaurants/{id}` — оммавий қисми.
class Restaurant {
  const Restaurant({
    required this.id,
    required this.name,
    this.description = '',
    this.cuisineTags = const [],
    this.address = '',
    this.contactPhone = '',
    this.lat,
    this.lng,
    this.logoUrl = '',
    this.coverUrl = '',
    this.announcement = '',
    this.openingHours,
    this.prepTimeMin = 20,
    this.minOrderAmount = 0,
    this.delivery = const RestaurantDelivery(),
    this.payment = const RestaurantPaymentOptions(),
    this.pausedUntil,
    this.status = 'applied',
    this.legalType = 'individual',
    this.venueType = '',
    this.ownerUid = '',
    this.ratingAvg = 0,
    this.ratingCount = 0,
    this.maxQtyPerItem = defaultMaxQtyPerItem,
    this.acceptsPreorder = false,
    this.acceptsBookings = false,
    this.bookingSeats = 0,
    this.bookingNote = '',
    this.bookingsDisabled = false,
    this.isDemo = false,
    this.createdAt,
  });

  /// Яратилган вақт (`restaurantRegister` `createdAt`); эски/намуна ҳужжатда бўлмаслиги мумкин — `null`.
  final DateTime? createdAt;

  /// Намуна ресторан (`isDemo`, сервер ёзади): буюртма серверда блокланади (`RESTAURANT_DEMO`), масофадан қатъи назар
  /// кўрсатилади, биринчи 3 та ҳақиқий субъектдан кейин сервер ўчиради (`restaurantDemoCleanup`).
  final bool isDemo;

  /// Олдиндан буюртма оладими (S4b). Эга белгилайди; вақт чегаралари серверда.
  final bool acceptsPreorder;

  /// Стол бронь оладими (S5, D-REST-23): эга белгилайди; бир слотдаги ўринлар сони [bookingSeats] (стол харитаси
  /// йўқ), закалат матни [bookingNote] (эркин). [bookingsDisabled] — бекор қилиш лимитидан сервер ўчирган
  /// (`bookingsDisabledReason == cancel_limit`): эга ўзи қайта ёқа олмайди, админ тиклайди.
  final bool acceptsBookings;
  final int bookingSeats;
  final String bookingNote;
  final bool bookingsDisabled;

  /// Бир таомдан энг кўп миқдор (D-REST-26). Майдон йўқ эски ресторанлар учун
  /// — `functions/restaurant_orders.js` даги `DEFAULT_MAX_QTY` нусхаси;
  /// ҳақиқий чегарани сервер текширади, бу фақат «+» тугмасини ўчириш учун.
  static const defaultMaxQtyPerItem = 50;

  /// Платформа шипи (сервер `MAX_QTY_CEILING` ва `firestore.rules` билан бир хил).
  static const maxQtyPerItemCeiling = 500;

  final String id;
  final String name;
  final String description;
  final List<String> cuisineTags;
  final String address;
  final String contactPhone;
  final double? lat;
  final double? lng;
  final String logoUrl;
  final String coverUrl;
  final String announcement;
  final OpeningHours? openingHours;
  final int prepTimeMin;
  final int minOrderAmount;
  final RestaurantDelivery delivery;
  final RestaurantPaymentOptions payment;
  final DateTime? pausedUntil;

  /// `applied` · `approved` · `rejected` · `suspended` · `closed` (server-only).
  final String status;

  /// `individual` (уй ошпази) · `yatt` · `llc`.
  final String legalType;

  /// Муассаса тури (D-REST-41): `home` · `cafe` · `restaurant` · `chaikhana`; ЭСКИ ҳужжатда йўқ — бўш (ёрлиқ йўқ).
  final String venueType;
  final String ownerUid;
  final double ratingAvg;
  final int ratingCount;

  /// Эга белгилайди (1…[maxQtyPerItemCeiling]); сават ва сервер шунга қарайди.
  final int maxQtyPerItem;

  /// Намунада масофа шу чегарадан ошса кўрсатилмайди ([RestaurantsRepository.nearbyRadiusKm] билан бир хил).
  static const demoDistanceShowKm = 20.0;

  bool get isApproved => status == 'approved';
  bool get isHomeCook => legalType == 'individual';
  bool get hasLocation => lat != null && lng != null;

  bool isPausedAt(DateTime at) =>
      pausedUntil != null && pausedUntil!.isAfter(at);

  bool isOpenAt(DateTime at) =>
      !isPausedAt(at) && (openingHours?.isOpenAt(at) ?? true);

  bool get isOpenNow => isOpenAt(DateTime.now());

  /// Мижоз ҳозир таом қўшиб буюртма бера оладими. ЯГОНА қоида — меню, таом варағи ва сават шунга қарайди
  /// (аввал бу шарт икки жойда алоҳида ёзилган эди). Намуна ресторан ([isDemo]) ҳеч қачон: сервер барибир
  /// `RESTAURANT_DEMO` билан рад этади, шунинг учун мижозга «+» кўрсатилмайди. Ёпиқ ресторан — фақат
  /// олдиндан буюртма ([acceptsPreorder]) бўлса (S4b).
  bool get canTakeOrdersNow => !isDemo && (isOpenNow || acceptsPreorder);

  /// Фойдаланувчидан масофа (км); координата йўқ бўлса `null`.
  double? distanceKmFrom(double? userLat, double? userLng) {
    if (userLat == null || userLng == null || !hasLocation) return null;
    final km = haversineMeters(userLat, userLng, lat!, lng!) / 1000;
    // Намуна бошқа туманда бўлиши мумкин: «~950 км» деб алдамаслик учун масофа кўрсатилмайди.
    if (isDemo && km > demoDistanceShowKm) return null;
    return km;
  }

  factory Restaurant.fromMap(String id, Map<String, dynamic> d) {
    return Restaurant(
      id: id,
      name: _str(d['name']),
      description: _str(d['description']),
      cuisineTags: (d['cuisineTags'] as List?)?.whereType<String>().toList() ?? const [],
      address: _str(d['address']),
      contactPhone: _str(d['contactPhone']),
      lat: _dbl(d['lat']),
      lng: _dbl(d['lng']),
      logoUrl: _str(d['logoUrl']),
      coverUrl: _str(d['coverUrl']),
      announcement: _str(d['announcement']),
      openingHours: OpeningHours.fromMap(
        d['openingHours'] is Map ? Map<String, dynamic>.from(d['openingHours'] as Map) : null,
      ),
      prepTimeMin: _int(d['prepTimeMin'], 20),
      minOrderAmount: _int(d['minOrderAmount']),
      delivery: RestaurantDelivery.fromMap(
        d['delivery'] is Map ? Map<String, dynamic>.from(d['delivery'] as Map) : null,
      ),
      payment: RestaurantPaymentOptions.fromMap(
        d['payment'] is Map ? Map<String, dynamic>.from(d['payment'] as Map) : null,
      ),
      pausedUntil: _ts(d['pausedUntil']),
      status: _str(d['status']),
      legalType: _str(d['legalType']).isEmpty ? 'individual' : _str(d['legalType']),
      venueType: VenueType.parse(d['venueType']),
      ownerUid: _str(d['ownerUid']),
      ratingAvg: _dbl(d['ratingAvg']) ?? 0,
      ratingCount: _int(d['ratingCount']),
      maxQtyPerItem: _qtyLimit(d['maxQtyPerItem']),
      acceptsPreorder: d['acceptsPreorder'] == true,
      acceptsBookings: d['acceptsBookings'] == true,
      bookingSeats: _bookingSeats(d['bookingSeats']),
      bookingNote: _str(d['bookingNote']),
      bookingsDisabled: d['bookingsDisabledReason'] == 'cancel_limit',
      isDemo: d['isDemo'] == true,
      createdAt: _ts(d['createdAt']),
    );
  }

  /// Ўринлар сони: бутун 1…500, акс ҳолда 0 (созланмаган — бронь қабул қилинмайди).
  static int _bookingSeats(Object? v) {
    if (v is! num || v != v.truncate()) return 0;
    final n = v.toInt();
    return n >= 1 && n <= 500 ? n : 0;
  }

  /// Бузилган/чегарадан ташқари қиймат → default (сервер `intOr` билан бир хил).
  static int _qtyLimit(Object? v) {
    if (v is! num || v != v.truncate()) return defaultMaxQtyPerItem;
    final n = v.toInt();
    return n >= 1 && n <= maxQtyPerItemCeiling ? n : defaultMaxQtyPerItem;
  }

  factory Restaurant.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) =>
      Restaurant.fromMap(doc.id, doc.data() ?? const {});
}

class MenuCategory {
  const MenuCategory({required this.id, required this.name, this.sort = 0});

  final String id;
  final String name;
  final int sort;

  /// Мижоз/эга тилида кўрсатиладиган ном ([lang]: `uz_Cyrl`/`uz_Latn`/`ru`).
  /// Сақланган `name` ўзгармайди.
  String displayName(String lang) => MenuCategoryNames.display(name, lang);

  factory MenuCategory.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    return MenuCategory(id: doc.id, name: _str(d['name']), sort: _int(d['sort']));
  }
}

class MenuItem {
  const MenuItem({
    required this.id,
    required this.name,
    required this.price,
    this.description = '',
    this.photoUrl = '',
    this.categoryId = '',
    this.sort = 0,
    this.available = true,
    this.stopUntil,
    this.facts = DishFacts.empty,
    this.qtyTiers = const [],
    this.preorderable = false,
    this.preorderLeadDays = 0,
  });

  final String id;
  final String name;
  final String description;
  final String photoUrl;

  /// «Олдиндан буюртмага» (эга 2026-11-27): торт, бутун қўй каби таом — [preorderLeadDays] кун олдин буюртма қилинади.
  final bool preorderable;

  /// 0..14; фақат [preorderable] бўлса маъноли (бузилган қиймат — чегарага).
  final int preorderLeadDays;

  /// Миқдорга чегирма поғоналари (D-REST-25), ТЎҒРИ префикс ([QtyTiers.sanitize]). Ресторан берган чегирма;
  /// ҳақиқий нарх серверда ҳисобланади.
  final List<QtyTier> qtyTiers;

  /// [qty] дона учун бир дона нархи (поғона қўлланса — арзонроқ).
  int unitPriceAt(int qty) => QtyTiers.unitPriceFor(price, qtyTiers, qty).unitPrice;

  /// Сотувчи киритган ихтиёрий фактлар (порция, КБЖУ, кухна, теглар).
  final DishFacts facts;

  /// Бир кишилик порция нархи, бутун сўм юқорига яхлитланади (`ceil`); порция
  /// сони йўқ бўлса `null` — «Арзон» бўлимга кирмайди.
  int? get pricePerPerson => facts.pricePerPerson(price);

  /// Бутун сўм. Буюртма нархи барибир серверда менюдан қайта ҳисобланади.
  final int price;
  final String categoryId;
  final int sort;
  final bool available;
  final DateTime? stopUntil;

  bool isAvailableAt(DateTime at) =>
      available && (stopUntil == null || !stopUntil!.isAfter(at));

  bool get isAvailable => isAvailableAt(DateTime.now());

  factory MenuItem.fromMap(String id, Map<String, dynamic> d) => MenuItem(
        id: id,
        name: _str(d['name']),
        description: _str(d['description']),
        photoUrl: _str(d['photoUrl']),
        price: _int(d['price']),
        qtyTiers: QtyTiers.sanitize(_int(d['price']), d['qtyTiers']),
        categoryId: _str(d['categoryId']),
        sort: _int(d['sort']),
        available: d['available'] != false,
        stopUntil: _ts(d['stopUntil']),
        facts: DishFacts.fromMap(d),
        preorderable: d['preorderable'] == true,
        preorderLeadDays: d['preorderable'] == true ? _int(d['preorderLeadDays']).clamp(0, 14) : 0,
      );

  factory MenuItem.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) =>
      MenuItem.fromMap(doc.id, doc.data() ?? const {});
}

class CartLine {
  const CartLine({required this.item, required this.qty, this.note = ''});

  final MenuItem item;
  final int qty;

  /// Мижознинг шу таомга алоҳида изоҳи («пиёзсиз»); бўш бўлса юборилмайди. Нархга таъсир қилмайди.
  final String note;

  /// Бир дона нархи [qty] да (миқдорга чегирма поғонаси қўлланган бўлиши мумкин).
  int get unitPrice => item.unitPriceAt(qty);

  int get lineTotal => unitPrice * qty;

  /// Рўйхат нархига нисбатан чегирма (сўм); поғона қўлланмаса 0.
  int get discount => item.price * qty - lineTotal;
}

/// Сават — БИТТА ресторандан (Meituan/Ele.me қоидаси, §12.4). Бошқа
/// ресторандан қўшилса [add] `false` қайтаради — UI «тозалаймизми?» сўрайди.
class RestaurantCart extends ChangeNotifier {
  RestaurantCart();

  /// Илова бўйлаб битта сават — экранлар орасида сақланади.
  static final RestaurantCart instance = RestaurantCart();

  /// Ресторан майдони йўқ ёки сават ресторансиз текширилганда — default
  /// (`Restaurant.defaultMaxQtyPerItem`); ҳақиқий чегара — `restaurant.maxQtyPerItem`.
  static const maxQty = Restaurant.defaultMaxQtyPerItem;

  String? _restaurantId;
  String _restaurantName = '';
  final Map<String, CartLine> _lines = {};

  String? get restaurantId => _restaurantId;
  String get restaurantName => _restaurantName;
  bool get isEmpty => _lines.isEmpty;
  bool get isNotEmpty => _lines.isNotEmpty;

  List<CartLine> get lines => List.unmodifiable(_lines.values);

  int get count => _lines.values.fold(0, (s, l) => s + l.qty);
  int get itemsTotal => _lines.values.fold(0, (s, l) => s + l.lineTotal);

  /// Миқдорга чегирма жами (сўм) — сават экранида кўрсатилади; ҳақиқий сумма серверда.
  int get qtyDiscountTotal => _lines.values.fold(0, (s, l) => s + l.discount);

  int qtyOf(String itemId) => _lines[itemId]?.qty ?? 0;

  /// Категория бўйича саватдаги таомлар сони (чап устун badge'и).
  int countInCategory(String categoryId) => _lines.values
      .where((l) => l.item.categoryId == categoryId)
      .fold(0, (s, l) => s + l.qty);

  bool belongsTo(String restaurantId) =>
      _restaurantId == null || _restaurantId == restaurantId;

  /// Қўшиш. Бошқа ресторан савати бўлса — ҳеч нарса қилмай `false`.
  bool add(MenuItem item, {required Restaurant restaurant}) {
    if (!belongsTo(restaurant.id)) return false;
    _restaurantId = restaurant.id;
    _restaurantName = restaurant.name;
    final cur = _lines[item.id]?.qty ?? 0;
    if (cur >= restaurant.maxQtyPerItem) return true;
    _lines[item.id] = CartLine(item: item, qty: cur + 1, note: _lines[item.id]?.note ?? '');
    notifyListeners();
    return true;
  }

  /// Таом изоҳининг энг узун ҳажми. Серверда `MAX_ITEM_NOTE` (мослик тест билан қулфланган).
  static const maxItemNote = 100;

  String noteOf(String itemId) => _lines[itemId]?.note ?? '';

  /// Саватдаги таомга изоҳ. Саватда йўқ таомга изоҳ ёзилмайди (қатор ўчса, изоҳ ҳам кетади).
  void setNote(String itemId, String note) {
    final cur = _lines[itemId];
    if (cur == null) return;
    var next = note.trim();
    if (next.length > maxItemNote) next = next.substring(0, maxItemNote);
    if (next == cur.note) return;
    _lines[itemId] = CartLine(item: cur.item, qty: cur.qty, note: next);
    notifyListeners();
  }

  /// «+» тугмаси ёниқми: [qtyOf] ресторан чегарасидан кам.
  bool canAddMore(String itemId, Restaurant restaurant) =>
      qtyOf(itemId) < restaurant.maxQtyPerItem;

  void decrement(String itemId) {
    final cur = _lines[itemId];
    if (cur == null) return;
    if (cur.qty <= 1) {
      _lines.remove(itemId);
    } else {
      _lines[itemId] = CartLine(item: cur.item, qty: cur.qty - 1, note: cur.note);
    }
    if (_lines.isEmpty) _restaurantId = null;
    notifyListeners();
  }

  void remove(String itemId) {
    if (_lines.remove(itemId) == null) return;
    if (_lines.isEmpty) _restaurantId = null;
    notifyListeners();
  }

  void clear() {
    if (_lines.isEmpty && _restaurantId == null) return;
    _lines.clear();
    _restaurantId = null;
    _restaurantName = '';
    notifyListeners();
  }

  /// Бошқа ресторанга ўтиш: тозалаб, янгисини қўшиш.
  void replaceWith(MenuItem item, {required Restaurant restaurant}) {
    _lines.clear();
    _restaurantId = null;
    add(item, restaurant: restaurant);
  }

  /// `placeRestaurantOrder` учун `items`.
  List<Map<String, dynamic>> toOrderItems() => [
        for (final l in _lines.values) {'itemId': l.item.id, 'qty': l.qty, if (l.note.isNotEmpty) 'note': l.note},
      ];
}

/// Сервер хато коди → матн калити (25-қоида: кодлар серверда, матн клиентда).
String restaurantsErrorKey(String code) =>
    'restaurants_err_${code.isEmpty ? 'generic' : code}';
