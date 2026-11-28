import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../screens/user_info_screen.dart' show openUserInfoScreen;

/// Туғилган сана киритилмаганми — сервер `birthday_prompt.hasBirthDate` ва бош саҳифа
/// `birthDatePromptVisibleFor` билан бир хил қоида: `null` ёки бўш сатр = киритилмаган;
/// бошқа қиймат (сатр ёки эски Timestamp) = киритилган.
bool birthDateMissing(Object? birthDate) {
  if (birthDate == null) return true;
  if (birthDate is String) return birthDate.trim().isEmpty;
  return false;
}

/// Пул ечиш учун туғилган сана керакми (эга 2026-11-29: «Пул олиш учун туғилган кунни киритиш керак»).
///
/// Сервер `requestWalletWithdraw` билан бир хил: `payoutKycVerified == true` (админ тасдиқлаган) — сана
/// шарт эмас. Ҳужжат ҳали юкланмаган (`null`) — блокламаймиз (ҳакам — сервер).
bool withdrawBirthDateRequired(Map<String, dynamic>? userData) {
  if (userData == null) return false;
  if (userData['payoutKycVerified'] == true) return false;
  return birthDateMissing(userData['birthDate']);
}

/// Ҳамёнга бонус (туғилган кун бонуси, ёшга боғлиқ рағбат дастурлари) учун сана керакми.
/// Ҳужжат юкланмаган — изоҳ йўқ.
bool walletBonusBirthDateHintVisible(Map<String, dynamic>? userData) =>
    userData != null && birthDateMissing(userData['birthDate']);

/// «Туғилган кунни киритинг» изоҳи босилганда — мавжуд профил таҳрир экрани.
typedef BirthDateEnterAction = Future<void> Function(BuildContext context);

/// Изоҳ ойнаси: [messageKey] матни + «Ёпиш» / «Киритиш» (→ [openUserInfoScreen]).
Future<void> showBirthDateRequiredDialog(
  BuildContext context, {
  required String messageKey,
  BirthDateEnterAction? onEnter,
}) async {
  final enter = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const ValueKey('birth_required_dialog'),
      content: Text(ctx.tr(messageKey), key: const ValueKey('birth_required_dialog_text')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(ctx.tr('close')),
        ),
        FilledButton(
          key: const ValueKey('birth_required_dialog_enter'),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(ctx.tr('birth_req_enter')),
        ),
      ],
    ),
  );
  if (enter == true && context.mounted) {
    await (onEnter ?? openUserInfoScreen)(context);
  }
}

/// Блокламайдиган изоҳ қатори: [messageKey] матни + «Киритиш» тугмаси.
class BirthDateRequiredNotice extends StatelessWidget {
  const BirthDateRequiredNotice({
    super.key,
    required this.messageKey,
    this.onEnter,
    this.margin = const EdgeInsets.only(bottom: 10),
  });

  final String messageKey;
  final BirthDateEnterAction? onEnter;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: margin,
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.orange.shade200),
      ),
      child: Row(
        children: [
          Icon(Icons.cake_rounded, size: 20, color: Colors.orange.shade800),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.tr(messageKey),
              style: TextStyle(fontSize: 13, color: Colors.orange.shade900, height: 1.35),
            ),
          ),
          TextButton(
            key: ValueKey('birth_required_enter_$messageKey'),
            onPressed: () => (onEnter ?? openUserInfoScreen)(context),
            child: Text(context.tr('birth_req_enter')),
          ),
        ],
      ),
    );
  }
}
