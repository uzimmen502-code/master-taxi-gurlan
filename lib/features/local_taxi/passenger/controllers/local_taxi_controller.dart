import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../models/saved_place.dart';
import '../../../../services/location_service.dart';

/// Mahalliy taksi yo'lovchi entry-эkranining holatini boshqaradi:
///   - GPS orqali joriy manzilni aniqlash
///   - SharedPreferences'da saqlangan manzillar (`SavedPlace`)
///
/// `from`/`to` text fieldlarini ushbu controller kuzatmaydi — View o'z
/// `TextEditingController`lari bo'yicha ish olib boradi va qidiruv tugmasi
/// bosilganda qiymatlarni bevosita `SearchingScreen`-ga uzatadi.
class LocalTaxiController extends ChangeNotifier {
  LocalTaxiController({
    required LocationService locationService,
    DateTime Function()? clock,
  })  : _locationService = locationService,
        _clock = clock ?? DateTime.now;

  final LocationService _locationService;
  final DateTime Function() _clock;

  // ─── Бир оқимда бир GPS (тезлик аудити 2-тўлқин, эга 2026-12-15) ─────
  //
  // Аввал экран очилганда янги GPS кутиларди (17 с гача), «Ҳайдовчи қидириш» эса GPS'ни ЯНА кутарди.
  // Энди: очилишда аввал яқиндаги охирги нуқта кўрсатилади (фақат кўриниш), янги GPS фонда; қидирув шу
  // янги нуқтани қайта ишлатади ёки ҳали келаётганини кутади. Чақирув учун ЯНГИ GPS талаби (2026-07
  // сиёсати) сақланади — охирги маълум нуқта ҳеч қачон pickup бўлмайди.

  /// Шу оқимда олинган янги GPS қанча вақт қидирув учун яроқли (PROPOSED — эга ўзгартириши мумкин).
  static const freshFixReuseWindow = Duration(minutes: 2);

  LocationCoords? _freshFix;
  DateTime? _freshFixAt;
  Future<LocationCoords>? _freshInFlight;

  /// Янги GPS — бир вақтда фақат БИТТА сўров; натижа [freshFixReuseWindow] ичида қайта ишлатилади.
  /// [force] — фойдаланувчи GPS тугмасини ўзи босди: янги ўлчов.
  Future<LocationCoords> freshCoordsForFlow({bool force = false}) {
    final inFlight = _freshInFlight;
    if (inFlight != null) return inFlight;
    final fix = _freshFix;
    final at = _freshFixAt;
    if (!force &&
        fix != null &&
        at != null &&
        _clock().difference(at) <= freshFixReuseWindow) {
      return Future.value(fix);
    }
    final request = _locationService.getFreshCoords().then((c) {
      _freshFix = c;
      _freshFixAt = _clock();
      return c;
    });
    _freshInFlight = request;
    request.whenComplete(() {
      if (identical(_freshInFlight, request)) _freshInFlight = null;
    }).ignore();
    return request;
  }

  static const _savedPlacesKey = 'saved_places';
  static const _maxSavedPlaces = 6;

  bool isGpsLoading = false;
  String? infoMessage;
  String? errorMessage;
  List<SavedPlace> savedPlaces = const [];

  double? pickupLat;
  double? pickupLng;

  Future<void> init() async {
    await loadSavedPlaces();
  }

  // ─── GPS ───────────────────────────────────────────────────────────

  /// Joriy GPS manzilni matn + koordinata qaytaradi.
  ///
  /// [onPreview] берилса (экран очилиши): янги GPS кутилаётганда яқиндаги охирги нуқта манзили дарров
  /// шу орқали берилади — ФАҚАТ кўрсатиш учун, [pickupLat]/[pickupLng] ўзгармайди. [forceFresh] — GPS
  /// тугмаси: аввалги ўлчов қайта ишлатилмайди.
  Future<String?> getCurrentAddress({
    bool forceFresh = false,
    void Function(String address)? onPreview,
  }) async {
    isGpsLoading = true;
    notifyListeners();
    try {
      final fresh = freshCoordsForFlow(force: forceFresh);
      if (onPreview != null) unawaited(_previewLastKnown(fresh, onPreview));
      final coords = await fresh;
      pickupLat = coords.lat;
      pickupLng = coords.lng;
      final addr = await _locationService.addressFromCoords(
        coords.lat,
        coords.lng,
        fallbackToCoords: true,
      );
      infoMessage = 'gps_detected';
      return addr ??
          '${coords.lat.toStringAsFixed(4)}, ${coords.lng.toStringAsFixed(4)}';
    } on LocationException catch (e) {
      errorMessage = switch (e.kind) {
        LocationErrorKind.permissionDenied => 'gps_permission_denied_msg',
        LocationErrorKind.serviceDisabled => 'gps_service_disabled_msg',
        LocationErrorKind.timeout => 'gps_timeout_msg',
        LocationErrorKind.lookupFailed => 'gps_lookup_failed_msg',
      };
      return null;
    } catch (_) {
      errorMessage = 'gps_error';
      return null;
    } finally {
      isGpsLoading = false;
      notifyListeners();
    }
  }

  /// Яқиндаги охирги нуқта манзили — янги GPS ҳали келмаган бўлсагина [onPreview] га.
  Future<void> _previewLastKnown(
    Future<LocationCoords> fresh,
    void Function(String address) onPreview,
  ) async {
    var freshDone = false;
    fresh.then((_) => freshDone = true, onError: (Object _) => freshDone = true).ignore();
    final last = await _locationService.getRecentLastKnown();
    if (last == null || freshDone) return;
    final addr = await _locationService.addressFromCoords(
      last.lat,
      last.lng,
      fallbackToCoords: true,
    );
    if (freshDone) return;
    onPreview(addr ?? '${last.lat.toStringAsFixed(4)}, ${last.lng.toStringAsFixed(4)}');
  }

  void setPickupCoords({required double lat, required double lng}) {
    pickupLat = lat;
    pickupLng = lng;
    notifyListeners();
  }

  void clearPickupCoords() {
    pickupLat = null;
    pickupLng = null;
  }

  Future<void> loadSavedPlaces() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_savedPlacesKey);
    if (raw == null || raw.isEmpty) {
      savedPlaces = const [];
      notifyListeners();
      return;
    }
    try {
      final decoded = jsonDecode(raw) as List;
      savedPlaces = decoded
          .map((e) => SavedPlace.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(growable: false);
    } catch (_) {
      savedPlaces = const [];
    }
    notifyListeners();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _savedPlacesKey, jsonEncode(savedPlaces.map((p) => p.toJson()).toList()));
  }

  /// Yangi manzil qo'shish. Limit oshsa `false` va `errorMessage` saqlanadi.
  Future<bool> addSavedPlace(SavedPlace place) async {
    if (savedPlaces.length >= _maxSavedPlaces) {
      errorMessage = 'max_saved_places|$_maxSavedPlaces';
      notifyListeners();
      return false;
    }
    savedPlaces = [...savedPlaces, place];
    await _persist();
    infoMessage = 'place_saved|${place.name}';
    notifyListeners();
    return true;
  }

  Future<void> removeSavedPlaceByName(String name) async {
    final next = savedPlaces.where((p) => p.name != name).toList(growable: false);
    if (next.length == savedPlaces.length) return;
    savedPlaces = next;
    await _persist();
    infoMessage = 'place_deleted|$name';
    notifyListeners();
  }

  void clearMessages() {
    if (infoMessage == null && errorMessage == null) return;
    infoMessage = null;
    errorMessage = null;
    notifyListeners();
  }
}
