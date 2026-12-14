import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../tv_market/widgets/product_video_badge.dart';
import '../domain/sm_offer.dart';
import '../domain/sm_qty.dart';
import '../domain/sm_showcase.dart';
import '../domain/sm_taxonomy.dart';
import 'sm_waitlist.dart';
import 'sm_widgets.dart';

/// Тўлиқ кенгликдаги расм (тармоқ) ёки ўрин — витрина карточкалари учун.
class SmCoverImage extends StatelessWidget {
  const SmCoverImage({super.key, required this.url, this.cacheWidth = 400});

  final String url;
  final int cacheWidth;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final ph = ColoredBox(
      color: c.surface2,
      child: Center(child: Icon(Icons.local_grocery_store_outlined, color: c.ink3, size: 28)),
    );
    if (url.isEmpty) return ph;
    if (!smDiskImageCache) {
      return Image.network(url, fit: BoxFit.cover, cacheWidth: cacheWidth, errorBuilder: (_, __, ___) => ph);
    }
    // Диск кеши (эга 2026-12-03 «расмлар кечикиб чиқяпти»): Image.network фақат хотирада сақларди —
    // ҳар очилишда қайта юкланарди. Юкланаётганда — ўрин (бўш оқ жой эмас).
    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      memCacheWidth: cacheWidth,
      fadeInDuration: const Duration(milliseconds: 120),
      placeholder: (_, __) => ph,
      errorWidget: (_, __, ___) => ph,
    );
  }
}

/// Витринадаги гуруҳ плиткаси: расм, ном, «N та таклиф», «X дан» (ёки «Намуна» / «Тез орада»).
class SmGroupTile extends StatelessWidget {
  const SmGroupTile({super.key, required this.id, required this.title, required this.summary, required this.onTap, this.imageUrl = ''});

  /// Таксономия расми (эга 2026-12-01) — бўлса шу, бўлмаса биринчи таклиф расми.
  final String imageUrl;

  /// Калит учун: гуруҳ id'си ёки аралаш категория учун «cat_» + id.
  final String id;
  final String title;
  final SmGroupSummary summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final empty = summary.isEmpty;
    final String priceLine;
    if (empty) {
      priceLine = context.tr('sm_group_soon_short');
    } else if (summary.cheapest != null) {
      priceLine = context.tr('sm_price_from').replaceAll('{price}', formatPrice(summary.cheapest!));
    } else {
      priceLine = context.tr(summary.samplesOnly ? 'sm_sample_badge' : 'sm_out_of_stock');
    }
    return Material(
      key: ValueKey('sm_tile_$id'),
      color: empty ? c.surface2 : c.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: c.line)),
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 1.35,
              child: Opacity(opacity: empty ? 0.5 : 1, child: SmCoverImage(url: imageUrl.isNotEmpty ? imageUrl : summary.imageUrl, cacheWidth: 300)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: empty ? c.ink2 : c.ink)),
                  if (!empty)
                    Text(context.tr('sm_offers_count').replaceAll('{n}', '${summary.count}'),
                        key: ValueKey('sm_tile_count_$id'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: c.ink2)),
                  Text(priceLine,
                      key: ValueKey('sm_tile_price_$id'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: summary.cheapest != null ? 14 : 12,
                        fontWeight: summary.cheapest != null ? FontWeight.w700 : FontWeight.w400,
                        color: summary.cheapest != null ? c.ink : c.ink2,
                      )),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Гуруҳ ичидаги расмли таклиф карточкаси: нарх/бирлик, нав, сифат · ҳосил йили, ҳудуд, нарх янгиланган вақт,
/// қолдиқ огоҳлантириши, «＋ Саватга» (энг кичик миқдор). Карточка босилса — миқдор танлаш ([onOpen]).
class SmShowcaseOfferCard extends StatelessWidget {
  const SmShowcaseOfferCard({
    super.key,
    required this.offer,
    required this.groupName,
    required this.lang,
    required this.now,
    required this.onOpen,
    required this.onQuickAdd,
    this.groupLabel = '',
    this.onCompare,
    this.inCartMilli = 0,
    this.onInCartTap,
    this.onVideo,
  });

  /// Маҳсулот видеоси (эга 2026-12-07): `offer.video` бўлса расм пастки чап бурчагида «▶ 0:10»; босилса — шу.
  final VoidCallback? onVideo;

  /// ⇄ (эга 2026-12-02): шу гуруҳнинг солиштириш экранини очади; `null` — белги кўрсатилмайди.
  final VoidCallback? onCompare;

  /// Саватдаги миқдор (эга 2026-12-02): > 0 бўлса «＋ Саватга» ўрнига «✓ Саватда: N»; босилса — [onInCartTap]
  /// (миқдорни шу ерда ўзгартириш).
  final int inCartMilli;
  final VoidCallback? onInCartTap;

  /// Аралаш категорияда (эга 2026-12-01): карточка тепасида кичик гуруҳ номи («Тиш пасталари»).
  final String groupLabel;
  final SmOffer offer;
  final String groupName;
  final String lang;
  final DateTime now;
  final VoidCallback onOpen;
  final ValueChanged<int> onQuickAdd;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final o = offer;
    final unit = smOfferUnitLabel(context, o);
    final title = o.varietyNames.isNotEmpty ? o.varietyName(lang) : (o.name.isEmpty ? groupName : o.name);
    final meta = [o.qualityName(lang), if (o.harvestYear != null) '${o.harvestYear}']
        .where((s) => s.isNotEmpty)
        .join(' · ');
    final area = o.seller?.grownArea ?? '';
    final quick = smQuickAddQty(o);
    final age = smPriceAge(o.priceUpdatedAt, now);
    final small = TextStyle(fontSize: 12, color: c.ink2);
    return Material(
      key: ValueKey('sm_card_${o.id}'),
      color: c.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: c.line)),
      child: InkWell(
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 1.25,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Opacity(opacity: o.available ? 1 : 0.55, child: SmCoverImage(url: o.imageUrl)),
                  if (o.imageUrls.length > 1)
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: _Pill(
                        key: ValueKey('sm_card_photos_${o.id}'),
                        icon: Icons.photo_library_outlined,
                        text: '${o.imageUrls.length}',
                      ),
                    ),
                  if (onCompare != null)
                    Positioned(
                      right: 4,
                      top: 4,
                      child: Material(
                        key: ValueKey('sm_card_compare_${o.id}'),
                        color: c.surface.withValues(alpha: 0.92),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: onCompare,
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Icon(Icons.compare_arrows_rounded, size: 20, color: c.ink2, semanticLabel: context.tr('sm_compare')),
                          ),
                        ),
                      ),
                    ),
                  if (!o.available)
                    Positioned(
                      left: 6,
                      top: 6,
                      child: _Pill(key: ValueKey('sm_card_na_${o.id}'), text: context.tr(smUnavailableKey(o))),
                    ),
                  if (o.video != null)
                    Positioned(
                      left: 6,
                      bottom: 6,
                      child: ProductVideoBadge(key: ValueKey('sm_card_video_${o.id}'), seconds: o.video!.seconds, onTap: onVideo),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (groupLabel.isNotEmpty)
                    Text(groupLabel,
                        key: ValueKey('sm_card_group_${o.id}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: small),
                  Text.rich(
                    TextSpan(children: [
                      TextSpan(
                          text: formatPrice(o.price),
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.ink)),
                      TextSpan(
                          text: unit.isEmpty ? ' $kCurrencySum' : ' $kCurrencySum/$unit',
                          style: TextStyle(fontSize: 12, color: c.ink2)),
                    ]),
                    key: ValueKey('sm_card_price_${o.id}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.ink)),
                  if (meta.isNotEmpty) Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                  if (area.isNotEmpty)
                    Row(
                      children: [
                        Icon(Icons.place_outlined, size: 13, color: c.ink2),
                        const SizedBox(width: 2),
                        Expanded(child: Text(area, maxLines: 1, overflow: TextOverflow.ellipsis, style: small)),
                      ],
                    ),
                  if (age != SmPriceAge.unknown)
                    Text(
                      switch (age) {
                        SmPriceAge.today => context.tr('sm_price_today').replaceAll('{time}', smTashkentHhMm(o.priceUpdatedAt!)),
                        SmPriceAge.yesterday => context.tr('sm_price_yesterday'),
                        _ => context.tr('sm_price_date').replaceAll('{date}', formatDateShort(o.priceUpdatedAt)),
                      },
                      key: ValueKey('sm_card_age_${o.id}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: age == SmPriceAge.today ? c.ok : c.ink2),
                    ),
                  // Тугаган (намуна эмас, эга 2026-12-03): «Келганда хабар беринг» — тўловсиз навбат (сервер ёзадигани — waitlistOpen).
                  if (!o.available && o.waitlistOpen) SmNotifyWhenBackButton(productId: o.id, compact: true),
                  // Қолдиқ (эга 2026-12-03): ҳамкор киритган миқдордан тизим ҳисоблаган «Қолди» — доим; кам бўлса қизил.
                  if (smLowStock(o))
                    Text(context.tr('sm_low_stock').replaceAll('{qty}', '${smFormatQty(o.stockMilli!)} $unit'.trim()),
                        key: ValueKey('sm_card_low_${o.id}'),
                        maxLines: 1,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.danger))
                  else if (smStockShown(o))
                    Text(context.tr('sm_low_stock').replaceAll('{qty}', '${smFormatQty(o.stockMilli!)} $unit'.trim()),
                        key: ValueKey('sm_card_stock_${o.id}'),
                        maxLines: 1,
                        style: TextStyle(fontSize: 12, color: c.ink2)),
                  if (inCartMilli > 0) ...[
                    const SizedBox(height: 8),
                    SmInCartButton(
                      key: ValueKey('sm_card_incart_${o.id}'),
                      label: context.tr('sm_in_cart_qty').replaceAll('{qty}', '${smFormatQty(inCartMilli)} $unit'.trim()),
                      onTap: onInCartTap,
                    ),
                  ] else if (quick != null) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        key: ValueKey('sm_card_add_${o.id}'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(40),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          foregroundColor: c.brandText,
                          side: BorderSide(color: c.brand),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: () => onQuickAdd(quick),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: Text(context.tr('sm_quick_add'),
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// «✓ Саватда: 2 кг» (эга 2026-12-02): яшил тугма, босилса — миқдорни ўзгартириш.
class SmInCartButton extends StatelessWidget {
  const SmInCartButton({super.key, required this.label, required this.onTap, this.dense = false});

  final String label;
  final VoidCallback? onTap;

  /// Солиштириш қаторида — ихчам.
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return SizedBox(
      width: dense ? null : double.infinity,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          minimumSize: Size(dense ? 0 : double.infinity, dense ? 32 : 40),
          padding: EdgeInsets.symmetric(horizontal: dense ? 8 : 6),
          tapTargetSize: dense ? MaterialTapTargetSize.shrinkWrap : MaterialTapTargetSize.padded,
          foregroundColor: c.ok,
          backgroundColor: c.ok.withValues(alpha: 0.08),
          side: BorderSide(color: c.ok.withValues(alpha: 0.6)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        onPressed: onTap,
        child: Text(label,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: dense ? 12 : 14, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

/// Ихчам танлаш чиплари (эга 2026-12-02: «матн ўлчамига яқин»): бир неча қаторга ўралади; [collapsedCount] дан
/// кўп бўлса — охирида «Яна ▾» (эга 2026-12-07: «Бошқалар» — энди ҳақиқий гуруҳ номи) (босилса ҳаммаси очилади).
class SmCompactChips extends StatefulWidget {
  const SmCompactChips({
    super.key,
    required this.items,
    required this.selectedId,
    required this.onSelected,
    this.collapsedCount = 11,
    this.keyPrefix = 'sm_chip',
  });

  /// (id, label); id `null` — «Ҳаммаси».
  final List<(String?, String)> items;
  final String? selectedId;
  final ValueChanged<String?> onSelected;
  final int collapsedCount;
  final String keyPrefix;

  @override
  State<SmCompactChips> createState() => _SmCompactChipsState();
}

class _SmCompactChipsState extends State<SmCompactChips> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final items = widget.items;
    // Танланган чип яшириниб қолмасин — йиғилганда ҳам кўринади.
    final selIndex = items.indexWhere((x) => x.$1 == widget.selectedId);
    final collapse = !_expanded && items.length > widget.collapsedCount + 1;
    final shown = !collapse
        ? items
        : [
            ...items.take(widget.collapsedCount),
            if (selIndex >= widget.collapsedCount) items[selIndex],
          ];
    Widget chip(String key, String label, bool on, VoidCallback onTap) => Material(
          key: ValueKey(key),
          color: on ? c.brand : c.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: on ? c.brand : c.line)),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              child: Text(label,
                  style: TextStyle(
                      fontSize: 13, height: 1.25, fontWeight: on ? FontWeight.w600 : FontWeight.w400, color: on ? c.brandInk : c.ink)),
            ),
          ),
        );
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final (id, label) in shown)
          chip('${widget.keyPrefix}_${id ?? 'all'}', label, id == widget.selectedId, () => widget.onSelected(id)),
        if (collapse)
          chip('${widget.keyPrefix}_more', '${context.tr('sm_chips_more')} ▾', false, () => setState(() => _expanded = true)),
      ],
    );
  }
}

/// Йўналиш номи: сервер `names` бўлса — ўша, бўлмаса lang `sm_dept_<id>`.
String smDepartmentName(BuildContext context, SmDepartment d, String lang) =>
    d.names.isNotEmpty ? localizedName(d.names, lang, fallback: d.id) : context.tr('sm_dept_${d.id}');

/// Йўналиш иконкаси (расм бўлмаганда): сервер/сукут калити → Material иконка.
IconData smDepartmentIcon(String key) => switch (key) {
      'food' => Icons.restaurant_outlined,
      'household_chem' => Icons.sanitizer_outlined,
      'hygiene_kids' => Icons.child_friendly_outlined,
      'home_goods' => Icons.kitchen_outlined,
      'perfume' => Icons.spa_outlined,
      _ => Icons.local_grocery_store_outlined,
    };

/// Бош экрандаги йўналиш плиткаси: расм (ёки иконка) + ном; ёпиқ йўналиш — кулранг, «Тез орада».
class SmDepartmentTile extends StatelessWidget {
  const SmDepartmentTile({super.key, required this.department, required this.lang, required this.onTap});

  final SmDepartment department;
  final String lang;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final open = department.isOpen;
    return Material(
      key: ValueKey('sm_dept_${department.id}'),
      color: open ? c.surface : c.surface2,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: c.line)),
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (department.imageUrl.isNotEmpty)
                    Opacity(opacity: open ? 1 : 0.5, child: SmCoverImage(url: department.imageUrl, cacheWidth: 300))
                  else
                    ColoredBox(
                      color: open ? c.brandSoft : c.surface2,
                      child: Icon(smDepartmentIcon(department.icon.isEmpty ? department.id : department.icon),
                          size: 30, color: open ? c.brandText : c.ink3),
                    ),
                  if (!open)
                    Positioned(
                      left: 6,
                      top: 6,
                      child: _Pill(key: ValueKey('sm_dept_soon_${department.id}'), text: context.tr('sm_group_soon_short')),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
              child: Text(smDepartmentName(context, department, lang),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12, height: 1.2, fontWeight: FontWeight.w600, color: open ? c.ink : c.ink2)),
            ),
          ],
        ),
      ),
    );
  }
}
class _Pill extends StatelessWidget {
  const _Pill({super.key, required this.text, this.icon});

  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: c.surface.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 13, color: c.ink2), const SizedBox(width: 3)],
          Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.ink2)),
        ],
      ),
    );
  }
}
