import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/locale_utils.dart';

/// Тил файли (`assets/lang/<код>.json`, ~0,5–0,65 МБ) байтлари → калит/матн картаси. Юқори даражадаги функция —
/// `compute` (фон isolate) учун.
@visibleForTesting
Map<String, String> decodeLangJson(Uint8List bytes) {
  final raw = json.decode(utf8.decode(bytes)) as Map<String, dynamic>;
  return raw.map((key, value) => MapEntry(key, value.toString()));
}

class AppLocalizations {
  final Locale locale;
  Map<String, String> _localizedStrings = {};

  AppLocalizations(this.locale);

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
  _AppLocalizationsDelegate();

  // ───── Тил файли кеши (тезлик аудити 2026-12-14 P0 «Илова очилиши», эга 2026-12-15) ─────
  // Аввал ~650 КБ JSON ҳар юклашда UI оқимида декод қилинарди (`shouldReload` доим `true` эди — MaterialApp ҳар
  // қайта қурилганда яна). Энди: файл фон isolate'да декод қилинади, натижа тил бўйича илова давомида БИТТА
  // ([strings] — `OfflineL10n` ҳам шуни ишлатади); `main()` уни `runApp` дан олдин бошлаб қўяди ([preload]).

  static final Map<String, Map<String, String>> _cache = {};
  static final Map<String, ({Zone zone, Future<Map<String, String>?> future})> _inflight = {};

  /// Декодер (тест учун алмаштирилади). Сукут — фон isolate ([decodeLangJson]).
  @visibleForTesting
  static Future<Map<String, String>> Function(Uint8List bytes) decoder =
      (bytes) => compute(decodeLangJson, bytes, debugLabel: 'lang_json');

  /// [langCode] (`uz_Cyrl` / `uz_Latn` / `ru`) матнлари — кешдан (синхрон `SynchronousFuture`) ёки файлдан.
  /// Файл ўқилмаса — `null` (кешга ёзилмайди, кейинги чақирувда яна уринилади).
  ///
  /// Бир вақтдаги чақирувлар битта ўқишга бирлашади — фақат ўша [Zone] ичида (тестлар ҳар бири ўз вақт зонасида:
  /// бошқа тестда бошланиб тугамаган фьючерс кутилмасин).
  static Future<Map<String, String>?> strings(String langCode) {
    final hit = _cache[langCode];
    if (hit != null) return SynchronousFuture(hit);
    final running = _inflight[langCode];
    if (running != null && identical(running.zone, Zone.current)) return running.future;
    late final Future<Map<String, String>?> f;
    f = _read(langCode).whenComplete(() {
      if (identical(_inflight[langCode]?.future, f)) _inflight.remove(langCode);
    });
    _inflight[langCode] = (zone: Zone.current, future: f);
    return f;
  }

  static Future<Map<String, String>?> _read(String langCode) async {
    try {
      final data = await rootBundle.load('assets/lang/$langCode.json');
      final map = await decoder(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      _cache[langCode] = map;
      return map;
    } catch (e) {
      debugPrint('[l10n] LANG_FILE_LOAD_FAILED $langCode: $e');
      return null;
    }
  }

  /// `main()` да (биринчи кадрдан олдин, кутилмайди): тил файли Firebase ишга тушаётган пайтда фонда декод бўлади —
  /// MaterialApp қурилганда тайёр (тил биринчи кадрданоқ, бўш ойна йўқ).
  static void preload(Locale locale) => unawaited(strings(LocaleUtils.contentLangCode(locale)));

  /// Кешдаги матнлар (бўлса) — тармоқсиз, синхрон.
  static Map<String, String>? cachedStrings(String langCode) => _cache[langCode];

  @visibleForTesting
  static void resetCacheForTest() {
    _cache.clear();
    _inflight.clear();
    decoder = (bytes) => compute(decodeLangJson, bytes, debugLabel: 'lang_json');
  }

  Future<bool> load() async {
    final strings = await AppLocalizations.strings(LocaleUtils.contentLangCode(locale));
    // Файл топилмаса, default матнлар ишлатилади
    _localizedStrings = strings ?? _defaultStrings;
    return true;
  }

  /// Кешда бўлса — шу заҳоти (Localizations синхрон юклайди, бирорта кадр кутилмайди).
  bool _loadCached() {
    final hit = _cache[LocaleUtils.contentLangCode(locale)];
    if (hit == null) return false;
    _localizedStrings = hit;
    return true;
  }

  String translate(String key) {
    return _localizedStrings[key] ?? _defaultStrings[key] ?? key;
  }

  /// `context.tr('key')` uchun qisqa yo‘l.
  static String tr(BuildContext context, String key) {
    return of(context)?.translate(key) ?? key;
  }

  // ===== DEFAULT МАТНЛАР (файл бўлмаса ишлатилади) =====
  static const Map<String, String> _defaultStrings = {
    // Асосий
    'app_name': 'AVA',
    'ok': 'OK',
    'cancel': 'Бекор қилиш',
    'save': 'Сақлаш',
    'close': 'Ёпиш',
    'yes': 'Ҳа',
    'no': 'Йўқ',
    'loading': 'Юкланмоқда...',
    'error': 'Хатолик',
    'success': 'Муваффақият',

    // Навигация
    'taxi': 'Такси',
    'intercity_taxi': 'Ш.Такси',
    'bread': 'Нон буюртма',
    'profile': 'Профил',

    // Маҳаллий такси
    'from': 'Қаердан',
    'to': 'Қаерга',
    'enter_address': 'Манзилни киритинг',
    'optional': 'ихтиёрий',
    'gps_location': 'GPS жойлашув',
    'search_driver': 'Ҳайдовчи қидириш',
    'searching': 'Қидирилмоқда...',
    'driver_found': 'Ҳайдовчи топилди',
    'driver_not_found': 'Ҳайдовчи топилмади',
    'cancel_search': 'Бекор қилиш',
    'taxi_type': 'Такси тури',
    'alone_taxi': 'Алоҳида машина',
    'alone_taxi_desc': 'Бутун машина сизники',
    'route_taxi': 'Маршрут такси',
    'route_taxi_desc': 'Бошқалар билан бирга',
    'saved_places': 'Сақланган манзиллар',
    'add_place': 'Манзил қўшиш',
    'place_name': 'Манзил номи',
    'max_places': 'Максимум 6 та манзил сақлаш мумкин',
    'gps_denied': 'GPS рухсати берилмади',
    'gps_denied_forever': 'GPS рухсати рад этилган. Созламалардан рухсат беринг',
    'gps_detected': 'Жойлашув аниқланди',
    'gps_error': 'GPS аниқланмади. Қайта уриниб кўринг',

    // Такси карточкалари
    'driver': 'Ҳайдовчи',
    'car': 'Автомобил',
    'rating': 'Рейтинг',
    'plate': 'Дав. рақами',
    'distance': 'Масофа',
    'arrival_time': 'Келиш вақти',
    'phone': 'Телефон',
    'status': 'Ҳолат',
    'accepted': 'қабул қилди',
    'book': 'БРОН',
    'call': 'ҚЎНҒИРОҚ',
    'cancel_ride': 'БЕКОР ҚИЛИШ',
    'km': 'км',
    'min': 'дақ',
    'sum': 'сўм',
    'seats': 'Бўш ўрин',
    'parcel': 'Жўнатма',
    'radius': 'Радиус',
    'found': 'Топилган',

    // Шаҳарлараро такси
    'intercity': 'Шаҳарлараро',
    'passengers': 'Йўловчилар',
    'today': 'Бугун',
    'tomorrow': 'Эртага',
    'search_rides': 'РЕЙСЛАРНИ ҚИДИРИШ',
    'departure_time': 'Жўнаш вақти',
    'no_rides': 'Рейслар топилмади',
    'select_district': 'Тошкент туманини танланг',

    // Нон
    'bread_order': 'Нон буюртма',
    'cart': 'Сават',
    'cart_empty': 'Сават бўш',
    'add_to_cart': 'Қўшиш',
    'total': 'Жами',
    'order': 'Буюртма бериш',
    'baking': 'Ёпиб бериш',
    'ready': 'Тайёр',
    'added_to_cart': 'саватга қўшилди',

    // Овқат
    'menu': 'Меню',
    'categories': 'Категориялар',
    'all': 'Барчаси',
    'hot_dishes': 'Иссиқ таомлар',
    'soups': 'Шўрвалар',
    'salads': 'Салатлар',
    'drinks': 'Ичимликлар',
    'delivery_time': 'Етказиш вақти',
    'delivery_address': 'Етказиш манзили',
    'place_order': 'Буюртма бериш',
    'order_placed': 'Буюртма қабул қилинди',
    'min_order': 'Минимал буюртма',
    'free_delivery': 'Бепул етказиш',
    'piece': 'дона',

    // Профил
    'profile_photo': 'Профил расми',
    'take_photo': 'Расмни босинг',
    'gallery': 'Галереядан',
    'camera': 'Камерадан олиш',
    'delete_photo': 'Расмни ўчириш',
    'photo_source': 'Расмни қаердан олиш?',
    'name': 'Исм',
    'phone_number': 'Телефон рақами',
    'settings': 'Созламалар',
    'language': 'Тил',

    // Харита
    'select_location': 'Манзил танлаш',
    'confirm': 'Тасдиқлаш',
    'recent_places': 'Сўнгги манзиллар',
    'selected_address': 'Танланган манзил',
    'tap_to_select': 'Харитага босинг',
  };
}

// ===== DELEGATE =====
class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) {
    return locale.languageCode == 'ru' || locale.languageCode == 'uz';
  }

  @override
  Future<AppLocalizations> load(Locale locale) {
    final localizations = AppLocalizations(locale);
    // Кешда бор (main() олдиндан юклаган ёки аввал очилган тил) — синхрон: биринчи кадрданоқ тўғри тилда.
    if (localizations._loadCached()) return SynchronousFuture(localizations);
    return localizations.load().then((_) => localizations);
  }

  /// Тил файллари илова ишлаётганда ўзгармайди; тил алмашса Localizations барибир қайта юклайди
  /// (аввал `true` эди — MaterialApp ҳар қайта қурилганда 650 КБ қайта декод қилинарди).
  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}