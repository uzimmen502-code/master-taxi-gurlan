import 'package:flutter/material.dart';

import '../../core/l10n/l10n_extension.dart';
import '../gold_market/domain/gold_market.dart' show isGoldMarket, kGoldModuleId;
import '../gold_market/open_gold_market.dart' show openGoldMarket;
import '../home/home_module_gate.dart';
import 'data/market_taxonomy_repository.dart';
import 'domain/market_taxonomy.dart';
import 'screens/market_screen.dart';

/// Бозор экранига кириш — ЯГОНА йўл (бош экран кейинги босқичда шуни чақиради). Модул дарвозаси (фаол туман)
/// таксономиядаги `moduleId` бўйича: ёпиқ бўлса — мавжуд «Тез кунда / мавжуд эмас» хабари.
/// `loadTaxonomy`, `canOpen`, `push` — тест учун. [initialCategory] — очилишда танланган бўлим (9-босқич; тиллада
/// ҳозирча эътиборсиз — витрина P3). [initialQuery] — бозор ичидаги қидирув сўзи (эга 2026-12-23; тиллада эътиборсиз).
Future<void> openMarket(
  BuildContext context,
  String marketId, {
  Future<MarketTaxonomy> Function()? loadTaxonomy,
  bool Function(String moduleId)? canOpen,
  Future<void> Function(Widget screen)? push,
  String initialCategory = '',
  String initialQuery = '',
}) async {
  // «Тилла бозори» (эга 2026-12-18): умумий бозор экрани эмас — ўз экранлари (AI `market.home {marketId:'gold'}`,
  // байрам карточкаси ва бошқа барча чақирувлар шу ердан ўтади). Дарвоза — `gold_market`.
  if (isGoldMarket(marketId)) {
    await openGoldMarket(context, canOpen: canOpen, push: push);
    return;
  }
  final cachedOpen = _marketGateCached(context, marketId, loadTaxonomy: loadTaxonomy, canOpen: canOpen);
  if (cachedOpen == false) return;
  if (cachedOpen == null && !await marketModuleOpen(context, marketId, loadTaxonomy: loadTaxonomy, canOpen: canOpen)) {
    return;
  }
  if (!context.mounted) return;
  final screen = MarketScreen(
    marketId: marketId,
    loadTaxonomy: loadTaxonomy,
    initialCategory: initialCategory,
    initialQuery: initialQuery,
  );
  await (push ?? (s) => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => s)))(screen);
}

/// Бозор модули шу ҳудудда очиладими — [openMarket] нинг ўша дарвозаси (эга 2026-12-23: «AVA ёрдамчиси» бозорнинг
/// эълон шаклини тўғридан-тўғри очганда ҳам шу текширилади). Ёпиқ / таксономия ўқилмади — мавжуд хабар, `false`.
/// Тилла — `gold_market` модули.
Future<bool> marketModuleOpen(
  BuildContext context,
  String marketId, {
  Future<MarketTaxonomy> Function()? loadTaxonomy,
  bool Function(String moduleId)? canOpen,
}) async {
  if (isGoldMarket(marketId)) {
    if ((canOpen ?? HomeModuleGate.canOpen)(kGoldModuleId)) return true;
    HomeModuleGate.onTapBlocked(context, kGoldModuleId);
    return false;
  }
  final cachedOpen = _marketGateCached(context, marketId, loadTaxonomy: loadTaxonomy, canOpen: canOpen);
  if (cachedOpen != null) return cachedOpen;
  final MarketTaxonomy t;
  try {
    t = await (loadTaxonomy ?? MarketTaxonomyRepository.load)();
  } catch (e) {
    debugPrint('[OpenMarket] MARKET_TAXONOMY_LOAD_FAILED market=$marketId: $e');
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('market_err_taxonomy'))));
    }
    return false;
  }
  if (!context.mounted) return false;
  return _marketGate(context, t, marketId, canOpen);
}

/// Сеанс кешида таксономия бор бўлса — кутмасдан (эга 2026-11-19, тезлик: экран дарҳол очилади); йўқ — `null`.
bool? _marketGateCached(
  BuildContext context,
  String marketId, {
  Future<MarketTaxonomy> Function()? loadTaxonomy,
  bool Function(String moduleId)? canOpen,
}) {
  final cached = loadTaxonomy == null ? MarketTaxonomyRepository.cached : null;
  return cached == null ? null : _marketGate(context, cached, marketId, canOpen);
}

/// Дарвоза учун `moduleId` таксономиядан.
bool _marketGate(BuildContext context, MarketTaxonomy t, String marketId, bool Function(String moduleId)? canOpen) {
  final def = t.market(marketId);
  if (def == null) {
    debugPrint('[OpenMarket] MARKET_UNKNOWN market=$marketId');
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('home_not_available'))));
    return false;
  }
  if (!(canOpen ?? HomeModuleGate.canOpen)(def.moduleId)) {
    HomeModuleGate.onTapBlocked(context, def.moduleId);
    return false;
  }
  return true;
}
