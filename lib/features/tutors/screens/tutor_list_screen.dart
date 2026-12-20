import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/geo_selector.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../assistant/floating/ava_bubble_controller.dart' show AvaBubbleModules, AvaBubbleScope;
import '../../assistant/guide/ava_guide.dart';
import '../data/tutors_repository.dart';
import '../domain/tutor.dart';
import '../tutor_catalog.dart';
import '../widgets/tutor_card_tile.dart';

/// Фан → ўқитувчилар (эга 2026-11-28). Ҳудуд: менинг ҳудудим (туман → вилоят → Республика, онлайн дарс берувчилар
/// бошқа ҳудудлардан ҳам) / бошқа туман / бутун Республика; исм бўйича қидириш; онлайн/офлайн; нарх ёки обуначилар
/// бўйича саралаш. Карточка босилса — Telegram, ҳавола бўлмаса — қисқа маълумот ва телефон.
class TutorListScreen extends StatefulWidget {
  const TutorListScreen({super.key, required this.subject, this.repository, this.openUrl, this.load});

  final String subject;
  final TutorsRepository? repository;

  @visibleForTesting
  final Future<bool> Function(Uri uri)? openUrl;

  /// Тест учун: Firestore ўрнига.
  @visibleForTesting
  final Future<List<TutorCard>> Function(List<String> keys)? load;

  @override
  State<TutorListScreen> createState() => _TutorListScreenState();
}

class _TutorListScreenState extends State<TutorListScreen> {
  late final TutorsRepository _repo = widget.repository ?? TutorsRepository();
  TutorAreaMode _areaMode = TutorAreaMode.mine;
  GeoArea _other = GeoArea.empty;
  TutorModeFilter _mode = TutorModeFilter.all;
  TutorSort _sort = TutorSort.recommended;
  String _query = '';
  late Future<List<TutorCard>> _future = _load();

  GeoArea get _area => _areaMode == TutorAreaMode.other ? _other : GeoContext.active;

  Future<List<TutorCard>> _load() {
    final a = _area;
    final keys = tutorQueryKeys(
      widget.subject,
      districtId: a.districtId,
      regionId: a.regionId,
      republic: _areaMode == TutorAreaMode.republic,
    );
    return widget.load?.call(keys) ?? _repo.fetchCards(keys);
  }

  void _reload() => setState(() {
        _future = _load();
      });

  Future<void> _pickArea(TutorAreaMode mode) async {
    if (mode != TutorAreaMode.other) {
      if (mode == _areaMode) return;
      _areaMode = mode;
      _reload();
      return;
    }
    final area = await Navigator.of(context).push<GeoArea>(MaterialPageRoute(builder: (_) => const GeoAreaPickScreen()));
    if (!mounted || area == null || area.districtId.isEmpty) return;
    _other = area;
    _areaMode = TutorAreaMode.other;
    _reload();
  }

  Future<void> _openUrl(Uri uri) async {
    final ok = await (widget.openUrl?.call(uri) ?? launchUrl(uri, mode: LaunchMode.externalApplication));
    if (!ok && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.tr('tutor_open_failed'))));
    }
  }

  Future<void> _openTelegram(TutorCard t) async {
    unawaited(_repo.track(t.id, 'view'));
    unawaited(_repo.track(t.id, 'tg'));
    await _openUrl(Uri.parse(t.telegram!.url));
  }

  Future<void> _onTap(TutorCard t) async {
    if (t.telegram != null) return _openTelegram(t);
    unawaited(_repo.track(t.id, 'view'));
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => TutorDetailSheet(card: t, repository: _repo, openUrl: _openUrl),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final a = _area;
    return AvaBubbleScope(module: AvaBubbleModules.tutors, child: Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: Text(context.tr(tutorSubjectKey(widget.subject)))),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            key: const ValueKey('tutor_search'),
            onChanged: (v) => setState(() => _query = v),
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: context.tr('tutor_search_hint'),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(AvaRadius.search)),
            ),
          ),
        ),
        AvaGuideSpot(
          id: AvaGuideSpots.ttFilters,
          radius: 12,
          child: SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final m in TutorAreaMode.values)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: ValueKey('tutor_area_${m.name}'),
                    selected: _areaMode == m,
                    label: Text(m == TutorAreaMode.other && _areaMode == m && a.label.isNotEmpty
                        ? a.label
                        : context.tr('tutor_area_${m.name}')),
                    onSelected: (_) => _pickArea(m),
                  ),
                ),
              const SizedBox(width: 6),
              for (final m in TutorModeFilter.values)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: ValueKey('tutor_mode_${m.name}'),
                    selected: _mode == m,
                    label: Text(context.tr('tutor_filter_${m.name}')),
                    onSelected: (_) => setState(() => _mode = m),
                  ),
                ),
            ],
          ),
        ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: Row(children: [
            Icon(Icons.sort_rounded, size: 18, color: c.ink2),
            const SizedBox(width: 6),
            DropdownButton<TutorSort>(
              key: const ValueKey('tutor_sort'),
              value: _sort,
              underline: const SizedBox.shrink(),
              items: [
                for (final s in TutorSort.values)
                  DropdownMenuItem(value: s, child: Text(context.tr('tutor_sort_${s.name}'))),
              ],
              onChanged: (v) => setState(() => _sort = v ?? _sort),
            ),
          ]),
        ),
        Expanded(
          child: FutureBuilder<List<TutorCard>>(
            future: _future,
            builder: (ctx, snap) {
              if (snap.hasError) {
                debugPrint('[Tutors] TUTORS_LOAD_FAILED: ${snap.error}');
                return Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(ctx.tr('tutor_load_error'), key: const ValueKey('tutor_error')),
                    TextButton(onPressed: _reload, child: Text(ctx.tr('home_section_retry'))),
                  ]),
                );
              }
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final list = arrangeTutors(
                snap.data!,
                dayKey: tutorDayKey(DateTime.now()),
                districtId: _areaMode == TutorAreaMode.republic ? GeoContext.active.districtId : a.districtId,
                regionId: _areaMode == TutorAreaMode.republic ? GeoContext.active.regionId : a.regionId,
                query: _query,
                mode: _mode,
                sort: _sort,
              );
              // Йўриқнома (эга 2026-12-20, G2): бўш — «Бутун Республика»; бор — саралаш маслаҳати (ҳар бири бир марта).
              if (list.isEmpty) {
                avaGuideTip(ctx, AvaGuideSections.tutors, AvaGuideTriggers.ttEmpty, actions: {
                  if (_areaMode != TutorAreaMode.republic)
                    AvaGuideActions.republic: () => unawaited(_pickArea(TutorAreaMode.republic)),
                });
              } else {
                avaGuideTip(ctx, AvaGuideSections.tutors, AvaGuideTriggers.ttSort);
              }
              if (list.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Text(ctx.tr('tutor_empty'), key: const ValueKey('tutor_empty'), textAlign: TextAlign.center),
                  ),
                );
              }
              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                itemCount: list.length,
                separatorBuilder: (_, __) => const SizedBox(height: AvaSpace.cardGap),
                itemBuilder: (_, i) {
                  final t = list[i];
                  return TutorCardTile(
                    card: t,
                    onTap: () => _onTap(t),
                    onTelegram: t.telegram == null ? null : () => _openTelegram(t),
                  );
                },
              );
            },
          ),
        ),
      ]),
    ));
  }
}

/// Ҳаволаси йўқ ўқитувчи: қисқа маълумот, «Telegram канали ҳали қўшилмаган», қолдирган бўлса — телефон.
class TutorDetailSheet extends StatefulWidget {
  const TutorDetailSheet({super.key, required this.card, required this.repository, required this.openUrl});

  final TutorCard card;
  final TutorsRepository repository;
  final Future<void> Function(Uri uri) openUrl;

  @override
  State<TutorDetailSheet> createState() => _TutorDetailSheetState();
}

class _TutorDetailSheetState extends State<TutorDetailSheet> {
  late final Future<String> _phone =
      widget.card.hasPhone ? widget.repository.fetchPhone(widget.card.id).catchError((Object _) => '') : Future.value('');

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final t = widget.card;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TutorCardTile(card: t),
          const SizedBox(height: 12),
          Text(context.tr('tutor_no_telegram'), key: const ValueKey('tutor_no_telegram'), style: TextStyle(color: c.ink2)),
          const SizedBox(height: 8),
          FutureBuilder<String>(
            future: _phone,
            builder: (ctx, snap) {
              final phone = snap.data ?? '';
              if (!t.hasPhone) return const SizedBox.shrink();
              if (snap.connectionState != ConnectionState.done) {
                return const Center(child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator()));
              }
              if (phone.isEmpty) return Text(ctx.tr('tutor_phone_login'), style: TextStyle(color: c.ink2));
              return FilledButton.icon(
                key: const ValueKey('tutor_call'),
                onPressed: () {
                  unawaited(widget.repository.track(t.id, 'phone'));
                  widget.openUrl(Uri.parse('tel:+$phone'));
                },
                icon: const Icon(Icons.call_rounded),
                label: Text('+$phone'),
              );
            },
          ),
        ]),
      ),
    );
  }
}
