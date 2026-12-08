import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/order_news_group.dart';
import '../../profile/screens/order_news_detail_screen.dart';
import '../domain/sm_access.dart';
import '../domain/sm_qty.dart' show smPercentText;
import '../widgets/sm_widgets.dart';

/// Тасдиқ экранидаги битта қатор (буюртма берилган пайтдаги нусха — сават тозаланади).
class SmPlacedLine {
  const SmPlacedLine({required this.name, required this.qtyText, required this.total, this.weighed = false});

  final String name;
  final String qtyText;
  final int total;
  final bool weighed;
}

/// 7-экран «Буюртмангиз қабул қилинди» (эга 2026-12-03: чизмадаги тўлиқ экран маъқул + «буюртма берган маҳсулотлар
/// рўйхати нархи билан кўринсин»). Асосий амал — «Буюртмани кузатиш» (буюртма экрани, жонли); иккинчи — харидни давом
/// эттириш. Суммалар — СЕРВЕР жавобидан ([SmPlaceResult]), қаторлар — юборилган сават нусхаси.
class SmOrderPlacedScreen extends StatelessWidget {
  const SmOrderPlacedScreen({
    super.key,
    required this.result,
    required this.lines,
    this.weighHoldPercent = 0,
    required this.onContinue,
    @visibleForTesting this.openOrder,
  });

  final SmPlaceResult result;
  final List<SmPlacedLine> lines;
  final num weighHoldPercent;

  /// «Харидни давом эттириш» — супермаркет бош экранига қайтиш.
  final VoidCallback onContinue;

  /// Тест учун; бўлмаса — мавжуд буюртма экрани ([OrderNewsDetailScreen]).
  final void Function(BuildContext context, String orderId)? openOrder;

  /// Буюртма рақами — ҳамкор экранидаги каби (id охирги 6 белги, катта ҳарф).
  static String orderNo(String orderId) =>
      orderId.length <= 6 ? orderId.toUpperCase() : orderId.substring(orderId.length - 6).toUpperCase();

  /// Буюртма экрани супермаркет бош экрани УСТИГА (расмийлаштириш ва тасдиқ олиб ташланади): «орқага» — бош экран.
  void _track(BuildContext context) {
    if (openOrder != null) return openOrder!(context, result.orderId);
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(
        builder: (_) => OrderNewsDetailScreen(
          group: OrderNewsGroup(orderId: result.orderId, messages: const [], orderType: 'platform'),
        ),
      ),
      (r) => r.settings.name == kSmHomeRouteName || r.isFirst,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final hasWeighed = lines.any((l) => l.weighed) || result.weighHold > 0;
    return PopScope(
      // Тизим «орқага» — харидни давом эттириш билан бир хил (расмийлаштириш экранига қайтмайди: сават бўш).
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) onContinue();
      },
      child: Scaffold(
        backgroundColor: c.bg,
        body: SafeArea(
          child: ListView(
            key: const ValueKey('sm_order_placed'),
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
            children: [
              Icon(Icons.check_circle_rounded, size: 64, color: c.ok),
              const SizedBox(height: 8),
              Text(context.tr('sm_placed_title'),
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: c.ink)),
              const SizedBox(height: 4),
              Text(
                context.tr(result.payOnDelivery ? 'sm_placed_sub_pod' : 'sm_placed_sub')
                    .replaceAll('{no}', orderNo(result.orderId))
                    .replaceAll('{sum}', formatMoney(result.payOnDelivery ? result.cashDue : result.hold)),
                key: const ValueKey('sm_placed_sub'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: c.ink2),
              ),
              const SizedBox(height: 16),
              _Card(children: [
                Text(context.tr('sm_placed_items_title'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.ink)),
                const SizedBox(height: 8),
                for (final l in lines)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(l.name, style: TextStyle(fontSize: 15, color: c.ink)),
                          Text(l.qtyText, style: TextStyle(fontSize: 13, color: c.ink2)),
                        ]),
                      ),
                      const SizedBox(width: 8),
                      Text(formatMoney(l.total), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.ink)),
                    ]),
                  ),
                const Divider(),
                SmSumRow(label: context.tr('sm_goods_total'), amount: result.goodsTotal),
                if (result.weighHold > 0)
                  SmSumRow(
                      label: context.tr('sm_weighed_hold').replaceAll('{p}', smPercentText(weighHoldPercent)),
                      amount: result.weighHold),
                SmSumRow(label: context.tr('delivery'), amount: result.fee),
                if (result.incentiveApplied > 0)
                  SmSumRow(label: context.tr('sm_incentive_applied'), amount: result.incentiveApplied),
                if (result.payOnDelivery)
                  SmSumRow(
                      label: context.tr('sm_pay_on_delivery_total'),
                      amount: result.cashDue,
                      bold: true,
                      valueKey: const ValueKey('sm_placed_cash_due'))
                else
                  SmSumRow(label: context.tr('sm_hold_total'), amount: result.hold, bold: true, valueKey: const ValueKey('sm_placed_hold')),
              ]),
              const SizedBox(height: 12),
              _Card(children: [
                Text(context.tr('sm_placed_next_title'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.ink)),
                const SizedBox(height: 8),
                _Step(n: 1, text: context.tr('sm_placed_step_collect')),
                if (hasWeighed) _Step(n: 2, text: context.tr('sm_placed_step_weigh')),
                _Step(n: hasWeighed ? 3 : 2, text: context.tr('sm_placed_step_courier')),
                _Step(n: hasWeighed ? 4 : 3, text: context.tr('sm_placed_step_code')),
              ]),
              const SizedBox(height: 16),
              FilledButton(
                key: const ValueKey('sm_placed_track'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: () => _track(context),
                child: Text(context.tr('sm_placed_track'), style: const TextStyle(fontSize: 16)),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                key: const ValueKey('sm_placed_continue'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: onContinue,
                child: Text(context.tr('sm_placed_continue'), style: const TextStyle(fontSize: 16)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: c.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.n, required this.text});

  final int n;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: c.brandSoft, shape: BoxShape.circle),
          child: Text('$n', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.brandText)),
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: TextStyle(fontSize: 15, color: c.ink))),
      ]),
    );
  }
}
