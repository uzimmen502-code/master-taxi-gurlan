import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../assistant/guide/ava_guide.dart';
import '../data/tutors_repository.dart';
import '../domain/tutor.dart';
import '../widgets/tutor_card_tile.dart';
import 'tutor_form_screen.dart';

/// Ўқитувчи кабинети (эга 2026-11-28): карточкам қандай кўринади, ҳолати, статистика (кўришлар, Telegram'га
/// ўтишлар, қўнғироқлар), «Маълумотларни таҳрирлаш». Профил бўлмаса — тавсия ва рўйхатдан ўтиш.
/// Тўлов бўлими бу ерда ЙЎҚ: эга шартига кўра у бепул давр тугашига 5 кун қолганда пайдо бўлади (кейинги босқич).
class TutorCabinetScreen extends StatefulWidget {
  const TutorCabinetScreen({super.key, required this.phone, this.repository});

  final String phone;
  final TutorsRepository? repository;

  @override
  State<TutorCabinetScreen> createState() => _TutorCabinetScreenState();
}

class _TutorCabinetScreenState extends State<TutorCabinetScreen> {
  late final TutorsRepository _repo = widget.repository ?? TutorsRepository();
  late Future<(TutorProfile?, TutorStats)> _future = _load();

  Future<(TutorProfile?, TutorStats)> _load() async {
    final p = await _repo.fetchMine(widget.phone);
    final s = p == null ? const TutorStats() : await _repo.fetchMyStats(widget.phone).catchError((Object _) => const TutorStats());
    return (p, s);
  }

  Future<void> _edit(TutorProfile? p) async {
    final route = MaterialPageRoute<bool>(builder: (_) => TutorFormScreen(phone: widget.phone, initial: p));
    // Йўриқнома (эга 2026-12-20, G2): шаклда — Telegram канали ҳаволаси маслаҳати (бир марта).
    avaGuideTip(context, AvaGuideSections.tutors, AvaGuideTriggers.ttForm, route: route);
    final saved = await Navigator.of(context).push<bool>(route);
    if (saved == true && mounted) {
      setState(() {
        _future = _load();
      });
    }
  }

  bool _busy = false;

  void _snack(String key, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(context.tr(key)), backgroundColor: error ? Colors.red.shade700 : null),
    );
  }

  /// Карточкани яшириш / қайта кўрсатиш (эга 2026-12-03, `tutorSetMyProfileState`). Маълумот ва статистика қолади.
  Future<void> _setVisible(bool visible) async {
    setState(() => _busy = true);
    try {
      await _repo.setMyVisibility(visible: visible);
      _snack(visible ? 'tutor_shown_done' : 'tutor_hidden_done');
      if (mounted) setState(() => _future = _load());
    } catch (e) {
      debugPrint('[TutorCabinet] TUTOR_VISIBILITY_FAILED: $e');
      _snack('tutor_action_failed', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Профилни ўчириш (эга 2026-12-03, `tutorDeleteMyProfile`, юмшоқ): тасдиқ ойнаси — бўлимдан йўқолади.
  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('tutor_delete_title')),
        content: Text(ctx.tr('tutor_delete_body')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
          TextButton(
            key: const ValueKey('tutor_delete_confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.tr('delete'), style: TextStyle(color: ctx.ava.danger)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _repo.deleteMine();
      _snack('tutor_deleted_done');
      if (mounted) setState(() => _future = _load());
    } catch (e) {
      debugPrint('[TutorCabinet] TUTOR_DELETE_FAILED: $e');
      _snack('tutor_action_failed', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _stat(String label, int n, IconData icon) {
    final c = context.ava;
    return Expanded(
      child: Column(children: [
        Icon(icon, color: c.ink2),
        const SizedBox(height: 2),
        Text('$n', style: AvaText.homeCardTitle.copyWith(color: c.ink)),
        Text(label, textAlign: TextAlign.center, style: TextStyle(color: c.ink2, fontSize: 12)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: Text(context.tr('tutor_cabinet_title'))),
      body: FutureBuilder<(TutorProfile?, TutorStats)>(
        future: _future,
        builder: (ctx, snap) {
          if (snap.hasError) {
            debugPrint('[TutorCabinet] TUTOR_CABINET_LOAD_FAILED: ${snap.error}');
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(ctx.tr('tutor_load_error')),
                TextButton(
                  onPressed: () => setState(() {
                    _future = _load();
                  }),
                  child: Text(ctx.tr('home_section_retry')),
                ),
              ]),
            );
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final (p, stats) = snap.data!;
          if (p == null) {
            return ListView(padding: const EdgeInsets.all(20), children: [
              Icon(Icons.co_present_rounded, size: 56, color: c.brand),
              const SizedBox(height: 12),
              Text(ctx.tr('tutor_join_title'), textAlign: TextAlign.center, style: AvaText.homeCardTitle.copyWith(color: c.ink)),
              const SizedBox(height: 8),
              Text(ctx.tr('tutor_join_body'), textAlign: TextAlign.center, style: TextStyle(color: c.ink2)),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(12)),
                child: Text(ctx.tr('tutor_telegram_advice')),
              ),
              const SizedBox(height: 20),
              SizedBox(
                height: 50,
                child: FilledButton(
                  key: const ValueKey('tutor_cabinet_register'),
                  onPressed: () => _edit(null),
                  child: Text(ctx.tr('tutor_join_cta')),
                ),
              ),
            ]);
          }
          final visible = p.listed && !p.adminHidden && !p.ownerHidden;
          final statusKey = visible
              ? 'tutor_status_visible'
              : (p.ownerHidden && !p.adminHidden ? 'tutor_status_owner_hidden' : 'tutor_status_hidden');
          return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
            Container(
              key: const ValueKey('tutor_cabinet_status'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: visible ? c.okSoft : c.warnSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(children: [
                Icon(visible ? Icons.visibility_rounded : Icons.visibility_off_rounded, color: visible ? c.ok : c.warn),
                const SizedBox(width: 8),
                Expanded(child: Text(ctx.tr(statusKey))),
              ]),
            ),
            const SizedBox(height: 12),
            Text(ctx.tr('tutor_cabinet_preview'), style: TextStyle(color: c.ink2)),
            const SizedBox(height: 6),
            TutorCardTile(card: p.card),
            if (p.card.telegram?.kind == 'public' && p.card.subscribers == null) ...[
              const SizedBox(height: 6),
              Text(ctx.tr('tutor_subs_pending_hint'), style: TextStyle(color: c.ink2, fontSize: 12)),
            ],
            const SizedBox(height: 16),
            Text(ctx.tr('tutor_stats_title'), style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Row(children: [
              _stat(ctx.tr('tutor_stats_views'), stats.views, Icons.visibility_outlined),
              _stat(ctx.tr('tutor_stats_tg'), stats.tgClicks, Icons.send_outlined),
              _stat(ctx.tr('tutor_stats_phone'), stats.phoneClicks, Icons.call_outlined),
            ]),
            const SizedBox(height: 20),
            SizedBox(
              height: 50,
              child: FilledButton.icon(
                key: const ValueKey('tutor_cabinet_edit'),
                onPressed: () => _edit(p),
                icon: const Icon(Icons.edit_rounded),
                label: Text(ctx.tr('tutor_edit')),
              ),
            ),
            const SizedBox(height: 12),
            // Эга ўзи яширади / қайта кўрсатади ва ўчиради (эга 2026-12-03). Админ яширгани эга тугмаси билан очилмайди.
            OutlinedButton.icon(
              key: const ValueKey('tutor_cabinet_visibility'),
              onPressed: _busy ? null : () => _setVisible(p.ownerHidden),
              icon: Icon(p.ownerHidden ? Icons.visibility_rounded : Icons.visibility_off_rounded),
              label: Text(ctx.tr(p.ownerHidden ? 'tutor_show_card' : 'tutor_hide_card')),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              key: const ValueKey('tutor_cabinet_delete'),
              onPressed: _busy ? null : _delete,
              icon: Icon(Icons.delete_outline_rounded, color: c.danger),
              label: Text(ctx.tr('tutor_delete_profile'), style: TextStyle(color: c.danger)),
            ),
          ]);
        },
      ),
    );
  }
}
