// Эга қарорлари 2026-12-17 (CONFIRMED) — илова томони:
//   1. курьерлар занжири (жўнатувчи + қабул қилувчи): қадам, исм, машина, рақам, ТЕЛЕФОН,
//      «Қўнғироқ» фақат фаол бўлакда (сервер `canCall`);
//   2. курьер «Қайта топшираман» — посилка олингунча, олгач йўқ;
//   3. туман мажбурий (иккала томон) + жўнатувчи тумани фаол ҳудуддан;
//   4. тўловдан олдин тасдиқ ойнаси (йўналиш, вазн, нарх, қиймат ҳақи, жами);
//   6. янги сервер кодлари → матн калити (3 тилда).
//
//   flutter test test/features/logistics/logistics_owner_1217_test.dart
//
// Локализация делегати атайлаб йўқ: `context.tr(key)` калитнинг ўзини қайтаради.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/demand_offer/domain/demand_match.dart';
import 'package:ava_gurlan/features/logistics/data/logistics_repository.dart';
import 'package:ava_gurlan/features/logistics/domain/logistics_models.dart';
import 'package:ava_gurlan/features/logistics/screens/incoming_parcels_screen.dart';
import 'package:ava_gurlan/features/logistics/screens/logistics_order_screen.dart';
import 'package:ava_gurlan/features/logistics/screens/logistics_send_screen.dart';
import 'package:ava_gurlan/features/logistics/ui/leg_actions.dart';
import 'package:ava_gurlan/features/logistics/ui/logistics_text.dart';
import 'package:ava_gurlan/features/logistics/widgets/courier_chain_view.dart';
import 'package:ava_gurlan/models/geo_area.dart';
import 'package:ava_gurlan/repositories/service_config_repository.dart';

// ── Фикстуралар (сервер `shipmentChainView` шакли) ─────────────────────

Map<String, Object?> _leg(
  int i, {
  required String step,
  String status = 'accepted',
  bool canCall = false,
  String? phone,
  Map<String, Object?>? courier,
  bool isLast = false,
  String? assignedAt,
  String? pickedUpAt,
  String? completedAt,
}) =>
    {
      'legId': 'L$i',
      'legIndex': i,
      'isLast': isLast,
      'status': status,
      'step': step,
      'courier': courier,
      'phone': phone,
      'canCall': canCall,
      'assignedAt': assignedAt,
      'pickedUpAt': pickedUpAt,
      'completedAt': completedAt,
    };

/// 1-курьер — топширди (телефон бор, қўнғироқ йўқ); 2-курьер — посилка унда (қўнғироқ бор);
/// 3-курьер — ҳали қидирилмоқда (курьер ва телефон йўқ).
final _chainLegs = <Object?>[
  // Тартибсиз келса ҳам `legIndex` бўйича тартибланади.
  _leg(2, step: 'searching', status: 'active', isLast: true),
  _leg(0,
      step: 'done',
      status: 'completed',
      phone: '998901112233',
      courier: {'name': 'Ali', 'carModel': '', 'carColor': '', 'carPlate': ''},
      assignedAt: '2026-12-17T05:00:00.000Z',
      pickedUpAt: '2026-12-17T06:00:00.000Z',
      completedAt: '2026-12-17T08:00:00.000Z'),
  _leg(1,
      step: 'picked_up',
      status: 'in_progress',
      canCall: true,
      phone: '998935556677',
      courier: {'name': 'Vali', 'carModel': 'Cobalt', 'carColor': 'oq', 'carPlate': '01 A 123 BC', 'vehicleType': 'car'},
      assignedAt: '2026-12-17T05:10:00.000Z',
      pickedUpAt: '2026-12-17T08:00:00.000Z'),
];

Widget _app(Widget child) => MaterialApp(theme: AppTheme.light, home: child);

String _selectable(WidgetTester tester, String key) => tester.widget<SelectableText>(find.byKey(ValueKey(key))).data!;

class _Caller {
  _Caller({this.result = true});
  final bool result;
  final List<String> calls = [];
  Future<bool> call(String phone) async {
    calls.add(phone);
    return result;
  }
}

class _FakeRepo implements LogisticsRepository {
  _FakeRepo({this.order, this.shipments = const [], this.shipment, this.tracking, this.incoming = const [], this.releaseError});

  final LogisticsOrder? order;
  final List<Shipment> shipments;
  final Shipment? shipment;
  final Map<String, dynamic>? tracking;
  final List<IncomingParcel> incoming;
  final LogisticsException? releaseError;

  final List<String> trackingCalls = [];
  final List<String> funded = [];
  final List<String> released = [];
  final List<String?> incomingCalls = [];
  final List<String> quoteCalls = [];

  @override
  String newRequestId() => 'req-test-0001';

  @override
  Future<ShipmentTracking> shipmentTracking(String shipmentId) async {
    trackingCalls.add(shipmentId);
    return ShipmentTracking.fromMap(tracking ?? const {});
  }

  @override
  Future<Map<String, dynamic>> fundEscrow(String shipmentId) async {
    funded.add(shipmentId);
    return const {};
  }

  @override
  Future<Map<String, dynamic>> releaseLeg(String legId) async {
    if (releaseError != null) throw releaseError!;
    released.add(legId);
    return {'ok': true, 'idempotent': false, 'legId': legId, 'shipmentId': 'S1', 'mode': 'reopen'};
  }

  @override
  Future<List<IncomingParcel>> incomingParcels({String? shipmentId}) async {
    incomingCalls.add(shipmentId);
    return incoming;
  }

  @override
  Future<ShipmentPins> shipmentPins(String shipmentId) async => const ShipmentPins();

  @override
  Future<LogisticsQuote> quote({
    required LogisticsPoint origin,
    required LogisticsPoint destination,
    required List<ParcelSpec> parcels,
  }) async {
    quoteCalls.add('${origin.districtId}>${destination.districtId}');
    return LogisticsQuote.fromMap({
      'tariffVersion': 7,
      'total': 25000,
      'parcels': [
        {'customerPrice': 25000}
      ],
    });
  }

  @override
  Stream<LogisticsOrder?> watchOrder(String orderId) => Stream.value(order);

  @override
  Stream<List<Shipment>> watchShipmentsOfOrder(String orderId, {required String ownerId}) => Stream.value(shipments);

  @override
  Stream<List<CustodyEvent>> watchCustody(String shipmentId, {required String ownerId}) => Stream.value(const []);

  @override
  Stream<Shipment?> watchShipment(String shipmentId) => Stream.value(shipment);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeGeo implements ServiceConfigRepository {
  @override
  Future<List<GeoRegion>> fetchRegions({bool activeOnly = true}) async =>
      const [GeoRegion(id: 'xorazm', name: 'Xorazm'), GeoRegion(id: 'toshkent_shahri', name: 'Toshkent')];

  @override
  Future<List<GeoDistrict>> fetchDistricts(String regionId, {bool activeOnly = true}) async => switch (regionId) {
        'xorazm' => const [
            GeoDistrict(id: 'gurlan', regionId: 'xorazm', name: 'Gurlan'),
            GeoDistrict(id: 'urganch', regionId: 'xorazm', name: 'Urganch'),
          ],
        'toshkent_shahri' => const [GeoDistrict(id: 'chilonzor', regionId: 'toshkent_shahri', name: 'Chilonzor')],
        _ => const [],
      };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

LogisticsOrder _order() => LogisticsOrder.fromMap('O1', {
      'ownerId': 'U1',
      'status': 'awaiting_payment',
      'customerPriceTotal': 25000,
      'recipient': {'name': 'Olim aka', 'phone': '998905556677'},
      'origin': {'regionId': 'xorazm', 'districtId': 'gurlan', 'addressText': 'Gurlan, Markaz 1'},
      'destination': {'regionId': 'toshkent_shahri', 'districtId': 'chilonzor'},
    });

Shipment _ship({
  String status = 'awaiting_payment',
  String paymentStatus = 'pending',
  int base = 22000,
  int fee = 3000,
  int? total,
  int? chargeableG,
  int? volumetricG,
}) =>
    Shipment.fromMap('S1', {
      'orderId': 'O1',
      'ownerId': 'U1',
      'trackingNumber': 'AVA-26-1217-000001',
      'status': status,
      'paymentStatus': paymentStatus,
      'legIds': ['L0', 'L1', 'L2'],
      'legCount': 3,
      'parcel': {'actualWeightG': 1200, 'lengthCm': 20, 'widthCm': 15, 'heightCm': 10, 'declaredValue': 300000},
      'priceSnapshot': {
        'zone': 'ZONE_2',
        'tariffVersion': 7,
        'basePrice': base,
        'declaredValueFee': fee,
        'customerPrice': total ?? base + fee,
        if (chargeableG != null) 'chargeableWeightG': chargeableG,
        if (volumetricG != null) 'volumetricWeightG': volumetricG,
      },
      'origin': {'regionId': 'xorazm', 'districtId': 'gurlan', 'addressText': 'Gurlan, Markaz 1'},
      'destination': {'regionId': 'toshkent_shahri', 'districtId': 'chilonzor'},
    });

DemandMatch _match({required String status, String? chainMode}) => DemandMatch.fromMap('L1_K1', {
      'demandId': 'L1',
      'providerId': 'K1',
      'module': 'logistics',
      'mode': 'quote',
      'status': status,
      'score': 0.5,
      'createdAt': '2026-12-17T08:00:00.000Z',
      'expiresAt': '2026-12-20T08:00:00.000Z',
      'projection': {
        'title': 'Jo\'natma AVA-1',
        'attributes': {
          'shipmentId': 'S1',
          'trackingNumber': 'AVA-1',
          'legKind': 'line_haul',
          'legIndex': 1,
          'legCount': 3,
          'payout': 20000,
          if (chainMode != null) 'chainMode': chainMode,
        },
      },
    });

Shipment _legShip({Map<String, dynamic>? chain}) => Shipment.fromMap('S1', {
      'orderId': 'O1',
      'ownerId': 'U1',
      'trackingNumber': 'AVA-1',
      'status': 'ready',
      'paymentStatus': 'escrow_funded',
      'legIds': ['L0', 'L1', 'L2'],
      'legCount': 3,
      if (chain != null) 'chain': chain,
      'legAssignments': {'L1': 'K1'},
    });

Map<String, dynamic> _chainState(String state) => {
      'mode': 'assemble_all',
      'state': state,
      'deadlineAt': DateTime.now().add(const Duration(hours: 40)),
      'claimed': state == 'locked' ? 3 : 2,
      'legCount': 3,
    };

Future<void> _pumpLeg(WidgetTester tester, DemandMatch m, _FakeRepo repo) async {
  await tester.pumpWidget(_app(Scaffold(
    body: SingleChildScrollView(
      child: SizedBox(width: 360, child: LogisticsLegActions(match: m, providerId: 'K1', repository: repo)),
    ),
  )));
  await tester.pump();
  await tester.pump();
}

void main() {
  // ── 1. Занжир модели ─────────────────────────────────────────────────
  group('TrackingLeg / ShipmentTracking', () {
    test('legIndex бўйича тартиб, қадам, курьер, телефон, вақтлар', () {
      final legs = TrackingLeg.listFrom([..._chainLegs, 'junk', null]);
      expect(legs.map((l) => l.legIndex), [0, 1, 2]);
      expect(legs.map((l) => l.step), [TrackingStep.done, TrackingStep.pickedUp, TrackingStep.searching]);
      expect(legs[1].courier!.name, 'Vali');
      expect(legs[1].courier!.carLabel, 'Cobalt, oq');
      expect(legs[1].courier!.carPlate, '01 A 123 BC');
      expect(legs[0].completedAt, DateTime.utc(2026, 12, 17, 8));
      expect(legs[2].courier, isNull);
      expect(legs[2].isLast, isTrue);
      expect(TrackingLeg.listFrom('x'), isEmpty);
    });

    test('«Қўнғироқ» қоидаси: canCall ВА ҳақиқий 12 хонали рақам', () {
      final legs = TrackingLeg.listFrom(_chainLegs);
      expect([for (final l in legs) l.hasPhone], [true, true, false]);
      expect([for (final l in legs) l.showCall], [false, true, false]);
      // canCall бор, рақам йўқ (рухсат йўқ / эски сервер) — тугма йўқ.
      expect(TrackingLeg.fromMap(_leg(0, step: 'assigned', canCall: true)).showCall, isFalse);
      // Нотўғри шакл — рақам ҳам, тугма ҳам йўқ.
      final bad = TrackingLeg.fromMap(_leg(0, step: 'assigned', canCall: true, phone: '12345'));
      expect(bad.hasPhone, isFalse);
      expect(bad.showCall, isFalse);
      // «+998 …» шаклидаги рақам каноник рақамга келтирилади.
      expect(TrackingLeg.fromMap(_leg(0, step: 'assigned', canCall: true, phone: '+998 93 555 66 77')).phone,
          '998935556677');
    });

    test('қадам калитлари ва номаълум қадам', () {
      expect(TrackingStep.parse('picked_up').l10nKey, 'logistics_track_step_picked_up');
      expect(TrackingStep.parse('waiting').l10nKey, 'logistics_track_step_waiting');
      expect(TrackingStep.parse('xyz'), TrackingStep.unknown);
      expect(TrackingStep.parse(null).l10nKey, 'logistics_track_step_unknown');
    });

    test('ShipmentTracking.fromMap ва IncomingParcel.legs (битта посилка режими)', () {
      final t = ShipmentTracking.fromMap({'shipmentId': 'S1', 'trackingNumber': 'T', 'status': 'in_transit', 'legs': _chainLegs});
      expect(t.legs, hasLength(3));
      final p = IncomingParcel.fromMap({'shipmentId': 'S1', 'status': 'in_transit', 'legs': _chainLegs});
      expect(p.legs.map((l) => l.legId), ['L0', 'L1', 'L2']);
      expect(IncomingParcel.fromMap({'shipmentId': 'S1'}).legs, isEmpty, reason: 'рўйхат режими / эски сервер');
    });
  });

  // ── 1. Занжир виджети ────────────────────────────────────────────────
  group('CourierChainView', () {
    testWidgets('исм, машина, рақам, ТЕЛЕФОН кўринади; «Қўнғироқ» фақат фаол бўлакда', (tester) async {
      final caller = _Caller();
      await tester.pumpWidget(_app(Scaffold(
        body: SingleChildScrollView(
          child: CourierChainView(legs: TrackingLeg.listFrom(_chainLegs), caller: caller.call),
        ),
      )));
      expect(find.text('logistics_track_title'), findsOneWidget);
      // Бир неча бўлак — «N-курьер» сарлавҳаси (делегатсиз калитнинг ўзи).
      expect(find.text('logistics_track_courier_n'), findsNWidgets(3));
      expect(find.byKey(const ValueKey('chain-leg-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('chain-leg-2')), findsOneWidget);
      expect(find.text('logistics_track_step_done'), findsOneWidget);
      expect(find.text('logistics_track_step_picked_up'), findsOneWidget);
      expect(find.text('logistics_track_step_searching'), findsOneWidget);
      expect(find.text('Ali'), findsOneWidget);
      expect(find.text('Vali'), findsOneWidget);
      expect(find.text('Cobalt, oq · 01 A 123 BC'), findsOneWidget);

      // Телефон: топширган курьерники ҳам кўринади (тугмасиз), фаол курьерники — тугма билан.
      expect(_selectable(tester, 'chain-phone-0'), '+998 90 111 22 33');
      expect(_selectable(tester, 'chain-phone-1'), '+998 93 555 66 77');
      expect(find.byKey(const ValueKey('chain-phone-2')), findsNothing);
      expect(find.byKey(const ValueKey('chain-call-0')), findsNothing);
      expect(find.byKey(const ValueKey('chain-call-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('chain-call-2')), findsNothing);

      // Вақтлар: оралиқ бўлак — «топширди», охиргиси бўлмагани учун «етказди» йўқ.
      expect(find.textContaining('logistics_track_handed_at: '), findsOneWidget);
      expect(find.textContaining('logistics_track_delivered_at'), findsNothing);
      expect(find.textContaining('logistics_track_picked_at: '), findsNWidgets(2));

      await tester.tap(find.byKey(const ValueKey('chain-call-1')));
      await tester.pump();
      expect(caller.calls, ['998935556677']);
    });

    testWidgets('қўнғироқ очилмаса — изоҳ; битта бўлак — «Курьер»; бўш — ҳеч нарса', (tester) async {
      final caller = _Caller(result: false);
      final one = TrackingLeg.listFrom([
        _leg(0, step: 'assigned', canCall: true, phone: '998935556677', isLast: true, courier: {'name': 'Vali'}),
      ]);
      await tester.pumpWidget(_app(Scaffold(body: CourierChainView(legs: one, caller: caller.call))));
      expect(find.text('logistics_track_courier'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chain-call-0')));
      await tester.pump();
      expect(find.text('logistics_track_call_failed'), findsOneWidget);

      await tester.pumpWidget(_app(const Scaffold(body: CourierChainView(legs: []))));
      expect(find.byKey(const ValueKey('courier-chain')), findsNothing);
    });
  });

  // ── 1. Жўнатувчи экрани ──────────────────────────────────────────────
  group('Буюртма экрани — занжир', () {
    testWidgets('йўлдаги жўнатма: getShipmentTracking, телефон ва фаол бўлакда «Қўнғироқ»', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final caller = _Caller();
      final repo = _FakeRepo(
        order: _order(),
        shipments: [_ship(status: 'in_transit', paymentStatus: 'escrow_funded')],
        tracking: {'shipmentId': 'S1', 'legs': _chainLegs},
      );
      await tester.pumpWidget(_app(LogisticsOrderScreen(orderId: 'O1', ownerId: 'U1', repository: repo, caller: caller.call)));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(repo.trackingCalls, ['S1']);
      expect(find.byKey(const ValueKey('courier-chain')), findsOneWidget);
      expect(_selectable(tester, 'chain-phone-1'), '+998 93 555 66 77');
      expect(find.byKey(const ValueKey('chain-call-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('chain-call-0')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('chain-call-1')));
      await tester.pump();
      expect(caller.calls, ['998935556677']);
    });

    testWidgets('тўланмаган жўнатма — занжир сўралмайди', (tester) async {
      final repo = _FakeRepo(order: _order(), shipments: [_ship()]);
      await tester.pumpWidget(_app(LogisticsOrderScreen(orderId: 'O1', ownerId: 'U1', repository: repo)));
      await tester.pump();
      await tester.pump();
      expect(repo.trackingCalls, isEmpty);
      expect(find.byKey(const ValueKey('courier-chain')), findsNothing);
      expect(shipmentShowsCourierChain(_ship(status: 'cancelled')), isFalse);
      expect(shipmentShowsCourierChain(_ship(status: 'delivered')), isTrue);
    });
  });

  // ── 1. Қабул қилувчи экрани ──────────────────────────────────────────
  group('Қабул қилувчи — кузатув экрани', () {
    testWidgets('очилганда битта посилка сўрови; занжир, телефон, «Қўнғироқ»', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final caller = _Caller();
      final full = IncomingParcel.fromMap({
        'shipmentId': 'S1',
        'trackingNumber': 'AVA-26-1217-000001',
        'status': 'in_transit',
        'senderName': 'Botir',
        'legs': _chainLegs,
      });
      final repo = _FakeRepo(incoming: [full]);
      await tester.pumpWidget(_app(IncomingParcelTrackScreen(
        parcel: IncomingParcel.fromMap({'shipmentId': 'S1', 'status': 'in_transit'}),
        repository: repo,
        caller: caller.call,
      )));
      await tester.pump();
      await tester.pump();
      expect(repo.incomingCalls, ['S1']);
      expect(
_selectable(tester, 'chain-phone-0'), '+998 90 111 22 33');
      expect(find.byKey(const ValueKey('chain-call-0')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('chain-call-1')));
      await tester.pump();
      expect(caller.calls, ['998935556677']);
    });
  });

  // ── 2. «Қайта топшираман» ───────────────────────────────────────────
  group('Курьер — «Қайта топшираман»', () {
    test('legReleaseVisible: фақат accepted ва (locked | none)', () {
      expect(legReleaseVisible(status: MatchStatus.accepted, gate: LegChainGate.none), isTrue);
      expect(legReleaseVisible(status: MatchStatus.accepted, gate: LegChainGate.locked), isTrue);
      expect(legReleaseVisible(status: MatchStatus.accepted, gate: LegChainGate.assembling), isFalse);
      expect(legReleaseVisible(status: MatchStatus.accepted, gate: LegChainGate.loading), isFalse);
      expect(legReleaseVisible(status: MatchStatus.accepted, gate: LegChainGate.closed), isFalse);
      expect(legReleaseVisible(status: MatchStatus.inProgress, gate: LegChainGate.none), isFalse, reason: 'олгач — йўқ');
      expect(legReleaseVisible(status: MatchStatus.completed, gate: LegChainGate.none), isFalse);
    });

    testWidgets('олишдан олдин (қулфланган занжир): тугма бор → тасдиқ → releaseLogisticsLeg', (tester) async {
      final repo = _FakeRepo(shipment: _legShip(chain: _chainState('locked')));
      await _pumpLeg(tester, _match(status: 'accepted'), repo);
      expect(find.byKey(const ValueKey('logistics-pickup')), findsOneWidget);
      expect(find.byKey(const ValueKey('leg-release')), findsOneWidget);

      // Бекор қилинса — ҳеч нарса юборилмайди.
      await tester.tap(find.byKey(const ValueKey('leg-release')));
      await tester.pumpAndSettle();
      expect(find.text('logistics_release_confirm'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('leg-release-no')));
      await tester.pumpAndSettle();
      expect(repo.released, isEmpty);

      await tester.tap(find.byKey(const ValueKey('leg-release')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('leg-release-yes')));
      await tester.pumpAndSettle();
      expect(repo.released, ['L1']);
      expect(find.text('logistics_release_done'), findsOneWidget);
    });

    testWidgets('эски кетма-кет жўнатма (chain йўқ) ҳам — тугма бор', (tester) async {
      await _pumpLeg(tester, _match(status: 'accepted'), _FakeRepo(shipment: _legShip()));
      expect(find.byKey(const ValueKey('leg-release')), findsOneWidget);
    });

    testWidgets('посилка олингач (in_progress) — тугма ЙЎҚ', (tester) async {
      await _pumpLeg(tester, _match(status: 'in_progress'), _FakeRepo(shipment: _legShip(chain: _chainState('locked'))));
      expect(find.byKey(const ValueKey('leg-release')), findsNothing);
    });

    testWidgets('йиғилаётганда — мавжуд «Бўлакни қайтариш», янги тугма йўқ', (tester) async {
      await _pumpLeg(tester, _match(status: 'accepted'), _FakeRepo(shipment: _legShip(chain: _chainState('assembling'))));
      expect(find.byKey(const ValueKey('chain-give-back')), findsOneWidget);
      expect(find.byKey(const ValueKey('leg-release')), findsNothing);
    });

    testWidgets('сервер рад этса — хато кутиси, қайтариш ёзилмайди', (tester) async {
      final repo = _FakeRepo(
        shipment: _legShip(),
        releaseError: const LogisticsException('failed-precondition', 'leg_picked_up', 'x'),
      );
      await _pumpLeg(tester, _match(status: 'accepted'), repo);
      await tester.tap(find.byKey(const ValueKey('leg-release')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('leg-release-yes')));
      await tester.pumpAndSettle();
      expect(repo.released, isEmpty);
      // Делегатсиз `tr` калитни қайтаради → умумий матн; калит танлови пастда соф тестда.
      expect(find.text('logistics_err_generic'), findsOneWidget);
      expect(find.text('logistics_release_done'), findsNothing);
    });
  });

  // ── 3. Туман мажбурий + олдиндан тўлдириш ───────────────────────────
  group('Жўнатиш формаси — туман', () {
    test('logisticsPointErrorKey', () {
      expect(logisticsPointErrorKey(const LogisticsPoint(regionId: '')), 'logistics_err_point_region_required');
      expect(logisticsPointErrorKey(const LogisticsPoint(regionId: 'xorazm')), 'logistics_district_required');
      expect(logisticsPointErrorKey(const LogisticsPoint(regionId: 'xorazm', districtId: 'gurlan')), isNull);
      expect(const LogisticsPoint(regionId: 'xorazm', districtId: 'gurlan').toInput()['districtId'], 'gurlan');
    });

    /// Ойнанинг ҳозирги қиймати (виджет ҳолат ўзгарганда калит билан қайта яратилади).
    String? dropdownValue(WidgetTester tester, int i) =>
        tester.widget<DropdownButtonFormField<String>>(find.byType(DropdownButtonFormField<String>).at(i)).initialValue;

    Future<void> pick(WidgetTester tester, int dropdown, String text) async {
      final f = find.byType(DropdownButtonFormField<String>).at(dropdown);
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
    }

    Future<void> parcel(WidgetTester tester) async {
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
      await tester.pump();
    }

    Future<void> quote(WidgetTester tester) async {
      final f = find.text('logistics_get_quote');
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    testWidgets('фақат вилоят — «Туманни танланг», нарх сўралмайди; туман танлангач — сўралади', (tester) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _FakeRepo();
      await tester.pumpWidget(_app(LogisticsSendScreen(
        ownerId: 'U1',
        repository: repo,
        geoRepository: _FakeGeo(),
        senderArea: GeoArea.empty,
      )));
      await tester.pumpAndSettle();
      expect(find.text('logistics_district_any'), findsNothing, reason: '«Туман танланмаган» банди йўқ');

      await pick(tester, 0, 'Xorazm');
      await pick(tester, 2, 'Toshkent');
      await parcel(tester);
      await quote(tester);
      expect(find.text('logistics_district_required'), findsOneWidget);
      expect(repo.quoteCalls, isEmpty);

      await pick(tester, 1, 'Urganch');
      await quote(tester);
      expect(find.text('logistics_district_required'), findsOneWidget, reason: 'қабул тумани ҳам мажбурий');
      expect(repo.quoteCalls, isEmpty);

      await pick(tester, 3, 'Chilonzor');
      await quote(tester);
      expect(find.text('logistics_district_required'), findsNothing);
      expect(repo.quoteCalls, ['urganch>chilonzor']);
    });

    testWidgets('жўнатувчи тумани фаол ҳудуддан олдиндан тўлдирилади (қабул — бўш)', (tester) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _FakeRepo();
      await tester.pumpWidget(_app(LogisticsSendScreen(
        ownerId: 'U1',
        repository: repo,
        geoRepository: _FakeGeo(),
        senderArea: const GeoArea(regionId: 'xorazm', districtId: 'gurlan'),
      )));
      await tester.pumpAndSettle();
      expect(dropdownValue(tester, 0), 'xorazm');
      expect(dropdownValue(tester, 1), 'gurlan');
      expect(dropdownValue(tester, 2), isNull, reason: 'қабул тумани олдиндан тўлдирилмайди');

      await pick(tester, 2, 'Toshkent');
      await pick(tester, 3, 'Chilonzor');
      await parcel(tester);
      await quote(tester);
      expect(repo.quoteCalls, ['gurlan>chilonzor']);
    });

    testWidgets('фаол ҳудуд тумани рўйхатда йўқ — фақат вилоят, туман бўш', (tester) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(LogisticsSendScreen(
        ownerId: 'U1',
        repository: _FakeRepo(),
        geoRepository: _FakeGeo(),
        senderArea: const GeoArea(regionId: 'xorazm', districtId: 'yoq_tuman'),
      )));
      await tester.pumpAndSettle();
      expect(dropdownValue(tester, 0), 'xorazm');
      expect(dropdownValue(tester, 1), isNull);
    });
  });

  // ── 4. Тўлов тасдиғи ─────────────────────────────────────────────────
  group('Тўлов тасдиғи', () {
    Future<_FakeRepo> open(WidgetTester tester, Shipment s) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _FakeRepo(order: _order(), shipments: [s]);
      await tester.pumpWidget(_app(LogisticsOrderScreen(orderId: 'O1', ownerId: 'U1', repository: repo)));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('logistics_pay_wallet'));
      await tester.pumpAndSettle();
      return repo;
    }

    String txt(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(ValueKey(key))).data!;

    testWidgets('йўналиш, вазн, нарх, қиймат ҳақи, жами; «Бекор қилиш» — тўлов йўқ; «Тўлаш» — бир марта', (tester) async {
      final repo = await open(tester, _ship());
      expect(find.byKey(const ValueKey('logistics-pay-confirm')), findsOneWidget);
      expect(txt(tester, 'pay-route'), 'Gurlan, Markaz 1 → Chilonzor');
      expect(txt(tester, 'pay-weight'), '1,2 kg');
      expect(txt(tester, 'pay-price'), '22 000 sum');
      expect(txt(tester, 'pay-dv-fee'), '3 000 sum');
      expect(txt(tester, 'pay-total'), '25 000 sum');

      await tester.tap(find.byKey(const ValueKey('pay-confirm-cancel')));
      await tester.pumpAndSettle();
      expect(repo.funded, isEmpty, reason: 'бекор — эскроуга ҳеч нарса кетмайди');

      await tester.tap(find.text('logistics_pay_wallet'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pay-confirm-pay')));
      await tester.pumpAndSettle();
      expect(repo.funded, ['S1']);
      expect(find.text('logistics_pay_done'), findsOneWidget);
    });

    testWidgets('қиймат ҳақи 0 — қатор йўқ', (tester) async {
      await open(tester, _ship(base: 25000, fee: 0));
      expect(find.byKey(const ValueKey('pay-dv-fee')), findsNothing);
      expect(txt(tester, 'pay-price'), '25 000 sum');
      expect(txt(tester, 'pay-total'), '25 000 sum');
    });

    testWidgets('нарх ҳажм бўйича — вазн қаторида ҳисобий вазн ҳам (сервер муҳридан)', (tester) async {
      await open(tester, _ship(chargeableG: 5000, volumetricG: 5000));
      expect(txt(tester, 'pay-weight'), '1,2 kg · logistics_pay_weight_by_volume');
    });

    testWidgets('ҳисобий вазн = ҳақиқий — фақат ҳақиқий вазн', (tester) async {
      await open(tester, _ship(chargeableG: 1200, volumetricG: 500));
      expect(txt(tester, 'pay-weight'), '1,2 kg');
    });

    test('payWeightText: ҳажм / тенг / эски муҳр / мос эмас / бир хил ёрлиқ', () {
      PriceSnapshot ps({int? ch, int? vol}) => PriceSnapshot.fromMap({
            if (ch != null) 'chargeableWeightG': ch,
            if (vol != null) 'volumetricWeightG': vol,
          });
      String w(int a, PriceSnapshot p) => payWeightText(a, p, byVolumeTemplate: 'нарх {w} бўйича (ҳажм)');
      // Ҳажм оғир — иккаласи.
      expect(w(2000, ps(ch: 5000, vol: 5000)), '2 кг · нарх 5 кг бўйича (ҳажм)');
      expect(w(800, ps(ch: 13334, vol: 13334)), '800 г · нарх 13,3 кг бўйича (ҳажм)');
      // Ҳисобий = ҳақиқий (ҳақиқий оғир ёки тенг) — фақат ҳақиқий.
      expect(w(2000, ps(ch: 2000, vol: 1500)), '2 кг');
      expect(w(2000, ps(ch: 2000, vol: 2000)), '2 кг');
      // Эски ҳужжат — муҳрда вазн йўқ.
      expect(w(2000, ps()), '2 кг');
      // Муҳр ўзаро мос эмас (ҳисобий > ҳақиқий, лекин ҳажмий бошқа) — нотўғри изоҳ чиқмайди.
      expect(w(2000, ps(ch: 5000, vol: 0)), '2 кг');
      expect(w(2000, ps(ch: 5000, vol: 4000)), '2 кг');
      // Чегара: ёрлиқлар бир хил чиқса — граммда.
      expect(w(2000, ps(ch: 2040, vol: 2040)), '2000 г · нарх 2040 г бўйича (ҳажм)');
      expect(w(2000, ps(ch: 2001, vol: 2001)), '2000 г · нарх 2001 г бўйича (ҳажм)');
      expect(w(2000, ps(ch: 2100, vol: 2100)), '2 кг · нарх 2,1 кг бўйича (ҳажм)');
    });

    testWidgets('муҳр ўзаро мос эмас — фақат жами (нотўғри тафсилот чиқмайди)', (tester) async {
      await open(tester, _ship(base: 0, fee: 0, total: 25000));
      expect(find.byKey(const ValueKey('pay-price')), findsNothing);
      expect(find.byKey(const ValueKey('pay-dv-fee')), findsNothing);
      expect(txt(tester, 'pay-total'), '25 000 sum');
    });

    test('payBreakdownConsistent / logisticsRouteLabel', () {
      PriceSnapshot ps(int b, int f, int t) =>
          PriceSnapshot.fromMap({'basePrice': b, 'declaredValueFee': f, 'customerPrice': t});
      expect(payBreakdownConsistent(ps(22000, 3000, 25000)), isTrue);
      expect(payBreakdownConsistent(ps(22000, 0, 22000)), isTrue);
      expect(payBreakdownConsistent(ps(22000, 3000, 26000)), isFalse);
      expect(payBreakdownConsistent(ps(0, 0, 0)), isFalse);
      expect(
          logisticsRouteLabel(const LogisticsPoint(regionId: 'xorazm', districtId: 'gurlan'),
              const LogisticsPoint(regionId: 'toshkent_shahri')),
          'Gurlan → Toshkent Shahri');
      expect(logisticsRouteLabel(null, null), '');
    });
  });

  // ── 6. Сервер кодлари → матн ─────────────────────────────────────────
  group('Хато матнлари', () {
    LogisticsException err(String code, String reason, [Map<String, dynamic>? details]) =>
        LogisticsException(code, reason, 'msg', details: details);

    test('ёпиқ ҳудуд (LOGISTICS_REGION_CLOSED) — мавжуд zone_not_found матни', () {
      expect(
          logisticsErrorKey(err('failed-precondition', 'zone_not_found', {'code': 'LOGISTICS_REGION_CLOSED', 'side': 'origin'})),
          'logistics_err_zone_not_found');
    });

    test('releaseLogisticsLeg кодлари', () {
      expect(logisticsErrorKey(err('failed-precondition', 'leg_picked_up')), 'logistics_release_err_picked_up');
      expect(logisticsErrorKey(err('failed-precondition', 'leg_not_releasable')), 'logistics_release_err_not_releasable');
      expect(logisticsErrorKey(err('permission-denied', 'not_assigned')), 'logistics_err_not_assigned');
      expect(logisticsErrorKey(err('failed-precondition', 'shipment_not_ready')), 'logistics_err_shipment_not_ready');
      expect(logisticsErrorKey(err('failed-precondition', 'leg_superseded')), 'logistics_err_leg_superseded');
    });

    test('ҳамма янги калит 3 тилда бор ва бўш эмас', () {
      const keys = [
        'logistics_err_zone_not_found',
        'logistics_err_not_assigned',
        'logistics_err_shipment_not_ready',
        'logistics_err_leg_superseded',
        'logistics_release_err_picked_up',
        'logistics_release_err_not_releasable',
        'logistics_release_btn',
        'logistics_release_confirm',
        'logistics_release_done',
        'logistics_district_required',
        'logistics_pay_confirm_title',
        'logistics_pay_weight',
        'logistics_pay_weight_by_volume',
        'logistics_pay_delivery_price',
        'logistics_pay_declared_fee',
        'logistics_pay_confirm_btn',
        'logistics_track_title',
        'logistics_track_courier',
        'logistics_track_courier_n',
        'logistics_track_call',
        'logistics_track_call_failed',
        'logistics_track_assigned_at',
        'logistics_track_picked_at',
        'logistics_track_handed_at',
        'logistics_track_delivered_at',
        'logistics_track_load_failed',
        'cancel',
        'logistics_leg_route',
      ];
      final steps = [for (final s in TrackingStep.values) s.l10nKey];
      for (final lang in const ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = json.decode(File('assets/lang/$lang.json').readAsStringSync()) as Map<String, dynamic>;
        for (final k in [...keys, ...steps]) {
          expect((m[k] ?? '').toString().trim(), isNotEmpty, reason: '$lang: $k');
        }
        expect(m['logistics_track_courier_n'].toString().contains('{n}'), isTrue, reason: lang);
        expect(m['logistics_pay_weight_by_volume'].toString().contains('{w}'), isTrue, reason: lang);
        // 45-банд: мижоз матнида ички атамалар йўқ.
        final customer = [for (final k in [...steps, 'logistics_track_title', 'logistics_pay_confirm_title', 'logistics_pay_weight_by_volume']) m[k]]
            .join(' ')
            .toLowerCase();
        for (final bad in ['leg', 'escrow', 'эскроу', 'zone', 'settlement']) {
          expect(customer.contains(bad), isFalse, reason: '$lang: $bad');
        }
      }
    });
  });
}
