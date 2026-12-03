import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../../core/geo/geo_context.dart';
import '../../../models/user_address.dart';
import '../../../shared/widgets/wallet_topup_ui.dart' show walletPhoneId;

/// Супермаркет етказиш манзили (эга 2026-12-03: «харитада нуқта бўлсин, манзиллар сақлансин, курьерга координата
/// борсин»). Сақлаш — фойдаланувчининг ўз ҳужжатида `users/{id}.smAddresses` (rules: эга/админ ўқийди, эга ёзади;
/// 40-банд — бошқаларга кўринмайди). Ҳамён/роль майдонларига тегмайди.
class SmSavedAddress {
  const SmSavedAddress({
    required this.districtId,
    this.regionId = '',
    this.regionLabel = '',
    this.districtLabel = '',
    this.mahalla = '',
    this.street = '',
    this.house = '',
    this.landmark = '',
    this.phone = '',
    this.lat,
    this.lng,
  });

  final String districtId;
  final String regionId;
  final String regionLabel;
  final String districtLabel;
  final String mahalla;
  final String street;
  final String house;
  final String landmark;
  final String phone;
  final double? lat;
  final double? lng;

  bool get hasPin => lat != null && lng != null && !(lat == 0 && lng == 0);

  /// Расмийлаштиришдаги туман ([GeoArea]) — шу манзил танланганда.
  GeoArea get area => GeoArea(regionId: regionId, districtId: districtId, regionLabel: regionLabel, districtLabel: districtLabel);

  /// Чип матни: маҳалла, кўча, уй (бўлмаса — туман).
  String get title {
    final s = [mahalla, street, house].where((x) => x.trim().isNotEmpty).join(', ');
    return s.isNotEmpty ? s : districtLabel;
  }

  Map<String, dynamic> toMap() => {
        'districtId': districtId,
        if (regionId.isNotEmpty) 'regionId': regionId,
        if (regionLabel.isNotEmpty) 'regionLabel': regionLabel,
        if (districtLabel.isNotEmpty) 'districtLabel': districtLabel,
        if (mahalla.isNotEmpty) 'mahalla': mahalla,
        if (street.isNotEmpty) 'street': street,
        if (house.isNotEmpty) 'house': house,
        if (landmark.isNotEmpty) 'landmark': landmark,
        if (phone.isNotEmpty) 'phone': phone,
        if (hasPin) 'lat': lat,
        if (hasPin) 'lng': lng,
      };

  static SmSavedAddress? fromMap(Object? raw) {
    if (raw is! Map) return null;
    String s(String k) => (raw[k] is String) ? (raw[k] as String).trim() : '';
    final d = s('districtId');
    if (d.isEmpty) return null;
    return SmSavedAddress(
      districtId: d,
      regionId: s('regionId'),
      regionLabel: s('regionLabel'),
      districtLabel: s('districtLabel'),
      mahalla: s('mahalla'),
      street: s('street'),
      house: s('house'),
      landmark: s('landmark'),
      phone: s('phone'),
      lat: (raw['lat'] as num?)?.toDouble(),
      lng: (raw['lng'] as num?)?.toDouble(),
    );
  }

  /// Профилдаги ягона манзилдан (мавжуд `users/{id}.address`) — биринчи буюртмада олдиндан тўлдириш учун.
  /// Профилда туман ID'си йўқ (фақат номи) — туман харидор танлаганидан олинади.
  static SmSavedAddress fromProfile(UserAddress a, {required GeoArea area}) => SmSavedAddress(
        districtId: area.districtId,
        regionId: area.regionId,
        regionLabel: area.regionLabel,
        districtLabel: area.districtLabel,
        mahalla: a.mfy,
        street: a.street,
        house: a.house,
        landmark: a.note,
        lat: a.hasGps ? a.lat : null,
        lng: a.hasGps ? a.lng : null,
      );

  /// Бир хил манзилми: нуқталар ~30 м ичида ёки (нуқта йўқ бўлса) туман + маҳалла + кўча + уй матни бир хил.
  bool sameAs(SmSavedAddress o) {
    if (hasPin && o.hasPin) return (lat! - o.lat!).abs() < 0.0003 && (lng! - o.lng!).abs() < 0.0003;
    String n(String x) => x.trim().toLowerCase();
    return districtId == o.districtId && n(mahalla) == n(o.mahalla) && n(street) == n(o.street) && n(house) == n(o.house);
  }
}

/// Энг кўп сақланадиган манзил (эга 2026-12-03: «5 тагача»).
const kSmAddressesMax = 5;

/// Соф: ишлатилган манзил рўйхат БОШИГА; бир хили — янгиланади (такрор йўқ); [kSmAddressesMax] дан ортиғи — энг эскиси.
List<SmSavedAddress> smRememberAddress(List<SmSavedAddress> list, SmSavedAddress a) {
  final rest = [for (final x in list) if (!x.sameAs(a)) x];
  final out = [a, ...rest];
  return out.length > kSmAddressesMax ? out.sublist(0, kSmAddressesMax) : out;
}

class SmAddressBook {
  SmAddressBook({FirebaseFirestore? db}) : _dbOverride = db;

  final FirebaseFirestore? _dbOverride;

  /// Кеч олинади (try ичида) — Firebase йўқ муҳитда (тест) хато ушланади, форма қўлда тўлдирилади.
  FirebaseFirestore get _db => _dbOverride ?? FirebaseFirestore.instance;

  /// `smAddresses` + профиль манзили (бўлса). Хато — бўш (форма қўлда тўлдирилади).
  Future<({List<SmSavedAddress> saved, UserAddress? profile})> load() async {
    try {
      final id = await walletPhoneId();
      if (id.isEmpty) return (saved: const <SmSavedAddress>[], profile: null);
      final d = (await _db.collection('users').doc(id).get()).data() ?? const {};
      final raw = d['smAddresses'];
      final saved = [
        if (raw is List)
          for (final x in raw)
            if (SmSavedAddress.fromMap(x) case final a?) a,
      ];
      final p = d['address'] is Map ? UserAddress.fromMap(Map<String, dynamic>.from(d['address'] as Map)) : null;
      return (saved: saved.take(kSmAddressesMax).toList(), profile: p);
    } catch (e) {
      debugPrint('[SmAddressBook] load: $e');
      return (saved: const <SmSavedAddress>[], profile: null);
    }
  }

  /// Буюртмадан кейин: манзилни эслаб қолиш (best-effort — хато буюртмага таъсир қилмайди).
  Future<void> remember(List<SmSavedAddress> current, SmSavedAddress a) async {
    try {
      final id = await walletPhoneId();
      if (id.isEmpty) return;
      final next = smRememberAddress(current, a);
      await _db.collection('users').doc(id).set({'smAddresses': [for (final x in next) x.toMap()]}, SetOptions(merge: true));
    } catch (e) {
      debugPrint('[SmAddressBook] remember: $e');
    }
  }
}
