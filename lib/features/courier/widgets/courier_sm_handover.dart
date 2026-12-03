import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import '../../../models/order_model.dart';

/// AVA Супермаркет топшириш (эга 2026-12-03 «Буюртма коди тасдиқлансин»): курьер харидордан 6 рақамни сўраб киритади;
/// сервер текширади (5 хато → 15 дақиқа қулф). Код талаб қилинмаган эски буюртма — фақат тасдиқ.
class CourierHandoverCodeDialog extends StatefulWidget {
  const CourierHandoverCodeDialog({super.key, required this.codeRequired, required this.onSubmit});

  final bool codeRequired;
  final Future<Object?> Function(String? code) onSubmit;

  @override
  State<CourierHandoverCodeDialog> createState() => _CourierHandoverCodeDialogState();
}

class _CourierHandoverCodeDialogState extends State<CourierHandoverCodeDialog> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  bool get _ready => !widget.codeRequired || RegExp(r'^\d{6}$').hasMatch(_code.text.trim());

  /// Сервер берган 3 тилли матн (`details.messages`) — бўлса шу; акс ҳолда умумий хато.
  String _serverText(BuildContext context, Object e) {
    if (e is FirebaseFunctionsException) {
      final d = e.details;
      if (d is Map && d['messages'] is Map) {
        final m = d['messages'] as Map;
        final t = m[context.contentLang] ?? m['uz_Cyrl'];
        if (t is String && t.isNotEmpty) return t;
      }
    }
    return context.tr('courier_error_generic');
  }

  Future<void> _submit() async {
    if (_busy || !_ready) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(widget.codeRequired ? _code.text.trim() : null);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('[Courier] SM_HANDOVER_FAILED: $e');
      if (mounted) setState(() => _error = _serverText(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey('courier_sm_handover_dialog'),
      title: Text(context.tr('courier_sm_handover_title')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (widget.codeRequired) ...[
          Text(context.tr('courier_sm_code_hint'), style: const TextStyle(fontSize: 15)),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('courier_sm_code_field'),
            controller: _code,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: 6),
            decoration: const InputDecoration(hintText: '••••••', border: OutlineInputBorder(), counterText: ''),
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _submit(),
          ),
        ] else
          Text(context.tr('courier_sm_handover_confirm'), style: const TextStyle(fontSize: 15)),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, key: const ValueKey('courier_sm_code_error'), style: const TextStyle(fontSize: 14, color: Colors.red)),
        ],
      ]),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: Text(context.tr('cancel'))),
        FilledButton(
          key: const ValueKey('courier_sm_code_submit'),
          onPressed: _busy || !_ready ? null : _submit,
          child: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(context.tr('courier_sm_handover_btn')),
        ),
      ],
    );
  }
}

/// Ҳамкор олиш нуқталари (`orders/{id}/private/sm_pickups`, эга 2026-12-03 — харидор кўрмайди): курьер ўз маршрутидаги
/// буюртма учун бир марта ўқийди; ҳар нуқта босилса — шу жойга навигация.
class CourierSmPickups extends StatefulWidget {
  const CourierSmPickups({super.key, required this.orderId, required this.isDone, required this.onNavigate, @visibleForTesting this.loader});

  final String orderId;
  final bool isDone;
  final Future<void> Function(double lat, double lng) onNavigate;
  final Future<List<OrderPickup>> Function(String orderId)? loader;

  @override
  State<CourierSmPickups> createState() => _CourierSmPickupsState();
}

Future<List<OrderPickup>> courierLoadSmPickups(String orderId) async {
  final s = await FirebaseFirestore.instance.collection('orders').doc(orderId).collection('private').doc('sm_pickups').get();
  final raw = (s.data() ?? const {})['pickups'];
  return [if (raw is List) for (final p in raw) if (p is Map) OrderPickup.fromMap(p)];
}

class _CourierSmPickupsState extends State<CourierSmPickups> {
  late final Future<List<OrderPickup>> _f = (widget.loader ?? courierLoadSmPickups)(widget.orderId);

  @override
  Widget build(BuildContext context) {
    final color = widget.isDone ? Colors.grey.shade400 : AppColors.primaryText;
    return FutureBuilder<List<OrderPickup>>(
      future: _f,
      builder: (context, snap) {
        final list = snap.data ?? const <OrderPickup>[];
        if (snap.hasError) debugPrint('[Courier] SM_PICKUPS_LOAD_FAILED: ${snap.error}');
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < list.length; i++) ...[
            const SizedBox(height: 4),
            InkWell(
              key: ValueKey('courier_sm_pickup_$i'),
              borderRadius: BorderRadius.circular(6),
              onTap: list[i].hasCoordinates ? () => widget.onNavigate(list[i].lat!, list[i].lng!) : null,
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.storefront_outlined, size: 15, color: color),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    context.tr('courier_pickup_from').replaceAll('{place}', list[i].text) +
                        (list[i].itemsCount > 0
                            ? ' · ${context.tr('courier_pickup_items').replaceAll('{n}', '${list[i].itemsCount}')}'
                            : ''),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (list[i].hasCoordinates && !widget.isDone) Icon(Icons.near_me_outlined, size: 15, color: color),
              ]),
            ),
          ],
        ]);
      },
    );
  }
}
