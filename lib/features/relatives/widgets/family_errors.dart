import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/user_error.dart';
import '../../../core/widgets/phone_verify_prompt.dart';
import '../data/family_api.dart';

/// Фойдаланувчига кўринадиган хато матни (CLAUDE.md §25): шажара хатоларини сервер 3 тилда беради
/// (`details.messages`, tree_core.treeError) — шуни; бўлмаса илованинг умумий матни. Stack/код кўрсатилмайди.
String familyErrorText(BuildContext context, Object error, {String fallbackKey = 'famn_err_generic'}) =>
    familyServerMessage(error, context.contentLang) ?? userErrorMessage(context, error, fallbackKey: fallbackKey);

/// Хатони кўрсатиш: рақам тасдиқланмаган (`PHONE_NOT_VERIFIED`) — Telegram орқали тасдиқлаш ойнаси (S1 §22а-4,
/// `handlePhoneNotVerified`); бошқаси — SnackBar.
Future<void> showFamilyError(
  BuildContext context,
  Object error, {
  String fallbackKey = 'famn_err_generic',
  Future<bool> Function(BuildContext context, Object error)? phoneNotVerified,
}) async {
  debugPrint('[Family] action=ui_error errorCode=${familyErrorCode(error)} ${error.runtimeType}');
  final handled = await (phoneNotVerified ?? handlePhoneNotVerified)(context, error);
  if (handled || !context.mounted) return;
  ScaffoldMessenger.maybeOf(context)
      ?.showSnackBar(SnackBar(content: Text(familyErrorText(context, error, fallbackKey: fallbackKey))));
}

void familySnack(BuildContext context, String text) =>
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

/// Тасдиқлаш ойнаси (ҳа/йўқ).
Future<bool> familyConfirm(BuildContext context, {required String title, String? body, String? confirmLabel}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const ValueKey('famn_confirm'),
      title: Text(title),
      content: body == null ? null : Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
        FilledButton(
          key: const ValueKey('famn_confirm_yes'),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirmLabel ?? ctx.tr('famn_confirm')),
        ),
      ],
    ),
  );
  return ok == true;
}
