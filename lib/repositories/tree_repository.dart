import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../models/relative_person.dart';
import '../models/tree_history_entry.dart';
import '../models/tree_link_invite.dart';
import '../models/tree_person.dart';

/// Nasab daraxti — global graf o'qishlari (yozish CF orqali: TreeService).
class TreeRepository {
  TreeRepository({FirebaseFirestore? db})
      : _db = db ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  /// Joriy foydalanuvchining komponent id va "Men" tuguni (users hujjati).
  /// `distinct` — users ҳужжатининг БОШҚА майдонлари ўзгарганда (токен, вақт…) дарахт қайта ўқилмасин
  /// (эга 2026-12-15, 3-тўлқин): аввал ҳар ёзувда компонент listener'и қайта очилиб, redirect'лар қайта ўқиларди.
  Stream<({String componentId, String personId})> watchMyTreeMeta(String uid) {
    return _db.collection('users').doc(uid).snapshots().map((d) {
      final m = d.data() ?? const {};
      return (
        componentId: (m['treeComponentId'] ?? '') as String,
        personId: (m['treePersonId'] ?? '') as String,
      );
    }).distinct();
  }

  /// Komponentdagi barcha tugunlar (ulangan oila tarmog'i).
  Stream<List<TreePerson>> watchComponent(String componentId) {
    if (componentId.isEmpty) {
      return Stream.value(const <TreePerson>[]);
    }
    return _db
        .collection('tree_persons')
        .where('componentId', isEqualTo: componentId)
        .snapshots()
        .map((s) => s.docs.map(TreePerson.fromDoc).toList(growable: false));
  }

  Stream<List<TreeLinkInvite>> watchIncomingInvites(String uid) {
    return _db
        .collection('tree_link_invites')
        .where('toUid', isEqualTo: uid)
        .where('status', isEqualTo: 'pending')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((s) => s.docs.map(TreeLinkInvite.fromDoc).toList(growable: false));
  }

  /// Фақат берилган id лар учун redirect (бутун коллекция эмас).
  /// Битта `whereIn(documentId)` сўрови 30 тагача id (эга 2026-12-15, 3-тўлқин): аввал ҳар id учун алоҳида
  /// `get()` эди — 50 кишилик дарахт ҳар янгиланишда ~50 ўқиш. Энди ceil(id/30) сўров; топилмаса ҳам
  /// сўровга 1 ўқиш. Rules: `tree_redirects` — `allow read: if isAuth()` (list ҳам киради).
  Future<Map<String, String>> fetchRedirectsForIds(Iterable<String> ids) =>
      resolveRedirectsChunked(ids, _fetchRedirectChunk);

  Future<Map<String, String>> _fetchRedirectChunk(List<String> chunk) async {
    final snap = await _db
        .collection('tree_redirects')
        .where(FieldPath.documentId, whereIn: chunk)
        .get();
    return {
      for (final d in snap.docs)
        if ((d.data()['to'] ?? '').toString().isNotEmpty)
          d.id: (d.data()['to'] ?? '').toString(),
    };
  }

  /// Firestore `whereIn` чегараси (cloud_firestore 5.x: ≤ 30).
  static const redirectChunkSize = 30;

  /// Redirect занжирини бўлаклаб ҳал қилиш (тоза функция — тестда сохта [fetchChunk] билан).
  /// Ҳар id фақат БИР марта сўралади: занжир нишони аввал сўралган бўлса, қайта сўралмайди
  /// (аввал ҳар топилган `to` кейинги қадамда яна ўқиларди).
  @visibleForTesting
  static Future<Map<String, String>> resolveRedirectsChunked(
    Iterable<String> ids,
    Future<Map<String, String>> Function(List<String> chunk) fetchChunk, {
    int maxHops = 8,
  }) async {
    final result = <String, String>{};
    final queried = <String>{};
    // Ҳужжат id си бўла олмайдиган қийматлар (`/`) сўровни бузмасин.
    bool valid(String id) => id.isNotEmpty && !id.contains('/');
    var pending = ids.where(valid).toSet();

    for (var hop = 0; hop < maxHops && pending.isNotEmpty; hop++) {
      final list = pending.toList(growable: false);
      queried.addAll(list);
      pending = <String>{};
      final chunks = <List<String>>[
        for (var i = 0; i < list.length; i += redirectChunkSize)
          list.sublist(
            i,
            i + redirectChunkSize < list.length
                ? i + redirectChunkSize
                : list.length,
          ),
      ];
      final found = await Future.wait(chunks.map(fetchChunk));
      for (final m in found) {
        for (final e in m.entries) {
          if (e.value.isEmpty) continue;
          result[e.key] = e.value;
          if (valid(e.value) && !queried.contains(e.value)) {
            pending.add(e.value);
          }
        }
      }
    }
    return result;
  }

  /// Personal + component даги барча id ва боғланишлар.
  static Set<String> collectTreeRelatedIds(
    List<RelativePerson> personal,
    List<TreePerson> component,
  ) {
    final ids = <String>{};
    void addLink(String? id) {
      if (id != null && id.isNotEmpty) ids.add(id);
    }

    for (final p in personal) {
      ids.add(p.id);
      addLink(p.fatherId);
      addLink(p.motherId);
      addLink(p.spouseId);
    }
    for (final n in component) {
      ids.add(n.id);
      addLink(n.fatherId);
      addLink(n.motherId);
      addLink(n.spouseId);
    }
    return ids;
  }

  /// Компонент тарихи (audit + undo).
  Stream<List<TreeHistoryEntry>> watchHistory(String componentId) {
    if (componentId.isEmpty) {
      return Stream.value(const <TreeHistoryEntry>[]);
    }
    return _db
        .collection('tree_history')
        .where('componentId', isEqualTo: componentId)
        .orderBy('createdAt', descending: true)
        .limit(100)
        .snapshots()
        .map((s) =>
            s.docs.map(TreeHistoryEntry.fromDoc).toList(growable: false));
  }
}
