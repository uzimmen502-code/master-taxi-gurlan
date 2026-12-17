// Посилка: жўнатувчи нуқтаси, курьерга олдиндан «қаердан → қаерга», қабул қилувчи
// кузатуви, админ/жўнатувчи кўриниши (эга 2026-11-29).
//
//   flutter test test/features/logistics/parcel_tracking_test.dart
//
// Харита (GoogleMap) ва танлагич алмаштирилади — плагинлар тестда очилмайди.
// Локализация делегати атайлаб йўқ: `context.tr(key)` калитнинг ўзини қайтаради.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/demand_offer/domain/demand_match.dart';
import 'package:ava_gurlan/features/logistics/data/logistics_repository.dart';
import 'package:ava_gurlan/features/logistics/domain/logistics_models.dart';
import 'package:ava_gurlan/features/logistics/screens/incoming_parcels_screen.dart';
import 'package:ava_gurlan/features/logistics/screens/logistics_home_screen.dart';
import 'package:ava_gurlan/features/logistics/screens/logistics_order_screen.dart';
import 'package:ava_gurlan/features/logistics/screens/logistics_send_screen.dart';
import 'package:ava_gurlan/features/logistics/ui/leg_actions.dart';
import 'package:ava_gurlan/features/logistics/widgets/parcel_route_preview.dart';
import 'package:ava_gurlan/models/geo_area.dart';
import 'package:ava_gurlan/repositories/service_config_repository.dart';

const _sPin = RecipientPin(lat: 41.8411, lng: 60.3855);
const _rPin = RecipientPin(lat: 41.856123, lng: 60.391235);

class _Picker {
  _Picker(this.result);
  RecipientPin? result;
  final List<RecipientPin?> calls = [];
  Future<RecipientPin?> call(BuildContext context, RecipientPin? current) async {
    calls.add(current);
    return result;
  }
}

class _FakeRepo implements LogisticsRepository {
  _FakeRepo({this.order, this.shipments = const [], this.incoming = const [], this.pins = const ShipmentPins()});

  final LogisticsOrder? order;
  final List<Shipment> shipments;
  List<IncomingParcel> incoming;
  final ShipmentPins pins;

  final List<Map<String, Object?>> created = [];
  final List<String?> incomingCalls = [];
  final List<String> pinCalls = [];

  @override
  String newRequestId() => 'req-test-0001';

  @override
  Future<LogisticsQuote> quote({
    required LogisticsPoint origin,
    required LogisticsPoint destination,
    required List<ParcelSpec> parcels,
  }) async =>
      LogisticsQuote.fromMap({
        'tariffVersion': 7,
        'total': 25000,
        'parcels': [
          {'customerPrice': 25000, 'zone': 'ZONE_1', 'tariffVersion': 7},
        ],
      });

  @override
  Future<CreateOrderResult> createOrder({
    required String clientRequestId,
    required LogisticsPoint origin,
    required LogisticsPoint destination,
    required List<ParcelSpec> parcels,
    required String recipientName,
    required String recipientPhone,
    String note = '',
    DateTime? termsAcceptedAt,
    String? termsVersion,
    RecipientPin? recipientLocation,
    RecipientPin? senderLocation,
  }) async {
    created.add({'recipientPin': recipientLocation, 'senderPin': senderLocation});
    return CreateOrderResult.fromMap({
      'orderId': 'O1',
      'shipmentIds': ['S1']
    });
  }

  @override
  Future<ShipmentPins> shipmentPins(String shipmentId) async {
    pinCalls.add(shipmentId);
    return pins;
  }

  @override
  Future<List<IncomingParcel>> incomingParcels({String? shipmentId}) async {
    incomingCalls.add(shipmentId);
    return shipmentId == null ? incoming : incoming.where((p) => p.shipmentId == shipmentId).toList();
  }

  @override
  Future<RecipientPin?> recipientLocation(String shipmentId) async => null;

  @override
  Stream<LogisticsOrder?> watchOrder(String orderId) => Stream.value(order);

  @override
  Stream<List<LogisticsOrder>> myOrders(String ownerId, {int limit = 50}) => Stream.value(const []);

  @override
  Stream<List<Shipment>> watchShipmentsOfOrder(String orderId, {required String ownerId}) => Stream.value(shipments);

  @override
  Stream<List<CustodyEvent>> watchCustody(String shipmentId, {required String ownerId}) => Stream.value(const []);

  @override
  Stream<Shipment?> watchShipment(String shipmentId) => Stream.value(null);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeGeo implements ServiceConfigRepository {
  @override
  Future<List<GeoRegion>> fetchRegions({bool activeOnly = true}) async =>
      const [GeoRegion(id: 'xorazm', name: 'Xorazm')];

  // Туман мажбурий (эга 2026-12-17) — форма учун битта туман.
  @override
  Future<List<GeoDistrict>> fetchDistricts(String regionId, {bool activeOnly = true}) async =>
      regionId == 'xorazm' ? const [GeoDistrict(id: 'gurlan', regionId: 'xorazm', name: 'Gurlan')] : const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Харита ўрнига — нуқталар рўйхати (тест нима чизилишини текширади).
Widget _fakeMap(BuildContext context, List<RoutePreviewPoint> pts) => SizedBox(
      key: const ValueKey('fake-map'),
      child: Text(pts.map((p) => '${p.kind.name}:${p.lat},${p.lng}').join('|')),
    );

Widget _app(Widget child) => MaterialApp(theme: AppTheme.light, home: child);

LogisticsOrder _order() => LogisticsOrder.fromMap('O1', {
      'ownerId': 'U1',
      'status': 'awaiting_payment',
      'customerPriceTotal': 25000,
      'recipient': {'name': 'Olim aka', 'phone': '998905556677'},
    });

Shipment _ship({String status = 'awaiting_payment', bool senderPin = false}) => Shipment.fromMap('S1', {
      'orderId': 'O1',
      'ownerId': 'U1',
      'trackingNumber': 'AVA-1',
      'status': status,
      'paymentStatus': 'pending',
      'legIds': ['L1'],
      if (senderPin) 'senderLocationMeta': {'set': true, 'source': 'map_pin'},
    });

IncomingParcel _incoming({bool inDelivery = false, Map<String, Object?>? courier, String status = 'ready'}) =>
    IncomingParcel.fromMap({
      'shipmentId': 'S1',
      'trackingNumber': 'AVA-26-1129-000001',
      'status': status,
      'senderName': 'Botir',
      'toAddress': 'Gurlan, Bog\'cha 5',
      'inDelivery': inDelivery,
      'courier': courier,
    });

void main() {
  group('Моделлар', () {
    test('IncomingParcel.fromMap / listFrom — телефон майдони йўқ, курьер нуқтаси', () {
      final list = IncomingParcel.listFrom({
        'parcels': [
          {
            'shipmentId': 'S1',
            'trackingNumber': 'T1',
            'status': 'in_transit',
            'senderName': 'Botir',
            'inDelivery': true,
            'courier': {'lat': 41.85, 'lng': 60.39, 'updatedAt': '2026-11-29T08:00:00.000Z'},
            'createdAt': '2026-11-29T07:00:00.000Z',
          },
          'junk',
        ],
      });
      expect(list, hasLength(1));
      final p = list.single;
      expect(p.status, ShipmentStatus.inTransit);
      expect(p.inDelivery, isTrue);
      expect(p.courier, const RecipientPin(lat: 41.85, lng: 60.39));
      expect(p.courierUpdatedAt, DateTime.utc(2026, 11, 29, 8));
      expect(IncomingParcel.listFrom(null), isEmpty);
      expect(IncomingParcel.listFrom({'parcels': 'x'}), isEmpty);
      expect(_incoming().courier, isNull);
    });

    test('ShipmentPins.fromMap: иккаласи / фақат қабул қилувчи / бўш', () {
      final both = ShipmentPins.fromMap({
        'sender': {'lat': 41.8411, 'lng': 60.3855},
        'recipient': {'lat': 41.856123, 'lng': 60.391235},
      });
      expect(both.sender, _sPin);
      expect(both.recipient, _rPin);
      final rOnly = ShipmentPins.fromMap({
        'sender': null,
        'recipient': {'lat': 41.856123, 'lng': 60.391235}
      });
      expect(rOnly.sender, isNull);
      expect(ShipmentPins.fromMap(null).isEmpty, isTrue);
      expect(
          ShipmentPins.fromMap({
            'sender': {'lat': 'x', 'lng': 1}
          }).sender,
          isNull);
    });

    test('MatchContact: route.from/to; йўқ бўлса hasRoute=false (эски match)', () {
      final c = MatchContact.fromMap({
        'stage': 1,
        'route': {
          'from': {'lat': 41.8411, 'lng': 60.3855},
          'to': {'lat': 41.856123, 'lng': 60.391235},
          'source': 'map_pin',
        },
      })!;
      expect(c.hasRoute, isTrue);
      expect([c.routeFrom!.lat, c.routeTo!.lng], [41.8411, 60.391235]);
      final half = MatchContact.fromMap({
        'stage': 1,
        'route': {
          'from': null,
          'to': {'lat': 41.7, 'lng': 60.5}
        }
      })!;
      expect(half.routeFrom, isNull);
      expect(half.routeTo!.lat, 41.7);
      expect(MatchContact.fromMap({'stage': 1})!.hasRoute, isFalse);
    });

    test('Shipment.senderLocationSet', () {
      expect(
          Shipment.fromMap('S1', {
            'senderLocationMeta': {'set': true}
          }).senderLocationSet,
          isTrue);
      expect(Shipment.fromMap('S1', const {}).senderLocationSet, isFalse);
    });

    test('routePreviewZoom: битта нуқта — 15; узоқроқ — кичикроқ zoom; чегараланган', () {
      const a = RoutePreviewPoint(RoutePointKind.from, 41.84, 60.38);
      const b = RoutePreviewPoint(RoutePointKind.to, 41.86, 60.40);
      const far = RoutePreviewPoint(RoutePointKind.to, 41.28, 69.2);
      expect(routePreviewZoom(const [a]), 15);
      expect(routePreviewZoom(const [a, b]) > routePreviewZoom(const [a, far]), isTrue);
      expect(routePreviewZoom(const [a, a]), 15);
      expect(routePreviewZoom(const [a, far]) >= 3, isTrue);
    });
  });

  group('ParcelRoutePreview', () {
    testWidgets('нуқталар харитага берилади; «Харитада очиш» — тўғри координата', (tester) async {
      final opened = <List<double>>[];
      await tester.pumpWidget(_app(Scaffold(
        body: ParcelRoutePreview(
          from: const RoutePreviewPoint(RoutePointKind.from, 41.8411, 60.3855),
          to: const RoutePreviewPoint(RoutePointKind.to, 41.856123, 60.391235),
          mapBuilder: _fakeMap,
          opener: (lat, lng) async {
            opened.add([lat, lng]);
            return true;
          },
        ),
      )));
      expect(find.text('from:41.8411,60.3855|to:41.856123,60.391235'), findsOneWidget);
      expect(find.text('logistics_route_from'), findsOneWidget);
      expect(find.text('logistics_route_to'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('route-open-from')));
      await tester.tap(find.byKey(const ValueKey('route-open-to')));
      await tester.pump();
      expect(opened, [
        [41.8411, 60.3855],
        [41.856123, 60.391235],
      ]);
    });

    testWidgets('очилмаса — хато матни; нуқтасиз — ҳеч нарса чизилмайди', (tester) async {
      await tester.pumpWidget(_app(Scaffold(
        body: ParcelRoutePreview(
          to: const RoutePreviewPoint(RoutePointKind.to, 41.7, 60.5),
          mapBuilder: _fakeMap,
          opener: (_, __) async => false,
        ),
      )));
      expect(find.byKey(const ValueKey('route-open-from')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('route-open-to')));
      await tester.pump();
      expect(find.text('logistics_recipient_pin_open_failed'), findsOneWidget);
      await tester.pumpWidget(_app(const Scaffold(body: ParcelRoutePreview())));
      expect(find.byKey(const ValueKey('parcel-route-preview')), findsNothing);
    });
  });

  group('Курьер — олдиндан маршрут (LegActions)', () {
    DemandMatch match({required String status, Map<String, dynamic>? contact}) => DemandMatch.fromMap('L1_K1', {
          'demandId': 'L1',
          'providerId': 'K1',
          'module': 'logistics',
          'mode': 'quote',
          'status': status,
          'score': 0.5,
          'createdAt': '2026-11-29T08:00:00.000Z',
          'expiresAt': '2026-12-02T08:00:00.000Z',
          'projection': {
            'title': 'Jo\'natma AVA-1',
            'attributes': {
              'shipmentId': 'S1',
              'trackingNumber': 'AVA-1',
              'legKind': 'direct',
              'legIndex': 0,
              'legCount': 1,
              'payout': 8000
            },
          },
          if (contact != null) 'contactUnlocked': contact,
        });

    Future<void> pump(WidgetTester tester, DemandMatch m) async {
      await tester.pumpWidget(_app(Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: 360,
            child: LogisticsLegActions(match: m, providerId: 'K1', repository: _FakeRepo(), routeMapBuilder: _fakeMap),
          ),
        ),
      )));
      await tester.pump();
      await tester.pump();
    }

    const route = {
      'from': {'lat': 41.8411, 'lng': 60.3855},
      'to': {'lat': 41.856123, 'lng': 60.391235},
      'source': 'map_pin',
    };

    testWidgets('accepted (олишдан олдин): FROM→TO харита + иккала «Харитада очиш»; олиш тугмаси', (tester) async {
      await pump(
          tester, match(status: 'accepted', contact: {'stage': 1, 'ownerPhone': '998901110001', 'route': route}));
      expect(find.byKey(const ValueKey('leg-route-preview')), findsOneWidget);
      expect(find.text('logistics_route_title'), findsOneWidget);
      expect(find.text('from:41.8411,60.3855|to:41.856123,60.391235'), findsOneWidget);
      expect(find.byKey(const ValueKey('route-open-from')), findsOneWidget);
      expect(find.byKey(const ValueKey('route-open-to')), findsOneWidget);
      expect(find.byKey(const ValueKey('logistics-pickup')), findsOneWidget);
    });

    testWidgets('in_progress ҳам маршрутни кўрсатади', (tester) async {
      await pump(
          tester, match(status: 'in_progress', contact: {'stage': 2, 'route': route, 'deliveryCodeRequired': true}));
      expect(find.byKey(const ValueKey('leg-route-preview')), findsOneWidget);
      expect(find.text('logistics_delivered_btn'), findsOneWidget);
    });

    testWidgets('маршрутсиз (оралиқ LEG / эски match) ва «new» ҳолат — харита йўқ', (tester) async {
      await pump(tester, match(status: 'accepted', contact: {'stage': 1, 'ownerPhone': null}));
      expect(find.byKey(const ValueKey('leg-route-preview')), findsNothing);
      await pump(tester, match(status: 'new', contact: {'stage': 1, 'route': route}));
      expect(find.byKey(const ValueKey('leg-route-preview')), findsNothing, reason: 'олмаган курьерга кўрсатилмайди');
    });
  });

  group('Жўнатиш формаси — жўнатувчи нуқтаси', () {
    Future<void> fillForm(WidgetTester tester) async {
      // Ҳар томонда вилоят (0 / 2) ва туман (1 / 3) — туман мажбурий (эга 2026-12-17).
      for (var i = 0; i < 2; i += 1) {
        await tester.tap(find.byType(DropdownButtonFormField<String>).at(i * 2));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Xorazm').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(DropdownButtonFormField<String>).at(i * 2 + 1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Gurlan').last);
        await tester.pumpAndSettle();
      }
      Future<void> enter(String label, String v) async {
        final f = find.widgetWithText(TextField, label);
        await tester.ensureVisible(f.first);
        await tester.enterText(f.first, v);
      }

      await enter('logistics_weight_g', '800');
      await enter('logistics_length_cm', '20');
      await enter('logistics_width_cm', '15');
      await enter('logistics_height_cm', '10');
      await enter('logistics_declared_value', '150000');
      await enter('logistics_recipient_name', 'Olim aka');
      await enter('logistics_recipient_phone', '+998905556677');
      await tester.pump();
    }

    Future<void> tapKey(WidgetTester tester, Key key) async {
      final f = find.byKey(key);
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Future<void> tapText(WidgetTester tester, String text) async {
      final f = find.text(text);
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    testWidgets('ихтиёрий майдон; танланса — serverга senderLocation кетади; нарх эскирмайди', (tester) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _FakeRepo(order: _order(), shipments: [_ship()]);
      final sp = _Picker(_sPin);
      await tester.pumpWidget(_app(LogisticsSendScreen(
        ownerId: 'U1',
        repository: repo,
        geoRepository: _FakeGeo(),
        pinPicker: _Picker(_rPin).call,
        senderPinPicker: sp.call,
      )));
      await tester.pumpAndSettle();
      expect(find.text('logistics_sender_pin_label'), findsOneWidget);
      expect(find.text('logistics_sender_pin_add'), findsOneWidget);
      expect(find.text('logistics_sender_pin_hint'), findsOneWidget);

      await fillForm(tester);
      await tapText(tester, 'logistics_get_quote');
      expect(find.text('logistics_place_order'), findsOneWidget);
      await tapKey(tester, const ValueKey('sender-pin-add'));
      expect(sp.calls, [null]);
      expect(find.byKey(const ValueKey('sender-pin-set')), findsOneWidget);
      expect(find.text('logistics_place_order'), findsOneWidget, reason: 'нуқта нархга таъсир қилмайди');
      await tapKey(tester, const ValueKey('recipient-pin-add'));
      // Жўнатиш шартларига розилик — мажбурий (эга 2026-12-17).
      await tapText(tester, 'logistics_terms_accept');
      await tapText(tester, 'logistics_place_order');
      expect(repo.created.single, {'recipientPin': _rPin, 'senderPin': _sPin});
    });

    testWidgets('жўнатувчи нуқтасиз — senderLocation null (ихтиёрий)', (tester) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _FakeRepo(order: _order(), shipments: [_ship()]);
      await tester.pumpWidget(_app(LogisticsSendScreen(
        ownerId: 'U1',
        repository: repo,
        geoRepository: _FakeGeo(),
        pinPicker: _Picker(null).call,
        senderPinPicker: _Picker(null).call,
      )));
      await tester.pumpAndSettle();
      await fillForm(tester);
      await tapText(tester, 'logistics_get_quote');
      await tapText(tester, 'logistics_terms_accept');
      await tapText(tester, 'logistics_place_order');
      expect(repo.created.single, {'recipientPin': null, 'senderPin': null});
    });
  });

  group('Буюртма экрани (жўнатувчи)', () {
    testWidgets('кузатув эслатмаси (бир хил матн) + «AVA\'ни юбориш»; олиш нуқтаси қатори', (tester) async {
      final repo =
          _FakeRepo(order: _order(), shipments: [_ship(senderPin: true)], pins: const ShipmentPins(sender: _sPin));
      await tester.pumpWidget(_app(LogisticsOrderScreen(orderId: 'O1', ownerId: 'U1', repository: repo)));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('recipient-track-hint')), findsOneWidget);
      expect(find.text('logistics_recipient_track_hint'), findsOneWidget);
      expect(find.byKey(const ValueKey('recipient-track-share')), findsOneWidget);
      expect(find.byKey(const ValueKey('order-sender-pin-open')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('order-sender-pin-open')));
      await tester.pump();
      await tester.pump();
      expect(repo.pinCalls, ['S1'], reason: 'координата фақат callable орқали');
    });

    testWidgets('етказилган — эслатма йўқ; нуқтасиз — қатор йўқ', (tester) async {
      final repo = _FakeRepo(order: _order(), shipments: [_ship(status: 'delivered')]);
      await tester.pumpWidget(_app(LogisticsOrderScreen(orderId: 'O1', ownerId: 'U1', repository: repo)));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('recipient-track-hint')), findsNothing);
      expect(find.byKey(const ValueKey('order-sender-pin-open')), findsNothing);
    });
  });

  group('«Менга келаётган посилкалар» (қабул қилувчи)', () {
    testWidgets('рўйхат: жўнатувчи исми, манзил, «курьер йўлда»; бўш ҳолат', (tester) async {
      final repo = _FakeRepo(incoming: [
        _incoming(inDelivery: true, status: 'in_transit', courier: {'lat': 41.85, 'lng': 60.39}),
      ]);
      await tester.pumpWidget(_app(IncomingParcelsScreen(repository: repo, mapBuilder: _fakeMap)));
      await tester.pump();
      await tester.pump();
      expect(repo.incomingCalls, [null]);
      expect(find.text('AVA-26-1129-000001'), findsOneWidget);
      expect(find.text('logistics_incoming_from: Botir'), findsOneWidget);
      expect(find.text('logistics_incoming_courier_on_way'), findsOneWidget);
      // Қабул қилувчи учун тахрир тугмаси ЙЎҚ («почта жўнатувчининг ўзи қўяди»).
      expect(find.byIcon(Icons.edit_location_alt_outlined), findsNothing);

      repo.incoming = const [];
      await tester.tap(find.byKey(const ValueKey('incoming-refresh')));
      await tester.pump();
      await tester.pump();
      expect(find.text('logistics_incoming_empty'), findsOneWidget);
    });

    testWidgets('кузатув экрани: курьер ва менинг нуқтам харитада; янгилаш — битта посилка сўрови', (tester) async {
      final repo = _FakeRepo(
        incoming: [
          _incoming(inDelivery: true, status: 'in_transit', courier: {'lat': 41.85, 'lng': 60.39})
        ],
        pins: const ShipmentPins(recipient: _rPin),
      );
      await tester.pumpWidget(_app(IncomingParcelsScreen(repository: repo, mapBuilder: _fakeMap)));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('incoming-S1')));
      await tester.pumpAndSettle();
      expect(repo.pinCalls, ['S1']);
      expect(find.byKey(const ValueKey('incoming-route')), findsOneWidget);
      expect(find.text('to:41.856123,60.391235|courier:41.85,60.39'), findsOneWidget);
      expect(find.text('logistics_incoming_my_point'), findsOneWidget);
      expect(find.text('logistics_route_courier'), findsOneWidget);

      repo.incoming = [
        _incoming(inDelivery: true, status: 'in_transit', courier: {'lat': 41.851, 'lng': 60.391})
      ];
      await tester.tap(find.byKey(const ValueKey('incoming-track-refresh')));
      await tester.pump();
      await tester.pump();
      expect(repo.incomingCalls.last, 'S1');
      expect(find.text('to:41.856123,60.391235|courier:41.851,60.391'), findsOneWidget);
      // Даврий янгилаш таймерини тўхтатиш учун экрандан чиқамиз.
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('йўлда эмас — харита ўрнига изоҳ; даврий сўров йўқ', (tester) async {
      final repo = _FakeRepo(incoming: [_incoming()]);
      await tester.pumpWidget(_app(IncomingParcelTrackScreen(
        parcel: repo.incoming.first,
        repository: repo,
        mapBuilder: _fakeMap,
        refreshEvery: const Duration(milliseconds: 10),
      )));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const ValueKey('incoming-route')), findsNothing);
      expect(find.text('logistics_incoming_wait_note'), findsOneWidget);
      // Экран очилганда БИР МАРТА (курьерлар занжири, эга 2026-12-17); йўлда бўлмаса таймер ишламайди.
      expect(repo.incomingCalls, ['S1'], reason: 'йўлда бўлмаса таймер ишламайди');
    });

    testWidgets('йўлда — даврий янгилаш (битта посилка)', (tester) async {
      final repo = _FakeRepo(incoming: [_incoming(inDelivery: true, status: 'in_transit')]);
      await tester.pumpWidget(_app(IncomingParcelTrackScreen(
        parcel: repo.incoming.first,
        repository: repo,
        mapBuilder: _fakeMap,
        refreshEvery: const Duration(milliseconds: 10),
      )));
      await tester.pump(const Duration(milliseconds: 35));
      expect(repo.incomingCalls, isNotEmpty);
      expect(repo.incomingCalls.every((id) => id == 'S1'), isTrue);
      expect(find.text('logistics_incoming_courier_unknown'), findsOneWidget, reason: 'курьер нуқтаси йўқ');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('жўнатувчи экранидан кириш тугмаси', (tester) async {
      final repo = _FakeRepo();
      await tester.pumpWidget(_app(LogisticsHomeScreen(ownerId: '998901110001', repository: repo)));
      await tester.pump();
      expect(find.byKey(const ValueKey('logistics-incoming-open')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('logistics-incoming-open')));
      await tester.pumpAndSettle();
      expect(find.byType(IncomingParcelsScreen), findsOneWidget);
    });
  });

  test('янги калитлар учала тилда бор (uz_Cyrl, uz_Latn — янги алифбо, ru)', () {
    const keys = [
      'logistics_err_sender_location_invalid',
      'logistics_err_sender_location_outside',
      'logistics_sender_pin_label',
      'logistics_sender_pin_add',
      'logistics_sender_pin_hint',
      'logistics_sender_pin_title',
      'logistics_route_title',
      'logistics_route_from',
      'logistics_route_to',
      'logistics_route_courier',
      'logistics_recipient_track_hint',
      'logistics_share_ava',
      'logistics_incoming_title',
      'logistics_incoming_empty',
      'logistics_incoming_from',
      'logistics_incoming_courier_on_way',
      'logistics_incoming_my_point',
      'logistics_incoming_courier_unknown',
      'logistics_incoming_wait_note',
      'logistics_incoming_updated',
      'logistics_refresh',
    ];
    for (final lang in ['uz_Cyrl', 'uz_Latn', 'ru']) {
      final m = json.decode(File('assets/lang/$lang.json').readAsStringSync()) as Map<String, dynamic>;
      for (final k in keys) {
        expect((m[k] ?? '').toString().trim(), isNotEmpty, reason: '$lang:$k');
      }
      if (lang == 'uz_Latn') {
        final all = keys.map((k) => m[k].toString()).join(' ');
        expect(RegExp(r"\bch|sh\b|o'|g'").hasMatch(all), isFalse, reason: 'эски диграфлар йўқ');
        expect(RegExp('[çşöğ]').hasMatch(all), isTrue);
      }
    }
  });
}
