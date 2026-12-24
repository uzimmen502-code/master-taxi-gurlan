import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../models/relative_event.dart';
import '../l10n/kinship_l10n.dart';
import 'family_widgets.dart';

/// Эски «Саналар» (`relatives/{uid}/events`) — бир марта рўйхат (эга 2026-12-24 «ок», S5 Q12): янги тизимга
/// автоматик кўчирилмайди ва ЎЧИРИЛМАЙДИ; одам кераклиларини белгилаб, оилавий хабар қилиб қўшади.
///
/// Қўшиш нишони — S5 оилавий хабарлар (`sendFamilyMessage`) ҳали йўқ (UNKNOWN / NEEDS CONFIRMATION): [onAdd]
/// берилмаса рўйхат очилмайди, ўқилмайди ва «кўрсатилди» белгиси ҚЎЙИЛМАЙДИ (нишон чиққанда бир марта кўрсатилади).
class FamilyOldDates {
  FamilyOldDates._();

  static String prefsKey(String uid) => 'family_old_dates_shown_v1_$uid';

  static Future<void> maybeShow(
    BuildContext context, {
    required String uid,
    required Future<List<RelativeEvent>> Function() load,
    required Future<void> Function(List<RelativeEvent> picked)? onAdd,
  }) async {
    if (onAdd == null || uid.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(prefsKey(uid)) == true) return;
    List<RelativeEvent> events;
    try {
      events = await load();
    } catch (e) {
      debugPrint('[Family] action=old_dates_load result=error ${e.runtimeType}');
      return; // кейинги очилишда яна уринилади
    }
    await prefs.setBool(prefsKey(uid), true);
    if (events.isEmpty || !context.mounted) return;
    final sorted = [...events]..sort((a, b) => a.nextOccurrence.compareTo(b.nextOccurrence));
    final picked = await showModalBottomSheet<List<RelativeEvent>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AvaLight.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (_) => _OldDatesSheet(events: sorted),
    );
    if (picked != null && picked.isNotEmpty) await onAdd(picked);
  }
}

class _OldDatesSheet extends StatefulWidget {
  const _OldDatesSheet({required this.events});
  final List<RelativeEvent> events;

  @override
  State<_OldDatesSheet> createState() => _OldDatesSheetState();
}

class _OldDatesSheetState extends State<_OldDatesSheet> {
  final _picked = <String>{};

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.of(context).size.height * 0.85;
    return SafeArea(
      child: ConstrainedBox(
        key: const ValueKey('famn_old_dates'),
        constraints: BoxConstraints(maxHeight: maxH),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(context.tr('famn_old_dates_title'),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AvaLight.ink)),
              const SizedBox(height: 6),
              Text(context.tr('famn_old_dates_body'), style: FamilyStyle.secondary),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final e in widget.events)
                      CheckboxListTile(
                        key: ValueKey('famn_old_date_${e.id}'),
                        contentPadding: EdgeInsets.zero,
                        value: _picked.contains(e.id),
                        onChanged: (v) => setState(() => v == true ? _picked.add(e.id) : _picked.remove(e.id)),
                        title: Text(e.title.trim().isEmpty ? '—' : e.title,
                            style: const TextStyle(fontSize: 15, color: AvaLight.ink)),
                        subtitle: Text(
                          [
                            KinshipL10n.date(e.date),
                            if (e.repeatYearly) context.tr('famn_old_dates_yearly'),
                            if (e.place.trim().isNotEmpty) e.place.trim(),
                          ].join(' · '),
                          style: FamilyStyle.secondary,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              FamilyPrimaryButton(
                key: const ValueKey('famn_old_dates_add'),
                label: context.tr('famn_old_dates_add'),
                onPressed: _picked.isEmpty
                    ? null
                    : () => Navigator.of(context).pop([for (final e in widget.events) if (_picked.contains(e.id)) e]),
              ),
              TextButton(
                key: const ValueKey('famn_old_dates_close'),
                onPressed: () => Navigator.of(context).pop(),
                child: Text(context.tr('famn_old_dates_close')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
