import 'dart:math' as math;

import 'package:ava_gurlan/features/assistant/floating/ava_robot.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_robot_wander.dart' show AvaJumpPhase;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Жонли юз (эга 2026-12-20: «жонли қараш билан фойдаланувчига, экран марказига, турли бурчакларга қарасин, кўзларини
// очиб юмушлари, сакраганда жонли чиқиши, кулишлар, … бир кўзини қисишлари … мультфильм қаҳрамонларидай»):
// қараш танлови, мижжа/кўз қисиш/табассум режаси (seed), сакраш юзи, «камроқ ҳаракат» — тинч юз, dispose.

const _dt = 1 / 60;

/// [d] режиссёри [from]…[to] с оралиғида 60 кадр/с да юзлар.
List<AvaLiveFace> _frames(AvaFaceDirector d, double from, double to, [AvaFaceCue cue = const AvaFaceCue()]) => [
      for (var t = from; t < to; t += _dt) d.faceAt(t, cue),
    ];

bool _closed(double o) => o < 0.12;

void main() {
  group('қараш танлови', () {
    test('кетма-кет бир хил эмас; ҳамма 6 нуқта учрайди; ушлаб туриш оралиғи ичида', () {
      final rng = math.Random(3);
      AvaGaze? last;
      var t = 0.0;
      final seen = <AvaGaze, int>{};
      for (var i = 0; i < 600; i++) {
        final h = avaNextGaze(rng, t, last);
        expect(h.gaze, isNot(last), reason: 'кетма-кет $i');
        expect(h.t0, t);
        expect(h.t1 - h.t0, inInclusiveRange(kAvaGazeHoldMin, kAvaGazeHoldMax));
        seen[h.gaze] = (seen[h.gaze] ?? 0) + 1;
        last = h.gaze;
        t = h.t1;
      }
      expect(seen.keys.toSet(), AvaGaze.values.toSet());
      // Фойдаланувчига ва марказга — кўпроқ, ҳар бурчак — камроқ.
      expect(seen[AvaGaze.user]!, greaterThan(seen[AvaGaze.topLeft]!));
      expect(seen[AvaGaze.centre]!, greaterThan(seen[AvaGaze.bottomRight]!));
    });

    test('йўналиш: фойдаланувчи — тўғри; марказ — девордан ичкарига; бурчаклар — ўша томонга', () {
      const leftWall = Offset(-0.9, 0);
      const rightWall = Offset(0.9, 0.2);
      expect(avaGazeLook(AvaGaze.user, rightWall), Offset.zero);
      expect(avaGazeLook(AvaGaze.centre, leftWall).dx, closeTo(kAvaGazeMaxX, 1e-9), reason: 'чап девордан ўнгга');
      expect(avaGazeLook(AvaGaze.centre, rightWall).dx, lessThan(-8), reason: 'ўнг девордан чапга');
      expect(avaGazeLook(AvaGaze.centre, rightWall).dy, lessThan(0), reason: 'пастроқда — марказ юқорида');
      final tl = avaGazeLook(AvaGaze.topLeft, rightWall);
      expect(tl.dx, lessThan(0));
      expect(tl.dy, lessThan(0));
      final br = avaGazeLook(AvaGaze.bottomRight, leftWall);
      expect(br.dx, greaterThan(0));
      expect(br.dy, greaterThan(0));
      // Ўз бурчагида — деярли тўғри пастга/юқорига (девор бўйлаб).
      final tlFromLeft = avaGazeLook(AvaGaze.topLeft, leftWall);
      expect(tlFromLeft.dy, lessThan(-6));
      expect(tlFromLeft.dx.abs(), lessThan(1));
      // Нуқтанинг ўзида — тўғри.
      expect(avaGazeLook(AvaGaze.centre, const Offset(0.05, -0.05)), Offset.zero);
      // Чегара: ҳамма йўналишда ±Max ичида.
      for (final g in AvaGaze.values) {
        for (final w in const [Offset(-1, -1), Offset(1, 1), Offset(0.3, -0.7), Offset(-0.9, 0.6)]) {
          final l = avaGazeLook(g, w, math.pi / 10);
          expect(l.dx.abs(), lessThanOrEqualTo(kAvaGazeMaxX + 1e-9));
          expect(l.dy.abs(), lessThanOrEqualTo(kAvaGazeMaxY + 1e-9));
        }
      }
    });

    test('қиялик: юз қия чизилса ҳам экранда тўғри нуқтага қарайди (тескари бурилади)', () {
      const where = Offset(-0.9, 0);
      final flat = avaGazeLook(AvaGaze.centre, where);
      final tilted = avaGazeLook(AvaGaze.centre, where, math.pi / 10);
      expect(flat.dy, closeTo(0, 1e-9));
      // Соат йўналишида қия юз — ўнгга (экранда горизонтал) қараш учун маҳаллийда бироз юқорига.
      expect(tilted.dy, lessThan(-1));
      expect(tilted.dx, greaterThan(8));
    });

    test('режиссёр: қараш ўтиши тез ва силлиқ (сакраб кетмайди), бошида — фойдаланувчига', () {
      final d = AvaFaceDirector(math.Random(5));
      const cue = AvaFaceCue(where: Offset(0.85, 0.1));
      expect(d.debugGazes(0).first.gaze, AvaGaze.user);
      Offset? prev;
      var moved = 0;
      for (var t = 0.0; t < 30; t += _dt) {
        final f = d.faceAt(t, cue);
        if (f.arcEyes) {
          prev = null;
          continue;
        }
        if (prev != null) {
          final step = (f.look - prev).distance;
          // Ўтиш ≥ 0,14 с (≥ 8 кадр) — кадрда энг кўпи ≈ 3,5 бирлик.
          expect(step, lessThan(4.5), reason: 't=$t');
          if (step > 0.01) moved++;
        }
        prev = f.look;
      }
      expect(moved, greaterThan(20), reason: '30 с да кўзлар кўп марта сурилди');
    });
  });

  group('ифода режаси (seed)', () {
    test('ораси оралиқ ичида; ҳамма тури учрайди; мижжадан бошқаси кетма-кет такрорланмайди', () {
      final rng = math.Random(11);
      AvaFaceAct? last;
      var end = 0.0;
      final count = <AvaFaceAct, int>{};
      for (var i = 0; i < 2000; i++) {
        final e = avaNextFaceAct(rng, end, last);
        expect(e.t0 - end, inInclusiveRange(kAvaFaceGapMin, kAvaFaceGapMax));
        expect(e.t1, greaterThan(e.t0));
        if (last != null && last != AvaFaceAct.blink) expect(e.act, isNot(last));
        count[e.act] = (count[e.act] ?? 0) + 1;
        last = e.act;
        end = e.t1;
      }
      expect(count.keys.toSet(), AvaFaceAct.values.toSet());
      final blinks = count[AvaFaceAct.blink]!;
      for (final a in AvaFaceAct.values.where((a) => a != AvaFaceAct.blink)) {
        expect(blinks, greaterThan(count[a]!), reason: 'мижжа — энг кўп ($a)');
      }
      // Ўртача 1,2–4,2 с оралиқ + давомийлик: дақиқада ≈ 15–30 ифода.
      expect(2000 / (end / 60), inInclusiveRange(12, 32));
    });

    test('бир хил seed — бир хил юз; бошқа seed — бошқача; кетма-кет даврлар такрорланмайди', () {
      final a = _frames(AvaFaceDirector(math.Random(1)), 0, 20);
      final b = _frames(AvaFaceDirector(math.Random(1)), 0, 20);
      final c = _frames(AvaFaceDirector(math.Random(2)), 0, 20);
      expect(a, b);
      expect(a, isNot(c));
      final d = AvaFaceDirector(math.Random(1));
      final all = <AvaFaceEvent>{};
      for (var t = 0.0; t < 40; t += 0.5) {
        all.addAll(d.debugActs(t));
      }
      List<String> acts(double from, double to) => [
            for (final e in all)
              if (e.t0 >= from && e.t0 < to) '${e.act.name}@${(e.t0 - from).toStringAsFixed(2)}',
          ];
      final first = acts(0, 20);
      final second = acts(20, 40);
      expect(first, isNotEmpty);
      expect(second, isNot(first), reason: 'ҳар давра бошқача');
    });

    test('ифодалар бир-бирининг устига тушмайди', () {
      final d = AvaFaceDirector(math.Random(9));
      var prevEnd = double.negativeInfinity;
      final seen = <AvaFaceEvent>{};
      for (var t = 0.0; t < 120; t += 1) {
        for (final e in d.debugActs(t)) {
          if (!seen.add(e)) continue;
          expect(e.t0, greaterThanOrEqualTo(prevEnd + kAvaFaceGapMin - 1e-9));
          prevEnd = e.t1;
        }
      }
      expect(seen.length, greaterThan(20));
    });

    test('ифода шакллари: мижжа, икки марта, секин, кўз қисиш (чап/ўнг), табассум, кулги', () {
      const look = Offset(4, -2);
      final blink = avaActFace(AvaFaceAct.blink, 0.5, look);
      expect(_closed(blink.left) && _closed(blink.right), isTrue);
      expect(blink.look, look);
      expect(avaActFace(AvaFaceAct.blink, 0, look).left, 1);
      expect(avaActFace(AvaFaceAct.blink, 1, look).left, 1);
      final dbl = [for (var u = 0.0; u <= 1; u += 0.01) _closed(avaActFace(AvaFaceAct.doubleBlink, u, look).left)];
      var closings = 0;
      for (var i = 1; i < dbl.length; i++) {
        if (dbl[i] && !dbl[i - 1]) closings++;
      }
      expect(closings, 2, reason: 'икки марта');
      expect(AvaFaceAct.slowBlink.seconds, greaterThan(AvaFaceAct.blink.seconds * 4), reason: 'секин юмиб-очиш');
      expect(_closed(avaActFace(AvaFaceAct.slowBlink, 0.5, look).left), isTrue);
      final wl = avaActFace(AvaFaceAct.winkLeft, 0.5, look);
      expect(_closed(wl.left), isTrue);
      expect(wl.right, greaterThan(0.8));
      expect(wl.smile, greaterThan(0.5), reason: 'кўз қисиб жилмаяди');
      final wr = avaActFace(AvaFaceAct.winkRight, 0.5, look);
      expect(_closed(wr.right), isTrue);
      expect(wr.left, greaterThan(0.8));
      final sm = avaActFace(AvaFaceAct.smile, 0.5, look);
      expect(sm.smile, closeTo(1, 1e-9));
      expect(sm.left, lessThan(1), reason: 'табассумда кўзлар бироз қисилади');
      expect(sm.mouthOpen, 0);
      final la = avaActFace(AvaFaceAct.laugh, 0.5, look);
      expect(la.arcEyes, isTrue);
      expect(la.mouthOpen, greaterThan(0.4));
      expect(avaActFace(AvaFaceAct.laugh, 1, look).mouthOpen, closeTo(0, 1e-9));
    });

    test('режиссёр 3 дақиқада: мижжа, кўз қисиш, табассум, кулги ва турли томонга қараш — ҳаммаси бор', () {
      final d = AvaFaceDirector(math.Random(21));
      const cue = AvaFaceCue(where: Offset(-0.85, 0.2));
      var blink = 0, wink = 0, smile = 0, laugh = 0;
      final looks = <String>{};
      for (final f in _frames(d, 0, 180, cue)) {
        if (_closed(f.left) && _closed(f.right)) blink++;
        if (_closed(f.left) != _closed(f.right)) wink++;
        if (f.smile > 0.9 && !f.arcEyes) smile++;
        if (f.arcEyes) laugh++;
        if (f.look.distance > 3) looks.add('${f.look.dx.sign}/${f.look.dy.sign}');
        expect(f.eyeScale, 1, reason: 'деворда — оддий ўлчам');
      }
      final counts = 'blink $blink, wink $wink, smile $smile, laugh $laugh';
      expect(blink, greaterThan(0), reason: counts);
      expect(wink, greaterThan(0), reason: counts);
      expect(smile, greaterThan(0), reason: counts);
      expect(laugh, greaterThan(0), reason: counts);
      expect(looks.length, greaterThanOrEqualTo(3), reason: 'марказ ва бурчакларга: $looks');
    });

    test('вақт орқага кетса (тикер қайта бошланди) — режа шу пайтдан янгидан; хотира ўсмайди', () {
      final d = AvaFaceDirector(math.Random(4));
      for (var t = 0.0; t < 3600; t += 0.1) {
        d.faceAt(t);
      }
      expect(d.debugActs(3600).length, lessThan(12));
      expect(d.debugGazes(3600).length, lessThan(16));
      final f = d.faceAt(0.5);
      expect(f.look.dx.isFinite, isTrue);
      expect(d.debugActs(0.5).every((e) => e.t0 >= 0.5 + kAvaFaceGapMin - 1e-9), isTrue);
      expect(d.debugGazes(0.5).first.t0, 0.5);
    });
  });

  group('сакраш юзи', () {
    test('итарилиш — кўзлар қисилган, бораётган томонга; учиш — катта кўз, очиқ оғиз; қўниш — юмилиб-очилади', () {
      final d = AvaFaceDirector(math.Random(1));
      final push = d.faceAt(5, const AvaFaceCue(jump: AvaJumpPhase.push, jumpT: 0.1, jumpDir: -1));
      expect(push.left, lessThan(0.7));
      expect(push.look.dx, lessThan(0), reason: 'чапга сакрайди — чапга қарайди');
      final flight = d.faceAt(5.3, const AvaFaceCue(jump: AvaJumpPhase.flight, jumpT: 0.5, jumpDir: 1));
      expect(flight.eyeScale, kAvaJumpEyeScale);
      expect(flight.mouthOpen, greaterThan(0.5));
      expect(flight.look.dx, greaterThan(0));
      final land = d.faceAt(5.9, const AvaFaceCue(jump: AvaJumpPhase.land, jumpT: 0.91, jumpDir: 1));
      expect(land.left, lessThan(0.4), reason: 'қўнишда кўз юмилади');
      final landEnd = d.faceAt(5.99, const AvaFaceCue(jump: AvaJumpPhase.land, jumpT: 1, jumpDir: 1));
      expect(landEnd.left, greaterThan(0.7));
      expect(landEnd.smile, closeTo(1, 1e-9));
    });

    test('қўнгач табассум [kAvaLandSmile] с, кейин — одатдаги режа', () {
      final d = AvaFaceDirector(math.Random(1));
      // Ифодасиз пайт (биринчи ифода ≥ 1,2 с дан кейин).
      final f = d.faceAt(0.3, const AvaFaceCue(sinceLand: 0.3));
      expect(f.smile, closeTo(1, 1e-9));
      final late = d.faceAt(1.1, const AvaFaceCue(sinceLand: kAvaLandSmile + 0.1));
      expect(late.smile, 0);
      expect(late.mouthOpen, 0);
    });
  });

  group('AvaRobot (жонли)', () {
    Future<void> pump(WidgetTester t, {bool reduce = false, bool lively = true, int seed = 2}) async {
      Widget w = Center(
        child: AvaRobot(size: 120, lively: lively, faceRandom: math.Random(seed), dropShadow: false),
      );
      if (reduce) w = MediaQuery(data: const MediaQueryData(disableAnimations: true), child: w);
      await t.pumpWidget(MaterialApp(home: w));
    }

    AvaRobotState state(WidgetTester t) => t.state<AvaRobotState>(find.byType(AvaRobot));

    testWidgets('тикер бўйича юз ўзгаради (қараш, мижжа…) ва чизиш хатосиз', (t) async {
      await pump(t);
      final faces = <AvaLiveFace>{};
      for (var i = 0; i < 600; i++) {
        await t.pump(const Duration(milliseconds: 50));
        faces.add(state(t).debugLiveFace!);
      }
      expect(faces.length, greaterThan(50));
      expect(faces.any((f) => f.look != Offset.zero), isTrue);
      expect(faces.any((f) => _closed(f.left)), isTrue);
      expect(t.takeException(), isNull);
    });

    testWidgets('«камроқ ҳаракат» — тинч оддий юз, тикер йўқ', (t) async {
      await pump(t, reduce: true);
      for (var i = 0; i < 40; i++) {
        await t.pump(const Duration(milliseconds: 100));
        expect(state(t).debugLiveFace, AvaLiveFace.neutral);
      }
      expect(t.binding.hasScheduledFrame, isFalse, reason: 'ҳар кадр чизилмайди');
    });

    testWidgets('lively эмас — жонли юз йўқ (бошқа роботлар аввалгидек)', (t) async {
      await pump(t, lively: false);
      await t.pump(const Duration(milliseconds: 100));
      expect(state(t).debugLiveFace, isNull);
    });

    testWidgets('dispose — тикер тўхтайди, кейинги кадр йўқ', (t) async {
      await pump(t);
      await t.pump(const Duration(seconds: 2));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
      expect(t.binding.hasScheduledFrame, isFalse);
      expect(t.takeException(), isNull);
    });
  });
}
