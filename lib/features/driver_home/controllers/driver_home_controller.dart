import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/active_trip.dart';
import '../../../models/driver_session.dart';
import '../../../models/trip_request.dart';
import '../../../utils/fare_calculator.dart';
import '../../../utils/geo_hash.dart';
import '../../../repositories/driver_repository.dart';
import '../../../repositories/queue_repository.dart';
import '../../../repositories/rides_repository.dart';
import '../../../repositories/schedules_repository.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/user_error.dart';
import '../../../services/background_gps_service.dart';
import '../../../services/deferred_settlement_queue.dart';
import '../../../services/local_taxi_payment_service.dart';
import '../../../services/trip_change_settlement.dart';

/// Haydovchi GPS profili — batareya uchun moslashtirilgan.
enum _DriverGpsProfile { waiting, offers, trip }

/// Ҳайдовчи бош экранининг controller'и — сессия, онлайн, навбат, буюртмалар.
class DriverHomeController extends ChangeNotifier {
  DriverHomeController({
    required DriverRepository driverRepo,
    required SchedulesRepository schedulesRepo,
    required RidesRepository ridesRepo,
    required QueueRepository queueRepo,
  })  : _driverRepo = driverRepo,
        _schedulesRepo = schedulesRepo,
        _ridesRepo = ridesRepo,
        _queueRepo = queueRepo {
    _init();
  }

  final DriverRepository _driverRepo;
  final SchedulesRepository _schedulesRepo;
  final RidesRepository _ridesRepo;
  final QueueRepository _queueRepo;

  // ─── Состояние ─────────────────────────────────────────────────────
  DriverSession session = const DriverSession();
  bool isOnline = false;
  bool isBusy = false;
  bool hasInternet = true;
  bool hasScheduleToday = false;

  /// `secsLeft` ҳисоблаш учун охирги тиклаш вақти.
  List<TripRequest> activeRequests = const [];
  TripRequest? acceptedRide;

  /// Offer stream permission/index хатоси (UI snack).
  String? offersStreamError;

  void clearOffersStreamError() {
    if (offersStreamError == null) return;
    offersStreamError = null;
    notifyListeners();
  }

  int seatsLeft = 0;
  int totalSeats = 0;

  // Эга 2026-12-15 (4-тўлқин): `queueList`/`queuePosition` ва бутун навбат
  // тингловчиси (`_listenQueue`) олиб ташланди — UI уларни кўрсатмас эди
  // (QueueCard ҳеч қаерда ишлатилмайди), маҳаллий буюртма эса broadcast.
  // Ўрин фақат қайта киришни тиклаш учун чиқишда бир марта ўқилади.

  // ─── Subscriptions ────────────────────────────────────────────────
  StreamSubscription<List<ConnectivityResult>>? _connSub;
  StreamSubscription<List<ActiveTrip>>? _tripsSub;
  Timer? _offersTicker;
  List<ActiveTrip> _lastOfferTrips = const [];
  String? _offersCellHash;
  StreamSubscription<List<ActiveTrip>>? _acceptedTripsSub;
  StreamSubscription<Position>? _gpsSub;

  double? _driverLat;
  double? _driverLng;
  double? _lastWrittenLat;
  double? _lastWrittenLng;

  /// Kutish / chaqiruv / safar — GPS tezligi va Firestore yozuvlari.
  _DriverGpsProfile _gpsProfile = _DriverGpsProfile.waiting;

  double? get driverLat => _driverLat;
  double? get driverLng => _driverLng;

  TripRequest? get nearestRequest =>
      activeRequests.isNotEmpty ? activeRequests.first : null;

  bool get isLocalAcceptedRide {
    final r = acceptedRide;
    if (r == null) return false;
    return r.taxiType == 'local' || r.taxiType == 'alone';
  }

  /// Бу ҳайдовчи "Рад" қилиб локал равишда яширган трип ID'лари.
  /// Broadcast моделида рад этиш трипни ҳамма учун бекор қилмайди — фақат шу
  /// ҳайдовчининг рўйхатидан олиб ташлайди (бошқалар кўришда давом этади).
  final Set<String> _dismissedTripIds = <String>{};

  /// Стрим янги request топилганда UI диалог кўрсатиш учун —
  /// `_tripsSub` ичида берилади. View подпиёса бўлади.
  final _newRequestController = StreamController<TripRequest>.broadcast();
  Stream<TripRequest> get onNewRequest => _newRequestController.stream;

  /// "Бўш ўрин қолмади" дан огоҳлантириш учун — `_acceptRide` тугагандан кейин.
  final _seatsFullController = StreamController<void>.broadcast();
  Stream<void> get onSeatsFull => _seatsFullController.stream;

  /// Yo'lovchi qabul qilingan safarni bekor qilganda UI xabari.
  final _passengerCancelController = StreamController<void>.broadcast();
  Stream<void> get onPassengerCancelled => _passengerCancelController.stream;

  /// `finishRide` / `abandonRide` paytida noto'g'ri cancel xabari chiqmasligi учун.
  String? _finishingTripId;
  String? _releasingTripId;

  /// Oxirgi qaytim settlement natijasi (UI snackbar uchun).
  TripChangeSettlementOutcome? lastSettlementOutcome;

  /// Oxirgi mahalliy safar yakuni — server natijasi (naqd ulush tekshiruvi uchun).
  LocalTripCompleteResult? lastLocalComplete;

  bool _disposed = false;

  String get _todayDateStr {
    final d = DateTime.now();
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  // ─── Init ──────────────────────────────────────────────────────────
  Future<void> _init() async {
    await _loadSession();
    await FareCalculator.loadPrices();
    _listenConnectivity();
    await _tryRestoreOnlineSession();
    // Qabul qilingan safar online bo'lmasa ham tiklansin (GPS yo'q yoki
    // jadval yarim tunda yopilgan bo'lsa ham — safar ochiq qolmasin).
    if (_acceptedTripsSub == null) _listenAcceptedTrips();
    // Ilova ochilishida — kutib qolgan deferred settlement'larni yuborish.
    unawaited(DeferredSettlementQueue.flush());
  }

  Future<void> _loadSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final phone = prefs.getString('user_phone') ?? '';
    session = DriverSession(
      name: prefs.getString('user_name') ?? 'Ҳайдовчи',
      gender: prefs.getString('user_gender') ?? 'male',
      phone: phone,
      carModel: prefs.getString('car_model') ?? '',
      carPlate: prefs.getString('car_plate') ?? '',
      taxiType: prefs.getString('taxi_type') ?? 'alone',
      driverId: phone.replaceAll(RegExp(r'[^\d]'), ''),
      todayTrips: prefs.getInt('today_trips') ?? 0,
      todayEarnings: prefs.getInt('today_earnings') ?? 0,
      totalTrips: prefs.getInt('total_trips') ?? 0,
    );
    notifyListeners();

    await _schedulesRepo.closeExpiredForDriver(session.driverId);
    await _checkTodaySchedule();
    if (session.carModel.isNotEmpty && session.driverId.isNotEmpty) {
      await _driverRepo.upsertProfile(
        uid: session.driverId,
        name: session.name,
        phone: session.phone,
        car: session.carModel,
        plate: session.carPlate,
        taxiType: session.taxiType,
      );
    }
  }

  void _listenConnectivity() {
    _connSub = Connectivity().onConnectivityChanged.listen((r) {
      final wasOffline = !hasInternet;
      hasInternet = !r.contains(ConnectivityResult.none);
      if (!_disposed) notifyListeners();
      // Internet qaytgach — kutib qolgan deferred settlement'larni yuborish.
      if (hasInternet && wasOffline) {
        unawaited(DeferredSettlementQueue.flush());
      }
    });
  }

  Future<void> _checkTodaySchedule() async {
    if (session.driverId.isEmpty) return;
    final sched = await _schedulesRepo.getTodayActiveForDriverAnyType(
      driverId: session.driverId,
      date: _todayDateStr,
    );
    if (sched == null) {
      hasScheduleToday = false;
      seatsLeft = 0;
      totalSeats = 0;
    } else {
      hasScheduleToday = true;
      seatsLeft = sched.seatsLeft;
      totalSeats = sched.seats;
    }
    notifyListeners();
  }

  /// Ишни бошлаш экранидан қайтгандан кейин қайта чақирилади.
  Future<void> _tryRestoreOnlineSession() async {
    if (session.driverId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool('driver_online') ?? false)) return;

    final hasValid = await _schedulesRepo.hasActiveToday(
      driverId: session.driverId,
      date: _todayDateStr,
    );
    if (!hasValid) return;

    isOnline = true;
    notifyListeners();
    final onlineOk = await _goOnline();
    if (!onlineOk) {
      isOnline = false;
      notifyListeners();
    }
  }

  bool _isLocalTaxiTrip(ActiveTrip trip) =>
      trip.taxiType == 'local' || trip.taxiType == 'alone';

  TripRequest _tripRequestFromActiveTrip(ActiveTrip t,
          {int secsLeft = 0, double distanceKm = 0}) =>
      TripRequest(
        id: t.id,
        userPhone: t.userPhone,
        userName: t.userName,
        userGender: t.userGender,
        userBirthDate: t.userBirthDate,
        fromLat: t.fromLat,
        fromLng: t.fromLng,
        toLat: t.toLat,
        toLng: t.toLng,
        from: t.fromAddr,
        to: t.toAddr,
        taxiType: t.taxiType,
        secsLeft: secsLeft,
        distanceKm: distanceKm,
        scheduleId: t.scheduleId,
        targetDriverId: t.targetDriverId,
        reservedBy: t.reservedBy,
        lockedFare: t.lockedFare,
        lockedDistanceKm: t.lockedDistanceKm,
        fareLockVersion: t.fareLockVersion,
        arrivedAt: t.arrivedAt,
      );

  void _setAcceptedFromActiveTrip(ActiveTrip trip) {
    acceptedRide = _tripRequestFromActiveTrip(trip);
    isBusy = true;
    activeRequests = activeRequests.where((r) => r.id != trip.id).toList();
    _reconcileGpsProfile();
    notifyListeners();
  }

  Future<void> _notifyPassengerCancelIfRemoved(String tripId) async {
    if (tripId.isEmpty) return;
    if (_finishingTripId == tripId || _releasingTripId == tripId) return;
    try {
      final trip = await _ridesRepo.getTrip(tripId);
      if (trip != null && trip.isPassengerCancelled) {
        _passengerCancelController.add(null);
      }
    } catch (_) {}
  }

  void _listenAcceptedTrips() {
    _acceptedTripsSub?.cancel();
    if (session.driverId.isEmpty) return;
    _acceptedTripsSub =
        _ridesRepo.watchAcceptedForDriver(session.driverId).listen((trips) {
      if (_disposed) return;
      final local = trips.where(_isLocalTaxiTrip).toList(growable: false);

      if (acceptedRide != null) {
        ActiveTrip? match;
        for (final t in local) {
          if (t.id == acceptedRide!.id) {
            match = t;
            break;
          }
        }
        if (match == null) {
          final removedId = acceptedRide!.id;
          acceptedRide = null;
          isBusy = false;
          _reconcileGpsProfile();
          notifyListeners();
          unawaited(_notifyPassengerCancelIfRemoved(removedId));
        } else {
          // In-place refresh — lockedFare / toLat yo'qolmasin.
          acceptedRide = _tripRequestFromActiveTrip(match);
          notifyListeners();
        }
        return;
      }

      if (local.isNotEmpty) {
        _setAcceptedFromActiveTrip(local.first);
      }
    });
  }

  /// Ишни бошлаш экранидан қайтгандан кейин қайта чақирилади.
  Future<void> refreshTodaySchedule() => _checkTodaySchedule();

  /// Маҳаллий такси (alone/local) учун "ИШНИ БОШЛАШ" — бир босишда:
  /// бугунги жадвални яратади (агар йўқ бўлса) ва онлайнга чиқаради.
  /// Ҳеч қандай экран ёки диалог очилмайди.
  Future<({bool success, String? error})> startLocalWork() async {
    if (session.driverId.isEmpty) {
      return (success: false, error: 'driver_not_found');
    }
    try {
      if (!hasScheduleToday) {
        final now = DateTime.now();
        final midnight = DateTime(now.year, now.month, now.day, 23, 59, 59);
        await _schedulesRepo.registerDriverSchedule(
          driverId: session.driverId,
          taxiType: session.taxiType,
          driverName: session.name,
          driverPhone: session.phone,
          driverCar: session.carModel,
          driverPlate: session.carPlate,
          date: _todayDateStr,
          expiresAt: midnight,
          seats: 1,
          fromText: '',
          toText: '',
        );
        await _checkTodaySchedule();
      }
      if (!isOnline) {
        return await toggleOnline();
      }
      return (success: true, error: null);
    } catch (e) {
      // Xom xato matni foydalanuvchiga chiqmaydi (permission-denied ham
      // `userErrorKey` ichida `err_permission` ga aylanadi).
      return (success: false, error: userErrorKey(e));
    }
  }

  // ─── Онлайн/оффлайн ────────────────────────────────────────────────
  Future<({bool success, String? error})> toggleOnline() async {
    try {
      await _schedulesRepo.closeExpiredForDriver(session.driverId);
      final newStatus = !isOnline;
      if (newStatus) {
        final hasValid = await _schedulesRepo.hasActiveToday(
          driverId: session.driverId,
          date: _todayDateStr,
        );
        if (!hasValid) {
          return (
            success: false,
            error: 'drv_press_start_first',
          );
        }
      }
      isOnline = newStatus;
      if (!newStatus) {
        if (isBusy && isLocalAcceptedRide) {
          isOnline = true; // rollback — safar ochiq turib offline bo'lmasin
          return (
            success: false,
            error: 'drv_finish_or_leave_first',
          );
        }
        activeRequests = const [];
        acceptedRide = null;
        isBusy = false;
        _stopOffers();
        _acceptedTripsSub?.cancel();
      }
      notifyListeners();
      if (newStatus) {
        final onlineOk = await _goOnline();
        if (!onlineOk) {
          isOnline = false;
          notifyListeners();
          return (
            success: false,
            error: 'drv_gps_required_online',
          );
        }
      } else {
        await _goOffline();
      }
      return (success: true, error: null);
    } catch (e) {
      return (success: false, error: userErrorKey(e));
    }
  }

  Future<bool> _goOnline() async {
    if (session.driverId.isEmpty) return false;
    late final Position pos;
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return false;
      }
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return false;
      pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 12)));
    } catch (_) {
      return false;
    }

    _driverLat = pos.latitude;
    _driverLng = pos.longitude;

    await _driverRepo.goOnline(
      uid: session.driverId,
      name: session.name,
      phone: session.phone,
      taxiType: session.taxiType,
      lat: pos.latitude,
      lng: pos.longitude,
    );

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('driver_online', true);
    try {
      await BackgroundGpsService.start();
    } catch (_) {}

    _startGpsTracking();
    await _queueRepo.join(
      driverId: session.driverId,
      driverName: session.name,
      driverPhone: session.phone,
      car: session.carModel,
      plate: session.carPlate,
      taxiType: session.taxiType,
      date: _todayDateStr,
      lat: pos.latitude,
      lng: pos.longitude,
    );
    _listenToTrips();
    _listenAcceptedTrips();
    return true;
  }

  /// [saveQueuePosition] — `endWorkDay` да `false` (ўрин барибир тозаланади).
  Future<void> _goOffline({bool saveQueuePosition = true}) async {
    if (session.driverId.isEmpty) return;
    _gpsSub?.cancel();
    _gpsSub = null;
    _acceptedTripsSub?.cancel();
    _acceptedTripsSub = null;
    // Takliflar oqimi ham yopilsin (endWorkDay → offline'da ortiqcha read yo'q).
    _stopOffers();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('driver_online', false);
    try {
      await BackgroundGpsService.stop();
    } catch (_) {}
    if (saveQueuePosition) await _saveQueuePositionOnce();
    await _queueRepo.leave(session.driverId);
    await _driverRepo.goOffline(session.driverId);
  }

  // ─── Навбат ────────────────────────────────────────────────────────
  /// Навбатдан чиқишдан ОЛДИН ўрни — қайта киришни тиклаш учун (`join`).
  ///
  /// Эга 2026-12-15 (4-тўлқин): аввал бутун фаол навбат доим тингланарди
  /// (ҳар уланишда N ўқиш + ҳар кириш/чиқишда 1 ўқиш) ва ўрин ҳар ўзгаришда
  /// сақланарди. Энди сервер ҳисоблаган БИТТА ҳужжат бир марта ўқилади
  /// (`QueueRepository.readMyPosition`; ҳужжат йўқ бўлса — эски йўл бир марта).
  Future<void> _saveQueuePositionOnce() async {
    try {
      final pos = await _queueRepo.readMyPosition(
        driverId: session.driverId,
        taxiType: session.taxiType,
      );
      if (pos > 0) {
        await _queueRepo.saveLastPosition(
            driverId: session.driverId, position: pos);
      }
    } catch (e) {
      // Ўрин сақланмаса ҳам offline давом этади (қайта киришда — янги ўрин).
      debugPrint('queue position: $e');
    }
  }

  void _reconcileGpsProfile() {
    final next = isBusy
        ? _DriverGpsProfile.trip
        : activeRequests.isNotEmpty
            ? _DriverGpsProfile.offers
            : _DriverGpsProfile.waiting;
    if (next == _gpsProfile) return;
    _gpsProfile = next;
    if (isOnline) _startGpsTracking();
  }

  void _startGpsTracking() {
    _gpsSub?.cancel();
    final settings = switch (_gpsProfile) {
      _DriverGpsProfile.waiting => const LocationSettings(
          accuracy: LocationAccuracy.medium,
          distanceFilter: 60,
        ),
      _DriverGpsProfile.offers => const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 20,
        ),
      _DriverGpsProfile.trip => const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 10,
        ),
    };
    _gpsSub =
        Geolocator.getPositionStream(locationSettings: settings).listen((pos) {
      _driverLat = pos.latitude;
      _driverLng = pos.longitude;
      if (!isOnline || session.driverId.isEmpty) return;
      _maybeRefreshOffersCell(pos.latitude, pos.longitude);

      final minWriteM = switch (_gpsProfile) {
        _DriverGpsProfile.waiting => 80.0,
        _DriverGpsProfile.offers => 25.0,
        _DriverGpsProfile.trip => 8.0,
      };
      if (_lastWrittenLat != null && _lastWrittenLng != null) {
        final moved = Geolocator.distanceBetween(
          _lastWrittenLat!,
          _lastWrittenLng!,
          pos.latitude,
          pos.longitude,
        );
        if (moved < minWriteM) return;
      }
      _lastWrittenLat = pos.latitude;
      _lastWrittenLng = pos.longitude;
      _driverRepo.updateLocation(
          uid: session.driverId, lat: pos.latitude, lng: pos.longitude);
    });
  }

  // ─── Трипларни кузатиш ────────────────────────────────────────────
  void _listenToTrips() {
    _tripsSub?.cancel();
    final lat = _driverLat;
    final lng = _driverLng;
    // Obuna markazi (geohash4) — haydovchi boshqa katakka o'tsa qayta obuna
    // (aks holda online bo'lgan joydagi 9 katak abadiy qolardi).
    _offersCellHash = lat != null && lng != null
        ? GeoHash.encode(lat, lng, precision: 4)
        : null;
    final stream = lat != null && lng != null
        ? _ridesRepo.watchPendingTripsNear(lat: lat, lng: lng)
        : _ridesRepo.watchPendingTrips();
    _offersTicker?.cancel();
    // Taymer har soniya: `secsLeft` kamayadi, muddati o'tgan taklif yo'qoladi
    // (avval faqat Firestore snapshot kelganda yangilanardi).
    _offersTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_disposed || _lastOfferTrips.isEmpty) return;
      _rebuildOffers(_lastOfferTrips, announce: false);
    });
    _tripsSub = stream.listen((trips) {
      if (offersStreamError != null) {
        offersStreamError = null;
      }
      _lastOfferTrips = trips;
      _rebuildOffers(trips, announce: true);
    }, onError: (Object e, StackTrace st) {
      debugPrint('offers stream error: $e\n$st');
      offersStreamError = 'drv_offers_load_failed';
      _lastOfferTrips = const [];
      activeRequests = const [];
      notifyListeners();
    });
  }

  /// Haydovchi boshqa geohash4 katagiga o'tdimi — takliflar oqimini yangilash.
  void _maybeRefreshOffersCell(double lat, double lng) {
    if (!isOnline || isBusy || _tripsSub == null) return;
    final cell = GeoHash.encode(lat, lng, precision: 4);
    if (cell != _offersCellHash) _listenToTrips();
  }

  void _stopOffers() {
    _tripsSub?.cancel();
    _tripsSub = null;
    _offersTicker?.cancel();
    _offersTicker = null;
    _lastOfferTrips = const [];
    _offersCellHash = null;
  }

  void _rebuildOffers(List<ActiveTrip> trips, {required bool announce}) {
    {
      final now = DateTime.now();
      final filtered = trips.where((t) {
        if (t.taxiType == 'marshrut') return false;
        if (_dismissedTripIds.contains(t.id)) return false;
        if (!t.isActiveSearchOffer) return false;
        if (!_matchesTaxiType(t.taxiType)) return false;
        if (_driverLat != null &&
            _driverLng != null &&
            t.fromLat != 0 &&
            t.fromLng != 0) {
          final dKm = Geolocator.distanceBetween(
                _driverLat!,
                _driverLng!,
                t.fromLat,
                t.fromLng,
              ) /
              1000;
          if (dKm > t.radiusKm + 0.5) return false;
        }
        return true;
      }).toList()
        ..sort((a, b) {
          final da = Geolocator.distanceBetween(
            _driverLat ?? 0,
            _driverLng ?? 0,
            a.fromLat,
            a.fromLng,
          );
          final db = Geolocator.distanceBetween(
            _driverLat ?? 0,
            _driverLng ?? 0,
            b.fromLat,
            b.fromLng,
          );
          return da.compareTo(db);
        });

      final list = filtered.map((t) {
        int secs = 0;
        if (t.expiresAt != null) {
          secs = t.expiresAt!.difference(now).inSeconds.clamp(0, 999);
        } else if (t.createdAt != null) {
          secs = (180 - now.difference(t.createdAt!).inSeconds).clamp(0, 180);
        }
        double distKm = 0;
        if (_driverLat != null &&
            _driverLng != null &&
            t.fromLat != 0 &&
            t.fromLng != 0) {
          distKm = Geolocator.distanceBetween(
                _driverLat!,
                _driverLng!,
                t.fromLat,
                t.fromLng,
              ) /
              1000;
        }
        return _tripRequestFromActiveTrip(t,
            secsLeft: secs, distanceKm: distKm);
      }).toList();

      activeRequests = list;
      _reconcileGpsProfile();
      notifyListeners();
      if (announce && list.isNotEmpty && !isBusy && acceptedRide == null) {
        _newRequestController.add(list.first);
      }
    }
  }

  bool _matchesTaxiType(String tripTaxiType) {
    if (session.taxiType == 'both') return true;
    if (session.taxiType == tripTaxiType) return true;
    // Йўловчи маҳаллий модул `taxiType: 'local'` ёзади; ҳайдовчи prefs — `'alone'`.
    final s = session.taxiType;
    final t = tripTaxiType;
    if ((s == 'alone' && t == 'local') || (s == 'local' && t == 'alone')) {
      return true;
    }
    return false;
  }

  // ─── Қабул қилиш / рад этиш ──────────────────────────────────────

  Future<({bool success, String? error})> acceptRide(TripRequest ride) async {
    final result = await _ridesRepo.acceptRide(
      tripId: ride.id,
      driverId: session.driverId,
      driverName: session.name,
      driverPhone: session.phone,
      driverCar: session.carModel,
      driverPlate: session.carPlate,
      scheduleId: ride.scheduleId,
      taxiType: ride.taxiType,
    );
    if (!result.success) {
      if (result.errorCode == 'no_seats') {
        return (success: false, error: 'drv_accept_no_seats');
      }
      if (result.errorCode == 'busy') {
        return (success: false, error: 'drv_accept_busy');
      }
      return (success: false, error: 'drv_accept_taken');
    }

    // Local taxi (alone/local) — "ўрин" тушунчаси йўқ (битта ҳайдовчи,
    // битта йўловчи). Seats камайтириш фақат marshrut/schedule учун.
    final isLocalTaxi = ride.taxiType == 'alone' || ride.taxiType == 'local';

    if (!isLocalTaxi) {
      // Marshrut'дан ташқари — schedule'да scheduleId бўлса камайтириш
      if (ride.taxiType != 'marshrut' && ride.scheduleId.isNotEmpty) {
        try {
          await FirebaseFirestore.instance
              .collection('schedules')
              .doc(ride.scheduleId)
              .update({'seatsLeft': FieldValue.increment(-1)});
        } catch (_) {}
      }
      await _driverRepo.decrementSeats(session.driverId);

      final newSeats = seatsLeft - 1;
      await _queueRepo.decrementSeats(
          driverId: session.driverId, currentSeats: seatsLeft);

      acceptedRide = ride;
      isBusy = true;
      seatsLeft = newSeats.clamp(0, totalSeats);
      activeRequests = activeRequests.where((r) => r.id != ride.id).toList();
      _reconcileGpsProfile();
      notifyListeners();

      if (newSeats <= 0) {
        _seatsFullController.add(null);
      }
      return (success: true, error: null);
    }

    // Local taxi — оддий қабул, seats'сиз. Trip doc'дан lock/destination refresh.
    TripRequest accepted = ride;
    try {
      final fresh = await _ridesRepo.getTrip(ride.id);
      if (fresh != null) {
        accepted = _tripRequestFromActiveTrip(fresh);
      }
    } catch (e) {
      debugPrint('accept refresh: $e');
    }
    acceptedRide = accepted;
    isBusy = true;
    activeRequests = activeRequests.where((r) => r.id != ride.id).toList();
    _reconcileGpsProfile();
    notifyListeners();
    return (success: true, error: null);
  }

  /// Local broadcast'да "Рад" — трипни ҳамма учун бекор қилмайди, фақат шу
  /// ҳайдовчининг рўйхатидан локал равишда олиб ташлайди. Трип `searching`
  /// ҳолатида қолади, бошқа ҳайдовчилар уни кўришда давом этади.
  void dismissRequest(TripRequest ride) {
    _dismissedTripIds.add(ride.id);
    activeRequests = activeRequests.where((r) => r.id != ride.id).toList();
    _reconcileGpsProfile();
    notifyListeners();
  }

  // ─── Сафарни якунлаш ─────────────────────────────────────────────
  /// «Етиб келдим» — йўловчига бош саҳифадаги карточкада кўринади.
  ///
  /// Оптимистик: тугма дарҳол ўзгаради, стрим кейин тасдиқлайди.
  Future<void> markArrived() async {
    final ride = acceptedRide;
    if (ride == null || ride.hasArrived) return;
    acceptedRide = TripRequest(
      id: ride.id,
      userPhone: ride.userPhone,
      userName: ride.userName,
      userGender: ride.userGender,
      userBirthDate: ride.userBirthDate,
      fromLat: ride.fromLat,
      fromLng: ride.fromLng,
      toLat: ride.toLat,
      toLng: ride.toLng,
      from: ride.from,
      to: ride.to,
      taxiType: ride.taxiType,
      secsLeft: ride.secsLeft,
      distanceKm: ride.distanceKm,
      scheduleId: ride.scheduleId,
      targetDriverId: ride.targetDriverId,
      reservedBy: ride.reservedBy,
      lockedFare: ride.lockedFare,
      lockedDistanceKm: ride.lockedDistanceKm,
      fareLockVersion: ride.fareLockVersion,
      arrivedAt: DateTime.now(),
    );
    notifyListeners();
    try {
      await _ridesRepo.markDriverArrived(ride.id);
    } catch (e) {
      debugPrint('markArrived: $e');
    }
  }

  Future<int> finishRide({
    required int fare,
    required int cashPaid,
  }) async {
    final ride = acceptedRide;
    if (ride == null) return 0;
    _finishingTripId = ride.id;
    _gpsSub?.cancel();
    _gpsSub = null;
    var finished = false;

    try {
      lastSettlementOutcome = null;
      lastLocalComplete = null;
      final isLocal = ride.taxiType == 'local' || ride.taxiType == 'alone';
      int change = 0;

      if (isLocal) {
        final result = await LocalTaxiPaymentService.completeTrip(
          tripId: ride.id,
          fare: fare,
          cashPaid: cashPaid,
        );
        change = result.change;
        lastLocalComplete = result;
        // Server qotirgan narx — statistika ham shundan.
        fare = result.fare;
      } else {
        await _ridesRepo.finishTrip(
            tripId: ride.id, fare: fare, cashPaid: cashPaid);
        if (ride.userPhone.isNotEmpty && cashPaid > fare) {
          change = cashPaid - fare;
        }
      }

      if (ride.userPhone.isNotEmpty && change > 0) {
        final opId = 'settle_trip_${ride.id}';
        lastSettlementOutcome = await TripChangeSettlement.settle(
          passengerPhone: canonicalPhoneId(ride.userPhone),
          tripId: ride.id,
          opId: opId,
          change: change,
        );
        if (lastSettlementOutcome!.status ==
            TripChangeSettlementStatus.failedPermanent) {
          debugPrint('settlement: ${lastSettlementOutcome!.reasonCode} '
              '${lastSettlementOutcome!.userMessage}');
        }
      }

      session = session.copyWith(
        todayTrips: session.todayTrips + 1,
        totalTrips: session.totalTrips + 1,
        todayEarnings: session.todayEarnings + fare,
      );
      acceptedRide = null;
      isBusy = false;
      _reconcileGpsProfile();
      if (isOnline && _gpsSub == null) _startGpsTracking();
      notifyListeners();
      finished = true;
      await _saveStats();
      return fare;
    } finally {
      _finishingTripId = null;
      // Yakunlash xato bersa — safar davom etadi, GPS qayta yoqilsin
      // (aks holda yo'lovchi haydovchini qotib qolgan joyda ko'rardi).
      if (!finished && isOnline && _gpsSub == null) _startGpsTracking();
    }
  }

  /// Сафарни тугатмасдан тарк этиш — трипни озод қилади.
  /// Release муваффақиятсиз бўлса UI тозаланмайди.
  Future<({bool success, String? error})> abandonRide() async {
    final ride = acceptedRide;
    if (ride == null) return (success: true, error: null);
    _releasingTripId = ride.id;
    try {
      final ok = await _ridesRepo.releaseAcceptedTrip(
        tripId: ride.id,
        driverId: session.driverId,
      );
      if (!ok) {
        return (success: false, error: 'drv_abandon_failed');
      }
      acceptedRide = null;
      isBusy = false;
      _reconcileGpsProfile();
      if (isOnline && _gpsSub == null) _startGpsTracking();
      notifyListeners();
      return (success: true, error: null);
    } catch (e) {
      debugPrint('abandonRide: $e');
      return (success: false, error: 'drv_abandon_failed');
    } finally {
      _releasingTripId = null;
    }
  }

  Future<void> _saveStats() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('today_trips', session.todayTrips);
    await prefs.setInt('today_earnings', session.todayEarnings);
    await prefs.setInt('total_trips', session.totalTrips);
  }

  // ─── Бўш ўрин ────────────────────────────────────────────────────
  Future<({bool success, String? error})> addPassenger() async {
    if (session.driverId.isEmpty) return (success: false, error: null);
    final newSeats = await _schedulesRepo.adjustSeatsToday(
      driverId: session.driverId,
      date: _todayDateStr,
      delta: -1,
    );
    if (newSeats == null) return (success: false, error: null);
    if (newSeats < 0) {
      return (success: false, error: 'drv_no_free_seat');
    }
    await _driverRepo.decrementSeats(session.driverId);
    await _queueRepo.decrementSeats(
        driverId: session.driverId, currentSeats: seatsLeft);
    seatsLeft = (newSeats).clamp(0, totalSeats);
    notifyListeners();
    return (success: true, error: 'drv_street_passenger_added|$seatsLeft');
  }

  Future<({bool success, String? error})> removePassenger() async {
    if (session.driverId.isEmpty) return (success: false, error: null);
    if (seatsLeft >= totalSeats) {
      return (success: false, error: 'drv_all_seats_free');
    }
    final newSeats = await _schedulesRepo.adjustSeatsToday(
      driverId: session.driverId,
      date: _todayDateStr,
      delta: 1,
    );
    if (newSeats == null) return (success: false, error: null);
    await _driverRepo.incrementSeats(session.driverId);
    await _queueRepo.incrementSeats(session.driverId);
    seatsLeft = newSeats.clamp(0, totalSeats);
    notifyListeners();
    return (success: true, error: 'drv_street_passenger_removed');
  }

  // ─── Иш кунини якунлаш ──────────────────────────────────────────
  /// Иш кунини якунлаш. Accepted local trip бор бўлса `false`.
  Future<bool> endWorkDay() async {
    if (session.driverId.isEmpty) return false;
    if (isBusy && isLocalAcceptedRide) {
      return false;
    }
    await _schedulesRepo.endTodayWork(
        driverId: session.driverId, date: _todayDateStr);
    await _driverRepo.markUnavailable(session.driverId);
    if (isOnline) {
      isOnline = false;
      await _goOffline(saveQueuePosition: false);
    }
    await _queueRepo.clearLastPosition(session.driverId);
    await _checkTodaySchedule();
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    _connSub?.cancel();
    _stopOffers();
    _acceptedTripsSub?.cancel();
    _gpsSub?.cancel();
    _newRequestController.close();
    _seatsFullController.close();
    _passengerCancelController.close();
    // Accepted local trip ochiq turib goOffline qilinmasin.
    if (isOnline && !(isBusy && isLocalAcceptedRide)) {
      _driverRepo.goOffline(session.driverId);
    }
    super.dispose();
  }
}
