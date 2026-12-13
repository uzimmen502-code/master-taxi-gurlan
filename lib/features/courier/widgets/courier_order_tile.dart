import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/phone_launcher.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../models/delivery_failed.dart';
import '../../../models/order_model.dart';
import '../../customer_confirm/widgets/delivery_failed_courier_controls.dart';
import '../controllers/courier_controller.dart';
import 'courier_payment_sheet.dart';
import 'courier_sm_handover.dart';

class CourierOrderTile extends StatelessWidget {
  const CourierOrderTile({
    super.key,
    required this.order,
    required this.index,
    required this.isDone,
    required this.isCurrent,
    this.needsFinalize = false,
    required this.onPicked,
    required this.onArrived,
    required this.onPayment,
    required this.onFinalizeRoute,
    this.onReportFailed,
    this.onHandover,
    this.onVerifyCode,
  });

  /// «Олиб келганда тўлаш» (эга 2026-12-08): ихтиёрий топшириш коди (`courierVerifySmDeliveryCode`).
  final Future<Map<String, dynamic>> Function(String code)? onVerifyCode;

  /// AVA Супермаркет (эга 2026-12-03): олдиндан тўланган буюртмани топшириш — харидор айтган 6 рақамли код билан
  /// (`courierSubmitPayment` + `deliveryCode`). `null` — эски чақирувчи (тўлов варағи).
  final Future<Map<String, dynamic>> Function(String? deliveryCode)? onHandover;

  final OrderModel order;
  final int index;
  final bool isDone;
  final bool isCurrent;
  final bool needsFinalize;
  final Future<void> Function() onPicked;
  final Future<void> Function() onArrived;
  final Future<Map<String, dynamic>> Function(List<Map<String, dynamic>> lines)
      onPayment;
  final Future<void> Function() onFinalizeRoute;

  /// «Етказиб бўлмади» (эга, 2026-10-31); `null` — тугма йўқ (эски чақирувчи).
  final Future<void> Function(String reason)? onReportFailed;

  static const Color _green = AppColors.primaryDark;

  /// Совға (эга 2026-11-26): қабул қилувчига қўнғироқ, нарх кўрсатилмайди.
  Future<void> _call() async {
    await callPhone(order.courierCallPhone);
  }

  /// Деҳқон буюртмаси (эга 2026-11-29): ҳали олинмаган — аввал деҳқон манзилига, олингач — харидорга.
  bool get _goPickup =>
      order.hasPickupCoordinates &&
      !const {'courier_picked', 'arrived', 'completed'}.contains(order.effectiveFulfillment);

  Future<void> _navigate() async {
    final toPickup = _goPickup;
    if (!toPickup && !order.hasCoordinates) return;
    final p = order.firstPickup;
    final url = Uri.parse(
      'https://www.google.com/maps/dir/?api=1&destination='
      '${toPickup ? p!.lat : order.lat},${toPickup ? p!.lng : order.lng}',
    );
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
  }

  /// Аниқ олиш жойига навигация (бир нечта ҳамкор бўлса — курьер навбат билан боради).
  Future<void> _navigateTo(double lat, double lng) async {
    final url = Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$lat,$lng');
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _openPayment(BuildContext context) async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => CourierPaymentSheet(
        order: order,
        onSubmit: onPayment,
        onVerifyCode: onVerifyCode,
      ),
    ).whenComplete(() => onFinalizeRoute());
  }

  // Супермаркет «Олиб келганда тўлаш» (эга 2026-12-08): курьер cashDue'ни нақд/карта олади (courierSubmitPayment
  // буюртмани якунлайди) — «Топшириш» ўрнига «Пулни олдим».
  bool get _canSubmitPayment =>
      (!order.isSupermarket || order.payOnDelivery) &&
      order.effectiveFulfillment == 'arrived' &&
      order.effectivePayment != 'paid';

  /// Олдиндан тўланган (эга 2026-12-03 аудит: супермаркет, нон, AVA дўкони): етиб келгач — «Топшириш»; тўлов варағи
  /// йўқ. Код — фақат супермаркетда (smDeliveryCodeRequired), бошқаларида — тасдиқ.
  bool get _canHandover =>
      onHandover != null &&
      order.effectiveFulfillment == 'arrived' &&
      ((order.isSupermarket && !order.payOnDelivery) || CourierController.isPrepaidOpen(order));

  bool get _isFinalized => order.effectiveFulfillment == 'completed' || order.status == 'delivered';

  Future<void> _handover(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => CourierHandoverCodeDialog(
        codeRequired: order.smDeliveryCodeRequired,
        onSubmit: (code) => onHandover!(code),
      ),
    );
    if (ok == true) await onFinalizeRoute();
  }

  String _statusLabel(BuildContext context) {
    if (order.isOrderDeliveryFailedFinal) return context.tr('delivery_failed_btn_failed');
    if (order.isOrderDeliveryFailedPending) return context.tr('delivery_failed_status_pending');
    if (_isFinalized) return context.tr('courier_status_done');
    switch (order.effectiveFulfillment) {
      case 'courier_picked':
        return context.tr('courier_status_en_route');
      case 'arrived':
        return context.tr('courier_status_arrived');
      case 'completed':
        return context.tr('courier_status_done');
      default:
        return context.tr('courier_status_waiting');
    }
  }

  @override
  Widget build(BuildContext context) {
    // Супермаркетда қисқа сатр ўрнига тўлиқ рўйхат пастда (CourierSmItemsList) — бу ерда фақат маҳсулот сони.
    final itemsPreview = order.isSupermarket
        ? context.tr('courier_sm_items_count').replaceAll('{n}', '${order.items.where((e) => e.raw['removed'] == null || e.raw['removed'] == false).length}')
        : order.items
            .take(2)
            .map((e) => '${e.name} ×${e.count}')
            .join(', ');

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: isDone ? Colors.grey.shade50 : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDone
              ? Colors.grey.shade200
              : isCurrent
                  ? AppColors.primaryText
                  : Colors.grey.shade200,
          width: isCurrent ? 2 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _indexBadge(),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        order.isGift
                            ? '🎁 ${order.giftRecipientName.isNotEmpty ? order.giftRecipientName : order.giftRecipientPhone}'
                            : order.userName.isNotEmpty
                                ? order.userName
                                : order.userPhone,
                        key: const ValueKey('courier_tile_name'),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: isDone
                              ? Colors.grey.shade400
                              : Colors.black87,
                        ),
                      ),
                      Text(
                        order.address,
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Text(
                  _statusLabel(context),
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: isDone ? Colors.grey : AppColors.primaryText,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              order.isGift && order.giftHidePrice
                  ? '$itemsPreview · ${context.tr('sm_gift_title')}'
                  : '$itemsPreview · ${formatPrice(order.total)} ${context.tr('currency_sum')}',
              key: const ValueKey('courier_tile_items'),
              style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            // Эга 2026-12-03 аудит: супермаркетда — тўлиқ рўйхат ҳамкор бўйича (миқдор, бирлик, тортилган вазн).
            if (order.isSupermarket) CourierSmItemsList(items: order.items, parts: order.smParts, isDone: isDone),
            // Олиш жойлари — деҳқон ва супермаркет ҳамкорлари (битта буюртмада бир нечта бўлиши мумкин). Эга 2026-12-03:
            // ҳар жой алоҳида босилади (шу жойга навигация) ва ундан нечта маҳсулот олиниши кўрсатилади.
            // Эга 2026-12-03: янги супермаркет буюртмаларида олиш нуқталари `private/sm_pickups`да (харидор кўрмасин) —
            // фақат шу буюртма курьери ўқийди (rules); буюртмада фақат сони.
            if (order.pickups.isEmpty && order.smPickupCount > 0)
              CourierSmPickups(orderId: order.id, isDone: isDone, onNavigate: _navigateTo),
            for (var i = 0; i < order.pickups.length; i++) ...[
              const SizedBox(height: 4),
              InkWell(
                key: ValueKey('courier_tile_pickup_tap_$i'),
                borderRadius: BorderRadius.circular(6),
                onTap: order.pickups[i].hasCoordinates ? () => _navigateTo(order.pickups[i].lat!, order.pickups[i].lng!) : null,
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.storefront_outlined, size: 15, color: isDone ? Colors.grey.shade400 : AppColors.primaryText),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      context.tr('courier_pickup_from').replaceAll('{place}', order.pickups[i].text) +
                          (order.pickups[i].itemsCount > 0
                              ? ' · ${context.tr('courier_pickup_items').replaceAll('{n}', '${order.pickups[i].itemsCount}')}'
                              : ''),
                      key: ValueKey('courier_tile_pickup_$i'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: isDone ? Colors.grey.shade400 : AppColors.primaryText,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (order.pickups[i].hasCoordinates && !isDone)
                    Icon(Icons.near_me_outlined, size: 15, color: AppColors.primaryText),
                ]),
              ),
            ],
            if (needsFinalize) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () async => onFinalizeRoute(),
                  icon: const Icon(Icons.check_circle_outline, size: 18),
                  label: Text(
                    context.tr('courier_next_order'),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.buttonFill,
                    foregroundColor: AppColors.onPrimary,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
            ] else if (isCurrent) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _smallButton(
                      icon: Icons.call,
                      label: context.tr('courier_call'),
                      color: AppColors.primaryText,
                      onTap: _call,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _smallButton(
                      icon: Icons.navigation,
                      label: context.tr('courier_navigate'),
                      color: AppColors.primaryText,
                      onTap: _navigate,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _buildActionButtonsRow(context),
              if (onReportFailed != null) ...[
                const SizedBox(height: 6),
                DeliveryFailedCourierControls(
                  state: DeliveryFailedState(
                    pending: order.isOrderDeliveryFailedPending,
                    reason: order.deliveryFailedReason,
                    deadline: order.deliveryFailedDeadline,
                    escalated: order.deliveryFailedEscalated,
                    leg: 'delivery',
                  ),
                  canReport: order.courierCanReportOrderFailed,
                  decider: 'seller',
                  onReport: onReportFailed!,
                ),
              ],
            ] else if (onReportFailed != null && order.isOrderDeliveryFailedPending) ...[
              // Маршрут охирига сурилган кутаётган буюртма — ҳолати кўриниб турсин.
              const SizedBox(height: 8),
              DeliveryFailedCourierControls(
                state: DeliveryFailedState(
                  pending: true,
                  reason: order.deliveryFailedReason,
                  deadline: order.deliveryFailedDeadline,
                  escalated: order.deliveryFailedEscalated,
                  leg: 'delivery',
                ),
                canReport: false,
                decider: 'seller',
                onReport: onReportFailed!,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildActionButtonsRow(BuildContext context) {
    final chips = <Widget>[];
    if (order.canCourierPick) {
      chips.add(_actionChip(context.tr('courier_pick'), onPicked));
    }
    if (order.canCourierArrive) {
      chips.add(_actionChip(context.tr('courier_arrived_btn'), onArrived));
    }
    // «Етказиб бўлмади» кутилаётганда ҳам мижоз чиқиб келса курьер тўловни олади (сервер рухсат беради).
    if (_canSubmitPayment) {
      chips.add(
        _actionChip(
          context.tr('courier_pay_btn'),
          () => _openPayment(context),
        ),
      );
    }
    if (_canHandover) {
      chips.add(_actionChip(context.tr('courier_sm_handover_btn'), () => _handover(context)));
    }
    if (chips.isEmpty) return const SizedBox.shrink();

    return Row(
      children: [
        for (var i = 0; i < chips.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: chips[i]),
        ],
      ],
    );
  }

  Widget _actionChip(String label, Future<void> Function() onTap) {
    return FilledButton.tonal(
      onPressed: () async => onTap(),
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        minimumSize: const Size(0, 48),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  Widget _indexBadge() {
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: isDone
            ? Colors.grey.shade300
            : isCurrent
                ? _green
                : Colors.orange.shade100,
        shape: BoxShape.circle,
      ),
      child: Center(
        child: Text(
          '${index + 1}',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: isDone
                ? Colors.grey
                : isCurrent
                    ? AppColors.onPrimary
                    : AppColors.primaryText,
          ),
        ),
      ),
    );
  }

  Widget _smallButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 16),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
