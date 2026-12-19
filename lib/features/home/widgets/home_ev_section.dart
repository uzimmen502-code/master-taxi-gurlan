import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../models/ev_charging_station.dart';
import '../../../repositories/ev_station_repository.dart';
import '../../../services/geo_math_service.dart';
import '../../../services/location_service.dart';
import 'ava_chip.dart';
import 'ava_section.dart';
import 'home_lazy.dart';

/// Бош саҳифадаги ЖОНСИЗ харита расмининг манзили.
///
/// Тавсиф талаби: «Асосий экранда хаританинг статик расми туради. Жонли
/// харита фақат босилганда очилади». Жонли `GoogleMap` виджети оғир —
/// у бош саҳифада доим турса, хотира ва батареяни беҳуда ейди.
///
/// Расм Google'дан ТЎҒРИДАН-ТЎҒРИ олинмайди, балки `evStaticMap` Cloud
/// Function орқали келади. Сабаби: Maps Static API — веб-хизмат, унга
/// Android'га чекланган калит ярамайди, чекловсиз калитни эса APK ичига
/// солиб бўлмайди (уни ажратиб олиб, ҳисобимизга сўров юбориш мумкин).
/// Шунинг учун калит фақат серверда — `functions/.env`да.
String staticMapUrl({
  required double lat,
  required double lng,
  required int width,
  required int height,
  int zoom = 12,
  List<EvChargingStation> markers = const [],
}) {
  final params = <String>[
    'lat=$lat',
    'lng=$lng',
    'zoom=$zoom',
    'w=$width',
    'h=$height',
  ];
  // Маркерлар — кўпи билан 10 та (сервер ҳам шунча қабул қилади).
  final pts = markers.take(10).map((s) => '${s.latitude},${s.longitude}');
  if (pts.isNotEmpty) {
    params.add('markers=${Uri.encodeQueryComponent(pts.join('|'))}');
  }
  return '$kEvStaticMapEndpoint?${params.join('&')}';
}

/// Бош саҳифа блоки нимани кўрсатади (геo 4-босқич, «яқиндагилар»).
///
/// Координата бор: марказ — фойдаланувчи, маркерлар — энг яқин 10 та,
/// саноқ — [radiusKm] ичидагилар (ичида бўлмаса — марказ энг яқин станция,
/// саноқ бутун рўйхат). Координата йўқ — аввалги ҳолат (биринчи станция,
/// бутун рўйхат). Жонли харита ўзгармайди — эга қарори 2026-09-22: барча
/// нуқталар кўринади.
class EvHomeView {
  const EvHomeView({
    required this.centerLat,
    required this.centerLng,
    required this.markers,
    required this.counted,
    required this.nearby,
  });

  final double centerLat;
  final double centerLng;
  final List<EvChargingStation> markers;
  final List<EvChargingStation> counted;

  /// Саноқ [radiusKm] ичидагилар бўйича.
  final bool nearby;

  static const radiusKm = 20.0;

  static EvHomeView? of(
    List<EvChargingStation> all, {
    double? lat,
    double? lng,
  }) {
    if (all.isEmpty) return null;
    if (lat == null || lng == null) {
      return EvHomeView(
        centerLat: all.first.latitude,
        centerLng: all.first.longitude,
        markers: all,
        counted: all,
        nearby: false,
      );
    }
    final rows = [
      for (final s in all)
        (s, const GeoMathService().haversineKm(lat, lng, s.latitude, s.longitude)),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    final sorted = [for (final r in rows) r.$1];
    final inRadius = [for (final r in rows) if (r.$2 <= radiusKm) r.$1];
    if (inRadius.isEmpty) {
      return EvHomeView(
        centerLat: sorted.first.latitude,
        centerLng: sorted.first.longitude,
        markers: sorted,
        counted: all,
        nearby: false,
      );
    }
    return EvHomeView(
      centerLat: lat,
      centerLng: lng,
      markers: inRadius,
      counted: inRadius,
      nearby: true,
    );
  }
}

/// Расм марказини ДАҒАЛЛАШТИРИШ (эга 2026-12-06): серверга фойдаланувчининг аниқ GPS'и эмас,
/// 0.01° (≈1 км) тўрга туширилган нуқта кетади. Зум 12 да силжиш сезилмайди; бир ҳудуддаги
/// ҳавола бир хил бўлгани учун қурилма кеши (CachedNetworkImage) ҳам кўпроқ ишлайди.
double coarseMapCoord(double v) => (v * 100).roundToDouble() / 100;

/// `evStaticMap` Cloud Function (us-central1).
const kEvStaticMapEndpoint =
    'https://us-central1-master-taxi-gurlan.cloudfunctions.net/evStaticMap';

/// Расм сўровига қўшиладиган сарлавҳа — функция Firebase ID токенини
/// талаб қилади (фақат илова фойдаланувчилари).
Future<Map<String, String>> evStaticMapHeaders() async {
  try {
    final token = await FirebaseAuth.instance.currentUser?.getIdToken();
    if (token == null || token.isEmpty) return const {};
    return {'Authorization': 'Bearer $token'};
  } catch (_) {
    return const {};
  }
}

/// 10-бўлим: EV зарядлаш станциялари.
///
/// Эга 2026-12-06 (харажат): бутун мамлакат станцияларининг РЕАЛ ВАҚТ listener'и
/// (`watchAllActive`) олиб ташланди — у ҳар очилишда ≈456 ҳужжат ўқир ва ҳар бандлик ўзгаришини
/// барча очиқ бош саҳифаларга тарқатарди. Энди фойдаланувчи атрофидаги станциялар БИР МАРТА
/// ўқилади ([EvStationRepository.fetchNearby], geohash4 катаклар, [EvHomeView.radiusKm]).
/// Координата йўқ ёки атрофда станция йўқ — плейсхолдер (хато эмас), босилса жонли харита.
/// Туман бўйича серверда тайёрланадиган EV расми ҲОЗИРЧА ЙЎҚ: станцияларда туман майдони йўқ
/// (UNKNOWN, functions/district_static_maps.js). Жонли харита экрани ўзгармади (эга 2026-09-22).
class HomeEvSection extends StatefulWidget {
  const HomeEvSection({
    super.key,
    required this.onOpenMap,
    this.userLat,
    this.userLng,
    this.locate,
    this.repository,
    this.mapHeaders,
  });

  /// Босилганда ЖОНЛИ харита экрани очилади.
  final VoidCallback onOpenMap;

  /// Профил манзили (захира); GPS рухсати бўлса GPS устун.
  final double? userLat;
  final double? userLng;

  /// Стандарт — рухсат сўрамайдиган [LocationService.getCoordsIfAllowed].
  final Future<LocationCoords?> Function()? locate;

  /// Тест учун; берилмаса — [EvStationRepository].
  final EvStationRepository? repository;

  /// Тест учун; берилмаса — [evStaticMapHeaders] (Firebase ID токени).
  final Future<Map<String, String>> Function()? mapHeaders;

  @override
  State<HomeEvSection> createState() => _HomeEvSectionState();
}

class _HomeEvSectionState extends State<HomeEvSection> with HomeLazyStartMixin<HomeEvSection> {
  late final EvStationRepository _repo =
      widget.repository ?? EvStationRepository();

  AvaSectionStatus _status = AvaSectionStatus.loading;
  List<EvChargingStation> _items = const [];

  /// `null` — токен ҳали олинмаган; расм фақат шундан кейин сўралади.
  Map<String, String>? _mapHeaders;

  /// Ўқиш қилинган нуқта (GPS ёки профил); `null` — координата йўқ.
  ({double lat, double lng})? _coords;

  /// Ўқиш ва харита токени — бўлим кўринишга яқинлашганда (эга 2026-12-19, [HomeLazyStartMixin]).
  @override
  void onHomeNear() {
    _load();
    _loadMapHeaders();
  }

  Future<void> _loadMapHeaders() async {
    final h = await (widget.mapHeaders ?? evStaticMapHeaders)();
    if (mounted) setState(() => _mapHeaders = h);
  }

  /// GPS (рухсат сўралмайди) ёки профил манзили → атрофдаги станциялар БИР МАРТА.
  Future<void> _load() async {
    if (mounted) setState(() => _status = AvaSectionStatus.loading);
    final locate = widget.locate ?? const LocationService().getCoordsIfAllowed;
    LocationCoords? gps;
    try {
      gps = await locate();
    } catch (_) {
      gps = null;
    }
    if (!mounted) return;
    final lat = gps?.lat ?? widget.userLat;
    final lng = gps?.lng ?? widget.userLng;
    if (lat == null || lng == null) {
      setState(() {
        _coords = null;
        _items = const [];
        _status = AvaSectionStatus.ready;
      });
      return;
    }
    try {
      final list = await _repo.fetchNearby(
          lat: lat, lng: lng, radiusKm: EvHomeView.radiusKm);
      if (!mounted) return;
      setState(() {
        _coords = (lat: lat, lng: lng);
        _items = list;
        _status = AvaSectionStatus.ready;
      });
    } catch (e) {
      // Меҳмон (анонимный) фойдаланувчида `permission-denied` —
      // станциялар фақат телефон тасдиқлангандан кейин кўринади.
      debugPrint('[HomeEv] $e');
      if (mounted) setState(() => _status = AvaSectionStatus.error);
    }
  }

  ({int free, int busy, int unknown}) _countsOf(List<EvChargingStation> list) {
    var free = 0;
    var busy = 0;
    var unknown = 0;
    for (final s in list) {
      switch (s.occupancyState) {
        case 'free':
          free++;
        case 'busy':
          busy++;
        default:
          unknown++;
      }
    }
    return (free: free, busy: busy, unknown: unknown);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final view = EvHomeView.of(_items, lat: _coords?.lat, lng: _coords?.lng);
    final counts = _countsOf(view?.counted ?? const []);

    return AvaSection(
      moduleId: 'ev_charging',
      title: context.tr('home_module_ev_charging'),
      status: _status,
      onSeeAll: widget.onOpenMap,
      onRetry: _load,
      skeletonRows: 1,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: widget.onOpenMap,
            borderRadius: BorderRadius.circular(AvaRadius.card),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AvaRadius.card),
              child: SizedBox(
                height: 140,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: c.surface2),
                    if (view == null)
                      Center(
                        key: const ValueKey('home_ev_map_placeholder'),
                        child: Icon(Icons.map_outlined,
                            color: c.ink3, size: 28),
                      ),
                    if (view != null && _mapHeaders != null)
                      CachedNetworkImage(
                        imageUrl: staticMapUrl(
                          // Аниқ GPS эмас — дағаллаштирилган марказ.
                          lat: coarseMapCoord(view.centerLat),
                          lng: coarseMapCoord(view.centerLng),
                          width: 400,
                          height: 140,
                          markers: view.markers,
                        ),
                        httpHeaders: _mapHeaders,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) => Center(
                          child: Icon(Icons.map_outlined,
                              color: c.ink3, size: 28),
                        ),
                      ),
                    // «Босилса жонли харита очилади» белгиси.
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: c.surface,
                          borderRadius:
                              BorderRadius.circular(AvaRadius.chip),
                          border: Border.all(color: c.line),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.open_in_full_rounded,
                                  size: 12, color: c.brand),
                              const SizedBox(width: 4),
                              Text(
                                context.tr('home_ev_open_map'),
                                style:
                                    AvaText.caption.copyWith(color: c.brand),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: AvaSpace.gap),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              // Саноқ яқиндагилар бўйича эканини айтамиз (бутун республика
              // эмас).
              if (view != null && view.nearby)
                AvaChip(
                  key: const ValueKey('home_ev_nearby'),
                  label: context.tr('home_ev_nearby_radius').replaceAll(
                      '{n}', EvHomeView.radiusKm.round().toString()),
                ),
              // Координата бор, лекин атрофда станция йўқ — бутун мамлакат
              // ўқилмайди; жонли харитада ҳаммаси кўринади.
              if (view == null && _coords != null)
                AvaChip(
                  key: const ValueKey('home_ev_none_nearby'),
                  label: context.tr('home_ev_none_nearby').replaceAll(
                      '{n}', EvHomeView.radiusKm.round().toString()),
                ),
              if (counts.free > 0)
                AvaChip(
                  label: '${context.tr('home_ev_free')}: ${counts.free}',
                  tone: AvaChipTone.ok,
                ),
              if (counts.busy > 0)
                AvaChip(
                  label: '${context.tr('home_ev_busy')}: ${counts.busy}',
                  tone: AvaChipTone.warn,
                ),
              if (counts.unknown > 0)
                AvaChip(
                  label:
                      '${context.tr('home_ev_unknown')}: ${counts.unknown}',
                ),
            ],
          ),
        ],
      ),
    );
  }
}
