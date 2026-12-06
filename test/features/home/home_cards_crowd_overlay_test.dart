import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/home/widgets/home_cards_crowd_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

// Эга 2026-12-01: «AVA Супермаркет» + саватча устидаги одамчалар анимацияси.
// Эга 2026-12-06: ~30 % пастки (FOOD City) карточка қаторига тушади, ўша қатордан қайтади, қайтаётганларнинг
// ~15 % и тепага чиқиб олади.
void main() {
  const phrases = ['p1', 'p2', 'p3', 'p4', 'p5', 'p6 узун гап икки қаторга бўлиниши мумкин', 'p7'];
  final paint = find.byKey(const ValueKey('home_crowd_overlay_paint'));

  // [offset] `null` — иловадагидек (саҳна [HomeCrowdCallProbe.origin] дан); [name] бўлса — исм билан чақириш.
  Future<void> pumpAt(WidgetTester t, double? offset,
      {bool reduceMotion = false, double width = 360, String name = '', String gender = ''}) async {
    var taps = 0;
    await t.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: const Size(400, 800), disableAnimations: reduceMotion),
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: HomeCardsCrowdOverlay(
                key: ValueKey('$offset/$width/$name'),
                phrases: phrases,
                viewerName: name,
                viewerGender: gender,
                callTexts: (male1: '{name}, ака!', female1: '{name}, опа!', male2: 'Ҳой, {name} ака!', female2: 'Ҳой, {name} опа!', third: 'Сиз ҳам!'),
                debugTimeOffset: offset,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(height: 76, child: ElevatedButton(onPressed: () => taps++, child: const Text('sm'))),
                  const SizedBox(height: 10),
                  const SizedBox(height: 76),
                ]),
              ),
            ),
          ),
        ),
      ),
    ));
    // Югуриш, тушиш, қайтиш (сумкалар), тепага чиқиш, гаплар — ҳар бирида кадр чизилади.
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 400));
    }
    expect(t.takeException(), isNull);
    if (!reduceMotion) {
      await t.tap(find.text('sm'));
      expect(taps, 1, reason: 'қатлам IgnorePointer — карточка босилади');
    }
  }

  testWidgets('вақт чизиғининг ҳамма босқичида хатосиз чизилади (тор ва кенг экран)', (t) async {
    for (final offset in [0.0, 4.0, 6.0, 8.0, 10.0, 13.5, 19.5, 24.5, 27.0, 35.0, 45.0, 70.0, 300.0]) {
      await pumpAt(t, offset);
      expect(paint, findsOneWidget, reason: '$offset');
    }
    await pumpAt(t, 24.5, width: 280);
    // Иловадагидек (саҳна бошланиши эни бўйича) — исм билан ва исмсиз, тор ва кенг экран.
    for (final width in [280.0, 343.0, 400.0]) {
      await pumpAt(t, null, width: width);
      await pumpAt(t, null, width: width, name: 'Алишер', gender: 'male');
    }
    await t.pumpWidget(const SizedBox());
  });

  // Пиксел текшируви: [lowerHeight] — Супермаркет остидаги майдон (76 — FOOD City карточкаси, кичик — карточка йўқ).
  Future<({int top, int below})> inkAt(WidgetTester t, double offset, {required double lowerHeight}) async {
    const capture = ValueKey('crowd_capture');
    await t.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(400, 800)),
        child: Center(
          child: RepaintBoundary(
            key: capture,
            child: SizedBox(
              width: 360,
              child: HomeCardsCrowdOverlay(
                key: ValueKey('$offset/$lowerHeight'), // ҳар ҳолат — янги вақт
                phrases: phrases,
                debugTimeOffset: offset,
                // min — иловадаги каби контент баландлиги (скролл ичида); max бўлса қатлам 800 px бўлиб қоларди.
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [const SizedBox(height: 76), const SizedBox(height: 10), SizedBox(height: lowerHeight)],
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    await t.pump(); // биринчи tick — вақт = offset
    await t.pump();
    final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(capture));
    final image = (await t.runAsync(() => boundary.toImage()))!;
    final bytes = (await t.runAsync(() => image.toByteData()))!;
    int inked(int fromRow, int toRow) {
      var n = 0;
      for (var y = fromRow; y < toRow; y++) {
        for (var x = 0; x < image.width; x++) {
          if (bytes.getUint8((y * image.width + x) * 4 + 3) > 0) n++;
        }
      }
      return n;
    }

    final r = (top: inked(0, 76), below: inked(80, image.height));
    image.dispose();
    return r;
  }

  // Модел бўйича: 0-гуруҳда пастки қаторда (ўртада) кимдир турган вақтлар.
  List<double> lowRowTimes() {
    final pr = HomeCrowdProbe(0, width: 360);
    final out = <double>[];
    for (var t = 0.0; t < 60 && out.length < 4; t += 0.25) {
      for (var i = 0; i < pr.count; i++) {
        final s = pr.at(i, t);
        if (s != null && s.row == 'low' && s.x > 40 && s.x < 320) {
          out.add(t - 0.5); // painter: t = time + 0.5
          t += 6;
          break;
        }
      }
    }
    return out;
  }

  testWidgets('эга 2026-12-06: пастки карточка бўлса — одамчалар иккала карточкада чизилади', (t) async {
    final times = lowRowTimes();
    expect(times, hasLength(4));
    for (final offset in times) {
      final ink = await inkAt(t, offset, lowerHeight: 76);
      expect(ink.below, greaterThan(0), reason: '$offset: пастки (FOOD City) карточкада одамчалар бор');
    }
    final ink = await inkAt(t, 13.5, lowerHeight: 76);
    expect(ink.top, greaterThan(0), reason: 'Супермаркет карточкасида ҳам');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('пастки карточка йўқ (Супермаркет остида карточка сиғмайдиган майдон) — ҳеч ким тушмайди', (t) async {
    for (final offset in [...lowRowTimes(), 13.5, 24.5]) {
      final ink = await inkAt(t, offset, lowerHeight: 20);
      expect(ink.below, 0, reason: '$offset: Супермаркет остида ҳеч нарса чизилмайди');
    }
    final ink = await inkAt(t, 13.5, lowerHeight: 20);
    expect(ink.top, greaterThan(0));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('«ҳаракатни камайтириш» — қатлам йўқ, фақат карточкалар', (t) async {
    await pumpAt(t, 10, reduceMotion: true);
    expect(paint, findsNothing);
    expect(find.text('sm'), findsOneWidget);
  });

  group('модел (эга 2026-12-06)', () {
    const w = 375.0, top = 73.0, low = 159.0;

    test('тушувчилар — ҳар гуруҳда round(n×0.3) (~30 %), чиқувчилар — пастдан қайтаётганларнинг ~15 %', () {
      var people = 0, down = 0, climbs = 0;
      var lastClimb = 0, maxGap = 0;
      for (var k = 0; k < 2000; k++) {
        final pr = HomeCrowdProbe(k, width: w);
        var d = 0, c = 0;
        for (var i = 0; i < pr.count; i++) {
          if (pr.down(i)) d++;
          if (pr.climbs(i)) {
            c++;
            expect(pr.down(i), isTrue, reason: 'фақат пастдан қайтаётган тепага чиқади');
          }
        }
        expect(d, (pr.count * 0.3).round(), reason: 'гуруҳ $k');
        expect(c, lessThanOrEqualTo(1));
        if (c > 0) {
          maxGap = k - lastClimb > maxGap ? k - lastClimb : maxGap;
          lastClimb = k;
        }
        people += pr.count;
        down += d;
        climbs += c;
      }
      expect(down / people, inInclusiveRange(0.28, 0.34), reason: '$down / $people');
      expect(climbs / down, inInclusiveRange(0.14, 0.16), reason: '$climbs / $down');
      expect(maxGap, lessThanOrEqualTo(6), reason: 'чиқиш узоқ кутдирмайди (гуруҳ ҳар 22 с)');
      // Бошқа экран энида ҳам улушлар ўзгармайди.
      var d2 = 0, n2 = 0;
      for (var k = 0; k < 500; k++) {
        final pr = HomeCrowdProbe(k, width: 320);
        n2 += pr.count;
        for (var i = 0; i < pr.count; i++) {
          if (pr.down(i)) d2++;
        }
      }
      expect(d2 / n2, inInclusiveRange(0.28, 0.34));
    });

    test('тушиш жойлари турлича, усуллар турлича (осилиб / сирпаниб / сакраб)', () {
      final seen = <String>{};
      for (var k = 0; k < 300; k++) {
        final pr = HomeCrowdProbe(k, width: w);
        final xs = <double>[], styles = <String>{};
        for (var i = 0; i < pr.count; i++) {
          if (!pr.down(i)) continue;
          xs.add(pr.dropX(i));
          styles.add(pr.descent(i)!);
          expect(pr.dropX(i), inInclusiveRange(w * 0.12 - 12, w - 30 - 64 + 12), reason: 'гуруҳ $k');
        }
        xs.sort();
        for (var i = 1; i < xs.length; i++) {
          expect(xs[i] - xs[i - 1], greaterThan(12), reason: 'гуруҳ $k: $xs');
        }
        expect(styles.length, xs.length, reason: 'гуруҳ $k: ҳар бири ўз усулида');
        seen.addAll(styles);
      }
      expect(seen, {'hang', 'slide', 'jump'});
    });

    test('ҳар тушувчи пастки қатор чизиғига қўнади ва ўша қатордан қайтади; чиқувчи тепада тугатади', () {
      var checkedClimb = 0;
      for (var k = 0; k < 120; k++) {
        final pr = HomeCrowdProbe(k, width: w);
        for (var i = 0; i < pr.count; i++) {
          if (!pr.down(i)) continue;
          final before = pr.at(i, pr.dropAt(i) - 0.02)!;
          expect((before.act, before.row), ('run', 'top'));
          expect(before.x, closeTo(pr.dropX(i), 3));
          final landing = pr.at(i, pr.landAt(i) - 0.001)!;
          expect(landing.act, 'descend');
          expect(landing.yBottom, closeTo(low, 1.5), reason: 'гуруҳ $k/$i: оёқлар пастки қатор чизиғида');
          final after = pr.at(i, pr.landAt(i) + 0.02)!;
          expect((after.act, after.row), ('run', 'low'));
          final back = pr.at(i, pr.returnAt(i) + 0.05)!;
          expect((back.act, back.row), ('walk', 'low'), reason: 'пастки қатордан қайтади');
          // Қўнгандан кейин — то тепага чиқмагунча — фақат пастки қаторда.
          final until = pr.climbs(i) ? pr.climbAt(i) : pr.doneAt(i);
          for (var t = pr.landAt(i) + 0.01; t < until - 0.01; t += 0.1) {
            final s = pr.at(i, t);
            if (s != null) expect(s.row, 'low', reason: 'гуруҳ $k/$i t=$t');
          }
          if (pr.climbs(i)) {
            checkedClimb++;
            expect(pr.at(i, pr.climbAt(i) + 1)!.act, 'climb');
            final end = pr.at(i, pr.climbEndAt(i) - 0.001)!;
            expect(end.yBottom, closeTo(top, 1.5), reason: 'чиқиш охирида оёқлар Супермаркет қаторида');
            for (var t = pr.climbEndAt(i) + 0.01; t < pr.doneAt(i) - 0.01; t += 0.1) {
              final s = pr.at(i, t)!;
              expect((s.act, s.row), ('walk', 'top'), reason: 'гуруҳ $k/$i t=$t: қайтишни тепада тугатади');
            }
            expect(pr.at(i, pr.doneAt(i) + 0.01), isNull);
          } else {
            expect(pr.at(i, pr.doneAt(i) - 0.05)!.row, 'low');
            expect(pr.at(i, pr.doneAt(i) + 0.01), isNull);
          }
        }
      }
      expect(checkedClimb, greaterThan(10));
    });

    test('70 % — аввалгидек: пастки карточка бўлса ҳам тушмайдиганларнинг ҳаракати ўзгармайди', () {
      for (var k = 0; k < 40; k++) {
        final now = HomeCrowdProbe(k, width: w), old = HomeCrowdProbe(k, width: w, lowerCard: false);
        expect(now.count, old.count);
        for (var i = 0; i < now.count; i++) {
          if (now.down(i)) continue;
          for (var t = 0.0; t < 66; t += 0.2) {
            expect(now.at(i, t), old.at(i, t), reason: 'гуруҳ $k/$i t=$t');
          }
        }
      }
    });

    test('пастки карточка йўқ — ҳеч ким тушмайди, ҳамма Супермаркет қаторида', () {
      for (var k = 0; k < 200; k++) {
        final pr = HomeCrowdProbe(k, width: w, low: top, lowerCard: false);
        for (var i = 0; i < pr.count; i++) {
          expect(pr.down(i), isFalse);
          expect(pr.climbs(i), isFalse);
          for (var t = 0.0; t < 66; t += 0.5) {
            final s = pr.at(i, t);
            if (s != null) expect(s.row, 'top');
          }
        }
      }
    });

    test('ҳеч ким карточкалардан ташқарига чиқмайди, ҳаракат силлиқ (кадрда сакраш йўқ), 66 с ичида тугайди', () {
      for (final width in [320.0, 375.0, 411.0]) {
        for (var k = 0; k < 40; k++) {
          final pr = HomeCrowdProbe(k, width: width);
          for (var i = 0; i < pr.count; i++) {
            expect(pr.doneAt(i), lessThan(3 * 22), reason: 'painter 3 гуруҳни чизади — йўлда йўқолмайди');
            HomeCrowdState? prev;
            for (var t = 0.0; t < pr.doneAt(i) + 0.5; t += 1 / 60) {
              final s = pr.at(i, t);
              if (s != null) {
                final where = '$width гуруҳ $k/$i t=${t.toStringAsFixed(2)} ${s.act}';
                expect(s.yTop, greaterThanOrEqualTo(0), reason: where);
                expect(s.yBottom, lessThanOrEqualTo(low + 3), reason: where);
                expect(s.x, inInclusiveRange(-30, width + 30), reason: where);
                if (s.act == 'descend' || s.act == 'climb') {
                  expect(s.xMin, greaterThanOrEqualTo(0), reason: where);
                  expect(s.xMax, lessThanOrEqualTo(width), reason: where);
                }
                if (prev != null) {
                  expect((s.x - prev.x).abs(), lessThan(10), reason: where);
                  expect((s.yTop - prev.yTop).abs(), lessThan(10), reason: where);
                  expect((s.yBottom - prev.yBottom).abs(), lessThan(10), reason: where);
                }
              }
              prev = s;
            }
          }
        }
      }
    });
  });

  // Эга 2026-12-06: уч киши кетма-кет (0,0 / 0,5 / 1,0 с) фойдаланувчини исми билан чақиради.
  group('исм билан чақириш (эга 2026-12-06)', () {
    Map<String, dynamic> lang(String l) =>
        jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;
    HomeCrowdCallTexts texts(String l) {
      final m = lang(l);
      return (
        male1: m['home_crowd_call_1m'] as String,
        female1: m['home_crowd_call_1f'] as String,
        male2: m['home_crowd_call_2m'] as String,
        female2: m['home_crowd_call_2f'] as String,
        third: m['home_crowd_call_3'] as String,
      );
    }

    test('исм — биринчи сўз, 14 белгидан узуни «…» билан', () {
      expect(homeCrowdFirstName('  Алишер  Каримов '), 'Алишер');
      expect(homeCrowdFirstName('Малика'), 'Малика');
      expect(homeCrowdFirstName(''), '');
      expect(homeCrowdFirstName('   '), '');
      expect(homeCrowdFirstName('Абдураҳмонбекжон Ака'), 'Абдураҳмонбек…');
      expect(homeCrowdFirstName('Абдураҳмонбекжон').characters.length, 14);
      expect(homeCrowdFirstName('Абдураҳмонбек'), 'Абдураҳмонбек', reason: '13 белги — қисқартирилмайди');
    });

    test('эркак / аёл матнлари — 3 тилда (эга жадвали)', () {
      final want = {
        'uz_Cyrl': (
          m: ['Алишер, ака!', 'Ҳой, Алишер ака!', 'Сиз ҳам буюртма беринг!'],
          f: ['Малика, опа!', 'Ҳой, Малика опа!', 'Сиз ҳам буюртма беринг!'],
        ),
        'uz_Latn': (
          m: ['Алишер, aka!', 'Hoy, Алишер aka!', 'Siz ham buyurtma bering!'],
          f: ['Малика, opa!', 'Hoy, Малика opa!', 'Siz ham buyurtma bering!'],
        ),
        'ru': (
          m: ['Алишер-ака!', 'Эй, Алишер-ака!', 'Закажите и вы!'],
          f: ['Малика-опа!', 'Эй, Малика-опа!', 'Закажите и вы!'],
        ),
      };
      for (final e in want.entries) {
        final t = texts(e.key);
        expect(homeCrowdCallLines(name: 'Алишер Каримов', gender: 'male', texts: t), e.value.m, reason: e.key);
        expect(homeCrowdCallLines(name: 'Малика', gender: 'female', texts: t), e.value.f, reason: e.key);
        expect(homeCrowdCallLines(name: 'Малика', gender: ' Female ', texts: t), e.value.f, reason: e.key);
      }
    });

    test('исм бўш ёки жинс номаълум — кетма-кетлик йўқ', () {
      final t = texts('uz_Cyrl');
      expect(homeCrowdCallLines(name: '', gender: 'male', texts: t), isNull);
      expect(homeCrowdCallLines(name: '   ', gender: 'female', texts: t), isNull);
      expect(homeCrowdCallLines(name: 'Алишер', gender: '', texts: t), isNull);
      expect(homeCrowdCallLines(name: 'Алишер', gender: 'unknown', texts: t), isNull);
      expect(homeCrowdCallLines(name: 'Алишер', gender: 'male', texts: null), isNull);
    });

    // Эга 2026-12-06 («очилгандан 1 сониядан кейин», «алмашиниб чиқсин»). Иловада карточкалар эни 343
    // (375 dp − 2 × 16); бошқа экранлар ҳам. Пастки (FOOD City) карточка бор — иловадагидек.
    for (final w in [296.0, 343.0, 379.0]) {
      final pr = HomeCrowdCallProbe(width: w);
      final o = pr.origin;
      final talk2 = pr.talk(o + 120); // кўрингандан 2 дақиқа
      final calls = pr.calls(o + 900);

      test('$w: биринчи чақириш кўрингандан 1,0–1,5 с кейин; ўшанда саҳна давом этаётган', () {
        expect(talk2.first.kind, 'call');
        expect(talk2.first.at - o, inInclusiveRange(1.0, 1.5));
        // Кўринган пайтда Супермаркет қаторида югураётганлар ҳам, сумка билан қайтаётганлар ҳам бор.
        var run = 0, ret = 0;
        final kNow = (o / HomeCrowdCallProbe.groupPeriod).floor();
        for (var k = kNow - 2; k <= kNow; k++) {
          final g = HomeCrowdProbe(k, width: w);
          for (var i = 0; i < g.count; i++) {
            final s = g.at(i, o - g.start);
            if (s == null || s.row != 'top' || s.x < 0 || s.x > w) continue;
            if (s.act == 'run') run++;
            if (s.act == 'walk') ret++;
          }
        }
        expect(run, greaterThan(0), reason: 'югураётганлар');
        expect(ret, greaterThanOrEqualTo(3), reason: 'сумка билан қайтаётганлар');
      });

      test('$w: 2 дақиқада навбатма-навбат — чақириш → 2 с → оддий гап → 2 с → чақириш; устма-уст тушмайди', () {
        expect(talk2.length, greaterThanOrEqualTo(8));
        final callToPhrase = <double>[], phraseToCall = <double>[];
        for (var i = 0; i < talk2.length; i++) {
          expect(talk2[i].kind, i.isEven ? 'call' : 'phrase', reason: '$i');
          if (i == 0) continue;
          final gap = talk2[i].at - talk2[i - 1].end;
          expect(gap, greaterThanOrEqualTo(HomeCrowdCallProbe.gap - 1e-9), reason: '$i: 2 с дан олдин эмас');
          (talk2[i].kind == 'phrase' ? callToPhrase : phraseToCall).add(gap);
        }
        // Оддий гапни айтадиган одам доим бор — чақиришдан кейин роппа-роса 2 с.
        for (final g in callToPhrase) {
          expect(g, closeTo(HomeCrowdCallProbe.gap, HomeCrowdCallProbe.scan + 1e-9));
        }
        // Чақириш — мос уч киши (ёнма-ён, 18–90 px) бўлган биринчи пайтда; ортиқча кутиш ҳисоботга чиқади.
        final maxWait = phraseToCall.reduce((a, b) => a > b ? a : b);
        // ignore: avoid_print
        print('crowd talk w=$w origin=$o first=+${(talk2.first.at - o).toStringAsFixed(2)} s events=${talk2.length} '
            'call→phrase=${callToPhrase.map((g) => g.toStringAsFixed(2)).join(',')} '
            'phrase→call=${phraseToCall.map((g) => g.toStringAsFixed(2)).join(',')} max=${maxWait.toStringAsFixed(2)}');
        expect(maxWait, lessThan(60), reason: 'регрессия чегараси (мос уч киши кутиш)');
        expect(phraseToCall.where((g) => g < HomeCrowdCallProbe.gap + 0.2), isNotEmpty);
      });

      test('$w: оддий гаплар тартиб билан (1…7, кейин яна 1-си); 2 соатда навбат бузилмайди', () {
        final all = pr.talk(o + 2 * 3600);
        final ns = [for (final e in all) if (e.kind == 'phrase') e.phrase];
        expect(ns.length, greaterThan(200));
        for (var i = 0; i < ns.length; i++) {
          expect(ns[i], i % 7, reason: '$i');
        }
        var maxWait = 0.0;
        for (var i = 1; i < all.length; i++) {
          expect(all[i].kind, isNot(all[i - 1].kind), reason: 'чақириш ва оддий гап навбатма-навбат');
          final gap = all[i].at - all[i - 1].end;
          expect(gap, greaterThanOrEqualTo(HomeCrowdCallProbe.gap - 1e-9));
          if (gap > maxWait) maxWait = gap;
        }
        // ignore: avoid_print
        print('crowd talk w=$w 2h: events=${all.length} max wait=${maxWait.toStringAsFixed(2)} s');
        expect(maxWait, lessThan(120), reason: 'техник чегарагача етмайди');
      });

      test('$w: 0,0 / 0,5 / 1,0 с; кейингиси чиққанда олдингиси хиралашади; ҳар гап ўз одамининг тепасида', () {
        expect(calls.length, greaterThanOrEqualTo(25));
        for (final c in calls.take(25)) {
          List<HomeCrowdCallLine> at(double u) => pr.lines(c.at + u);
          double? alpha(double u, int line) {
            for (final l in at(u)) {
              if (l.line == line) return l.alpha;
            }
            return null;
          }

          final g = HomeCrowdProbe(c.group, width: w);
          expect(alpha(-0.01, 0), isNull, reason: '${c.at}');
          expect(alpha(0.01, 0), greaterThan(0));
          expect(alpha(0.2, 0), 1.0);
          expect(alpha(0.49, 1), isNull, reason: '2-гап 0,5 с да');
          expect(alpha(0.51, 1), greaterThan(0));
          expect(alpha(0.55, 0)!, lessThan(1.0), reason: '2-гап чиқди — 1-гап хиралашяпти');
          expect(alpha(0.65, 0)!, lessThan(alpha(0.55, 0)!));
          expect(alpha(0.5 + HomeCrowdCallProbe.fade + 0.01, 0), isNull, reason: '1-гап йўқолди');
          expect(alpha(0.7, 1), 1.0);
          expect(alpha(0.99, 2), isNull, reason: '3-гап 1,0 с да');
          expect(alpha(1.01, 2), greaterThan(0));
          expect(alpha(1.05, 1)!, lessThan(1.0), reason: '3-гап чиқди — 2-гап хиралашяпти');
          expect(alpha(1.0 + HomeCrowdCallProbe.fade + 0.01, 1), isNull);
          expect(alpha(1.6, 2), 1.0);
          expect(at(HomeCrowdCallProbe.length + 0.01), isEmpty, reason: 'кетма-кетлик тугади');

          // Олдиндаги — юриш томонида (чапда), орқасидаги ва ундан кейингиси — ўнгида; ораларида бошқа одам йўқ
          // (painter чизадиган ҳамма гуруҳлар).
          final xs = [for (final i in c.speakers) g.at(i, c.at - g.start)!.x];
          expect(xs[0] < xs[1] && xs[1] < xs[2], isTrue, reason: '$xs');
          final kNow = (c.at / HomeCrowdCallProbe.groupPeriod).floor();
          final others = [
            for (var k = kNow - 2; k <= kNow; k++)
              for (final pg in [HomeCrowdProbe(k, width: w)])
                for (var i = 0; i < pg.count; i++)
                  if (!(k == c.group && c.speakers.contains(i)))
                    if (pg.at(i, c.at - pg.start) case final s? when (s.act == 'walk' && s.row == 'top') || s.act == 'climb')
                      s.x,
          ];
          expect(others.where((x) => x > xs[0] && x < xs[2]), isEmpty, reason: 'уч киши ёнма-ён');

          for (final u in [0.1, 0.3, 0.6, 0.62, 0.9, 1.1, 1.4, 2.0, 2.5]) {
            for (final l in at(u)) {
              final s = g.at(l.person, c.at + u - g.start)!;
              expect((s.act, s.row), ('walk', 'top'), reason: 'Супермаркет қаторида сумка билан қайтяпти');
              expect(g.down(l.person), isFalse, reason: 'пастга тушганлар гапирмайди');
              expect(l.person, c.speakers[l.line]);
              expect(l.speakerX, closeTo(s.x, 1e-9), reason: 'пуфак ўз одами билан юради');
              expect(l.tailX, closeTo(l.speakerX, 0.01), reason: 'пуфак думи — гапираётганнинг устида');
              expect(l.bubbleBottom, lessThan(s.yTop), reason: 'бошининг тепасида');
              expect(l.bubbleLeft, greaterThanOrEqualTo(0));
              expect(l.bubbleRight, lessThanOrEqualTo(w));
              expect(l.speakerX, inInclusiveRange(14, w - 14), reason: 'карточка ичида');
              if (u - 0.5 * l.line < 0.45) expect(l.front, isTrue, reason: 'гапираётган фойдаланувчига юзланган');
            }
          }
        }
      });

      test('$w: исм кечроқ келса — ўша пайтда кўтарилаётган оддий гап тугаб, 2 с ўтгунча чақириш йўқ', () {
        for (final after in [0.3, 3.0, 7.5, 12.0, 20.0, 41.7]) {
          final late = HomeCrowdCallProbe(width: w, nameAfter: after);
          final first = late.talk(o + after + 120).first;
          expect(first.kind, 'call');
          expect(first.at, greaterThanOrEqualTo(o + after - 1e-9), reason: '$after: исм келгандан олдин эмас');
          expect(first.at, greaterThanOrEqualTo(o + HomeCrowdCallProbe.first - 1e-9));
          for (final r in late.regularPhrases(o + after)) {
            if (r.at >= o + after) continue;
            expect(first.at, greaterThanOrEqualTo(r.at + HomeCrowdCallProbe.phraseLife + HomeCrowdCallProbe.gap - 1e-9),
                reason: '$after: оддий гап ${r.phrase} (${r.at}) билан устма-уст эмас');
          }
        }
      });

      test('$w: исм йўқ — аввалгидек: ҳар гуруҳда 7 гап тартиб билан, 2,6 с оралиқ; кўрингандан олдингилари йўқ', () {
        final reg = pr.regularPhrases(o + 600);
        expect(reg.first.at, greaterThanOrEqualTo(o));
        final byGroup = <int, List<({int group, int phrase, double at})>>{};
        for (final r in reg) {
          (byGroup[r.group] ??= []).add(r);
        }
        final groups = byGroup.keys.toList()..sort();
        for (final k in groups) {
          final ps = byGroup[k]!;
          for (var i = 1; i < ps.length; i++) {
            expect(ps[i].phrase, ps[i - 1].phrase + 1, reason: 'гуруҳ $k');
            expect(ps[i].at - ps[i - 1].at, closeTo(HomeCrowdCallProbe.phraseGap, 1e-9));
          }
          if (k != groups.first && k != groups.last) expect(ps.length, 7, reason: 'гуруҳ $k: 7 гапнинг ҳаммаси');
        }
      });
    }

    // Пиксел: одамлардан юқори қатор (0..33) — бу ерга фақат пуфак ва кўтарилаётган оддий гап тушади. Қатлам иловадагидек
    // (саҳна бошланиши — [HomeCrowdCallProbe.origin]), [at] — кўринган вақт (ўсиш тартибида), ҳар бирида сурат.
    const capture = ValueKey('call_capture');
    Future<int> inkNow(WidgetTester t) async {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(capture));
      final image = (await t.runAsync(() => boundary.toImage()))!;
      final bytes = (await t.runAsync(() => image.toByteData()))!;
      var n = 0;
      for (var y = 0; y < 34; y++) {
        for (var x = 0; x < image.width; x++) {
          if (bytes.getUint8((y * image.width + x) * 4 + 3) > 0) n++;
        }
      }
      image.dispose();
      return n;
    }

    Widget overlay(
            {String name = 'Алишер', String gender = 'male', List<String> lines = const [], bool reduceMotion = false}) =>
        MediaQuery(
          data: MediaQueryData(size: const Size(400, 800), disableAnimations: reduceMotion),
          child: RepaintBoundary(
            key: capture,
            child: SizedBox(
              width: 360,
              child: HomeCardsCrowdOverlay(
                key: UniqueKey(), // ҳар чақирувда — янги қатлам (вақт бошидан)
                phrases: lines,
                viewerName: name,
                viewerGender: gender,
                callTexts: texts('uz_Cyrl'),
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [SizedBox(height: 76), SizedBox(height: 10), SizedBox(height: 76)],
                ),
              ),
            ),
          ),
        );

    Future<void> advance(WidgetTester t, double seconds) =>
        t.pump(Duration(microseconds: (seconds * 1e6).round()));

    Future<List<int>> inkAbove(WidgetTester t, List<double> at,
        {String name = 'Алишер', String gender = 'male', List<String> lines = const [], bool reduceMotion = false}) async {
      await t.pumpWidget(MaterialApp(
          home: Center(child: overlay(name: name, gender: gender, lines: lines, reduceMotion: reduceMotion))));
      await t.pump(); // биринчи tick — кўринган вақт 0
      final out = <int>[];
      var now = 0.0;
      for (final a in at) {
        await advance(t, a - now);
        now = a;
        out.add(await inkNow(t));
      }
      expect(t.takeException(), isNull);
      return out;
    }

    final pr360 = HomeCrowdCallProbe(width: 360);
    final talk360 = pr360.talk(pr360.origin + 60);
    double since(double at) => at - pr360.origin; // кўринган вақт

    testWidgets('биринчи пуфак кўрингандан 1,0–1,5 с да; исм бўш / жинс номаълум / «ҳаракатни камайтириш» — йўқ',
        (t) async {
      final d = since(talk360.first.at);
      expect(d, inInclusiveRange(1.0, 1.5));
      final times = [d - 0.1, d + 0.25, d + 0.7, d + 1.5];
      for (final (name, gender) in [('Алишер', 'male'), ('Малика', 'female')]) {
        final ink = await inkAbove(t, times, name: name, gender: gender);
        expect(ink[0], 0, reason: '$name: чақиригача пуфак йўқ');
        for (var i = 1; i < 4; i++) {
          expect(ink[i], greaterThan(150), reason: '$name ${times[i]}');
        }
      }
      expect(await inkAbove(t, times, name: ''), [0, 0, 0, 0], reason: 'исм йўқ');
      expect(await inkAbove(t, times, gender: ''), [0, 0, 0, 0], reason: 'жинс номаълум');
      expect(await inkAbove(t, times, reduceMotion: true), [0, 0, 0, 0]);
      expect(find.byKey(const ValueKey('home_crowd_overlay_paint')), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('исм бор: оддий гап фақат навбатида (чақиришдан 2 с кейин); оралиқларда ҳеч нарса', (t) async {
      final call = talk360[0], phrase = talk360[1], next = talk360[2];
      expect((call.kind, phrase.kind, next.kind), ('call', 'phrase', 'call'));
      final ink = await inkAbove(t, [
        since(call.end + 1.0), // чақириш тугади, оддий гапгача
        since(phrase.at + 2.2), // оддий гап кўтарилмоқда
        since(phrase.end + 0.5), // оддий гап тугади
        since(next.at + 0.25), // кейинги чақириш
      ], lines: phrases);
      expect(ink[0], 0, reason: 'оралиқ — гуруҳ жадвалидаги оддий гаплар ҳам чиқмайди');
      expect(ink[1], greaterThan(0), reason: 'навбатдаги оддий гап');
      expect(ink[2], 0, reason: 'оралиқ');
      expect(ink[3], greaterThan(150), reason: 'кейинги чақириш');
      // Исм йўқ — аввалгидек гуруҳ жадвали бўйича (кўрингандан кейин бошланганлари).
      final reg = pr360.regularPhrases(pr360.origin + 60).first;
      final plain = await inkAbove(t, [since(reg.at + 2.2)], name: '', lines: phrases);
      expect(plain.single, greaterThan(0));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('TickerMode ўчса — тўхтайди, ёқилганда ўша жойидан давом этади; янги қатлам — яна бошидан', (t) async {
      final d = since(talk360.first.at);
      final enabled = ValueNotifier(true);
      await t.pumpWidget(MaterialApp(
        home: Center(
          child: ValueListenableBuilder<bool>(
            valueListenable: enabled,
            builder: (_, on, child) => TickerMode(enabled: on, child: child!),
            child: overlay(),
          ),
        ),
      ));
      await t.pump();
      await advance(t, d - 0.5);
      expect(await inkNow(t), 0);
      enabled.value = false; // бошқа таб / устида бошқа саҳифа
      await t.pump();
      await advance(t, 10);
      expect(await inkNow(t), 0, reason: 'тўхтаган');
      enabled.value = true;
      await t.pump();
      await t.pump(); // тикер қайта ёқилди — кўринган вақт d − 0,5 дан давом этади
      await advance(t, 0.4);
      expect(await inkNow(t), 0, reason: 'кўринган вақт d − 0,1');
      await advance(t, 0.35);
      expect(await inkNow(t), greaterThan(150), reason: 'кўринган вақт d + 0,25 — биринчи чақириш');
      // Янги қатлам — яна 1 с да.
      final again = await inkAbove(t, [d - 0.1, d + 0.25]);
      expect(again[0], 0);
      expect(again[1], greaterThan(150));
      await t.pumpWidget(const SizedBox());
    });

    // (Лениво қуриладиган рўйхатда узоқ скролл қилинса қатлам ўчирилади — қайтганда янги қатлам, яна 1 с дан.)
    testWidgets('скролл билан экрандан чиқса — тўхтайди, қайтганда ўша жойидан давом этади', (t) async {
      final d = since(talk360.first.at);
      final scroll = ScrollController();
      await t.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(400, 800)),
          child: SingleChildScrollView(
            controller: scroll,
            child: Column(children: [overlay(), const SizedBox(height: 3000)]),
          ),
        ),
      ));
      await t.pump();
      await advance(t, d - 0.5);
      // Иккинчи сакраш — биринчисидан кейинги layout бўйича кўринмаслиги аниқланади.
      scroll.jumpTo(2000);
      await t.pump();
      scroll.jumpTo(2001);
      await t.pump();
      await advance(t, 10);
      scroll.jumpTo(1);
      await t.pump();
      scroll.jumpTo(0);
      await t.pump();
      await t.pump(); // тикер қайта ёқилди
      await advance(t, 0.4);
      expect(await inkNow(t), 0, reason: 'кўринган вақт d − 0,1');
      await advance(t, 0.35);
      expect(await inkNow(t), greaterThan(150), reason: 'кўринган вақт d + 0,25 — биринчи чақириш');
      await t.pumpWidget(const SizedBox());
      scroll.dispose();
    });
  });
}
