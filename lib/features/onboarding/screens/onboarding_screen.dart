import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/brand_labels.dart';
import '../../../core/theme/app_theme.dart';
import '../../../l10n/app_localizations.dart';
import '../../../repositories/user_repository.dart';
import '../controllers/onboarding_controller.dart';
import '../widgets/birth_date_input_formatter.dart';
import '../../../core/widgets/birth_date_important_notice.dart';
import '../widgets/device_binding_conflict_sheet.dart';
import '../../../repositories/device_binding_repository.dart';
import '../../qr_login/screens/qr_web_login_screen.dart';
import '../../qr_login/widgets/qr_web_login_entry.dart';
import 'onboarding_bootstrap_screen.dart';
import '../../assistant/floating/ava_bubble_controller.dart' show AvaBubbleScope;

/// Ихчам онбординг: исм + телефон → fingerprint bind → Home.
class OnboardingScreen extends StatelessWidget {
  const OnboardingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // Веб: рақам билан кириш ва рўйхатдан ўтиш йўқ — фақат телефондаги QR (эга 2026-12-01).
    if (kIsWeb) return AvaBubbleScope(hidden: true, child: const QrWebLoginScreen());
    return AvaBubbleScope(hidden: true, child: ChangeNotifierProvider<OnboardingController>(
      create: (ctx) {
        final c = OnboardingController(
          userRepo: ctx.read<UserRepository>(),
        );
        unawaited(c.loadPreselectedGeo());
        c.prefetchFingerprint();
        return c;
      },
      child: const _OnboardingView(),
    ));
  }
}

class _OnboardingView extends StatefulWidget {
  const _OnboardingView();

  @override
  State<_OnboardingView> createState() => _OnboardingViewState();
}

class _OnboardingViewState extends State<_OnboardingView> {
  static const _ink = AvaLight.ink;
  static const _muted = AvaLight.ink2;
  static const _green = AppColors.primaryText;

  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _birthDateCtrl = TextEditingController();

  /// Туғилган сана майдони: биринчи марта танланганда «Муҳим эслатма!» (эга 2026-12-25; қурилмада бир марта).
  final _birthFocus = FocusNode();
  bool _birthNoticeChecked = false;

  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _phoneCtrl.text = '+998 ';
    _phoneCtrl.addListener(_enforcePhonePrefix);
    _birthDateCtrl.addListener(() => context
        .read<OnboardingController>()
        .setBirthDate(_birthDateCtrl.text));
    _birthFocus.addListener(_onBirthFocus);
  }

  /// Санани киритишдан ОЛДИН эслатма: майдон фокус олганда (босиш ёки клавиатурадаги «кейинги»). Эслатма
  /// ёпилгач фокус майдонга қайтади. Аввал кўрилган бўлса — фокусга тегилмайди.
  Future<void> _onBirthFocus() async {
    if (!_birthFocus.hasFocus || _birthNoticeChecked) return;
    _birthNoticeChecked = true;
    await showBirthDateNoticeBeforeTyping(context, _birthFocus);
  }

  void _enforcePhonePrefix() {
    if (!_phoneCtrl.text.startsWith('+998 ')) {
      _phoneCtrl.text = '+998 ';
      _phoneCtrl.selection = TextSelection.fromPosition(
          TextPosition(offset: _phoneCtrl.text.length));
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _birthDateCtrl.dispose();
    _birthFocus.dispose();
    super.dispose();
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      // `msg` — tayyor matn yoki controller kaliti (`ob_ctl_*`); noma'lum
      // kalit o'zi qaytadi, shuning uchun ikkalasi uchun ham xavfsiz.
      content: Text(AppLocalizations.of(context)?.translate(msg) ?? msg),
      backgroundColor: Colors.red.shade700,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ));
  }

  Future<void> _next() async {
    final c = context.read<OnboardingController>();
    final loc = AppLocalizations.of(context)!;

    final err = c.validate(name: _nameCtrl.text, phone: _phoneCtrl.text);
    if (err != null) {
      _showError(loc.translate(err));
      return;
    }
    final raw = _phoneCtrl.text.trim();
    setState(() => _isLoading = true);
    try {
      final ok = await c.checkPhoneDeviceLock(raw);
      if (!ok || !mounted) {
        final result = c.lastBindingResult;
        final snap = c.fingerprintSnapshot;
        final conflict = result != null &&
            snap != null &&
            (result.status == DeviceBindingStatus.phoneBoundOtherDevice ||
                result.status == DeviceBindingStatus.deviceBoundOtherPhone ||
                result.status == DeviceBindingStatus.blocked);
        if (conflict && mounted) {
          final transferred = await showDeviceBindingConflictSheet(
            context: context,
            result: result,
            phone: raw,
            name: _nameCtrl.text,
            snapshot: snap,
            controller: c,
          );
          if (transferred || !mounted) return;
        }
        final stepErr = c.phoneStepError;
        if (stepErr != null && mounted && !conflict) {
          _showError(loc.translate(stepErr) == stepErr
              ? stepErr
              : loc.translate(stepErr));
        }
        return;
      }

      // Token checkDeviceBinding жавобида бўлса — шу ерда sign-in (2-чи CF йўқ).
      final sessionOk = await c.establishPhoneSession(raw);
      if (!sessionOk || !mounted) {
        final err = c.consumeError();
        if (err != null && mounted) _showError(err);
        return;
      }

      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute<void>(
          builder: (_) => ChangeNotifierProvider<OnboardingController>.value(
            value: c,
            child: OnboardingBootstrapScreen(
              name: _nameCtrl.text,
              phone: raw,
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final c = context.watch<OnboardingController>();

    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [AvaLight.bg, AvaLight.surface2, AvaLight.line],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Text(
                  BrandLabels.brand,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryText,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              Expanded(child: _pageIdentity(loc, c)),
              _footer(c, loc),
            ],
          ),
        ),
      ),
    );
  }

  Widget _footer(OnboardingController c, AppLocalizations loc) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
      child: SizedBox(
        height: 52,
        width: double.infinity,
        child: ElevatedButton(
          onPressed: c.isSubmitting || c.isCheckingDevice || _isLoading
              ? null
              : _next,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.buttonFill,
            foregroundColor: AppColors.onPrimary,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          child: c.isSubmitting || c.isCheckingDevice || _isLoading
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.onPrimary,
                  ),
                )
              : Text(
                  loc.translate('continue'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
        ),
      ),
    );
  }

  // ── Page 0 ───────────────────────────────────────────────────────────
  Widget _pageIdentity(AppLocalizations loc, OnboardingController c) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Image.asset(
                  'assets/images/ava_logo_mark.png',
                  height: 42,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.high,
                ),
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 12),
                  width: 1,
                  height: 26,
                  color: _green.withValues(alpha: 0.35),
                ),
                Text(
                  loc.translate('ob_platform_for_you'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: AppColors.primaryText.withValues(alpha: 0.9),
                    letterSpacing: 0.2,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            loc.translate('ob_meet_title'),
            style: const TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: _ink,
            ),
          ),
          const SizedBox(height: 16),
          // Веб: ҳисоби бор бўлса — рақам киритмасдан телефондаги QR орқали (сервер OFF — кўринмайди).
          const QrWebLoginEntry(),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _field(
                  controller: _nameCtrl,
                  hint: loc.translate('enter_name'),
                  icon: Icons.person_outline,
                  inputType: TextInputType.name,
                ),
                const SizedBox(height: 12),
                _field(
                  controller: _phoneCtrl,
                  hint: loc.translate('enter_phone'),
                  icon: Icons.phone_outlined,
                  inputType: TextInputType.phone,
                  formatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[\d\+\s]')),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  loc.translate('ob_phone_bind_warning'),
                  style: const TextStyle(
                    fontSize: 12.5,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                    color: _muted,
                  ),
                ),
                if (c.phoneStepError != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    c.phoneStepError!.startsWith('ob_')
                        ? loc.translate(c.phoneStepError!)
                        : c.phoneStepError!,
                    style: TextStyle(color: Colors.red.shade700, fontSize: 13),
                  ),
                ],
                if (c.isCheckingDevice || _isLoading) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(color: _green),
                  const SizedBox(height: 8),
                  Text(
                    loc.translate('ob_device_linking'),
                    style: const TextStyle(
                      fontSize: 13,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                      color: _muted,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Text(
                  loc.translate('ob_gender_label'),
                  key: const ValueKey('ob_gender_label'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _muted,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _genderPill(
                          c, 'male', '👨', loc.translate('gender_male')),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _genderPill(
                          c, 'female', '👩', loc.translate('gender_female')),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  loc.translate('ob_birth_enter'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _muted,
                  ),
                ),
                const SizedBox(height: 8),
                _field(
                  controller: _birthDateCtrl,
                  focusNode: _birthFocus,
                  hint: loc.translate('ob_birth_input_hint'),
                  icon: Icons.cake_outlined,
                  inputType: TextInputType.number,
                  formatters: [BirthDateInputFormatter()],
                ),
                const SizedBox(height: 10),
                _benefit(
                  icon: '🎂',
                  text: loc.translate('ob_birth_benefit'),
                  warm: true,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _card({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.07),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _benefit({
    required String icon,
    required String text,
    bool warm = false,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: warm
              ? const [Color(0xFFFFF8E1), AvaLight.brandSoft]
              : const [AvaLight.surface2, AvaLight.brandSoft],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: warm
              ? const Color(0x338D6E00)
              : const Color(0x331565C0),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(icon, style: const TextStyle(fontSize: 18)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                fontWeight: FontWeight.w600,
                color: warm ? const Color(0xFF5D4037) : const Color(0xFF1A3A5C),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _genderPill(
    OnboardingController c,
    String value,
    String emoji,
    String label,
  ) {
    final on = c.gender == value;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => c.setGender(value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: on ? AvaLight.brandSoft : AvaLight.chip,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: on ? _green : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Column(
            children: [
              Text(emoji, style: const TextStyle(fontSize: 22)),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: on ? AppColors.primaryText : _ink,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    required TextInputType inputType,
    List<TextInputFormatter>? formatters,
    FocusNode? focusNode,
  }) {
    return TextField(
      controller: controller,
      focusNode: focusNode,
      keyboardType: inputType,
      inputFormatters: formatters,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: _ink),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 13),
        prefixIcon: Icon(icon, color: _green),
        filled: true,
        fillColor: AvaLight.chip,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: _green, width: 1.5),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      ),
    );
  }

}
