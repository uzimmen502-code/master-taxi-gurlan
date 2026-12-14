import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../utils/locale_utils.dart';

/// Repository va push matnlari uchun kontekstsiz tarjima.
///
/// Foydalanuvchi tanlagan til (`SharedPreferences`) yoki qurilma tili bo'yicha
/// `assets/lang/*.json` dan o'qiladi.
class OfflineL10n {
  OfflineL10n._();

  static Locale? _cachedLocale;
  static Map<String, String>? _strings;

  /// Til o'zgarganda chaqiriladi — keyingi `tr()` yangi JSON yuklaydi.
  static void invalidate() {
    _cachedLocale = null;
    _strings = null;
  }

  static Future<String> tr(String key) async {
    final locale = await LocaleUtils.effectiveLocale();
    await _ensureLoaded(locale);
    return _strings![key] ?? key;
  }

  static Future<void> _ensureLoaded(Locale locale) async {
    if (_strings != null && _cachedLocale == locale) return;
    _cachedLocale = locale;

    // Илова матнлари билан БИТТА карта (тезлик аудити 2026-12-14, эга 2026-12-15): файл қайта декод қилинмайди.
    _strings = await AppLocalizations.strings(LocaleUtils.contentLangCode(locale)) ?? const {};
  }
}
