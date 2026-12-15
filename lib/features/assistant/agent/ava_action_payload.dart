/// AI карточка амали юкламасининг оқ рўйхати (шартнома v1 §4, эга 2026-12-15).
///
/// Сервер карточкага ёзган `payload`дан ФАҚАТ шу амал жадвалидаги майдонлар олинади; қолгани (айниқса шахс,
/// нарх ёки идемпотентлик майдонлари — `uid`, `phone`, `userName`, `idempotencyKey`, `clientRequestId`, `total` …)
/// ташланади. Идемпотентлик майдонини илова карточканинг `idemKey`идан ўзи қўяди, шахс майдонларини — фойдаланувчи
/// профилидан (масалан intercity: исм/жинс/туғилган сана). Тоза файл (Flutter/Firebase'сиз) — тест учун.
library;

/// Ҳужжат ID'си: `/` ва бўшлиқсиз (Firestore йўлига кириб кетмасин), `.`/`..` эмас.
final RegExp _idRe = RegExp(r'^[A-Za-z0-9_\-:.]{1,128}$');

/// Карточка `idemKey`и: сервер `ai_<16 hex>` беради (шартнома §4). Илова кенгроқ қабул қилади, лекин ҳамма
/// callable қолипига сиғадиганини: `[A-Za-z0-9_-]{8,40}` (createRealtyAlert калитни 40 белгида кесади).
final RegExp _idemRe = RegExp(r'^[A-Za-z0-9_-]{8,40}$');

/// Бекор қилиш сабаби — фақат код (`passenger_cancel` каби): эркин матн ҳайдовчи/ресторанга етиб бормасин.
final RegExp _reasonCodeRe = RegExp(r'^[a-z][a-z0-9_]{1,39}$');

/// Идемпотентлик калити ШАРТ бўлган амаллар (шартнома §4.2 жадвали + sm.list_save ҳужжат ID'си).
const Set<String> kAvaIdemRequiredActions = {
  'intercity.book',
  'restaurant.book',
  'demand.create',
  'realty.alert',
  'sm.list_save',
};

/// `order.cancel` сабаби — шартнома §4.2 бўйича қатъий.
const String kAvaOrderCancelReason = 'ai_user';

/// Сервер `createDemand` схемаси (`demand_input.schema.json`) рухсат берган модуллар.
const Set<String> kAvaDemandModules = {
  'service', 'courier', 'intercity_taxi', 'local_taxi', 'freight_local',
  'freight_intercity', 'sell', 'market', 'platform_store', 'realty',
  'food', 'oil_change', 'carpet_wash', 'bread', 'agro_pickup',
};

bool avaIdemKeyValid(String key) => _idemRe.hasMatch(key);

bool avaIdValid(Object? v) => v is String && v != '.' && v != '..' && _idRe.hasMatch(v);

String? _id(Object? v) => avaIdValid(v) ? v as String : null;

String? _str(Object? v, {int max = 200, int min = 1}) {
  if (v is! String) return null;
  final t = v.trim();
  return t.length < min || t.length > max ? null : t;
}

/// Бутун сон (1.0 ҳам), чегарада. Каср — рад (пул ва миқдор бутун). Сукут чегараси 2^52 — мс вақт белгиси
/// (≈1,7·10^12) сиғади ва вебда (JS сон) ҳам аниқ.
int? _int(Object? v, {int min = 0, int max = 1 << 52}) {
  if (v is! num || !v.isFinite || v != v.roundToDouble()) return null;
  final n = v.toInt();
  return n < min || n > max ? null : n;
}

double? _num(Object? v, {double? min, double? max}) {
  if (v is! num || !v.isFinite) return null;
  final d = v.toDouble();
  if (min != null && d < min) return null;
  if (max != null && d > max) return null;
  return d;
}

Map<String, dynamic>? _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;

/// Ихтиёрий майдонни қўшади (қиймат `null` бўлса — йўқ).
void _put(Map<String, dynamic> out, String key, Object? value) {
  if (value != null) out[key] = value;
}

/// [actionId] учун тозаланган юклама; мажбурий майдон йўқ ёки нотўғри бўлса — `null` (амал бажарилмайди,
/// карточка тугмаси яширилади — [AvaActionExecutor.canHandle]).
Map<String, dynamic>? avaSanitizePayload(String actionId, Map<String, dynamic> raw) => switch (actionId) {
      'sm.checkout' => _smCheckout(raw),
      'restaurant.checkout' => _restaurantCheckout(raw),
      'wholesale.checkout' => _wholesaleCheckout(raw),
      'holiday.checkout' => _holidayCheckout(raw),
      'intercity.book' => _intercityBook(raw),
      'restaurant.book' => _restaurantBook(raw),
      'demand.create' => _demandCreate(raw),
      'sm.waitlist' => _one(raw, 'productId'),
      'realty.alert' => _realtyAlert(raw),
      'sm.list_save' => _smListSave(raw),
      'order.cancel' => _one(raw, 'orderId'),
      'intercity.cancel' => _withReason(raw, 'bookingId'),
      'restaurant.cancel' => _withReason(raw, 'orderId'),
      _ => null,
    };

Map<String, dynamic>? _one(Map<String, dynamic> raw, String key) {
  final id = _id(raw[key]);
  return id == null ? null : {key: id};
}

Map<String, dynamic>? _withReason(Map<String, dynamic> raw, String key) {
  final out = _one(raw, key);
  if (out == null) return null;
  final r = raw['reason'];
  if (r is String && _reasonCodeRe.hasMatch(r)) out['reason'] = r;
  return out;
}

/// `{items:[{productId, qtyMilli}]}` — ≤ 60 қатор (сават чегараси), такрорий маҳсулот — биринчиси.
Map<String, dynamic>? _smCheckout(Map<String, dynamic> raw) {
  final items = raw['items'];
  if (items is! List) return null;
  final seen = <String>{};
  final out = <Map<String, dynamic>>[];
  for (final it in items) {
    final m = _map(it);
    final id = _id(m?['productId']);
    final q = _int(m?['qtyMilli'], min: 1, max: 1000000);
    if (id == null || q == null || !seen.add(id)) continue;
    out.add({'productId': id, 'qtyMilli': q});
    if (out.length >= 60) break;
  }
  return out.isEmpty ? null : {'items': out};
}

/// `{restaurantId, items:[{itemId, qty}]}` — сервер 1..30 қатор.
Map<String, dynamic>? _restaurantCheckout(Map<String, dynamic> raw) {
  final rid = _id(raw['restaurantId']);
  final items = raw['items'];
  if (rid == null || items is! List) return null;
  final seen = <String>{};
  final out = <Map<String, dynamic>>[];
  for (final it in items) {
    final m = _map(it);
    final id = _id(m?['itemId']);
    final q = _int(m?['qty'], min: 1, max: 99);
    if (id == null || q == null || !seen.add(id)) continue;
    out.add({'itemId': id, 'qty': q});
    if (out.length >= 30) break;
  }
  return out.isEmpty ? null : {'restaurantId': rid, 'items': out};
}

/// `{productId, packId, qty}` — packId `p1`..`p9` | `default` (WholesalePack.isValidId қолипи).
Map<String, dynamic>? _wholesaleCheckout(Map<String, dynamic> raw) {
  final pid = _id(raw['productId']);
  final pack = raw['packId'];
  final qty = _int(raw['qty'], min: 1, max: 1000000);
  if (pid == null || pack is! String || !RegExp(r'^(p[1-9]|default)$').hasMatch(pack) || qty == null) return null;
  return {'productId': pid, 'packId': pack, 'qty': qty};
}

/// `{basketId, guests?, budget?}` — меҳмон 1..500, бюджет бутун сўм (`hb_err_*` қоидалари).
Map<String, dynamic>? _holidayCheckout(Map<String, dynamic> raw) {
  final b = _id(raw['basketId']);
  if (b == null) return null;
  final out = <String, dynamic>{'basketId': b};
  _put(out, 'guests', _int(raw['guests'], min: 1, max: 500));
  _put(out, 'budget', _int(raw['budget'], min: 1, max: 1000000000));
  return out;
}

/// intercityCreateBooking: шахс майдонлари (userName/userGender/userBirthDate) карточкадан ОЛИНМАЙДИ.
Map<String, dynamic>? _intercityBook(Map<String, dynamic> raw) {
  final driverId = _id(raw['driverId']);
  final passengers = _int(raw['passengers'], min: 1, max: 8);
  final price = _int(raw['pricePerSeat'], min: 1, max: 100000000);
  final from = _str(raw['fromCity'], max: 120);
  final to = _str(raw['toCity'], max: 120);
  final dep = _int(raw['departureTimeMs'], min: 1);
  if (driverId == null || passengers == null || price == null || from == null || to == null || dep == null) {
    return null;
  }
  final out = <String, dynamic>{
    'driverId': driverId,
    'passengers': passengers,
    'pricePerSeat': price,
    'fromCity': from,
    'toCity': to,
    'departureTimeMs': dep,
  };
  _put(out, 'district', _str(raw['district'], max: 120));
  return out;
}

Map<String, dynamic>? _restaurantBook(Map<String, dynamic> raw) {
  final rid = _id(raw['restaurantId']);
  final guests = _int(raw['guests'], min: 1, max: 1000);
  final start = _int(raw['startAtMs'], min: 1);
  if (rid == null || guests == null || start == null) return null;
  final out = <String, dynamic>{'restaurantId': rid, 'guests': guests, 'startAtMs': start};
  _put(out, 'note', _str(raw['note'], max: 300));
  return out;
}

Map<String, dynamic>? _point(Object? v) {
  final m = _map(v);
  if (m == null) return null;
  final lat = _num(m['lat'], min: -90, max: 90);
  final lng = _num(m['lng'], min: -180, max: 180);
  if (lat == null || lng == null) return null;
  final out = <String, dynamic>{'lat': lat, 'lng': lng};
  _put(out, 'addressText', _str(m['addressText'], max: 300));
  return out;
}

/// JSON-хавфсиз қиймат (модул атрибутлари учун): сатр/сон/bool/рўйхат/карта, чуқурлик ≤ 3.
Object? _jsonSafe(Object? v, [int depth = 0]) {
  if (v == null || v is bool || v is String) return v is String && v.length > 2000 ? null : v;
  if (v is num) return v.isFinite ? v : null;
  if (depth >= 3) return null;
  if (v is List) return [for (final e in v.take(50)) if (_jsonSafe(e, depth + 1) case final x?) x];
  if (v is Map) {
    final out = <String, dynamic>{};
    for (final e in v.entries.take(50)) {
      final k = e.key;
      final x = _jsonSafe(e.value, depth + 1);
      if (k is String && k.isNotEmpty && k.length <= 64 && x != null) out[k] = x;
    }
    return out;
  }
  return null;
}

/// createDemand (europe-west1) — схема майдонлари. Атайлаб ОЛИНМАЙДИ: `clientRequestId` (идемKey'дан),
/// `contact` (учинчи шахс телефони), `media`, `payerSide` ва `termsAcceptedAt` (оферта/тўловчи — фақат фойдаланувчи
/// ўзи танлайди), `source`, сервер майдонлари (`ownerId`, `regionId` …).
Map<String, dynamic>? _demandCreate(Map<String, dynamic> raw) {
  final module = raw['module'];
  final input = _map(raw['input']);
  final type = input?['type'];
  if (module is! String || !kAvaDemandModules.contains(module)) return null;
  if (type is! String || !const {'text', 'form'}.contains(type)) return null;
  final cleanInput = <String, dynamic>{'type': type};
  _put(cleanInput, 'rawText', _str(input!['rawText'], max: 2000));
  final out = <String, dynamic>{'module': module, 'input': cleanInput};
  final cat = raw['categoryId'];
  if (cat is String && RegExp(r'^[a-z0-9_]{2,64}$').hasMatch(cat)) out['categoryId'] = cat;
  _put(out, 'title', _str(raw['title'], min: 3, max: 120));
  _put(out, 'description', _str(raw['description'], max: 2000));
  _put(out, 'location', _point(raw['location']));
  _put(out, 'destination', _point(raw['destination']));
  final tw = _map(raw['timeWindow']);
  if (tw != null) {
    final t = <String, dynamic>{};
    final mode = tw['mode'];
    if (mode is String && const {'now', 'today', 'custom'}.contains(mode)) t['mode'] = mode;
    final by = tw['neededBy'];
    if (by is String && DateTime.tryParse(by) != null) t['neededBy'] = by;
    _put(t, 'ttlMinutes', _int(tw['ttlMinutes'], min: 15, max: 20160));
    if (t.isNotEmpty) out['timeWindow'] = t;
  }
  final b = _map(raw['budget']);
  if (b != null) {
    final t = <String, dynamic>{};
    _put(t, 'min', _int(b['min'], min: 0, max: 10000000000));
    _put(t, 'max', _int(b['max'], min: 0, max: 10000000000));
    final pt = b['priceType'];
    if (pt is String && const {'fixed', 'negotiable', 'per_unit', 'ava_suggested'}.contains(pt)) t['priceType'] = pt;
    if (t.isNotEmpty) out['budget'] = t;
  }
  _put(out, 'quantity', _int(raw['quantity'], min: 1, max: 1000000));
  final attrs = _jsonSafe(_map(raw['attributes']));
  if (attrs is Map && attrs.isNotEmpty) out['attributes'] = attrs;
  return out;
}

Map<String, dynamic>? _realtyAlert(Map<String, dynamic> raw) {
  final deal = raw['deal'];
  final lat = _num(raw['lat'], min: -90, max: 90);
  final lng = _num(raw['lng'], min: -180, max: 180);
  final radius = _int(raw['radiusKm'], min: 1, max: 500);
  if ((deal != 'sale' && deal != 'rent') || lat == null || lng == null || radius == null) return null;
  final out = <String, dynamic>{'deal': deal, 'lat': lat, 'lng': lng, 'radiusKm': radius};
  _put(out, 'roomsMin', _int(raw['roomsMin'], min: 0, max: 100));
  _put(out, 'roomsMax', _int(raw['roomsMax'], min: 0, max: 100));
  _put(out, 'priceMax', _int(raw['priceMax'], min: 1, max: 1 << 40));
  return out;
}

/// `{name ≤40, items:[{groupId, varietyId?, offerId?, qty}] ≤100}` — `sm_lists` шартномаси (qty — оддий сон, 1.5).
Map<String, dynamic>? _smListSave(Map<String, dynamic> raw) {
  final name = _str(raw['name'], max: 40);
  final items = raw['items'];
  if (name == null || items is! List) return null;
  final out = <Map<String, dynamic>>[];
  for (final it in items) {
    final m = _map(it);
    final g = _id(m?['groupId']);
    final q = _num(m?['qty'], min: 0.001, max: 100000);
    if (g == null || q == null) continue;
    final row = <String, dynamic>{'groupId': g, 'qty': q};
    _put(row, 'varietyId', _id(m!['varietyId']));
    _put(row, 'offerId', _id(m['offerId']));
    out.add(row);
    if (out.length >= 100) break;
  }
  return out.isEmpty ? null : {'name': name, 'items': out};
}
