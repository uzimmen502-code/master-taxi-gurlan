import 'formatters.dart';

/// Шаҳарлараро қатнов — ЁШ ОРАЛИҒИ (эга 2026-12-19: «ёшни кўрсатиш қолсин»).
///
/// Аниқ ёш ёки туғилган сана рейс ҳужжатига ЁЗИЛМАЙДИ (CLAUDE.md 40-банд) — фақат оралиқ ва фақат розилик
/// берган фойдаланувчиники (`users/{uid}.showAgeRange == true`).
///
/// ЯГОНА РЎЙХАТ — уч нусха БИР ХИЛ (тестлар бир хил чегараларни текширади):
///   илова  шу файл
///   сервер functions/intercity_age_range.js (`AGE_RANGES`, `ageRangeOf`)
///   rules  firestore.rules `rideAgeRanges()`
///
/// Оралиқлар (PROPOSED): 18-24 · 25-34 · 35-44 · 45-54 · 55+. 18 дан кичик, сана йўқ/нотўғри ёки ёш > 120 →
/// оралиқ йўқ (кўрсатилмайди).
///
/// Ҳужжат майдонлари (`intercity_drivers/{id}`):
///   `driverAgeRange`     — ҳайдовчи иловаси ёзади (розилик бўлса), rules қиймат ва розиликни текширади;
///   `passengerAgeRanges` — {оралиқ: сон}, фақат сервер (`updateDriverGenderStats`), ҳар бронь = 1 киши.
abstract final class RideAgeRange {
  /// Калитлар (кўрсатиш тартиби). ASCII дефис — сервер ва rules билан бир хил.
  static const List<String> keys = ['18-24', '25-34', '35-44', '45-54', '55+'];

  static const int minAge = 18;
  static const int maxAge = 120;

  /// `users/{uid}` даги розилик майдони.
  static const String consentField = 'showAgeRange';

  /// Тўлиқ ёш → оралиқ калити ёки `null`.
  static String? ofAge(int? age) {
    if (age == null || age < minAge || age > maxAge) return null;
    if (age <= 24) return '18-24';
    if (age <= 34) return '25-34';
    if (age <= 44) return '35-44';
    if (age <= 54) return '45-54';
    return '55+';
  }

  /// Туғилган сана (`YYYY-MM-DD` ёки `D.M.YYYY`) → оралиқ ёки `null`.
  static String? fromBirthDate(String birthDate, {DateTime? now}) =>
      ofAge(ageFromBirthDate(birthDate, now: now));

  /// Розилик ва сана бўйича кўрсатиладиган оралиқ: розилик фақат `true`.
  static String? consented({required Object? consent, required String birthDate, DateTime? now}) =>
      consent == true ? fromBirthDate(birthDate, now: now) : null;

  static bool isKey(Object? v) => v is String && keys.contains(v);

  /// Ҳужжатдаги қиймат → ҳақиқий калит ёки `null` (эски/бузилган қиймат кўрсатилмайди).
  static String? parseKey(Object? v) => isKey(v) ? v as String : null;

  /// `passengerAgeRanges` → калит тартибида, фақат ҳақиқий калит ва мусбат бутун сон.
  static Map<String, int> parseCounts(Object? raw) {
    if (raw is! Map) return const {};
    final out = <String, int>{};
    for (final k in keys) {
      final v = raw[k];
      if (v is num && v == v.roundToDouble() && v > 0 && v <= 99) out[k] = v.toInt();
    }
    return out;
  }

  /// Кўрсатиш: `25-34` → `25–34` (en dash), `55+` ўзгармайди.
  static String label(String key) => key.replaceAll('-', '–');

  /// «25–34 (1), 45–54 (1)» — йўловчилар қатори учун.
  static String countsLabel(Map<String, int> counts) =>
      [for (final e in counts.entries) '${label(e.key)} (${e.value})'].join(', ');

  /// Розилик варағи кўрсатиладими: ҳали жавоб йўқ ва туғилган сана тўғри, ёш ≥ 18
  /// (спец: «Туғилган сана киритилмаган бўлса — варақ чиқмайди»).
  static bool shouldAsk({required Object? storedConsent, required String birthDate, DateTime? now}) =>
      storedConsent is! bool && fromBirthDate(birthDate, now: now) != null;
}
