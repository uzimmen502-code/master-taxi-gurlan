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
import 'sm_group_screen.dart' show smAddToCartWithSnack, smChangeCartQty, smShowOfferSheet;
import 'sm_offer_detail_screen.dart';
import 'supermarket_home_screen.dart';

/// Гуруҳни солиштириш (эга 2026-12-02): карточкадаги ⇄ босилса — шу гуруҳнинг БАРЧА таклифлари ихчам қаторларда,
/// АРЗОНИДАН қимматига (қадоқда — 1 кг/1 л нархи бўйича, [smCompareGroupOffers]); нав чиплари. Қатордаги «+» —
/// миқдор танлаш → саватга → экран ёпилади (олдинги экранга); қатор босилса — таклиф саҳифаси (у ердан қўшилса
/// ҳам ёпилади). Саватдагиси яширилмайди — «✓ N», босилса миқдорни шу ерда ўзгартириш.
class SmGroupCompareScreen extends StatefulWidget {
  const SmGroupCompareScreen({super.key, required this.controller, required this.group});

  final SupermarketController controller;
  final SmGroup group;

  @override
  State<SmGroupCompareScreen> createState() => _SmGroupCompareScreenState();
}

class _SmGroupCompareScreenState extends State<SmGroupCompareScreen> {
  String? _variety;

  void _added() {
    if (mounted) Navigator.of(context).pop(true);
  }

  void _pickQty(SmOffer o, String lang) => smShowOfferSheet(
        context,
        offer: o,
        groupName: widget.group.name(lang),
        lang: lang,
        onAdd: (qty) {
          smAddToCartWithSnack(context, widget.controller, o, qty, groupName: widget.group.name(lang), lang: lang);
          _added();
        },
      );

  Future<void> _openDetail(SmOffer o) async {
    final added = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => SmOfferDetailScreen(controller: widget.controller, offer: o, closeOnAdd: true)));
    if (added == true) _added();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final t = context.ava;
    final lang = context.contentLang;
    final g = widget.group;
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(
        title: ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            final n = smCompareGroupOffers(c.offersByGroup[g.id] ?? const <SmOffer>[]).length;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(context.tr('sm_group_compare_title').replaceAll('{group}', g.name(lang)),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                Text('${context.tr('sm_offers_count').replaceAll('{n}', '$n')} · ${context.tr('sm_sort_cheap_first')}',
                    key: const ValueKey('sm_gc_subtitle'),
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w400, color: t.ink2)),
              ],
            );
          },
        ),
        actions: [SmCartAction(controller: c, onTap: () => smOpenCart(context, c))],
      ),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final all = c.offersByGroup[g.id] ?? const <SmOffer>[];
          final varieties = smVarieties(all).where((v) => v.names.isNotEmpty).toList();
          final variety = varieties.any((v) => v.id == _variety) ? _variety : null;
          final offers = smCompareGroupOffers(all, varietyId: variety);
          final cheapest = smCheapestComparableId(offers);
          return ListView(
            key: PageStorageKey('sm_gc_${g.id}'),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
            children: [
              if (varieties.length > 1) ...[
                SmCompactChips(
                  keyPrefix: 'sm_gc_variety',
                  items: [
                    (null, context.tr(c.taxonomy.isFoodGroup(g.id) ? 'sm_all_varieties' : 'sm_all_types')),
                    for (final v in varieties) (v.id, localizedName(v.names, lang)),
                  ],
                  selectedId: variety,
                  onSelected: (id) => setState(() => _variety = id),
                ),
                const SizedBox(height: 8),
              ],
              if (offers.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(context.tr('sm_group_soon'),
                      key: const ValueKey('sm_gc_empty'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
                ),
              for (final o in offers) ...[
                _CompareRow(
                  offer: o,
                  group: g,
                  lang: lang,
                  cheapest: o.id == cheapest,
                  inCartMilli: c.cart.qtyOf(o.id),
                  onOpen: () => _openDetail(o),
                  onAdd: () => _pickQty(o, lang),
                  onChange: () => smChangeCartQty(context, c, o, groupName: g.name(lang), lang: lang),
                ),
                const SizedBox(height: 6),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Ихчам қатор: фото 48, ном (1 қатор), нарх/бирлик (+ «энг арзон»), қадоқда 1 бирлик нархи, хусусиятлар бир қаторда
/// (нав · сифат · ҳосил · ҳудуд); ўнгда «+» ёки «✓ N».
class _CompareRow extends StatelessWidget {
  const _CompareRow({
    required this.offer,
    required this.group,
    required this.lang,
    required this.cheapest,
    required this.inCartMilli,
    required this.onOpen,
    required this.onAdd,
    required this.onChange,
  });

  final SmOffer offer;
  final SmGroup group;
  final String lang;
  final bool cheapest;
  final int inCartMilli;
  final VoidCallback onOpen;
  final VoidCallback onAdd;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    final o = offer;
    final unit = smOfferUnitLabel(context, o);
    final title = o.name.isNotEmpty ? o.name : (o.varietyNames.isNotEmpty ? o.varietyName(lang) : group.name(lang));
    // Гуруҳ хусусиятларидан биринчи 2 та тўлдирилгани (эга 2026-12-03: «750 мл · гель»); ҳудуд — пастда алоҳида.
    final groupAttrs = [
      for (final a in group.attrs)
        if (a.key != kSmAreaAttrKey) a.display(o.attrs[a.key], lang),
    ].where((s) => s.isNotEmpty).take(2);
    final attrs = [
      // Ном нав номи билан бир хил бўлса — такрорланмасин.
      if (o.varietyNames.isNotEmpty && o.varietyName(lang) != title) o.varietyName(lang),
      ...groupAttrs,
      o.qualityName(lang),
      if (o.harvestYear != null) '${o.harvestYear}',
      smOfferArea(o, group, lang),
    ].where((s) => s.isNotEmpty).join(' · ');
    final perUnit = o.unitPriceOfPack;
    final small = TextStyle(fontSize: 12, color: t.ink2);
    return Opacity(
      opacity: o.available ? 1 : 0.55,
      child: Material(
        key: ValueKey('sm_gc_row_${o.id}'),
        color: t.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: t.line)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Row(children: [
              SmThumb(url: o.imageUrl, size: 48),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: t.ink)),
                  // Wrap: тор экран / катта шрифтда «энг арзон» кейинги қаторга ўтади (overflow йўқ).
                  Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text.rich(
                      TextSpan(children: [
                        TextSpan(text: formatPrice(o.price), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: t.ink)),
                        TextSpan(text: unit.isEmpty ? ' $kCurrencySum' : ' $kCurrencySum/$unit', style: small),
                      ]),
                      key: ValueKey('sm_gc_price_${o.id}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (cheapest)
                      Container(
                        key: ValueKey('sm_gc_cheapest_${o.id}'),
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(color: t.ok.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)),
                        child: Text(context.tr('sm_cheapest_badge'),
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: t.ok)),
                      ),
                  ]),
                  if (perUnit != null)
                    Text(
                        context
                            .tr('sm_unit_price')
                            .replaceAll('{unit}', smUnitLabel(context, o.packUnit))
                            .replaceAll('{price}', formatMoney(perUnit)),
                        key: ValueKey('sm_gc_unit_${o.id}'),
                        maxLines: 1,
                        style: small),
                  if (!o.available)
                    Text(context.tr(smUnavailableKey(o)), maxLines: 1, style: TextStyle(fontSize: 12, color: t.danger))
                  else if (attrs.isNotEmpty)
                    Text(attrs, key: ValueKey('sm_gc_attrs_${o.id}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                ]),
              ),
              const SizedBox(width: 6),
              if (inCartMilli > 0)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 96),
                  child: SmInCartButton(
                    key: ValueKey('sm_gc_incart_${o.id}'),
                    dense: true,
                    label: '✓ ${smFormatQty(inCartMilli)} $unit'.trim(),
                    onTap: onChange,
                  ),
                )
              else if (o.available)
                IconButton.filled(
                  key: ValueKey('sm_gc_add_${o.id}'),
                  tooltip: context.tr('sm_add_to_cart'),
                  style: IconButton.styleFrom(backgroundColor: t.brand, foregroundColor: t.brandInk),
                  onPressed: onAdd,
                  icon: const Icon(Icons.add_rounded),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
