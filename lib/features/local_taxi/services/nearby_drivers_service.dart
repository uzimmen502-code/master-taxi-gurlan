import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

import '../../../core/service_config_holder.dart';
import '../../../models/driver_model.dart';
import '../../../models/nearby_driver.dart';
import '../../../services/location_service.dart';

/// Йўловчи қидирув харитасидаги «атрофдаги ҳайдовчилар» — сервер callable
/// `getNearbyLocalTaxiDrivers` (эга 2026-12-07, «ёқ албатта»).
///
/// `drivers` рўйхати қоидада фақат админга очиқ (2026-10-06): ҳужжатда телефон, исм ва жонли GPS бор
/// (CLAUDE.md 40-банд). Сервер фақат онлайн, бўш, маҳаллий ҳайдовчиларни радиус ичида, ҳар сўровда янги
/// тасодифий id ва ~150 м'га яхлитланган/силжитилган жой билан қайтаради — исм/телефон/рақам йўқ.
class NearbyDriversService {
  NearbyDriversService({FirebaseFunctions? functions}) : _fnOverride = functions;

  final FirebaseFunctions? _fnOverride;

  FirebaseFunctions get _fn => _fnOverride ?? FirebaseFunctions.instance;

  static const callableName = 'getNearbyLocalTaxiDrivers';

  /// Сервер `pollAfterSec` бермаса.
  static const defaultPollInterval = Duration(seconds: 12);
  static const minPollInterval = Duration(seconds: 10);
  static const maxPollInterval = Duration(seconds: 60);

  Future<NearbyDriversResult> fetch({
    required double lat,
    required double lng,
    required double radiusKm,
  }) async {
    final res = await _fn.httpsCallable(callableName).call(<String, dynamic>{
      'lat': lat,
      'lng': lng,
      'radiusKm': radiusKm,
      ...ServiceConfigHolder.moduleGeoField,
    });
    return parse(res.data, fromLat: lat, fromLng: lng);
  }

  /// Сервер жавоби → харита учун рўйхат. Нотўғри ёзувлар ташлаб юборилади.
  @visibleForTesting
  static NearbyDriversResult parse(
    Object? data, {
    required double fromLat,
    required double fromLng,
  }) {
    final map = data is Map ? data : const {};
    final raw = map['markers'];
    final drivers = <NearbyDriver>[];
    if (raw is List) {
      for (final m in raw) {
        if (m is! Map) continue;
        final id = m['id'];
        final lat = m['lat'];
        final lng = m['lng'];
        if (id is! String || id.isEmpty || lat is! num || lng is! num) continue;
        final la = lat.toDouble();
        final lo = lng.toDouble();
        if (!la.isFinite || !lo.isFinite || la.abs() > 90 || lo.abs() > 180) continue;
        if (la == 0 && lo == 0) continue;
        drivers.add(NearbyDriver(
          driver: DriverModel(id: id, lat: la, lng: lo, isOnline: true),
          distanceKm: LocationService.distanceKm(fromLat, fromLng, la, lo),
        ));
      }
    }
    drivers.sort((a, b) => a.distanceKm.compareTo(b.distanceKm));
    final sec = map['pollAfterSec'];
    var interval = defaultPollInterval;
    if (sec is num && sec.isFinite && sec > 0) {
      final s = sec.round().clamp(minPollInterval.inSeconds, maxPollInterval.inSeconds);
      interval = Duration(seconds: s.toInt());
    }
    return NearbyDriversResult(drivers: drivers, pollAfter: interval);
  }

  /// Шу қидирувда қайта сўрашнинг маъноси йўқ: функция ҳали deploy қилинмаган (`not-found` /
  /// `unimplemented`), модул ёпиқ (`failed-precondition`), кирилмаган ёки сўров нотўғри.
  static bool isPermanentError(Object error) {
    if (error is! FirebaseFunctionsException) return false;
    return const {
      'not-found',
      'unimplemented',
      'failed-precondition',
      'permission-denied',
      'unauthenticated',
      'invalid-argument',
    }.contains(error.code);
  }
}

class NearbyDriversResult {
  const NearbyDriversResult({required this.drivers, required this.pollAfter});

  final List<NearbyDriver> drivers;
  final Duration pollAfter;
}
