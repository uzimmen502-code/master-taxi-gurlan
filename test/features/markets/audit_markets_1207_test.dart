// ignore_for_file: subtype_of_sealed_class
// Аудит 2026-12-07 (бозорлар): M4 бош саҳифа Аралаш белгиси, M10 build() ичидаги оқимлар, M11 «Эҳтиёт қисмлар»
// AVA блоки бутун каталогни ўқимайди, M13 Уй-жой сарлавҳаси кесилмайди.
import 'dart:io';

import 'package:ava_gurlan/features/ads/screens/cheap_products_screen.dart' show aralashPlatformVisible;
import 'package:ava_gurlan/models/platform_product.dart';
import 'package:ava_gurlan/repositories/platform_products_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

class _Snap extends Fake implements QuerySnapshot<Map<String, dynamic>> {
  @override
  List<QueryDocumentSnapshot<Map<String, dynamic>>> get docs => const [];
}

class _Q implements CollectionReference<Map<String, dynamic>> {
  _Q(this.log);
  final List<String> log;

  @override
  dynamic noSuchMethod(Invocation i) {
    switch (i.memberName) {
      case #where:
        log.add('where:${i.positionalArguments.first}:${i.namedArguments[#whereIn]}');
        return this;
      case #limit:
        log.add('limit:${i.positionalArguments.first}');
        return this;
      case #get:
        log.add('get');
        return Future<QuerySnapshot<Map<String, dynamic>>>.value(_Snap());
    }
    return super.noSuchMethod(i);
  }
}

class _Db implements FirebaseFirestore {
  final log = <String>[];
  @override
  CollectionReference<Map<String, dynamic>> collection(String path) {
    log.add('collection:$path');
    return _Q(log);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('firestore: ${invocation.memberName}');
}

String _src(String path) => File(path).readAsStringSync();

void main() {
  group('M11: рағбат туркумлари бўйича сўров', () {
    test('фақат шина/мой/аккумулятор — `in` сўрови ва чегара (бутун каталог эмас)', () async {
      final db = _Db();
      await PlatformProductsRepository(db: db).fetchByIncentiveCategories(const ['tire', 'Oil', ' battery ']);
      expect(db.log, ['collection:platform_products', 'where:incentiveCategory:[tire, oil, battery]', 'limit:200', 'get']);
    });

    test('чегара: бўш/нотўғри туркум — сўров юборилмайди', () async {
      final db = _Db();
      expect(await PlatformProductsRepository(db: db).fetchByIncentiveCategories(const ['', 'x']), isEmpty);
      expect(db.log, isEmpty);
    });

    test('«Эҳтиёт қисмлар» блоки fetchCatalog (2000 та) ишлатмайди', () {
      final s = _src('lib/features/markets/widgets/auto_parts_header.dart');
      expect(s.contains('fetchByIncentiveCategories(kAutoPartsAvaCategories)'), isTrue);
      expect(s.contains('.fetchCatalog'), isFalse);
    });
  });

  group('M4: супермаркет модули ёпиқ — маҳсулотлари Аралашда ҳам йўқ (эга 2026-12-07, админ ҳам)', () {
    const sm = PlatformProduct(id: 'a', name: 'A', price: 1, supermarketGroupId: 'onion');
    const plain = PlatformProduct(id: 'b', name: 'B', price: 1);
    const free = PlatformProduct(id: 'c', name: 'C', price: 0);

    test('модул очиқ — иккаласи ҳам; ёпиқ — фақат супермаркетга тегишли бўлмагани', () {
      expect(aralashPlatformVisible(sm, smOpen: true), isTrue);
      expect(aralashPlatformVisible(plain, smOpen: true), isTrue);
      expect(aralashPlatformVisible(sm, smOpen: false), isFalse);
      expect(aralashPlatformVisible(plain, smOpen: false), isTrue);
    });

    test('чегара: нархсиз (0) — ҳеч қачон', () {
      expect(aralashPlatformVisible(free, smOpen: true), isFalse);
    });

    test('Аралаш экрани ва бош саҳифа тасмаси бир хил қоидани ишлатади', () {
      final home = _src('lib/features/home/widgets/home_market_section.dart');
      expect(home.contains("aralashPlatformVisible(p, smOpen: smOpen)"), isTrue);
      expect(home.contains("HomeModuleGate.canOpen('supermarket')"), isTrue);
      final screen = _src('lib/features/ads/screens/cheap_products_screen.dart');
      expect(screen.contains('aralashPlatformVisible(p, smOpen: smOpen)'), isTrue);
    });
  });

  test('M4: бош саҳифа Аралаш тасмаси — белги Аралаш экранидаги ягона қоида бўйича', () {
    final s = _src('lib/features/home/widgets/home_market_section.dart');
    expect(s.contains('aralashPlatformBadgeKey(p)'), isTrue);
    final tile = s.substring(s.indexOf('Widget _platformTile'), s.indexOf('Widget _wholesaleTile'));
    expect(tile.contains("tr('wholesale_screen_title')"), isFalse, reason: 'ҳаммасига «Улгуржи» ёзилмайди');
  });

  test('M10: Уй-жой ва Логистика экранларида оқим build() ичида яратилмайди', () {
    final banned = {
      'lib/features/realty/screens/realty_screen.dart': ['stream: _repo.watch'],
      'lib/features/realty/screens/realty_map_screen.dart': ['stream: _repo.watch', 'stream: _repo.watchUnlocksLeft()'],
      'lib/features/realty/screens/realty_alerts_screen.dart': ['stream: _repo.watch', 'future: repo.fetchListings'],
      'lib/features/realty/screens/realty_detail_screen.dart': ['unlocksLeft: _repo.watchUnlocksLeft()'],
      'lib/features/realty/screens/my_realty_listings_screen.dart': ['stream: repo.watchMine()'],
      'lib/features/logistics/screens/logistics_home_screen.dart': ['stream: _repo.myOrders'],
      'lib/features/logistics/screens/logistics_order_screen.dart': ['stream: _repo.watch', 'stream: repository.watchCustody'],
    };
    banned.forEach((path, patterns) {
      final s = _src(path);
      for (final p in patterns) {
        expect(s.contains(p), isFalse, reason: '$path: $p');
      }
    });
  });

  group('M13: Уй-жой сарлавҳаси тор экранда кесилмайди', () {
    testWidgets('FittedBox(scaleDown) — 4 тугма ёнида ҳам бутун матн («Уй-…» эмас)', (t) async {
      t.view.physicalSize = const Size(320 * 3, 640 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            title: const FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text('Уй-жой бозори', key: ValueKey('t')),
            ),
            actions: [for (var i = 0; i < 4; i++) IconButton(onPressed: () {}, icon: const Icon(Icons.add))],
          ),
        ),
      ));
      final p = t.renderObject<RenderParagraph>(find.byKey(const ValueKey('t')));
      expect(p.didExceedMaxLines, isFalse);
      expect(p.size.width, greaterThan(0));
      expect(_src('lib/features/realty/screens/realty_screen.dart').contains("key: const ValueKey('realty_appbar_title')"), isTrue);
    });
  });
}
