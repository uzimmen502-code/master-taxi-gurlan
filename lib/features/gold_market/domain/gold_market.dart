// «Тилла бозори» (эга 2026-12-18) — ЯГОНА манба (7-банд): бозор/модул ID, бўлимлар ва майдон қийматлари.
//
// Майдон номлари — master spec «Field contract» (`.claude/agent_specs/gold_market_B.md`), сервер (P1:
// `functions/market_moderation.js`) ва rules билан БИР ХИЛ. Ҳужжат — мавжуд `tv_shop_items` + `market: 'gold'`
// (янги коллекция йўқ, 3-банд). Бу ерда фақат соф функциялар (тестланади); ёзиш — формада, мавжуд
// [TvShopRepository] орқали. Сервер ҳар бир қийматни ўзи қайта текширади (18-банд) — клиент текшируви фақат UX.
//
// Эга 2026-12-18 (D5 бекор): `showPhone` майдони ва розилик қадами ЙЎҚ — рақам мавжуд `revealContact` орқали.

/// `tv_shop_items.market` ва таксономиядаги бозор ID'си.
const kGoldMarketId = 'gold';

/// Админ «Ҳудудлар ва хизматлар» дарвозаси (`kKnownModuleIds`); сукут — ЁПИҚ (42-банд: OFF → PILOT → PUBLIC).
const kGoldModuleId = 'gold_market';

/// 10 бўлим — эга тартибида (D1); ID номдан мустақил ва барқарор. Таксономия v7 бўлмаса — шу рўйхат.
const kGoldCategoryIds = <String>[
  'earrings',
  'rings',
  'neck_chains',
  'sets',
  'bracelet_chains',
  'bangles',
  'wedding_rings',
  'pendants',
  'necklaces',
  'other_gold',
];

/// `attrs` калитлари (field contract).
abstract final class GoldAttr {
  static const condition = 'condition';
  static const purity = 'purity';
  static const goldColor = 'gold_color';
  static const stone = 'stone';
  static const weightMg = 'weight_mg';
  static const ringSize = 'ring_size';
  static const chainLenCm = 'chain_len_cm';
  static const setKind = 'set_kind';
  static const hasDocs = 'has_docs';
  static const bargain = 'bargain';
}

const kGoldConditions = <String>['new', 'used'];

/// D2: проба (string ID) + «номаълум».
const kGoldPurities = <String>['375', '500', '583', '585', '750', '875', '916', '958', '999', 'unknown'];
const kGoldColors = <String>['yellow', 'white', 'rose', 'mixed'];

/// D2: тош турлари.
const kGoldStones = <String>[
  'none',
  'diamond',
  'cubic_zirconia',
  'ruby',
  'sapphire',
  'emerald',
  'pearl',
  'other',
  'unknown',
];
const kGoldSetKinds = <String>['ring_earrings', 'chain_pendant', 'ring_earrings_pendant', 'other'];
const kGoldYesNo = <String>['yes', 'no'];

/// D2: узук ўлчами 15–23, қадам 0,5 (сақланиши — "15", "15.5", …).
final List<String> kGoldRingSizes = List<String>.unmodifiable([
  for (var h = 30; h <= 46; h++) h.isEven ? '${h ~/ 2}' : '${h ~/ 2}.5',
]);

/// Ўлчам майдони қайси бўлимда.
const kGoldRingSizeCategories = {'rings', 'wedding_rings'};
const kGoldSetCategories = {'sets'};

/// Занжир узунлиги (см) чегаралари бўлим бўйича.
const kGoldChainLenRange = <String, (int, int)>{
  'neck_chains': (30, 120),
  'bracelet_chains': (14, 30),
};

/// Вазн (мг) чегаралари: 0,001 г … 5 000 г.
const kGoldWeightMgMin = 1;
const kGoldWeightMgMax = 5000000;

/// Матн чегаралари (сервер ва rules билан бир хил; ном — мавжуд бозор формаси: 2..120).
const kGoldTitleMin = 2;
const kGoldTitleMax = 120;
const kGoldDescriptionMax = 2000;
const kGoldSellerNameMax = 60;
const kGoldLandmarkMax = 120;

/// D11: 1–7 расм (мавжуд [TvShopItem.maxPhotos] билан бир хил).
const kGoldMinPhotos = 1;
const kGoldMaxPhotos = 7;

/// Нарх: бутун сўм, 1..999 999 999 (мавжуд rules чегараси). Тилла учун нарх мажбурий (> 0) — PROPOSED.
const kGoldPriceMax = 999999999;

/// Эълон тилла бозориникими.
bool isGoldMarket(String market) => market.trim() == kGoldMarketId;

/// Шу бўлимда узук ўлчами сўраладими.
bool goldHasRingSize(String category) => kGoldRingSizeCategories.contains(category);

/// Шу бўлимда комплект таркиби сўраладими.
bool goldHasSetKind(String category) => kGoldSetCategories.contains(category);

/// Шу бўлимда занжир узунлиги (см) чегараси; йўқ — `null`.
(int, int)? goldChainLenRange(String category) => kGoldChainLenRange[category];

/// «3,24» / «3.24» / «3» (грамм) → миллиграмм (бутун сон, 8-банд: float сақланмайди). Нуқта ва вергул тенг;
/// ораликлар ташланади; 3 хонадан ортиқ каср ёки бошқа белги — `null`. Чегарани [validateGoldWeightMg] текширади.
int? parseGoldWeightMg(String raw) {
  final s = raw.replaceAll(RegExp(r'\s'), '').replaceAll(',', '.');
  final m = RegExp(r'^(\d{1,7})(?:\.(\d{1,3}))?$').firstMatch(s);
  if (m == null) return null;
  final whole = int.parse(m.group(1)!);
  final frac = (m.group(2) ?? '').padRight(3, '0');
  return whole * 1000 + int.parse(frac);
}

/// Миллиграмм → «3,24» (охиридаги ноллар ташланади; [decimalSep] — жорий тилда вергул).
String formatGoldWeight(int mg, {String decimalSep = ','}) {
  final whole = mg ~/ 1000;
  var frac = (mg % 1000).toString().padLeft(3, '0');
  frac = frac.replaceFirst(RegExp(r'0+$'), '');
  return frac.isEmpty ? '$whole' : '$whole$decimalSep$frac';
}

/// Форма майдони хатоси (фойдаланувчига — lang калити, `gold_err_<name>`).
enum GoldFieldError {
  required,
  tooShort,
  tooLong,
  format,
  min,
  max,
}

/// Вазн: 1..5 000 000 мг.
GoldFieldError? validateGoldWeightMg(int? mg) {
  if (mg == null) return GoldFieldError.format;
  if (mg < kGoldWeightMgMin) return GoldFieldError.min;
  if (mg > kGoldWeightMgMax) return GoldFieldError.max;
  return null;
}

/// Нарх: бўш эмас, рақам, 1..[kGoldPriceMax] (ораликлар/вергул ташланади).
int? parseGoldPrice(String raw) {
  final s = raw.replaceAll(RegExp(r'[\s,.]'), '');
  if (!RegExp(r'^\d{1,9}$').hasMatch(s)) return null;
  return int.parse(s);
}

GoldFieldError? validateGoldPrice(String raw) {
  if (raw.trim().isEmpty) return GoldFieldError.required;
  final p = parseGoldPrice(raw);
  if (p == null) return GoldFieldError.format;
  if (p < 1) return GoldFieldError.min;
  if (p > kGoldPriceMax) return GoldFieldError.max;
  return null;
}

/// Тафсилотлар қадамининг майдонлари (соф маълумот; контроллерлардан йиғилади).
class GoldDetailsInput {
  const GoldDetailsInput({
    required this.category,
    this.title = '',
    this.description = '',
    this.condition = '',
    this.purity = '',
    this.weightText = '',
    this.priceText = '',
    this.goldColor = '',
    this.stone = '',
    this.ringSize = '',
    this.chainLenText = '',
    this.setKind = '',
    this.bargain = '',
    this.hasDocs = '',
    this.sellerName = '',
    this.districtId = '',
    this.landmark = '',
  });

  final String category;
  final String title;
  final String description;
  final String condition;
  final String purity;
  final String weightText;
  final String priceText;
  final String goldColor;
  final String stone;
  final String ringSize;
  final String chainLenText;
  final String setKind;
  final String bargain;
  final String hasDocs;
  final String sellerName;
  final String districtId;
  final String landmark;
}

/// Майдон калитлари (хато харитаси ва виджет калитлари учун).
abstract final class GoldField {
  static const category = 'category';
  static const title = 'title';
  static const description = 'description';
  static const weight = 'weight';
  static const price = 'price';
  static const chainLen = 'chain_len';
  static const sellerName = 'seller_name';
  static const district = 'district';
  static const landmark = 'landmark';
  static const option = 'option';
}

/// Тафсилотлар текшируви: майдон → хато (бўш — ҳаммаси тўғри). Ихтиёрий танловлар фақат рўйхатдаги қиймат.
Map<String, GoldFieldError> validateGoldDetails(GoldDetailsInput d) {
  final out = <String, GoldFieldError>{};
  if (!kGoldCategoryIds.contains(d.category)) out[GoldField.category] = GoldFieldError.required;
  final title = d.title.trim();
  if (title.isEmpty) {
    out[GoldField.title] = GoldFieldError.required;
  } else if (title.length < kGoldTitleMin) {
    out[GoldField.title] = GoldFieldError.tooShort;
  } else if (title.length > kGoldTitleMax) {
    out[GoldField.title] = GoldFieldError.tooLong;
  }
  if (d.description.trim().length > kGoldDescriptionMax) out[GoldField.description] = GoldFieldError.tooLong;
  final w = d.weightText.trim();
  final wErr = w.isEmpty ? GoldFieldError.required : validateGoldWeightMg(parseGoldWeightMg(w));
  if (wErr != null) out[GoldField.weight] = wErr;
  final pErr = validateGoldPrice(d.priceText);
  if (pErr != null) out[GoldField.price] = pErr;
  final range = goldChainLenRange(d.category);
  final cl = d.chainLenText.trim();
  if (range != null && cl.isNotEmpty) {
    final v = int.tryParse(cl);
    if (v == null) {
      out[GoldField.chainLen] = GoldFieldError.format;
    } else if (v < range.$1) {
      out[GoldField.chainLen] = GoldFieldError.min;
    } else if (v > range.$2) {
      out[GoldField.chainLen] = GoldFieldError.max;
    }
  }
  bool badOption(String v, List<String> allowed) => v.isNotEmpty && !allowed.contains(v);
  if (badOption(d.condition, kGoldConditions) ||
      badOption(d.purity, kGoldPurities) ||
      badOption(d.goldColor, kGoldColors) ||
      badOption(d.stone, kGoldStones) ||
      badOption(d.bargain, kGoldYesNo) ||
      badOption(d.hasDocs, kGoldYesNo) ||
      (goldHasRingSize(d.category) && badOption(d.ringSize, kGoldRingSizes)) ||
      (goldHasSetKind(d.category) && badOption(d.setKind, kGoldSetKinds))) {
    out[GoldField.option] = GoldFieldError.format;
  }
  final seller = d.sellerName.trim();
  if (seller.isEmpty) {
    out[GoldField.sellerName] = GoldFieldError.required;
  } else if (seller.length > kGoldSellerNameMax) {
    out[GoldField.sellerName] = GoldFieldError.tooLong;
  }
  if (d.districtId.trim().isEmpty) out[GoldField.district] = GoldFieldError.required;
  if (d.landmark.trim().length > kGoldLandmarkMax) out[GoldField.landmark] = GoldFieldError.tooLong;
  return out;
}

/// `attrs` харитаси (field contract): фақат танланган/киритилган қийматлар; бўлимга тегишли бўлмаган ўлчам
/// майдонлари ёзилмайди. Чақиришдан олдин [validateGoldDetails] бўш бўлиши шарт.
Map<String, Object> buildGoldAttrs(GoldDetailsInput d) {
  final out = <String, Object>{};
  void put(String key, String v) {
    if (v.trim().isNotEmpty) out[key] = v.trim();
  }

  put(GoldAttr.condition, d.condition);
  put(GoldAttr.purity, d.purity);
  put(GoldAttr.goldColor, d.goldColor);
  put(GoldAttr.stone, d.stone);
  final mg = parseGoldWeightMg(d.weightText);
  if (mg != null) out[GoldAttr.weightMg] = mg;
  if (goldHasRingSize(d.category)) put(GoldAttr.ringSize, d.ringSize);
  if (goldChainLenRange(d.category) != null) {
    final v = int.tryParse(d.chainLenText.trim());
    if (v != null) out[GoldAttr.chainLenCm] = v;
  }
  if (goldHasSetKind(d.category)) put(GoldAttr.setKind, d.setKind);
  put(GoldAttr.hasDocs, d.hasDocs);
  put(GoldAttr.bargain, d.bargain);
  return out;
}

/// Расмлар сони: 1..7.
GoldFieldError? validateGoldPhotoCount(int n) {
  if (n < kGoldMinPhotos) return GoldFieldError.required;
  if (n > kGoldMaxPhotos) return GoldFieldError.max;
  return null;
}

/// D16: эълон рақами — ҳужжат ID'сининг биринчи 8 белгиси, катта ҳарфда (қўшимча ёзувсиз).
String goldListingNumber(String id) {
  final s = id.trim();
  return (s.length <= 8 ? s : s.substring(0, 8)).toUpperCase();
}

/// 5-экран: рақам очилгунча кўрсатиладиган ниқоб (ҳеч қандай рақам белгиси йўқ).
const kGoldMaskedPhone = '+998 •• ••• •• ••';

/// 4-экран «3+2» тўри: қаторлардаги карточкалар сони (3, 2, 3, 2, …); охирида битта ёлғиз карточка қолмайди
/// (олдинги 3 → 2+2, олдинги 2 → 3). Масалан 4 → [2, 2], 5 → [3, 2], 6 → [3, 3].
List<int> goldGridRows(int n) {
  if (n <= 0) return const [];
  final rows = <int>[];
  var left = n;
  var wide = true;
  while (left > 0) {
    final take = left < (wide ? 3 : 2) ? left : (wide ? 3 : 2);
    rows.add(take);
    left -= take;
    wide = !wide;
  }
  if (rows.length >= 2 && rows.last == 1) {
    final prev = rows[rows.length - 2];
    rows.removeLast();
    if (prev == 3) {
      rows[rows.length - 1] = 2;
      rows.add(2);
    } else {
      rows[rows.length - 1] = prev + 1;
    }
  }
  return rows;
}

/// 4-экран «Дизайнни солиштириш»: кўпи билан 2 та танлов; учинчиси энг эскисининг ўрнини олади; қайта босилса —
/// бекор. Такрор йўқ.
List<String> goldTogglePick(List<String> picked, String id) {
  if (picked.contains(id)) return [for (final p in picked) if (p != id) p];
  final out = [...picked, id];
  return out.length > 2 ? out.sublist(out.length - 2) : out;
}

/// Эълоннинг ўзи кўрсатадиган «3,24 г · 585 · Циркон» қатори учун қисмлар (D13; экранлар P3 — шу ердан).
({String? weight, String? purity, String? stone}) goldSummaryParts(Map<String, Object?> attrs) {
  final mg = attrs[GoldAttr.weightMg];
  final purity = attrs[GoldAttr.purity];
  final stone = attrs[GoldAttr.stone];
  return (
    weight: mg is int && mg > 0 ? formatGoldWeight(mg) : null,
    purity: purity is String && kGoldPurities.contains(purity) && purity != 'unknown' ? purity : null,
    stone: stone is String && kGoldStones.contains(stone) && stone != 'none' && stone != 'unknown' ? stone : null,
  );
}
