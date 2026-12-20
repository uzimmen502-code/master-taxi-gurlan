import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../assistant/floating/ava_bubble_controller.dart' show AvaBubbleModules, AvaBubbleScope;
import '../../assistant/guide/ava_guide.dart';
import '../tutor_catalog.dart';
import 'tutor_list_screen.dart';

/// «Ўқув марказлари ва репетиторлар» — фанлар рўйхати (эга 2026-11-28). Фан босилса — шу фан ўқитувчилари.
/// Ўнг юқорида — «Ўқитувчи кабинети» ([onOpenCabinet]: телефон текшируви чақирувчида).
class TutorSubjectsScreen extends StatelessWidget {
  const TutorSubjectsScreen({super.key, this.onOpenCabinet});

  final VoidCallback? onOpenCabinet;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    // Бўлим йўриқномаси (эга 2026-12-20, G2): ① фан ② ҳудуд ва дарс тури (рўйхат экранида) ③ ўқитувчи бўлиш.
    return AvaBubbleScope(
      module: AvaBubbleModules.tutors,
      child: AvaGuideEntry(
      section: AvaGuideSections.tutors,
      actions: {if (onOpenCabinet != null) AvaGuideActions.register: onOpenCabinet!},
      child: Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: Text(context.tr('tutor_section_title')),
        actions: [
          if (onOpenCabinet != null)
            IconButton(
              key: const ValueKey('tutor_open_cabinet'),
              tooltip: context.tr('tutor_cabinet_title'),
              icon: const Icon(Icons.co_present_rounded),
              onPressed: onOpenCabinet,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(context.tr('tutor_pick_subject'), style: TextStyle(color: c.ink2)),
          ),
          for (final s in kTutorSubjects) ...[
            AvaGuideSpot(
              id: s == kTutorSubjects.first ? AvaGuideSpots.ttSubjects : 'tt.subject.$s',
              radius: AvaRadius.card,
              child: Material(
              key: ValueKey('tutor_subject_$s'),
              color: c.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AvaRadius.card),
                side: BorderSide(color: c.line),
              ),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: c.brandSoft,
                  child: Icon(tutorSubjectIcon(s), color: c.brandText),
                ),
                title: Text(context.tr(tutorSubjectKey(s)), style: AvaText.homeCardTitle.copyWith(color: c.ink)),
                trailing: Icon(Icons.chevron_right_rounded, color: c.ink3),
                onTap: () => Navigator.of(context)
                    .push<void>(MaterialPageRoute(builder: (_) => TutorListScreen(subject: s))),
              ),
            ),
            ),
            const SizedBox(height: 8),
          ],
          if (onOpenCabinet != null) ...[
            const SizedBox(height: 8),
            AvaGuideSpot(
              id: AvaGuideSpots.ttJoin,
              radius: 20,
              child: OutlinedButton.icon(
                key: const ValueKey('tutor_join'),
                onPressed: onOpenCabinet,
                icon: const Icon(Icons.person_add_alt_1_rounded),
                label: Text(context.tr('tutor_join_cta')),
              ),
            ),
          ],
        ],
      ),
    )));
  }
}
