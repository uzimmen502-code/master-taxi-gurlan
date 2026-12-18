import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../markets/domain/market_taxonomy.dart';
import '../data/gold_deps.dart';
import '../gold_labels.dart';
import '../gold_nav.dart';
import '../gold_theme.dart';
import '../open_gold_market.dart' show openGoldListingForm;
import '../widgets/gold_widgets.dart';

/// «Тилла бозори» 1-экран — бўлимлар (эга 2026-12-18, тасдиқланган расм; P2 вақтинча экранининг ўрнида).
///
/// Тепада: ← AVA | «Тилла бозори» | 🔍 | ❤ N (фақат тилла) | қизил «+» (сотувчи — мавжуд тилла формаси). Баннер
/// (ассет; чапда сарлавҳа ва шиор), 2 устун × 5 қатор бўлим карточкаси (расм, ном, ›; бутун карточка босилади) →
/// витрина. Бу экранда нарх/вазн/проба ЙЎҚ (§6). Кичик телефонда вертикал сурилади. Сават йўқ.
class GoldMarketEntryScreen extends StatefulWidget {
  const GoldMarketEntryScreen({super.key, this.deps = GoldDeps.live});

  final GoldDeps deps;

  @override
  State<GoldMarketEntryScreen> createState() => _GoldMarketEntryScreenState();
}

class _GoldMarketEntryScreenState extends State<GoldMarketEntryScreen> {
  static const _addRed = Color(0xFFF44336); // бозорлардаги қизил «+» билан бир хил (market_screen.dart)

  late MarketTaxonomy? _taxonomy = widget.deps.cachedTaxonomy;

  @override
  void initState() {
    super.initState();
    if (_taxonomy == null) _load();
  }

  Future<void> _load() async {
    try {
      final t = await widget.deps.taxonomy();
      if (mounted) setState(() => _taxonomy = t);
    } catch (e) {
      // Бўлимлар APK рўйхатидан чиқади — хато фақат логда (25-банд).
      debugPrint('[GoldMarket] GOLD_TAXONOMY_LOAD_FAILED: ${e.runtimeType}');
    }
  }

  Future<void> _openAdd() async {
    final custom = widget.deps.openAdd;
    if (custom != null) return custom(context);
    await openGoldListingForm(context);
  }

  Widget _addButton() => Padding(
        padding: const EdgeInsets.only(left: 2),
        child: InkWell(
          key: const ValueKey('gold-add'),
          customBorder: const CircleBorder(),
          onTap: _openAdd,
          child: SizedBox(
            width: 44,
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
      );

  Widget _banner() {
    return GoldFrame(
      key: const ValueKey('gold-banner'),
      radius: 18,
      // Ассет 1200×400 (3:1): тақинчоқлар ЎНГ ярмида, чап ярми матн учун бўш — қути ҳам 3:1, матн фақат чап ярмида
      // (сарлавҳа сиққунча кичраяди, шиор 2 қатор) — расм устига чиқмайди (лид 2026-12-18).
      child: AspectRatio(
        aspectRatio: 3,
        child: LayoutBuilder(builder: (context, c) {
          const left = 16.0;
          final textWidth = c.maxWidth / 2 - left - 6;
          return Stack(
            fit: StackFit.expand,
            children: [
              Image.asset('assets/images/gold/banner.webp', fit: BoxFit.cover, alignment: Alignment.centerRight),
              Positioned(
                left: left,
                top: 8,
                bottom: 8,
                width: textWidth,
                child: Column(
                  key: const ValueKey('gold-banner-text'),
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      key: const ValueKey('gold-banner-title'),
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        context.tr('home_module_gold_market'),
                        maxLines: 1,
                        style: const TextStyle(
                          color: GoldDark.ink,
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          height: 1.05,
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    // Шиор — 2 қатор, сўз бўйича; тор экранда қирқилмайди, бир хил кичраяди.
                    Flexible(
                      child: GoldFitWordsText(
                        goldMarketSlogan(context, taxonomy: _taxonomy),
                        key: const ValueKey('gold-banner-subtitle'),
                        style: const TextStyle(color: GoldDark.muted, fontSize: 12, height: 1.2),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        }),
      ),
    );
  }

  Widget _card(String id) {
    final name = goldCategoryLabel(context, id, taxonomy: _taxonomy);
    return SizedBox(
      height: 86,
      child: GoldFrame(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: ValueKey('gold-cat-$id'),
            onTap: () => openGoldShowcase(context, category: id, deps: widget.deps),
            // Тор телефонда (карточка < 160) расм кичраяди ва › тушиб қолади — ном ўқиладиган ўлчамда қолсин
            // (бутун карточка барибир босилади).
            child: LayoutBuilder(builder: (context, c) {
              final narrow = c.maxWidth < 160;
              final image = (c.maxWidth * 0.36).clamp(44.0, 60.0);
              return Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(5),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(11),
                      child: SizedBox.square(
                        dimension: image,
                        child: GoldNetImage(url: goldCategoryImage(id, taxonomy: _taxonomy), maxDecode: 240),
                      ),
                    ),
                  ),
                  const SizedBox(width: 3),
                  Expanded(
                    child: GoldFitWordsText(
                      name,
                      style:
                          const TextStyle(color: GoldDark.ink, fontSize: 15, fontWeight: FontWeight.w700, height: 1.15),
                    ),
                  ),
                  if (!narrow) const Icon(Icons.chevron_right_rounded, color: GoldDark.gold, size: 20),
                  SizedBox(width: narrow ? 6 : 2),
                ],
              );
            }),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ids = goldCategoryIds(_taxonomy);
    final deps = widget.deps;
    return GoldMarketTheme(
      child: Scaffold(
        backgroundColor: GoldDark.bg,
        appBar: GoldTopBar(
          title: context.tr('home_module_gold_market'),
          onSearch: () => openGoldSearch(context, deps: deps),
          onFavorites: () => openGoldSelected(context, deps: deps),
          favorites: deps.favorites,
          trailing: _addButton(),
        ),
        body: ListView(
          key: const ValueKey('gold-categories'),
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
          children: [
            _banner(),
            const SizedBox(height: 12),
            for (var i = 0; i < ids.length; i += 2)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Expanded(child: _card(ids[i])),
                    const SizedBox(width: 10),
                    Expanded(child: i + 1 < ids.length ? _card(ids[i + 1]) : const SizedBox.shrink()),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
