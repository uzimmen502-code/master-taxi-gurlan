import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../domain/sm_price_index.dart';

/// «Нарх воситалари» индексини ўқиш (эга 2026-12-13). Ҳар чақирув — БИТТА ҳужжат (пуфакчада восита босилганда ёки
/// варақа очилганда; экран кўриниб турганда ўқимайди, 36/37-банд). Ёзиш йўқ — индексни фақат сервер ёзади
/// (firestore.rules: тизимга кирган ўқийди).
abstract class SmPriceIndexApi {
  /// `sm_price_index/{regionId}`; йўқ — `null`.
  Future<SmPriceIndex?> loadRegion(String regionId);

  /// `sm_price_index_groups/{groupId}`; йўқ — `null`.
  Future<SmPriceIndex?> loadGroup(String groupId);
}

class FirebaseSmPriceIndexApi implements SmPriceIndexApi {
  FirebaseSmPriceIndexApi({FirebaseFirestore? db}) : _dbOverride = db;

  /// Илова бўйлаб битта нусха.
  static final FirebaseSmPriceIndexApi shared = FirebaseSmPriceIndexApi();

  final FirebaseFirestore? _dbOverride;
  FirebaseFirestore get _db => _dbOverride ?? FirebaseFirestore.instance;

  static const regionCollection = 'sm_price_index';
  static const groupCollection = 'sm_price_index_groups';
  static final _id = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  @override
  Future<SmPriceIndex?> loadRegion(String regionId) => _load(regionCollection, regionId, region: true);

  @override
  Future<SmPriceIndex?> loadGroup(String groupId) => _load(groupCollection, groupId, region: false);

  Future<SmPriceIndex?> _load(String col, String id, {required bool region}) async {
    if (!_id.hasMatch(id)) return null;
    final s = await _db.collection(col).doc(id).get();
    if (!s.exists) return null;
    return SmPriceIndex.fromMap(id, s.data(), region: region);
  }
}

/// Индекс ўқилмади — экранга `null` (восита кўрсатилмайди), логга сабаб (25-банд: фойдаланувчига stack trace йўқ).
Future<SmPriceIndex?> smPriceIndexOrNull(Future<SmPriceIndex?> Function() load, String what) async {
  try {
    return await load();
  } catch (e) {
    debugPrint('[SmPriceIndex] SM_PRICE_INDEX_READ_FAILED $what: $e');
    return null;
  }
}
