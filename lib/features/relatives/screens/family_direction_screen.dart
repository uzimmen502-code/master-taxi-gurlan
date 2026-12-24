import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../models/relative_person.dart';
import '../data/family_view.dart';
import '../data/family_view_store.dart';
import '../l10n/kinship_l10n.dart';
import '../widgets/family_widgets.dart';
import 'family_person_screen.dart';

/// Йўналиш экрани (макет Direction.dc.html): «Ҳаммаси · N» + гуруҳ чиплари (бўш гуруҳ чипи ЙЎҚ, §22б), гуруҳ
/// сарлавҳалари, одам қаторлари. Қатор → одам карточкаси.
class FamilyDirectionScreen extends StatefulWidget {
  const FamilyDirectionScreen({super.key, required this.store, required this.side, required this.personal});

  final FamilyViewStore store;
  final String side;

  /// Шахсий ёзувлар (тугун id = шахсий ёзув id, tree_core.backfillTreePersons) — телефон, альбом.
  final Map<String, RelativePerson> Function() personal;

  @override
  State<FamilyDirectionScreen> createState() => _FamilyDirectionScreenState();
}

class _FamilyDirectionScreenState extends State<FamilyDirectionScreen> {
  /// Танланган гуруҳ (null — ҳаммаси).
  String? _group;

  void _open(FamilyRow r) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => FamilyPersonScreen(store: widget.store, personId: r.id, personal: widget.personal),
      ));

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final view = widget.store.view ?? FamilyView.empty;
        final groups = view.groupsOf(widget.side);
        final total = groups.fold<int>(0, (n, g) => n + g.people.length);
        final sel = groups.any((g) => g.id == _group) ? _group : null;
        final shown = sel == null ? groups : [for (final g in groups) if (g.id == sel) g];
        return Scaffold(
          backgroundColor: AvaLight.bg,
          appBar: familyAppBar(context, KinshipL10n.side(context, widget.side),
              subtitle: context.tr('famn_people_count').replaceAll('{count}', '$total')),
          body: total == 0
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(context.tr('famn_side_empty'), textAlign: TextAlign.center, style: FamilyStyle.secondary),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  children: [
                    if (groups.length > 1)
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FamilyChip(
                            key: const ValueKey('famn_group_all'),
                            label: context.tr('famn_all_count').replaceAll('{count}', '$total'),
                            selected: sel == null,
                            onTap: () => setState(() => _group = null),
                          ),
                          for (final g in groups)
                            FamilyChip(
                              key: ValueKey('famn_group_${g.id}'),
                              label: '${KinshipL10n.group(context, g.id)} · ${g.people.length}',
                              selected: sel == g.id,
                              onTap: () => setState(() => _group = g.id),
                            ),
                        ],
                      ),
                    for (final g in shown) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
                        child: Text(
                          KinshipL10n.group(context, g.id),
                          key: ValueKey('famn_section_${g.id}'),
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AvaLight.ink2),
                        ),
                      ),
                      Container(
                        decoration: FamilyStyle.card(),
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          children: [
                            for (final r in g.people) FamilyPersonTile(row: r, onTap: () => _open(r)),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
        );
      },
    );
  }
}
