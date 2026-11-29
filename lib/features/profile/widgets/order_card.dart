import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/order_model.dart';
import '../../customer_confirm/widgets/delivery_failed_order_card.dart';
import '../../restaurants/domain/restaurant_models.dart' show RestaurantRejectReason;

class OrderCard extends StatelessWidget {
  const OrderCard({
    super.key,
    required this.order,
    this.onCancel,
    this.cancelling = false,
  });

  final OrderModel order;
  final VoidCallback? onCancel;
  final bool cancelling;

  @override
  Widget build(BuildContext context) {
    final isPlatform = order.type == 'platform';
    final isRestaurant = order.isRestaurant;
    final emoji = isPlatform ? '🛒' : (isRestaurant ? '🍽️' : '🫓');
    // AVA товари буюртмаси — «Улгуржи бозор» (2026-10-07 дан «AVA дўкони»
    // йўқ; буюртма тури `platform` ўзгармаган). Ресторан буюртмаси —
    // ресторан номи, ҳолати `restaurantStatus` дан (restaurant_orders.js).
    final title = isRestaurant
        ? (order.restaurantName.isEmpty
            ? context.tr('home_module_restaurants')
            : order.restaurantName)
        : isPlatform
            ? context.tr('wholesale_title')
            : context.tr('bread_order');
    final color = AppColors.primaryText;
    // Ресторан: сабаб коди 3 тилда, изоҳ «…» ичида (эга 2026-11-29); бошқа турлар — аввалгидек хом матн.
    final rejectText = isRestaurant
        ? RestaurantRejectReason.text(code: order.rejectReasonCode, reason: order.rejectReason, tr: context.tr)
        : order.rejectReason;

    final dt = order.createdAt;
    final dateStr =
        dt != null ? '${dt.day}-${context.tr('orders_month_${dt.month}')}' : '';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 6),
        ],
        border: Border.all(color: Colors.grey.shade100),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(emoji, style: const TextStyle(fontSize: 20)),
          const SizedBox(width: 8),
          Text(title,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
          const Spacer(),
          if (dateStr.isNotEmpty)
            Text(dateStr,
                style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
          const SizedBox(width: 8),
          _StatusChip(
            status: order.status,
            fulfillment: order.effectiveFulfillment,
            labelOverride: isRestaurant && order.restaurantStatus.isNotEmpty
                ? context.tr('restaurants_status_${order.restaurantStatus}')
                : null,
          ),
        ]),
        const SizedBox(height: 8),
        ...order.items.take(3).map((it) {
          final qtyStr =
              it.qty != null ? '${it.qty.toString()} ${it.unit}' : '× ${it.count}';
          return Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text('• ${it.name}  $qtyStr',
                style: TextStyle(fontSize: 13, color: Colors.grey.shade600)),
          );
        }),
        if (order.items.length > 3)
          Text(
              context.trMsg('orders_more_items',
                  params: {'n': '${order.items.length - 3}'}),
              style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
        const SizedBox(height: 8),
        // Нон/бозор «етказиб бўлмади» (эга, 2026-10-31; мажбурий): тасдиқ ёки «Олмоқчиман».
        if (order.isOrderDeliveryFailedPending) ...[
          DeliveryFailedOrderCard(key: ValueKey('df-${order.id}'), order: order),
          const SizedBox(height: 8),
        ],
        if (order.isOrderDeliveryFailedFinal)
          _BadgeBox(
            text: context.tr('delivery_failed_btn_failed'),
            color: Colors.red,
          ),
        if (order.deliveryTime.isNotEmpty)
          _BadgeBox(
            text: context.trMsg('orders_eta',
                params: {'time': order.deliveryTime}),
            color: AppColors.primaryText,
          ),
        if (rejectText.isNotEmpty)
          _BadgeBox(
            text: '❌ $rejectText',
            color: Colors.red,
          ),
        if (isRestaurant && order.deliveryFee > 0)
          Text(
            '${context.tr('delivery')}: ${formatPrice(order.deliveryFee)}',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
        if (order.balanceApplied > 0) ...[
          const SizedBox(height: 4),
          Text(
            '${context.tr('bread_wallet_will_apply').replaceAll('{amount}', formatPrice(order.balanceApplied))}'
            '${order.collectibleDue > 0 ? ' · ${context.tr('bread_wallet_cash_due').replaceAll('{amount}', formatPrice(order.collectibleDue))}' : ''}',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
        ],
        Row(children: [
          Text(formatPrice(order.total),
              style: TextStyle(
                  fontSize: 14, fontWeight: FontWeight.bold, color: color)),
          Text(' ${context.tr('currency_sum')}',
              style: TextStyle(fontSize: 13, color: Colors.grey.shade500)),
        ]),
        if (onCancel != null && order.canCustomerCancel) ...[
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: cancelling ? null : onCancel,
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.red.shade700,
                side: BorderSide(color: Colors.red.shade200),
              ),
              child: cancelling
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(context.tr('order_cancel')),
            ),
          ),
        ],
      ]),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.status,
    this.fulfillment = '',
    this.labelOverride,
  });
  final String status;
  final String fulfillment;

  /// Ресторан буюртмаси: ёрлиқ `restaurantStatus` дан; ранг — эски
  /// `status` бўйича (ундан ҳосил қилинган).
  final String? labelOverride;

  static const _map = <String, ({String labelKey, Color color})>{
    'new': (labelKey: 'orders_st_new', color: AppColors.primaryText),
    'accepted': (labelKey: 'orders_st_accepted', color: AppColors.primaryText),
    'ready': (labelKey: 'orders_st_ready', color: AppColors.warning),
    'delivered': (labelKey: 'orders_st_delivered', color: AppColors.primaryText),
    'cancelled': (labelKey: 'order_status_cancelled', color: Colors.red),
    'rejected': (labelKey: 'order_status_cancelled', color: Colors.red),
  };

  @override
  Widget build(BuildContext context) {
    final key = (status == 'cancelled' ||
            status == 'rejected' ||
            fulfillment == 'cancelled')
        ? 'cancelled'
        : status;
    final info = _map[key];
    final label = labelOverride ??
        (info != null ? context.tr(info.labelKey) : null) ??
        (key == 'cancelled' ? context.tr('order_status_cancelled') : status);
    final color = info?.color ?? Colors.grey;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(label,
          style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: color)),
    );
  }
}

class _BadgeBox extends StatelessWidget {
  const _BadgeBox({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(text,
          style: TextStyle(
              fontSize: 12, color: color, fontWeight: FontWeight.w600)),
    );
  }
}
