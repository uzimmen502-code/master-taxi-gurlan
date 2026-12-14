import 'dart:async';

import 'package:ava_gurlan/features/marshrut/driver/controllers/marshrut_driver_panel_controller.dart';
import 'package:ava_gurlan/models/active_trip.dart';
import 'package:ava_gurlan/models/schedule.dart';
import 'package:ava_gurlan/repositories/marshrut_driver_repository.dart';
import 'package:ava_gurlan/repositories/rides_repository.dart';
import 'package:ava_gurlan/repositories/schedules_repository.dart';
import 'package:ava_gurlan/services/notification_service.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:flutter_test/flutter_test.dart';

/// Marshrut ҳайдовчи алоқаси ва навбатдаги ўрин (эга 2026-12-15, 3-тўлқин):
/// - ДОИМИЙ СЎРОВ ЙЎҚ (аввал ҳар 5 с серверга `get`);
/// - тармоқ ҳодисаси узилишни аниқлайди ва тиклангач қайта уланади;
/// - heartbeat'ни сервер тасдиқламаса — бир марта текширув, кейин offline;
/// - ўрин сервер ҳисоблаган `queue_positions/marshrut.order` дан ўқилади,
///   ҳужжат йўқ/хато бўлса — эски йўл.

class _FakeMarshrut extends Fake implements MarshrutDriverRepository {
  bool serverOnline = true;
  bool reachable = true;
  int canReachCalls = 0;
  int heartbeatCalls = 0;
  int goOfflineCalls = 0;
  Completer<void>? heartbeatGate;
  final positions = StreamController<int>.broadcast();

  @override
  Future<bool> fetchServerOnline(String uid) async => serverOnline;

  @override
  Future<bool> canReachServer(String uid, {required Duration timeout}) async {
    canReachCalls++;
    return reachable;
  }

  @override
  Future<void> heartbeat(String uid, {double? lat, double? lng}) {
    heartbeatCalls++;
    return heartbeatGate?.future ?? Future<void>.value();
  }

  @override
  Stream<int> watchQueuePosition({
    required String myDriverId,
    String taxiType = 'marshrut',
  }) =>
      positions.stream;

  @override
  Stream<String?> watchAutoPausedReason(String uid) => const Stream.empty();

  @override
  Future<void> goOffline(String uid, {String? scheduleId}) async {
    goOfflineCalls++;
  }
}

class _FakeSchedules extends Fake implements SchedulesRepository {
  final _sched = StreamController<Schedule?>.broadcast();

  @override
  Future<Schedule?> getTodayActiveForDriver({
    required String driverId,
    required String date,
    String taxiType = 'marshrut',
  }) async =>
      const Schedule(id: 'S1', seats: 4, seatsLeft: 4, price: 5000);

  @override
  Stream<Schedule?> watchById(String id) => _sched.stream;
}

class _FakeRides extends Fake implements RidesRepository {
  @override
  Stream<List<ActiveTrip>> watchPendingForDriver(String driverId,
          {String? taxiType}) =>
      const Stream.empty();

  @override
  Stream<List<ActiveTrip>> watchAcceptedForDriver(String driverId,
          {String? taxiType}) =>
      const Stream.empty();
}

class _FakeNotifications extends Fake implements NotificationService {
  @override
  void setOnTapped(VoidCallback? callback) {}

  @override
  Future<void> setup() async {}
}

class _FakeConnectivity extends Fake implements Connectivity {
  List<ConnectivityResult> current = const [ConnectivityResult.wifi];
  final changes = StreamController<List<ConnectivityResult>>.broadcast();

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => changes.stream;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => current;

  void emit(List<ConnectivityResult> r) {
    current = r;
    changes.add(r);
  }
}

/// Қайта уланиш (`goOnline`) чақирилганини санайди — GPS/Firestore'сиз.
class _TestController extends MarshrutDriverPanelController {
  _TestController({
    required super.marshrutRepo,
    required super.connectivity,
  }) : super(
          driverId: '998901234567',
          driverName: 'Ali',
          driverPhone: '+998901234567',
          carModel: 'Damas',
          plate: '01A123BC',
          seats: 4,
          initialStops: const [],
          schedulesRepo: _FakeSchedules(),
          ridesRepo: _FakeRides(),
          notifications: _FakeNotifications(),
          ensureLocationPermission: () async => true,
        );

  int goOnlineCalls = 0;

  @override
  Future<void> goOnline() async {
    goOnlineCalls++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeMarshrut repo;
  late _FakeConnectivity net;
  late _TestController ctrl;

  // GPS йўқ (тест муҳити) — дарҳол хато: heartbeat lat/lng'сиз кетади (мавжуд
  // хатти-ҳаракат). Акс ҳолда канал жавоби сохта вақтда келмайди.
  const gps = MethodChannel('flutter.baseflow.com/geolocator');
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(gps, (call) async {
      throw PlatformException(code: 'LOCATION_SERVICES_DISABLED');
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(gps, null);
  });

  /// `StreamSubscription.cancel()` root-zone Future қайтаради — унинг давоми
  /// ҳақиқий microtask'да; сохта вақт ичида бир неча марта навбат берамиз.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
  }

  Future<void> start(WidgetTester tester) async {
    repo = _FakeMarshrut();
    net = _FakeConnectivity();
    ctrl = _TestController(marshrutRepo: repo, connectivity: net);
    await ctrl.init();
    await tester.pump();
  }

  Future<void> stop(WidgetTester tester) async {
    ctrl.dispose();
    await net.changes.close();
    await repo.positions.close();
    await tester.pump();
  }

  testWidgets('даврий сўров йўқ: 10 дақиқада серверга текширув фақат бир марта',
      (tester) async {
    await start(tester);
    expect(ctrl.isOnline, isTrue, reason: 'серверда online — тикланади');
    expect(repo.canReachCalls, 1, reason: 'уланишда бир марта текширилади');

    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(seconds: 30));
    }
    // Аввал: ҳар 5 с → 120 та қўшимча `get`. Энди: 0.
    expect(repo.canReachCalls, 1);
    expect(repo.heartbeatCalls, 20, reason: 'heartbeat ҳар 30 с (ўзгармади)');
    expect(ctrl.isOnline, isTrue);
    await stop(tester);
  });

  testWidgets('тармоқ узилди → offline; тармоқ қайтди → қайта уланади',
      (tester) async {
    await start(tester);
    expect(ctrl.isOnline, isTrue);

    net.emit(const [ConnectivityResult.none]);
    await settle(tester);
    expect(ctrl.isOnline, isFalse);
    expect(ctrl.info, 'internet_disconnected_offline');
    expect(repo.goOfflineCalls, 1, reason: 'серверга offline юборилади');
    expect(ctrl.goOnlineCalls, 0);

    net.emit(const [ConnectivityResult.mobile]);
    await settle(tester);
    expect(ctrl.goOnlineCalls, 1, reason: 'тармоқ ҳодисаси қайта уланишни бошлайди');
    await stop(tester);
  });

  testWidgets('online пайтида тармоқ алмашди (wifi→mobile) — 1 текширув, қолади',
      (tester) async {
    await start(tester);
    final before = repo.canReachCalls;
    net.emit(const [ConnectivityResult.mobile]);
    await settle(tester);
    expect(repo.canReachCalls, before + 1);
    expect(ctrl.isOnline, isTrue);
    await stop(tester);
  });

  testWidgets('heartbeat тасдиқланмади + сервер жавоб бермайди → offline',
      (tester) async {
    await start(tester);
    repo.heartbeatGate = Completer<void>(); // сервер тасдиғи келмайди
    repo.reachable = false;

    await tester.pump(const Duration(seconds: 30)); // heartbeat
    expect(ctrl.isOnline, isTrue, reason: 'тасдиқ кутилмоқда');
    await tester.pump(const Duration(seconds: 3)); // _serverReachabilityTimeout
    await settle(tester);
    expect(ctrl.isOnline, isFalse);
    expect(ctrl.info, 'internet_disconnected_offline');
    await stop(tester);
  });

  testWidgets('heartbeat кечикди, лекин сервер жавоб беради → online қолади',
      (tester) async {
    await start(tester);
    repo.heartbeatGate = Completer<void>();
    final before = repo.canReachCalls;

    await tester.pump(const Duration(seconds: 33));
    await settle(tester);
    expect(repo.canReachCalls, before + 1, reason: 'фақат тасдиқ келмаганда');
    expect(ctrl.isOnline, isTrue);
    repo.heartbeatGate!.complete();
    await stop(tester);
  });

  testWidgets('ўрин репозиторийдан (сервер майдони) олинади', (tester) async {
    await start(tester);
    repo.positions.add(3);
    await tester.pump();
    expect(ctrl.queuePosition, 3);
    repo.positions.add(1);
    await tester.pump();
    expect(ctrl.queuePosition, 1);
    await stop(tester);
  });

  group('positionFromOrderDoc', () {
    test('ҳужжат йўқ / order йўқ → null (эски йўл)', () {
      expect(MarshrutDriverRepository.positionFromOrderDoc(null, 'me'), isNull);
      expect(MarshrutDriverRepository.positionFromOrderDoc({'count': 1}, 'me'),
          isNull);
      expect(
          MarshrutDriverRepository.positionFromOrderDoc({'order': 'x'}, 'me'),
          isNull);
    });
    test('1-based ўрин; навбатда йўқ → 0', () {
      final d = {
        'order': ['a', 'me', 'b']
      };
      expect(MarshrutDriverRepository.positionFromOrderDoc(d, 'me'), 2);
      expect(MarshrutDriverRepository.positionFromOrderDoc(d, 'a'), 1);
      expect(MarshrutDriverRepository.positionFromOrderDoc(d, 'zz'), 0);
      expect(
          MarshrutDriverRepository.positionFromOrderDoc({'order': []}, 'me'),
          0);
    });
  });

  group('queuePositionWithFallback', () {
    test('сервер ҳужжати бор — эски йўл умуман очилмайди', () async {
      final server = StreamController<Map<String, dynamic>?>();
      var legacyListens = 0;
      final out = <int>[];
      final sub = MarshrutDriverRepository.queuePositionWithFallback(
        serverOrderDoc: server.stream,
        legacy: () {
          legacyListens++;
          return const Stream.empty();
        },
        myDriverId: 'me',
      ).listen(out.add);
      server.add({
        'order': ['a', 'me']
      });
      server.add({
        'order': ['a', 'me']
      }); // такрор — чиқарилмайди
      server.add({
        'order': ['me']
      });
      await pumpEventQueue();
      expect(out, [2, 1]);
      expect(legacyListens, 0);
      await sub.cancel();
      await server.close();
    });

    test('ҳужжат йўқ → эски йўл; ҳужжат пайдо бўлса эски йўл ёпилади',
        () async {
      final server = StreamController<Map<String, dynamic>?>();
      final legacy = StreamController<int>();
      final out = <int>[];
      final sub = MarshrutDriverRepository.queuePositionWithFallback(
        serverOrderDoc: server.stream,
        legacy: () => legacy.stream,
        myDriverId: 'me',
      ).listen(out.add);
      server.add(null);
      await pumpEventQueue();
      legacy.add(4);
      await pumpEventQueue();
      expect(out, [4]);
      expect(legacy.hasListener, isTrue);

      server.add({
        'order': ['x', 'me']
      });
      await pumpEventQueue();
      expect(out, [4, 2]);
      expect(legacy.hasListener, isFalse, reason: 'эски тингловчи ёпилди');
      await sub.cancel();
      await server.close();
      await legacy.close();
    });

    test('сервер ҳужжатини ўқиб бўлмади (permission-denied) → эски йўл',
        () async {
      final server = StreamController<Map<String, dynamic>?>();
      final out = <int>[];
      final sub = MarshrutDriverRepository.queuePositionWithFallback(
        serverOrderDoc: server.stream,
        legacy: () => Stream.value(5),
        myDriverId: 'me',
      ).listen(out.add);
      server.addError(Exception('permission-denied'));
      await pumpEventQueue();
      expect(out, [5]);
      await sub.cancel();
      await server.close();
    });
  });
}
