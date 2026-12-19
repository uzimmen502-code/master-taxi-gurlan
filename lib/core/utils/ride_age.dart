import 'formatters.dart';

/// Шаҳарлараро қатнов — АНИҚ ЁШ (бутун йил). Эга 2026-12-19: «фойдаланувчиларнинг аниқ ёши кўрсатилсин —
/// бу мени талабим»; «Фойдаланувчилар розилигини ҳам олиб ташла» (розилик майдони/варағи йўқ).
///
/// Ёш туғилган санаси тўғри ва 18..99 ёшдаги ҳар бир ҳайдовчи/йўловчи учун кўрсатилади. Туғилган сананинг
/// ЎЗИ рейс ва бронь ҳужжатига ЁЗИЛМАЙДИ (CLAUDE.md 40-банд) — фақат ҳисобланган ёш.
///
/// ЯГОНА ЧЕГАРА 18..99 — уч нусха БИР ХИЛ (тестлар бир хил чегараларни текширади):
///   илова  шу файл
///   сервер functions/intercity_age.js (`MIN_AGE`, `MAX_AGE`, `shownAgeFromBirthDate`)
///   rules  firestore.rules `rideAgeOk()`
/// 18 дан кичик, сана йўқ/нотўғри ёки ёш > 99 → кўрсатилмайди.
///
/// Ҳужжат майдонлари (`intercity_drivers/{id}`):
///   `driverAge`     — ҳайдовчи иловаси ўз рейсига ёзади (`RideAgeRepository.syncDriverRide`), rules 18..99;
///   `passengerAges` — фаол бронлар эгаларининг ёши (ўсиш тартибида), ФАҚАТ сервер, ҳар бронь = 1 киши.
abstract final class RideAge {
  static const int minAge = 18;
  static const int maxAge = 99;

  /// Кўрсатиладиган ёшми (18..99).
  static bool isShown(int? age) => age != null && age >= minAge && age <= maxAge;

  /// Туғилган сана (`YYYY-MM-DD` ёки `D.M.YYYY`) → кўрсатиладиган ёш ёки `null`.
  static int? fromBirthDate(String birthDate, {DateTime? now}) {
    final age = ageFromBirthDate(birthDate, now: now);
    return isShown(age) ? age : null;
  }

  /// Ҳужжатдаги қиймат → кўрсатиладиган ёш ёки `null` (бузилган/чегарадан ташқари қиймат кўрсатилмайди).
  static int? parse(Object? v) {
    if (v is! num || v != v.roundToDouble()) return null;
    final a = v.toInt();
    return isShown(a) ? a : null;
  }

  /// `passengerAges` → фақат кўрсатиладиган ёшлар, ўсиш тартибида. Эски рейс / бузилган қиймат → бўш.
  static List<int> parseList(Object? raw) {
    if (raw is! List) return const [];
    final out = <int>[];
    for (final v in raw) {
      final a = parse(v);
      if (a != null) out.add(a);
    }
    out.sort();
    return List.unmodifiable(out);
  }

  /// «25, 41» — йўловчилар қатори учун.
  static String listLabel(List<int> ages) => ages.join(', ');
}
