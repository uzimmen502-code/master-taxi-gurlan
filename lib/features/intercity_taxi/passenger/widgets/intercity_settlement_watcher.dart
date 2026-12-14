import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../intercity_colors.dart';

import '../../../../core/l10n/l10n_extension.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../services/settlement_service.dart';

/// Intercity yo'lovchi — booking doc'dagi pending settlement'ni kuzatadi.
class IntercitySettlementWatcher extends StatefulWidget {
  const IntercitySettlementWatcher({
    super.key,
    required this.bookingId,
    this.watchBooking,
  });

  final String bookingId;

  /// Тест учун: брон ҳужжати оқими (`null` — ҳужжат йўқ). Бўлмаса — `intercity_bookings/{id}`.
  final Stream<Map<String, dynamic>?> Function(String bookingId)? watchBooking;

  @override
  State<IntercitySettlementWatcher> createState() =>
      _IntercitySettlementWatcherState();
}

class _IntercitySettlementWatcherState extends State<IntercitySettlementWatcher> {
  String? _handledSettlementId;

  /// Оқим state'да (тезлик аудити 2-тўлқин, эга 2026-12-15): аввал build() ичида яратиларди — ота экран
  /// (йўловчилар панели) ҳар янгиланганда listener узилиб қайта уланарди. Фақат [bookingId] ўзгарса янгиланади.
  Stream<Map<String, dynamic>?>? _booking;

  Stream<Map<String, dynamic>?>? _watch(String bookingId) {
    if (bookingId.isEmpty) return null;
    final custom = widget.watchBooking;
    if (custom != null) return custom(bookingId);
    return FirebaseFirestore.instance
        .collection('intercity_bookings')
        .doc(bookingId)
        .snapshots()
        .map((s) => s.exists ? (s.data() ?? <String, dynamic>{}) : null);
  }

  @override
  void initState() {
    super.initState();
    _booking = _watch(widget.bookingId);
  }

  @override
  void didUpdateWidget(covariant IntercitySettlementWatcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bookingId != widget.bookingId) _booking = _watch(widget.bookingId);
  }

  @override
  Widget build(BuildContext context) {
    final booking = _booking;
    if (booking == null) return const SizedBox.shrink();
    return StreamBuilder<Map<String, dynamic>?>(
      stream: booking,
      builder: (context, snap) {
        // Ҳужжат йўқ (`null`) ёки ҳали келмаган.
        final data = snap.data;
        if (data == null) return const SizedBox.shrink();
        final settlementId = (data['settlementId'] ?? '').toString();
        final settlementState = (data['settlementState'] ?? '').toString();
        final settlementAmount =
            ((data['settlementAmount'] as num?) ?? 0).toInt();
        if (settlementState == 'pending' &&
            settlementId.isNotEmpty &&
            settlementAmount > 0 &&
            settlementId != _handledSettlementId) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _showSettlementDialog(settlementId, settlementAmount);
          });
        }
        return const SizedBox.shrink();
      },
    );
  }

  Future<void> _showSettlementDialog(String settlementId, int amount) async {
    if (!mounted || _handledSettlementId == settlementId) return;
    _handledSettlementId = settlementId;
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(ctx.tr('ic_ux_settle_title')),
        content: Text(
          ctx
              .tr('ic_ux_settle_body')
              .replaceAll('{amount}', formatMoney(amount)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: Text(ctx.tr('ic_ux_settle_cash')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, 'confirm'),
            child: Text(ctx.tr('ic_ux_settle_confirm')),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    try {
      if (choice == 'confirm') {
        await SettlementService.confirmSettlement(settlementId: settlementId);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
            context
                .tr('ic_ux_settle_added')
                .replaceAll('{amount}', formatMoney(amount)),
            style: const TextStyle(color: Colors.white),
          ),
          backgroundColor: IntercityColors.success,
        ));
      } else {
        await SettlementService.cancelSettlement(
          settlementId: settlementId,
          reason: 'passenger_wants_cash',
        );
      }
    } catch (e) {
      // Ички сабаб фақат логда; фойдаланувчига тушунарли хабар (CLAUDE.md §25).
      debugPrint('intercity settlement failed: $e');
      if (!mounted) return;
      _handledSettlementId = null;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
          context.tr('ic_ux_action_failed'),
          style: const TextStyle(color: Colors.white),
        ),
        backgroundColor: IntercityColors.danger,
      ));
    }
  }
}
