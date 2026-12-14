// Тезлик аудити 2-тўлқин (эга 2026-12-15), 7-банд — маҳаллий такси GPS: очилишда янги GPS кутиларди (17 с
// гача), охирги маълум нуқта ишлатилмасди, «Ҳайдовчи қидириш» GPS'ни ЯНА кутарди. Энди: охирги нуқта (яқинда
// олинган бўлса) дарров КЎРСАТИЛАДИ, янги GPS фонда; қидирув шу янги ўлчовни қайта ишлатади. Чақирув учун
// ЯНГИ GPS талаби сақланган — охирги маълум нуқта pickup бўлмайди.

import 'dart:async';

import 'package:ava_gurlan/features/local_taxi/passenger/controllers/local_taxi_controller.dart';
import 'package:ava_gurlan/services/location_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _Loc extends Fake implements LocationService {
  int freshCalls = 0;
  Completer<LocationCoords> pending = Completer<LocationCoords>();
  LocationCoords? recent;
  final previewGeocode = Completer<void>();

  @override
  Future<LocationCoords> getFreshCoords({
    Duration mediumTimeout = const Duration(seconds: 5),
    Duration highTimeout = const Duration(seconds: 12),
  }) {
    freshCalls++;
    pending = Completer<LocationCoords>();
    return pending.future;
  }

  @override
  Future<LocationCoords?> getRecentLastKnown({
    Duration maxAge = LocationService.recentLastKnownMaxAge,
  }) async =>
      recent;

  @override
  Future<String?> addressFromCoords(
    double lat,
    double lng, {
    Duration timeout = const Duration(seconds: 5),
    bool fallbackToCoords = false,
  }) async =>
      'manzil $lat';
}

const _last = LocationCoords(lat: 41.1, lng: 60.1, fromLastKnown: true);
const _fresh = LocationCoords(lat: 41.2, lng: 60.2, accuracy: 8);

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  group('LocationService.isRecentFix', () {
    final now = DateTime.utc(2026, 12, 15, 10);
    test('чегара ичида — янги; ташқарида ва null — эски', () {
      expect(LocationService.isRecentFix(now.subtract(const Duration(seconds: 119)), now: now), isTrue);
      expect(LocationService.isRecentFix(now.subtract(const Duration(minutes: 2)), now: now), isTrue);
      expect(LocationService.isRecentFix(now.subtract(const Duration(minutes: 2, seconds: 1)), now: now), isFalse);
      expect(LocationService.isRecentFix(null, now: now), isFalse);
      expect(
        LocationService.isRecentFix(now.subtract(const Duration(minutes: 5)), now: now, maxAge: const Duration(minutes: 10)),
        isTrue,
      );
    });
  });

  group('LocalTaxiController — бир оқимда бир янги GPS', () {
    test('охирги нуқта дарров кўрсатилади, pickup эса фақат янги GPS дан', () async {
      final loc = _Loc()..recent = _last;
      final c = LocalTaxiController(locationService: loc);
      final previews = <String>[];

      final result = c.getCurrentAddress(onPreview: previews.add);
      await _flush();
      await _flush();
      expect(previews, ['manzil 41.1'], reason: 'янги GPS ҳали йўқ — охирги нуқта манзили кўринади');
      expect(c.pickupLat, isNull, reason: 'охирги маълум нуқта pickup бўлмайди');
      expect(c.isGpsLoading, isTrue);

      loc.pending.complete(_fresh);
      expect(await result, 'manzil 41.2');
      expect(c.pickupLat, 41.2);
      expect(c.pickupLng, 60.2);
      expect(c.isGpsLoading, isFalse);
      expect(loc.freshCalls, 1);
    });

    test('янги GPS олдин келса — эски нуқта кўрсатилмайди', () async {
      final loc = _Loc()..recent = _last;
      final c = LocalTaxiController(locationService: loc);
      final previews = <String>[];
      final result = c.getCurrentAddress(onPreview: previews.add);
      loc.pending.complete(_fresh);
      expect(await result, 'manzil 41.2');
      await _flush();
      expect(previews, isEmpty);
    });

    test('қидирув очилишдаги ўлчовни кутади/қайта ишлатади — GPS иккинчи марта сўралмайди', () async {
      final loc = _Loc();
      final c = LocalTaxiController(locationService: loc);
      final open = c.getCurrentAddress(onPreview: (_) {});
      final search = c.freshCoordsForFlow(); // GPS ҳали келмаган — шу сўровни кутади
      expect(loc.freshCalls, 1);
      loc.pending.complete(_fresh);
      expect(await search, same(_fresh));
      await open;
      final again = await c.freshCoordsForFlow();
      expect(again, same(_fresh));
      expect(loc.freshCalls, 1, reason: 'аввал «Ҳайдовчи қидириш» GPS\'ни яна кутарди');
    });

    test('ўлчов эскирса ёки GPS тугмаси босилса — янги ўлчов', () async {
      var now = DateTime(2026, 12, 15, 10);
      final loc = _Loc();
      final c = LocalTaxiController(locationService: loc, clock: () => now);
      final first = c.freshCoordsForFlow();
      loc.pending.complete(_fresh);
      await first;

      now = now.add(LocalTaxiController.freshFixReuseWindow + const Duration(seconds: 1));
      final stale = c.freshCoordsForFlow();
      expect(loc.freshCalls, 2, reason: 'чақирув учун эски ўлчов ишлатилмайди');
      loc.pending.complete(_fresh);
      await stale;

      final forced = c.freshCoordsForFlow(force: true);
      expect(loc.freshCalls, 3);
      loc.pending.complete(_fresh);
      await forced;
    });

    test('GPS хатоси сақланмайди — кейинги уриниш яна сўрайди', () async {
      final loc = _Loc();
      final c = LocalTaxiController(locationService: loc);
      final addr = c.getCurrentAddress();
      loc.pending.completeError(const LocationException(LocationErrorKind.timeout));
      expect(await addr, isNull);
      expect(c.errorMessage, 'gps_timeout_msg');

      final retry = c.freshCoordsForFlow();
      expect(loc.freshCalls, 2);
      loc.pending.complete(_fresh);
      expect(await retry, same(_fresh));
    });
  });
}
