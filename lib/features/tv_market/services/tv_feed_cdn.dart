import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/tv_clip.dart';

/// Лентани CDN'даги тайёр JSON'дан ўқийди (Phase 3, клиент ярми).
///
/// НИМА УЧУН. Илгари лента ҳар очилганда Firestore'дан ўқиларди ва
/// сўров қайтарган ҲАР ҲУЖЖАТ учун битта read кетарди (саҳифада 20 та).
/// Мазмун эса барча томошабин учун бир хил. Сервер уни ҳар 5 дақиқада
/// тайёрлаб R2'га қўяди (`functions/tv_feed.js`), клиент эса CDN'дан
/// олади: лента учун Firestore read → 0, кечикиш ~200 мс дан ~50 мс га.
///
/// ЭНГ МУҲИМ ХУСУСИЯТИ — ҚАЙТИШ ЙЎЛИ. Бу манба ИХТИЁРИЙ: JSON ҳали
/// ёзилмаган бўлса, тармоқ йиқилса, формат танилмаса ёки файл эскирган
/// бўлса, метод `null` қайтаради ва чақирувчи одатдагидек Firestore'дан
/// ўқийверади. Шунинг учун буни релиз қилиш хавфсиз: сервер builder'и
/// ишламаса ҳам лента аввалгидек ишлайди.
class TvFeedCdn {
  TvFeedCdn._();

  /// Сервердаги `R2_PUBLIC_BASE` билан бир хил бўлиши шарт
  /// (`functions/tv_clip_output.js`).
  static const String _base = 'https://video.ava-uz.com';

  /// Сервердаги `FEED_VERSION_V2` / `FEED_VERSION` (`functions/tv_feed.js`). Эга 2026-12-15 («лентада
  /// телефон бўлмасин»): аввал телефонсиз `v2` ўқилади (`ownerPhone` йўқ, `ownerUid` бор); у йўқ бўлса
  /// (сервер ҳали деплой қилинмаган ва ҳк.) — эски `v1`, у ҳам бўлмаса чақирувчи Firestore'га қайтади.
  static const String versionV2 = 'v2';
  static const String versionV1 = 'v1';

  /// `v2` топилмаса (404 ва ҳк.) шу муддат уринилмайди — ҳар саҳифада иккита сўров кетмасин.
  static const Duration v2RetryAfter = Duration(minutes: 10);
  static DateTime? _v2MissUntil;

  @visibleForTesting
  static void resetVersionMemo() => _v2MissUntil = null;

  /// Шунча эски JSON ишлатилмайди — builder тўхтаб қолган бўлиши
  /// мумкин, ундан кўра Firestore'дан янгисини олган яхши.
  static const Duration maxAge = Duration(hours: 6);

  /// Тармоқ кутиши — лента очилиши бунга қараб кечикмаслиги керак.
  static const Duration timeout = Duration(seconds: 4);

  /// Тест учун алмаштирилади.
  @visibleForTesting
  static Future<http.Response> Function(Uri url)? getOverride;

  /// Таб → сервердаги ҳовуз номи. Клиентдаги `_categoriesForTab`
  /// қайтарган рўйхатга мос келади.
  static String? tabFor(List<String>? categories) {
    if (categories == null || categories.isEmpty) return 'all';
    final s = {...categories};
    if (s.length == 1 && s.contains('news')) return 'news';
    // Эга 2026-11-19: market ҳовузи — фақат `ad` (сервер `FEED_TABS.market`). Эски 3 талик
    // рўйхат ҳам шу ҳовузга (сервер уни барибир фақат реклама билан қуради).
    if (s.length == 1 && s.contains('ad')) return 'market';
    if (s.containsAll({'product', 'service', 'ad'}) && s.length == 3) {
      return 'market';
    }
    // Нотаниш комбинация — CDN'да бундай ҳовуз йўқ.
    return null;
  }

  static Uri pageUrl(String districtId, String tab, int page, {String version = versionV1}) =>
      Uri.parse('$_base/feed/$version/$districtId/$tab/p$page.json');

  /// Битта саҳифа: аввал `v2` (телефонсиз), бўлмаса `v1`. Ололмаса — `null` (чақирувчи Firestore'га қайтади).
  static Future<TvFeedCdnPage?> fetchPage({
    required String districtId,
    required List<String>? categories,
    int page = 1,
    DateTime? now,
  }) async {
    if (districtId.isEmpty || page < 1) return null;
    final tab = tabFor(categories);
    if (tab == null) return null;
    final t = now ?? DateTime.now();
    final miss = _v2MissUntil;
    if (miss == null || !t.isBefore(miss)) {
      final v2 = await _fetchVersion(districtId: districtId, tab: tab, page: page, version: versionV2, now: t);
      if (v2.page != null) {
        _v2MissUntil = null;
        return v2.page;
      }
      // Фақат «файл йўқ» (сервер `v2` ёзмаган) эслаб қолинади; тармоқ хатосида кейинги саҳифа яна `v2`дан.
      if (v2.missing) _v2MissUntil = t.add(v2RetryAfter);
    }
    return (await _fetchVersion(districtId: districtId, tab: tab, page: page, version: versionV1, now: t)).page;
  }

  /// [missing] — сервер жавоб берди, лекин бу версия йўқ (403/404) ёки формати бошқа.
  static Future<({TvFeedCdnPage? page, bool missing})> _fetchVersion({
    required String districtId,
    required String tab,
    required int page,
    required String version,
    required DateTime now,
  }) async {
    try {
      final url = pageUrl(districtId, tab, page, version: version);
      final res = await (getOverride?.call(url) ??
          http.get(url).timeout(timeout));
      if (res.statusCode != 200) {
        return (page: null, missing: res.statusCode == 404 || res.statusCode == 403);
      }

      final body = jsonDecode(utf8.decode(res.bodyBytes));
      if (body is! Map<String, dynamic>) return (page: null, missing: true);
      if (body['v'] != version) return (page: null, missing: true);

      final builtAtMs = (body['builtAtMs'] as num?)?.toInt() ?? 0;
      if (builtAtMs <= 0) return (page: null, missing: true);
      final builtAt = DateTime.fromMillisecondsSinceEpoch(builtAtMs);
      if (now.difference(builtAt) > maxAge) return (page: null, missing: false);

      final raw = body['clips'];
      if (raw is! List) return (page: null, missing: true);
      final clips = <TvClip>[];
      for (final e in raw) {
        if (e is! Map) continue;
        final m = Map<String, dynamic>.from(e);
        final id = '${m['id'] ?? ''}';
        if (id.isEmpty) continue;
        try {
          var clip = TvClip.fromMap(id, m);
          // Эга 2026-12-15: сервер қўйган эга визиткаси — шу эга профили иловада ўқилмайди
          // (`hydrateTvPublisherNames`). Йўқ бўлса — аввалгидек ўқилади.
          final owner = TvFeedOwner.fromFeedJson(m);
          if (owner != null) clip = clip.copyWith(feedOwner: owner);
          // Телефонсиз лента (эга 2026-12-15): CDN'да эга uid'и — фақат v2 дан (v1 JSON'идаги қиймат эътиборсиз;
          // Firestore ҳужжатидаги `ownerUid` эса rules билан қулфланган — `TvClip.fromMap` ўқийди).
          final uid = m['ownerUid'];
          if (version == versionV2 && uid is String && uid.trim().isNotEmpty) {
            clip = clip.copyWith(ownerUid: uid.trim());
          } else if (version != versionV2 && clip.ownerUid.isNotEmpty) {
            clip = clip.copyWith(ownerUid: '');
          }
          clips.add(clip);
        } catch (_) {
          // Битта бузуқ ёзув бутун лентани йиқитмасин.
        }
      }

      final pages = (body['pages'] as num?)?.toInt() ?? 1;
      return (
        page: TvFeedCdnPage(
          clips: clips,
          page: (body['page'] as num?)?.toInt() ?? page,
          pages: pages,
          builtAt: builtAt,
        ),
        missing: false,
      );
    } catch (e) {
      debugPrint('[TvFeedCdn] $version/$districtId/$page: $e');
      return (page: null, missing: false);
    }
  }
}

/// CDN'дан олинган битта саҳифа.
class TvFeedCdnPage {
  const TvFeedCdnPage({
    required this.clips,
    required this.page,
    required this.pages,
    required this.builtAt,
  });

  final List<TvClip> clips;
  final int page;
  final int pages;
  final DateTime builtAt;

  bool get hasMore => page < pages;
}
