import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../profile/widgets/cabinet_ui.dart';
import '../data/invite_bonus_api.dart';
import '../data/invite_link_cache.dart';
import 'invite_share_sheet.dart';

/// Профил → «Илова»: «Иловани улашиш»дан кейинги ДОИМИЙ қатор «Telegram'да улашиш» (эга 2026-12-26).
/// Изоҳ қурилма кешидан ([InviteLinkCache]) — қатор чизилишида тармоқ чақируви йўқ; бонус ёзуви фақат сервер шу
/// фойдаланувчи учун «ёқилган» деганда, акс ҳолда оддий «дўстларингизга юборинг». Босилса — улашиш варағи
/// (у ҳолатни сервердан янгилайди — қатор ҳам шу билан янгиланади).
class InviteShareRow extends StatelessWidget {
  const InviteShareRow({
    super.key,
    required this.phone,
    this.api,
    this.openUrl,
    this.shareText,
    this.copyText,
    this.onNeedPhone,
  });

  final String phone;
  final InviteBonusApi? api;
  final Future<bool> Function(String url)? openUrl;
  final Future<bool> Function(String text)? shareText;
  final Future<void> Function(String text)? copyText;

  /// Меҳмон босса (телефон йўқ) — илованинг «аввал телефон» йўли; берилмаса `need_phone_profile` хабари.
  final VoidCallback? onNeedPhone;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<InviteLinkSnapshot?>(
        valueListenable: InviteLinkCache.current,
        builder: (context, _, __) {
          final state = InviteLinkCache.visibleFor(phone);
          final amount = (state != null && state.bonusOn) ? state.amount : null;
          return CabinetRow(
            key: const ValueKey('invb_profile_row'),
            icon: Icons.send_rounded,
            title: context.tr('invb_row_title'),
            subtitle: amount != null ? inviteBonusLine(context, amount) : context.tr('invb_row_sub_off'),
            onTap: () => showInviteShareSheet(
              context,
              phone: phone,
              api: api,
              openUrl: openUrl,
              shareText: shareText,
              copyText: copyText,
              onNeedPhone: onNeedPhone,
            ),
          );
        },
      );
}
