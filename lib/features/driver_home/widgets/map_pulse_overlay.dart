import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Харита устидаги пульс ҳалқаси учун экран геометрияси: марказ (мантиқий пиксел, харита виджетининг
/// чап-юқори бурчагидан) ва жорий zoom'да бир мантиқий пикселга тўғри келадиган метр.
@immutable
class MapPulseGeometry {
  const MapPulseGeometry({required this.center, required this.metersPerPixel});

  final Offset center;
  final double metersPerPixel;

  @override
  bool operator ==(Object other) =>
      other is MapPulseGeometry && other.center == center && other.metersPerPixel == metersPerPixel;

  @override
  int get hashCode => Object.hash(center, metersPerPixel);
}

/// Web Mercator: [zoom] да бир мантиқий пиксел (dp/pt) неча метр (Google Maps — 256 dp ли плиткалар).
double metersPerLogicalPixel(double latitude, double zoom) =>
    156543.03392 * math.cos(latitude * math.pi / 180).abs() / math.pow(2, zoom);

/// `GoogleMapController.getScreenCoordinate` Android'да ФИЗИК пикселда қайтаради (плагин ҳужжати: «screen
/// pixels, not display pixels»; `toScreenLocation`), iOS ва веб'да — мантиқий пикселда.
bool mapScreenCoordinatesArePhysical() => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Экран координатасини мантиқий пикселга ўтказиш ([physicalPixels] — [mapScreenCoordinatesArePhysical]).
Offset mapScreenCoordinateToLogical(
  int x,
  int y, {
  required double devicePixelRatio,
  required bool physicalPixels,
}) {
  final scale = physicalPixels && devicePixelRatio > 0 ? devicePixelRatio : 1.0;
  return Offset(x / scale, y / scale);
}

/// Ҳайдовчи харитасидаги «энг яқин буюртма» пульси — харита УСТИДАГИ алоҳида қатлам.
///
/// Тезлик аудити 2-тўлқин (эга 2026-12-15): аввал пульс `GoogleMap` ичидаги `Circle` эди ва харита ҳар
/// анимация кадрида (~60/с) `AnimatedBuilder` орқали қайта қуриларди (маркерлар, айланалар, платформа
/// канали). Энди фақат шу қатлам қайта чизилади ([CustomPainter] `repaint`) — на виджетлар, на харита
/// қайта қурилади. Кўриниш аввалгидек: радиус 35→85 м, тўлдириш шаффофлиги 0.1→0.2, чегара 0.45→0.8, 2 px.
class MapPulseOverlay extends StatelessWidget {
  const MapPulseOverlay({
    super.key,
    required this.pulse,
    required this.geometry,
    required this.color,
  });

  final Animation<double> pulse;

  /// `null` — пульс йўқ (буюртма йўқ ёки харита ҳали тайёр эмас).
  final ValueListenable<MapPulseGeometry?> geometry;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: MapPulsePainter(pulse: pulse, geometry: geometry, color: color),
        ),
      ),
    );
  }
}

class MapPulsePainter extends CustomPainter {
  MapPulsePainter({required this.pulse, required this.geometry, required this.color})
      : super(repaint: Listenable.merge([pulse, geometry]));

  final Animation<double> pulse;
  final ValueListenable<MapPulseGeometry?> geometry;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final g = geometry.value;
    if (g == null || g.metersPerPixel <= 0) return;
    final t = pulse.value;
    final radius = (35 + t * 50) / g.metersPerPixel;
    canvas.drawCircle(g.center, radius, Paint()..color = color.withValues(alpha: 0.1 + t * 0.1));
    canvas.drawCircle(
      g.center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color.withValues(alpha: 0.45 + t * 0.35),
    );
  }

  @override
  bool shouldRepaint(covariant MapPulsePainter oldDelegate) =>
      oldDelegate.pulse != pulse || oldDelegate.geometry != geometry || oldDelegate.color != color;
}
