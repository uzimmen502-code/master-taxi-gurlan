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

/// Битта майдонли ойна (ҳаволани қўйиш, вафот йили). Контроллер ойнанинг ўзида — ёпилиш анимацияси пайтида ҳам
/// тирик. [parse] — `(value, null)` натижа, `(null, хато матни)` — ойна очиқ қолади.
Future<T?> familyInputDialog<T>(
  BuildContext context, {
  required String dialogKey,
  required String fieldKey,
  required String confirmKey,
  required String title,
  String? body,
  String? label,
  String? hint,
  TextInputType? keyboardType,
  int? maxLength,
  required String confirmLabel,
  required (T?, String?) Function(BuildContext context, String text) parse,
}) =>
    showDialog<T>(
      context: context,
      builder: (_) => _InputDialog<T>(
        dialogKey: dialogKey,
        fieldKey: fieldKey,
        confirmKey: confirmKey,
        title: title,
        body: body,
        label: label,
        hint: hint,
        keyboardType: keyboardType,
        maxLength: maxLength,
        confirmLabel: confirmLabel,
        parse: parse,
      ),
    );

class _InputDialog<T> extends StatefulWidget {
  const _InputDialog({
    required this.dialogKey,
    required this.fieldKey,
    required this.confirmKey,
    required this.title,
    required this.confirmLabel,
    required this.parse,
    this.body,
    this.label,
    this.hint,
    this.keyboardType,
    this.maxLength,
  });

  final String dialogKey;
  final String fieldKey;
  final String confirmKey;
  final String title;
  final String? body;
  final String? label;
  final String? hint;
  final TextInputType? keyboardType;
  final int? maxLength;
  final String confirmLabel;
  final (T?, String?) Function(BuildContext context, String text) parse;

  @override
  State<_InputDialog<T>> createState() => _InputDialogState<T>();
}

class _InputDialogState<T> extends State<_InputDialog<T>> {
  final _ctrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final (v, err) = widget.parse(context, _ctrl.text);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        key: ValueKey(widget.dialogKey),
        title: Text(widget.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.body != null) ...[
              Text(widget.body!, style: const TextStyle(fontSize: 14, color: Color(0xFF667085))),
              const SizedBox(height: 12),
            ],
            TextField(
              key: ValueKey(widget.fieldKey),
              controller: _ctrl,
              autofocus: true,
              keyboardType: widget.keyboardType,
              maxLength: widget.maxLength,
              minLines: 1,
              maxLines: widget.maxLength == null ? 3 : 1,
              decoration: InputDecoration(
                labelText: widget.label,
                hintText: widget.hint,
                errorText: _error,
                counterText: '',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('cancel'))),
          FilledButton(key: ValueKey(widget.confirmKey), onPressed: _submit, child: Text(widget.confirmLabel)),
        ],
      );
}
