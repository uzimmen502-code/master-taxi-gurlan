// Робот янги кўриниши (эга 2026-12-17, тасдиқланган макет): бош — ШАР, V шаклида иккита антенна, пуфакча 83 px.
// Тик ўқ атрофида айланишда силуэт доира бўлиб қолади, юз шар сиртида сурилади (x = R·sin θ, эни cos θ, ортда
// йўқолади), қулоқлар шар атрофида айланади (x = R·sin(θ ± 90°), тескари томонда — бош ортида), антенналар
// оралиғи cos θ.
import 'dart:math' as math;

import 'package:ava_gurlan/features/assistant/floating/ava_bubble_overlay.dart' show kAvaBubbleSize;
import 'package:ava_gurlan/features/assistant/floating/ava_robot.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _r = AvaRobotPainter.kHeadRadius;
const _cx = 100.0;

void main() {
  group('ўлчам', () {
    test('пуфакча 72 → 83 px (+15 %)', () {
      expect(kAvaBubbleSize, 83);
      expect(kAvaBubbleSize / 72, closeTo(1.15, 0.01));
    });
    test('шар пасти — аввалги дубулға пасти (176/200): ер сояси оралиғи ўзгармайди', () {
      expect(AvaRobotPainter.kHeadCenter.dy + _r, 176);
      expect(AvaRobotPainter.kHeadCenter.dx, _cx);
    });
  });

  group('avaRobotSphere: айланиш геометрияси', () {
    test('θ = 0 — юз марказда, тўлиқ эни; қулоқлар ёнларда (бош ортида); антенналар V', () {
      final g = avaRobotSphere(0);
      expect(g.facing, isTrue);
      expect(g.faceX, _cx);
      expect(g.faceScale, 1);
      expect(g.ears.map((e) => e.x), [closeTo(23, 1e-9), closeTo(177, 1e-9)]);
      expect(g.ears.every((e) => !e.front), isTrue, reason: 'тинч ҳолатда қулоқлар аввалгидек бош ортида');
      expect(g.antennaTipsX, [_cx - AvaRobotPainter.kAntennaSpread, _cx + AvaRobotPainter.kAntennaSpread]);
    });

    test('θ = 90° — юз шар четида (x = 100 + R), эни ≈ 0; бир қулоқ олдда (бош устида), бири ортда; антенналар устма-уст',
        () {
      final g = avaRobotSphere(math.pi / 2);
      expect(g.faceX, closeTo(_cx + _r, 1e-9));
      expect(g.faceScale, closeTo(0, 1e-9));
      expect(g.ears.where((e) => e.front).length, 1);
      for (final e in g.ears) {
        expect(e.x, closeTo(_cx, 1e-9));
      }
      expect(g.antennaTipsX[0], closeTo(g.antennaTipsX[1], 1e-9));
    });

    test('θ = 180° — орқаси: юз йўқ, орқа қопқоқ марказда; қулоқлар ёнларда', () {
      final g = avaRobotSphere(math.pi);
      expect(g.facing, isFalse);
      expect(g.backX, closeTo(_cx, 1e-9));
      expect(g.faceScale, closeTo(1, 1e-9));
      expect(g.ears.map((e) => e.x).toSet().map((x) => x.roundToDouble()), {177.0, 23.0});
    });

    test('ҳар қандай θ да: юз/орқа маркази шар ичида, эни 0…1, юз = cos θ ≥ 0', () {
      for (var i = 0; i <= 72; i++) {
        final th = 2 * math.pi * i / 72;
        final g = avaRobotSphere(th);
        expect(g.faceX, inInclusiveRange(_cx - _r - 1e-9, _cx + _r + 1e-9));
        expect(g.backX, closeTo(2 * _cx - g.faceX, 1e-9));
        expect(g.faceScale, inInclusiveRange(0, 1));
        expect(g.facing, math.cos(th) >= 0);
        expect((g.antennaTipsX[1] - g.antennaTipsX[0]).abs(),
            closeTo(2 * AvaRobotPainter.kAntennaSpread * math.cos(th).abs(), 1e-9));
        // Олд томондаги қулоқ — фақат биттаси (ёки ҳеч бири — ёнларда).
        expect(g.ears.where((e) => e.front).length, lessThanOrEqualTo(1));
      }
    });

    test('юз θ ошганда бир томонга силлиқ сурилади (сакраб эмас)', () {
      var prev = avaRobotSphere(0).faceX;
      for (var i = 1; i <= 18; i++) {
        final x = avaRobotSphere(math.pi / 2 * i / 18).faceX;
        expect(x, greaterThan(prev));
        expect(x - prev, lessThan(7));
        prev = x;
      }
    });
  });

  group('чизиш', () {
    Future<RenderObject> pumpRobot(WidgetTester t, {double yaw = 0, bool back = false}) async {
      await t.pumpWidget(MaterialApp(
        home: Center(child: AvaRobot(key: UniqueKey(), size: 200, yaw: yaw, back: back, animate: false)),
      ));
      return t.renderObject(find.descendant(of: find.byType(AvaRobot), matching: find.byType(CustomPaint)));
    }

    final visor = RRect.fromRectAndRadius(const Rect.fromLTWH(46, 70, 108, 84), const Radius.circular(36));
    final backPanel = RRect.fromRectAndRadius(const Rect.fromLTWH(58, 78, 84, 70), const Radius.circular(26));

    testWidgets('V антенналар: битта нуқтадан иккита чизиқ, учлари ±22; ёнидан — устма-уст', (t) async {
      expect(
        await pumpRobot(t),
        paints
          ..line(p1: AvaRobotPainter.kAntennaBase, p2: const Offset(78, 15))
          ..line(p1: AvaRobotPainter.kAntennaBase, p2: const Offset(122, 15)),
      );
      final side = await pumpRobot(t, yaw: math.pi / 2);
      expect(
        side,
        paints
          ..line(p1: AvaRobotPainter.kAntennaBase, p2: const Offset(100, 15))
          ..line(p1: AvaRobotPainter.kAntennaBase, p2: const Offset(100, 15)),
      );
    });

    /// Чизилган ҳамма юмалоқ тўртбурчаклар (локал координаталарда).
    Future<Set<RRect>> rrects(WidgetTester t, {double yaw = 0, bool back = false}) async {
      final ro = await pumpRobot(t, yaw: yaw, back: back);
      final out = <RRect>{};
      expect(
        ro,
        paints
          ..everything((m, args) {
            if (m == #drawRRect) out.add(args.first as RRect);
            return true;
          }),
      );
      return out;
    }

    testWidgets('олдда — юз экрани чизилади; орқада — юз йўқ, орқа қопқоқ; back = θ + π', (t) async {
      final front = await rrects(t);
      expect(front, contains(visor));
      expect(front, isNot(contains(backPanel)));
      final away = await rrects(t, yaw: math.pi);
      expect(away, isNot(contains(visor)));
      expect(away, contains(backPanel));
      expect(await rrects(t, back: true), contains(backPanel));
      expect(await rrects(t, back: true, yaw: math.pi), contains(visor));
    });

    testWidgets('facingAway ва debugFace: ортда кулги юзи йўқ', (t) async {
      await pumpRobot(t, yaw: math.pi * 0.9);
      expect(t.widget<AvaRobot>(find.byType(AvaRobot)).facingAway, isTrue);
      expect(t.state<AvaRobotState>(find.byType(AvaRobot)).debugFace, isNull);
      await pumpRobot(t, yaw: math.pi * 0.4);
      expect(t.widget<AvaRobot>(find.byType(AvaRobot)).facingAway, isFalse);
    });

    testWidgets('силуэт доира: айланишда виджет ўлчами ўзгармайди', (t) async {
      for (final y in [0.0, 0.7, math.pi / 2, math.pi, 4.0]) {
        await pumpRobot(t, yaw: y);
        expect(t.getSize(find.byType(AvaRobot)), const Size(200, 200), reason: 'θ=$y');
      }
    });
  });
}
