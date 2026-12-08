import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';

import '../../../models/collection_task.dart';
import '../../../models/delivery_failed.dart';
import '../../../repositories/collection_tasks_repository.dart';
import '../../../repositories/delivery_routes_repository.dart';
import '../../../repositories/orders_repository.dart';
import '../../../repositories/provider_presence_repository.dart';
import '../controllers/courier_controller.dart';
import '../widgets/courier_online_toggle.dart';
import '../widgets/courier_order_tile.dart';
import '../widgets/route_map_view.dart';
import 'courier_collection_tasks_screen.dart';
import '../../carpet_wash/screens/carpet_wash_courier_screen.dart';
import '../../agro_pickup/screens/agro_pickup_courier_screen.dart';
import 'courier_mfy_selection_screen.dart';
import 'courier_scopes_screen.dart';
import '../../../repositories/courier_scopes_repository.dart';
import '../../restaurants/courier/restaurant_courier_banner.dart';
import '../../restaurants/courier/courier_live_publisher.dart';
import '../../restaurants/courier/restaurant_courier_order_card.dart';
import '../../restaurants/courier/restaurant_handover_widgets.dart';
import '../../restaurants/domain/courier_tracking.dart';
import '../../business_orders/courier/business_courier_banner.dart';
import '../../business_orders/courier/business_courier_order_card.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';

/// Kuryer paneli — yetkazib berish marshrutini ko'rsatadi va boshqaradi.
/// Нон/бозор «етказиб бўлмади» (эга, 2026-10-31): сервер хатоси — фойдаланувчи тилида (ички код йўқ).
Future<void> _reportFailed(BuildContext context, CourierController c, String orderId, String reason) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await c.reportOrderFailed(orderId, reason);
    if (!context.mounted) return;
    messenger?.showSnackBar(SnackBar(content: Text(context.tr('restaurants_courier_failed_sent'))));
  } on DeliveryFailedException catch (e) {
    if (!context.mounted) return;
    messenger?.showSnackBar(SnackBar(
      content: Text(context.tr(deliveryFailedErrorKey(e.reason))),
      backgroundColor: Colors.red.shade700,
    ));
  } catch (_) {
    if (!context.mounted) return;
    messenger?.showSnackBar(SnackBar(
      content: Text(context.tr('delivery_failed_err_generic')),
      backgroundColor: Colors.red.shade700,
    ));
  }
}

class CourierScreen extends StatelessWidget {
  const CourierScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<CourierController>(
      create: (ctx) => CourierController(
        routesRepo: ctx.read<DeliveryRoutesRepository>(),
        ordersRepo: ctx.read<OrdersRepository>(),
        presenceRepo: ctx.read<ProviderPresenceRepository>(),
      )..init(),
      child: const _CourierView(),
    );
  }
}

class _CourierView extends StatefulWidget {
  const _CourierView();

  @override
  State<_CourierView> createState() => _CourierViewState();
}

class _CourierViewState extends State<_CourierView> {
  String? _lastSnackShown;

  String _localizedMsg(String msg) {
    if (msg.startsWith('courier_')) {
      return context.trMsg(msg);
    }
    if (msg.startsWith('restaurants_')) {
      return context.tr(msg);
    }
    return msg;
  }

  /// Ресторан буюртмаси олинди (Б3) — маршрут серверда янгиланди.
  Future<void> _onRestaurantClaimed(CourierController c) async {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(context.tr('restaurants_courier_claimed_ok')),
      behavior: SnackBarBehavior.floating,
    ));
    await c.loadActiveRoute();
  }

  Future<void> _onBusinessClaimed(CourierController c) async {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(context.tr('biz_order_courier_claimed_ok')),
      behavior: SnackBarBehavior.floating,
    ));
    await c.loadActiveRoute();
  }

  /// Курьер Б: бошқа курьер экранидаги кодни киритиб буюртмани олади. Жойи
  /// (custody, 15-қоида) — GPS оқимидан, бўлмаса бир марта сўралади.
  Future<void> _acceptHandover(CourierController c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AcceptHandoverDialog(
        onSubmit: (code) async {
          var p = c.currentPos;
          p ??= await Geolocator.getCurrentPosition().timeout(const Duration(seconds: 10));
          await c.restaurants.acceptHandover(code: code, lat: p.latitude, lng: p.longitude);
        },
      ),
    );
    if (ok != true || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(context.tr('restaurants_handover_accepted_ok')),
      behavior: SnackBarBehavior.floating,
    ));
    await c.loadActiveRoute();
  }

  void _showTransient(CourierController c) {
    final msg = c.errorMessage ?? c.info;
    if (msg == null || msg == _lastSnackShown) return;
    _lastSnackShown = msg;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_localizedMsg(msg)),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ));
      c.clearTransient();
      _lastSnackShown = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CourierController>();
    _showTransient(c);

    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(
        title: Text(context.tr('courier_panel_title')),
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.onPrimary,
        elevation: 0,
        actions: [
          // Бошқа курьердан буюртма олиш (топшириш коди, эга 2026-10-31).
          IconButton(
            key: const ValueKey('accept-handover'),
            tooltip: context.tr('restaurants_handover_accept_title'),
            icon: const Icon(Icons.swap_horiz_rounded),
            onPressed: () => _acceptHandover(c),
          ),
          CourierOnlineToggle(
            isOnline: c.isOnline,
            onToggle: c.toggleOnline,
          ),
        ],
      ),
      body: Column(children: [
        if (c.presenceUid.isNotEmpty) _WorkAreaBanner(uid: c.presenceUid),
        _CollectionTasksBanner(courierUid: c.courierUid),
        const _CarpetWashBanner(),
        const _AgroPickupBanner(),
        RestaurantCourierBanner(
          courierUid: c.presenceUid,
          onClaimed: () => _onRestaurantClaimed(c),
        ),
        // «Менинг бизнесим» буюртмалари — ресторан ёнида; дарвоза ёпиқ бўлса кўринмайди.
        BusinessCourierBanner(
          repository: c.business,
          onClaimed: () => _onBusinessClaimed(c),
        ),
        Expanded(
          child: !c.hasRoute
              ? _NoRouteView(
                  isOnline: c.isOnline,
                  onStart: c.toggleOnline,
                  onRefresh: c.loadActiveRoute,
                )
              : Column(children: [
                  RouteMapView(
                    currentLat: c.currentPos?.latitude,
                    currentLng: c.currentPos?.longitude,
                    orders: c.routeOrders,
                    currentIndex: c.currentOrderIndex,
                  ),
                  Expanded(child: _buildOrdersList(c)),
                ]),
        ),
      ]),
    );
  }

  Widget _buildOrdersList(CourierController c) {
    return Column(children: [
      Container(
        padding: const EdgeInsets.all(12),
        color: Colors.white,
        child: Row(children: [
          Text(
            context.tr('courier_orders_total').replaceAll(
              '{count}',
              '${c.routeOrders.length}',
            ),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
          ),
          const Spacer(),
          Text(
            context.tr('courier_progress').replaceAll(
              '{current}',
              '${c.currentOrderIndex}',
            ).replaceAll(
              '{total}',
              '${c.routeOrders.length}',
            ),
              style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.primaryText,
                  fontWeight: FontWeight.bold)),
        ]),
      ),
      LinearProgressIndicator(
        value: c.routeOrders.isEmpty
            ? 0
            : c.currentOrderIndex / c.routeOrders.length,
        backgroundColor: Colors.grey.shade200,
        valueColor: const AlwaysStoppedAnimation<Color>(AppColors.primaryText),
      ),
      Expanded(
          child: ListView.builder(
        padding: const EdgeInsets.all(10),
        itemCount: c.routeOrders.length,
        itemBuilder: (_, i) {
          final o = c.routeOrders[i];
          final finalized = CourierController.isOrderFinalized(o);
          final isCurrent = i == c.currentOrderIndex;
          if (o.isRestaurant) {
            // Ресторан буюртмаси (Б3): ресторан → код → мижоз → топшириш;
            // ҳолат карточкада жонли (`watchOrder`).
            return RestaurantCourierOrderCard(
              key: ValueKey('rest_${o.id}'),
              order: o,
              index: i,
              isDone: i < c.currentOrderIndex || finalized,
              isCurrent: isCurrent && !finalized,
              needsFinalize: isCurrent && finalized,
              repository: c.restaurants,
              onPickup: (code) => c.restaurantPickup(o.id, code),
              onArrive: () => c.restaurantArrive(o.id),
              onComplete: ({required delivered, required failReason}) =>
                  c.restaurantComplete(o.id, delivered: delivered, failReason: failReason),
              onFinalizeRoute: () => c.confirmAndAdvance(orderId: o.id),
              handoverLocation: () {
                final p = c.currentPos;
                return p == null ? null : (lat: p.latitude, lng: p.longitude);
              },
            );
          }
          if (o.isBusiness) {
            // «Менинг бизнесим» буюртмаси: дўкон → код → мижоз → топшириш; ҳолат жонли (`watchOrder`).
            return BusinessCourierOrderCard(
              key: ValueKey('biz_${o.id}'),
              order: o,
              index: i,
              isDone: i < c.currentOrderIndex || finalized,
              isCurrent: isCurrent && !finalized,
              needsFinalize: isCurrent && finalized,
              repository: c.business,
              onPickup: (code) => c.businessPickup(o.id, code),
              onArrive: () => c.businessArrive(o.id),
              onComplete: () => c.businessComplete(o.id),
              onReportFailed: (reason) => c.businessReportFailed(o.id, reason),
              onFinalizeRoute: () => c.confirmAndAdvance(orderId: o.id),
            );
          }
          final tile = CourierOrderTile(
            order: o,
            index: i,
            isDone: i < c.currentOrderIndex || finalized,
            isCurrent: isCurrent && !finalized,
            needsFinalize: isCurrent && finalized,
            onPicked: () => c.markPicked(o.id),
            onArrived: () => c.markArrived(o.id),
            onPayment: (lines) => c.submitPayment(o.id, lines),
            onFinalizeRoute: () => c.confirmAndAdvance(orderId: o.id),
            onReportFailed: (reason) => _reportFailed(context, c, o.id, reason),
            // AVA Супермаркет (эга 2026-12-03): олдиндан тўланган — топшириш харидор коди билан.
            onHandover: (code) => c.submitPayment(o.id, const [], deliveryCode: code),
            // «Олиб келганда тўлаш» (эга 2026-12-08): код ихтиёрий, «Пулни олдим»дан олдин.
            onVerifyCode: (code) => c.verifySmDeliveryCode(o.id, code),
          );
          // Нон/бозор буюртмаси етказиш йўлида (курьер олган → етган): курьернинг жонли нуқтаси мижозга кўринади
          // (ресторан буюртмасидаги каби; фон хизмати + ёзув ҳуқуқи `firestore.rules`да).
          if (isCurrent && !finalized && CourierTracking.canTrack(o)) {
            return Column(
              key: ValueKey('live_${o.id}'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CourierLivePublisher(
                  key: ValueKey('live-pub-${o.id}'),
                  orderId: o.id,
                  courierId: o.courierId!,
                  repository: c.restaurants,
                ),
                tile,
              ],
            );
          }
          return tile;
        },
      )),
    ]);
  }
}

/// «Иш ҳудуди: Туман · Вилоят» — курьер тоифалари (эга қарори 2026-10-31).
class _WorkAreaBanner extends StatefulWidget {
  const _WorkAreaBanner({required this.uid});

  final String uid;

  @override
  State<_WorkAreaBanner> createState() => _WorkAreaBannerState();
}

class _WorkAreaBannerState extends State<_WorkAreaBanner> {
  final _repo = CourierScopesRepository();
  Future<CourierScopes>? _future;

  @override
  void initState() {
    super.initState();
    _future = _repo.load(widget.uid);
  }

  String _summary(CourierScopes s) {
    final parts = <String>[
      for (final scope in CourierScopes.all)
        if (s.scopes.contains(scope))
          s.isActive(scope)
              ? context.tr('courier_scope_$scope')
              : '${context.tr('courier_scope_$scope')} (${context.tr('courier_scope_status_${s.review[scope] == 'rejected' ? 'rejected' : 'pending'}')})',
    ];
    return parts.isEmpty ? '—' : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<CourierScopes>(
      future: _future,
      builder: (ctx, snap) {
        final summary = snap.hasData ? _summary(snap.data!) : '';
        return Material(
          color: AppColors.scaffold,
          child: InkWell(
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => CourierScopesScreen(uid: widget.uid),
              ));
              if (mounted) setState(() => _future = _repo.load(widget.uid));
            },
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: Colors.grey.shade300)),
              ),
              child: Row(children: [
                const Icon(Icons.map_outlined, size: 20, color: AppColors.primaryText),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    summary.isEmpty
                        ? context.tr('courier_scope_title')
                        : context.tr('courier_scope_banner').replaceAll('{list}', summary),
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                ),
                const Icon(Icons.chevron_right),
              ]),
            ),
          ),
        );
      },
    );
  }
}

/// «📦 Қабул вазифалари (N та)» — етказиш оқимидан мустақил кириш нуқтаси.
class _CollectionTasksBanner extends StatefulWidget {
  const _CollectionTasksBanner({required this.courierUid});

  final String courierUid;

  @override
  State<_CollectionTasksBanner> createState() => _CollectionTasksBannerState();
}

class _CollectionTasksBannerState extends State<_CollectionTasksBanner> {
  Stream<List<CollectionTask>>? _stream;

  @override
  void initState() {
    super.initState();
    _initStream();
  }

  @override
  void didUpdateWidget(covariant _CollectionTasksBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.courierUid != widget.courierUid) _initStream();
  }

  void _initStream() {
    _stream = context
        .read<CollectionTasksRepository>()
        .watchForCourier(widget.courierUid);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<CollectionTask>>(
      stream: _stream,
      builder: (ctx, snap) {
        final count = (snap.data ?? const <CollectionTask>[]).length;
        return Material(
          color: AvaLight.okSoft,
          child: InkWell(
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => CourierCollectionTasksScreen(
                    courierUid: widget.courierUid,
                  ),
                ),
              );
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: AvaLight.okSoft),
                ),
              ),
              child: Row(children: [
                const Text('📦', style: TextStyle(fontSize: 18)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.tr('courier_collection_tasks_banner').replaceAll(
                      '{count}',
                      '$count',
                    ),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: AvaLight.ok,
                    ),
                  ),
                ),
                Icon(Icons.chevron_right, color: AvaLight.ok),
              ]),
            ),
          ),
        );
      },
    );
  }
}

/// «🧺 Gilam yuvish» — gilam olib ketish / qaytarish vazifalari.
class _CarpetWashBanner extends StatelessWidget {
  const _CarpetWashBanner();

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFEFEBE9),
      child: InkWell(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => const CarpetWashCourierScreen(),
            ),
          );
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: Colors.brown.shade100),
            ),
          ),
          child: Row(
            children: [
              const Text('🧺', style: TextStyle(fontSize: 18)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.tr('carpet_courier_banner'),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.brown.shade900,
                  ),
                ),
              ),
              Icon(Icons.chevron_right, color: Colors.brown.shade700),
            ],
          ),
        ),
      ),
    );
  }
}

/// «🥛 Sut qabul» — sut olib ketish vazifalari.
class _AgroPickupBanner extends StatelessWidget {
  const _AgroPickupBanner();

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AvaLight.okSoft,
      child: InkWell(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => const AgroPickupCourierScreen(),
            ),
          );
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: AvaLight.okSoft),
            ),
          ),
          child: Row(
            children: [
              const Text('🥛', style: TextStyle(fontSize: 18)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.tr('agro_courier_banner'),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: AvaLight.ok,
                  ),
                ),
              ),
              Icon(Icons.chevron_right, color: AvaLight.ok),
            ],
          ),
        ),
      ),
    );
  }
}

class _NoRouteView extends StatelessWidget {
  const _NoRouteView({
    required this.isOnline,
    required this.onStart,
    required this.onRefresh,
  });

  final bool isOnline;
  final VoidCallback onStart;
  final VoidCallback onRefresh;

  static const Color _btn = AppColors.primaryDark;

  @override
  Widget build(BuildContext context) {
    return Center(
        child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
          const Text('🛵', style: TextStyle(fontSize: 64)),
          const SizedBox(height: 12),
          Text(
            isOnline
                ? context.tr('courier_no_route_online')
                : context.tr('courier_go_online_hint'),
              style: TextStyle(
                  fontSize: 16,
                  color: Colors.grey.shade500,
                  fontWeight: FontWeight.w500)),
          const SizedBox(height: 24),
          if (!isOnline)
            ElevatedButton.icon(
              onPressed: onStart,
              icon: const Icon(Icons.play_arrow),
              label: Text(context.tr('courier_start_work')),
              style: ElevatedButton.styleFrom(
                  backgroundColor: _btn,
                  foregroundColor: AppColors.onPrimary,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 24, vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12))),
            )
          else
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ElevatedButton.icon(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const CourierMfySelectionScreen(),
                      ),
                    );
                  },
                  icon: const Icon(Icons.map_outlined),
                  label: Text(context.tr('courier_mfy_route')),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _btn,
                    foregroundColor: AppColors.onPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: onRefresh,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text(context.tr('courier_refresh')),
                ),
              ],
            ),
        ]));
  }
}
