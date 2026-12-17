// «Почта/Посилка жўнатиш»: қабул қилувчи манзили — харитада белгилаш (эга 2026-11-29).
//
//   flutter test test/features/logistics/recipient_location_test.dart
//
// Харита танлагичи ([RecipientPinPicker]) алмаштирилади — Google Maps плагини
// тестда очилмайди; ҳақиқий танлагич — мавжуд MapPickerScreen.
// Локализация делегати атайлаб йўқ: `context.tr(key)` калитнинг ўзини қайтаради.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/demand_offer/domain/demand_match.dart';
import 'package:ava_gurlan/features/logistics/data/logistics_repository.dart';
import 'package:ava_gurlan/features/logistics/domain/logistics_models.dart';
import 'package:ava_gurlan/features/logistics/screens/logistics_order_screen.dart';
import 'package:ava_gurlan/features/logistics/screens/logistics_send_screen.dart';
import 'package:ava_gurlan/features/logistics/ui/leg_actions.dart';
import 'package:ava_gurlan/features/logistics/ui/logistics_text.dart';
import 'package:ava_gurlan/features/logistics/widgets/recipient_location_field.dart';
import 'package:ava_gurlan/models/geo_area.dart';
import 'package:ava_gurlan/repositories/service_config_repository.dart';

const _pin = RecipientPin(lat: 41.856123, lng: 60.391235);
const _pin2 = RecipientPin(lat: 41.7, lng: 60.5);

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
  _FakeRepo({this.order, this.shipments = const [], this.storedPin, this.setError});

  final LogisticsOrder? order;
  final List<Shipment> shipments;
  RecipientPin? storedPin;
  final Object? setError;

  final List<Map<String, Object?>> created = [];
  final List<Map<String, Object?>> pinSets = [];
  final List<String> pinReads = [];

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
    created.add({'name': recipientName, 'phone': recipientPhone, 'pin': recipientLocation, 'senderPin': senderLocation});
    return CreateOrderResult.fromMap({'orderId': 'O1', 'shipmentIds': ['S1']});
  }

  @override
  Future<RecipientPin?> recipientLocation(String shipmentId) async {
    pinReads.add(shipmentId);
    return storedPin;
  }

  @override
  Future<Map<String, dynamic>> setRecipientLocation({required String orderId, required RecipientPin? pin}) async {
    if (setError != null) throw setError!;
    pinSets.add({'orderId': orderId, 'pin': pin});
    storedPin = pin;
    return {'ok': true};
  }

  @override
  Stream<LogisticsOrder?> watchOrder(String orderId) => Stream.value(order);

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

Shipment _ship({String status = 'awaiting_payment', bool pinSet = false}) => Shipment.fromMap('S1', {
      'orderId': 'O1',
      'ownerId': 'U1',
      'trackingNumber': 'AVA-26-1129-000001',
      'status': status,
      'paymentStatus': 'pending',
      'legIds': ['L1'],
      if (pinSet) 'recipientLocationMeta': {'set': true, 'source': 'map_pin'},
    });

LogisticsOrder _order() => LogisticsOrder.fromMap('O1', {
      'ownerId': 'U1',
      'status': 'awaiting_payment',
      'customerPriceTotal': 25000,
      'recipient': {'name': 'Olim aka', 'phone': '998905556677'},
      'destination': {'regionId': 'xorazm', 'addressText': 'Gurlan, Bog\'cha 5'},
    });

Widget _app(Widget child) => MaterialApp(theme: AppTheme.light, home: child);

void main() {
  group('RecipientLocationField', () {
    testWidgets('бўш: «Харитада белгилаш» + изоҳ; танланса — нуқта карточкаси', (tester) async {
      RecipientPin? value;
      final picker = _Picker(_pin);
      await tester.pumpWidget(_app(Scaffold(
        body: StatefulBuilder(
          builder: (ctx, setState) => RecipientLocationField(
            value: value,
            picker: picker.call,
            onChanged: (p) => setState(() => value = p),
          ),
        ),
      )));
      expect(find.byKey(const ValueKey('recipient-pin-add')), findsOneWidget);
      expect(find.text('logistics_recipient_pin_add'), findsOneWidget);
      expect(find.text('logistics_recipient_pin_hint'), findsOneWidget);
      expect(find.byKey(const ValueKey('recipient-pin-set')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('recipient-pin-add')));
      await tester.pumpAndSettle();
      expect(picker.calls, [null], reason: 'биринчи марта — жорий нуқтасиз');
      expect(value, _pin);
      expect(find.byKey(const ValueKey('recipient-pin-set')), findsOneWidget);
      expect(find.text('logistics_recipient_pin_set'), findsOneWidget);
      expect(find.text('41.85612, 60.39124'), findsOneWidget);

      // Ўзгартириш — танлагич жорий нуқта билан очилади.
      picker.result = _pin2;
      await tester.tap(find.byKey(const ValueKey('recipient-pin-edit')));
      await tester.pumpAndSettle();
      expect(picker.calls.last, _pin);
      expect(value, _pin2);

      // Олиб ташлаш.
      await tester.tap(find.byKey(const ValueKey('recipient-pin-clear')));
      await tester.pumpAndSettle();
      expect(value, isNull);
      expect(find.byKey(const ValueKey('recipient-pin-add')), findsOneWidget);
    });

    testWidgets('танлагичдан воз кечилса (null) — қиймат ўзгармайди', (tester) async {
      var changed = 0;
      await tester.pumpWidget(_app(Scaffold(
        body: RecipientLocationField(value: _pin, picker: _Picker(null).call, onChanged: (_) => changed++),
      )));
      await tester.tap(find.byKey(const ValueKey('recipient-pin-edit')));
      await tester.pumpAndSettle();
      expect(changed, 0);
    });

    testWidgets('enabled:false — тугмалар ўчиқ', (tester) async {
      final picker = _Picker(_pin);
      await tester.pumpWidget(_app(Scaffold(
        body: RecipientLocationField(value: null, enabled: false, picker: picker.call, onChanged: (_) {}),
      )));
      await tester.tap(find.byKey(const ValueKey('recipient-pin-add')));
      await tester.pumpAndSettle();
      expect(picker.calls, isEmpty);
    });
  });

  test('RecipientPin: toInput / fromResponse', () {
    expect(_pin.toInput(), {'lat': 41.856123, 'lng': 60.391235});
    expect(const RecipientPin(lat: 41.5, lng: 60.6, accuracyM: 8).toInput()['accuracy'], 8);
    expect(RecipientPin.fromResponse({'set': false}), isNull);
    expect(RecipientPin.fromResponse(null), isNull);
    expect(RecipientPin.fromResponse({'set': true, 'lat': 41.7, 'lng': 60.5, 'accuracyM': 8}), _pin2);
    expect(RecipientPin.fromResponse({'set': true, 'lat': null, 'lng': 60.5}), isNull);
  });

  test('Shipment.recipientLocationSet: мета бор/йўқ (эски ҳужжат — false)', () {
    expect(_ship(pinSet: true).recipientLocationSet, isTrue);
    expect(_ship().recipientLocationSet, isFalse);
  });

  group('LogisticsSendScreen', () {
    Future<void> fillForm(WidgetTester tester) async {
      // Қаердан/Қаерга: вилоят (0 / 2) ва туман (1 / 3) — туман мажбурий (эга 2026-12-17).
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

    Future<void> tapText(WidgetTester tester, String text) async {
      final f = find.text(text);
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    testWidgets('майдон кўринади; нуқта буюртма билан серверга кетади; нарх эскирмайди', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _FakeRepo(order: _order(), shipments: [_ship()]);
      final picker = _Picker(_pin);
      await tester.pumpWidget(_app(LogisticsSendScreen(
        ownerId: 'U1',
        repository: repo,
        geoRepository: _FakeGeo(),
        pinPicker: picker.call,
      )));
      await tester.pumpAndSettle();
      expect(find.text('logistics_recipient_pin_label'), findsOneWidget);
      expect(find.byKey(const ValueKey('recipient-pin-add')), findsOneWidget);

      await fillForm(tester);
      await tapText(tester, 'logistics_get_quote');
      expect(find.text('logistics_place_order'), findsOneWidget);

      final add = find.byKey(const ValueKey('recipient-pin-add'));
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('recipient-pin-set')), findsOneWidget);
      // Нуқта нархга таъсир қилмайди — «Буюртма бериш» жойида қолади.
      expect(find.text('logistics_place_order'), findsOneWidget);

      // Жўнатиш шартларига розилик — мажбурий (эга 2026-12-17).
      await tapText(tester, 'logistics_terms_accept');
      await tapText(tester, 'logistics_place_order');
      expect(repo.created, hasLength(1));
      expect(repo.created.single['pin'], _pin);
    });

    testWidgets('нуқтасиз ҳам буюртма берилади (ихтиёрий) — pin null', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _FakeRepo(order: _order(), shipments: [_ship()]);
      await tester.pumpWidget(_app(LogisticsSendScreen(
        ownerId: 'U1',
        repository: repo,
        geoRepository: _FakeGeo(),
        pinPicker: _Picker(null).call,
      )));
      await tester.pumpAndSettle();
      await fillForm(tester);
      await tapText(tester, 'logistics_get_quote');
      await tapText(tester, 'logistics_terms_accept');
      await tapText(tester, 'logistics_place_order');
      expect(repo.created, hasLength(1));
      expect(repo.created.single['pin'], isNull);
    });
  });

  group('LogisticsOrderScreen — жўнатувчи', () {
    Future<void> pump(WidgetTester tester, _FakeRepo repo, _Picker picker) async {
      await tester.pumpWidget(_app(LogisticsOrderScreen(
        orderId: 'O1',
        ownerId: 'U1',
        repository: repo,
        pinPicker: picker.call,
      )));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('белгиланмаган: «Харитада белгилаш» → setRecipientLocation(orderId)', (tester) async {
      final repo = _FakeRepo(order: _order(), shipments: [_ship()]);
      final picker = _Picker(_pin);
      await pump(tester, repo, picker);
      expect(find.text('logistics_recipient_pin_none'), findsOneWidget);
      expect(find.byKey(const ValueKey('order-pin-open')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('order-pin-add')));
      await tester.pumpAndSettle();
      expect(repo.pinSets, [
        {'orderId': 'O1', 'pin': _pin},
      ]);
      expect(find.text('logistics_recipient_pin_saved'), findsOneWidget);
    });

    testWidgets('белгиланган: очиш/ўзгартириш/олиб ташлаш; танлагич жорий нуқта билан', (tester) async {
      final repo = _FakeRepo(order: _order(), shipments: [_ship(pinSet: true)], storedPin: _pin);
      final picker = _Picker(_pin2);
      await pump(tester, repo, picker);
      expect(find.text('logistics_recipient_pin_set'), findsOneWidget);
      expect(find.byKey(const ValueKey('order-pin-open')), findsOneWidget);
      expect(find.byKey(const ValueKey('order-pin-clear')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('order-pin-edit')));
      await tester.pumpAndSettle();
      expect(repo.pinReads, ['S1'], reason: 'координата сервердан (callable) олинади');
      expect(picker.calls.single, _pin);
      expect(repo.pinSets.last, {'orderId': 'O1', 'pin': _pin2});

      await tester.tap(find.byKey(const ValueKey('order-pin-clear')));
      await tester.pumpAndSettle();
      expect(repo.pinSets.last, {'orderId': 'O1', 'pin': null});
    });

    testWidgets('етказилган жўнатма: ўзгартириш тугмалари йўқ', (tester) async {
      final repo = _FakeRepo(order: _order(), shipments: [_ship(status: 'delivered', pinSet: true)], storedPin: _pin);
      await pump(tester, repo, _Picker(_pin2));
      expect(find.byKey(const ValueKey('order-pin-open')), findsOneWidget);
      expect(find.byKey(const ValueKey('order-pin-edit')), findsNothing);
      expect(find.byKey(const ValueKey('order-pin-clear')), findsNothing);
    });

    testWidgets('сервер «locked» — фойдаланувчи матни (калит) кўрсатилади', (tester) async {
      final repo = _FakeRepo(
        order: _order(),
        shipments: [_ship(status: 'in_transit', pinSet: true)],
        storedPin: _pin,
        setError: const LogisticsException('failed-precondition', 'recipient_location_locked', 'locked'),
      );
      await pump(tester, repo, _Picker(_pin2));
      await tester.tap(find.byKey(const ValueKey('order-pin-edit')));
      await tester.pumpAndSettle();
      // Делегатсиз тестда матн йўқ → умумий калит; калит танлови алоҳида текширилади.
      expect(repo.pinSets, isEmpty);
      expect(find.text('logistics_err_generic'), findsOneWidget);
      expect(
        logisticsErrorKey(const LogisticsException('failed-precondition', 'recipient_location_locked', 'x')),
        'logistics_err_recipient_location_locked',
      );
    });
  });

  group('Курьер (охирги LEG, посилка олинган)', () {
    DemandMatch match({Map<String, dynamic>? contact}) => DemandMatch.fromMap('L1_K1', {
          'demandId': 'L1',
          'providerId': 'K1',
          'module': 'logistics',
          'mode': 'quote',
          'status': 'in_progress',
          'score': 0.5,
          'createdAt': '2026-11-29T08:00:00.000Z',
          'expiresAt': '2026-12-02T08:00:00.000Z',
          'projection': {
            'title': 'Jo\'natma AVA-1',
            'attributes': {'shipmentId': 'S1', 'trackingNumber': 'AVA-1', 'legKind': 'direct', 'legIndex': 0, 'legCount': 1, 'payout': 8000},
          },
          if (contact != null) 'contactUnlocked': contact,
        });

    Future<void> pump(WidgetTester tester, DemandMatch m) async {
      await tester.pumpWidget(_app(Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(width: 360, child: LogisticsLegActions(match: m, providerId: 'K1', repository: _FakeRepo())),
        ),
      )));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('нуқта бор — «Харитада очиш» тугмаси', (tester) async {
      await pump(tester, match(contact: {
        'stage': 2,
        'recipientPhone': '998905556677',
        'dropoffLat': 41.856123,
        'dropoffLng': 60.391235,
        'dropoffSource': 'map_pin',
        'deliveryCodeRequired': true,
      }));
      expect(find.byKey(const ValueKey('leg-dropoff-map')), findsOneWidget);
      expect(find.text('logistics_recipient_pin_open'), findsOneWidget);
      expect(find.text('logistics_delivered_btn'), findsOneWidget);
    });

    testWidgets('нуқта йўқ — тугма йўқ (аввалги хулқ)', (tester) async {
      await pump(tester, match(contact: {'stage': 2, 'recipientPhone': '998905556677', 'deliveryCodeRequired': true}));
      expect(find.byKey(const ValueKey('leg-dropoff-map')), findsNothing);
      expect(find.text('logistics_delivered_btn'), findsOneWidget);
    });
  });
}
