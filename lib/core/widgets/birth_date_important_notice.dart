import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n_extension.dart';
import '../theme/app_theme.dart';

/// «Муҳим эслатма!» — туғилган санани киритишдан ОЛДИН катта оқ ойна (эга 2026-12-25: «рўйхатдан ўтишларида,
/// туғилган санасини киритишдан олдин катта ойнада оқ фонда чиройли шрифтларда … барчага, бир марта»).
///
/// Матн — эганинг сўзлари (`birth_notice_*`, уч тилда). Қурилмада БИР МАРТА: [birthDateNoticeSeenPrefsKey].
/// Ишлатилиши: рўйхатдан ўтиш экрани (сана майдони биринчи марта танланганда) ва профил экрани (сана ҳали
/// киритилмаган фойдаланувчи календарни очганда) — санани киритишнинг иккала йўли.
const birthDateNoticeSeenPrefsKey = 'birth_date_important_notice_seen';

/// Эслатма ҳали кўрсатилмаганми (шу қурилмада).
Future<bool> birthDateNoticePending() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getBool(birthDateNoticeSeenPrefsKey) != true;
}

bool _noticeOpen = false;

/// Эслатмани кўрсатади ва ёпилгач «кўрилди» деб белгилайди. Бир вақтда иккинчи ойна очилмайди.
Future<void> showBirthDateImportantNotice(BuildContext context) async {
  if (_noticeOpen) return;
  _noticeOpen = true;
  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const BirthDateImportantNoticeDialog(),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(birthDateNoticeSeenPrefsKey, true);
  } finally {
    _noticeOpen = false;
  }
}

/// Сана майдони [focus] фокус олганда чақирилади (рўйхатдан ўтиш): эслатма ҳали кўрилмаган бўлса — клавиатура ўрнига
/// ойна, ёпилгач фокус майдонга қайтади (дарҳол ёзиш мумкин). Аввал кўрилган бўлса — фокусга тегилмайди.
Future<void> showBirthDateNoticeBeforeTyping(BuildContext context, FocusNode focus) async {
  if (!await birthDateNoticePending() || !context.mounted) return;
  focus.unfocus();
  await showBirthDateImportantNotice(context);
  if (context.mounted) focus.requestFocus();
}

/// Катта оқ ойна: белги, сарлавҳа, эслатма матни, илтимос ва «Тушунарли» тугмаси.
class BirthDateImportantNoticeDialog extends StatelessWidget {
  const BirthDateImportantNoticeDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      key: const ValueKey('birth_notice_dialog'),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 12,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 480, maxHeight: size.height * 0.9),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(26, 30, 26, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 84,
                height: 84,
                decoration: const BoxDecoration(color: AvaLight.brandSoft, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: const Icon(Icons.cake_rounded, size: 44, color: AvaLight.brand),
              ),
              const SizedBox(height: 20),
              Text(
                context.tr('birth_notice_title'),
                key: const ValueKey('birth_notice_title'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: AvaFont.family,
                  fontSize: 27,
                  height: 1.2,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                  color: AvaLight.brandText,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                context.tr('birth_notice_body'),
                key: const ValueKey('birth_notice_body'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: AvaFont.family,
                  fontSize: 18,
                  height: 1.55,
                  fontWeight: FontWeight.w500,
                  color: AvaLight.ink,
                ),
              ),
              const SizedBox(height: 18),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  color: AvaLight.brandSoft,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  context.tr('birth_notice_request'),
                  key: const ValueKey('birth_notice_request'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontFamily: AvaFont.family,
                    fontSize: 18,
                    height: 1.45,
                    fontWeight: FontWeight.w700,
                    color: AvaLight.ink,
                  ),
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 56,
                child: FilledButton(
                  key: const ValueKey('birth_notice_ok'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.buttonFill, // илованинг асосий тугма ранги (app_colors_usage_test)
                    foregroundColor: AvaLight.brandInk,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    textStyle: const TextStyle(
                      fontFamily: AvaFont.family,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(context.tr('understand')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
