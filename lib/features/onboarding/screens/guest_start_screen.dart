import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../../core/brand_labels.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import '../../../services/anon_session_service.dart';
import '../../../shared/navigation/app_home_route.dart';
import '../../qr_login/data/qr_login_api.dart' show QrLoginApi;
import '../../qr_login/widgets/qr_web_login_entry.dart';

/// Меҳмон кириши (эга 2026-12-20: «Иловани илк бор ўрнатиш орқали киришда АВА Танишув моделини умуман ўчириб ташла,
/// чунки бу вазифа аллақачон Робот функциясига ўтган») — аввалги 7 варақли интро ўрнига: «Тил ва туман»дан кейин
/// (ва ҳақиқий биринчи очилишда) варақларсиз аноним сессия (мавжуд [AnonSessionService]) → бош экран (у ерда тур
/// ва робот кутиб олади).
///
/// Сессия яратилмаса (тармоқ) — «Қайта уриниш»; бош экранга сессиясиз кирилмайди. Вебда — QR орқали кириш тугмаси
/// ҳам (ҳисоби бор ҳамкор; сервер OFF бўлса кўринмайди); меҳмон учун QR — профилдаги «Кириш» орқали ҳам
/// (`OnboardingScreen` вебда — `QrWebLoginScreen`).
class GuestStartScreen extends StatefulWidget {
  const GuestStartScreen({super.key, this.createSession, this.openHome, this.qrApi, this.qrForceWeb = false});

  /// Тест учун: сессия яратиш (`true` — сессия бор). Сукут — [avaGuestCreateSession].
  final Future<bool> Function()? createSession;

  /// Тест учун: бош экранни очиш. Сукут — [pushAppHome].
  final void Function(BuildContext context)? openHome;

  /// Тест учун (QR кириш тугмаси).
  final QrLoginApi? qrApi;
  final bool qrForceWeb;

  @override
  State<GuestStartScreen> createState() => _GuestStartScreenState();
}

/// Аноним сессия — мавжуд хизмат орқали (`anon_sessions/{uid}` ҳам ўша ерда); натижа — Firebase Auth сессияси борми.
Future<bool> avaGuestCreateSession() async {
  try {
    await AnonSessionService().ensureAnonymousSession();
  } catch (e) {
    debugPrint('[GuestStart] GUEST_SESSION_FAILED: $e');
  }
  return FirebaseAuth.instance.currentUser != null;
}

class _GuestStartScreenState extends State<GuestStartScreen> {
  bool _busy = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_start()));
  }

  Future<void> _start() async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    var ok = false;
    try {
      ok = await (widget.createSession ?? avaGuestCreateSession)();
    } catch (e) {
      debugPrint('[GuestStart] GUEST_SESSION_FAILED: $e');
    }
    if (!mounted) return;
    if (ok) {
      debugPrint('[GuestStart] session ok -> home');
      (widget.openHome ?? pushAppHome)(context);
      return;
    }
    debugPrint('[GuestStart] GUEST_SESSION_NONE -> retry');
    setState(() {
      _busy = false;
      _failed = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [AvaLight.bg, AvaLight.surface2, AvaLight.line],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 20),
            child: Column(
              children: [
                Text(
                  BrandLabels.brand,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryText,
                    letterSpacing: 0.5,
                  ),
                ),
                Expanded(
                  child: Center(
                    child: _failed
                        ? Column(mainAxisSize: MainAxisSize.min, children: [
                            Text(
                              context.tr('guest_start_failed'),
                              key: const ValueKey('guest_start_failed'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AvaLight.ink),
                            ),
                            const SizedBox(height: 16),
                            SizedBox(
                              width: double.infinity,
                              height: 50,
                              child: ElevatedButton(
                                key: const ValueKey('guest_start_retry'),
                                onPressed: () => unawaited(_start()),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.buttonFill,
                                  foregroundColor: AppColors.onPrimary,
                                  elevation: 0,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                ),
                                child: Text(
                                  context.tr('ob_retry'),
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                                ),
                              ),
                            ),
                          ])
                        : const CircularProgressIndicator(
                            key: ValueKey('guest_start_wait'),
                            color: AppColors.primaryText,
                          ),
                  ),
                ),
                // Веб: ҳисоби бор ҳамкор телефондаги QR орқали киради (сервер OFF — кўринмайди).
                QrWebLoginEntry(api: widget.qrApi, forceWeb: widget.qrForceWeb),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
