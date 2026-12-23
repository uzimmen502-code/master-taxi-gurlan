// Админ — «Робот: топилмаган сўзлар» (эга 2026-12-23, «AVA ёрдамчиси»). Callable номлари сервер шартномасида
// ЎЗГАРМАС: `adminListRobotUnknownWords({limit})` → `{ok, items:[{id, word, count, lastAt}]}`,
// `adminDismissRobotUnknownWord({id})` (фақат админ; аудит логи серверда). Клиент Firestore'га тўғридан-тўғри
// ўқимайди ва ёзмайди (44-банд).

import 'package:cloud_functions/cloud_functions.dart';

import 'admin_callable.dart';

class RobotUnknownWord {
  const RobotUnknownWord({required this.id, required this.word, required this.count, this.lastAt});

  final String id;
  final String word;
  final int count;
  final DateTime? lastAt;

  static RobotUnknownWord? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final word = raw['word'];
    if (id is! String || id.isEmpty || word is! String) return null;
    return RobotUnknownWord(id: id, word: word, count: adminInt(raw['count']) ?? 0, lastAt: _date(raw['lastAt']));
  }

  /// Сервер вақти: мс (сон), ISO матн ёки `{_seconds}` / `{seconds}` (Timestamp JSON).
  static DateTime? _date(Object? v) {
    if (v is num) return DateTime.fromMillisecondsSinceEpoch(v.toInt());
    if (v is String) return DateTime.tryParse(v);
    if (v is Map) {
      final s = v['_seconds'] ?? v['seconds'];
      if (s is num) return DateTime.fromMillisecondsSinceEpoch((s * 1000).toInt());
    }
    return null;
  }
}

class AdminRobotWordsService {
  AdminRobotWordsService({AdminCallable? callable}) : _call = callable ?? AdminCallable(FirebaseFunctions.instance);

  final AdminCallable _call;

  static const listName = 'adminListRobotUnknownWords';
  static const dismissName = 'adminDismissRobotUnknownWord';

  Future<List<RobotUnknownWord>> list({int limit = 100}) async {
    final res = await _call.call(listName, {'limit': limit});
    final items = res['items'];
    if (items is! List) return const [];
    return [
      for (final i in items)
        if (RobotUnknownWord.fromMap(i) case final w?) w,
    ];
  }

  Future<void> dismiss(String id) => _call.call(dismissName, {'id': id});
}
