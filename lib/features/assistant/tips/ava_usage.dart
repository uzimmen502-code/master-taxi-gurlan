import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Тошкент календар куни рақами (UTC+5, ёзги вақт йўқ) — кунлар фарқи шу бутун сонлардан ҳисобланади.
int avaTashkentDay(DateTime now) =>
    (now.toUtc().millisecondsSinceEpoch + 5 * Duration.millisecondsPerHour) ~/ Duration.millisecondsPerDay;

/// Бўлим неча марта очилган ва охирги марта қайси куни ([avaTashkentDay]).
@immutable
class AvaSectionUse {
  const AvaSectionUse(this.count, this.lastDay);

  final int count;
  final int lastDay;

  @override
  bool operator ==(Object other) => other is AvaSectionUse && other.count == count && other.lastDay == lastDay;

  @override
  int get hashCode => Object.hash(count, lastDay);

  @override
  String toString() => 'AvaSectionUse($count, $lastDay)';
}

/// Ҳисоб калити: бўлим; экран аниқ модулни билса (битта бўлимга бир нечта модул — 6 тоифали бозор битта `markets`
/// бўлими) — `<бўлим>:<модул>`. Ёзувчи ([AvaGuideHub.enter]) ва ўқувчи (`ava_tips.dart` — `AvaTipSpec.usageKey`)
/// шу БИР шаклни ишлатади.
String avaUsageKey(String section, [String? module]) => module == null || module.isEmpty ? section : '$section:$module';

/// Бўлим очилишлари ҳисоби (эга 2026-12-26 «розиман»): ФАҚАТ қурилмада — серверга юборилмайди, Firestore'га
/// ёзилмайди, телефон алмашса нолдан бошланади. Робот шундан «ҳали очилмаган» ва «унутилган» бўлимларни билади
/// (`ava_tips.dart`). Ягона ёзувчи — [AvaGuideHub.enter] (ҳар бўлим экрани кирганда уни чақиради).
/// Ҳар амал try/catch — хусусий ойна ёки тозаланган маълумотда ҳам илова ишлайверади.
class AvaUsageStore {
  const AvaUsageStore();

  static const kKey = 'ava_usage_v1';

  /// Сақланадиган калитлар чегараси (нотўғри чақирув хотирани тўлдирмасин). Энг кўпи: 28 бўлим
  /// (`kAvaGuideSections`) + ҳар тоифали бозорнинг ўз калити ([avaUsageKey]; таксономия намунаси v7 да 7 бозор) = 35.
  static const kMaxSections = 64;

  static Map<String, AvaSectionUse> decode(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return const {};
      final out = <String, AvaSectionUse>{};
      for (final e in j.entries) {
        final v = e.value;
        if (e.key is! String || v is! List || v.length < 2 || v[0] is! int || v[1] is! int) continue;
        if ((v[0] as int) <= 0) continue;
        out[e.key as String] = AvaSectionUse(v[0] as int, v[1] as int);
      }
      return out;
    } catch (e) {
      debugPrint('[AvaUsage] DECODE_FAILED: $e');
      return const {};
    }
  }

  static String encode(Map<String, AvaSectionUse> m) =>
      jsonEncode({for (final e in m.entries) e.key: [e.value.count, e.value.lastDay]});

  Future<Map<String, AvaSectionUse>> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      return decode(p.getString(kKey));
    } catch (e) {
      debugPrint('[AvaUsage] PREFS_READ_FAILED: $e');
      return const {};
    }
  }

  /// Бўлим очилди: ҳисоб +1, охирги кун — бугун. Ўқиш ва қийматни янгилаш бир синхрон бўлакда (оралиқда `await`
  /// йўқ; `setString` хотирадаги нусхани дарҳол янгилайди) — кетма-кет икки чақирув бир-бирини йўқотмайди.
  Future<void> opened(String section, DateTime now) async {
    if (section.isEmpty) return;
    try {
      final p = await SharedPreferences.getInstance();
      final m = Map<String, AvaSectionUse>.of(decode(p.getString(kKey)));
      if (!m.containsKey(section) && m.length >= kMaxSections) return;
      m[section] = AvaSectionUse((m[section]?.count ?? 0) + 1, avaTashkentDay(now));
      await p.setString(kKey, encode(m));
    } catch (e) {
      debugPrint('[AvaUsage] PREFS_WRITE_FAILED: $e');
    }
  }
}
