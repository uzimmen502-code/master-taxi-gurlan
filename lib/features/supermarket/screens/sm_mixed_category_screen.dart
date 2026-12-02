import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../domain/sm_showcase.dart';
import '../domain/sm_taxonomy.dart';
import '../supermarket_controller.dart';
import '../widgets/sm_showcase_widgets.dart';
import '../widgets/sm_widgets.dart';
import 'sm_group_screen.dart';
import 'sm_compare_offers_screen.dart';
import 'sm_offer_detail_screen.dart';
import 'supermarket_home_screen.dart';

/// Аралаш категория (эга 2026-12-01, масалан «Шахсий гигиена»): категориядаги БАРЧА гуруҳ таклифлари битта
/// рўйхатда; тепада гуруҳ чиплари (фақат таклифи борлари), қидирув ва нарх саралаши фақат шу категория ичида.
/// Ҳамкор эса аниқ гуруҳни танлайди — карточкада кичик гуруҳ номи.
class SmMixedCategoryScreen extends StatefulWidget {
  const SmMixedCategoryScreen({super.key, required this.controller, required this.category, this.initialGroupId, this.title});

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

  /// 5-қадам: солиштиришга белгиланган таклифлар (≤ 3).
  Set<String> _cmp = {};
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
        actions: [SmCartAction(controller: c, onTap: () => smOpenCart(context, c))],
      ),
      bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
        if (_cmp.isNotEmpty)
          SmCompareBar(
            count: _cmp.length,
            onClear: () => setState(() => _cmp = {}),
            onOpen: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => SmCompareOffersScreen(
                    controller: c, offers: [for (final id in _cmp) if (c.offers[id] != null) c.offers[id]!]))),
          ),
        SmBottomBar(controller: c, onCart: () => smOpenCart(context, c)),
      ]),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final groups = smGroupsWithOffers(cat, c.offersByGroup);
          final groupId = groups.any((g) => g.id == _groupId) ? _groupId : null;
          final offers = smMixedOffers(cat, c.offersByGroup, groupId: groupId, query: _query, sort: _sort);
          final groupOf = {for (final g in cat.groups) for (final o in c.offersByGroup[g.id] ?? const []) o.id: g};
          final now = DateTime.now();
          Widget chip(String key, String label, bool selected, VoidCallback onTap) => Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  key: ValueKey(key),
                  label: Text(label, style: TextStyle(fontSize: 14, color: selected ? t.brandInk : t.ink)),
                  selected: selected,
                  selectedColor: t.brand,
                  showCheckmark: false,
                  onSelected: (_) => onTap(),
                ),
              );
          return CustomScrollView(
            key: PageStorageKey('sm_mixed_${cat.id}'),
            slivers: [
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
                  padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (groups.length > 1)
                        SingleChildScrollView(
                          key: const ValueKey('sm_mixed_groups'),
                          scrollDirection: Axis.horizontal,
                          child: Row(children: [
                            chip('sm_mixed_group_all', context.tr('sm_all'), groupId == null, () => setState(() => _groupId = null)),
                            for (final g in groups)
                              chip('sm_mixed_group_${g.id}', g.name(lang), g.id == groupId, () => setState(() => _groupId = g.id)),
                          ]),
                        ),
                      const SizedBox(height: 4),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(children: [
                          chip('sm_sort_asc', context.tr('sm_sort_cheap_first'), _sort == SmOfferSort.priceAsc,
                              () => setState(() => _sort = SmOfferSort.priceAsc)),
                          chip('sm_sort_desc', context.tr('sm_sort_expensive_first'), _sort == SmOfferSort.priceDesc,
                              () => setState(() => _sort = SmOfferSort.priceDesc)),
                        ]),
                      ),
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
                          compareSelected: _cmp.contains(o.id),
                          onCompare: () => setState(() => _cmp = smToggleCompare(context, _cmp, o.id)),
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
