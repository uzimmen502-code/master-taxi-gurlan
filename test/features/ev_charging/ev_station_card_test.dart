import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ava_gurlan/features/ev_charging/widgets/ev_station_card.dart';
import 'package:ava_gurlan/models/ev_charging_station.dart';

EvChargingStation _station({
  List<String> chargingTypes = const [],
  List<String> connectors = const [],
  num? powerKw,
  num? price,
  String? operatorName,
  String? note,
  String? name,
  String? sourceType,
  String? sourceProvider,
  String? listingType,
}) =>
    EvChargingStation(
      id: 's1',
      latitude: 41.55,
      longitude: 60.60,
      geohash: 'abcd',
      chargingTypes: chargingTypes,
      connectors: connectors,
      powerKw: powerKw,
      price: price,
      operatorName: operatorName,
      note: note,
      status: 'unknown',
      verificationStatus: 'community',
      confirmationCount: 0,
      reportCount: 0,
      createdBy: 'u1',
      isActive: true,
      name: name,
      sourceType: sourceType,
      sourceProvider: sourceProvider,
      listingType: listingType,
    );

Future<void> _pump(WidgetTester tester, EvChargingStation station) {
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: EvStationCard(
          station: station,
          distanceKm: 1.2,
          onNavigate: () {},
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('mavjud bo\'lmagan maydonlar ko\'rsatilmaydi', (tester) async {
    await _pump(tester, _station());

    expect(find.textContaining('🔋'), findsNothing);
    expect(find.textContaining('💰'), findsNothing);
    expect(find.textContaining('🏢'), findsNothing);
    expect(find.textContaining('📝'), findsNothing);
    // Masofa doim ko'rsatiladi (test muhitida context.tr kalitni qaytaradi).
    expect(find.textContaining('1.2 ev_trip_km'), findsOneWidget);
  });

  testWidgets('mavjud maydonlar ko\'rsatiladi', (tester) async {
    await _pump(
      tester,
      _station(
        chargingTypes: const ['DC'],
        connectors: const ['CCS2'],
        powerKw: 120,
        price: 1500,
        operatorName: 'EV Power',
      ),
    );

    expect(find.textContaining('DC'), findsOneWidget);
    expect(find.textContaining('CCS2'), findsOneWidget);
    expect(find.textContaining('120 kW'), findsOneWidget);
    expect(find.textContaining('EV Power'), findsOneWidget);
  });

  testWidgets('ishonchlilik ogohlantirishi doim ko\'rsatiladi', (tester) async {
    await _pump(tester, _station());
    expect(
      find.textContaining('ev_card_disclaimer'),
      findsOneWidget,
    );
  });

  testWidgets('импорт станцияси — ном ва "Очиқ манбадан" белгиси', (tester) async {
    await _pump(
      tester,
      _station(
        name: 'Tok Bor',
        sourceType: 'import',
        sourceProvider: 'OpenStreetMap',
      ),
    );
    expect(find.text('Tok Bor'), findsOneWidget);
    expect(find.textContaining('ev_card_open_source'), findsOneWidget);
    expect(find.textContaining('OpenStreetMap'), findsOneWidget);
  });

  testWidgets('жамоа станцияси — "Очиқ манбадан" белгиси йўқ', (tester) async {
    await _pump(tester, _station());
    expect(find.textContaining('ev_card_open_source'), findsNothing);
    expect(find.text('ev_trip_station'), findsOneWidget);
  });

  testWidgets('пуллик станция — "Расмий рўйхат" белгиси', (tester) async {
    await _pump(tester, _station(listingType: 'paid'));
    expect(find.textContaining('ev_card_official_listing'), findsOneWidget);
  });

  testWidgets('жамоа станцияси — "Расмий рўйхат" белгиси йўқ', (tester) async {
    await _pump(tester, _station());
    expect(find.textContaining('ev_card_official_listing'), findsNothing);
  });
  group('Эга станцияни ўчиради (эга 2026-12-03)', () {
    Future<void> pumpOwner(WidgetTester tester, Future<void> Function()? onDelete) => tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => TextButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: ctx,
                    builder: (_) => SingleChildScrollView(
                      child: EvStationCard(
                        station: _station(listingType: 'paid'),
                        distanceKm: null,
                        onNavigate: () {},
                        onOwnerDelete: onDelete,
                      ),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );

    testWidgets('эга эмас — тугма йўқ', (tester) async {
      await _pump(tester, _station());
      expect(find.byKey(const ValueKey('ev_station_owner_delete')), findsNothing);
    });

    testWidgets('эга — тасдиқ матни (пул қайтмайди) → ўчирилади, варақ ёпилади', (tester) async {
      var calls = 0;
      await pumpOwner(tester, () async => calls++);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ev_station_owner_delete')));
      await tester.pumpAndSettle();
      expect(find.text('ev_owner_delete_body'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ev_station_owner_delete_confirm')));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.byType(EvStationCard), findsNothing);
      expect(find.text('ev_owner_deleted'), findsOneWidget);
    });

    testWidgets('эга — хато бўлса варақ қолади ва хато матни', (tester) async {
      await pumpOwner(tester, () async => throw StateError('x'));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ev_station_owner_delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ev_station_owner_delete_confirm')));
      await tester.pumpAndSettle();
      expect(find.byType(EvStationCard), findsOneWidget);
      expect(find.text('ev_owner_delete_failed'), findsOneWidget);
    });
  });
}