import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../../core/geo/geo_districts_cache.dart' show chunksOf;

/// AVAGram лайк кўзгуси (эга 2026-12-15, «қил»): `users/{likerId}/liked_tv_clips/{clipId}` — сервер ёзадиган нусха
/// (`onTvClipLikeWritten` триггери + `tools/backfill_liked_tv_clips.js`; ҳақиқат манбаи — `tv_clips/{id}/likes/{me}`).
/// Лента ойнасидаги лайк ҳолати сақланганлар (`saved_tv_clips`) каби 30 тадан БИТТА `documentId in` сўрови билан
/// ўқилади (аввал ҳар клипга битта ҳужжат). Rules: кўзгуни фақат эгаси ўқийди, клиент ёзмайди.
const kTvLikedMirrorCollection = 'liked_tv_clips';

/// Firestore `in` чеклови.
const kTvLikedMirrorChunk = 30;

/// Байроқ `config/tv_feed.likedMirrorRead` (эга 2026-12-15): `true` бўлсагина кўзгу ўқилади; ҳужжат/майдон йўқ,
/// бошқа қиймат ёки ўқиш хатоси — ЎЧИҚ (бугунги йўл). `config/*` ҳаммага ўқилади, фақат админ ёзади (rules) —
/// эга Firestore консолидан релизсиз ёқади/ўчиради. Тартиб: rules → функция → backfill → текширув → шу байроқ.
///
/// Лайк юраги байроқни КУТМАЙДИ: қиймат маълум бўлмаса (жараёндаги биринчи чақирув) — ўчиқ деб бугунги йўл
/// ишлайди, байроқ фонда ўқилади; [refreshAfter]дан эски бўлса ҳам охирги қиймат ишлатилиб, фонда янгиланади.
/// Нархи: жараёнга ~10 дақиқада 1 ўқиш.
abstract final class TvLikedMirrorFlag {
  static const docPath = 'config/tv_feed';
  static const field = 'likedMirrorRead';
  static const refreshAfter = Duration(minutes: 10);

  static bool? _value;
  static DateTime? _at;
  static Future<void>? _inflight;

  /// Тест учун: берилса Firestore ўқилмайди.
  @visibleForTesting
  static Future<bool> Function()? debugFetchOverride;

  /// Ҳужжат маълумотидан қиймат — фақат айнан `true` ёқади.
  static bool parse(Map<String, dynamic>? data) => data?[field] == true;

  /// Жорий қиймат (синхрон); керак бўлса фонда янгилайди.
  static bool current({FirebaseFirestore? db}) {
    final at = _at;
    if (at == null || DateTime.now().difference(at) > refreshAfter) {
      _inflight ??= _refresh(db).whenComplete(() => _inflight = null);
    }
    return _value ?? false;
  }

  /// Фондаги ўқишни кутиш (тест учун).
  @visibleForTesting
  static Future<void> debugSettle() => _inflight ?? Future.value();

  static Future<void> _refresh(FirebaseFirestore? db) async {
    try {
      final override = debugFetchOverride;
      final v = override != null
          ? await override()
          : parse((await (db ?? FirebaseFirestore.instance).doc(docPath).get()).data());
      _value = v;
      _at = DateTime.now();
    } catch (e) {
      // Хато кешланмайди: аввалги қиймат қолади (йўқ бўлса — ўчиқ), кейинги чақирувда қайта уринилади.
      debugPrint('[TvLikedMirror] flag: $e');
    }
  }

  @visibleForTesting
  static void debugReset() {
    _value = null;
    _at = null;
    _inflight = null;
    debugFetchOverride = null;
  }

  @visibleForTesting
  static void debugSet(bool v) {
    _value = v;
    _at = DateTime.now();
  }
}

/// Шу қурилмада яқинда босилган лайклар (сервер тасдиқлаган натижа). Кўзгуни сервер триггери ~сониялар кечикиб
/// янгилайди — шу орада (ёки ўқиш лайк босилишидан олдин кетиб, кейин қайтса) эски кўзгу маҳаллий ҳолатни
/// бузмасин: [keepFor] ичида маҳаллий натижа кўзгудан устун. Фақат кўзгу йўлида қўлланади.
abstract final class TvRecentLikeToggles {
  static const keepFor = Duration(minutes: 5);
  static final _items = <String, ({bool liked, DateTime at})>{};

  static String _key(String likerId, String clipId) => '$likerId/$clipId';

  static void record({required String likerId, required String clipId, required bool liked, DateTime? now}) {
    if (likerId.isEmpty || clipId.isEmpty) return;
    final t = now ?? DateTime.now();
    _items.removeWhere((_, v) => t.difference(v.at) > keepFor);
    _items[_key(likerId, clipId)] = (liked: liked, at: t);
  }

  /// [fromMirror] + яқинда босилганлар — фақат сўралган [ids] учун.
  static Set<String> overlay({
    required String likerId,
    required Iterable<String> ids,
    required Set<String> fromMirror,
    DateTime? now,
  }) {
    final t = now ?? DateTime.now();
    final out = {...fromMirror};
    for (final id in ids) {
      final v = _items[_key(likerId, id)];
      if (v == null || t.difference(v.at) > keepFor) continue;
      if (v.liked) {
        out.add(id);
      } else {
        out.remove(id);
      }
    }
    return out;
  }

  @visibleForTesting
  static void debugReset() => _items.clear();
}

/// Лайк ҳолати манбасини танлайди (эга 2026-12-15).
///  - [mirrorOn] `false` → [perClip] (бугунги йўл, ўзгаришсиз).
///  - `true` → кўзгу: ҳар [kTvLikedMirrorChunk] тага БИТТА [queryMirror] (параллел), устига яқинда босилганлар.
///    Кўзгу ўқилмаса (масалан rules ҳали deploy қилинмаган) — [perClip] (бугунги йўл).
Future<Set<String>> tvResolveLikedClipIds({
  required String likerId,
  required List<String> ids,
  required bool mirrorOn,
  required Future<Iterable<String>> Function(List<String> part) queryMirror,
  required Future<Set<String>> Function() perClip,
}) async {
  if (!mirrorOn || ids.isEmpty) return perClip();
  final found = <String>{};
  try {
    await Future.wait(chunksOf(ids, kTvLikedMirrorChunk).map((part) async {
      found.addAll(await queryMirror(part));
    }));
  } catch (e) {
    debugPrint('[TvLikedMirror] query: $e');
    return perClip();
  }
  return TvRecentLikeToggles.overlay(likerId: likerId, ids: ids, fromMirror: found);
}
