import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../models/district_static_map.dart';

/// `district_static_maps` — туман харита расми метаданотини БИР МАРТА ўқиш (listener йўқ).
///
/// Бош саҳифа бўлими очилганда битта ҳужжат: ҳужжат йўқ, туман ID'си йўқ/яроқсиз ёки ўқиш хатоси —
/// `null` (бўлим жойида плейсхолдер кўрсатади, хато девори эмас).
class DistrictStaticMapRepository {
  DistrictStaticMapRepository({FirebaseFirestore? db}) : _db = db;

  final FirebaseFirestore? _db;

  /// Сервердаги текширув билан бир хил (`functions/district_static_maps.js` DISTRICT_ID_RE).
  static final RegExp _districtIdRe = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  Future<DistrictStaticMap?> fetch({
    required String kind,
    required String districtId,
  }) async {
    final id = districtId.trim();
    if (!_districtIdRe.hasMatch(id)) return null;
    try {
      final snap = await (_db ?? FirebaseFirestore.instance)
          .collection('district_static_maps')
          .doc(DistrictStaticMap.docIdFor(kind, id))
          .get();
      final d = snap.data();
      if (!snap.exists || d == null) return null;
      return DistrictStaticMap.fromMap(d);
    } catch (e) {
      debugPrint('[DistrictStaticMap] $kind/$id $e');
      return null;
    }
  }
}
