import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/widgets/phone_verify_prompt.dart';
import '../data/family_api.dart';
import '../l10n/kinship_l10n.dart';
import '../widgets/family_errors.dart';
import '../widgets/family_widgets.dart';

/// «Ҳа, бу менман» (S1 §10.2–10.3; эга 12-24): таклиф ҳаволаси (Telegram) ёки AVA push'и орқали — шажарадаги мавжуд
/// одамни ўзингизники деб тасдиқлаш. Аввал рақам Telegram орқали тасдиқланган бўлиши шарт (`getMyPhoneVerification`;
/// сервер ҳам текширади — PHONE_NOT_VERIFIED). «Бу мен эмасман» — рад этиш.
class FamilyClaimScreen extends StatefulWidget {
  const FamilyClaimScreen({
    super.key,
    required this.api,
    this.inviteId,
    this.token,
    this.onClaimed,
    this.verifyPhone,
  }) : assert(inviteId != null || token != null);

  final FamilyApi api;
  final String? inviteId;
  final String? token;

  /// Қабул қилингач (масалан оила кўринишини янгилаш).
  final Future<void> Function()? onClaimed;

  /// Тест учун (бўлмаса [showPhoneVerifyPrompt]).
  final Future<void> Function(BuildContext context)? verifyPhone;

  @override
  State<FamilyClaimScreen> createState() => _FamilyClaimScreenState();
}

enum _Stage { loading, error, preview, done, declined }

class _FamilyClaimScreenState extends State<FamilyClaimScreen> {
  _Stage _stage = _Stage.loading;
  Object? _error;
  Map<String, dynamic> _invite = const {};
  bool? _verified;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _stage = _Stage.loading;
      _error = null;
    });
    try {
      final inv = await widget.api.getTreeInvite(token: widget.token, inviteId: widget.inviteId);
      if (!mounted) return;
      setState(() {
        _invite = inv;
        _stage = _Stage.preview;
      });
      await _checkPhone();
    } catch (e) {
      debugPrint('[Family] action=getTreeInvite result=error errorCode=${familyErrorCode(e)}');
      if (mounted) {
        setState(() {
          _error = e;
          _stage = _Stage.error;
        });
      }
    }
  }

  Future<void> _checkPhone() async {
    try {
      final v = await widget.api.getMyPhoneVerification();
      if (mounted) setState(() => _verified = v['verified'] == true);
    } catch (e) {
      debugPrint('[Family] action=getMyPhoneVerification result=error errorCode=${familyErrorCode(e)}');
      if (mounted) setState(() => _verified = false);
    }
  }

  Future<void> _verify() async {
    final f = widget.verifyPhone ?? (BuildContext c) => showPhoneVerifyPrompt(c, const PhoneNotVerified());
    await f(context);
    if (mounted) await _checkPhone();
  }

  Map<String, dynamic> get _target => {
        if (widget.token != null) 'token': widget.token else 'inviteId': widget.inviteId ?? '${_invite['inviteId']}',
      };

  Future<void> _respond(bool accept) async {
    if (!accept) {
      final ok = await familyConfirm(context, title: context.tr('famn_claim_not_me_q'));
      if (!ok || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      final t = _target;
      await widget.api.respondTreeLinkInvite(token: t['token'] as String?, inviteId: t['inviteId'] as String?, accept: accept);
      if (accept) await widget.onClaimed?.call();
      if (mounted) setState(() => _stage = accept ? _Stage.done : _Stage.declined);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (familyErrorCode(e) == kPhoneNotVerifiedCode) _verified = false;
      });
      await showFamilyError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AvaLight.bg,
      appBar: familyAppBar(context, context.tr('famn_claim_title')),
      body: SafeArea(
        child: switch (_stage) {
          _Stage.loading => const Center(child: CircularProgressIndicator()),
          _Stage.error => _message(
              key: 'famn_claim_error',
              icon: Icons.link_off_rounded,
              text: familyErrorText(context, _error!, fallbackKey: 'famn_claim_not_found'),
              retry: true,
            ),
          _Stage.done => _message(key: 'famn_claim_done', icon: Icons.check_circle_outline_rounded,
              text: context.tr('famn_claim_done'), close: true),
          _Stage.declined => _message(key: 'famn_claim_declined', icon: Icons.do_not_disturb_on_outlined,
              text: context.tr('famn_claim_declined'), close: true),
          _Stage.preview => _preview(),
        },
      ),
    );
  }

  Widget _message({required String key, required IconData icon, required String text, bool retry = false, bool close = false}) =>
      Center(
        child: Padding(
          key: ValueKey(key),
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 48, color: AvaLight.ink2),
              const SizedBox(height: 12),
              Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, color: AvaLight.ink)),
              const SizedBox(height: 20),
              if (retry) OutlinedButton(onPressed: _load, child: Text(context.tr('famn_retry'))),
              if (close)
                FamilyPrimaryButton(label: context.tr('famn_claim_open_family'), onPressed: () => Navigator.of(context).pop()),
            ],
          ),
        ),
      );

  Widget _preview() {
    final inv = _invite;
    final status = '${inv['status'] ?? ''}';
    final inviter = '${inv['inviterFirstName'] ?? ''}'.trim();
    final node = '${inv['nodeFirstName'] ?? ''}'.trim();
    final code = '${inv['relationCode'] ?? ''}';
    String? blocker;
    if (inv['alreadyInFamily'] == true) {
      blocker = context.tr('famn_claim_already_family');
    } else if (inv['boundToOtherPhone'] == true) {
      blocker = context.tr('famn_claim_not_for_you');
    } else if (status == 'expired') {
      blocker = context.tr('famn_claim_expired');
    } else if (status != 'pending') {
      blocker = context.tr('famn_claim_used');
    }
    final verified = _verified;
    return ListView(
      key: const ValueKey('famn_claim_preview'),
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          decoration: FamilyStyle.card(),
          padding: const EdgeInsets.all(16),
          child: Text(
            context
                .tr(code.isEmpty ? 'famn_claim_body_nocode' : 'famn_claim_body')
                .replaceAll('{inviter}', inviter.isEmpty ? context.tr('famn_invite_from_someone') : inviter)
                .replaceAll('{name}', node.isEmpty ? context.tr('famn_no_name') : node)
                .replaceAll('{rel}', code.isEmpty ? '' : KinshipL10n.plain(context, code).toLowerCase()),
            style: const TextStyle(fontSize: 17, height: 1.4, color: AvaLight.ink),
          ),
        ),
        const SizedBox(height: 16),
        if (blocker != null)
          Text(blocker, key: const ValueKey('famn_claim_blocker'), style: const TextStyle(fontSize: 15, color: AvaLight.danger))
        else ...[
          Text(context.tr('famn_claim_explain'), style: FamilyStyle.secondary),
          const SizedBox(height: 16),
          Container(
            key: const ValueKey('famn_claim_phone_step'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: verified == true ? AvaLight.okSoft : AvaLight.warnSoft,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(verified == true ? Icons.verified_rounded : Icons.phone_iphone_rounded,
                    color: verified == true ? AvaLight.ok : AvaLight.warn),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.tr(verified == null
                        ? 'famn_claim_phone_checking'
                        : verified
                            ? 'famn_claim_phone_ok'
                            : 'famn_claim_phone_need'),
                    style: const TextStyle(fontSize: 14, color: AvaLight.ink),
                  ),
                ),
              ],
            ),
          ),
          if (verified == false) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const ValueKey('famn_claim_verify'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: _busy ? null : _verify,
              icon: const Icon(Icons.send_rounded),
              label: Text(context.tr('famn_claim_verify')),
            ),
            TextButton(
              key: const ValueKey('famn_claim_recheck'),
              onPressed: _busy ? null : _checkPhone,
              child: Text(context.tr('famn_claim_recheck')),
            ),
          ],
          const SizedBox(height: 16),
          FamilyPrimaryButton(
            key: const ValueKey('famn_claim_yes'),
            label: context.tr('famn_claim_yes'),
            busy: _busy,
            onPressed: verified == true ? () => _respond(true) : null,
          ),
          const SizedBox(height: 8),
          TextButton(
            key: const ValueKey('famn_claim_no'),
            onPressed: _busy ? null : () => _respond(false),
            child: Text(context.tr('famn_claim_no')),
          ),
        ],
      ],
    );
  }
}
