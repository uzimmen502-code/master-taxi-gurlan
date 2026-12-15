// ignore_for_file: subtype_of_sealed_class
// Махфийлик 2-қисм, илова (S6, эга 2026-12-15; шартнома `docs/privacy2_contract.md`): ресторан синовчилари —
// сервер (`getRestaurantsAccess({features: true})`), репетиторлар — v2 коллекциялар (`tc_…`), админ «актёр» —
// `getMyActorAlias` тахаллуси (телефон эмас), дўкон ҳаволаси/қидирув — `ownerUid`.
import 'package:ava_gurlan/features/admin_web/services/admin_actor_alias.dart';
import 'package:ava_gurlan/features/business_map/domain/business.dart';
import 'package:ava_gurlan/features/business_map/domain/business_category.dart';
import 'package:ava_gurlan/features/factories/open_business_page.dart';
import 'package:ava_gurlan/features/restaurants/data/restaurants_repository.dart';
import 'package:ava_gurlan/features/restaurants/domain/restaurants_access.dart';
import 'package:ava_gurlan/features/tutors/data/tutors_repository.dart';
import 'package:ava_gurlan/features/tutors/domain/tutor.dart';
import 'package:ava_gurlan/features/tv_market/screens/tv_shop_public_screen.dart';
import 'package:ava_gurlan/features/wholesale/repositories/wholesale_products_repository.dart';
import 'package:ava_gurlan/features/wholesale/repositories/wholesale_sellers_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';

const uidB = 'Bv5NcE1rQ8tW3yUi6oPa2sDf7GhK';
const adminPhone = '998901234567';

void main() {
  group('Ресторан синовчилари — сервер айтади (S3)', () {
    late RestaurantsRepository repo;
    late int calls;
    setUp(() {
      repo = RestaurantsRepository(firestore: _Fs(), functions: _Fns());
      calls = 0;
    });
    tearDown(() => RestaurantsRepository.testerAccessOverride = null);

    test('кириш йўқ ёки керак эмас — сервер чақирилмайди, ёпиқ томон', () async {
      RestaurantsRepository.testerAccessOverride = () async {
        calls++;
        return {'bookings': true, 'sections': ['national']};
      };
      expect(identical(await repo.getTesterAccess(uid: null), RestaurantTesterAccess.none), isTrue);
      expect(identical(await repo.getTesterAccess(uid: ''), RestaurantTesterAccess.none), isTrue);
      expect(identical(await repo.getTesterAccess(uid: adminPhone, needed: false), RestaurantTesterAccess.none), isTrue);
      expect(calls, 0);
    });

    test('жавоб кешланади (бир фойдаланувчи); бошқа фойдаланувчи — қайта сўралади; хато — ёпиқ', () async {
      RestaurantsRepository.testerAccessOverride = () async {
        calls++;
        return {'allowed': true, 'stage': 'internal', 'bookings': true, 'sections': ['national']};
      };
      final a = await repo.getTesterAccess(uid: adminPhone);
      final b = await repo.getTesterAccess(uid: adminPhone);
      expect([a.bookings, a.sections, calls], [true, {'national'}, 1]);
      expect(identical(a, b), isTrue);
      RestaurantsRepository.testerAccessOverride = () async => throw fx('unauthenticated');
      final c = await repo.getTesterAccess(uid: '998909999999');
      expect([c.bookings, c.sections], [false, <String>{}], reason: 'бошқа фойдаланувчига эски кеш берилмайди');
    });
  });

  group('Репетиторлар — v2 (S4)', () {
    test('карточка: `tutorId` (tc_…) — ID; майдон йўқ бўлса ҳужжат ID\'си', () {
      final c = TutorCard.tryFromMap('tc_abc', {'fullName': 'Ali Valiyev', 'tutorId': 'tc_abc', 'hasPhone': true})!;
      expect([c.id, c.hasPhone], ['tc_abc', true]);
      expect(TutorCard.tryFromMap('tc_x', {'fullName': 'B'})!.id, 'tc_x');
    });

    test('рўйхат `tutor_cards_v2`дан, алоқа `tutor_contacts_v2/{tutorId}`дан (телефон калитли v1 ўқилмайди)', () async {
      final fs = _Fs(docs: {
        'tutor_contacts_v2/tc_abc': {'phone': '998905556677'},
      }, lists: {
        'tutor_cards_v2': {
          'tc_abc': {'fullName': 'Ali Valiyev', 'tutorId': 'tc_abc', 'listKeys': ['math']},
        },
      });
      final repo = TutorsRepository(firestore: fs, functions: _Fns());
      final cards = await repo.fetchCards(['math']);
      expect(cards.map((c) => c.id), ['tc_abc']);
      expect(await repo.fetchPhone(cards.single.id), '998905556677');
      expect(fs.touched, ['tutor_cards_v2', 'tutor_contacts_v2/tc_abc']);
    });
  });

  group('Админ тахаллуси (S2)', () {
    late int calls;
    setUp(() {
      AdminActorAlias.reset();
      calls = 0;
    });
    tearDown(() {
      AdminActorAlias.callOverride = null;
      AdminActorAlias.reset();
    });

    test('`adm_<12 hex>` — сеансда бир марта олинади', () async {
      AdminActorAlias.callOverride = () async {
        calls++;
        return {'ok': true, 'alias': 'adm_0123456789ab'};
      };
      expect(await AdminActorAlias.current(), 'adm_0123456789ab');
      expect(await AdminActorAlias.current(), 'adm_0123456789ab');
      expect(calls, 1);
    });

    test('нотўғри шакл (масалан телефон) ёки хато — \'\' (кешланмайди, телефон ҳеч қачон қайтмайди)', () async {
      AdminActorAlias.callOverride = () async {
        calls++;
        return {'ok': true, 'alias': adminPhone};
      };
      expect(await AdminActorAlias.current(), '');
      AdminActorAlias.callOverride = () async => throw fx('permission-denied');
      expect(await AdminActorAlias.current(), '');
      AdminActorAlias.callOverride = () async => {'ok': true, 'alias': 'adm_ffffffffffff'};
      expect(await AdminActorAlias.current(), 'adm_ffffffffffff');
    });

    test('улгуржи модерацияси: тахаллус ёзилади; бўш — актёр майдони ЁЗИЛМАЙДИ', () async {
      final fs = _Fs();
      await WholesaleProductsRepository(firestore: fs).approve('p1', adminId: 'adm_0123456789ab');
      await WholesaleProductsRepository(firestore: fs).reject('p2', adminId: '', note: 'x');
      await WholesaleSellersRepository(firestore: fs).approve(adminPhone, adminId: 'adm_0123456789ab');
      await WholesaleSellersRepository(firestore: fs).reject('998907777777', adminId: '');
      expect(fs.updates['wholesale_products/p1']!['moderatedBy'], 'adm_0123456789ab');
      expect(fs.updates['wholesale_products/p2']!.containsKey('moderatedBy'), isFalse);
      expect(fs.updates['wholesale_sellers/$adminPhone']!['approvedBy'], 'adm_0123456789ab');
      expect(fs.updates['wholesale_sellers/998907777777']!.containsKey('approvedBy'), isFalse);
    });
  });

  group('Дўкон ҳаволаси / қидирув — ownerUid', () {
    Business biz(String id, {BusinessCategory c = BusinessCategory.retail}) => Business(
          id: id,
          ownerId: '998902222222',
          name: 'Объект',
          category: c,
          phone: '',
          lat: 41.3,
          lng: 69.2,
          status: 'active',
        );

    test('uid берилса — дўкон uid бўйича (телефон йўқ); объект эгаси телефони ишлатилмайди', () async {
      final w = await resolveBusinessPage(ownerUid: uidB, businessId: 's1', load: (_) async => biz('s1')) as TvShopPublicScreen;
      expect([w.ownerUid, w.ownerPhone, w.businessId], [uidB, '', 's1']);
      final noBiz = await resolveBusinessPage(ownerUid: uidB, businessId: '') as TvShopPublicScreen;
      expect([noBiz.ownerUid, noBiz.ownerPhone], [uidB, '']);
    });

    test('uid йўқ эски ёзув — телефон; иккаласи ҳам йўқ — объект эгаси (businesses, S8)', () async {
      final legacy = await resolveBusinessPage(ownerPhone: '998901111111', businessId: 'x', load: (_) async => null)
          as TvShopPublicScreen;
      expect([legacy.ownerUid, legacy.ownerPhone], ['', '998901111111']);
      final fromBiz = await resolveBusinessPage(businessId: 's1', load: (_) async => biz('s1')) as TvShopPublicScreen;
      expect(fromBiz.ownerPhone, '998902222222');
    });
  });
}

FirebaseFunctionsException fx(String code) => FirebaseFunctionsException(message: code, code: code);

class _Fns extends Fake implements FirebaseFunctions {}

/// Минимал Firestore сохтаси: `collection(path).doc(id).get()/update()` ва `collection(path).where().limit().get()`.
class _Fs extends Fake implements FirebaseFirestore {
  _Fs({this.docs = const {}, this.lists = const {}});
  final Map<String, Map<String, dynamic>> docs;
  final Map<String, Map<String, Map<String, dynamic>>> lists;
  final touched = <String>[];
  final updates = <String, Map<String, Object?>>{};

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) => _Col(this, collectionPath);
}

class _Col extends Fake implements CollectionReference<Map<String, dynamic>> {
  _Col(this.fs, this.path);
  final _Fs fs;
  @override
  final String path;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? documentPath]) => _DocRef(fs, '$path/$documentPath', documentPath ?? '');

  @override
  Query<Map<String, dynamic>> where(Object field,
          {Object? isEqualTo,
          Object? isNotEqualTo,
          Object? isLessThan,
          Object? isLessThanOrEqualTo,
          Object? isGreaterThan,
          Object? isGreaterThanOrEqualTo,
          Object? arrayContains,
          Iterable<Object?>? arrayContainsAny,
          Iterable<Object?>? whereIn,
          Iterable<Object?>? whereNotIn,
          bool? isNull}) =>
      this;

  @override
  Query<Map<String, dynamic>> limit(int limit) => this;

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    fs.touched.add(path);
    return _Qs([for (final e in (fs.lists[path] ?? const {}).entries) _QDoc(e.key, e.value)]);
  }
}

class _DocRef extends Fake implements DocumentReference<Map<String, dynamic>> {
  _DocRef(this.fs, this.path, this.id);
  final _Fs fs;
  @override
  final String path;
  @override
  final String id;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    fs.touched.add(path);
    return _Snap(id, fs.docs[path]);
  }

  @override
  Future<void> update(Map<Object, Object?> data) async {
    fs.updates[path] = {for (final e in data.entries) '${e.key}': e.value};
  }
}

class _Snap extends Fake implements DocumentSnapshot<Map<String, dynamic>> {
  _Snap(this.id, this._d);
  @override
  final String id;
  final Map<String, dynamic>? _d;
  @override
  Map<String, dynamic>? data() => _d;
  @override
  bool get exists => _d != null;
}

class _QDoc extends Fake implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _QDoc(this.id, this._d);
  @override
  final String id;
  final Map<String, dynamic> _d;
  @override
  Map<String, dynamic> data() => _d;
}

class _Qs extends Fake implements QuerySnapshot<Map<String, dynamic>> {
  _Qs(this.docs);
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
}
