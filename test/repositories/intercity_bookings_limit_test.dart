// ignore_for_file: subtype_of_sealed_class
// Аудит M9 (2026-12-07): шаҳарлараро бронлар сўрови чекланмаган эди (бош экран тинглагичи бутун тарихни юкларди).
// Энди `orderBy(createdAt desc).limit(n)`; индекс йўқ бўлса (`failed-precondition`) — аввалги сўровга қайтади.
import 'package:ava_gurlan/repositories/intercity_bookings_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';

class _Fns extends Fake implements FirebaseFunctions {}

class _Doc extends Fake implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _Doc(this.id, this._data);
  @override
  final String id;
  final Map<String, dynamic> _data;
  @override
  Map<String, dynamic> data() => _data;
  @override
  bool get exists => true;
}

class _Snap extends Fake implements QuerySnapshot<Map<String, dynamic>> {
  _Snap(this.docs);
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
}

/// Сўров занжирини ёзиб боради: `orderBy` бор сўров [db.indexMissing] бўлса — `failed-precondition`.
class _Q implements CollectionReference<Map<String, dynamic>> {
  _Q(this.db, [this.ops = const []]);
  final _Db db;
  final List<String> ops;

  bool get _ordered => ops.any((o) => o.startsWith('orderBy'));

  QuerySnapshot<Map<String, dynamic>> _result() {
    final lim = ops.where((o) => o.startsWith('limit:')).map((o) => int.parse(o.substring(6))).firstOrNull;
    final docs = [...db.docs];
    if (_ordered) {
      docs.sort((a, b) => (b.data()['createdAt'] as Timestamp).compareTo(a.data()['createdAt'] as Timestamp));
    }
    return _Snap(lim == null ? docs : docs.take(lim).toList());
  }

  Object? _error() {
    if (db.otherError != null) return db.otherError;
    if (_ordered && db.indexMissing) {
      return FirebaseException(plugin: 'cloud_firestore', code: 'failed-precondition', message: 'index');
    }
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation i) {
    switch (i.memberName) {
      case #where:
        return _Q(db, [...ops, 'where:${i.positionalArguments.first}']);
      case #orderBy:
        return _Q(db, [...ops, 'orderBy:${i.positionalArguments.first}:${i.namedArguments[#descending]}']);
      case #limit:
        return _Q(db, [...ops, 'limit:${i.positionalArguments.first}']);
      case #snapshots:
        db.queries.add(ops);
        final err = _error();
        return err == null
            ? Stream<QuerySnapshot<Map<String, dynamic>>>.value(_result())
            : Stream<QuerySnapshot<Map<String, dynamic>>>.error(err);
      case #get:
        db.queries.add(ops);
        final err = _error();
        return err == null
            ? Future<QuerySnapshot<Map<String, dynamic>>>.value(_result())
            : Future<QuerySnapshot<Map<String, dynamic>>>.error(err);
    }
    return super.noSuchMethod(i);
  }
}

class _Db implements FirebaseFirestore {
  _Db(this.docs);
  final List<_Doc> docs;
  bool indexMissing = false;
  Object? otherError;
  final queries = <List<String>>[];

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => _Q(this);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('firestore: ${invocation.memberName}');
}

_Doc _b(int i) => _Doc('b$i', {
      'userPhone': '998901234567',
      'driverId': '998907654321',
      'status': 'completed',
      'createdAt': Timestamp.fromDate(DateTime(2026, 1, 1).add(Duration(days: i))),
    });

void main() {
  late _Db db;
  late IntercityBookingsRepository repo;

  setUp(() {
    db = _Db([for (var i = 0; i < 25; i++) _b(i)]);
    repo = IntercityBookingsRepository(db: db, functions: _Fns());
  });

  test('бош экран тинглагичи: сервер тартиби ва limit (10) — бутун тарих эмас', () async {
    final list = await repo.watchByUser('998901234567').first;
    expect(list.length, 10);
    expect(list.first.id, 'b24', reason: 'энг янгиси биринчи');
    expect(db.queries.single, containsAll(['orderBy:createdAt:true', 'limit:10']));
  });

  test('индекс йўқ (failed-precondition) — аввалги сўровга қайтади, натижа ўша (манфий)', () async {
    db.indexMissing = true;
    final list = await repo.watchByUser('998901234567').first;
    expect(list.length, 10, reason: 'клиентда кесилди');
    expect(list.first.id, 'b24');
    expect(db.queries.length, 2);
    expect(db.queries.last.any((o) => o.startsWith('orderBy')), isFalse);
  });

  test('бошқа хато (рухсат) — яширилмайди', () async {
    db.otherError = FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');
    await expectLater(repo.watchByUser('998901234567').first, throwsA(isA<FirebaseException>()));
    expect(db.queries.length, 1, reason: 'эски сўровга ўтилмади');
  });

  test('recentByUser: limit сўровда; индекс йўқ бўлса ҳам ишлайди', () async {
    final a = await repo.recentByUser('998901234567', limit: 20);
    expect(a.length, 20);
    expect(db.queries.single, contains('limit:20'));
    db.indexMissing = true;
    final b = await repo.recentByUser('998901234567', limit: 20);
    expect(b.map((e) => e.id), a.map((e) => e.id));
  });

  test('ҳайдовчи панели: чегара — охирги ${IntercityBookingsRepository.driverBookingsLimit} та', () async {
    final list = await repo.watchByDriver('998907654321').first;
    expect(list.length, 25);
    expect(db.queries.single, contains('limit:${IntercityBookingsRepository.driverBookingsLimit}'));
  });
}
