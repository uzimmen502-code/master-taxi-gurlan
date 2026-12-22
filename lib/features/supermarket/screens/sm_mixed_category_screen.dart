import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../domain/sm_showcase.dart';
import '../domain/sm_taxonomy.dart';
import '../supermarket_controller.dart';
import '../widgets/sm_showcase_widgets.dart';
import '../widgets/sm_widgets.dart';
import 'sm_group_compare_screen.dart';
import 'sm_group_screen.dart';
import 'sm_offer_detail_screen.dart';
import 'supermarket_home_screen.dart';

/// Аралаш категория (эга 2026-12-01, масалан «Шахсий гигиена»): категориядаги БАРЧА гуруҳ таклифлари битта
/// рўйхатда; тепада гуруҳ чиплари (фақат таклифи борлари), қидирув ва нарх саралаши фақат шу категория ичида.
/// Ҳамкор эса аниқ гуруҳни танлайди — карточкада кичик гуруҳ номи.
class SmMixedCategoryScreen extends StatefulWidget {
  const SmMixedCategoryScreen(
      {super.key,
      required this.controller,
      required this.category,
      this.initialGroupId,
      this.title,
      this.heroImageUrl = '',
      this.actions = const []});

  /// Сарлавҳадаги қўшимча тугмалар (аралаш йўналиш «Каталог»и — «Бозор | Каталог», эга 2026-12-23) — саватдан олдин.
  final List<Widget> actions;

  /// Йўналиш расми (эга 2026-12-02: аралаш йўналишларда категория расми йўқ — йўналиш расми етарли); бўш — банер йўқ.
  final String heroImageUrl;

  final SupermarketController controller;
  final SmCategory category;

  /// Йўналиш бутунича очилганда ([SmTaxonomy.departmentMixed]) — йўналиш номи; `null` — категория номи.
  final String? title;

  /// Қидирувдан гуруҳ босилганда — шу чип танланган ҳолда очилади.
  final String? initialGroupId;

  @override
  State<SmMixedCategoryScreen> createState() => _SmMixedCategoryScreenState();
}

class _SmMixedCategoryScreenState extends State<SmMixedCategoryScreen> {
  late String? _groupId = widget.initialGroupId;
  SmOfferSort _sort = SmOfferSort.priceAsc;
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final t = context.ava;
    final lang = context.contentLang;
    final cat = widget.category;
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(
        title: ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            final n = smCategorySummary(cat, c.offersByGroup).count;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(widget.title ?? cat.name(lang), maxLines: 1, overflow: TextOverflow.ellipsis),
                if (n > 0)
                  Text(context.tr('sm_offers_count').replaceAll('{n}', '$n'),
                      key: const ValueKey('sm_mixed_subtitle'),
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w400, color: t.ink2)),
              ],
            );
          },
        ),
        actions: [...widget.actions, SmCartAction(controller: c, onTap: () => smOpenCart(context, c))],
      ),
      bottomNavigationBar: SmBottomBar(controller: c, onCart: () => smOpenCart(context, c)),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final groups = smGroupsWithOffers(cat, c.offersByGroup);
          final groupId = groups.any((g) => g.id == _groupId) ? _groupId : null;
          final offers = smMixedOffers(cat, c.offersByGroup, groupId: groupId, query: _query, sort: _sort);
          final groupOf = {for (final g in cat.groups) for (final o in c.offersByGroup[g.id] ?? const []) o.id: g};
          final now = DateTime.now();
          return CustomScrollView(
            key: PageStorageKey('sm_mixed_${cat.id}'),
            slivers: [
              if (widget.heroImageUrl.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  sliver: SliverToBoxAdapter(
                    child: ClipRRect(
                      key: const ValueKey('sm_mixed_hero'),
                      borderRadius: BorderRadius.circular(16),
                      child: AspectRatio(aspectRatio: 2.6, child: SmCoverImage(url: widget.heroImageUrl, cacheWidth: 900)),
                    ),
                  ),
                ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                sliver: SliverToBoxAdapter(
                  child: TextField(
                    key: const ValueKey('sm_mixed_search'),
                    controller: _search,
                    onChanged: (v) => setState(() => _query = v),
                    textInputAction: TextInputAction.search,
                    style: const TextStyle(fontSize: 16),
                    decoration: InputDecoration(
                      hintText: context.tr('sm_search_hint'),
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: context.tr('sm_clear'),
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () => setState(() {
                                _search.clear();
                                _query = '';
                              }),
                            ),
                      filled: true,
                      fillColor: t.surface,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: t.line)),
                      enabledBorder:
                          OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: t.line)),
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Эга 2026-12-02: ихчам чиплар, бир неча қаторга ўралади, кўп бўлса «Яна ▾» (эга 2026-12-07: «Бошқалар» — энди ҳақиқий гуруҳ номи).
                      if (groups.length > 1)
                        SmCompactChips(
                          key: const ValueKey('sm_mixed_groups'),
                          keyPrefix: 'sm_mixed_group',
                          items: [(null, context.tr('sm_all')), for (final g in groups) (g.id, g.name(lang))],
                          selectedId: groupId,
                          onSelected: (id) => setState(() => _groupId = id),
                        ),
                      const SizedBox(height: 6),
                      Row(children: [
                        Expanded(
                          child: Text(context.tr('sm_products_n').replaceAll('{n}', '${offers.length}'),
                              key: const ValueKey('sm_mixed_count'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: t.ink)),
                        ),
                        Flexible(
                          child: PopupMenuButton<SmOfferSort>(
                          key: const ValueKey('sm_sort_menu'),
                          initialValue: _sort,
                          onSelected: (s) => setState(() => _sort = s),
                          itemBuilder: (_) => [
                            PopupMenuItem(
                                key: const ValueKey('sm_sort_asc'),
                                value: SmOfferSort.priceAsc,
                                child: Text(context.tr('sm_sort_cheap_first'))),
                            PopupMenuItem(
                                key: const ValueKey('sm_sort_desc'),
                                value: SmOfferSort.priceDesc,
                                child: Text(context.tr('sm_sort_expensive_first'))),
                          ],
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(Icons.swap_vert_rounded, size: 18, color: t.ink2),
                              const SizedBox(width: 2),
                              Flexible(
                                child: Text(
                                    context.tr(_sort == SmOfferSort.priceAsc ? 'sm_sort_cheap_first' : 'sm_sort_expensive_first'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 13, color: t.ink2)),
                              ),
                              Icon(Icons.expand_more_rounded, size: 18, color: t.ink2),
                            ]),
                          ),
                        ),
                        ),
                      ]),
                    ],
                  ),
                ),
              ),
              if (offers.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(context.tr(_query.trim().isNotEmpty ? 'sm_search_none' : 'sm_group_soon'),
                        key: const ValueKey('sm_mixed_empty'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  sliver: SliverGrid(
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 220,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      mainAxisExtent: 326,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, i) {
                        final o = offers[i];
                        final gName = groupOf[o.id]?.name(lang) ?? '';
                        return SmShowcaseOfferCard(
                          offer: o,
                          groupName: gName,
                          groupLabel: gName,
                          lang: lang,
                          now: now,
                          onOpen: () => Navigator.of(context).push(MaterialPageRoute<void>(
                              builder: (_) => SmOfferDetailScreen(controller: c, offer: o))),
                          onQuickAdd: (qty) => smAddToCartWithSnack(context, c, o, qty, groupName: gName, lang: lang),
                          inCartMilli: c.cart.qtyOf(o.id),
                          onInCartTap: () => smChangeCartQty(context, c, o, groupName: gName, lang: lang),
                          onCompare: groupOf[o.id] == null
                              ? null
                              : () => Navigator.of(context).push(MaterialPageRoute<void>(
                                  builder: (_) => SmGroupCompareScreen(controller: c, group: groupOf[o.id]!))),
                          onVideo: () => smOpenOfferVideo(context, c, o, groupName: gName, lang: lang),
                        );
                      },
                      childCount: offers.length,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
