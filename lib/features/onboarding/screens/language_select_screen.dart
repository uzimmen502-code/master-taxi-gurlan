import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/brand_labels.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/l10n/locale_notifier.dart';
import '../../../core/service_config_holder.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/service_area_picker.dart';
import '../../../repositories/device_binding_repository.dart';
import '../../../utils/locale_utils.dart';
import 'guest_start_screen.dart';

/// Тил + туман — рўйхатдан олдин хабар ихчам экран.
/// Туман танланмаса кейинги экранга ўтилмайди (сариқ енгил огоҳлантириш).
class LanguageSelectScreen extends StatefulWidget {
  const LanguageSelectScreen({super.key});
  @override
  State<LanguageSelectScreen> createState() => _LanguageSelectScreenState();
}

class _LanguageSelectScreenState extends State<LanguageSelectScreen> {
  Locale? _selected;
  String _regionId = '';
  String _districtId = '';
  String _areaId = '';
  bool _saving = false;

  /// «Давом этиш» тумансиз босилганда — сариқ баннер.
  bool _showDistrictWarn = false;

  static const _ink = AvaLight.ink;
  static const _muted = AvaLight.ink2;
  static const _warnBg = Color(0xFFFEF9C3);
  static const _warnBorder = Color(0xFFFDE68A);
  static const _warnText = Color(0xFF854D0E);

  @override
  void initState() {
    super.initState();
    _selected = LocaleUtils.localeResolutionCallback(
          LocaleUtils.resolveFromDevice(),
          LocaleUtils.supportedAppLocales,
        ) ??
        LocaleUtils.uzCyrl;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Faqat jonli preview — saved_language "Davom etish" tasdiqlangach
      // (_confirm()) yoziladi, aks holda tuman tanlanmasdan ilova
      // o'chirilsa, keyingi ochilishda bu ekran o'tkazib yuboriladi.
      if (_selected != null && mounted) {
        context.read<LocaleNotifier>().previewLocale(_selected!);
      }
      unawaited(DeviceBindingRepository().warmup());
    });
  }

  static const _options = [
    (label: 'Özbekça', flag: '🇺🇿', locale: LocaleUtils.uzLatn),
    (label: 'Ўзбекча', flag: '🇺🇿', locale: LocaleUtils.uzCyrl),
    (label: 'Русский', flag: '🇷🇺', locale: LocaleUtils.ru),
  ];

  /// МФЙ/хизмат зонаси (`_areaId`) шарт эмас — у фақат конфигурация
  /// (қайси модуллар мавжудлиги), базада ҳали киритилмаган ҳудудлар бор.
  /// Реал МФЙ номи фойдаланувчи профилида (`AddressEditScreen`, эркин
  /// матн, ҳар доим сақланади) киритилади. Шу ерда фақат туман кифоя.
  bool get _districtReady =>
      _regionId.isNotEmpty && _districtId.isNotEmpty;

  void _onLanguageTap(Locale locale) {
    setState(() => _selected = locale);
    context.read<LocaleNotifier>().previewLocale(locale);
  }

  Future<void> _onContinuePressed() async {
    if (_saving) return;
    if (!_districtReady) {
      setState(() => _showDistrictWarn = true);
      return;
    }
    await _confirm();
  }

  Future<void> _confirm() async {
    final chosen = _selected;
    // Қатъий қулф: тумансиз навбатдаги экранга йўл йўқ.
    if (chosen == null || !_districtReady || _saving) return;
    setState(() {
      _saving = true;
      _showDistrictWarn = false;
    });
    try {
      await context.read<LocaleNotifier>().setLocale(chosen);
      await ServiceConfigHolder.applyGeo(
        regionId: _regionId,
        districtId: _districtId,
        serviceAreaId: _areaId,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('pre_onboarding_region_id', _regionId);
      await prefs.setString('pre_onboarding_district_id', _districtId);
      await prefs.setString('pre_onboarding_service_area_id', _areaId);
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        // Рўйхатдан ўтиш мажбурий эмас: аноним сессия → Бош экран (эга 2026-12-20: интро варақларисиз — тур ва
        // робот кутиб олади). Телефон орқали рўйхатдан ўтиш профилдаги CTA орқали.
        MaterialPageRoute(builder: (_) => const GuestStartScreen()),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('ob_pre_zone_save_fail'))),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [
              AvaLight.bg,
              AvaLight.surface2,
              AvaLight.line,
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  BrandLabels.brand,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryText,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  context.tr('ob_pre_title'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 14),
                Expanded(
                  child: SingleChildScrollView(
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.06),
                            blurRadius: 14,
                            offset: const Offset(0, 5),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            context.tr('language'),
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: _ink,
                            ),
                          ),
                          const SizedBox(height: 8),
                          ..._options.map((opt) {
                            final on = _selected == opt.locale;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: () => _onLanguageTap(opt.locale),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 160),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 9,
                                    ),
                                    decoration: BoxDecoration(
                                      color: on
                                          ? AvaLight.brandSoft
                                          : AvaLight.chip,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: on
                                            ? AppColors.primaryText
                                            : Colors.transparent,
                                        width: 1.4,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Text(opt.flag,
                                            style:
                                                const TextStyle(fontSize: 18)),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            opt.label,
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w700,
                                              color: on
                                                  ? AppColors.primaryText
                                                  : _ink,
                                            ),
                                          ),
                                        ),
                                        if (on)
                                          const Icon(Icons.check_circle,
                                              color: AppColors.primaryText,
                                              size: 20),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),
                          const SizedBox(height: 10),
                          Divider(
                            height: 1,
                            color: _muted.withValues(alpha: 0.18),
                          ),
                          const SizedBox(height: 12),
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: _showDistrictWarn
                                ? const EdgeInsets.all(8)
                                : EdgeInsets.zero,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: _showDistrictWarn
                                    ? _warnBorder
                                    : Colors.transparent,
                                width: 1.5,
                              ),
                              color: _showDistrictWarn
                                  ? _warnBg.withValues(alpha: 0.35)
                                  : Colors.transparent,
                            ),
                            child: ServiceAreaPicker(
                              showRegionDropdown: true,
                              showAreaDropdown: false,
                              districtLabel: context.tr('ob_pre_district'),
                              onChanged: (r, d, a) {
                                setState(() {
                                  _regionId = r;
                                  _districtId = d;
                                  _areaId = a;
                                  if (r.isNotEmpty && d.isNotEmpty) {
                                    _showDistrictWarn = false;
                                  }
                                });
                              },
                            ),
                          ),
                          AnimatedSize(
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeOutCubic,
                            child: _showDistrictWarn
                                ? Padding(
                                    padding: const EdgeInsets.only(top: 10),
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 10,
                                      ),
                                      decoration: BoxDecoration(
                                        color: _warnBg,
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(color: _warnBorder),
                                      ),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const Icon(
                                            Icons.info_outline_rounded,
                                            size: 18,
                                            color: _warnText,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              context.tr(
                                                'ob_pre_district_required',
                                              ),
                                              style: const TextStyle(
                                                color: _warnText,
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                                height: 1.35,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 50,
                  child: ElevatedButton(
                    // Тугма доим босилади; тумансиз — баннер, ўтиш йўқ.
                    onPressed: _saving ? null : _onContinuePressed,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.buttonFill,
                      foregroundColor: AppColors.onPrimary,
                      disabledBackgroundColor:
                          AppColors.primaryDark.withValues(alpha: 0.35),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: _saving
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              color: AppColors.onPrimary,
                              strokeWidth: 2,
                            ),
                          )
                        : Text(
                            context.tr('ob_pre_continue'),
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 16,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
