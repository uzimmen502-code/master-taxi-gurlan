import 'dart:async';

import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';

/// Oddiy lat/lng + accuracy tuzilmasi — Position'ni butunlay UI'ga olib
/// chiqmаслик учун.
class LocationCoords {
  const LocationCoords({
    required this.lat,
    required this.lng,
    this.accuracy,
    this.fromLastKnown = false,
  });

  final double lat;
  final double lng;

  /// GPS аниқлиги (метрда). `null` бўлса — аниқланмаган.
  final double? accuracy;

  /// `getLastKnownPosition` дан олинган (тез, лекин эски бўлиши мумкин).
  final bool fromLastKnown;

  bool get isLowAccuracy => accuracy != null && accuracy! > 100;
}

/// GPS orqali joriy manzilni o'qish uchun yagona joy.
class LocationService {
  const LocationService();

  /// Joriy GPS: oxirgi nuqta → medium → high (tez UX — profil va boshqalar).
  Future<LocationCoords> getCurrentCoords({
    Duration mediumTimeout = const Duration(seconds: 5),
    Duration highTimeout = const Duration(seconds: 10),
  }) async {
    await _ensurePermission();

    final enabled = await Geolocator.isLocationServiceEnabled();
    if (!enabled) {
      throw const LocationException(LocationErrorKind.serviceDisabled);
    }

    final last = await Geolocator.getLastKnownPosition();
    if (last != null && _isValidPosition(last)) {
      return _fromPosition(last, fromLastKnown: true);
    }

    return _readFreshPosition(
      mediumTimeout: mediumTimeout,
      highTimeout: highTimeout,
    );
  }

  /// Жойлашув РУХСАТИ АЛЛАҚАЧОН берилган бўлса координата, акс ҳолда `null`
  /// — диалог очилмайди (бош саҳифа блоклари, «яқиндагилар» тартиби: геo
  /// 4-босқич). Аввал охирги нуқта (тез), йўқ бўлса medium [timeout] билан.
  Future<LocationCoords?> getCoordsIfAllowed({
    Duration timeout = const Duration(seconds: 6),
  }) async {
    try {
      final perm = await Geolocator.checkPermission();
      if (perm != LocationPermission.always &&
          perm != LocationPermission.whileInUse) {
        return null;
      }
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      final last = await Geolocator.getLastKnownPosition();
      if (last != null && _isValidPosition(last)) {
        return _fromPosition(last, fromLastKnown: true);
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: timeout,
        ),
      );
      return _isValidPosition(pos) ? _fromPosition(pos) : null;
    } catch (_) {
      return null;
    }
  }

  /// «Охирги маълум нуқта»нинг энг катта ёши — фақат КЎРСАТИШ учун (тезлик аудити 2-тўлқин, эга
  /// 2026-12-15; қиймат PROPOSED — эга ўзгартириши мумкин). Нарх ва чақирув барибир [getFreshCoords] билан.
  static const recentLastKnownMaxAge = Duration(minutes: 2);

  /// [timestamp] [now] га нисбатан [maxAge] дан янги (келажакдаги вақт ҳам — соат фарқи — янги ҳисобланади).
  static bool isRecentFix(
    DateTime? timestamp, {
    required DateTime now,
    Duration maxAge = recentLastKnownMaxAge,
  }) {
    if (timestamp == null) return false;
    return now.difference(timestamp) <= maxAge;
  }

  /// Яқинда олинган охирги нуқта ([maxAge] ичида) — дарров кўрсатиш учун; рухсат СЎРАМАЙДИ (рухсат
  /// йўқ, GPS ўчиқ, нуқта эски ёки хато — `null`). Аниқлаш фонда [getFreshCoords] билан давом этади.
  Future<LocationCoords?> getRecentLastKnown({
    Duration maxAge = recentLastKnownMaxAge,
  }) async {
    try {
      final perm = await Geolocator.checkPermission();
      if (perm != LocationPermission.always &&
          perm != LocationPermission.whileInUse) {
        return null;
      }
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      final last = await Geolocator.getLastKnownPosition();
      if (last == null || !_isValidPosition(last)) return null;
      if (!isRecentFix(last.timestamp, now: DateTime.now(), maxAge: maxAge)) {
        return null;
      }
      return _fromPosition(last, fromLastKnown: true);
    } catch (_) {
      return null;
    }
  }

  /// Mahalliy taksi: faqat yangi GPS (cache/lastKnown ishlatilmaydi).
  Future<LocationCoords> getFreshCoords({
    Duration mediumTimeout = const Duration(seconds: 5),
    Duration highTimeout = const Duration(seconds: 12),
  }) async {
    await _ensurePermission();

    final enabled = await Geolocator.isLocationServiceEnabled();
    if (!enabled) {
      throw const LocationException(LocationErrorKind.serviceDisabled);
    }

    return _readFreshPosition(
      mediumTimeout: mediumTimeout,
      highTimeout: highTimeout,
    );
  }

  Future<LocationCoords> _readFreshPosition({
    required Duration mediumTimeout,
    required Duration highTimeout,
  }) async {
    try {
      final medium = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: mediumTimeout,
        ),
      );
      if (_isValidPosition(medium)) {
        return _fromPosition(medium);
      }
    } on TimeoutException {
      // high ga o'tamiz
    } catch (_) {
      // high ga o'tamiz
    }

    try {
      final high = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: highTimeout,
        ),
      );
      if (_isValidPosition(high)) {
        return _fromPosition(high);
      }
    } on TimeoutException {
      throw const LocationException(LocationErrorKind.timeout);
    } catch (_) {
      throw const LocationException(LocationErrorKind.lookupFailed);
    }

    throw const LocationException(LocationErrorKind.lookupFailed);
  }

  /// Ikki nuqta orasidagi masofa (km).
  static double distanceKm(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    return Geolocator.distanceBetween(lat1, lng1, lat2, lng2) / 1000;
  }

  Future<void> _ensurePermission() async {
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      throw const LocationException(LocationErrorKind.permissionDenied);
    }
  }

  /// Joriy manzil matni (GPS + reverse geocoding ketma-ket).
  Future<String> getCurrentAddress({
    Duration gpsMediumTimeout = const Duration(seconds: 5),
    Duration gpsHighTimeout = const Duration(seconds: 10),
    Duration geocodeTimeout = const Duration(seconds: 5),
  }) async {
    final coords = await getCurrentCoords(
      mediumTimeout: gpsMediumTimeout,
      highTimeout: gpsHighTimeout,
    );
    final text = await addressFromCoords(
      coords.lat,
      coords.lng,
      timeout: geocodeTimeout,
      fallbackToCoords: true,
    );
    return text ??
        '${coords.lat.toStringAsFixed(4)}, ${coords.lng.toStringAsFixed(4)}';
  }

  /// Reverse geocoding — ko'cha nomi (координата матни эмас).
  ///
  /// [fallbackToCoords] `false` бўлса, муваффақиятсизда `null` (onboarding/profil).
  Future<String?> addressFromCoords(
    double lat,
    double lng, {
    Duration timeout = const Duration(seconds: 5),
    bool fallbackToCoords = false,
  }) async {
    try {
      final marks = await placemarkFromCoordinates(lat, lng).timeout(timeout);
      if (marks.isNotEmpty) {
        final p = marks.first;
        final parts = <String>[
          p.street ?? '',
          p.subLocality ?? '',
          p.locality ?? '',
        ].where((s) => s.trim().isNotEmpty).toList();
        if (parts.isNotEmpty) {
          final joined = parts.join(', ');
          if (!_looksLikeCoordinates(joined)) return joined;
        }
      }
      return fallbackToCoords
          ? '${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)}'
          : null;
    } on TimeoutException {
      return null;
    } catch (_) {
      return fallbackToCoords
          ? '${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)}'
          : null;
    }
  }

  /// Матнli manzildan taxminiy GPS.
  ///
  /// [regionBias] `gurlan` — legacy marshrut/kuryer; `uzbekistan` — mahalliy taksi;
  /// `none` — faqat [address].
  Future<LocationCoords?> coordsFromAddress(
    String address, {
    String regionBias = 'gurlan',
  }) async {
    final raw = address.trim();
    if (raw.isEmpty) return null;
    if (_looksLikeCoordinates(raw)) {
      final parts = raw.split(',');
      if (parts.length >= 2) {
        final lat = double.tryParse(parts[0].trim());
        final lng = double.tryParse(parts[1].trim());
        if (lat != null && lng != null) {
          return LocationCoords(lat: lat, lng: lng);
        }
      }
    }
    final query = switch (regionBias) {
      'none' => raw,
      'uzbekistan' => '$raw, Uzbekistan',
      _ => raw.toLowerCase().contains('gurlan') || raw.contains('Гурлан')
          ? raw
          : '$raw, Gurlan, Xorazm, Uzbekistan',
    };
    try {
      final marks = await locationFromAddress(query);
      if (marks.isEmpty) return null;
      final first = marks.first;
      return LocationCoords(lat: first.latitude, lng: first.longitude);
    } catch (_) {
      return null;
    }
  }

  static bool _isValidPosition(Position pos) {
    if (pos.latitude.abs() < 1e-6 && pos.longitude.abs() < 1e-6) {
      return false;
    }
    return pos.latitude >= -90 &&
        pos.latitude <= 90 &&
        pos.longitude >= -180 &&
        pos.longitude <= 180;
  }

  static LocationCoords _fromPosition(
    Position pos, {
    bool fromLastKnown = false,
  }) {
    return LocationCoords(
      lat: pos.latitude,
      lng: pos.longitude,
      accuracy: pos.accuracy,
      fromLastKnown: fromLastKnown,
    );
  }

  static bool _looksLikeCoordinates(String text) {
    final t = text.trim();
    return RegExp(r'^-?\d+\.?\d*\s*,\s*-?\d+\.?\d*$').hasMatch(t);
  }
}

enum LocationErrorKind {
  permissionDenied,
  serviceDisabled,
  timeout,
  lookupFailed,
}

class LocationException implements Exception {
  const LocationException(this.kind);
  final LocationErrorKind kind;

  /// l10n KALITI (matn emas): ekranda `context.trMsg(...)` / `context.tr(...)`.
  static String userMessage(LocationErrorKind kind) {
    return switch (kind) {
      LocationErrorKind.permissionDenied => 'loc_err_permission_denied',
      LocationErrorKind.serviceDisabled => 'loc_err_service_disabled',
      LocationErrorKind.timeout => 'loc_err_timeout',
      LocationErrorKind.lookupFailed => 'loc_err_lookup_failed',
    };
  }
}
