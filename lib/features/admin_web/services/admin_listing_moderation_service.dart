import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../../gold_market/domain/gold_market.dart' show kGoldMarketId;
import '../../tv_market/models/tv_shop.dart';
import '../utils/gold_listing_moderation.dart';
import '../utils/listing_moderation.dart';
import 'admin_callable.dart';

/// «Эълонлар модерацияси» (Бозорлар 2b): кутилаётган эълонлар ва `adminModerateListing` чақируви.
///
/// Ўқиш — тўғридан-тўғри Firestore (админ rules бўйича ўқий олади); ёзиш — ФАҚАТ сервер (callable, транзакция +
/// `admin_audit`, 41-банд). Сўровлар композит индекссиз: `status == 'pending'` (+ ads учун мавжуд
/// `type`+`status` сўрови — «Аралаш бозор» нишони билан бир хил), `limit 100`, тартиб клиентда.
class AdminListingModerationService {
  AdminListingModerationService({FirebaseFirestore? db, FirebaseFunctions? functions})
      : _db = db,
        _functions = functions;

  final FirebaseFirestore? _db;
  final FirebaseFunctions? _functions;

  FirebaseFirestore get _fs => _db ?? FirebaseFirestore.instance;

  Future<List<ListingModItem>> fetchPending(ListingModSource source) async {
    Query<Map<String, dynamic>> q = _fs.collection(source.collection);
    if (source == ListingModSource.ads) q = q.where('type', isEqualTo: 'cheap_product');
    // «Рад этилганлар» — `status == 'rejected'` (композит индекссиз; тартиб клиентда).
    final snap = await q.where('status', isEqualTo: source.status).limit(kListingModPageLimit).get();
    return sortListingModItems([
      for (final doc in snap.docs)
        if (listingModMatchesSource(source, doc.data())) listingModItemFromRaw(source, doc.id, doc.data()),
    ]);
  }

  /// Бозор бўлимлари (`taxonomy/markets`, ҳамма ўқий олади). Ҳужжат йўқ — бўш.
  Future<Map<String, List<ListingModCategory>>> fetchMarketCategories() async {
    final snap = await _fs.collection('taxonomy').doc('markets').get();
    return listingModCategoriesFromTaxonomy(snap.data());
  }

  /// «Тилла бозори» таби (эга 2026-12-18, 2-тур): `market == 'gold'` + ҳолат фильтри, энг янгиси олдин, саҳифалаб
  /// ([kGoldModPageSize], [cursor] — олдинги саҳифанинг охирги ҳужжати). Индекс — мавжуд `market, status, createdAt
  /// desc`. Бузилган ҳужжат рўйхатни тўхтатмайди (фақат лог).
  Future<GoldModPage> fetchGoldPage(GoldModFilter filter, {Object? cursor, int limit = kGoldModPageSize}) async {
    Query<Map<String, dynamic>> q = _fs.collection('tv_shop_items').where('market', isEqualTo: kGoldMarketId);
    q = filter.statuses.length == 1
        ? q.where('status', isEqualTo: filter.statuses.single)
        : q.where('status', whereIn: filter.statuses);
    q = q.orderBy('createdAt', descending: true).limit(limit);
    if (cursor is DocumentSnapshot) q = q.startAfterDocument(cursor);
    final snap = await q.get();
    final items = <TvShopItem>[];
    for (final doc in snap.docs) {
      try {
        items.add(TvShopItem.fromMap(doc.id, doc.data()));
      } catch (e) {
        debugPrint('[GoldModeration] skip ${doc.id}: ${e.runtimeType}');
      }
    }
    return GoldModPage(
      items,
      cursor: snap.docs.isEmpty ? cursor : snap.docs.last,
      hasMore: snap.docs.length >= limit,
    );
  }

  /// Тилла эълони қарори (ШАРТНОМА — `gold_listing_moderation.dart`). Натижа — сервер ёзган ҳолат.
  Future<String> moderateGold({required String id, required GoldModDecision decision, String? reason}) async {
    if (!goldModReasonOk(decision, reason)) {
      throw const AdminCallableException('invalid-argument', 'REASON_REQUIRED', 'reason required');
    }
    final res = await AdminCallable(_functions ?? FirebaseFunctions.instance)
        .call('adminModerateListing', goldModPayload(id: id, decision: decision, reason: reason));
    final status = res['status'];
    return status is String && status.isNotEmpty ? status : goldModNextStatus(decision);
  }

  /// [approve] `false` — рад этиш; [reason] мажбурий (1..300; сервер ҳам текширади).
  /// [edits] — «тузатиб тасдиқлаш» (фақат approve + tv_shop_items; бўш — юборилмайди).
  Future<void> moderate({
    required ListingModSource source,
    required String id,
    required bool approve,
    String? reason,
    Map<String, Object?>? edits,
  }) async {
    if (!approve && !listingRejectReasonValid(reason)) {
      throw const AdminCallableException('invalid-argument', 'REASON_REQUIRED', 'reason required');
    }
    final hasEdits = edits != null && edits.isNotEmpty;
    if (hasEdits && !approve) {
      throw const AdminCallableException('invalid-argument', 'EDITS_REQUIRE_APPROVE', 'edits require approve');
    }
    if (hasEdits && !source.editable) {
      throw const AdminCallableException('invalid-argument', 'EDITS_NOT_SUPPORTED', 'edits not supported');
    }
    await AdminCallable(_functions ?? FirebaseFunctions.instance)
        .call('adminModerateListing', listingModPayload(source: source, id: id, approve: approve, reason: reason, edits: edits));
  }
}

/// `adminModerateListing` маълумоти (тестланади).
Map<String, Object?> listingModPayload({
  required ListingModSource source,
  required String id,
  required bool approve,
  String? reason,
  Map<String, Object?>? edits,
}) =>
    {
      'collection': source.collection,
      'id': id,
      'decision': approve ? 'approve' : 'reject',
      if (!approve) 'reason': (reason ?? '').trim(),
      if (approve && edits != null && edits.isNotEmpty) 'edits': edits,
    };
