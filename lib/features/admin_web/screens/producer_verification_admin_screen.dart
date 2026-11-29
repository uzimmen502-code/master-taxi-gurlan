import 'package:flutter/material.dart';

import '../../business_map/domain/business.dart';
import '../../factories/data/factories_repository.dart';

/// «Ишлаб чиқарувчилар» (эга 2026-11-28): «Тасдиқланган ишлаб чиқарувчи» нишони — АВТО/ҚЎЛДА режими
/// (`settings/app.producerVerifyAutoApprove`, `adminSetProducerAutoApprove`), кутаётганлар рўйхати (тасдиқлаш /
/// рад этиш сабаб билан — `adminSetProducerVerification`; ҳаммаси `admin_audit`да) ва «AVA'га таъминотчи бўлишга
/// тайёрман» белгисини қўйган заводлар (фақат кўриш — буюртма мантиғи йўқ).
class ProducerVerificationAdminScreen extends StatefulWidget {
  const ProducerVerificationAdminScreen({super.key, this.repository});

  @visibleForTesting
  final FactoriesRepository? repository;

  @override
  State<ProducerVerificationAdminScreen> createState() => _ProducerVerificationAdminScreenState();
}

class _ProducerVerificationAdminScreenState extends State<ProducerVerificationAdminScreen> {
  late final FactoriesRepository _repo = widget.repository ?? FactoriesRepository();
  late Future<(List<Business>, List<Business>, List<Business>)> _future = _load();
  bool _busy = false;

  /// Бўлим (эга 2026-11-29: «Тасдиқланганлар» таби + «Бекор қилиш»): 0 — кутаётганлар, 1 — тасдиқланганлар, 2 — таъминотчилар.
  int _tab = 0;

  Future<(List<Business>, List<Business>, List<Business>)> _load() async {
    final r = await Future.wait([_repo.fetchPendingVerification(), _repo.fetchAvaSuppliers(), _repo.fetchApproved()]);
    return (r[0], r[1], r[2]);
  }

  /// Сабаб ойнаси: контроллер ойнанинг ЎЗИДА (ёпилиш анимацияси тугагач dispose — аввал «disposed controller» хатоси
  /// бўларди, эга 2026-11-29 тест). `null` — бекор қилинди.
  Future<String?> _askReason({required String title, required String label, required String confirm, String keyPrefix = 'producer'}) =>
      showDialog<String>(
        context: context,
        builder: (_) => _ReasonDialog(title: title, label: label, confirm: confirm, keyPrefix: keyPrefix),
      );

  /// Нишонни бекор қилиш — сабаб шарт (эгага хабар сабаби билан боради; admin_audit).
  Future<void> _revoke(Business b) async {
    final reason = await _askReason(
      title: 'Нишонни бекор қилиш: ${b.name}',
      label: 'Сабаб (камида 3 белги) — эгага юборилади',
      confirm: 'Бекор қилиш',
      keyPrefix: 'producer_revoke',
    );
    if (reason == null) return;
    if (reason.length < 3) {
      _snack('Сабабни ёзинг.');
      return;
    }
    setState(() => _busy = true);
    try {
      await _repo.adminRevokeVerification(b.id, reason: reason);
      _snack('Нишон бекор қилинди: ${b.name}');
      _reload();
    } catch (e) {
      debugPrint('[ProducerAdmin] PRODUCER_REVOKE_FAILED: $e');
      _snack('Сақлаб бўлмади. Қайта уриниб кўринг.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _reload() => setState(() => _future = _load());

  void _snack(String m) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(m)));

  Future<void> _decide(Business b, bool approve) async {
    var reason = '';
    if (!approve) {
      final r = await _askReason(
        title: 'Рад этиш: ${b.name}',
        label: 'Сабаб (камида 3 белги) — эгага юборилади',
        confirm: 'Рад этиш',
        keyPrefix: 'producer_reject',
      );
      if (r == null) return;
      reason = r;
      if (reason.length < 3) {
        _snack('Сабабни ёзинг.');
        return;
      }
    }
    setState(() => _busy = true);
    try {
      await _repo.adminSetVerification(b.id, approve: approve, reason: reason);
      _snack(approve ? 'Тасдиқланди: ${b.name}' : 'Рад этилди: ${b.name}');
      _reload();
    } catch (e) {
      debugPrint('[ProducerAdmin] PRODUCER_VERIFY_FAILED: $e');
      _snack('Сақлаб бўлмади. Қайта уриниб кўринг.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setAuto(bool v) async {
    setState(() => _busy = true);
    try {
      await _repo.adminSetAutoApprove(v);
    } catch (e) {
      debugPrint('[ProducerAdmin] PRODUCER_AUTO_FAILED: $e');
      _snack('Сақлаб бўлмади. Қайта уриниб кўринг.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        StreamBuilder<bool>(
          stream: _repo.watchAutoApprove(),
          builder: (ctx, snap) {
            final auto = snap.data == true;
            return Card(
              child: SwitchListTile(
                key: const ValueKey('producer_auto_switch'),
                value: auto,
                onChanged: _busy || !snap.hasData ? null : _setAuto,
                title: Text(auto ? 'Тасдиқлаш: АВТО' : 'Тасдиқлаш: ҚЎЛДА'),
                subtitle: const Text('АВТО — завод сўраганда нишон дарҳол берилади; ҚЎЛДА — шу ерда тасдиқланади.'),
              ),
            );
          },
        ),
        const SizedBox(height: 12),
        FutureBuilder<(List<Business>, List<Business>, List<Business>)>(
          future: _future,
          builder: (ctx, snap) {
            if (snap.hasError) {
              return Column(children: [
                const Text('Рўйхатни юклаб бўлмади.'),
                TextButton(onPressed: _reload, child: const Text('Қайта уриниш')),
              ]);
            }
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final (pending, suppliers, approved) = snap.data!;
            String sub(Business b) => [b.subtype, b.address, b.ownerId].where((s) => s.isNotEmpty).join(' · ');
            Widget tab(int i, String label) => ChoiceChip(
                  key: ValueKey('producer_tab_$i'),
                  label: Text(label),
                  selected: _tab == i,
                  onSelected: (_) => setState(() => _tab = i),
                );
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: 8, runSpacing: 8, children: [
                tab(0, 'Кутаётганлар (${pending.length})'),
                tab(1, 'Тасдиқланганлар (${approved.length})'),
                tab(2, "AVA'га таъминотчилар (${suppliers.length})"),
              ]),
              const SizedBox(height: 12),
              if (_tab == 0) ...[
                if (pending.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Йўқ')),
                for (final b in pending)
                  Card(
                    key: ValueKey('producer_pending_${b.id}'),
                    child: ListTile(
                      title: Text(b.name),
                      subtitle: Text(sub(b)),
                      trailing: Wrap(spacing: 4, children: [
                        IconButton(
                          key: ValueKey('producer_approve_${b.id}'),
                          tooltip: 'Тасдиқлаш',
                          icon: const Icon(Icons.verified_rounded, color: Colors.green),
                          onPressed: _busy ? null : () => _decide(b, true),
                        ),
                        IconButton(
                          key: ValueKey('producer_reject_${b.id}'),
                          tooltip: 'Рад этиш',
                          icon: const Icon(Icons.block_rounded, color: Colors.red),
                          onPressed: _busy ? null : () => _decide(b, false),
                        ),
                      ]),
                    ),
                  ),
              ],
              if (_tab == 1) ...[
                if (approved.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Йўқ')),
                for (final b in approved)
                  Card(
                    key: ValueKey('producer_approved_${b.id}'),
                    child: ListTile(
                      leading: const Icon(Icons.verified_rounded, color: Colors.green),
                      title: Text(b.name),
                      subtitle: Text(sub(b)),
                      trailing: TextButton(
                        key: ValueKey('producer_revoke_${b.id}'),
                        onPressed: _busy ? null : () => _revoke(b),
                        child: const Text('Бекор қилиш', style: TextStyle(color: Colors.red)),
                      ),
                    ),
                  ),
              ],
              if (_tab == 2) ...[
                if (suppliers.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Йўқ')),
                for (final b in suppliers)
                  Card(
                    key: ValueKey('producer_supplier_${b.id}'),
                    child: ListTile(title: Text(b.name), subtitle: Text(sub(b))),
                  ),
              ],
            ]);
          },
        ),
      ],
    );
  }
}

/// Сабаб киритиш ойнаси (контроллер шу State'да — ёпилиш анимациясидан кейин dispose).
class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.title, required this.label, required this.confirm, required this.keyPrefix});
  final String title;
  final String label;
  final String confirm;
  final String keyPrefix;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _ctl = TextEditingController();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(
          key: ValueKey('${widget.keyPrefix}_reason'),
          controller: _ctl,
          decoration: InputDecoration(labelText: widget.label),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Бекор')),
          TextButton(
            key: ValueKey('${widget.keyPrefix}_confirm'),
            onPressed: () => Navigator.pop(context, _ctl.text.trim()),
            child: Text(widget.confirm),
          ),
        ],
      );
}
