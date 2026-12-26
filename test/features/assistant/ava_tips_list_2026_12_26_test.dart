// Робот хабарлари рўйхати v2 (эга 2026-12-26 «мақуллайман», 55 хабар): матнлар (`robot_tip_01`…`robot_tip_55`, 3 тил),
// каталог (гуруҳ, аудитория, амал, бўлим ҳисоби), навбат (бир очилишда ҳар гуруҳдан кўпи билан битта, очилишлар
// бўйича алмашиш; ҳар тоифали бозор — ўз ҳисоби билан; бошқа роль хабарлари бўлим очилганига қарамайди), аудитория
// (ҳайдовчи турлари, «ҳайдовчи эмас», номаълум роллар, танишув ёши), бош саҳифа йўллари ва балон (тор экран + катта
// шрифтда матн тўлиқ кўринади). Сервер чақируви йўқ — ҳаммаси қурилмада.
import 'dart:io';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/assistant/agent/ava_ai_contract.dart' show kAvaTargetIds;
import 'package:ava_gurlan/features/assistant/agent/ava_navigator.dart' show avaNavSpecOf, kRobotNavSpecs;
import 'package:ava_gurlan/features/assistant/digest/ava_digest_hub.dart';
import 'package:ava_gurlan/features/assistant/digest/ava_digest_model.dart' show AvaDigestAction, AvaDigestProfile;
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_messages.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_overlay.dart';
import 'package:ava_gurlan/features/assistant/guide/ava_guide.dart';
import 'package:ava_gurlan/features/assistant/tips/ava_tips.dart';
import 'package:ava_gurlan/features/assistant/tips/ava_usage.dart';
import 'package:ava_gurlan/features/assistant/tour/ava_tour_model.dart' show AvaTourPersona;
import 'package:ava_gurlan/features/home/widgets/home_dating_section.dart'
    show datingAgeAllowed, datingSectionVisibleFor, kDatingMaxViewerAge, kDatingMinViewerAge;
import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart' show homeAdsServicesCardIds;
import 'package:ava_gurlan/features/home/widgets/home_markets_block.dart' show kHomeMarketEntries;
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../markets/taxonomy_fixture.dart';
import '../restaurants/restaurants_l10n_harness.dart';

const _langs = ['uz_Cyrl', 'uz_Latn', 'ru'];

String _no(int n) => n.toString().padLeft(2, '0');
String _key(int n) => 'robot_tip_${_no(n)}';
String _id(int n) => 'tip:n${_no(n)}';

/// Рўйхатнинг «group» устуни (хабар рақамлари билан).
const _groups = <String, List<int>>{
  'supermarket': [1, 2, 3],
  'market:electronics': [4, 5],
  'market:appliances': [6],
  'market:farm': [7, 8],
  'market:meat': [9],
  'market:livestock': [10, 11],
  'services': [12, 13],
  'market:auto': [14, 15],
  'realty': [16, 17],
  'gold': [18, 19],
  'wholesale': [20],
  'factories': [21],
  'china': [22],
  'ads': [23, 24],
  'vacancies': [25, 26],
  'tutors': [27, 28],
  'restaurants': [29, 30],
  'dating': [31, 32],
  'pay': [33, 34],
  'intercity': [35, 36, 37, 38, 39],
  'local_taxi': [40, 41, 42, 43],
  'marshrut': [44, 45, 46],
  'yuk_local': [47, 48],
  'yuk_intercity': [49, 50],
  'railway': [51, 52],
  'air': [53, 54],
  'insurance': [55],
};

/// «Аллақачон фойдаланади» қоидаси учун бўлим ҳисоби (гуруҳ бўйича); `null` — иловада бундай ҳисоб йўқ.
const _sections = <String, String?>{
  'supermarket': AvaGuideSections.supermarket,
  'market:electronics': AvaGuideSections.markets,
  'market:appliances': AvaGuideSections.markets,
  'market:farm': AvaGuideSections.markets,
  'market:meat': AvaGuideSections.markets,
  'market:livestock': AvaGuideSections.markets,
  'services': AvaGuideSections.services,
  'market:auto': AvaGuideSections.markets,
  'realty': AvaGuideSections.realty,
  'gold': AvaGuideSections.gold,
  'wholesale': AvaGuideSections.wholesale,
  'factories': AvaGuideSections.factories,
  'china': AvaGuideSections.china,
  'ads': AvaGuideSections.ads,
  'vacancies': AvaGuideSections.vacancies,
  'tutors': AvaGuideSections.tutors,
  'restaurants': AvaGuideSections.restaurants,
  'dating': null,
  'pay': null,
  'intercity': AvaGuideSections.intercity,
  'local_taxi': AvaGuideSections.localTaxi,
  'marshrut': AvaGuideSections.marshrut,
  'yuk_local': AvaGuideSections.yukLocal,
  'yuk_intercity': AvaGuideSections.yukIntercity,
  'railway': null,
  'air': null,
  'insurance': AvaGuideSections.insurance,
};

/// Гуруҳнинг асосий амали (мавжуд кириш йўли).
const _groupActions = <String, AvaDigestAction>{
  'supermarket': AvaDigestAction.nav('supermarket.home'),
  'market:electronics': AvaDigestAction.nav('market.home', {'marketId': 'electronics'}),
  'market:appliances': AvaDigestAction.nav('market.home', {'marketId': 'appliances'}),
  'market:farm': AvaDigestAction.nav('market.home', {'marketId': 'farm'}),
  'market:meat': AvaDigestAction.nav('market.home', {'marketId': 'meat'}),
  'market:livestock': AvaDigestAction.nav('market.home', {'marketId': 'livestock'}),
  'services': AvaDigestAction.nav('jobs.home', {'kind': 'service'}),
  'market:auto': AvaDigestAction.nav('market.home', {'marketId': 'auto'}),
  'realty': AvaDigestAction.nav('realty.home'),
  'gold': AvaDigestAction.nav('gold.view'),
  'wholesale': AvaDigestAction.nav('wholesale.home'),
  'factories': AvaDigestAction.nav('factories.home'),
  'china': AvaDigestAction.nav('china.home'),
  'ads': AvaDigestAction.nav('jobs.home', {'kind': 'ad'}),
  'vacancies': AvaDigestAction.nav('vacancies.home'),
  'tutors': AvaDigestAction.nav('tutors.home'),
  'restaurants': AvaDigestAction.nav('restaurants.list'),
  'dating': AvaDigestAction.screen('dating'),
  'pay': AvaDigestAction.screen('pay'),
  'intercity': AvaDigestAction.nav('intercity.search'),
  'local_taxi': AvaDigestAction.nav('local_taxi.home'),
  'marshrut': AvaDigestAction.nav('marshrut.home'),
  'yuk_local': AvaDigestAction.nav('yuk_local.home'),
  'yuk_intercity': AvaDigestAction.nav('yuk_intercity.home'),
  'railway': AvaDigestAction.screen('railway'),
  'air': AvaDigestAction.screen('air'),
  'insurance': AvaDigestAction.nav('car_insurance.home'),
};

/// Гуруҳ амалидан фарқ қиладиган хабарлар: «ҳайдовчи эмас» → «＋ → Ҳайдовчи бўлиш»; ҳайдовчи → Иш панели.
const _rowActions = <int, AvaDigestAction>{
  37: AvaDigestAction.create('driver'),
  42: AvaDigestAction.create('driver'),
  45: AvaDigestAction.create('driver'),
  38: AvaDigestAction.work('intercity'),
  39: AvaDigestAction.work('intercity'),
  43: AvaDigestAction.work('local'),
  46: AvaDigestAction.work('marshrut'),
};

/// «Ҳаммага» бўлмаган хабарлар (рўйхатнинг «audience» устуни).
const _audiences = <int, AvaTipAudience>{
  31: AvaTipAudience.dating,
  32: AvaTipAudience.dating,
  37: AvaTipAudience.notDriver,
  42: AvaTipAudience.notDriver,
  45: AvaTipAudience.notDriver,
  38: AvaTipAudience.driverIntercity,
  39: AvaTipAudience.driverIntercity,
  43: AvaTipAudience.driverLocal,
  46: AvaTipAudience.driverMarshrut,
};

/// Рўйхатда йўқ, аввалгидек қолган бўлим хабарлари (55 хабардан КЕЙИН, шу тартибда).
const _extras = ['tip:mixed', 'tip:avagram', 'tip:business_map', 'tip:ev', 'tip:relatives', 'tip:wallet'];

/// Навигаторда бор, лекин AI шартномасида ([kAvaTargetIds]) йўқ нишонлар — фақат робот нишонлари ([kRobotNavSpecs]).
const _robotOnlyNav = {'gold.view', 'china.home', 'factories.home', 'tv_market.home'};

/// Рўйхат матнидаги тугма/бўлим номлари — илованинг ЎЗ ёзуви (калит) билан бир хил бўлиши шарт.
const _uiNames = <int, String>{
  31: 'dating_short_label',
  32: 'dating_short_label',
  33: 'home_lite_pay_title',
  37: 'home_create_driver',
  42: 'home_create_driver',
  45: 'home_create_driver',
  38: 'hub_action_publish',
  39: 'pickup_passengers_btn',
  43: 'hub_action_go_work',
  46: 'marshrut_seg_smena_start',
  47: 'home_lite_yuk_local_title',
  51: 'home_lite_railway_title',
  52: 'home_lite_railway_title',
  53: 'home_lite_air_title',
  54: 'home_lite_air_title',
};

AvaTipSpec _spec(String id) => kAvaTips.firstWhere((t) => t.id == id);

/// Ҳайдовчи эмас, 30 ёш — «ҳаммага», «ҳайдовчи эмас» ва танишув хабарлари аталган кўрувчи.
const _plain = AvaTipViewer(driverKinds: <String>{}, age: 30);

List<String> _q({
  Map<String, AvaSectionUse> usage = const {},
  Map<String, int> seen = const {},
  int today = 1000,
  AvaTipViewer viewer = _plain,
  bool Function(AvaTipSpec tip)? available,
  AvaTourPersona? persona,
}) =>
    [
      for (final t in avaTipQueue(
        usage: usage,
        seen: seen,
        today: today,
        viewer: viewer,
        available: available ?? (_) => true,
        persona: persona,
      ))
        t.id,
    ];

/// Кетма-кет очилишлар (бир кунда): ҳар очилишда навбатдаги ҲАММА хабар «кўрсатилди» деб белгиланади.
List<List<String>> _opens({
  AvaTipViewer viewer = _plain,
  int today = 1000,
  Map<String, int>? seen,
  Map<String, AvaSectionUse> usage = const {},
}) {
  final s = seen ?? <String, int>{};
  final out = <List<String>>[];
  for (var i = 0; i < 12; i++) {
    final ids = _q(usage: usage, seen: s, today: today, viewer: viewer);
    if (ids.isEmpty) break;
    out.add(ids);
    for (final id in ids) {
      s[id] = today;
    }
  }
  return out;
}

Set<String> _everShown(AvaTipViewer viewer, {Map<String, AvaSectionUse> usage = const {}}) =>
    {for (final o in _opens(viewer: viewer, usage: usage)) ...o};

/// Навбатдаги шу гуруҳ хабарлари.
List<String> _inGroup(List<String> ids, String group) => [for (final id in ids) if (_spec(id).group == group) id];

const _open1 = [
  'tip:n01', 'tip:n04', 'tip:n06', 'tip:n07', 'tip:n09', 'tip:n10', 'tip:n12', 'tip:n14', 'tip:n16', 'tip:n18', //
  'tip:n20', 'tip:n21', 'tip:n22', 'tip:n23', 'tip:n25', 'tip:n27', 'tip:n29', 'tip:n31', 'tip:n33', 'tip:n35', //
  'tip:n40', 'tip:n44', 'tip:n47', 'tip:n49', 'tip:n51', 'tip:n53', 'tip:n55', ..._extras,
];
const _open2 = [
  'tip:n02', 'tip:n05', 'tip:n08', 'tip:n11', 'tip:n13', 'tip:n15', 'tip:n17', 'tip:n19', 'tip:n24', 'tip:n26', //
  'tip:n28', 'tip:n30', 'tip:n32', 'tip:n34', 'tip:n36', 'tip:n41', 'tip:n45', 'tip:n48', 'tip:n50', 'tip:n52', //
  'tip:n54',
];
const _open3 = ['tip:n03', 'tip:n37', 'tip:n42'];

String _birthDateForAge(int age) => '${DateTime.now().year - age}-01-01';

// ─── Балон (ҳақиқий шрифт ва матнлар) ───────────────────────────────────────────────────────────────────────────────

final _navKey = GlobalKey<NavigatorState>();

/// Телефондагидек: тепада ҳолат қатори, пастда имо-ишора чизиғи.
const _phonePad = EdgeInsets.only(top: 24, bottom: 16);

Future<void> _loadInter(WidgetTester t) async {
  final loader = FontLoader('Inter');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    final bytes = File('assets/fonts/Inter-$w.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
  // Шрифт юклангач «шрифт ўзгарди» хабари тестнинг сохта вақтидан ташқарида келади — ҳақиқий вақтда бир лаҳза кутилади.
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
}

Finder get _balloon => find.byKey(const ValueKey('ava_bubble_balloon'));
Finder get _balloonText => find.byKey(const ValueKey('ava_bubble_balloon_text'));
Finder get _robot => find.byKey(const ValueKey('ava_bubble_robot'));

/// Бош экран, робот берилган жойда ([right], [dy]); «анимацияни камайтириш» — робот юрмайди, жойида туради. Битта
/// имконият хабари [text] билан; 3 сониядан кейин (биринчи хабар 2 с да) балон кўриниб турибди. Ҳақиқий шрифт
/// ([_loadInter]) тест бошида бир марта юкланади. [acted] — «Кўриш →» босилган хабарлар.
Future<void> _pumpTipBalloon(
  WidgetTester tester, {
  required String lang,
  required String text,
  required bool right,
  required double dy,
  Size size = const Size(320, 568),
  double textScale = 1.3,
  List<AvaBubbleMessage>? acted,
}) async {
  SharedPreferences.setMockInitialValues({
    AvaBubbleController.kPrefSide: right ? 'r' : 'l',
    AvaBubbleController.kPrefDy: dy,
  });
  AvaBubbleController.instance.debugReset();
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final c = AvaBubbleController.instance;
  final message = AvaBubbleMessage(
    kind: AvaBubbleMessageKind.tip,
    id: 'tip:test',
    target: AvaBubbleMessageTarget.action,
    action: const AvaDigestAction.nav('realty.home'),
    text: (_) => text,
  );
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    navigatorKey: _navKey,
    navigatorObservers: [c.tracker],
    locale: const Locale('uz'),
    supportedLocales: const [Locale('uz')],
    localizationsDelegates: [
      JsonL10nDelegate(lang),
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: true,
        textScaler: TextScaler.linear(textScale),
        padding: _phonePad,
        viewPadding: _phonePad,
      ),
      child: AvaBubbleOverlay(
        controller: c,
        navigator: () => _navKey.currentState,
        animateRobot: false,
        messages: (_) async => const [],
        tips: (_) async => [message],
        onMessage: (nav, m, openGroup) async => acted?.add(m),
        open: (nav, {required module, scoped = false, subject, openGroup}) async {},
        newsCount: () async => 0,
        holidayToday: (_) => false,
        child: child!,
      ),
    ),
    home: AvaBubbleScope(
      root: true,
      module: AvaBubbleModules.home,
      child: Scaffold(
        body: AvaBubbleScope(
          patrol: true,
          child: ListView(children: [
            for (var i = 0; i < 30; i++) SizedBox(height: 60, child: Text('row $i')),
          ]),
        ),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump();
  for (var i = 0; i < 60; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Балон хавфсиз оралиқда (экран ичида, ҳолат қатори ва пастки чизиқдан 8 px нарида) ва робот устига чиқмаган.
void _expectInsideSafeArea(WidgetTester tester, Size size, {required bool right, required String reason}) {
  final card = tester.getRect(_balloon);
  expect(card.top, greaterThanOrEqualTo(_phonePad.top + 8 - 0.5), reason: reason);
  expect(card.bottom, lessThanOrEqualTo(size.height - _phonePad.bottom - 8 + 0.5), reason: reason);
  expect(card.left, greaterThanOrEqualTo(0), reason: reason);
  expect(card.right, lessThanOrEqualTo(size.width), reason: reason);
  final robot = tester.getRect(_robot);
  if (right) {
    expect(card.right, lessThanOrEqualTo(robot.left + 0.5), reason: 'гап роботнинг чап ёнида; $reason');
  } else {
    expect(card.left, greaterThanOrEqualTo(robot.right - 0.5), reason: 'гап роботнинг ўнг ёнида; $reason');
  }
}

double _scrollExtent(WidgetTester tester) => tester
    .state<ScrollableState>(find.descendant(
      of: find.byKey(const ValueKey('ava_bubble_balloon_scroll')),
      matching: find.byType(Scrollable),
    ))
    .position
    .maxScrollExtent;

void main() {
  final lang = {for (final c in _langs) c: loadLang(c)};

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    for (final w in const [FontWeight.w400, FontWeight.w500, FontWeight.w600, FontWeight.w700, FontWeight.w800]) {
      GoogleFonts.inter(fontWeight: w);
    }
    await GoogleFonts.pendingFonts();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AvaBubbleController.instance.debugReset();
    AvaBubbleSession.resetForTest();
    AvaBubbleHello.resetForTest();
    ServiceConfigHolder.setForTest(defaults: const ServiceModuleConfig({kAvaBubbleModuleId: ModuleStatus.enabled}));
  });

  tearDown(() {
    ServiceConfigHolder.resetForTest();
    AvaDigestHub.resetForTest();
  });

  group('матнлар: robot_tip_01 … robot_tip_55 (3 тил)', () {
    test('55 калитнинг ҳаммаси 3 тилда бор ва бўш эмас; бошида/охирида бўшлиқ йўқ', () {
      for (final c in _langs) {
        for (var n = 1; n <= 55; n++) {
          final v = lang[c]![_key(n)];
          expect(v, isNotNull, reason: '$c: ${_key(n)} йўқ');
          expect(v!.trim(), isNotEmpty, reason: '$c: ${_key(n)} бўш');
          expect(v, v.trim(), reason: '$c: ${_key(n)}');
        }
        expect(lang[c]!.containsKey('robot_tip_56'), isFalse);
        expect(lang[c]!.containsKey('robot_tip_00'), isFalse);
      }
    });

    test('uz_Cyrl — эга рўйхатидаги матннинг АЙНАН ўзи (5 та намуна қатор)', () {
      const rows = <int, String>{
        1: 'Маҳсулотларингизни улгуржи нархда Супермаркет орқали харид қилинг.',
        22: 'Хитой товарлари керакми? Сотувчи билан AVA ходими орқали тўғридан-тўғри боғланинг.',
        37: 'Бошқа шаҳарларга қатнайсизми? «＋» → «Ҳайдовчи бўлиш»ни босиб, телефон ва машина маълумотини киритинг.',
        39: 'Биринчи марта йўлга чиқяпсизми? «Йўловчиларни олиш» йўловчилар манзилини навигаторда битта йўл қилиб очади.',
        55: 'Суғурта муддатини киритинг — тугашидан олдин ўзим эслатаман.',
      };
      for (final e in rows.entries) {
        expect(lang['uz_Cyrl']![_key(e.key)], e.value, reason: _key(e.key));
      }
    });

    test('луғат қоидаси: «AI» йўқ («Робот» дейилади), «ҳамён / hamyon / кошелёк» йўқ; «AVA» ўз ҳолида', () {
      final ai = RegExp(r'(^|[^A-Za-z])AI([^A-Za-z]|$)');
      final ii = RegExp(r'(^|[^А-Яа-яЁё])ИИ([^А-Яа-яЁё]|$)');
      for (final c in _langs) {
        for (var n = 1; n <= 55; n++) {
          final v = lang[c]![_key(n)]!;
          final low = v.toLowerCase();
          expect(ai.hasMatch(v), isFalse, reason: '$c ${_key(n)}: «AI»');
          expect(ii.hasMatch(v), isFalse, reason: '$c ${_key(n)}: «ИИ»');
          for (final bad in const ['ҳамён', 'hamyon', 'кошел', 'koşel', 'koshel']) {
            expect(low.contains(bad), isFalse, reason: '$c ${_key(n)}: «$bad»');
          }
          expect('AVA'.allMatches(v).length, 'AVA'.allMatches(lang['uz_Cyrl']![_key(n)]!).length,
              reason: '$c ${_key(n)}: «AVA» сони');
        }
      }
    });

    test('uz_Latn қаторларида кирилл ҳарф йўқ; ru қаторларида ўзбек кирилл ҳарфлари (ў қ ғ ҳ) йўқ', () {
      final cyr = RegExp(r'[\u0400-\u04FF]');
      final uzOnly = RegExp('[ўқғҳЎҚҒҲ]');
      for (var n = 1; n <= 55; n++) {
        expect(cyr.hasMatch(lang['uz_Latn']![_key(n)]!), isFalse, reason: _key(n));
        expect(uzOnly.hasMatch(lang['ru']![_key(n)]!), isFalse, reason: _key(n));
      }
    });

    test('матндаги тугма ва бўлим номлари — илованинг ўз ёзуви билан бир хил (ҳар 3 тилда)', () {
      for (final e in _uiNames.entries) {
        for (final c in _langs) {
          final name = lang[c]![e.value];
          expect(name, isNotNull, reason: '$c: ${e.value}');
          expect(lang[c]![_key(e.key)], contains('«$name»'), reason: '$c ${_key(e.key)} ↔ ${e.value}');
        }
      }
    });

    test('тил файлида 55 калит — робот калитлари ёнида, узлуксиз блок, рўйхат тартибида', () {
      for (final c in _langs) {
        final lines = File('assets/lang/$c.json').readAsLinesSync();
        final at = lines.indexWhere((l) => l.trimLeft().startsWith('"robot_short_job":'));
        expect(at, greaterThan(0), reason: c);
        for (var n = 1; n <= 55; n++) {
          expect(lines[at + n].startsWith('  "${_key(n)}": "'), isTrue, reason: '$c: ${at + n + 1}-қатор');
        }
        expect(lines[at + 56].contains('"robot_tip_'), isFalse, reason: c);
      }
    });
  });

  group('каталог: 55 хабар + аввалги бўлим хабарлари', () {
    test('id — барқарор ва такрорланмайди: tip:n01 … tip:n55 (рўйхат тартибида), кейин аввалги бўлим id\'лари', () {
      expect([for (final t in kAvaTips) t.id], [for (var n = 1; n <= 55; n++) _id(n), ..._extras]);
      expect({for (final t in kAvaTips) t.id}.length, kAvaTips.length);
      for (var n = 1; n <= 55; n++) {
        final t = kAvaTips[n - 1];
        expect(t.no, _no(n));
        expect(t.textKey, _key(n));
        expect(avaTipTextKey(t), _key(n));
      }
    });

    test('рўйхат қамраган бўлимларнинг аввалги «бўлимга битта» хабарлари олиб ташланган (такрор йўқ)', () {
      final ids = {for (final t in kAvaTips) t.id};
      for (final s in {..._sections.values.whereType<String>()}) {
        expect(ids.contains('tip:$s'), isFalse, reason: 'tip:$s');
      }
    });

    test('аввалги бўлим хабарлари ўз ҳолида: матн — таништирув сарлавҳаси, гуруҳ — бўлимнинг ўзи, ҳаммага', () {
      for (final id in _extras) {
        final t = _spec(id);
        expect(t.no, isEmpty, reason: id);
        expect(t.section, id.substring(4), reason: id);
        expect(t.group, t.section, reason: id);
        expect(t.audience, AvaTipAudience.all, reason: id);
        expect(avaTipTextKey(t), kAvaGuideSections[t.section]!.titleKey, reason: id);
        for (final c in _langs) {
          expect(lang[c]![avaTipTextKey(t)]?.trim(), isNotEmpty, reason: '$c $id');
        }
      }
      expect(_spec('tip:mixed').action, const AvaDigestAction.nav('aralash.home'));
      expect(_spec('tip:avagram').action, const AvaDigestAction.nav('tv_market.home'));
      expect(_spec('tip:business_map').action, const AvaDigestAction.screen('business_map'));
      expect(_spec('tip:ev').action, const AvaDigestAction.nav('ev.map'));
      expect(_spec('tip:relatives').action, const AvaDigestAction.nav('relatives.home'));
      expect(_spec('tip:wallet').action, const AvaDigestAction.nav('wallet.home'));
    });

    test('гуруҳ, аудитория, амал ва бўлим ҳисоби — рўйхат бўйича', () {
      expect({for (final g in _groups.values) ...g}.length, 55);
      for (final g in _groups.entries) {
        for (final n in g.value) {
          final t = kAvaTips[n - 1];
          expect(t.group, g.key, reason: _id(n));
          expect(t.audience, _audiences[n] ?? AvaTipAudience.all, reason: _id(n));
          expect(t.action, _rowActions[n] ?? _groupActions[g.key], reason: _id(n));
          expect(t.section, _sections[g.key], reason: _id(n));
          final section = t.section;
          if (section != null) expect(kAvaGuideSections.containsKey(section), isTrue, reason: _id(n));
          expect(t.homeGated, n == 55, reason: 'фақат суғурта бош саҳифа ҳолатига боғлиқ; ${_id(n)}');
        }
      }
      // Иловада фойдаланиш ҳисоби йўқ бўлимлар — фақат шулар.
      expect({for (final t in kAvaTips) if (t.section == null) t.group}, {'dating', 'pay', 'railway', 'air'});
    });

    test('тоифали бозорлар: нишон `market.home` + ҳақиқий marketId; дарвоза — шу бозорнинг модули', () {
      final markets = [for (final t in kAvaTips) if (t.action.id == 'market.home') t];
      expect({for (final t in markets) t.group}, {
        'market:electronics',
        'market:appliances',
        'market:farm',
        'market:meat',
        'market:livestock',
        'market:auto',
      });
      for (final t in markets) {
        final marketId = t.action.params['marketId'];
        expect(marketId, isNotNull, reason: t.id);
        expect(t.group, 'market:$marketId', reason: t.id);
        expect(t.section, AvaGuideSections.markets, reason: t.id);
        // Ягона манба — бош саҳифа бозорлар рўйхати (`taxonomyMarketId` ↔ модул).
        final entry = kHomeMarketEntries.where((e) => e.taxonomyMarketId == marketId).toList();
        expect(entry, hasLength(1), reason: 'бош саҳифада бундай бозор йўқ: $marketId');
        expect(t.module, entry.single.moduleId, reason: t.id);
        expect(kAvaGuideMarketModules, contains(t.module), reason: t.id);
      }
      for (final t in kAvaTips) {
        if (t.action.id != 'market.home') expect(t.module, isNull, reason: t.id);
      }
    });

    test('фойдаланиш ҳисоби калити: бўлим; тоифали бозор — `markets:<модул>`; ҳисоби йўқ — null', () {
      for (final t in kAvaTips) {
        final section = t.section;
        final expected = section == null ? null : (t.module == null ? section : '$section:${t.module}');
        expect(t.usageKey, expected, reason: t.id);
      }
      expect(_spec('tip:n01').usageKey, 'supermarket');
      expect(_spec('tip:n04').usageKey, 'markets:electronics_market');
      expect(_spec('tip:n05').usageKey, 'markets:electronics_market');
      expect(_spec('tip:n06').usageKey, 'markets:appliances_market');
      expect(_spec('tip:n07').usageKey, 'markets:farm_market');
      expect(_spec('tip:n09').usageKey, 'markets:meat_market');
      expect(_spec('tip:n10').usageKey, 'markets:livestock_market');
      expect(_spec('tip:n14').usageKey, 'markets:auto_market');
      expect(_spec('tip:n31').usageKey, isNull);
      expect(_spec('tip:n37').usageKey, 'intercity');
      expect(_spec('tip:mixed').usageKey, 'mixed');
      // Ёзувчи ([AvaGuideHub.enter]) билан БИР шакл.
      expect(avaUsageKey('markets', 'farm_market'), 'markets:farm_market');
      expect(avaUsageKey('realty'), 'realty');
      expect(avaUsageKey('realty', ''), 'realty');
      // Олти бозор калити ҳар хил (бири иккинчисини яширмайди) ва умумий `markets` ёзувидан фарқли.
      final keys = {for (final t in kAvaTips) if (t.module != null) t.usageKey};
      expect(keys.length, 6);
      expect(keys.contains(AvaGuideSections.markets), isFalse);
    });

    test('бозор экрани йўриқномага ШУ модул id ларини узатади (таксономиядаги `moduleId`)', () {
      final screen = File('lib/features/markets/screens/market_screen.dart').readAsStringSync();
      expect(screen.contains('final m = t.market(widget.marketId);'), isTrue);
      expect(RegExp(r'avaGuideEnter\(context, AvaGuideSections\.markets,\s+moduleId: m\.moduleId,').hasMatch(screen),
          isTrue);
      // Таксономия намунаси (`taxonomy/markets` шакли): бозор id → модул — каталогдаги билан бир хил.
      final taxonomy = kTaxonomyV5;
      for (final t in kAvaTips) {
        if (t.action.id != 'market.home') continue;
        expect(taxonomy.market(t.action.params['marketId']!)?.moduleId, t.module, reason: t.id);
      }
    });

    test('бошқа роль хабарлари (`anyUsage`) — айнан 7 та: «ҳайдовчи эмас» ва ҳайдовчи турлари', () {
      expect({for (final t in kAvaTips) if (t.anyUsage) t.id}, {for (final n in [37, 38, 39, 42, 43, 45, 46]) _id(n)});
      for (final t in kAvaTips) {
        final role = t.audience != AvaTipAudience.all && t.audience != AvaTipAudience.dating;
        expect(t.anyUsage, role, reason: t.id);
        // Гуруҳи ва бўлими (модул дарвозаси учун) ўзгармаган.
        if (t.anyUsage) expect(t.section, _sections[t.group], reason: t.id);
      }
    });

    test('ҳар навигатор нишони навигаторга маълум; [kAvaTargetIds] да — фақат робот нишонларидан ташқари', () {
      final used = <String>{};
      for (final t in kAvaTips) {
        if (t.action.kind != 'nav') continue;
        final id = t.action.id;
        expect(avaNavSpecOf(id), isNotNull, reason: 'навигатор нишони йўқ: $id');
        if (kAvaTargetIds.contains(id)) continue;
        used.add(id);
        expect(kRobotNavSpecs.containsKey(id), isTrue, reason: 'на AI шартномасида, на робот нишонларида: $id');
      }
      // Аввалги каталогдаги ўша нишонлар (эга 2026-12-23 робот нишонлари) — рўйхат ўзбошимчалик билан кенгаймайди.
      expect(used, _robotOnlyNav);
    });

    test('қизиқиш ↔ бўлим мослиги аввалгидек (янги бўлимларга қизиқиш белгиланмаган)', () {
      const personas = <String, Set<AvaTourPersona>>{
        'supermarket': {AvaTourPersona.save},
        'services': {AvaTourPersona.job, AvaTourPersona.cust},
        'wholesale': {AvaTourPersona.save, AvaTourPersona.biz},
        'factories': {AvaTourPersona.biz},
        'china': {AvaTourPersona.save},
        'ads': {AvaTourPersona.cust},
        'vacancies': {AvaTourPersona.job},
        'tutors': {AvaTourPersona.job},
        'intercity': {AvaTourPersona.car},
        'local_taxi': {AvaTourPersona.car},
        'marshrut': {AvaTourPersona.car},
        'yuk_local': {AvaTourPersona.car},
        'yuk_intercity': {AvaTourPersona.car},
        'mixed': {AvaTourPersona.save, AvaTourPersona.sell},
        'avagram': {AvaTourPersona.sell, AvaTourPersona.cust},
        'business_map': {AvaTourPersona.biz},
        'ev': {AvaTourPersona.car},
      };
      for (final t in kAvaTips) {
        expect(t.personas, personas[t.group] ?? const <AvaTourPersona>{}, reason: t.id);
      }
    });
  });

  group('бош саҳифа йўллари (мавжуд карточка амаллари ва кўриниш қоидалари)', () {
    final home = File('lib/features/home/home_screen.dart').readAsStringSync();

    test('танишув, пул ўтказмалари, поезд, авиа — карточкаларнинг ЎЗ амаллари', () {
      final i = home.indexOf('Future<void> _runDigestAction(BuildContext ctx, AvaDigestAction a) async {');
      expect(i, greaterThan(0));
      final body = home.substring(i, home.indexOf('// ─── Тур v2', i));
      expect(RegExp(r"case 'dating':\s+await _openDating\(\);").hasMatch(body), isTrue);
      expect(RegExp(r"case 'pay':\s+await _openPayTransfers\(_catalogById\(\)\);").hasMatch(body), isTrue);
      expect(RegExp(r"case 'railway':\s+await _travelTickets\.railway\(context\);").hasMatch(body), isTrue);
      expect(RegExp(r"case 'air':\s+await _travelTickets\.air\(context\);").hasMatch(body), isTrue);
      // Карточкалар ҳам айнан шу амалларни чақиради.
      expect(home.contains('openDating: _openDating,'), isTrue);
      expect(home.contains('openPayTransfers: () => _openPayTransfers(catalog),'), isTrue);
      expect(home.contains('openRailwayTickets: () => _travelTickets.railway(context),'), isTrue);
      expect(home.contains('openAirTickets: () => _travelTickets.air(context),'), isTrue);
    });

    test('кўриниш: карточкаларнинг ЎЗ қоидалари чақирилади (нусха эмас); суғурта — модул ВА сервер босқичи', () {
      final i = home.indexOf('bool _digestAvailable(AvaDigestAction a) {');
      expect(i, greaterThan(0));
      final body = home.substring(i, home.indexOf('Future<void> _runDigestAction', i));
      expect(RegExp(r"'dating' \|\| 'pay' => homeAdsServicesCardIds\(\s+isVisible: HomeModuleGate\.showInGrid,\s+"
              r"viewerBirthDate: _user\?\.birthDate \?\? '',")
          .hasMatch(body), isTrue);
      expect(body.contains("'railway' => homeTransportCardIds(HomeModuleGate.showInGrid).contains('railway_tickets'),"),
          isTrue);
      expect(
          body.contains("'air' => homeTransportCardIds(HomeModuleGate.showInGrid).contains('air_tickets'),"), isTrue);
      expect(
          RegExp(r"if \(a\.id == 'car_insurance\.home'\) \{\s+return homeTransportCardIds\(HomeModuleGate\.showInGrid, "
                  r"insuranceAvailable: _insuranceVisible\)\s+\.contains\('car_insurance'\);")
              .hasMatch(body),
          isTrue);
      // Ёш чегараси бу ерда такрор ёзилмаган.
      expect(body.contains('kDatingMinViewerAge') || body.contains('ageFromBirthDate'), isFalse);
    });

    test('Иш панели: маршрут ҳайдовчиси — мавжуд «Иш панели» йўли (WorkChoice.marshrut → ҳайдовчи панели)', () {
      expect(home.contains("'marshrut' => (WorkChoice.marshrut, 'marshrut'),"), isTrue);
      expect(home.contains('final (choice, module) = _workTarget(a.id);'), isTrue);
      final work = File('lib/features/driver_hub/open_driver_work.dart').readAsStringSync();
      expect(RegExp(r'case WorkChoice\.marshrut:\s+[^;]*MarshrutTaxiScreen\(startDriverOnOpen: true\)').hasMatch(work),
          isTrue);
      for (final c in _langs) {
        expect(lang[c]![_key(46)], contains('«${lang[c]!['marshrut_seg_smena_start']}»'));
      }
    });

    test('кўрувчи: ҳайдовчилик турлари — фақат роллар ҲАҚИҚАТАН ўқилган бўлса (акс ҳолда номаълум)', () {
      expect(home.contains('driverKinds: _driverRoles.known ? {..._driverRoles.types} : null,'), isTrue);
    });

    test('танишув ёш чегараси — карточка ва робот хабари учун БИР қоида (17 / 18 / 50 / 51)', () {
      expect((kDatingMinViewerAge, kDatingMaxViewerAge), (18, 50));
      for (final age in [17, 18, 30, 50, 51]) {
        final card = homeAdsServicesCardIds(
          isVisible: (_) => true,
          viewerBirthDate: _birthDateForAge(age),
          restaurantsAllowed: false,
        ).contains('dating');
        expect(card, age >= 18 && age <= 50, reason: '$age ёш');
        expect(datingAgeAllowed(age), card, reason: '$age ёш');
        expect(datingSectionVisibleFor(_birthDateForAge(age)), card, reason: '$age ёш');
        expect(avaTipAudienceMatches(AvaTipAudience.dating, AvaTipViewer(age: age)), card, reason: '$age ёш');
      }
      expect(datingAgeAllowed(null), isFalse);
    });
  });

  group('навбат (соф): бир очилишда ҳар гуруҳдан кўпи билан битта', () {
    test('биринчи очилиш: ҳар гуруҳнинг биринчи хабари, рўйхат тартибида; кейин аввалги бўлим хабарлари', () {
      expect(_q(), _open1);
      expect(_q(), _q(), reason: 'аниқ (deterministic)');
    });

    test('ҳар очилишда гуруҳлар такрорланмайди', () {
      for (final o in _opens()) {
        final groups = [for (final id in o) _spec(id).group];
        expect(groups.toSet().length, groups.length, reason: '$o');
      }
    });

    test('очилишлар бўйича алмашиш: 2-очилишда гуруҳнинг кейинги хабари, 3-да — учинчиси; тугагач — жим', () {
      final opens = _opens();
      expect(opens, [_open1, _open2, _open3]);
      // Ҳайдовчи эмас: фақат ҳайдовчига аталган 4 хабардан бошқа ҳаммаси бир мартадан кўрсатилди.
      expect({for (final o in opens) ...o}, {
        for (final t in kAvaTips)
          if (!const {'tip:n38', 'tip:n39', 'tip:n43', 'tip:n46'}.contains(t.id)) t.id,
      });
    });

    test('дам олиш: кўрсатилган хабар 7 кун қайта чиқмайди (6 / 7); кейин яна рўйхат тартибида', () {
      final seen = <String, int>{};
      _opens(seen: seen);
      expect(_q(seen: seen, today: 1006), isEmpty, reason: '6 кун — ҳали йўқ');
      expect(_q(seen: seen, today: 1007), _open1, reason: '7 кун — тенг бўлса рўйхат тартиби');
      expect(kAvaTipRestDays, 7);
    });

    test('гуруҳ ичида: ҳеч кўрсатилмагани → энг аввал кўрсатилгани → рўйхат тартиби', () {
      expect(_q(seen: {'tip:n01': 900, 'tip:n02': 900}).contains('tip:n03'), isTrue, reason: 'ҳеч кўрсатилмагани');
      final oldest = _q(seen: {'tip:n01': 990, 'tip:n02': 985, 'tip:n03': 988});
      expect(oldest.where((id) => _spec(id).group == 'supermarket'), ['tip:n02'], reason: 'энг аввал кўрсатилгани');
      final resting = _q(seen: {'tip:n01': 990, 'tip:n02': 997, 'tip:n03': 988});
      expect(resting.where((id) => _spec(id).group == 'supermarket'), ['tip:n03'], reason: 'n02 дам оляпти');
      final tie = _q(seen: {'tip:n01': 990, 'tip:n02': 990, 'tip:n03': 990});
      expect(tie.where((id) => _spec(id).group == 'supermarket'), ['tip:n01'], reason: 'тенг — рўйхат тартиби');
      // «Келажакда кўрсатилган» (қурилма соати нотўғри бўлган) — кўрсатилмаган деб олинади.
      expect(_q(seen: {'tip:n01': 5000}).first, 'tip:n01');
    });

    test('гуруҳлар тартиби: ҳеч кўрсатилмаган гуруҳ аввал; аввал кўрсатилгани — охирида', () {
      final ids = _q(seen: {'tip:n01': 900, 'tip:n02': 900, 'tip:n03': 900});
      expect(ids.last, 'tip:n01');
      expect(ids.first, 'tip:n04');
      expect(ids.length, _open1.length);
    });

    test('«унутилган» қоидаси: очилган бўлим таклиф қилинмайди; 30 кун очилмагани — яна, охирида (29 / 30)', () {
      bool has(List<String> ids, String group) => ids.any((id) => _spec(id).group == group);
      expect(has(_q(usage: const {'supermarket': AvaSectionUse(5, 1000)}), 'supermarket'), isFalse);
      expect(has(_q(usage: const {'supermarket': AvaSectionUse(5, 971)}), 'supermarket'), isFalse, reason: '29 кун');
      final forgotten = _q(usage: const {'supermarket': AvaSectionUse(5, 970)});
      expect(forgotten.last, 'tip:n01', reason: '30 кун — унутилган; ҳеч очилмаганлардан кейин');
      expect(kAvaTipForgottenDays, 30);
      // Қурилма санаси орқага сурилган (охирги очилиш «келажакда») — унутилган эмас.
      expect(has(_q(usage: const {'supermarket': AvaSectionUse(1, 1500)}), 'supermarket'), isFalse);
    });

    test('тоифали бозор — ҳар бирининг ЎЗ ҳисоби: бугун очилган бозор хабарлари йўқ, қолган бештаси таклиф қилинади',
        () {
      // Бозор экрани иккала ёзувни ёзади: умумий `markets` ва шу бозор модулиники.
      const usage = {
        'markets': AvaSectionUse(1, 1000),
        'markets:electronics_market': AvaSectionUse(1, 1000),
      };
      final ids = _q(usage: usage);
      expect(_inGroup(ids, 'market:electronics'), isEmpty);
      expect(ids, containsAll(['tip:n06', 'tip:n07', 'tip:n09', 'tip:n10', 'tip:n14']));
      expect(ids, [for (final id in _open1) if (id != 'tip:n04') id], reason: 'қолгани — аввалги тартибда');
      // Шу бозорнинг иккинчи хабари ҳам кейинги очилишларда чиқмайди; бошқа бозорларники — чиқади.
      final ever = _everShown(_plain, usage: usage);
      expect(ever.intersection({'tip:n04', 'tip:n05'}), isEmpty);
      expect(ever, containsAll([for (final n in [6, 7, 8, 9, 10, 11, 14, 15]) _id(n)]));
    });

    test('аввалги умумий `markets` ёзувининг ЎЗИ бозор хабарларини яширмайди', () {
      expect(_q(usage: const {'markets': AvaSectionUse(9, 1000)}), _open1);
    });

    test('бозор ҳисоби: икки бозор очилган — иккови йўқ; «унутилган» қоидаси ҳар бозорга алоҳида (29 / 30)', () {
      final two = _q(usage: const {
        'markets:farm_market': AvaSectionUse(3, 1000),
        'markets:meat_market': AvaSectionUse(1, 990),
      });
      expect(_inGroup(two, 'market:farm'), isEmpty);
      expect(_inGroup(two, 'market:meat'), isEmpty);
      for (final g in ['market:electronics', 'market:appliances', 'market:livestock', 'market:auto']) {
        expect(_inGroup(two, g), hasLength(1), reason: g);
      }
      final day29 = _q(usage: const {'markets:farm_market': AvaSectionUse(3, 971)});
      expect(_inGroup(day29, 'market:farm'), isEmpty, reason: '29 кун — ҳали йўқ');
      final day30 = _q(usage: const {'markets:farm_market': AvaSectionUse(3, 970)});
      expect(day30.last, 'tip:n07', reason: '30 кун — унутилган; ҳеч очилмаганлардан кейин');
      // Калит — МОДУЛ id си: бошқача ёзилган калит (бозор id си) ҳисобга кирмайди.
      expect(_inGroup(_q(usage: const {'markets:farm': AvaSectionUse(3, 1000)}), 'market:farm'), ['tip:n07']);
    });

    test('бўлим ҳисоби йўқ хабарлар (танишув, пул ўтказмалари, поезд, авиа) — ҳар доим «очилмаган»', () {
      // Гуруҳ номи билан тасодифан мос ёзув бўлса ҳам таъсир қилмайди.
      const usage = {
        'dating': AvaSectionUse(9, 1000),
        'pay': AvaSectionUse(9, 1000),
        'railway': AvaSectionUse(9, 1000),
        'air': AvaSectionUse(9, 1000),
      };
      expect(_q(usage: usage), containsAll(['tip:n31', 'tip:n33', 'tip:n51', 'tip:n53']));
      // Дам олиш қоидаси эса уларга ҳам тегишли.
      final seen = {'tip:n33': 999, 'tip:n34': 999};
      expect(_q(usage: usage, seen: seen).where((id) => _spec(id).group == 'pay'), isEmpty);
    });

    test('шу ҳудудда очилмайдиган амал — ўтказиб юборилади (гуруҳнинг кейинги хабари олинади)', () {
      final noScreens = _q(available: (t) => t.action.kind != 'screen');
      for (final id in ['tip:n31', 'tip:n33', 'tip:n51', 'tip:n53', 'tip:business_map']) {
        expect(noScreens.contains(id), isFalse, reason: id);
      }
      expect(noScreens.where((id) => const ['dating', 'pay', 'railway', 'air'].contains(_spec(id).group)), isEmpty);
      expect(_q(available: (t) => t.id != 'tip:n01').first, 'tip:n02');
      expect(_q(available: (_) => false), isEmpty);
    });

    test('қизиқиш — фақат тартибга таъсир қилади: яқин гуруҳлар аввал, қолгани рўйхат тартибида', () {
      final car = _q(persona: AvaTourPersona.car);
      expect(car.take(7), ['tip:n35', 'tip:n40', 'tip:n44', 'tip:n47', 'tip:n49', 'tip:ev', 'tip:n01']);
      expect(car.toSet(), _open1.toSet());
      expect(_q(persona: AvaTourPersona.job).take(4), ['tip:n12', 'tip:n25', 'tip:n27', 'tip:n01']);
      expect(_q(persona: AvaTourPersona.ai), _open1, reason: 'мос гуруҳ йўқ — тартиб ўзгармайди');
    });

    test('аввалги бўлим хабарлари ҳам чиқади — рўйхат хабарларидан кейин, аввалги қоидалар билан', () {
      expect(_q().sublist(_open1.length - _extras.length), _extras);
      expect(_q(usage: const {'mixed': AvaSectionUse(1, 1000)}).contains('tip:mixed'), isFalse);
      expect(_q(seen: const {'tip:wallet': 995}).contains('tip:wallet'), isFalse);
      expect(_q(seen: const {'tip:wallet': 993}).last, 'tip:wallet');
    });
  });

  group('бошқа роль хабарлари (37, 42, 45 — ҳайдовчи эмас; 38, 39, 43, 46 — ҳайдовчи): бўлим очилганига қарамайди', () {
    // Учала бўлим ҳам бугун очилган (ҳар куни фойдаланадиган одам).
    const today = {
      'intercity': AvaSectionUse(9, 1000),
      'local_taxi': AvaSectionUse(9, 1000),
      'marshrut': AvaSectionUse(9, 1000),
    };

    test('ҳайдовчи эмас: бўлим бугун очилган — йўловчи хабарлари йўқ, «Ҳайдовчи бўлиш» таклиф қилинади', () {
      final ids = _q(usage: today);
      expect(_inGroup(ids, 'intercity'), ['tip:n37']);
      expect(_inGroup(ids, 'local_taxi'), ['tip:n42']);
      expect(_inGroup(ids, 'marshrut'), ['tip:n45']);
      // Шу гуруҳларнинг йўловчи хабарлари кейинги очилишларда ҳам чиқмайди (уларга қоида аввалгидек).
      expect(_everShown(_plain, usage: today).intersection({'tip:n35', 'tip:n36', 'tip:n40', 'tip:n41', 'tip:n44'}),
          isEmpty);
      // Гуруҳ тартиби — «очилмаган» каби (охирига сурилмайди): пул ўтказмалари → шаҳарлараро → маҳаллий → маршрут → юк.
      final at = ids.indexOf('tip:n37');
      expect(ids.sublist(at - 1, at + 4), ['tip:n33', 'tip:n37', 'tip:n42', 'tip:n45', 'tip:n47']);
    });

    test('ҳайдовчи: бўлимни ҳар куни очса ҳам ҳайдовчи маслаҳатлари чиқади (гуруҳдан — очилишда битта)', () {
      const driver = AvaTipViewer(driverKinds: {'intercity', 'local', 'marshrut'}, age: 30);
      final opens = _opens(viewer: driver, usage: today);
      expect([for (final o in opens) ..._inGroup(o, 'intercity')], ['tip:n38', 'tip:n39']);
      expect([for (final o in opens) ..._inGroup(o, 'local_taxi')], ['tip:n43']);
      expect([for (final o in opens) ..._inGroup(o, 'marshrut')], ['tip:n46']);
      for (final o in opens) {
        expect(_inGroup(o, 'intercity').length, lessThanOrEqualTo(1));
      }
    });

    test('бўлим очилмаган бўлса — аввалгидек: гуруҳ навбати рўйхат тартибида (йўловчи хабарларидан кейин)', () {
      expect([for (final o in _opens()) ..._inGroup(o, 'intercity')], ['tip:n35', 'tip:n36', 'tip:n37']);
      expect([for (final o in _opens()) ..._inGroup(o, 'marshrut')], ['tip:n44', 'tip:n45']);
    });

    test('«унутилган» бўлим (30 кун): йўловчи хабарлари қайтади, гуруҳдан барибир битта — рўйхатдаги биринчиси', () {
      expect(_inGroup(_q(usage: const {'intercity': AvaSectionUse(9, 970)}), 'intercity'), ['tip:n35']);
      expect(_inGroup(_q(usage: const {'intercity': AvaSectionUse(9, 971)}), 'intercity'), ['tip:n37'],
          reason: '29 кун — ҳали йўқ');
    });

    test('дам олиш қоидаси ўз ҳолида (6 / 7 кун)', () {
      List<String> at(int day) => _inGroup(_q(usage: today, seen: {'tip:n37': day}), 'intercity');
      expect(at(1000), isEmpty, reason: 'бугун кўрсатилган');
      expect(at(994), isEmpty, reason: '6 кун — ҳали йўқ');
      expect(at(993), ['tip:n37'], reason: '7 кун');
    });

    test('аудитория ўз ҳолида: роллар номаълум — чиқмайди; ҳайдовчига «Ҳайдовчи бўлиш» айтилмайди', () {
      final unknown = _q(usage: today, viewer: const AvaTipViewer(age: 30));
      for (final g in ['intercity', 'local_taxi', 'marshrut']) {
        expect(_inGroup(unknown, g), isEmpty, reason: g);
      }
      final local = _q(usage: today, viewer: const AvaTipViewer(driverKinds: {'local'}));
      expect(_inGroup(local, 'intercity'), isEmpty, reason: '37 — ҳайдовчи эмасга; 38/39 — шаҳарлараро ҳайдовчига');
      expect(_inGroup(local, 'local_taxi'), ['tip:n43']);
      expect(_inGroup(local, 'marshrut'), isEmpty);
    });

    test('дарвоза ўз ҳолида: амал шу ҳудудда очилмаса — роль хабари ҳам йўқ', () {
      final ids = _q(usage: today, available: (t) => t.action.kind != 'create');
      for (final g in ['intercity', 'local_taxi', 'marshrut']) {
        expect(_inGroup(ids, g), isEmpty, reason: g);
      }
    });

    test('фақат шу 7 хабар: қолган хабарлар бўлим очилганда аввалгидек яширилади', () {
      final ids = _q(usage: const {
        'supermarket': AvaSectionUse(1, 1000),
        'insurance': AvaSectionUse(1, 1000),
        'yuk_local': AvaSectionUse(1, 1000),
      });
      for (final g in ['supermarket', 'insurance', 'yuk_local']) {
        expect(_inGroup(ids, g), isEmpty, reason: g);
      }
    });
  });

  group('аудитория', () {
    const driverOnly = {'tip:n38', 'tip:n39', 'tip:n43', 'tip:n46'};
    const notDriver = {'tip:n37', 'tip:n42', 'tip:n45'};
    const dating = {'tip:n31', 'tip:n32'};

    test('роллар НОМАЪЛУМ (юкланмаган / ўқилмаган) — ҳайдовчига ҳам, «ҳайдовчи эмас»га ҳам аталган хабар чиқмайди', () {
      final shown = _everShown(const AvaTipViewer(age: 30));
      expect(shown.intersection({...driverOnly, ...notDriver}), isEmpty);
      expect(shown, containsAll(['tip:n35', 'tip:n36', 'tip:n40', 'tip:n41', 'tip:n44', ...dating]));
      // Ҳеч нарса маълум эмас (бош саҳифа уланмаган) — танишув ҳам йўқ.
      final unknown = _everShown(AvaTipViewer.unknown);
      expect(unknown.intersection({...driverOnly, ...notDriver, ...dating}), isEmpty);
      expect(unknown.length, kAvaTips.length - 9);
      expect(_q(viewer: AvaTipViewer.unknown), [for (final id in _open1) if (id != 'tip:n31') id]);
    });

    test('ҳайдовчи эмас — «＋ → Ҳайдовчи бўлиш» хабарлари чиқади; ҳайдовчига аталганлари — йўқ', () {
      final shown = _everShown(_plain);
      expect(shown, containsAll(notDriver));
      expect(shown.intersection(driverOnly), isEmpty);
    });

    test('шаҳарлараро ҳайдовчи — 38 ва 39; «ҳайдовчи бўлиш» ва бошқа тур хабарлари — йўқ', () {
      const viewer = AvaTipViewer(driverKinds: {'intercity'}, age: 30);
      final opens = _opens(viewer: viewer);
      final shown = {for (final o in opens) ...o};
      expect(shown.intersection({...driverOnly, ...notDriver}), {'tip:n38', 'tip:n39'});
      // Гуруҳ ичидаги навбат: 35 → 36 → 38 → 39 (37 — ҳайдовчи эмасга).
      expect([
        for (final o in opens) ...o.where((id) => _spec(id).group == 'intercity'),
      ], [
        'tip:n35',
        'tip:n36',
        'tip:n38',
        'tip:n39',
      ]);
    });

    test('маҳаллий такси ҳайдовчиси — 43; маршрут ҳайдовчиси — 46', () {
      expect(_everShown(const AvaTipViewer(driverKinds: {'local'})).intersection({...driverOnly, ...notDriver}),
          {'tip:n43'});
      expect(_everShown(const AvaTipViewer(driverKinds: {'marshrut'})).intersection({...driverOnly, ...notDriver}),
          {'tip:n46'});
    });

    test('бир нечта турдаги ҳайдовчи — ҳар турининг хабари; номаълум тур — ҳеч бири', () {
      expect(
        _everShown(const AvaTipViewer(driverKinds: {'intercity', 'local', 'marshrut'}))
            .intersection({...driverOnly, ...notDriver}),
        driverOnly,
      );
      final other = _everShown(const AvaTipViewer(driverKinds: {'other'}));
      expect(other.intersection({...driverOnly, ...notDriver}), isEmpty,
          reason: 'ҳайдовчи (номаълум тур) — «ҳайдовчи бўлиш» ҳам, тур хабари ҳам йўқ');
    });

    test('танишув: ёш 17 — йўқ, 18 — бор, 50 — бор, 51 — йўқ; ёш номаълум — йўқ', () {
      bool has(int? age) => _q(viewer: AvaTipViewer(driverKinds: const <String>{}, age: age)).contains('tip:n31');
      expect(has(17), isFalse);
      expect(has(18), isTrue);
      expect(has(50), isTrue);
      expect(has(51), isFalse);
      expect(has(null), isFalse);
    });

    test('аудитория мослиги (соф)', () {
      const none = AvaTipViewer(driverKinds: <String>{});
      const local = AvaTipViewer(driverKinds: {'local'});
      for (final v in [AvaTipViewer.unknown, none, local]) {
        expect(avaTipAudienceMatches(AvaTipAudience.all, v), isTrue);
      }
      expect(avaTipAudienceMatches(AvaTipAudience.notDriver, AvaTipViewer.unknown), isFalse);
      expect(avaTipAudienceMatches(AvaTipAudience.notDriver, none), isTrue);
      expect(avaTipAudienceMatches(AvaTipAudience.notDriver, local), isFalse);
      expect(avaTipAudienceMatches(AvaTipAudience.driverLocal, local), isTrue);
      expect(avaTipAudienceMatches(AvaTipAudience.driverLocal, none), isFalse);
      expect(avaTipAudienceMatches(AvaTipAudience.driverLocal, AvaTipViewer.unknown), isFalse);
      expect(avaTipAudienceMatches(AvaTipAudience.driverIntercity, local), isFalse);
      expect(avaTipAudienceMatches(AvaTipAudience.driverMarshrut, local), isFalse);
    });
  });

  group('кўрувчи манбаси: бош саҳифа хотираси (янги ўқиш йўқ)', () {
    test('бош саҳифа уланмаган — номаълум, кутилмайди', () async {
      final v = await avaTipViewerFromHome();
      expect((v.driverKinds, v.age), (null, null));
    });

    test('меҳмон — роллар ўқилмайди: кутилмайди, номаълум', () async {
      var calls = 0;
      AvaDigestHub.viewer = () {
        calls++;
        return AvaDigestViewer.guest;
      };
      final v = await avaTipViewerFromHome();
      expect(v.driverKinds, isNull);
      expect(calls, 1);
    });

    test('роллар маълум — дарҳол: турлар ва ёш бош саҳифа ҳолатидан', () async {
      var calls = 0;
      AvaDigestHub.viewer = () {
        calls++;
        return const AvaDigestViewer(
          phone: '998901234567',
          profile: AvaDigestProfile(age: 41),
          isDriver: true,
          driverKinds: {'local', 'marshrut'},
        );
      };
      final v = await avaTipViewerFromHome();
      expect(v.driverKinds, {'local', 'marshrut'});
      expect(v.age, 41);
      expect(calls, 1);
    });

    test('роллар ҳали юкланмаган — қисқа кутилади; юкланиши билан олинади', () async {
      var calls = 0;
      AvaDigestHub.viewer = () {
        calls++;
        return AvaDigestViewer(phone: '998901234567', driverKinds: calls < 3 ? null : const <String>{});
      };
      final v = await avaTipViewerFromHome();
      expect(v.driverKinds, isEmpty, reason: 'ҳайдовчи эмаслиги ўқилди');
      expect(calls, 3);
    });

    test('роллар ўқилмади — чекланган кутишдан кейин номаълум (хабарлар тахмин қилинмайди)', () async {
      var calls = 0;
      AvaDigestHub.viewer = () {
        calls++;
        return const AvaDigestViewer(phone: '998901234567', profile: AvaDigestProfile(age: 25));
      };
      final v = await avaTipViewerFromHome();
      expect(v.driverKinds, isNull);
      expect(v.age, 25);
      expect(calls, kAvaTipViewerWaitSteps + 1);
      expect(kAvaTipViewerWaitStep * kAvaTipViewerWaitSteps, lessThan(kAvaFirstMessageAfter),
          reason: 'кутиш биринчи хабар вақтидан (2 с) қисқа');
    });
  });

  group('мос келиш (дарвозалар)', () {
    test('бозор хабари — ШУ бозорнинг модули очиқ бўлсагина', () {
      ServiceConfigHolder.setForTest(defaults: const ServiceModuleConfig({'farm_market': ModuleStatus.enabled}));
      AvaDigestHub.available = (_) => true;
      expect(avaTipAvailable(_spec('tip:n07')), isTrue);
      expect(avaTipAvailable(_spec('tip:n08')), isTrue);
      expect(avaTipAvailable(_spec('tip:n04')), isFalse, reason: 'электроника бозори модули ёпиқ');
      expect(avaTipAvailable(_spec('tip:n09')), isFalse, reason: 'гўшт бозори модули ёпиқ');
    });

    test('бош саҳифа уланмаган — унинг йўллари ва суғурта таклиф қилинмайди; навигатор нишонлари — ўз дарвозаси', () {
      ServiceConfigHolder.setForTest(
          defaults: const ServiceModuleConfig({
        'realty': ModuleStatus.enabled,
        'intercity': ModuleStatus.enabled,
        'car_insurance': ModuleStatus.enabled,
      }));
      expect(avaTipAvailable(_spec('tip:n16')), isTrue);
      expect(avaTipAvailable(_spec('tip:n35')), isTrue);
      expect(avaTipAvailable(_spec('tip:n55')), isFalse, reason: 'суғурта: сервер босқичи номаълум');
      expect(avaTipAvailable(_spec('tip:n31')), isFalse, reason: 'бош саҳифа йўли (screen)');
      expect(avaTipAvailable(_spec('tip:n33')), isFalse, reason: 'бош саҳифа йўли (screen)');
      expect(avaTipAvailable(_spec('tip:n37')), isFalse, reason: 'бош саҳифа йўли (create)');
      expect(avaTipAvailable(_spec('tip:n38')), isFalse, reason: 'бош саҳифа йўли (work)');
    });

    test('бош саҳифа уланган — унинг дарвозаси ҳал қилади (амал айнан ўзи узатилади)', () {
      ServiceConfigHolder.setForTest(
          defaults: const ServiceModuleConfig({
        'intercity': ModuleStatus.enabled,
        'car_insurance': ModuleStatus.enabled,
      }));
      final asked = <AvaDigestAction>[];
      AvaDigestHub.available = (a) {
        asked.add(a);
        return true;
      };
      for (final id in ['tip:n55', 'tip:n31', 'tip:n33', 'tip:n51', 'tip:n53', 'tip:n37', 'tip:n38']) {
        expect(avaTipAvailable(_spec(id)), isTrue, reason: id);
      }
      expect(asked, [
        const AvaDigestAction.nav('car_insurance.home'),
        const AvaDigestAction.screen('dating'),
        const AvaDigestAction.screen('pay'),
        const AvaDigestAction.screen('railway'),
        const AvaDigestAction.screen('air'),
        const AvaDigestAction.create('driver'),
        const AvaDigestAction.work('intercity'),
      ]);
      // Карточка кўринмаса (масалан, суғурта босқичи ёпиқ) — хабар ҳам йўқ.
      AvaDigestHub.available = (a) => a.id != 'car_insurance.home' && a.id != 'pay';
      expect(avaTipAvailable(_spec('tip:n55')), isFalse);
      expect(avaTipAvailable(_spec('tip:n34')), isFalse);
      expect(avaTipAvailable(_spec('tip:n52')), isTrue);
    });

    test('бўлими бор хабар — бўлим модули ёпиқ ҳудудда йўқ (бош саҳифа «ҳа» деса ҳам)', () {
      // `car_insurance` созламада бўлмаса ОЧИҚ ҳисобланади (`kModulesOpenWhenUnset`) — ёпиқ ҳудуд аниқ `hidden` билан
      // берилади; `enforce: true` — ҳолатлар ҳақиқатан қўлланади (усиз созламадаги ҳар модул «очиқ» саналади).
      ServiceConfigHolder.setForTest(
        defaults: const ServiceModuleConfig({'realty': ModuleStatus.enabled, 'car_insurance': ModuleStatus.hidden}),
        enforce: true,
      );
      AvaDigestHub.available = (_) => true;
      expect(avaTipAvailable(_spec('tip:n16')), isTrue);
      expect(avaTipAvailable(_spec('tip:n37')), isFalse, reason: '`intercity` модули ёпиқ');
      expect(avaTipAvailable(_spec('tip:n55')), isFalse, reason: '`car_insurance` модули ёпиқ');
    });
  });

  group('манба: навбат → робот хабарлари', () {
    AvaTipSources sources({AvaTipViewer viewer = _plain, List<String>? marked}) => AvaTipSources(
          usage: () async => const {},
          seen: () async => const {},
          markShown: (id, now) async => marked?.add(id),
          persona: () async => null,
          available: (_) => true,
          now: () => DateTime.utc(2026, 12, 26, 6),
          viewer: () async => viewer,
        );

    test('хабар: id, гуруҳ ва амал каталогдан; кўрувчи манбадан (маршрут ҳайдовчиси)', () async {
      final marked = <String>[];
      final list = await sources(viewer: const AvaTipViewer(driverKinds: {'marshrut'}), marked: marked).load('uz_Cyrl');
      expect(list.first.id, 'tip:n01');
      expect(list.first.kind, AvaBubbleMessageKind.tip);
      expect(list.first.target, AvaBubbleMessageTarget.action);
      expect(list.first.targetId, 'supermarket');
      expect(list.first.action, const AvaDigestAction.nav('supermarket.home'));
      expect([for (final m in list) m.id].contains('tip:n31'), isFalse, reason: 'ёш номаълум');
      await list.first.onShown!();
      expect(marked, ['tip:n01']);
    });

    test('сукут бўйича кўрувчи — номаълум (ҳайдовчига оид ва танишув хабарлари йўқ)', () async {
      final src = AvaTipSources(
        usage: () async => const {},
        seen: () async => const {},
        markShown: (id, now) async {},
        persona: () async => null,
        available: (_) => true,
        now: () => DateTime.utc(2026, 12, 26, 6),
      );
      expect([for (final m in await src.load('ru')) m.id], [for (final id in _open1) if (id != 'tip:n31') id]);
    });

    testWidgets('матн — фойдаланувчи тилида, тил файлидан (`robot_tip_NN`)', (tester) async {
      for (final c in _langs) {
        late BuildContext ctx;
        await tester.pumpWidget(KeyedSubtree(
          key: ValueKey(c),
          child: l10nApp(
            delegate: JsonL10nDelegate(c),
            home: Builder(builder: (context) {
              ctx = context;
              return const SizedBox();
            }),
          ),
        ));
        final list = await sources().load(c);
        expect(list.first.text(ctx), lang[c]!['robot_tip_01'], reason: c);
        final driver = list.firstWhere((m) => m.id == 'tip:n35');
        expect(driver.text(ctx), lang[c]!['robot_tip_35'], reason: c);
        // Аввалги бўлим хабари — таништирув сарлавҳаси.
        final mixed = list.firstWhere((m) => m.id == 'tip:mixed');
        expect(mixed.text(ctx), lang[c]![kAvaGuideSections[AvaGuideSections.mixed]!.titleKey], reason: c);
      }
    });
  });

  group('балон: тор экран (320 dp) ва катта шрифт (1,3×) — узун хабар матни тўлиқ кўринади', () {
    const size = Size(320, 568);
    // Рўйхатнинг энг узун хабарлари.
    const longest = [37, 39, 47, 52];
    // Робот жойи: (ўнгда, оралиқдаги ўрни) — тепада, ўртада, пастда; иккала четда.
    const spots = [(false, 0.0), (true, 0.0), (false, 0.5), (true, 0.5), (false, 1.0), (true, 1.0)];

    for (final c in _langs) {
      for (final n in longest) {
        testWidgets('$c ${_key(n)}: кесилмайди, экрандан чиқмайди, айлантиришсиз тўлиқ кўринади', (tester) async {
          final text = lang[c]![_key(n)]!;
          await _loadInter(tester);
          for (final (right, dy) in spots) {
            final reason = '$c ${_key(n)} right=$right dy=$dy';
            await _pumpTipBalloon(tester, lang: c, text: text, right: right, dy: dy, size: size);
            expect(tester.takeException(), isNull, reason: reason);
            expect(_balloon, findsOneWidget, reason: reason);
            expect(find.text(text), findsOneWidget, reason: reason);
            final p = tester.renderObject<RenderParagraph>(_balloonText);
            expect(p.didExceedMaxLines, isFalse, reason: 'матн «…» билан кесилмайди; $reason');
            expect(_scrollExtent(tester), 0, reason: 'бутун матн айлантиришсиз кўринади; $reason');
            _expectInsideSafeArea(tester, size, right: right, reason: reason);
            // «Кўриш →» ҳам карточка ичида.
            final card = tester.getRect(_balloon);
            final action = tester.getRect(find.byKey(const ValueKey('ava_bubble_balloon_action')));
            expect(action.bottom, lessThanOrEqualTo(card.bottom + 0.5), reason: reason);
            // Кейинги жой учун — тоза ҳолат.
            await tester.pumpWidget(const SizedBox());
            AvaBubbleSession.resetForTest();
          }
        });
      }
    }

    testWidgets('қисқа хабар: робот тепада — гап робот тепасидан 6 px пастда; робот пастда — гап юқорига ўсади',
        (tester) async {
      // Рўйхатнинг энг қисқа хабари.
      final text = lang['uz_Cyrl']![_key(26)]!;
      await _loadInter(tester);
      await _pumpTipBalloon(tester, lang: 'uz_Cyrl', text: text, right: false, dy: 0, size: size);
      expect(tester.takeException(), isNull);
      expect(tester.getRect(_balloon).top, closeTo(tester.getRect(_robot).top + 6, 1));
      await tester.pumpWidget(const SizedBox());
      AvaBubbleSession.resetForTest();
      await _pumpTipBalloon(tester, lang: 'uz_Cyrl', text: text, right: true, dy: 1, size: size);
      expect(tester.takeException(), isNull);
      expect(tester.getRect(_balloon).bottom, closeTo(tester.getRect(_robot).bottom, 1));
      _expectInsideSafeArea(tester, size, right: true, reason: 'робот пастда');
    });

    testWidgets('жуда катта шрифт (2,0×): балон экрандан чиқмайди, матн кесилмайди — ортиғи карточка ичида айланади',
        (tester) async {
      await _loadInter(tester);
      for (final (right, dy) in [(false, 0.5), (true, 1.0)]) {
        await _pumpTipBalloon(tester,
            lang: 'ru', text: lang['ru']![_key(52)]!, right: right, dy: dy, size: size, textScale: 2);
        expect(tester.takeException(), isNull, reason: 'RenderFlex тошиши йўқ');
        expect(tester.renderObject<RenderParagraph>(_balloonText).didExceedMaxLines, isFalse);
        expect(_scrollExtent(tester), greaterThanOrEqualTo(0));
        _expectInsideSafeArea(tester, size, right: right, reason: '2,0× right=$right dy=$dy');
        await tester.pumpWidget(const SizedBox());
        AvaBubbleSession.resetForTest();
      }
    });

    testWidgets('оддий телефон (360 dp, 1,0×): энг узун хабар ҳам тўлиқ; босилса — амал чақирилади', (tester) async {
      const phone = Size(360, 760);
      final text = lang['ru']![_key(52)]!;
      final acted = <AvaBubbleMessage>[];
      await _loadInter(tester);
      await _pumpTipBalloon(tester,
          lang: 'ru', text: text, right: true, dy: 1, size: phone, textScale: 1, acted: acted);
      expect(tester.takeException(), isNull);
      expect(tester.renderObject<RenderParagraph>(_balloonText).didExceedMaxLines, isFalse);
      expect(_scrollExtent(tester), 0);
      _expectInsideSafeArea(tester, phone, right: true, reason: '360 dp');
      await tester.tap(_balloonText);
      await tester.pump();
      expect([for (final m in acted) m.id], ['tip:test'], reason: 'карточка босилди — амал чақирилди');
    });
  });
}
