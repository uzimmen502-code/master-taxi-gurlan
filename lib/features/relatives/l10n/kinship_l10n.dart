import 'package:flutter/widgets.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../data/family_view.dart';

/// Сервер қариндошлик КОДИни (tree_kinship_codes.json, S1 §6) 3 тилда кўрсатиш. Калитлар:
/// `kin_<code>` — «сизга ким» (uz: «Укангиз»; ru: «Младший брат»), `kinp_<code>` — оддий от («ука»),
/// `kin_group_<group>`, `kin_side_<side>`. Даража рақами ҲЕЧ ҚАЧОН кўрсатилмайди (§22б, §45).
class KinshipL10n {
  KinshipL10n._();

  /// Жинсга кўра аниқроқ ёрлиғи бор кодлар (`kin_<code>_m` / `_f`): бажа/овсин, қуда/қудағай.
  static const _gendered = {'spouse_sibling_spouse', 'co_parent_in_law'};

  static String _trOr(BuildContext context, String key, String fallbackKey) {
    final s = context.tr(key);
    return s == key ? context.tr(fallbackKey) : s;
  }

  /// «Сизга ким» ёрлиғи (йўналиш рўйхати, карточка).
  static String relation(BuildContext context, FamilyRow r) {
    if (_gendered.contains(r.code) && (r.gender == 'male' || r.gender == 'female')) {
      return _trOr(context, 'kin_${r.code}_${r.gender == 'male' ? 'm' : 'f'}', 'kin_${r.code}');
    }
    return _trOr(context, 'kin_${r.code}', 'kin_relative');
  }

  /// Оддий от (жумла ичида, кичик ҳарф билан ишлатилади: «у сизни «ука» деб кўрсатган»).
  static String plain(BuildContext context, String code) => _trOr(context, 'kin_$code', 'kin_relative');

  static String group(BuildContext context, String group) => _trOr(context, 'kin_group_$group', 'kin_group_other');

  static String side(BuildContext context, String side) => _trOr(context, 'kin_side_$side', 'kin_side_other');

  /// Қўшимча белгилар: ярим ака-ука («ота бир»), иккинчи қариндошлик (`alt`, кўпи билан 1 та — кичик ёзув).
  static List<String> extras(BuildContext context, FamilyRow r) => [
        if (r.half == 'paternal') context.tr('famn_half_paternal'),
        if (r.half == 'maternal') context.tr('famn_half_maternal'),
        if (r.alt.isNotEmpty) plain(context, r.alt.first).toLowerCase(),
      ];

  /// `кк.оо.йййй`.
  static String date(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}.${two(d.month)}.${d.year}';
  }

  /// Ҳаёт йиллари: «1950–2019», фақат бири маълум — «–2019» / «1950–»; иккаласи йўқ — бўш.
  static String lifeYears(FamilyPersonInfo p) {
    final a = p.bornYear;
    final b = p.diedYear;
    if (a == null && b == null) return '';
    return '${a ?? ''}–${b ?? ''}';
  }

  /// Ҳолат қисми: вафот этган — «Вафот этган · 1950–2019»; тирик — «38 ёш». Маълумот йўқ — бўш (§22б: яширилади).
  static String lifeLine(BuildContext context, FamilyPersonInfo p, {DateTime? now}) {
    if (p.isDeceased) {
      final y = lifeYears(p);
      return y.isEmpty ? context.tr('famn_deceased') : '${context.tr('famn_deceased')} · $y';
    }
    final age = p.ageAt(now ?? DateTime.now());
    return age == null ? '' : context.tr('rel_age_years').replaceAll('{count}', '$age');
  }

  /// Рўйхат қатори остидаги матн: «Укангиз · 38 ёш» (+ «ота бир» каби белгилар). Бўш қисмлар ташланади.
  static String subtitle(BuildContext context, FamilyRow r, {DateTime? now}) => [
        relation(context, r),
        ...extras(context, r),
        lifeLine(context, r, now: now),
      ].where((s) => s.trim().isNotEmpty).join(' · ');

  /// Кўринадиган исм: исмсиз (фақат телефон билан қўшилган, I6) — «Исми киритилмаган».
  static String name(BuildContext context, FamilyPersonInfo p) =>
      p.hasName ? p.name.trim() : context.tr('famn_no_name');
}
