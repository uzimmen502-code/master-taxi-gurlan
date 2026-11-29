// AVA LOGISTICS — «Қаердан → қаерга» харита кўриниши (эга 2026-11-29).
//
// «Жўнатувчи ўзининг ҳам жойлашув нуқтасини қўйса, тизим курьерга олдиндан жўнатма
// қаердан ва қаергача эканлигини кўрсатиб турсин». Шу виджет учта жойда:
//   - курьер (LEG амаллари) — сервер `contactUnlocked.route` берганда, олишдан ОЛДИН;
//   - қабул қилувчи («Менга келаётган посилкалар») — етказиш нуқтаси + курьернинг жонли нуқтаси;
//   - жўнатувчи буюртма экрани — ўз нуқталари.
// Жонсиз (lite) GoogleMap — мавжуд намуна (`home_business_section.dart`); тестда
// [mapBuilder] алмаштирилади. Ҳар нуқта учун «Харитада очиш» — мавжуд `openMapsNavigation`.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/map_launcher.dart';

enum RoutePointKind { from, to, courier }

class RoutePreviewPoint {
  const RoutePreviewPoint(this.kind, this.lat, this.lng);

  final RoutePointKind kind;
  final double lat;
  final double lng;
}

typedef RouteMapBuilder = Widget Function(BuildContext context, List<RoutePreviewPoint> points);
typedef RoutePointOpener = Future<bool> Function(double lat, double lng);

Future<bool> _defaultOpener(double lat, double lng) => openMapsNavigation(lat: lat, lng: lng);

/// Нуқталар оралиғига мос тахминий zoom (lite харита камерани мослаштирмайди).
double routePreviewZoom(List<RoutePreviewPoint> pts) {
  if (pts.length < 2) return 15;
  var minLat = pts.first.lat, maxLat = pts.first.lat, minLng = pts.first.lng, maxLng = pts.first.lng;
  for (final p in pts) {
    minLat = math.min(minLat, p.lat);
    maxLat = math.max(maxLat, p.lat);
    minLng = math.min(minLng, p.lng);
    maxLng = math.max(maxLng, p.lng);
  }
  final span = math.max(maxLat - minLat, maxLng - minLng);
  if (span <= 0) return 15;
  // ~360° → 1; ҳар икки баравар кичрайганда +1; чеккада бўш жой учун −1.
  final z = (math.log(360 / span) / math.ln2) - 1;
  return z.clamp(3, 16).toDouble();
}

class ParcelRoutePreview extends StatelessWidget {
  const ParcelRoutePreview({
    super.key,
    this.from,
    this.to,
    this.courier,
    this.fromLabelKey = 'logistics_route_from',
    this.toLabelKey = 'logistics_route_to',
    this.mapBuilder,
    this.opener,
    this.showMap = true,
  });

  final RoutePreviewPoint? from;
  final RoutePreviewPoint? to;

  /// Қабул қилувчи кўринишида — курьернинг сўнгги нуқтаси.
  final RoutePreviewPoint? courier;
  final String fromLabelKey;
  final String toLabelKey;
  final RouteMapBuilder? mapBuilder;
  final RoutePointOpener? opener;
  final bool showMap;

  List<RoutePreviewPoint> get _points => [
        if (from != null) from!,
        if (to != null) to!,
        if (courier != null) courier!,
      ];

  static Color colorOf(RoutePointKind k) => switch (k) {
        RoutePointKind.from => const Color(0xFF16A34A),
        RoutePointKind.to => const Color(0xFFFFA500),
        RoutePointKind.courier => const Color(0xFF2563EB),
      };

  static double _hue(RoutePointKind k) => switch (k) {
        RoutePointKind.from => BitmapDescriptor.hueGreen,
        RoutePointKind.to => BitmapDescriptor.hueOrange,
        RoutePointKind.courier => BitmapDescriptor.hueAzure,
      };

  Widget _map(BuildContext context, List<RoutePreviewPoint> pts) {
    final custom = mapBuilder;
    if (custom != null) return custom(context, pts);
    final lat = pts.map((p) => p.lat).reduce((a, b) => a + b) / pts.length;
    final lng = pts.map((p) => p.lng).reduce((a, b) => a + b) / pts.length;
    final zoom = routePreviewZoom(pts);
    return GoogleMap(
      // Нуқталар ўзгарса — қайта яратилади: lite mode камерани анимация қилмайди.
      key: ValueKey(pts.map((p) => '${p.kind.name}:${p.lat},${p.lng}').join('|')),
      initialCameraPosition: CameraPosition(target: LatLng(lat, lng), zoom: zoom),
      liteModeEnabled: true,
      markers: {
        for (final p in pts)
          Marker(
            markerId: MarkerId(p.kind.name),
            position: LatLng(p.lat, p.lng),
            icon: BitmapDescriptor.defaultMarkerWithHue(_hue(p.kind)),
          ),
      },
      zoomControlsEnabled: false,
      mapToolbarEnabled: false,
      compassEnabled: false,
      myLocationButtonEnabled: false,
      rotateGesturesEnabled: false,
      scrollGesturesEnabled: false,
      tiltGesturesEnabled: false,
      zoomGesturesEnabled: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final pts = _points;
    if (pts.isEmpty) return const SizedBox.shrink();
    final open = opener ?? _defaultOpener;

    Widget row(RoutePreviewPoint p, String labelKey, String key) => Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            children: [
              Icon(Icons.location_on, size: 16, color: colorOf(p.kind)),
              const SizedBox(width: 6),
              Expanded(
                flex: 3,
                child: Text(
                  context.tr(labelKey),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.ink),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Flexible(
                child: TextButton.icon(
                  key: ValueKey(key),
                  onPressed: () async {
                    final ok = await open(p.lat, p.lng);
                    if (!ok && context.mounted) {
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        SnackBar(content: Text(context.tr('logistics_recipient_pin_open_failed'))),
                      );
                    }
                  },
                  style: TextButton.styleFrom(
                    foregroundColor: c.brand,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 32),
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.map_outlined, size: 16),
                  label: Text(
                    context.tr('logistics_recipient_pin_open'),
                    style: const TextStyle(fontSize: 12),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        );

    return Container(
      key: const ValueKey('parcel-route-preview'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showMap)
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(height: 150, child: _map(context, pts)),
            ),
          if (from != null) row(from!, fromLabelKey, 'route-open-from'),
          if (to != null) row(to!, toLabelKey, 'route-open-to'),
          if (courier != null) row(courier!, 'logistics_route_courier', 'route-open-courier'),
        ],
      ),
    );
  }
}
