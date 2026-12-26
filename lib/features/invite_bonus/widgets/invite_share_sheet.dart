import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/brand_labels.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/telegram_link_code.dart' show launchExternalUrl, telegramShareUrl;
import '../data/invite_bonus_api.dart';
import '../data/invite_link_cache.dart';

/// Улашиладиган матн — илованинг мавжуд «Иловани улашиш» матни (`app_share_body`), ҳавола ўрнида шахсий ҳавола.
/// [full] — тизим улашиш ойнаси учун (матн + ҳавола); [telegram] — `t.me/share/url` нинг `text` қисми: ҳаволасиз
/// (Telegram ҳаволани `url` дан ўзи қўяди — икки марта чиқмасин) ва охиридаги икки нуқтасиз.
({String full, String telegram}) inviteShareTexts(BuildContext context, String link) {
  final template = context.tr('app_share_body').replaceAll('{brand}', BrandLabels.brand);
  return (
    full: template.replaceAll('{url}', link),
    telegram: template.replaceAll('{url}', '').trim().replaceFirst(RegExp(r':\s*$'), '').trim(),
  );
}

/// Бонус суммаси матни: «Ҳаволангиз орқали келган ҳар бир янги фойдаланувчи учун 5 000 сўм бонус» (профил қатори ва
/// варақ шу битта калитни ишлатади). Сумма — сервердан; формат — илованинг [formatPrice].
String inviteBonusLine(BuildContext context, int amount) =>
    context.tr('invb_row_sub_on').replaceAll('{amount}', formatPrice(amount));

/// «Telegram'да улашиш» варағи (эга 2026-12-26; намуна — `family_invite_sheet.dart`). Ҳар очилганда ҳолат сервердан
/// янгиланади ([InviteLinkCache.refresh]); кеш бўлса дарҳол шу кўрсатилади. Бонус ёзуви ФАҚАТ сервер шу фойдаланувчи
/// учун «ёқилган» деганда ([InviteLinkState.bonusOn]); акс ҳолда — оддий «дўстларингизга юборинг» матни, ўша икки тугма.
///
/// Меҳмон (телефон сессияси йўқ) — варақ очилмайди: [onNeedPhone] (берилмаса — илованинг мавжуд
/// `need_phone_profile` хабари).
Future<void> showInviteShareSheet(
  BuildContext context, {
  required String phone,
  InviteBonusApi? api,
  Future<bool> Function(String url)? openUrl,
  Future<bool> Function(String text)? shareText,
  Future<void> Function(String text)? copyText,
  VoidCallback? onNeedPhone,
}) async {
  if (InviteLinkCache.ownerOf(phone).isEmpty) {
    if (onNeedPhone != null) {
      onNeedPhone();
    } else {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.tr('need_phone_profile'))));
    }
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: InviteShareSheetBody(phone: phone, api: api, openUrl: openUrl, shareText: shareText, copyText: copyText),
    ),
  );
}

/// Варақ ичи (алоҳида — тестда тўғридан-тўғри қурилади).
class InviteShareSheetBody extends StatefulWidget {
  const InviteShareSheetBody({
    super.key,
    required this.phone,
    this.api,
    this.openUrl,
    this.shareText,
    this.copyText,
  });

  final String phone;
  final InviteBonusApi? api;

  /// Ҳаволани ташқи иловада очиш (сукут — [launchExternalUrl]).
  final Future<bool> Function(String url)? openUrl;

  /// Заҳира: телефоннинг улашиш ойнаси (сукут — share_plus).
  final Future<bool> Function(String text)? shareText;

  /// Нусхалаш (сукут — тизим буфери).
  final Future<void> Function(String text)? copyText;

  @override
  State<InviteShareSheetBody> createState() => _InviteShareSheetBodyState();
}

class _InviteShareSheetBodyState extends State<InviteShareSheetBody> {
  InviteLinkState? _state;
  bool _loading = true;
  Object? _error;
  bool _busy = false;
  bool _copied = false;
  bool _shareFailed = false;

  @override
  void initState() {
    super.initState();
    _state = InviteLinkCache.visibleFor(widget.phone);
    _fetch();
  }

  void _retry() {
    setState(() {
      _loading = true;
      _error = null;
    });
    _fetch();
  }

  Future<void> _fetch() async {
    try {
      final s = await InviteLinkCache.refresh(phone: widget.phone, api: widget.api);
      if (!mounted) return;
      setState(() {
        _state = s;
        _loading = false;
      });
    } catch (e) {
      // Кешдаги ҳавола бўлса — варақ шу билан ишлайверади (ҳавола ўзгармайди); бўлмаса хато ҳолати.
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  Future<void> _telegram(InviteLinkState s) async {
    final texts = inviteShareTexts(context, s.url);
    setState(() {
      _busy = true;
      _shareFailed = false;
    });
    var ok = false;
    try {
      ok = await (widget.openUrl ?? launchExternalUrl)(telegramShareUrl(s.url, texts.telegram));
      // Telegram очилмади — телефоннинг умумий улашиш ойнаси.
      if (!ok) ok = await (widget.shareText ?? _systemShare)(texts.full);
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _busy = false;
      _shareFailed = true;
    });
  }

  Future<void> _copy(InviteLinkState s) async {
    try {
      await (widget.copyText ?? _clipboardCopy)(s.url);
    } catch (_) {
      return;
    }
    if (mounted) setState(() => _copied = true);
  }

  static Future<void> _clipboardCopy(String text) => Clipboard.setData(ClipboardData(text: text));

  static Future<bool> _systemShare(String text) async {
    try {
      await Share.share(text, subject: BrandLabels.brand);
      return true;
    } catch (e) {
      debugPrint('[InviteShare] action=system_share result=error ${e.runtimeType}');
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _state;
    return SafeArea(
      child: Padding(
        key: const ValueKey('invb_sheet'),
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: s != null ? _content(context, s) : (_loading ? _loadingView() : _errorView(context)),
        ),
      ),
    );
  }

  List<Widget> _loadingView() => const [
        SizedBox(
          key: ValueKey('invb_sheet_loading'),
          height: 120,
          child: Center(child: CircularProgressIndicator()),
        ),
      ];

  List<Widget> _errorView(BuildContext context) {
    final c = context.ava;
    final needPhone = _error != null && inviteErrorIsPhoneRequired(_error!);
    return [
      const SizedBox(height: 8),
      Text(
        context.tr(needPhone ? 'need_phone_profile' : 'invb_load_error'),
        key: const ValueKey('invb_sheet_error'),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 14, height: 1.35, color: c.ink2),
      ),
      const SizedBox(height: 16),
      if (!needPhone)
        OutlinedButton.icon(
          key: const ValueKey('invb_sheet_retry'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: _retry,
          icon: const Icon(Icons.refresh_rounded),
          label: Text(context.tr('invb_retry')),
        ),
    ];
  }

  List<Widget> _content(BuildContext context, InviteLinkState s) {
    final c = context.ava;
    final on = s.bonusOn;
    final max = s.maxPerInviter;
    return [
      Text(
        context.tr(on ? 'invb_sheet_title_on' : 'invb_sheet_title_off'),
        key: const ValueKey('invb_sheet_title'),
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: c.ink),
      ),
      const SizedBox(height: 6),
      if (!on)
        Text(
          context.tr('invb_sheet_body_off'),
          key: const ValueKey('invb_sheet_body_off'),
          style: TextStyle(fontSize: 13, height: 1.3, color: c.ink2),
        )
      else ...[
        Container(
          key: const ValueKey('invb_sheet_bonus'),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(12)),
          child: Text(
            inviteBonusLine(context, s.amount!),
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.brandText, height: 1.3),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          [
            context.tr('invb_conditions'),
            if (max != null) context.tr('invb_conditions_max').replaceAll('{max}', '$max'),
            context.tr('invb_conditions_self'),
            // Эга 2026-12-26: таклиф бонуси фақат Супермаркетда сарфланади (оилавий рўйхат бонуси каби).
            context.tr('invb_conditions_spend'),
          ].join(' '),
          key: const ValueKey('invb_sheet_conditions'),
          style: TextStyle(fontSize: 13, height: 1.3, color: c.ink2),
        ),
        if (s.rewardedCount > 0) ...[
          const SizedBox(height: 10),
          Text(
            context.tr('invb_invited_count').replaceAll('{n}', '${s.rewardedCount}'),
            key: const ValueKey('invb_sheet_count'),
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.ink),
          ),
        ],
      ],
      const SizedBox(height: 16),
      SizedBox(
        height: 52,
        child: FilledButton.icon(
          key: const ValueKey('invb_sheet_tg'),
          style: FilledButton.styleFrom(
            // Илова қоидаси (app_colors_usage_test): асосий тугма фони — `c.button`, тўқ сариқ (brand) эмас.
            backgroundColor: c.button,
            foregroundColor: c.brandInk,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          onPressed: _busy ? null : () => _telegram(s),
          icon: const Icon(Icons.send_rounded, size: 20),
          label: Text(context.tr('invb_row_title')),
        ),
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        key: const ValueKey('invb_sheet_copy'),
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        onPressed: _busy ? null : () => _copy(s),
        icon: Icon(_copied ? Icons.check_rounded : Icons.link_rounded),
        label: Text(context.tr(_copied ? 'invb_link_copied' : 'invb_copy_link')),
      ),
      if (_shareFailed) ...[
        const SizedBox(height: 8),
        Text(
          context.tr('app_share_failed'),
          key: const ValueKey('invb_sheet_share_failed'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: c.danger),
        ),
      ],
    ];
  }
}
