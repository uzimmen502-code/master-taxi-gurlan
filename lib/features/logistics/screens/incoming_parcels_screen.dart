// AVA LOGISTICS — «Менга келаётган посилкалар» (қабул қилувчи, эга 2026-11-29).
//
// «Агар қабул қилувчи рўйхатдан ўтса, курьернинг ҳаракатини кузатиши мумкин».
// ФАҚАТ ЎҚИШ: ҳолат, жўнатувчи исми, етказиш манзили; охирги бўлак курьери посилкани
// олгач — курьернинг сўнгги нуқтаси (сервер `listIncomingParcels`, `provider_presence`
// дан, ≤ 15 дақиқа). Рўйхатда телефонлар, жўнатувчи нуқтаси, курьер кимлиги кўрсатилмайди (40-банд).
// Кузатув экранида (битта посилка, эга 2026-12-17) — курьерлар занжири: ҳар бўлак қадами, курьер
// исми, машинаси, рақами, ТЕЛЕФОНИ ва фаол бўлакда «Қўнғироқ» (сервер `listIncomingParcels({shipmentId})`
// `legs`, рухсат серверда). Жўнатувчи телефони ва нуқтаси — йўқ.
// Қабул қилувчи нуқтани ЎЗГАРТИРМАЙДИ («почта жўнатувчининг ўзи қўяди»).
// Янгилаш: экран очилганда БИР МАРТА (занжир учун) + посилка йўлда бўлганда 30 сония — битта
// посилка сўрови (арзон, 37-банд); бошқа пайт — қўлда «Янгилаш».

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../data/logistics_repository.dart';
import '../domain/logistics_models.dart';
import '../ui/logistics_text.dart';
import '../widgets/courier_chain_view.dart';
import '../widgets/parcel_route_preview.dart';
import 'logistics_home_screen.dart' show LogisticsStatusChip;

/// Посилка йўлда бўлганда кузатув экрани янгиланиш оралиғи.
const kIncomingParcelRefresh = Duration(seconds: 30);

/// Бош экран плиткаси учун: менга келаётган посилкалар; хато/эски сервер — бўш рўйхат
/// (модул ёпиқ бўлса «Тез кунда» кўрсатилади).
Future<List<IncomingParcel>> logisticsIncomingOrEmpty([LogisticsRepository? repo]) async {
  try {
    return await (repo ?? LogisticsRepository()).incomingParcels();
  } catch (e) {
    debugPrint('[IncomingParcels] tile check: ${e.runtimeType}');
    return const [];
  }
}

class IncomingParcelsScreen extends StatefulWidget {
  const IncomingParcelsScreen({super.key, this.repository, this.mapBuilder, this.initial, this.caller});

  final LogisticsRepository? repository;
  final RouteMapBuilder? mapBuilder;

  /// Курьерга қўнғироқ (тестда алмаштирилади); `null` — мавжуд `callPhone`.
  final ChainPhoneCaller? caller;

  /// Олдиндан юкланган рўйхат (бош экран плиткаси текширганда) — қайта сўралмайди.
  final List<IncomingParcel>? initial;

  @override
  State<IncomingParcelsScreen> createState() => _IncomingParcelsScreenState();
}

class _IncomingParcelsScreenState extends State<IncomingParcelsScreen> {
  late final LogisticsRepository _repo = widget.repository ?? LogisticsRepository();
  List<IncomingParcel>? _items;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.initial != null) {
      _items = widget.initial;
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await _repo.incomingParcels();
      if (mounted) setState(() => _items = list);
    } catch (e) {
      if (mounted) setState(() => _error = logisticsErrorText(context, e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final items = _items;
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.surface,
        surfaceTintColor: c.surface,
        elevation: 0,
        title: Text(
          context.tr('logistics_incoming_title'),
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.ink),
        ),
        actions: [
          IconButton(
            key: const ValueKey('incoming-refresh'),
            tooltip: context.tr('logistics_refresh'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: _error != null && items == null
            ? _message(context, _error!, Icons.error_outline)
            : items == null
                ? const Center(child: CircularProgressIndicator())
                : items.isEmpty
                    ? _message(context, context.tr('logistics_incoming_empty'), Icons.local_post_office_outlined)
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: items.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (context, i) => IncomingParcelCard(
                            parcel: items[i],
                            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => IncomingParcelTrackScreen(
                                parcel: items[i],
                                repository: _repo,
                                mapBuilder: widget.mapBuilder,
                                caller: widget.caller,
                              ),
                            )),
                          ),
                        ),
                      ),
      ),
    );
  }

  Widget _message(BuildContext context, String text, IconData icon) {
    final c = context.ava;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: c.ink3),
            const SizedBox(height: 10),
            Text(text, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: c.ink2)),
          ],
        ),
      ),
    );
  }
}

class IncomingParcelCard extends StatelessWidget {
  const IncomingParcelCard({super.key, required this.parcel, required this.onTap});

  final IncomingParcel parcel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final p = parcel;
    return InkWell(
      key: ValueKey('incoming-${p.shipmentId}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.inDelivery ? c.brand : c.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    p.trackingNumber.isEmpty ? context.tr('logistics_parcel') : p.trackingNumber,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.ink),
                  ),
                ),
                LogisticsStatusChip(labelKey: p.status.l10nKey, status: p.status.wire),
              ],
            ),
            if (p.senderName.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                '${context.tr('logistics_incoming_from')}: ${p.senderName}',
                style: TextStyle(fontSize: 12, color: c.ink2),
              ),
            ],
            if (p.toAddress.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                '${context.tr('logistics_to')}: ${p.toAddress}',
                style: TextStyle(fontSize: 12, color: c.ink2),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (p.inDelivery) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  Icon(Icons.delivery_dining, size: 16, color: c.brand),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      context.tr('logistics_incoming_courier_on_way'),
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.brand),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Битта посилка: ҳолат + (йўлда бўлса) курьер нуқтаси ва менинг нуқтам харитада.
class IncomingParcelTrackScreen extends StatefulWidget {
  const IncomingParcelTrackScreen({
    super.key,
    required this.parcel,
    this.repository,
    this.mapBuilder,
    this.refreshEvery = kIncomingParcelRefresh,
    this.caller,
  });

  final IncomingParcel parcel;
  final LogisticsRepository? repository;
  final RouteMapBuilder? mapBuilder;
  final Duration refreshEvery;
  final ChainPhoneCaller? caller;

  @override
  State<IncomingParcelTrackScreen> createState() => _IncomingParcelTrackScreenState();
}

class _IncomingParcelTrackScreenState extends State<IncomingParcelTrackScreen> {
  late final LogisticsRepository _repo = widget.repository ?? LogisticsRepository();
  late IncomingParcel _p = widget.parcel;
  RecipientPin? _myPin;
  Timer? _timer;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _loadMyPin();
    _schedule();
    // Курьерлар занжири фақат битта посилка сўровида келади (рўйхатда йўқ) — бир марта ўқиймиз.
    if (_p.legs.isEmpty) _refresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Жўнатувчи белгилаган етказиш нуқтаси (қабул қилувчига фақат ўз нуқтаси, сервер текширади).
  Future<void> _loadMyPin() async {
    try {
      final pins = await _repo.shipmentPins(_p.shipmentId);
      if (mounted) setState(() => _myPin = pins.recipient);
    } catch (e) {
      debugPrint('[IncomingParcel] pins: ${e.runtimeType}');
    }
  }

  void _schedule() {
    _timer?.cancel();
    if (!_p.inDelivery) return;
    _timer = Timer.periodic(widget.refreshEvery, (_) => _refresh());
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final list = await _repo.incomingParcels(shipmentId: _p.shipmentId);
      if (!mounted || list.isEmpty) return;
      final wasInDelivery = _p.inDelivery;
      setState(() => _p = list.first);
      if (wasInDelivery != _p.inDelivery) _schedule();
    } catch (e) {
      debugPrint('[IncomingParcel] refresh: ${e.runtimeType}');
    } finally {
      _refreshing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final p = _p;
    final courier = p.courier;
    final mine = _myPin;
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.surface,
        surfaceTintColor: c.surface,
        elevation: 0,
        title: Text(
          p.trackingNumber.isEmpty ? context.tr('logistics_parcel') : p.trackingNumber,
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.ink),
        ),
        actions: [
          IconButton(
            key: const ValueKey('incoming-track-refresh'),
            tooltip: context.tr('logistics_refresh'),
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            IncomingParcelCard(parcel: p, onTap: () {}),
            const SizedBox(height: 12),
            if (p.inDelivery && (courier != null || mine != null))
              ParcelRoutePreview(
                key: const ValueKey('incoming-route'),
                to: mine == null ? null : RoutePreviewPoint(RoutePointKind.to, mine.lat, mine.lng),
                toLabelKey: 'logistics_incoming_my_point',
                courier: courier == null ? null : RoutePreviewPoint(RoutePointKind.courier, courier.lat, courier.lng),
                mapBuilder: widget.mapBuilder,
              )
            else
              Container(
                key: const ValueKey('incoming-status-note'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: c.chip, borderRadius: BorderRadius.circular(12)),
                child: Text(
                  context.tr(p.inDelivery ? 'logistics_incoming_courier_unknown' : 'logistics_incoming_wait_note'),
                  style: TextStyle(fontSize: 12, color: c.ink2),
                ),
              ),
            if (p.inDelivery && courier != null && p.courierUpdatedAt != null) ...[
              const SizedBox(height: 6),
              Text(
                '${context.tr('logistics_incoming_updated')}: ${logisticsDateLabel(p.courierUpdatedAt)}',
                style: TextStyle(fontSize: 11, color: c.ink3),
              ),
            ],
            if (p.legs.isNotEmpty) ...[
              const SizedBox(height: 12),
              CourierChainView(legs: p.legs, caller: widget.caller),
            ],
          ],
        ),
      ),
    );
  }
}
