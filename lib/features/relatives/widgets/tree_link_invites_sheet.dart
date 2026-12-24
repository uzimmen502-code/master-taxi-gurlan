import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../models/tree_link_invite.dart';
import 'family_widgets.dart';

/// Бир нечта келган таклиф (AVA push) — қайси бирини очиш (S2): ҳар бири «Ҳа, бу менман» экранига олиб боради.
/// Қабул/рад шу ерда ЭМАС — фақат тасдиқлаш экранида (телефон тасдиғи, §22а).
Future<void> showTreeLinkInvitesSheet(
  BuildContext context, {
  required List<TreeLinkInvite> invites,
  required Future<void> Function(TreeLinkInvite invite) onOpen,
}) async {
  final picked = await showModalBottomSheet<TreeLinkInvite>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ListView(
        key: const ValueKey('famn_invites_sheet'),
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        children: [
          Text(ctx.tr('famn_invites_title'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          for (final inv in invites)
            ListTile(
              key: ValueKey('famn_invite_${inv.id}'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.mail_outline_rounded),
              title: Text(inv.fromName.trim().isEmpty ? ctx.tr('famn_invite_from_someone') : inv.fromName.trim()),
              subtitle: inv.nodeName.trim().isEmpty
                  ? null
                  : Text(ctx.tr('famn_invite_as').replaceAll('{name}', inv.nodeName.trim()), style: FamilyStyle.secondary),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.pop(ctx, inv),
            ),
        ],
      ),
    ),
  );
  if (picked != null) await onOpen(picked);
}
