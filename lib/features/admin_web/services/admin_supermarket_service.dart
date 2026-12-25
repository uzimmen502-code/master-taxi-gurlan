// Админ — «AVA Супермаркет» (1-босқич, эга 2026-11-20).
//
// Сервер (functions/supermarket.js, feat/supermarket-srv 48a7d45f) — ҳаммаси admin/superadmin callable,
// версия + `admin_audit` серверда:
//   • `adminSetSupermarketTaxonomy({taxonomy:{categories}, expectedVersion})`;
//   • `adminSetSupermarketSettings({settings, expectedVersion, reason})` — `settings/supermarket` (админ ўқийди);
//   • `adminUpsertSupermarketOffer({productId, offer, cost?})` — `platform_products` (sm майдонлари ва нарх
//     фақат CF орқали; янги таклиф `active:false` — эски Улгуржи/«Тавсия» лентасига тушмайди);
//   • `adminSettleSupermarketWeights({orderId, lines:[{productId, actualQty}]})`;
//   • `adminRemoveSupermarketLine({orderId, productId, reason})`.
// Харид нархи — `platform_products/{id}/private/cost` (фақат админ ўқийди).

import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show compute, debugPrint;
import 'package:flutter/services.dart';

import '../../bread/services/bread_image_storage.dart';
import '../../tv_market/services/shop_photo_pipeline.dart' show buildSinglePhotoJpeg;

import '../../../repositories/service_config_repository.dart';
import '../../supermarket/data/supermarket_repository.dart' show smStorageBucket;
import '../../supermarket/domain/sm_offer.dart';
import '../../supermarket/domain/sm_qty.dart';
import '../../supermarket/domain/sm_taxonomy.dart';
import '../../wholesale/services/wholesale_import_service.dart' show WholesaleImportService;
import 'admin_supermarket_reports.dart';

export 'admin_business_orders_service.dart' show parseTesterPhones, invalidTesterPhones;
export 'admin_supermarket_reports.dart';

/// Гуруҳ расми: ≤ 800 px, JPEG 80 (эга 2026-12-22; [compute] учун top-level).
Uint8List _groupJpeg(Uint8List b) => buildSinglePhotoJpeg(b, side: 800, quality: 80);

/// Сервер `STAGES` (42-банд).
const kSmStages = <String>['off', 'internal', 'pilot', 'public'];

/// Сервер `ID_RE` (гуруҳ/нав id).
final kSmIdRe = RegExp(r'^[a-z][a-z0-9_]{1,39}$');

/// Сервер `DISTRICT_RE`.
final kSmDistrictRe = RegExp(r'^[a-z0-9_-]{2,40}$');

const _langs = ['uz_Cyrl', 'uz_Latn', 'ru'];

bool _allLangs(Map<String, String> m) => _langs.every((l) => (m[l] ?? '').trim().isNotEmpty);

/// `settings/supermarket`: `{stage, testerIds[], districtIds[], slots[{id, names, startMin, endMin}],
/// cutoffMin (0..720 — бугунги слот бошланишидан неча дақиқа олдин қабул тўхтайди), weighHoldBps (0..5000 = 0..50 %,
/// 0.01 % аниқлик — эга 2026-11-28; эски weighHoldPercent ўқилади = ×100)}`.
/// Сервер чегаралари (supermarket.js HOLD_MAX_BPS / COURIER_PAYOUT_BPS_MAX) ва сукут (10 %).
const int kSmWeighHoldBpsDefault = 1000;
const int kSmWeighHoldBpsMax = 5000;

class SmSettings {
  const SmSettings({
    this.stage = 'off',
    this.testerIds = const [],
    this.districtIds = const [],
    this.slots = const [],
    this.cutoffMin = 0,
    this.weighHoldBps = kSmWeighHoldBpsDefault,
    this.courierPayout,
    this.version = 0,
  });

  final String stage;
  final List<String> testerIds;
  final List<String> districtIds;
  final List<SmSlotDraft> slots;
  final int cutoffMin;
  final int weighHoldBps;

  /// Курьер тўлови (эга 2026-11-26); null — созланмаган. Карта маълумоти ЙЎҚ.
  final SmCourierPayout? courierPayout;

  /// Ҳужжат версияси (`expectedVersion` учун; ҳужжат йўқ — 0).
  final int version;

  factory SmSettings.fromMap(Map<String, dynamic>? m) {
    if (m == null) return const SmSettings();
    List<String> list(Object? v) => v is List ? v.map((e) => '$e').where((e) => e.isNotEmpty).toList() : const [];
    final stage = '${m['stage'] ?? ''}';
    return SmSettings(
      stage: kSmStages.contains(stage) ? stage : 'off',
      testerIds: list(m['testerIds']),
      districtIds: list(m['districtIds']),
      slots: [
        if (m['slots'] is List) ...(m['slots'] as List).map(SmSlotDraft.fromMap).whereType<SmSlotDraft>(),
      ],
      cutoffMin: (m['cutoffMin'] as num?)?.toInt() ?? 0,
      weighHoldBps: m['weighHoldBps'] is num
          ? (m['weighHoldBps'] as num).toInt()
          : m['weighHoldPercent'] is num
              ? ((m['weighHoldPercent'] as num) * 100).round()
              : kSmWeighHoldBpsDefault,
      courierPayout: SmCourierPayout.fromMap(m['courierPayout']),
      version: (m['version'] as num?)?.toInt() ?? 0,
    );
  }

  /// Эга 2026-11-28: кўриниш — «Ҳудудлар ва хизматлар» модул созламаси (stage/testerIds/districtIds ЙЎҚ), етказиш —
  /// имкон қадар тез (slots/cutoffMin ЙЎҚ). Эски ҳужжатдаги бу майдонлар ўқилади, лекин сақланмайди (сервер ҳужжатни
  /// тўлиқ алмаштиради — эски майдонлар тозаланади).
  Map<String, dynamic> toMap() => {
        'weighHoldBps': weighHoldBps,
        // Доим юборилади: сервер ҳужжатни тўлиқ алмаштиради — тушириб қолдирилса созлама ўчиб кетарди.
        'courierPayout': courierPayout?.toMap(),
      };

  /// Сервер валидатори кўзгуси (Кирилл матн).
  List<String> problems() => [
        if (weighHoldBps < 0 || weighHoldBps > kSmWeighHoldBpsMax) 'Тортиш ушлаши 0..50% (кўпи билан 2 хона каср)',
        ...?courierPayout?.problems(),
      ];
}

class SmSlotDraft {
  const SmSlotDraft({required this.id, required this.startMin, required this.endMin, this.names = const {}});

  final String id;
  final int startMin;
  final int endMin;
  final Map<String, String> names;

  static SmSlotDraft? fromMap(Object? raw) {
    if (raw is! Map || raw['id'] is! String) return null;
    return SmSlotDraft(
      id: raw['id'] as String,
      startMin: (raw['startMin'] as num?)?.toInt() ?? 0,
      endMin: (raw['endMin'] as num?)?.toInt() ?? 0,
      names: smNames(raw['names']),
    );
  }

  /// Сервер 3 тилда ном талаб қилади — йўқ бўлса «10:00–12:00» (ҳамма тилда бир хил).
  Map<String, dynamic> toMap() {
    final label = '${hhmm(startMin)}–${hhmm(endMin)}';
    return {
      'id': id,
      'names': {for (final l in _langs) l: (names[l] ?? '').trim().isNotEmpty ? names[l] : label},
      'startMin': startMin,
      'endMin': endMin,
    };
  }
}

String hhmm(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

/// «10:00-12:00» қаторларидан слотлар; хато қатор — [errors]га. id = `s1000_1200` (сервер `SLOT_ID_RE`).
({List<SmSlotDraft> slots, List<String> errors}) parseSlotLines(String raw) {
  final slots = <SmSlotDraft>[];
  final errors = <String>[];
  final re = RegExp(r'^(\d{1,2}):(\d{2})\s*[-–]\s*(\d{1,2}):(\d{2})$');
  for (final line in raw.split('\n')) {
    final s = line.trim();
    if (s.isEmpty) continue;
    final m = re.firstMatch(s);
    if (m == null) {
      errors.add(s);
      continue;
    }
    final a = int.parse(m[1]!) * 60 + int.parse(m[2]!);
    final b = int.parse(m[3]!) * 60 + int.parse(m[4]!);
    if (int.parse(m[2]!) > 59 || int.parse(m[4]!) > 59 || a >= b || a > 1439 || b > 24 * 60) {
      errors.add(s);
      continue;
    }
    final id = 's${m[1]!.padLeft(2, '0')}${m[2]}_${m[3]!.padLeft(2, '0')}${m[4]}';
    if (slots.any((x) => x.id == id)) continue;
    slots.add(SmSlotDraft(id: id, startMin: a, endMin: b));
  }
  slots.sort((x, y) => x.startMin.compareTo(y.startMin));
  return (slots: slots, errors: errors);
}

String slotLines(List<SmSlotDraft> slots) => slots.map((s) => '${hhmm(s.startMin)}-${hhmm(s.endMin)}').join('\n');

/// «ҲҲ:ДД» → дақиқа (00:00..23:59); нотўғри/чала — `null` (эга 2026-11-27).
int? parseHhMm(String raw) {
  final m = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(raw.trim());
  if (m == null) return null;
  final h = int.parse(m[1]!);
  final min = int.parse(m[2]!);
  if (h > 23 || min > 59) return null;
  return h * 60 + min;
}

/// Вақт маскаси: фақат рақам, 2 рақамдан кейин «:» ўзи қўйилади, кўпи билан 5 белги («0930» → «09:30»).
class HhMmInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    var digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length > 4) digits = digits.substring(0, 4);
    final growing = newValue.text.length > oldValue.text.length;
    final text = digits.length > 2
        ? '${digits.substring(0, 2)}:${digits.substring(2)}'
        : (digits.length == 2 && growing ? '$digits:' : digits);
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}

/// Бошланиш/тугаш жуфтларидан слотлар (ҳар иккиси бўш қатор — ташлаб кетилади). id ва тартиб —
/// [parseSlotLines] орқали (сервер `SLOT_ID_RE`); [keepNames] — аввалги слот номлари id бўйича сақланади.
({List<SmSlotDraft> slots, List<String> errors}) slotsFromPairs(
  List<(String, String)> pairs, {
  List<SmSlotDraft> keepNames = const [],
}) {
  final errors = <String>[];
  final lines = <String>[];
  for (final (a, b) in pairs) {
    if (a.trim().isEmpty && b.trim().isEmpty) continue;
    final s = parseHhMm(a);
    final e = parseHhMm(b);
    if (s == null || e == null) {
      errors.add('${a.trim()}-${b.trim()} (ҲҲ:ДД, 00:00..23:59)');
    } else if (e <= s) {
      errors.add('${a.trim()}-${b.trim()} (тугаш бошланишдан кейин бўлсин)');
    } else {
      lines.add('${hhmm(s)}-${hhmm(e)}');
    }
  }
  final parsed = parseSlotLines(lines.join('\n'));
  final names = {for (final k in keepNames) k.id: k.names};
  final slots = [
    for (final s in parsed.slots) SmSlotDraft(id: s.id, startMin: s.startMin, endMin: s.endMin, names: names[s.id] ?? const {}),
  ];
  return (slots: slots, errors: [...errors, ...parsed.errors]);
}

/// Туман танлагич варианти: `geo_districts` id + «Гурлан тумани (Хоразм)» (Кирилл).
class SmDistrictOption {
  const SmDistrictOption({required this.id, required this.label, this.search = ''});
  final String id;
  final String label;

  /// Кичик ҳарфли қидирув матни (3 тилдаги номлар + id).
  final String search;
}

/// Номи/id бўйича қидирув (танланганлар чиқарилади), кўпи билан [limit] та.
List<SmDistrictOption> filterSmDistricts(
  List<SmDistrictOption> all,
  String query, {
  Set<String> exclude = const {},
  int limit = 20,
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  return all
      .where((o) => !exclude.contains(o.id) && (o.search.contains(q) || o.label.toLowerCase().contains(q)))
      .take(limit)
      .toList();
}

/// Таклиф формаси → `adminUpsertSupermarketOffer.offer` (сервер `OFFER_KEYS`).
class SmOfferDraft {
  SmOfferDraft({
    required this.groupId,
    required this.varietyId,
    required this.varietyNames,
    required this.qualityNames,
    required this.packLabel,
    required this.unit,
    required this.qtyStep,
    required this.weighed,
    required this.stock,
    required this.status,
    required this.price,
    this.name = '',
    this.packQty,
    this.packUnit = '',
    this.imageUrls = const [],
    this.attrs = const {},
  });

  /// Гуруҳ хусусиятлари (эга 2026-12-01): калит → қиймат матни (бўшлари юборилмайди).
  final Map<String, String> attrs;

  /// Таклиф расмлари (камида 1 та — эга 2026-12-01), биринчиси — асосий.
  final List<String> imageUrls;

  /// Қадоқ ичидаги миқдор (масалан 0.9) ва бирлиги (kg|l|piece) — «1 л — N сўм» учун (эга 2026-11-20).
  /// Иккаласи бирга ёки ҳеч бири.
  final num? packQty;
  final String packUnit;

  final String groupId;
  final String varietyId;
  final Map<String, String> varietyNames;
  final Map<String, String> qualityNames;
  final String packLabel;
  final String unit;
  final num qtyStep;
  final bool weighed;
  final num? stock;
  final String status;
  final int price;

  /// Бўш — сервер «гуруҳ + нав» дан ясайди.
  final String name;

  /// Сервер `validateOffer` кўзгуси (Кирилл матн).
  List<String> validate(SmTaxonomy taxonomy) => [
        if (taxonomy.group(groupId) == null) 'Гуруҳ таксономияда йўқ',
        if (!kSmIdRe.hasMatch(varietyId)) 'Нав ID: кичик лотин ҳарф билан бошланади (a-z, 0-9, _), 2–40 белги',
        if (!_allLangs(varietyNames)) 'Нав номи 3 тилда бўлиши шарт',
        if (qualityNames.isNotEmpty && !_allLangs(qualityNames)) 'Сифат — ё 3 тилда, ё бўш',
        if (packLabel.length > 40) 'Қадоқ ёрлиғи 40 белгигача',
        if (!kSmUnits.contains(unit)) 'Бирлик нотўғри',
        if (qtyStep <= 0 || smToMilli(qtyStep) <= 0 || smToMilli(qtyStep) > 1000000) 'Қадам 0 дан катта бўлсин',
        if (price <= 0) 'Нарх бутун сон, 0 дан катта',
        if (stock == null) 'Қолдиқни киритинг (0 — тугаган)',
        if (stock != null && stock! < 0) 'Қолдиқ манфий бўлмасин',
        if (!['active', 'out_of_stock', 'hidden'].contains(status)) 'Ҳолат нотўғри',
        if (packQty != null && (packQty! <= 0 || smToMilli(packQty!) <= 0)) 'Қадоқ миқдори 0 дан катта бўлсин',
        if (packQty != null && !kSmPackUnits.contains(packUnit)) 'Қадоқ бирлиги: кг, л ёки дона',
        if (packQty == null && packUnit.isNotEmpty) 'Қадоқ миқдорини киритинг (ёки бирликни бўш қолдиринг)',
        // Эга 2026-12-01: расм мажбурий — админ учун ҳам (сервер PHOTO_REQUIRED).
        if (!imageUrls.any((u) => u.trim().isNotEmpty)) 'Камида 1 та расм юкланг',
        for (final a in taxonomy.group(groupId)?.attrs ?? const <SmGroupAttr>[])
          if (a.required && (attrs[a.key] ?? '').trim().isEmpty) 'Мажбурий хусусият: ${a.name('uz_Cyrl')}',
      ];

  Map<String, dynamic> toOffer() => {
        'smGroupId': groupId,
        'smVariety': {'id': varietyId, 'names': varietyNames},
        if (qualityNames.isNotEmpty) 'smQuality': qualityNames,
        'packLabel': packLabel,
        'unit': unit,
        'qtyStep': qtyStep,
        'weighed': weighed,
        'stock': stock,
        'smStatus': status,
        'price': price,
        if (name.trim().isNotEmpty) 'name': name.trim(),
        if (packQty != null) 'packQty': packQty,
        if (packQty != null) 'packUnit': packUnit,
        'imageUrls': imageUrls.take(10).toList(),
        if (attrs.values.any((v) => v.trim().isNotEmpty))
          'smAttrs': {for (final e in attrs.entries) if (e.value.trim().isNotEmpty) e.key: e.value.trim()},
      };
}

class AdminSupermarketException implements Exception {
  const AdminSupermarketException(this.message, {this.details});
  final String message;

  /// Сервер `HttpsError.details` (`code`, `field`, `unknown`…) — тузилмали хато керак экранлар учун (масалан
  /// «Нарх назорати» созламаси майдони); йўқ — null. Матн ([message]) ўзгармайди.
  final Map<String, dynamic>? details;

  @override
  String toString() => message;
}

/// Сервер хатоси → админга Кирилл матн (`details.messages.uz_Cyrl` + валидатор `errors`).
String smAdminErrorText(String name, String grpcCode, Object? details) {
  if (details is Map) {
    final msg = details['messages'] is Map ? '${(details['messages'] as Map)['uz_Cyrl'] ?? ''}' : '';
    final errs = details['errors'] is List ? (details['errors'] as List).take(5).join('; ') : '';
    final code = '${details['code'] ?? grpcCode}';
    final head = msg.isNotEmpty ? msg : 'Сервер рад этди';
    return '$head ($code)${errs.isEmpty ? '' : ': $errs'}';
  }
  return 'Сервер рад этди ($name): $grpcCode';
}

/// Админ маълумот манбаи (тестда алмаштирилади).
class AdminSupermarketService {
  AdminSupermarketService({FirebaseFirestore? db, FirebaseFunctions? functions})
      : _dbOverride = db,
        _fnsOverride = functions;

  final FirebaseFirestore? _dbOverride;
  final FirebaseFunctions? _fnsOverride;
  FirebaseFirestore get _db => _dbOverride ?? FirebaseFirestore.instance;
  FirebaseFunctions get _fns => _fnsOverride ?? FirebaseFunctions.instance;

  Future<Map<String, dynamic>?> loadTaxonomyRaw() async =>
      (await _db.collection('taxonomy').doc('supermarket').get()).data();

  /// Сервер фақат `categories` калитини қабул қилади.
  Future<void> saveTaxonomy(List<dynamic> categories, int expectedVersion) => _call('adminSetSupermarketTaxonomy', {
        'taxonomy': {'categories': categories},
        'expectedVersion': expectedVersion,
      });

  Future<List<SmOffer>> loadOffers(SmTaxonomy tx) async {
    final snap = await _db.collection('platform_products').where('smGroupId', isGreaterThan: '').limit(2000).get();
    return [for (final d in snap.docs) SmOffer.fromMap(d.id, d.data(), group: tx.group('${d.data()['smGroupId']}'))];
  }

  /// Таклиф расми (эга 2026-12-01: камида 1 та мажбурий): файл танлаш → мавжуд `platform_images/` йўли (splash
  /// админи билан бир хил, Storage rules — каталог админи). Бекор қилинса — `null`.
  Future<String?> pickAndUploadOfferImage(String productId, int index) async {
    final res = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
    final f = res?.files.single;
    if (f?.bytes == null) return null;
    final ext = (f!.extension ?? 'jpg').toLowerCase();
    return BreadImageStorage().uploadPlatformImage(
      docId: 'sm_$productId',
      bytes: f.bytes!,
      contentType: ext == 'png' ? 'image/png' : ext == 'webp' ? 'image/webp' : 'image/jpeg',
      index: index,
    );
  }

  // ── Йўналишлар (эга 2026-12-01) ──

  /// `adminSetSupermarketDepartments` — бутун рўйхат (тартиб `order` бўйича). Янги версия қайтади.
  Future<int> saveDepartments(List<Map<String, dynamic>> departments, int expectedVersion) async {
    final r = await _callData('adminSetSupermarketDepartments', {'departments': departments, 'expectedVersion': expectedVersion});
    return (r['version'] as num?)?.toInt() ?? expectedVersion;
  }

  /// Сукут йўналиш номлари — иловадаги тил файлларидан (`sm_dept_<id>`), ягона манба; топилмаса — бўш.
  Future<Map<String, String>> defaultDepartmentNames(String id) async {
    final out = <String, String>{};
    for (final lang in const ['uz_Cyrl', 'uz_Latn', 'ru']) {
      try {
        final m = jsonDecode(await rootBundle.loadString('assets/lang/$lang.json'));
        final v = m is Map ? m['sm_dept_$id'] : null;
        if (v is String && v.trim().isNotEmpty) out[lang] = v.trim();
      } catch (e) {
        debugPrint('[SmAdmin] SM_DEPT_DEFAULT_NAME_FAILED $lang: $e');
      }
    }
    return out;
  }

  /// Йўналиш расми: файл танлаш → `platform_images/` (таклиф расми билан бир йўл). Бекор — `null`.
  Future<String?> pickAndUploadDepartmentImage(String departmentId) async {
    final res = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
    final f = res?.files.single;
    if (f?.bytes == null) return null;
    final ext = (f!.extension ?? 'jpg').toLowerCase();
    return BreadImageStorage().uploadPlatformImage(
      docId: 'sm_dept_$departmentId',
      bytes: f.bytes!,
      contentType: ext == 'png' ? 'image/png' : ext == 'webp' ? 'image/webp' : 'image/jpeg',
      index: 0,
    );
  }

  /// Гуруҳ расми (эга 2026-12-22): файл танлаш → узун томони ≤ 800 px, JPEG 80 (EXIF'сиз) → `platform_images/`
  /// (йўналиш расми билан бир жой, [smGroupImagePath]). Қайтади — `imageV` (юклаш вақти, ms); бекор — `null`.
  /// Тўлиқ URL эмас: 322 гуруҳда ҳужжат 200 KB чегарасидан ошарди (сервер `GROUP_KEYS` изоҳи).
  Future<int?> pickAndUploadGroupImage(String groupId) async {
    final res = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
    final f = res?.files.single;
    if (f?.bytes == null) return null;
    final jpeg = await compute(_groupJpeg, f!.bytes!);
    final v = DateTime.now().millisecondsSinceEpoch;
    await BreadImageStorage().uploadPlatformImage(docId: smGroupImageDocId(groupId, v), bytes: jpeg, contentType: 'image/jpeg');
    return v;
  }

  /// Расм ҳаволасини ясаш учун Storage bucket (Firebase ишга туширилмаган — тест — бўш).
  String get storageBucket => smStorageBucket();

  /// Янги таклиф ID (клиентда ясалади — қайта юбориш идемпотент; сервер `PRODUCT_ID_RE` 6–64).
  String newProductId() => _db.collection('platform_products').doc().id;

  Future<Map<String, dynamic>?> loadCost(String productId) async =>
      (await _db.collection('platform_products').doc(productId).collection('private').doc('cost').get()).data();

  Future<void> saveOffer({
    required String productId,
    required SmOfferDraft draft,
    int? purchasePrice,
    String? supplier,
  }) =>
      _call('adminUpsertSupermarketOffer', {
        'productId': productId,
        'offer': draft.toOffer(),
        if (purchasePrice != null) 'cost': {'purchasePrice': purchasePrice, 'supplier': supplier ?? ''},
      });

  /// Туман танлагич учун `geo_regions` + `geo_districts` (мавжуд [ServiceConfigRepository]; ўқиш очиқ).
  /// Хато — бўш рўйхат (майдон фақат id чипларини кўрсатади).
  Future<List<SmDistrictOption>> loadDistrictOptions() async {
    try {
      final repo = ServiceConfigRepository(db: _db);
      final regions = {for (final r in await repo.fetchRegions(activeOnly: false)) r.id: r};
      final out = <SmDistrictOption>[];
      for (final d in await repo.fetchAllDistricts(activeOnly: false)) {
        final r = regions[d.regionId];
        final rn = r?.nameFor('uz_Cyrl') ?? '';
        out.add(SmDistrictOption(
          id: d.id,
          label: rn.isEmpty ? d.nameFor('uz_Cyrl') : '${d.nameFor('uz_Cyrl')} ($rn)',
          search: [d.id, d.name, d.nameUz, d.nameRu, d.nameFor('uz_Cyrl')].join(' ').toLowerCase(),
        ));
      }
      out.sort((a, b) => a.label.compareTo(b.label));
      return out;
    } catch (_) {
      return const [];
    }
  }

  // ── Ҳамкор модели (эга 2026-11-28) ──

  /// Модерация навбати: ҳамкор таклифлари `smModeration == pending` (оммавий ўқиш; ёзиш — callable).
  Future<List<SmPartnerQueueItem>> partnerModerationQueue({int limit = 200}) async {
    final snap = await _db.collection('platform_products').where('smModeration', isEqualTo: 'pending').limit(limit).get();
    return [for (final d in snap.docs) SmPartnerQueueItem.fromMap(d.id, d.data())];
  }

  Future<void> moderateOffer(String productId, {required bool approve, String reason = ''}) =>
      _call('adminModerateSupermarketOffer', {'productId': productId, 'decision': approve ? 'approve' : 'reject', 'reason': reason});

  Future<bool> partnerAutoApprove() async =>
      ((await _db.collection('settings').doc('app').get()).data() ?? const {})['supermarketPartnerAutoApprove'] == true;

  /// Yagona moderatsiya rejimi callable'i (audit; ega 2026-11-28 audit C-1).
  Future<void> setPartnerAutoApprove(bool enabled) =>
      _call('adminSetModerationMode', {'mode': 'supermarketPartner', 'enabled': enabled});

  /// Намунага номзодлар: супермаркет таклифи, ҳамкорники эмас, ҳали намуна эмас (эски «AVA» маҳсулотлари).
  Future<List<String>> sampleCandidates() async {
    final snap = await _db.collection('platform_products').where('smGroupId', isGreaterThan: '').limit(2000).get();
    return [
      for (final d in snap.docs)
        if (d.data()['smPartnerKey'] == null && d.data()['smSample'] != true) d.id,
    ];
  }

  /// Сервер ≤ 200 тадан қабул қилади — бўлиб юборилади. → янгиланганлар сони.
  Future<int> setSample(List<String> productIds, {required bool sample}) async {
    var n = 0;
    for (var i = 0; i < productIds.length; i += 200) {
      final d = await _callData('adminSetSupermarketSample', {
        'productIds': productIds.sublist(i, i + 200 > productIds.length ? productIds.length : i + 200),
        'sample': sample,
      });
      n += (d['updated'] as num?)?.toInt() ?? 0;
    }
    return n;
  }

  Future<SmSettings> loadSettings() async =>
      SmSettings.fromMap((await _db.collection('settings').doc('supermarket').get()).data());

  Future<void> saveSettings(SmSettings s, {required int expectedVersion, required String reason}) =>
      _call('adminSetSupermarketSettings', {'settings': s.toMap(), 'expectedVersion': expectedVersion, 'reason': reason});

  /// Супермаркет буюртмалари: `type == 'platform'` ВА `subtype == 'supermarket'` (иккита тенглик —
  /// бир майдонли индекслар бирлашади); тартиб клиентда (композит индекс шарт эмас).
  Stream<List<Map<String, dynamic>>> watchOrders({int limit = 100}) => _db
      .collection('orders')
      .where('type', isEqualTo: 'platform')
      .where('subtype', isEqualTo: 'supermarket')
      .limit(limit)
      .snapshots()
      .map((s) => [for (final d in s.docs) {'id': d.id, ...d.data()}]..sort((a, b) => _ts(b).compareTo(_ts(a))));

  static int _ts(Map<String, dynamic> m) {
    final v = m['createdAt'];
    return v is Timestamp ? v.millisecondsSinceEpoch : 0;
  }

  Future<void> settleWeights(String orderId, List<({String productId, num actualQty})> lines) =>
      _call('adminSettleSupermarketWeights', {
        'orderId': orderId,
        'lines': [for (final l in lines) {'productId': l.productId, 'actualQty': l.actualQty}],
      });

  Future<void> removeLine(String orderId, String productId, String reason) =>
      _call('adminRemoveSupermarketLine', {'orderId': orderId, 'productId': productId, 'reason': reason});

  /// Олиш нуқталари (эга 2026-12-03 аудит «тузат»): янги буюртмаларда `orders/{id}/private/sm_pickups` (харидор кўрмасин;
  /// rules — админ ўқийди), эскиларида — буюртманинг ўзида `smPickups`.
  Future<List<Map<String, dynamic>>> loadPickups(Map<String, dynamic> order) async {
    final own = order['smPickups'];
    if (own is List && own.isNotEmpty) return [for (final p in own) if (p is Map) Map<String, dynamic>.from(p)];
    final s = await _db.collection('orders').doc('${order['id']}').collection('private').doc('sm_pickups').get();
    final raw = s.data()?['pickups'];
    return raw is List ? [for (final p in raw) if (p is Map) Map<String, dynamic>.from(p)] : const [];
  }

  /// Топшириш коди қулфини очиш (эга 2026-12-03 аудит «тузат»: 5 хатодан кейин). Аудит — серверда.
  Future<void> unlockDeliveryCode(String orderId) => _call('adminUnlockSmDeliveryCode', {'orderId': orderId});

  /// Етишмовчилик (2-босқич шартномаси): `adminReportSupermarketShortage({orderId, productId, availableQty,
  /// substitutes:[offerId]})` — admin/dispatcher; мижоз ўзи танлайди (respondSupermarketShortage).
  Future<void> reportShortage(String orderId, String productId, num availableQty, List<String> substitutes) =>
      _call('adminReportSupermarketShortage', {
        'orderId': orderId,
        'productId': productId,
        'availableQty': availableQty,
        'substitutes': substitutes,
      });

  /// Excel импорт (2-босқич; сервер cd02561a supermarket_import.js): template `{}` → `{fileName, base64}`;
  /// preview `{fileName, fileBase64, clientRequestId}` → `{batchId, duplicate, counts{total,ready,errors,create,update},
  /// rows[{row,sku,groupId,price,action,errors}]}`; confirm `{batchId}` → `{status done|partial, counts{created,updated,
  /// unchanged,error,pending}, rows}`.
  Future<({String fileName, Uint8List bytes})> importTemplate() async {
    final d = await _callData('adminSupermarketImportTemplate', const {});
    return (
      fileName: (d['fileName'] as String?) ?? 'ava_supermarket.xlsx',
      bytes: base64Decode((d['base64'] as String?) ?? ''),
    );
  }

  Future<SmImportPreview> importPreview({required String fileName, required Uint8List bytes, required String clientRequestId}) async =>
      SmImportPreview.fromMap(await _callData(
        'adminSupermarketImportPreview',
        {'fileName': fileName, 'fileBase64': base64Encode(bytes), 'clientRequestId': clientRequestId},
        timeout: const Duration(seconds: 130),
      ));

  Future<SmImportResult> importConfirm(String batchId) async => SmImportResult.fromMap(await _callData(
        'adminSupermarketImportConfirm',
        {'batchId': batchId},
        timeout: const Duration(seconds: 545),
      ));

  /// 3-босқич: харид режаси (фақат ҳисоб, сервер ҳеч нарса сотиб олмайди).
  Future<SmProcurementReport> procurementReport(String date) async =>
      SmProcurementReport.fromMap(await _callData('adminSupermarketProcurementReport', {'date': date}));

  /// 3-босқич: кунлик статистика (≤92 кун); [backfill] — етишмаган кунларни серверда ҳисоблаш (≤7, фақат admin).
  Future<SmStatsReport> stats({required String from, required String to, bool backfill = false}) async =>
      SmStatsReport.fromMap(await _callData('adminSupermarketStats', {
        'from': from,
        'to': to,
        if (backfill) 'backfill': true,
      }, timeout: const Duration(seconds: 120)));

  /// Курьерларга тўлов рўйхати (етказилган, slot.date оралиғи ≤92 кун; admin/superadmin).
  Future<SmCourierPayoutReport> courierPayouts({required String from, required String to}) async =>
      SmCourierPayoutReport.fromMap(await _callData('adminSupermarketCourierPayouts', {'from': from, 'to': to}));

  /// «Тўланди» белгиси (пул тизимда юрмайди — админ картага қўлда ўтказгандан кейин). [clientRequestId] — қайта
  /// юборишда иккинчи марта белгиланмасин.
  Future<Map<String, dynamic>> markCourierPaid({
    required String courierId,
    required List<String> orderIds,
    required String clientRequestId,
    String note = '',
  }) =>
      _callData('adminMarkSupermarketCourierPaid', {
        'courierId': courierId,
        'orderIds': orderIds,
        'clientRequestId': clientRequestId,
        if (note.trim().isNotEmpty) 'note': note.trim(),
      });

  /// Белгини қайтариш — фақат superadmin (сервер текширади), сабаб шарт.
  Future<void> unmarkCourierPaid(String orderId, String reason) =>
      _call('adminUnmarkSupermarketCourierPaid', {'orderId': orderId, 'reason': reason});

  // ── «Гуруч — деҳқондан тўғридан-тўғри» (эга 2026-11-29; сервер sm_farmer_direct.js) ──

  /// Шартномалар + тасдиқланган ҳамкорлар (`adminListSmFarmerContracts`).
  Future<({List<Map<String, dynamic>> contracts, List<Map<String, dynamic>> sellers, String todayKey})> farmerContracts() async {
    final r = await _callData('adminListSmFarmerContracts', const {});
    List<Map<String, dynamic>> maps(Object? v) => [for (final e in (v is List ? v : const [])) if (e is Map) Map<String, dynamic>.from(e)];
    return (contracts: maps(r['contracts']), sellers: maps(r['sellers']), todayKey: '${r['todayKey'] ?? ''}');
  }

  /// Шартномани ёзиш (сервер текширади: шакл, сотувчи тасдиқланган, туман → вилоят; тарих + аудит).
  Future<int> saveFarmerContract(String sellerId, Map<String, dynamic> contract) async =>
      ((await _callData('adminUpsertSmFarmerContract', {'sellerId': sellerId, 'contract': contract}))['version'] as num?)?.toInt() ?? 0;

  /// `settings/sm_farmer_direct` (админ ўқийди — rules; ёзиш фақат callable).
  Future<Map<String, dynamic>?> loadFarmerSettings() async =>
      (await _db.collection('settings').doc('sm_farmer_direct').get()).data();

  Future<void> saveFarmerSettings(Map<String, dynamic> settings, {required int expectedVersion}) =>
      _call('adminSetSmFarmerDirectSettings', {'settings': settings, 'expectedVersion': expectedVersion});

  /// «АВА махсус таклифи»: [untilMs] null — олиб ташлаш.
  Future<void> setSpecialOffer(String productId, {int? untilMs, num? volume, String note = ''}) =>
      _call('adminSetSmSpecialOffer', {'productId': productId, 'untilMs': untilMs, if (volume != null) 'volume': volume, 'note': note});

  // ── «AVA ҳамкори» (эга 2026-12-03): ҳамкорлар реестри, тўхтатиш, воситачилик ҳақи ставкалари ──

  /// `{partners:[…], counts:{total, active, suspended, offer_update, left}}` — сервер барча ҳамкорларни бир сўровда
  /// қайтаради (саҳифасиз, `limit(1000)`); ҳар ҳамкорда `offerAcceptedVersion`, `newerOfferAvailable`.
  Future<Map<String, dynamic>> listSmPartners() => _callData('adminListSmPartners', const {});

  /// status: active | suspended (тўхтатишда сабаб ≥ 3 белги — сервер текширади).
  Future<void> setSmPartnerStatus(String partnerId, String status, {String reason = ''}) =>
      _call('adminSetSmPartnerStatus', {'partnerId': partnerId, 'status': status, 'reason': reason});

  /// Авто/мануал (эга 2026-12-03): ҳамма ҳамкор тайёр бўлса буюртма курьерга ўзи чиқадими.
  Future<void> setSmPartnerFlow(bool autoReady) => _call('adminSetSmPartnerFlow', {'autoReady': autoReady});

  /// Қолдиқ огоҳлантириши (эга 2026-12-03): ҳамкор киритган миқдорнинг шу фоизи қолганда сотувчига хабар (1..90).
  Future<void> setSmLowStockPct(int pct) => _call('adminSetSmPartnerFlow', {'lowStockPct': pct});

  // ── Админ рухсати (эга 2026-12-25): телефон бўйича ҳамкор қўшиш, йўналишларни бошқариш ──

  /// Телефон → фойдаланувчи: `{ok, found, user:{uid, name, districtId, districtName}, partner:{state, grantedByAdmin,
  /// directionsAll, directions}|null}`. Ортиқча шахсий маълумот қайтмайди. [phone] — 9 ёки 12 рақам.
  Future<Map<String, dynamic>> findUserForSmGrant(String phone) => _callData('adminFindUserForSmGrant', {'phone': phone});

  /// Супермаркетда сотиш ҳуқуқини бериш (сервер: идемпотент, history + admin_audit `sm_partner_granted`).
  /// [directionsAll] бўлса рўйхат юборилмайди. Хатолар: USER_NOT_FOUND, DIRECTION_UNKNOWN, PARTNER_SUSPENDED.
  Future<Map<String, dynamic>> grantSmPartner({
    required String phone,
    required bool directionsAll,
    List<String> directions = const [],
    String note = '',
  }) =>
      _callData('adminGrantSmPartner', {
        'phone': phone,
        'directionsAll': directionsAll,
        'directions': directionsAll ? const <String>[] : directions,
        'note': note,
      });

  /// Ҳамкор йўналишларини ўзгартириш (исталган ҳамкор; сервер: history + admin_audit `sm_partner_directions_set`).
  Future<Map<String, dynamic>> setSmPartnerDirections(
    String partnerId, {
    required bool directionsAll,
    List<String> directions = const [],
  }) =>
      _callData('adminSetSmPartnerDirections', {
        'partnerId': partnerId,
        'directionsAll': directionsAll,
        'directions': directionsAll ? const <String>[] : directions,
      });

  /// Йўналишлар рўйхати (id + Кирилл ном) — `taxonomy/supermarket` ([SmTaxonomy.departments]: сервер бермаса — сукут
  /// рўйхат; номи йўқ бўлса — [defaultDepartmentNames], у ҳам йўқ — id).
  Future<List<({String id, String name})>> loadSmDirections() async {
    final tx = SmTaxonomy.fromMap(await loadTaxonomyRaw());
    final out = <({String id, String name})>[];
    for (final d in tx.departments) {
      var name = (d.names['uz_Cyrl'] ?? '').trim();
      if (name.isEmpty) name = (await defaultDepartmentNames(d.id))['uz_Cyrl'] ?? '';
      out.add((id: d.id, name: name.isEmpty ? d.id : name));
    }
    return out;
  }

  /// Ставкалар + танлов рўйхатлари (йўналиш/категория/гуруҳ номлари, ҳамкорлар).
  Future<Map<String, dynamic>> getSmCommission() => _callData('adminGetSmCommission', const {});

  /// rates: {defaultBps|null, departments{}, categories{}, groups{}, partners{}} — бутун bps (1 % = 100).
  Future<void> setSmCommission(int expectedVersion, Map<String, dynamic> rates) =>
      _call('adminSetSmCommissionRates', {'expectedVersion': expectedVersion, 'rates': rates});

  /// «AVA устамаси» (эга 2026-12-07): {markup{version, products{}, groups{}, categories{}}, maxBps, roundTo, truncated,
  /// categories[{id,names,groups[]}], products[{productId,name,groupId,categoryId,unit,weighed,partnerPrice,markupBps,markupLevel,
  /// markupAmount,finalPrice,stale}]}. Ҳисоб — серверда; экран фақат кўрсатади.
  Future<Map<String, dynamic>> getSmMarkup() => _callData('adminGetSmMarkup', const {});

  /// changes: [{level: 'products'|'groups'|'categories', id, bps|null}] — null = олиб ташлаш. → {version, changed, recompute, recomputeFailed}.
  Future<Map<String, dynamic>> setSmMarkup(int expectedVersion, List<Map<String, dynamic>> changes) =>
      _callData('adminSetSmMarkup', {'expectedVersion': expectedVersion, 'changes': changes});

  /// «Сотувчилар» (эга 2026-12-08): {sellers[{uid, name, legalForm, districtId, phoneLast4, productsCount, ordersCount,
  /// status, markupPct|null}], nextCursor}. Тўлиқ телефон ва СТИР рўйхатда йўқ — фақат [getSmSeller]да.
  Future<Map<String, dynamic>> listSmSellers({String? cursor, String? query}) => _callData('adminListSmSellers', {
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
        if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
      });

  /// Битта сотувчи: рўйхат майдонлари + phone, stir.
  Future<Map<String, dynamic>> getSmSeller(String uid) => _callData('adminGetSmSeller', {'uid': uid});

  /// Сотувчи устамаси: [pct] — фоиз (null — олиб ташлаш, гуруҳ/категорияга қайтади). → {version, ...}.
  Future<Map<String, dynamic>> setSmSellerMarkup({required String sellerUid, required num? pct, required int expectedVersion}) =>
      _callData('adminSetSmMarkup', {'level': 'seller', 'sellerUid': sellerUid, 'pct': pct, 'expectedVersion': expectedVersion});

  /// Барча таклифлар харидор нархини жорий устамадан қайта ҳисоблаш (идемпотент).
  Future<Map<String, dynamic>> recomputeSmBuyerPrices() => _callData('adminRecomputeSmBuyerPrices', const {});

  /// Хизмат ҳудудлари (эга 2026-12-03): {overrides{districtId: regionId}, version, regions[{id,name}], districts[{id,name,regionId}]}.
  Future<Map<String, dynamic>> getSmServiceRegions() => _callData('adminGetSmServiceRegions', const {});

  Future<Map<String, dynamic>> setSmServiceRegions(int expectedVersion, Map<String, String> overrides) =>
      _callData('adminSetSmServiceRegions', {'expectedVersion': expectedVersion, 'overrides': overrides});

  // ── «Нарх назорати» (эга 2026-12-14; сервер sm_price_index.js — белгилар ҳар кеча 02:50) ──

  /// Шубҳали арзон нархлар: [view] 'open' | 'reviewed' | 'closed' (охирги 30 кун), [limit] 1..100 →
  /// {view, counts{open, reviewed, closed}, flags[…]}. Ўқиш ва ҳисоб — серверда; экран фақат кўрсатади.
  Future<Map<String, dynamic>> listSmPriceFlags({required String view, int limit = 100}) =>
      _callData('adminListSmPriceFlags', {'view': view, 'limit': limit});

  /// Админ қарори: [decision] 'ok' (нарх тўғри) | 'hide' (таклифни яшириш — фақат ҳамкор таклифи) → {changed, status}.
  /// Хатолар: FLAG_NOT_ACTIVE, NOT_PARTNER_OFFER, INVALID_REQUEST.
  Future<Map<String, dynamic>> reviewSmPriceFlag(String productId, String decision) =>
      _callData('adminReviewSmPriceFlag', {'productId': productId, 'decision': decision});

  /// {settings{enabled, outlierPct, lowDataBelow, historyDays, minSellers, varietyMinOffers, excludeGroupIds}, problems,
  /// defaults, raw}.
  Future<Map<String, dynamic>> getSmPriceIndexSettings() => _callData('adminGetSmPriceIndexSettings', const {});

  /// Фақат ўзгарган калитлар → {changed, settings}. Хато INVALID_SETTINGS — details {field, unknown?}.
  Future<Map<String, dynamic>> setSmPriceIndexSettings(Map<String, dynamic> settings) =>
      _callData('adminSetSmPriceIndexSettings', {'settings': settings});

  /// Вилоят номлари (uz_Cyrl) — [loadDistrictOptions] билан бир манба (`geo_regions`, [ServiceConfigRepository]).
  /// Хато — бўш (экран вилоят id'сини кўрсатади).
  Future<Map<String, String>> loadRegionNames() async {
    try {
      final regions = await ServiceConfigRepository(db: _db).fetchRegions(activeOnly: false);
      return {for (final r in regions) r.id: r.nameFor('uz_Cyrl')};
    } catch (e) {
      debugPrint('[SmAdmin] SM_REGION_NAMES_FAILED: $e');
      return const {};
    }
  }

  Future<void> _call(String name, Map<String, dynamic> data) => _callData(name, data);

  Future<Map<String, dynamic>> _callData(String name, Map<String, dynamic> data, {Duration? timeout}) async {
    try {
      final r = await _fns
          .httpsCallable(name, options: timeout == null ? null : HttpsCallableOptions(timeout: timeout))
          .call<Object?>(data);
      return r.data is Map ? Map<String, dynamic>.from(r.data as Map) : const {};
    } on FirebaseFunctionsException catch (e) {
      final d = e.details;
      throw AdminSupermarketException(smAdminErrorText(name, e.code, d), details: d is Map ? Map<String, dynamic>.from(d) : null);
    }
  }
}

/// Сервер чегараси: `supermarket_import.js` Улгуржи `LIMITS.maxFileBytes`ни ишлатади (CONFIRMED, 2026-11-28: 7 МБ) —
/// клиентда ҳам ягона манба [WholesaleImportService.maxFileBytes].
const kSmImportMaxBytes = WholesaleImportService.maxFileBytes;

/// Админ матнлари учун МБ (масалан «7 МБ гача»).
const kSmImportMaxMb = kSmImportMaxBytes ~/ (1024 * 1024);

int _i(Object? v) => v is num ? v.toInt() : 0;

/// Импорт қатори: Excel қатор рақами, калит (`productId`|`sku`|`id`), ном, амал/ҳолат, хатолар.
class SmImportRow {
  const SmImportRow({
    required this.row,
    required this.key,
    required this.title,
    required this.status,
    this.groupId = '',
    this.price,
    this.errors = const [],
  });

  final String groupId;
  final int? price;

  final int row;
  final String key;
  final String title;
  final String status;
  final List<String> errors;

  bool get isError => status == 'error' || errors.isNotEmpty;

  factory SmImportRow.fromMap(Map m) => SmImportRow(
        row: _i(m['row']),
        key: '${m['productId'] ?? m['sku'] ?? m['id'] ?? ''}',
        title: '${m['title'] ?? m['name'] ?? m['groupId'] ?? ''}',
        groupId: '${m['groupId'] ?? ''}',
        price: m['price'] is num ? (m['price'] as num).toInt() : null,
        status: '${m['action'] ?? m['status'] ?? ''}',
        errors: m['errors'] is List ? [for (final e in m['errors'] as List) '$e'] : const [],
      );
}

List<SmImportRow> _rows(Object? v) => v is List ? [for (final m in v) if (m is Map) SmImportRow.fromMap(m)] : const [];

class SmImportPreview {
  const SmImportPreview({
    required this.batchId,
    required this.total,
    this.ready = 0,
    this.duplicate = false,
    required this.errors,
    required this.create,
    required this.update,
    required this.unchanged,
    required this.rows,
  });

  final String batchId;
  final int total;
  final int ready;

  /// Ўша `clientRequestId` қайта юборилди — сервер аввалги партияни қайтарди.
  final bool duplicate;
  final int errors;
  final int create;
  final int update;
  final int unchanged;
  final List<SmImportRow> rows;

  bool get canConfirm => batchId.isNotEmpty && create + update > 0;
  List<SmImportRow> get errorRows => rows.where((r) => r.isError).toList();

  factory SmImportPreview.fromMap(Map<String, dynamic> d) {
    final c = d['counts'] is Map ? d['counts'] as Map : const {};
    return SmImportPreview(
      batchId: '${d['batchId'] ?? ''}',
      total: _i(c['total']),
      ready: _i(c['ready']),
      duplicate: d['duplicate'] == true,
      errors: _i(c['errors'] ?? c['error']),
      create: _i(c['create']),
      update: _i(c['update']),
      unchanged: _i(c['unchanged']),
      rows: _rows(d['rows']),
    );
  }
}

class SmImportResult {
  const SmImportResult({
    required this.status,
    required this.created,
    required this.updated,
    required this.unchanged,
    required this.failed,
    this.pending = 0,
    required this.rows,
  });

  /// Ҳали ёзилмаган (`partial` бўлса — «Давом эттириш»).
  final int pending;

  /// `done` | `partial` (вақт тугади — «Давом эттириш» ўша batchId билан).
  final String status;
  final int created;
  final int updated;
  final int unchanged;
  final int failed;
  final List<SmImportRow> rows;

  bool get isPartial => status == 'partial';
  List<SmImportRow> get errorRows => rows.where((r) => r.isError).toList();

  factory SmImportResult.fromMap(Map<String, dynamic> d) {
    final c = d['counts'] is Map ? d['counts'] as Map : const {};
    return SmImportResult(
      status: '${d['status'] ?? ''}',
      created: _i(c['created']),
      updated: _i(c['updated']),
      unchanged: _i(c['unchanged']),
      failed: _i(c['error'] ?? c['errors']),
      pending: _i(c['pending']),
      rows: _rows(d['rows']),
    );
  }
}

/// Етишмовчилик формаси текшируви (Кирилл матн; бўш — тўғри). Сервер ҳам текширади.
List<String> smShortageAdminProblems({required num orderedQty, required num? availableQty, required List<String> substitutes}) => [
      if (availableQty == null || availableQty < 0) 'Мавжуд миқдор — 0 ёки мусбат сон',
      if (availableQty != null && availableQty >= orderedQty) 'Мавжуд миқдор буюртмадагидан кам бўлиши керак',
      if (substitutes.length > 3) 'Ўрнини босувчи — кўпи билан 3 та',
      if (substitutes.toSet().length != substitutes.length) 'Ўрнини босувчи такрорланмасин',
    ];

/// Модерация навбатидаги ҳамкор таклифи (эга 2026-11-28). Сотувчи телефони ЙЎҚ (калит; сотувчи — private/partner).
class SmPartnerQueueItem {
  const SmPartnerQueueItem({
    required this.productId,
    required this.name,
    required this.price,
    required this.groupId,
    required this.partnerKey,
    this.imageUrl = '',
    this.stock,
    this.priceHold = false,
  });
  final String productId;
  final String name;
  final int price;
  final String groupId;
  final String partnerKey;
  final String imageUrl;
  final num? stock;

  /// «Нарх назорати»да админ «Таклифни яшириш» қилган (эга 2026-12-14): таклиф ҳужжатидаги `smPriceHold == true`.
  /// Майдон сервер (adminReviewSmPriceFlag 'hide') ёзади — йўқ/бошқа тур — false.
  final bool priceHold;

  factory SmPartnerQueueItem.fromMap(String id, Map<String, dynamic> d) => SmPartnerQueueItem(
        productId: id,
        name: '${d['name'] ?? ''}',
        price: (d['price'] as num?)?.toInt() ?? 0,
        groupId: '${d['smGroupId'] ?? ''}',
        partnerKey: '${d['smPartnerKey'] ?? ''}',
        imageUrl: '${d['imageUrl'] ?? ''}',
        stock: d['stock'] is num ? d['stock'] as num : null,
        priceHold: d['smPriceHold'] == true,
      );
}
