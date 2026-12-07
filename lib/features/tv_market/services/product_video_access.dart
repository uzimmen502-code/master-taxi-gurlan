import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

/// `getProductVideoAccess` жавоби (эга 2026-12-07): маҳсулот шаклларида 10 сониялик видео плиткаси
/// кўринсинми. Босқич (`off|internal|pilot|public`) ва рўйхатларни сервер ҳал қилади.
class ProductVideoAccess {
  const ProductVideoAccess({required this.enabled, this.stage = 'off', this.maxSeconds = 10});

  static const disabled = ProductVideoAccess(enabled: false);

  final bool enabled;
  final String stage;
  final int maxSeconds;

  static ProductVideoAccess fromResponse(Object? data) {
    if (data is! Map || data['ok'] != true) return disabled;
    final m = data['maxSeconds'];
    return ProductVideoAccess(
      enabled: data['enabled'] == true,
      stage: '${data['stage'] ?? 'off'}',
      maxSeconds: m is num ? m.toInt() : 10,
    );
  }
}

/// Маҳсулот видеоси байроғи — callable + ~10 дақиқалик кеш. Ҳар қандай хато → ўчиқ (fail closed):
/// шакллар бугунгидек ишлайди.
abstract final class ProductVideoAccessService {
  static const cacheTtl = Duration(minutes: 10);

  static ProductVideoAccess? _cached;
  static DateTime? _cachedAt;
  static Future<ProductVideoAccess>? _inflight;

  /// Тест учун: берилса callable чақирилмайди.
  @visibleForTesting
  static Future<ProductVideoAccess> Function()? debugFetchOverride;

  /// Кешдаги қиймат (бўлмаса `null`) — синхрон чизиш учун.
  static ProductVideoAccess? get cached {
    final at = _cachedAt;
    if (_cached == null || at == null) return null;
    if (DateTime.now().difference(at) > cacheTtl) return null;
    return _cached;
  }

  static Future<ProductVideoAccess> get({bool refresh = false}) {
    final c = refresh ? null : cached;
    if (c != null) return Future.value(c);
    return _inflight ??= _fetch().whenComplete(() => _inflight = null);
  }

  static Future<bool> enabled() async => (await get()).enabled;

  static Future<ProductVideoAccess> _fetch() async {
    ProductVideoAccess v;
    try {
      final override = debugFetchOverride;
      if (override != null) {
        v = await override();
      } else {
        final res = await FirebaseFunctions.instance.httpsCallable('getProductVideoAccess').call<Object?>();
        v = ProductVideoAccess.fromResponse(res.data);
      }
    } catch (e) {
      // Хато кешланмайди: кейинги очилишда қайта сўралади (вақтинча тармоқ узилиши 10 дақиқа ёпмасин).
      debugPrint('[ProductVideo] access: $e');
      return ProductVideoAccess.disabled;
    }
    _cached = v;
    _cachedAt = DateTime.now();
    return v;
  }

  @visibleForTesting
  static void debugReset() {
    _cached = null;
    _cachedAt = null;
    _inflight = null;
    debugFetchOverride = null;
  }

  /// Тест/макет учун кешни тўғридан-тўғри қўйиш.
  @visibleForTesting
  static void debugSet(ProductVideoAccess v) {
    _cached = v;
    _cachedAt = DateTime.now();
  }
}
