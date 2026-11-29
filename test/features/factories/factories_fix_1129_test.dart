import 'package:ava_gurlan/features/admin_web/screens/producer_verification_admin_screen.dart';
import 'package:ava_gurlan/features/business_map/domain/business.dart';
import 'package:ava_gurlan/features/business_map/domain/business_category.dart';
import 'package:ava_gurlan/features/business_map/screens/business_products_screen.dart';
import 'package:ava_gurlan/features/tv_market/repositories/tv_shop_repository.dart';
import 'package:ava_gurlan/features/factories/data/factories_repository.dart';
import 'package:ava_gurlan/features/factories/domain/factory_profile.dart';
import 'package:ava_gurlan/features/factories/open_business_page.dart';
import 'package:ava_gurlan/features/factories/screens/factories_screen.dart';
import 'package:ava_gurlan/features/factories/screens/factory_manage_screen.dart';
import 'package:ava_gurlan/features/factories/screens/factory_page_screen.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_clip.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_shop.dart';
import 'package:ava_gurlan/features/tv_market/screens/tv_shop_public_screen.dart';
import 'package:ava_gurlan/features/vacancies/domain/job_vacancy.dart';
import 'package:ava_gurlan/features/vacancies/screens/vacancy_detail_screen.dart';
import 'package:ava_gurlan/features/wholesale/models/wholesale_product.dart';
import 'package:ava_gurlan/features/wholesale/models/wholesale_seller.dart';
import 'package:ava_gurlan/models/job_ad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Заводлар «барчасини тузат» (эга 2026-11-29). Делегатсиз `context.tr(key)` калитнинг ўзини қайтаради.

const _owner = '998901110001';
const _visitor = '998901110002';

Business _biz(
  String id, {
  BusinessCategory category = BusinessCategory.manufacturing,
  String subtype = '',
  String name = '',
  Map<String, Object?>? factory,
  Map<String, Object?>? pv,
  DateTime? createdAt,
  String phone = '+998 90 111-00-01',
}) =>
    Business.tryFromMap(id, {
      'ownerId': _owner,
      'name': name.isEmpty ? 'Завод $id' : name,
      'category': category.wire,
      'subtype': subtype,
      'phone': phone,
      'lat': 41.5,
      'lng': 60.5,
      if (factory != null) 'factory': factory,
      if (pv != null) 'producerVerification': pv,
      if (createdAt != null) 'createdAt': createdAt,
    })!;

TvShopItem _item(String id, {List<String> clips = const [], int price = 5000}) => TvShopItem.fromMap(id, {
      'ownerPhone': _owner,
      'title': 'Маҳсулот $id',
      'price': price,
      'priceUnit': 'piece',
      'photoUrls': ['https://x/$id.jpg'],
      'clipIds': clips,
      'businessId': 'f1',
      'status': 'active',
    });

WholesaleProduct _ws(String id, {List<String> clips = const []}) => WholesaleProduct.fromMap(id, {
      'sellerId': _owner,
      'title': 'Улгуржи $id',
      'priceTiers': [
        {'minQty': 10, 'price': 7000},
      ],
      'status': 'active',
      'imageUrls': ['https://x/$id.jpg'],
      'videoClipIds': clips,
    });

const _approvedSeller = WholesaleSeller(phone: _owner, companyName: 'Нон МЧЖ', approvalStatus: WholesaleSeller.statusApproved);

TvClip _clip(String id) => TvClip.fromMap(id, {'ownerPhone': _owner, 'title': 'Видео $id', 'status': 'active', 'videoUrl': 'https://x/$id.mp4'});

Widget _app(Widget child) => MaterialApp(home: child);

void _tall(WidgetTester t) {
  t.view.physicalSize = const Size(800, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  group('Соф', () {
    test('Business: producerVerification.note / revokedAt ўқилади; withFactory ҳолат ўзгарса изоҳни тозалайди', () {
      final b = _biz('a', pv: {'status': 'rejected', 'note': 'Ҳужжат йўқ', 'revokedAt': DateTime(2026)});
      expect(b.producerNote, 'Ҳужжат йўқ');
      expect(b.producerRevoked, isTrue);
      expect(b.withFactory(producer: 'pending').producerNote, '');
      expect(b.withFactory(producer: 'rejected').producerNote, 'Ҳужжат йўқ');
      expect(b.toCallable().keys.any((k) => k.contains('producer')), isFalse);
    });

    test('FactoryKind мослиги (PROPOSED): 4 гуруҳ, исталган ёзув; номаълум — null; барча аниқроқ турлар қамралган', () {
      expect(factoryKindOf(_biz('a', subtype: 'Нонвойхона')), FactoryKind.sex);
      expect(factoryKindOf(_biz('a', subtype: 'Колбаса')), FactoryKind.zavod);
      expect(factoryKindOf(_biz('a', subtype: 'Переработка молока')), FactoryKind.zavod);
      expect(factoryKindOf(_biz('a', subtype: 'Trikotaj')), FactoryKind.fabrika);
      expect(factoryKindOf(_biz('a', subtype: 'Кулолчилик')), FactoryKind.craft);
      expect(factoryKindOf(_biz('a', subtype: 'Ўз матним')), isNull);
      expect(factoryKindOf(_biz('a')), isNull);
      expect(kFactoryKindBySubtype.length, 32);
    });

    test('filterFactories + compareFactories: қидирув (ном/тур/тавсиф), гуруҳ, тасдиқланган олдинда', () {
      final all = [
        _biz('a', subtype: 'Нонвойхона', name: 'Гурлан нон', createdAt: DateTime(2026, 1, 1)),
        _biz('b', subtype: 'Колбаса', name: 'Мясо', pv: {'status': 'approved'}, createdAt: DateTime(2025)),
        _biz('c', subtype: 'Кулолчилик', name: 'Сопол', createdAt: DateTime(2026, 2, 1)),
      ];
      expect(filterFactories(all, query: 'нон').map((b) => b.id), ['a']);
      expect(filterFactories(all, query: 'NON').map((b) => b.id), ['a']); // лотин
      expect(filterFactories(all, kind: FactoryKind.zavod).map((b) => b.id), ['b']);
      expect(filterFactories(all, query: 'колбаса', kind: FactoryKind.sex), isEmpty);
      expect(([...all]..sort(compareFactories)).map((b) => b.id), ['b', 'c', 'a']);
    });
  });

  group('Завод саҳифаси', () {
    testWidgets('телефон кўринади; меҳмонга «Қўнғироқ» ва «Ёзиш»; эгага қўнғироқ тугмаси йўқ', (t) async {
      await t.pumpWidget(_app(FactoryPageScreen(
        business: _biz('f1'),
        myUid: _visitor,
        loadProducts: (_, __) async => const [],
        loadSeller: (_) async => null,
      )));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('factory_phone')), findsOneWidget);
      expect(find.byKey(const ValueKey('factory_call')), findsOneWidget);
      expect(find.byKey(const ValueKey('factory_write')), findsOneWidget);
      await t.pumpWidget(_app(FactoryPageScreen(
        key: const ValueKey('owner'),
        business: _biz('f1'),
        myUid: _owner,
        loadProducts: (_, __) async => const [],
        loadSeller: (_) async => null,
      )));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('factory_phone')), findsOneWidget);
      expect(find.byKey(const ValueKey('factory_call')), findsNothing);
    });

    testWidgets('фақат ўзиники: каталог + Улгуржи (тасдиқланган сотувчи + ёқилган), нарх плиткада; видео фақат бириктирилган', (t) async {
      List<String>? askedClips;
      await t.pumpWidget(_app(FactoryPageScreen(
        business: _biz('f1', subtype: 'Нонвойхона', factory: {'sellWholesale': true, 'showVideos': true}),
        myUid: _visitor,
        loadProducts: (_, __) async => [_item('a', clips: ['c1'])],
        loadSeller: (_) async => _approvedSeller,
        loadWholesale: (_) async => [_ws('w1', clips: ['c2']), _ws('pp_copy')],
        loadClips: (_, ids) async {
          askedClips = ids;
          return [_clip('c1')];
        },
      )));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('factory_tile_p_a')), findsOneWidget);
      expect(find.byKey(const ValueKey('factory_tile_w_w1')), findsOneWidget);
      expect(find.byKey(const ValueKey('factory_tile_w_pp_copy')), findsNothing, reason: 'AVA pp_* нусхаси заводники эмас');
      expect(find.byKey(const ValueKey('factory_price_p_a')), findsOneWidget);
      expect(find.byKey(const ValueKey('factory_price_w_w1')), findsOneWidget);
      expect(askedClips, ['c1', 'c2']);
      expect(find.byKey(const ValueKey('factory_clip_c1')), findsOneWidget);
      expect(find.byKey(const ValueKey('factory_subtype')), findsOneWidget);
      expect(find.text('Нонвойхона'), findsOneWidget);
    });

    testWidgets('эга 2026-11-29 «шу он»: тасдиқланган сотувчи — Улгуржи маҳсулотлари калит ЎЧИҚ бўлса ҳам дарров; дўкон тугмаси йўқ', (t) async {
      await t.pumpWidget(_app(FactoryPageScreen(
        business: _biz('f1'), // factory йўқ — sellWholesale false
        myUid: _visitor,
        loadProducts: (_, __) async => const [],
        loadSeller: (_) async => _approvedSeller,
        loadWholesale: (_) async => [_ws('w1'), _ws('pp_copy')],
      )));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('factory_tile_w_w1')), findsOneWidget);
      expect(find.byKey(const ValueKey('factory_price_w_w1')), findsOneWidget);
      expect(find.byKey(const ValueKey('factory_tile_w_pp_copy')), findsNothing);
      expect(find.byKey(const ValueKey('factory_wholesale_open')), findsNothing, reason: 'калит фақат дўкон тугмасини бошқаради');
    });

    testWidgets('сотувчи тасдиқланмаган — Улгуржи маҳсулотлари сўралмайди; видео йўқ бўлса сўров йўқ', (t) async {
      var wsLoads = 0;
      var clipLoads = 0;
      await t.pumpWidget(_app(FactoryPageScreen(
        business: _biz('f1', factory: {'sellWholesale': true, 'showVideos': true}),
        myUid: _visitor,
        loadProducts: (_, __) async => [_item('a')],
        loadSeller: (_) async => const WholesaleSeller(phone: _owner, companyName: 'X'),
        loadWholesale: (_) async {
          wsLoads++;
          return [_ws('w1')];
        },
        loadClips: (_, __) async {
          clipLoads++;
          return const [];
        },
      )));
      await t.pumpAndSettle();
      expect(wsLoads, 0);
      expect(clipLoads, 0, reason: 'бириктирилган клип йўқ — сўров ҳам йўқ');
      expect(find.byKey(const ValueKey('factory_wholesale_open')), findsNothing);
    });

    testWidgets('эга Улгуржини ёққан, лекин сотувчи эмас — тушунтириш ва «Улгуржи сотувчи бўлиш»', (t) async {
      await t.pumpWidget(_app(FactoryPageScreen(
        business: _biz('f1', factory: {'sellWholesale': true}),
        myUid: _owner,
        loadProducts: (_, __) async => const [],
        loadSeller: (_) async => null,
      )));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.byKey(const ValueKey('factory_wholesale_register')), 200);
      expect(find.byKey(const ValueKey('factory_wholesale_need_seller')), findsOneWidget);
    });
  });

  group('Бошқариш', () {
    testWidgets('рад этиш сабаби кўринади; бекор қилинган нишон — алоҳида матн; Улгуржи ҳолати', (t) async {
      _tall(t);
      await t.pumpWidget(_app(FactoryManageScreen(
        business: _biz('f1', factory: {'sellWholesale': true}, pv: {'status': 'rejected', 'note': 'Сохта ҳужжат', 'revokedAt': DateTime(2026)}),
        loadSeller: (_) async => _approvedSeller,
      )));
      await t.pumpAndSettle();
      expect(find.text('factory_verify_status_revoked'), findsOneWidget);
      expect(find.byKey(const ValueKey('factory_verify_reason')), findsOneWidget);
      expect(find.text('factory_ws_status_approved'), findsOneWidget);
      expect(find.text('factory_wholesale_profile'), findsOneWidget);
    });

    testWidgets('Улгуржи профили йўқ — «Улгуржи сотувчи бўлиш»', (t) async {
      await t.pumpWidget(_app(FactoryManageScreen(
        business: _biz('f1', factory: {'sellWholesale': true}),
        loadSeller: (_) async => null,
      )));
      await t.pumpAndSettle();
      expect(find.text('factory_ws_status_none'), findsOneWidget);
      expect(find.text('factory_wholesale_register'), findsOneWidget);
    });
  });

  group('Рўйхат', () {
    testWidgets('қидирув, гуруҳ чиплари, «Яна кўрсатиш» (лимит +pageSize)', (t) async {
      _tall(t);
      final limits = <int>[];
      final all = [
        for (var i = 0; i < 5; i++) _biz('n$i', subtype: 'Нонвойхона', name: 'Нон $i'),
        _biz('k1', subtype: 'Колбаса', name: 'Колбаса заводи'),
      ];
      await t.pumpWidget(_app(FactoriesScreen(
        pageSize: 3,
        loadPage: (limit) async {
          limits.add(limit);
          return all.take(limit).toList();
        },
      )));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('factory_more')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('factory_more')));
      await t.pumpAndSettle();
      expect(limits, [3, 6]);
      expect(find.byKey(const ValueKey('factory_more')), findsOneWidget); // 6 == 6 — яна бўлиши мумкин
      await t.tap(find.byKey(const ValueKey('factory_kind_zavod')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('factory_card_k1')), findsOneWidget);
      expect(find.byKey(const ValueKey('factory_card_n0')), findsNothing);
      await t.tap(find.byKey(const ValueKey('factory_kind_all')));
      await t.enterText(find.byKey(const ValueKey('factory_search')), 'zzz');
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('factory_filter_empty')), findsOneWidget);
    });
  });

  group('Кириш йўллари', () {
    test('resolveBusinessPage: завод — FactoryPageScreen; бошқа тур/хато — онлайн дўкон', () async {
      final f = await resolveBusinessPage(ownerPhone: _owner, businessId: 'f1', load: (_) async => _biz('f1'));
      expect(f, isA<FactoryPageScreen>());
      final s = await resolveBusinessPage(
          ownerPhone: _owner, businessId: 's1', load: (_) async => _biz('s1', category: BusinessCategory.retail));
      expect(s, isA<TvShopPublicScreen>());
      final e = await resolveBusinessPage(ownerPhone: _owner, businessId: 'x', load: (_) async => throw StateError('net'));
      expect(e, isA<TvShopPublicScreen>());
      expect(businessPageFor(_biz('f1')), isA<FactoryPageScreen>());
    });

    test('findOwnerFactory: тасдиқланган олдинда; завод йўқ — null', () async {
      final b = await findOwnerFactory(_owner, load: (_) async => [
            _biz('s', category: BusinessCategory.retail),
            _biz('f_new'),
            _biz('f_ok', pv: {'status': 'approved'}),
          ]);
      expect(b?.id, 'f_ok');
      expect(await findOwnerFactory(_owner, load: (_) async => [_biz('s', category: BusinessCategory.retail)]), isNull);
    });

    testWidgets('вакансия: иш берувчи бизнес бўлса номи босиладиган (onOpenEmployer берилмаса ҳам)', (t) async {
      JobAd ad(String kind) => JobAd(
            id: 'v1',
            type: 'work',
            text: 'Талаб',
            title: 'Ишчи',
            authorName: '',
            authorPhone: _owner,
            address: '',
            isUrgent: false,
            status: 'active',
            vacancy: JobVacancy.tryParse({
              'position': 'Ишчи',
              'requirements': 'Талаб 10 белги',
              'salaryNegotiable': true,
              'employerKind': kind,
              'employerId': 'f1',
              'employerName': 'Нон заводи',
            }),
          );
      await t.pumpWidget(_app(VacancyDetailScreen(ad: ad('business'), myUid: _visitor)));
      await t.pumpAndSettle();
      final w = t.widget<InkWell>(find.ancestor(of: find.byKey(const ValueKey('vac_detail_employer')), matching: find.byType(InkWell)));
      expect(w.onTap, isNotNull);
      await t.pumpWidget(_app(VacancyDetailScreen(key: const ValueKey('r'), ad: ad('restaurant'), myUid: _visitor)));
      await t.pumpAndSettle();
      final w2 = t.widget<InkWell>(find.ancestor(of: find.byKey(const ValueKey('vac_detail_employer')), matching: find.byType(InkWell)));
      expect(w2.onTap, isNull);
    });
  });

  group('Оммавий юклаш', () {
    testWidgets('BusinessProductsScreen: харита объектида «Оммавий юклаш» → excel / images', (t) async {
      final kinds = <String>[];
      await t.pumpWidget(_app(BusinessProductsScreen(
        business: _biz('f1'),
        repository: _FakeShopRepo(),
        openBulk: (_, k) async => kinds.add(k),
      )));
      await t.pumpAndSettle();
      for (final k in ['excel', 'images']) {
        await t.tap(find.byKey(const ValueKey('bizprod_bulk_menu')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(ValueKey('bizprod_bulk_$k')));
        await t.pumpAndSettle();
      }
      expect(kinds, ['excel', 'images']);
    });

    testWidgets('ўз дўкони (харитасиз) — менюда йўқ (сервер businessId талаб қилади)', (t) async {
      await t.pumpWidget(_app(BusinessProductsScreen(business: Business.ownShop(ownerId: _owner, name: 'Дўкон'), repository: _FakeShopRepo())));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('bizprod_bulk_menu')), findsNothing);
    });
  });

  group('Админ', () {
    testWidgets('«Тасдиқланганлар» таби + «Бекор қилиш» (сабаб шарт)', (t) async {
      final repo = _FakeRepo();
      await t.pumpWidget(_app(Scaffold(body: ProducerVerificationAdminScreen(repository: repo))));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('producer_tab_1')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('producer_approved_ok1')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('producer_revoke_ok1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('producer_revoke_confirm')));
      await t.pumpAndSettle();
      expect(repo.revoked, isEmpty, reason: 'сабабсиз юборилмайди');
      await t.tap(find.byKey(const ValueKey('producer_revoke_ok1')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('producer_revoke_reason')), 'Сохта ҳужжат');
      await t.tap(find.byKey(const ValueKey('producer_revoke_confirm')));
      await t.pumpAndSettle();
      expect(repo.revoked, [('ok1', 'Сохта ҳужжат')]);
    });
  });
}

class _FakeShopRepo implements TvShopRepository {
  @override
  Future<List<TvShopItem>> fetchByBusiness(String businessId, {String ownerPhone = '', bool onlyActive = true, int limit = 200}) async => const [];
  @override
  Future<List<TvShopItem>> fetchOwnShopItems(String ownerPhone, {bool onlyActive = false}) async => const [];
  @override
  Future<TvShop?> fetchShop(String ownerPhone) async => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

class _FakeRepo implements FactoriesRepository {
  final revoked = <(String, String)>[];
  @override
  Future<List<Business>> fetchPendingVerification({int limit = 100}) async => const [];
  @override
  Future<List<Business>> fetchAvaSuppliers({int limit = 100}) async => const [];
  @override
  Future<List<Business>> fetchApproved({int limit = 200}) async => [_biz('ok1', pv: {'status': 'approved'})];
  @override
  Future<void> adminRevokeVerification(String businessId, {required String reason}) async => revoked.add((businessId, reason));
  @override
  Stream<bool> watchAutoApprove() => Stream.value(true);
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}
