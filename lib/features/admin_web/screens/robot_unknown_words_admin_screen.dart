import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../ops_report/ops_cost_report_admin_section.dart' show UzCyrlAppLocalizationsDelegate;
import '../services/admin_callable.dart';
import '../services/admin_robot_words_service.dart';

// Админ — «Робот: топилмаган сўзлар» (эга 2026-12-23, «AVA ёрдамчиси»): фойдаланувчилар ёзган, луғатда йўқ сўзлар
// (фақат сўзнинг ўзи — ким ёзгани сақланмайди), неча марта ва охирги марта. «Кўриб чиқилди» — сервер белгилайди
// (аудит логи серверда). Луғатга қўшиш — эга қарори билан алоҳида иш.

/// Админ панел бўлими: AppLocalizations уланмаган админда матнлар uz_Cyrl ([AvaAiAdminSection] каби).
class RobotUnknownWordsAdminSection extends StatelessWidget {
  const RobotUnknownWordsAdminSection({super.key, this.service});

  final AdminRobotWordsService? service;

  @override
  Widget build(BuildContext context) => Localizations.override(
        context: context,
        delegates: const [UzCyrlAppLocalizationsDelegate()],
        child: RobotUnknownWordsAdminScreen(service: service),
      );
}

class RobotUnknownWordsAdminScreen extends StatefulWidget {
  const RobotUnknownWordsAdminScreen({super.key, this.service});

  /// Тестда фейк callable билан; сукут — `FirebaseFunctions.instance` (us-central1).
  final AdminRobotWordsService? service;

  @override
  State<RobotUnknownWordsAdminScreen> createState() => _RobotUnknownWordsAdminScreenState();
}

class _RobotUnknownWordsAdminScreenState extends State<RobotUnknownWordsAdminScreen> {
  late final AdminRobotWordsService _svc = widget.service ?? AdminRobotWordsService();
  List<RobotUnknownWord>? _items;
  String? _error;
  bool _loading = false;
  final _dismissing = <String>{};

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
      final items = await _svc.list(limit: 100);
      if (!mounted) return;
      setState(() => _items = items);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = adminErrorText(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _dismiss(RobotUnknownWord w) async {
    if (!_dismissing.add(w.id)) return;
    setState(() {});
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failed = context.tr('robot_admin_dismiss_failed');
    try {
      await _svc.dismiss(w.id);
      if (!mounted) return;
      setState(() => _items = [for (final x in _items ?? const <RobotUnknownWord>[]) if (x.id != w.id) x]);
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text('$failed ${adminErrorText(e)}')));
    } finally {
      _dismissing.remove(w.id);
      if (mounted) setState(() {});
    }
  }

  String _date(DateTime? d) {
    if (d == null) return '—';
    final l = d.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(l.day)}.${two(l.month)}.${l.year} ${two(l.hour)}:${two(l.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final Widget body;
    if (_error != null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(context.tr('robot_admin_load_failed').replaceAll('{code}', _error!),
              key: const ValueKey('robot_admin_error'), textAlign: TextAlign.center),
          TextButton(onPressed: _load, child: Text(context.tr('robot_admin_reload'))),
        ]),
      );
    } else if (items == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (items.isEmpty) {
      body = Center(child: Text(context.tr('robot_admin_empty'), key: const ValueKey('robot_admin_empty')));
    } else {
      body = ListView.separated(
        key: const ValueKey('robot_admin_list'),
        padding: const EdgeInsets.all(16),
        itemCount: items.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (context, i) {
          final w = items[i];
          final busy = _dismissing.contains(w.id);
          return ListTile(
            key: ValueKey('robot_admin_word_${w.id}'),
            title: Text(w.word, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              '${context.tr('robot_admin_count').replaceAll('{count}', '${w.count}')} · '
              '${context.tr('robot_admin_last').replaceAll('{date}', _date(w.lastAt))}',
            ),
            trailing: OutlinedButton(
              key: ValueKey('robot_admin_dismiss_${w.id}'),
              onPressed: busy ? null : () => _dismiss(w),
              child: Text(context.tr('robot_admin_dismiss')),
            ),
          );
        },
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('robot_admin_title')),
        actions: [
          IconButton(
            key: const ValueKey('robot_admin_reload'),
            tooltip: context.tr('robot_admin_reload'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: body,
    );
  }
}
