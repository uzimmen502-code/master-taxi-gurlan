import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../models/relative_person.dart';
import '../../../shared/widgets/load_error_view.dart';
import '../data/family_view.dart';
import '../data/family_view_store.dart';
import '../l10n/kinship_l10n.dart';
import '../widgets/family_widgets.dart';
import 'family_person_screen.dart';

/// Шажара — авлодлар рўйхати (макет Generations.dc.html; график дарахт олиб ташланди, эга 12-24). Илдиз: сукут —
/// ота, бўлмаса она, бўлмаса ўзингиз; тепада аждодни танлаш. «N-авлод» ёзуви фақат шу ерда (K2). Ҳар авлодда
/// фарзандлар ота-онаси бўйича гуруҳланади, турмуш ўртоғи ёнида. Placeholder кўрсатилмайди (§22-17).
class FamilyGenerationsScreen extends StatefulWidget {
  const FamilyGenerationsScreen({super.key, required this.store, required this.personal});

  final FamilyViewStore store;
  final Map<String, RelativePerson> Function() personal;

  /// Илдиз бўла оладиган аждодлар (тартиби — танлаш чиплари).
  static const rootCodes = [
    'great_grandfather', 'great_grandmother', 'grandfather', 'grandmother', 'father', 'mother', 'self',
  ];

  @override
  State<FamilyGenerationsScreen> createState() => _FamilyGenerationsScreenState();
}

class _FamilyGenerationsScreenState extends State<FamilyGenerationsScreen> {
  String? _rootId;
  Future<List<FamilyGenRow>>? _future;

  @override
  void initState() {
    super.initState();
    final view = widget.store.view ?? FamilyView.empty;
    _select(_defaultRoot(view));
  }

  String _defaultRoot(FamilyView view) {
    for (final code in ['father', 'mother']) {
      for (final r in view.people) {
        if (r.code == code) return r.id;
      }
    }
    return view.selfId;
  }

  void _select(String id) {
    _rootId = id;
    _future = id.isEmpty ? Future.value(const <FamilyGenRow>[]) : widget.store.generations(id);
  }

  List<FamilyRow> _roots(FamilyView view) {
    final out = <FamilyRow>[];
    for (final code in FamilyGenerationsScreen.rootCodes) {
      for (final r in view.rows) {
        if (r.code == code && r.visible) out.add(r);
      }
    }
    return out;
  }

  void _open(String id) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => FamilyPersonScreen(store: widget.store, personId: id, personal: widget.personal),
      ));

  @override
  Widget build(BuildContext context) {
    final view = widget.store.view ?? FamilyView.empty;
    final roots = _roots(view);
    return Scaffold(
      backgroundColor: AvaLight.bg,
      appBar: familyAppBar(context, context.tr('famn_view_tree')),
      body: FutureBuilder<List<FamilyGenRow>>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) {
            return LoadErrorView(error: snap.error, onRetry: () => setState(() => _select(_rootId ?? '')));
          }
          if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          final gens = [for (final g in snap.data ?? const <FamilyGenRow>[]) if (g.visible) g];
          final byGen = <int, List<FamilyGenRow>>{};
          for (final g in gens) {
            byGen.putIfAbsent(g.gen, () => []).add(g);
          }
          final keys = byGen.keys.toList()..sort();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              if (roots.length > 1) ...[
                Text(context.tr('famn_tree_from'), style: FamilyStyle.secondary),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final r in roots)
                      FamilyChip(
                        key: ValueKey('famn_root_${r.id}'),
                        label: r.isSelf ? context.tr('rel_me') : KinshipL10n.name(context, r),
                        selected: r.id == _rootId,
                        onTap: () => setState(() => _select(r.id)),
                      ),
                  ],
                ),
              ],
              if (gens.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(context.tr('famn_tree_empty'), textAlign: TextAlign.center, style: FamilyStyle.secondary),
                ),
              for (final k in keys) ..._generation(view, k, byGen[k]!, {for (final g in gens) g.id: g}),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _generation(FamilyView view, int gen, List<FamilyGenRow> list, Map<String, FamilyGenRow> all) {
    // Шу авлоддаги «асосий» одамлар (илдиз авлодидан ёки авлод давомчиси) ва турмуш ўртоқлари ёнида.
    final shown = <String>{};
    final families = <String, List<FamilyGenRow>>{};
    // Авлод давомчилари (isDescendant) ота-онаси бўйича; турмуш ўртоқлари уларнинг ёнида ([_personRow]).
    for (final g in list) {
      if (!g.isDescendant) continue;
      final key = gen == 0 ? '' : ([...g.parentIds]..sort()).join('+');
      families.putIfAbsent(key, () => []).add(g);
    }
    final partnerIds = {
      for (final g in list)
        if (g.isDescendant) ...g.pairIds,
    };
    // Жуфти бу авлодда йўқ «иккинчи ота-она» — алоҳида қаторда.
    final loose = [for (final g in list) if (!g.isDescendant && !partnerIds.contains(g.id)) g];
    if (loose.isNotEmpty) families.putIfAbsent('', () => []).addAll(loose);
    String nameOf(String id) {
      final r = view.byId(id) ?? all[id];
      return r == null ? '' : KinshipL10n.name(context, r);
    }

    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
        child: Text(context.tr('famn_generation_n').replaceAll('{n}', '${gen + 1}'),
            key: ValueKey('famn_gen_$gen'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AvaLight.ink)),
      ),
      for (final e in families.entries) ...[
        if (e.key.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
            child: Text(
              context.tr('famn_children_of').replaceAll(
                  '{names}', [for (final id in e.key.split('+')) nameOf(id)].where((s) => s.isNotEmpty).join(context.tr('famn_and_sep'))),
              style: FamilyStyle.secondary,
            ),
          ),
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          decoration: FamilyStyle.card(),
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              for (final g in e.value)
                if (shown.add(g.id)) _personRow(view, g, all, shown),
            ],
          ),
        ),
      ],
    ];
  }

  Widget _personRow(FamilyView view, FamilyGenRow g, Map<String, FamilyGenRow> all, Set<String> shown) {
    final partners = [
      for (final id in g.pairIds)
        if (all[id] case final p? when p.visible && !p.isDescendant) p,
    ];
    for (final p in partners) {
      shown.add(p.id);
    }
    final row = view.byId(g.id);
    final sub = row == null ? KinshipL10n.lifeLine(context, g) : KinshipL10n.subtitle(context, row);
    return InkWell(
      key: ValueKey('famn_gen_person_${g.id}'),
      onTap: () => _open(g.id),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FamilyAvatar(person: g, side: row?.side ?? 'close', size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(g.id == view.selfId ? '${KinshipL10n.name(context, g)} · ${context.tr('rel_me')}' : KinshipL10n.name(context, g),
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: AvaLight.ink)),
                  if (sub.isNotEmpty) Text(sub, style: FamilyStyle.secondary),
                  for (final p in partners)
                    InkWell(
                      key: ValueKey('famn_gen_partner_${p.id}'),
                      onTap: () => _open(p.id),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('+ ${KinshipL10n.name(context, p)}',
                            style: const TextStyle(fontSize: 14, color: AvaLight.brandText)),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
