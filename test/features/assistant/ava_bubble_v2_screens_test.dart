// AI пуфакча v2 (эга 2026-12-14) — кўриш учун расмлар: телефон 393 × 852 dp (pixelRatio 3), иловадаги мавзу
// (AppTheme.light, Inter), uz_Cyrl матнлари. Фақат `AVA_SCREENS=1` билан ишлайди (оддий прогонда ўтказиб юборилади):
//   $env:AVA_SCREENS='1'; flutter test test/features/assistant/ava_bubble_v2_screens_test.dart
// Натижа: build/screens_bubble_v2/bubble_v2_<n>_<ҳолат>.png (бошқа папка — `AVA_SCREENS_DIR`). Эга 2026-12-14:
// 9 — кулги ва кўз қисиш, 10/11 — тебраниш четлари; мўралаш 75 % дан кейин 4/5 — `_v2` номи билан. Эга 2026-12-14
// (кейинги қарор): мўралаш фақат айлантирилганда (4 — айлантириш билан; мўралаётгандаги гап — 8 — энди йўқ),
// 12–16 — ер сояси («сузиб юргандек»), айлантириш пайтида мўралаш, 2 с дан кейин ўзи сакраб чиқиши (кулги, саломсиз);
// `_zoom` — робот атрофи яқиндан.
// Хабарлар — ҲАҚИҚИЙ ясовчилардан (avaRealtyMessage, avaPriceDropMessage) сохта маълумот билан.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:ava_gurlan/core/l10n/l10n_extension.dart';
import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_messages.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_overlay.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_robot.dart';
import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart';
import 'package:ava_gurlan/features/home/widgets/home_markets_block.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart' show smTashkentDateKey;
import 'package:ava_gurlan/features/supermarket/domain/sm_price_index.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';

final _enabled = Platform.environment['AVA_SCREENS'] == '1';
final _outDir = Platform.environment['AVA_SCREENS_DIR'] ?? 'build/screens_bubble_v2';

const _w = 393.0;
const _h = 852.0;
const _dpr = 3.0;
const _uzCyrl = Locale.fromSubtags(languageCode: 'uz', scriptCode: 'Cyrl');

Future<void> _loadFonts() async {
  final inter = FontLoader('Inter');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    final bytes = File('assets/fonts/Inter-$w.ttf').readAsBytesSync();
    inter.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await inter.load();
  final root = Platform.environment['FLUTTER_ROOT'] ?? r'C:\develop\flutter';
  final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    final l = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.view(icons.readAsBytesSync().buffer)));
    await l.load();
  }
}

final _markets = [
  for (final id in const ['supermarket', 'electronics', 'appliances', 'farm', 'meat', 'auto', 'realty', 'wholesale'])
    kHomeMarketEntries.firstWhere((e) => e.id == id),
];

/// Бош саҳифага ўхшаш экран: тепа қатор (қидирув, сават), қидирув майдони, ҳақиқий карточкалар, пастки меню.
class _Home extends StatelessWidget {
  const _Home();

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    HomeLiteCardData card(HomeMarketEntry e) => HomeLiteCardData(
          id: e.id,
          title: context.tr(e.titleKey),
          caption: context.tr(e.sloganKey),
          imagePath: e.imagePath,
          icon: e.icon,
          onTap: () {},
        );
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: const Text('AVA', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(onPressed: () {}, icon: const Icon(Icons.search_rounded)),
          IconButton(onPressed: () {}, icon: const Icon(Icons.shopping_cart_outlined)),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(key: const ValueKey('home_list'), padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(AvaRadius.search),
            border: Border.all(color: c.line),
          ),
          child: Row(children: [
            Icon(Icons.search_rounded, size: 22, color: c.ink2),
            const SizedBox(width: 10),
            Text(context.tr('home_search_hint_ava'), style: AvaText.body.copyWith(color: c.ink2)),
          ]),
        ),
        const SizedBox(height: 12),
        HomeLiteSection(title: context.tr('home_markets_block_title'), cards: [for (final e in _markets.take(4)) card(e)]),
        const SizedBox(height: 12),
        HomeLiteSection(title: context.tr('home_services_all_title'), cards: [for (final e in _markets.skip(4)) card(e)]),
      ]),
      bottomNavigationBar: NavigationBar(selectedIndex: 0, destinations: const [
        NavigationDestination(icon: Icon(Icons.home_rounded), label: 'Бош саҳифа'),
        NavigationDestination(icon: Icon(Icons.play_circle_outline_rounded), label: 'AVAGram'),
        NavigationDestination(icon: Icon(Icons.add_circle_outline_rounded), label: 'Қўшиш'),
        NavigationDestination(icon: Icon(Icons.chat_bubble_outline_rounded), label: 'Хабарлар'),
        NavigationDestination(icon: Icon(Icons.person_outline_rounded), label: 'Профил'),
      ]),
    );
  }
}

/// Пиёз (кеча 3 640 → бугун 3 200 сўм/кг, 12 %), картошка (2 %), сут — ўзгармаган. 4 та таклиф, 3 сотувчи.
SmPriceIndex _index(DateTime now) => SmPriceIndex(id: 'xorazm', day: smTashkentDateKey(now), rows: const [
      SmPriceRow(groupId: 'onion', unit: 'kg', price: 3200, count: 4, sellers: 3, prevPrice: 3640),
      SmPriceRow(groupId: 'potato', unit: 'kg', price: 4900, count: 5, sellers: 3, prevPrice: 5000),
      SmPriceRow(groupId: 'milk', unit: 'l', price: 11000, count: 3, sellers: 2, prevPrice: 11000),
    ]);

final _taxonomy = SmTaxonomy.fromMap({
  'version': 10,
  'categories': [
    {
      'id': 'vegetables',
      'order': 1,
      'icon': 'vegetable',
      'names': {'uz_Cyrl': 'Сабзавотлар', 'uz_Latn': 'Sabzavotlar', 'ru': 'Овощи'},
      'groups': [
        {'id': 'onion', 'order': 1, 'names': {'uz_Cyrl': 'Пиёз', 'uz_Latn': 'Piyoz', 'ru': 'Лук'}, 'unit': 'kg', 'step': 0.5},
        {'id': 'potato', 'order': 2, 'names': {'uz_Cyrl': 'Картошка', 'uz_Latn': 'Kartoşka', 'ru': 'Картофель'}, 'unit': 'kg'},
      ],
    },
    {
      'id': 'dairy',
      'order': 2,
      'icon': 'dairy',
      'names': {'uz_Cyrl': 'Сут маҳсулотлари', 'uz_Latn': 'Sut mahsulotlari', 'ru': 'Молочные продукты'},
      'groups': [
        {'id': 'milk', 'order': 1, 'names': {'uz_Cyrl': 'Сут', 'uz_Latn': 'Sut', 'ru': 'Молоко'}, 'unit': 'l'},
      ],
    },
  ],
});

void main() {
  setUpAll(() async {
    if (!_enabled) return;
    await _loadFonts();
  });

  testWidgets(
      'пуфакча v2: турган, айланиш (ён/орқа), мўралаш (ўнг/чап), салом, хабарлар, ер сояси, ўзи қайтиш — 393 × 852',
      (t) async {
    SharedPreferences.setMockInitialValues({});
    ServiceConfigHolder.setForTest(defaults: const ServiceModuleConfig({kAvaBubbleModuleId: ModuleStatus.enabled}));
    addTearDown(ServiceConfigHolder.resetForTest);
    AvaBubbleSession.resetForTest();
    t.view.physicalSize = const Size(_w * _dpr, _h * _dpr);
    t.view.devicePixelRatio = _dpr;
    t.view.padding = const FakeViewPadding(top: 44 * _dpr, bottom: 20 * _dpr);
    t.view.viewPadding = const FakeViewPadding(top: 44 * _dpr, bottom: 20 * _dpr);
    addTearDown(t.view.reset);
    Directory(_outDir).createSync(recursive: true);
    final now = DateTime.now();

    final shotKey = GlobalKey();
    final events = <String>[];
    var messages = <AvaBubbleMessage>[];

    /// [crop] (dp) — экраннинг шу қисми (робот атрофи яқиндан).
    Future<void> shot(String name, {Rect? crop}) async {
      final boundary = shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await t.runAsync(() async {
        var img = await boundary.toImage(pixelRatio: _dpr);
        if (crop != null) {
          final c = crop.intersect(Offset.zero & const Size(_w, _h));
          final src = Rect.fromLTRB(c.left * _dpr, c.top * _dpr, c.right * _dpr, c.bottom * _dpr);
          final rec = ui.PictureRecorder();
          Canvas(rec).drawImageRect(img, src, Offset.zero & src.size, Paint()..filterQuality = FilterQuality.high);
          img = await rec.endRecording().toImage(src.width.round(), src.height.round());
        }
        final data = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$_outDir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
      });
      // ignore: avoid_print
      print('screen: $_outDir/$name.png');
    }

    Future<void> app(AvaBubbleController c) async {
      // Янги навигатор (эски GlobalKey қайта ишлатилса, навигатор ҳолати кўчиб, янги кузатувчи route'ларни кўрмайди).
      final nav = GlobalKey<NavigatorState>();
      await t.pumpWidget(RepaintBoundary(
        key: shotKey,
        child: MaterialApp(
          key: UniqueKey(),
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          locale: _uzCyrl,
          supportedLocales: const [_uzCyrl],
          localizationsDelegates: [
            JsonL10nDelegate('uz_Cyrl'),
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          navigatorKey: nav,
          navigatorObservers: [c.tracker],
          builder: (context, child) => AvaBubbleOverlay(
            controller: c,
            navigator: () => nav.currentState,
            messages: (_) async => messages,
            tips: (_) async => const [],
            onMessage: (_, __, ___) async {},
            onEvent: events.add,
            child: child!,
          ),
          home: AvaBubbleScope(controller: c, root: true, module: AvaBubbleModules.home, child: const _Home()),
        ),
      ));
      await t.pump();
      await t.runAsync(() async {
        final ctx = t.element(find.byType(_Home));
        for (final e in _markets) {
          await precacheImage(AssetImage(e.imagePath!), ctx);
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await t.pump();
    }

    Future<void> advance(Duration d, {Duration step = const Duration(milliseconds: 20)}) async {
      var left = d;
      while (left > Duration.zero) {
        final s = left < step ? left : step;
        await t.pump(s);
        left -= s;
      }
    }

    // Шар (эга 2026-12-17): айланиш — [AvaRobot.yaw] (виджет бурилмайди).
    double spinCos() {
      final f = find.byKey(const ValueKey('ava_bubble_spin'));
      if (f.evaluate().isEmpty) return 1;
      return math.cos(t.widget<AvaRobot>(find.byType(AvaRobot)).yaw);
    }

    AvaRobotState robot() => t.state<AvaRobotState>(find.byType(AvaRobot));
    final robotBox = find.byKey(const ValueKey('ava_bubble_robot'));
    ({double rise, double scale, double alpha}) shadow() =>
        t.widget<AvaRobotGroundShadow>(find.byKey(const ValueKey('ava_bubble_shadow'))).debugShadow;

    /// Робот атрофи (соя ва гап бошланиши билан) — яқиндан расм учун.
    Rect zoom() => Rect.fromCenter(center: t.getRect(robotBox).center + const Offset(-20, 10), width: 170, height: 150);

    // 1–6: хабарсиз илова.
    final c = AvaBubbleController(moduleOn: () => true);
    await app(c);
    final start = t.binding.clock.now();
    await advance(const Duration(seconds: 2), step: const Duration(milliseconds: 100));
    await shot('bubble_v2_1_idle_home');

    // 10–11: экранда тинч турганда тебраниш (эга 2026-12-14, #3) — чап ва ўнг чети (±3°, четларда 2 px кўтарилган).
    var swayLeft = false, swayRight = false;
    for (var i = 0; i < 300 && !(swayLeft && swayRight); i++) {
      await t.pump(const Duration(milliseconds: 10));
      final a = robot().debugSway.angle;
      if (!swayLeft && a <= -0.99 * kAvaSwayAngle) {
        swayLeft = true;
        await shot('bubble_v2_10_sway_left');
      }
      if (!swayRight && a >= 0.99 * kAvaSwayAngle) {
        swayRight = true;
        await shot('bubble_v2_11_sway_right');
      }
    }
    expect((swayLeft, swayRight), (true, true));

    // 2–3: 7 с даги сакраш — ён кўриниш (≈70°) ва орқаси (юзсиз дубулға).
    await advance(const Duration(milliseconds: 6900) - t.binding.clock.now().difference(start),
        step: const Duration(milliseconds: 100));
    var side = false, back = false;
    for (var i = 0; i < 80 && !(side && back); i++) {
      await t.pump(const Duration(milliseconds: 10));
      final cos = spinCos();
      if (!side && cos > 0.2 && cos < 0.45) {
        side = true;
        await shot('bubble_v2_2_spin_side');
      }
      if (side && !back && cos < -0.9) {
        back = true;
        await shot('bubble_v2_3_spin_back');
      }
    }
    expect((side, back), (true, true), reason: events.join(','));

    // 4: экран айлантирилди — ўнг четдан мўралаш (иккита қўл; 75 % кўринади — эга 2026-12-14, «яна 15%»). Ўзича
    // (3 сакрашдан кейин) мўраламайди — эга 2026-12-14, кейинги қарор.
    await advance(const Duration(seconds: 1), step: const Duration(milliseconds: 100));
    expect(events, isNot(contains('peek')));
    await t.drag(find.byKey(const ValueKey('home_list')), const Offset(0, -160));
    await advance(const Duration(milliseconds: 1200), step: const Duration(milliseconds: 50));
    expect(events, contains('peek'));
    expect(find.byKey(const ValueKey('ava_bubble_hand_top')), findsOneWidget);
    await shot('bubble_v2_4_peek_right_v2');

    // 9: мўралаётганга тегилди (2 с ичида) — сакраб чиқади, кулади ва кўзини қисади (эга 2026-12-14, #2): кўз
    // қисилган кадр.
    final r = t.getRect(robotBox);
    await t.tapAt(Offset(_w - 8, r.center.dy));
    final tapped = t.binding.clock.now();
    var winked = false;
    for (var i = 0; i < 100 && !winked; i++) {
      await t.pump(const Duration(milliseconds: 10));
      final f = robot().debugFace;
      // Кўз қисишнинг ўртаси (чайқалиш энг кам) — расмда юз тик.
      if (f != null && f.left == AvaRobotEye.open && f.right == AvaRobotEye.closed && f.bounce > -0.5) {
        winked = true;
        await shot('bubble_v2_9_laugh_wink');
      }
    }
    expect(winked, isTrue);

    // 6: кулгидан кейин — салом.
    await advance(const Duration(milliseconds: 1300) - t.binding.clock.now().difference(tapped),
        step: const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('ava_bubble_balloon')), findsOneWidget);
    await shot('bubble_v2_6_greeting_after_tap');

    // 5: чап четга сурилди ва экран айлантирилди — чап четдан мўралаш.
    await advance(const Duration(seconds: 7), step: const Duration(milliseconds: 100));
    await c.savePosition(right: false, dy: 0.55);
    await t.pump();
    await advance(const Duration(milliseconds: 600), step: const Duration(milliseconds: 50));
    await t.drag(find.byKey(const ValueKey('home_list')), const Offset(0, -160));
    await advance(const Duration(milliseconds: 1200), step: const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('ava_bubble_peek')), findsOneWidget);
    await shot('bubble_v2_5_peek_left_v2');

    // 7: янги очилиш — хабарлар ҳақиқий ясовчилардан (уй — a, нарх — c), ҳар сакрашда биттадан.
    messages = [
      avaRealtyMessage(3)!,
      avaPriceDropMessage(_index(now), _taxonomy, now)!,
    ];
    SharedPreferences.setMockInitialValues({}); // ўнг чет (сукут)
    final c2 = AvaBubbleController(moduleOn: () => true);
    await app(c2);
    await advance(const Duration(milliseconds: 8200), step: const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('ava_bubble_balloon')), findsOneWidget, reason: events.join(','));
    await shot('bubble_v2_7a_message_realty');
    // Кейинги сакраш — кейинги хабар (гап тугагач; ≈7 с).
    await advance(const Duration(seconds: 6), step: const Duration(milliseconds: 100));
    for (var i = 0; i < 40 && !events.any((e) => e.startsWith('balloon:drop:')); i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await advance(const Duration(milliseconds: 500), step: const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('ava_bubble_balloon')), findsOneWidget, reason: events.join(','));
    await shot('bubble_v2_7b_message_price_drop');

    // 12–16 (эга 2026-12-14, кейинги қарор): ер сояси, айлантириш пайтида мўралаш, 2 с дан кейин ўзи сакраб чиқиш.
    messages = [];
    SharedPreferences.setMockInitialValues({}); // ўнг чет (сукут)
    final c3 = AvaBubbleController(moduleOn: () => true);
    events.clear();
    await app(c3);
    final start3 = t.binding.clock.now();
    await advance(const Duration(seconds: 1), step: const Duration(milliseconds: 50));

    // 12a: тинч турган робот ва остидаги ер сояси (оралиқ билан).
    await shot('bubble_v2_12a_idle_floating_shadow');
    await shot('bubble_v2_12a_idle_floating_shadow_zoom', crop: zoom());

    // 13a/13b: тебраниш чўққиси (робот 2 px юқорида — соя кичикроқ ва очроқ) ва туби (2 px пастда — каттароқ,
    // тўқроқ).
    var bobTop = false, bobBottom = false;
    for (var i = 0; i < 400 && !(bobTop && bobBottom); i++) {
      await t.pump(const Duration(milliseconds: 10));
      final dy = robot().debugSway.dy;
      if (!bobTop && dy <= -0.98 * kAvaSwayLift) {
        bobTop = true;
        // ignore: avoid_print
        print('bob top: ${shadow()}');
        await shot('bubble_v2_13a_bob_top_shadow');
        await shot('bubble_v2_13a_bob_top_shadow_zoom', crop: zoom());
      }
      if (!bobBottom && dy >= 0.98 * kAvaSwayLift) {
        bobBottom = true;
        // ignore: avoid_print
        print('bob bottom: ${shadow()}');
        await shot('bubble_v2_13b_bob_bottom_shadow');
        await shot('bubble_v2_13b_bob_bottom_shadow_zoom', crop: zoom());
      }
    }
    expect((bobTop, bobBottom), (true, true));

    // 12b: 7 с даги сакраш чўққиси — соя ерда қолади, анча кичик ва оч.
    await advance(const Duration(milliseconds: 6900) - t.binding.clock.now().difference(start3),
        step: const Duration(milliseconds: 50));
    var hopTop = false;
    for (var i = 0; i < 200 && !hopTop; i++) {
      await t.pump(const Duration(milliseconds: 10));
      if (events.contains('hop') && shadow().rise >= 0.97 * kAvaHopHeight) {
        hopTop = true;
        // ignore: avoid_print
        print('hop top: ${shadow()}');
        await shot('bubble_v2_12b_hop_top_shadow');
        await shot('bubble_v2_12b_hop_top_shadow_zoom', crop: zoom());
      }
    }
    expect(hopTop, isTrue, reason: events.join(','));
    await advance(const Duration(seconds: 1), step: const Duration(milliseconds: 50));

    // 14: айлантириш пайтида (бармоқ ҳали экранда) — мўралаб турибди, соя йўқ.
    final g = await t.startGesture(t.getCenter(find.byKey(const ValueKey('home_list'))));
    for (var i = 0; i < 8; i++) {
      await g.moveBy(const Offset(0, -20));
      await t.pump(const Duration(milliseconds: 60));
    }
    expect(find.byKey(const ValueKey('ava_bubble_peek')), findsOneWidget, reason: events.join(','));
    expect(shadow().alpha, 0);
    await shot('bubble_v2_14_peek_during_scroll');
    for (var i = 0; i < 4; i++) {
      await g.moveBy(const Offset(0, -20));
      await t.pump(const Duration(milliseconds: 60));
    }
    await g.up();
    final released = t.binding.clock.now();

    // 15: айлантириш тўхтагач ≈2 с — ўзи сакраб чиқади, кулади ва кўзини қисади (кўз қисилган кадр).
    for (var i = 0; i < 300 && !events.contains('return'); i++) {
      await t.pump(const Duration(milliseconds: 10));
    }
    expect(events, contains('return'));
    // ignore: avoid_print
    print('return after ${t.binding.clock.now().difference(released).inMilliseconds} ms');
    var returnWink = false;
    for (var i = 0; i < 100 && !returnWink; i++) {
      await t.pump(const Duration(milliseconds: 10));
      final f = robot().debugFace;
      if (f != null && f.left == AvaRobotEye.open && f.right == AvaRobotEye.closed && f.bounce > -0.5) {
        returnWink = true;
        await shot('bubble_v2_15_return_laugh_wink');
        await shot('bubble_v2_15_return_laugh_wink_zoom', crop: zoom());
      }
    }
    expect(returnWink, isTrue);

    // 16: қайтгандан кейин — жойида, соя билан, САЛОМСИЗ (салом фақат босилганда).
    await advance(const Duration(milliseconds: 1500), step: const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('ava_bubble_open')), findsOneWidget);
    expect(find.byKey(const ValueKey('ava_bubble_balloon')), findsNothing);
    expect(events.where((e) => e.startsWith('greeting:')), isEmpty);
    await shot('bubble_v2_16_after_return_no_greeting');

    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  }, skip: !_enabled);
}
