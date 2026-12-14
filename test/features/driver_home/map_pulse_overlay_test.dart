// Тезлик аудити 2-тўлқин (эга 2026-12-15), 6-банд — ҳайдовчи бош харитаси: пульс `GoogleMap` ичидаги
// `Circle` эди, `AnimatedBuilder` харитани ҳар анимация кадрида (~60/с) қайта қурарди. Энди пульс — харита
// устидаги алоҳида қатлам ([MapPulseOverlay]): анимация фақат шу қатламни қайта ЧИЗАДИ, ҳеч қайси виджетни
// (харитани ҳам) қайта ҚУРМАЙДИ. `GoogleMap` тестда платформа кўринишисиз қурилмайди — ўрнига ҳисоблагич
// виджет; ҳақиқий файл тузилиши эса манба тести билан қулфланган.

import 'dart:io';

import 'package:ava_gurlan/features/driver_home/widgets/map_pulse_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

class _MapStandIn extends StatelessWidget {
  const _MapStandIn(this.onBuild);
  final VoidCallback onBuild;

  @override
  Widget build(BuildContext context) {
    onBuild();
    return const ColoredBox(color: Color(0xFFEEEEEE));
  }
}

class _Host extends StatefulWidget {
  const _Host({required this.onMapBuild, required this.geometry});
  final VoidCallback onMapBuild;
  final ValueNotifier<MapPulseGeometry?> geometry;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> with SingleTickerProviderStateMixin {
  late final AnimationController pulse =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat(reverse: true);

  @override
  void dispose() {
    pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
        children: [
          _MapStandIn(widget.onMapBuild),
          Positioned.fill(
            child: MapPulseOverlay(pulse: pulse, geometry: widget.geometry, color: const Color(0xFFFFA500)),
          ),
        ],
      );
}

void main() {
  testWidgets('пульс кадрлари харитани қайта қурмайди, фақат қатлам қайта чизилади', (tester) async {
    var mapBuilds = 0;
    var overlayBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is MapPulseOverlay) overlayBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    final geometry = ValueNotifier<MapPulseGeometry?>(
      const MapPulseGeometry(center: Offset(200, 300), metersPerPixel: 1),
    );
    addTearDown(geometry.dispose);

    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: _Host(onMapBuild: () => mapBuilds++, geometry: geometry),
    ));
    final mapAfterOpen = mapBuilds;
    final overlayAfterOpen = overlayBuilds;
    final paint = tester.renderObject<RenderCustomPaint>(
      find.descendant(of: find.byType(MapPulseOverlay), matching: find.byType(CustomPaint)),
    );
    expect(paint.painter, isA<MapPulsePainter>());

    var pulsePaints = 0;
    debugOnProfilePaint = (ro) {
      if (identical(ro, paint)) pulsePaints++;
    };
    try {
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      // Камера ҳаракати — фақат геометрия.
      geometry.value = const MapPulseGeometry(center: Offset(220, 310), metersPerPixel: 2);
      await tester.pump();
    } finally {
      debugOnProfilePaint = null;
    }

    expect(pulsePaints, greaterThanOrEqualTo(55), reason: 'пульс ҳар кадрда қайта ЧИЗИЛАДИ');
    expect(mapBuilds, mapAfterOpen, reason: 'аввал GoogleMap ҳар кадрда (~60/с) қайта ҚУРИЛАРДИ');
    expect(overlayBuilds, overlayAfterOpen, reason: 'қатлам виджети ҳам қайта қурилмайди — фақат repaint');

    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('painter анимация ва геометрияни тинглайди; геометрия йўқ — чизмайди', () {
    final geometry = ValueNotifier<MapPulseGeometry?>(null);
    final painter = MapPulsePainter(
      pulse: const AlwaysStoppedAnimation(0.5),
      geometry: geometry,
      color: const Color(0xFFFFA500),
    );
    var repaints = 0;
    void onRepaint() => repaints++;
    painter.addListener(onRepaint);
    geometry.value = const MapPulseGeometry(center: Offset(1, 2), metersPerPixel: 3);
    expect(repaints, 1);
    painter.removeListener(onRepaint);
    geometry.dispose();
  });

  group('геометрия ҳисоби', () {
    test('metersPerLogicalPixel — экваторда zoom 0 ≈ 156 543 м, ҳар zoom — 2 баравар', () {
      expect(metersPerLogicalPixel(0, 0), closeTo(156543.03392, 1e-6));
      expect(metersPerLogicalPixel(0, 1), closeTo(156543.03392 / 2, 1e-6));
      // Хоразм кенглиги (~41.5°), zoom 14 — пульс 35 м ≈ 5 px, 85 м ≈ 12 px (аввалги Circle билан бир хил).
      final m = metersPerLogicalPixel(41.5, 14);
      expect(m, closeTo(7.16, 0.05));
    });

    test('Android — физик пиксел DPR га бўлинади; iOS/веб — ўзгармайди', () {
      expect(
        mapScreenCoordinateToLogical(600, 900, devicePixelRatio: 3, physicalPixels: true),
        const Offset(200, 300),
      );
      expect(
        mapScreenCoordinateToLogical(600, 900, devicePixelRatio: 3, physicalPixels: false),
        const Offset(600, 900),
      );
      expect(
        mapScreenCoordinateToLogical(600, 900, devicePixelRatio: 0, physicalPixels: true),
        const Offset(600, 900),
      );
    });
  });

  test('driver_unified_map_view: GoogleMap AnimatedBuilder ичида эмас, пульс Circle сифатида йўқ', () {
    final src = File('lib/features/driver_home/widgets/driver_unified_map_view.dart').readAsStringSync();
    expect(src.contains('AnimatedBuilder('), isFalse, reason: 'харита анимация кадрида қайта қурилмасин');
    expect(src.contains("CircleId('offer_pulse')"), isFalse);
    expect(src.contains('final t = _pulseController.value'), isFalse, reason: 'айланалар анимация қийматини ўқимайди');
    expect(src.contains('MapPulseOverlay('), isTrue);
    expect(src.contains('onCameraMove: _onCameraMove'), isTrue);
  });
}
