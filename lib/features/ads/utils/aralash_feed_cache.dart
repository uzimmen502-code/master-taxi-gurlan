import 'package:flutter/foundation.dart';

import '../../../core/utils/ttl_cache.dart';

/// Аралаш бозори манбалари — сеанс кеши (тезлик аудити 12-14, P0-7; эга 2026-12-15 «2-тўлқин»).
///
/// Аввал экран ҲАР очилганда AVA, дўкон, Хитой, Улгуржи ва Уй-жой рўйхатлари кешсиз қайта ўқиларди
/// (≈600–820 ҳужжат). Энди ҳар манба [ttl] давомида хотирада: шу оралиқда қайта очилса — сўров йўқ, рўйхат
/// биринчи кадрдаёқ ([peek]). Хато кешланмайди. Эълонлар оқими (`AdsRepository.searchScoped`) — тирик
/// listener, бу кешга кирмайди.
class AralashFeedCache {
  AralashFeedCache._();

  /// Уй тасмаси кеши (`HomeShopFeed.ttl`) билан бир хил ойна.
  static const ttl = Duration(minutes: 2);

  static final TtlCache<String, Object> _cache = TtlCache(ttl: ttl, maxEntries: 16);

  static const platform = 'platform';
  static const shop = 'shop';
  static const china = 'china';
  static const ulgurji = 'ulgurji';

  /// Уй-жой — Аралаш ҳудуди бўйича ([GeoScope.key]).
  static String realty(String scopeKey) => 'realty|$scopeKey';

  /// Тест учун: ҳақиқий сўров ўрнига (калит бўйича).
  @visibleForTesting
  static Future<Object> Function(String key)? debugLoader;

  @visibleForTesting
  static set debugClock(DateTime Function() clock) => _cache.clock = clock;

  @visibleForTesting
  static void debugReset() {
    _cache
      ..clear()
      ..clock = DateTime.now;
    debugLoader = null;
  }

  /// Кешдаги янги рўйхат (сўровсиз) ёки `null`.
  static T? peek<T extends Object>(String key) => _cache.peek(key) as T?;

  /// Кешдаги янги рўйхат ёки [loader] натижаси.
  static Future<T> load<T extends Object>(String key, Future<T> Function() loader) async {
    final dbg = debugLoader;
    return await _cache.get(key, dbg == null ? loader : () => dbg(key)) as T;
  }

  /// Маҳсулот қўшилгач: кейинги очилишда шу манба сервердан.
  static void invalidate(String key) => _cache.invalidateWhere((k) => k == key);
}
