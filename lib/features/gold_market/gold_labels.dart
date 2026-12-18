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

/// Майдон қиймати номи: `gold_<field>_<value>` (масалан `gold_stone_cubic_zirconia`); калит йўқ — қийматнинг ўзи
/// (проба «585», узук ўлчами «17.5» каби).
String goldOptionLabel(BuildContext context, String field, String value) {
  final key = 'gold_${field}_$value';
  final s = context.tr(key);
  return s == key ? value : s;
}
