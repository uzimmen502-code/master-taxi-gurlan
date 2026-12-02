import 'package:cloud_functions/cloud_functions.dart' show FirebaseFunctionsException;
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import 'sm_partner_service.dart';

/// Ҳамкор буюртмалари (эга 2026-12-03, 2-босқич, вариант «а»): ҳамкор ўз маҳсулотларини тайёрлаб «Тайёр» босади;
/// ҳамма ҳамкор тайёр бўлса — буюртма АВТОМАТИК курьерларга чиқади (сервер). Харидор маълумоти кўрсатилмайди.
class SmPartnerOrdersScreen extends StatefulWidget {
  const SmPartnerOrdersScreen({super.key, this.service});

  final SmPartnerService? service;

  @override
  State<SmPartnerOrdersScreen> createState() => _SmPartnerOrdersScreenState();
}

class _SmPartnerOrdersScreenState extends State<SmPartnerOrdersScreen> {
  late final SmPartnerService _svc = widget.service ?? SmPartnerService();
  List<SmPartnerOrder> _orders = const [];
  bool _loading = true;
  String? _busyId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _orders.isEmpty;
      _error = null;
    });
    try {
      final r = await _svc.myOrders();
      if (mounted) setState(() => _orders = r.orders);
    } catch (e) {
      if (mounted) setState(() => _error = _err(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _err(Object e) {
    if (e is FirebaseFunctionsException && e.details is Map) {
      final m = (e.details as Map)['messages'];
      if (m is Map && m[context.contentLang] != null) return '${m[context.contentLang]}';
    }
    return context.tr('smpo_err');
  }

  Future<void> _markReady(SmPartnerOrder o) async {
    // Тортиладиган маҳсулот (эга 2026-12-03): «Тайёр» олдидан ҳақиқий вазн; фарқ пули харидорга сервер орқали қайтади.
    final toWeigh = o.toWeigh;
    final Map<String, num>? weights = toWeigh.isEmpty
        ? const {}
        : await showDialog<Map<String, num>>(context: context, builder: (_) => _WeighDialog(order: o, lines: toWeigh));
    if (weights == null || !mounted) return;
    if (toWeigh.isEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(context.tr('smpo_confirm_title').replaceAll('{no}', o.no)),
          content: Text(context.tr('smpo_confirm_body')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(context.tr('cancel'))),
            FilledButton(key: const ValueKey('smpo_confirm_ok'), onPressed: () => Navigator.pop(ctx, true), child: Text(context.tr('smpo_ready_btn'))),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _busyId = o.orderId);
    try {
      final r = await _svc.markReady(o.orderId, weights: weights);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(context.tr(r.status == 'ready' ? 'smpo_done_courier' : (r.allReady ? 'smpo_done_dispatcher' : 'smpo_done_wait'))),
      ));
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_err(e))));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  /// Етишмовчилик (эга 2026-12-03): мавжуд миқдор → харидорга танлов (камайтириш/олиб ташлаш).
  Future<void> _shortage(SmPartnerOrder o, SmPartnerOrderLine l) async {
    final ctl = TextEditingController(text: '0');
    final qty = await showDialog<num>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.tr('smpo_shortage_title').replaceAll('{name}', l.name)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(context.tr('smpo_shortage_hint').replaceAll('{qty}', _qty(l.qty ?? 0)).replaceAll('{unit}', l.unit),
              style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('smpo_shortage_qty'),
            controller: ctl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: context.tr('smpo_shortage_available'), suffixText: l.unit, isDense: true, border: const OutlineInputBorder()),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(context.tr('cancel'))),
          FilledButton(
            key: const ValueKey('smpo_shortage_send'),
            onPressed: () {
              final v = num.tryParse(ctl.text.trim().replaceAll(',', '.'));
              if (v == null || v < 0 || (l.qty != null && v >= l.qty!)) return;
              Navigator.pop(ctx, v);
            },
            child: Text(context.tr('smpo_shortage_send')),
          ),
        ],
      ),
    );
    if (qty == null || !mounted) return;
    setState(() => _busyId = o.orderId);
    try {
      await _svc.reportShortage(o.orderId, l.productId, qty);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('smpo_shortage_sent'))));
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_err(e))));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  String _date(DateTime? d) {
    if (d == null) return '';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(d.day)}.${two(d.month)} ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final pending = _orders.where((o) => o.canMarkReady).toList();
    final rest = _orders.where((o) => !o.canMarkReady).toList();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('smpo_title'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
                children: [
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(_error!, key: const ValueKey('smpo_error'), style: TextStyle(color: AppColors.error)),
                    ),
                  if (_orders.isEmpty && _error == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 80),
                      child: Text(context.tr('smpo_empty'), key: const ValueKey('smpo_empty'), textAlign: TextAlign.center),
                    ),
                  if (pending.isNotEmpty) _section(context.tr('smpo_section_prepare').replaceAll('{n}', '${pending.length}')),
                  for (final o in pending) _card(o),
                  if (rest.isNotEmpty) _section(context.tr('smpo_section_other')),
                  for (final o in rest) _card(o),
                ],
              ),
            ),
    );
  }

  Widget _section(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 10, 2, 6),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
      );

  Widget _card(SmPartnerOrder o) {
    final busy = _busyId == o.orderId;
    final color = switch (o.stateKey) {
      'smpo_state_prepare' => Colors.orange.shade800,
      'smpo_state_cancelled' => AppColors.error,
      'smpo_state_delivered' => Colors.green.shade700,
      _ => Colors.blueGrey.shade700,
    };
    return Card(
      key: ValueKey('smpo_order_${o.orderId}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text('№${o.no} · ${_date(o.createdAt)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
              child: Text(context.tr(o.stateKey), style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700)),
            ),
          ]),
          const SizedBox(height: 6),
          for (final l in o.lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(
                      '• ${l.name}${l.qty != null ? ' — ${_qty(l.qty!)} ${l.unit}' : ''}',
                      style: TextStyle(
                        fontSize: 13,
                        decoration: l.removed ? TextDecoration.lineThrough : null,
                        color: l.removed ? Colors.grey : null,
                      ),
                    ),
                    if (l.actualQty != null)
                      Text(context.tr('smpo_weighed').replaceAll('{qty}', _qty(l.actualQty!)).replaceAll('{unit}', l.unit),
                          style: TextStyle(fontSize: 11.5, color: Colors.green.shade700)),
                    if (l.shortage != null && !l.removed)
                      Text(context.tr(l.shortage == 'pending' ? 'smpo_shortage_pending' : 'smpo_shortage_resolved'),
                          key: ValueKey('smpo_shortage_state_${o.orderId}_${l.productId}'),
                          style: TextStyle(fontSize: 11.5, color: l.shortage == 'pending' ? Colors.orange.shade800 : Colors.blueGrey)),
                  ]),
                ),
                // Етишмовчилик (эга 2026-12-03): фақат «Тайёр»гача ва ҳали белгиланмаган қаторга.
                if (o.canMarkReady && !l.removed && l.shortage == null && l.actualQty == null)
                  TextButton(
                    key: ValueKey('smpo_shortage_${o.orderId}_${l.productId}'),
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: const Size(0, 28), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                    onPressed: busy ? null : () => _shortage(o, l),
                    child: Text(context.tr('smpo_shortage_btn'), style: TextStyle(fontSize: 12, color: Colors.orange.shade800)),
                  ),
              ]),
            ),
          if (o.partsTotal > 1)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                context.tr('smpo_parts').replaceAll('{ready}', '${o.partsReady}').replaceAll('{total}', '${o.partsTotal}'),
                style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
              ),
            ),
          if (o.canMarkReady) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: ValueKey('smpo_ready_${o.orderId}'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                // Етишмовчилик жавоби кутилса — «Тайёр» вақтинча йўқ (сервер ҳам рад этади).
                onPressed: busy || o.shortagePending ? null : () => _markReady(o),
                icon: busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.check_circle_outline, size: 18),
                label: Text(context.tr('smpo_ready_btn')),
              ),
            ),
          ],
          if (o.ready && o.status == 'accepted')
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(context.tr(o.weighPending ? 'smpo_wait_weigh' : (o.allReady ? 'smpo_wait_dispatcher' : 'smpo_wait_others')),
                  style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade700)),
            ),
        ]),
      ),
    );
  }

  String _qty(num q) => smQtyText(q);
}

String smQtyText(num q) => q == q.roundToDouble() ? '${q.toInt()}' : '$q'.replaceAll('.', ',');

/// Тортиладиган маҳсулотлар ҳақиқий вазни (эга 2026-12-03): буюртма миқдори билан тўлдирилган, энг кўпи — сервер чегараси.
class _WeighDialog extends StatefulWidget {
  const _WeighDialog({required this.order, required this.lines});

  final SmPartnerOrder order;
  final List<SmPartnerOrderLine> lines;

  @override
  State<_WeighDialog> createState() => _WeighDialogState();
}

class _WeighDialogState extends State<_WeighDialog> {
  late final Map<String, TextEditingController> _c = {
    for (final l in widget.lines) l.productId: TextEditingController(text: l.qty == null ? '' : smQtyText(l.qty!)),
  };
  final Set<String> _bad = {};

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final out = <String, num>{};
    final bad = <String>{};
    for (final l in widget.lines) {
      final v = smParseWeight(_c[l.productId]!.text, max: l.maxQty);
      if (v == null) {
        bad.add(l.productId);
      } else {
        out[l.productId] = v;
      }
    }
    setState(() => _bad
      ..clear()
      ..addAll(bad));
    if (bad.isEmpty) Navigator.pop(context, out);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(context.tr('smpo_weigh_title')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final l in widget.lines) ...[
              Text(l.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
              const SizedBox(height: 4),
              TextField(
                key: ValueKey('smpo_weigh_${l.productId}'),
                controller: _c[l.productId],
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  isDense: true,
                  border: const OutlineInputBorder(),
                  suffixText: l.unit,
                  helperText: context
                      .tr('smpo_weigh_hint')
                      .replaceAll('{qty}', smQtyText(l.qty ?? 0))
                      .replaceAll('{max}', smQtyText(l.maxQty ?? l.qty ?? 0))
                      .replaceAll('{unit}', l.unit),
                  helperMaxLines: 3,
                  errorText: _bad.contains(l.productId) ? context.tr('smpo_weigh_err') : null,
                ),
              ),
              const SizedBox(height: 10),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('cancel'))),
          FilledButton(key: const ValueKey('smpo_weigh_ok'), onPressed: _submit, child: Text(context.tr('smpo_ready_btn'))),
        ],
      );
}
