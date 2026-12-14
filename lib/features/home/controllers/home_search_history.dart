import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../ads/utils/ad_search_text.dart';

/// Бош саҳифа қидируви тарихи (эга 2026-12-14, AI пуфакча v2, 4d-банд): ФАҚАТ шу қурилмада (SharedPreferences),
/// серверга юборилмайди. Сўров фойдаланувчи қидирувни ЮБОРГАНДА ёки натижани ОЧГАНДА ёзилади (ҳар ҳарфда эмас).
/// Охирги [kMax] та ТУРЛИ сўров, энг янгиси биринчи. Бир хиллик — [normalize] бўйича (катта-кичик ҳарф, кирилл/лотин,
/// o‘/oʻ/ö шакллари фарқ қилмайди). Ишлатувчи — AI пуфакча хабари «Сиз қидирган «…» — …да энг арзони …».
class HomeSearchHistory {
  HomeSearchHistory({Future<SharedPreferences> Function()? prefs}) : _prefs = prefs ?? SharedPreferences.getInstance;

  final Future<SharedPreferences> Function() _prefs;

  static const kPrefKey = 'home_search_history_v1';
  static const kMax = 10;

  /// Сақланадиган сўров узунлиги (белги) — ундан узуни қирқилади.
  static const kMaxLength = 60;

  /// Бундан қисқа сўров ёзилмайди (қидирувнинг ўзи ҳам 2 белгидан бошлайди).
  static const kMinLength = 2;

  static final _spaces = RegExp(r'\s+');

  /// Кўрсатиш шакли: четлари кесилган, оралиқлар битта, [kMaxLength] гача.
  static String clean(String q) {
    final s = q.trim().replaceAll(_spaces, ' ');
    return s.length > kMaxLength ? s.substring(0, kMaxLength).trimRight() : s;
  }

  /// Солиштириш калити: кичик ҳарф, янги лотин (ö ğ ş ç) ва тутуқ белгилари эски шаклга, кирилл → лотин
  /// ([AdSearchText.toLatin] — мавжуд қидирув ёрдамчиси).
  static String normalize(String q) => AdSearchText.toLatin(clean(q));

  /// Тоза функция: [q] ни бошига қўшади (аввалги шу сўров олиб ташланади), [kMax] тагача.
  static List<String> push(List<String> list, String q) {
    final c = clean(q);
    if (c.length < kMinLength) return list;
    final key = normalize(c);
    final out = <String>[c];
    for (final s in list) {
      if (out.length >= kMax) break;
      if (normalize(s) != key) out.add(s);
    }
    return out;
  }

  /// Сақланган қиймат бузуқ бўлса (тури бошқа, бўш қаторлар, такрор) — тозаланган рўйхат (26-банд).
  static List<String> parse(Object? raw) {
    if (raw is! List) return const [];
    var out = <String>[];
    for (final s in raw.reversed) {
      if (s is String) out = push(out, s);
    }
    return out;
  }

  Future<List<String>> load() async {
    try {
      return parse((await _prefs()).getStringList(kPrefKey));
    } catch (e) {
      debugPrint('[HomeSearchHistory] SEARCH_HISTORY_READ_FAILED: $e');
      return const [];
    }
  }

  /// Хато — фақат логда (қидирувнинг ўзига таъсир қилмайди).
  Future<void> record(String q) async {
    try {
      final p = await _prefs();
      final next = push(parse(p.getStringList(kPrefKey)), q);
      await p.setStringList(kPrefKey, next);
    } catch (e) {
      debugPrint('[HomeSearchHistory] SEARCH_HISTORY_WRITE_FAILED: $e');
    }
  }

  Future<void> clear() async {
    try {
      await (await _prefs()).remove(kPrefKey);
    } catch (e) {
      debugPrint('[HomeSearchHistory] SEARCH_HISTORY_CLEAR_FAILED: $e');
    }
  }
}
