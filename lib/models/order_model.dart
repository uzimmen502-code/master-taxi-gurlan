import 'package:cloud_firestore/cloud_firestore.dart';

/// `orders` collection — non/ovqat buyurtmasi.
class OrderModel {
  final String id;
  final String type; // bread | platform | restaurant (эски: food)
  final int total;
  final String status; // legacy
  final List<OrderItem> items;
  final String address;
  final String deliveryTime;
  final String rejectReason;

  /// Рад/бекор сабаби КОДИ (ресторан буюртмаси, эга 2026-11-29; сервер ёзади). Эски ҳужжатда йўқ — бўш.
  /// Матн — `RestaurantRejectReason.text` (3 тилда); [rejectReason] — фақат изоҳ.
  final String rejectReasonCode;
  final DateTime? createdAt;

  final String userName;
  final String userPhone;

  /// Супермаркет совғаси (сервер 5eb77906 `order.gift{recipientName, recipientPhone, message, hidePrice}`):
  /// курьер қабул қилувчига қўнғироқ қилади, нарх кўрсатилмайди. Етказилгандан 7 кун кейин сервер тозалайди —
  /// унда бўш (эски буюртмалар ҳам).
  final String giftRecipientName;
  final String giftRecipientPhone;
  final bool giftHidePrice;

  bool get isGift => giftRecipientPhone.isNotEmpty;

  /// Курьер кимга қўнғироқ қилади: совға — қабул қилувчи, акс ҳолда буюртмачи.
  String get courierCallPhone => isGift ? giftRecipientPhone : userPhone;

  /// «Гуруч — деҳқондан» (сервер, эга 2026-11-29 `order.smPickups[{label, address, lat, lng}]`): курьер гуручни
  /// деҳқон(лар) манзилидан олади (шартнома мажбурияти 2); битта буюртмада бир нечта деҳқон бўлиши мумкин.
  /// Бўш — оддий буюртма (AVA нуқтасидан).
  final List<OrderPickup> pickups;

  bool get hasPickup => pickups.isNotEmpty;
  OrderPickup? get firstPickup => pickups.isEmpty ? null : pickups.first;
  bool get hasPickupCoordinates => firstPickup?.hasCoordinates ?? false;
  final String? mfy;
  final double? lat;
  final double? lng;

  final int balanceApplied;

  /// AVA бонуси (рағбат, эга 2026-11-02) — AVA дўкони буюртмасида; `total` ундан КЕЙИНГИ (нетто) сумма.
  final int incentiveApplied;
  final int cashDue;
  final int cashPaid;

  /// «Олиб келганда тўлаш» (эга 2026-12-08, AVA Супермаркет / FOOD City): сервер `payOnDelivery: true` ёзади —
  /// ҳамёндан ечилмаган, курьер [cashDue]ни фақат нақд/карта олади. Эски ҳужжатда йўқ — false.
  final bool payOnDelivery;

  final List<Map<String, dynamic>> extras;

  /// Нон: туз/хамирта (мижоз савати билан бир хил чек).
  final int saltYeastCost;
  final bool cartHadYopishBread;

  /// Post-paid pipeline (Phase 1+).
  final String fulfillmentStatus;
  final String paymentStatus;
  final String fulfillmentMode;
  final String? courierId;
  final String? routeId;
  final String paymentMethod;
  final int paidAmount;
  final bool customerConfirmed;

  /// Кафе-ресторан буюртмаси (`type: 'restaurant'`, restaurant_orders.js).
  /// Ҳолат — `restaurantStatus` (ягона жадвал); `status`/`fulfillmentStatus`
  /// ундан ҳосил қилинган (эски экранлар учун).
  final String restaurantId;
  final String restaurantName;
  final String restaurantStatus;

  /// Ресторан жойлашуви — курьернинг биринчи бекати (буюртмага snapshot).
  final String restaurantAddress;
  final double? restaurantLat;
  final double? restaurantLng;
  final int itemsTotal;

  /// «Менинг бизнесим» маҳсулот буюртмаси (`type: 'business'`, business_orders.js, 2026-11-03): ҳолат —
  /// `businessStatus` (ягона жадвал `business_order_states.js`); `status`/`fulfillmentStatus` — кўзгу.
  /// Тўлиқ кўриниш — `features/business_orders` (бу ерда фақат рўйхат ва курьер маршрути учун).
  final String businessStatus;
  final String businessName;

  /// ФАҚАТ ЭСКИ буюртмалар: қадоқлаш ҳақи олиб ташланган (D-REST-28), янги буюртмада 0.
  /// Эски ҳужжатларнинг жами суммаси тўғри кўриниши учун ўқилади — тўғридан-тўғри эмас,
  /// [foodAmount] орқали.
  final int packagingTotal;

  /// Миқдорга чегирма жами (D-REST-25): `itemsTotal` ШУ чегирмадан кейинги сумма; йўқ ҳужжатда — 0.
  final int qtyDiscountTotal;
  final int deliveryFee;

  /// Таом пули (мижоз ресторанга тўлайдиган / курьер выкуп қиладиган сумма) = таом + эски
  /// қадоқлаш. Ягона ҳисоб (7-қоида); сервердаги `foodAmountOf` билан бир хил.
  int get foodAmount => itemsTotal + packagingTotal;

  /// `ava_courier` · `own_courier` · `pickup`.
  final String deliveryMode;

  /// `prepay` · `cash_buyout` · `cash_to_restaurant`.
  final String foodPaymentMethod;

  /// `cash` · `wallet` · `none`.
  final String deliveryPaymentMethod;

  /// Олдиндан тўлов реквизити snapshot'и (`cardNumber`, `cardHolder`, `qrImageUrl`).
  final Map<String, dynamic>? restaurantPayment;
  final int prepTimeMin;
  final String note;
  final DateTime? acceptDeadlineAt;
  final int utensils;

  /// AVA ҳақи (2 %): `avaFee.amount` / `charged` / `refunded` — ҳисобот учун.
  final int avaFeeAmount;
  final bool avaFeeCharged;
  final bool avaFeeRefunded;

  /// Мижоз қўйган таом баҳолари: `itemId → 1..5`. Фақат сервер ёзади
  /// (`submitDishRatings`); эски буюртмаларда йўқ — бўш харита.
  final Map<String, int> dishRatings;

  /// Олдиндан буюртманинг бажарилиш вақти (S4b); оддий буюртмада `null`.
  final DateTime? scheduledFor;

  /// Буюртмани олган курьернинг исми (S6): мижоз ва ресторан эгаси кимни кутишини билади. Йўқ бўлиши мумкин.
  final String courierName;

  bool get isPreorder => scheduledFor != null;

  /// Мижоз тасдиғи кутилаётган қадам (`awaitingCustomerConfirm.step`, фақат сервер ёзади); йўқ — бўш.
  final String awaitingConfirmStep;

  /// «Етказилмади» (эга, 2026-10-31): курьер белгилаган сабаб (`awaitingCustomerConfirm.failReason`).
  final String deliveryFailedReason;

  /// «Етказилмади»: шу вақтгача мижоз жавоб беради, кейин ресторан ҳал қилади
  /// (`awaitingCustomerConfirm.escalateAt`).
  final DateTime? deliveryFailedDeadline;

  /// «Етказилмади»: мижоз жавоб бермади, қарор ресторанга ўтди (`deliveryFailedEscalatedAt`).
  final bool deliveryFailedEscalated;

  /// Курьер «етказиб бўлмади» деди — мижоз ёки ресторан қарорини кутяпти.
  bool get isDeliveryFailedPending =>
      isRestaurant &&
      awaitingConfirmStep == 'delivery_failed' &&
      (restaurantStatus == 'picked' || restaurantStatus == 'arrived');

  /// Топшириш (эга, 2026-10-31): курьер бошлаган топшириш (`handover.status == 'pending'`).
  final String handoverStatus;

  /// `courier` — бошқа курьерга, `seller` — ресторанга қайтариш.
  final String handoverTarget;
  final DateTime? handoverExpiresAt;

  /// Ресторанга қайтарилган / қўйиб юборилган буюртмага янги курьер қидириш муддати.
  final DateTime? returnSearchUntil;

  /// «Етказилмади» белгисининг модули (`awaitingCustomerConfirm.module`): нон/бозорда order,
  /// ресторанда бўш (эски белги шакли).
  final String deliveryFailedModule;

  /// Нон/бозор буюртмаси (эга, 2026-10-31): курьер «етказиб бўлмади» деди — мижоз ёки сотувчи
  /// қарорини кутяпти. Қоида серверда (delivery_failed.js), бу — фақат кўрсатиш.
  bool get isOrderDeliveryFailedPending =>
      !isRestaurant &&
      awaitingConfirmStep == 'delivery_failed' &&
      deliveryFailedModule == 'order' &&
      status == 'in_delivery' &&
      (effectiveFulfillment == 'courier_picked' || effectiveFulfillment == 'arrived');

  /// Нон/бозор буюртмаси «етказилмади» деб ёпилган (`fulfillmentStatus: delivery_failed`).
  bool get isOrderDeliveryFailedFinal => !isRestaurant && effectiveFulfillment == 'delivery_failed';

  /// Курьер «етказиб бўлмади» юбора оладими (нон/бозор): йўлда ёки етиб келган, кутиш йўқ.
  bool get courierCanReportOrderFailed =>
      !isRestaurant &&
      status == 'in_delivery' &&
      (effectiveFulfillment == 'courier_picked' || effectiveFulfillment == 'arrived') &&
      paymentStatus != 'payment_pending_confirm' &&
      !isOrderDeliveryFailedPending;

  bool get isHandoverPending => isRestaurant && handoverStatus == 'pending';

  /// Ресторан кодни киритиши керак (курьер буюртмани қайтармоқда).
  bool get isReturnToSellerPending => isHandoverPending && handoverTarget == 'seller';

  /// Ресторан (ёки админ) «етказилмади» бўйича қарор қила оладими: мижоз муддати ўтган ёки
  /// сервер эскалация қилган. Қоида серверда (`restaurantResolveDeliveryFailed`), бу — фақат кўрсатиш.
  bool deliveryFailedDecisionOpen(DateTime now) {
    if (!isDeliveryFailedPending) return false;
    if (deliveryFailedEscalated) return true;
    final d = deliveryFailedDeadline;
    return d != null && !now.isBefore(d);
  }

  /// Ресторан буюртмаси етказилган вақт (`deliveredAt`, эскиларда `statusUpdatedAt`) — баҳолаш
  /// муддати шундан ҳисобланади.
  final DateTime? deliveredAt;

  /// Тур ичидаги кичик тур (subtype): «AVA Супермаркет» — 	ype: 'platform', subtype: 'supermarket'${nl}  /// (supermarket.js, эга 2026-11-20). Эски ҳужжатларда йўқ — бўш.
  final String subtype;

  /// «AVA Супермаркет» буюртмаси (`type 'platform'` + `subtype 'supermarket'`).
  bool get isSupermarket => type == 'platform' && subtype == 'supermarket';

  /// Топшириш коди талаб қилинади (эга 2026-12-03, сервер `smDeliveryCodeRequired`); эски буюртмада — йўқ.
  final bool smDeliveryCodeRequired;

  /// «Олиб келганда тўлаш»да курьер ихтиёрий кодни тасдиқлаган (сервер `smDeliveryCodeVerifiedAt`, эга 2026-12-08).
  final bool smDeliveryCodeVerified;

  /// Ҳамкор олиш нуқталари сони (эга 2026-12-03: нуқталар `private/sm_pickups`да — харидор кўрмайди).
  final int smPickupCount;

  /// Тортиш/етишмовчиликдан ҳамёнга қайтган жами (сервер `smRefundedTotal`).
  final int smRefundedTotal;

  /// Ҳамкор бўлаклари (сервер `smParts[{partnerKey, label, productIds[], ready, pickupMissing}]`) — курьерга «ким нимани
  /// беради» рўйхати учун (эга 2026-12-03 аудит). Эски буюртмада — бўш.
  final List<Map<String, dynamic>> smParts;

  const OrderModel({
    required this.id,
    required this.type,
    this.subtype = '',
    this.smDeliveryCodeRequired = false,
    this.smDeliveryCodeVerified = false,
    this.smPickupCount = 0,
    this.smParts = const [],
    this.smRefundedTotal = 0,
    required this.total,
    required this.status,
    required this.items,
    this.address = '',
    this.deliveryTime = '',
    this.rejectReason = '',
    this.rejectReasonCode = '',
    this.createdAt,
    this.userName = '',
    this.userPhone = '',
    this.giftRecipientName = '',
    this.giftRecipientPhone = '',
    this.giftHidePrice = false,
    this.pickups = const [],
    this.mfy,
    this.lat,
    this.lng,
    this.balanceApplied = 0,
    this.incentiveApplied = 0,
    this.cashDue = 0,
    this.payOnDelivery = false,
    this.cashPaid = 0,
    this.extras = const [],
    this.saltYeastCost = 0,
    this.cartHadYopishBread = false,
    this.fulfillmentStatus = '',
    this.paymentStatus = '',
    this.fulfillmentMode = 'delivery',
    this.courierId,
    this.routeId,
    this.paymentMethod = '',
    this.paidAmount = 0,
    this.customerConfirmed = false,
    this.restaurantId = '',
    this.restaurantName = '',
    this.restaurantStatus = '',
    this.restaurantAddress = '',
    this.restaurantLat,
    this.restaurantLng,
    this.itemsTotal = 0,
    this.businessStatus = '',
    this.businessName = '',
    this.packagingTotal = 0,
    this.qtyDiscountTotal = 0,
    this.deliveryFee = 0,
    this.deliveryMode = '',
    this.foodPaymentMethod = '',
    this.deliveryPaymentMethod = '',
    this.restaurantPayment,
    this.prepTimeMin = 0,
    this.note = '',
    this.acceptDeadlineAt,
    this.utensils = 0,
    this.avaFeeAmount = 0,
    this.avaFeeCharged = false,
    this.avaFeeRefunded = false,
    this.dishRatings = const {},
    this.deliveredAt,
    this.scheduledFor,
    this.courierName = '',
    this.awaitingConfirmStep = '',
    this.deliveryFailedReason = '',
    this.deliveryFailedDeadline,
    this.deliveryFailedEscalated = false,
    this.deliveryFailedModule = '',
    this.handoverStatus = '',
    this.handoverTarget = '',
    this.handoverExpiresAt,
    this.returnSearchUntil,
  });

  bool get isRestaurant => type == 'restaurant';

  /// «Менинг бизнесим» маҳсулот буюртмаси (AVA курьери).
  bool get isBusiness => type == 'business';

  /// Таомларни баҳолаш мумкин: ресторан буюртмаси ва ЕТКАЗИЛГАН (сервер ҳам шуни талаб қилади).
  bool get canRateDishes => isRestaurant && restaurantStatus == 'delivered';

  /// Серверга юбориладиган хом харита → `itemId → 1..5` (нотўғри қийматлар ташланади).
  static Map<String, int> parseDishRatings(dynamic raw) {
    if (raw is! Map) return const {};
    final out = <String, int>{};
    raw.forEach((k, v) {
      final n = v is num && v == v.toInt() ? v.toInt() : null;
      if (k is String && n != null && n >= 1 && n <= 5) out[k] = n;
    });
    return out;
  }

  /// Олиб ташланган «Овқат» модулининг буюртмаси (эга, 2026-10-11) — ҳеч
  /// бир рўйхатда кўрсатилмайди; прод ҳужжатлари алоҳида тозаланади.
  bool get isRemovedFoodOrder => type == 'food';

  /// Админ доскалари ва чек учун тур номи — ягона манба (аввал уч жойда
  /// алоҳида ёзилган, улгуржи буюртма «Нон» кўринарди).
  String get typeLabelUz => switch (type) {
        'restaurant' => 'Кафе-ресторан',
        'platform' => 'Улгуржи бозор',
        'business' => 'Дўкон буюртмаси',
        _ => 'Нон',
      };

  /// [typeLabelUz]нинг l10n калити (мижоз экранлари: `context.tr(typeLabelKey)`).
  String get typeLabelKey => switch (type) {
        'restaurant' => 'home_module_restaurants',
        'platform' => 'home_module_wholesale',
        'business' => 'biz_order_module',
        _ => 'wlt_m_bread',
      };

  bool get hasCoordinates => lat != null && lng != null;

  bool get hasRestaurantCoordinates =>
      restaurantLat != null && restaurantLng != null;

  String get effectiveFulfillment {
    final fs = fulfillmentStatus.trim();
    if (fs.isNotEmpty) return fs;
    return _legacyToFulfillment(status);
  }

  String get effectivePayment {
    final ps = paymentStatus.trim();
    if (ps.isNotEmpty) return ps;
    if (status == 'delivered') return 'paid';
    return 'unpaid';
  }

  bool get isDelivered =>
      status == 'delivered' || effectiveFulfillment == 'completed';

  /// Админ устунидаги якуний ҳолат: «Етказилди» ёки «Рад қилинган».
  /// Бу буюртмада бошқа ҳаракат қолмаган.
  bool get hasFinalStatus =>
      status == 'delivered' || status == 'rejected' || status == 'cancelled';

  bool get canCourierPick =>
      effectiveFulfillment == 'confirmed' ||
      effectiveFulfillment == 'pending' ||
      status == 'accepted' ||
      status == 'ready' ||
      status == 'new';

  bool get canCourierArrive => effectiveFulfillment == 'courier_picked';

  bool get canCourierPay => effectiveFulfillment == 'arrived';

  /// Мижоз бекор: курьер олмаган / етиб келмаган / якунланмаган.
  bool get canCustomerCancel {
    // Ресторан буюртмаси — фақат ресторан қабул қилгунча (2 % ҳали
    // ечилмаган; `customerCancelRestaurantOrder`).
    if (isRestaurant) return restaurantStatus == 'placed';
    // Бизнес буюртмаси — фақат сотувчи қабул қилгунча (`customerCancelBusinessOrder`).
    if (isBusiness) return businessStatus == 'placed';
    // «AVA Супермаркет» (эга 2026-11-20): фақат AVA қабул қилгунча (`status == 'new'`); йиғиш бошланса — йўқ.
    if (isSupermarket) return status == 'new';
    if (effectivePayment == 'paid' &&
        effectiveFulfillment == 'completed') {
      return false;
    }
    final fs = effectiveFulfillment;
    if (fs == 'courier_picked' ||
        fs == 'arrived' ||
        fs == 'completed' ||
        fs == 'cancelled') {
      return false;
    }
    if (status == 'in_delivery' ||
        status == 'delivered' ||
        status == 'cancelled' ||
        status == 'rejected') {
      return false;
    }
    return status == 'new' ||
        status == 'accepted' ||
        status == 'ready' ||
        fs == 'pending' ||
        fs == 'confirmed' ||
        fs == 'ready';
  }

  /// Курьер/seller тўлаши керак бўлган қолдиқ.
  int get collectibleDue {
    if (cashDue > 0) return cashDue;
    if (balanceApplied > 0) {
      final d = total - balanceApplied;
      return d < 0 ? 0 : d;
    }
    return total;
  }

  static String _legacyToFulfillment(String s) {
    switch (s) {
      case 'accepted':
      case 'ready':
        return 'confirmed';
      case 'in_delivery':
      case 'courier':
        return 'courier_picked';
      case 'delivered':
        return 'completed';
      case 'rejected':
      case 'cancelled':
        return 'cancelled';
      default:
        return 'pending';
    }
  }

  static DateTime? _parseDate(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is String) return DateTime.tryParse(value);
    return null;
  }

  factory OrderModel.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const <String, dynamic>{};
    final rawItems = (d['items'] as List?) ?? const [];
    return OrderModel(
      id: doc.id,
      type: d['type'] ?? 'bread',
      subtype: d['subtype'] is String ? d['subtype'] as String : '',
      smDeliveryCodeRequired: d['smDeliveryCodeRequired'] == true,
      smDeliveryCodeVerified: d['smDeliveryCodeVerifiedAt'] != null,
      smPickupCount: (d['smPickupCount'] as num?)?.toInt() ?? 0,
      smParts: d['smParts'] is List ? [for (final p in d['smParts'] as List) if (p is Map) Map<String, dynamic>.from(p)] : const [],
      smRefundedTotal: (d['smRefundedTotal'] as num?)?.toInt() ?? 0,
      total: (d['total'] as num?)?.toInt() ?? 0,
      status: d['status'] ?? 'new',
      items: rawItems
          .whereType<Map>()
          .map((m) => OrderItem.fromMap(Map<String, dynamic>.from(m)))
          .toList(),
      address: d['address'] ?? '',
      deliveryTime: d['deliveryTime'] ?? '',
      rejectReason: d['rejectReason'] ?? '',
      rejectReasonCode: d['rejectReasonCode'] is String ? d['rejectReasonCode'] as String : '',
      createdAt: _parseDate(d['createdAt']),
      userName: d['userName'] ?? '',
      userPhone: d['userPhone'] ?? '',
      giftRecipientName: d['gift'] is Map && (d['gift'] as Map)['recipientName'] is String
          ? ((d['gift'] as Map)['recipientName'] as String).trim()
          : '',
      giftRecipientPhone: d['gift'] is Map && (d['gift'] as Map)['recipientPhone'] is String
          ? ((d['gift'] as Map)['recipientPhone'] as String).trim()
          : '',
      giftHidePrice: d['gift'] is Map && (d['gift'] as Map)['hidePrice'] == true,
      pickups: d['smPickups'] is List
          ? [for (final p in d['smPickups'] as List) if (p is Map) OrderPickup.fromMap(p)].where((p) => p.address.isNotEmpty).toList()
          : const [],
      mfy: d['mfy'] as String?,
      lat: (d['lat'] as num?)?.toDouble(),
      lng: (d['lng'] as num?)?.toDouble(),
      balanceApplied: (d['balanceApplied'] as num?)?.toInt() ?? 0,
      incentiveApplied: (d['incentiveApplied'] as num?)?.toInt() ?? 0,
      cashDue: (d['cashDue'] as num?)?.toInt() ?? 0,
      payOnDelivery: d['payOnDelivery'] == true,
      cashPaid: (d['cashPaid'] as num?)?.toInt() ?? 0,
      extras: (d['extras'] as List?)
              ?.whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList() ??
          const [],
      saltYeastCost: (d['saltYeastCost'] as num?)?.toInt() ?? 0,
      cartHadYopishBread: d['cartHadYopishBread'] == true,
      fulfillmentStatus: (d['fulfillmentStatus'] ?? '') as String,
      paymentStatus: (d['paymentStatus'] ?? '') as String,
      fulfillmentMode: (d['fulfillmentMode'] ?? 'delivery') as String,
      courierId: d['courierId'] as String?,
      routeId: d['routeId'] as String?,
      paymentMethod: (d['paymentMethod'] ?? '') as String,
      paidAmount: (d['paidAmount'] as num?)?.toInt() ?? 0,
      customerConfirmed: d['customerConfirmed'] == true,
      restaurantId: (d['restaurantId'] ?? '') as String,
      restaurantName: (d['restaurantName'] ?? '') as String,
      restaurantStatus: (d['restaurantStatus'] ?? '') as String,
      restaurantAddress: (d['restaurantAddress'] ?? '') as String,
      restaurantLat: (d['restaurantLat'] as num?)?.toDouble(),
      restaurantLng: (d['restaurantLng'] as num?)?.toDouble(),
      itemsTotal: (d['itemsTotal'] as num?)?.toInt() ?? 0,
      businessStatus: d['businessStatus'] is String ? d['businessStatus'] as String : '',
      businessName: d['businessName'] is String ? d['businessName'] as String : '',
      packagingTotal: (d['packagingTotal'] as num?)?.toInt() ?? 0,
      qtyDiscountTotal: (d['qtyDiscountTotal'] as num?)?.toInt() ?? 0,
      deliveryFee: (d['deliveryFee'] as num?)?.toInt() ?? 0,
      deliveryMode: (d['deliveryMode'] ?? '') as String,
      foodPaymentMethod: (d['foodPaymentMethod'] ?? '') as String,
      deliveryPaymentMethod: (d['deliveryPaymentMethod'] ?? '') as String,
      restaurantPayment: d['restaurantPayment'] is Map
          ? Map<String, dynamic>.from(d['restaurantPayment'] as Map)
          : null,
      prepTimeMin: (d['prepTimeMin'] as num?)?.toInt() ?? 0,
      note: (d['note'] ?? '') as String,
      acceptDeadlineAt: _parseDate(d['acceptDeadlineAt']),
      utensils: (d['utensils'] as num?)?.toInt() ?? 0,
      avaFeeAmount: ((d['avaFee'] is Map ? (d['avaFee'] as Map)['amount'] : null) as num?)?.toInt() ?? 0,
      avaFeeCharged: d['avaFee'] is Map && (d['avaFee'] as Map)['charged'] == true,
      avaFeeRefunded: d['avaFee'] is Map && (d['avaFee'] as Map)['refunded'] == true,
      dishRatings: parseDishRatings(d['dishRatings']),
      deliveredAt: _parseDate(d['deliveredAt']) ?? _parseDate(d['statusUpdatedAt']),
      scheduledFor: _parseDate(d['scheduledFor']),
      courierName: (d['courierName'] ?? '') as String,
      awaitingConfirmStep: awaitingField(d, 'step'),
      deliveryFailedReason: awaitingField(d, 'failReason'),
      deliveryFailedDeadline: d['awaitingCustomerConfirm'] is Map
          ? _parseDate((d['awaitingCustomerConfirm'] as Map)['escalateAt'])
          : null,
      deliveryFailedEscalated: d['deliveryFailedEscalatedAt'] != null,
      deliveryFailedModule: awaitingField(d, 'module'),
      handoverStatus: _mapString(d['handover'], 'status'),
      handoverTarget: _mapString(d['handover'], 'target'),
      handoverExpiresAt: d['handover'] is Map ? _parseDate((d['handover'] as Map)['expiresAt']) : null,
      returnSearchUntil: _parseDate(d['returnSearchUntil']),
    );
  }

  static String _mapString(Object? m, String key) {
    if (m is! Map) return '';
    final v = m[key];
    return v is String ? v : '';
  }

  /// `awaitingCustomerConfirm.{key}` матни; йўқ ёки бошқа тур — бўш.
  static String awaitingField(Map<String, dynamic> d, String key) {
    final m = d['awaitingCustomerConfirm'];
    if (m is! Map) return '';
    final v = m[key];
    return v is String ? v : '';
  }
}

/// Олиш жойи (сервер `smPickups[]`): деҳқон (эга 2026-11-29) ва ҳар супермаркет ҳамкори (эга 2026-12-03).
class OrderPickup {
  const OrderPickup({this.label = '', this.address = '', this.lat, this.lng, this.itemsCount = 0});

  /// Шу жойдан олинадиган маҳсулотлар сони (эски буюртма — 0).
  final int itemsCount;

  final String label;
  final String address;
  final double? lat;
  final double? lng;

  bool get hasCoordinates => lat != null && lng != null;
  String get text => [label, address].where((s) => s.isNotEmpty).join(' — ');

  factory OrderPickup.fromMap(Map m) => OrderPickup(
        label: m['label'] is String ? (m['label'] as String).trim() : '',
        address: m['address'] is String ? (m['address'] as String).trim() : '',
        lat: (m['lat'] as num?)?.toDouble(),
        lng: (m['lng'] as num?)?.toDouble(),
        itemsCount: (m['itemsCount'] as num?)?.toInt() ?? 0,
      );
}

class OrderItem {
  /// Фақат ресторан буюртмасида: меню таомининг идентификатори (баҳолаш учун).
  final String itemId;
  final String name;
  final int count;
  final num? qty;
  final String unit;
  final String emoji;
  final int unitPrice;
  final int baseLineTotal;
  final int flourMilkCost;
  final int lineTotal;
  final String flourMilk;
  final String productType;
  final int itemTotal;

  /// Фақат ресторан буюртмасида: мижознинг шу таомга изоҳи (эски буюртмаларда йўқ — бўш).
  final String note;

  /// Хом қатор (ўқиш учун): супермаркет қатори майдонлари — `productId`, `groupId`, `varietyId`, `removed`,
  /// `state: 'shortage'` + `options` (2-босқич). Бошқа турлар уни ишлатмайди.
  final Map<String, dynamic> raw;

  const OrderItem({
    this.raw = const {},
    this.note = '',
    this.itemId = '',
    required this.name,
    this.count = 1,
    this.qty,
    this.unit = '',
    this.emoji = '',
    this.unitPrice = 0,
    this.baseLineTotal = 0,
    this.flourMilkCost = 0,
    this.lineTotal = 0,
    this.flourMilk = 'none',
    this.productType = '',
    this.itemTotal = 0,
  });

  bool get isYopishOrToy =>
      productType == 'ёпиш' || productType == 'той';

  factory OrderItem.fromMap(Map<String, dynamic> m) {
    final price = (m['price'] as num?)?.toInt() ?? 0;
    final count = (m['count'] as num?)?.toInt() ?? 1;
    final base = (m['baseLineTotal'] as num?)?.toInt() ??
        (price > 0 ? price * count : 0);
    final fm = (m['flourMilkCost'] as num?)?.toInt() ?? 0;
    final line = (m['lineTotal'] as num?)?.toInt() ?? (base + fm);
    final foodTotal = (m['total'] as num?)?.toInt() ?? 0;
    return OrderItem(
      raw: Map<String, dynamic>.unmodifiable(m),
      note: m['note'] is String ? (m['note'] as String).trim() : '',
      itemId: (m['itemId'] ?? '') as String,
      name: m['name'] ?? '',
      count: count,
      qty: m['qty'] as num?,
      unit: m['unit'] ?? '',
      emoji: (m['emoji'] ?? '') as String,
      unitPrice: price,
      baseLineTotal: base,
      flourMilkCost: fm,
      lineTotal: line,
      flourMilk: (m['flourMilk'] ?? 'none') as String,
      productType: (m['type'] ?? '') as String,
      itemTotal: foodTotal,
    );
  }
}
