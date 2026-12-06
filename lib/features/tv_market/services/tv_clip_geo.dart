import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../../core/brand_labels.dart';
import '../../../core/geo/geo_names.dart';
import '../../../core/service_config_holder.dart';
import '../../../core/utils/formatters.dart';
import '../../../repositories/service_config_repository.dart';
import '../../../repositories/user_repository.dart';

/// Ролик тумани — жойлаштирувчининг `users.districtId` (кеш эмас).
class TvClipGeo {
  TvClipGeo._();

  static final _labelCache = <String, String>{};

  static Future<({String districtId, String districtLabel, String regionId})>
      resolveForPublisher({String ownerPhone = ''}) async {
    final phone = canonicalPhoneId(ownerPhone);
    var districtId = '';
    if (phone.isNotEmpty) {
      try {
        final user = await UserRepository().getById(phone);
        districtId = (user?.districtId ?? '').trim();
      } catch (_) {}
    }
    if (districtId.isEmpty) {
      districtId = ServiceConfigHolder.districtId.trim();
    }
    final label = await labelFor(districtId);
    var regionId = ServiceConfigHolder.regionId.trim();
    // Эга (owner) ва жорий қурилма ҳудуди фарқли бўлиши мумкин (мас.
    // администратор бошқа фойдаланувчи номидан жойлаётганда) — шу
    // туманнинг ўз вилоятини ўқиймиз (реклама «вилоят» қамрови учун шарт).
    if (districtId.isNotEmpty) {
      try {
        final d = await ServiceConfigRepository().fetchDistrict(districtId);
        if (d != null && d.regionId.trim().isNotEmpty) {
          regionId = d.regionId.trim();
        }
      } catch (_) {}
    }
    return (
      districtId: districtId,
      districtLabel: label.isNotEmpty
          ? label
          : ServiceConfigHolder.districtLabel.trim(),
      regionId: regionId,
    );
  }

  static Future<String> labelFor(String districtId) async {
    final id = districtId.trim();
    if (id.isEmpty) return '';
    final cached = _labelCache[id];
    if (cached != null) return cached;
    try {
      final d = await ServiceConfigRepository().fetchDistrict(id);
      if (d != null) GeoNames.remember(districts: [d]);
      final raw = d?.displayName.trim() ?? '';
      final label = raw.isEmpty ? '' : BrandLabels.shortDistrictName(raw);
      _labelCache[id] = label;
      return label;
    } catch (_) {
      return '';
    }
  }

  /// Эга → туман, сеанс кеши (T2, эга 2026-12-07): лента «яна юклаш»да аввалги ҲАММА
  /// эгаларнинг `users` ҳужжати қайта ўқиларди. Туман топилмагани ҳам кешланади (`null`).
  static final Map<String, ({({String id, String label})? geo, DateTime at})> _ownerCache = {};
  static const ownerCacheTtl = Duration(minutes: 10);

  @visibleForTesting
  static void clearOwnerCache() => _ownerCache.clear();

  /// Эга телефони → жорий туман ( treyder профили). Кешдагилар қайта ўқилмайди.
  static Future<Map<String, ({String id, String label})>> resolveForOwners(
    Iterable<String> phones, {
    DateTime? now,
  }) async {
    final t = now ?? DateTime.now();
    final ids = phones
        .map(canonicalPhoneId)
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    if (ids.isEmpty) return {};
    final out = <String, ({String id, String label})>{};
    final missing = <String>[];
    for (final id in ids) {
      final hit = _ownerCache[id];
      if (hit != null && t.difference(hit.at) < ownerCacheTtl) {
        final g = hit.geo;
        if (g != null) out[id] = g;
      } else {
        missing.add(id);
      }
    }
    await Future.wait(missing.map((id) async {
      try {
        final user = await UserRepository().getById(id);
        final districtId = (user?.districtId ?? '').trim();
        final label = districtId.isEmpty ? '' : await labelFor(districtId);
        final geo = label.isEmpty ? null : (id: districtId, label: label);
        _ownerCache[id] = (geo: geo, at: t);
        if (geo != null) out[id] = geo;
      } catch (_) {
        // Бегона `users` ҳужжатини rules фақат эга/админга беради — оддий томошабинда бу ўқиш
        // доим рад этилади. Натижа «туман йўқ» деб кешланади (клипдаги туман кўрсатилади),
        // акс ҳолда ҳар юклашда яна шу рад этиладиган сўровлар кетарди.
        _ownerCache[id] = (geo: null, at: t);
      }
    }));
    return out;
  }
}
