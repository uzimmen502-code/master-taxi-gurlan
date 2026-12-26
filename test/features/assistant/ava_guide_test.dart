// Бўлим ичидаги робот йўриқномаси (эга 2026-12-20, батч 153 G1): механизм (реестр, частота қоидалари, бир балон,
// тур/варақ пайтида кутиш, робот кўринмаса — пастки бурчак) ва Супермаркет сценарийси (эга матни, қадамлар, тугмалар,
// ҳар trigger, модул ёпиқ — йўқ, катта шрифт тошмаслиги).
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_messages.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_overlay.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_quick_sheet.dart';
import 'package:ava_gurlan/features/assistant/guide/ava_guide.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_waitlist.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';

const _sm = AvaGuideSections.supermarket;
final _section = kAvaGuideSections[_sm]!;

Map<String, String> _lang(String l) =>
    (json.decode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>).cast<String, String>();

/// Соат (сохта): тест ичида силжитилади.
var _clock = DateTime(2026, 12, 20, 10);

AvaGuideHub _hub({bool open = true}) => AvaGuideHub(now: () => _clock, moduleOpen: (_) => open);

AvaGuideRequest _req(AvaGuideKind kind, {int step = 0, String? trigger, Map<String, VoidCallback> actions = const {}}) =>
    AvaGuideRequest(section: _section, kind: kind, at: _clock, step: step, trigger: trigger, actions: actions);

List<String> _ids(List<AvaGuideButton> b) => [for (final x in b) x.id];

/// Супермаркет экранига ўхшаш: белги, ёритиладиган элементлар; киришда таништирув сўрови.
class _SmScreen extends StatefulWidget {
  const _SmScreen({required this.hub, required this.c, this.onWeekly});

  final AvaGuideHub hub;
  final AvaBubbleController c;
  final VoidCallback? onWeekly;

  @override
  State<_SmScreen> createState() => _SmScreenState();
}

class _SmScreenState extends State<_SmScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.hub.enter(context, _sm, actions: {
        if (widget.onWeekly != null) AvaGuideActions.weekly: widget.onWeekly!,
      });
    });
  }

  @override
  Widget build(BuildContext context) => AvaBubbleScope(
        controller: widget.c,
        module: AvaBubbleModules.supermarket,
        child: Scaffold(
          appBar: AppBar(title: const Text('SM')),
          body: ListView(children: [
            AvaGuideSpot(hub: widget.hub, id: AvaGuideSpots.smDepartments, child: const SizedBox(height: 120)),
            AvaGuideSpot(hub: widget.hub, id: AvaGuideSpots.smOffers, child: const SizedBox(height: 120)),
            AvaGuideSpot(hub: widget.hub, id: AvaGuideSpots.smWeekly, child: const SizedBox(height: 60)),
          ]),
        ),
      );
}

final _navKey = GlobalKey<NavigatorState>();
final _events = <String>[];

Future<void> _pump(
  WidgetTester t, {
  required AvaGuideHub hub,
  required AvaBubbleController c,
  Size size = const Size(400, 800),
  double scale = 1.0,
  bool l10n = false,
}) async {
  t.view.physicalSize = size * 2;
  t.view.devicePixelRatio = 2;
  t.view.padding = const FakeViewPadding(top: 48, bottom: 32);
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    navigatorKey: _navKey,
    navigatorObservers: [c.tracker],
    locale: l10n ? const Locale('uz') : null,
    supportedLocales: const [Locale('uz'), Locale('en', 'US')],
    localizationsDelegates: l10n
        ? [
            JsonL10nDelegate('uz_Cyrl'),
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ]
        : null,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: AvaBubbleOverlay(
        controller: c,
        guide: hub,
        navigator: () => _navKey.currentState,
        animateRobot: false,
        messages: (_) async => const [],
        tips: (_) async => const [],
        onEvent: _events.add,
        open: (nav, {required module, scoped = false, subject, openGroup}) async {},
        child: child!,
      ),
    ),
    home: AvaBubbleScope(controller: c, root: true, module: AvaBubbleModules.home, child: const Scaffold()),
  ));
  await t.pump();
  await t.pump();
}

Future<void> _push(WidgetTester t, Widget w, {bool opaque = true}) async {
  _navKey.currentState!.push(opaque
      ? MaterialPageRoute<void>(builder: (_) => w)
      : PageRouteBuilder<void>(opaque: false, pageBuilder: (_, __, ___) => w));
  await t.pumpAndSettle();
}

Finder _guide(String logId) => find.byKey(ValueKey('ava_guide_$logId'));
Finder _btn(String id) => find.byKey(ValueKey('ava_guide_btn_$id'));

BoxDecoration _spot(WidgetTester t, String id) =>
    t.widget<DecoratedBox>(find.byKey(ValueKey('ava_guide_spot_$id'))).decoration as BoxDecoration;

void _robotModule(bool on) => on
    ? ServiceConfigHolder.setForTest(defaults: const ServiceModuleConfig({kAvaBubbleModuleId: ModuleStatus.enabled}))
    : ServiceConfigHolder.setForTest();

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AvaBubbleController.instance.debugReset();
    AvaBubbleHello.resetForTest();
    _events.clear();
    _clock = DateTime(2026, 12, 20, 10);
  });
  tearDown(ServiceConfigHolder.resetForTest);

  group('частота қоидалари (соф)', () {
    test('таништирув: таклиф 3 мартагача; [Танишамиз] дан кейин — йўқ', () {
      for (var n = 0; n < 3; n++) {
        expect(avaGuideShouldOffer(AvaGuideState(offers: {_sm: n}), _sm), isTrue, reason: '$n');
      }
      expect(avaGuideShouldOffer(const AvaGuideState(offers: {_sm: 3}), _sm), isFalse);
      expect(avaGuideShouldOffer(const AvaGuideState(introDone: {_sm}), _sm), isFalse);
    });

    test('маслаҳат: ҳар trigger бир марта, кунига 2 та (эртасига яна)', () {
      const t = AvaGuideTriggers.smCheckout;
      expect(avaGuideCanTip(const AvaGuideState(), _sm, t, '2026-12-20'), isTrue);
      expect(avaGuideCanTip(AvaGuideState(tipsShown: {avaGuideTipId(_sm, t)}), _sm, t, '2026-12-21'), isFalse);
      const two = AvaGuideState(tipDay: '2026-12-20', tipsToday: 2);
      expect(avaGuideCanTip(two, _sm, t, '2026-12-20'), isFalse, reason: 'чегара: 2');
      expect(avaGuideCanTip(two, _sm, t, '2026-12-21'), isTrue);
      expect(avaGuideCanTip(const AvaGuideState(tipDay: '2026-12-20', tipsToday: 1), _sm, t, '2026-12-20'), isTrue);
    });
  });

  group('Супермаркет сценарийси (реестр)', () {
    test('эга матни uz_Cyrl да айнан; уч тилда калитлар бор', () {
      final cyr = _lang('uz_Cyrl');
      expect(cyr['guide_sm_title'], 'Оилангиз учун ҳар ҳафта деярли бир хил маҳсулотларни харид қиласиз, тўғрими?');
      expect(
        cyr['guide_sm_body'],
        'AVA Супермаркет харидларингизни режалаштириш, нархларни ва маҳсулотларни таққослаш, ортиқча вақт '
        'сарфламаслигингиз ва деярли улгуржи нархларда харид қилишингиз учун яратилган.\n'
        'Келинг, унинг имкониятларини кўрсатаман!',
      );
      expect(cyr['guide_sm_step1'], 'Керакли маҳсулотни топиш учун тегишли бўлимни очинг. AVA мавжуд таклифларни кўрсатади.');
      expect(cyr['guide_btn_start'], 'Танишамиз');
      expect(cyr['guide_btn_later'], 'Кейинроқ');
      expect(cyr['guide_sm_step3_btn'], 'Ҳафталик сават тузиш');
      expect(cyr['guide_sm_tip_remind'],
          'Мен харид қилиш кунини эслатаман. Сизнинг рухсатингизсиз буюртма бермайман ва пул ечмайман.');
      final keys = <String>{
        _section.titleKey,
        _section.bodyKey,
        'guide_btn_start',
        'guide_btn_later',
        'guide_btn_next',
        'guide_btn_done',
        'guide_close',
        'guide_about',
        for (final s in _section.steps) ...[s.textKey, if (s.actionKey != null) s.actionKey!],
        for (final tip in _section.tips.values) ...[tip.textKey, if (tip.actionKey != null) tip.actionKey!],
      };
      for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = _lang(l);
        for (final k in keys) {
          expect(m[k], isNotNull, reason: '$l: $k');
          expect(m[k]!.trim(), isNotEmpty, reason: '$l: $k');
        }
      }
    });

    test('таништирув: ①②③ — ёритиш калитлари; [Танишамиз] [Кейинроқ]; ③ — [Ҳафталик сават тузиш]', () {
      expect(_section.moduleId, 'supermarket');
      expect([for (final s in _section.steps) s.spot],
          [AvaGuideSpots.smDepartments, AvaGuideSpots.smOffers, AvaGuideSpots.smWeekly]);
      bool all(String _) => true;
      bool none(String _) => false;
      expect(_ids(avaGuideButtons(_req(AvaGuideKind.offer), hasAction: none)), ['start', 'later']);
      expect(_ids(avaGuideButtons(_req(AvaGuideKind.step), hasAction: all)), ['next']);
      final second = avaGuideButtons(_req(AvaGuideKind.step, step: 1), hasAction: all);
      expect(_ids(second), [AvaGuideActions.compare, 'next'], reason: '② — мавжуд таққослаш экрани');
      expect(second.first.labelKey, 'guide_sm_tip_compare_btn');
      expect(_ids(avaGuideButtons(_req(AvaGuideKind.step, step: 1), hasAction: none)), ['next'],
          reason: 'таққослаш гуруҳи йўқ — тугма йўқ');
      final last = avaGuideButtons(_req(AvaGuideKind.step, step: 2), hasAction: all);
      expect(_ids(last), [AvaGuideActions.weekly, 'done']);
      expect(last.first.labelKey, 'guide_sm_step3_btn');
      expect(last.first.primary, isTrue);
      expect(_ids(avaGuideButtons(_req(AvaGuideKind.step, step: 2), hasAction: none)), ['done'],
          reason: 'амал берилмаса — тугма йўқ');
      expect(avaGuideTexts(_req(AvaGuideKind.step, step: 1)).circled, '②');
    });

    test('эга 2026-12-20 «кўриб қидириш»: қадамлар маҳсулотни кўрсатади, қидирув майдони ёритилмайди', () {
      final spots = {for (final s in _section.steps) s.spot};
      expect(spots, {AvaGuideSpots.smDepartments, AvaGuideSpots.smOffers, AvaGuideSpots.smWeekly});
      expect(spots.every((s) => s != null && !s.contains('search')), isTrue);
      for (final tip in _section.tips.values) {
        expect(tip.spot?.contains('search') ?? false, isFalse);
      }
    });

    test('ҳар trigger: матн, ёритиш ва мавжуд оқим тугмаси', () {
      final tips = _section.tips;
      expect(tips.keys.toSet(), {
        AvaGuideTriggers.smOfferView,
        AvaGuideTriggers.smOutOfStock,
        AvaGuideTriggers.smCartFilled,
        AvaGuideTriggers.smRemindOn,
        AvaGuideTriggers.smCheckout,
        AvaGuideTriggers.smCodeDelivery,
      });
      // матн | ёритиш | тугмалар
      String of(String trigger) {
        final r = _req(AvaGuideKind.tip, trigger: trigger);
        return '${avaGuideTexts(r).titleKey}|${r.spot}|${_ids(avaGuideButtons(r, hasAction: (_) => true)).join(',')}';
      }

      expect(of(AvaGuideTriggers.smOfferView), 'guide_sm_tip_compare|null|${AvaGuideActions.compare}');
      expect(of(AvaGuideTriggers.smOutOfStock), 'guide_sm_tip_notify|${AvaGuideSpots.smNotify}|${AvaGuideActions.notify}');
      expect(tips[AvaGuideTriggers.smOutOfStock]!.actionKey, 'sm_wait_btn', reason: 'мавжуд «Келганда хабар беринг»');
      expect(of(AvaGuideTriggers.smCartFilled),
          'guide_sm_tip_cart|${AvaGuideSpots.smCartSave}|${AvaGuideActions.saveWeekly}');
      expect(tips[AvaGuideTriggers.smCartFilled]!.actionKey, 'sm_cart_save_weekly');
      expect(of(AvaGuideTriggers.smRemindOn), 'guide_sm_tip_remind|null|');
      expect(of(AvaGuideTriggers.smCheckout), 'guide_sm_tip_checkout|${AvaGuideSpots.smPayment}|${AvaGuideActions.show}');
      expect(of(AvaGuideTriggers.smCodeDelivery), 'guide_sm_tip_code|${AvaGuideSpots.smCode}|');
      expect(kAvaGuideCartFilledMin, 3);
    });
  });

  group('марказ (AvaGuideHub)', () {
    late BuildContext ctx;
    late Route<dynamic> route;

    Future<void> host(WidgetTester t) async {
      await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      route = ModalRoute.of(ctx)!;
    }

    testWidgets('таништирув: «Кейинроқ» — кейинги киришда яна, кўпи билан 3 марта; бир вақтда битта', (t) async {
      await host(t);
      final h = _hub();
      for (var i = 0; i < 3; i++) {
        await h.enter(ctx, _sm);
        final r = h.take(top: route)!;
        expect(r.kind, AvaGuideKind.offer);
        expect(h.take(top: route), isNull, reason: 'бир вақтда битта');
        h.press(r, 'later');
        h.dismissed(r);
      }
      await h.enter(ctx, _sm);
      expect(h.hasWaiting, isFalse, reason: '4-кириш — таклиф йўқ');
      // Қурилмада сақланди: янги марказ ҳам таклиф қилмайди.
      final h2 = _hub();
      await h2.enter(ctx, _sm);
      expect(h2.hasWaiting, isFalse);
    });

    testWidgets('[Танишамиз] → ①②③ (ёритиш), ③ даги амал — экран оқими; кейин ўзи таклиф қилинмайди', (t) async {
      await host(t);
      final h = _hub();
      var weekly = 0;
      await h.enter(ctx, _sm, actions: {AvaGuideActions.weekly: () => weekly++});
      var r = h.take(top: route)!;
      h.press(r, 'start');
      h.dismissed(r);
      for (var i = 0; i < 3; i++) {
        r = h.take(top: route)!;
        expect((r.kind, r.step), (AvaGuideKind.step, i));
        expect(h.highlight.value, _section.steps[i].spot);
        if (i < 2) h.press(r, 'next');
        h.dismissed(r);
        expect(h.highlight.value, isNull);
      }
      expect(h.hasAction(r, AvaGuideActions.weekly), isTrue);
      h.press(r, AvaGuideActions.weekly);
      expect(weekly, 1);
      await h.enter(ctx, _sm);
      expect(h.hasWaiting, isFalse);
      expect((await const AvaGuideStore().load([_sm])).introDone, {_sm});
    });

    testWidgets('② [Таққослаш] — таққослаш экрани; ③ шу экранга қайтганда (30 с дан кейин ҳам); амал bind билан',
        (t) async {
      await host(t);
      final h = _hub();
      var compare = 0;
      await h.enter(ctx, _sm, actions: {AvaGuideActions.weekly: () {}});
      var r = h.take(top: route)!;
      h.press(r, 'start');
      h.dismissed(r);
      r = h.take(top: route)!;
      h.press(r, 'next');
      h.dismissed(r);
      r = h.take(top: route)!;
      expect(r.step, 1);
      expect(h.hasAction(r, AvaGuideActions.compare), isFalse, reason: 'каталог юкланмаган — тугма йўқ');
      h.bind(_sm, {AvaGuideActions.weekly: () {}, AvaGuideActions.compare: () => compare++});
      expect(h.hasAction(r, AvaGuideActions.compare), isTrue, reason: 'юклангач — бор');
      h.press(r, AvaGuideActions.compare);
      h.dismissed(r);
      expect(compare, 1);
      final other = MaterialPageRoute<void>(builder: (_) => const SizedBox());
      expect(h.take(top: other), isNull, reason: 'таққослаш экранида — кутади');
      _clock = _clock.add(AvaGuideHub.ttl + const Duration(minutes: 2));
      r = h.take(top: route)!;
      expect((r.kind, r.step), (AvaGuideKind.step, 2), reason: 'қайтганда — ③');
      expect(h.highlight.value, AvaGuideSpots.smWeekly);
      h.press(r, 'done');
      h.dismissed(r);
      expect(h.hasWaiting, isFalse);
    });

    testWidgets('маслаҳат: бир марта; кунига 2 та; таништирув олдин; бошқа экранда кутади; 30 с дан кейин ташланади',
        (t) async {
      await host(t);
      final h = _hub();
      expect(await h.tip(ctx, _sm, AvaGuideTriggers.smCheckout), isTrue);
      await h.enter(ctx, _sm);
      expect(h.take(top: route)!.kind, AvaGuideKind.offer, reason: 'таништирув — маслаҳатдан олдин');
      h.dismissed(h.current!);
      final other = MaterialPageRoute<void>(builder: (_) => const SizedBox());
      expect(h.take(top: other), isNull, reason: 'бошқа экран — кутади');
      final tip = h.take(top: route)!;
      expect(tip.trigger, AvaGuideTriggers.smCheckout);
      h.dismissed(tip);
      expect(await h.tip(ctx, _sm, AvaGuideTriggers.smCheckout), isFalse, reason: 'бир марта');
      expect(await h.tip(ctx, _sm, AvaGuideTriggers.smOfferView), isTrue);
      h.dismissed(h.take(top: route)!);
      expect(await h.tip(ctx, _sm, AvaGuideTriggers.smCartFilled), isFalse, reason: 'кунига 2 та');
      _clock = _clock.add(const Duration(days: 1));
      expect(await h.tip(ctx, _sm, AvaGuideTriggers.smCartFilled), isTrue, reason: 'эртасига');
      _clock = _clock.add(AvaGuideHub.ttl + const Duration(seconds: 1));
      expect(h.take(top: route), isNull, reason: 'эскирди');
      expect(h.hasWaiting, isFalse);
      // Исталган экран (варақа ёпилгач): эслатма маслаҳати.
      expect(await h.tip(ctx, _sm, AvaGuideTriggers.smRemindOn, anyScreen: true), isTrue);
      expect(h.take(top: other, exactOnly: true), isNull, reason: 'робот яширган экранда — фақат ўз сўрови');
      expect(h.take(top: other)!.trigger, AvaGuideTriggers.smRemindOn);
    });

    testWidgets('модул ёпиқ — таништирув ҳам, маслаҳат ҳам, «Бу экран ҳақида» ҳам йўқ', (t) async {
      await host(t);
      final h = _hub(open: false);
      await h.enter(ctx, _sm);
      expect(await h.tip(ctx, _sm, AvaGuideTriggers.smCheckout), isFalse);
      h.about(_sm);
      expect(h.hasWaiting, isFalse);
      expect(h.sectionForModule(AvaBubbleModules.supermarket), isNull);
      expect(_hub().sectionForModule(AvaBubbleModules.supermarket)?.id, _sm);
      // G2 (2026-12-20): шаҳарлараро такси экранининг ҳам йўриқномаси бор; йўриқномасиз экран тури — йўқ.
      expect(_hub().sectionForModule(AvaBubbleModules.taxi)?.id, AvaGuideSections.intercity);
      expect(_hub().sectionForModule(AvaBubbleModules.home), isNull);
    });

    testWidgets('«Бу экран ҳақида» — истаган пайт қайта (таклифлар сонига қўшилмайди)', (t) async {
      await host(t);
      final h = _hub();
      h.about(_sm);
      final r = h.take(top: route, topModule: AvaBubbleModules.supermarket)!;
      expect((r.kind, r.replay), (AvaGuideKind.offer, true));
      h.dismissed(r);
      expect(h.state.offers[_sm] ?? 0, 0);
    });
  });

  group('уланиш', () {
    testWidgets('робот варағи: «Бу экран ҳақида» — фақат йўриқномаси бор экранда', (t) async {
      for (final about in [true, false]) {
        await t.pumpWidget(MaterialApp(
            home: Scaffold(body: AvaQuickSheet(module: AvaBubbleModules.supermarket, about: about, animateRobot: false))));
        expect(find.byKey(const ValueKey('ava_robot_btn_about')), about ? findsOneWidget : findsNothing);
      }
    });

    testWidgets('«Келганда хабар беринг» (таклиф саҳифаси) — маҳсулот йўқ маслаҳати ва шу тугма оқими; ихчамда — йўқ',
        (t) async {
      final hub = AvaGuideHub.instance..debugReset();
      addTearDown(hub.debugReset);
      ServiceConfigHolder.setForTest(defaults: const ServiceModuleConfig({'supermarket': ModuleStatus.enabled}));
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: SmNotifyWhenBackButton(productId: 'p1', compact: true))));
      await t.pump();
      expect(hub.hasWaiting, isFalse);
      await t.pumpWidget(
          const MaterialApp(home: Scaffold(body: SmNotifyWhenBackButton(key: ValueKey('full'), productId: 'p1'))));
      await t.pump();
      await t.pump();
      expect(hub.hasWaiting, isTrue);
      final r = hub.take(top: ModalRoute.of(t.element(find.byType(SmNotifyWhenBackButton))))!;
      expect(r.trigger, AvaGuideTriggers.smOutOfStock);
      expect(_ids(avaGuideButtons(r, hasAction: (a) => hub.hasAction(r, a))), [AvaGuideActions.notify]);
      await t.pump();
      expect(_spot(t, AvaGuideSpots.smNotify).border, isNotNull, reason: 'мавжуд тугма ёритилган');
    });
  });

  group('робот қатлами', () {
    testWidgets('робот ёнида: таклиф → ①②③ (ёритиш) → ③ амали; кейин балон йўқ', (t) async {
      _robotModule(true);
      final c = AvaBubbleController.instance;
      final h = _hub();
      var weekly = 0;
      await _pump(t, hub: h, c: c);
      await _push(t, _SmScreen(hub: h, c: c, onWeekly: () => weekly++));
      await t.pump();
      expect(_guide('supermarket:offer'), findsOneWidget);
      expect(find.byKey(const ValueKey('ava_guide_corner')), findsNothing, reason: 'робот кўринади — ёнида');
      expect(_btn('start'), findsOneWidget);
      expect(_btn('later'), findsOneWidget);
      await t.tap(_btn('start'));
      await t.pump();
      for (var i = 0; i < 3; i++) {
        expect(_guide('supermarket:step${i + 1}'), findsOneWidget);
        expect(_spot(t, _section.steps[i].spot!).border, isNotNull, reason: 'қадам ${i + 1} ёритилган');
        if (i < 2) {
          await t.tap(_btn('next'));
          await t.pump();
        }
      }
      expect(_btn(AvaGuideActions.weekly), findsOneWidget);
      expect(_btn('done'), findsOneWidget);
      await t.tap(_btn(AvaGuideActions.weekly));
      await t.pump();
      expect(weekly, 1);
      expect(find.byKey(const ValueKey('ava_bubble_balloon')), findsNothing);
      expect(_spot(t, AvaGuideSpots.smWeekly).border, isNull);
    });

    testWidgets('тур/варақа очиқ — кутади, ёпилгач кўрсатилади; салом балони — олдин', (t) async {
      _robotModule(true);
      final c = AvaBubbleController.instance;
      final h = _hub();
      await _pump(t, hub: h, c: c);
      late BuildContext ctx;
      await _push(
          t,
          AvaBubbleScope(
              controller: c,
              module: AvaBubbleModules.supermarket,
              child: Builder(builder: (b) {
                ctx = b;
                return const Scaffold();
              })));
      // Устида шаффоф экран (тур/варақа каби), салом ҳам кутмоқда.
      await _push(t, const SizedBox.expand(), opaque: false);
      await h.enter(ctx, _sm);
      AvaBubbleHello.request(firstName: 'Али', news: 0, now: DateTime.now());
      await t.pump();
      expect(_guide('supermarket:offer'), findsNothing, reason: 'тур/варақа устида');
      _navKey.currentState!.pop();
      await t.pumpAndSettle();
      expect(_guide('supermarket:offer'), findsNothing, reason: 'салом кутмоқда — аввал салом');
      await t.pump(const Duration(seconds: 7));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('ava_bubble_balloon')), findsOneWidget);
      expect(_guide('supermarket:offer'), findsNothing, reason: 'салом кўринмоқда');
      await t.pump(const Duration(seconds: 7));
      await t.pumpAndSettle();
      expect(_guide('supermarket:offer'), findsOneWidget, reason: 'салом тугагач');
    });

    testWidgets('робот кўринмаса — пастки бурчакда; [×] ёпади; маслаҳат бир марта', (t) async {
      _robotModule(false);
      final c = AvaBubbleController.instance;
      final h = _hub();
      await _pump(t, hub: h, c: c);
      late BuildContext ctx;
      await _push(t, Builder(builder: (b) {
        ctx = b;
        return const Scaffold();
      }));
      await h.tip(ctx, _sm, AvaGuideTriggers.smRemindOn);
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('ava_bubble')), findsNothing, reason: 'робот кўринмайди');
      expect(find.byKey(const ValueKey('ava_guide_corner')), findsOneWidget);
      expect(_guide('supermarket:sm_remind_on'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('ava_bubble_balloon_close')));
      await t.pump();
      expect(find.byKey(const ValueKey('ava_guide_corner')), findsNothing);
      expect(await h.tip(ctx, _sm, AvaGuideTriggers.smRemindOn), isFalse);
    });

    for (final robot in [true, false]) {
      testWidgets('катта шрифт (2,0), паст экран 360×640, uz_Cyrl: тошмайди, экрандан чиқмайди (робот: $robot)',
          (t) async {
        _robotModule(robot);
        final c = AvaBubbleController.instance;
        final h = _hub();
        await _pump(t, hub: h, c: c, size: const Size(360, 640), scale: 2.0, l10n: true);
        await _push(t, _SmScreen(hub: h, c: c, onWeekly: () {}));
        await t.pump();
        void check(String what) {
          expect(t.takeException(), isNull, reason: what);
          final r = t.getRect(find.byKey(const ValueKey('ava_bubble_balloon')));
          expect(r.top, greaterThanOrEqualTo(0), reason: what);
          expect(r.bottom, lessThanOrEqualTo(640), reason: what);
          expect(r.left, greaterThanOrEqualTo(0), reason: what);
          expect(r.right, lessThanOrEqualTo(360), reason: what);
        }

        check('таклиф');
        expect(find.textContaining('Оилангиз учун'), findsOneWidget);
        // Катта шрифтда тугмалар карточка ичида айлантириб етилади.
        await t.ensureVisible(_btn('start'));
        await t.pump();
        await t.tap(_btn('start'));
        await t.pump();
        for (var i = 0; i < 3; i++) {
          check('қадам ${i + 1}');
          final next = i < 2 ? _btn('next') : _btn('done');
          await t.ensureVisible(next);
          await t.pump();
          await t.tap(next);
          await t.pump();
        }
        expect(find.byKey(const ValueKey('ava_bubble_balloon')), findsNothing);
      });
    }
  });
}
