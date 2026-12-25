/// `getSupermarketAccess({districtId?})` жавоби — сервер (supermarket.js, feat/supermarket-srv 48a7d45f):
/// `{allowed, reason, messages?{uz_Cyrl,uz_Latn,ru}, districtId, slots:{today[], tomorrow[]},
///   feePercent|null, weighHoldPercent, tariffVersion}`; слот: `{id, names, startMin, endMin, date}`.
/// Ким кўради / қайси туман / қайси вақт — СЕРВЕР қарори (18, 44-банд); клиент фақат кўрсатади.
library;

import 'sm_cart.dart' show kSmWeighedHoldPercent;
import 'sm_taxonomy.dart';

class SmSlot {
  const SmSlot({
    required this.id,
    required this.names,
    required this.startMin,
    required this.endMin,
    required this.day,
    this.date = '',
  });

  final String id;
  final Map<String, String> names;
  final int startMin;
  final int endMin;

  /// `today` | `tomorrow` (сервер `DAYS`) — буюртмада шу қиймат қайтарилади.
  final String day;

  /// Тошкент санаси `YYYY-MM-DD` (кўрсатиш учун).
  final String date;

  String label(String lang) {
    final n = localizedName(names, lang);
    return n.isNotEmpty ? n : '${smHhMm(startMin)}–${smHhMm(endMin)}';
  }

  static SmSlot? fromMap(Object? raw, {String? day}) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    return SmSlot(
      id: id,
      names: smNames(raw['names']),
      startMin: (raw['startMin'] as num?)?.toInt() ?? 0,
      endMin: (raw['endMin'] as num?)?.toInt() ?? 0,
      day: day ?? raw['day']?.toString() ?? '',
      date: raw['date']?.toString() ?? '',
    );
  }
}

String smHhMm(int min) =>
    '${(min ~/ 60).toString().padLeft(2, '0')}:${(min % 60).toString().padLeft(2, '0')}';

/// Сервер `messages` (3 тил) → жорий тилдаги матн; йўқ бўлса бўш.
String smServerMessage(Map<String, String> messages, String lang) => localizedName(messages, lang);

/// «Гуруч — деҳқондан тўғридан-тўғри» (сервер `getSupermarketAccess.farmerDirect`, эга 2026-11-29):
/// `{enabled, groupIds[], feePercent, priceGraceMin, prepHours}`. Ким кўради ва нарх — СЕРВЕР қарори; клиент кўрсатади.
class SmFarmerDirect {
  const SmFarmerDirect({
    this.enabled = false,
    this.groupIds = const {},
    this.feePercent = 0,
    this.priceGraceMin = 0,
    this.prepHours = 0,
  });

  static const off = SmFarmerDirect();

  final bool enabled;
  final Set<String> groupIds;

  /// AVA хизмат ҳақи (вилоят ичида етказиш билан), % — харидорга қўшилади.
  final num feePercent;
  final int priceGraceMin;
  final int prepHours;

  bool isFarmerGroup(String groupId) => groupIds.contains(groupId);

  factory SmFarmerDirect.fromMap(Object? raw) {
    if (raw is! Map) return off;
    final g = raw['groupIds'];
    return SmFarmerDirect(
      enabled: raw['enabled'] == true,
      groupIds: g is List ? g.whereType<String>().toSet() : const {},
      feePercent: raw['feeBps'] is num
          ? (raw['feeBps'] as num).toInt() / 100
          : raw['feePercent'] is num
              ? raw['feePercent'] as num
              : 0,
      priceGraceMin: (raw['priceGraceMin'] as num?)?.toInt() ?? 0,
      prepHours: (raw['prepHours'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Иловадаги олдиндан саралаш белгиси (сервер ҳолати ЭМАС; эга 2026-12-25): админ рухсат берган ҳамкор қисқа созлашни
/// ҳали тугатмаган — «фаол» эмас, лекин маҳсулот қўшиш йўллари уни қисқа созлаш экранига олиб боради.
const kSmPartnerSetupHint = 'grant_setup';

class SmAccess {
  const SmAccess({
    required this.allowed,
    this.reason = '',
    this.messages = const {},
    this.districtId = '',
    this.slots = const [],
    this.feePercent = 0,
    this.weighHoldPercent = kSmWeighedHoldPercent,
    this.tariffVersion = '',
    this.dateSlots = const {},
    this.maxAheadDays = 0,
    this.farmerDirect = SmFarmerDirect.off,
    this.regionId = '',
    this.partnerState = 'none',
    this.partnerNeedsSetup = false,
  });

  /// Админ рухсат берган ҳамкор қисқа созлашни ҳали тугатмаган (эга 2026-12-25; сервер `grant.needsSetup`; эски
  /// сервер — false). Бундай ҳамкор «фаол» деб қаралмайди — [partnerHint].
  final bool partnerNeedsSetup;

  /// Олдиндан саралаш белгиси (фақат тезлик учун — қарор `partnerGetSmRegistration`дан): созлаш кутилаётган бўлса
  /// [kSmPartnerSetupHint], акс ҳолда [partnerState].
  String get partnerHint => partnerNeedsSetup ? kSmPartnerSetupHint : partnerState;

  /// Харидор вилояти (эга 2026-12-03: каталог вилоят бўйича); эски сервер — бўш (сузгич ишламайди).
  final String regionId;

  /// «AVA ҳамкори» ҳолати: none | active | suspended | offer_update (эски сервер — none).
  final String partnerState;

  /// «Гуруч — деҳқондан» (эга 2026-11-29); эски сервер — off.
  final SmFarmerDirect farmerDirect;

  /// Сана → оралиқлар (`withDates:true` бўлганда; бўш — сўралмаган ёки рухсат йўқ).
  final Map<String, List<SmSlot>> dateSlots;
  final int maxAheadDays;

  static const denied = SmAccess(allowed: false, reason: 'unavailable');

  final bool allowed;
  final String reason;
  final Map<String, String> messages;
  final String districtId;
  final List<SmSlot> slots;
  final num feePercent;
  /// Тортиш ушлаши, % (0.01 % аниқлик — сервер weighHoldBps / 100; эски сервер — weighHoldPercent).
  final num weighHoldPercent;
  final String tariffVersion;

  /// Бўш вақти бор кунлар (тартиб: today, tomorrow).
  List<String> get days {
    final out = <String>[];
    for (final s in slots) {
      if (!out.contains(s.day)) out.add(s.day);
    }
    return out;
  }

  factory SmAccess.fromMap(Object? raw) {
    if (raw is! Map) return denied;
    final slots = <SmSlot>[];
    final s = raw['slots'];
    if (s is Map) {
      for (final day in const ['today', 'tomorrow']) {
        final list = s[day];
        if (list is List) slots.addAll(list.map((e) => SmSlot.fromMap(e, day: day)).whereType<SmSlot>());
      }
    } else if (s is List) {
      // Эски шартнома шакли (рўйхат, ҳар бирида `day`).
      slots.addAll(s.map((e) => SmSlot.fromMap(e)).whereType<SmSlot>());
    }
    // «Байрам саватчаси» (сервер 5eb77906): `withDates:true` → `maxAheadDays`, `dateSlots:[{date, slots[]}]`.
    final dateSlots = <String, List<SmSlot>>{};
    final ds = raw['dateSlots'];
    if (ds is List) {
      for (final e in ds) {
        if (e is! Map) continue;
        final date = e['date'];
        final list = e['slots'];
        if (date is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) || list is! List) continue;
        final parsed = list.map((x) => SmSlot.fromMap(x, day: date)).whereType<SmSlot>().toList();
        if (parsed.isNotEmpty) dateSlots[date] = parsed;
      }
    }
    return SmAccess(
      dateSlots: dateSlots,
      maxAheadDays: raw['maxAheadDays'] is num ? (raw['maxAheadDays'] as num).toInt() : 0,
      allowed: raw['allowed'] == true,
      reason: raw['reason']?.toString() ?? '',
      messages: smNames(raw['messages']),
      districtId: raw['districtId']?.toString() ?? '',
      slots: slots,
      feePercent: raw['feePercent'] is num ? raw['feePercent'] as num : 0,
      weighHoldPercent: raw['weighHoldBps'] is num
          ? (raw['weighHoldBps'] as num).toInt() / 100
          : raw['weighHoldPercent'] is num
              ? raw['weighHoldPercent'] as num
              : kSmWeighedHoldPercent,
      tariffVersion: raw['tariffVersion']?.toString() ?? '',
      farmerDirect: SmFarmerDirect.fromMap(raw['farmerDirect']),
      regionId: raw['regionId']?.toString() ?? '',
      partnerState: raw['partnerState']?.toString() ?? 'none',
      partnerNeedsSetup: raw['grant'] is Map &&
          (raw['grant'] as Map)['needsSetup'] == true &&
          const {'active', 'offer_update'}.contains(raw['partnerState']?.toString()),
    );
  }
}

/// `placeSupermarketOrder` натижаси (сервер: `{orderId, itemsTotal, weighHold, deliveryFee, total, duplicate?}`).
class SmPlaceResult {
  const SmPlaceResult({
    required this.orderId,
    required this.goodsTotal,
    required this.fee,
    required this.hold,
    this.weighHold = 0,
    this.duplicate = false,
    this.incentiveApplied = 0,
    this.slotDate = '',
    this.paymentMethod = 'wallet',
    this.cashDue = 0,
    this.paymentStatus = '',
  });

  /// Тўлов усули (эга 2026-12-08): wallet | on_delivery (эски сервер — йўқ → wallet).
  final String paymentMethod;

  /// «Олиб келганда тўлаш»да курьерга тўланадиган сумма (тортилгач сервер қайта ҳисоблайди); ҳамёнда — 0.
  final int cashDue;

  /// paid | unpaid (on_delivery).
  final String paymentStatus;

  bool get payOnDelivery => paymentMethod == 'on_delivery';

  /// Бонусдан ишлатилган (сервер, `useIncentive`); 0 — ишлатилмади.
  final int incentiveApplied;

  /// Етказиш санаси `YYYY-MM-DD` (сервер).
  final String slotDate;

  final String orderId;
  final int goodsTotal;
  final int fee;

  /// Ҳамёндан ечилган (вақтинча ушланган) жами.
  final int hold;
  final int weighHold;
  final bool duplicate;

  factory SmPlaceResult.fromMap(Object? raw) {
    final m = raw is Map ? raw : const {};
    int i(String a, [String? b]) => ((m[a] ?? (b == null ? null : m[b])) as num?)?.toInt() ?? 0;
    return SmPlaceResult(
      orderId: m['orderId']?.toString() ?? '',
      goodsTotal: i('itemsTotal', 'goodsTotal'),
      fee: i('deliveryFee', 'fee'),
      hold: i('total', 'hold'),
      weighHold: i('weighHold'),
      duplicate: m['duplicate'] == true,
      incentiveApplied: i('incentiveApplied'),
      slotDate: m['slotDate']?.toString() ?? '',
      paymentMethod: m['paymentMethod'] == 'on_delivery' ? 'on_delivery' : 'wallet',
      cashDue: i('cashDue'),
      paymentStatus: m['paymentStatus']?.toString() ?? '',
    );
  }
}

/// Сервер хато коди (`details.code`) → lang калити (25-банд). Сервер `details.messages` берса — экран
/// аввал ўшани кўрсатади ([SmCallError.messages]); калит — захира.
const kSmErrorKeys = <String, String>{
  // «Олиб келганда тўлаш» (эга 2026-12-08).
  'PAYMENT_METHOD_INVALID': 'sm_err_payment_method',
  'ON_DELIVERY_NOT_FOR_GIFT': 'sm_err_on_delivery_gift',
  'ON_DELIVERY_CASH_CARD_ONLY': 'sm_err_on_delivery_cash_card',
  'INSUFFICIENT_BALANCE': 'sm_err_insufficient_funds',
  // 2-босқич шартномаси (respondSupermarketShortage): ҳамён етмаса — тўлдириш кўрсатилади.
  'INSUFFICIENT_FUNDS': 'sm_err_insufficient_funds',
  'LINE_SHORTAGE_RESOLVED': 'sm_err_shortage_resolved',
  'LINE_NO_SHORTAGE': 'sm_err_shortage_resolved',
  'SUBSTITUTE_INVALID': 'sm_err_substitute',
  'LAST_LINE': 'sm_err_last_line',
  'ORDER_STATE_LOCKED': 'sm_err_order_locked',
  'OUT_OF_STOCK': 'sm_err_out_of_stock',
  'PRODUCT_UNAVAILABLE': 'sm_err_out_of_stock',
  'PRODUCT_NOT_FOUND': 'sm_err_out_of_stock',
  'PRICE_MISSING': 'sm_err_price_changed',
  'DISTRICT_NOT_SERVED': 'sm_err_district',
  'DISTRICT_REQUIRED': 'sm_err_district',
  'SLOT_UNAVAILABLE': 'sm_err_slot',
  'QTY_STEP_INVALID': 'sm_err_qty',
  'DUPLICATE_ITEM': 'sm_err_qty',
  'STAGE_OFF': 'sm_err_not_allowed',
  'NOT_TESTER': 'sm_err_not_allowed',
  // Эга 2026-11-28: модул созламаси (сервер ҳам 3 тилли matn беради — у устун).
  'MODULE_CLOSED': 'sm_err_district',
  'PERMISSION_DENIED': 'sm_err_not_allowed',
};

String smErrorKey({required String grpcCode, Object? details}) {
  if (details is Map) {
    final c = (details['code'] ?? details['errorCode'])?.toString() ?? '';
    final k = kSmErrorKeys[c];
    if (k != null) return k;
  }
  switch (grpcCode) {
    case 'unavailable':
    case 'deadline-exceeded':
      return 'sm_err_network';
    case 'permission-denied':
    case 'unauthenticated':
      return 'sm_err_not_allowed';
    default:
      return 'sm_err_generic';
  }
}
