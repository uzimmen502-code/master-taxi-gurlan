import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../domain/sm_bazaar.dart';
import '../domain/sm_offer.dart';
import '../domain/sm_qty.dart';
import '../domain/sm_showcase.dart';
import '../domain/sm_taxonomy.dart';
import '../supermarket_controller.dart';
import '../widgets/sm_showcase_widgets.dart' show SmInCartButton;
import '../widgets/sm_widgets.dart';
import 'sm_group_screen.dart' show smAddToCartWithSnack;
import 'sm_offer_detail_screen.dart' show smOfferArea;

/// Матн қатори баландлиги (шрифт ўлчамига нисбатан; Inter ≈ 1,21 — захира билан).
const _kLineHeight = 1.35;

/// «Солиштириш» (эга 2026-12-22, бозор таклифлари): белгиланган таклифлар ёнма-ён устунларда — расм, нави, келиб
/// чиқиши, бирлик нархи, қолдиқ, танланган миқдор жами; энг яхши қиймат яшил ([smCompareBest]). Иккита — экранга
/// сиғади; учинчиси белгиланса — устунлар чапга-ўнгга сурилади.
class SmOfferCompareScreen extends StatelessWidget {
  const SmOfferCompareScreen({
    super.key,
    required this.controller,
    required this.group,
    required this.offers,
    required this.qtyMilli,
  });

  final SupermarketController controller;
  final SmGroup group;
  final List<SmOffer> offers;

  /// Ҳар таклиф учун карточкада танланган миқдор (милли).
  final Map<String, int> qtyMilli;

  static const double _labelWidth = 96;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final t = context.ava;
    final lang = context.contentLang;
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(title: Text(context.tr('sm_compare'))),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final best = smCompareBest(offers, qtyMilli);
          int qty(SmOffer o) => qtyMilli[o.id] ?? o.minOrderMilli;
          final small = TextStyle(fontSize: 13, color: t.ink2);
          TextStyle value(bool win) =>
              TextStyle(fontSize: 14, fontWeight: win ? FontWeight.w800 : FontWeight.w500, color: win ? t.ok : t.ink);
          Widget text(String s, {Key? key, TextStyle? style}) =>
              Align(alignment: Alignment.centerLeft, child: Text(s, key: key, maxLines: 2, overflow: TextOverflow.ellipsis, style: style));
          // Қатор баландлиги — матн ўлчами билан (эга 2026-12-23: 2.0× шрифтда «Жами» катаги 21 px тошарди). Оддий
          // шрифтда аввалги қийматлар ([base]) ўзгармайди; катта шрифтда — [lines] қатор матн + [pad] сиғади.
          final scaler = MediaQuery.textScalerOf(context);
          double fit(double base, List<double> lines, double pad) =>
              math.max(base, lines.fold<double>(pad, (h, f) => h + scaler.scale(f) * _kLineHeight));
          final textRow = fit(48, const [14, 14], 8);
          final rows = <({String label, double h, Widget Function(SmOffer o) cell})>[
            (label: '', h: 72, cell: (o) => Align(alignment: Alignment.centerLeft, child: SmThumb(url: o.imageUrl, size: 60))),
            (
              label: context.tr('sm_cmp_variety'),
              h: textRow,
              cell: (o) => text(o.varietyNames.isNotEmpty ? o.varietyName(lang) : (o.name.isNotEmpty ? o.name : group.name(lang)),
                  style: value(false)),
            ),
            (
              label: context.tr('sm_cmp_origin'),
              h: textRow,
              cell: (o) {
                final a = smOfferArea(o, group, lang);
                return text(a.isEmpty ? context.tr('sm_cmp_none') : a, style: a.isEmpty ? TextStyle(fontSize: 13, color: t.ink3) : value(false));
              },
            ),
            (
              label: context.tr('sm_cmp_unit_price'),
              h: textRow,
              cell: (o) {
                final u = smUnitLabel(context, smOfferPerUnit(o));
                final win = best.perUnit == o.id;
                return text('${formatMoney(smComparablePrice(o))}${u.isEmpty ? '' : '/$u'}',
                    key: ValueKey('sm_cmp_unit_${o.id}${win ? '_best' : ''}'), style: value(win));
              },
            ),
            (
              label: context.tr('sm_cmp_stock'),
              h: textRow,
              cell: (o) => text(smStockShown(o) ? '${smFormatQty(o.stockMilli!)} ${smOfferUnitLabel(context, o)}'.trim() : '—',
                  style: value(false)),
            ),
            (
              label: context.tr('sm_cmp_total'),
              h: fit(56, const [13, 14], 12),
              cell: (o) {
                final win = best.total == o.id;
                return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text('${smFormatQty(qty(o))} ${smOfferUnitLabel(context, o)}'.trim(), maxLines: 1, style: small),
                  Text(formatMoney(smCompareTotal(o, qty(o))),
                      key: ValueKey('sm_cmp_total_${o.id}${win ? '_best' : ''}'), maxLines: 1, style: value(win)),
                ]);
              },
            ),
            (
              label: '',
              h: fit(56, const [14], 32),
              cell: (o) {
                final inCart = c.cart.qtyOf(o.id);
                if (inCart > 0) {
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: SmInCartButton(
                      key: ValueKey('sm_cmp_incart_${o.id}'),
                      dense: true,
                      label: '✓ ${smFormatQty(inCart)} ${smOfferUnitLabel(context, o)}'.trim(),
                      onTap: null,
                    ),
                  );
                }
                return Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton(
                    key: ValueKey('sm_cmp_add_${o.id}'),
                    style: FilledButton.styleFrom(backgroundColor: t.brand, foregroundColor: t.brandInk),
                    onPressed: o.available
                        ? () => smAddToCartWithSnack(context, c, o, qty(o), groupName: group.name(lang), lang: lang)
                        : null,
                    child: Text(context.tr('sm_add_to_cart'), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                );
              },
            ),
          ];
          return LayoutBuilder(builder: (context, box) {
            // Иккита устун экранга сиғади; кўпи — сурилади (устун эни ўзгармайди).
            final colW = ((box.maxWidth - 24 - _labelWidth) / 2).clamp(120.0, 360.0);
            return SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: DecoratedBox(
                decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: t.line)),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(
                    width: _labelWidth,
                    child: Column(children: [
                      for (final r in rows)
                        SizedBox(
                          height: r.h,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 10),
                            child: Align(alignment: Alignment.centerLeft, child: Text(r.label, maxLines: 2, style: small)),
                          ),
                        ),
                    ]),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      key: const ValueKey('sm_cmp_scroll'),
                      scrollDirection: Axis.horizontal,
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        for (final o in offers)
                          SizedBox(
                            key: ValueKey('sm_cmp_col_${o.id}'),
                            width: colW,
                            child: Column(children: [
                              for (final r in rows)
                                SizedBox(height: r.h, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: r.cell(o))),
                            ]),
                          ),
                      ]),
                    ),
                  ),
                ]),
              ),
            );
          });
        },
      ),
    );
  }
}
