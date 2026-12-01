import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../domain/sm_offer.dart';
import '../domain/sm_search.dart';
import '../domain/sm_showcase.dart';
import '../domain/sm_taxonomy.dart';
import '../supermarket_controller.dart';
import '../widgets/sm_showcase_widgets.dart';
import '../widgets/sm_widgets.dart';
import 'sm_category_screen.dart';
import 'sm_group_screen.dart';
import 'sm_mixed_category_screen.dart';
import 'supermarket_home_screen.dart';

/// «Маҳсулотлар» витринаси (эга 2026-12-01; аввалги «Тезкор харид» ўрнида): мижоз супермаркетнинг барча
/// маҳсулотларини кўради — категория бўйича гуруҳ плиткалари, ҳар бирида таклифлар сони ва «… дан» нархи.
/// Гуруҳ босилса — шу гуруҳнинг барча таклифлари ([SmGroupScreen]).
class SmProductsScreen extends StatefulWidget {
  const SmProductsScreen({super.key, required this.controller, this.department});

  final SupermarketController controller;

  /// Бош экран йўналиши (масалан «Озиқ-овқат»): фақат шу йўналиш категориялари; `null` — барчаси.
  final SmDepartment? department;

  @override
  State<SmProductsScreen> createState() => _SmProductsScreenState();
}

class _SmProductsScreenState extends State<SmProductsScreen> {
  final _search = TextEditingController();
  String _query = '';

  /// `null` — барча категориялар.
  String? _categoryId;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Гуруҳ: аралаш категорияда — категория рўйхати шу гуруҳ чипи билан (эга 2026-12-01), акс ҳолда гуруҳ экрани.
  void _openGroup(SmGroup g) {
    final cat = widget.controller.taxonomy.category(g.categoryId);
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => cat != null && cat.mixed
            ? SmMixedCategoryScreen(controller: widget.controller, category: cat, initialGroupId: g.id)
            : SmGroupScreen(controller: widget.controller, group: g)));
  }

  void _openMixed(SmCategory cat) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => SmMixedCategoryScreen(controller: widget.controller, category: cat)));

  void _openCategory(SmCategory cat) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => SmCategoryScreen(controller: widget.controller, category: cat)));

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final t = context.ava;
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(
        title: Text(widget.department == null
            ? context.tr('sm_chip_products')
            : smDepartmentName(context, widget.department!, context.contentLang)),
        actions: [SmCartAction(controller: c, onTap: () => smOpenCart(context, c))],
      ),
      bottomNavigationBar: SmBottomBar(controller: c, onCart: () => smOpenCart(context, c)),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final lang = context.contentLang;
          final d = widget.department;
          final cats = d == null ? c.taxonomy.categories : c.taxonomy.categoriesOf(d);
          final shown = _categoryId == null ? cats : cats.where((x) => x.id == _categoryId).toList();
          final searching = _query.trim().isNotEmpty;
          return CustomScrollView(
            key: const PageStorageKey('sm_products_list'),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                sliver: SliverToBoxAdapter(child: _searchField(context)),
              ),
              if (!searching)
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 56,
                    child: ListView(
                      key: const ValueKey('sm_products_cats'),
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      children: [
                        _catChip(context, id: null, label: context.tr('sm_all')),
                        for (final cat in cats) _catChip(context, id: cat.id, label: cat.name(lang)),
                      ],
                    ),
                  ),
                ),
              if (searching)
                ..._grid(context, _searchIn(cats), lang, keyPrefix: 'search')
              else ...[
                // Аралаш категориялар (эга 2026-12-01) — гуруҳ плиткалари эмас, битта категория плиткаси.
                if (shown.any((x) => x.mixed)) _mixedGrid(context, [for (final x in shown) if (x.mixed) x], lang),
                for (final cat in shown.where((x) => !x.mixed)) ...[
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
                    sliver: SliverToBoxAdapter(child: _sectionHeader(context, cat, lang)),
                  ),
                  ..._grid(context, c.catalogGroups(cat), lang, keyPrefix: cat.id),
                ],
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          );
        },
      ),
    );
  }

  /// Қидирув — фақат шу йўналиш категориялари ичида.
  List<SmGroup> _searchIn(List<SmCategory> cats) {
    final ids = {for (final x in cats) x.id};
    return [
      for (final g in smSearchGroups(widget.controller.taxonomy, widget.controller.offersByGroup, _query))
        if (ids.contains(g.categoryId)) g,
    ];
  }

  List<Widget> _grid(BuildContext context, List<SmGroup> groups, String lang, {required String keyPrefix}) {
    final c = widget.controller;
    if (groups.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
            child: Text(context.tr(keyPrefix == 'search' ? 'sm_search_none' : 'sm_empty_category'),
                key: ValueKey('sm_products_empty_$keyPrefix'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15)),
          ),
        ),
      ];
    }
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        sliver: SliverGrid(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 160,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 0.64,
          ),
          delegate: SliverChildBuilderDelegate(
            (context, i) {
              final g = groups[i];
              return SmGroupTile(
                id: g.id,
                title: g.name(lang),
                summary: smGroupSummary(c.offersByGroup[g.id] ?? const <SmOffer>[]),
                imageUrl: g.imageUrl,
                onTap: () => _openGroup(g),
              );
            },
            childCount: groups.length,
          ),
        ),
      ),
    ];
  }

  Widget _mixedGrid(BuildContext context, List<SmCategory> cats, String lang) {
    final c = widget.controller;
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 160,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 0.64,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, i) => SmGroupTile(
            id: 'cat_${cats[i].id}',
            title: cats[i].name(lang),
            summary: smCategorySummary(cats[i], c.offersByGroup),
            imageUrl: cats[i].imageUrl,
            onTap: () => _openMixed(cats[i]),
          ),
          childCount: cats.length,
        ),
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, SmCategory cat, String lang) {
    final t = context.ava;
    return Row(
      children: [
        Expanded(
          child: Text(cat.name(lang),
              key: ValueKey('sm_products_section_${cat.id}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: t.ink)),
        ),
        TextButton(
          key: ValueKey('sm_products_all_${cat.id}'),
          style: TextButton.styleFrom(minimumSize: const Size(48, 40), foregroundColor: t.brandText),
          onPressed: () => _openCategory(cat),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.tr('sm_all'), style: const TextStyle(fontSize: 14)),
              const Icon(Icons.chevron_right_rounded, size: 18),
            ],
          ),
        ),
      ],
    );
  }

  Widget _catChip(BuildContext context, {required String? id, required String label}) {
    final t = context.ava;
    final active = _categoryId == id;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        key: ValueKey('sm_products_cat_${id ?? 'all'}'),
        label: Text(label, style: TextStyle(fontSize: 14, color: active ? t.brandInk : t.ink)),
        selected: active,
        selectedColor: t.brand,
        showCheckmark: false,
        onSelected: (_) => setState(() => _categoryId = id),
      ),
    );
  }

  Widget _searchField(BuildContext context) {
    final t = context.ava;
    return TextField(
      key: const ValueKey('sm_products_search'),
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
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: t.line)),
      ),
    );
  }
}
