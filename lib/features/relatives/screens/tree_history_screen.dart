import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../models/tree_history_entry.dart';
import '../../../repositories/tree_repository.dart';
import '../../../shared/widgets/load_error_view.dart';
import '../data/family_view.dart';
import '../data/family_view_store.dart';
import '../l10n/kinship_l10n.dart';
import '../widgets/family_errors.dart';
import '../widgets/family_widgets.dart';

/// Шажара тарихи (макет History.dc.html, S1 §11 v2): ким, нима қилди, олдин → кейин (фақат сана/йил — матн майдонлари
/// қийматсиз, PII), «Бекор қилиш» (сервер `undoTreeOperation`; `undoable:false` — тугма йўқ). Модератор йўқ — ҳар бир
/// аъзо кўради ва бекор қила олади (эга 12-24).
class TreeHistoryScreen extends StatefulWidget {
  const TreeHistoryScreen({super.key, required this.store, this.entries});

  final FamilyViewStore store;

  /// Тест учун (бўлмаса [TreeRepository.watchHistory]).
  final Stream<List<TreeHistoryEntry>>? entries;

  @override
  State<TreeHistoryScreen> createState() => _TreeHistoryScreenState();
}

class _TreeHistoryScreenState extends State<TreeHistoryScreen> {
  final _busy = <String>{};
  Stream<List<TreeHistoryEntry>>? _stream;
  String _cid = '';

  Stream<List<TreeHistoryEntry>> _entries(String componentId) {
    if (widget.entries != null) return _stream ??= widget.entries!;
    if (_stream == null || componentId != _cid) {
      _cid = componentId;
      _stream = TreeRepository().watchHistory(componentId);
    }
    return _stream!;
  }

  Future<void> _undo(TreeHistoryEntry e) async {
    final ok = await familyConfirm(context, title: context.tr('famn_undo_q'), confirmLabel: context.tr('famn_undo'));
    if (!ok || !mounted) return;
    setState(() => _busy.add(e.id));
    try {
      await widget.store.api.undoTreeOperation(e.id);
      await widget.store.refresh();
      if (mounted) familySnack(context, context.tr('famn_undone_done'));
    } catch (err) {
      if (!mounted) return;
      setState(() => _busy.remove(e.id));
      await showFamilyError(context, err);
    } finally {
      if (mounted) setState(() => _busy.remove(e.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AvaLight.bg,
      appBar: familyAppBar(context, context.tr('famn_history')),
      body: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) {
          final view = widget.store.view ?? FamilyView.empty;
          if (view.componentId.isEmpty && widget.entries == null) {
            return Center(child: Text(context.tr('famn_history_empty'), style: FamilyStyle.secondary));
          }
          return StreamBuilder<List<TreeHistoryEntry>>(
            stream: _entries(view.componentId),
            builder: (context, snap) {
              if (snap.hasError) return LoadErrorView(error: snap.error, onRetry: () => setState(() => _stream = null));
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final items = [for (final e in snap.data!) if (e.kind != 'undo' && e.type != 'undo') e];
              if (items.isEmpty) {
                return Center(
                  child: Text(context.tr('famn_history_empty'),
                      key: const ValueKey('famn_history_empty'), style: FamilyStyle.secondary),
                );
              }
              return ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, i) => _tile(view, items[i]),
              );
            },
          );
        },
      ),
    );
  }

  String _nameOf(FamilyView view, String id) {
    final r = view.byId(id);
    if (r == null || !r.visible) return '';
    return KinshipL10n.name(context, r);
  }

  /// «Кимдир» — актёр: «Сиз» (ўзингиз), шажарадаги исм, бўлмаса «Оила аъзоси».
  String _actor(FamilyView view, TreeHistoryEntry e) {
    if (e.actorUid == widget.store.uid || (e.actorNodeId.isNotEmpty && e.actorNodeId == view.selfId)) {
      return context.tr('famn_hist_you');
    }
    final n = _nameOf(view, e.actorNodeId);
    return n.isEmpty ? context.tr('famn_hist_member') : n;
  }

  /// Амал номи (kind бўйича; эски ёзувда type).
  String _action(TreeHistoryEntry e) {
    final k = e.kind.isNotEmpty ? e.kind : e.type;
    final key = 'famn_hist_$k';
    final s = context.tr(key);
    return s == key ? context.tr('famn_hist_other') : s;
  }

  /// Тафсилот: «Алишернинг укаси» (relation) ва сана/йил ўзгаришлари «олдин → кейин».
  List<String> _details(FamilyView view, TreeHistoryEntry e) {
    final out = <String>[];
    if (e.relationCode.isNotEmpty) {
      final rel = KinshipL10n.plain(context, e.relationCode).toLowerCase();
      final anchor = e.relationAnchorId;
      if (anchor.isEmpty || anchor == view.selfId) {
        out.add(context.tr('famn_hist_rel_self').replaceAll('{rel}', rel));
      } else {
        final n = _nameOf(view, anchor);
        if (n.isNotEmpty) out.add(context.tr('famn_hist_rel_of').replaceAll('{name}', n).replaceAll('{rel}', rel));
      }
    }
    for (final c in e.changes) {
      if (!const {'birthDate', 'birthYear', 'deathDate', 'deathYear'}.contains(c.field)) continue;
      String fmt(Object? v) {
        if (v == null || '$v'.isEmpty) return '—';
        final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch('$v');
        return m == null ? '$v' : '${m[3]}.${m[2]}.${m[1]}';
      }

      final who = _nameOf(view, c.nodeId);
      final label = context.tr('famn_hist_field_${c.field}');
      out.add('${who.isEmpty ? '' : '$who: '}$label ${fmt(c.before)} → ${fmt(c.after)}');
    }
    return out;
  }

  Widget _tile(FamilyView view, TreeHistoryEntry e) {
    final busy = _busy.contains(e.id);
    final subject = e.changes.isEmpty ? '' : _nameOf(view, e.changes.first.nodeId);
    final details = _details(view, e);
    final when = e.createdAt == null ? '' : KinshipL10n.date(e.createdAt!.toLocal());
    return Container(
      key: ValueKey('famn_hist_${e.id}'),
      decoration: FamilyStyle.card(),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [_actor(view, e), _action(e), if (subject.isNotEmpty) '«$subject»'].join(' · '),
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w500,
              color: e.undone ? AvaLight.ink2 : AvaLight.ink,
              decoration: e.undone ? TextDecoration.lineThrough : null,
            ),
          ),
          for (final d in details) Text(d, style: FamilyStyle.secondary),
          if (when.isNotEmpty) Text(when, style: const TextStyle(fontSize: 12, color: AvaLight.ink3)),
          if (e.undone)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                context.tr(e.undoneBy.isNotEmpty && e.undoneBy == widget.store.uid ? 'famn_hist_undone_you' : 'famn_hist_undone'),
                key: ValueKey('famn_hist_undone_${e.id}'),
                style: const TextStyle(fontSize: 13, color: AvaLight.warn),
              ),
            )
          else if (e.canUndo)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: ValueKey('famn_undo_${e.id}'),
                onPressed: busy ? null : () => _undo(e),
                icon: busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.undo_rounded, size: 18),
                label: Text(context.tr('famn_undo')),
              ),
            ),
        ],
      ),
    );
  }
}
