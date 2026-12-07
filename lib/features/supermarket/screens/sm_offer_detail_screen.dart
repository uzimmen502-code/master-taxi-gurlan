import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../tv_market/widgets/product_video_badge.dart';
import '../domain/sm_offer.dart';
import '../domain/sm_qty.dart';
import '../domain/sm_showcase.dart';
import '../domain/sm_taxonomy.dart';
import '../supermarket_controller.dart';
import '../widgets/sm_showcase_widgets.dart';
import '../widgets/sm_waitlist.dart';
import '../widgets/sm_widgets.dart';
import 'sm_group_screen.dart' show smAddToCartWithSnack, smOpenOfferVideo;
import 'supermarket_home_screen.dart';

/// Харидорга кўрсатиладиган «Маҳсулот ҳақида» қаторлари (соф): мавжуд таклиф майдонлари + гуруҳ хусусиятлари
/// (таъриф тартибида, бўшлари ташланади). Сотувчи ва рейтинг — йўқ (эга 2026-12-01).
/// Гуруҳ хусусиятидаги «Етиштирилган жойи» калити (supermarket_attrs_v1.json). У сотувчи профилидаги grownArea билан бир
/// маънода — экранда битта «Етиштирилган жой» қатори: таклифнинг ўз қиймати, бўлмаса профилдаги.
const kSmAreaAttrKey = 'region';

String smOfferArea(SmOffer o, SmGroup? group, String lang) {
  final def = group?.attrs.where((a) => a.key == kSmAreaAttrKey).firstOrNull;
  final own = def == null ? '' : def.display(o.attrs[kSmAreaAttrKey], lang).trim();
  return own.isNotEmpty ? own : (o.seller?.grownArea ?? '');
}

List<({String key, String label, String value})> smOfferAboutRows(
  BuildContext context, {
  required SmOffer offer,
  required SmGroup? group,
  required String lang,
}) {
  final o = offer;
  final unit = smOfferUnitLabel(context, o);
  final rows = <({String key, String label, String value})>[];
  void add(String key, String label, String value) {
    if (value.trim().isNotEmpty) rows.add((key: key, label: label, value: value.trim()));
  }

  add('variety', context.tr('sm_detail_variety'), o.varietyNames.isNotEmpty ? o.varietyName(lang) : '');
  add('quality', context.tr('sm_detail_quality'), o.qualityName(lang));
  add('harvest', context.tr('sm_detail_harvest'), o.harvestYear == null ? '' : '${o.harvestYear}');
  add('area', context.tr('sm_detail_area'), smOfferArea(o, group, lang));
  if (unit.isNotEmpty) add('unit', context.tr('sm_detail_unit'), o.weighed ? '$unit (${context.tr('sm_detail_weighed')})' : unit);
  if (o.minOrderMilli > o.stepMilli || o.minQtyMilli != null) {
    add('min', context.tr('sm_detail_min'), '${smFormatQty(o.minOrderMilli)} $unit'.trim());
  }
  add('pack', context.tr('sm_detail_pack'), o.packLabel);
  for (final a in group?.attrs ?? const <SmGroupAttr>[]) {
    if (a.key == kSmAreaAttrKey) continue;
    add('attr_${a.key}', a.name(lang), a.display(o.attrs[a.key], lang));
  }
  return rows;
}

/// 3-қадам (эга 2026-12-01): таклифнинг тўлиқ саҳифаси — расмлар (катталаштириш), нарх, мавжудлик, нарх вақти,
/// «Маҳсулот ҳақида», тавсиф, тортиш изоҳи, миқдор + «Саватга · сумма».
class SmOfferDetailScreen extends StatefulWidget {
  const SmOfferDetailScreen({super.key, required this.controller, required this.offer, this.closeOnAdd = false});

  final SupermarketController controller;
  final SmOffer offer;

  /// Солиштириш экранидан очилганда (эга 2026-12-02): саватга қўшилгач саҳифа `true` билан ёпилади — солиштириш
  /// экрани ҳам ёпилиб, харидор категорияга қайтади.
  final bool closeOnAdd;

  @override
  State<SmOfferDetailScreen> createState() => _SmOfferDetailScreenState();
}

class _SmOfferDetailScreenState extends State<SmOfferDetailScreen> {
  final _pages = PageController();
  int _page = 0;
  late int _qty = smQuickAddQty(widget.offer) ?? widget.offer.minOrderMilli;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _openPhoto(List<String> urls, int start) {
    final o = widget.offer;
    Navigator.of(context).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _PhotoViewer(
        urls: urls,
        start: start,
        controller: widget.controller,
        price: smOfferPrice(context, o),
        // Расм кўрилаётганда ҳам саватга қўшиш (эга 2026-12-02): шу саҳифадаги миқдор билан.
        onAdd: o.available && smIsValidQty(_qty, o.stepMilli)
            ? () {
                Navigator.of(context).pop();
                _add();
              }
            : null,
      ),
    ));
  }

  void _add() {
    final c = widget.controller;
    final lang = context.contentLang;
    final groupName = c.taxonomy.group(widget.offer.groupId)?.name(lang) ?? '';
    smAddToCartWithSnack(context, c, widget.offer, _qty, groupName: groupName, lang: lang);
    if (widget.closeOnAdd) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final t = context.ava;
    final lang = context.contentLang;
    final o = widget.offer;
    final group = c.taxonomy.group(o.groupId);
    final groupName = group?.name(lang) ?? '';
    final title = o.varietyNames.isNotEmpty ? o.varietyName(lang) : (o.name.isNotEmpty ? o.name : groupName);
    final urls = o.imageUrls.isNotEmpty ? o.imageUrls : [if (o.imageUrl.isNotEmpty) o.imageUrl];
    final unit = smOfferUnitLabel(context, o);
    final age = smPriceAge(o.priceUpdatedAt, DateTime.now());
    final rows = smOfferAboutRows(context, offer: o, group: group, lang: lang);
    final canBuy = o.available && smIsValidQty(_qty, o.stepMilli);
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [SmCartAction(controller: c, onTap: () => smOpenCart(context, c))],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(color: t.surface, border: Border(top: BorderSide(color: t.line))),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: o.available
              ? Row(children: [
                  SmQtyStepper(
                    qtyMilli: _qty,
                    stepMilli: o.stepMilli,
                    unitLabel: unit,
                    maxMilli: o.maxQtyMilli,
                    onChanged: (v) => setState(() => _qty = v < o.minOrderMilli ? o.minOrderMilli : v),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('sm_detail_add'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                      onPressed: canBuy ? _add : null,
                      child: Text(
                        context.tr('sm_detail_add').replaceAll('{sum}', formatMoney(smLineTotal(o.price, _qty))),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ])
              : Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(context.tr(smUnavailableKey(o)),
                      key: const ValueKey('sm_detail_unavailable'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: t.danger)),
                  // Эга 2026-12-03: тугаган (намуна эмас) — «Келганда хабар беринг», тўловсиз.
                  if (!o.sample) SmNotifyWhenBackButton(productId: o.id),
                ]),
        ),
      ),
      body: ListView(
        key: const ValueKey('sm_detail_list'),
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          AspectRatio(
            aspectRatio: 4 / 3,
            child: Stack(fit: StackFit.expand, children: [
              PageView.builder(
                key: const ValueKey('sm_detail_photos'),
                controller: _pages,
                itemCount: urls.isEmpty ? 1 : urls.length,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (context, i) => GestureDetector(
                  onTap: urls.isEmpty ? null : () => _openPhoto(urls, i),
                  child: SmCoverImage(url: urls.isEmpty ? '' : urls[i], cacheWidth: 900),
                ),
              ),
              if (urls.length > 1)
                Positioned(
                  right: 10,
                  bottom: 10,
                  child: Container(
                    key: const ValueKey('sm_detail_photo_counter'),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: t.surface.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(8)),
                    child: Text('${_page + 1} / ${urls.length}', style: TextStyle(fontSize: 12, color: t.ink2)),
                  ),
                ),
              // Маҳсулот видеоси (эга 2026-12-07): шу клип, «＋ Саватга» — саҳифадаги миқдор билан.
              if (o.video != null)
                Positioned(
                  left: 8,
                  bottom: 8,
                  child: ProductVideoBadge(
                    key: const ValueKey('sm_detail_video'),
                    seconds: o.video!.seconds,
                    onTap: () => smOpenOfferVideo(context, c, o, groupName: groupName, lang: lang, qtyMilli: _qty),
                  ),
                ),
            ]),
          ),
          if (urls.length > 1)
            SizedBox(
              height: 60,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                children: [
                  for (var i = 0; i < urls.length; i++)
                    GestureDetector(
                      key: ValueKey('sm_detail_thumb_$i'),
                      onTap: () => _pages.animateToPage(i, duration: const Duration(milliseconds: 250), curve: Curves.easeOut),
                      child: Container(
                        width: 56,
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: i == _page ? t.brand : t.line, width: i == _page ? 2 : 1),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: SmCoverImage(url: urls[i], cacheWidth: 120),
                      ),
                    ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: formatPrice(o.price), style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: t.ink)),
                TextSpan(
                    text: unit.isEmpty ? ' $kCurrencySum' : ' $kCurrencySum/$unit',
                    style: TextStyle(fontSize: 14, color: t.ink2)),
              ]),
              key: const ValueKey('sm_detail_price'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              if (o.available && o.stockMilli != null)
                _Tag(
                  key: const ValueKey('sm_detail_stock'),
                  text: context.tr('sm_detail_stock').replaceAll('{qty}', '${smFormatQty(o.stockMilli!)} $unit'.trim()),
                  color: t.ok,
                ),
              if (age != SmPriceAge.unknown)
                _Tag(
                  key: const ValueKey('sm_detail_age'),
                  text: switch (age) {
                    SmPriceAge.today => context.tr('sm_price_today').replaceAll('{time}', smTashkentHhMm(o.priceUpdatedAt!)),
                    SmPriceAge.yesterday => context.tr('sm_price_yesterday'),
                    _ => context.tr('sm_price_date').replaceAll('{date}', formatDateShort(o.priceUpdatedAt)),
                  },
                  color: t.ink2,
                ),
            ]),
          ),
          if (rows.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
              child: Text(context.tr('sm_detail_about'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: t.ink)),
            ),
            Container(
              key: const ValueKey('sm_detail_about'),
              margin: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: t.line)),
              child: Column(children: [
                for (final (i, r) in rows.indexed)
                  Container(
                    key: ValueKey('sm_detail_row_${r.key}'),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(border: i == 0 ? null : Border(top: BorderSide(color: t.line))),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(child: Text(r.label, style: TextStyle(fontSize: 14, color: t.ink2))),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(r.value,
                            textAlign: TextAlign.end, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: t.ink)),
                      ),
                    ]),
                  ),
              ]),
            ),
          ],
          if (o.description.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(context.tr('sm_detail_desc'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: t.ink)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(o.description, key: const ValueKey('sm_detail_desc'), style: TextStyle(fontSize: 14, height: 1.4, color: t.ink)),
            ),
          ],
          if (o.weighed || (group?.weighed ?? false))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: SmWeighedNote(percent: c.access.weighHoldPercent),
            ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({super.key, required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
      );
}

/// Тўлиқ экран расм кўриш: чимчилаб катталаштириш (InteractiveViewer), варақлаш. Эга 2026-12-02: ← чап тепада,
/// сават ўнг тепада (сони билан), пастда нарх + «＋ Саватга» (бош бармоқ етадиган жой).
class _PhotoViewer extends StatelessWidget {
  const _PhotoViewer({required this.urls, required this.start, required this.controller, required this.price, this.onAdd});

  final List<String> urls;
  final int start;
  final SupermarketController controller;
  final String price;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          leading: const BackButton(),
          actions: [SmCartAction(controller: controller, onTap: () => smOpenCart(context, controller))],
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(children: [
              Expanded(
                child: Text(price,
                    key: const ValueKey('sm_photo_price'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white)),
              ),
              if (onAdd != null)
                FilledButton.icon(
                  key: const ValueKey('sm_photo_add'),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: onAdd,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text(context.tr('sm_quick_add')),
                ),
            ]),
          ),
        ),
        body: PageView.builder(
          key: const ValueKey('sm_photo_viewer'),
          controller: PageController(initialPage: start),
          itemCount: urls.length,
          itemBuilder: (context, i) => InteractiveViewer(
            minScale: 1,
            maxScale: 5,
            child: Center(child: Image.network(urls[i], fit: BoxFit.contain, errorBuilder: (_, __, ___) => const SizedBox())),
          ),
        ),
      );
}
