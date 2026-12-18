import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../favorites/widgets/favorites_top_chip.dart';
import '../../markets/data/market_taxonomy_repository.dart';
import '../../markets/domain/market_taxonomy.dart';
import '../domain/gold_market.dart';
import '../gold_labels.dart';
import '../open_gold_market.dart';

/// «Тилла бозори» — ВАҚТИНЧА кириш экрани (P2 пойдевори, эга 2026-12-18). Тасдиқланган қора-олтинранг 1–4 экранлар
/// (P3) уни алмаштиради. Бу ерда: сарлавҳа, «❤ N» (фақат тилла, D10), ўнг тепада қизил «+» (эълон жойлаштириш) ва
/// 10 бўлим рўйхати (номлар таксономиядан ёки APK калитидан). Сават белгиси ЙЎҚ.
class GoldMarketEntryScreen extends StatefulWidget {
  const GoldMarketEntryScreen({super.key, this.loadTaxonomy, this.openAdd});

  /// Тест учун: таксономия (бўлмаса [MarketTaxonomyRepository.load] — сеанс кеши).
  final Future<MarketTaxonomy> Function()? loadTaxonomy;

  /// Тест учун: қизил «+» (бўлмаса [openGoldListingForm]).
  final Future<void> Function(BuildContext context)? openAdd;

  @override
  State<GoldMarketEntryScreen> createState() => _GoldMarketEntryScreenState();
}

class _GoldMarketEntryScreenState extends State<GoldMarketEntryScreen> {
  static const _addRed = Color(0xFFF44336); // бозорлардаги қизил «+» билан бир хил (market_screen.dart)

  MarketTaxonomy? _taxonomy = MarketTaxonomyRepository.cached;

  @override
  void initState() {
    super.initState();
    if (widget.loadTaxonomy != null || _taxonomy == null) _load();
  }

  Future<void> _load() async {
    try {
      final t = await (widget.loadTaxonomy ?? MarketTaxonomyRepository.load)();
      if (mounted) setState(() => _taxonomy = t);
    } catch (e) {
      // Бўлимлар APK рўйхатидан чиқади — хато фақат логда (25-банд).
      debugPrint('[GoldMarket] GOLD_TAXONOMY_LOAD_FAILED: $e');
    }
  }

  Future<void> _openAdd() async {
    final custom = widget.openAdd;
    if (custom != null) return custom(context);
    await openGoldListingForm(context);
  }

  Widget _addButton() => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: Center(
          child: InkWell(
            key: const ValueKey('gold-add'),
            customBorder: const CircleBorder(),
            onTap: _openAdd,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Center(
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(color: _addRed, borderRadius: BorderRadius.circular(9)),
                  child: Tooltip(
                    message: context.tr('gold_add'),
                    child: const Icon(Icons.add, color: Colors.white, size: 20),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final ids = goldCategoryIds(_taxonomy);
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('home_module_gold_market')),
        actions: [
          const FavoritesTopChip(key: ValueKey('gold-fav-count'), market: kGoldMarketId),
          _addButton(),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Text(context.tr('home_market_gold_slogan'), style: TextStyle(color: c.ink2, fontSize: 14)),
          const SizedBox(height: 12),
          for (final id in ids)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                key: ValueKey('gold-cat-$id'),
                leading: const Icon(Icons.diamond_outlined),
                title: Text(goldCategoryLabel(context, id, taxonomy: _taxonomy)),
                trailing: const Icon(Icons.chevron_right_rounded),
                // Витрина (2-экран) — P3; ҳозирча хабар.
                onTap: () => ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(context.tr('gold_showcase_soon')))),
              ),
            ),
        ],
      ),
    );
  }
}
