// Иловани жонли таништириш (тур) — эга дизайни 2026-12-15 (прототип `ava_ai_7kun.html`), 2026-12-17: ⑦ — робот
// тугмалари. Қадамлар фақат туманда кўринадиган бўлимлар бўйича (N динамик), бир марта ўзи, қайта — «Иловани
// таништир»; карточка ёритилган элементни ёпмайди; робот ўчиқ — роботсиз.
import 'dart:io';
import 'dart:math' as math;

import 'package:ava_gurlan/features/assistant/floating/ava_bubble_overlay.dart' show avaBubbleBand, kAvaBubbleSize;
import 'package:ava_gurlan/features/assistant/floating/ava_quick_sheet.dart' show AvaRobotButton, kAvaRobotButtonKeys;
import 'package:ava_gurlan/features/assistant/tour/ava_tour_model.dart';
import 'package:ava_gurlan/features/assistant/tour/ava_tour_overlay.dart';
import 'package:ava_gurlan/features/home/home_screen.dart' show homeViewerName;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';

const _all = {
  AvaTourStepId.wallet,
  AvaTourStepId.supermarket,
  AvaTourStepId.markets,
  AvaTourStepId.services,
  AvaTourStepId.transport,
  AvaTourStepId.plus,
  AvaTourStepId.robot,
};

void main() {
  group('қадамлар: buildAvaTourSteps (N динамик)', () {
    test('ҳамма бўлим кўринса — 7 қадам, бош экран тартибида', () {
      expect(buildAvaTourSteps(_all).map((s) => s.id).toList(), AvaTourStepId.values);
    });
    test('туманда ёпиқ бўлим (Супермаркет, Транспорт) — турда ҳам йўқ, тартиб сақланади', () {
      final ids = buildAvaTourSteps(_all.difference({AvaTourStepId.supermarket, AvaTourStepId.transport}))
          .map((s) => s.id)
          .toList();
      expect(ids, [
        AvaTourStepId.wallet,
        AvaTourStepId.markets,
        AvaTourStepId.services,
        AvaTourStepId.plus,
        AvaTourStepId.robot,
      ]);
    });
    test('робот ўчиқ — ⑦ қадам йўқ', () {
      expect(buildAvaTourSteps(_all.difference({AvaTourStepId.robot})).any((s) => s.id == AvaTourStepId.robot),
          isFalse);
    });
    test('⑦ қадам — робот тугмалари (эркин AI саволи эмас), амал тугмаси йўқ', () {
      final robot = kAvaTourSteps.last;
      expect(robot.id, AvaTourStepId.robot);
      expect(robot.ctaKey, isNull);
      final cyr = loadLang('uz_Cyrl');
      for (final b in ['Буюртмаларим', 'Пулим нимага ечилди', 'Бугун нима арзон', 'Қаердан олсам арзон?', "Бугун AVA'да",
        'Иловани таништир']) {
        expect(cyr['tour_s_robot_body']!.contains(b), isTrue, reason: b);
      }
      // Эга 2026-12-18: ⑦ матни робот варағидаги 6 тугманинг ЎЗ номларини ўша тартибда санайди (учала тилда).
      for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = loadLang(l);
        final body = m['tour_s_robot_body']!;
        var at = -1;
        for (final b in AvaRobotButton.values) {
          final i = body.indexOf('«${m[kAvaRobotButtonKeys[b]]}»');
          expect(i, greaterThan(at), reason: '$l: ${b.name} матнда ва тартибда');
          at = i;
        }
      }
    });
    test('амал фақат рўйхатдан ўтганга: меҳмонда «Рўйхатдан ўтиш»', () {
      final markets = kAvaTourSteps.firstWhere((s) => s.id == AvaTourStepId.markets);
      final sm = kAvaTourSteps.firstWhere((s) => s.id == AvaTourStepId.supermarket);
      expect(avaTourCtaIsRegister(markets, registered: false), isTrue);
      expect(avaTourCtaIsRegister(markets, registered: true), isFalse);
      expect(avaTourCtaIsRegister(sm, registered: false), isFalse);
    });
    // Эга 2026-12-19 (инвентаризация): ③ бозорни кўрсатиб оддий эълон шаклини очарди; ⑤ «Батафсил» — ҳайдовчи панели.
    test('амал очадиган оқим: ③ — бозорга маҳсулот, ⑤ — ҳайдовчи панели; амали бор ҳар қадамда оқим бор', () {
      expect(avaTourCtaTarget(AvaTourStepId.markets), AvaTourCtaTarget.marketProduct);
      expect(avaTourCtaTarget(AvaTourStepId.services), AvaTourCtaTarget.serviceAd);
      expect(avaTourCtaTarget(AvaTourStepId.transport), AvaTourCtaTarget.driverHub);
      expect(avaTourCtaTarget(AvaTourStepId.plus), AvaTourCtaTarget.myShop);
      for (final s in kAvaTourSteps) {
        expect(avaTourCtaTarget(s.id) != null, s.ctaKey != null, reason: s.id.name);
      }
    });
    test('⑤ тугма номи — ＋ даги «Ҳайдовчи бўлиш» билан бир хил (учала тилда)', () {
      for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = loadLang(l);
        expect(m['tour_s_transport_cta'], m['home_create_driver'], reason: l);
      }
      expect(loadLang('uz_Cyrl')['tour_s_transport_cta'], 'Ҳайдовчи бўлиш');
    });
    test('бош экран: ③ амали Аралаш «＋» шаклини очади, оддий эълон (`AdKind.ad`) эмас', () {
      final src = File('lib/features/home/home_screen.dart').readAsStringSync();
      final start = src.indexOf('case AvaTourCtaTarget.marketProduct:');
      final end = src.indexOf('case AvaTourCtaTarget.serviceAd:');
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      final block = src.substring(start, end);
      expect(block.contains('openNewProduct('), isTrue);
      expect(block.contains("'cheap_products_home'"), isTrue);
      expect(block.contains('AdKind.ad'), isFalse);
    });
  });

  group('бир марта: битта белги (янги ва янгиланган эски фойдаланувчи бир хил)', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));
    test('белги йўқ — кўрсатилади; бор — қайта ўзи чиқмайди', () {
      expect(shouldAutoShowAvaTour(seen: false), isTrue);
      expect(shouldAutoShowAvaTour(seen: true), isFalse);
    });
    test('markSeen дан кейин — ўзи қайта чиқмайди', () async {
      const s = AvaTourStore();
      expect(shouldAutoShowAvaTour(seen: await s.seen()), isTrue);
      await s.markSeen();
      expect(shouldAutoShowAvaTour(seen: await s.seen()), isFalse);
    });
    test('калитда бошқа турдаги қиймат — хато эмас, кўрилмаган деб ўқилади', () async {
      SharedPreferences.setMockInitialValues({AvaTourStore.kSeen: 'x'});
      expect(await const AvaTourStore().seen(), isFalse);
    });
  });

  group('қурилмадаги белгилар: AvaTourStore (Firestore ёзилмайди)', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));
    test('seen / done / persona', () async {
      const s = AvaTourStore();
      expect(await s.seen(), isFalse);
      expect(await s.done(), isFalse);
      expect(await s.persona(), isNull);
      await s.markSeen();
      await s.markDone();
      await s.savePersona(AvaTourPersona.drive);
      expect(await s.seen(), isTrue);
      expect(await s.done(), isTrue);
      expect(await s.persona(), AvaTourPersona.drive);
    });
    test('тур Firestore ишлатмайди', () {
      for (final f in ['ava_tour_model.dart', 'ava_tour_overlay.dart']) {
        final src = File('lib/features/assistant/tour/$f').readAsStringSync();
        expect(src.contains('cloud_firestore'), isFalse, reason: f);
      }
    });
  });

  group('шахсий йўналиш ва исм', () {
    test('«Сиз учун» калитлари (прототип MINE)', () {
      expect(avaTourMineKey(AvaTourPersona.save, AvaTourStepId.supermarket), 'tour_mine_save_sm');
      expect(avaTourMineKey(AvaTourPersona.sell, AvaTourStepId.plus), 'tour_mine_sell_plus');
      expect(avaTourMineKey(AvaTourPersona.drive, AvaTourStepId.transport), 'tour_mine_drive_transport');
      expect(avaTourMineKey(AvaTourPersona.all, AvaTourStepId.markets), isNull);
      expect(avaTourMineKey(null, AvaTourStepId.markets), isNull);
    });
    test('исмнинг биринчи сўзи', () {
      expect(avaTourFirstName('  Саййид абдулла '), 'Саййид');
      expect(avaTourFirstName(''), '');
    });
  });

  group('жойлашув: карточка элементни ёпмайди, робот чегарада', () {
    const size = Size(360, 780);
    const pad = EdgeInsets.only(top: 24, bottom: 16);
    final band = avaBubbleBand(size, pad);

    bool overlaps(AvaTourLayout l, Rect hole) {
      final top = l.cardTop ?? (l.cardBottom! - l.cardMaxHeight);
      final bottom = l.cardBottom ?? (l.cardTop! + l.cardMaxHeight);
      return top < hole.bottom && bottom > hole.top;
    }

    // Пастки меню / робот чегараси (пуфакча билан бир хил).
    final bottomLimit = size.height - pad.bottom - 150;

    test('элемент тепада — карточка пастида, робот карточка ИЧИДА (элементни ёпмайди), оралиқда', () {
      final hole = const Rect.fromLTWH(10, 90, 340, 130);
      final l = avaTourLayout(size: size, padding: pad, hole: hole, robot: true);
      expect(l.cardTop, isNotNull);
      expect(overlaps(l, hole), isFalse);
      expect(l.robot!.top, inInclusiveRange(band.top, band.bottom));
      // 2026-12-17 веб текшируви: робот элемент остида «Барча хизматлар» ҳаволасини ёпарди — энди карточка ичида.
      expect(l.robot, avaTourRobotInCard(l.cardTop!));
      expect(l.robot!.top, greaterThan(l.cardTop!));
      expect(l.robot!.left, greaterThan(kAvaTourCardSide));
      expect(l.robot!.overlaps(hole), isFalse);
    });
    test('карточка пастки менюга тушмайди: пастки чети ≤ экран − 150 px (2026-12-17: ④–⑤ да y≈829 эди)', () {
      for (final top in [60.0, 90.0, 200.0]) {
        for (final robot in [true, false]) {
          final hole = Rect.fromLTWH(10, top, 340, 120);
          final l = avaTourLayout(size: size, padding: pad, hole: hole, robot: robot);
          expect(l.cardTop, isNotNull, reason: 'top=$top');
          expect(l.cardTop! + l.cardMaxHeight, lessThanOrEqualTo(bottomLimit), reason: 'top=$top robot=$robot');
        }
      }
      // Саломлашиш ҳам.
      final g = avaTourLayout(size: size, padding: pad, hole: null, robot: true);
      expect(g.cardTop! + g.cardMaxHeight, lessThanOrEqualTo(bottomLimit));
    });
    test('элемент пастроқда, остида жой кам — карточка элемент ТЕПАСИДА', () {
      final hole = const Rect.fromLTWH(10, 420, 340, 120);
      final l = avaTourLayout(size: size, padding: pad, hole: hole, robot: true, cardHeight: 260);
      expect(l.cardBottom, isNotNull);
      expect(overlaps(l, hole), isFalse);
      expect(l.robot!.overlaps(hole), isFalse);
    });
    test('элемент пастда (＋ тугма) — карточка тепасида, робот карточка ичида ва пастки 150 px га кирмайди', () {
      final hole = const Rect.fromLTWH(140, 712, 80, 60);
      final unmeasured = avaTourLayout(size: size, padding: pad, hole: hole, robot: true);
      expect(unmeasured.cardBottom, isNotNull);
      expect(unmeasured.robot, isNull, reason: 'карточка ҳали ўлчанмаган — робот аввалги жойида кутади');
      final l = avaTourLayout(size: size, padding: pad, hole: hole, robot: true, cardHeight: 300);
      expect(overlaps(l, hole), isFalse);
      expect(l.robot, avaTourRobotInCard(l.cardBottom! - 300));
      expect(l.robot!.overlaps(hole), isFalse);
      expect(l.robot!.bottom, lessThanOrEqualTo(bottomLimit));
      expect(l.robot!.top, greaterThanOrEqualTo(band.top));
      // Жуда баланд карточка — энг катта баландлигигача қисқаради, робот барибир тепа 120 px га кирмайди.
      final tall = avaTourLayout(size: size, padding: pad, hole: hole, robot: true, cardHeight: 2000);
      expect(tall.robot!.top, greaterThanOrEqualTo(band.top));
    });
    test('роботсиз — робот йўқ, карточка барибир ёпмайди', () {
      final hole = const Rect.fromLTWH(10, 300, 340, 120);
      final l = avaTourLayout(size: size, padding: pad, hole: hole, robot: false);
      expect(l.robot, isNull);
      expect(overlaps(l, hole), isFalse);
    });
    test('саломлашиш — робот марказда, тепа 120 px дан пастда; карточка остида', () {
      final l = avaTourLayout(size: size, padding: pad, hole: null, robot: true);
      expect(l.robot!.center.dx, closeTo(size.width / 2, 0.5));
      expect(l.robot!.top, greaterThanOrEqualTo(120));
      expect(l.cardTop, greaterThanOrEqualTo(l.robot!.bottom));
    });
    test('жуда баланд элемент — ёритиш қисқаради, карточкага жой қолади', () {
      final tall = const Rect.fromLTWH(10, 90, 340, 1200);
      final clipped = avaTourClipHole(tall, size, pad, robot: true);
      expect(clipped.top, tall.top);
      expect(clipped.height, lessThan(tall.height));
      final l = avaTourLayout(size: size, padding: pad, hole: clipped, robot: true);
      expect(overlaps(l, clipped), isFalse);
      expect(l.cardMaxHeight, greaterThanOrEqualTo(kAvaTourCardMinSpace - 1));
    });
    test('⑦ қадам — робот ўз жойида, ёритиш унинг атрофида', () {
      final at = Rect.fromLTWH(size.width - 12 - kAvaBubbleSize, 500, kAvaBubbleSize, kAvaBubbleSize);
      final l = avaTourLayout(size: size, padding: pad, hole: null, robot: true, robotAt: at);
      expect(l.robot, at);
      expect(overlaps(l, at.inflate(kAvaTourHolePad)), isFalse);
    });
  });

  // v3 (эга 2026-12-17): «Робот кўрсатилган жойга сузиб борсин ва тушунтириш ойнаси роботнинг остидан очилсин …
  // робот ойнага тўлиқ жойлашиб турса». Лангар = [avaTourLayout] `robot`: робот аввал шу ерга сузади, кейин карточка
  // унинг остидан очилади ва робот карточканинг тепа қаторида тўлиқ ичида қолади.
  group('лангар (v3): робот элемент ёнида, карточка очиладиган томонда', () {
    const size = Size(360, 780);
    const pad = EdgeInsets.only(top: 24, bottom: 16);
    final band = avaBubbleBand(size, pad);
    final limit = avaTourCardBottomLimit(size, pad);
    const gap = 12.0;

    // Робот очилган карточка ичида: ён четлардан ичкарида, карточка тепасидан [kAvaTourRobotInset] пастда.
    void insideCard(Rect a, double cardTop, {String? reason}) {
      expect(a.left, greaterThanOrEqualTo(kAvaTourCardSide + kAvaTourRobotInset.dx - 0.01), reason: reason);
      expect(a.right, lessThanOrEqualTo(size.width - kAvaTourCardSide), reason: reason);
      expect(a.top, closeTo(cardTop + kAvaTourRobotInset.dy, 0.01), reason: reason);
    }

    test('остида жой бор — лангар элементнинг ШУНДОҚ ОСТИДА (12 + 6 px), элементни ёпмайди', () {
      const hole = Rect.fromLTWH(4, 84, 352, 132);
      final l = avaTourLayout(size: size, padding: pad, hole: hole, robot: true);
      final a = l.robot!;
      expect(l.cardTop, hole.bottom + gap);
      expect(a.top, hole.bottom + gap + kAvaTourRobotInset.dy);
      expect(a.overlaps(hole), isFalse);
      insideCard(a, l.cardTop!);
    });
    test('остида жой йўқ — лангар элемент ТЕПАСИДА (карточка ўлчангач), робот карточка тепасида, элементни ёпмайди', () {
      const hole = Rect.fromLTWH(4, 470, 352, 120);
      final unmeasured = avaTourLayout(size: size, padding: pad, hole: hole, robot: true);
      expect(unmeasured.cardBottom, hole.top - gap);
      expect(unmeasured.robot, isNull, reason: 'карточка баландлиги номаълум — робот аввалги жойида кутади');
      final l = avaTourLayout(size: size, padding: pad, hole: hole, robot: true, cardHeight: 240);
      final a = l.robot!;
      expect(a.bottom, lessThanOrEqualTo(hole.top - gap));
      expect(a.overlaps(hole), isFalse);
      insideCard(a, l.cardBottom! - 240);
    });
    test('чет: элемент экран тепасида (AppBar остида) — лангар тепа 120 px оралиғига кирмайди', () {
      const hole = Rect.fromLTWH(4, 20, 352, 50);
      final l = avaTourLayout(size: size, padding: pad, hole: hole, robot: true);
      expect(l.robot!.top, greaterThanOrEqualTo(band.top));
      expect(l.robot!.overlaps(hole), isFalse);
    });
    test('чет: элемент пастки менюда (＋) — лангар тепада, пастки 150 px га кирмайди', () {
      const hole = Rect.fromLTWH(140, 712, 80, 60);
      final l = avaTourLayout(size: size, padding: pad, hole: hole, robot: true, cardHeight: 280);
      final a = l.robot!;
      expect(a.bottom, lessThanOrEqualTo(limit));
      expect(a.bottom, lessThanOrEqualTo(hole.top));
      insideCard(a, l.cardBottom! - 280);
    });
    test('чет: элемент ўнгда ёки чапда — лангар доим карточканинг чап бошида (элемент билан тик оралиқда)', () {
      for (final left in [4.0, 200.0]) {
        final hole = Rect.fromLTWH(left, 84, 150, 90);
        final a = avaTourLayout(size: size, padding: pad, hole: hole, robot: true).robot!;
        expect(a.left, kAvaTourCardSide + kAvaTourRobotInset.dx);
        expect(a.top, greaterThan(hole.bottom));
      }
    });
    test('чет: жуда баланд элемент — ёритиш қисқаради, лангар қисқарган ёритиш остида', () {
      final hole = avaTourClipHole(const Rect.fromLTWH(4, 84, 352, 1400), size, pad, robot: true);
      final a = avaTourLayout(size: size, padding: pad, hole: hole, robot: true).robot!;
      expect(a.top, greaterThan(hole.bottom));
      expect(a.bottom, lessThanOrEqualTo(limit));
    });
    test('элемент экран бўйлаб (3 хил экран): бирор томонда жой бўлса лангар элементни ёпмайди, чегарада', () {
      for (final sz in const [Size(360, 780), Size(390, 844), Size(412, 915)]) {
        final b = avaBubbleBand(sz, pad);
        final lim = avaTourCardBottomLimit(sz, pad);
        final minTop = math.max(pad.top + 8, b.top - kAvaTourRobotInset.dy);
        for (var top = 0.0; top < sz.height - 40; top += 20) {
          for (final h in [40.0, 76.0, 120.0, 300.0]) {
            final hole = avaTourClipHole(Rect.fromLTWH(4, top, sz.width - 8, h), sz, pad, robot: true);
            // Иккала томонда ҳам жой < 160 px — камдан-кам (кичик экран, катта шрифт; бош экран элементни тепадан
            // ~64 px га суради): карточка энг кичик баландлигида, элементни қисман ёпиши мумкин — текширилмайди.
            final room = math.max(lim - hole.bottom - gap, hole.top - gap - minTop);
            if (room < 160) continue;
            for (final ch in [null, 200.0, 320.0]) {
              final l = avaTourLayout(size: sz, padding: pad, hole: hole, robot: true, cardHeight: ch);
              final why = '$sz top=$top h=$h card=$ch';
              final a = l.robot;
              if (a == null) {
                expect(l.cardBottom != null && ch == null, isTrue, reason: why);
                continue;
              }
              expect(a.overlaps(hole), isFalse, reason: why);
              expect(a.top, greaterThanOrEqualTo(b.top - 0.01), reason: why);
              expect(a.bottom, lessThanOrEqualTo(lim + 0.01), reason: why);
            }
          }
        }
      }
    });
    test('робот ўчиқ — лангар йўқ', () {
      final l = avaTourLayout(size: size, padding: pad, hole: const Rect.fromLTWH(4, 84, 352, 90), robot: false);
      expect(l.robot, isNull);
    });
  });

  // v4 (эга 2026-12-18, «2-вариант»): тепа чети бўйлаб нур чапдан ўнгга (~300 мс) → карточка пастга гиламдек ёйилади
  // (~500 мс), нур сўнади; йиғилиш — тескариси.
  group('карточка очилиши: нур → гилам (эга 2026-12-18)', () {
    test('вақтлар: нур ~300 мс, ёйилиш ~500 мс, очилиш = иккаласи; йиғилиш тезроқ; сузиш ~500–600 мс', () {
      expect(kAvaTourBeam.inMilliseconds, inInclusiveRange(250, 350));
      expect(kAvaTourUnroll.inMilliseconds, inInclusiveRange(450, 550));
      expect(kAvaTourCardOpen, kAvaTourBeam + kAvaTourUnroll);
      expect(kAvaTourCardClose, lessThan(kAvaTourCardOpen));
      expect(kAvaTourMove.inMilliseconds, inInclusiveRange(500, 600));
      expect(kAvaTourBeamHeight, inInclusiveRange(2, 3), reason: 'ингичка нур 2–3 px');
      expect(kAvaTourBeamShare, closeTo(300 / 800, 1e-9));
    });
    test('avaTourCardUnroll: аввал фақат нур (карточка ёпиқ), кейин ёйилиш ва нур сўниши; чегарадан ташқари — қисилади', () {
      final z = avaTourCardUnroll(0);
      expect((z.beam, z.unroll, z.beamOpacity), (0.0, 0.0, 1.0));
      // Нур ярмида — карточка ҳали ёйилмаган.
      final half = avaTourCardUnroll(kAvaTourBeamShare / 2);
      expect(half.beam, inExclusiveRange(0, 1));
      expect(half.unroll, 0);
      expect(half.beamOpacity, 1);
      // Нур тўлиқ — ёйилиш энди бошланади.
      final b = avaTourCardUnroll(kAvaTourBeamShare);
      expect((b.beam, b.unroll), (1.0, 0.0));
      // Ёйилиш ярмида — нур сўнмоқда.
      final mid = avaTourCardUnroll(kAvaTourBeamShare + (1 - kAvaTourBeamShare) / 2);
      expect(mid.beam, 1);
      expect(mid.unroll, inExclusiveRange(0, 1));
      expect(mid.beamOpacity, closeTo(1 - mid.unroll, 1e-12));
      final o = avaTourCardUnroll(1);
      expect((o.beam, o.unroll, o.beamOpacity), (1.0, 1.0, 0.0));
      var prev = z;
      for (var i = 1; i <= 40; i++) {
        final v = avaTourCardUnroll(i / 40);
        expect(v.beam, greaterThanOrEqualTo(prev.beam));
        expect(v.unroll, greaterThanOrEqualTo(prev.unroll));
        expect(v.beamOpacity, lessThanOrEqualTo(prev.beamOpacity));
        prev = v;
      }
      expect(avaTourCardUnroll(-1), z);
      expect(avaTourCardUnroll(2), o);
    });
    test('тур кодида эски кичрайиб-катталашиш (Transform.scale) йўқ — v4 гилам', () {
      final src = File('lib/features/assistant/tour/ava_tour_overlay.dart').readAsStringSync();
      expect(src.contains('Transform.scale('), isFalse);
      expect(src.contains('avaTourCardReveal'), isFalse);
    });
  });

  group('хира қатлам: ёритилган элемент очиқ (вебда ҳам)', () {
    const full = Rect.fromLTWH(0, 0, 390, 844);
    final rr = RRect.fromRectAndRadius(const Rect.fromLTWH(20, 100, 350, 90), const Radius.circular(kAvaTourHoleRadius));

    // 2026-12-17 веб текшируви: CanvasKit'да `Path.combine(difference)` тешик экран ичида бўлса кесмасди — элемент хира.
    test('битта even-odd йўл: тешик ичи бўялмайди, ташқариси бўялади', () {
      final p = avaTourScrimPath(full, rr);
      expect(p.fillType, PathFillType.evenOdd);
      expect(p.contains(const Offset(195, 145)), isFalse, reason: 'тешик маркази');
      expect(p.contains(const Offset(30, 110)), isFalse, reason: 'тешик бурчаги ичи');
      expect(p.contains(const Offset(195, 400)), isTrue);
      expect(p.contains(const Offset(5, 5)), isTrue);
      expect(p.contains(const Offset(195, 95)), isTrue, reason: 'тешикнинг тепасида');
    });
    test('painter шу йўлни хира рангда чизади', () {
      expect(
        (Canvas c) => AvaTourScrimPainter(hole: rr.outerRect).paint(c, full.size),
        paints
          ..path(
            color: kAvaTourDim,
            includes: const [Offset(195, 400), Offset(5, 5)],
            excludes: const [Offset(195, 145)],
          ),
      );
    });
    // ⑦ (эга 2026-12-18): хира қатлам, зарғалдоқ ҳалқа ва доира УМУМАН йўқ — саҳифа одатдагидек.
    test('⑦: dim 0 — ҳеч нарса чизилмайди (қатлам шаффоф, ҳалқа йўқ); оралиқ — хиралик ва нур камаяди', () {
      const ring = Rect.fromLTWH(280, 540, 95, 95);
      expect((Canvas c) => const AvaTourScrimPainter(hole: ring, dim: 0).paint(c, full.size), paintsNothing);
      expect((Canvas c) => const AvaTourScrimPainter(hole: null, dim: 0).paint(c, full.size), paintsNothing);
      final half = kAvaTourDim.withValues(alpha: kAvaTourDim.a * 0.5);
      expect(
        (Canvas c) => AvaTourScrimPainter(hole: rr.outerRect, dim: 0.5).paint(c, full.size),
        paints
          ..path(color: half)
          ..rrect()
          ..rrect(style: PaintingStyle.stroke, color: kAvaTourGlow.withValues(alpha: 0.5)),
      );
      expect(const AvaTourScrimPainter(hole: ring).shouldRepaint(const AvaTourScrimPainter(hole: ring, dim: 0)), isTrue);
    });
    test('тур кодида Path.combine йўқ (вебда бузуқ)', () {
      for (final f in Directory('lib/features/assistant/tour').listSync().whereType<File>()) {
        expect(f.readAsStringSync().contains('Path.combine('), isFalse, reason: f.path);
      }
    });
  });

  group('тур виджети', () {
    late List<AvaTourOutcome> outcomes;
    late List<AvaTourStepId?> stepsSeen;
    late ScrollController scroll;
    late Map<AvaTourStepId, GlobalKey> keys;

    Future<void> pumpTour(
      WidgetTester t, {
      bool registered = true,
      bool robot = true,
      Set<AvaTourStepId> visible = _all,
      Future<String?> Function()? adPrice,
      bool reduce = true,
    }) async {
      t.view.physicalSize = const Size(1080, 2340);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      outcomes = [];
      stepsSeen = [];
      scroll = ScrollController();
      addTearDown(scroll.dispose);
      keys = {for (final id in AvaTourStepId.values) id: GlobalKey(debugLabel: id.name)};
      Rect? rectOf(AvaTourStepId id) => avaTourRectOf(keys[id]!.currentContext);
      Future<void> scrollTo(AvaTourStepId id) async {
        if (id == AvaTourStepId.plus) return;
        final r = rectOf(id);
        if (r == null || !scroll.hasClients) return;
        final p = scroll.position;
        scroll.jumpTo((p.pixels + r.top - 90).clamp(p.minScrollExtent, p.maxScrollExtent).toDouble());
      }

      final config = AvaTourConfig(
        steps: buildAvaTourSteps(robot ? visible : visible.difference({AvaTourStepId.robot})),
        registered: registered,
        firstName: 'Ali',
        robot: robot,
        rectOf: rectOf,
        scrollTo: scrollTo,
        robotRect: (size, padding) =>
            Rect.fromLTWH(size.width - 12 - kAvaBubbleSize, 560, kAvaBubbleSize, kAvaBubbleSize),
        adPrice: adPrice,
        onStep: stepsSeen.add,
      );
      final d = JsonL10nDelegate();
      await t.pumpWidget(MaterialApp(
        locale: uzLatnLocale,
        supportedLocales: const [uzLatnLocale],
        localizationsDelegates: [
          d,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        // Анимациялар ўчиқ (робот тикери тўхтайди — pumpAndSettle тугайди); [reduce] `false` — кадрма-кадр текширув.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            // Бош экрандагидек — ҳамма бўлим бир устунда (дангаса қурилмайди).
            body: SingleChildScrollView(controller: scroll, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(key: keys[AvaTourStepId.wallet], height: 120),
              const SizedBox(height: 40),
              SizedBox(key: keys[AvaTourStepId.supermarket], height: 76),
              SizedBox(key: keys[AvaTourStepId.markets], height: 900),
              SizedBox(key: keys[AvaTourStepId.services], height: 300),
              SizedBox(key: keys[AvaTourStepId.transport], height: 200),
              const SizedBox(height: 900),
            ])),
            bottomNavigationBar: SizedBox(
              height: 60,
              child: Center(
                child: TextButton(
                  key: const ValueKey('start_tour'),
                  onPressed: () async => outcomes.add(await showAvaTour(context, config)),
                  child: SizedBox(key: keys[AvaTourStepId.plus], width: 48, height: 40),
                ),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.byKey(const ValueKey('start_tour')));
      if (reduce) {
        await t.pumpAndSettle();
      } else {
        // Робот тикери тўхтамайди — pumpAndSettle ўрнига биринчи кадрлар (route'нинг биринчи кадри offstage — Hero
        // ўлчови); қолгани тестнинг ўзида кадрма-кадр.
        await t.pump();
        await t.pump();
      }
    }

    String tr(String key) => loadLang('uz_Latn')[key]!;

    // Кадр ҳолати (v4): робот жойи, карточканинг ёйилиши (`unroll`), нур узунлиги ва кўриниши; карточка йўқ — 0.
    ({Rect robot, double unroll, double beam, double beamOpacity}) snap(WidgetTester t) {
      final robot = t.getRect(find.byKey(AvaTourView.robotKey));
      final reveal = find.byKey(AvaTourView.cardRevealKey);
      if (reveal.evaluate().isEmpty) return (robot: robot, unroll: 0.0, beam: 0.0, beamOpacity: 0.0);
      final b = t.widget<AvaTourBeam>(find.byKey(AvaTourView.beamKey));
      return (robot: robot, unroll: t.widget<AvaTourUnroll>(reveal).fraction, beam: b.fraction, beamOpacity: b.opacity);
    }

    // 16 мс кадрлар билан [n] кадр ёзиб олинади.
    Future<List<({Rect robot, double unroll, double beam, double beamOpacity})>> record(WidgetTester t, int n) async {
      final out = <({Rect robot, double unroll, double beam, double beamOpacity})>[];
      for (var k = 0; k < n; k++) {
        await t.pump(const Duration(milliseconds: 16));
        out.add(snap(t));
      }
      return out;
    }

    bool same(Rect a, Rect b) => (a.topLeft - b.topLeft).distance < 0.01;
    bool between(Rect r, Rect a, Rect b) =>
        !same(r, a) &&
        !same(r, b) &&
        r.top >= math.min(a.top, b.top) - 0.01 &&
        r.top <= math.max(a.top, b.top) + 0.01 &&
        r.left >= math.min(a.left, b.left) - 0.01 &&
        r.left <= math.max(a.left, b.left) + 0.01;

    AvaTourScrimPainter scrim(WidgetTester t) => t
        .widget<CustomPaint>(find.descendant(of: find.byKey(AvaTourView.scrimKey), matching: find.byType(CustomPaint)))
        .painter! as AvaTourScrimPainter;

    Future<void> settle(WidgetTester t) async {
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      await t.pumpAndSettle();
    }

    String counter(WidgetTester t) => t.widget<Text>(find.byKey(AvaTourView.counterKey)).data!;

    testWidgets('рўйхатдан ўтган: исм билан салом → савол → 7 қадам → якун; «Сиз учун» қатори', (t) async {
      await pumpTour(t);
      expect(find.text(tr('tour_greet_title_reg').replaceAll('{name}', 'Ali')), findsOneWidget);
      expect(find.byKey(AvaTourView.registerKey), findsNothing);
      expect(find.byKey(AvaTourView.robotKey), findsOneWidget);
      await t.tap(find.byKey(AvaTourView.startKey));
      await settle(t);
      expect(find.text(tr('tour_persona_title')), findsOneWidget);
      await t.tap(find.byKey(AvaTourView.personaKey(AvaTourPersona.sell)));
      await settle(t);
      expect(counter(t), '1 / 7');
      expect(stepsSeen.last, AvaTourStepId.wallet);
      for (var i = 2; i <= 7; i++) {
        await t.tap(find.byKey(AvaTourView.nextKey));
        await settle(t);
        expect(counter(t), '$i / 7');
        if (i == 3) expect(find.byKey(const ValueKey('ava_tour_mine')), findsOneWidget, reason: 'sell → ③ бозорлар');
        if (i == 4) expect(find.byKey(const ValueKey('ava_tour_mine')), findsNothing);
      }
      expect(find.text(tr('tour_btn_finish')), findsOneWidget);
      await t.tap(find.byKey(AvaTourView.nextKey));
      await settle(t);
      expect(find.text(tr('tour_finish_title')), findsOneWidget);
      await t.tap(find.byKey(AvaTourView.beginKey));
      await settle(t);
      expect(outcomes.single.end, AvaTourEnd.finished);
      expect(outcomes.single.persona, AvaTourPersona.sell);
      expect(stepsSeen.last, isNull, reason: 'тур тугагач ҳамён ушлаб турилмайди');
    });

    testWidgets('ёпиқ бўлимлар — N кичраяди («1 / 5»)', (t) async {
      await pumpTour(t, visible: _all.difference({AvaTourStepId.supermarket, AvaTourStepId.transport}));
      await t.tap(find.byKey(AvaTourView.startKey));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.personaSkipKey));
      await settle(t);
      expect(counter(t), '1 / 5');
    });

    testWidgets('карточка ёритилган элементни ёпмайди (ҳар қадамда)', (t) async {
      await pumpTour(t);
      await t.tap(find.byKey(AvaTourView.startKey));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.personaSkipKey));
      await settle(t);
      for (final id in [AvaTourStepId.wallet, AvaTourStepId.supermarket, AvaTourStepId.markets, AvaTourStepId.plus]) {
        for (var guard = 0; stepsSeen.last != id; guard++) {
          expect(guard, lessThan(8), reason: 'қадам $id га етиб бормади');
          await t.tap(find.byKey(AvaTourView.nextKey));
          await settle(t);
        }
        final el = avaTourRectOf(keys[id]!.currentContext)!;
        final card = t.getRect(find.byKey(AvaTourView.cardKey));
        // Баланд элемент (бозорлар) — ёритиш қисқаради; карточка камида элементнинг ёритилган тепа қисмини ёпмайди.
        final visibleTop = Rect.fromLTWH(el.left, el.top, el.width, math.min(el.height, 120));
        expect(card.overlaps(visibleTop), isFalse, reason: id.name);
      }
    });

    // 2026-12-17 веб текшируви: робот «Барча хизматлар»ни ва қўшни матнни ёпарди; ④–⑤ да карточка пастки менюга тушарди.
    testWidgets('робот карточка ичида (сарлавҳа ёнида) — ёритилган элементни ёпмайди; карточка пастки менюга тушмайди',
        (t) async {
      await pumpTour(t);
      await t.tap(find.byKey(AvaTourView.startKey));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.personaKey(AvaTourPersona.sell)));
      await settle(t);
      final screen = t.view.physicalSize / t.view.devicePixelRatio;
      for (final id in AvaTourStepId.values) {
        for (var guard = 0; stepsSeen.last != id; guard++) {
          expect(guard, lessThan(8), reason: 'қадам $id га етиб бормади');
          await t.tap(find.byKey(AvaTourView.nextKey));
          await settle(t);
        }
        final card = t.getRect(find.byKey(AvaTourView.cardKey));
        final robot = t.getRect(find.byKey(AvaTourView.robotKey));
        if (id == AvaTourStepId.robot) {
          // ⑦ — робот ўз жойида (ёритилгани шу), карточкада ўрин йўқ.
          expect(find.byKey(AvaTourView.robotSlotKey), findsNothing);
          expect(card.overlaps(robot), isFalse);
          continue;
        }
        final slot = t.getRect(find.byKey(AvaTourView.robotSlotKey));
        expect(robot.topLeft.dx, closeTo(slot.left, 0.5), reason: id.name);
        expect(robot.topLeft.dy, closeTo(slot.top, 0.5), reason: id.name);
        expect(card.contains(robot.topLeft) && card.contains(robot.bottomRight - const Offset(1, 1)), isTrue,
            reason: '${id.name}: робот карточка ичида');
        final el = avaTourRectOf(keys[id]!.currentContext)!;
        final visibleTop = Rect.fromLTWH(el.left, el.top, el.width, math.min(el.height, 120)).inflate(kAvaTourHolePad);
        expect(robot.overlaps(visibleTop), isFalse, reason: '${id.name}: робот элементни ёпмайди');
        if (id != AvaTourStepId.plus) {
          expect(card.bottom, lessThanOrEqualTo(screen.height - 150 + 0.5), reason: '${id.name}: пастки менюдан юқорида');
        } else {
          expect(card.bottom, lessThanOrEqualTo(el.top), reason: '＋ пастки менюда — карточка унинг тепасида');
        }
      }
    });

    // v4 (эга 2026-12-18, «2-вариант»): робот лангарга сузади → тепа чети бўйлаб нур чапдан ўнгга (~300 мс) → карточка
    // гиламдек пастга ёйилади (~500 мс), нур сўнади → робот карточка ичида. Йиғилиш — тескариси (карточка ўралади, нур
    // ўнгдан чапга қисқаради).
    bool closedF(({Rect robot, double unroll, double beam, double beamOpacity}) f) => f.unroll == 0 && f.beam == 0;
    bool openF(({Rect robot, double unroll, double beam, double beamOpacity}) f) => f.unroll == 1 && f.beamOpacity == 0;

    testWidgets('кетма-кетлик (анимация ёқиқ): гилам ўралади → робот сузади → нур → гилам ёйилади (кадрма-кадр)',
        (t) async {
      await pumpTour(t, reduce: false);
      final screen = t.view.physicalSize / t.view.devicePixelRatio;
      final rest = Rect.fromLTWH(screen.width - 12 - kAvaBubbleSize, 560, kAvaBubbleSize, kAvaBubbleSize);
      // Кириш: робот пуфакча жойидан саломлашиш жойига сузиб келади, карточка (нур ҳам) фақат шундан кейин.
      expect(same(snap(t).robot, rest), isTrue);
      final entry = await record(t, 140);
      final greet = entry.last.robot;
      expect(openF(entry.last), isTrue);
      final greetAt = entry.indexWhere((f) => same(f.robot, greet));
      expect(entry.any((f) => closedF(f) && between(f.robot, rest, greet)), isTrue, reason: 'сузиш кўринади');
      expect(entry.take(greetAt).every(closedF), isTrue, reason: 'робот етиб келгунча нур ва карточка йўқ');

      await t.tap(find.byKey(AvaTourView.startKey));
      await record(t, 30);
      await t.tap(find.byKey(AvaTourView.personaSkipKey));
      await record(t, 170);
      expect(counter(t), '1 / 7');

      for (final want in ['2 / 7', '3 / 7']) {
        final before = snap(t);
        expect(openF(before), isTrue);
        await t.tap(find.byKey(AvaTourView.nextKey));
        final rec = await record(t, 170);
        final after = rec.last;
        expect(counter(t), want);
        expect(openF(after), isTrue, reason: '$want: тўлиқ очиқ, нур сўнган');
        expect(same(after.robot, before.robot), isFalse, reason: '$want: робот кейинги лангарга кўчди');
        final closed = rec.indexWhere(closedF);
        final moved = rec.indexWhere((f) => !same(f.robot, before.robot));
        final arrived = rec.indexWhere((f) => same(f.robot, after.robot));
        final beamStart = rec.indexWhere((f) => f.beam > 0, arrived);
        final beamFull = rec.indexWhere((f) => f.beam == 1, beamStart);
        final unrollStart = rec.indexWhere((f) => f.unroll > 0, beamStart);
        final open = rec.indexWhere(openF, unrollStart);
        // 1) Йиғилиш (робот жойида): аввал гилам тепа чизиққа ўралади (нур қайта пайдо бўлади), кейин нур ўнгдан
        //    чапга қисқаради — ~520 мс.
        expect(closed * 16, inInclusiveRange(440, 640), reason: '$want: йиғилиш');
        final closing = rec.take(closed).toList();
        expect(closing.every((f) => same(f.robot, before.robot)), isTrue);
        final rolledUp = closing.indexWhere((f) => f.unroll == 0);
        expect(closing.take(rolledUp).any((f) => f.unroll > 0.1 && f.unroll < 0.9 && f.beam == 1), isTrue,
            reason: '$want: ярим ўралган гилам');
        expect(closing.skip(rolledUp).any((f) => f.beam > 0 && f.beam < 1 && f.unroll == 0), isTrue,
            reason: '$want: нур роботга қисқармоқда');
        // 2) Робот сузади (нур ва карточка йўқ) — ~600 мс.
        expect(moved, greaterThan(closed));
        expect((arrived - moved) * 16, inInclusiveRange(500, 700), reason: '$want: сузиш');
        expect(rec.sublist(moved, arrived).every((f) => closedF(f) && between(f.robot, before.robot, after.robot)),
            isTrue);
        // 3) Нур: чапдан ўнгга, карточка ҳали ёпиқ — ~300 мс.
        expect(beamStart, greaterThanOrEqualTo(arrived));
        expect((beamFull - beamStart + 1) * 16, inInclusiveRange(240, 380), reason: '$want: нур');
        final beamPhase = rec.sublist(beamStart, beamFull);
        expect(beamPhase.every((f) => f.unroll == 0 && f.beamOpacity == 1), isTrue);
        expect(beamPhase.any((f) => f.beam > 0.3 && f.beam < 0.8), isTrue, reason: '$want: нур ярмида');
        // 4) Гилам пастга ёйилади, нур сўнади — ~500 мс; ярим ёйилган кадрлар бор.
        expect(unrollStart, greaterThanOrEqualTo(beamFull));
        expect((open - unrollStart + 1) * 16, inInclusiveRange(420, 600), reason: '$want: ёйилиш');
        final unrollPhase = rec.sublist(unrollStart, open);
        expect(unrollPhase.every((f) => f.beam == 1 && (f.beamOpacity - (1 - f.unroll)).abs() < 1e-9), isTrue);
        expect(unrollPhase.any((f) => f.unroll > 0.3 && f.unroll < 0.8), isTrue, reason: '$want: ярим ёйилган');
        expect(rec.sublist(arrived).every((f) => same(f.robot, after.robot)), isTrue, reason: 'очилишда робот жойида');
        // Очиқ карточкада робот тепа қаторида (ўрнида), тўлиқ ичида; нур чизиғи — карточканинг тепа чети.
        final card = t.getRect(find.byKey(AvaTourView.cardKey));
        expect(card.contains(after.robot.topLeft) && card.contains(after.robot.bottomRight - const Offset(1, 1)), isTrue);
        expect(same(t.getRect(find.byKey(AvaTourView.robotSlotKey)), after.robot), isTrue);
        final beamBox = t.getRect(find.byKey(AvaTourView.beamKey));
        expect(beamBox.center.dy, closeTo(card.top, 0.5));
        expect(beamBox.left, closeTo(card.left, 0.5));
        expect(beamBox.width, closeTo(card.width, 0.5));
      }
      await t.tap(find.byKey(AvaTourView.closeKey));
      for (var k = 0; k < 20; k++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(outcomes.single.end, AvaTourEnd.closed);
      expect(find.byKey(AvaTourView.robotKey), findsNothing);
    });

    testWidgets('«ҳаракатни камайтириш» — сузиш ва очилиш йўқ: оралиқ кадрлар йўқ, ҳаммаси дарҳол', (t) async {
      await pumpTour(t);
      await t.tap(find.byKey(AvaTourView.startKey));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.personaSkipKey));
      await settle(t);
      final before = snap(t);
      await t.tap(find.byKey(AvaTourView.nextKey));
      final rec = await record(t, 30);
      final after = rec.last;
      expect(counter(t), '2 / 7');
      expect(same(after.robot, before.robot), isFalse);
      for (final f in rec) {
        expect(closedF(f) || openF(f), isTrue, reason: 'карточка ё ёпиқ, ё тўлиқ очиқ (нур ва ярим гилам йўқ)');
        expect(same(f.robot, before.robot) || same(f.robot, after.robot), isTrue, reason: 'робот сакраб ўтади');
      }
      expect(rec.indexWhere((f) => openF(f) && same(f.robot, after.robot)), lessThan(4));
    });

    // ⑦ (эга 2026-12-18): робот — ёритиладиган элементнинг ўзи: хира қатлам, зарғалдоқ ҳалқа ва доира УМУМАН йўқ
    // (саҳифа одатдагидек), робот ўз жойида, карточка кўринади (ичида робот йўқ).
    testWidgets('⑦: хиралаштириш йўқ (қатлам шаффоф, ҳалқа чизилмайди), робот ўз жойида, карточка роботсиз', (t) async {
      await pumpTour(t);
      await t.tap(find.byKey(AvaTourView.startKey));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.personaSkipKey));
      await settle(t);
      for (var guard = 0; stepsSeen.last != AvaTourStepId.robot; guard++) {
        expect(guard, lessThan(8));
        expect(scrim(t).dim, 1, reason: '${stepsSeen.last}: бошқа қадамларда хира + тешик');
        await t.tap(find.byKey(AvaTourView.nextKey));
        await settle(t);
      }
      final screen = t.view.physicalSize / t.view.devicePixelRatio;
      final rest = Rect.fromLTWH(screen.width - 12 - kAvaBubbleSize, 560, kAvaBubbleSize, kAvaBubbleSize);
      final robot = t.getRect(find.byKey(AvaTourView.robotKey));
      expect(same(robot, rest), isTrue, reason: 'робот ўз (пуфакча) жойида');
      final p = scrim(t);
      expect(p.dim, 0, reason: 'қатлам тўлиқ шаффоф');
      expect((Canvas c) => p.paint(c, screen), paintsNothing, reason: 'хира, ҳалқа ва доира чизилмайди');
      expect(find.byKey(AvaTourView.robotSlotKey), findsNothing);
      final card = t.getRect(find.byKey(AvaTourView.cardKey));
      expect(card.overlaps(robot), isFalse);
      expect(t.widget<AvaTourUnroll>(find.byKey(AvaTourView.cardRevealKey)).fraction, 1, reason: 'карточка кўринади');
      expect(find.text(tr('tour_s_robot_title')), findsOneWidget);
      // Якунга ўтса — хиралик қайтади.
      await t.tap(find.byKey(AvaTourView.nextKey));
      await settle(t);
      expect(scrim(t).dim, 1);
    });

    testWidgets('«Ўтказиб юбориш» ва «×»', (t) async {
      await pumpTour(t);
      await t.tap(find.byKey(AvaTourView.startKey));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.personaKey(AvaTourPersona.job)));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.nextKey));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.skipKey));
      await settle(t);
      expect(outcomes.single.end, AvaTourEnd.skipped);
      expect(outcomes.single.persona, AvaTourPersona.job);
      expect(find.byKey(AvaTourView.cardKey), findsNothing);

      await t.tap(find.byKey(const ValueKey('start_tour')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(AvaTourView.startKey));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.personaSkipKey));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.closeKey));
      await settle(t);
      expect(outcomes.last.end, AvaTourEnd.closed);
    });

    testWidgets('«Кейинроқ» ва «орқага» саломлашишда — later', (t) async {
      await pumpTour(t);
      await t.tap(find.byKey(AvaTourView.laterKey));
      await settle(t);
      expect(outcomes.single.end, AvaTourEnd.later);
      await t.tap(find.byKey(const ValueKey('start_tour')));
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await settle(t);
      expect(outcomes.last.end, AvaTourEnd.later);
    });

    testWidgets('меҳмон: умумий салом + [Рўйхатдан ўтиш]; «фақат рўйхатдан ўтганга» қадамда амал ўрнида ҳам', (t) async {
      await pumpTour(t, registered: false);
      expect(find.text(tr('tour_greet_title_guest')), findsOneWidget);
      expect(find.byKey(AvaTourView.registerKey), findsOneWidget);
      await t.tap(find.byKey(AvaTourView.startKey));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.personaSkipKey));
      await settle(t);
      // ① ҳамён — амал ҳаммага («Реклама бериш»).
      expect(find.text(tr('tour_s_wallet_cta')), findsOneWidget);
      await t.tap(find.byKey(AvaTourView.nextKey));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.nextKey));
      await settle(t);
      // ③ бозорлар — меҳмонга «Рўйхатдан ўтиш».
      expect(stepsSeen.last, AvaTourStepId.markets);
      expect(find.descendant(of: find.byKey(AvaTourView.ctaKey), matching: find.text(tr('tour_btn_register'))),
          findsOneWidget);
      await t.tap(find.byKey(AvaTourView.ctaKey));
      await settle(t);
      expect(outcomes.single.end, AvaTourEnd.register);
    });

    testWidgets('амал тугмаси — тур тугайди, қадам қайтади (бош экран мавжуд экранни очади)', (t) async {
      await pumpTour(t);
      await t.tap(find.byKey(AvaTourView.startKey));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.personaSkipKey));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.ctaKey));
      await settle(t);
      expect(outcomes.single.end, AvaTourEnd.cta);
      expect(outcomes.single.step, AvaTourStepId.wallet);
    });

    testWidgets('робот ўчиқ — роботсиз карточка, ⑦ қадамсиз', (t) async {
      await pumpTour(t, robot: false);
      expect(find.byKey(AvaTourView.robotKey), findsNothing);
      expect(find.byKey(AvaTourView.cardKey), findsOneWidget);
      await t.tap(find.byKey(AvaTourView.startKey));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.personaSkipKey));
      await settle(t);
      expect(counter(t), '1 / 6');
      expect(find.text(tr('tour_finish_sub')), findsNothing);
    });

    testWidgets('① реклама нархи — тарифдан ўқилган қиймат; йўқ бўлса рақамсиз матн', (t) async {
      await pumpTour(t, adPrice: () async => '30 000 сўм');
      await t.tap(find.byKey(AvaTourView.startKey));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.personaSkipKey));
      await settle(t);
      expect(t.widget<Text>(find.byKey(const ValueKey('ava_tour_sub'))).data,
          tr('tour_s_wallet_sub_price').replaceAll('{price}', '30 000 сўм'));
    });

    testWidgets('нарх йўқ — рақамсиз матн', (t) async {
      await pumpTour(t, adPrice: () async => null);
      await t.tap(find.byKey(AvaTourView.startKey));
      await settle(t);
      await t.tap(find.byKey(AvaTourView.personaSkipKey));
      await settle(t);
      expect(t.widget<Text>(find.byKey(const ValueKey('ava_tour_sub'))).data, tr('tour_s_wallet_sub'));
    });
  });

  group('бош экран уланиши (манба текшируви)', () {
    // CRLF (Windows checkout) ва LF — бир хил.
    final src = File('lib/features/home/home_screen.dart').readAsStringSync().replaceAll('\r\n', '\n');
    String body(String name) {
      final i = src.indexOf('Future<void> $name(');
      expect(i, greaterThan(0), reason: name);
      return src.substring(i, src.indexOf('\n  }\n', i));
    }

    test('навбат: splash/ойналар (жойлашув, оила, рағбат) → тур; «ёш ва жинс» ойнаси йўқ', () {
      final seq = body('_runFirstOpenSequence');
      final tour = seq.indexOf('_maybeAutoStartTour');
      expect(tour, greaterThan(0));
      expect(seq.indexOf('_locationAsk'), allOf(greaterThan(0), lessThan(tour)));
      expect(seq.indexOf('_familyPrompt'), allOf(greaterThan(0), lessThan(tour)));
      expect(seq.indexOf('_incentiveDone'), allOf(greaterThan(0), lessThan(tour)));
      expect(RegExp('_waitHomeIdle').allMatches(seq).length, greaterThanOrEqualTo(2));
      expect(src.contains('ProfileGate'), isFalse);
      // Навбат уланган: мавжуд ойналар Future'лари сақланади, рағбат тугаши белгиланади.
      expect(src.contains('_locationAsk = _askLocationOnce()'), isTrue);
      expect(src.contains('_familyPrompt = maybeShowFamilyPrompt(context)'), isTrue);
      expect(src.contains('_incentiveDone.complete()'), isTrue);
      expect(src.contains('unawaited(_runFirstOpenSequence())'), isTrue);
    });
    test('веб кўриниш `?ava_preview=tour`: ҳар сафар, қурилмага ёзилмайди', () {
      final auto = body('_maybeAutoStartTour');
      expect(auto.contains("_webPreview == 'tour'"), isTrue);
      expect(auto.contains('_startTour(preview: true)'), isTrue);
      final start = body('_startTour');
      expect(start.contains('if (auto && !preview) await store.markSeen()'), isTrue);
      expect(RegExp(r'if \(!preview\) \{\s*if \(persona != null\) unawaited\(store\.savePersona').hasMatch(start), isTrue);
    });
    test('бўш бош саҳифа: устида route йўқ, «Бош» таби, splash ёпиқ (TickerMode)', () {
      final i = src.indexOf('bool _homeIdleNow()');
      final idle = src.substring(i, src.indexOf('\n  }\n', i));
      expect(idle.contains('isCurrent'), isTrue);
      expect(idle.contains('AvaNavTab.home'), isTrue);
      expect(idle.contains('TickerMode'), isTrue);
    });
    test('тур пайтида одамчалар тўхтайди; ① да ҳамён ушлаб турилади; қайта очиш — AvaTourHub', () {
      expect(src.contains('crowdPaused: _crowdPaused'), isTrue);
      expect(src.contains('_searchResultsOpen.value || _tourActive.value'), isTrue);
      expect(src.contains('hold: _tourWalletHold'), isTrue);
      expect(src.contains('AvaTourHub.requests.addListener(_onTourRequested)'), isTrue);
      expect(src.contains('AvaTourHub.requests.removeListener(_onTourRequested)'), isTrue);
    });
    // 2026-12-17 веб текшируви: тур тугагач бош экран охирги қадам жойида қолиб кетарди.
    test('якун / «Ўтказиб юбориш» / «×» — бош экран силлиқ тепага қайтади; бошқа ҳолларда сурилмайди', () {
      for (final e in AvaTourEnd.values) {
        final expected = e == AvaTourEnd.finished || e == AvaTourEnd.skipped || e == AvaTourEnd.closed;
        expect(AvaTourOutcome(e).returnsHomeToTop, expected, reason: e.name);
      }
      final start = body('_startTour');
      expect(start.contains('if (outcome.returnsHomeToTop) unawaited(_tourScrollTo(AvaTourStepId.wallet))'), isTrue);
      // Тепага — мавжуд силлиқ сурилиш (animateTo; «ҳаракатни камайтириш» ёқиқ бўлса — jumpTo).
      final scroll = body('_tourScrollTo');
      expect(scroll.contains('target = pos.minScrollExtent'), isTrue);
      expect(scroll.contains('_homeScroll.animateTo('), isTrue);
    });
    // 2026-12-17 веб текшируви: ② да тўхтаган одамчалар ва гап ёритилган Супермаркет карточкаси устида қоларди.
    test('тур очиқ — одамчалар қатлами умуман кўринмайди (HomeCardsCrowdOverlay.hidden)', () {
      expect(src.contains('crowdHidden: _tourActive'), isTrue);
      final block = File('lib/features/home/widgets/home_markets_block.dart').readAsStringSync();
      expect(block.contains('hidden: widget.crowdHidden'), isTrue);
    });
    // 2026-12-17: users/{phone} ҳужжатида `name` йўқ — салом исмсиз чиқарди, қурилмада исм бор эди.
    test('исм: ҳужжатдаги исм; бўш бўлса — қурилмадаги (user_name); иккаласи бўш — исмсиз салом', () {
      expect(homeViewerName('Дилшод Каримов', 'Бошқа'), 'Дилшод Каримов');
      expect(homeViewerName('', 'Дилшод'), 'Дилшод');
      expect(homeViewerName('   ', ' Дилшод '), 'Дилшод');
      expect(homeViewerName(null, 'Дилшод'), 'Дилшод');
      expect(homeViewerName('', ''), '');
      expect(avaTourFirstName(homeViewerName('', '')), '');
      expect(src.contains('homeViewerName(user?.name, home.name)'), isTrue);
      expect(body('_startTour').contains('firstName: avaTourFirstName(_viewerName(_user, home))'), isTrue);
    });
    test('робот: ai_bubble ўчиқ — роботсиз; реклама нархи тарифдан (hardcode йўқ)', () {
      final start = body('_startTour');
      expect(start.contains('bubble.robotEnabled'), isTrue);
      final price = src.substring(src.indexOf('Future<String?> _tourAdPrice()'));
      expect(price.contains('AdPlacementIds.homeTopTicker'), isTrue);
      expect(price.substring(0, price.indexOf('\n  }\n')).contains(RegExp(r'\d{2} ?000')), isFalse);
    });
  });

  group('матнлар: 3 тилда, калитлар сони тенг', () {
    test('ҳар бир tour_ калити учала тилда бор ва {param}лари бир хил', () {
      final cyr = loadLang('uz_Cyrl');
      final lat = loadLang('uz_Latn');
      final ru = loadLang('ru');
      expect(cyr.length, lat.length);
      expect(cyr.length, ru.length);
      for (final m in [lat, ru]) {
        expect(m.keys.where((k) => k.startsWith('tour_')).toSet(), cyr.keys.where((k) => k.startsWith('tour_')).toSet());
      }
      final rx = RegExp(r'\{[a-z]+\}');
      for (final k in cyr.keys.where((k) => k.startsWith('tour_'))) {
        for (final m in [lat, ru]) {
          expect(m[k]?.trim().isNotEmpty, isTrue, reason: k);
          expect(rx.allMatches(m[k]!).map((x) => x[0]).toSet(), rx.allMatches(cyr[k]!).map((x) => x[0]).toSet(),
              reason: k);
        }
      }
      final specs = [
        for (final s in kAvaTourSteps) ...[s.titleKey, s.bodyKey, s.subKey, if (s.ctaKey != null) s.ctaKey!],
        kAvaTourWalletSubPriceKey,
        ...kAvaTourPersonaLabelKeys.values,
      ];
      for (final k in specs) {
        expect(cyr.containsKey(k), isTrue, reason: k);
      }
    });
  });
}
