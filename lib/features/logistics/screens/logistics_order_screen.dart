// AVA LOGISTICS — буюртма тафсилоти (мижоз).
//
// Ҳар жўнатма учун: ҳолат, нарх, «Ҳамёндан тўлаш» (эскроу, D-11,
// `fundShipmentEscrow` — default codebase), «Кодлар ва QR»
// (`getShipmentSecrets`), кузатув тасмаси (`custody_events`, ўзгармас
// тарих). Бекор қилиш — фақат custody бошланмагунча (сервер текширади).

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/app_share.dart';
import '../../../core/utils/map_launcher.dart';
import '../../../shared/widgets/wallet_topup_ui.dart';
import '../data/logistics_repository.dart';
import '../domain/logistics_models.dart';
import '../ui/logistics_text.dart';
import '../widgets/chain_status_banner.dart';
import '../widgets/courier_chain_view.dart';
import '../widgets/recipient_location_field.dart';
import '../widgets/shipment_codes_sheet.dart';
import 'logistics_home_screen.dart' show LogisticsStatusChip;

class LogisticsOrderScreen extends StatefulWidget {
  const LogisticsOrderScreen({
    super.key,
    required this.orderId,
    required this.ownerId,
    this.repository,
    this.pinPicker,
    this.caller,
  });

  final String orderId;
  final String ownerId;
  final LogisticsRepository? repository;

  /// Харита танлагичи (тестда алмаштирилади); `null` — мавжуд MapPickerScreen.
  final RecipientPinPicker? pinPicker;

  /// Курьерга қўнғироқ (тестда алмаштирилади); `null` — мавжуд `callPhone` (`tel:`).
  final ChainPhoneCaller? caller;

  @override
  State<LogisticsOrderScreen> createState() => _LogisticsOrderScreenState();
}

class _LogisticsOrderScreenState extends State<LogisticsOrderScreen> {
  late final LogisticsRepository _repo = widget.repository ?? LogisticsRepository();

  /// Оқимлар бир марта яратилади (аудит M10, 2026-12-07): uild() ичида яратилса ҳар қайта қурилишда (тўлов, хато,
  /// тугма ҳолати) тинглагичлар ёпилиб қайта очиларди.
  late final Stream<LogisticsOrder?> _order = _repo.watchOrder(widget.orderId);
  late final Stream<List<Shipment>> _shipments = _repo.watchShipmentsOfOrder(widget.orderId, ownerId: widget.ownerId);
  String? _busyShipmentId;
  bool _cancelling = false;
  bool _pinBusy = false;
  String? _error;
  bool _errorTopUp = false;

  /// Сервер қайтарган етишмаётган сумма (ҳамён экранида таклиф бўлади).
  int? _shortfall;

  /// Тўлов: аввал тасдиқ ойнаси (эга 2026-12-17), кейин эскроу. Бекор қилинса — ҳеч нарса юборилмайди.
  Future<void> _pay(Shipment s, LogisticsOrder order) async {
    if (_busyShipmentId != null) return;
    final ok = await showLogisticsPayConfirm(context, shipment: s, order: order);
    if (!ok || !mounted) return;
    await _withShipment(s, () async {
      await _repo.fundEscrow(s.id);
      _snack('logistics_pay_done');
    });
  }

  Future<void> _codes(Shipment s) => _withShipment(s, () async {
        final secrets = await _repo.secrets(s.id);
        if (!mounted) return;
        await showShipmentCodesSheet(context, secrets);
      });

  Future<void> _withShipment(Shipment s, Future<void> Function() body) async {
    if (_busyShipmentId != null) return;
    setState(() {
      _busyShipmentId = s.id;
      _error = null;
    });
    try {
      await body();
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _busyShipmentId = null);
    }
  }

  /// Эскроуда ҳамён етмаса сервер `reason: insufficient` + `shortfall`
  /// қайтаради: аввал умумий хато чиқарди, энди етишмаган сумма ва
  /// «Ҳамённи тўлдириш» тугмаси кўрсатилади.
  void _showError(Object e) {
    if (e is LogisticsException && e.reason == 'insufficient') {
      final short = (e.details?['shortfall'] as num?)?.toInt();
      setState(() {
        _errorTopUp = true;
        _shortfall = short != null && short > 0 ? short : null;
        _error = short != null && short > 0
            ? context.trMsg('logistics_err_insufficient', params: {'amount': formatMoney(short)})
            : context.tr('assistant_insufficient');
      });
      return;
    }
    setState(() {
      _errorTopUp = false;
      _error = logisticsErrorText(context, e);
    });
  }

  Future<void> _cancel() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('logistics_cancel_order')),
        content: Text(ctx.tr('logistics_cancel_confirm')),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(ctx.tr('consent_no'))),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(ctx.tr('logistics_confirm'))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _cancelling = true;
      _error = null;
    });
    try {
      await _repo.cancelOrder(widget.orderId);
      _snack('logistics_cancelled_done');
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _cancelling = false);
    }
  }

  void _snack(String key) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr(key))));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.surface,
        surfaceTintColor: c.surface,
        elevation: 0,
        title: Text(
          context.tr('logistics_parcel'),
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.ink),
        ),
      ),
      body: StreamBuilder<LogisticsOrder?>(
        stream: _order,
        builder: (context, orderSnap) {
          final order = orderSnap.data;
          return StreamBuilder<List<Shipment>>(
            stream: _shipments,
            builder: (context, shipSnap) {
              if (order == null || shipSnap.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              final shipments = shipSnap.data ?? const <Shipment>[];
              final cancellable = shipments.isNotEmpty && shipments.every((s) => s.status.isCancellable);
              return ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  _orderHeader(context, order, shipments),
                  const SizedBox(height: 12),
                  if (shipments.any((s) => !s.status.isFinal && s.status != ShipmentStatus.delivered)) ...[
                    _RecipientTrackHint(onShare: () => shareAvaApp(context)),
                    const SizedBox(height: 12),
                  ],
                  if (_error != null) ...[
                    WalletInlineError(
                      text: _error!,
                      onTopUp: _errorTopUp
                          ? () => openWalletTopUp(Navigator.of(context), suggestedAmount: _shortfall)
                          : null,
                    ),
                    const SizedBox(height: 2),
                  ],
                  for (final s in shipments) ...[
                    _ShipmentCard(
                      shipment: s,
                      ownerId: widget.ownerId,
                      repository: _repo,
                      busy: _busyShipmentId == s.id,
                      onPay: () => _pay(s, order),
                      onCodes: () => _codes(s),
                      caller: widget.caller,
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (cancellable) ...[
                    const SizedBox(height: 6),
                    OutlinedButton(
                      onPressed: _cancelling ? null : _cancel,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: c.danger,
                        side: BorderSide(color: c.line),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      child: Text(context.tr('logistics_cancel_order')),
                    ),
                  ],
                  const SizedBox(height: 24),
                ],
              );
            },
          );
        },
      ),
    );
  }

  // ── Қабул қилувчи манзили (харитадаги нуқта, эга 2026-11-29) ─────────

  /// Координата жўнатма ҳужжатида ЙЎҚ (40-банд) — сервердан олинади.
  Future<RecipientPin?> _loadPin(List<Shipment> shipments) async {
    final withPin = shipments.where((s) => s.recipientLocationSet).toList();
    if (withPin.isEmpty) return null;
    return _repo.recipientLocation(withPin.first.id);
  }

  Future<void> _openPin(List<Shipment> shipments) => _withPin(() async {
        final pin = await _loadPin(shipments);
        if (pin == null) return;
        final opened = await openMapsNavigation(lat: pin.lat, lng: pin.lng);
        if (!opened) _snack('logistics_recipient_pin_open_failed');
      });

  Future<void> _editPin(List<Shipment> shipments) => _withPin(() async {
        final current = await _loadPin(shipments);
        if (!mounted) return;
        final picked = await (widget.pinPicker ?? pickRecipientPinOnMap)(context, current);
        if (picked == null || picked == current) return;
        await _repo.setRecipientLocation(orderId: widget.orderId, pin: picked);
        _snack('logistics_recipient_pin_saved');
      });

  Future<void> _clearPin() => _withPin(() async {
        await _repo.setRecipientLocation(orderId: widget.orderId, pin: null);
        _snack('logistics_recipient_pin_removed');
      });

  Future<void> _withPin(Future<void> Function() body) async {
    if (_pinBusy) return;
    setState(() {
      _pinBusy = true;
      _error = null;
    });
    try {
      await body();
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _pinBusy = false);
    }
  }

  Widget _pinRow(BuildContext context, List<Shipment> shipments) {
    final c = context.ava;
    if (shipments.isEmpty) return const SizedBox.shrink();
    final isSet = shipments.any((s) => s.recipientLocationSet);
    // Якунланган жўнатмада ўзгартириш йўқ; охирги LEG олингани — серверда
    // (`recipient_location_locked`).
    final editable = shipments.every((s) => !s.status.isFinal && s.status != ShipmentStatus.delivered);
    if (!isSet && !editable) return const SizedBox.shrink();
    Widget action(String key, String labelKey, IconData icon, VoidCallback onTap, {bool danger = false}) =>
        TextButton.icon(
          key: ValueKey(key),
          onPressed: _pinBusy ? null : onTap,
          style: TextButton.styleFrom(
            foregroundColor: danger ? c.danger : c.brand,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 32),
            visualDensity: VisualDensity.compact,
          ),
          icon: Icon(icon, size: 16),
          label: Text(context.tr(labelKey), style: const TextStyle(fontSize: 12)),
        );
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(isSet ? Icons.location_on : Icons.location_off_outlined, size: 13, color: isSet ? c.brand : c.ink3),
              const SizedBox(width: 6),
              Text('${context.tr('logistics_recipient_pin_label')}: ', style: TextStyle(fontSize: 12, color: c.ink3)),
              Expanded(
                child: Text(
                  context.tr(isSet ? 'logistics_recipient_pin_set' : 'logistics_recipient_pin_none'),
                  style: TextStyle(fontSize: 12, color: c.ink),
                ),
              ),
              if (_pinBusy) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ),
          Wrap(
            spacing: 4,
            children: [
              if (isSet)
                action('order-pin-open', 'logistics_recipient_pin_open', Icons.map_outlined, () => _openPin(shipments)),
              if (editable)
                action(
                  isSet ? 'order-pin-edit' : 'order-pin-add',
                  isSet ? 'logistics_recipient_pin_change' : 'logistics_recipient_pin_add',
                  isSet ? Icons.edit_location_alt_outlined : Icons.add_location_alt_outlined,
                  () => _editPin(shipments),
                ),
              if (isSet && editable)
                action('order-pin-clear', 'logistics_recipient_pin_remove', Icons.close, _clearPin, danger: true),
            ],
          ),
        ],
      ),
    );
  }

  // ── Жўнатувчи (олиш) нуқтаси (эга 2026-11-29) — фақат кўриш; ўзгартириш йўқ ────────

  Future<void> _openSenderPin(List<Shipment> shipments) => _withPin(() async {
        final withPin = shipments.where((s) => s.senderLocationSet).toList();
        if (withPin.isEmpty) return;
        final pins = await _repo.shipmentPins(withPin.first.id);
        final p = pins.sender;
        if (p == null) return;
        final opened = await openMapsNavigation(lat: p.lat, lng: p.lng);
        if (!opened) _snack('logistics_recipient_pin_open_failed');
      });

  Widget _senderPinRow(BuildContext context, List<Shipment> shipments) {
    final c = context.ava;
    if (!shipments.any((s) => s.senderLocationSet)) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Icon(Icons.location_on, size: 13, color: c.ok),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '${context.tr('logistics_sender_pin_label')}: ${context.tr('logistics_recipient_pin_set')}',
              style: TextStyle(fontSize: 12, color: c.ink),
            ),
          ),
          TextButton.icon(
            key: const ValueKey('order-sender-pin-open'),
            onPressed: _pinBusy ? null : () => _openSenderPin(shipments),
            style: TextButton.styleFrom(
              foregroundColor: c.brand,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 32),
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.map_outlined, size: 16),
            label: Text(context.tr('logistics_recipient_pin_open'), style: const TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _orderHeader(BuildContext context, LogisticsOrder order, List<Shipment> shipments) {
    final c = context.ava;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${context.tr('logistics_price_total')}: '
                  '${logisticsMoney(order.customerPriceTotal)} ${context.tr('sum')}',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.ink),
                ),
              ),
              LogisticsStatusChip(labelKey: order.l10nStatusKey, status: order.status),
            ],
          ),
          const SizedBox(height: 8),
          _row(context, Icons.outbox_outlined, context.tr('logistics_from'), order.origin?.addressText ?? ''),
          _row(context, Icons.move_to_inbox_outlined, context.tr('logistics_to'), order.destination?.addressText ?? ''),
          _row(context, Icons.person_outline, context.tr('logistics_recipient'),
              '${order.recipientName} · +${order.recipientPhone}'),
          if (order.note.isNotEmpty) _row(context, Icons.notes_outlined, context.tr('logistics_note'), order.note),
          _pinRow(context, shipments),
          _senderPinRow(context, shipments),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, IconData icon, String label, String value) {
    final c = context.ava;
    if (value.trim().isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 13, color: c.ink3),
          const SizedBox(width: 6),
          Text('$label: ', style: TextStyle(fontSize: 12, color: c.ink3)),
          Expanded(child: Text(value, style: TextStyle(fontSize: 12, color: c.ink))),
        ],
      ),
    );
  }
}

class _ShipmentCard extends StatelessWidget {
  const _ShipmentCard({
    required this.shipment,
    required this.ownerId,
    required this.repository,
    required this.busy,
    required this.onPay,
    required this.onCodes,
    this.caller,
  });

  final Shipment shipment;
  final String ownerId;
  final LogisticsRepository repository;
  final bool busy;
  final VoidCallback onPay;
  final VoidCallback onCodes;
  final ChainPhoneCaller? caller;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final s = shipment;
    final p = s.parcel;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.local_post_office_rounded, size: 16, color: c.brand),
              const SizedBox(width: 6),
              Expanded(
                child: SelectableText(
                  s.trackingNumber,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.ink),
                ),
              ),
              LogisticsStatusChip(labelKey: s.status.l10nKey, status: s.status.wire),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${logisticsWeightLabel(p.actualWeightG, gramUnit: context.tr('misc_unit_g'), kgUnit: context.tr('kg'))} · ${p.lengthCm}×${p.widthCm}×${p.heightCm} ${context.tr('misc_unit_cm')}'
            '${p.description.isNotEmpty ? ' · ${p.description}' : ''}',
            style: TextStyle(fontSize: 12, color: c.ink2),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              LogisticsStatusChip(labelKey: s.paymentStatus.l10nKey, status: s.paymentStatus.wire),
              const Spacer(),
              Text(
                '${logisticsMoney(s.priceSnapshot.customerPrice)} ${context.tr('sum')}',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: c.brand),
              ),
            ],
          ),
          // Йўл бўлакларини йиғиш (эга 2026-11-07): курьерлар йиғилмоқда +
          // муддат + пул қайтиши изоҳи; муддат ўтса — изоҳ. Қулфлангач ёки
          // эски жўнатмада (`chain` йўқ) ҳеч нарса қўшилмайди.
          if (s.chain != null && (s.chain!.isAssembling || s.chain!.isExpired)) ...[
            const SizedBox(height: 8),
            ChainStatusBanner(chain: s.chain!, forSender: true, legCountFallback: s.legCount),
          ],
          // Курьерлар занжири (эга 2026-12-17): тўлангандан кейин — ҳар бўлак, курьер, телефон.
          if (shipmentShowsCourierChain(s)) ...[
            const SizedBox(height: 10),
            ShipmentChainSection(shipment: s, repository: repository, caller: caller),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              if (s.needsPayment)
                Expanded(
                  child: FilledButton(
                    onPressed: busy ? null : onPay,
                    style: FilledButton.styleFrom(
                      backgroundColor: c.button,
                      foregroundColor: c.brandInk,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: busy
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(context.tr('logistics_pay_wallet'), style: const TextStyle(fontSize: 12)),
                  ),
                ),
              if (s.needsPayment && s.secretsAvailable) const SizedBox(width: 8),
              if (s.secretsAvailable && !s.needsPayment)
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : onCodes,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: c.brand,
                      side: BorderSide(color: c.line),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(Icons.qr_code_2, size: 16),
                    label: Text(context.tr('logistics_codes'), style: const TextStyle(fontSize: 12)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          // Босилганда белги кўринсин: рангли қути устида ўз шаффоф Material'и (Flutter: ListTile ink).
          Material(
            type: MaterialType.transparency,
            child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 4),
                title: Text(
                  context.tr('logistics_timeline'),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.ink2),
                ),
                children: [
                  _CustodyTimeline(
                    repository: repository,
                    shipmentId: s.id,
                    ownerId: ownerId,
                    builder: (context, snap) {
                      final events = snap.data ?? const <CustodyEvent>[];
                      if (events.isEmpty) {
                        return Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            context.tr('logistics_timeline_empty'),
                            style: TextStyle(fontSize: 11, color: c.ink3),
                          ),
                        );
                      }
                      return Column(
                        children: [for (final e in events) _TimelineRow(event: e)],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Курьерлар занжири кўрсатиладими: тўланган ва бекор қилинмаган жўнатма (тўловгача бўлаклар
/// ҳали эълон қилинмаган — курьер йўқ, сўров беҳуда).
bool shipmentShowsCourierChain(Shipment s) =>
    s.status != ShipmentStatus.awaitingPayment && s.status != ShipmentStatus.cancelled;

/// Жўнатувчининг кузатув занжири (`getShipmentTracking`). Экран очилганда бир марта ва жўнатма
/// ҳужжати ўзгарганда (ҳолат, жорий бўлак, custody, йиғиш) қайта ўқилади — доимий сўров йўқ (37-банд).
class ShipmentChainSection extends StatefulWidget {
  const ShipmentChainSection({super.key, required this.shipment, required this.repository, this.caller});

  final Shipment shipment;
  final LogisticsRepository repository;
  final ChainPhoneCaller? caller;

  @override
  State<ShipmentChainSection> createState() => _ShipmentChainSectionState();
}

class _ShipmentChainSectionState extends State<ShipmentChainSection> {
  List<TrackingLeg>? _legs;
  bool _loading = false;
  bool _failed = false;
  String _loadedFor = '';

  /// Занжирга таъсир қиладиган майдонлар (ўзгарса — қайта ўқиш).
  static String _signature(Shipment s) => [
        s.id,
        s.status.wire,
        s.currentLegId,
        s.custodianKind?.name ?? '',
        s.custodianId ?? '',
        s.chain?.state.name ?? '',
        '${s.chain?.claimed ?? -1}',
        s.legIds.join(','),
        s.legAssignments.entries.map((e) => '${e.key}=${e.value}').join(','),
      ].join('|');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ShipmentChainSection old) {
    super.didUpdateWidget(old);
    if (_signature(widget.shipment) != _loadedFor) _load();
  }

  Future<void> _load() async {
    final sig = _signature(widget.shipment);
    _loadedFor = sig;
    if (_loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final t = await widget.repository.shipmentTracking(widget.shipment.id);
      if (mounted) setState(() => _legs = t.legs);
    } catch (e) {
      // Эски сервер (callable йўқ) ёки тармоқ — занжир кўрсатилмайди, қолган экран ишлайди.
      debugPrint('[ShipmentChain] tracking read failed: ${e.runtimeType}');
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
      // Юкланиш пайтида ҳужжат яна ўзгарган бўлса — охирги ҳолатни ўқиймиз.
      if (mounted && _signature(widget.shipment) != sig) unawaited(_load());
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final legs = _legs;
    if (legs == null) {
      if (_failed) return _retry(context);
      return const Padding(
        padding: EdgeInsets.all(6),
        child: Center(child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CourierChainView(legs: legs, caller: widget.caller),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            key: ValueKey('order-chain-refresh-${widget.shipment.id}'),
            onPressed: _loading ? null : _load,
            style: TextButton.styleFrom(foregroundColor: c.brand, visualDensity: VisualDensity.compact),
            icon: const Icon(Icons.refresh, size: 16),
            label: Text(context.tr('logistics_refresh'), style: const TextStyle(fontSize: 12)),
          ),
        ),
      ],
    );
  }

  Widget _retry(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: ValueKey('order-chain-retry-${widget.shipment.id}'),
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh, size: 16),
          label: Text(context.tr('logistics_track_load_failed'), style: const TextStyle(fontSize: 12)),
        ),
      );
}

/// Тўлов тасдиғи (эга 2026-12-17): эскроуга пул ўтказишдан ОЛДИН — йўналиш, вазн, нарх,
/// қиймат ҳақи (бўлса), жами; [Тўлаш] [Бекор қилиш]. Ҳамма сумма СЕРВЕР муҳридан (`priceSnapshot`,
/// бутун сўм) — илова ҳисобламайди (44-банд). `true` — фойдаланувчи «Тўлаш»ни босди.
/// Нарх тафсилотини кўрсатиш мумкинми: етказиш нархи мусбат ва қисмлар жамига тенг (бутун сўм).
bool payBreakdownConsistent(PriceSnapshot p) =>
    p.basePrice > 0 && p.declaredValueFee >= 0 && p.basePrice + p.declaredValueFee == p.customerPrice;

/// Тўлов ойнасидаги вазн матни (эга 2026-12-17 «ок»). Нарх СЕРВЕР муҳридаги ҳисобий вазн бўйича
/// (`chargeableWeightG = max(actual, volumetric)`, `core/tariff.js`) — илова вазнни ҳисобламайди (18-банд).
/// Ҳажмий вазн ҳақиқий вазндан оғир бўлса: «2 кг · нарх 5 кг бўйича (ҳажм)»; акс ҳолда фақат «2 кг».
/// Муҳрда вазн йўқ (эски ҳужжат) ёки муҳр ўзаро мос эмас (`volumetric != chargeable`) — фақат ҳақиқий вазн.
/// Кўринадиган сон бир хил чиқса (2000 г «2 кг» ва 2040 г «2,0 кг»), иккаласи граммда — фарқ кўринсин.
/// [byVolumeTemplate] — `logistics_pay_weight_by_volume` матни (`{w}` ўрнига ҳисобий вазн).
String payWeightText(
  int actualWeightG,
  PriceSnapshot p, {
  required String byVolumeTemplate,
  String gramUnit = 'г',
  String kgUnit = 'кг',
}) {
  String label(int g) => logisticsWeightLabel(g, gramUnit: gramUnit, kgUnit: kgUnit);
  final chargeable = p.chargeableWeightG;
  final byVolume = actualWeightG > 0 && chargeable > actualWeightG && p.volumetricWeightG == chargeable;
  if (!byVolume) return label(actualWeightG);
  // `logisticsWeightLabel` билан айни яхлитлаш (0,1 кг); граммда (< 1000) сон аниқ.
  String shown(int g) => g < 1000 ? '$g' : (g / 1000).toStringAsFixed(1);
  final same = shown(actualWeightG) == shown(chargeable);
  final a = same ? '$actualWeightG $gramUnit' : label(actualWeightG);
  final c = same ? '$chargeable $gramUnit' : label(chargeable);
  return '$a · ${byVolumeTemplate.replaceAll('{w}', c)}';
}

Future<bool> showLogisticsPayConfirm(BuildContext context, {required Shipment shipment, LogisticsOrder? order}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => LogisticsPayConfirmDialog(shipment: shipment, order: order),
  );
  return ok == true;
}

class LogisticsPayConfirmDialog extends StatelessWidget {
  const LogisticsPayConfirmDialog({super.key, required this.shipment, this.order});

  final Shipment shipment;
  final LogisticsOrder? order;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final p = shipment.priceSnapshot;
    final route = logisticsRouteLabel(
      shipment.origin ?? order?.origin,
      shipment.destination ?? order?.destination,
    );
    String money(int v) => '${logisticsMoney(v)} ${context.tr('sum')}';
    Widget row(String key, String labelKey, String value, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 2,
                child: Text(context.tr(labelKey), style: TextStyle(fontSize: 13, color: c.ink2)),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: Text(
                  value,
                  key: ValueKey(key),
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: strong ? 16 : 13,
                    fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
                    color: strong ? c.brand : c.ink,
                  ),
                ),
              ),
            ],
          ),
        );
    return AlertDialog(
      key: const ValueKey('logistics-pay-confirm'),
      title: Text(context.tr('logistics_pay_confirm_title')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (route.isNotEmpty) row('pay-route', 'logistics_leg_route', route),
          row(
            'pay-weight',
            'logistics_pay_weight',
            payWeightText(
              shipment.parcel.actualWeightG,
              p,
              byVolumeTemplate: context.tr('logistics_pay_weight_by_volume'),
              gramUnit: context.tr('misc_unit_g'),
              kgUnit: context.tr('kg'),
            ),
          ),
          // Тафсилот фақат сервер муҳри ўзаро мос бўлганда (`customerPrice = basePrice + declaredValueFee`,
          // `core/tariff.js`); мос бўлмаса (эски/бошқа манбали ҳужжат) — фақат жами, нотўғри қатор чиқмасин.
          if (payBreakdownConsistent(p)) ...[
            row('pay-price', 'logistics_pay_delivery_price', money(p.basePrice)),
            if (p.declaredValueFee > 0) row('pay-dv-fee', 'logistics_pay_declared_fee', money(p.declaredValueFee)),
          ],
          const Divider(height: 14),
          row('pay-total', 'logistics_price_total', money(p.customerPrice), strong: true),
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('pay-confirm-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.tr('cancel')),
        ),
        FilledButton(
          key: const ValueKey('pay-confirm-pay'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(context.tr('logistics_pay_confirm_btn')),
        ),
      ],
    );
  }
}

/// Жўнатма тарихи (custody) — оқим state'да бир марта (аудит M10): ота карточка ҳар қайта қурилганда қайта очилмайди.
class _CustodyTimeline extends StatefulWidget {
  const _CustodyTimeline({required this.repository, required this.shipmentId, required this.ownerId, required this.builder});

  final LogisticsRepository repository;
  final String shipmentId;
  final String ownerId;
  final AsyncWidgetBuilder<List<CustodyEvent>> builder;

  @override
  State<_CustodyTimeline> createState() => _CustodyTimelineState();
}

class _CustodyTimelineState extends State<_CustodyTimeline> {
  late Stream<List<CustodyEvent>> _stream = widget.repository.watchCustody(widget.shipmentId, ownerId: widget.ownerId);

  @override
  void didUpdateWidget(covariant _CustodyTimeline old) {
    super.didUpdateWidget(old);
    if (old.shipmentId != widget.shipmentId || old.ownerId != widget.ownerId || old.repository != widget.repository) {
      _stream = widget.repository.watchCustody(widget.shipmentId, ownerId: widget.ownerId);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<CustodyEvent>>(stream: _stream, builder: widget.builder);
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({required this.event});

  final CustodyEvent event;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final damaged = event.conditionFlags.any((f) => f != ConditionFlags.intact);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            event.isDelivery ? Icons.check_circle : Icons.radio_button_checked,
            size: 14,
            color: event.isDelivery ? c.ok : c.brand,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(context.tr(event.l10nKey), style: TextStyle(fontSize: 12, color: c.ink)),
                Text(
                  logisticsDateLabel(event.timestamp),
                  style: TextStyle(fontSize: 11, color: c.ink3),
                ),
                if (damaged)
                  Text(
                    event.conditionFlags.map((f) => context.tr(ConditionFlags.l10nKey(f))).join(', '),
                    style: TextStyle(fontSize: 11, color: c.warn),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// «Қабул қилувчи AVA'да рўйхатдан ўтган бўлса, курьерни кузатиши мумкин» (эга 2026-11-29).
/// Матн рўйхатдан ўтган-ўтмаганига қараб ФАРҚЛАНМАЙДИ (телефон эгаси AVA'дами — ошкор
/// қилинмайди); «AVA'ни юбориш» — мавжуд [shareAvaApp].
class _RecipientTrackHint extends StatelessWidget {
  const _RecipientTrackHint({required this.onShare});

  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Container(
      key: const ValueKey('recipient-track-hint'),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: c.brandSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.brand.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(Icons.share_location_outlined, color: c.brand, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.tr('logistics_recipient_track_hint'),
              style: TextStyle(fontSize: 12, color: c.ink),
            ),
          ),
          TextButton(
            key: const ValueKey('recipient-track-share'),
            onPressed: onShare,
            style: TextButton.styleFrom(foregroundColor: c.brand, visualDensity: VisualDensity.compact),
            child: Text(context.tr('logistics_share_ava'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}