// Иловани жонли таништириш (тур) — эга дизайни 2026-12-15 (прототип `ava_ai_7kun.html`), 2026-12-17: ⑦ — робот
// тугмалари. Қадамлар фақат туманда кўринадиган бўлимлар бўйича (N динамик), бир марта ўзи, қайта — «Иловани
// таништир»; карточка ёритилган элементни ёпмайди; робот ўчиқ — роботсиз.
import 'dart:io';
import 'dart:math' as math;

import 'package:ava_gurlan/features/assistant/floating/ava_bubble_overlay.dart' show avaBubbleBand, kAvaBubbleSize;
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
      for (final b in ['Буюртмаларим', 'Пулим нимага ечилди', 'Бугун нима арзон', "Бугун AVA'да", 'Иловани таништир']) {
        expect(cyr['tour_s_robot_body']!.contains(b), isTrue, reason: b);
      }
    });
    test('амал фақат рўйхатдан ўтганга: меҳмонда «Рўйхатдан ўтиш»', () {
      final markets = kAvaTourSteps.firstWhere((s) => s.id == AvaTourStepId.markets);
      final sm = kAvaTourSteps.firstWhere((s) => s.id == AvaTourStepId.supermarket);
      expect(avaTourCtaIsRegister(markets, registered: false), isTrue);
      expect(avaTourCtaIsRegister(markets, registered: true), isFalse);
      expect(avaTourCtaIsRegister(sm, registered: false), isFalse);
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
        // Анимациялар ўчиқ (робот тикери тўхтайди — pumpAndSettle тугайди).
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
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
      await t.pumpAndSettle();
    }

    String tr(String key) => loadLang('uz_Latn')[key]!;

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
