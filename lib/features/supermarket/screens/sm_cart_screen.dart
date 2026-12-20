import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../assistant/guide/ava_guide.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../data/sm_lists_repository.dart';
import '../domain/sm_offer.dart';
import '../domain/sm_qty.dart';
import '../sm_basket_controller.dart';
import '../supermarket_controller.dart';
import '../widgets/sm_widgets.dart';
import 'sm_checkout_screen.dart';
import 'sm_group_screen.dart';
import 'sm_basket_screen.dart';

/// 4-экран: ягона сават (битта сотувчи — AVA). Сақланиши — [SmCartStore] (илова қайта очилганда ҳам).
class SmCartScreen extends StatelessWidget {
  const SmCartScreen({super.key, required this.controller, this.listsStore, this.memo});

  final SupermarketController controller;

  /// Тест учун; бўлмаса — [FirestoreSmListsStore] («Ҳафталик сават сифатида сақлаш»).
  final SmListsStore? listsStore;
  final SmListPriceMemo? memo;

  /// Эга 2026-11-28: янги рўйхат ЭМАС — саватдаги маҳсулотлар ЯГОНА «Менинг ҳафталик харид саватчам»га (миқдор
  /// саватдагидек), кейин саватча очилади. Мижозда иккита ҳафталик сават пайдо бўлмайди.
  Future<void> _saveAsWeekly(BuildContext context) async {
    final store = listsStore ?? FirestoreSmListsStore();
    final b = SmBasketController(
      supermarket: controller,
      store: store,
      memo: memo,
      saveDelay: Duration.zero,
      defaultName: context.tr('smb_title'),
    );
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    final errText = context.tr('sm_err_save');
    try {
      await b.load();
      if (b.loadError) throw StateError('SM_BASKET_LOAD_FAILED');
      for (final l in controller.cart.lines) {
        final o = controller.offers[l.productId];
        if (o != null && o.isSupermarket) b.setOffer(o, l.qtyMilli);
      }
      await b.flush();
      if (b.saveError) throw StateError('SM_BASKET_SAVE_FAILED');
    } catch (e) {
      debugPrint('[Supermarket] SM_CART_TO_BASKET_FAILED: $e');
      messenger.showSnackBar(SnackBar(content: Text(errText)));
      return;
    } finally {
      b.dispose();
    }
    await nav.push<void>(MaterialPageRoute(builder: (_) => SmBasketScreen(controller: controller, store: store, memo: memo)));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final lang = context.contentLang;
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: Text(context.tr('sm_cart_title'))),
      bottomNavigationBar: SmBottomBar(controller: controller, onCart: () {}, cartActive: true),
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final cart = controller.cart;
          if (cart.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(context.tr('sm_cart_empty'),
                    key: const ValueKey('sm_cart_empty'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
              ),
            );
          }
          final t = controller.totals;
          final hasWeighed = cart.lines.any((l) => controller.offers[l.productId]?.weighed == true);
          // Йўриқнома маслаҳати (эга 2026-12-20, G1): сават тўлди — «Ҳафталик саватчамга қўшиш» (у фақат Супермаркет
          // маҳсулотларини олади — шулар саналади). Такрор чақирилса ҳам маслаҳат бир марта (марказ қоидаси).
          if (cart.lines.where((l) => controller.offers[l.productId]?.isSupermarket == true).length >=
              kAvaGuideCartFilledMin) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!context.mounted) return;
              unawaited(AvaGuideHub.instance.tip(context, AvaGuideSections.supermarket, AvaGuideTriggers.smCartFilled,
                  actions: {AvaGuideActions.saveWeekly: () => unawaited(_saveAsWeekly(context))}));
            });
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              for (final l in cart.lines) ...[
                _CartLineTile(
                  controller: controller,
                  productId: l.productId,
                  qtyMilli: l.qtyMilli,
                  lang: lang,
                ),
                const SizedBox(height: 8),
              ],
              _CrossSell(controller: controller, lang: lang),
              if (hasWeighed) ...[const SizedBox(height: 4), SmWeighedNote(percent: controller.access.weighHoldPercent), const SizedBox(height: 8)],
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    color: c.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: c.line)),
                child: Column(
                  children: [
                    SmSumRow(
                        label: context.tr('sm_goods_total'),
                        amount: t.goodsTotal,
                        valueKey: const ValueKey('sm_cart_goods_total')),
                    if (controller.access.feePercent > 0)
                      SmSumRow(
                        label: context
                            .tr('sm_fee_estimate')
                            .replaceAll('{p}', '${controller.access.feePercent}'),
                        amount: t.feeEstimate,
                      ),
                    const SizedBox(height: 4),
                    Text(context.tr('sm_fee_final_note'), style: TextStyle(fontSize: 13, color: c.ink2)),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                key: const ValueKey('sm_checkout_btn'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: t.goodsTotal > 0 && t.unavailableIds.isEmpty
                    ? () => Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => SmCheckoutScreen(controller: controller),
                        ))
                    : null,
                child: Text(context.tr('sm_checkout'), style: const TextStyle(fontSize: 16)),
              ),
              if (t.unavailableIds.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(context.tr('sm_cart_remove_unavailable'),
                      key: const ValueKey('sm_cart_unavailable_note'), style: TextStyle(fontSize: 14, color: c.danger)),
                ),
              const SizedBox(height: 8),
              AvaGuideSpot(
                id: AvaGuideSpots.smCartSave,
                radius: 24,
                child: OutlinedButton.icon(
                  key: const ValueKey('sm_cart_save_weekly'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: () => _saveAsWeekly(context),
                  icon: const Icon(Icons.bookmark_add_outlined),
                  label: Text(context.tr('sm_cart_save_weekly'), style: const TextStyle(fontSize: 15)),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CartLineTile extends StatelessWidget {
  const _CartLineTile({required this.controller, required this.productId, required this.qtyMilli, required this.lang});

  final SupermarketController controller;
  final String productId;
  final int qtyMilli;
  final String lang;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final SmOffer? o = controller.offers[productId];
    final group = o == null ? null : controller.taxonomy.group(o.groupId);
    final ok = o != null && o.available;
    final title = o == null
        ? context.tr('sm_cart_item_missing')
        : (o.name.isNotEmpty ? o.name : (group?.name(lang) ?? productId));
    final sub = o == null ? '' : [o.qualityName(lang), o.packLabel].where((s) => s.isNotEmpty).join(' · ');
    return Container(
      key: ValueKey('sm_cart_line_$productId'),
      padding: const EdgeInsets.all(12),
      decoration:
          BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: c.line)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SmThumb(url: o?.imageUrl ?? '', size: 56),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.ink)),
                    if (sub.isNotEmpty) Text(sub, style: TextStyle(fontSize: 14, color: c.ink2)),
                    if (o != null)
                      Text(smOfferPrice(context, o), style: TextStyle(fontSize: 14, color: c.ink2)),
                    if (!ok)
                      Text(context.tr(smUnavailableKey(o)),
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.danger)),
                  ],
                ),
              ),
              IconButton(
                key: ValueKey('sm_cart_remove_$productId'),
                tooltip: context.tr('sm_remove'),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () => controller.removeLine(productId),
                icon: Icon(Icons.delete_outline_rounded, color: c.ink2),
              ),
            ],
          ),
          if (ok) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SmQtyStepper(
                  qtyMilli: qtyMilli,
                  stepMilli: o.stepMilli,
                  unitLabel: smOfferUnitLabel(context, o),
                  maxMilli: o.maxQtyMilli,
                  allowZero: true,
                  // Энг кам буюртма (эга 2026-12-03, ҳамкорлар ҳам): ундан пастга камайтириш — саватдан олиш; ошириш — минимумдан.
                  onChanged: (v) => controller.setQty(
                      productId, v > 0 && v < o.minOrderMilli ? (v < qtyMilli ? 0 : o.minOrderMilli) : v),
                ),
                Text(formatMoney(smLineTotal(o.price, qtyMilli)),
                    key: ValueKey('sm_cart_line_total_$productId'),
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.ink)),
                if (group != null)
                  TextButton(
                    key: ValueKey('sm_cart_edit_$productId'),
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => SmGroupScreen(controller: controller, group: group, replaceProductId: productId),
                    )),
                    child: Text(context.tr('sm_edit_offer'), style: const TextStyle(fontSize: 15)),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// «Буни ҳам қўшасизми?» — саватдаги гуруҳлар `pairs`идан, саватда йўқ энг арзон 6 та таклиф; бир босишда қўшилади.
class _CrossSell extends StatelessWidget {
  const _CrossSell({required this.controller, required this.lang});

  final SupermarketController controller;
  final String lang;

  @override
  Widget build(BuildContext context) {
    final list = controller.crossSell;
    if (list.isEmpty) return const SizedBox.shrink();
    final c = context.ava;
    return Container(
      key: const ValueKey('sm_cross_sell'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 12, 4, 4),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: c.line)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.tr('sm_cross_sell_title'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.ink)),
          for (final o in list)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  SmThumb(url: o.imageUrl, size: 40),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          o.name.isNotEmpty ? o.name : (controller.taxonomy.group(o.groupId)?.name(lang) ?? o.id),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 15, color: c.ink),
                        ),
                        Text(smOfferPrice(context, o),
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.ink2)),
                      ],
                    ),
                  ),
                  IconButton(
                    key: ValueKey('sm_cross_add_${o.id}'),
                    tooltip: context.tr('sm_add_to_cart'),
                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                    onPressed: () => controller.addToCart(o.id, o.stepMilli),
                    icon: Icon(Icons.add_circle_outline_rounded, color: c.brandText),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}