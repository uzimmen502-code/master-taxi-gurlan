import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/firebase_functions_client.dart';
import '../../../core/utils/formatters.dart' show canonicalPhoneId;
import '../../admin_web/services/admin_supermarket_service.dart' show SmImportPreview, SmImportResult;
import '../domain/sm_offer.dart' show kSmPackKinds, kSmPackUnits;
import '../domain/sm_taxonomy.dart' show SmGroupAttr, SmTaxonomy;
import '../domain/sm_units.dart' show kSmUnits;
import '../../tv_market/models/product_video.dart';
import '../../wholesale/services/wholesale_import_service.dart' show WholesaleImportService;
import 'sm_partner_registration.dart' show SmPartnerRegInfo;

/// «AVA Супермаркет» ҳамкори (эга 2026-11-28, а-вариант): тасдиқланган Улгуржи сотувчиси ўз таклифларини супермаркетга
/// чиқаради. Ҳаммаси серверда (`supermarket.js` partner* callable'лари): эгалик, модерация, нарх бутун сўм.
/// Харидор «AVA Супермаркет»ни кўради; ҳамкорга тўлов КЕЙИНГА қолдирилган.

int _i(Object? v) => v is num ? v.toInt() : 0;

/// Шаклда сонни кўрсатиш: бутун — нуқтасиз (5), касрли — 1.5.
String smFormatNum(num v) => v == v.roundToDouble() ? '${v.toInt()}' : '$v';
String _s(Object? v) => v == null ? '' : '$v';

class SmPartnerOffer {
  const SmPartnerOffer({
    required this.productId,
    required this.sku,
    required this.name,
    required this.price,
    required this.groupId,
    this.stock,
    this.varietyNames = const {},
    this.qualityNames = const {},
    this.packLabel = '',
    this.unit = '',
    this.qtyStep,
    this.weighed = false,
    this.partnerStatus = 'active',
    this.moderation = 'pending',
    this.moderationReason = '',
    this.varietyId = '',
    this.description = '',
    this.imageUrls = const [],
    this.harvestYear,
    this.packs = const [],
    this.minQty,
    this.attrs = const {},
    this.waitCount = 0,
    this.packQty,
    this.packUnit = '',
    this.packKind = '',
    this.status = '',
    this.video,
  });

  /// Сервер ҳолати (`smStatus`: active | out_of_stock | hidden) — модерация ва автоматик «тугади»ни ҳисобга олади
  /// (кабинет ҳолат белгиси учун, эга 2026-12-07). Ҳамкор танлови — [partnerStatus].
  final String status;

  /// Маҳсулот видеоси белгиси (эга 2026-12-07): `partnerListSupermarketOffers` ҳар таклифга `video` ни қайтаради ёки
  /// `null`. Фақат ўқилади — [smPartnerOfferFromForm]/[smPartnerOfferWithStatus] уни ЮБОРМАЙДИ (сервер ёзади).
  final ProductVideoRef? video;

  /// «1 қоп / пачка / …» нархи (эга 2026-12-03): ичидаги миқдор + бирлиги (kg | l | piece) + тури ([kSmPackKinds]).
  final num? packQty;
  final String packUnit;
  final String packKind;

  /// «Келганда хабар беринг» навбатидаги харидорлар (сервер `smWaitCount`, эга 2026-12-03).
  final int waitCount;

  /// Гуруҳ хусусиятлари (эга 2026-12-01, сервер `smAttrs`): калит → қиймат матни.
  final Map<String, String> attrs;

  /// «Гуруч — деҳқондан» (эга 2026-11-29): ҳақиқий сурат ва сифат тавсифи, ҳосил йили, қадоқлар, энг кам буюртма.
  final String description;
  final List<String> imageUrls;
  final int? harvestYear;
  final List<num> packs;
  final num? minQty;

  final String productId;
  final String sku;
  final String name;
  final int price;
  final String groupId;
  final num? stock;
  final String varietyId;
  final Map<String, String> varietyNames;
  final Map<String, String> qualityNames;
  final String packLabel;
  final String unit;
  final num? qtyStep;
  final bool weighed;

  /// Ҳамкор танлаган ҳолат (active | out_of_stock | hidden).
  final String partnerStatus;

  /// pending | approved | rejected — харидорга фақат approved кўринади.
  final String moderation;
  final String moderationReason;

  static Map<String, String> _names(Object? v) => {
        if (v is Map)
          for (final e in v.entries)
            if (e.value is String) '${e.key}': e.value as String,
      };

  factory SmPartnerOffer.fromMap(Map m) {
    final v = m['smVariety'] is Map ? m['smVariety'] as Map : const {};
    return SmPartnerOffer(
      productId: _s(m['productId']),
      sku: _s(m['sku']),
      name: _s(m['name']),
      price: _i(m['price']),
      groupId: _s(m['smGroupId']),
      stock: m['stock'] is num ? m['stock'] as num : null,
      varietyId: _s(v['id']),
      varietyNames: _names(v['names']),
      qualityNames: _names(m['smQuality']),
      packLabel: _s(m['packLabel']),
      unit: _s(m['unit']),
      qtyStep: m['qtyStep'] is num ? m['qtyStep'] as num : null,
      weighed: m['weighed'] == true,
      partnerStatus: _s(m['smPartnerStatus']).isEmpty ? 'active' : _s(m['smPartnerStatus']),
      moderation: _s(m['smModeration']).isEmpty ? 'pending' : _s(m['smModeration']),
      moderationReason: _s(m['smModerationReason']),
      description: _s(m['description']),
      imageUrls: m['imageUrls'] is List
          ? [for (final u in m['imageUrls'] as List) if (u is String && u.isNotEmpty) u]
          : (_s(m['imageUrl']).isEmpty ? const [] : [_s(m['imageUrl'])]),
      harvestYear: m['smHarvestYear'] is num ? (m['smHarvestYear'] as num).toInt() : null,
      packs: m['smPacks'] is List ? [for (final v in m['smPacks'] as List) if (v is num) v] : const [],
      minQty: m['smMinQty'] is num ? m['smMinQty'] as num : null,
      attrs: m['smAttrs'] is Map
          ? {for (final e in (m['smAttrs'] as Map).entries) if (e.value != null) '${e.key}': '${e.value}'}
          : const {},
      waitCount: _i(m['smWaitCount']),
      packQty: m['packQty'] is num ? m['packQty'] as num : null,
      packUnit: _s(m['packUnit']),
      packKind: kSmPackKinds.contains(m['packKind']) ? m['packKind'] as String : '',
      status: _s(m['smStatus']),
      video: ProductVideoRef.fromMap(m['video']),
    );
  }
}

/// Ҳамкор буюртмаси (сервер `partnerListSupermarketOrders`, эга 2026-12-03): фақат ўз қаторлари, харидор маълумоти йўқ.
class SmPartnerOrder {
  const SmPartnerOrder({
    required this.orderId,
    required this.no,
    required this.status,
    this.createdAt,
    this.ready = false,
    this.partsTotal = 1,
    this.partsReady = 0,
    this.weighPending = false,
    this.allReady = false,
    this.lines = const [],
  });

  /// Ҳамма ҳамкор тайёр (мануал режимда диспетчер курьерга чиқаради).
  final bool allReady;

  final String orderId;
  final String no;
  final String status;
  final DateTime? createdAt;
  final bool ready;
  final int partsTotal;
  final int partsReady;
  final bool weighPending;
  final List<SmPartnerOrderLine> lines;

  /// Ҳамкор ҳали «Тайёр» боса оладими (сервер PART_READY_ORDER_STATUSES билан бир хил).
  bool get canMarkReady => !ready && (status == 'new' || status == 'accepted');

  /// Етишмовчилик жавоби кутилмоқда — «Тайёр» вақтинча йўқ (сервер LINE_SHORTAGE_PENDING).
  bool get shortagePending => lines.any((l) => !l.removed && l.shortage == 'pending');

  /// «Тайёр» олдидан вазн киритиладиган қаторлар (тортиладиган, ҳали тортилмаган).
  List<SmPartnerOrderLine> get toWeigh => [for (final l in lines) if (l.needsWeight) l];

  /// Ҳамкорга кўринадиган ҳолат калити (lang `smpo_state_*`).
  String get stateKey {
    if (status == 'rejected' || status == 'cancelled') return 'smpo_state_cancelled';
    if (status == 'delivered') return 'smpo_state_delivered';
    if (status == 'in_delivery' || status == 'courier') return 'smpo_state_courier';
    if (status == 'ready') return 'smpo_state_waiting_courier';
    return ready ? 'smpo_state_ready' : 'smpo_state_prepare';
  }

  factory SmPartnerOrder.fromMap(Map m) => SmPartnerOrder(
        orderId: _s(m['orderId']),
        no: _s(m['no']),
        status: _s(m['status']),
        createdAt: m['createdAtMs'] is num ? DateTime.fromMillisecondsSinceEpoch((m['createdAtMs'] as num).toInt()) : null,
        ready: m['ready'] == true,
        partsTotal: _i(m['partsTotal']) > 0 ? _i(m['partsTotal']) : 1,
        partsReady: _i(m['partsReady']),
        weighPending: m['weighPending'] == true,
        allReady: m['allReady'] == true,
        lines: [
          for (final l in (m['lines'] is List ? m['lines'] as List : const []))
            if (l is Map) SmPartnerOrderLine.fromMap(l),
        ],
      );
}

/// Ҳамкор буюртмасидаги ўз қатори (эга 2026-12-03): вазн (тортиладиган) ва етишмовчилик ҳолати билан.
class SmPartnerOrderLine {
  const SmPartnerOrderLine({
    required this.name,
    this.productId = '',
    this.qty,
    this.unit = '',
    this.removed = false,
    this.weighed = false,
    this.actualQty,
    this.maxQty,
    this.qtyStep,
    this.shortage,
  });

  final String productId;
  final String name;
  final num? qty;
  final String unit;
  final bool removed;
  final bool weighed;
  final num? actualQty;

  /// Тортишда рухсат этилган энг кўп вазн (сервер ҳисоблайди).
  final num? maxQty;
  final num? qtyStep;

  /// pending | substituted | reduced | removed | admin_removed | null.
  final String? shortage;

  bool get needsWeight => weighed && !removed && actualQty == null;

  factory SmPartnerOrderLine.fromMap(Map l) => SmPartnerOrderLine(
        productId: _s(l['productId']),
        name: _s(l['name']),
        qty: l['qty'] is num ? l['qty'] as num : null,
        unit: _s(l['unit']),
        removed: l['removed'] == true,
        weighed: l['weighed'] == true,
        actualQty: l['actualQty'] is num ? l['actualQty'] as num : null,
        maxQty: l['maxQty'] is num ? l['maxQty'] as num : null,
        qtyStep: l['qtyStep'] is num ? l['qtyStep'] as num : null,
        shortage: l['shortage'] is String && (l['shortage'] as String).isNotEmpty ? l['shortage'] as String : null,
      );
}

/// Вазн матни → сон (соф): «2,5» → 2.5; 0 дан катта ва [max] дан ошмаса — сон, акс ҳолда null.
num? smParseWeight(String raw, {num? max}) {
  final v = num.tryParse(raw.trim().replaceAll(',', '.'));
  if (v == null || v <= 0) return null;
  if (max != null && v > max) return null;
  // 3 хонагача каср (сервер мили бирлик).
  if ((v * 1000 - (v * 1000).roundToDouble()).abs() > 1e-6) return null;
  return v;
}

/// `partnerGetSmFarmerOffer` жавоби: оферта версияси, матн (3 тил, бандлар), жорий шартнома (ёки null).
class SmFarmerOfferInfo {
  const SmFarmerOfferInfo({required this.offerVersion, required this.text, this.contract, this.profile = const {}});

  final String offerVersion;
  final Map<String, List<String>> text;
  final Map<String, dynamic>? contract;

  /// Профилдан олинадиган (имзоланадиган) маълумот: farmName, sellerType, grownArea, pickup, missing[].
  final Map<String, dynamic> profile;

  /// Профилда етишмаётганлар: name | address | district | location.
  List<String> get missing => profile['missing'] is List ? [for (final m in profile['missing'] as List) '$m'] : const [];

  bool get active => contract?['active'] == true;
  String get status => '${contract?['status'] ?? ''}';

  /// Жорий версияни тасдиқлаганми (версия ўзгарса — қайта тасдиқ керак).
  bool get acceptedCurrent => contract != null && contract!['offerVersion'] == offerVersion;

  List<String> textFor(String lang) => text[lang] ?? text['uz_Cyrl'] ?? const [];

  factory SmFarmerOfferInfo.fromMap(Map m) {
    final t = m['text'] is Map ? m['text'] as Map : const {};
    return SmFarmerOfferInfo(
      offerVersion: _s(m['offerVersion']),
      text: {for (final e in t.entries) if (e.value is List) '${e.key}': [for (final s in e.value as List) '$s']},
      contract: m['contract'] is Map ? Map<String, dynamic>.from(m['contract'] as Map) : null,
      profile: m['profile'] is Map ? Map<String, dynamic>.from(m['profile'] as Map) : const {},
    );
  }
}

/// Шакл маълумоти → сервер `offer` (соф; тест учун). Хатолар — lang калитлари.
({Map<String, dynamic> offer, List<String> problems}) smPartnerOfferFromForm({
  required String sku,
  required String groupId,
  required String varietyId,
  required Map<String, String> varietyNames,
  required Map<String, String> qualityNames,
  required String packLabel,
  required String price,
  required String stock,
  required String status,
  String unit = '',
  String description = '',
  List<String> imageUrls = const [],
  String harvestYear = '',
  String packs = '',
  String minQty = '',
  Map<String, String> attrs = const {},
  List<SmGroupAttr> groupAttrs = const [],
  String packQty = '',
  String packUnit = '',
  String packKind = '',
}) {
  // «Нарх нимага? — 1 қадоқ» (эга 2026-12-03): бирлик `pack`, қадоқдаги миқдор + бирлиги, бутун қадоқ сотилади.
  final byPack = packUnit.isNotEmpty;
  final pq = byPack ? num.tryParse(packQty.trim().replaceAll(',', '.')) : null;
  // Гуруҳ хусусиятлари (эга 2026-12-01): фақат таърифланганлари, бўшлари юборилмайди; мажбурийси бўш — хато.
  final attrOut = <String, String>{
    for (final a in groupAttrs)
      if ((attrs[a.key] ?? '').trim().isNotEmpty) a.key: attrs[a.key]!.trim(),
  };
  final attrMissing = groupAttrs.any((a) => a.required && !attrOut.containsKey(a.key));
  final p = int.tryParse(price.replaceAll(RegExp(r'[\s ]'), ''));
  final st = num.tryParse(stock.trim().replaceAll(',', '.'));
  // Деҳқон қўшимчалари (ихтиёрий; сервер validateOfferExtras ҳам текширади).
  final hy = harvestYear.trim().isEmpty ? null : int.tryParse(harvestYear.trim());
  final packList = packs.trim().isEmpty
      ? const <num>[]
      : [for (final s in packs.split(RegExp(r'[,;\s]+'))) if (s.isNotEmpty) num.tryParse(s.replaceAll(',', '.')) ?? -1];
  final mq = minQty.trim().isEmpty ? null : num.tryParse(minQty.trim().replaceAll(',', '.'));
  final packsOk = packList.length <= 6 &&
      packList.every((v) => v > 0) &&
      [for (var i = 1; i < packList.length; i++) packList[i] > packList[i - 1]].every((x) => x);
  final quality = {for (final e in qualityNames.entries) if (e.value.trim().isNotEmpty) e.key: e.value.trim()};
  final problems = [
    if (!RegExp(r'^[A-Za-z0-9_-]{1,40}$').hasMatch(sku.trim())) 'smp_err_sku',
    if (groupId.isEmpty) 'smp_err_group',
    if (!RegExp(r'^[a-z0-9_]{1,40}$').hasMatch(varietyId.trim())) 'smp_err_variety_id',
    for (final l in const ['uz_Cyrl', 'uz_Latn', 'ru'])
      if ((varietyNames[l] ?? '').trim().isEmpty) 'smp_err_variety_name',
    if (quality.isNotEmpty && (quality.length != 3 || quality.values.any((v) => v.length > 30))) 'smp_err_quality',
    if (p == null || p <= 0) 'smp_err_price',
    if (st == null || st < 0) 'smp_err_stock',
    // Бирлик ихтиёрий: бўш — гуруҳники (сервер offer.unit || group.unit); фақат kSmUnits (сервер ҳам текширади).
    if (unit.trim().isNotEmpty && !kSmUnits.contains(unit.trim())) 'smp_err_unit',
    if (byPack && !kSmPackKinds.contains(packKind)) 'smp_err_pack_kind',
    if (byPack && (pq == null || pq <= 0 || pq > 100000 || !kSmPackUnits.contains(packUnit))) 'smp_err_pack_qty',
    if (harvestYear.trim().isNotEmpty && (hy == null || hy < 2000 || hy > 2100)) 'smp_err_harvest_year',
    if (!packsOk) 'smp_err_packs',
    if (minQty.trim().isNotEmpty && (mq == null || mq <= 0)) 'smp_err_min_qty',
    if (description.length > 1000) 'smp_err_description',
    // Эга 2026-12-01: камида 1 та расм мажбурий (сервер ҳам PHOTO_REQUIRED билан рад этади).
    if (!imageUrls.any((u) => u.trim().isNotEmpty)) 'smp_err_photo_required',
    if (attrMissing) 'smp_err_attr_required',
  ];
  return (
    offer: {
      'smGroupId': groupId,
      'smVariety': {
        'id': varietyId.trim(),
        'names': {for (final l in const ['uz_Cyrl', 'uz_Latn', 'ru']) l: (varietyNames[l] ?? '').trim()},
      },
      if (quality.length == 3) 'smQuality': quality,
      if (packLabel.trim().isNotEmpty) 'packLabel': packLabel.trim(),
      if (byPack) ...{
        'unit': 'pack',
        'packQty': pq ?? 0,
        'packUnit': packUnit,
        if (kSmPackKinds.contains(packKind)) 'packKind': packKind,
        'qtyStep': 1,
        'weighed': false,
      } else if (kSmUnits.contains(unit.trim()))
        'unit': unit.trim(),
      'price': p ?? 0,
      'stock': st ?? 0,
      'smStatus': const ['active', 'out_of_stock', 'hidden'].contains(status) ? status : 'active',
      'description': description.trim(),
      'imageUrls': imageUrls.take(10).toList(),
      if (hy != null) 'smHarvestYear': hy,
      if (packList.isNotEmpty && packsOk) 'smPacks': packList,
      if (mq != null && mq > 0) 'smMinQty': mq,
      if (groupAttrs.isNotEmpty) 'smAttrs': attrOut,
    },
    problems: problems.toSet().toList(),
  );
}

/// Бозор/Улгуржи маҳсулотидан «ҳамкорлик орқали кўчириш» (эга 2026-12-03): Супермаркет маҳсулот шаклига ўтадиганлар.
/// Супермаркет гуруҳи, миқдор, қадоқ — сотувчи ўзи танлайди (бозор категорияси Супермаркет гуруҳига мос эмас).
class SmOfferPrefill {
  const SmOfferPrefill({this.name = '', this.description = '', this.price = 0, this.imageUrls = const [], this.unit = ''});

  final String name;
  final String description;
  final int price;
  final List<String> imageUrls;

  /// Нарх бирлиги (Супермаркетдан бозорга, эга 2026-12-13 2c): таклиф `unit` ёки гуруҳ бирлиги (`kg`, `piece`, `pack`…).
  /// Бозор шакли нархни фақат шу бирлик бозорда бўлса олади — 5 кг қоп нархи «1 кг» бўлиб қолмасин. Бўш — номаълум.
  final String unit;
}

/// Кабинетдаги воситачилик ҳақи (эга 2026-12-03 аудит «тузат»): сервер `resolveCommission` тартиби — ҳамкор > гуруҳ >
/// категория > йўналиш > умумий. Ҳамкор махсуси бўлса — битта фоиз; акс ҳолда ҳар танланган йўналиш учун шу йўналиш
/// гуруҳларидаги энг кам–энг кўп ставка. → [(departmentId, minBps, maxBps)]; ставка йўқ — рўйхатда йўқ.
List<(String, int, int)> smPartnerRateRanges(Map rates, SmTaxonomy tx, List<String> directions) {
  int? bps(Object? v) => v is num ? v.toInt() : null;
  int? at(String level, String id) => rates[level] is Map ? bps((rates[level] as Map)[id]) : null;
  final partner = bps(rates['partnerBps']);
  final def = bps(rates['defaultBps']);
  final out = <(String, int, int)>[];
  for (final d in tx.departments) {
    if (!directions.contains(d.id)) continue;
    final values = <int>[];
    if (partner != null) {
      values.add(partner);
    } else {
      final depRate = at('departments', d.id) ?? def;
      final cats = tx.categoriesOf(d);
      for (final c in cats) {
        final catRate = at('categories', c.id) ?? depRate;
        if (c.groups.isEmpty && catRate != null) values.add(catRate);
        for (final g in c.groups) {
          final r = at('groups', g.id) ?? catRate;
          if (r != null) values.add(r);
        }
      }
      if (cats.isEmpty && depRate != null) values.add(depRate);
    }
    if (values.isEmpty) continue;
    values.sort();
    out.add((d.id, values.first, values.last));
  }
  return out;
}

/// Мавжуд таклиф → сервер `offer`, фақат ҳолат янги (эга 2026-12-03: яшириш/қайтариш рўйхат менюсида). Мазмун
/// сақланган қийматлардан айнан қайтарилади — сервер қайта модерацияга юбормасин (ном ҳам юборилади).
Map<String, dynamic> smPartnerOfferWithStatus(SmPartnerOffer o, String status) => {
      if (o.name.isNotEmpty) 'name': o.name,
      'smGroupId': o.groupId,
      'smVariety': {'id': o.varietyId, 'names': o.varietyNames},
      if (o.qualityNames.length == 3) 'smQuality': o.qualityNames,
      if (o.packLabel.isNotEmpty) 'packLabel': o.packLabel,
      if (kSmUnits.contains(o.unit)) 'unit': o.unit,
      if (o.packQty != null && kSmPackUnits.contains(o.packUnit)) ...{
        'packQty': o.packQty,
        'packUnit': o.packUnit,
        if (o.packKind.isNotEmpty) 'packKind': o.packKind,
      },
      if (o.qtyStep != null) 'qtyStep': o.qtyStep,
      'weighed': o.weighed,
      'price': o.price,
      'stock': o.stock ?? 0,
      'smStatus': status,
      if (o.description.isNotEmpty) 'description': o.description,
      if (o.imageUrls.isNotEmpty) 'imageUrls': o.imageUrls,
      if (o.harvestYear != null) 'smHarvestYear': o.harvestYear,
      if (o.packs.isNotEmpty) 'smPacks': o.packs,
      if (o.minQty != null) 'smMinQty': o.minQty,
      // smAttrs юборилмайди — сервер ўша гуруҳда жорийсини сақлайди.
    };

/// Қўлда қўшилган маҳсулот артикули (эга 2026-12-03: сотувчи код ўйлаб топмайди) — вақт + тасодифий, 36-лик, ≤ 20 белги,
/// сервер PARTNER_SKU_RE (`[A-Za-z0-9_-]{1,40}`) га мос. Тўқнашса — сервер SKU_EXISTS (createOnly), қайта уриниш янги код.
String smNewPartnerSku({DateTime? now, Random? random}) {
  final t = (now ?? DateTime.now()).microsecondsSinceEpoch.toRadixString(36);
  final r = (random ?? Random.secure()).nextInt(1 << 30).toRadixString(36).padLeft(6, '0');
  return 'm$t$r';
}

/// Бозор «+»и учун ҳамкор ҳолати кеши (2-тўлқин, эга 2026-12-15; аудит 12.2 «рўйхатдан ўтиш натижасини 30 с
/// кешлаш»): шу фойдаланувчининг ([userKey] — телефон) охирги ПАРАМЕТРСИЗ `partnerGetSmRegistration` жавоби [ttl]
/// ичида қайта сўралмайди; бир вақтдаги сўровлар битта чақирувга бирлашади; хато кешланмайди. Кабинет (ҳолатни
/// кўрсатади) бу кешни ишлатмайди — ҳар доим сервердан. [SmPartnerService.register]/[SmPartnerService.leave] тозалайди.
class SmPartnerRegCache {
  SmPartnerRegCache._();

  static const ttl = Duration(seconds: 30);

  static String? _key;
  static SmPartnerRegInfo? _value;
  static DateTime? _at;
  static String? _inflightKey;
  static Future<SmPartnerRegInfo>? _inflight;

  static Future<SmPartnerRegInfo> get(SmPartnerService svc, {required String userKey, DateTime? now}) {
    final t = now ?? DateTime.now();
    final at = _at;
    final v = _value;
    if (v != null && at != null && _key == userKey && !t.isBefore(at) && t.difference(at) < ttl) return Future.value(v);
    final running = _inflight;
    if (running != null && _inflightKey == userKey) return running;
    final gen = ++_gen;
    final done = Completer<SmPartnerRegInfo>();
    _inflightKey = userKey;
    _inflight = done.future;
    () async {
      try {
        final r = await svc.registration();
        // Орада ҳолат ўзгартирилди (рўйхатдан ўтиш/чиқиш) ёки янги сўров бошланди — эски жавоб кешга ёзилмайди.
        if (gen == _gen) {
          _key = userKey;
          _value = r;
          _at = DateTime.now();
        }
        done.complete(r);
      } catch (e, s) {
        done.completeError(e, s);
      } finally {
        if (gen == _gen) {
          _inflight = null;
          _inflightKey = null;
        }
      }
    }();
    return done.future;
  }

  static int _gen = 0;

  static void invalidate() {
    _gen++;
    _key = null;
    _value = null;
    _at = null;
    _inflight = null;
    _inflightKey = null;
    // Рўйхатдан ўтиш/чиқиш — дискдаги эски ҳолат ҳам (эга 2026-12-22): тез йўл эски «фаол» билан очилмасин.
    unawaited(SmPartnerRegDisk.clearAll());
  }
}

/// Ҳамкор ҳолатининг ДИСК нусхаси (эга 2026-12-22, «маҳсулот қўшиш секин очилади» — stale-while-revalidate): бозор «+»и
/// ва тез йўл шаклни `partnerGetSmRegistration` жавобини КУТМАЙ очиши учун. Фақат қарор майдонлари: ҳолат, туманда
/// Супермаркет очиқлиги, йўналишлар (40-банд: ном, СТИР, манзил, телефон ёзилмайди), телефон бўйича. Қарор барибир
/// сервердан — фонда текширилади ([SmPartnerQuickAddScreen]); сақлаш — сервер `requirePartner`.
class SmPartnerRegDisk {
  SmPartnerRegDisk._();

  static const _prefix = 'sm_partner_reg_v1_';

  /// Шундан эски нусха ишлатилмайди (PROPOSED, 2026-12-22): сервер ҳар очилишда фонда текширади, бу — фақат чегара.
  static const maxAge = Duration(days: 7);

  static String keyFor(String phone) => '$_prefix${canonicalPhoneId(phone)}';

  static bool _phoneOk(String phone) => canonicalPhoneId(phone).length >= 9;

  /// [maxAge] ичидаги охирги ҳолат ёки `null` (йўқ, эски, бузилган, телефонсиз). Тармоққа чиқмайди.
  static Future<SmPartnerRegInfo?> read(String phone, {DateTime? now}) async {
    if (!_phoneOk(phone)) return null;
    try {
      final raw = (await SharedPreferences.getInstance()).getString(keyFor(phone));
      if (raw == null || raw.isEmpty) return null;
      final m = jsonDecode(raw);
      if (m is! Map || m['at'] is! int) return null;
      final age = (now ?? DateTime.now()).difference(DateTime.fromMillisecondsSinceEpoch(m['at'] as int));
      if (age.isNegative || age >= maxAge) return null;
      return SmPartnerRegInfo.fromMap(m);
    } catch (e) {
      debugPrint('[SmPartner] SMP_REG_DISK_READ_FAILED: $e');
      return null;
    }
  }

  /// Сервер жавобини ёзади (кутиш шарт эмас); хато — жимгина (диск фақат тезлик учун).
  static Future<void> write(String phone, SmPartnerRegInfo info, {DateTime? now}) async {
    if (!_phoneOk(phone)) return;
    try {
      final dirs = info.directions;
      await (await SharedPreferences.getInstance()).setString(
          keyFor(phone),
          jsonEncode({
            'at': (now ?? DateTime.now()).millisecondsSinceEpoch,
            'state': info.state,
            'supermarketOpen': info.supermarketOpen,
            'partner': info.partner == null ? null : {if (dirs != null) 'directions': dirs},
            // Эга 2026-12-25: админ рухсати белгилари (фақат икки мантиқий қиймат — шахсий маълумот йўқ): қисқа созлаш
            // тугамаган ҳамкор дискдан «фаол» бўлиб ўқилмасин ([SmPartnerRegInfo.isActive]).
            if (info.grantedByAdmin || info.grantNeedsSetup)
              'grant': {'byAdmin': info.grantedByAdmin, 'needsSetup': info.grantNeedsSetup},
          }));
    } catch (e) {
      debugPrint('[SmPartner] SMP_REG_DISK_WRITE_FAILED: $e');
    }
  }

  static Future<void> clearAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in prefs.getKeys().where((k) => k.startsWith(_prefix)).toList()) {
        await prefs.remove(k);
      }
    } catch (e) {
      debugPrint('[SmPartner] SMP_REG_DISK_CLEAR_FAILED: $e');
    }
  }
}

class SmPartnerService {
  SmPartnerService({FirebaseFunctions? functions}) : _functions = functions;
  final FirebaseFunctions? _functions;
  FirebaseFunctions get _fns => _functions ?? FirebaseFunctions.instance;

  Future<Map> _call(String name, Map<String, dynamic> data, {Duration? timeout}) async {
    // Ҳамкор ҳолати ва маҳсулотлари рўйхати — Европа нусхаси `<ном>Eu` (эга 2026-12-22; Firestore eur3 га яқин).
    // Нусха ҳали йўқ (not-found) — Америка асл номи ([AvaFunctions.callHome]). Тест нусхаси берилса — шу нусхада.
    final res = AvaFunctions.isHome(name) && timeout == null
        ? await AvaFunctions.callHome<Object?>(name, data, _functions)
        : await _fns
            .httpsCallable(name, options: timeout == null ? null : HttpsCallableOptions(timeout: timeout))
            .call<Object?>(data);
    return res.data is Map ? res.data as Map : const {};
  }

  /// «AVA ҳамкори» (эга 2026-12-03): оферта матни, ҳолат, олдиндан тўлдириш, ставкалар.
  /// [districtId] — формада танланган туман (эга 2026-12-03: «очилмаган» ёзуви фақат шу туман бўйича; номаълум — йўқ).
  /// [businessId] — завод/дўкон профилидан олдиндан тўлдириш (эга 2026-12-03; сервер эгалигини текширади).
  Future<SmPartnerRegInfo> registration({String? districtId, String? businessId}) async =>
      SmPartnerRegInfo.fromMap(await _call('partnerGetSmRegistration', {
        if (districtId != null && districtId.isNotEmpty) 'districtId': districtId,
        if (businessId != null && businessId.isNotEmpty) 'businessId': businessId,
      }));

  /// Маҳсулотни ўчириш (эга 2026-12-03): каталогдан ва рўйхатдан йўқолади; эски буюртма/чеклар учун ҳужжат сақланади.
  Future<void> deleteOffer(String sku) async => _call('partnerDeleteSupermarketOffer', {'sku': sku});

  /// Ҳамкорликни тугатиш (эга 2026-12-03, оферта 9-банд): бажарилмаган буюртма бўлса — сервер рад этади.
  Future<void> leave() async {
    SmPartnerRegCache.invalidate();
    try {
      await _call('partnerLeaveSupermarket', const {});
    } finally {
      SmPartnerRegCache.invalidate();
    }
  }

  /// «Ҳамкор бўлиш» — дарҳол фаол (сервер текширади: мақом, жой, йўналишлар, оферта версияси).
  Future<void> register({required String offerVersion, required Map<String, dynamic> registration}) async {
    SmPartnerRegCache.invalidate();
    try {
      await _call('partnerRegisterSupermarket', {'offerVersion': offerVersion, 'accept': true, 'registration': registration});
    } finally {
      SmPartnerRegCache.invalidate();
    }
  }

  /// Админ рухсат берган ҳамкорнинг қисқа созлаши ва кейинги таҳрири (эга 2026-12-25; сервер
  /// `partnerCompleteGrantSetup` — сукут ҳудудда, `partnerRegisterSupermarket` каби): дўкон номи, туман, манзил,
  /// харитадаги жой. СТИР, ҳуқуқий мақом ва йўналишлар ЮБОРИЛМАЙДИ (йўналишларни админ бошқаради). [accept] —
  /// «Ҳамкорлик шартларини қабул қиламан» белгиси (сервер: қабул ҳали йўқ бўлса `accept:true` + жорий версия шарт).
  Future<void> completeGrantSetup({
    required String companyName,
    required String regionId,
    required String districtId,
    required String address,
    required double? lat,
    required double? lng,
    required bool accept,
    required String offerVersion,
  }) async {
    SmPartnerRegCache.invalidate();
    try {
      await _call('partnerCompleteGrantSetup', {
        'companyName': companyName,
        'regionId': regionId,
        'districtId': districtId,
        'address': address,
        'lat': lat,
        'lng': lng,
        'accept': accept,
        'offerVersion': offerVersion,
      });
    } finally {
      SmPartnerRegCache.invalidate();
    }
  }

  /// Ҳамкор буюртмалари (эга 2026-12-03, 2-босқич): фақат ўз қаторлари; `pending` — «Тайёр» кутаётганлари.
  Future<({List<SmPartnerOrder> orders, int pending})> myOrders() async {
    final d = await _call('partnerListSupermarketOrders', const {});
    return (
      orders: [for (final o in (d['orders'] is List ? d['orders'] as List : const [])) if (o is Map) SmPartnerOrder.fromMap(o)],
      pending: _i(d['pending']),
    );
  }

  /// Бўлакни «Тайёр» қилиш → буюртманинг янги ҳолати (ҳаммаси тайёр бўлса — `ready`, курьерга чиқди).
  Future<({String status, bool allReady})> markReady(String orderId, {Map<String, num> weights = const {}}) async {
    final d = await _call('partnerMarkSupermarketPartReady', {
      'orderId': orderId,
      // Тортиладиган маҳсулот ҳақиқий вазни (эга 2026-12-03): сервер ҳисоблаб, фарқни харидорга қайтаради.
      if (weights.isNotEmpty) 'weights': [for (final e in weights.entries) {'productId': e.key, 'actualQty': e.value}],
    });
    // allReady — ҳамма ҳамкор тайёр (мануал режимда диспетчер курьерга чиқаради, эга 2026-12-03).
    return (status: _s(d['status']), allReady: d['allReady'] == true);
  }

  /// Етишмовчилик (эга 2026-12-03): мавжуд миқдор (0 — йўқ) → харидор камайтириш/олиб ташлашни танлайди.
  Future<void> reportShortage(String orderId, String productId, num availableQty) async =>
      _call('partnerReportSupermarketShortage', {'orderId': orderId, 'productId': productId, 'availableQty': availableQty});

  Future<List<SmPartnerOffer>> myOffers() async {
    final d = await _call('partnerListSupermarketOffers', const {});
    return [
      for (final o in (d['offers'] is List ? d['offers'] as List : const []))
        if (o is Map) SmPartnerOffer.fromMap(o),
    ];
  }

  /// «Гуруч — деҳқондан» оммавий офертаси (эга 2026-11-29): матн (сервер — ягона манба) + жорий шартнома.
  Future<SmFarmerOfferInfo> farmerOffer() async => SmFarmerOfferInfo.fromMap(await _call('partnerGetSmFarmerOffer', const {}));

  /// Тасдиқ = имзо (эга 2026-11-29: маълумотни сервер ПРОФИЛДАН олади — клиент юбормайди). Қайтаради: шартнома рақами.
  Future<String> acceptFarmerOffer(String offerVersion) async =>
      _s((await _call('partnerAcceptSmFarmerOffer', {'offerVersion': offerVersion, 'accept': true}))['contractNo']);

  /// [createOnly] — «Янги маҳсулот» (мавжуд артикул устидан ёзилмайди, сервер SKU_EXISTS); [stockSeen] — формани
  /// очганда кўрилган миқдор: ҳамкор уни ўзгартирмаса, орада сотилгани «тикланмайди» (эга 2026-12-03 аудит).
  Future<String> upsert(String sku, Map<String, dynamic> offer, {bool createOnly = false, num? stockSeen}) async =>
      _s((await _call('partnerUpsertSupermarketOffer', {
        'sku': sku,
        'offer': offer,
        if (createOnly) 'createOnly': true,
        if (stockSeen != null) 'stockSeen': stockSeen,
      }))['productId']);

  Future<({String fileName, Uint8List bytes})> importTemplate() async {
    final d = await _call('partnerSupermarketImportTemplate', const {});
    return (fileName: _s(d['fileName']).isEmpty ? 'ava_supermarket_partner.xlsx' : _s(d['fileName']), bytes: base64Decode(_s(d['base64'])));
  }

  Future<SmImportPreview> importPreview({required String fileName, required Uint8List bytes, required String clientRequestId}) async =>
      SmImportPreview.fromMap(Map<String, dynamic>.from(await _call(
        'partnerSupermarketImportPreview',
        // 7 МБ гача base64 — UI thread'дан ташқарида (2-тўлқин).
        {'fileName': fileName, 'fileBase64': await WholesaleImportService.fileBase64(bytes), 'clientRequestId': clientRequestId},
        timeout: const Duration(seconds: 130),
      )));

  Future<SmImportResult> importConfirm(String batchId) async => SmImportResult.fromMap(Map<String, dynamic>.from(
      await _call('partnerSupermarketImportConfirm', {'batchId': batchId}, timeout: const Duration(seconds: 545))));
}
