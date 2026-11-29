import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../models/news_item.dart';
import '../../../models/order_news_group.dart';
import '../../../models/order_model.dart';
import '../../../repositories/orders_repository.dart';
import '../../../shared/widgets/order_receipt_view.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart' show canonicalPhoneId;
import '../../restaurants/data/restaurants_repository.dart';
import '../../restaurants/screens/restaurant_order_screen.dart';
import '../../restaurants/domain/courier_tracking.dart';
import '../../restaurants/widgets/courier_info_card.dart';
import '../../supermarket/domain/sm_order_progress.dart';
import '../../supermarket/widgets/sm_order_cancel_bar.dart';
import '../../supermarket/widgets/sm_order_progress_view.dart';
import '../../supermarket/widgets/sm_shortage_panel.dart';

/// Битта буюртма: чек + барча статус хабарлари.
class OrderNewsDetailScreen extends StatelessWidget {
  const OrderNewsDetailScreen({super.key, required this.group, this.currentPhone, this.restaurantsRepository});

  final OrderNewsGroup group;

  /// Жорий фойдаланувчи телефони (тест учун); `null` — `SharedPreferences` `user_phone`.
  final String? currentPhone;

  /// Тест учун; бўш бўлса — стандарт [RestaurantsRepository].
  final RestaurantsRepository? restaurantsRepository;

  static const _green = AppColors.primaryText;

  String _statusLabel(BuildContext context, String s) {
    switch (s) {
      case 'new':
        return context.tr('news_dt_new');
      case 'accepted':
        return context.tr('news_dt_accepted');
      case 'ready':
        return context.tr('news_dt_ready');
      // Аввал хом «in_delivery» кўринарди.
      case 'in_delivery':
        return context.tr('order_status_in_delivery');
      case 'delivered':
        return context.tr('news_dt_delivered');
      case 'rejected':
        return context.tr('news_dt_rejected');
      default:
        return s;
    }
  }

  Color _statusColor(String s) {
    switch (s) {
      case 'new':
        return Colors.blue;
      case 'accepted':
        return AppColors.primaryText;
      case 'ready':
        return Colors.deepOrange;
      case 'delivered':
        return _green;
      case 'rejected':
        return Colors.red;
      default:
        return Colors.grey;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ordersRepo = context.read<OrdersRepository>();

    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(
        title: Text(context.tr(group.moduleLabelKey)),
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.onPrimary,
      ),
      body: FutureBuilder<OrderModel?>(
        future: ordersRepo.getById(group.orderId),
        builder: (context, orderSnap) {
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              if (orderSnap.connectionState == ConnectionState.waiting)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (orderSnap.data != null) ...[
                // «AVA Супермаркет» (эга 2026-11-20): 5 босқич — қабул → йиғилмоқда → тайёр → курьерда → етказилди.
                if (isSupermarketOrder(orderSnap.data!.type, orderSnap.data!.subtype)) ...[
                  SmOrderProgressView(
                    status: orderSnap.data!.status,
                    fulfillmentStatus: orderSnap.data!.fulfillmentStatus,
                  ),
                  const SizedBox(height: 8),
                  // Бекор — фақат `new` (эга 2026-11-20).
                  SmOrderCancelBar(order: orderSnap.data!),
                  const SizedBox(height: 12),
                  // 2-босқич: етишмовчилик — ўрнини босувчи / камайтириш / олиб ташлаш (бўлмаса — ҳеч нарса).
                  SmShortagePanel(order: orderSnap.data!),
                ],
                // Кафе-ресторан (эга 2026-11-29): мижоз буюртма экранига (босқичлар, тўлов, курьер, баҳолаш)
                // шу ердан доим қайта кира олади. Курьер/ресторан а'зоси учун тугма йўқ (уларнинг ўз панели).
                if (orderSnap.data!.isRestaurant)
                  RestaurantOrderEntryButton(order: orderSnap.data!, currentPhone: currentPhone, repository: restaurantsRepository),
                OrderReceiptView(order: orderSnap.data!),
                // «Курьерга топширилди — кузатиш учун ҳаволага ўтинг» (эга 2026-11-07): курьер буюртмани
                // олгандан мижозга етгунча — курьер маълумоти ва «Курьерни кузатиш» (мавжуд карточка).
                if (CourierTracking.canTrack(orderSnap.data!))
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: CourierInfoCard(order: orderSnap.data!, repository: restaurantsRepository ?? RestaurantsRepository()),
                  ),
              ] else
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    group.messages.isNotEmpty
                        ? group.messages.first.body
                        : context.tr('news_receipt_not_found'),
                    style: const TextStyle(fontSize: 13, height: 1.4),
                  ),
                ),
              const SizedBox(height: 16),
              Text(
                context.tr('news_history_title'),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Colors.grey.shade800,
                ),
              ),
              const SizedBox(height: 8),
              ...group.messages.map((n) => _messageTile(context, n)),
            ],
          );
        },
      ),
    );
  }

  Widget _messageTile(BuildContext context, NewsItem n) {
    final color = _statusColor(n.orderStatus);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border(left: BorderSide(color: color, width: 4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  _statusLabel(context, n.orderStatus),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: color,
                  ),
                ),
                const Spacer(),
                Text(
                  _dateTime(n.createdAt),
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              n.title,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                height: 1.3,
              ),
            ),
            if (n.body.isNotEmpty &&
                n.source != 'order_placed' &&
                !n.body.contains('Жами:')) ...[
              const SizedBox(height: 6),
              Text(
                n.body,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.35,
                  color: Colors.grey.shade700,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _dateTime(DateTime t) {
    return '${t.day.toString().padLeft(2, '0')}.'
        '${t.month.toString().padLeft(2, '0')}.${t.year} '
        '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}';
  }
}

/// «Буюртмани очиш» — кафе-ресторан буюртмаси мижозига [RestaurantOrderScreen]. Фақат буюртма эгаси
/// (`userPhone` == жорий телефон) кўради: курьер ва ресторан а'зоси ҳам шу хабарларни олади, лекин мижоз
/// экрани уларга эмас. Телефон ўқилмаса — тугма йўқ (хавфсиз томон).
class RestaurantOrderEntryButton extends StatelessWidget {
  const RestaurantOrderEntryButton({super.key, required this.order, this.currentPhone, this.repository});

  final OrderModel order;
  final String? currentPhone;
  final RestaurantsRepository? repository;

  Future<String> _phone() async {
    if (currentPhone != null) return canonicalPhoneId(currentPhone!);
    try {
      final prefs = await SharedPreferences.getInstance();
      return canonicalPhoneId(prefs.getString('user_phone') ?? '');
    } catch (_) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _phone(),
      builder: (context, snap) {
        final me = snap.data ?? '';
        if (me.isEmpty || me != canonicalPhoneId(order.userPhone)) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: FilledButton.icon(
            key: const ValueKey('news-open-restaurant-order'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => RestaurantOrderScreen(orderId: order.id, repository: repository)),
            ),
            icon: const Icon(Icons.restaurant_menu_rounded),
            label: Text(context.tr('restaurants_order_open')),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: AppColors.onPrimary,
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
        );
      },
    );
  }
}