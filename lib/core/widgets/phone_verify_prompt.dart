import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import '../l10n/l10n_extension.dart';
import '../utils/telegram_link_code.dart';
import '../utils/user_error.dart';

/// Server diagnostika kodi (ega 2026-12-06): raqam Telegram orqali tasdiqlanmagan. Qaytaradigan
/// callable'lar: `claimIncentive`, `claimCarProfileBonus`, `requestWalletWithdraw`,
/// `partnerRegisterSupermarket`, `restaurantRegister` (`failed-precondition`).
const kPhoneNotVerifiedCode = 'PHONE_NOT_VERIFIED';

/// `createTelegramLinkCode` maqsadi — raqamni tasdiqlash.
const kPhoneVerifyPurpose = 'phone_verify';

/// `details = { code: 'PHONE_NOT_VERIFIED', messages: { uz_Cyrl, uz_Latn, ru }, action }`.
class PhoneNotVerified {
  const PhoneNotVerified({this.messages = const {}, this.action = ''});

  final Map<String, String> messages;

  /// Server tavsiyasi (`telegram_phone_verify`).
  final String action;

  /// [details] PHONE_NOT_VERIFIED bo'lsa — ma'lumot, aks holda `null`.
  static PhoneNotVerified? fromDetails(Object? details) {
    if (details is! Map || details['code'] != kPhoneNotVerifiedCode) return null;
    final m = details['messages'];
    return PhoneNotVerified(
      messages: {
        if (m is Map)
          for (final e in m.entries)
            if (e.value is String && (e.value as String).trim().isNotEmpty)
              '${e.key}': (e.value as String).trim(),
      },
      action: '${details['action'] ?? ''}',
    );
  }

  /// [error] `FirebaseFunctionsException` va `details.code == PHONE_NOT_VERIFIED` bo'lsa.
  static PhoneNotVerified? of(Object error) =>
      error is FirebaseFunctionsException ? fromDetails(error.details) : null;

  /// Joriy til matni (`uz_Cyrl` / `uz_Latn` / `ru`); yo'q bo'lsa `uz_Cyrl`; u ham yo'q — `null`
  /// (oyna ilova matnini ko'rsatadi).
  String? messageFor(String lang) => messages[lang] ?? messages['uz_Cyrl'];
}

/// Xato PHONE_NOT_VERIFIED bo'lsa — tasdiqlash oynasini ko'rsatadi va `true` qaytaradi (chaqiruvchi
/// o'z xato xabarini ko'rsatmaydi). Boshqa xato — `false`, hech narsa ko'rsatilmaydi.
///
/// [details] — xato o'ralgan bo'lsa (masalan `RestaurantsException.details`).
/// [requestLink] / [openUrl] — test uchun.
Future<bool> handlePhoneNotVerified(
  BuildContext context,
  Object error, {
  Object? details,
  Future<TelegramLinkCode> Function()? requestLink,
  Future<bool> Function(String? url)? openUrl,
}) async {
  final info = PhoneNotVerified.of(error) ?? PhoneNotVerified.fromDetails(details);
  if (info == null) return false;
  if (!context.mounted) return true;
  await showPhoneVerifyPrompt(context, info, requestLink: requestLink, openUrl: openUrl);
  return true;
}

/// «Рақамни Telegram орқали тасдиқлаш» oynasi: `createTelegramLinkCode(purpose: phone_verify)` →
/// bot havolasi tashqi ilovada ochiladi; foydalanuvchi botda raqamini yuboradi, server tasdiqlaydi.
Future<void> showPhoneVerifyPrompt(
  BuildContext context,
  PhoneNotVerified info, {
  Future<TelegramLinkCode> Function()? requestLink,
  Future<bool> Function(String? url)? openUrl,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _PhoneVerifyDialog(
      info: info,
      requestLink: requestLink ?? () => requestTelegramLinkCode(purpose: kPhoneVerifyPurpose),
      openUrl: openUrl,
    ),
  );
}

class _PhoneVerifyDialog extends StatefulWidget {
  const _PhoneVerifyDialog({required this.info, required this.requestLink, this.openUrl});

  final PhoneNotVerified info;
  final Future<TelegramLinkCode> Function() requestLink;
  final Future<bool> Function(String? url)? openUrl;

  @override
  State<_PhoneVerifyDialog> createState() => _PhoneVerifyDialogState();
}

class _PhoneVerifyDialogState extends State<_PhoneVerifyDialog> {
  bool _busy = false;
  bool _notOpened = false;
  String? _errorKey;

  Future<void> _verify() async {
    setState(() {
      _busy = true;
      _notOpened = false;
      _errorKey = null;
    });
    try {
      final link = await widget.requestLink();
      final opened = await openTelegramLink(link, openUrl: widget.openUrl);
      if (!mounted) return;
      if (opened) {
        Navigator.of(context).pop();
        return;
      }
      setState(() => _notOpened = true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorKey = userErrorKey(
            e,
            fallbackKey: 'prof_tg_link_failed',
            byServerMessage: telegramLinkErrorByServerMessage,
          ));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.info.messageFor(context.contentLang) ?? context.tr('phone_verify_body');
    final small = TextStyle(fontSize: 13, color: Colors.grey.shade700, height: 1.3);
    return AlertDialog(
      key: const ValueKey('phone_verify_prompt'),
      icon: const Icon(Icons.verified_user_outlined, size: 36),
      title: Text(context.tr('phone_verify_title')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(message, key: const ValueKey('phone_verify_message')),
          const SizedBox(height: 10),
          Text(context.tr('phone_verify_hint'), style: small),
          if (_notOpened) ...[
            const SizedBox(height: 10),
            Text(
              context.tr('phone_verify_not_opened'),
              key: const ValueKey('phone_verify_not_opened'),
              style: TextStyle(fontSize: 13, color: Colors.orange.shade800),
            ),
          ],
          if (_errorKey != null) ...[
            const SizedBox(height: 10),
            Text(
              context.tr(_errorKey!),
              key: const ValueKey('phone_verify_error'),
              style: const TextStyle(fontSize: 13, color: Colors.red),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('phone_verify_later'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(context.tr('phone_verify_later')),
        ),
        FilledButton.icon(
          key: const ValueKey('phone_verify_tg'),
          onPressed: _busy ? null : _verify,
          icon: _busy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.telegram),
          label: Text(context.tr('phone_verify_tg_btn')),
        ),
      ],
    );
  }
}
