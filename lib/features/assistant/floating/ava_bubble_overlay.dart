import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/service_config_holder.dart';
import '../../supermarket/data/holiday_repository.dart' show HolidayCatalogCache;
import '../../supermarket/domain/sm_holiday.dart' show smTashkentDate;
import '../digest/ava_digest_hub.dart' show openAvaDigestScreen;
import '../digest/ava_digest_repository.dart' show AvaDigestRepository;
import '../guide/ava_guide.dart';
import '../tips/ava_tips.dart' show AvaTipSources;
import '../robot/ava_helper_screen.dart' show AvaHelperScreen, kRobotModeIcons;
import '../robot/robot_resolver.dart' show RobotMode, kRobotModeLabelKeys;
import 'ava_bubble_balloon.dart';
import 'ava_bubble_controller.dart';
import 'ava_bubble_messages.dart';
import 'ava_quick_sheet.dart';
import 'ava_robot.dart';
import 'ava_robot_wander.dart';

export 'ava_robot_wander.dart';

/// Янгилик белгиси манбаси (эга 2026-12-20): бош экран саломи ишлатадиган дайжест кэши — тармоқ ЙЎҚ.
Future<int> _avaRobotNewsCount() =>
    AvaDigestRepository().cachedNewsTotal(districtId: GeoContext.active.districtId);

/// Байрам қалпоғи манбаси: илова аллақачон юклаган (ва қурилмада сақлаган) байрам саватчаси каталоги — янги ўқиш ЙЎҚ.
bool _avaRobotHolidayToday(DateTime now) {
  final cat = HolidayCatalogCache.cached;
  return cat != null && avaHolidayToday(cat.occasions, now);
}

/// Пуфакча ўлчами ҲАММА экранда; ҳит-майдон ҳам камида шунча. Эга 2026-12-17 (тасдиқланган макет): +15 % —
/// 72 → 83 px (аввал 2026-12-14, пуфакча v2: 48 × 1,5 = 72). Тепа/пастки чегаралар ўзгармаган.
const kAvaBubbleSize = 83.0;

/// Аввалги ўлчамга (72 px) нисбатан — қўллар жойи бош билан бирга катталашади.
const _k = kAvaBubbleSize / 72;

/// Сакраш (эга 2026-12-14: ≈10–14 px юқорига ва пастга + тик ўқ атрофида БИТТА тўлиқ айланиш; «АИнинг ҳаракати
/// илдамроқ бўлсин» — ≈0,45 с, аввал 0,7 с). Даври (7 с) ўзгармаган; «3 сакрашдан кейин мўралаш» — бекор (эга
/// 2026-12-14, кейинги қарор: мўралаш фақат экран айлантирилганда).
const kAvaHopHeight = 12.0;
const kAvaHopDuration = Duration(milliseconds: 450);

/// Четга ўтиб мўралаш ва мўралашдан экранга қайтиш (эга 2026-12-14 «илдамроқ»: ≈0,25 с; аввал 0,45 / 0,7 с).
const kAvaPeekDuration = Duration(milliseconds: 250);

/// Айлантириш тўхтагач робот шунча кутади (янги айлантиришсиз) ва ўзи экранга, аввалги жойига сакраб чиқади, кулади
/// ва кўзини қисади — саломсиз (эга 2026-12-14: «экранга сакраб чиқсин»; ≈2 с). Кутиш пайтида яна айлантирилса —
/// қайтадан.
const kAvaPeekReturnDelay = Duration(seconds: 2);

/// Гап кўриниши ва йўқолиши — хиралашиш (эга 2026-12-14 «илдамроқ»: ≈0,15 с; аввал 0,22 с).
const kAvaBalloonFade = Duration(milliseconds: 150);

/// Сурилиб қўйиб юборилгач четга ёпишиш (эга 2026-12-14 «ҳамма ҳаракат илдамроқ»: 0,18 с; аввал 0,24 с).
const kAvaSnapDuration = Duration(milliseconds: 180);

/// Тегилмайдиган оралиқлар: тепа 120 px (AppBar тугмалари — сават, қидирув; эга тасдиқлаган таклиф) ва пастки
/// 150 px (пастки меню, «Буюртма бериш» тугмаси). Сакраганда ҳам тепа оралиққа кирмайди.
const kAvaBubbleTopBand = 120.0;
const kAvaBubbleBottomBand = 150.0;

/// Мўралаш (эга 2026-12-14): экран четида 45° қия, иккита қўли чети ушлаб туради. Кўринадиган қисми — 0,75
/// (эга 2026-12-14: «мўралаганида яна 15% кўпроқ кўриниб турсин»; аввал 0,6). Ҳит-майдон ва гап жойи шундан.
const kAvaPeekVisible = 0.75;
const kAvaPeekTilt = math.pi / 4;

/// Гап кўринадиган вақт (кейин хиралашиб йўқолади).
const kAvaBalloonShow = Duration(seconds: 6);

/// Имконият хабари ([AvaBubbleMessageKind.tip]) балони шунча туради. Эга 2026-12-26: бош экранда «ҳар 6 сонияда 1 та
/// хабар» — кетма-кет хабарлар оралиғи (бошидан бошигача): 5 с гап + [kAvaBalloonFade] 0,15 с + [kAvaNextGap] 0,4 с +
/// [kAvaHopDuration] 0,45 с сакраш = 6 с.
const kAvaTipShow = Duration(seconds: 5);

/// Гап тугагач навбатдаги сакрашгача оралиқ (навбатда хабар кутаётган бўлса).
const kAvaNextGap = Duration(milliseconds: 400);

/// Имконият хабари балонида қатор чеклови амалда йўқ (эга рўйхати 2026-12-26 — матн тўлиқ кўринади; жуда катта
/// шрифтда ортиғи карточка ичида айланади).
const kAvaTipMaxLines = 40;

/// Бош экран кўрингандан биринчи хабаргача (эга 2026-12-26: «экран биринчи очилишида 2 сониядан кейин»); сакраш шу
/// вақт ичида.
const kAvaFirstMessageAfter = Duration(seconds: 2);

/// Тугмали совуқ очилиш саломи ([avaHelloHasActions]) кўриниш вақти (батч 153 7-банд): савол + 2 тугма.
const kAvaHelloActionsShow = Duration(seconds: 10);

/// Салом балони кўриниш вақти (соф): тугмаси бор салом — [kAvaHelloActionsShow]. Эга 2026-12-23 («ўрта йўл»): шу
/// куни қайта очилгандаги икки шаклда ҳам [Нима истайсиз?] тугмаси бор — қисқа «Яна кўришганимиздан…» ҳам аввалги 3 с
/// эмас, янгиликли салом билан бир хил. Кунинг биринчи саломи — аввалгидек (янгилик бор — 10 с, йўқ — 6 с).
Duration avaHelloShowFor(AvaHelloRequest h) =>
    avaHelloHasActions(h) || avaHelloHasWhat(h) ? kAvaHelloActionsShow : kAvaBalloonShow;

/// Илова фонда шундан узоқ турса — «илова қайта очилди»: хабарлар қайта ўқилади ва кўрсатилади.
const kAvaReopenAfter = Duration(minutes: 30);

/// Робот атрофидаги ҳошия (ҳит-майдон роботдан кичик эмас).
const _pad = 4.0;
const _box = kAvaBubbleSize + 2 * _pad;
const _margin = 12.0;
const _hand = 18.0;

/// Деворни ушлаб турган кафтлар эни.
const _gripW = kAvaBubbleSize * 0.22;

/// Силкитаётган кафт эни.
const _waveW = kAvaBubbleSize * 0.28;

/// Робот ТЕПА чети (дам олиш ҳолатида) учун рухсат этилган оралиқ: тепа — [kAvaBubbleTopBand] (ёки AppBar пасти,
/// қайси катта бўлса) + сакраш баландлиги; паст — пастки [kAvaBubbleBottomBand] дан юқорида. Тур (эга 2026-12-17) ҳам
/// роботни шу оралиқда юритади.
({double top, double bottom}) avaBubbleBand(Size size, EdgeInsets pad) {
  final top = math.max(kAvaBubbleTopBand, pad.top + kToolbarHeight + 8) + kAvaHopHeight;
  final bottom = size.height - pad.bottom - kAvaBubbleBottomBand - kAvaBubbleSize;
  return (top: top, bottom: bottom < top ? top : bottom);
}

/// Роботнинг тинч ҳолатдаги жойи (экранда, [kAvaBubbleSize] квадрат): [right] — ўнг четда, [dy] — [avaBubbleBand]
/// оралиғидаги ўрни (0 — тепа, 1 — паст). Пуфакча шу формулада чизилади; тур (эга 2026-12-17) ⑦ қадамда шу жойни
/// ёритади.
Rect avaBubbleRestRect(Size size, EdgeInsets pad, {required bool right, required double dy}) {
  final band = avaBubbleBand(size, pad);
  final left = right ? size.width - _margin - kAvaBubbleSize : _margin;
  final top = band.top + dy.clamp(0.0, 1.0) * (band.bottom - band.top);
  return Rect.fromLTWH(left, top, kAvaBubbleSize, kAvaBubbleSize);
}

/// Бош экран эркин юриши оралиғининг тепаси қидирув майдончасидан шунча пастда (сакраганда ҳам майдончага тегмайди —
/// устига [kAvaHopHeight] ҳам қўшилади).
const kAvaPatrolGap = 8.0;

/// Эркин юришдан тўхтаганда (гап, айлантириш, тур/варақа, бошқа экран) яқин четга, ўша баландликка силлиқ ўтиш.
const kAvaWanderSettle = Duration(milliseconds: 250);

/// «Четдан чиқиб келиш»даги қўл силкитиш (намунадаги `wave`: 0,35 с × 4).
const kAvaWaveDuration = Duration(milliseconds: 1400);

/// Бош экранда юриш оралиғи — робот ТЕПА четининг хавфсиз оралиғи (экранда): тепа — қидирув майдончаси пастидан
/// [kAvaPatrolGap] + [kAvaHopHeight] пастда ([searchBottom] ўлчанмаган бўлса — [avaBubbleBand] тепаси); паст —
/// [avaBubbleBand] пасти (пастки меню устида). Ҳар доим [avaBubbleBand] ичида (тепа 120 px ва пастки 150 px қоидаси
/// ўзгармайди): экран паст (640, катта шрифт, ётқизилган) бўлса оралиқ қисқаради ёки нолга тенг бўлади.
({double top, double bottom}) avaPatrolLane(Size size, EdgeInsets pad, {double? searchBottom}) {
  final band = avaBubbleBand(size, pad);
  final top = searchBottom == null
      ? band.top
      : (searchBottom + kAvaPatrolGap + kAvaHopHeight).clamp(band.top, band.bottom).toDouble();
  return (top: top, bottom: band.bottom);
}

/// Экранга мос салом (эга 2026-12-14, 5-банд): мўралаётган робот босилганда. Белгисиз экран — «Нима ёрдам керак?».
String avaGreetingKey(String? module) => switch (module) {
      AvaBubbleModules.home => 'ava_greet_home',
      AvaBubbleModules.supermarket => 'ava_greet_supermarket',
      AvaBubbleModules.markets => 'ava_greet_markets',
      AvaBubbleModules.taxi => 'ava_greet_taxi',
      AvaBubbleModules.wallet => 'ava_greet_wallet',
      _ => 'ava_greet_default',
    };

/// Хабар босилганда (тест учун алмаштирилади; сукут — [avaRunBubbleMessage]).
typedef AvaBubbleMessageRun = Future<void> Function(
  NavigatorState nav,
  AvaBubbleMessage message,
  Future<void> Function(String groupId)? openGroup,
);

/// Илова устидаги AI пуфакча ([MaterialApp.builder] орқали бир марта уланади; ҳар экранга код ёзилмайди).
/// Кўриниш шартлари — [AvaBubbleController.visible] ва ёпиқ клавиатура.
///
/// Ҳаракат (эга 2026-12-14, пуфакча v2 — аввалги «4 с дан кейин четга» қоидаси ўрнига, ҲАММА экранда бир хил):
/// * робот ўз жойида (чап/ўнг ва баландлик эсда) кўриниб туради; ҳар 7 с да кичик сакраш + тик ўқ атрофида битта
///   тўлиқ айланиш (орқаси қараганда — юзсиз дубулға орқаси); ўзича МЎРАЛАМАЙДИ (эга 2026-12-14: «3 сакрашдан кейин
///   мўралаш» бекор);
/// * остида ер сояси ([AvaRobotGroundShadow], эга 2026-12-14: «Роботни сузиб юрганга ўхшатсин») — роботдан пастда,
///   оралиқ билан; робот кўтарилганда (тебраниш, сакраш, кулги) кичраяди ва очаради; мўралаганда — йўқ;
/// * фақат фойдаланувчи экранни айлантирса — дарҳол экран четига ўтиб МЎРАЛАЙДИ (мазмунни ёпмайди): 45° қия, 75 %
///   кўринади, иккита қўли четни ушлаган; айлантириш давом этса — мўралаб туради, гап йўқ (кўрсатилаётгани навбатга
///   қайтади);
/// * айлантириш тўхтагач [kAvaPeekReturnDelay] (≈2 с) — ўзи аввалги жойига сакраб чиқади, кулади ва кўзини қисади
///   ([kAvaLaughDuration]), САЛОМСИЗ; кейин сакраш даври ва навбатдаги хабарлар одатдагидек давом этади;
/// * мўралаётганига тегилса — хурсанд, битта сакраб жойига қайтади (0,25 с), кулади ва кўзини қисади (эга
///   2026-12-14, #2), кейин экранга мос салом айтади; ташқаридагига тегилса — мини-варақа ([openAvaBubbleAssistant]);
/// * ташқарида тинч турганда (сакраш, суриш, мўралаш, кулги пайтида эмас) — енгил тебранади (эга 2026-12-14, #3;
///   [avaSway]); гап кўриниб турганда ҳам;
/// * илова очилганда (совуқ ёки фонда ≥ 30 дақ дан кейин) — ҳақиқий маълумотдан хабарлар ([AvaBubbleMessageSources]),
///   ҳар сакрашда биттадан (гап 6 с), кейин одатдаги қоида;
/// * бармоқ билан сурилади (жойи эсда), узоқ босилса — «Бугунга яшириш» / «Ўчириш»; тепа 120 px ва пастки 150 px
///   ёпилмайди;
/// * ФАҚАТ бош экранда (эга 2026-12-20, робот 1-босқичи; аввалги 20 с патрул ўрнига) — эркин юриш, вақт бўйича
///   давра ([kAvaWanderCycle] 20 с; эга 2026-12-22 — сакраш 2× кам, юриш 30 % секин): ≈19 с — ФАҚАТ чап ёки ўнг деворда секин тепа/паст
///   юради, мўралаш ҳолатида (ярим яширинган, ичкарига қия), иккита кафт деворни навбат билан ушлайди
///   ([avaClimbHands]); ≈1 с — бошқа деворга ёй бўйлаб тез сакраб ўтади ([avaWanderPose]; оралиқ — [avaPatrolLane]). Бош экранга бошқа экран/табдан қайтганда — четдан чиқиб келади,
///   бир марта сакрайди ва қўл силкитади (танага уланмаган қўлқоп кафт [AvaRobotWaveHand]; салом балонида ҳам). Гап кўринганда, тур, варақа/чат очиқ,
///   бошқа таб ёки устида бошқа экран, илова фонда — яқин четга, ўша баландликка ўтиб жойида туради (бошқа
///   экранларда ҳам шу жойда); айлантирилса — мўралайди; сурилса — қўйилган жойидан.
/// * Кўриниш (эга 2026-12-20, [avaRobotLookAt], Тошкент вақти): тонг — ёруғ нур ☀, кун — оддий, кеч — бир оз хира 🌙,
///   тун — кўзлар уйқусираган 💤; туман янгиликлари бўлса (дайжест кэши, янги ўқиш йўқ) — антенна учи қизил
///   милтиллайди; байрам куни (байрам саватчаси календари, илова юклаган) — қалпоқ.
/// Тизимда «анимацияни камайтириш» ёқиқ — сакраш/айланиш, тебраниш, кулги ва юриш йўқ (мўралаш ва ўзи қайтиш —
/// анимациясиз, кулгисиз). Илова фонда, тикер ўчиқ ёки пуфакча кўринмаса — ҳамма анимация ва вақт ҳисоби тўхтайди
/// (мўралаётган бўлса — қайтгач яна [kAvaPeekReturnDelay]).
///
/// Тезкорлик (аудит P1): пуфакча ўз қатламида ([RepaintBoundary]); сакраш — Transform (жой ўзгармайди), шунинг учун
/// сакраш, айланиш ва қиялик фақат шу қатламни қайта чизади; тебраниш ва кулги — роботнинг ва ер соясининг ўз
/// қатламларида. Юриш — Transform: фақат ҳаракат пайтида (1,2 с), тўхтаб турганда кадр йўқ.
class AvaBubbleOverlay extends StatefulWidget {
  const AvaBubbleOverlay({
    super.key,
    required this.child,
    required this.navigator,
    this.controller,
    this.open,
    this.messages,
    this.tips,
    this.firstMessageAfter = kAvaFirstMessageAfter,
    this.onMessage,
    this.hopEvery = const Duration(seconds: 7),
    this.reopenAfter = kAvaReopenAfter,
    this.animateRobot = true,
    this.now,
    this.onEvent,
    this.openNews,
    this.openHelper,
    this.random,
    this.newsCount,
    this.holidayToday,
    this.guide,
  });

  /// Бўлим йўриқномаси (эга 2026-12-20, G1; сукут — [AvaGuideHub.instance]; тест учун алмаштирилади).
  final AvaGuideHub? guide;

  /// Тест учун: саломдаги [Кўриш] — туман янгиликлари (сукут — [openAvaDigestScreen] `scrollToNews`, робот
  /// варағидаги «Ҳудудингиздаги янгиликлар» билан бир хил).
  final Future<void> Function(NavigatorState nav)? openNews;

  /// Тест учун: саломдаги белги — ёрдамчи тўлиқ экрани (сукут — [AvaHelperScreen] шу контекстда).
  final Future<void> Function(NavigatorState nav, RobotMode mode)? openHelper;

  final Widget child;

  /// Илдиз навигатор (варақа ва чат шу орқали очилади).
  final NavigatorState? Function() navigator;
  final AvaBubbleController? controller;

  /// Тест учун (сукут — [openAvaBubbleAssistant]). Босилган пайтдаги экран ҳолатини ([AvaBubbleTarget]) overlay ўзи
  /// узатади — тест фақат очувчини алмаштиради, узатиш қатори текширувдан четда қолмайди (review bubble-nav-2).
  final AvaBubbleAssistantOpen? open;

  /// Хабарлар юкловчиси (сукут — [AvaBubbleMessageSources.production]).
  final AvaBubbleMessagesLoader? messages;

  /// Имконият хабарлари юкловчиси (эга 2026-12-26; сукут — [AvaTipSources.production]: фақат қурилмадаги ҳисоб,
  /// тармоқ йўқ). Навбатда маълумот хабарларидан КЕЙИН туради; ФАҚАТ бош экранда кўрсатилади.
  final AvaBubbleMessagesLoader? tips;

  /// Бош экран кўрингандан биринчи хабаргача ([kAvaFirstMessageAfter]).
  final Duration firstMessageAfter;

  /// Хабар босилганда (сукут — [avaRunBubbleMessage]).
  final AvaBubbleMessageRun? onMessage;
  final Duration hopEvery;
  final Duration reopenAfter;
  final bool animateRobot;

  /// Тест учун соат (фонда турган вақт).
  final DateTime Function()? now;

  /// Тест ва кузатув учун ҳодисалар: `cycle`, `hop`, `peek`, `out` (мўралаётганига тегилди), `return` (айлантириш
  /// тўхтагач ўзи чиқди), `balloon:<id>`, `greeting:<key>`, `balloon_end`, `action:<id>`, `app_open`, `messages:<n>`,
  /// `pause`, `patrol` (бош экранда эркин юриш бошланди ёки давом этди), `patrol_stop` (тўхтади, жойида),
  /// `wander:<kind>` (навбатдаги ҳаракат, [AvaWanderKind]), `entrance` (четдан чиқиб келиш), `wave` (қўл силкитиш).
  final ValueChanged<String>? onEvent;

  /// Эркин юриш тасодифи (тест учун seed'ли; сукут — [math.Random]).
  final math.Random? random;

  /// Туман янгиликлари сони — қурилмадаги дайжест кэшидан (янги Firestore ўқиши ЙЎҚ); тест учун алмаштирилади.
  final Future<int> Function()? newsCount;

  /// Бугун байрамми — илова аллақачон юклаган байрам саватчаси календаридан; тест учун алмаштирилади.
  final bool Function(DateTime now)? holidayToday;

  @override
  State<AvaBubbleOverlay> createState() => _AvaBubbleOverlayState();
}

enum _Pose { out, peek }

/// Юриш пайтида пуфакча қатламини [y] (маҳаллий) дан юқорисини кесади — хавфсиз оралиқ тепаси.
class _AvaTopClip extends CustomClipper<Rect> {
  const _AvaTopClip(this.y);

  final double y;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(-1e5, y, 1e5, 1e5);

  @override
  bool shouldReclip(_AvaTopClip oldClipper) => oldClipper.y != y;
}

/// Эркин юриш: йўқ / периметрга кириш / четдан чиқиб келиш / давра / тўхтаб яқин четга ўтиш.
enum _WanderMode { off, enter, entrance, cycle, settle }

/// Гап: маълумот хабари ([message]), экранга мос салом ([greetingKey]) ёки совуқ очилиш саломи ([hello]).
class _Balloon {
  const _Balloon.message(AvaBubbleMessage this.message)
      : greetingKey = null,
        hello = null,
        guide = null;
  const _Balloon.greeting(String this.greetingKey)
      : message = null,
        hello = null,
        guide = null;
  const _Balloon.hello(AvaHelloRequest this.hello)
      : message = null,
        greetingKey = null,
        guide = null;

  /// Бўлим йўриқномаси (эга 2026-12-20, G1): таништирув таклифи/қадами ёки ҳаракат-маслаҳати.
  const _Balloon.guide(AvaGuideRequest this.guide)
      : message = null,
        greetingKey = null,
        hello = null;

  final AvaBubbleMessage? message;
  final String? greetingKey;
  final AvaHelloRequest? hello;
  final AvaGuideRequest? guide;
}

class _AvaBubbleOverlayState extends State<AvaBubbleOverlay> with TickerProviderStateMixin, WidgetsBindingObserver {
  AvaBubbleController get _c => widget.controller ?? AvaBubbleController.instance;
  AvaGuideHub get _guide => widget.guide ?? AvaGuideHub.instance;
  DateTime _now() => (widget.now ?? DateTime.now)();

  _Pose _pose = _Pose.out;
  bool _happy = false;

  /// Пуфакча кўринади (контроллер шартлари ва клавиатура ёпиқ).
  bool _shown = false;
  bool _keyboard = false;
  bool _resumed = true;
  bool _tickerOn = true;
  bool _reduceMotion = false;
  bool _wasRunning = false;
  bool _inDeps = false;

  /// Илова очилди (совуқ ёки фонда ≥ [AvaBubbleOverlay.reopenAfter]) — пуфакча кўринганда хабарлар ўқилади.
  bool _appOpenPending = true;
  DateTime? _leftAt;
  int _loadGen = 0;

  /// Сакраш вақти келди, лекин гап кўриниб турибди / сурилмоқда — гап тугагач сакрайди.
  bool _cycleDeferred = false;

  /// Шу очилишда биринчи хабар ҳали берилмади (эга 2026-12-26): бош экран кўрингач [AvaBubbleOverlay.firstMessageAfter]
  /// дан кейин — [_firstTimer]; вақти келди, лекин навбат ҳали юкланмаган / робот мўралаяпти — [_firstDue].
  bool _firstPending = false;
  bool _firstDue = false;
  Timer? _firstTimer;

  /// Бош экранда гап тугади ва навбатдаги хабар [kAvaNextGap] дан кейин — шу қисқа оралиқда юриш қайта бошланмайди
  /// (акс ҳолда робот ҳар хабар орасида бир зум юриб, яна тўхтарди).
  bool _nextSoon = false;

  /// Сакрашда айланиш бор (жойига қайтиш сакрашида — йўқ).
  bool _hopSpin = true;
  bool _snapping = false;

  /// Суриш пайтида роботнинг чап-юқори нуқтаси (экранда).
  Offset? _drag;
  Timer? _cycle;
  Timer? _happyTimer;
  Timer? _balloonTimer;
  Timer? _snapTimer;

  /// Мўралаётганда: айлантириш тўхтагандан [kAvaPeekReturnDelay] кейин ўзи қайтиш.
  Timer? _returnTimer;

  /// Фойдаланувчи бармоғи билан айлантирган рўйхат (унинг ўзи айланиши — fling — ҳам айлантириш ҳисобланади; бошқа
  /// рўйхатларнинг ўзича айланиши, масалан карусель — йўқ). Шу рўйхат тўхтагач ([ScrollEndNotification]) — `null`.
  BuildContext? _scrollFrom;
  final _queue = <AvaBubbleMessage>[];
  _Balloon? _balloon;
  ValueListenable<TickerModeData>? _tickerNotifier;

  late final AnimationController _hop;
  late final AnimationController _peek;
  late final AnimationController _fade;

  /// Кулги ва кўз қисиш фазаси (0…1, [kAvaLaughDuration]); роботга узатилади — у тинглайди (фақат робот қатлами).
  late final AnimationController _laugh;
  final _robotKey = GlobalKey();

  /// Роботнинг бош ҳаракати — робот ёзади, ер сояси ўқийди (бир кадрда).
  final _motion = AvaRobotMotion();

  /// Жонли юз ишораси (эга 2026-12-20): робот жойи, қиялиги, сакраш қисми ва қўнгандан бери вақт — робот чизувчиси
  /// ўқийди (тингланмайди; қайта қуриш йўқ). Юриш тикерида ва бир марталик ҳаракатда янгиланади.
  final _faceCue = ValueNotifier<AvaFaceCue>(const AvaFaceCue());

  /// Давра бошқа деворга сакрашдан кейин бошланди (қўнгач табассум учун).
  bool _jumped = false;

  /// Бош экран эркин юриши (эга 2026-12-20): давра соати ([kAvaWanderCycle], такрорланади); ҳолат —
  /// [avaWanderPose] ([_plan] бўйича).
  late final AnimationController _wander;

  /// Бир марталик ҳаракат ([_mFrom] → [_mTo]): периметрга кириш, четдан чиқиб келиш, тўхтаганда яқин четга ўтиш.
  late final AnimationController _move;

  /// Қўл силкитиш фазаси (четдан чиқиб келганда ва салом балонида).
  late final AnimationController _wave;
  late final math.Random _rng;

  /// Юриш ҳолати; [_WanderMode.off] — робот сақланган жойда.
  _WanderMode _mode = _WanderMode.off;
  AvaWanderStep _mFrom = const AvaWanderStep(AvaWanderKind.float, Offset.zero, 0);
  AvaWanderStep _mTo = const AvaWanderStep(AvaWanderKind.float, Offset.zero, 0);
  AvaWanderCycle? _plan;
  double _lastT = 0;

  /// Давранинг сузиш қисми (робот тўлиқ кўринади, ер сояси бор).
  bool _floating = false;

  /// Четдан чиқиб келгач — қўл силкитиш тугагунча кутиш.
  Timer? _wanderTimer;

  /// Робот бош экрандан бошқа жойда (бошқа экран/таб) кўринди — бош экранга қайтганда четдан чиқиб келади.
  bool _awayFromHome = false;

  /// Оралиқ тепаси учун қидирув майдончаси пасти — юриш ҳар бошланганда ўлчанади.
  double? _patrolSearch;

  /// Туман янгиликлари сони (дайжест кэши; янги ўқиш йўқ) — антенна белгиси.
  int _news = 0;

  /// Байрам белгиси кунига бир марта ҳисобланади (илова юклаган каталогдан).
  String _holidayDay = '';
  bool _holiday = false;

  /// Охирги чизилган экран ўлчами ва ҳошиялари (патрул йўли шулардан).
  Size? _size;
  EdgeInsets _padding = EdgeInsets.zero;

  bool get _running => _shown && _resumed && _tickerOn;

  @override
  void initState() {
    super.initState();
    _hop = AnimationController(vsync: this, duration: kAvaHopDuration);
    _peek = AnimationController(vsync: this, duration: kAvaPeekDuration);
    _fade = AnimationController(vsync: this, duration: kAvaBalloonFade);
    _laugh = AnimationController(vsync: this, duration: kAvaLaughDuration);
    _wander = AnimationController(vsync: this, duration: kAvaWanderCycle)..addListener(_onWanderTick);
    _move = AnimationController(vsync: this, duration: kAvaWanderMove)..addListener(_syncFaceCue);
    _wave = AnimationController(vsync: this, duration: kAvaWaveDuration);
    _rng = widget.random ?? math.Random();
    WidgetsBinding.instance.addObserver(this);
    final ls = WidgetsBinding.instance.lifecycleState;
    _resumed = ls == null || ls == AppLifecycleState.resumed;
    _c.addListener(_onController);
    ServiceConfigHolder.revision.addListener(_c.refresh);
    AvaBubbleHello.pending.addListener(_onHello);
    _guide.revision.addListener(_onGuide);
    if (!_c.loaded) unawaited(_c.load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final ticker = TickerMode.getValuesNotifier(context);
    if (!identical(ticker, _tickerNotifier)) {
      _tickerNotifier?.removeListener(_onTickerMode);
      _tickerNotifier = ticker..addListener(_onTickerMode);
    }
    _tickerOn = ticker.value.enabled;
    _inDeps = true;
    try {
      _sync();
      _syncPatrol();
    } finally {
      _inDeps = false;
    }
  }

  @override
  void didUpdateWidget(AvaBubbleOverlay old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      (old.controller ?? AvaBubbleController.instance).removeListener(_onController);
      _c.addListener(_onController);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cycle?.cancel();
    _happyTimer?.cancel();
    _balloonTimer?.cancel();
    _snapTimer?.cancel();
    _returnTimer?.cancel();
    _wanderTimer?.cancel();
    _firstTimer?.cancel();
    _tickerNotifier?.removeListener(_onTickerMode);
    _c.removeListener(_onController);
    ServiceConfigHolder.revision.removeListener(_c.refresh);
    AvaBubbleHello.pending.removeListener(_onHello);
    _guide.revision.removeListener(_onGuide);
    _hop.dispose();
    _peek.dispose();
    _fade.dispose();
    _laugh.dispose();
    _wander.dispose();
    _move.dispose();
    _wave.dispose();
    _motion.dispose();
    _faceCue.dispose();
    super.dispose();
  }

  void _emit(String e) => widget.onEvent?.call(e);

  /// `setState` — фақат build'дан ташқарида ([didChangeDependencies] дан кейин build барибир келади).
  void _update(VoidCallback fn) {
    if (!mounted) return;
    if (_inDeps) {
      fn();
    } else {
      setState(fn);
    }
    // Ҳолат ўзгарди (гап, мўралаш, суриш, ёпишиш, кўриниш) — патрул юради ёки жойида тўхтайди.
    _syncPatrol();
  }

  void _onController() {
    if (!mounted) return;
    // Йўриқнома балони ўз экранига боғлиқ: экран алмашди (ёки устида варақа) — ёпилади; кутаётгани — бўш бўлса.
    final g = _balloon?.guide;
    if (g != null && !g.matches(_c.guideRoute, _c.scopedModule)) _hideBalloon(animate: false);
    if (_guide.hasWaiting && _balloon == null) scheduleMicrotask(_tryGuideNow);
    _sync();
    _update(() {});
  }

  void _onTickerMode() {
    if (!mounted) return;
    _tickerOn = _tickerNotifier?.value.enabled ?? true;
    _syncRunning();
    _update(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _resumed || !mounted) return;
    if (!resumed) {
      _leftAt = _now();
    } else {
      final left = _leftAt;
      if (left != null && _now().difference(left) >= widget.reopenAfter) _appOpenPending = true;
    }
    _resumed = resumed;
    _emit(resumed ? 'resume' : 'background');
    if (resumed && _appOpenPending && _shown) _appOpen();
    _syncRunning();
    _update(() {});
  }

  void _sync() {
    final shown = _c.visible && !_keyboard;
    if (shown != _shown) {
      _shown = shown;
      if (shown) {
        if (_appOpenPending) _appOpen();
      } else {
        _hideBalloon(requeue: true, animate: false);
        _drag = null;
      }
    }
    _syncRunning();
  }

  void _syncRunning() {
    final r = _running;
    if (r == _wasRunning) {
      _syncPatrol();
      return;
    }
    _wasRunning = r;
    if (r) {
      _scheduleCycle();
      // Мўралаб турган эди — қайтгач яна [kAvaPeekReturnDelay] дан кейин ўзи чиқади.
      _scheduleReturn();
      _syncPatrol();
      return;
    }
    _syncPatrol();
    // Фон / яширин / тикер ўчиқ: вақт ҳисоби ва ҳаракат тўхтайди; кўрсатилаётган хабар навбатга қайтади.
    _cycle?.cancel();
    _returnTimer?.cancel();
    _cycleDeferred = false;
    _nextSoon = false;
    if (_hop.isAnimating) _hop.stop();
    _hop.value = 0;
    if (_peek.isAnimating) _peek.value = _pose == _Pose.peek ? 1 : 0;
    if (_wave.isAnimating) _wave.stop();
    _wave.value = 0;
    _stopLaugh();
    _hideBalloon(requeue: true, animate: false);
    _emit('pause');
  }

  /// Кулги узилди (фон, суриш, мўралашга кетди): салом ҳам йўқ (кулги тугамади), юз — одатдагидек.
  void _stopLaugh() {
    if (_laugh.isAnimating) _laugh.stop();
    _laugh.value = 0;
  }

  /// Илова очилди: робот ташқарида, хабарлар (бир марта) ўқилади. Ҳар манба хатоси — фақат логда.
  void _appOpen() {
    _appOpenPending = false;
    _emit('app_open');
    if (_pose == _Pose.peek) {
      _returnTimer?.cancel();
      _pose = _Pose.out;
      _peek.value = 0;
    }
    _hideBalloon(animate: false);
    _queue.clear();
    _firstPending = true;
    _firstDue = false;
    _firstTimer?.cancel();
    _firstTimer = null;
    final gen = ++_loadGen;
    // Янгилик белгиси (эга 2026-12-20): дайжест кэшидаги туман янгиликлари сони — янги Firestore ўқиши ЙЎҚ.
    unawaited(_loadNews(gen));
    final load = widget.messages ?? AvaBubbleMessageSources.production.load;
    final loadTips = widget.tips ?? AvaTipSources.production.load;
    final lang = context.contentLang;
    unawaited(() async {
      Future<List<AvaBubbleMessage>> safe(AvaBubbleMessagesLoader f, String code) async {
        try {
          return await f(lang);
        } catch (e) {
          debugPrint('[AvaBubble] $code: $e');
          return const [];
        }
      }

      // Иккаласи бирга: маълумот хабарлари (мавжуд манбалар) ва имконият хабарлари (фақат қурилма, тармоқсиз).
      final r = await Future.wait([safe(load, 'MSG_LOAD_FAILED'), safe(loadTips, 'TIP_LOAD_FAILED')]);
      if (!mounted || gen != _loadGen) return;
      _queue
        ..clear()
        ..addAll([...r[0], ...r[1]].where((m) => !AvaBubbleSession.acted(m.id)));
      _emit('messages:${_queue.length}');
      // Биринчи хабар вақти аллақачон келган бўлса (навбат кеч юкланди) — ҳозир.
      _tryFirst();
      // Хабарлар келгунча робот мўралашга ўтган бўлса — ўзи қайтгач, сакраш даврида кўрсатилади.
    }());
  }

  // ─── Сакраш ва мўралаш ─────────────────────────────────────────────────────

  /// Ташқарида — сакраш даври; мўралаётганда — йўқ (гап ҳам, сакраш ҳам йўқ; қайтгач [_comeOut] янгидан бошлайди).
  void _scheduleCycle([Duration? after]) {
    _cycle?.cancel();
    if (!_running || _pose == _Pose.peek) return;
    _cycle = Timer(after ?? widget.hopEvery, _onCycle);
  }

  void _onCycle() {
    if (!mounted || !_running || _pose == _Pose.peek) return;
    if (_drag != null || _balloon != null || _snapping || _hop.isAnimating || _laugh.isAnimating) {
      // Гап кўриниб турганда ёки сурилаётганда сакрамайди — гап тугагач.
      _cycleDeferred = true;
      return;
    }
    _cycleDeferred = false;
    _scheduleCycle();
    _emit('cycle');
    if (_reduceMotion) {
      _afterHop();
      return;
    }
    _emit('hop');
    _hopSpin = true;
    // TickerFuture фақат охиригача бориб тугаса чақирилади (тўхтатилса — йўқ).
    _hop.forward(from: 0).then((_) {
      if (mounted) _hop.value = 0;
      _afterHop();
    });
  }

  /// Сакрашдан кейин — навбатдаги хабар (бўлса; совуқ очилиш саломи — биринчи). Ўзича мўраламайди (эга 2026-12-14:
  /// фақат айлантирилганда).
  void _afterHop() {
    final soon = _nextSoon;
    _nextSoon = false;
    if (!mounted) return;
    if (!_running || _pose != _Pose.out || _drag != null) {
      if (soon) _syncPatrol();
      return;
    }
    if (_tryHello()) return;
    // Бўлим йўриқномаси (фойдаланувчи ҳаракатига жавоб) — маълумот хабарларидан олдин.
    if (_tryGuide()) return;
    final m = _nextMessage();
    if (m != null) {
      _showBalloon(_Balloon.message(m));
    } else if (soon) {
      // Кутилган хабар йўқ бўлиб чиқди (бошқа экранга ўтилди) — юриш давом этади.
      _syncPatrol();
    }
  }

  // ─── Бош экран: биринчи хабар ва «ҳар 6 сонияда» (эга 2026-12-26) ─────────────────────────────

  /// Биринчи хабар таймери: бош экран кўриниб турса — [AvaBubbleOverlay.firstMessageAfter] дан кейин (сакраш шу вақт
  /// ичида); бош экрандан кетилса — тўхтайди, қайтганда қайтадан саналади.
  void _syncFirst() {
    if (!_firstPending || !_running || !_c.patrolHere) {
      _firstTimer?.cancel();
      _firstTimer = null;
      _firstDue = false;
      return;
    }
    if (_firstDue) {
      _tryFirst();
      return;
    }
    if (_firstTimer != null) return;
    final d = widget.firstMessageAfter - (_reduceMotion ? Duration.zero : kAvaHopDuration);
    _firstTimer = Timer(d.isNegative ? Duration.zero : d, () {
      _firstTimer = null;
      if (!mounted) return;
      _firstDue = true;
      _tryFirst();
    });
  }

  /// Вақти келган биринчи хабар: кўрсатадиган нарса бўлса — дарҳол сакраш даври (хабар [_afterHop] да). Навбат
  /// ҳали юкланмаган ёки робот мўралаяпти — кейинги ҳолат ўзгаришида / навбат юклангач қайта уринади.
  void _tryFirst() {
    if (!_firstPending || !_firstDue || !mounted) return;
    if (!_running || _pose != _Pose.out || !_c.patrolHere) return;
    if (!_hasNextMessage && AvaBubbleHello.pending.value == null) return;
    if (_drag != null || _balloon != null || _snapping || _hop.isAnimating || _laugh.isAnimating) {
      // Робот банд (четдан чиқиб келиш сакраши, кулги, суриш, бошқа гап) — бўшагач қайта уринади; акс ҳолда
      // [_onCycle] сакрашни кечиктириб, навбатдаги даврни режалаштирмай қоларди.
      _firstTimer ??= Timer(const Duration(milliseconds: 200), () {
        _firstTimer = null;
        if (mounted) _tryFirst();
      });
      return;
    }
    _firstPending = false;
    _firstDue = false;
    _scheduleCycle(Duration.zero);
  }

  /// Шу экранда кўрсатиладиган хабар навбатда борми (имконият хабарлари — фақат бош экранда).
  bool get _hasNextMessage {
    final home = _c.patrolHere;
    return _queue.any((m) => !AvaBubbleSession.acted(m.id) && (home || m.kind != AvaBubbleMessageKind.tip));
  }

  void _onHello() {
    if (!mounted) return;
    // Салом сўрови бош экран дайжест кэшидан янгиликлар сонини олиб келади — антенна белгиси ҳам шундан.
    final r = AvaBubbleHello.pending.value;
    if (r != null && r.news != _news) _update(() => _news = r.news);
    _tryHello();
  }

  Future<void> _loadNews(int gen) async {
    var n = 0;
    try {
      n = await (widget.newsCount ?? _avaRobotNewsCount)();
    } catch (e) {
      debugPrint('[AvaBubble] NEWS_COUNT_FAILED: $e');
    }
    if (!mounted || gen != _loadGen || n == _news) return;
    _update(() => _news = n);
  }

  /// Байрам белгиси — кунига бир марта ҳисобланади (каталог кейин юкланса — эртасига эмас, кейинги ҳисобда:
  /// калит кун + каталог борлиги).
  bool _holidayNow(DateTime now) {
    final f = widget.holidayToday ?? _avaRobotHolidayToday;
    final key = '${smTashkentDate(now.toUtc())}|${HolidayCatalogCache.cached != null}';
    if (key != _holidayDay) {
      _holidayDay = key;
      try {
        _holiday = f(now);
      } catch (e) {
        debugPrint('[AvaBubble] HOLIDAY_CHECK_FAILED: $e');
        _holiday = false;
      }
    }
    return _holiday;
  }

  /// Совуқ очилиш саломи ([AvaBubbleHello]) — робот кўринган, ташқарида ва гапсиз бўлса ҳозир; акс ҳолда кейинги
  /// бўш пайтда (сакрашдан кейин, гап тугагач). `true` — кўрсатилди.
  bool _tryHello() {
    if (AvaBubbleHello.pending.value == null) return false;
    if (!_shown || !_running || _pose != _Pose.out || _drag != null || _balloon != null) return false;
    final r = AvaBubbleHello.take(_now());
    if (r == null) return false;
    _showBalloon(_Balloon.hello(r));
    return true;
  }

  /// Йўриқнома навбати ўзгарди — кейинги микровазифада (ҳозирги ҳодиса, масалан мўралашга ўтиш, тугагач).
  void _onGuide() {
    if (mounted) scheduleMicrotask(_tryGuideNow);
  }

  void _tryGuideNow() {
    if (mounted) _tryGuide();
  }

  /// Бўлим йўриқномаси балони (эга 2026-12-20, G1) — бир вақтда битта балон: робот кўринса — у ташқарида, гапсиз,
  /// салом балони кутмаётган бўлса, ёнида; робот кўринмаса (модул ўчиқ, яширилган, экран яширган) — пастки бурчакда.
  /// Устида варақа/диалог/тур, клавиатура очиқ, илова фонда — кутади ([AvaGuideHub.ttl]). `true` — кўрсатилди.
  bool _tryGuide() {
    if (!mounted || !_guide.hasWaiting || _balloon != null || _drag != null || _keyboard || !_resumed) return false;
    if (_shown) {
      if (!_running || _pose != _Pose.out) return false;
      if (AvaBubbleHello.pending.value != null) return false;
    }
    final r = _guide.take(top: _c.guideRoute, topModule: _c.scopedModule, exactOnly: _c.topHidden);
    if (r == null) return false;
    _showBalloon(_Balloon.guide(r));
    return true;
  }

  /// Йўриқнома тугмаси ([AvaGuideButton.id]; [×] — `close`).
  void _onGuideButton(AvaGuideRequest g, String id) {
    if (!identical(_balloon?.guide, g)) return;
    _interaction();
    _emit('guide_btn:$id');
    _guide.press(g, id);
    _hideBalloon(animate: false);
  }

  Widget _guideBalloon(
    BuildContext context,
    AvaGuideRequest g, {
    required bool tailOnRight,
    required bool tailAtBottom,
    required double maxWidth,
    required double maxHeight,
  }) {
    final t = avaGuideTexts(g);
    return AvaBubbleBalloon(
      key: ValueKey('ava_guide_${g.logId}'),
      text: t.titleKey != null ? context.tr(t.titleKey!) : t.circled!,
      body: t.bodyKey == null ? null : context.tr(t.bodyKey!),
      buttons: [
        for (final b in avaGuideButtons(g, hasAction: (a) => _guide.hasAction(g, a)))
          AvaBalloonButton(
            key: ValueKey('ava_guide_btn_${b.id}'),
            label: context.tr(b.labelKey),
            primary: b.primary,
            onTap: () => _onGuideButton(g, b.id),
          ),
      ],
      onTap: () {},
      onClose: () => _onGuideButton(g, 'close'),
      closeLabel: context.tr('guide_close'),
      tailOnRight: tailOnRight,
      tailAtBottom: tailAtBottom,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      // Эга матни кесилмайди — узун бўлса карточка ичида айланади.
      maxLines: 20,
    );
  }

  /// Робот кўринмаганда — пастки бурчакда кичик робот ва балон (робот услуби; пастки 150 px ёпилмайди).
  Widget _guideCorner(BuildContext context, AvaGuideRequest g) {
    final mq = MediaQuery.of(context);
    final size = mq.size;
    final right = _c.onRight;
    const avatar = 44.0;
    final bottom = mq.padding.bottom + kAvaBubbleBottomBand;
    final top = math.max(kAvaBubbleTopBand, mq.padding.top + kToolbarHeight + 8);
    final robot = Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: AvaRobot(size: avatar, mood: AvaRobotMood.listening, animate: false),
    );
    final balloon = _guideBalloon(
      context,
      g,
      tailOnRight: right,
      tailAtBottom: true,
      maxWidth: math.min(kAvaBalloonMaxWidth, size.width - 2 * _margin - avatar - 4 - 7),
      maxHeight: math.max(120.0, size.height - bottom - top),
    );
    return Positioned(
      key: const ValueKey('ava_guide_corner'),
      right: right ? _margin : null,
      left: right ? null : _margin,
      bottom: bottom,
      child: FadeTransition(
        opacity: _fade,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [if (!right) robot, balloon, if (right) robot],
        ),
      ),
    );
  }

  AvaBubbleMessage? _nextMessage() {
    final home = _c.patrolHere;
    for (var i = 0; i < _queue.length;) {
      final m = _queue[i];
      if (AvaBubbleSession.acted(m.id)) {
        _queue.removeAt(i);
        continue;
      }
      // Имконият хабарлари — ФАҚАТ бош экранда (эга 2026-12-26); бошқа экранда навбатда кутади.
      if (m.kind == AvaBubbleMessageKind.tip && !home) {
        i++;
        continue;
      }
      return _queue.removeAt(i);
    }
    return null;
  }

  /// Айлантириш ҳодисаси (пуфакча остидаги ҳар қандай рўйхат). Фақат фойдаланувчи бармоғи билан айлантириш
  /// мўралатади; шу рўйхатнинг бармоқ қўйиб юборилгандан кейинги ўзи айланиши (fling) ва тўхташи — айлантириш давом
  /// этмоқда (кутиш қайтадан). Бошқа рўйхатларнинг ўзича айланиши (карусель ва ҳ.к.) — эътиборсиз.
  void _onScroll(ScrollNotification n) {
    if (!_shown || _drag != null) return;
    // Эга 2026-12-14: фақат тепага/пастга айлантириш — ёнга (карусель ва ҳ.к.) ҳисобга олинмайди.
    if (n.metrics.axis != Axis.vertical) return;
    if (n is ScrollUpdateNotification && n.dragDetails != null) {
      _scrollFrom = n.context;
      _onUserScroll();
      return;
    }
    final from = _scrollFrom;
    if (from == null || !identical(n.context, from)) return;
    if (n is ScrollEndNotification) _scrollFrom = null;
    if (n is ScrollUpdateNotification || n is ScrollEndNotification) _scheduleReturn();
  }

  /// Фойдаланувчи экранни айлантирмоқда: ташқарида — дарҳол мўралашга; мўралаётган бўлса — мўралаб туради (гап
  /// йўқ). Ҳар икки ҳолда ўзи қайтиш кутиши ([kAvaPeekReturnDelay]) янгидан бошланади.
  void _onUserScroll() {
    if (_pose != _Pose.peek) _goPeek('scroll');
    _scheduleReturn();
  }

  /// Мўралаётганда — [kAvaPeekReturnDelay] дан кейин ўзи қайтиш (аввалги кутиш бекор).
  void _scheduleReturn() {
    _returnTimer?.cancel();
    if (!_running || _pose != _Pose.peek) return;
    _returnTimer = Timer(kAvaPeekReturnDelay, () {
      if (!mounted || !_running || _pose != _Pose.peek || _drag != null) return;
      debugPrint('[AvaBubble] out reason=scroll_idle');
      _comeOut(greet: false);
    });
  }

  /// Пуфакчага тегилди (ёки робот ўзи қайтди) — кейинги сакраш [AvaBubbleOverlay.hopEvery] дан кейин.
  void _interaction() {
    _cycleDeferred = false;
    _nextSoon = false;
    _scheduleCycle();
  }

  void _goPeek(String reason) {
    if (_pose == _Pose.peek || !_shown) return;
    _cycle?.cancel();
    _cycleDeferred = false;
    _nextSoon = false;
    _hideBalloon(requeue: true, animate: false);
    if (_hop.isAnimating) _hop.stop();
    _hop.value = 0;
    _stopLaugh();
    // Ўзи қайтаётганда (сакраб чиқаётганда) айлантирилса — хурсанд юз ҳам йўқ, тоза мўралашга.
    _happyTimer?.cancel();
    _update(() {
      _pose = _Pose.peek;
      _happy = false;
    });
    debugPrint('[AvaBubble] peek reason=$reason');
    _emit('peek');
    if (_reduceMotion || !_running) {
      _peek.value = 1;
    } else {
      _peek.animateTo(1, curve: Curves.easeInOut);
    }
  }

  /// Мўралашдан экранга қайтиш: хурсанд, битта сакраб аввалги жойига ([kAvaPeekDuration]), кулади ва кўзини қисади
  /// ([kAvaLaughDuration] — [avaLaughFace]).
  /// * [greet] — мўралаётган робот БОСИЛДИ (эга 2026-12-14, #2): кулгидан кейин экранга мос салом;
  /// * акс ҳолда — айлантириш тўхтагач ўзи қайтди (эга 2026-12-14: «экранга сакраб чиқсин»): САЛОМСИЗ.
  /// Кулги узилса (суриш, айлантириш, фон) — салом йўқ. Айлантиришда узилган гап навбатда — кейинги сакрашда.
  void _comeOut({required bool greet}) {
    _returnTimer?.cancel();
    _scrollFrom = null;
    _hideBalloon(requeue: true, animate: false);
    _happyTimer?.cancel();
    _update(() {
      _pose = _Pose.out;
      // Анимация камайтирилганда ўзи қайтиш — кулгисиз ва хурсанд юзсиз.
      _happy = greet || !_reduceMotion;
    });
    // Сакраш даври — ташқарида (мўралаётганда таймер йўқ), шунинг учун ҳолат ўзгаргандан кейин.
    _interaction();
    _emit(greet ? 'out' : 'return');
    void hello() {
      if (!mounted || !_running || _pose != _Pose.out) return;
      _showBalloon(_Balloon.greeting(avaGreetingKey(_c.scopedModule)));
      _scheduleCycle();
    }

    if (_reduceMotion) {
      // Анимациясиз: жойига дарҳол. Босилганда — хурсанд юз (қимирламайди) ва салом дарҳол (аввалгидек).
      _peek.value = 0;
      if (!greet) return;
      _happyTimer = Timer(const Duration(milliseconds: 1200), () => _update(() => _happy = false));
      hello();
      return;
    }
    // Кулги узилса ҳам хурсанд юз узоқ қолмасин.
    _happyTimer = Timer(kAvaLaughDuration + const Duration(milliseconds: 100), () => _update(() => _happy = false));
    _hopSpin = false;
    _hop.value = 0;
    _hop.animateTo(1, duration: kAvaPeekDuration).then((_) {
      if (mounted) _hop.value = 0;
    });
    _peek.animateBack(0, duration: kAvaPeekDuration, curve: Curves.easeOut);
    // TickerFuture фақат охиригача бориб тугаса чақирилади (узилса — салом йўқ).
    _laugh.forward(from: 0).then((_) {
      if (!mounted) return;
      _laugh.value = 0;
      _update(() => _happy = false);
      if (greet) hello();
    });
  }

  // ─── Бош экран эркин юриши (эга 2026-12-20, робот 1-босқичи; аввалги 20 с патрул ўрнига) ──────────────

  /// Шу пайт юриши керакми: бош экран («Бош» таби) юқорида ва кўриниб турибди, пуфакча кўринади, илова олдинги
  /// планда, «анимацияни камайтириш» ўчиқ, робот ташқарида (мўраламаяпти), сурилмаяпти, ёпишмаяпти ва гап йўқ.
  bool get _patrolMoving =>
      _size != null &&
      _running &&
      !_reduceMotion &&
      _pose == _Pose.out &&
      _drag == null &&
      _balloon == null &&
      !_nextSoon &&
      !_snapping &&
      _c.patrolHere;

  /// Юриш давом этмоқда (давра, периметрга кириш, четдан чиқиб келиш; тўхтаб четга ўтиш — ҳисобга олинмайди).
  bool get _wanderActive =>
      (_wanderTimer?.isActive ?? false) ||
      _mode == _WanderMode.enter ||
      _mode == _WanderMode.entrance ||
      _mode == _WanderMode.cycle;

  ({double top, double bottom}) _lane() => avaPatrolLane(_size!, _padding, searchBottom: _patrolSearch);

  AvaWanderWalls _walls() => AvaWanderWalls(size: _size!, lane: _lane(), robot: kAvaBubbleSize, margin: _margin);

  Rect _restRect() => avaBubbleRestRect(_size ?? Size.zero, _padding, right: _c.onRight, dy: _c.dy);

  /// Робот тепаси (тинч ҳолатда, суришсиз) — сақланган жой (юриш тўхтаганда шу ерга ўтади).
  double _restTop() => _restRect().top;

  /// [top] ни сақланган жой шаклига ([AvaBubbleController.dy] — [avaBubbleBand] ичидаги ўрни) айлантиради.
  double _dyFor(double top) {
    final band = avaBubbleBand(_size!, _padding);
    final span = band.bottom - band.top;
    return span <= 0 ? 1.0 : ((top - band.top) / span).clamp(0.0, 1.0);
  }

  /// Юриш белгилаган ҳозирги жой ва қиялик; `null` — робот сақланган жойида.
  AvaWanderStep? _wanderNow() {
    switch (_mode) {
      case _WanderMode.off:
        return null;
      case _WanderMode.cycle:
        final p = _plan;
        return p == null ? null : avaWanderPose(p, _wander.value * kAvaWanderCycleSeconds);
      case _WanderMode.enter:
      case _WanderMode.entrance:
      case _WanderMode.settle:
        final k = Curves.easeInOutCubic.transform(_move.value.clamp(0.0, 1.0));
        return AvaWanderStep(_mTo.kind, Offset.lerp(_mFrom.at, _mTo.at, k)!, avaLerpAngle(_mFrom.tilt, _mTo.tilt, k));
    }
  }

  /// Ер сояси йўқ: периметрда мўралаб турганда (ярим яширинган/қия) ва периметрга кираётганда.
  bool get _shadowHidden => _mode == _WanderMode.enter || (_mode == _WanderMode.cycle && !_floating);

  /// Юришни ҳолатга мослайди: юриши керак бўлса — ҳозирги жойидан периметрга кириб давра бошланади; бош экранга бошқа
  /// экран/табдан қайтганда — аввал четдан чиқиб келади; тўхташи керак бўлса — яқин четга, ўша баландликка ўтади ва
  /// жойи контроллерга ёзилади (фақат хотирада: бошқа экранларда ва турда ҳам шу жойда).
  void _syncPatrol() {
    if (!mounted) return;
    _syncFirst();
    if (_shown && _running && _size != null && !_c.patrolHere) _awayFromHome = true;
    final move = _patrolMoving;
    if (move == _wanderActive) return;
    if (move) {
      _startWander();
    } else {
      _stopWander();
    }
  }

  AvaWanderStep _restStep() => AvaWanderStep(AvaWanderKind.float, _restRect().topLeft, 0);

  void _startWander() {
    _patrolSearch = _c.patrolTop() ?? _patrolSearch;
    final cur = _wanderNow() ?? _restStep();
    _emit('patrol');
    if (_awayFromHome) {
      _awayFromHome = false;
      final lane = _lane();
      final top = cur.at.dy.clamp(lane.top, lane.bottom).toDouble();
      final e = avaWanderEntrance(size: _size!, right: _c.onRight, top: top, robot: kAvaBubbleSize, margin: _margin);
      _emit('entrance');
      _oneOff(_WanderMode.entrance, e.from, e.to, kAvaWanderMove, () {
        _greetEntrance();
        _wanderTimer?.cancel();
        _wanderTimer = Timer(kAvaWaveDuration, () {
          if (mounted && _patrolMoving && _mode == _WanderMode.entrance) _enterCycle();
        });
      });
      return;
    }
    _enterCycle(cur);
  }

  /// Ҳозирги жойдан яқин деворга, ўша баландликка силлиқ ўтиб ([kAvaWanderEnter]) давра бошланади.
  void _enterCycle([AvaWanderStep? from]) {
    final cur = from ?? _wanderNow() ?? _restStep();
    final walls = _walls();
    final plan = avaWanderCycle(
      _rng,
      walls,
      rightWall: cur.at.dx + kAvaBubbleSize / 2 > _size!.width / 2,
      startY: cur.at.dy.clamp(walls.top, walls.bottom).toDouble(),
    );
    _oneOff(_WanderMode.enter, cur, avaWanderPose(plan, 0), kAvaWanderEnter, () {
      _plan = plan;
      _mode = _WanderMode.cycle;
      _lastT = 0;
      _floating = false;
      _jumped = false;
      _wander.value = 0;
      _wander.repeat();
      _emit('wander:wall');
    });
  }

  /// Бир марталик ҳаракат; тугагач [done] (тўхтатилса — йўқ).
  void _oneOff(_WanderMode mode, AvaWanderStep from, AvaWanderStep to, Duration d, VoidCallback done) {
    _wanderTimer?.cancel();
    if (_wander.isAnimating) _wander.stop();
    _plan = null;
    _floating = false;
    _mode = mode;
    _mFrom = from;
    _mTo = to;
    _move.duration = d;
    _update(() {});
    // TickerFuture фақат охиригача бориб тугаса чақирилади (тўхтатилса — йўқ).
    _move.forward(from: 0).then((_) {
      if (!mounted || _mode != mode) return;
      done();
      _update(() {});
    });
  }

  /// Давра соати: янги давра (бошқа деворда, сакраш тушган баландликдан) ва сакрашнинг боши — фақат шу пайтларда
  /// қайта қурилади (ер сояси); қолган кадрларда фақат қатлам Transform'и ва кафтлар ўзгаради.
  void _onWanderTick() {
    if (_mode != _WanderMode.cycle) return;
    final plan = _plan;
    if (plan == null) return;
    final t = _wander.value;
    if (t < _lastT) {
      final walls = _walls();
      _plan = avaWanderCycle(_rng, walls,
          rightWall: !plan.rightWall, startY: plan.jumpToY.clamp(walls.top, walls.bottom).toDouble());
      _emit('wander:wall');
      _jumped = true;
      if (_floating) {
        _floating = false;
        _update(() {});
      }
    }
    _lastT = t;
    if (!_floating && t * kAvaWanderCycleSeconds >= kAvaWanderWallSeconds) {
      _floating = true;
      _emit('wander:jump');
      _update(() {});
    }
    _syncFaceCue();
  }

  /// Жонли юз ишораси ([AvaFaceCue]): робот маркази экран марказига нисбатан (−1…1), қиялиги; даврада — сакраш
  /// қисми ва йўналиши, сакрашдан кейинги деворда — қўнгандан бери ўтган вақт.
  void _syncFaceCue() {
    final size = _size;
    if (size == null || size.isEmpty) return;
    final w = _wanderNow() ?? _restStep();
    final c = w.at + const Offset(kAvaBubbleSize / 2, kAvaBubbleSize / 2);
    final where = Offset((c.dx - size.width / 2) / (size.width / 2), (c.dy - size.height / 2) / (size.height / 2));
    final plan = _plan;
    if (_mode != _WanderMode.cycle || plan == null) {
      _faceCue.value = AvaFaceCue(where: where, tilt: w.tilt);
      return;
    }
    final s = _wander.value * kAvaWanderCycleSeconds;
    final jump = avaJumpPhase(s);
    _faceCue.value = AvaFaceCue(
      where: where,
      tilt: w.tilt,
      jump: jump,
      jumpT: jump == null ? 0 : (s - kAvaWanderWallSeconds) / kAvaWanderJumpSeconds,
      jumpDir: plan.rightWall ? -1 : 1,
      sinceLand: jump == null && _jumped ? s : double.infinity,
    );
  }

  /// Қўл силкитиш (эга 2026-12-20: қулоқ эмас — ён томондан кичик қўл ва қўлқоп кафт чиқиб силкитади).
  void _waveHand() {
    if (!_running || _reduceMotion) return;
    _emit('wave');
    _wave.forward(from: 0).then((_) {
      if (mounted) _wave.value = 0;
    });
  }

  /// Четдан чиқиб келгач (эга 2026-12-20, 2-банд): бир марта сакраш (айланишсиз) + қўл силкитиш.
  void _greetEntrance() {
    if (!_running || _reduceMotion || _pose != _Pose.out || _drag != null) return;
    if (!_hop.isAnimating) {
      _hopSpin = false;
      _hop.forward(from: 0).then((_) {
        if (mounted) _hop.value = 0;
      });
    }
    _waveHand();
  }

  /// Юриш тўхтайди: яқин четга, ўша баландликка (хавфсиз оралиқ ичида) ўтади — кўриниб турса силлиқ
  /// ([kAvaWanderSettle]; мўралашга кетаётган бўлса ҳам — мўралаш шу ердан давом этади), акс ҳолда дарҳол.
  void _stopWander() {
    _wanderTimer?.cancel();
    final cur = _wanderNow();
    if (_wander.isAnimating) _wander.stop();
    if (_move.isAnimating) _move.stop();
    if (_wave.isAnimating) _wave.stop();
    _wave.value = 0;
    _plan = null;
    _floating = false;
    _emit('patrol_stop');
    if (cur == null || _size == null) {
      _mode = _WanderMode.off;
      return;
    }
    final band = avaBubbleBand(_size!, _padding);
    final right = cur.at.dx + kAvaBubbleSize / 2 > _size!.width / 2;
    final top = cur.at.dy.clamp(band.top, band.bottom).toDouble();
    final rest = AvaWanderStep(
        AvaWanderKind.float, Offset(right ? _size!.width - _margin - kAvaBubbleSize : _margin, top), 0);
    if (_reduceMotion || !_running || !_shown || _drag != null) {
      _mode = _WanderMode.off;
      _move.value = 0;
    } else {
      _oneOff(_WanderMode.settle, cur, rest, kAvaWanderSettle, () => _mode = _WanderMode.off);
    }
    // Жой — контроллерда (бошқа экранда ва турда ҳам шу жой; гап шу жойнинг ёнида).
    _c.setPatrolDy(_dyFor(top), right: right);
  }

  // ─── Гап ───────────────────────────────────────────────────────────────────

  void _showBalloon(_Balloon b) {
    _balloonTimer?.cancel();
    _update(() => _balloon = b);
    final m = b.message;
    if (m != null) {
      debugPrint('[AvaBubble] message shown kind=${m.kind.name}');
      unawaited(_runShown(m));
    }
    final h = b.hello;
    // Шу очилишдаги биринчи хабар берилди (қайси йўл билан бўлса ҳам) — биринчи хабар таймери керак эмас.
    if (m != null || h != null) {
      _firstPending = false;
      _firstDue = false;
      _firstTimer?.cancel();
      _firstTimer = null;
    }
    if (h != null) debugPrint('[AvaBubble] hello shown key=${avaHelloKey(h.at)} kind=${h.kind.name} news=${h.news > 0}');
    final g = b.guide;
    _emit(g != null
        ? 'guide:${g.logId}'
        : (m != null ? 'balloon:${m.id}' : (h != null ? 'hello:${avaHelloKey(h.at)}' : 'greeting:${b.greetingKey}')));
    // Салом балони (эга 2026-12-20): қўл силкитади.
    if (h != null) _waveHand();
    if (_reduceMotion) {
      _fade.value = 1;
    } else {
      _fade.forward(from: 0);
    }
    if (g != null) {
      // Йўриқнома: таклиф/маслаҳат — ўз вақти; таништирув қадами — тугма босилгунча.
      final d = avaGuideShowFor(g.kind);
      _balloonTimer = d == null ? null : Timer(d, _hideBalloon);
      return;
    }
    // Тугмали салом — ўқиб, танлашга улгуриш учун узоқроқ ([avaHelloShowFor]); имконият хабари — [kAvaTipShow].
    final show = h != null
        ? avaHelloShowFor(h)
        : (m?.kind == AvaBubbleMessageKind.tip ? kAvaTipShow : kAvaBalloonShow);
    _balloonTimer = Timer(show, _hideBalloon);
  }

  /// Хабар кўрсатилди — унинг ўз белгиси ([AvaBubbleMessage.onShown]); хато — фақат логда.
  Future<void> _runShown(AvaBubbleMessage m) async {
    final f = m.onShown;
    if (f == null) return;
    try {
      await f();
    } catch (e) {
      debugPrint('[AvaBubble] MSG_SHOWN_FAILED kind=${m.kind.name}: $e');
    }
  }

  /// Саломдаги [Кўриш]: туман янгиликлари (дайжест экрани, янгиликлар бўлимига айлантирилган).
  Future<void> _onHelloNews() async {
    _interaction();
    _hideBalloon(animate: false);
    final nav = widget.navigator();
    if (nav == null) return;
    _emit('hello_news');
    try {
      await (widget.openNews ?? (n) => openAvaDigestScreen(n.context, scrollToNews: true))(nav);
    } catch (e) {
      debugPrint('[AvaBubble] HELLO_NEWS_FAILED: $e');
    }
  }

  /// Саломдаги [Нима истайсиз?] (эга 2026-12-23): балон ёпилади, робот варағи (робот босилгандек).
  void _onHelloWhat() {
    _interaction();
    _emit('hello_what');
    _hideBalloon(animate: false);
    unawaited(_open());
  }

  /// Кунинг биринчи саломидаги белги (эга 2026-12-23): балон ёпилади, ёрдамчи тўлиқ экрани шу контекстда.
  Future<void> _onHelloMode(RobotMode mode) async {
    _interaction();
    _emit('hello_mode:${mode.name}');
    _hideBalloon(animate: false);
    final nav = widget.navigator();
    if (nav == null) return;
    try {
      await (widget.openHelper ??
          (n, m) => n.push<void>(MaterialPageRoute<void>(builder: (_) => AvaHelperScreen(mode: m))))(nav, mode);
    } catch (e) {
      debugPrint('[AvaBubble] HELLO_MODE_FAILED: $e');
    }
  }

  /// Саломдаги [Кейин] ва [×] (эга 2026-12-23): фақат ёпади ([how] — `later` / `close`, журнал учун).
  void _onHelloDismiss(String how) {
    if (_balloon?.hello == null) return;
    _interaction();
    _emit('hello_$how');
    _hideBalloon(animate: false);
  }

  /// [requeue] — кўрсатилиши узилди (яширилди, фон, айлантириш): хабар навбат бошига қайтади.
  void _hideBalloon({bool requeue = false, bool animate = true}) {
    _balloonTimer?.cancel();
    final b = _balloon;
    if (b == null) return;
    final m = b.message;
    if (requeue && m != null && !AvaBubbleSession.acted(m.id)) _queue.insert(0, m);
    final g = b.guide;
    void done() {
      if (!mounted || !identical(_balloon, b)) return;
      // Эга 2026-12-26 («ҳар 6 сонияда 1 та хабар»): бош экранда гап ЎЗИ тугаган ва навбатда хабар бор — навбатдаги
      // сакраш [kAvaNextGap] дан кейин (одатдаги 7 с даврни кутмайди). Босилган/узилган гапда — аввалгидек.
      // [_nextSoon] балон олинишидан ОЛДИН ўрнатилади — шу қисқа оралиқда юриш қайта бошланмасин.
      final next = !requeue && animate && _running && _pose == _Pose.out && _c.patrolHere && _hasNextMessage;
      if (next) _nextSoon = true;
      _update(() => _balloon = null);
      // Узилган йўриқнома (айлантириш, фон) — навбат бошига (частота қайта ҳисобланмайди).
      if (g != null) _guide.dismissed(g, requeue: requeue);
      _emit('balloon_end');
      if (_cycleDeferred || next) _scheduleCycle(kAvaNextGap);
      // Кутаётган йўриқнома (масалан, таништирувнинг кейинги қадами) — дарҳол; узилганда эса кейинги бўш пайтда.
      if (!requeue) _tryGuide();
    }

    if (!animate || _reduceMotion || !_running) {
      _fade.value = 0;
      done();
    } else {
      _fade.reverse().then((_) => done());
    }
  }

  Future<void> _onBalloonTap() async {
    final b = _balloon;
    if (b == null) return;
    _interaction();
    _hideBalloon(animate: false);
    final m = b.message;
    if (m == null) {
      // Салом — «Нима ёрдам керак?»: мини-варақа.
      await _open();
      return;
    }
    AvaBubbleSession.markActed(m.id);
    _queue.removeWhere((x) => x.id == m.id);
    unawaited(_runActed(m));
    final nav = widget.navigator();
    if (nav == null) return;
    debugPrint('[AvaBubble] message action kind=${m.kind.name} target=${m.target.name}');
    _emit('action:${m.id}');
    final run = widget.onMessage ?? (n, msg, og) => avaRunBubbleMessage(n, msg, openGroup: og);
    try {
      await run(nav, m, _c.openerFor(AvaBubbleModules.supermarket));
    } catch (e) {
      debugPrint('[AvaBubble] MSG_ACTION_FAILED kind=${m.kind.name}: $e');
    }
  }

  /// Хабар босилди — унинг ўз иши ([AvaBubbleMessage.onActed], масалан кутиш рўйхатидан олиб ташлаш); амал (экран
  /// очиш) дан мустақил, навигатор бўлмаса ҳам. Хато — фақат логда.
  Future<void> _runActed(AvaBubbleMessage m) async {
    final f = m.onActed;
    if (f == null) return;
    try {
      await f();
    } catch (e) {
      debugPrint('[AvaBubble] MSG_ACTED_FAILED kind=${m.kind.name}: $e');
    }
  }

  // ─── Босиш, суриш, меню ────────────────────────────────────────────────────

  void _onTap() {
    if (_pose == _Pose.peek) {
      _comeOut(greet: true);
      return;
    }
    _interaction();
    _hideBalloon(animate: false);
    unawaited(_open());
  }

  Future<void> _open() async {
    final nav = widget.navigator();
    if (nav == null) return;
    // Ҳолат ҲОЗИР олинади (варақа очилгач юқори route — варақа).
    final target = _c.target;
    final AvaBubbleAssistantOpen open = widget.open ?? openAvaBubbleAssistant;
    await open(
      nav,
      module: target.module,
      scoped: target.scoped,
      subject: target.subject,
      openGroup: target.openGroup,
    );
  }

  Future<void> _menu() async {
    final nav = widget.navigator();
    final ctx = nav?.overlay?.context;
    if (ctx == null) return;
    _interaction();
    final r = await showModalBottomSheet<String>(
      context: ctx,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(key: const ValueKey('ava_bubble_menu'), mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            key: const ValueKey('ava_bubble_hide_today'),
            leading: const Icon(Icons.visibility_off_outlined),
            title: Text(c.tr('ava_bubble_hide_today')),
            onTap: () => Navigator.pop(c, 'today'),
          ),
          ListTile(
            key: const ValueKey('ava_bubble_turn_off'),
            leading: const Icon(Icons.block),
            title: Text(c.tr('ava_bubble_turn_off')),
            subtitle: Text(c.tr('ava_bubble_off_note')),
            onTap: () => Navigator.pop(c, 'off'),
          ),
        ]),
      ),
    );
    debugPrint('[AvaBubble] menu=${r ?? 'closed'}');
    if (r == 'today') {
      await _c.hideForToday();
    } else if (r == 'off') {
      await _c.setOff(true);
    }
  }

  void _panStart(Offset robotTopLeft) {
    // Юриш тўхтайди; қўйиб юборилгач — қўйилган жойидан ([_panEnd] жойни сақлайди).
    _wanderTimer?.cancel();
    if (_wander.isAnimating) _wander.stop();
    if (_move.isAnimating) _move.stop();
    _mode = _WanderMode.off;
    _plan = null;
    _floating = false;
    _interaction();
    _cycle?.cancel();
    _returnTimer?.cancel();
    _hideBalloon(requeue: true, animate: false);
    if (_hop.isAnimating) _hop.stop();
    _hop.value = 0;
    _peek.stop();
    _peek.value = 0;
    _stopLaugh();
    _snapTimer?.cancel();
    _update(() {
      _pose = _Pose.out;
      _snapping = false;
      _drag = robotTopLeft;
    });
  }

  void _panEnd(Size size, ({double top, double bottom}) band) {
    final d = _drag;
    if (d == null) return;
    final toRight = d.dx + kAvaBubbleSize / 2 > size.width / 2;
    final span = band.bottom - band.top;
    final dy = span <= 0 ? 1.0 : ((d.dy - band.top) / span).clamp(0.0, 1.0);
    _update(() {
      _drag = null;
      _snapping = true;
    });
    _snapTimer = Timer(kAvaSnapDuration + const Duration(milliseconds: 20), () => _update(() => _snapping = false));
    debugPrint('[AvaBubble] moved side=${toRight ? 'r' : 'l'} dy=${dy.toStringAsFixed(2)}');
    unawaited(_c.savePosition(right: toRight, dy: dy));
    _interaction();
  }

  // ─── Чизиш ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    // Кўриниш доим контроллердан (хабарсиз ўзгарган ҳолат ҳам — масалан, кун алмашди); ҳолат фарқ қилса, вақт
    // ҳисоби ва гап кадрдан кейин мослаштирилади.
    final show = _c.visible && !_keyboard;
    if (show != _shown) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onController();
      });
    }
    return NotificationListener<ScrollNotification>(
      // Фойдаланувчи экранни айлантирса — дарҳол мўралашга (мазмунни ёпмайди); тўхтагач ўзи қайтади ([_onScroll]).
      onNotification: (n) {
        _onScroll(n);
        return false;
      },
      child: Stack(children: [
        Positioned.fill(child: widget.child),
        if (show)
          ..._bubble(context)
        else if (_balloon?.guide != null && !_keyboard)
          _guideCorner(context, _balloon!.guide!),
      ]),
    );
  }

  /// Кун вақтига кўра кўриниш (эга 2026-12-20; намунадаги `setLook`): тонг — орқада ёруғ нур, кеч — бир оз хира,
  /// тун — хирароқ (кўзлар — роботда); байрам — қалпоқ; кичик белги (Material иконкаси: қуёш/ой/уйқу) — тепа-ўнг бурчакда, бошни ёпмайди.
  /// Ҳаммаси статик (кадр йўқ), босилмайди.
  Widget _looks(AvaRobotLook look, bool holiday, Widget robot) {
    const s = kAvaBubbleSize;
    final dim = switch (look) {
      AvaRobotLook.evening => const Color(0x221A2340),
      AvaRobotLook.night => const Color(0x381A2340),
      _ => null,
    };
    final badge = avaRobotLookBadge(look);
    const hat = s * 0.26;
    return Stack(key: ValueKey('ava_bubble_look_${look.name}'), clipBehavior: Clip.none, children: [
      if (look == AvaRobotLook.morning)
        const Positioned(
          key: ValueKey('ava_bubble_glow'),
          left: -s * 0.15,
          top: -s * 0.1,
          width: s * 1.3,
          height: s * 1.3,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [Color(0x80FFD65A), Color(0x00FFD65A)]),
              ),
            ),
          ),
        ),
      Positioned.fill(
        child: dim == null ? robot : ColorFiltered(colorFilter: ColorFilter.mode(dim, BlendMode.srcATop), child: robot),
      ),
      if (holiday)
        // Бошнинг тепа-чап томонида, қия — антенналарни (янгилик белгисини) ёпмайди.
        Positioned(
          key: const ValueKey('ava_bubble_hat'),
          left: s * 0.30 - hat / 2,
          top: s * 0.25 - hat * 1.1,
          child: IgnorePointer(
            child: Transform.rotate(
              angle: -0.6,
              alignment: Alignment.bottomCenter,
              child: const AvaRobotPartyHat(size: hat),
            ),
          ),
        ),
      if (badge != null)
        Positioned(
          key: const ValueKey('ava_bubble_look_badge'),
          right: -2,
          top: -2,
          child: IgnorePointer(child: Icon(badge.icon, size: 14, color: badge.color)),
        ),
    ]);
  }

  List<Widget> _bubble(BuildContext context) {
    final mq = MediaQuery.of(context);
    final size = mq.size;
    _size = size;
    _padding = mq.padding;
    final band = avaBubbleBand(size, mq.padding);
    final right = _c.onRight;
    final rest = avaBubbleRestRect(size, mq.padding, right: right, dy: _c.dy);
    final outLeft = rest.left;
    final outTop = rest.top;
    // Юриш ҳолати ўзгарган (биринчи чизиш, экран ўлчами) — кадрдан кейин (бош экран ҳам жойлашиб бўлгач).
    if (_patrolMoving != _wanderActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncPatrol());
    }
    final peekLeft =
        right ? size.width - kAvaPeekVisible * kAvaBubbleSize : -(1 - kAvaPeekVisible) * kAvaBubbleSize;
    final b = _balloon;
    // Гап роботнинг ички томонида, ёнида (мўралаётганда гап йўқ — эга 2026-12-14). Баландлиги — роботникидек.
    return [
      AnimatedBuilder(
        animation: Listenable.merge([_hop, _peek, _wave]),
        builder: (context, _) {
          final p = _peek.value;
          // Эркин юриш (эга 2026-12-20): сақланган жой устига силжиш ва қиялик — қатлам ташқарисидаги Transform'да
          // (пастда); бу ерда фақат суриш бошланган пайтдаги жой учун.
          Offset shiftNow() {
            final w = _drag == null ? _wanderNow() : null;
            return w == null ? Offset.zero : w.at - Offset(outLeft, outTop);
          }

          final drag = _drag;
          final left = drag?.dx ?? lerpDouble(outLeft, peekLeft, p)!;
          final top = drag?.dy ?? outTop;
          final h = _hop.value;
          final lift = h == 0 ? 0.0 : -kAvaHopHeight * math.sin(math.pi * h);
          final spin = _hopSpin && h > 0 ? 2 * math.pi * Curves.easeInOut.transform(h) : 0.0;
          final tilt = (right ? -1 : 1) * kAvaPeekTilt * p;
          final peeking = _pose == _Pose.peek;
          final hands = peeking ? ((p - 0.6) / 0.4).clamp(0.0, 1.0) : 0.0;
          // Тебраниш (эга 2026-12-14, #3): ташқарида тинч турганда; сакраш/айланиш, суриш, ёпишиш, мўралаш (ва ундан
          // чиқиш), кулги пайтида — йўқ. Фон/яширин/тикер ўчиқ — роботнинг тикери тўхтайди ([AvaRobot.animate]).
          final sway = !_reduceMotion &&
              !peeking &&
              p == 0 &&
              drag == null &&
              !_snapping &&
              !_hop.isAnimating &&
              !_laugh.isAnimating;
          // Экран чети қутича ичида (қўллар шу ерда четни ушлайди).
          final boxLeft = left - _pad;
          final edgeX = right ? size.width - boxLeft : -boxLeft;
          final mood = _happy ? AvaRobotMood.happy : AvaRobotMood.idle;
          final now = _now();
          final look = avaRobotLookAt(now);
          final holiday = _holidayNow(now);
          final wave = _wave.value;
          Widget robot = AvaRobot(
            // Айланиш белгиси қўшилиб-олинганда ҳам робот ҳолати (тикер, тебраниш амплитудаси) сақланади — тебраниш
            // сакраш бошида сакраб эмас, силлиқ тўхтайди.
            key: _robotKey,
            size: kAvaBubbleSize,
            mood: mood,
            animate: widget.animateRobot && _running,
            // Бош — шар (эга 2026-12-17): айланиш виджетни қисмайди (силуэт доира), робот ўзи чизади — юз шар сиртида
            // сурилади, ортга ўтганда йўқолади (кўзгудагидек тескари чизилмайди), қулоқлар шар атрофида айланади.
            yaw: spin,
            sway: sway,
            laugh: _laugh,
            motion: _motion,
            // Дубулға ортидаги соя ўрнига — ер сояси (пастда).
            dropShadow: false,
            // Кун вақти (эга 2026-12-20): тунда кўзлар уйқусираган; туман янгилиги бўлса — антенна учи қизил милтиллайди.
            sleepy: look == AvaRobotLook.night,
            alert: _news > 0,
            // Жонли юз (эга 2026-12-20): қараш, мижжа, кўз қисиш, табассум/кулги, сакрашда завқ — роботнинг ўз тикерида.
            lively: true,
            faceCue: _faceCue,
          );
          if (spin != 0) {
            // Айланиш пайти белгиси (тестлар ва кузатув учун); ўлчам ва жой ўзгармайди.
            robot = KeyedSubtree(key: const ValueKey('ava_bubble_spin'), child: robot);
          }
          final bubble = Semantics(
            button: true,
            label: context.tr('ava_bubble_title'),
            child: GestureDetector(
              key: ValueKey(peeking ? 'ava_bubble_peek' : 'ava_bubble_open'),
              behavior: HitTestBehavior.opaque,
              onTap: _onTap,
              onLongPress: () => unawaited(_menu()),
              // Патрулда — роботнинг ҳозир кўринаётган жойидан.
              onPanStart: (_) => _panStart(Offset(left, top) + shiftNow()),
              onPanUpdate: (d) => _update(() => _drag = (_drag ?? Offset(left, top)) + d.delta),
              onPanEnd: (_) => _panEnd(size, band),
              onPanCancel: () => _panEnd(size, band),
              child: Stack(clipBehavior: Clip.none, children: [
                Positioned(
                  left: _pad,
                  top: _pad,
                  child: SizedBox.square(
                    key: const ValueKey('ava_bubble_robot'),
                    dimension: kAvaBubbleSize,
                    child: Transform.rotate(
                      key: const ValueKey('ava_bubble_tilt'),
                      angle: tilt,
                      child: _looks(look, holiday, robot),
                    ),
                  ),
                ),
                if (wave > 0 && wave < 1)
                  // Қўл силкитиш (эга 2026-12-20: қулоқдан чиқмайди, билак йўқ): роботнинг ички томонида, танадан бироз
                  // нарида сузиб турган қўлқоп кафт пайдо бўлади (катталашиб), 3 марта силкитади ва йўқолади.
                  Positioned(
                    key: const ValueKey('ava_bubble_wave'),
                    // Бошнинг тепа-ички бурчаги ёнида (гап балони роботнинг ёнида, тепасидан бошланади — ёпмайди).
                    left: right ? _pad - 4 : _pad + kAvaBubbleSize + 4 - _waveW,
                    top: _pad - _waveW * 0.35,
                    child: IgnorePointer(
                      child: Transform.rotate(
                        alignment: Alignment.bottomCenter,
                        angle: (right ? -1 : 1) * (0.2 + 0.4 * math.sin(wave * 6 * math.pi)),
                        child: Transform.scale(
                          alignment: Alignment.bottomCenter,
                          scale: math.min(1.0, math.min(wave, 1 - wave) * 6),
                          child: AvaRobotWaveHand(width: _waveW, mirror: !right),
                        ),
                      ),
                    ),
                  ),
                if (hands > 0) ...[
                  // Қўллар бошнинг тепаси ва пастида (юзни ёпмайди): чет ёнида бош ≈ ±25 px (72 px да; ўлчам билан
                  // бирга катталашади).
                  for (final (key, y) in [
                    ('ava_bubble_hand_top', _pad + kAvaBubbleSize / 2 - 26 * _k - _hand),
                    ('ava_bubble_hand_bottom', _pad + kAvaBubbleSize / 2 + 24 * _k),
                  ])
                    Positioned(
                      key: ValueKey(key),
                      left: right ? edgeX - _hand + 5 : edgeX - 5,
                      top: y,
                      child: Opacity(opacity: hands, child: AvaRobotHand(fromRight: right, size: _hand)),
                    ),
                ],
              ]),
            ),
          );
          // Ер сояси (эга 2026-12-14: «сузиб юргандек»): сакраш, айланиш ва қияликдан ташқарида — ерда қолади, робот
          // кўтарилганда кичраяди ва очаради; мўралаганда (ва мўралашга ўтиш/қайтишда) — сўнади. Ўз қатламида.
          final shadow = Positioned.fromRect(
            rect: AvaRobotGroundShadow.rectFor(kAvaBubbleSize).shift(const Offset(_pad, _pad)),
            child: AvaRobotGroundShadow(
              key: const ValueKey('ava_bubble_shadow'),
              robotSize: kAvaBubbleSize,
              motion: _motion,
              mood: mood,
              laugh: _laugh,
              elevation: -lift,
              // Четда қия/тескари турганда — соя сўнади.
              fade: _shadowHidden ? 0 : 1 - p,
            ),
          );
          // Пуфакча ўз қатламида (аудит P1): сакраш — Transform (жой ва ўлчам ўзгармайди → overlay қайта жойланмайди
          // ва қайта чизилмайди). Қатлам тепада сакраш баландлигича катта (сакраганда ҳам ҳамма жойи босилади); бўш
          // жойи босилмайди — остидаги экранга ўтади. Ер сояси қатлам остидан бироз чиқади (кесилмайди, босилмайди).
          return AnimatedPositioned(
            key: const ValueKey('ava_bubble'),
            duration: _snapping ? kAvaSnapDuration : Duration.zero,
            curve: Curves.easeOutCubic,
            left: boxLeft,
            top: top - _pad - kAvaHopHeight,
            width: _box,
            height: _box + kAvaHopHeight,
            // Эркин юриш (эга 2026-12-20): қатлам ташқарисидаги силжиш ва қиялик (робот маркази атрофида) — ҳар кадрда
            // фақат шу иккита Transform қайта қурилади (қатлам ичи [child] сифатида сақланади, қайта чизилмайди).
            child: AnimatedBuilder(
              animation: Listenable.merge([_wander, _move]),
              child: RepaintBoundary(
                key: const ValueKey('ava_bubble_layer'),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: SizedBox.square(
                    dimension: _box,
                    child: Stack(clipBehavior: Clip.none, children: [
                      shadow,
                      Positioned.fill(child: Transform.translate(offset: Offset(0, lift), child: bubble)),
                    ]),
                  ),
                ),
              ),
              builder: (context, layer) {
                final w = _drag == null ? _wanderNow() : null;
                final shift = w == null ? Offset.zero : w.at - Offset(outLeft, outTop);
                // Тепа чегарада ярим яширинган (эга 2026-12-20): юриш пайтида хавфсиз оралиқ тепасидан юқориси
                // чизилмайди (тепа 120 px ва қидирув майдончаси ҳеч қачон ёпилмайди). Дарахт ўзгармасин — кесиш
                // фақат ўчириб-ёқилади.
                final plan = _plan;
                final laneTop = plan?.walls.laneTop ?? (_size == null ? 0.0 : _lane().top);
                // Деворда кафтлар (эга 2026-12-20): девор чизиғида (экран чети) маҳкам — экранда қимирламайди, бири
                // ушлаганда иккинчиси янги жойга ўтади; итарилиш ва қўнишда ҳам; учишда — йўқ. Қияликсиз.
                final grip = plan != null && _mode == _WanderMode.cycle && w != null
                    ? avaClimbHandsAt(plan, _wander.value * kAvaWanderCycleSeconds)
                    : null;
                // Девор (экран чети) робот квадратининг маҳаллий x ида.
                final wallLocalX = grip == null || w == null ? 0.0 : (grip.rightWall ? size.width : 0.0) - w.at.dx;
                return Transform.translate(
                  key: const ValueKey('ava_bubble_patrol'),
                  offset: shift,
                  child: ClipRect(
                    key: const ValueKey('ava_bubble_safe_clip'),
                    clipBehavior: w == null ? Clip.none : Clip.hardEdge,
                    clipper: _AvaTopClip(laneTop - (outTop - _pad - kAvaHopHeight) - shift.dy),
                    child: Stack(clipBehavior: Clip.none, children: [
                      Transform.rotate(
                        key: const ValueKey('ava_bubble_wander_tilt'),
                        angle: w?.tilt ?? 0,
                        alignment: const Alignment(0, kAvaHopHeight / (_box + kAvaHopHeight)),
                        child: layer,
                      ),
                      if (grip != null)
                        for (final (key, base, rel) in [
                          ('ava_bubble_grip_a', -kAvaBubbleSize * 0.38, grip.a),
                          ('ava_bubble_grip_b', kAvaBubbleSize * 0.38, grip.b),
                        ])
                          Positioned(
                            key: ValueKey(key),
                            // Кафт ярми девор (экран чети) устида — ушлаб турибди; бошнинг тепа ва пастида (юзни ёпмайди).
                            left: _pad + wallLocalX - _gripW / 2,
                            top: kAvaHopHeight + _pad + kAvaBubbleSize / 2 + base + rel - _gripW * 0.575,
                            child: IgnorePointer(
                              child: AvaRobotWaveHand(width: _gripW, mirror: !grip.rightWall),
                            ),
                          ),
                    ]),
                  ),
                );
              },
            ),
          );
        },
      ),
      if (b != null && _drag == null)
        Builder(builder: (context) {
          final g = b.guide;
          if (g != null) {
            // Йўриқнома (G1): узун матн — робот экраннинг пастки ярмида бўлса юқорига ўсади; баландлиги экранга сиғади
            // (ортиғи карточка ичида айланади).
            final rest = _restTop();
            final up = rest + kAvaBubbleSize / 2 > size.height / 2;
            final maxH = up
                ? rest + kAvaBubbleSize - mq.padding.top - 8
                : size.height - (rest + 6) - mq.padding.bottom - 8;
            return Positioned(
              key: const ValueKey('ava_bubble_balloon_slot'),
              top: up ? null : rest + 6,
              bottom: up ? size.height - (rest + kAvaBubbleSize) : null,
              left: right ? null : outLeft + kAvaBubbleSize + 6,
              right: right ? size.width - outLeft + 6 : null,
              child: FadeTransition(
                opacity: _fade,
                child: _guideBalloon(
                  context,
                  g,
                  tailOnRight: right,
                  tailAtBottom: up,
                  maxWidth: math.min(
                    kAvaBalloonMaxWidth,
                    (right ? outLeft - 6 : size.width - outLeft - kAvaBubbleSize - 6) - 16 - 7,
                  ),
                  maxHeight: math.max(120.0, maxH),
                ),
              ),
            );
          }
          final hello = b.hello;
          final rest = _restTop();
          final room = (right ? outLeft - 6 : size.width - outLeft - kAvaBubbleSize - 6) - 16 - 7;
          if (hello != null) {
            // Совуқ очилиш саломи — ёруғ балон (эга 2026-12-23): сарлавҳа + 2-қатор (сон урғули) + [Кўриш] [Кейин] ва
            // [×]; янгилик йўқ — 2-қатор «Бугун нима арзон…», тугмасиз; шу куни қайта — битта қатор.
            final t = avaHelloText(context.tr, hello);
            final ask = avaHelloHasActions(hello);
            // Эга 2026-12-23 («ўрта йўл»): шу куни қайта — битта қўшимча кичик [Нима истайсиз?] (робот варағи); кунинг
            // биринчи саломи — матн остида 5 та робот амали белгиси (бир қатор).
            final what = avaHelloHasWhat(hello);
            final whatButton = AvaBalloonButton(
              key: const ValueKey('ava_hello_what'),
              label: context.tr('robot_hello_what'),
              onTap: _onHelloWhat,
            );
            // Баланд салом: робот экраннинг пастки ярмида бўлса — гап роботнинг пастки четига тенглашиб юқорига ўсади
            // (пастки меню ва экран четидан чиқиб кетмайди, катта шрифтда ҳам).
            // Эга 2026-12-23: қисқа ибора ҳам энди тугмали (баландроқ) — бошқа шакллар каби юқорига ўсади.
            final up = rest + kAvaBubbleSize / 2 > size.height / 2;
            return Positioned(
              key: const ValueKey('ava_bubble_balloon_slot'),
              top: up ? null : rest + 6,
              bottom: up ? size.height - (rest + kAvaBubbleSize) : null,
              left: right ? null : outLeft + kAvaBubbleSize + 6,
              right: right ? size.width - outLeft + 6 : null,
              child: FadeTransition(
                opacity: _fade,
                child: AvaBubbleBalloon(
                  text: t.title,
                  body: t.line2.isEmpty ? null : t.line2,
                  bodyEmphasis: t.emphasis.isEmpty ? null : t.emphasis,
                  footer: avaHelloHasModes(hello) ? _HelloModes(onMode: (m) => unawaited(_onHelloMode(m))) : null,
                  buttons: [
                    if (ask)
                      AvaBalloonButton(
                        key: const ValueKey('ava_hello_view'),
                        label: context.tr('ava_hello_view'),
                        primary: true,
                        onTap: () => unawaited(_onHelloNews()),
                      ),
                    if (what) whatButton,
                    if (ask)
                      AvaBalloonButton(
                        key: const ValueKey('ava_hello_later'),
                        label: context.tr('ava_hello_later'),
                        onTap: () => _onHelloDismiss('later'),
                      ),
                  ],
                  onClose: ask ? () => _onHelloDismiss('close') : null,
                  closeLabel: context.tr('guide_close'),
                  tailAtBottom: up,
                  maxLines: 3,
                  onTap: () => unawaited(_onBalloonTap()),
                  tailOnRight: right,
                  maxWidth: math.min(kAvaBalloonMaxWidth, room),
                ),
              ),
            );
          }
          final tip = b.message;
          if (tip != null && tip.kind == AvaBubbleMessageKind.tip) {
            // Имконият хабари (эга рўйхати 2026-12-26 — матнлар узун: тор экранда 4 қаторга сиғмай кесиларди). Матн
            // ТЎЛИҚ кўринади; жой — хавфсиз оралиқ ичида ([_TipBalloonLayout]): робот экраннинг пастки ярмида бўлса гап
            // юқорига ўсади (салом ва йўриқнома каби), шу томонга сиғмаса сурилади — экрандан чиқмайди, кесилмайди.
            final safeTop = mq.padding.top + 8;
            final safeBottom = mq.padding.bottom + 8;
            final up = rest + kAvaBubbleSize / 2 > size.height / 2;
            return Positioned(
              key: const ValueKey('ava_bubble_balloon_slot'),
              top: safeTop,
              bottom: safeBottom,
              left: right ? 0 : outLeft + kAvaBubbleSize + 6,
              right: right ? size.width - outLeft + 6 : 0,
              child: CustomSingleChildLayout(
                delegate: _TipBalloonLayout(robotTop: rest - safeTop, up: up, alignRight: right),
                child: FadeTransition(
                  opacity: _fade,
                  child: AvaBubbleBalloon(
                    text: tip.text(context),
                    maxLines: kAvaTipMaxLines,
                    // Хавфсиз оралиқдан ҳам баланд бўлса (жуда катта шрифт) — ортиғи карточка ичида айланади.
                    maxHeight: math.max(0.0, size.height - safeTop - safeBottom),
                    action: context.tr('ava_msg_view'),
                    onTap: () => unawaited(_onBalloonTap()),
                    tailOnRight: right,
                    tailAtBottom: up,
                    maxWidth: math.min(kAvaBalloonMaxWidth, room),
                  ),
                ),
              ),
            );
          }
          return Positioned(
            key: const ValueKey('ava_bubble_balloon_slot'),
            // Патрулда гап пайтида робот жойида туради — гап ўша жойда.
            top: rest + 6,
            left: right ? null : outLeft + kAvaBubbleSize + 6,
            right: right ? size.width - outLeft + 6 : null,
            child: FadeTransition(
              opacity: _fade,
              child: AvaBubbleBalloon(
                text: b.message?.text(context) ?? context.tr(b.greetingKey!),
                action: b.message != null ? context.tr('ava_msg_view') : null,
                onTap: () => unawaited(_onBalloonTap()),
                tailOnRight: right,
                maxWidth: math.min(kAvaBalloonMaxWidth, room),
              ),
            ),
          );
        }),
    ];
  }
}

/// Имконият хабари балони жойи (эга 2026-12-26). Слот — экраннинг хавфсиз оралиғи, робот ёнида. Одатда гап робот
/// ёнида: пастга — робот тепасидан 6 px пастда; юқорига ([up]) — пастки чети робот пасти билан тенг. Шу томонга
/// сиғмаса — оралиқ ичида сурилади (экрандан чиқмайди). [robotTop] — робот тепа чети, слот координатасида.
class _TipBalloonLayout extends SingleChildLayoutDelegate {
  const _TipBalloonLayout({required this.robotTop, required this.up, required this.alignRight});

  final double robotTop;
  final bool up;

  /// Робот ўнгда — гап слотнинг ўнг четига (роботга) тақалади.
  final bool alignRight;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final want = up ? robotTop + kAvaBubbleSize - childSize.height : robotTop + 6;
    final maxTop = math.max(0.0, size.height - childSize.height);
    return Offset(alignRight ? size.width - childSize.width : 0.0, want.clamp(0.0, maxTop).toDouble());
  }

  @override
  bool shouldRelayout(_TipBalloonLayout oldDelegate) =>
      oldDelegate.robotTop != robotTop || oldDelegate.up != up || oldDelegate.alignRight != alignRight;
}

/// Кунинг биринчи саломидаги робот амаллари (эга 2026-12-23, «ўрта йўл»): бир қаторда 5 белги — сотиш, олиш, эълон,
/// хизмат, «Менга иш керак»; остида жуда қисқа ном. Ҳар бири ~40 px босиш майдони, экран ўқувчисига тўлиқ ном
/// ([kRobotModeLabelKeys]). Катта шрифтда ном кичраяди (бир қатор, тошмайди) — балон баландлашмайди.
class _HelloModes extends StatelessWidget {
  const _HelloModes({required this.onMode});

  final ValueChanged<RobotMode> onMode;

  static const _short = <RobotMode, String>{
    RobotMode.sell: 'robot_short_sell',
    RobotMode.buy: 'robot_short_buy',
    RobotMode.announce: 'robot_short_announce',
    RobotMode.service: 'robot_short_service',
    RobotMode.job: 'robot_short_job',
  };

  @override
  Widget build(BuildContext context) {
    return Row(
      key: const ValueKey('ava_hello_modes'),
      children: [
        for (final m in RobotMode.values)
          Expanded(
            child: Semantics(
              container: true,
              button: true,
              label: context.tr(kRobotModeLabelKeys[m]!),
              excludeSemantics: true,
              child: GestureDetector(
                key: ValueKey('ava_hello_mode_${m.name}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => onMode(m),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 40),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF7E8),
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xFFFFC56B), width: 1.2),
                      ),
                      child: Icon(kRobotModeIcons[m], size: 19, color: const Color(0xFFC2541E)),
                    ),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        context.tr(_short[m]!),
                        maxLines: 1,
                        style: const TextStyle(fontSize: 10.5, color: Color(0xFF5F5E5A), fontWeight: FontWeight.w600),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
      ],
    );
  }
}