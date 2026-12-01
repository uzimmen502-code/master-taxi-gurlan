import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_share.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/navigation/app_home_route.dart';
import '../data/qr_login_api.dart';
import '../qr_login_codes.dart';
import '../services/qr_login_flow.dart';
import '../services/qr_web_auth.dart';

/// Web: «Компьютерда AVA'га кириш» — QR (2 дақ., ўзи янгиланади), телефон сканерлаб тасдиқлайди.
///
/// Ҳолатни арзон кузатиш: `qr_login_watch/{watchId}` ҳужжатига битта listener (1 ўқиш + ҳар
/// ўзгаришда 1). Token Firestore'да йўқ — `approved` бўлгач `qrLoginConsume` (бир марталик).
class QrWebLoginScreen extends StatefulWidget {
  const QrWebLoginScreen({super.key, this.api, this.onSignedIn});

  final QrLoginApi? api;

  /// Тестлар учун; сукут — Firebase sign-in + бош саҳифа.
  final Future<void> Function(BuildContext context, QrConsumeResult result)? onSignedIn;

  @override
  State<QrWebLoginScreen> createState() => _QrWebLoginScreenState();
}

class _QrWebLoginScreenState extends State<QrWebLoginScreen> {
  late final QrLoginFlow _flow = QrLoginFlow(
    api: widget.api ?? FirebaseQrLoginApi(),
    onConsumed: (r) async {
      if (!mounted) return;
      final done = widget.onSignedIn ?? _defaultSignedIn;
      await done(context, r);
    },
  );

  @override
  void initState() {
    super.initState();
    _flow.addListener(_onFlow);
    unawaited(_flow.begin());
  }

  void _onFlow() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _flow.removeListener(_onFlow);
    _flow.dispose();
    super.dispose();
  }

  static Future<void> _defaultSignedIn(BuildContext context, QrConsumeResult r) async {
    await QrWebAuth.completeSignIn(r);
    if (context.mounted) pushAppHome(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: Text(context.tr('qrl_web_title'))),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _qrBox(context),
                const SizedBox(height: 20),
                _step(context, 1, 'qrl_web_step1'),
                _step(context, 2, 'qrl_web_step2'),
                _step(context, 3, 'qrl_web_step3'),
                const SizedBox(height: 14),
                Text(
                  context.tr('qrl_web_note'),
                  style: TextStyle(fontSize: 12.5, height: 1.35, color: c.ink2),
                ),
                // Эга 2026-11-29: чегара серверда (user 7); сон серверникидан — эски серверда кўринмайди.
                if ((_flow.qr?.maxSessions ?? 0) > 0) ...[
                  const SizedBox(height: 6),
                  Text(
                    context.tr('qrl_web_limit_note').replaceAll('{max}', '${_flow.qr!.maxSessions}'),
                    key: const ValueKey('qrl_web_limit_note'),
                    style: TextStyle(fontSize: 12.5, height: 1.35, color: c.ink2),
                  ),
                ],
                // Эга 2026-12-01: компьютерда рақам билан кириш/рўйхатдан ўтиш йўқ — иловаси
                // йўқ одам аввал телефонга ўрнатади.
                const SizedBox(height: 18),
                Divider(color: c.line, height: 1),
                const SizedBox(height: 12),
                Text(
                  context.tr('qrl_web_no_app'),
                  key: const ValueKey('qrl_web_no_app'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13.5, height: 1.35, color: c.ink2),
                ),
                TextButton(
                  key: const ValueKey('qrl_web_install'),
                  onPressed: () => launchUrl(Uri.parse(kAvaPlayStoreUrl), mode: LaunchMode.externalApplication),
                  child: Text(context.tr('qrl_web_install'), style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _qrBox(BuildContext context) {
    final qr = _flow.qr;
    Widget inner;
    if (_flow.loading && qr == null) {
      inner = const SizedBox(height: 240, child: Center(child: CircularProgressIndicator()));
    } else if (_flow.stopped || qr == null) {
      inner = SizedBox(
        height: 240,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              context.tr(_flow.errorKey ?? 'qrl_web_expired'),
              key: const ValueKey('qrl_status_text'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              key: const ValueKey('qrl_refresh'),
              onPressed: _flow.loading ? null : _flow.refresh,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(context.tr('qrl_web_refresh')),
            ),
          ],
        ),
      );
    } else {
      final busy = _flow.busy;
      inner = Stack(
        alignment: Alignment.center,
        children: [
          Opacity(
            opacity: busy ? 0.15 : 1,
            child: QrImageView(
              key: const ValueKey('qrl_qr'),
              data: qr.qrPayload,
              size: 240,
              backgroundColor: Colors.white,
            ),
          ),
          if (busy)
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 12),
                Text(
                  context.tr(_flow.state == QrWatchState.approved ? 'qrl_web_signing_in' : 'qrl_web_scanned'),
                  key: const ValueKey('qrl_status_text'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
        ],
      );
    }
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.ava.line),
      ),
      child: Center(child: inner),
    );
  }

  Widget _step(BuildContext context, int n, String key) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 12,
            backgroundColor: AppColors.primary,
            child: Text('$n', style: const TextStyle(fontSize: 12, color: AppColors.onPrimary, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(context.tr(key), style: const TextStyle(fontSize: 14.5, height: 1.35))),
        ],
      ),
    );
  }
}
