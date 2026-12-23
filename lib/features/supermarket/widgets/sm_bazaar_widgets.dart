import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../domain/sm_bazaar.dart';
import '../domain/sm_offer.dart';
import '../domain/sm_qty.dart';
import '../domain/sm_showcase.dart';
import '../domain/sm_taxonomy.dart';
import '../screens/supermarket_home_screen.dart' show smCategoryIcon;
import '../supermarket_controller.dart';
import 'sm_showcase_widgets.dart';
import 'sm_widgets.dart';

/// FOOD City «Виртуал бозор» виджетлари (эга 2026-12-22): режим тугмаси, бозор кўриниши (категориялар вертикал, гуруҳлар
/// каруселда), йирик гуруҳ картаси (тўлиқ overlay), таклиф картаси (белгилар расм устида, ном/нарх пастда).

/// «X сўмдан/кг» (бирлик йўқ — «X сўмдан»).
String smBazaarFromText(BuildContext context, ({int price, String unit}) p) {
  final u = smUnitLabel(context, p.unit);
  return context
      .tr(u.isEmpty ? 'sm_bz_from' : 'sm_bz_from_unit')
      .replaceAll('{price}', formatPrice(p.price))
      .replaceAll('{unit}', u);
}

/// «Бозор | Каталог» режим тугмаси (сарлавҳада).
class SmModeToggle extends StatelessWidget {
  const SmModeToggle({super.key, required this.bazaar, required this.onChanged});

  final bool bazaar;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    Widget seg(String key, String label, bool on, bool value) => Material(
          key: ValueKey(key),
          color: on ? t.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: on ? null : () => onChanged(value),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 36),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Text(label,
                    maxLines: 1,
                    style: TextStyle(fontSize: 13, fontWeight: on ? FontWeight.w700 : FontWeight.w400, color: t.ink)),
              ),
            ),
          ),
        );
    // Эга 2026-12-23: узун йўналиш номи / катта шрифтда AppBar тошмасин — энг кўпи экран энининг 42 % (≤170 px),
    // сиғмаса кичраяди (сарлавҳа эса «…» билан қисқаради).
    final maxW = (MediaQuery.sizeOf(context).width * 0.42).clamp(96.0, 170.0).toDouble();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxW),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: DecoratedBox(
            decoration: BoxDecoration(color: t.brandSoft, borderRadius: BorderRadius.circular(10)),
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                seg('foodcity_mode_bazaar', context.tr('sm_mode_bazaar'), bazaar, true),
                seg('foodcity_mode_catalog', context.tr('sm_mode_catalog'), !bazaar, false),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Бозор кўриниши: тепада категория чиплари (босилса — ўша категорияга ўтади), остида категориялар вертикал, ҳар бирида
/// гуруҳлар карусели. Бўлимлар бир хил баландликда — ўтиш аниқ ва фақат кўринадиганлар (ва 1–2 кейинги) чизилади;
/// вертикал/карусел ҳолати PageStorage орқали тикланади (режим алмашганда ва ички экрандан қайтганда).
class SmBazaarView extends StatefulWidget {
  const SmBazaarView({
    super.key,
    required this.controller,
    required this.department,
    required this.onOpenGroup,
    this.header = const [],
    this.bucket = '',
  });

  final SupermarketController controller;
  final SmDepartment department;
  final ValueChanged<SmGroup> onOpenGroup;
  final List<Widget> header;

  /// Гуруҳ расми ҳаволаси учун Storage bucket ([smStorageBucket]); бўш — фақат категория расми / матнли карта.
  final String bucket;

  @override
  State<SmBazaarView> createState() => _SmBazaarViewState();
}

/// Бўлим баландлиги: сарлавҳа 44 + карусел 184 + оралиқ 20.
const double kSmBazaarSectionExtent = 248;
const double kSmBazaarCardWidth = 150;

class _SmBazaarViewState extends State<SmBazaarView> {
  final _scroll = ScrollController();
  final _headerKey = GlobalKey();
  int _active = 0;
  int _count = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  double get _headerHeight => _headerKey.currentContext?.size?.height ?? 0;

  void _onScroll() {
    if (_count == 0) return;
    final i = ((_scroll.offset - _headerHeight + kSmBazaarSectionExtent / 3) / kSmBazaarSectionExtent).floor().clamp(0, _count - 1);
    if (i != _active) setState(() => _active = i);
  }

  void _jump(int i) {
    setState(() => _active = i);
    if (!_scroll.hasClients) return;
    final target = (_headerHeight + i * kSmBazaarSectionExtent).clamp(0.0, _scroll.position.maxScrollExtent);
    _scroll.animateTo(target, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final t = context.ava;
    final lang = context.contentLang;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final sections = smBazaarSections(c.taxonomy, widget.department, c.offersByGroup);
        _count = sections.length;
        final active = _active.clamp(0, sections.isEmpty ? 0 : sections.length - 1);
        return Column(children: [
          if (sections.length > 1)
            SizedBox(
              height: 52,
              child: ListView.separated(
                key: const PageStorageKey('sm_bz_chips'),
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                itemCount: sections.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (context, i) {
                  final on = i == active;
                  return ChoiceChip(
                    key: ValueKey('sm_bz_chip_${sections[i].category.id}'),
                    label: Text(sections[i].category.name(lang),
                        style: TextStyle(fontSize: 13, fontWeight: on ? FontWeight.w700 : FontWeight.w400, color: on ? t.brandInk : t.ink)),
                    selected: on,
                    selectedColor: t.brand,
                    showCheckmark: false,
                    onSelected: (_) => _jump(i),
                  );
                },
              ),
            ),
          Expanded(
            child: CustomScrollView(
              key: const PageStorageKey('sm_bz_scroll'),
              controller: _scroll,
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    key: _headerKey,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: widget.header),
                  ),
                ),
                if (sections.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(context.tr('sm_soon'),
                          key: const ValueKey('sm_bz_empty'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
                    ),
                  ),
                SliverFixedExtentList(
                  itemExtent: kSmBazaarSectionExtent,
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => _BazaarSection(
                      section: sections[i],
                      offersByGroup: c.offersByGroup,
                      lang: lang,
                      bucket: widget.bucket,
                      onOpenGroup: widget.onOpenGroup,
                    ),
                    childCount: sections.length,
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 16)),
              ],
            ),
          ),
        ]);
      },
    );
  }
}

class _BazaarSection extends StatelessWidget {
  const _BazaarSection({
    required this.section,
    required this.offersByGroup,
    required this.lang,
    required this.bucket,
    required this.onOpenGroup,
  });

  final SmBazaarSection section;
  final Map<String, List<SmOffer>> offersByGroup;
  final String lang;
  final String bucket;
  final ValueChanged<SmGroup> onOpenGroup;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    final cat = section.category;
    return Column(
      key: ValueKey('sm_bz_section_${cat.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 44,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(cat.name(lang),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: t.ink)),
            ),
          ),
        ),
        SizedBox(
          height: 184,
          child: ListView.separated(
            key: PageStorageKey('sm_bz_car_${cat.id}'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            // Кўринадиганлар + кейинги 1–2 карта (расм ҳам шулар учунгина юкланади).
            cacheExtent: kSmBazaarCardWidth * 1.5,
            itemCount: section.groups.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, j) {
              final g = section.groups[j];
              return SmBazaarGroupCard(
                group: g,
                imageUrl: smBazaarCardImage(g, cat, bucket),
                fallbackIcon: smCategoryIcon(cat.icon),
                price: smBazaarGroupPrice(offersByGroup[g.id] ?? const <SmOffer>[]),
                lang: lang,
                onTap: () => onOpenGroup(g),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Йирик гуруҳ картаси (тўлиқ overlay): расм (гуруҳ → категория → матнли фон), пастда қорамтир полоса — ном ва
/// «X сўмдан/кг». Ўлчами қатъий — расм юкланаётганда ўрин ранги (жой сакрамайди).
class SmBazaarGroupCard extends StatelessWidget {
  const SmBazaarGroupCard({
    super.key,
    required this.group,
    required this.imageUrl,
    required this.fallbackIcon,
    required this.price,
    required this.lang,
    required this.onTap,
  });

  final SmGroup group;
  final String imageUrl;
  final IconData fallbackIcon;
  final ({int price, String unit})? price;
  final String lang;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    const white = Colors.white;
    return SizedBox(
      width: kSmBazaarCardWidth,
      child: Material(
        key: ValueKey('sm_bz_group_${group.id}'),
        color: t.surface2,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          child: Stack(fit: StackFit.expand, children: [
            if (imageUrl.isNotEmpty)
              SmCoverImage(key: ValueKey('sm_bz_img_${group.id}'), url: imageUrl, cacheWidth: 400)
            else
              ColoredBox(
                key: ValueKey('sm_bz_noimg_${group.id}'),
                color: t.brandSoft,
                child: Align(
                  alignment: const Alignment(0, -0.35),
                  child: Icon(fallbackIcon, size: 44, color: t.brandText.withValues(alpha: 0.45)),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ColoredBox(
                color: Colors.black.withValues(alpha: 0.55),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(group.name(lang),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: white)),
                    if (price != null)
                      Text(smBazaarFromText(context, price!),
                          key: ValueKey('sm_bz_price_${group.id}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5, color: white)),
                  ]),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Бозор таклиф картаси (эга 2026-12-22, вариант 1): расм устида белгилар (≤ 2), пастда ном, келиб чиқиши (бўлса),
/// бирлик нархи, қолдиқ, миқдор танлагич, «Саватга» / «✓ Саватда», «Солиштириш» белгиси.
class SmBazaarOfferCard extends StatelessWidget {
  const SmBazaarOfferCard({
    super.key,
    required this.offer,
    required this.title,
    required this.origin,
    required this.badges,
    required this.qtyMilli,
    required this.inCartMilli,
    required this.onQty,
    required this.onAdd,
    required this.onCartQty,
    required this.compareSelected,
    required this.onCompare,
    required this.onOpen,
  });

  final SmOffer offer;
  final String title;
  final String origin;
  final List<SmBadge> badges;

  /// Танланган миқдор (саватда йўқ бўлганда).
  final int qtyMilli;
  final int inCartMilli;
  final ValueChanged<int> onQty;
  final VoidCallback onAdd;

  /// Саватдаги миқдорни шу ерда ўзгартириш (0 — саватдан олинади).
  final ValueChanged<int> onCartQty;
  final bool compareSelected;
  final ValueChanged<bool> onCompare;
  final VoidCallback onOpen;

  /// Расм эни/бўйи нисбати (карта тепаси).
  static const imageAspect = 1.45;

  /// Карта баландлиги [cardWidth] эни учун (2 устунли тўр): расм — энига боғлиқ ([imageAspect]), остидаги қисм —
  /// қатъий 148 + матн (катта шрифтда кўпаяди). Эга 2026-12-23: аввал баландлик энидан қатъи назар 260 + матн эди —
  /// телефонда (карта ≈ 163 px) сиғарди, кенг экранда (800 px → карта 383 px, расм 264 px) карта 102 px тошарди.
  /// 360 px экранда натижа аввалгидек.
  static double extentFor(BuildContext context, double cardWidth) =>
      cardWidth / imageAspect + 148 + MediaQuery.textScalerOf(context).scale(112);

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    final o = offer;
    final perUnit = smUnitLabel(context, smOfferPerUnit(o));
    final small = TextStyle(fontSize: 12, color: t.ink2);
    final inCart = inCartMilli > 0;
    final qty = inCart ? inCartMilli : qtyMilli;
    final unit = smOfferUnitLabel(context, o);
    return Material(
      key: ValueKey('sm_bz_offer_${o.id}'),
      color: t.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: t.line)),
      child: InkWell(
        onTap: onOpen,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AspectRatio(
            aspectRatio: imageAspect,
            child: Stack(fit: StackFit.expand, children: [
              SmCoverImage(url: o.imageUrl, cacheWidth: 400),
              if (badges.isNotEmpty)
                Positioned(
                  left: 6,
                  top: 6,
                  right: 6,
                  child: Wrap(spacing: 4, runSpacing: 4, children: [for (final b in badges) _BadgePill(badge: b, offerId: o.id)]),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: t.ink)),
              if (origin.isNotEmpty)
                Text(origin, key: ValueKey('sm_bz_origin_${o.id}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
              Text.rich(
                TextSpan(children: [
                  TextSpan(text: formatPrice(smComparablePrice(o)), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: t.ink)),
                  TextSpan(text: perUnit.isEmpty ? ' $kCurrencySum' : ' $kCurrencySum/$perUnit', style: small),
                ]),
                key: ValueKey('sm_bz_offer_price_${o.id}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (o.unitPriceOfPack != null) Text(smOfferPrice(context, o), maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
              if (smStockShown(o))
                Text(context.tr('sm_low_stock').replaceAll('{qty}', '${smFormatQty(o.stockMilli!)} $unit'.trim()),
                    key: ValueKey('sm_bz_stock_${o.id}'), maxLines: 1, style: TextStyle(fontSize: 12, color: t.ok)),
              const SizedBox(height: 4),
              _MiniStepper(
                offerId: o.id,
                qtyMilli: qty,
                stepMilli: o.stepMilli,
                minMilli: inCart ? 0 : o.minOrderMilli,
                maxMilli: o.maxQtyMilli,
                unit: unit,
                onChanged: inCart ? onCartQty : onQty,
              ),
              const SizedBox(height: 4),
              if (inCart)
                SmInCartButton(
                  key: ValueKey('sm_bz_incart_${o.id}'),
                  label: context.tr('sm_in_cart_qty').replaceAll('{qty}', '${smFormatQty(inCartMilli)} $unit'.trim()),
                  onTap: null,
                )
              else
                FilledButton(
                  key: ValueKey('sm_bz_add_${o.id}'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(40),
                    backgroundColor: t.brand,
                    foregroundColor: t.brandInk,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: smIsValidQty(qty, o.stepMilli) && qty > 0 ? onAdd : null,
                  child: Text(context.tr('sm_add_to_cart'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
                ),
              InkWell(
                key: ValueKey('sm_bz_cmp_${o.id}'),
                onTap: () => onCompare(!compareSelected),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 36),
                  child: Row(children: [
                    Checkbox(
                      value: compareSelected,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onChanged: (v) => onCompare(v == true),
                    ),
                    Expanded(child: Text(context.tr('sm_compare'), maxLines: 1, overflow: TextOverflow.ellipsis, style: small)),
                  ]),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _BadgePill extends StatelessWidget {
  const _BadgePill({required this.badge, required this.offerId});

  final SmBadge badge;
  final String offerId;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    final (bg, fg) = switch (badge) {
      SmBadge.cheapest => (t.okSoft, t.ok),
      SmBadge.boughtBefore => (t.surface, t.brandText),
      SmBadge.newOffer => (t.warnSoft, t.warn),
      SmBadge.farmer => (t.brandSoft, t.brandText),
    };
    return Container(
      key: ValueKey('sm_bz_badge_${badge.name}_$offerId'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(context.tr(kSmBadgeKeys[badge]!), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: fg)),
    );
  }
}

/// Ихчам миқдор танлагич (2 устунли картага сиғади): − [1,5 кг] +.
class _MiniStepper extends StatelessWidget {
  const _MiniStepper({
    required this.offerId,
    required this.qtyMilli,
    required this.stepMilli,
    required this.minMilli,
    required this.maxMilli,
    required this.unit,
    required this.onChanged,
  });

  final String offerId;
  final int qtyMilli;
  final int stepMilli;
  final int minMilli;
  final int? maxMilli;
  final String unit;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    final canDec = qtyMilli - stepMilli >= minMilli;
    final canInc = maxMilli == null || qtyMilli + stepMilli <= maxMilli!;
    const box = BoxConstraints(minWidth: 40, minHeight: 40);
    return DecoratedBox(
      decoration: BoxDecoration(color: t.surface2, borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        IconButton(
          key: ValueKey('sm_bz_dec_$offerId'),
          constraints: box,
          padding: EdgeInsets.zero,
          onPressed: canDec ? () => onChanged(qtyMilli - stepMilli) : null,
          icon: const Icon(Icons.remove_rounded, size: 20),
        ),
        Expanded(
          child: Text('${smFormatQty(qtyMilli)} $unit'.trim(),
              key: ValueKey('sm_bz_qty_$offerId'),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: t.ink)),
        ),
        IconButton(
          key: ValueKey('sm_bz_inc_$offerId'),
          constraints: box,
          padding: EdgeInsets.zero,
          onPressed: canInc ? () => onChanged(qtyMilli + stepMilli) : null,
          icon: const Icon(Icons.add_rounded, size: 20),
        ),
      ]),
    );
  }
}
