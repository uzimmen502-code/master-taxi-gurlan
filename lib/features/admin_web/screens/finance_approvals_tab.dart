import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../utils/finance_approval_result.dart';

/// Moliya — ikkinchi tasdiq navbati (ega 2026-12-07).
///
/// Server: `adminListFinanceApprovals` (finance/superadmin/auditor — ko'rish) va
/// `adminDecideFinanceApproval` (finance/superadmin — tasdiq/rad). Tasdiqlovchi amalni boshlagan
/// xodimdan BOSHQA va hisob egasi EMAS bo'lishi kerak — buni server tekshiradi, panel faqat
/// server xato matnini (`details.messages`) ko'rsatadi.
class FinanceApprovalsTab extends StatefulWidget {
  const FinanceApprovalsTab({super.key, required this.canDecide});

  /// finance / superadmin — tasdiq/rad tugmalari; auditor — faqat ko'radi.
  final bool canDecide;

  @override
  State<FinanceApprovalsTab> createState() => _FinanceApprovalsTabState();
}

/// Server `kind` → panel nomi.
const Map<String, String> kFinanceApprovalKindLabels = {
  'cashExchange': 'Cash Exchange (нақд → ҳамён)',
  'walletToCash': 'Wallet → Cash',
  'creditSupplier': 'Таъминотчи кредити',
  'confirmPayout': 'Пул ечиш аризаси',
  'walletTopUp': 'Telegram: ҳамён тўлдириш',
  'walletWithdraw': 'Telegram: пул ечиш',
  'walletWithdrawPaid': 'Telegram: «тўланди»',
};

class _FinanceApprovalsTabState extends State<FinanceApprovalsTab> {
  String _status = 'pending';
  bool _loading = false;
  String? _error;
  List<Map<String, dynamic>> _items = const [];
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await FirebaseFunctions.instance
          .httpsCallable('adminListFinanceApprovals')
          .call({'status': _status, 'limit': 100});
      final data = Map<String, dynamic>.from(res.data as Map);
      final items = ((data['items'] as List?) ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (!mounted) return;
      setState(() => _items = items);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = financeErrorText(context, e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _decide(Map<String, dynamic> item, {required bool approve}) async {
    final id = '${item['id'] ?? ''}';
    if (id.isEmpty || _busy.contains(id)) return;
    final reason = await _askReason(item, approve: approve);
    if (reason == null || !mounted) return;
    setState(() => _busy.add(id));
    final messenger = ScaffoldMessenger.of(context);
    try {
      await FirebaseFunctions.instance
          .httpsCallable('adminDecideFinanceApproval')
          .call({
        'approvalId': id,
        'approve': approve,
        if (reason.isNotEmpty) 'reason': reason,
      });
      messenger.showSnackBar(SnackBar(
        content: Text(approve ? 'Тасдиқланди ва бажарилди' : 'Рад этилди'),
        backgroundColor: approve ? AvaLight.ok : Colors.grey.shade800,
      ));
      await _load();
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(
        content: Text('Хатолик: ${financeErrorText(context, e)}'),
        backgroundColor: Colors.red,
      ));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<String?> _askReason(Map<String, dynamic> item, {required bool approve}) {
    final ctrl = TextEditingController();
    final amount = (item['amount'] as num?)?.toInt() ?? 0;
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(approve ? 'Тасдиқлаш ва бажариш' : 'Рад этиш'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${kFinanceApprovalKindLabels[item['kind']] ?? item['kind']} · '
                '+${item['target'] ?? ''} · ${formatMoney(amount)}'),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              maxLength: 300,
              decoration: InputDecoration(
                labelText: approve ? 'Изоҳ (ихтиёрий)' : 'Сабаб (ихтиёрий)',
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Бекор')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            style: approve ? null : FilledButton.styleFrom(backgroundColor: Colors.red),
            child: Text(approve ? 'Тасдиқлаш' : 'Рад этиш'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'pending', label: Text('Кутилмоқда')),
                    ButtonSegment(value: 'approved', label: Text('Тасдиқланган')),
                    ButtonSegment(value: 'rejected', label: Text('Рад этилган')),
                  ],
                  selected: {_status},
                  onSelectionChanged: (s) {
                    setState(() => _status = s.first);
                    _load();
                  },
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Янгилаш',
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        if (!widget.canDecide)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Text('Фақат кўриш: тасдиқлаш/рад этиш finance / superadmin учун.',
                style: TextStyle(fontSize: 12, color: Colors.grey)),
          ),
        Expanded(child: _body()),
      ],
    );
  }

  Widget _body() {
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(_error!, style: const TextStyle(color: Colors.red)),
        ),
      );
    }
    if (_items.isEmpty) {
      return const Center(
        child: Text('Сўров йўқ', style: TextStyle(color: Colors.grey)),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: _items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) => _row(_items[i]),
    );
  }

  Widget _row(Map<String, dynamic> a) {
    final id = '${a['id'] ?? ''}';
    final amount = (a['amount'] as num?)?.toInt() ?? 0;
    final threshold = (a['threshold'] as num?)?.toInt();
    final createdMs = (a['createdAtMs'] as num?)?.toInt() ?? 0;
    final created = createdMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(createdMs).toLocal().toString().substring(0, 16)
        : '';
    final busy = _busy.contains(id);
    final reason = '${a['reason'] ?? ''}'.trim();
    final rejectReason = '${a['rejectReason'] ?? ''}'.trim();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4, offset: Offset(0, 2))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(kFinanceApprovalKindLabels[a['kind']] ?? '${a['kind']}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
              Text(formatMoney(amount),
                  style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.primaryText)),
            ],
          ),
          const SizedBox(height: 4),
          Text('Ҳисоб: +${a['target'] ?? ''}', style: const TextStyle(fontSize: 13)),
          Text('Бошлаган: +${a['initiator'] ?? ''} (${a['initiatorRole'] ?? ''})'
              '${created.isNotEmpty ? ' · $created' : ''}',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
          if (threshold != null)
            Text('Чегара: ${threshold > 0 ? formatMoney(threshold) : 'нотўғри созлама — ҳаммаси тасдиқга'}',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
          if (reason.isNotEmpty)
            Text('Сабаб: $reason', style: const TextStyle(fontSize: 12)),
          if ('${a['approvedBy'] ?? ''}'.isNotEmpty)
            Text('Тасдиқлаган: +${a['approvedBy']}', style: const TextStyle(fontSize: 12)),
          if ('${a['rejectedBy'] ?? ''}'.isNotEmpty)
            Text('Рад этган: +${a['rejectedBy']}${rejectReason.isNotEmpty ? ' — $rejectReason' : ''}',
                style: const TextStyle(fontSize: 12)),
          if (widget.canDecide && a['status'] == 'pending') ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: busy ? null : () => _decide(a, approve: true),
                  icon: busy
                      ? const SizedBox(
                          width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.check, size: 18),
                  label: const Text('Тасдиқлаш'),
                ),
                OutlinedButton.icon(
                  onPressed: busy ? null : () => _decide(a, approve: false),
                  icon: const Icon(Icons.close, size: 18),
                  label: const Text('Рад этиш'),
                  style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
