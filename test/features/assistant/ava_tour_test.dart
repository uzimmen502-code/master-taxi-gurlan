// Иловани жонли таништириш (тур) v2 — эга 2026-12-19 («намунани кўрдим, жуда яхши, тасдиқлайман»; намуна
// `ava_tour_v2.html`): ① саломлашиш → ②…⑦ (ҳар қадамда бир нечта бет, ҳар бет ўз жойини ёритади) → якун ва «Бугун
// нимадан бошлаймиз?» танлови. Нишони йўқ бет ўтказилади, ҳамма бети йўқ қадам ҳам (N динамик); карточка ёритилган
// жойни ёпмайди; робот ўчиқ — роботсиз, ⑦ сиз.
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

/// Бош экрандаги ҳамма жой кўринади (робот ҳам).
final _all = {...AvaTourTarget.values};

List<AvaTourTarget?> _targets(AvaTourStepSpec s) => [for (final p in s.pages) p.target];

/// Модел ишлатадиган ҳамма матн калитлари (тур қадамлари, саломлашиш, якун, танлов, варақ, схема, тариф) ва кўриниш /
/// бош экран тўғридан-тўғри ишлатадиганлари.
Set<String> _usedTourKeys() => {
      for (final p in kAvaTourGreetParas) p.key,
      for (final s in kAvaTourSteps) ...[
        s.titleKey,
        if (s.ctaKey != null) s.ctaKey!,
        for (final c in s.chips) c.labelKey,
        for (final pg in s.pages)
          for (final p in pg.paras)
            if (p.block == null) p.key,
      ],
      for (final p in kAvaTourFinaleParas) p.key,
      ...kAvaTourChoiceKeys.values,
      ...kAvaTourSheetItemKeys.values,
      ...kAvaTourDiagramKeys,
      kAvaTourTariffTitleKey,
      kAvaTourTariffLiveKey,
      kAvaTourTariffPerDayKey,
      ...kAvaTourTariffLevelKeys.values,
      ..._viewKeys,
      'tour_later_toast',
    };

/// `ava_tour_overlay.dart` да тўғридан-тўғри ёзилган калитлар.
const _viewKeys = [
  'tour_greet_eyebrow',
  'tour_greet_title_reg',
  'tour_greet_title_guest',
  'tour_btn_start',
  'tour_btn_later',
  'tour_btn_register',
  'tour_btn_finish',
  'tour_btn_begin',
  'tour_counter',
  'tour_shows',
  'tour_page',
  'tour_finish_eyebrow',
  'tour_finish_title',
  'tour_sheet_sub',
  'tour_expand',
  'tour_collapse',
  'tour_resize',
];

void main() {
  group('қадамлар ва бетлар (намуна STEPS)', () {
    test('②…⑦ — 6 қадам, бетлар сони ва ёритадиган жойлари намунадагидек', () {
      expect(kAvaTourSteps.map((s) => s.id).toList(), AvaTourStepId.values);
      expect(kAvaTourSteps.map((s) => s.pages.length).toList(), [3, 3, 3, 3, 5, 2]);
      expect(_targets(kAvaTourSteps[0]), [AvaTourTarget.search, AvaTourTarget.supermarket, AvaTourTarget.wholesale]);
      expect(_targets(kAvaTourSteps[1]), List.filled(3, AvaTourTarget.markets));
      expect(_targets(kAvaTourSteps[2]), List.filled(3, AvaTourTarget.services));
      expect(_targets(kAvaTourSteps[3]), [AvaTourTarget.ride, AvaTourTarget.transport, AvaTourTarget.transport]);
      expect(_targets(kAvaTourSteps[4]), [null, null, AvaTourTarget.plus, AvaTourTarget.ad, AvaTourTarget.wallet]);
      expect(_targets(kAvaTourSteps[5]), [AvaTourTarget.robot, AvaTourTarget.robot]);
    });
    test('⑥ 2-бетда схема, 4-бетда тариф жадвали (жумлалар орасида, намунадагидек)', () {
      final b = kAvaTourSteps[4];
      expect(b.pages[1].paras.map((p) => p.block).whereType<AvaTourBlock>(), [AvaTourBlock.diagram]);
      expect(b.pages[3].paras.map((p) => p.block).whereType<AvaTourBlock>(), [AvaTourBlock.tariff]);
      expect(b.pages[3].paras.first.style, AvaTourParaStyle.heading, reason: '«Бизнесингизни танитинг»');
      expect(b.pages[3].paras.last.style, AvaTourParaStyle.sub, reason: 'жонли тариф изоҳи');
    });
    test('buildAvaTourSteps: ҳамма жой бор — 6 қадам, 19 бет, N = 7', () {
      final s = buildAvaTourSteps(_all);
      expect(s.length, 6);
      expect(s.fold<int>(0, (n, x) => n + x.pages.length), 19);
      expect(avaTourCount(s), 7);
    });
    test('нишони йўқ бет ўтказилади (Улгуржи ёпиқ — ② да 2 бет); қадам қолади', () {
      final s = buildAvaTourSteps(_all.difference({AvaTourTarget.wholesale}));
      expect(_targets(s.first), [AvaTourTarget.search, AvaTourTarget.supermarket]);
      expect(avaTourCount(s), 7);
    });
    test('ҳамма бети йўқ қадам ўтказилади, N кичраяди («Эълон ва хизматлар» йўқ — ④ йўқ, N = 6)', () {
      final s = buildAvaTourSteps(_all.difference({AvaTourTarget.services}));
      expect(s.map((x) => x.id), isNot(contains(AvaTourStepId.skills)));
      expect(avaTourCount(s), 6);
    });
    test('робот ўчиқ — ⑦ йўқ; ёритишсиз бетлар доим қолади (чегара: ҳеч жой йўқ — фақат ⑥ 1–2)', () {
      expect(buildAvaTourSteps(_all.difference({AvaTourTarget.robot})).map((x) => x.id), isNot(contains(AvaTourStepId.ai)));
      final none = buildAvaTourSteps(const {});
      expect(none.map((x) => x.id), [AvaTourStepId.business]);
      expect(_targets(none.single), [null, null]);
      expect(avaTourCount(none), 2);
    });
    test('рақам белгиси: ①…⑦; 10 дан катта — оддий рақам', () {
      expect([for (var i = 1; i <= 7; i++) avaTourCircled(i)].join(), '①②③④⑤⑥⑦');
      expect(avaTourCircled(10), '⑩');
      expect(avaTourCircled(11), '11');
    });
  });

  group('амал ва танлов → мавжуд оқим (ягона жой)', () {
    test('қадам амаллари: ② Супермаркет, ③ бозорга маҳсулот, ④/⑤ варақ, ⑥ онлайн дўкон, ⑦ робот тугмалари', () {
      expect({for (final s in AvaTourStepId.values) s: avaTourCtaTarget(s)}, {
        AvaTourStepId.buy: AvaTourCtaTarget.supermarket,
        AvaTourStepId.markets: AvaTourCtaTarget.marketProduct,
        AvaTourStepId.skills: AvaTourCtaTarget.skillsSheet,
        AvaTourStepId.transport: AvaTourCtaTarget.transportSheet,
        AvaTourStepId.business: AvaTourCtaTarget.myShop,
        AvaTourStepId.ai: AvaTourCtaTarget.robotSheet,
      });
      for (final s in kAvaTourSteps) {
        expect(s.ctaKey, isNotNull, reason: s.id.name);
      }
    });
    test('меҳмонда «Рўйхатдан ўтиш»: ③–⑥ (ҳозирги қоида); ② ва ⑦ — ҳаммага', () {
      for (final s in kAvaTourSteps) {
        final reg = const {AvaTourStepId.markets, AvaTourStepId.skills, AvaTourStepId.transport, AvaTourStepId.business}
            .contains(s.id);
        expect(avaTourCtaIsRegister(s, registered: false), reg, reason: s.id.name);
        expect(avaTourCtaIsRegister(s, registered: true), isFalse, reason: s.id.name);
      }
    });
    test('варақлар (спец 5-банд): ④ — 5 банд, ⑤ — 6 банд, шу тартибда', () {
      expect(kAvaTourSheets[AvaTourCtaTarget.skillsSheet], [
        AvaTourSheetItem.service,
        AvaTourSheetItem.vacancies,
        AvaTourSheetItem.hire,
        AvaTourSheetItem.tutor,
        AvaTourSheetItem.homeCook,
      ]);
      expect(kAvaTourSheets[AvaTourCtaTarget.transportSheet], [
        AvaTourSheetItem.taxi,
        AvaTourSheetItem.intercity,
        AvaTourSheetItem.marshrut,
        AvaTourSheetItem.driver,
        AvaTourSheetItem.cargo,
        AvaTourSheetItem.courier,
      ]);
      expect(kAvaTourSheetItemKeys.keys.toSet(), AvaTourSheetItem.values.toSet());
      // «Ҳайдовчи бўлиш» — ＋ менюсидаги ном билан бир хил (учала тилда).
      for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = loadLang(l);
        expect(m['tour_sheet_driver'], m['home_create_driver'], reason: l);
      }
    });
    test('якундаги танлов (намуна CHOICES): 7 банд, оқими ва «рўйхатдан ўтганга»', () {
      expect({for (final p in AvaTourPersona.values) p: avaTourChoiceTarget(p)}, {
        AvaTourPersona.save: AvaTourCtaTarget.supermarket,
        AvaTourPersona.sell: AvaTourCtaTarget.marketProduct,
        AvaTourPersona.job: AvaTourCtaTarget.skillsSheet,
        AvaTourPersona.biz: AvaTourCtaTarget.myShop,
        AvaTourPersona.car: AvaTourCtaTarget.transportSheet,
        AvaTourPersona.cust: AvaTourCtaTarget.adCenter,
        AvaTourPersona.ai: AvaTourCtaTarget.robotSheet,
      });
      expect([for (final p in AvaTourPersona.values) if (avaTourChoiceNeedsRegistration(p)) p],
          [AvaTourPersona.sell, AvaTourPersona.job, AvaTourPersona.biz, AvaTourPersona.car]);
    });
    test('эга 12-19: охирги танлов — «AVA ёрдамчиси» («AVA AI ёрдамчиси» эмас); ҳамён — «кирим ва чиқимларингиз»', () {
      final cyr = loadLang('uz_Cyrl');
      expect(cyr['tour_choice_ai'], 'AVA ёрдамчиси');
      expect(cyr['tour_business_5_1'], contains('кирим ва чиқимларингиз'));
      expect(cyr['tour_business_5_1'], isNot(contains('тушумларингиз')));
    });
    test('бош экран: ③ амали Аралаш «＋» шаклини очади, оддий эълон (`AdKind.ad`) эмас', () {
      final src = File('lib/features/home/home_screen.dart').readAsStringSync();
      final start = src.indexOf('case AvaTourCtaTarget.marketProduct:');
      final end = src.indexOf('case AvaTourCtaTarget.skillsSheet:', start);
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      final block = src.substring(start, end);
      expect(block.contains('openNewProduct('), isTrue);
      expect(block.contains("'cheap_products_home'"), isTrue);
      expect(block.contains('AdKind.ad'), isFalse);
    });
  });

  group('қизиқиш (AvaTourPersona) ва қурилмадаги белгилар (Firestore ёзилмайди)', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));
    test('миграция: эски `drive` → car, `all` ва номаълум → йўқ; янги номлар — ўзи', () {
      expect(avaTourPersonaFromName('drive'), AvaTourPersona.car);
      expect(avaTourPersonaFromName('all'), isNull);
      expect(avaTourPersonaFromName('xyz'), isNull);
      expect(avaTourPersonaFromName(null), isNull);
      for (final p in AvaTourPersona.values) {
        expect(avaTourPersonaFromName(p.name), p);
      }
    });
    test('қурилмада сақланган эски қиймат ўқишда кўчирилади', () async {
      SharedPreferences.setMockInitialValues({AvaTourStore.kPersona: 'drive'});
      expect(await const AvaTourStore().persona(), AvaTourPersona.car);
      SharedPreferences.setMockInitialValues({AvaTourStore.kPersona: 'all'});
      expect(await const AvaTourStore().persona(), isNull);
    });
    test('seen / done / persona', () async {
      const s = AvaTourStore();
      expect(await s.seen(), isFalse);
      expect(await s.done(), isFalse);
      expect(await s.persona(), isNull);
      await s.markSeen();
      await s.markDone();
      await s.savePersona(AvaTourPersona.biz);
      expect(await s.seen(), isTrue);
      expect(await s.done(), isTrue);
      expect(await s.persona(), AvaTourPersona.biz);
    });
    test('бир марта: белги йўқ — кўрсатилади; бор — қайта ўзи чиқмайди; бузуқ қиймат — кўрилмаган', () async {
      expect(shouldAutoShowAvaTour(seen: false), isTrue);
      expect(shouldAutoShowAvaTour(seen: true), isFalse);
      SharedPreferences.setMockInitialValues({AvaTourStore.kSeen: 'x'});
      expect(await const AvaTourStore().seen(), isFalse);
    });
    test('тур Firestore ишлатмайди', () {
      for (final f in ['ava_tour_model.dart', 'ava_tour_overlay.dart']) {
        final src = File('lib/features/assistant/tour/$f').readAsStringSync();
        expect(src.contains('cloud_firestore'), isFalse, reason: f);
      }
    });
    test('якунгача етиб борилса — тугади ҳисобланади (танловсиз ҳам)', () {
      expect(const AvaTourOutcome(AvaTourEnd.later, reachedEnd: true).completed, isTrue);
      expect(const AvaTourOutcome(AvaTourEnd.later).completed, isFalse);
      expect(const AvaTourOutcome(AvaTourEnd.finished).completed, isTrue);
    });
    test('исмнинг биринчи сўзи', () {
      expect(avaTourFirstName('  Саййид абдулла '), 'Саййид');
      expect(avaTourFirstName(''), '');
    });
  });

  group('реклама тарифи жадвали (жонли тарифдан, hardcode йўқ)', () {
    String f(int v) => '$v сўм';
    test('уч даража — туман / вилоят / республика, шу тартибда', () {
      final rows = avaTourTariffRows(
        available: true,
        levels: const ['republic', 'district', 'region'],
        perDay: const {'district': 1000, 'region': 1000, 'republic': 5000},
        format: f,
      );
      expect(rows, [
        (level: 'district', price: '1000 сўм'),
        (level: 'region', price: '1000 сўм'),
        (level: 'republic', price: '5000 сўм'),
      ]);
    });
    test('сотилмайдиган даража ва 0 нарх — қатор йўқ; тариф ёпиқ — жадвал йўқ', () {
      expect(
        avaTourTariffRows(available: true, levels: const ['district'], perDay: const {'district': 0, 'region': 900}, format: f),
        isEmpty,
      );
      expect(
        avaTourTariffRows(
            available: true, levels: const ['region', 'republic'], perDay: const {'district': 700, 'region': 900}, format: f),
        [(level: 'region', price: '900 сўм')],
      );
      expect(
        avaTourTariffRows(available: false, levels: const ['district'], perDay: const {'district': 700}, format: f),
        isEmpty,
      );
      expect(avaTourTariffRows(available: true, levels: const [], perDay: const {}, format: f), isEmpty);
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

    final bottomLimit = size.height - pad.bottom - 150;

    test('элемент тепада — карточка пастида, робот карточка ИЧИДА (элементни ёпмайди), оралиқда', () {
      const hole = Rect.fromLTWH(10, 90, 340, 130);
      final l = avaTourLayout(size: size, padding: pad, hole: hole, robot: true);
      expect(l.cardTop, isNotNull);
      expect(overlaps(l, hole), isFalse);
      expect(l.robot!.top, inInclusiveRange(band.top, band.bottom));
      expect(l.robot, avaTourRobotInCard(l.cardTop!));
      expect(l.robot!.overlaps(hole), isFalse);
    });
    test('карточка пастки менюга тушмайди: пастки чети ≤ экран − 150 px', () {
      for (final top in [60.0, 90.0, 200.0]) {
        for (final robot in [true, false]) {
          final hole = Rect.fromLTWH(10, top, 340, 120);
          final l = avaTourLayout(size: size, padding: pad, hole: hole, robot: robot);
          expect(l.cardTop! + l.cardMaxHeight, lessThanOrEqualTo(bottomLimit), reason: 'top=$top robot=$robot');
        }
      }
      final g = avaTourLayout(size: size, padding: pad, hole: null, robot: true);
      expect(g.cardTop! + g.cardMaxHeight, lessThanOrEqualTo(bottomLimit));
    });
    test('элемент пастда (＋ тугма) — карточка тепасида, робот карточка ичида ва пастки 150 px га кирмайди', () {
      const hole = Rect.fromLTWH(140, 712, 80, 60);
      final unmeasured = avaTourLayout(size: size, padding: pad, hole: hole, robot: true);
      expect(unmeasured.cardBottom, isNotNull);
      expect(unmeasured.robot, isNull, reason: 'карточка ҳали ўлчанмаган — робот аввалги жойида кутади');
      final l = avaTourLayout(size: size, padding: pad, hole: hole, robot: true, cardHeight: 300);
      expect(overlaps(l, hole), isFalse);
      expect(l.robot, avaTourRobotInCard(l.cardBottom! - 300));
      expect(l.robot!.bottom, lessThanOrEqualTo(bottomLimit));
    });
    test('жуда баланд элемент — ёритиш қисқаради, карточкага жой қолади', () {
      const tall = Rect.fromLTWH(10, 90, 340, 1200);
      final clipped = avaTourClipHole(tall, size, pad, robot: true);
      expect(clipped.top, tall.top);
      expect(clipped.height, lessThan(tall.height));
      final l = avaTourLayout(size: size, padding: pad, hole: clipped, robot: true);
      expect(overlaps(l, clipped), isFalse);
    });
    test('⑦ — робот ўз жойида, ёритиш унинг атрофида; ёритишсиз бет — робот марказда, карточка остида', () {
      final at = Rect.fromLTWH(size.width - 12 - kAvaBubbleSize, 500, kAvaBubbleSize, kAvaBubbleSize);
      final l = avaTourLayout(size: size, padding: pad, hole: null, robot: true, robotAt: at);
      expect(l.robot, at);
      expect(overlaps(l, at.inflate(kAvaTourHolePad)), isFalse);
      final g = avaTourLayout(size: size, padding: pad, hole: null, robot: true);
      expect(g.robot!.center.dx, closeTo(size.width / 2, 0.5));
      expect(g.cardTop, greaterThanOrEqualTo(g.robot!.bottom));
    });
    test('элемент экран бўйлаб (3 хил экран): бирор томонда жой бўлса лангар элементни ёпмайди, чегарада', () {
      for (final sz in const [Size(360, 780), Size(390, 844), Size(412, 915)]) {
        final b = avaBubbleBand(sz, pad);
        final lim = avaTourCardBottomLimit(sz, pad);
        final minTop = math.max(pad.top + 8, b.top - kAvaTourRobotInset.dy);
        for (var top = 0.0; top < sz.height - 40; top += 20) {
          for (final h in [40.0, 76.0, 120.0, 300.0]) {
            final hole = avaTourClipHole(Rect.fromLTWH(4, top, sz.width - 8, h), sz, pad, robot: true);
            final room = math.max(lim - hole.bottom - 12, hole.top - 12 - minTop);
            if (room < 160) continue;
            for (final ch in [null, 200.0, 320.0]) {
              final l = avaTourLayout(size: sz, padding: pad, hole: hole, robot: true, cardHeight: ch);
              final a = l.robot;
              if (a == null) continue;
              expect(a.overlaps(hole), isFalse, reason: '$sz top=$top h=$h card=$ch');
              expect(a.bottom, lessThanOrEqualTo(lim + 0.01));
            }
          }
        }
      }
    });
  });

  group('карточка очилиши: нур → гилам (эга 2026-12-18)', () {
    test('вақтлар ва avaTourCardUnroll чегаралари', () {
      expect(kAvaTourCardOpen, kAvaTourBeam + kAvaTourUnroll);
      expect(kAvaTourCardClose, lessThan(kAvaTourCardOpen));
      final z = avaTourCardUnroll(0);
      expect((z.beam, z.unroll, z.beamOpacity), (0.0, 0.0, 1.0));
      final o = avaTourCardUnroll(1);
      expect((o.beam, o.unroll, o.beamOpacity), (1.0, 1.0, 0.0));
      expect(avaTourCardUnroll(-1), z);
      expect(avaTourCardUnroll(2), o);
    });
    test('тур кодида эски кичрайиб-катталашиш ва Path.combine йўқ', () {
      final src = File('lib/features/assistant/tour/ava_tour_overlay.dart').readAsStringSync();
      expect(src.contains('Transform.scale('), isFalse);
      expect(src.contains('Path.combine('), isFalse);
    });
    test('хира қатлам: битта even-odd йўл, тешик ичи бўялмайди; ⑦ — dim 0, ҳеч нарса чизилмайди', () {
      const full = Rect.fromLTWH(0, 0, 390, 844);
      final rr = RRect.fromRectAndRadius(const Rect.fromLTWH(20, 100, 350, 90), const Radius.circular(kAvaTourHoleRadius));
      final p = avaTourScrimPath(full, rr);
      expect(p.fillType, PathFillType.evenOdd);
      expect(p.contains(const Offset(195, 145)), isFalse);
      expect(p.contains(const Offset(195, 400)), isTrue);
      expect((Canvas c) => const AvaTourScrimPainter(hole: Rect.fromLTWH(280, 540, 95, 95), dim: 0).paint(c, full.size),
          paintsNothing);
    });
  });

  group('тур виджети', () {
    late List<AvaTourOutcome> outcomes;
    late List<AvaTourTarget?> seen;
    late ScrollController scroll;
    late Map<AvaTourTarget, GlobalKey> keys;

    Future<void> pumpTour(
      WidgetTester t, {
      bool registered = true,
      bool robot = true,
      Set<AvaTourTarget>? visible,
      Set<AvaTourTarget> missing = const {},
      Future<List<AvaTourTariffRow>> Function()? adTariff,
      bool Function(String module)? chipVisible,
      bool Function(AvaTourSheetItem item)? sheetItemVisible,
      bool startAtFinale = false,
      bool reduce = true,
    }) async {
      t.view.physicalSize = const Size(1080, 2340);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      outcomes = [];
      seen = [];
      scroll = ScrollController();
      addTearDown(scroll.dispose);
      keys = {for (final id in AvaTourTarget.values) id: GlobalKey(debugLabel: id.name)};
      Rect? rectOf(AvaTourTarget id) {
        if (missing.contains(id)) return null;
        final k = id == AvaTourTarget.ad ? keys[AvaTourTarget.wallet]! : keys[id]!;
        return avaTourRectOf(k.currentContext);
      }

      Future<void> scrollTo(AvaTourTarget id) async {
        if (id == AvaTourTarget.plus) return;
        final r = rectOf(id);
        if (r == null || !scroll.hasClients) return;
        final p = scroll.position;
        scroll.jumpTo((p.pixels + r.top - 90).clamp(p.minScrollExtent, p.maxScrollExtent).toDouble());
      }

      final v = visible ?? _all;
      final config = AvaTourConfig(
        steps: buildAvaTourSteps(robot ? v : v.difference({AvaTourTarget.robot})),
        registered: registered,
        firstName: 'Ali',
        robot: robot,
        rectOf: rectOf,
        scrollTo: scrollTo,
        robotRect: (size, padding) =>
            Rect.fromLTWH(size.width - 12 - kAvaBubbleSize, 560, kAvaBubbleSize, kAvaBubbleSize),
        adTariff: adTariff,
        onTarget: seen.add,
        chipVisible: chipVisible,
        sheetItemVisible: sheetItemVisible,
        startAtFinale: startAtFinale,
      );
      await t.pumpWidget(MaterialApp(
        locale: uzLatnLocale,
        supportedLocales: const [uzLatnLocale],
        localizationsDelegates: [
          JsonL10nDelegate(),
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SizedBox(key: keys[AvaTourTarget.wallet], height: 120),
                const SizedBox(height: 12),
                SizedBox(key: keys[AvaTourTarget.search], height: 48),
                SizedBox(key: keys[AvaTourTarget.supermarket], height: 76),
                SizedBox(key: keys[AvaTourTarget.markets], height: 900),
                SizedBox(key: keys[AvaTourTarget.wholesale], height: 76),
                SizedBox(key: keys[AvaTourTarget.services], height: 300),
                SizedBox(key: keys[AvaTourTarget.transport], height: 200, child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(key: keys[AvaTourTarget.ride], width: 160, height: 120),
                )),
                const SizedBox(height: 900),
              ]),
            ),
            bottomNavigationBar: SizedBox(
              height: 60,
              child: Center(
                child: TextButton(
                  key: const ValueKey('start_tour'),
                  onPressed: () async => outcomes.add(await showAvaTour(context, config)),
                  child: SizedBox(key: keys[AvaTourTarget.plus], width: 48, height: 40),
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
        await t.pump();
        await t.pump();
      }
    }

    String tr(String key) => loadLang('uz_Latn')[key]!;

    Future<void> settle(WidgetTester t) async {
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      await t.pumpAndSettle();
    }

    /// Босиш (карточка матни айланади — банд кўринмаса аввал айлантирилади, фойдаланувчи каби).
    Future<void> tap(WidgetTester t, Key k) async {
      await t.ensureVisible(find.byKey(k));
      await t.pumpAndSettle();
      await t.tap(find.byKey(k));
      await settle(t);
    }

    String counter(WidgetTester t) => t.widget<Text>(find.byKey(AvaTourView.counterKey)).data!;
    String title(WidgetTester t) => t.widget<Text>(find.byKey(AvaTourView.titleKey)).data!;

    /// Жорий бет (нуқталардаги чўзиқ нуқта); нуқта йўқ — -1.
    int page(WidgetTester t) {
      for (var k = 0; k < 6; k++) {
        if (find.byKey(ValueKey('ava_tour_dot_${k}_on')).evaluate().isNotEmpty) return k;
      }
      return -1;
    }

    int dots(WidgetTester t) =>
        find.descendant(of: find.byKey(AvaTourView.dotsKey), matching: find.byType(Container)).evaluate().length;

    /// [stepTitleKey] қадамининг [p]-бетигача «Кейинги».
    Future<void> goTo(WidgetTester t, String stepTitleKey, int p) async {
      for (var guard = 0; !(title(t) == tr(stepTitleKey) && page(t) == p); guard++) {
        expect(guard, lessThan(25), reason: '$stepTitleKey/$p га етиб бормади');
        await tap(t, AvaTourView.nextKey);
      }
    }

    Future<void> toFinale(WidgetTester t) async {
      for (var guard = 0; find.byKey(AvaTourView.beginKey).evaluate().isEmpty; guard++) {
        expect(guard, lessThan(25));
        await tap(t, AvaTourView.nextKey);
      }
    }

    testWidgets('рўйхатдан ўтган: салом («① Танишув», 1 / 7) → ②…⑦ бетлари → якун танлови → оқим ва қизиқиш', (t) async {
      await pumpTour(t);
      expect(title(t), tr('tour_greet_title_reg').replaceAll('{name}', 'Ali'));
      expect(counter(t), '1 / 7');
      expect(find.text('① ${tr('tour_greet_eyebrow')}'), findsOneWidget);
      expect(find.byKey(AvaTourView.registerKey), findsNothing);
      // Бошидаги «AVA'дан нима кутасиз?» саволи йўқ: «Бошлаймиз» дарҳол ② га.
      await tap(t, AvaTourView.startKey);
      expect(counter(t), '② 2 / 7');
      expect(title(t), tr('tour_buy_title'));
      expect(dots(t), 3);
      expect(page(t), 0);
      expect(seen.last, AvaTourTarget.search);
      expect(find.byKey(AvaTourView.chipsKey), findsOneWidget, reason: '1-бетда «Робот кўрсатади»');
      expect(find.byKey(AvaTourView.backKey), findsNothing, reason: 'биринчи бетда орқага йўқ');
      expect(find.byKey(AvaTourView.ctaKey), findsNothing, reason: 'амал — охирги бетда');
      await tap(t, AvaTourView.nextKey);
      expect(page(t), 1);
      expect(seen.last, AvaTourTarget.supermarket);
      expect(find.byKey(AvaTourView.chipsKey), findsNothing);
      // Орқага — олдинги бет.
      await tap(t, AvaTourView.backKey);
      expect(page(t), 0);
      expect(seen.last, AvaTourTarget.search);
      await goTo(t, 'tour_buy_title', 2);
      expect(seen.last, AvaTourTarget.wholesale);
      expect(find.descendant(of: find.byKey(AvaTourView.ctaKey), matching: find.text(tr('tour_buy_cta'))), findsOneWidget);
      // ③ га ўтиб, орқага — ② нинг охирги бети.
      await tap(t, AvaTourView.nextKey);
      expect(counter(t), '③ 3 / 7');
      await tap(t, AvaTourView.backKey);
      expect(counter(t), '② 2 / 7');
      expect(page(t), 2);
      await goTo(t, 'tour_ai_title', 1);
      expect(counter(t), '⑦ 7 / 7');
      expect(find.text(tr('tour_btn_finish')), findsOneWidget);
      await tap(t, AvaTourView.nextKey);
      // Якун: танлов қилинмагунча «Бошлаш» ёпиқ.
      expect(title(t), tr('tour_finish_title'));
      expect(seen.last, isNull, reason: 'якунда ҳамён ушлаб турилмайди');
      expect(t.widget<FilledButton>(find.byKey(AvaTourView.beginKey)).onPressed, isNull);
      for (final p in AvaTourPersona.values) {
        expect(find.byKey(AvaTourView.choiceKey(p)), findsOneWidget, reason: p.name);
      }
      expect(find.text(tr('tour_choice_ai')), findsOneWidget);
      await tap(t, AvaTourView.choiceKey(AvaTourPersona.save));
      await tap(t, AvaTourView.beginKey);
      final o = outcomes.single;
      expect(o.end, AvaTourEnd.finished);
      expect(o.persona, AvaTourPersona.save);
      expect(o.target, AvaTourCtaTarget.supermarket);
      expect(o.reachedEnd, isTrue);
      expect(o.completed, isTrue);
    });

    testWidgets('④ амали — тур ичида танлов варағи: «Бекор қилиш» карточкага қайтади; банд — оқим ва банд', (t) async {
      await pumpTour(t, sheetItemVisible: (i) => i != AvaTourSheetItem.hire);
      await tap(t, AvaTourView.startKey);
      await goTo(t, 'tour_skills_title', 2);
      expect(find.descendant(of: find.byKey(AvaTourView.ctaKey), matching: find.text(tr('tour_skills_cta'))),
          findsOneWidget);
      await tap(t, AvaTourView.ctaKey);
      expect(find.byKey(AvaTourView.sheetKey), findsOneWidget);
      // Модул ёпиқ банд (дарвоза) кўринмайди.
      expect(find.byKey(AvaTourView.sheetItemKey(AvaTourSheetItem.hire)), findsNothing);
      for (final i in [AvaTourSheetItem.service, AvaTourSheetItem.vacancies, AvaTourSheetItem.tutor, AvaTourSheetItem.homeCook]) {
        expect(find.byKey(AvaTourView.sheetItemKey(i)), findsOneWidget, reason: i.name);
      }
      await tap(t, AvaTourView.sheetCancelKey);
      expect(find.byKey(AvaTourView.sheetKey), findsNothing);
      expect(outcomes, isEmpty);
      await tap(t, AvaTourView.ctaKey);
      await tap(t, AvaTourView.sheetItemKey(AvaTourSheetItem.tutor));
      final o = outcomes.single;
      expect(o.end, AvaTourEnd.cta);
      expect(o.target, AvaTourCtaTarget.skillsSheet);
      expect(o.item, AvaTourSheetItem.tutor);
      expect(o.persona, isNull);
    });

    testWidgets('⑤ варағи — 6 банд; якунда «Автомобилимдан даромад олиш» → ўша варақ → банд, қизиқиш car', (t) async {
      await pumpTour(t);
      await tap(t, AvaTourView.startKey);
      await goTo(t, 'tour_transport_title', 2);
      await tap(t, AvaTourView.ctaKey);
      for (final i in kAvaTourSheets[AvaTourCtaTarget.transportSheet]!) {
        expect(find.byKey(AvaTourView.sheetItemKey(i)), findsOneWidget, reason: i.name);
      }
      await tap(t, AvaTourView.sheetCancelKey);
      await toFinale(t);
      await tap(t, AvaTourView.choiceKey(AvaTourPersona.car));
      await tap(t, AvaTourView.beginKey);
      expect(find.byKey(AvaTourView.sheetKey), findsOneWidget);
      await tap(t, AvaTourView.sheetItemKey(AvaTourSheetItem.courier));
      final o = outcomes.single;
      expect(o.end, AvaTourEnd.finished);
      expect(o.persona, AvaTourPersona.car);
      expect(o.target, AvaTourCtaTarget.transportSheet);
      expect(o.item, AvaTourSheetItem.courier);
    });

    testWidgets('нишон ўлчанмаса (кечикиб яширилди) — бет ўтказилади; орқага юрганда ҳам', (t) async {
      await pumpTour(t, missing: {AvaTourTarget.supermarket});
      await tap(t, AvaTourView.startKey);
      expect(seen.last, AvaTourTarget.search);
      await tap(t, AvaTourView.nextKey);
      expect(seen.last, AvaTourTarget.wholesale, reason: 'Супермаркет бети ўтказилди');
      expect(page(t), 2);
      await tap(t, AvaTourView.backKey);
      expect(seen.last, AvaTourTarget.search, reason: 'орқага ҳам ўтказилади');
      expect(page(t), 0);
    });

    testWidgets('ёпиқ бўлим — қадам йўқ, N кичраяди («② 2 / 6», ③ дан кейин ⑤)', (t) async {
      await pumpTour(t, visible: _all.difference({AvaTourTarget.services}));
      expect(counter(t), '1 / 6');
      await tap(t, AvaTourView.startKey);
      expect(counter(t), '② 2 / 6');
      await goTo(t, 'tour_markets_title', 2);
      await tap(t, AvaTourView.nextKey);
      expect(title(t), tr('tour_transport_title'));
      expect(counter(t), '④ 4 / 6');
    });

    testWidgets('«Робот кўрсатади» — фақат ҳудудда кўринадиган модуллар', (t) async {
      await pumpTour(t, chipVisible: (m) => m != 'wholesale_market');
      await tap(t, AvaTourView.startKey);
      expect(find.byKey(const ValueKey('ava_tour_chip_tour_chip_supermarket')), findsOneWidget);
      expect(find.byKey(const ValueKey('ava_tour_chip_tour_chip_search')), findsOneWidget, reason: 'модулсиз — доим');
      expect(find.byKey(const ValueKey('ava_tour_chip_tour_chip_wholesale')), findsNothing);
      // Бошқа қадамнинг 1-бетида ҳам ўз чиплари.
      await goTo(t, 'tour_transport_title', 0);
      expect(find.byKey(AvaTourView.chipsKey), findsOneWidget);
    });

    testWidgets('⑥: схема (2-бет), тариф жадвали жонли тарифдан (4-бет), ҳамён бетида ҳамён ушлаб турилади', (t) async {
      await pumpTour(t, adTariff: () async => const [
            (level: 'district', price: '1 000 сўм'),
            (level: 'republic', price: '5 000 сўм'),
          ]);
      await tap(t, AvaTourView.startKey);
      await goTo(t, 'tour_business_title', 0);
      expect(seen.last, isNull, reason: 'ёритишсиз бет');
      expect(find.byKey(AvaTourView.robotSlotKey), findsNothing, reason: 'робот карточка тепасида');
      await tap(t, AvaTourView.nextKey);
      expect(find.byKey(AvaTourView.diagramKey), findsOneWidget);
      for (final k in kAvaTourDiagramKeys) {
        expect(find.text(tr(k)), findsOneWidget, reason: k);
      }
      await goTo(t, 'tour_business_title', 3);
      expect(seen.last, AvaTourTarget.ad);
      expect(find.byKey(AvaTourView.tariffKey), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('ava_tour_tariff_district'))).data,
          tr('tour_tariff_per_day').replaceAll('{price}', '1 000 сўм'));
      expect(find.byKey(const ValueKey('ava_tour_tariff_region')), findsNothing);
      expect(find.byKey(AvaTourView.paraKey('tour_business_4_5')), findsOneWidget);
      await tap(t, AvaTourView.nextKey);
      expect(seen.last, AvaTourTarget.wallet);
    });

    testWidgets('тариф ўқилмаса — жадвалсиз матн (жумлалар олиб ташланмайди)', (t) async {
      await pumpTour(t, adTariff: () async => const []);
      await tap(t, AvaTourView.startKey);
      await goTo(t, 'tour_business_title', 3);
      expect(find.byKey(AvaTourView.tariffKey), findsNothing);
      for (var i = 1; i <= 5; i++) {
        expect(find.byKey(AvaTourView.paraKey('tour_business_4_$i')), findsOneWidget, reason: '4_$i');
      }
    });

    testWidgets('меҳмон: салом исмсиз + [Рўйхатдан ўтиш]; ③ амали ўрнида «Рўйхатдан ўтиш»', (t) async {
      await pumpTour(t, registered: false);
      expect(title(t), tr('tour_greet_title_guest'));
      expect(find.byKey(AvaTourView.registerKey), findsOneWidget);
      await tap(t, AvaTourView.startKey);
      await goTo(t, 'tour_buy_title', 2);
      expect(find.descendant(of: find.byKey(AvaTourView.ctaKey), matching: find.text(tr('tour_buy_cta'))), findsOneWidget,
          reason: '② — ҳаммага');
      await goTo(t, 'tour_markets_title', 2);
      expect(find.descendant(of: find.byKey(AvaTourView.ctaKey), matching: find.text(tr('tour_btn_register'))),
          findsOneWidget);
      await tap(t, AvaTourView.ctaKey);
      expect(outcomes.single.end, AvaTourEnd.register);
    });

    testWidgets('меҳмон якунда «Маҳсулотимни сотиш» — «Рўйхатдан ўтиш», қизиқиш сақланади', (t) async {
      await pumpTour(t, registered: false, startAtFinale: true);
      expect(title(t), tr('tour_finish_title'));
      await tap(t, AvaTourView.choiceKey(AvaTourPersona.sell));
      await tap(t, AvaTourView.beginKey);
      expect(outcomes.single.end, AvaTourEnd.register);
      expect(outcomes.single.persona, AvaTourPersona.sell);
      expect(outcomes.single.reachedEnd, isFalse, reason: '«Йўналиш танлаш»дан — тур кўрилмаган');
    });

    testWidgets('якунда «Кейинроқ» — танловсиз, лекин тур охиригача кўрилган', (t) async {
      await pumpTour(t);
      await tap(t, AvaTourView.startKey);
      await toFinale(t);
      await tap(t, AvaTourView.laterKey);
      expect(outcomes.single.end, AvaTourEnd.later);
      expect(outcomes.single.persona, isNull);
      expect(outcomes.single.completed, isTrue);
    });

    testWidgets('робот ўчиқ — роботсиз карточка, ⑦ ва «AVA ёрдамчиси» йўқ, роботга ишора жумлалари йўқ', (t) async {
      await pumpTour(t, robot: false);
      expect(find.byKey(AvaTourView.robotKey), findsNothing);
      expect(counter(t), '1 / 6');
      expect(find.byKey(AvaTourView.paraKey('tour_greet_sub')), findsNothing);
      await tap(t, AvaTourView.startKey);
      await goTo(t, 'tour_buy_title', 2);
      expect(find.byKey(AvaTourView.paraKey('tour_buy_3_2')), findsNothing);
      expect(find.byKey(AvaTourView.paraKey('tour_buy_3_1')), findsOneWidget);
      await toFinale(t);
      expect(find.byKey(AvaTourView.choiceKey(AvaTourPersona.ai)), findsNothing);
      expect(find.byKey(AvaTourView.choiceKey(AvaTourPersona.save)), findsOneWidget);
    });

    testWidgets('⑦: хиралаштириш йўқ, робот ўз жойида, карточка роботсиз; амал — робот тугмалари', (t) async {
      await pumpTour(t);
      await tap(t, AvaTourView.startKey);
      await goTo(t, 'tour_ai_title', 0);
      final scrim = t
          .widget<CustomPaint>(find.descendant(of: find.byKey(AvaTourView.scrimKey), matching: find.byType(CustomPaint)))
          .painter! as AvaTourScrimPainter;
      expect(scrim.dim, 0);
      expect(find.byKey(AvaTourView.robotSlotKey), findsNothing);
      final screen = t.view.physicalSize / t.view.devicePixelRatio;
      final rest = Rect.fromLTWH(screen.width - 12 - kAvaBubbleSize, 560, kAvaBubbleSize, kAvaBubbleSize);
      expect((t.getRect(find.byKey(AvaTourView.robotKey)).topLeft - rest.topLeft).distance, lessThan(0.01));
      await tap(t, AvaTourView.nextKey);
      await tap(t, AvaTourView.ctaKey);
      expect(outcomes.single.end, AvaTourEnd.cta);
      expect(outcomes.single.target, AvaTourCtaTarget.robotSheet);
    });

    testWidgets('карточка ёритилган жойни ёпмайди; робот карточка ичида (ҳар ёритиладиган бетда)', (t) async {
      await pumpTour(t);
      await tap(t, AvaTourView.startKey);
      final screen = t.view.physicalSize / t.view.devicePixelRatio;
      for (var guard = 0; find.byKey(AvaTourView.beginKey).evaluate().isEmpty; guard++) {
        expect(guard, lessThan(25));
        final target = seen.last;
        if (target != null && target != AvaTourTarget.robot) {
          final k = target == AvaTourTarget.ad ? keys[AvaTourTarget.wallet]! : keys[target]!;
          final el = avaTourRectOf(k.currentContext)!;
          final card = t.getRect(find.byKey(AvaTourView.cardKey));
          final visibleTop = Rect.fromLTWH(el.left, el.top, el.width, math.min(el.height, 120));
          expect(card.overlaps(visibleTop), isFalse, reason: target.name);
          final robot = t.getRect(find.byKey(AvaTourView.robotKey));
          final slot = t.getRect(find.byKey(AvaTourView.robotSlotKey));
          expect((robot.topLeft - slot.topLeft).distance, lessThan(0.5), reason: '${target.name}: робот ўрнида');
          // Карточка экранда; пастки меню чегарасидан (150 px) фақат тугмалар сиғмаганда ўтади (узун сарлавҳа, амал
          // тугмаси — [AvaTourCardFit] `floor`, аввалги тасдиқланган қоида) — тугмалар доим карточка ичида ва босилади.
          expect(card.bottom, lessThanOrEqualTo(screen.height - kAvaTourCardSide + 0.5), reason: target.name);
          final next = t.getRect(find.byKey(AvaTourView.nextKey));
          expect(next.bottom, lessThanOrEqualTo(card.bottom + 0.5), reason: target.name);
          expect(find.byKey(AvaTourView.nextKey).hitTestable(), findsOneWidget, reason: target.name);
        }
        await tap(t, AvaTourView.nextKey);
      }
    });

    testWidgets('«Ўтказиб юбориш», «×» ва саломлашишда «Кейинроқ» / «орқага»', (t) async {
      await pumpTour(t);
      await tap(t, AvaTourView.startKey);
      await tap(t, AvaTourView.nextKey);
      await tap(t, AvaTourView.skipKey);
      expect(outcomes.single.end, AvaTourEnd.skipped);
      expect(find.byKey(AvaTourView.cardKey), findsNothing);
      await t.tap(find.byKey(const ValueKey('start_tour')));
      await t.pumpAndSettle();
      await tap(t, AvaTourView.startKey);
      await tap(t, AvaTourView.closeKey);
      expect(outcomes.last.end, AvaTourEnd.closed);
      await t.tap(find.byKey(const ValueKey('start_tour')));
      await t.pumpAndSettle();
      await tap(t, AvaTourView.laterKey);
      expect(outcomes.last.end, AvaTourEnd.later);
      await t.tap(find.byKey(const ValueKey('start_tour')));
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await settle(t);
      expect(outcomes.last.end, AvaTourEnd.later);
    });

    testWidgets('«орқага» варақ очиқ бўлса — варақ ёпилади, тур қолади', (t) async {
      await pumpTour(t);
      await tap(t, AvaTourView.startKey);
      await goTo(t, 'tour_skills_title', 2);
      await tap(t, AvaTourView.ctaKey);
      await t.binding.handlePopRoute();
      await settle(t);
      expect(find.byKey(AvaTourView.sheetKey), findsNothing);
      expect(find.byKey(AvaTourView.cardKey), findsOneWidget);
      expect(outcomes, isEmpty);
    });

    // v4 (эга 2026-12-18): бет алмашганда ҳам — гилам ўралади → робот сузади → нур → гилам ёйилади.
    testWidgets('кетма-кетлик (анимация ёқиқ): бет алмашганда робот янги лангарга сузади, карточка қайта ёйилади',
        (t) async {
      await pumpTour(t, reduce: false);
      for (var k = 0; k < 140; k++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      await t.tap(find.byKey(AvaTourView.startKey));
      for (var k = 0; k < 170; k++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(counter(t), '② 2 / 7');
      final before = t.getRect(find.byKey(AvaTourView.robotKey));
      await t.tap(find.byKey(AvaTourView.nextKey));
      var sawClosed = false;
      var sawBetween = false;
      for (var k = 0; k < 170; k++) {
        await t.pump(const Duration(milliseconds: 16));
        final reveal = find.byKey(AvaTourView.cardRevealKey);
        final unroll = reveal.evaluate().isEmpty ? 0.0 : t.widget<AvaTourUnroll>(reveal).fraction;
        if (unroll == 0) sawClosed = true;
        if (sawClosed && unroll > 0.2 && unroll < 0.8) sawBetween = true;
      }
      final after = t.getRect(find.byKey(AvaTourView.robotKey));
      expect(page(t), 1);
      expect(sawClosed, isTrue, reason: 'карточка йиғилди');
      expect(sawBetween, isTrue, reason: 'карточка гиламдек ёйилди');
      expect((after.topLeft - before.topLeft).distance, greaterThan(1), reason: 'робот янги лангарга кўчди');
      await t.tap(find.byKey(AvaTourView.closeKey));
      for (var k = 0; k < 20; k++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(outcomes.single.end, AvaTourEnd.closed);
    });

    // ─── Катталаштириш (эга 2026-12-19 «маъқул, бошла»; намуна placeCard / wireGrips / act('expand')) ─────────
    Rect el(AvaTourTarget id) => avaTourRectOf((id == AvaTourTarget.ad ? keys[AvaTourTarget.wallet]! : keys[id]!).currentContext)!;
    // Экран 360×780 (padding 0): катта карточка — тепа 8, пасти — ўлчанган пастки меню («＋») тепасидан 8 юқори.
    ({double top, double height}) bigBox() =>
        avaTourBigCard(const Size(360, 780), EdgeInsets.zero, navTop: el(AvaTourTarget.plus).top);
    Rect card(WidgetTester t) => t.getRect(find.byKey(AvaTourView.cardKey));
    bool isBig(WidgetTester t) {
      final c = card(t);
      final b = bigBox();
      return (c.top - b.top).abs() < 0.5 && (c.height - b.height).abs() < 0.5;
    }

    String tooltip(WidgetTester t) => t.widget<IconButton>(find.byKey(AvaTourView.expandKey)).tooltip!;
    double? bodyFont(WidgetTester t, String key) => t.widget<Text>(find.byKey(AvaTourView.paraKey(key))).style?.fontSize;

    testWidgets('⤢ — катта (ҳолат қатори остидан пастки меню устигача, матн каттароқ); ⤡ — ихчам, жойни ёпмайди', (t) async {
      await pumpTour(t);
      await tap(t, AvaTourView.startKey);
      expect(find.byKey(AvaTourView.expandKey), findsOneWidget);
      expect(find.byKey(AvaTourView.gripKey), findsOneWidget);
      expect(tooltip(t), tr('tour_expand'));
      expect(isBig(t), isFalse);
      expect(bodyFont(t, 'tour_buy_1_1'), 13.5);
      await tap(t, AvaTourView.expandKey);
      expect(isBig(t), isTrue);
      expect(tooltip(t), tr('tour_collapse'));
      expect(bodyFont(t, 'tour_buy_1_1'), 14.5);
      expect(t.takeException(), isNull);
      // Катта ҳолатда ҳам тугмалар карточка ичида ва босилади; робот карточка ўрнида.
      expect(find.byKey(AvaTourView.nextKey).hitTestable(), findsOneWidget);
      final robot = t.getRect(find.byKey(AvaTourView.robotKey));
      expect((robot.topLeft - t.getRect(find.byKey(AvaTourView.robotSlotKey)).topLeft).distance, lessThan(0.5));
      await tap(t, AvaTourView.expandKey);
      expect(isBig(t), isFalse);
      expect(card(t).overlaps(el(AvaTourTarget.search)), isFalse, reason: 'ихчам — ёритилган жойни ёпмайди');
    });

    testWidgets('танлов тур охиригача сақланади; ёритишсиз бет ва якунда тугма/тутқич йўқ; янги тур — ихчам', (t) async {
      await pumpTour(t);
      expect(find.byKey(AvaTourView.expandKey), findsNothing, reason: 'салом');
      await tap(t, AvaTourView.startKey);
      await tap(t, AvaTourView.expandKey);
      await tap(t, AvaTourView.nextKey);
      expect(page(t), 1);
      expect(isBig(t), isTrue, reason: 'кейинги бет ҳам катта');
      await goTo(t, 'tour_markets_title', 0);
      expect(isBig(t), isTrue, reason: 'кейинги қадам ҳам катта');
      await goTo(t, 'tour_business_title', 0);
      expect(find.byKey(AvaTourView.expandKey), findsNothing, reason: 'ёритишсиз бет');
      expect(find.byKey(AvaTourView.gripKey), findsNothing);
      expect(isBig(t), isFalse);
      await goTo(t, 'tour_business_title', 2);
      expect(isBig(t), isTrue, reason: 'ёритиладиган бетда яна катта');
      await toFinale(t);
      expect(find.byKey(AvaTourView.expandKey), findsNothing, reason: 'якун');
      await tap(t, AvaTourView.closeKey);
      await t.tap(find.byKey(const ValueKey('start_tour')));
      await t.pumpAndSettle();
      await tap(t, AvaTourView.startKey);
      expect(isBig(t), isFalse, reason: 'янги тур — ихчам');
      expect(tooltip(t), tr('tour_expand'));
    });

    testWidgets('тутқич (карточка жой остида — тепа четда): тортиш юқорига — катта, пастга — ихчам; озгина — қайтади',
        (t) async {
      await pumpTour(t);
      await tap(t, AvaTourView.startKey);
      final c0 = card(t);
      final grip = t.getRect(find.byKey(AvaTourView.gripKey));
      expect(grip.center.dy, lessThan(c0.top + kAvaTourGripHeight + 0.5), reason: 'тепа четда');
      // Озгина (ўртагача етмайди) — ихчамга қайтади.
      await t.drag(find.byKey(AvaTourView.gripKey), const Offset(0, -40));
      await settle(t);
      expect(isBig(t), isFalse);
      expect((card(t).top - c0.top).abs(), lessThan(1));
      // Ўртадан ўтиб — катта.
      await t.drag(find.byKey(AvaTourView.gripKey), const Offset(0, -500));
      await settle(t);
      expect(isBig(t), isTrue);
      // Катта ҳолатда тутқич тепада; пастга тортиш — ихчам.
      expect(t.getRect(find.byKey(AvaTourView.gripKey)).center.dy, lessThan(bigBox().top + kAvaTourGripHeight + 0.5));
      await t.drag(find.byKey(AvaTourView.gripKey), const Offset(0, 500));
      await settle(t);
      expect(isBig(t), isFalse);
      expect(card(t).overlaps(el(AvaTourTarget.search)), isFalse);
    });

    testWidgets('тутқич (карточка жой тепасида — пастки четда, ＋): пастга тортиш — катта; тегиш — алмаштиради',
        (t) async {
      await pumpTour(t);
      await tap(t, AvaTourView.startKey);
      await goTo(t, 'tour_business_title', 2);
      expect(seen.last, AvaTourTarget.plus);
      final c0 = card(t);
      final grip = t.getRect(find.byKey(AvaTourView.gripKey));
      expect(grip.center.dy, greaterThan(c0.bottom - kAvaTourGripHeight - 0.5), reason: 'пастки четда (＋ томонида)');
      await t.drag(find.byKey(AvaTourView.gripKey), const Offset(0, 400));
      await settle(t);
      expect(isBig(t), isTrue);
      // Тегиш (қимирламасдан) — алмаштиради.
      await tap(t, AvaTourView.gripKey);
      expect(isBig(t), isFalse);
      expect(card(t).bottom, lessThanOrEqualTo(el(AvaTourTarget.plus).top), reason: 'ихчам — ＋ ни ёпмайди');
      await tap(t, AvaTourView.gripKey);
      expect(isBig(t), isTrue);
    });

    testWidgets('тортиш — бармоқ билан жонли (оралиқ баландлик); энг кичигида ҳам сарлавҳа ва тугмалар сиғади', (t) async {
      await pumpTour(t);
      await tap(t, AvaTourView.startKey);
      final c0 = card(t);
      final g = await t.startGesture(t.getCenter(find.byKey(AvaTourView.gripKey)));
      await g.moveBy(const Offset(0, -30));
      await t.pump();
      await g.moveBy(const Offset(0, -60));
      await t.pump();
      final mid = card(t);
      expect(mid.height, greaterThan(c0.height + 40));
      expect((mid.bottom - c0.bottom).abs(), lessThan(1), reason: 'пастки чет жойида');
      await g.moveBy(const Offset(0, 900));
      await t.pump();
      expect(t.takeException(), isNull, reason: 'тошиш йўқ');
      final low = card(t);
      expect(low.height, greaterThanOrEqualTo(kAvaTourGripMin));
      expect(low.height, lessThan(c0.height));
      expect(t.getRect(find.byKey(AvaTourView.nextKey)).bottom, lessThanOrEqualTo(low.bottom + 0.5));
      await g.up();
      await settle(t);
      expect(isBig(t), isFalse);
    });

    testWidgets('⑦: катта ҳолатда робот карточка ўрнига киради; ихчамда — ўз жойига қайтади', (t) async {
      await pumpTour(t);
      await tap(t, AvaTourView.startKey);
      await goTo(t, 'tour_ai_title', 0);
      expect(find.byKey(AvaTourView.robotSlotKey), findsNothing);
      await tap(t, AvaTourView.expandKey);
      expect(isBig(t), isTrue);
      final slot = t.getRect(find.byKey(AvaTourView.robotSlotKey));
      expect((t.getRect(find.byKey(AvaTourView.robotKey)).topLeft - slot.topLeft).distance, lessThan(0.5));
      await tap(t, AvaTourView.expandKey);
      final screen = t.view.physicalSize / t.view.devicePixelRatio;
      final rest = Rect.fromLTWH(screen.width - 12 - kAvaBubbleSize, 560, kAvaBubbleSize, kAvaBubbleSize);
      expect((t.getRect(find.byKey(AvaTourView.robotKey)).topLeft - rest.topLeft).distance, lessThan(0.5));
    });

    testWidgets('ёпишиш анимацияси: оралиқ кадрлар бор; «ҳаракатни камайтириш»да — дарҳол', (t) async {
      for (final reduce in [false, true]) {
        await pumpTour(t, reduce: reduce);
        for (var k = 0; k < 140; k++) {
          await t.pump(const Duration(milliseconds: 16));
        }
        await t.tap(find.byKey(AvaTourView.startKey));
        for (var k = 0; k < 170; k++) {
          await t.pump(const Duration(milliseconds: 16));
        }
        final h0 = card(t).height;
        await t.tap(find.byKey(AvaTourView.expandKey));
        await t.pump();
        await t.pump(const Duration(milliseconds: 80));
        final mid = card(t).height;
        if (reduce) {
          expect(isBig(t), isTrue, reason: 'дарҳол');
        } else {
          expect(mid, greaterThan(h0 + 1));
          expect(mid, lessThan(bigBox().height - 1), reason: 'оралиқ кадр');
        }
        for (var k = 0; k < 30; k++) {
          await t.pump(const Duration(milliseconds: 16));
        }
        expect(isBig(t), isTrue, reason: 'reduce=$reduce');
        await t.tap(find.byKey(AvaTourView.closeKey));
        for (var k = 0; k < 20; k++) {
          await t.pump(const Duration(milliseconds: 16));
        }
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('кириш имкони: тугма ва тутқич номлари (Semantics), тутқич клавиатурада фокус олади', (t) async {
      final h = t.ensureSemantics();
      await pumpTour(t);
      await tap(t, AvaTourView.startKey);
      expect(find.bySemanticsLabel(tr('tour_resize')), findsOneWidget);
      expect(find.byTooltip(tr('tour_expand')), findsOneWidget);
      final ink = t.widget<InkWell>(find.descendant(of: find.byKey(AvaTourView.gripKey), matching: find.byType(InkWell)));
      expect(ink.canRequestFocus, isTrue);
      expect(ink.onTap, isNotNull);
      h.dispose();
    });

    testWidgets('катта карточка пастки меню («＋») устигача; меню ўлчанмаса — захира жой ва NAV_UNMEASURED (бир марта)',
        (t) async {
      await pumpTour(t);
      await tap(t, AvaTourView.startKey);
      await tap(t, AvaTourView.expandKey);
      expect(card(t).bottom, closeTo(el(AvaTourTarget.plus).top - kAvaTourNavGap, 0.5), reason: 'ўлчанган менюгача');
      await tap(t, AvaTourView.closeKey);

      final logs = <String>[];
      final orig = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) {
        if (m != null && m.contains('NAV_UNMEASURED')) logs.add(m);
      };
      try {
        await pumpTour(t, missing: {AvaTourTarget.plus});
        await tap(t, AvaTourView.startKey);
        await tap(t, AvaTourView.expandKey);
        final b = avaTourBigCard(const Size(360, 780), EdgeInsets.zero);
        expect(card(t).top, closeTo(b.top, 0.5));
        expect(card(t).bottom, closeTo(780 - kAvaTourNavBand - kAvaTourNavGap, 0.5), reason: 'захира');
        await tap(t, AvaTourView.nextKey);
        expect(card(t).bottom, closeTo(780 - kAvaTourNavBand - kAvaTourNavGap, 0.5));
      } finally {
        debugPrint = orig;
      }
      expect(logs, hasLength(1), reason: 'журналда бир марта: $logs');
    });
  });

  group('катталаштириш — соф ҳисоб', () {
    test('катта карточка: ҳолат қатори остидан пастки меню устигача', () {
      const pad = EdgeInsets.only(top: 24, bottom: 16);
      final b = avaTourBigCard(const Size(360, 780), pad);
      expect(b.top, 32);
      expect(b.top + b.height, 780 - 16 - kAvaTourNavBand - kAvaTourNavGap, reason: 'меню ўлчанмаган — захира');
      final m = avaTourBigCard(const Size(360, 780), pad, navTop: 690);
      expect(m.top, 32);
      expect(m.top + m.height, 690 - kAvaTourNavGap, reason: 'ўлчанган меню устигача');
      expect(avaTourBigCard(const Size(360, 200), pad).height, kAvaTourGripMin, reason: 'жуда паст экран — энг кичиги');
    });
    test('пастки меню тепаси «＋» дан: ишончсиз ўлчов — null (захира)', () {
      const size = Size(360, 780);
      const pad = EdgeInsets.only(top: 24, bottom: 16);
      expect(avaTourNavTop(const Rect.fromLTWH(144, 700, 72, 64), size, pad), 700);
      expect(avaTourNavTop(null, size, pad), isNull);
      expect(avaTourNavTop(Rect.zero, size, pad), isNull, reason: 'бўш');
      expect(avaTourNavTop(const Rect.fromLTWH(144, 780, 72, 64), size, pad), isNull, reason: 'экрандан ташқарида');
      final lowest = 24 + 8 + kAvaTourGripMin + kAvaTourNavGap;
      expect(avaTourNavTop(Rect.fromLTWH(144, lowest, 72, 64), size, pad), lowest, reason: 'чегара — энг кичик карточка');
      expect(avaTourNavTop(Rect.fromLTWH(144, lowest - 1, 72, 64), size, pad), isNull, reason: 'жой қолмайди');
    });
    test('тортилган баландлик: тепа тутқич юқорига / пастки тутқич пастга — катталашади; чегарада', () {
      expect(avaTourDragHeight(300, -100, topEdge: true, max: 700), 400);
      expect(avaTourDragHeight(300, 100, topEdge: true, max: 700), 200);
      expect(avaTourDragHeight(300, 100, topEdge: false, max: 700), 400);
      expect(avaTourDragHeight(300, -1000, topEdge: true, max: 700), 700);
      expect(avaTourDragHeight(300, 1000, topEdge: true, max: 700), kAvaTourGripMin);
      expect(avaTourDragHeight(300, 1000, topEdge: true, max: 700, min: 220), 220, reason: 'сарлавҳа + тугмалар');
      expect(avaTourDragHeight(300, -1000, topEdge: false, max: 700, min: 220), 220);
    });
    test('ёпишиш: ихчам ва катта ўртасидан катта — катта (чегара — ихчам)', () {
      expect(avaTourSnapBig(height: 501, compact: 300, big: 700), isTrue);
      expect(avaTourSnapBig(height: 500, compact: 300, big: 700), isFalse, reason: 'роппа-роса ўрта — ихчам');
      expect(avaTourSnapBig(height: 200, compact: 300, big: 700), isFalse);
      expect(avaTourSnapBig(height: 600, compact: 900, big: 700), isFalse, reason: 'ихчам каттадан катта бўлса — катта билан');
    });
    test('робот ўрни тепа тутқич бўлса шунча пастда', () {
      expect(avaTourRobotInCard(100, grip: kAvaTourGripHeight).top - avaTourRobotInCard(100).top, kAvaTourGripHeight);
    });
  });

  group('бош экран уланиши (манба текшируви)', () {
    final src = File('lib/features/home/home_screen.dart').readAsStringSync().replaceAll('\r\n', '\n');
    String body(String name) {
      final i = src.indexOf(RegExp('Future<\\w+(<[^>]+>)?> $name\\('));
      expect(i, greaterThan(0), reason: name);
      return src.substring(i, src.indexOf('\n  }\n', i));
    }

    test('навбат: ойналар → тур → дайжест → (иккаласи чиқмаса) салом балони', () {
      final seq = body('_runFirstOpenSequence');
      final tour = seq.indexOf('_maybeAutoStartTour');
      final digest = seq.indexOf('_maybeShowDigest');
      final hello = seq.indexOf('_requestHello');
      expect(tour, greaterThan(0));
      expect(seq.indexOf('_locationAsk'), allOf(greaterThan(0), lessThan(tour)));
      expect(seq.indexOf('_familyPrompt'), allOf(greaterThan(0), lessThan(tour)));
      expect(seq.indexOf('_incentiveDone'), allOf(greaterThan(0), lessThan(tour)));
      expect(digest, greaterThan(tour));
      expect(hello, greaterThan(digest));
      expect(seq.contains('if (!tour && !digest && mounted) await _requestHello()'), isTrue);
      expect(src.contains('ProfileGate'), isFalse);
    });
    test('веб кўриниш `?ava_preview=tour`: ҳар сафар, қурилмага ёзилмайди', () {
      final auto = body('_maybeAutoStartTour');
      expect(auto.contains("_webPreview == 'tour'"), isTrue);
      expect(auto.contains('_startTour(preview: true)'), isTrue);
      final start = body('_startTour');
      expect(start.contains('if (auto && !preview) await store.markSeen()'), isTrue);
      expect(RegExp(r'if \(!preview\) \{\s*if \(persona != null\) unawaited\(store\.savePersona').hasMatch(start), isTrue);
    });
    test('тур: ҳамён бетида ҳамён ушлаб турилади; якун/скип/× — тепага; одамчалар тўхтайди; қайта очиш — AvaTourHub', () {
      final start = body('_startTour');
      expect(start.contains('final hold = t == AvaTourTarget.wallet;'), isTrue);
      // ⑥ «Реклама бериш» бети — карусел «Реклама бериш» слайдида ушлаб турилади.
      expect(start.contains('_tourAdHold.value = t == AvaTourTarget.ad;'), isTrue);
      expect(src.contains('showAdvertise: _tourAdHold'), isTrue);
      expect(start.contains('if (outcome.returnsHomeToTop) unawaited(_tourScrollTo(AvaTourTarget.wallet))'), isTrue);
      expect(start.contains('bubble.robotEnabled'), isTrue);
      expect(start.contains('chipVisible: HomeModuleGate.showInGrid'), isTrue);
      expect(src.contains('hold: _tourWalletHold'), isTrue);
      expect(src.contains('crowdHidden: _tourActive'), isTrue);
      expect(src.contains('AvaTourHub.requests.addListener(_onTourRequested)'), isTrue);
      final scroll = body('_tourScrollTo');
      expect(scroll.contains('target = pos.minScrollExtent'), isTrue);
      expect(scroll.contains('_homeScroll.animateTo('), isTrue);
    });
    test('якунда танлов — оқим очилади, кейин «Бугун AVA\'да» (afterFinish)', () {
      final start = body('_startTour');
      final fin = start.indexOf('case AvaTourEnd.finished:');
      final cta = start.indexOf('case AvaTourEnd.cta:');
      final block = start.substring(fin, cta);
      expect(block.indexOf('_runTourTarget('), lessThan(block.indexOf('AvaTourHub.afterFinish')));
    });
    test('варақ бандлари — ＋ менюси / бош экран йўллари ва дарвозалари', () {
      final run = body('_runTourSheetItem');
      for (final a in ['AvaCreateAction.service', 'AvaCreateAction.tutor', 'AvaCreateAction.homeCook', 'AvaCreateAction.driver',
        'AvaCreateAction.courier']) {
        expect(run.contains(a), isTrue, reason: a);
      }
      for (final tile in ["tile('local_taxi')", "tile('intercity')", "tile('marshrut')", "tile('yuk_local')"]) {
        expect(run.contains(tile), isTrue, reason: tile);
      }
      expect(run.contains("_openGated('jobs', const VacancyFormScreen())"), isTrue);
      final i = src.indexOf('Set<AvaTourSheetItem> _tourSheetItemsVisible()');
      final vis = src.substring(i, src.indexOf('\n  }\n', i));
      expect(vis.contains('_createGates().hidden'), isTrue);
      expect(vis.contains('HomeModuleGate.showInGrid'), isTrue);
    });
    test('робот тугмалари варағи — пуфакчадаги ўша варақ; реклама тарифи — тепа банер тарифидан (hardcode йўқ)', () {
      final run = body('_runTourTarget');
      expect(run.contains('openAvaBubbleAssistant('), isTrue);
      final tariff = body('_tourAdTariff');
      expect(tariff.contains('AdPlacementIds.homeTopTicker'), isTrue);
      expect(tariff.contains(RegExp(r'\d{2} ?000')), isFalse);
    });
    test('исм: ҳужжатдаги исм; бўш бўлса — қурилмадаги; иккаласи бўш — исмсиз салом', () {
      expect(homeViewerName('Дилшод Каримов', 'Бошқа'), 'Дилшод Каримов');
      expect(homeViewerName('', 'Дилшод'), 'Дилшод');
      expect(homeViewerName(null, ''), '');
      expect(body('_startTour').contains('firstName: avaTourFirstName(_viewerName(_user, home))'), isTrue);
    });
  });

  group('матнлар: 3 тилда, намунадан, эски калитлар йўқ', () {
    final cyr = loadLang('uz_Cyrl');
    final lat = loadLang('uz_Latn');
    final ru = loadLang('ru');

    test('ҳар бир tour_ калити учала тилда бор, бўш эмас, {param}лари бир хил', () {
      expect(cyr.length, lat.length);
      expect(cyr.length, ru.length);
      for (final m in [lat, ru]) {
        expect(m.keys.where((k) => k.startsWith('tour_')).toSet(), cyr.keys.where((k) => k.startsWith('tour_')).toSet());
      }
      final rx = RegExp(r'\{[a-z]+\}');
      for (final k in cyr.keys.where((k) => k.startsWith('tour_'))) {
        for (final m in [cyr, lat, ru]) {
          expect(m[k]?.trim().isNotEmpty, isTrue, reason: k);
          expect(rx.allMatches(m[k]!).map((x) => x[0]).toSet(), rx.allMatches(cyr[k]!).map((x) => x[0]).toSet(),
              reason: k);
        }
      }
    });
    test('ишлатилмай қолган эски калит йўқ: tour_ калитлари = код ишлатадиганлари (v1 калитлари ўчирилган)', () {
      final used = _usedTourKeys();
      expect(cyr.keys.where((k) => k.startsWith('tour_')).toSet(), used);
      for (final old in ['tour_persona_title', 'tour_mine_prefix', 'tour_s_wallet_body', 'tour_s_robot_body', 'tour_finish_body']) {
        expect(cyr.containsKey(old), isFalse, reason: old);
      }
      // Кўриниш ва бош экран ўзи ёзадиган калитлар ҳақиқатан кодда.
      final view = File('lib/features/assistant/tour/ava_tour_overlay.dart').readAsStringSync();
      for (final k in _viewKeys) {
        expect(view.contains("'$k'"), isTrue, reason: k);
      }
      expect(File('lib/features/home/home_screen.dart').readAsStringSync().contains("'tour_later_toast'"), isTrue);
    });
    test('uz_Cyrl — намунадан айнан (танлаб): салом, ② 1-бет, ⑥ схема, якун', () {
      expect(cyr['tour_greet_p6'], 'AVA ана шу инсонларни бирлаштириш учун яратилган.');
      expect(cyr['tour_buy_1_5'], startsWith('Мана шу қидирув қаторига маҳсулот ёки хизмат номини ёзинг'));
      expect(cyr['tour_diag_shop'], 'Сизнинг онлайн дўконингиз');
      expect(cyr['tour_finish_5'], 'Битта кичик қадамдан бошланг!');
      expect(cyr['tour_transport_title'], 'Транспорт — бир инсоннинг эҳтиёжи, бошқа инсоннинг имконияти');
      expect(cyr['tour_btn_start'], 'Бошлаймиз');
    });
    test('⑦ матни робот варағидаги 6 тугманинг ЎЗ номларини ўша тартибда санайди (учала тилда)', () {
      for (final m in [cyr, lat, ru]) {
        final body = m['tour_ai_1_4']!;
        var at = -1;
        for (final b in AvaRobotButton.values) {
          final i = body.indexOf('«${m[kAvaRobotButtonKeys[b]]}»');
          expect(i, greaterThan(at), reason: b.name);
          at = i;
        }
      }
    });
    test('тур матнида ёш ҳақида ҳеч нарса йўқ (алоҳида иш — feat/ride-age-152)', () {
      for (final k in cyr.keys.where((k) => k.startsWith('tour_'))) {
        expect(RegExp('(^|[^а-яўқғҳ])ёш').hasMatch(cyr[k]!.toLowerCase()), isFalse, reason: k);
        expect(RegExp(r'возраст').hasMatch(ru[k]!.toLowerCase()), isFalse, reason: k);
      }
    });
    test('uz_Latn — лойиҳанинг лотин ёзуви (ç, ş, ö, ğ), кирилл ҳарфи йўқ', () {
      for (final k in lat.keys.where((k) => k.startsWith('tour_'))) {
        expect(RegExp('[а-яА-ЯёЁўЎқҚғҒҳҲ]').hasMatch(lat[k]!), isFalse, reason: k);
      }
      expect(lat['tour_greet_p1'], "AVA'ga xuş kelibsiz!");
      expect(lat['tour_sheet_driver'], 'Haydovçi böliş');
    });
  });
}
