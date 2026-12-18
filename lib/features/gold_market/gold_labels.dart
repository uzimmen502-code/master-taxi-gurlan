import 'package:flutter/widgets.dart';

import '../../core/l10n/l10n_extension.dart';
import '../markets/domain/market_taxonomy.dart';
import 'domain/gold_market.dart';

/// Тилла бўлимлари ва майдон қийматларининг кўринадиган номлари (3 тил).
///
/// Бўлим номи — таксономия (`taxonomy/markets.gold`, v7 — P1, C босқичида қўйилади) ЯГОНА манба; у йўқ бўлса (ҳали
/// қўйилмаган / юкланмади) — APK калити `gold_cat_<id>`. Майдон қийматлари — `gold_<майдон>_<id>` калитлари.

/// Бўлим ID'лари тартиби: таксономияда `gold` бўлимлари бўлса — улар (номи/тартиби кейин APK'сиз ўзгаради), акс ҳолда
/// [kGoldCategoryIds].
List<String> goldCategoryIds(MarketTaxonomy? taxonomy) {
  final cats = taxonomy?.market(kGoldMarketId)?.categories ?? const <MarketCategory>[];
  return cats.isEmpty ? kGoldCategoryIds : [for (final c in cats) c.id];
}

/// Бўлим номи: таксономия → `gold_cat_<id>` калити → ID.
String goldCategoryLabel(BuildContext context, String id, {MarketTaxonomy? taxonomy}) {
  final fromTaxonomy = taxonomy?.market(kGoldMarketId)?.category(id)?.label(context.contentLang).trim() ?? '';
  if (fromTaxonomy.isNotEmpty && fromTaxonomy != id) return fromTaxonomy;
  final key = 'gold_cat_$id';
  final s = context.tr(key);
  return s == key ? id : s;
}

/// Бўлим изоҳи (2-экран «Аёллар ва қизлар учун зеб-зийнат»): таксономия v7 `subtitle` → `gold_cat_sub_<id>` → бўш.
String goldCategorySubtitle(BuildContext context, String id, {MarketTaxonomy? taxonomy}) {
  final fromTaxonomy = taxonomy?.market(kGoldMarketId)?.category(id)?.subtitleText(context.contentLang).trim() ?? '';
  if (fromTaxonomy.isNotEmpty) return fromTaxonomy;
  final key = 'gold_cat_sub_$id';
  final s = context.tr(key);
  return s == key ? '' : s;
}

/// Бўлим расми: таксономия `imageUrl` (https) бўлса — у, акс ҳолда APK ассети `assets/images/gold/<id>.webp`
/// (номаълум ID — `other_gold`).
String goldCategoryImage(String id, {MarketTaxonomy? taxonomy}) {
  final url = taxonomy?.market(kGoldMarketId)?.category(id)?.imageUrl.trim() ?? '';
  if (url.isNotEmpty) return url;
  return 'assets/images/gold/${kGoldCategoryIds.contains(id) ? id : 'other_gold'}.webp';
}

/// Баннер остидаги шиор: таксономия `slogan` → `gold_banner_subtitle`.
String goldMarketSlogan(BuildContext context, {MarketTaxonomy? taxonomy}) {
  final m = taxonomy?.market(kGoldMarketId);
  final s = m == null ? '' : localizedName(m.slogan, context.contentLang).trim();
  return s.isNotEmpty ? s : context.tr('gold_banner_subtitle');
}

/// «3,24 г · 585 · Циркон» (D13): эълон `attrs`идан; маълум бўлмаган қисм ташланади (бўш — бўш сатр).
String goldSummaryLine(BuildContext context, Map<String, Object?> attrs, {MarketTaxonomy? taxonomy}) {
  final p = goldSummaryParts(attrs);
  return [
    if (p.weight != null) '${p.weight} ${context.tr('gold_unit_g')}',
    if (p.purity != null) p.purity!,
    if (p.stone != null) goldOptionLabel(context, GoldAttr.stone, p.stone!, taxonomy: taxonomy),
  ].join(' · ');
}

/// 3-экран «Проба / Вазн / Тош» қатори: сотувчи танлагани (номаълум/тошсиз ҳам ёзилади); йўқ — «—».
({String purity, String weight, String stone}) goldDetailValues(BuildContext context, Map<String, Object?> attrs,
    {MarketTaxonomy? taxonomy}) {
  const none = '—';
  final mg = attrs[GoldAttr.weightMg];
  final purity = attrs[GoldAttr.purity];
  final stone = attrs[GoldAttr.stone];
  return (
    purity: purity is String && kGoldPurities.contains(purity)
        ? goldOptionLabel(context, GoldAttr.purity, purity, taxonomy: taxonomy)
        : none,
    weight: mg is int && mg > 0 ? '${formatGoldWeight(mg)} ${context.tr('gold_unit_g')}' : none,
    stone: stone is String && kGoldStones.contains(stone)
        ? goldOptionLabel(context, GoldAttr.stone, stone, taxonomy: taxonomy)
        : none,
  );
}

/// Майдон ([attr] — `attrs` калити) қиймати номи: таксономия v7 вариант номи → APK калити `gold_opt_<attr>_<value>`
/// (масалан `gold_opt_stone_cubic_zirconia`) → қийматнинг ўзи (проба «585»; узук ўлчами «17,5»).
String goldOptionLabel(BuildContext context, String attr, String value, {MarketTaxonomy? taxonomy}) {
  final fields = taxonomy?.market(kGoldMarketId)?.fields ?? const <MarketField>[];
  for (final f in fields) {
    if (f.key != attr) continue;
    for (final o in f.options) {
      if (o.id != value) continue;
      final s = o.label(context.contentLang).trim();
      if (s.isNotEmpty && s != value) return s;
    }
  }
  final key = 'gold_opt_${attr}_$value';
  final s = context.tr(key);
  if (s != key) return s;
  return attr == GoldAttr.ringSize ? value.replaceAll('.', ',') : value;
}
