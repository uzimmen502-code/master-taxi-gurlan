// Эга 2026-12-06: Супермаркет одамчалари — пастки «FOOD City» карточкасига тушиш (осилиб / сирпаниб / сакраб),
// пастки қатордан қайтиш ва тепага чиқиш намунаси. ҲАҚИҚИЙ карточкалар (HomeLiteSection + HomeLiteCard, иловадаги
// leadingPairWrapper каби), 375 dp эни.
// Фақат `AVA_SCREENS=1` билан ишлайди (оддий тест прогонида ўтказиб юборилади):
//   $env:AVA_SCREENS='1'; flutter test test/features/home/home_crowd_screens_test.dart
// Натижа: build/screens/home_crowd_fc_<n>_<ҳолат>.png (pixelRatio 3; бошқа папка — `AVA_SCREENS_DIR`). Кадр
// вақтлари — HomeCrowdProbe дан (painter билан ўша модел), шунинг учун ҳар кадрда керакли ҳолат аниқ кўринади.
// Эга 2026-12-06: исм билан чақириш — home_crowd_live_<m|f>_<n>_<ҳолат>_<вақт>.png: қатлам иловадагидек
// очилади ва вақт ҳақиқатан юради (1/2/3-гап — оддий гапдек кўтарилиб катталашади, ўз одами устида; 3-гап ва
// чақиришдан кейинги оддий гап — бир неча пайтда (кўтарилиш/катталашиш кетма-кетлиги); ёзуви экран четига энг яқин
// келган пайт — у ҳам экран ичида; эга 2026-12-07: 296 энли карточкаларда энг узун гап кичрайтирилган, охирги ўлчамида).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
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
final _outDir = Platform.environment['AVA_SCREENS_DIR'] ?? 'build/screens';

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
  // Эга 2026-12-15: гуруҳда энг кўпи битта тушади — кўпроқ гуруҳ (аввал 30).
  for (var k = 1; k < 80 && out.length < 6; k++) {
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

  // Эга 2026-12-06 («очилгандан 1 сониядан кейин», «алмашиниб чиқсин»; «олдинги матнлар чиқиши каби плавний,
  // катталашадиган бўлсин», «айтилган гап айтган одам билан бирга юради»): қатлам очилади, вақт юради — 1-гап
  // олдиндагининг тепасидан чиқди; 2-гап орқасидагида (1-гап хиралашяпти); 3-гап ундан кейингисининг устида
  // кўтарилиб катталашган; чақиришдан кейинги оддий гап; ёзуви (катталашган, тўлиқ кўринган) экран четига энг яқин
  // келган пайт — у ҳам экран ичида. Эркак ва аёл варианти — ҳар бири янги очилган қатлам.
  testWidgets('исм билан чақириш: Алишер (эркак) / Малика (аёл), очилгандан кейин, 375 dp', (t) async {
    const w = _width - 2 * _pad;
    final m = jsonDecode(File('assets/lang/uz_Cyrl.json').readAsStringSync()) as Map<String, dynamic>;
    final phrases = [for (var i = 1; i <= 7; i++) m['home_crowd_p$i'] as String];
    final texts = (
      male1: m['home_crowd_call_1m'] as String,
      female1: m['home_crowd_call_1f'] as String,
      male2: m['home_crowd_call_2m'] as String,
      female2: m['home_crowd_call_2f'] as String,
      third: m['home_crowd_call_3'] as String,
    );
    String s(double v) => v.toStringAsFixed(1);
    final frames = <(String, double, (String, String), bool)>[];
    for (final (g, who) in [('m', ('Алишер Каримов', 'male')), ('f', ('Малика', 'female'))]) {
      // Painter билан ўша режа (иловадаги шрифт ва матнлар).
      final pr = HomeCrowdCallProbe(
          width: w,
          phrases: phrases,
          callLines: homeCrowdCallLines(name: who.$1, gender: who.$2, texts: texts),
          fontFamily: 'Inter');
      final talk = pr.talk(pr.origin + 900);
      expect(talk.first.kind, 'call');
      final c = talk.first.at - pr.origin;
      // Эга 2026-12-08: вақтлар гаплар оралиғидан ([HomeCrowdCallProbe.step]) — 1-гап, 2-гап (1-гап ҳали кўтарилмоқда),
      // 3-гап бир неча пайтда (олдинги гаплар ҳам охиригача кўтарилади, қидирув юқори чегарасигача).
      const st = HomeCrowdCallProbe.step;
      final mine = <(String, double, (String, String), bool)>[
        ('home_crowd_live_${g}_1_line1_${s(c + 1.0)}s', c + 1.0, who, true),
        ('home_crowd_live_${g}_2_line2_${s(c + st + 1.0)}s', c + st + 1.0, who, true),
        if (g == 'f') ('home_crowd_live_f_3_line3_${s(c + 2 * st + 1.5)}s', c + 2 * st + 1.5, who, true),
      ];
      if (g == 'm') {
        // 3-гап ва чақиришдан кейинги оддий гап — бир неча пайтда: ўз одами устида кўтарилиб катталашади, у билан юради.
        const abc = 'abcd';
        for (final (n, u) in [2 * st + 0.5, 2 * st + 1.5, 2 * st + 2.5, 2 * st + 3.6].indexed) {
          mine.add(('home_crowd_live_m_3${abc[n]}_line3_${s(c + u)}s', c + u, who, true));
        }
        final p0 = talk.firstWhere((e) => e.kind == 'phrase').at - pr.origin;
        for (final (n, u) in [0.6, 1.6, 2.6, 3.5].indexed) {
          mine.add(('home_crowd_live_m_4${abc[n]}_phrase_${s(p0 + u)}s', p0 + u, who, true));
        }
        // Эга 2026-12-07 («ҳа, улар ҳам айтсин»): пастки (FOOD City) қатордан қайтаётган одам гапи — ўша қатор устидан.
        final lowTalk = talk.firstWhere((e) => e.kind == 'phrase' && pr.lines(e.at + 1.0).single.row == 'low');
        final lowAt = lowTalk.at - pr.origin + 1.6;
        mine.add(('home_crowd_live_m_6_lower_row_speaker_${s(lowAt)}s', lowAt, who, true));
        // Эга 2026-12-07 («одамлар зичроқ юрсин»): Супермаркет қаторида сумкали одам энг кўп бўлган пайт (биринчи 3 дақиқа,
        // ёзув кўринадиган кадрлар).
        var dense = 0.0, most = -1;
        for (var f = 0; f < 180 * 10; f++) {
          final at = pr.origin + f / 10;
          if (pr.lines(at).isEmpty) continue;
          final kNow = (at / HomeCrowdCallProbe.groupPeriod).floor();
          var c = 0;
          for (var k = kNow - HomeCrowdCallProbe.groupsBack; k <= kNow; k++) {
            final g = HomeCrowdProbe(k, width: w);
            for (var i = 0; i < g.count; i++) {
              final st = g.at(i, at - g.start);
              if (st != null && st.row == 'top' && st.act == 'walk' && st.x > 0 && st.x < w) c++;
            }
          }
          if (c > most) {
            most = c;
            dense = at - pr.origin;
          }
        }
        // ignore: avoid_print
        print('dense frame: +${s(dense)} s, $most walkers on the Supermarket row');
        mine.add(('home_crowd_live_m_7_dense_top_row_${s(dense)}s', dense, who, true));
        // Тўлиқ кўринган (alpha ≥ 0,9), катталашган (≥ 0,75) ёзув экран четига энг яқин келган кадр (15 дақиқада).
        var edge = 0.0, room = double.infinity;
        var what = '';
        for (var f = 0; f < 900 * 30; f++) {
          final at = pr.origin + f / 30;
          for (final l in pr.lines(at)) {
            if (l.alpha < 0.9 || l.scale < 0.75) continue;
            final r = math.min(l.x - l.width / 2, w - l.x - l.width / 2);
            if (r < room) {
              room = r;
              edge = at - pr.origin;
              what = '${l.kind}${l.line} x=${l.x.toStringAsFixed(1)} scale=${l.scale.toStringAsFixed(2)} '
                  'maxHalf=${l.maxHalf.toStringAsFixed(1)}';
            }
          }
        }
        // ignore: avoid_print
        print('edge frame: +${s(edge)} s, text ${room.toStringAsFixed(1)} px from the edge ($what)');
        expect(room, greaterThanOrEqualTo(0));
        mine.add(('home_crowd_live_m_5_edge_${s(edge)}s', edge, who, true));
      }
      mine.sort((a, b) => a.$2.compareTo(b.$2));
      // Ҳар кадрдаги ёзувлар (зонд — painter билан ўша ҳисоб): айтган одам x и, ёзув маркази, катталик, шаффофлик ва
      // энг катта ўлчамида экран четигача қолган жой (≥ 0 — сиғади).
      for (final (name, at, _, _) in mine) {
        for (final l in pr.lines(pr.origin + at)) {
          // ignore: avoid_print
          print('$name: ${l.kind}${l.line} speakerX=${l.speakerX.toStringAsFixed(1)} x=${l.x.toStringAsFixed(1)} '
              'y=${l.y.toStringAsFixed(1)} scale=${l.scale.toStringAsFixed(2)} alpha=${l.alpha.toStringAsFixed(2)} '
              'roomAtMax=${math.min(l.x - l.maxHalf, w - l.x - l.maxHalf).toStringAsFixed(1)}');
        }
      }
      frames.addAll(mine);
    }
    await _shoot(t, frames);

    // Эга 2026-12-07: тор экран (карточкалар эни 296) — энг узун оддий гап энг кўп кичрайтирилган пайти, охирги тўлиқ
    // кўринган ўлчамида (гап бошидан 0,82 × 4,4 с; кейин шифт остида эрийди).
    const narrow = 296.0;
    final who = ('Алишер Каримов', 'male');
    final np = HomeCrowdCallProbe(
        width: narrow,
        phrases: phrases,
        callLines: homeCrowdCallLines(name: who.$1, gender: who.$2, texts: texts),
        fontFamily: 'Inter');
    var longest = 0;
    for (var n = 1; n < phrases.length; n++) {
      if (np.phraseHalf(n) > np.phraseHalf(longest)) longest = n;
    }
    final said = np.talk(np.origin + 900).where((e) => e.kind == 'phrase' && e.phrase == longest).toList()
      ..sort((a, b) => a.scales.single.compareTo(b.scales.single));
    final end = said.first.at - np.origin + 0.82 * HomeCrowdCallProbe.phraseLife;
    final name = 'home_crowd_live_w296_longest_p${longest + 1}_end_${s(end)}s';
    for (final l in np.lines(np.origin + end)) {
      // ignore: avoid_print
      print('$name: "${phrases[longest]}" ${l.kind}${l.line} row=${l.row} factor=${l.factor.toStringAsFixed(2)} '
          'scale=${l.scale.toStringAsFixed(2)} speakerX=${l.speakerX.toStringAsFixed(1)} x=${l.x.toStringAsFixed(1)} '
          'textWidth=${l.width.toStringAsFixed(1)} roomAtMax=${math.min(l.x - l.maxHalf, narrow - l.x - l.maxHalf).toStringAsFixed(1)}');
    }
    await _shoot(t, [(name, end, who, true)], width: narrow + 2 * _pad);
  }, skip: !_enabled);

  // Эга 2026-12-15 (B вариант): қатлам иловадагидек очилади (Алишер, эркак), вақт юради — гуруҳ (2–3 киши) бирга
  // югуряпти; бўш пауза (экранда энг кам одам, ёзув йўқ); гуруҳ сумкалар билан бирга қайтяпти ва бир аъзоси гапиряпти;
  // исм билан чақириш (эга 2026-12-15: исталган одам(лар) — 2-гапни бошқа одам айтган биринчи чақириш, 1–2-гап
  // кўринади). Номлар: home_crowd_b_<n>_<ҳолат>_<вақт>.png.
  testWidgets('B вариант: гуруҳ югуради, пауза, гуруҳ сумка билан қайтади ва гапиради, чақириш (375 dp)', (t) async {
    const w = _width - 2 * _pad;
    final m = jsonDecode(File('assets/lang/uz_Cyrl.json').readAsStringSync()) as Map<String, dynamic>;
    final phrases = [for (var i = 1; i <= 7; i++) m['home_crowd_p$i'] as String];
    final texts = (
      male1: m['home_crowd_call_1m'] as String,
      female1: m['home_crowd_call_1f'] as String,
      male2: m['home_crowd_call_2m'] as String,
      female2: m['home_crowd_call_2f'] as String,
      third: m['home_crowd_call_3'] as String,
    );
    const who = ('Алишер Каримов', 'male');
    final pr = HomeCrowdCallProbe(
        width: w,
        phrases: phrases,
        callLines: homeCrowdCallLines(name: who.$1, gender: who.$2, texts: texts),
        fontFamily: 'Inter');
    String s(double v) => v.toStringAsFixed(1);
    const period = HomeCrowdCallProbe.groupPeriod, back = HomeCrowdCallProbe.groupsBack;
    final probes = <int, HomeCrowdProbe>{};
    HomeCrowdProbe probe(int k) => probes.putIfAbsent(k, () => HomeCrowdProbe(k, width: w));
    // [at] (кўринган вақт) да карточкалардаги одамлар: (гуруҳ, индекс, ҳолат).
    List<(int, int, HomeCrowdState)> people(double at) {
      final abs = pr.origin + at, kNow = (abs / period).floor();
      return [
        for (var k = kNow - back; k <= kNow; k++)
          for (var i = 0; i < probe(k).count; i++)
            if (probe(k).at(i, abs - probe(k).start) case final st? when st.x > 0 && st.x < w) (k, i, st),
      ];
    }

    double? running, pause, ret;
    var fewest = 99;
    for (var f = 30; f < 180 * 10; f++) {
      final at = f / 10, ps = people(at), quiet = pr.lines(pr.origin + at).isEmpty;
      // Энг янги гуруҳ тўлиқ Супермаркет қаторида, карточка ўртасида югуряпти.
      final kNow = ((pr.origin + at) / period).floor();
      final run = [for (final p in ps) if (p.$1 == kNow && p.$3.act == 'run' && p.$3.row == 'top') p.$3.x];
      if (running == null && run.length == probe(kNow).count && run.every((x) => x > w * 0.3 && x < w * 0.75)) {
        running = at;
      }
      if (quiet && ps.length < fewest) {
        fewest = ps.length;
        pause = at;
      }
    }
    // Оддий гап: гапирувчи Супермаркет қаторида, гуруҳдошлари ҳам сумка билан ёнида қайтяпти.
    for (final e in pr.talk(pr.origin + 600)) {
      if (e.kind != 'phrase') continue;
      final at = e.at - pr.origin + 1.6;
      final (k, _) = e.speakers.single;
      final mates = [for (final p in people(at)) if (p.$1 == k && p.$3.act == 'walk' && p.$3.row == 'top') p];
      if (mates.length >= 2 && pr.lines(e.at + 1.6).single.row == 'top') {
        ret = at;
        break;
      }
    }
    final calls = pr.talk(pr.origin + 600).where((e) => e.kind == 'call');
    final call = calls.firstWhere((e) => e.speakers[0] != e.speakers[1], orElse: () => calls.first);
    final callTime = call.at - pr.origin + HomeCrowdCallProbe.step + 1.0; // 1-гап кўтарилган, 2-гап бошланган
    final frames = <(String, double, (String, String), bool)>[
      ('home_crowd_b_1_group_running_${s(running!)}s', running, who, true),
      ('home_crowd_b_2_pause_${s(pause!)}s', pause, who, true),
      ('home_crowd_b_3_group_return_phrase_${s(ret!)}s', ret, who, true),
      ('home_crowd_b_4_call_${s(callTime)}s', callTime, who, true),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    for (final (name, at, _, _) in frames) {
      final ps = people(at);
      // ignore: avoid_print
      print('$name: ${ps.length} people on the cards '
          '(${ps.map((p) => '${p.$1}/${p.$2}:${p.$3.act}/${p.$3.row}@${p.$3.x.toStringAsFixed(0)}').join(' ')}); '
          'texts ${pr.lines(pr.origin + at).map((l) => '${l.kind}${l.line} by ${l.group}/${l.person}').join(', ')}');
    }
    await _shoot(t, frames);
  }, skip: !_enabled);

  // Эга 2026-12-07 («барча гаплар ўқиладиган даражада катта бўлсин»; чақириш гаплари 1,5 с оралиқда): 1080 × 2460 px
  // телефон (412 dp эни, pixelRatio 1080/412) — оддий гап ва «Сидабилла» чақиришининг 1/2/3-гапи (ҳар бири
  // кейингиси чиққунча тўлиқ кўринадиган пайтда). Ёзув сиғиши ҳисоботи: 360 dp экран (карточкалар эни 328) — 3 тил,
  // 7 гап ва 14 белгили исм билан чақириш гаплари.
  testWidgets('ўқиладиган ёзув: оддий гап ва Сидабилла чақириши, 412 dp (1080 × 2460)', (t) async {
    const phoneW = 412.0, phoneH = 2460 * phoneW / 1080, w = phoneW - 2 * _pad;
    Map<String, dynamic> lang(String l) =>
        jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;
    HomeCrowdCallTexts textsOf(Map<String, dynamic> m) => (
          male1: m['home_crowd_call_1m'] as String,
          female1: m['home_crowd_call_1f'] as String,
          male2: m['home_crowd_call_2m'] as String,
          female2: m['home_crowd_call_2f'] as String,
          third: m['home_crowd_call_3'] as String,
        );
    String s(double v) => v.toStringAsFixed(1);
    // Сиғиш: 0,85 улушда энг катта ўлчамдаги ярим эни (оқ ҳошия + 4 px) ва 328 эни карточкада 2 соатлик режа.
    for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
      final m = lang(l);
      final phrases = [for (var i = 1; i <= 7; i++) m['home_crowd_p$i'] as String];
      for (final (g, name) in [('male', 'Шамшодбекжонов'), ('female', 'Шамшодбекжонов')]) {
        final pr = HomeCrowdCallProbe(
            width: 328,
            phrases: phrases,
            callLines: homeCrowdCallLines(name: name, gender: g, texts: textsOf(m)),
            fontFamily: 'Inter');
        final halves = [for (var n = 0; n < 7; n++) pr.phraseHalf(n).toStringAsFixed(0)].join('/');
        final calls = [for (var j = 0; j < 3; j++) pr.callHalf(j).toStringAsFixed(0)].join('/');
        final ev = pr.talk(pr.origin + 2 * 3600);
        var maxGap = 0.0, minF = 1.0, silent = 0;
        final said = <int>{};
        for (var i = 0; i < ev.length; i++) {
          if (ev[i].kind == 'silent') silent++;
          if (ev[i].kind == 'phrase') said.add(ev[i].phrase);
          for (final f in ev[i].scales) {
            minF = math.min(minF, f);
          }
          if (i > 0) maxGap = math.max(maxGap, ev[i].at - ev[i - 1].end);
        }
        // ignore: avoid_print
        print('fit 360dp $l $g: phrase half at full size $halves (card half 164), call $calls; 2 h: '
            '${ev.where((e) => e.kind == 'call').length} calls, said p${(said.toList()..sort()).map((p) => p + 1).join(',')}, '
            'silent $silent, min factor ${minF.toStringAsFixed(2)}, max gap ${s(maxGap)} s');
        expect(silent, 0);
        expect(said, hasLength(7));
        expect(minF, greaterThanOrEqualTo(HomeCrowdCallProbe.fitFloor - 1e-9));
      }
    }

    final m = lang('uz_Cyrl');
    final phrases = [for (var i = 1; i <= 7; i++) m['home_crowd_p$i'] as String];
    const who = ('Сидабилла', 'male');
    final pr = HomeCrowdCallProbe(
        width: w,
        phrases: phrases,
        callLines: homeCrowdCallLines(name: who.$1, gender: who.$2, texts: textsOf(m)),
        fontFamily: 'Inter');
    final talk = pr.talk(pr.origin + 900);
    final c = talk.firstWhere((e) => e.kind == 'call').at - pr.origin;
    final p0 = talk.firstWhere((e) => e.kind == 'phrase').at - pr.origin;
    const step = HomeCrowdCallProbe.step;
    final frames = <(String, double, (String, String), bool)>[
      for (var j = 0; j < 3; j++) ('crowd_read_call_line${j + 1}_${s(c + j * step + 1.2)}s', c + j * step + 1.2, who, true),
      ('crowd_read_phrase_${s(p0 + 2.0)}s', p0 + 2.0, who, true),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    for (final (name, at, _, _) in frames) {
      for (final l in pr.lines(pr.origin + at)) {
        // ignore: avoid_print
        print('$name: ${l.kind}${l.line} x=${l.x.toStringAsFixed(1)} scale=${l.scale.toStringAsFixed(2)} '
            'alpha=${l.alpha.toStringAsFixed(2)} textWidth=${l.width.toStringAsFixed(1)} '
            'room=${math.min(l.x - l.half, w - l.x - l.half).toStringAsFixed(1)}');
      }
    }
    await _shoot(t, frames, width: phoneW, height: phoneH, pixelRatio: 1080 / phoneW);
  }, skip: !_enabled);
}

/// [frames]: (файл номи, вақт, (исм, жинс), live) → [_outDir]/<номи>.png. `live` — қатлам иловадагидек очилади
/// ва вақт (кўринган вақт, с) ҳақиқатан юради (исм/жинс ўзгарса — янги қатлам); акс ҳолда вақт — умумий painter вақти
/// (ҳар кадр — шу пайтдан бошланган янги қатлам).
Future<void> _shoot(WidgetTester t, List<(String, double, (String, String), bool)> frames,
    {double width = _width, double height = 380, double pixelRatio = 3}) async {
  // Олдинги тестда кешланган тил файли фьючерси ўша тестнинг (тугаган) вақт зонасида — қайта юкланади.
  rootBundle.clear();
  final offset = ValueNotifier<double?>(0);
  final viewer = ValueNotifier<(String, String)>(('', ''));
  final ceiling = GlobalKey();
  final key = GlobalKey();
  await t.binding.setSurfaceSize(Size(width, height));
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
  Directory(_outDir).createSync(recursive: true);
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
      final img = await boundary.toImage(pixelRatio: pixelRatio);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$_outDir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }
  expect(t.takeException(), isNull);
  await t.pumpWidget(const SizedBox());
  await t.binding.setSurfaceSize(null);
}
