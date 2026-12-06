// Эга 2026-12-06: Супермаркет одамчалари — пастки «FOOD City» карточкасига тушиш (осилиб / сирпаниб / сакраб),
// пастки қатордан қайтиш ва тепага чиқиш намунаси. ҲАҚИҚИЙ карточкалар (HomeLiteSection + HomeLiteCard, иловадаги
// leadingPairWrapper каби), 375 dp эни.
// Фақат `AVA_SCREENS=1` билан ишлайди (оддий тест прогонида ўтказиб юборилади):
//   $env:AVA_SCREENS='1'; flutter test test/features/home/home_crowd_screens_test.dart
// Натижа: build/screens/home_crowd_fc_<n>_<ҳолат>.png (pixelRatio 3). Кадр вақтлари — HomeCrowdProbe дан
// (painter билан ўша модел), шунинг учун ҳар кадрда керакли ҳолат аниқ кўринади.
// Эга 2026-12-06: исм билан чақириш — build/screens/home_crowd_live_<m|f>_<n>_<вақт>.png: қатлам иловадагидек
// очилади ва вақт ҳақиқатан юради (кўрингандан 1,2 / 1,7 / 3,0 с ва чақиришлар орасидаги оддий гап).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/home/widgets/home_cards_crowd_overlay.dart';
import 'package:ava_gurlan/features/home/widgets/home_global_search.dart';
import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart';
import 'package:ava_gurlan/features/home/widgets/home_markets_block.dart';
import 'package:ava_gurlan/features/home/widgets/home_services_olx_row.dart';
import 'package:ava_gurlan/features/home/widgets/service_spotlight_item.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_basket.dart' show smBasketImage;
import 'package:ava_gurlan/l10n/app_localizations.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

final _enabled = Platform.environment['AVA_SCREENS'] == '1';

const _width = 375.0;
const _pad = 16.0; // бош саҳифа ён чети — карточкалар эни 343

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

final _sm = kHomeMarketEntries.firstWhere((e) => e.id == 'supermarket');
final _el = kHomeMarketEntries.firstWhere((e) => e.id == 'electronics');
final _images = [_sm.imagePath!, _el.imagePath!, smBasketImage(birthday: false)];

class _Frame extends StatelessWidget {
  const _Frame({required this.offset, required this.ceiling, required this.viewer});

  /// `null` — иловадагидек (саҳна бошланиши — [HomeCrowdCallProbe.origin]).
  final ValueListenable<double?> offset;
  final GlobalKey ceiling;

  /// Эга 2026-12-06: (исм, жинс) — исм билан чақириш намунаси учун; бўш — чақириш йўқ.
  final ValueListenable<(String, String)> viewer;

  @override
  Widget build(BuildContext context) {
    String tr(String k) => AppLocalizations.of(context)!.translate(k);
    HomeLiteCardData market(HomeMarketEntry e) => HomeLiteCardData(
        id: 'market_${e.id}', title: tr(e.titleKey), caption: tr(e.sloganKey), imagePath: e.imagePath, icon: e.icon, onTap: () {});
    return Scaffold(
      backgroundColor: Theme.of(context).extension<AvaColors>()!.bg,
      body: Padding(
        padding: const EdgeInsets.fromLTRB(_pad, 12, _pad, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            KeyedSubtree(key: ceiling, child: HomeGlobalSearchBar(onOpenEntry: (_) async {}, onOpenClip: (_) async {})),
            ListenableBuilder(
              listenable: Listenable.merge([offset, viewer]),
              builder: (context, _) => HomeLiteSection(
                title: tr('home_markets_block_title'),
                titleTrailing: HomeAllServicesHeader(
                  items: [ServiceSpotlightItem(moduleId: 'jobs', label: 'jobs', icon: Icons.circle, onTap: () {})],
                  onTap: () {},
                ),
                titleTrailingLabel: tr('home_services_all_title'),
                // home_markets_block.dart dagi leadingPairWrapper bilan bir xil (faqat vaqt — namuna uchun).
                leadingPairWrapper: (pair) => HomeCardsCrowdOverlay(
                  key: ValueKey((offset.value, viewer.value)),
                  phrases: [for (var i = 1; i <= 7; i++) tr('home_crowd_p$i')],
                  topCardHeight: kHomeLiteCardHeight,
                  ceilingKey: ceiling,
                  viewerName: viewer.value.$1,
                  viewerGender: viewer.value.$2,
                  callTexts: (
                    male1: tr('home_crowd_call_1m'),
                    female1: tr('home_crowd_call_1f'),
                    male2: tr('home_crowd_call_2m'),
                    female2: tr('home_crowd_call_2f'),
                    third: tr('home_crowd_call_3'),
                  ),
                  debugTimeOffset: offset.value,
                  child: pair,
                ),
                cards: [
                  market(_sm),
                  // «FOOD City» (эга 2026-12-06, feat/foodcity-card: foodCityHomeCard) — ном таржимасиз.
                  HomeLiteCardData(
                    id: 'foodcity',
                    title: 'FOOD City',
                    caption: 'Озиқ-овқат уйингизгача',
                    icon: Icons.local_grocery_store_rounded,
                    imagePath: smBasketImage(birthday: false),
                    onTap: () {},
                  ),
                  market(_el),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Кадрлар: (номи, умумий вақт). Модел бўйича биринчи мос одамни топади.
List<(String, double)> _frames() {
  const w = _width - 2 * _pad;
  final out = <(String, double)>[];
  bool has(String name) => out.any((f) => f.$1 == name);
  for (var k = 1; k < 30 && out.length < 6; k++) {
    final pr = HomeCrowdProbe(k, width: w);
    for (var i = 0; i < pr.count; i++) {
      if (!pr.down(i)) continue;
      final t0 = pr.start + pr.dropAt(i);
      final kind = pr.descent(i)!;
      if (kind == 'hang' && !has('1_osilib')) out.add(('1_osilib', t0 + 0.8));
      if (kind == 'hang' && !has('2_osilib_tushish')) out.add(('2_osilib_tushish', t0 + 1.3));
      if (kind == 'slide' && !has('3_sirpanib')) out.add(('3_sirpanib', t0 + 0.62));
      if (kind == 'jump' && !has('4_sakrab')) out.add(('4_sakrab', t0 + 0.36));
      if (pr.climbs(i) && !has('6_tepaga_chiqish')) {
        out.add(('5_pastdan_qaytish', pr.start + pr.climbAt(i) - 3));
        out.add(('6_tepaga_chiqish', pr.start + pr.climbAt(i) + 1.15));
      }
    }
  }
  return out..sort((a, b) => a.$1.compareTo(b.$1));
}

void main() {
  setUpAll(() async {
    if (!_enabled) return;
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
    await _loadFonts();
  });

  testWidgets('Супермаркет → FOOD City: тушиш, пастдан қайтиш, тепага чиқиш (375 dp)', (t) async {
    final frames = _frames();
    expect(frames, hasLength(6), reason: '$frames');
    await _shoot(t, [for (final (name, at) in frames) ('home_crowd_fc_$name', at, ('', ''), false)]);
  }, skip: !_enabled);

  // Эга 2026-12-06 («очилгандан 1 сониядан кейин», «алмашиниб чиқсин»): қатлам очилади, вақт юради — 1,2 с: 1-гап
  // олдиндагида; 1,7 с: 2-гап орқасидагида (1-гап хиралашяпти); 3,0 с: 3-гап ундан кейингисида; кейин чақиришдан
  // 2 с ўтиб — битта оддий гап (кейинги чақиригача). Эркак ва аёл варианти — ҳар бири янги очилган қатлам.
  // Эга 2026-12-06 («ким кутиб ўтиради»): мос уч киши югурувчилардан ҳам — эркак вариантида биринчи шундай
  // чақиришнинг 2-гапи (5-кадр).
  testWidgets('исм билан чақириш: Алишер (эркак) / Малика (аёл), очилгандан кейин, 375 dp', (t) async {
    final pr = HomeCrowdCallProbe(width: _width - 2 * _pad);
    final talk = pr.talk(pr.origin + 3600);
    expect(talk.first.kind, 'call');
    expect(talk[1].kind, 'phrase');
    final phraseAt = talk[1].at - pr.origin + 2.0; // оддий гап кўтарилмоқда
    final runnersAt =
        talk.firstWhere((e) => e.kind == 'call' && e.dir > 0 && e.at - pr.origin > phraseAt).at - pr.origin + 0.7;
    String s(double v) => v.toStringAsFixed(1);
    await _shoot(t, [
      for (final (g, who) in [('m', ('Алишер Каримов', 'male')), ('f', ('Малика', 'female'))]) ...[
        ('home_crowd_live_${g}_1_1.2s', 1.2, who, true),
        ('home_crowd_live_${g}_2_1.7s', 1.7, who, true),
        ('home_crowd_live_${g}_3_3.0s', 3.0, who, true),
        ('home_crowd_live_${g}_4_gap_phrase_${s(phraseAt)}s', phraseAt, who, true),
        if (g == 'm') ('home_crowd_live_m_5_runners_${s(runnersAt)}s', runnersAt, who, true),
      ],
    ]);
  }, skip: !_enabled);
}

/// [frames]: (файл номи, вақт, (исм, жинс), live) → build/screens/<номи>.png. `live` — қатлам иловадагидек очилади
/// ва вақт (кўринган вақт, с) ҳақиқатан юради (исм/жинс ўзгарса — янги қатлам); акс ҳолда вақт — умумий painter вақти
/// (ҳар кадр — шу пайтдан бошланган янги қатлам).
Future<void> _shoot(WidgetTester t, List<(String, double, (String, String), bool)> frames) async {
  // Олдинги тестда кешланган тил файли фьючерси ўша тестнинг (тугаган) вақт зонасида — қайта юкланади.
  rootBundle.clear();
  final offset = ValueNotifier<double?>(0);
  final viewer = ValueNotifier<(String, String)>(('', ''));
  final ceiling = GlobalKey();
  final key = GlobalKey();
  await t.binding.setSurfaceSize(const Size(_width, 380));
  await t.pumpWidget(RepaintBoundary(
    key: key,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      locale: const Locale.fromSubtags(languageCode: 'uz', scriptCode: 'Cyrl'),
      supportedLocales: const [
        Locale.fromSubtags(languageCode: 'uz', scriptCode: 'Cyrl'),
        Locale.fromSubtags(languageCode: 'uz', scriptCode: 'Latn'),
        Locale('ru'),
      ],
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: _Frame(offset: offset, ceiling: ceiling, viewer: viewer),
    ),
  ));
  // Тил файллари (AppLocalizations) асинхрон юкланади — экран шундан кейин қурилади.
  for (var i = 0; i < 20 && find.byType(_Frame).evaluate().isEmpty; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
  await t.runAsync(() async {
    final ctx = t.element(find.byType(_Frame));
    for (final p in _images) {
      await precacheImage(AssetImage(p), ctx);
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });
  await t.pump();
  Directory('build/screens').createSync(recursive: true);
  var now = 0.0;
  for (final (name, at, who, live) in frames) {
    if (!live) {
      viewer.value = who;
      offset.value = at - 0.5; // painter: t = вақт + 0.5
      await t.pump(); // янги қатлам ҳолати, тикер ёқилади
      await t.pump(); // биринчи tick: вақт = offset, шифт ўлчанади
      await t.pump();
    } else {
      if (offset.value != null || viewer.value != who) {
        viewer.value = who;
        offset.value = null;
        await t.pump(); // янги қатлам, тикер ёқилади
        await t.pump(); // биринчи tick: кўринган вақт 0
        now = 0;
      }
      await t.pump(Duration(microseconds: ((at - now) * 1e6).round()));
      now = at;
    }
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await t.runAsync(() async {
      final img = await boundary.toImage(pixelRatio: 3);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      File('build/screens/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }
  expect(t.takeException(), isNull);
  await t.pumpWidget(const SizedBox());
  await t.binding.setSurfaceSize(null);
}
