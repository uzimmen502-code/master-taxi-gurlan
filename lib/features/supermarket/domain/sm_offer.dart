/// Супермаркет таклифи — мавжуд `platform_products` ҳужжати + ихтиёрий `sm*` майдонлар
/// (сервер шартномаси, эга 2026-11-20). Янги коллекция ЭМАС (4-банд).
///
/// Ихтиёрий майдонлар: smGroupId, smCategoryId, smVariety{id,names}, smQuality{3 тил}, packLabel,
/// unit (kSmUnits — sm_units.dart), qtyStep, weighed, stock, smStatus active|out_of_stock|hidden,
/// priceUpdatedAt; price — бутун сўм / бирлик.
/// Бирлик нархи учун: `packQty` (сон) + `packUnit` (kg|l|piece) — эга қарори 2026-11-20, сервер қўшмоқда.
library;

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../tv_market/models/product_video.dart';
import 'sm_qty.dart';
import 'sm_taxonomy.dart';

/// Қадоқ ичидаги миқдор бирлиги (эга 2026-11-20, сервер `packUnit`): «1 л — N сўм» учун.
const kSmPackUnits = <String>{'kg', 'l', 'piece'};

/// Қадоқ тури (эга 2026-12-03: «қадоқни ҳаммаям тушунмайди», сервер `packKind`): харидорга «сўм/қоп».
const kSmPackKinds = <String>['bag', 'pack', 'bottle', 'box', 'jar'];

enum SmStatus { active, outOfStock, hidden }

SmStatus smParseStatus(Object? raw, {required bool legacyActive}) {
  switch (raw) {
    case 'active':
      return SmStatus.active;
    case 'out_of_stock':
      return SmStatus.outOfStock;
    case 'hidden':
      return SmStatus.hidden;
  }
  // smStatus йўқ (эски ҳужжат) — мавжуд `active` белгиси бўйича (26-банд).
  return legacyActive ? SmStatus.active : SmStatus.hidden;
}

/// Кўрсатиладиган нарх (эга 2026-12-07 «AVA устамаси»): харидорга — smBuyerPrice (бутун, > 0) бўлса у, акс ҳолда price;
/// бошқаларга (админ/ҳамкор таҳрири) — price. Ягона қоида — сервер supermarket.buyerPriceOf билан бир хил.
int smDisplayPrice(Map<String, dynamic> d, {bool buyer = false}) {
  final base = (d['price'] as num?)?.toInt() ?? 0;
  if (!buyer) return base;
  final bp = d['smBuyerPrice'];
  return bp is int && bp > 0 ? bp : base;
}

String smStatusWire(SmStatus s) => switch (s) {
      SmStatus.active => 'active',
      SmStatus.outOfStock => 'out_of_stock',
      SmStatus.hidden => 'hidden',
    };

class SmOffer {
  const SmOffer({
    required this.id,
    required this.name,
    required this.groupId,
    required this.price,
    this.categoryId = '',
    this.varietyId = '',
    this.varietyNames = const {},
    this.qualityNames = const {},
    this.packLabel = '',
    this.unit = '',
    this.stepMilli = 1000,
    this.weighed = false,
    this.stockMilli,
    this.status = SmStatus.active,
    this.imageUrl = '',
    this.priceUpdatedAt,
    this.priceUpdatedBy = '',
    this.packQtyMilli,
    this.packUnit = '',
    this.packKind = '',
    this.sample = false,
    this.seller,
    this.harvestYear,
    this.packsMilli = const [],
    this.minQtyMilli,
    this.special,
    this.description = '',
    this.imageUrls = const [],
    this.partnerKey = '',
    this.attrs = const {},
    this.regionId = '',
    this.video,
  });

  /// Маҳсулот видеоси белгиси (сервер `video`, эга 2026-12-07): `{clipId, posterUrl, seconds}` ёки `null`. Каталог
  /// карточкаси клипни алоҳида ўқимайди — белги шундан (N+1 йўқ). Клиент ёзмайди.
  final ProductVideoRef? video;

  /// Ҳамкор вилояти (сервер `smRegionId`, эга 2026-12-03): харидорга фақат ўз вилоятидагилари кўринади. Бўш — чекланмаган.
  final String regionId;

  /// Гуруҳ хусусиятлари қийматлари (эга 2026-12-01, сервер `smAttrs`): калит → матн/сон/сана.
  final Map<String, Object> attrs;

  /// Ҳамкор шаффоф калити (сервер `smPartnerKey`; телефон эмас) — деҳқон буюртмаси битта ҳамкордан бўлиши учун.
  final String partnerKey;

  /// «Гуруч — деҳқондан» (сервер `smSeller`, эга 2026-11-29): хўжалик, мақом, ҳудуд, шартнома муддати. `null` — ҳамкор
  /// шартномасиз ёки оддий таклиф.
  final SmSeller? seller;
  final int? harvestYear;

  /// Қадоқлар (масалан 1, 2, 3, 5, 10 кг) — мили бирликда, ўсувчи.
  final List<int> packsMilli;
  final int? minQtyMilli;
  final SmSpecial? special;
  final String description;
  final List<String> imageUrls;

  /// Шу кун (Тошкент YYYY-MM-DD) учун шартномали деҳқон/сотувчи таклифими (сервер ҳам текширади).
  bool isContracted(String todayKey) => seller != null && seller!.contractActiveOn(todayKey);

  /// Сервер текширадиган энг кам миқдор (supermarket.js MIN_QTY → farmerDirect.minQtyProblem, `m > 0`): ФАҚАТ ҳамкор
  /// таклифида (smPartnerKey бор; деҳқон қатори ҳам ҳамкор таклифи — planFarmerOrder). Ҳамкорсиз таклифдаги smMinQty
  /// серверда текширилмайди — илова ҳам ҳисобга олмайди (7, 18-банд). `null` — минимум йўқ.
  int? get enforcedMinQtyMilli {
    final m = minQtyMilli;
    return partnerKey.isNotEmpty && m != null && m > 0 ? m : null;
  }

  /// Энг кичик буюртма миқдори = сервер қабул қиладиган энг кичик миқдор (буюртма йўли; тунги нарх индекси
  /// sm_price_index.minOrderMilliOf ҳам шу): бир қадам; [enforcedMinQtyMilli] қадамдан катта бўлса — ундан кичик
  /// бўлмаган энг яқин қадам карраси (1,2 кг, қадам 0,5 → 1,5 кг: 1 кг — MIN_QTY, 1,2 кг — QTY_STEP_INVALID).
  int get minOrderMilli {
    final m = enforcedMinQtyMilli;
    if (m == null || m <= stepMilli) return stepMilli;
    if (stepMilli <= 0) return m; // fromMap қадамни доим > 0 қилади — нолга бўлинмасин.
    return ((m + stepMilli - 1) ~/ stepMilli) * stepMilli;
  }

  /// Эга 2026-11-28 (ҳамкор модели): эски «AVA» таклифи — харидорга «Намуна» бўлиб кўринади, СОТИЛМАЙДИ (сервер ҳам рад этади).
  final bool sample;

  final String id;
  final String name;
  final String groupId;
  final String categoryId;
  final String varietyId;
  final Map<String, String> varietyNames;
  final Map<String, String> qualityNames;
  final String packLabel;
  final String unit;
  final int stepMilli;
  final bool weighed;

  /// `null` — қолдиқ кўрсатилмаган (чекланмаган).
  final int? stockMilli;
  final SmStatus status;

  /// Бутун сўм / бирлик (кг, л, дона, пакет, боғ).
  final int price;
  final String imageUrl;
  final DateTime? priceUpdatedAt;

  /// Ким ўзгартирди (сервер ёзса — `priceUpdatedBy`; шартномада йўқ, ихтиёрий).
  final String priceUpdatedBy;
  final int? packQtyMilli;
  final String packUnit;

  /// [kSmPackKinds] дан бири ёки '' (эски/импорт — «қадоқ»).
  final String packKind;

  bool get isSupermarket => groupId.isNotEmpty;
  bool get visible => isSupermarket && status != SmStatus.hidden && price > 0;
  /// Сотувда = сервер ҳозир буюртмани қабул қилади: active, намуна эмас ВА қолдиқ ≥ [minOrderMilli] (қадам ва ҳамкор
  /// минимуми). Сервер (supermarket.js) stock йўқ/0 ни «0 мавжуд» деб ҳисоблайди — клиент ҳам шундай. Қолдиқ ундан кам
  /// бўлса ҳар қандай миқдор рад этилади (MIN_QTY, QTY_STEP_INVALID ёки OUT_OF_STOCK).
  bool get available => visible && !sample && status == SmStatus.active && (stockMilli ?? 0) >= minOrderMilli;

  /// «Келганда хабар беринг» — сервер smWaitlistSubscribe шарти билан бир хил: намуна эмас ВА «active + stock > 0» ЭМАС
  /// (акс ҳолда ALREADY_AVAILABLE). Қолдиғи бор, лекин [minOrderMilli] дан кам таклиф сотувда эмас, навбатга ҳам
  /// ёзилмайди: сервер «қайтди» хабарини stock 0 / out_of_stock ҳолатидан чиққанда юборади.
  bool get waitlistOpen => isSupermarket && !sample && !(status == SmStatus.active && (stockMilli ?? 0) > 0);

  String varietyName(String lang) => localizedName(varietyNames, lang, fallback: name);
  String qualityName(String lang) => localizedName(qualityNames, lang);

  /// Пакет учун бирлик нархи (масалан 1 л учун), бутун сўм; ҳисоблаб бўлмаса `null`.
  int? get unitPriceOfPack {
    final q = packQtyMilli;
    if (unit != 'pack' || q == null || q <= 0 || price <= 0) return null;
    if (!kSmPackUnits.contains(packUnit)) return null;
    return (price * 1000 + q ~/ 2) ~/ q;
  }

  /// Энг кўп миқдор (қолдиқ бўйича); чекланмаган — `null`.
  int? get maxQtyMilli => stockMilli != null && stockMilli! > 0 ? stockMilli : null;

  /// [buyer] = true — харидор кўриниши (эга 2026-12-07 «AVA устамаси»): нарх = сервер ёзган smBuyerPrice (ҳамкор нархи +
  /// устама, 100 сўмгача юқорига); йўқ бўлса — price (эски таклиф / устамасиз). Админ/ҳамкор таҳрири — price (ҳамкор нархи).
  static SmOffer fromMap(String id, Map<String, dynamic> d, {SmGroup? group, bool buyer = false}) {
    final variety = d['smVariety'];
    final sample = d['smSample'] == true;
    // Эга 2026-11-28: намуна нархи ёнида бирлик КЕРАК ЭМАС (гуруҳдан «/кг» олинмайди; эски «AVA» ҳужжатларида unit =
    // «дона» матни). Ҳақиқий таклиф: маълум бирлик → ўзи; майдон бор, лекин номаълум → '' (нотўғри бирликдан кўра ҳеч
    // нарса); майдон йўқ (эски шакл) → гуруҳники.
    final rawUnit = d['unit'];
    final unit = sample ? '' : (rawUnit == null ? (group?.unit ?? '') : smKnownUnit(rawUnit));
    final step = d['qtyStep'] is num ? smToMilli(d['qtyStep'] as num) : (group?.stepMilli ?? 1000);
    final urls = d['imageUrls'];
    var img = '';
    if (urls is List && urls.isNotEmpty && urls.first is String) img = (urls.first as String).trim();
    if (img.isEmpty && d['imageUrl'] is String) img = (d['imageUrl'] as String).trim();
    final ts = d['priceUpdatedAt'];
    return SmOffer(
      id: id,
      name: (d['name'] as String?)?.trim() ?? '',
      groupId: (d['smGroupId'] as String?)?.trim() ?? '',
      categoryId: (d['smCategoryId'] as String?)?.trim() ?? (group?.categoryId ?? ''),
      varietyId: variety is Map ? ((variety['id'] as String?)?.trim() ?? '') : '',
      varietyNames: variety is Map ? smNames(variety['names']) : const {},
      qualityNames: smNames(d['smQuality']),
      packLabel: (d['packLabel'] as String?)?.trim() ?? '',
      unit: unit,
      stepMilli: step > 0 ? step : 1000,
      weighed: d['weighed'] is bool ? d['weighed'] as bool : (group?.weighed ?? false),
      stockMilli: d['stock'] is num ? smToMilli(d['stock'] as num) : null,
      status: smParseStatus(d['smStatus'], legacyActive: d['active'] as bool? ?? true),
      price: smDisplayPrice(d, buyer: buyer),
      imageUrl: img,
      priceUpdatedAt: ts is Timestamp ? ts.toDate() : null,
      priceUpdatedBy: (d['priceUpdatedBy'] as String?)?.trim() ?? '',
      packQtyMilli: d['packQty'] is num ? smToMilli(d['packQty'] as num) : null,
      packUnit: (d['packUnit'] as String?)?.trim() ?? '',
      packKind: kSmPackKinds.contains(d['packKind']) ? d['packKind'] as String : '',
      sample: sample,
      seller: SmSeller.fromMap(d['smSeller']),
      harvestYear: (d['smHarvestYear'] as num?)?.toInt(),
      packsMilli: d['smPacks'] is List
          ? [for (final v in d['smPacks'] as List) if (v is num && v > 0) smToMilli(v)]
          : const [],
      minQtyMilli: d['smMinQty'] is num ? smToMilli(d['smMinQty'] as num) : null,
      special: SmSpecial.fromMap(d['smSpecial']),
      description: (d['description'] as String?)?.trim() ?? '',
      partnerKey: (d['smPartnerKey'] as String?)?.trim() ?? '',
      regionId: (d['smRegionId'] as String?)?.trim() ?? '',
      attrs: d['smAttrs'] is Map
          ? {
              for (final e in (d['smAttrs'] as Map).entries)
                if (e.key is String && (e.value is String || e.value is num)) e.key as String: e.value as Object,
            }
          : const {},
      imageUrls: urls is List ? [for (final u in urls) if (u is String && u.trim().isNotEmpty) u.trim()] : (img.isEmpty ? const [] : [img]),
      video: ProductVideoRef.fromMap(d['video']),
    );
  }
}

/// Таклифдаги оммавий сотувчи нусхаси (сервер `smSeller`): шартнома рақами/скан/телефон/аниқ манзил ЙЎҚ (40-банд).
class SmSeller {
  const SmSeller({
    required this.type,
    required this.farmName,
    this.regionId = '',
    this.districtId = '',
    this.grownArea = '',
    this.contractUntil = '',
    this.contract = false,
  });

  /// `farmer` | `reseller`.
  final String type;
  final String farmName;
  final String regionId;
  final String districtId;
  final String grownArea;

  /// `YYYY-MM-DD`.
  final String contractUntil;

  /// Сервер ёзган пайтда шартнома кучда эди.
  final bool contract;

  bool get isFarmer => type == 'farmer';

  /// Муддат ўтган бўлса — сервер нусхаси янгиланмаган бўлса ҳам кучда эмас.
  bool contractActiveOn(String todayKey) => contract && (contractUntil.isEmpty || contractUntil.compareTo(todayKey) >= 0);

  static SmSeller? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final name = (raw['farmName'] as String?)?.trim() ?? '';
    if (name.isEmpty) return null;
    String s(String k) => (raw[k] as String?)?.trim() ?? '';
    return SmSeller(
      type: s('type') == 'farmer' ? 'farmer' : 'reseller',
      farmName: name,
      regionId: s('regionId'),
      districtId: s('districtId'),
      grownArea: s('grownArea'),
      contractUntil: s('contractUntil'),
      contract: raw['contract'] == true,
    );
  }
}

/// «АВА махсус таклифи» (сервер `smSpecial`): муддат, ҳажм, изоҳ, белгиланган пайтдаги нарх.
class SmSpecial {
  const SmSpecial({required this.untilMs, this.volumeMilli, this.note = '', this.price = 0});

  final int untilMs;
  final int? volumeMilli;
  final String note;
  final int price;

  bool activeAt(DateTime now) => untilMs > now.millisecondsSinceEpoch;
  DateTime get until => DateTime.fromMillisecondsSinceEpoch(untilMs);

  static SmSpecial? fromMap(Object? raw) {
    if (raw is! Map || raw['untilMs'] is! num) return null;
    return SmSpecial(
      untilMs: (raw['untilMs'] as num).toInt(),
      volumeMilli: raw['volume'] is num ? smToMilli(raw['volume'] as num) : null,
      note: (raw['note'] as String?)?.trim() ?? '',
      price: (raw['price'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Тошкент санаси `YYYY-MM-DD` (UTC+5; сервер tashkentParts билан бир хил).
String smTashkentDateKey(DateTime now) => now.toUtc().add(const Duration(hours: 5)).toIso8601String().substring(0, 10);

/// «Гуруч — деҳқондан» тартиби (эга 2026-11-29, CONFIRMED): аввал харидор вилоятига етказиладиган ВА мавжуд;
/// кейин 1 кг нархи арзонидан қимматига (нав танлови — экранда). Бошқа вилоят / тугаган — охирида.
List<SmOffer> smSortFarmerOffers(Iterable<SmOffer> offers, {required String buyerRegionId}) {
  final list = offers.where((o) => o.visible).toList();
  bool deliverable(SmOffer o) => buyerRegionId.isNotEmpty && o.seller?.regionId == buyerRegionId;
  int rank(SmOffer o) => deliverable(o) && o.available ? 0 : (deliverable(o) ? 1 : 2);
  list.sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    if (r != 0) return r;
    final p = a.price.compareTo(b.price);
    return p != 0 ? p : a.id.compareTo(b.id);
  });
  return list;
}

/// Сотиб бўлмайдиган таклиф ёрлиғи калити: намуна — «Намуна», бошқа — «Тугаган».
String smUnavailableKey(SmOffer? o) => o != null && o.sample ? 'sm_sample_badge' : 'sm_out_of_stock';

/// Нав ичидаги таклифлар: аввал мавжудлари нарх ўсиши бўйича, кейин «Ҳозир мавжуд эмас»
/// (улар ҳам нарх бўйича). Яширинлар — йўқ.
List<SmOffer> smSortOffersAsc(Iterable<SmOffer> offers) {
  final list = offers.where((o) => o.visible).toList();
  list.sort((a, b) {
    if (a.available != b.available) return a.available ? -1 : 1;
    final byPrice = a.price.compareTo(b.price);
    return byPrice != 0 ? byPrice : a.id.compareTo(b.id);
  });
  return list;
}

/// Гуруҳ учун «… сўм/кг дан» — ФАҚАТ мавжуд (active) энг арзон таклифдан; йўқ бўлса `null`.
int? smCheapestActivePrice(Iterable<SmOffer> offers) {
  int? best;
  for (final o in offers) {
    if (!o.available) continue;
    if (best == null || o.price < best) best = o.price;
  }
  return best;
}

/// Гуруҳ навлари (таклиф тартибида, такрорсиз): `id → номлар`. Нави йўқ таклиф — `''`.
List<({String id, Map<String, String> names})> smVarieties(Iterable<SmOffer> offers) {
  final seen = <String>{};
  final out = <({String id, Map<String, String> names})>[];
  for (final o in smSortOffersAsc(offers)) {
    if (seen.add(o.varietyId)) out.add((id: o.varietyId, names: o.varietyNames));
  }
  return out;
}
