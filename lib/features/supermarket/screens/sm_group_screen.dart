import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../assistant/floating/ava_bubble_controller.dart';
import '../../tv_market/models/tv_clip.dart' show TvClip;
import '../../tv_market/screens/product_clip_player_screen.dart' show openProductClip;
import '../../tv_market/widgets/product_video_badge.dart';
import '../data/sm_lists_repository.dart' show SmOrdersLoader, loadSupermarketOrdersCached;
import '../domain/sm_bazaar.dart';
import '../domain/sm_list.dart' show smOrderLineRefs;
import '../domain/sm_offer.dart';
import '../domain/sm_qty.dart';
import '../domain/sm_showcase.dart';
import '../domain/sm_taxonomy.dart';
import '../supermarket_controller.dart';
import '../widgets/sm_bazaar_widgets.dart';
import '../widgets/sm_farmer_offer_card.dart';
import '../widgets/sm_showcase_widgets.dart';
import '../widgets/sm_widgets.dart';
import 'sm_group_compare_screen.dart';
import 'sm_offer_compare_screen.dart';
import 'sm_offer_detail_screen.dart';
import 'supermarket_home_screen.dart';

/// 3-экран: гуруҳ тафсилоти — нав чиплари → шу нав таклифлари нарх ўсиши бўйича.
///
/// [replaceProductId] берилса (саватдан «Ўзгартириш») — тугма таклифни алмаштиради ва қайтади.
class SmGroupScreen extends StatefulWidget {
  const SmGroupScreen({
    super.key,
    required this.controller,
    required this.group,
    this.replaceProductId,
    this.bazaar = false,
    this.ordersLoader,
  });

  final SupermarketController controller;
  final SmGroup group;
  final String? replaceProductId;

  /// FOOD City «Виртуал бозор»дан очилган (эга 2026-12-22): 2 устун, фақат бор таклифлар, 4 саралаш, белгилар,
  /// «Солиштириш» ва «Кейинги». Эга 2026-12-23: бошқа йўналишлар бозоридан ҳам (йўналиш экрани, `bazaar`).
  /// Бошқа йўллар (қидирув, категория рўйхати) — ўзгармаган витрина.
  final bool bazaar;

  /// Тест учун («Аввал олгансиз»); бўлмаса — [loadSupermarketOrdersCached] (сессияда бир марта).
  final SmOrdersLoader? ordersLoader;

  @override
  State<SmGroupScreen> createState() => _SmGroupScreenState();
}

class _SmGroupScreenState extends State<SmGroupScreen> {
  String? _variety;

  @override
  void initState() {
    super.initState();
    final rp = widget.replaceProductId;
    if (rp != null) _variety = widget.controller.offers[rp]?.varietyId;
    if (widget.bazaar && rp == null) unawaited(_loadBought());
  }

  // AI пуфакча: Супермаркет саволлари + шу гуруҳ учун «Вилоятларда нарх» (эга 2026-12-13); пуфакчадан бошқа гуруҳ —
  // ШУ контроллер билан (ягона сават, review app-logic-1).
  @override
  Widget build(BuildContext context) => AvaBubbleScope(
        module: AvaBubbleModules.supermarket,
        subject: widget.group.id,
        openSubject: _openGroupFromBubble,
        child: Builder(builder: _screen),
      );

  Future<void> _openGroupFromBubble(String id) async {
    if (!mounted) return;
    final g = widget.controller.taxonomy.group(id);
    if (g == null) {
      // Гуруҳ экрани очиқ — каталог юкланган: гуруҳ ростдан йўқ (ўчирилган/ёпилган). Жимгина эмас — қисқа хабар.
      debugPrint('[Supermarket] SM_BUBBLE_GROUP_NOT_FOUND group=$id');
      smShowBubbleGroupMissing(context);
      return;
    }
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => SmGroupScreen(controller: widget.controller, group: g)));
  }

  Widget _screen(BuildContext context) {
    final c = widget.controller;
    final lang = context.contentLang;
    final fd = c.access.farmerDirect;
    // «Гуруч — деҳқондан тўғридан-тўғри» (эга 2026-11-29): алоҳида бўлим эмас — шу гуруҳ ичида деҳқон таклифлари.
    // Эга 2026-12-07 («гуруч ҳам оддий маҳсулот»): шартномали деҳқон таклифи бўлмаса — оддий гуруҳ экрани.
    final farmerMode =
        fd.enabled && fd.isFarmerGroup(widget.group.id) && widget.replaceProductId == null && c.hasFarmerOffers(widget.group.id);
    if (farmerMode) return _farmerScaffold(context, lang);
    if (widget.bazaar && widget.replaceProductId == null) return _bazaarScaffold(context, lang);
    if (widget.replaceProductId == null) return _showcaseScaffold(context, lang);
    return Scaffold(
      backgroundColor: context.ava.bg,
      appBar: AppBar(
        title: Text(widget.group.name(lang)),
        actions: [SmCartAction(controller: c, onTap: () => smOpenCart(context, c))],
      ),
      bottomNavigationBar: SmBottomBar(controller: c, onCart: () => smOpenCart(context, c)),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final all = c.offersByGroup[widget.group.id] ?? const <SmOffer>[];
          final varieties = smVarieties(all);
          final selected = varieties.any((v) => v.id == _variety) ? _variety : (varieties.isEmpty ? null : varieties.first.id);
          final offers = smSortOffersAsc(all.where((o) => o.varietyId == selected));
          if (all.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(context.tr('sm_group_soon'),
                    key: const ValueKey('sm_group_soon'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              if (varieties.length > 1 || (varieties.length == 1 && varieties.first.names.isNotEmpty))
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final v in varieties)
                      ChoiceChip(
                        key: ValueKey('sm_variety_${v.id}'),
                        label: Text(v.names.isEmpty ? widget.group.name(lang) : localizedName(v.names, lang),
                            style: const TextStyle(fontSize: 15)),
                        selected: v.id == selected,
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                        onSelected: (_) => setState(() => _variety = v.id),
                      ),
                  ],
                ),
              if (widget.group.weighed || offers.any((o) => o.weighed)) ...[
                const SizedBox(height: 12),
                SmWeighedNote(percent: c.access.weighHoldPercent),
              ],
              const SizedBox(height: 12),
              for (final o in offers) ...[
                SmOfferCard(
                  key: ValueKey('sm_offer_${o.id}'),
                  offer: o,
                  groupName: widget.group.name(lang),
                  lang: lang,
                  replaceMode: widget.replaceProductId != null,
                  initialQtyMilli: widget.replaceProductId != null && o.id == widget.replaceProductId
                      ? c.cart.qtyOf(o.id)
                      : null,
                  onAdd: (qty) => _onAdd(o, qty, lang),
                  onVideo: () => smOpenOfferVideo(context, c, o, groupName: widget.group.name(lang), lang: lang),
                ),
                const SizedBox(height: 10),
              ],
            ],
          );
        },
      ),
    );
  }

  /// Расмли (сукут) / рўйхат кўриниши.
  bool _listView = false;
  SmOfferSort _sort = SmOfferSort.priceAsc;

  /// «Маҳсулотлар» витринаси (эга 2026-12-01): шу гуруҳнинг БАРЧА сотувчилари таклифлари, арзони аввал;
  /// нав бўйича сузиш (ихтиёрий), расмли ёки рўйхат кўриниши. Рўйхат пастга сурилган сари чизилади (sliver).
  Widget _showcaseScaffold(BuildContext context, String lang) {
    final c = widget.controller;
    final t = context.ava;
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(
        title: ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            final all = c.offersByGroup[widget.group.id] ?? const <SmOffer>[];
            final range = smPriceRange(all);
            final unit = all.isEmpty ? widget.group.unit : all.first.unit;
            final sub = [
              if (all.isNotEmpty) context.tr('sm_offers_count').replaceAll('{n}', '${all.length}'),
              if (range != null)
                range.min == range.max
                    ? smPricePerUnit(context, range.min, unit)
                    : '${formatPrice(range.min)} – ${smPricePerUnit(context, range.max, unit)}',
            ].join(' · ');
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(widget.group.name(lang), maxLines: 1, overflow: TextOverflow.ellipsis),
                if (sub.isNotEmpty)
                  Text(sub,
                      key: const ValueKey('sm_group_subtitle'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w400, color: t.ink2)),
              ],
            );
          },
        ),
        actions: [
          // Битта тугма: расмли ↔ рўйхат (иконка — ўтиладиган кўриниш). Саралаш чиплари учун бутун кенглик қолади.
          IconButton(
            key: const ValueKey('sm_view_toggle'),
            tooltip: context.tr(_listView ? 'sm_view_grid' : 'sm_view_list'),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => setState(() => _listView = !_listView),
            icon: Icon(_listView ? Icons.grid_view_rounded : Icons.view_agenda_outlined),
          ),
          SmCartAction(controller: c, onTap: () => smOpenCart(context, c)),
        ],
      ),
      bottomNavigationBar: SmBottomBar(controller: c, onCart: () => smOpenCart(context, c)),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final all = c.offersByGroup[widget.group.id] ?? const <SmOffer>[];
          if (all.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(context.tr('sm_group_soon'),
                    key: const ValueKey('sm_group_soon'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
              ),
            );
          }
          final varieties = smVarieties(all).where((v) => v.names.isNotEmpty).toList();
          final variety = varieties.any((v) => v.id == _variety) ? _variety : null;
          final offers = smShowcaseOffers(all, varietyId: variety, sort: _sort);
          final now = DateTime.now();
          return CustomScrollView(
            key: PageStorageKey('sm_group_showcase_${widget.group.id}'),
            slivers: [
              SliverToBoxAdapter(child: _showcaseControls(context, lang, varieties, variety)),
              if (widget.group.weighed || offers.any((o) => o.weighed))
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  sliver: SliverToBoxAdapter(child: SmWeighedNote(percent: c.access.weighHoldPercent)),
                ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: _listView
                    ? SliverList.separated(
                        itemCount: offers.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, i) {
                          final o = offers[i];
                          return SmOfferCard(
                            key: ValueKey('sm_offer_${o.id}'),
                            offer: o,
                            groupName: widget.group.name(lang),
                            lang: lang,
                            onAdd: (qty) => _onAdd(o, qty, lang),
                            onVideo: () => smOpenOfferVideo(context, c, o, groupName: widget.group.name(lang), lang: lang),
                          );
                        },
                      )
                    : SliverGrid(
                        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 220,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          mainAxisExtent: 308,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, i) {
                            final o = offers[i];
                            return SmShowcaseOfferCard(
                              offer: o,
                              groupName: widget.group.name(lang),
                              lang: lang,
                              now: now,
                              onOpen: () => _openOfferSheet(o, lang),
                              onQuickAdd: (qty) => _onAdd(o, qty, lang),
                              inCartMilli: c.cart.qtyOf(o.id),
                              onInCartTap: () => smChangeCartQty(context, c, o, groupName: widget.group.name(lang), lang: lang),
                              onCompare: () => Navigator.of(context).push(MaterialPageRoute<void>(
                                  builder: (_) => SmGroupCompareScreen(controller: c, group: widget.group))),
                              onVideo: () => smOpenOfferVideo(context, c, o, groupName: widget.group.name(lang), lang: lang),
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

  Widget _showcaseControls(
    BuildContext context,
    String lang,
    List<({String id, Map<String, String> names})> varieties,
    String? variety,
  ) {
    final t = context.ava;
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              chip('sm_sort_asc', context.tr('sm_sort_cheap_first'), _sort == SmOfferSort.priceAsc,
                  () => setState(() => _sort = SmOfferSort.priceAsc)),
              chip('sm_sort_desc', context.tr('sm_sort_expensive_first'), _sort == SmOfferSort.priceDesc,
                  () => setState(() => _sort = SmOfferSort.priceDesc)),
            ]),
          ),
          if (varieties.length > 1) ...[
            const SizedBox(height: 4),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                chip('sm_variety_all', context.tr(widget.controller.taxonomy.isFoodGroup(widget.group.id) ? 'sm_all_varieties' : 'sm_all_types'),
                    variety == null, () => setState(() => _variety = null)),
                for (final v in varieties)
                  chip('sm_variety_${v.id}', localizedName(v.names, lang), v.id == variety,
                      () => setState(() => _variety = v.id)),
              ]),
            ),
          ],
        ],
      ),
    );
  }

  /// Карточка босилса — мавжуд батафсил карточка (миқдор танлаш билан) пастдан очилади. Тўлиқ маълумот
  /// экрани — 3-қадам.
  /// 3-қадам (эга 2026-12-01): карточка босилса — таклифнинг тўлиқ саҳифаси.
  void _openOfferSheet(SmOffer o, String lang) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => SmOfferDetailScreen(controller: widget.controller, offer: o)));

  /// Деҳқон режими: шартномали деҳқонлар (нав → вилоятга етказиладиган + мавжуд → 1 кг нархи ўсиши), кейин
  /// «Бошқа сотувчилар» (шартномасиз/оддий таклифлар — алоҳида, эга: қайта сотувчи мақоми алоҳида).
  Widget _farmerScaffold(BuildContext context, String lang) {
    final c = widget.controller;
    final fd = c.access.farmerDirect;
    final title = context.tr('sm_farmer_group_title').replaceAll('{group}', widget.group.name(lang));
    return Scaffold(
      backgroundColor: context.ava.bg,
      appBar: AppBar(
        title: Text(title, maxLines: 2),
        actions: [SmCartAction(controller: c, onTap: () => smOpenCart(context, c))],
      ),
      bottomNavigationBar: SmBottomBar(controller: c, onCart: () => smOpenCart(context, c)),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final all = c.offersByGroup[widget.group.id] ?? const <SmOffer>[];
          final farm = all.where((o) => c.isFarmerOffer(o)).toList();
          final others = all.where((o) => !farm.contains(o)).toList();
          final varieties = smVarieties(farm);
          final selected = varieties.any((v) => v.id == _variety) ? _variety : (varieties.isEmpty ? null : varieties.first.id);
          final region = c.deliveryArea.regionId;
          final list = smSortFarmerOffers(farm.where((o) => o.varietyId == selected), buyerRegionId: region);
          final ink2 = context.ava.ink2;
          return ListView(
            key: const PageStorageKey('sm_farmer_group_list'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              Text(context.tr('sm_farmer_group_note'),
                  key: const ValueKey('sm_farmer_group_note'), style: TextStyle(fontSize: 14, color: ink2)),
              const SizedBox(height: 12),
              if (farm.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(context.tr('sm_group_soon'),
                      key: const ValueKey('sm_group_soon'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
                )
              else ...[
                if (varieties.length > 1 || (varieties.length == 1 && varieties.first.names.isNotEmpty))
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final v in varieties)
                        ChoiceChip(
                          key: ValueKey('sm_variety_${v.id}'),
                          label: Text(v.names.isEmpty ? widget.group.name(lang) : localizedName(v.names, lang),
                              style: const TextStyle(fontSize: 15)),
                          selected: v.id == selected,
                          materialTapTargetSize: MaterialTapTargetSize.padded,
                          onSelected: (_) => setState(() => _variety = v.id),
                        ),
                    ],
                  ),
                const SizedBox(height: 12),
                for (final o in list) ...[
                  SmFarmerOfferCard(
                    key: ValueKey('sm_farmer_offer_${o.id}'),
                    offer: o,
                    lang: lang,
                    farmer: fd,
                    deliverable: region.isNotEmpty && o.seller?.regionId == region,
                    onAdd: (qty) => _onAdd(o, qty, lang),
                  ),
                  const SizedBox(height: 10),
                ],
              ],
              if (others.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(context.tr('sm_farmer_others_title'),
                    key: const ValueKey('sm_farmer_others_title'),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                for (final o in smSortOffersAsc(others)) ...[
                  SmOfferCard(
                    key: ValueKey('sm_offer_${o.id}'),
                    offer: o,
                    groupName: widget.group.name(lang),
                    lang: lang,
                    onAdd: (qty) => _onAdd(o, qty, lang),
                  ),
                  const SizedBox(height: 10),
                ],
              ],
            ],
          );
        },
      ),
    );
  }

  // ── «Виртуал бозор» таклифлари (эга 2026-12-22) ──
  SmBazaarSort _bzSort = SmBazaarSort.cheap;
  final Map<String, int> _bzQty = {};
  final List<String> _bzCompare = [];
  Set<String> _bought = const {};

  /// «Аввал олгансиз» — ўз буюртмаларидан (сессия кеши, ≤ 50 ҳужжат; янги ўқиш фақат биринчи марта). Хато — белгисиз.
  Future<void> _loadBought() async {
    try {
      final list = await (widget.ordersLoader ?? loadSupermarketOrdersCached)();
      if (!mounted) return;
      setState(() => _bought = smBoughtBeforeIds([
            for (final o in list) (at: o.createdAt, status: o.status, lines: smOrderLineRefs(o.items.map((i) => i.raw))),
          ]));
    } catch (e) {
      debugPrint('[Supermarket] SM_BOUGHT_BEFORE_FAILED: $e');
    }
  }

  int _bzQtyOf(SmOffer o) => _bzQty[o.id] ?? smQuickAddQty(o) ?? o.minOrderMilli;

  List<SmOffer> _bzCompareOffers() => [
        for (final id in _bzCompare)
          if (widget.controller.offers[id] case final o? when o.available) o,
      ];

  void _bzToggleCompare(String id, bool on) => setState(() {
        _bzCompare.remove(id);
        if (on) _bzCompare.add(id);
      });

  /// «Кейинги» — шу экран ўрнига (орқага — бозорнинг ўша жойи).
  void _openNext(SmGroup next) => Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => SmGroupScreen(controller: widget.controller, group: next, bazaar: true, ordersLoader: widget.ordersLoader)));

  void _openCompare(List<SmOffer> offers) => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SmOfferCompareScreen(
            controller: widget.controller,
            group: widget.group,
            offers: offers,
            qtyMilli: {for (final o in offers) o.id: _bzQtyOf(o)},
          )));

  /// Бозор таклифлари: 2 устун, ФАҚАТ бор таклифлар, саралаш чиплари, белгилар; пастда «Солиштириш (N)» ва «Кейинги»
  /// мавжуд сават панели ([SmBottomBar]) устида.
  Widget _bazaarScaffold(BuildContext context, String lang) {
    final c = widget.controller;
    final t = context.ava;
    final g = widget.group;
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(
        title: Text(g.name(lang), maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [SmCartAction(controller: c, onTap: () => smOpenCart(context, c))],
      ),
      bottomNavigationBar: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final next = smNextGroup(c.taxonomy, g, c.offersByGroup);
          final cmp = _bzCompareOffers();
          return Column(mainAxisSize: MainAxisSize.min, children: [
            if (next != null || cmp.length >= 2)
              Material(
                color: t.surface,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: Row(children: [
                    if (cmp.length >= 2)
                      Expanded(
                        child: FilledButton.tonal(
                          key: const ValueKey('sm_bz_compare_open'),
                          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                          onPressed: () => _openCompare(cmp),
                          child: Text(context.tr('sm_bz_compare_n').replaceAll('{n}', '${cmp.length}'), maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                    if (cmp.length >= 2 && next != null) const SizedBox(width: 8),
                    if (next != null)
                      Expanded(
                        child: OutlinedButton(
                          key: const ValueKey('sm_bz_next'),
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                          onPressed: () => _openNext(next),
                          child: Text(context.tr('sm_bz_next').replaceAll('{group}', next.name(lang)),
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                  ]),
                ),
              ),
            SmBottomBar(controller: c, onCart: () => smOpenCart(context, c)),
          ]);
        },
      ),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final offers = smBazaarOffers(c.offersByGroup[g.id] ?? const <SmOffer>[], sort: _bzSort, bought: _bought);
          if (offers.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(context.tr('sm_group_soon'),
                    key: const ValueKey('sm_group_soon'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
              ),
            );
          }
          final cheapest = smBazaarCheapestId(offers);
          final now = DateTime.now();
          // «Деҳқондан» — фақат «Озиқ-овқат» йўналишида (эга 2026-12-23; мавжуд [SmTaxonomy.isFoodGroup]).
          final farmerOk = c.taxonomy.isFoodGroup(g.id);
          return CustomScrollView(
            key: PageStorageKey('sm_bz_offers_${g.id}'),
            slivers: [
              SliverToBoxAdapter(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                  child: Row(children: [
                    for (final s in SmBazaarSort.values)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          key: ValueKey('sm_bz_sort_${s.name}'),
                          label: Text(context.tr(kSmBazaarSortKeys[s]!),
                              style: TextStyle(fontSize: 14, color: _bzSort == s ? t.brandInk : t.ink)),
                          selected: _bzSort == s,
                          selectedColor: t.brand,
                          showCheckmark: false,
                          onSelected: (_) => setState(() => _bzSort = s),
                        ),
                      ),
                  ]),
                ),
              ),
              if (g.weighed || offers.any((o) => o.weighed))
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                  sliver: SliverToBoxAdapter(child: SmWeighedNote(percent: c.access.weighHoldPercent)),
                ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                // Қатор баландлиги карта энидан (расм энига боғлиқ) — кенг экранда ҳам тошмайди (эга 2026-12-23).
                sliver: SliverLayoutBuilder(builder: (context, box) => SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    mainAxisExtent: SmBazaarOfferCard.extentFor(context, (box.crossAxisExtent - 10) / 2),
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, i) {
                      final o = offers[i];
                      return SmBazaarOfferCard(
                        offer: o,
                        title: o.varietyNames.isNotEmpty ? o.varietyName(lang) : (o.name.isNotEmpty ? o.name : g.name(lang)),
                        origin: smOfferArea(o, g, lang),
                        badges: smOfferBadges(o, cheapestId: cheapest, bought: _bought, farmer: farmerOk && c.isFarmerOffer(o), now: now),
                        qtyMilli: _bzQtyOf(o),
                        inCartMilli: c.cart.qtyOf(o.id),
                        onQty: (q) => setState(() => _bzQty[o.id] = q),
                        onAdd: () => _onAdd(o, _bzQtyOf(o), lang),
                        onCartQty: (q) => c.setQty(o.id, q),
                        compareSelected: _bzCompare.contains(o.id),
                        onCompare: (on) => _bzToggleCompare(o.id, on),
                        onOpen: () => _openOfferSheet(o, lang),
                      );
                    },
                    childCount: offers.length,
                  ),
                )),
              ),
            ],
          );
        },
      ),
    );
  }

  // Аралаш сават мумкин (эга 2026-11-29): расмийлаштиришда ҳар деҳқонга алоҳида буюртма (SupermarketController.cartParts).
  void _onAdd(SmOffer o, int qtyMilli, String lang) {
    final c = widget.controller;
    final rp = widget.replaceProductId;
    if (rp != null) {
      c.replaceOffer(rp, o.id, qtyMilli);
      Navigator.of(context).pop();
      return;
    }
    smAddToCartWithSnack(context, c, o, qtyMilli, groupName: widget.group.name(lang), lang: lang);
  }
}

/// Саватга қўшиш + «… саватга қўшилди» (Сават тугмаси билан). Гуруҳ ва аралаш категория экранлари учун умумий.
void smAddToCartWithSnack(
  BuildContext context,
  SupermarketController c,
  SmOffer o,
  int qtyMilli, {
  required String groupName,
  required String lang,
}) {
  c.addToCart(o.id, qtyMilli);
  final name = o.varietyNames.isNotEmpty ? o.varietyName(lang) : (o.name.isNotEmpty ? o.name : groupName);
  final unit = smOfferUnitLabel(context, o);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      key: const ValueKey('sm_added_snack'),
      content: Text(context
          .tr('sm_added_to_cart')
          .replaceAll('{name}', name)
          .replaceAll('{qty}', '${smFormatQty(qtyMilli)} $unit'.trim())),
      action: SnackBarAction(label: context.tr('cart'), onPressed: () => smOpenCart(context, c)),
    ));
}

/// Маҳсулот видеоси (эга 2026-12-07): ФАҚАТ шу таклиф клипи, пастда ном/нарх ва «＋ Саватга» ([qtyMilli] ёки энг кичик
/// миқдор, мавжуд [smAddToCartWithSnack] орқали). Клип битта `get` билан ўқилади (белги каталогда — N+1 йўқ).
Future<void> smOpenOfferVideo(
  BuildContext context,
  SupermarketController c,
  SmOffer o, {
  required String groupName,
  required String lang,
  int? qtyMilli,
  // Аввал ўқилган клип (галереядаги ички плеердан, эга 2026-12-08) — қайта ўқилмайди.
  TvClip? clip,
}) async {
  final v = o.video;
  if (v == null) return;
  final qty = qtyMilli ?? smQuickAddQty(o) ?? 0;
  final canBuy = o.available && qty > 0 && smIsValidQty(qty, o.stepMilli);
  final title = o.varietyNames.isNotEmpty ? o.varietyName(lang) : (o.name.isNotEmpty ? o.name : groupName);
  await openProductClip(
    context,
    clipId: v.clipId,
    clip: clip,
    title: title,
    priceText: smOfferPrice(context, o),
    actionLabel: canBuy ? context.tr('sm_quick_add') : '',
    onAction: canBuy ? (ctx) => smAddToCartWithSnack(ctx, c, o, qty, groupName: groupName, lang: lang) : null,
  );
}

/// Карточка босилса — батафсил карточка (миқдор танлаш билан) пастдан. Тўлиқ маълумот экрани — 3-қадам.
/// [initialQtyMilli] ва [buttonLabelKey] — саватдаги миқдорни ўзгартиришда («✓ Саватда», эга 2026-12-02).
Future<void> smShowOfferSheet(
  BuildContext context, {
  required SmOffer offer,
  required String groupName,
  required String lang,
  required ValueChanged<int> onAdd,
  int? initialQtyMilli,
  String? buttonLabelKey,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheet) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: SingleChildScrollView(
        child: SmOfferCard(
          key: ValueKey('sm_sheet_offer_${offer.id}'),
          offer: offer,
          groupName: groupName,
          lang: lang,
          initialQtyMilli: initialQtyMilli,
          buttonLabelKey: buttonLabelKey,
          onAdd: (qty) {
            Navigator.of(sheet).pop();
            onAdd(qty);
          },
        ),
      ),
    ),
  );
}

/// «✓ Саватда: 2 кг» босилди (эга 2026-12-02, (а)): шу ерда миқдорни ўзгартириш — саватдаги миқдор билан очилади,
/// «Сақлаш» миқдорни алмаштиради (қўшмайди).
Future<void> smChangeCartQty(BuildContext context, SupermarketController c, SmOffer o, {required String groupName, required String lang}) =>
    smShowOfferSheet(
      context,
      offer: o,
      groupName: groupName,
      lang: lang,
      initialQtyMilli: c.cart.qtyOf(o.id),
      buttonLabelKey: 'save',
      onAdd: (qty) => c.setQty(o.id, qty),
    );

/// Битта таклиф: сифат/қадоқ/партия ёрлиғи, нарх/бирлик, пакетда бирлик нархи, миқдор, сатр суммаси.
class SmOfferCard extends StatefulWidget {
  const SmOfferCard({
    super.key,
    required this.offer,
    required this.groupName,
    required this.lang,
    required this.onAdd,
    this.replaceMode = false,
    this.initialQtyMilli,
    this.buttonLabelKey,
    this.onVideo,
  });

  final SmOffer offer;
  final String groupName;
  final String lang;
  final ValueChanged<int> onAdd;

  /// Маҳсулот видеоси (эга 2026-12-07): `offer.video` бўлса расм устида «▶ 0:10»; босилса — шу.
  final VoidCallback? onVideo;
  final bool replaceMode;
  final int? initialQtyMilli;

  /// Тугма матни калити; `null` — «Саватга қўшиш» / «Шуни танлаш».
  final String? buttonLabelKey;

  @override
  State<SmOfferCard> createState() => _SmOfferCardState();
}

class _SmOfferCardState extends State<SmOfferCard> {
  late int _qty = widget.initialQtyMilli != null && widget.initialQtyMilli! > 0
      ? smSnapQty(widget.initialQtyMilli!, widget.offer.stepMilli)
      : widget.offer.stepMilli;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final o = widget.offer;
    final enabled = o.available;
    final labels = [
      o.qualityName(widget.lang),
      o.packLabel,
    ].where((s) => s.isNotEmpty).join(' · ');
    final perUnit = o.unitPriceOfPack;
    final unitLabel = smOfferUnitLabel(context, o);
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: c.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (o.video == null)
                  SmThumb(url: o.imageUrl)
                else
                  Stack(clipBehavior: Clip.none, children: [
                    SmThumb(url: o.imageUrl),
                    Positioned(
                      left: 0,
                      bottom: 0,
                      child: ProductVideoBadge(
                          key: ValueKey('sm_offer_video_${o.id}'), seconds: o.video!.seconds, onTap: widget.onVideo),
                    ),
                  ]),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(o.name.isEmpty ? widget.groupName : o.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.ink)),
                      if (labels.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(labels, style: TextStyle(fontSize: 14, color: c.ink2)),
                      ],
                      const SizedBox(height: 4),
                      Text(smOfferPrice(context, o),
                          key: ValueKey('sm_offer_price_${o.id}'),
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.ink)),
                      if (perUnit != null)
                        Text(
                          context
                              .tr('sm_unit_price')
                              .replaceAll('{unit}', smUnitLabel(context, o.packUnit))
                              .replaceAll('{price}', formatMoney(perUnit)),
                          key: ValueKey('sm_offer_unit_price_${o.id}'),
                          style: TextStyle(fontSize: 14, color: c.ink2),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (!enabled)
              Text(context.tr(smUnavailableKey(o)),
                  key: ValueKey('sm_offer_oos_${o.id}'),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.danger))
            else
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SmQtyStepper(
                    qtyMilli: _qty,
                    stepMilli: o.stepMilli,
                    unitLabel: unitLabel,
                    maxMilli: o.maxQtyMilli,
                    onChanged: (v) => setState(() => _qty = v),
                  ),
                  Text(formatMoney(smLineTotal(o.price, _qty)),
                      key: ValueKey('sm_offer_total_${o.id}'),
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.ink)),
                ],
              ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: ValueKey('sm_offer_add_${o.id}'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: enabled && smIsValidQty(_qty, o.stepMilli) ? () => widget.onAdd(_qty) : null,
                child: Text(
                  context.tr(widget.buttonLabelKey ?? (widget.replaceMode ? 'sm_choose_this' : 'sm_add_to_cart')),
                  style: const TextStyle(fontSize: 16),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
