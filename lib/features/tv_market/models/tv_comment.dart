import 'package:cloud_firestore/cloud_firestore.dart';

/// Тайёр саволлар — тезкор, эркин матнга қараганда spam хавфи паст.
const tvCommentQuickKeys = ['price', 'location', 'delivery'];

/// Эркин матнли изоҳ учун лимит (spam/жой чегараси).
const tvCommentTextMaxLen = 140;

/// Янги ёзилган изоҳни ЯНГИСИ БИРИНЧИ рўйхат бошига қўшади (рўйхат қайта ўқилмайди, T6 эга
/// 2026-12-07). Шу id аллақачон бўлса — такрорланмайди.
List<TvComment> tvCommentsWithNew(List<TvComment> newestFirst, TvComment added) => [
      added,
      for (final c in newestFirst)
        if (c.id != added.id) c,
    ];

class TvComment {
  const TvComment({
    required this.id,
    this.authorPhone = '',
    this.authorUid = '',
    required this.authorName,
    this.type = 'quick',
    this.key = '',
    this.text = '',
    this.createdAt,
  });

  final String id;

  /// Эски изоҳлар (APK ≤147) — муаллиф телефони. Янги илова ЁЗМАЙДИ (махфийлик 2-қисм, эга 2026-12-15).
  final String authorPhone;

  /// Муаллифнинг Firebase Auth uid'и — янги илова ёзади (rules: `== request.auth.uid`); эски изоҳларга сервер
  /// backfill'и қўяди. Ҳали йўқ бўлса — ''.
  final String authorUid;
  final String authorName;

  /// `quick` | `text`.
  final String type;

  /// `type == 'quick'` бўлса — `tvCommentQuickKeys`дан бири.
  final String key;

  /// `type == 'text'` бўлса — эркин матн (≤ [tvCommentTextMaxLen]).
  final String text;

  final DateTime? createdAt;

  bool get isFreeText => type == 'text';

  factory TvComment.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data()!;
    final key = (d['key'] ?? '') as String;
    final rawType = (d['type'] ?? '') as String;
    // Eski yozuvlarda `type` yo'q edi — `key` bo'lsa quick, aks holda text.
    final type = rawType.isNotEmpty ? rawType : (key.isNotEmpty ? 'quick' : 'text');
    return TvComment(
      id: doc.id,
      authorPhone: d['authorPhone'] is String ? d['authorPhone'] as String : '',
      authorUid: d['authorUid'] is String ? (d['authorUid'] as String).trim() : '',
      authorName: (d['authorName'] ?? '') as String,
      type: type,
      key: key,
      text: (d['text'] ?? '') as String,
      createdAt: (d['createdAt'] as Timestamp?)?.toDate(),
    );
  }

  /// Янги изоҳ ҳужжати: `authorUid` (телефонсиз; шартнома §2).
  Map<String, dynamic> toMap() => {
        'authorUid': authorUid,
        'authorName': authorName,
        'type': type,
        if (key.isNotEmpty) 'key': key,
        if (text.isNotEmpty) 'text': text,
        'createdAt': FieldValue.serverTimestamp(),
      };
}

/// Изоҳ шу кўрувчиникими (фақат «Ўчириш» тугмаси учун; ҳақиқий рухсат — rules): муаллиф uid'и бор бўлса — uid
/// бўйича; эски изоҳ (uid ҳали backfill қилинмаган) — телефоннинг охирги 9 рақами бўйича (cutoff'да олиб ташланади).
bool tvCommentIsMine(TvComment c, {required String meUid, required String mePhone}) {
  if (c.authorUid.isNotEmpty) return meUid.isNotEmpty && c.authorUid == meUid;
  String tail(String p) {
    final d = p.replaceAll(RegExp(r'\D'), '');
    return d.length >= 9 ? d.substring(d.length - 9) : '';
  }

  final me = tail(mePhone);
  return me.isNotEmpty && tail(c.authorPhone) == me;
}
