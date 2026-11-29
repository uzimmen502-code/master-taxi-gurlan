import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../qr_login/data/qr_login_api.dart';
import '../../qr_login/qr_login_codes.dart';
import '../../qr_login/services/qr_login_flow.dart';

/// Admin panel kirish ekrani: «QR орқали кириш» (ega 2026-11-29, «2»-variant) — PIN'siz.
///
/// Ilova QR ekrani bilan bir xil holat mashinasi ([QrLoginFlow], target `admin`); farqi — matnlar
/// admin panel uslubida (panel l10n'siz, kirilcha — mavjud admin ekranlari kabi) va natija
/// [onSignedIn] (`AdminAuthService.signInWithQr`) ga beriladi.
class AdminQrLoginPanel extends StatefulWidget {
  const AdminQrLoginPanel({super.key, required this.onSignedIn, this.api});

  /// Token olingach; `null` — panel ochildi, aks holda xato matni.
  final Future<String?> Function(QrConsumeResult result) onSignedIn;
  final QrLoginApi? api;

  @override
  State<AdminQrLoginPanel> createState() => _AdminQrLoginPanelState();
}

/// Admin panel matnlari (`qrl_*` holat kalitlari → kirilcha). Server xom kodi ko'rsatilmaydi (§25).
String adminQrText(String key) {
  switch (key) {
    case 'qrl_disabled':
      return 'QR орқали кириш ҳозирча ёпиқ. Пастда телефон рақам + PIN билан киринг.';
    case 'qrl_err_invalid':
    case 'qrl_web_expired':
      return 'QR код муддати тугади. Янги QR кодни олинг.';
    case 'qrl_err_used':
      return 'Бу QR код ишлатилган ёки муддати тугаган. Янги QR кодни олинг.';
    case 'qrl_err_rate':
      return 'Жуда кўп уриниш бўлди. Бироздан кейин қайта уриниб кўринг.';
    case 'qrl_err_admin_role':
      return 'Тасдиқлаган телефон ҳисобида админ панел роли йўқ.';
    case 'qrl_web_rejected':
      return 'Телефонда рад этилди.';
    case 'qrl_web_scanned':
      return 'Телефонда «Ҳа, админ панелга кириш» ни босинг…';
    case 'qrl_web_signing_in':
      return 'Админ панел очилмоқда…';
    default:
      return 'Киришни якунлаб бўлмади. Қайта уриниб кўринг.';
  }
}

class _AdminQrLoginPanelState extends State<AdminQrLoginPanel> {
  String? _signInError;

  late final QrLoginFlow _flow = QrLoginFlow(
    api: widget.api ?? FirebaseQrLoginApi(),
    target: kQrTargetAdmin,
    onConsumed: (r) async {
      final err = await widget.onSignedIn(r);
      if (err != null) {
        _signInError = err;
        throw const QrLoginException('ADMIN_SIGN_IN_FAILED');
      }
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

  void _refresh() {
    _signInError = null;
    _flow.refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(Icons.qr_code_2_rounded, color: Colors.red.shade700),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'QR орқали кириш',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'PIN керак эмас — админ роли бор AVA телефонингиз билан тасдиқланг.',
          style: TextStyle(color: Colors.grey.shade700, height: 1.3),
        ),
        const SizedBox(height: 14),
        Center(child: _qrBox()),
        const SizedBox(height: 14),
        _step(1, 'Телефонингизда AVA иловасини очинг (рақам боғланган асосий телефон).'),
        _step(2, 'Кабинет → «Компьютерда кириш» → «QR кодни сканерлаш».'),
        _step(3, 'Шу QR кодга тутинг ва «Ҳа, админ панелга кириш» ни босинг.'),
        const SizedBox(height: 4),
        Text(
          'Браузер ёпилса ёки 15 дақиқа фаоллик бўлмаса — панелдан чиқилади. '
          'Телефондан «Компьютерда кириш» бўлимида исталган пайт чиқариш мумкин.',
          style: TextStyle(fontSize: 12, color: Colors.grey.shade600, height: 1.35),
        ),
        // Ega 2026-11-29: bitta raqam bilan 10 tagacha admin panel; son serverdan (yagona manba).
        if ((_flow.qr?.maxSessions ?? 0) > 0) ...[
          const SizedBox(height: 4),
          Text(
            'Битта рақам билан ${_flow.qr!.maxSessions} тагача компьютерда админ панел очиш мумкин; '
            'ундан ошса — энг эски кириш ёпилади.',
            key: const ValueKey('admin_qr_limit_note'),
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600, height: 1.35),
          ),
        ],
      ],
    );
  }

  Widget _qrBox() {
    final qr = _flow.qr;
    const size = 220.0;
    Widget inner;
    if (_flow.loading && qr == null) {
      inner = const SizedBox(width: size, height: size, child: Center(child: CircularProgressIndicator()));
    } else if (_flow.stopped || qr == null) {
      inner = SizedBox(
        width: size,
        height: size,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              _signInError ?? adminQrText(_flow.errorKey ?? 'qrl_web_expired'),
              key: const ValueKey('admin_qr_status'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('admin_qr_refresh'),
              onPressed: _flow.loading ? null : _refresh,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Янги QR код'),
            ),
          ],
        ),
      );
    } else {
      final busy = _flow.busy;
      inner = SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Opacity(
              opacity: busy ? 0.12 : 1,
              child: QrImageView(
                key: const ValueKey('admin_qr_code'),
                data: qr.qrPayload,
                size: size,
                backgroundColor: Colors.white,
              ),
            ),
            if (busy)
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 10),
                  Text(
                    adminQrText(_flow.state == QrWatchState.approved ? 'qrl_web_signing_in' : 'qrl_web_scanned'),
                    key: const ValueKey('admin_qr_status'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.red.shade200, width: 1.5),
      ),
      child: inner,
    );
  }

  Widget _step(int n, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 11,
            backgroundColor: Colors.red.shade700,
            child: Text('$n', style: const TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 14, height: 1.35))),
        ],
      ),
    );
  }
}
