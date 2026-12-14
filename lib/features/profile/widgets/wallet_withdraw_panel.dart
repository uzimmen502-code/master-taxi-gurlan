import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/user_error.dart';
import '../../../core/widgets/phone_verify_prompt.dart';
import '../../../repositories/device_binding_repository.dart';
import 'birth_date_required_prompt.dart';

/// `requestWalletWithdrawal` callable xatosi -> l10n kaliti (server matni
/// ko'rsatilmaydi: u lotincha / kirillcha aralash). Bir xil `failed-precondition`
/// kodi to'rt xil holat: yangi qurilma cheklovi (`details.code`),
/// ro'yxatdan o'tilmagan (`Avval…`), mablag' yetmaydi (`Yetarli…`) va
/// kutilayotgan ariza bor (server matni kirillcha).
String _withdrawErrorKey(FirebaseFunctionsException e) {
  switch (e.code) {
    case 'invalid-argument':
      return 'wlt_wd_fill_all';
    case 'failed-precondition':
      final d = e.details;
      if (d is Map && d['code'] == 'device_trust_limited') {
        return 'wlt_wd_new_device';
      }
      // Эга 2026-11-29: сервер туғилган санасиз аризани рад этади (`KYC_BIRTH_DATE_REQUIRED`).
      if (d is Map && d['code'] == 'KYC_BIRTH_DATE_REQUIRED') {
        return 'wlt_wd_birth_required';
      }
      final m = e.message ?? '';
      if (m.startsWith('Avval')) return 'prof_err_register_first';
      if (m.startsWith('Yetarli')) return 'prof_wd_failed';
      if (m.codeUnits.any((c) => c >= 0x0400 && c <= 0x04FF)) {
        return 'prof_wd_err_pending'; // server matni kirillcha
      }
      return 'prof_wd_failed';
    default:
      return userErrorKey(e, fallbackKey: 'prof_wd_failed');
  }
}

/// «Пул ечиш» тугмаси (эга 2026-11-29): туғилган сана керак бўлса — тугма ўчиқ ва устида
/// «Пул ечиш учун туғилган кунингизни киритинг» + «Киритиш» (сервер бундай аризани барибир рад этади).
class WalletWithdrawAction extends StatelessWidget {
  const WalletWithdrawAction({
    super.key,
    required this.birthDateRequired,
    required this.onWithdraw,
    this.onEnterBirthDate,
  });

  final bool birthDateRequired;
  final VoidCallback onWithdraw;
  final BirthDateEnterAction? onEnterBirthDate;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (birthDateRequired)
          BirthDateRequiredNotice(
            messageKey: 'wlt_wd_birth_required',
            onEnter: onEnterBirthDate,
          ),
        OutlinedButton.icon(
          key: const ValueKey('wallet_withdraw_btn'),
          onPressed: birthDateRequired ? null : onWithdraw,
          icon: const Icon(Icons.account_balance_wallet_outlined),
          label: Text(context.tr('wlt_wd_btn')),
        ),
      ],
    );
  }
}

/// Фойдаланувчи ўз ҳамёнидан пул ечиш аризаси.
class WalletWithdrawPanel extends StatelessWidget {
  const WalletWithdrawPanel({
    super.key,
    required this.phone,
    this.birthDateRequired = false,
    this.deviceTrustLimited = false,
  });

  final String phone;

  /// [withdrawBirthDateRequired] — экран `users/{uid}` ҳужжатидан ҳисоблайди.
  final bool birthDateRequired;

  /// [DeviceBindingRepository.deviceTrustLimitedFrom] — экран ўша битта `users/{uid}` оқимидан ҳисоблайди
  /// (тезлик аудити 2-тўлқин, эга 2026-12-15: аввал панел ҳар build'да ўз listener'ини очарди).
  final bool deviceTrustLimited;

  String get _uid => canonicalPhoneId(phone);

  @override
  Widget build(BuildContext context) {
    final uid = _uid;
    if (uid.length < 12) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        if (deviceTrustLimited)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.orange.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.orange.shade200),
            ),
            child: Text(
              context.tr('wlt_wd_new_device'),
              style: TextStyle(
                fontSize: 13,
                color: Colors.orange.shade900,
                height: 1.35,
              ),
            ),
          ),
        WalletWithdrawAction(
          birthDateRequired: birthDateRequired,
          onWithdraw: () => _showWithdrawDialog(context),
        ),
        const SizedBox(height: 12),
        Text(
          context.tr('wlt_wd_requests'),
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
        const SizedBox(height: 6),
        _WithdrawRequestsList(uid: uid),
      ],
    );
  }

  static String _statusLabel(BuildContext context, String status) {
    switch (status) {
      case 'pending':
        return context.tr('wlt_st_pending');
      case 'approved':
        return context.tr('wlt_st_approved');
      case 'paid':
        return context.tr('wlt_st_paid');
      case 'rejected':
        return context.tr('wlt_st_rejected');
      default:
        return status.isEmpty ? '—' : status;
    }
  }

  Future<void> _showWithdrawDialog(BuildContext context) async {
    final amountCtrl = TextEditingController();
    final cardCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        var busy = false;
        return StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: Text(ctx.tr('wlt_wd_btn')),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    ctx.tr('wlt_wd_intro'),
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: ctx.tr('wlt_wd_amount'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: cardCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: ctx.tr('wlt_wd_card'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: nameCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: ctx.tr('wlt_wd_holder'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx),
                child: Text(ctx.tr('cancel')),
              ),
              FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        final amount = int.tryParse(
                              amountCtrl.text.replaceAll(RegExp(r'\D'), ''),
                            ) ??
                            0;
                        final card = cardCtrl.text.replaceAll(RegExp(r'\D'), '');
                        final holder = nameCtrl.text.trim();
                        if (amount <= 0 || card.length < 16 || holder.isEmpty) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(
                              content: Text(ctx.tr('wlt_wd_fill_all')),
                              backgroundColor: Colors.red,
                            ),
                          );
                          return;
                        }
                        setLocal(() => busy = true);
                        try {
                          await FirebaseFunctions.instance
                              .httpsCallable('requestWalletWithdraw')
                              .call({
                            'phone': phone,
                            'amount': amount,
                            'payoutCardNumber': card,
                            'payoutCardHolder': holder,
                          });
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                context.tr('wlt_wd_sent'),
                                style: const TextStyle(color: AppColors.onPrimary),
                              ),
                              backgroundColor: AppColors.primary,
                            ),
                          );
                        } on FirebaseFunctionsException catch (e) {
                          setLocal(() => busy = false);
                          if (!ctx.mounted) return;
                          // Ega 2026-12-06: raqam tasdiqlanmagan — Telegram orqali tasdiqlash oynasi.
                          if (await handlePhoneNotVerified(ctx, e)) return;
                          if (!ctx.mounted) return;
                          ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                            content: Text(ctx.tr(_withdrawErrorKey(e))),
                            backgroundColor: Colors.red,
                          ));
                        }
                      },
                child: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(ctx.tr('submit')),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Ечиш аризалари рўйхати — оқим state'да (тезлик аудити 2-тўлқин, эга 2026-12-15): аввал панелнинг
/// ҳар build'ида (ҳар `users/{uid}` ўзгаришида) listener узилиб қайта уланарди.
class _WithdrawRequestsList extends StatefulWidget {
  const _WithdrawRequestsList({required this.uid});

  final String uid;

  @override
  State<_WithdrawRequestsList> createState() => _WithdrawRequestsListState();
}

class _WithdrawRequestsListState extends State<_WithdrawRequestsList> {
  late Stream<QuerySnapshot<Map<String, dynamic>>> _stream = _watch(widget.uid);

  static Stream<QuerySnapshot<Map<String, dynamic>>> _watch(String uid) => FirebaseFirestore.instance
      .collection('wallet_withdraw_requests')
      .where('uid', isEqualTo: uid)
      .orderBy('createdAt', descending: true)
      .limit(10)
      .snapshots();

  @override
  void didUpdateWidget(covariant _WithdrawRequestsList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uid != widget.uid) _stream = _watch(widget.uid);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _stream,
      builder: (context, snap) {
        if (snap.hasError) {
          // Хато матни (`snap.error`) фойдаланувчига кўрсатилмайди.
          return Text(
            context.tr('wlt_hist_failed'),
            style: const TextStyle(color: Colors.red, fontSize: 12),
          );
        }
        final docs = snap.data?.docs ?? [];
        if (docs.isEmpty) {
          return Text(
            context.tr('wlt_wd_none'),
            style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
          );
        }
        return Column(
          children: docs.map((d) {
            final m = d.data();
            final amount = (m['amount'] as num?)?.toInt() ?? 0;
            final status = (m['status'] ?? '').toString();
            final card = (m['payoutCardNumber'] ?? '').toString();
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                dense: true,
                title: Text(formatMoney(amount)),
                subtitle: Text(
                  [
                    WalletWithdrawPanel._statusLabel(context, status),
                    if (card.length >= 4) '****${card.substring(card.length - 4)}',
                  ].join(' · '),
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }
}
