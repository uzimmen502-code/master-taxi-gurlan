import 'dart:io';

import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/features/home/widgets/home_ev_section.dart';
import 'package:ava_gurlan/features/home/widgets/home_realty_section.dart';
import 'package:ava_gurlan/models/district_static_map.dart';
import 'package:ava_gurlan/models/ev_charging_station.dart';
import 'package:ava_gurlan/models/realty_listing.dart';
import 'package:ava_gurlan/repositories/district_static_map_repository.dart';
import 'package:ava_gurlan/repositories/ev_station_repository.dart';
import 'package:ava_gurlan/repositories/realty_repository.dart';
import 'package:ava_gurlan/services/location_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Бош саҳифа харита расмлари (эга 2026-12-06): «сервер ҳар туман учун кунига бир марта харита
/// расмини тайёрлайди, бош экран кешланган расмни кўрсатади».
///
/// - Кўчмас мулк: фаол туман метаданоти БИР МАРТА ўқилади, сервер расми кўрсатилади; йўқ — плейсхолдер.
/// - EV: бутун мамлакат listener'и (`watchAllActive`) йўқ; атрофдагилар бир марта; аниқ GPS расм
///   сўровига кетмайди (дағаллаштирилган марказ).
///
/// Локализация делегати уланмаган — `context.tr` калитнинг ўзини қайтаради.

class _FakeRealtyRepo implements RealtyRepository {
  _FakeRealtyRepo(this.list);

  final List<RealtyListing> list;

  @override
  Stream<List<RealtyListing>> watchScoped(GeoScope scope,
          {RealtyTier? tier, RealtyDeal? deal, required int limit}) =>
      Stream.value(list);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeMaps implements DistrictStaticMapRepository {
  _FakeMaps(this.map);

  final DistrictStaticMap? map;
  final calls = <String>[];

  @override
  Future<DistrictStaticMap?> fetch(
      {required String kind, required String districtId}) async {
    calls.add('$kind/$districtId');
    return map;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeEvRepo implements EvStationRepository {
  _FakeEvRepo(this.list, {this.error});

  final List<EvChargingStation> list;
  final Object? error;
  final nearbyCalls = <(double, double, double)>[];
  int allActiveCalls = 0;

  @override
  Future<List<EvChargingStation>> fetchNearby(
      {required double lat, required double lng, double radiusKm = 20}) async {
    nearbyCalls.add((lat, lng, radiusKm));
    if (error != null) throw error!;
    return list;
  }

  @override
  Stream<List<EvChargingStation>> watchAllActive() {
    allActiveCalls++;
    return Stream.value(list);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

RealtyListing _listing(String id) => RealtyListing(
      id: id,
      ownerKey: 'k',
      ownerName: 'Эга',
      deal: RealtyDeal.sale,
      tier: RealtyTier.plain,
      title: 'Уй $id',
      text: '',
      areaLat: 41.85,
      areaLng: 60.39,
      status: 'active',
    );

EvChargingStation _station(String id, double lat, double lng,
        {String? occupancy}) =>
    EvChargingStation(
      id: id,
      latitude: lat,
      longitude: lng,
      geohash: '',
      chargingTypes: const [],
      connectors: const [],
      status: 'working',
      verificationStatus: 'community',
      confirmationCount: 0,
      reportCount: 0,
      createdBy: 'u',
      isActive: true,
      occupancy: occupancy,
      occupancyAt: occupancy == null ? null : DateTime.now(),
    );

const _url =
    'https://firebasestorage.googleapis.com/v0/b/b/o/district_static_maps%2Frealty%2Fgurlan.png?alt=media&token=t-1';

DistrictStaticMap _map({String imageUrl = _url, int markers = 7}) =>
    DistrictStaticMap(
      kind: 'realty',
      districtId: 'gurlan',
      imageUrl: imageUrl,
      itemCount: markers,
      markerCount: markers,
      signature: 'sig1',
    );

Widget _host(Widget child) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  setUp(() {
    GeoContext.homeOverride =
        () => const GeoArea(regionId: 'xorazm', districtId: 'gurlan');
  });
  tearDown(() => GeoContext.homeOverride = null);

  group('HomeRealtySection — сервер тайёрлаган туман расми', () {
    testWidgets('метаданот бор: расм шу ҳаволадан, кеш калити signature билан; бир марта ўқилади',
        (tester) async {
      final maps = _FakeMaps(_map());
      var mapOpened = 0;
      await tester.pumpWidget(_host(HomeRealtySection(
        repository: _FakeRealtyRepo([_listing('a'), _listing('b')]),
        mapRepository: maps,
        onOpenAll: () {},
        onOpenMap: () => mapOpened++,
        onOpenListing: (_) {},
      )));
      await _settle(tester);

      expect(maps.calls, ['realty/gurlan'], reason: 'фаол туман, бир марта');
      final img = tester.widget<CachedNetworkImage>(find.byType(CachedNetworkImage));
      expect(img.imageUrl, _url);
      expect(img.cacheKey, 'dsm_realty_gurlan_sig1');
      expect(img.httpHeaders, isNull, reason: 'ID токен сарлавҳаси керак эмас');
      expect(img.imageUrl.contains('evStaticMap'), isFalse);
      expect(find.textContaining('7 realty_package_objects'), findsOneWidget);
      expect(find.byKey(const ValueKey('home_realty_map_placeholder')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('home_realty_map')));
      expect(mapOpened, 1, reason: 'босилса жонли харита');
    });

    testWidgets('метаданот йўқ: плейсхолдер, расм ва хато йўқ; босилса барибир харита',
        (tester) async {
      var mapOpened = 0;
      await tester.pumpWidget(_host(HomeRealtySection(
        repository: _FakeRealtyRepo([_listing('a')]),
        mapRepository: _FakeMaps(null),
        onOpenAll: () {},
        onOpenMap: () => mapOpened++,
        onOpenListing: (_) {},
      )));
      await _settle(tester);

      expect(find.byType(CachedNetworkImage), findsNothing);
      expect(find.byKey(const ValueKey('home_realty_map_placeholder')), findsOneWidget);
      expect(find.text('home_section_error'), findsNothing);
      expect(find.textContaining('realty_package_objects'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('home_realty_map')));
      expect(mapOpened, 1);
    });

    testWidgets('туман бўшаган (сервер ҳаволани бўшатган) — плейсхолдер', (tester) async {
      await tester.pumpWidget(_host(HomeRealtySection(
        repository: _FakeRealtyRepo([_listing('a')]),
        mapRepository: _FakeMaps(_map(imageUrl: '', markers: 0)),
        onOpenAll: () {},
        onOpenMap: () {},
        onOpenListing: (_) {},
      )));
      await _settle(tester);
      expect(find.byType(CachedNetworkImage), findsNothing);
      expect(find.byKey(const ValueKey('home_realty_map_placeholder')), findsOneWidget);
    });
  });

  group('DistrictStaticMap', () {
    test('hasImage: https ҳавола ва камида битта пин', () {
      expect(_map().hasImage, isTrue);
      expect(_map(imageUrl: '').hasImage, isFalse);
      expect(_map(markers: 0).hasImage, isFalse);
      expect(_map(imageUrl: 'http://x').hasImage, isFalse);
    });

    test('fromMap: эски/етишмаган майдонлар — бўш қийматлар', () {
      final m = DistrictStaticMap.fromMap(const {'kind': 'realty'});
      expect(m.imageUrl, '');
      expect(m.markerCount, 0);
      expect(m.hasImage, isFalse);
      expect(DistrictStaticMap.docIdFor('realty', 'gurlan'), 'realty_gurlan');
    });

    test('fetch: туман ID йўқ/яроқсиз — Firestore\'га мурожаат йўқ, null', () async {
      // `db` берилмаган — Firestore'га борса, тест Firebase'сиз йиқиларди.
      final repo = DistrictStaticMapRepository();
      expect(await repo.fetch(kind: 'realty', districtId: ''), isNull);
      expect(await repo.fetch(kind: 'realty', districtId: 'a/b'), isNull);
    });
  });

  group('HomeEvSection — бутун мамлакат listener\'и йўқ', () {
    Future<Map<String, String>> headers() async => const {'Authorization': 'Bearer t'};

    testWidgets('GPS бор: атрофдагилар БИР МАРТА; watchAllActive ЙЎҚ; расм маркази дағал',
        (tester) async {
      final repo = _FakeEvRepo([
        _station('a', 41.845, 60.39, occupancy: 'free'),
        _station('b', 41.90, 60.40, occupancy: 'busy'),
        _station('c', 41.86, 60.41),
      ]);
      await tester.pumpWidget(_host(HomeEvSection(
        onOpenMap: () {},
        repository: repo,
        mapHeaders: headers,
        locate: () async => const LocationCoords(lat: 41.8412345, lng: 60.3898765),
      )));
      await _settle(tester);

      expect(repo.allActiveCalls, 0);
      expect(repo.nearbyCalls, [(41.8412345, 60.3898765, EvHomeView.radiusKm)]);
      final img = tester.widget<CachedNetworkImage>(find.byType(CachedNetworkImage));
      expect(img.imageUrl, contains('lat=41.84&lng=60.39'));
      expect(img.imageUrl.contains('41.8412345'), isFalse, reason: 'аниқ GPS серверга кетмайди');
      expect(img.imageUrl.contains('60.3898765'), isFalse);
      expect(find.byKey(const ValueKey('home_ev_nearby')), findsOneWidget);
      expect(find.text('home_ev_free: 1'), findsOneWidget);
      expect(find.text('home_ev_busy: 1'), findsOneWidget);
      expect(find.text('home_ev_unknown: 1'), findsOneWidget);
      expect(find.byKey(const ValueKey('home_ev_map_placeholder')), findsNothing);
    });

    testWidgets('GPS йўқ — профил манзили ишлатилади', (tester) async {
      final repo = _FakeEvRepo([_station('a', 41.845, 60.39)]);
      await tester.pumpWidget(_host(HomeEvSection(
        onOpenMap: () {},
        repository: repo,
        mapHeaders: headers,
        userLat: 41.55,
        userLng: 60.63,
        locate: () async => null,
      )));
      await _settle(tester);
      expect(repo.nearbyCalls, [(41.55, 60.63, EvHomeView.radiusKm)]);
      expect(repo.allActiveCalls, 0);
    });

    testWidgets('координата умуман йўқ: ўқиш ҳам йўқ, плейсхолдер (хато девори эмас)',
        (tester) async {
      final repo = _FakeEvRepo([_station('a', 41.845, 60.39)]);
      var opened = 0;
      await tester.pumpWidget(_host(HomeEvSection(
        onOpenMap: () => opened++,
        repository: repo,
        mapHeaders: headers,
        locate: () async => null,
      )));
      await _settle(tester);
      expect(repo.nearbyCalls, isEmpty);
      expect(repo.allActiveCalls, 0);
      expect(find.byType(CachedNetworkImage), findsNothing);
      expect(find.byKey(const ValueKey('home_ev_map_placeholder')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_ev_none_nearby')), findsNothing);
      expect(find.text('home_section_error'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('home_ev_map_placeholder')));
      expect(opened, 1, reason: 'босилса жонли харита');
    });

    testWidgets('атрофда станция йўқ: плейсхолдер + «20 км ичида станция йўқ»', (tester) async {
      await tester.pumpWidget(_host(HomeEvSection(
        onOpenMap: () {},
        repository: _FakeEvRepo(const []),
        mapHeaders: headers,
        locate: () async => const LocationCoords(lat: 40.0, lng: 71.0),
      )));
      await _settle(tester);
      expect(find.byType(CachedNetworkImage), findsNothing);
      expect(find.byKey(const ValueKey('home_ev_map_placeholder')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_ev_none_nearby')), findsOneWidget);
    });

    testWidgets('ўқиш хатоси (меҳмон: permission-denied) — ихчам хато қатори', (tester) async {
      await tester.pumpWidget(_host(HomeEvSection(
        onOpenMap: () {},
        repository: _FakeEvRepo(const [], error: Exception('permission-denied')),
        mapHeaders: headers,
        locate: () async => const LocationCoords(lat: 41.84, lng: 60.39),
      )));
      await _settle(tester);
      expect(find.text('home_section_error'), findsOneWidget);
    });

    test('coarseMapCoord: 0.01° тўр', () {
      expect(coarseMapCoord(41.8412345), 41.84);
      expect(coarseMapCoord(60.3898765), 60.39);
      expect(coarseMapCoord(41.845), closeTo(41.85, 1e-9));
    });
  });

  group('манба қулфлари', () {
    test('бош саҳифа EV бўлими бутун мамлакатни тингламайди', () {
      final src = File('lib/features/home/widgets/home_ev_section.dart').readAsStringSync();
      expect(src.contains('watchAllActive('), isFalse);
      expect(src.contains('.listen('), isFalse);
      expect(src.contains('fetchNearby('), isTrue);
    });

    test('кўчмас мулк бўлими evStaticMap\'га сўров юбормайди, метаданотни бир марта ўқийди', () {
      final src = File('lib/features/home/widgets/home_realty_section.dart').readAsStringSync();
      expect(src.contains('kEvStaticMapEndpoint'), isFalse);
      expect(src.contains('evStaticMapHeaders'), isFalse);
      expect(src.contains('_maps.fetch('), isTrue);
      expect(src.contains("collection('district_static_maps')"), isFalse,
          reason: 'Firestore йўли репозиторийда');
      final repo = File('lib/repositories/district_static_map_repository.dart').readAsStringSync();
      expect(repo.contains('.snapshots()'), isFalse, reason: 'listener йўқ');
      expect(repo.contains('.get()'), isTrue);
    });
  });
}
