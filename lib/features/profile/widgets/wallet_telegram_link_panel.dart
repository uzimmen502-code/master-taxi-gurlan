import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/telegram_link_code.dart';
import '../../../core/utils/user_error.dart';
import 'wallet_amount_sheet.dart';

/// Telegram бот орқали ҳамён тўлдириш — БИТТА тугма «Ҳамённи тўлдириш» (эга 2026-12-20, батч 153 6-банд: аввалги
/// «Қайта боғлаш» иккинчи тугмаси олиб ташланди — фойдаланувчи икки тугма орасида танламайди).
///
/// Босилганда: сумма → ҲАР САФАР янги боғлаш коди (мавжуд `createTelegramLinkCode`, сумма билан —
/// `pendingTopUpAmount`) ва ўша `link_<код>` ҳаволаси: бот қайси Telegram аккаунтдан очилса ҳам ҳамённи шунга
/// боғлайди ва дарҳол шу суммага тўлдириш сўровини очади (эга 2026-12-20 «қайта боғланиш сўралиши тайин»;
/// бот тузатиши `fix/wallet-bot-state`: код ҳеч қачон сумма деб ўқилмайди, такрор — идемпотент). Пул оқими ўзгармаган.
///
/// [enabled] `false` бўлса (бот ўчиқ ёки депозит картаси созланмаган — қаранг
/// `getWalletTopUpStatus`) тугма ўчиқ: фойдаланувчи ботга боришдан олдин
/// сабабини билади.
class WalletTelegramLinkPanel extends StatefulWidget {
  const WalletTelegramLinkPanel({
    super.key,
    required this.phone,
    required this.userData,
    this.enabled = true,
    this.suggestedAmount,
    this.maxAmount = 0,
    this.pickAmount,
    this.openUrl,
    this.requestLink,
  });

  /// Тест учун: боғлаш коди сўрови (сукут — [requestTelegramLinkCode]).
  final Future<TelegramLinkCode> Function(int? amount)? requestLink;

  final String phone;
  final bool enabled;

  /// `users/{uid}` маълумоти (`telegramId`, `telegramUsername`) — экраннинг ЯГОНА user оқимидан
  /// ([WalletScreen]); `null` — ҳали келмаган. Тезлик аудити 2-тўлқин (эга 2026-12-15): аввал панел ҳар
  /// build'да ўз `users/{uid}` listener'ини очарди.
  final Map<String, dynamic>? userData;

  /// Етишмаётган сумма (харид экранидан келса) ва бир сўровнинг юқори чегараси
  /// (`getWalletTopUpStatus`, 0 — номаълум).
  final int? suggestedAmount;
  final int maxAmount;

  /// Тест учун алмаштириладиган: сумма танлаш ва ҳаволани очиш.
  final Future<int?> Function(BuildContext context, int? suggested, int max)? pickAmount;
  final Future<bool> Function(String url)? openUrl;

  @override
  State<WalletTelegramLinkPanel> createState() =>
      _WalletTelegramLinkPanelState();
}

class _WalletTelegramLinkPanelState extends State<WalletTelegramLinkPanel> {
  bool _busy = false;
  String? _code;
  String? _botUsername;
  bool _notOpened = false;

  /// «Ҳамённи тўлдириш»: аввал сумма танланади, кейин ҲАР САФАР қайта боғлаш ва бот ([_linkAndOpen]).
  Future<void> _topUp() async {
    if (_busy) return;
    final amount = await (widget.pickAmount ?? _defaultPick)(
        context, widget.suggestedAmount, widget.maxAmount);
    // Варақ ёпилган (бекор қилинган) — бот очилмайди.
    if (amount == null || !mounted) return;
    await _linkAndOpen(amount: amount);
  }

  static Future<int?> _defaultPick(BuildContext context, int? suggested, int max) =>
      showWalletAmountSheet(context, suggested: suggested, max: max);

  Future<void> _linkAndOpen({int? amount}) async {
    setState(() {
      _busy = true;
      _notOpened = false;
    });
    try {
      final link = await (widget.requestLink ?? (a) => requestTelegramLinkCode(phone: widget.phone, amount: a))(amount);

      if (!mounted) return;
      setState(() {
        _code = link.code;
        _botUsername = link.botUsername;
      });

      final opened = await openTelegramLink(link, openUrl: _openUrl);

      if (!mounted) return;
      if (!opened) setState(() => _notOpened = true);
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(userErrorMessage(
          context,
          e,
          fallbackKey: 'prof_tg_link_failed',
          byServerMessage: telegramLinkErrorByServerMessage,
        )),
        backgroundColor: Colors.red,
      ));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _openUrl(String? url) async {
    if (url == null || url.isEmpty) return false;
    if (widget.openUrl != null) return widget.openUrl!(url);
    return launchExternalUrl(url);
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Builder(
          builder: (context) {
            final data = widget.userData;
            final telegramId = (data?['telegramId'] ?? '').toString().trim();
            final tgUser =
                (data?['telegramUsername'] ?? '').toString().trim();
            final linked = telegramId.isNotEmpty;

            if (linked) {
              return _linkedBody(context, tgUser);
            }
            return _unlinkedBody(context);
          },
        ),
      ),
    );
  }

  /// Ягона «Ҳамённи тўлдириш» тугмаси (иккала ҳолатда ҳам; [_topUp] ўзи ҳал қилади).
  Widget _topUpButton(Key key) => FilledButton.icon(
        key: key,
        onPressed: widget.enabled && !_busy ? _topUp : null,
        icon: _busy
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.onPrimary,
                ),
              )
            : const Icon(Icons.telegram),
        label: Text(context.tr('wlt_topup_btn')),
        style: FilledButton.styleFrom(backgroundColor: AppColors.buttonFill),
      );

  Widget _linkedBody(BuildContext context, String tgUser) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr('wlt_tg_title'),
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Icon(Icons.check_circle, color: AvaLight.ok, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                tgUser.isNotEmpty
                    ? context.trMsg('wlt_tg_linked_as', params: {'user': tgUser})
                    : context.tr('wlt_tg_linked'),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AvaLight.ok,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          context.tr('wlt_tg_deposit_hint'),
          style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
        ),
        const SizedBox(height: 12),
        _topUpButton(const ValueKey('wallet-open-bot')),
        // Боғланиш фаол бўлмай ўзи қайта боғланганда — код ва «очилмади» изоҳи шу ерда ҳам.
        ..._codeBlock(context),
      ],
    );
  }

  Widget _unlinkedBody(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr('wlt_tg_title'),
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
        const SizedBox(height: 6),
        Text(
          context.tr('wlt_tg_unlinked_hint'),
          style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
        ),
        const SizedBox(height: 12),
        _topUpButton(const ValueKey('wallet-link-bot')),
        ..._codeBlock(context),
      ],
    );
  }

  /// Бот очилмади — изоҳ; боғлаш коди — нусха олиш билан (ботга қўлда `/link`).
  List<Widget> _codeBlock(BuildContext context) => [
        if (_notOpened || _code != null) ...[
          const SizedBox(height: 12),
          if (_notOpened)
            Text(
              context.tr('wlt_tg_not_opened'),
              style: TextStyle(fontSize: 12, color: Colors.orange.shade800),
            ),
          if (_code != null) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: SelectableText(
                    context.trMsg('wlt_tg_code', params: {'code': _code!}),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: context.tr('wlt_copy'),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _code!));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(context.tr('wlt_code_copied'))),
                    );
                  },
                  icon: const Icon(Icons.copy),
                ),
              ],
            ),
            if (_botUsername != null && _botUsername!.isNotEmpty)
              Text(
                context.trMsg('wlt_tg_in_bot', params: {'code': _code!}),
                style: const TextStyle(fontSize: 13),
              ),
          ],
        ],
      ];
}
