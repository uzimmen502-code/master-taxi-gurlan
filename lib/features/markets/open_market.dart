import 'package:flutter/material.dart';

import '../../core/l10n/l10n_extension.dart';
import '../gold_market/domain/gold_market.dart' show isGoldMarket;
import '../gold_market/open_gold_market.dart' show openGoldMarket;
import '../home/home_module_gate.dart';
import 'data/market_taxonomy_repository.dart';
import 'domain/market_taxonomy.dart';
import 'screens/market_screen.dart';

/// Бозор экранига кириш — ЯГОНА йўл (бош экран кейинги босқичда шуни чақиради). Модул дарвозаси (фаол туман)
/// таксономиядаги `moduleId` бўйича: ёпиқ бўлса — мавжуд «Тез кунда / мавжуд эмас» хабари.
/// `loadTaxonomy`, `canOpen`, `push` — тест учун. [initialCategory] — очилишда танланган бўлим (9-босқич; тиллада
/// ҳозирча эътиборсиз — витрина P3).
Future<void> openMarket(
  BuildContext context,
  String marketId, {
  Future<MarketTaxonomy> Function()? loadTaxonomy,
  bool Function(String moduleId)? canOpen,
  Future<void> Function(Widget screen)? push,
  String initialCategory = '',
}) async {
  // «Тилла бозори» (эга 2026-12-18): умумий бозор экрани эмас — ўз экранлари (AI `market.home {marketId:'gold'}`,
  // байрам карточкаси ва бошқа барча чақирувлар шу ердан ўтади). Дарвоза — `gold_market`.
  if (isGoldMarket(marketId)) {
    await openGoldMarket(context, canOpen: canOpen, push: push);
    return;
  }
  // Сеанс кешида бор бўлса — кутмасдан (эга 2026-11-19, тезлик: экран дарҳол очилади). Дарвоза учун
  // `moduleId` таксономиядан — кеш совуқ бўлса аввалгидек юкланади.
  MarketTaxonomy t;
  final cached = loadTaxonomy == null ? MarketTaxonomyRepository.cached : null;
  if (cached != null) {
    t = cached;
  } else {
    try {
      t = await (loadTaxonomy ?? MarketTaxonomyRepository.load)();
    } catch (e) {
      debugPrint('[OpenMarket] MARKET_TAXONOMY_LOAD_FAILED market=$marketId: $e');
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('market_err_taxonomy'))));
      }
      return;
    }
    if (!context.mounted) return;
  }
  final def = t.market(marketId);
  if (def == null) {
    debugPrint('[OpenMarket] MARKET_UNKNOWN market=$marketId');
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('home_not_available'))));
    return;
  }
  if (!(canOpen ?? HomeModuleGate.canOpen)(def.moduleId)) {
    HomeModuleGate.onTapBlocked(context, def.moduleId);
    return;
  }
  final screen = MarketScreen(marketId: marketId, loadTaxonomy: loadTaxonomy, initialCategory: initialCategory);
  await (push ?? (s) => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => s)))(screen);
}
