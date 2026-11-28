import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../tutors/data/tutors_repository.dart';

/// Админ «Репетиторлар» (эга 2026-11-28): ўқитувчи карточкаларини ФАҚАТ АВА хизмат ҳақи тўловига қараб
/// фаоллаштириш ёки вақтинча яшириш (`adminTutorSetState`, admin_audit). Исм, сурат, фан, марказ, ҳудуд, нарх,
/// телефон, Telegram'ни ўзгартириш, ўчириш, тартиблаш ва фанлар рўйхатини таҳрирлаш — ЙЎҚ (интерфейсда ҳам,
/// серверда ҳам: rules client write = false, callable фақат ҳолатни ўзгартиради).
class TutorsAdminScreen extends StatefulWidget {
  const TutorsAdminScreen({super.key, this.repository});

  final TutorsRepository? repository;

  @override
  State<TutorsAdminScreen> createState() => _TutorsAdminScreenState();
}

class _TutorsAdminScreenState extends State<TutorsAdminScreen> {
  late final TutorsRepository _repo = widget.repository ?? TutorsRepository();
  late Future<List<({String id, Map<String, dynamic> data})>> _future = _repo.adminList();
  String _filter = 'all';
  final Set<String> _busy = {};

  String _date(Object? v) {
    if (v is! Timestamp) return '—';
    final d = v.toDate().toLocal();
    return '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
  }

  Future<void> _setState(String id, bool active) async {
    String reason = '';
    if (!active) {
      final ctrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Карточкани вақтинча яшириш'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Сабаб (масалан: хизмат ҳақи тўланмаган)'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Бекор')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Яшириш')),
          ],
        ),
      );
      reason = ctrl.text.trim();
      ctrl.dispose();
      if (ok != true) return;
      if (reason.length < 3) {
        _snack('Сабабни ёзинг');
        return;
      }
    }
    setState(() => _busy.add(id));
    try {
      await _repo.adminSetState(id, active: active, reason: reason);
      if (!mounted) return;
      _snack(active ? 'Карточка фаоллаштирилди' : 'Карточка вақтинча яширилди');
      setState(() {
        _future = _repo.adminList();
      });
    } catch (e) {
      debugPrint('[TutorsAdmin] TUTOR_STATE_FAILED: $e');
      _snack('Бажариб бўлмади. Қайта уриниб кўринг.');
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  void _snack(String m) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(m)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Репетиторлар'),
        actions: [
          IconButton(
            tooltip: 'Янгилаш',
            icon: const Icon(Icons.refresh),
            onPressed: () => setState(() {
              _future = _repo.adminList();
            }),
          ),
        ],
      ),
      body: Column(children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            'Админ фақат хизмат ҳақи тўловига қараб карточкани фаоллаштиради ёки вақтинча яширади. '
            'Ўқитувчи маълумотини ўзгартириш, ўчириш ва тартиблаш мумкин эмас.',
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'all', label: Text('Барчаси')),
              ButtonSegment(value: 'active', label: Text('Кўринади')),
              ButtonSegment(value: 'hidden', label: Text('Яширилган')),
            ],
            selected: {_filter},
            onSelectionChanged: (v) => setState(() => _filter = v.first),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<({String id, Map<String, dynamic> data})>>(
            future: _future,
            builder: (ctx, snap) {
              if (snap.hasError) return Center(child: Text('Юклаб бўлмади: ${snap.error}'));
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final rows = [
                for (final r in snap.data!)
                  if (_filter == 'all' ||
                      (_filter == 'hidden') == (r.data['adminState'] == 'hidden'))
                    r,
              ];
              if (rows.isEmpty) return const Center(child: Text('Ўқитувчилар йўқ'));
              return ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: rows.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  final r = rows[i];
                  final d = r.data;
                  final hidden = d['adminState'] == 'hidden';
                  final subjects = (d['subjects'] is List ? d['subjects'] as List : const []).join(', ');
                  final paid = d['paidUntil'] is Timestamp ? ' · тўланган: ${_date(d['paidUntil'])} гача' : '';
                  return ListTile(
                    key: ValueKey('tutor_admin_${r.id}'),
                    leading: Icon(hidden ? Icons.visibility_off : Icons.visibility, color: hidden ? Colors.orange : Colors.green),
                    title: Text('${d['fullName'] ?? ''}  ·  ***${r.id.substring(r.id.length - 4)}'),
                    subtitle: Text(
                      '$subjects · ${d['districtId'] ?? ''}\n'
                      'Очилган: ${_date(d['activatedAt'])} · бепул: ${d['freeEndsOn'] ?? '—'} гача$paid',
                    ),
                    isThreeLine: true,
                    trailing: _busy.contains(r.id)
                        ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                        : hidden
                            ? FilledButton(onPressed: () => _setState(r.id, true), child: const Text('Фаоллаштириш'))
                            : OutlinedButton(onPressed: () => _setState(r.id, false), child: const Text('Яшириш')),
                  );
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}
