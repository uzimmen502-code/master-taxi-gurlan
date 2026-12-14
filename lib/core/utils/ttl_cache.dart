import 'dart:async';
import 'dart:collection';

/// Сеанс кеши (хотирада): калит → қиймат, [ttl] давомида янги ҳисобланади (тезлик аудити 12-14, эга 2026-12-15).
///
/// * Бир вақтдаги бир хил калитли юклашлар БИТТА сўровга бирлашади (иккинчи чақирувчи ўша натижани кутади).
/// * Хато кешланмайди — кейинги чақирув қайта уринади.
/// * [maxEntries] дан ошса энг узоқ ишлатилмагани чиқарилади (LRU).
/// * [invalidateWhere]/[clear] — ярим йўлдаги юклаш натижаси ҳам кешга ёзилмайди (эскирган маълумот қайтмасин).
///
/// Қийматлар бир нечта экранга бир хил нусхада берилади — чақирувчи уларни ЎЗГАРТИРМАСЛИГИ шарт.
class TtlCache<K, V> {
  TtlCache({required this.ttl, this.maxEntries = 32, DateTime Function()? clock}) : clock = clock ?? DateTime.now;

  final Duration ttl;
  final int maxEntries;

  /// Тест учун алмаштирилади.
  DateTime Function() clock;

  final LinkedHashMap<K, ({V value, DateTime at})> _entries = LinkedHashMap();
  final Map<K, Future<V>> _inflight = {};

  ({V value, DateTime at})? _fresh(K key) {
    final e = _entries.remove(key);
    if (e == null || clock().difference(e.at) >= ttl) return null;
    // LRU: охирги ишлатилгани — рўйхат охирида.
    _entries[key] = e;
    return e;
  }

  /// Янги қиймат бўлса — дарҳол (сўровсиз), бўлмаса `null`.
  V? peek(K key) => _fresh(key)?.value;

  /// Кешдаги янги қиймат ёки [load] натижаси (у ҳам кешга ёзилади).
  Future<V> get(K key, Future<V> Function() load) {
    final e = _fresh(key);
    if (e != null) return Future.value(e.value);
    final pending = _inflight[key];
    if (pending != null) return pending;
    late final Future<V> fut;
    fut = () async {
      try {
        final v = await Future.sync(load);
        // Юклаш пайтида [invalidateWhere]/[clear] бўлган бўлса — кешга ёзилмайди.
        if (identical(_inflight[key], fut)) {
          _entries[key] = (value: v, at: clock());
          while (_entries.length > maxEntries) {
            _entries.remove(_entries.keys.first);
          }
        }
        return v;
      } finally {
        if (identical(_inflight[key], fut)) _inflight.remove(key);
      }
    }();
    _inflight[key] = fut;
    return fut;
  }

  /// Шартга мос калитлар ўчирилади (мас. маҳсулот қўшилгач — шу бозор).
  void invalidateWhere(bool Function(K key) test) {
    _entries.removeWhere((k, _) => test(k));
    _inflight.removeWhere((k, _) => test(k));
  }

  void clear() {
    _entries.clear();
    _inflight.clear();
  }

  int get length => _entries.length;
}
