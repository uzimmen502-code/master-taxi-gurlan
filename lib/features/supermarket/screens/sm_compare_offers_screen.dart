import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../domain/sm_offer.dart';
import '../domain/sm_qty.dart';
import '../domain/sm_showcase.dart';
import '../domain/sm_taxonomy.dart';
import '../supermarket_controller.dart';
import '../widgets/sm_showcase_widgets.dart';
import '../widgets/sm_widgets.dart';
import 'sm_group_screen.dart' show smAddToCartWithSnack;
import 'sm_offer_detail_screen.dart';
import 'supermarket_home_screen.dart';

/// Солиштириш учун энг кўп таклиф (эга 2026-12-01: «2–3 та таклиф»).
const kSmCompareMax = 3;

/// Солиштириш жадвали қаторлари (соф): ҳар бир таклиф учун бир хил калитлар тартиби — нарх, «10 бирлик нархи»
/// (тортиладиганда), нав, сифат, ҳосил йили, ҳудуд, гуруҳ хусусиятлари (барча таклифлар гуруҳлари таърифлари
/// бирлашмаси, биринчи учраш тартибида), қолдиқ, нарх вақти. Ҳамма таклифда бўш қатор — ташланади.
List<({String key, String label, List<String> values})> smCompareRows(
  BuildContext context, {
  required List<SmOffer> offers,
  required SmTaxonomy taxonomy,
  required String lang,
  required DateTime now,
}) {
  final rows = <({String key, String label, List<String> values})>[];
  void add(String key, String label, String Function(SmOffer o) f) {
    final vals = [for (final o in offers) f(o).trim()];
    if (vals.any((v) => v.isNotEmpty)) rows.add((key: key, label: label, values: [for (final v in vals) v.isEmpty ? '—' : v]));
  }

  add('price', context.tr('sm_compare_price'), (o) => smPricePerUnit(context, o.price, o.unit));
  if (offers.any((o) => o.weighed && o.unit == 'kg')) {
    final kg = smUnitLabel(context, 'kg');
    add('per10', context.tr('sm_compare_per10').replaceAll('{unit}', kg),
        (o) => o.unit == 'kg' ? formatMoney(smLineTotal(o.price, 10000)) : '');
  }
  add('variety', context.tr('sm_detail_variety'), (o) => o.varietyNames.isNotEmpty ? o.varietyName(lang) : '');
  add('quality', context.tr('sm_detail_quality'), (o) => o.qualityName(lang));
  add('harvest', context.tr('sm_detail_harvest'), (o) => o.harvestYear == null ? '' : '${o.harvestYear}');
  add('area', context.tr('sm_detail_area'), (o) => smOfferArea(o, taxonomy.group(o.groupId), lang));
  final defs = <String, SmGroupAttr>{};
  for (final o in offers) {
    for (final a in taxonomy.group(o.groupId)?.attrs ?? const <SmGroupAttr>[]) {
      defs.putIfAbsent(a.key, () => a);
    }
  }
  for (final a in defs.values.where((a) => a.key != kSmAreaAttrKey)) {
    add('attr_${a.key}', a.name(lang), (o) {
      final own = taxonomy.group(o.groupId)?.attrs.where((x) => x.key == a.key).firstOrNull ?? a;
      return own.display(o.attrs[a.key], lang);
    });
  }
  add('stock', context.tr('sm_compare_stock'), (o) {
    if (!o.available) return context.tr(smUnavailableKey(o));
    return o.stockMilli == null ? '' : '${smFormatQty(o.stockMilli!)} ${smUnitLabel(context, o.unit)}'.trim();
  });
  add('updated', context.tr('sm_compare_updated'), (o) {
    return switch (smPriceAge(o.priceUpdatedAt, now)) {
      SmPriceAge.today => smTashkentHhMm(o.priceUpdatedAt!),
      SmPriceAge.yesterday => context.tr('sm_price_yesterday').split(':').last.trim(),
      SmPriceAge.older => formatDateShort(o.priceUpdatedAt),
      SmPriceAge.unknown => '',
    };
  });
  return rows;
}

/// 5-қадам (эга 2026-12-01): белгиланган 2–3 таклиф ёнма-ён — расм, ном, жадвал, ҳар бирида «＋ Саватга».
/// Мақсад — энг арзонини эмас, нарх ва сифат ўртасида ўзига маъқулини танлаш.
class SmCompareOffersScreen extends StatelessWidget {
  const SmCompareOffersScreen({super.key, required this.controller, required this.offers});

  final SupermarketController controller;
  final List<SmOffer> offers;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final t = context.ava;
    final lang = context.contentLang;
    final rows = smCompareRows(context, offers: offers, taxonomy: c.taxonomy, lang: lang, now: DateTime.now());
    String titleOf(SmOffer o) {
      final g = c.taxonomy.group(o.groupId)?.name(lang) ?? '';
      return o.varietyNames.isNotEmpty ? o.varietyName(lang) : (o.name.isNotEmpty ? o.name : g);
    }

    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(
        title: Text(context.tr('sm_compare_offers_title')),
        actions: [SmCartAction(controller: c, onTap: () => smOpenCart(context, c))],
      ),
      body: LayoutBuilder(builder: (context, box) {
        // Тор экранда (телефон) 3 устун ҳам сиғсин: ёрлиқ устуни торроқ, устун энг ками 80.
        final labelW = box.maxWidth < 480 ? 84.0 : 112.0;
        final colW = ((box.maxWidth - 32 - labelW) / offers.length).clamp(80.0, 220.0);
        Widget cell(Widget child, {bool head = false}) => Container(
              width: colW,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              alignment: Alignment.topLeft,
              child: child,
            );
        return SingleChildScrollView(
          key: const ValueKey('sm_compare_list'),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: labelW),
                for (final o in offers)
                  cell(
                    InkWell(
                      key: ValueKey('sm_compare_head_${o.id}'),
                      onTap: () => Navigator.of(context)
                          .push(MaterialPageRoute<void>(builder: (_) => SmOfferDetailScreen(controller: c, offer: o))),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: AspectRatio(aspectRatio: 4 / 3, child: SmCoverImage(url: o.imageUrl, cacheWidth: 300)),
                        ),
                        const SizedBox(height: 6),
                        Text(titleOf(o),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: t.ink)),
                      ]),
                    ),
                  ),
              ]),
              for (final (i, r) in rows.indexed)
                Container(
                  key: ValueKey('sm_compare_row_${r.key}'),
                  decoration: BoxDecoration(
                    color: i.isEven ? t.surface : t.bg,
                    border: Border(top: BorderSide(color: t.line)),
                  ),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(
                      width: labelW,
                      padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
                      child: Text(r.label, style: TextStyle(fontSize: 12, color: t.ink2)),
                    ),
                    for (var j = 0; j < offers.length; j++)
                      cell(Text(r.values[j],
                          key: ValueKey('sm_compare_${r.key}_${offers[j].id}'),
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: r.key == 'price' ? FontWeight.w700 : FontWeight.w500,
                              color: t.ink))),
                  ]),
                ),
              const SizedBox(height: 8),
              Row(children: [
                SizedBox(width: labelW),
                for (final o in offers)
                  cell(
                    smQuickAddQty(o) == null
                        ? const SizedBox.shrink()
                        : OutlinedButton.icon(
                            key: ValueKey('sm_compare_add_${o.id}'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(44),
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              foregroundColor: t.brandText,
                              side: BorderSide(color: t.brand),
                            ),
                            onPressed: () => smAddToCartWithSnack(context, c, o, smQuickAddQty(o)!,
                                groupName: c.taxonomy.group(o.groupId)?.name(lang) ?? '', lang: lang),
                            icon: const Icon(Icons.add_shopping_cart_rounded, size: 20),
                            // Тор устунда матн сиғмаса фақат белги қолади (FittedBox).
                            label: FittedBox(fit: BoxFit.scaleDown, child: Text(context.tr('sm_compare_add_short'))),
                          ),
                  ),
              ]),
            ]),
          ),
        );
      }),
    );
  }
}

/// Пастки «Солиштириш (N) ›» панели (гуруҳ ва аралаш экранлар учун умумий).
class SmCompareBar extends StatelessWidget {
  const SmCompareBar({super.key, required this.count, required this.onOpen, required this.onClear});

  final int count;
  final VoidCallback onOpen;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    return Container(
      key: const ValueKey('sm_compare_bar'),
      color: t.surface,
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(children: [
        Expanded(
          child: FilledButton.icon(
            key: const ValueKey('sm_compare_open'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
            onPressed: count >= 2 ? onOpen : null,
            icon: const Icon(Icons.compare_arrows_rounded),
            label: Text(context.tr('sm_compare_n').replaceAll('{n}', '$count')),
          ),
        ),
        IconButton(
          key: const ValueKey('sm_compare_clear'),
          tooltip: context.tr('sm_clear'),
          onPressed: onClear,
          icon: const Icon(Icons.close_rounded),
        ),
      ]),
    );
  }
}

/// Солиштириш танловини алмаштириш: бор бўлса олиб ташлайди; 3 тадан ошса — хабар ва ўзгармайди.
Set<String> smToggleCompare(BuildContext context, Set<String> current, String offerId) {
  if (current.contains(offerId)) return {...current}..remove(offerId);
  if (current.length >= kSmCompareMax) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(key: const ValueKey('sm_compare_max_snack'), content: Text(context.tr('sm_compare_max'))));
    return current;
  }
  return {...current, offerId};
}
