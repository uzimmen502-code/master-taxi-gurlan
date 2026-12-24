import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/telegram_link_code.dart' show launchExternalUrl;
import '../data/family_api.dart';
import '../data/family_view.dart';
import '../l10n/kinship_l10n.dart';
import 'family_errors.dart';
import 'family_widgets.dart';

/// t.me/share ҳаволаси (сервер фақат `url` беради, матнни клиент йиғади — index.js sendTreeLinkInvite).
String familyTelegramShareUrl(String inviteUrl, String text) =>
    'https://t.me/share/url?url=${Uri.encodeComponent(inviteUrl)}&text=${Uri.encodeComponent(text)}';

/// «AVA'га таклиф қилиш» (эга 12-24): Telegram ҳаволаси ёки AVA push (рақам бўйича). Бонус ёзуви фақат
/// [kFamilyBonusCodes] қариндошликда. Таклиф қилувчининг рақами тасдиқланмаган бўлса — сервер `PHONE_NOT_VERIFIED`
/// → Telegram орқали тасдиқлаш ойнаси.
Future<void> showFamilyInviteSheet(
  BuildContext context, {
  required FamilyApi api,
  required FamilyRow person,
  String knownPhone = '',
  Future<bool> Function(String url)? openUrl,
}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: _InviteSheet(api: api, person: person, knownPhone: knownPhone, openUrl: openUrl),
      ),
    );

class _InviteSheet extends StatefulWidget {
  const _InviteSheet({required this.api, required this.person, required this.knownPhone, this.openUrl});

  final FamilyApi api;
  final FamilyRow person;
  final String knownPhone;
  final Future<bool> Function(String url)? openUrl;

  @override
  State<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends State<_InviteSheet> {
  late final TextEditingController _phone = TextEditingController(text: widget.knownPhone);
  bool _busy = false;
  bool _phoneMode = false;
  String? _phoneError;

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _telegram() async {
    setState(() => _busy = true);
    try {
      final res = await widget.api.sendTreeLinkInvite({'nodeId': widget.person.id, 'channel': 'telegram'});
      final url = '${res['url'] ?? ''}';
      if (!mounted) return;
      if (url.isEmpty) {
        familySnack(context, context.tr('famn_err_generic'));
        return;
      }
      final text = context.tr('famn_invite_tg_text').replaceAll('{name}', widget.person.firstName);
      final open = widget.openUrl ?? (String u) => launchExternalUrl(u);
      final ok = await open(familyTelegramShareUrl(url, text));
      if (!mounted) return;
      if (!ok) familySnack(context, context.tr('famn_err_open_telegram'));
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      await showFamilyError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _ava() async {
    final phone = canonicalPhoneId(_phone.text);
    if (phone.length < 12) {
      setState(() => _phoneError = context.tr('famn_err_phone'));
      return;
    }
    setState(() {
      _busy = true;
      _phoneError = null;
    });
    try {
      final res = await widget.api.sendTreeLinkInvite({'nodeId': widget.person.id, 'channel': 'ava', 'toPhone': phone});
      if (!mounted) return;
      familySnack(context, context.tr(res['alreadySent'] == true ? 'famn_invite_already_sent' : 'famn_invite_sent'));
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      await showFamilyError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.person;
    final bonus = kFamilyBonusCodes.contains(p.code);
    return SafeArea(
      child: Padding(
        key: const ValueKey('famn_invite_sheet'),
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.tr('famn_invite_title').replaceAll('{name}', KinshipL10n.name(context, p)),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AvaLight.ink)),
            const SizedBox(height: 6),
            Text(context.tr('famn_invite_body'), style: FamilyStyle.secondary),
            if (bonus) ...[
              const SizedBox(height: 10),
              Container(
                key: const ValueKey('famn_invite_bonus'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: AvaLight.brandSoft, borderRadius: BorderRadius.circular(12)),
                child: Text(context.tr('famn_invite_bonus'),
                    style: const TextStyle(fontSize: 13, color: AvaLight.brandText, height: 1.3)),
              ),
            ],
            const SizedBox(height: 16),
            FamilyPrimaryButton(
              key: const ValueKey('famn_invite_tg'),
              label: context.tr('famn_invite_tg'),
              icon: Icons.send_rounded,
              busy: _busy && !_phoneMode,
              onPressed: _busy ? null : _telegram,
            ),
            const SizedBox(height: 8),
            if (!_phoneMode)
              OutlinedButton.icon(
                key: const ValueKey('famn_invite_ava'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: _busy ? null : () => setState(() => _phoneMode = true),
                icon: const Icon(Icons.notifications_active_outlined),
                label: Text(context.tr('famn_invite_ava')),
              )
            else ...[
              TextField(
                key: const ValueKey('famn_invite_phone'),
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(
                  labelText: context.tr('famn_phone_label'),
                  hintText: context.tr('famn_phone_hint'),
                  errorText: _phoneError,
                ),
              ),
              const SizedBox(height: 8),
              FilledButton(
                key: const ValueKey('famn_invite_ava_send'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: _busy ? null : _ava,
                child: Text(context.tr('famn_invite_ava_send')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
