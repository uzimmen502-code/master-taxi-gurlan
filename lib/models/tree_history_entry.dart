import 'package:cloud_firestore/cloud_firestore.dart';

/// Тарихдаги битта ўзгариш (v2 `changes[]`): матн майдонларида қиймат ЙЎҚ (PII), саналар `YYYY-MM-DD`.
class TreeHistoryChange {
  const TreeHistoryChange({required this.nodeId, required this.field, this.before, this.after});

  final String nodeId;
  final String field;
  final Object? before;
  final Object? after;

  static TreeHistoryChange? fromMap(Object? m) {
    if (m is! Map) return null;
    final id = '${m['nodeId'] ?? ''}';
    final f = '${m['field'] ?? ''}';
    if (id.isEmpty || f.isEmpty) return null;
    return TreeHistoryChange(nodeId: id, field: f, before: m['before'], after: m['after']);
  }
}

/// `tree_history/{id}` — daraxt amallari tarixi (audit + undo). v2 (S1 §11): `kind`, `actorNodeId`, `relation`,
/// `changes`, `undoable`, `undoneBy`. Eski yozuvlarda bu maydonlar yo'q — [type] bo'yicha ishlaydi.
class TreeHistoryEntry {
  const TreeHistoryEntry({
    required this.id,
    required this.type,
    required this.componentId,
    required this.actorUid,
    required this.summary,
    this.undone = false,
    this.createdAt,
    this.v = 1,
    this.kind = '',
    this.actorNodeId = '',
    this.undoable,
    this.undoneBy = '',
    this.relationAnchorId = '',
    this.relationCode = '',
    this.changes = const [],
  });

  final String id;
  final String type; // 'link' | 'merge' | 'edit' | 'create' | v2: 'add' | 'relation' | 'claim' | 'undo' …
  final String componentId;
  final String actorUid;
  final String summary;
  final bool undone;
  final DateTime? createdAt;
  final int v;
  final String kind;
  final String actorNodeId;

  /// v2: `false` — qaytarib bo'lmaydi (claim, o'chirish, undo yozuvi). `null` — eski yozuv.
  final bool? undoable;
  final String undoneBy;
  final String relationAnchorId;
  final String relationCode;
  final List<TreeHistoryChange> changes;

  static const _undoable = {'link', 'merge', 'edit', 'create'};

  bool get canUndo {
    if (undone) return false;
    if (v >= 2) return undoable != false;
    return _undoable.contains(type);
  }

  factory TreeHistoryEntry.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) =>
      TreeHistoryEntry.fromMap(doc.id, doc.data() ?? const <String, dynamic>{});

  factory TreeHistoryEntry.fromMap(String id, Map<String, dynamic> d) {
    final rel = d['relation'];
    final ch = d['changes'];
    final created = d['createdAt'];
    return TreeHistoryEntry(
      id: id,
      type: '${d['type'] ?? ''}',
      componentId: '${d['componentId'] ?? ''}',
      actorUid: '${d['actorUid'] ?? ''}',
      summary: '${d['summary'] ?? ''}',
      undone: d['undone'] == true,
      createdAt: created is Timestamp ? created.toDate() : (created is DateTime ? created : null),
      v: d['v'] is num ? (d['v'] as num).toInt() : 1,
      kind: '${d['kind'] ?? ''}',
      actorNodeId: '${d['actorNodeId'] ?? ''}',
      undoable: d['undoable'] is bool ? d['undoable'] as bool : null,
      undoneBy: '${d['undoneBy'] ?? ''}',
      relationAnchorId: rel is Map ? '${rel['anchorId'] ?? ''}' : '',
      relationCode: rel is Map ? '${rel['code'] ?? ''}' : '',
      changes: [
        if (ch is List)
          for (final c in ch)
            if (TreeHistoryChange.fromMap(c) case final x?) x,
      ],
    );
  }
}
