import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../floating/ava_bubble_overlay.dart' show avaBubbleBand, kAvaBubbleBottomBand, kAvaBubbleSize;
import '../floating/ava_robot.dart';
import 'ava_tour_model.dart';

/// Тур кўриниши (эга дизайни 2026-12-15, прототип `ava_ai_7kun.html`):
/// * саломлашишда робот пуфакча жойидан экран марказига (тепа чегарадан пастда) сузиб келади, экран хиралашади,
///   кейин карточка робот остидан очилади; якунда ҳам шундай (карточка йиғилади → робот марказга → карточка очилади);
/// * қадамда (v3, эга 2026-12-17: «Робот кўрсатилган жойга сузиб борсин ва тушунтириш ойнаси роботнинг остидан
///   очилсин … робот ойнага тўлиқ жойлашиб турса»): карточка робот остига йиғилади → робот ҲАҚИҚИЙ элемент
///   ёнидаги лангарга сузиб боради ([avaTourLayout] `robot` — карточка очиладиган томонда, элементни ёпмайди) →
///   карточка «гилам» каби очилади (v4, эга 2026-12-18: тепа чети бўйлаб нур, кейин пастга ёйилиш —
///   [avaTourCardUnroll]) ва робот унинг тепа қаторида тўлиқ ичида туради (робот карточка устида чизилади). Қолган
///   экран хиралашади, элемент #FFA500 нур билан ёритилади, керак бўлса экран ўзи
///   сурилади ([AvaTourConfig.scrollTo]); карточка элементни ЁПМАЙДИ (пастида ёки тепасида, пастки менюга
///   тушмайди), «i / N  [Ўтказиб юбориш] [амал] [Кейинги]  ×»; фойдаланувчи босмагунча кутади;
/// * ⑦ қадамда (робот — ёритиладиган элементнинг ўзи; эга 2026-12-18) хиралаштириш УМУМАН ЙЎҚ — қатлам тўлиқ
///   шаффоф, ҳалқа ва доира йўқ, саҳифа одатдагидек; робот ўз жойида, карточка роботсиз;
/// * «ҳаракатни камайтириш» ёқиқ — сузиш ва очилиш йўқ, ҳаммаси дарҳол;
/// * робот чегаралари пуфакча билан бир хил ([avaBubbleBand]: тепа 120 px ва пастки 150 px га кирмайди);
/// * робот ўчиқ (`ai_bubble` ёпиқ / ўчирилган) — роботсиз, фақат карточка ([AvaTourConfig.robot]).
/// Тур шаффоф route'да — остидаги бош экран кўриниб туради, пуфакча эса яширинади (`isOverlayRoute`).

/// Элемент атрофидаги бўшлиқ ва ёритиш радиуси (прототип: 6 px, 16 px).
const kAvaTourHolePad = 6.0;
const kAvaTourHoleRadius = 16.0;

/// Хиралаштириш (прототип `--ph-dim`: rgba(12,14,18,.58)).
const kAvaTourDim = Color(0x940C0E12);

/// Ёритиш нури — бренд #FFA500.
const kAvaTourGlow = AvaLight.brand;

/// Робот сузиши (прототип: .6 с, cubic-bezier(.3,.8,.3,1); эга 2026-12-17: ~500–600 мс).
const kAvaTourMove = Duration(milliseconds: 600);
const kAvaTourCurve = Cubic(0.3, 0.8, 0.3, 1);

/// Карточка очилиши — «гилам» (v4, эга 2026-12-18 тасдиқлаган «2-вариант» макети): робот лангарга етгач аввал карточканинг
/// ТЕПА чети бўйлаб (робот боши баландлигида) чапдан ўнгга ингичка нур ўтади ([kAvaTourBeam], ease-out), кейин карточка
/// шу чизиқдан пастга гиламдек ёйилади ([kAvaTourUnroll], ease-out; мазмун тепадан пастга очилади, нур сўнади).
/// Йиғилиш — тескариси (карточка чизиққа ўралади, нур ўнгдан чапга роботга қисқаради), бироз тезроқ.
const kAvaTourBeam = Duration(milliseconds: 300);
const kAvaTourUnroll = Duration(milliseconds: 500);
const kAvaTourCardOpen = Duration(milliseconds: 800);
const kAvaTourCardClose = Duration(milliseconds: 520);

/// Нур қалинлиги (2–3 px, оқ, атрофида #FFA500 юмшоқ нур).
const kAvaTourBeamHeight = 2.5;

/// Очилиш вақтининг нурга тегишли улуши (қолгани — ёйилиш).
final double kAvaTourBeamShare = kAvaTourBeam.inMicroseconds / kAvaTourCardOpen.inMicroseconds;

/// Карточка учун камида шунча жой қолсин (элемент жуда баланд бўлса — ёритиш шунгача қисқаради).
const kAvaTourCardMinSpace = 300.0;

/// Карточканинг экран ён четларидан оралиғи.
const kAvaTourCardSide = 12.0;

/// Қадамда робот карточка ИЧИДА — сарлавҳа қаторининг чап бошида, карточка тепа-чап бурчагидан шунча ичкарида
/// (2026-12-17 веб текшируви: робот ёритилган элементни, унинг сарлавҳасини ва «Барча хизматлар» каби ҳаволаларни
/// ёпиб қоларди). Карточка экранни барибир ёпади — робот бошқа ҳеч нарсани ёпмайди.
const kAvaTourRobotInset = Offset(6, 6);

/// Карточка (ва ундаги робот) пастки чегараси: пастки меню — пуфакча билан бир хил [kAvaBubbleBottomBand] (150 px).
/// Элемент шу оралиқда бўлса (＋ тугма) — карточка унинг тепасида.
double avaTourCardBottomLimit(Size size, EdgeInsets padding) => size.height - padding.bottom - kAvaBubbleBottomBand;

/// Карточка ҳеч қачон шу чизиқдан пастга тушмайди (экраннинг хавфсиз пастки чети) — [avaTourCardBottomLimit] дан
/// пастга фақат мазмун у ерга сиғмаганда ўтилади ([AvaTourCardFit]).
double avaTourCardSafeBottom(Size size, EdgeInsets padding) => size.height - padding.bottom - kAvaTourCardSide;

/// Карточкада тугмалар билан бирга матннинг камида шунча қисми кўринсин (≈ 3 қатор; қолгани айланади).
const kAvaTourCardMinBody = 72.0;

/// Карточканинг ўлчанган баландликлари (2026-12-18, эга телефони — катта шрифт: саломлашиш матни ярим қатордан
/// кесилгандек кўринарди, кичик экранда тугмалар карточкадан чиқиб босилмасди):
/// * `natural` — сарлавҳа қатори + бутун матн + тугмалар (карточка тўлиқ очилганда);
/// * `floor` — сарлавҳа қатори + матннинг [kAvaTourCardMinBody] қисми + тугмалар (тугмалар ҳамиша кўринадиган энг кам).
typedef AvaTourCardFit = ({double natural, double floor});

/// [max] [need] га етмаса — [limit] гача (лекин [max] дан кам эмас) катталашади.
double _avaTourGrow(double max, double? need, double limit) =>
    need == null || need <= max ? max : math.max(max, math.min(need, limit));

/// Карточкадаги робот жойи (карточканинг тепа чети [cardTop] бўйича).
Rect avaTourRobotInCard(double cardTop) => Rect.fromLTWH(
    kAvaTourCardSide + kAvaTourRobotInset.dx, cardTop + kAvaTourRobotInset.dy, kAvaBubbleSize, kAvaBubbleSize);

/// Карточканинг очиқлиги [t] (0 — йиғиқ, 1 — тўлиқ очиқ) бўйича «гилам» ҳолати (соф ҳисоб — тест учун):
/// * `beam` — нур узунлиги, карточка кенглигига улуш (чап четдан ўнгга);
/// * `beamOpacity` — нур кўриниши: карточка ёйилгани сари сўнади (`1 − unroll`);
/// * `unroll` — карточканинг очилган баландлиги улуши (тепадан пастга).
/// Биринчи [kAvaTourBeamShare] улушда фақат нур ўтади, қолганида карточка ёйилади (иккаласи ease-out).
/// Йиғилиш — шу йўлнинг тескариси.
({double beam, double beamOpacity, double unroll}) avaTourCardUnroll(double t) {
  final x = t.clamp(0.0, 1.0);
  final s = kAvaTourBeamShare;
  final beam = Curves.easeOutCubic.transform((x / s).clamp(0.0, 1.0));
  final unroll = Curves.easeOutCubic.transform(((x - s) / (1 - s)).clamp(0.0, 1.0));
  return (beam: beam, beamOpacity: 1 - unroll, unroll: unroll);
}

@immutable
class AvaTourConfig {
  const AvaTourConfig({
    required this.steps,
    required this.registered,
    required this.rectOf,
    required this.scrollTo,
    this.firstName = '',
    this.robot = true,
    this.robotRect,
    this.adPrice,
    this.onStep,
  });

  /// Кўринадиган бўлимлар бўйича қадамлар ([buildAvaTourSteps]).
  final List<AvaTourStepSpec> steps;

  /// Рўйхатдан ўтганми (саломлашиш исм билан; амал тугмалари).
  final bool registered;
  final String firstName;

  /// Робот кўрсатиладими (`ai_bubble` ёқиқ ва фойдаланувчи ўчирмаган).
  final bool robot;

  /// Ҳақиқий элементнинг экрандаги жойи; `null` — топилмади (қадам ўтказиб юборилади).
  final Rect? Function(AvaTourStepId id) rectOf;

  /// Элементни кўринадиган жойга суриш (бош экран скролли); сурилиш тугагач қайтади.
  final Future<void> Function(AvaTourStepId id) scrollTo;

  /// Роботнинг тинч ҳолатдаги жойи (⑦ қадам — пуфакча турадиган жой).
  final Rect Function(Size size, EdgeInsets padding)? robotRect;

  /// Тепа банер реклама нархи (тарифдан, форматланган); `null` — рақамсиз матн.
  final Future<String?> Function()? adPrice;

  /// Қадам алмашди (бош экран: ① да ҳамён слайдини ушлаб туриш); `null` — қадам йўқ (саломлашиш/якун/ёпилди).
  final ValueChanged<AvaTourStepId?>? onStep;
}

/// Турни очади. Натижа — қандай тугагани ([AvaTourOutcome]); route ташқаридан ёпилса — `closed`.
Future<AvaTourOutcome> showAvaTour(BuildContext context, AvaTourConfig config) async {
  final r = await Navigator.of(context).push<AvaTourOutcome>(PageRouteBuilder<AvaTourOutcome>(
    opaque: false,
    barrierDismissible: false,
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (_, __, ___) => AvaTourView(config: config),
    transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
  ));
  config.onStep?.call(null);
  return r ?? const AvaTourOutcome(AvaTourEnd.closed);
}

/// Виджетнинг экрандаги жойи (глобал); чизилмаган/ўлчанмаган — `null`.
Rect? avaTourRectOf(BuildContext? context) {
  if (context == null || !context.mounted) return null;
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// [root] остидаги [key] калитли биринчи виджетнинг жойи (мавжуд ValueKey'лар бўйича — карточкалар, «＋» тугмаси;
/// бош экран кодига янги калит қўшилмайди). Фақат build'дан ташқарида чақирилади.
Rect? avaTourRectOfKey(BuildContext? root, Key key) {
  if (root == null || !root.mounted) return null;
  Element? found;
  void visit(Element e) {
    if (found != null) return;
    if (e.widget.key == key) {
      found = e;
      return;
    }
    e.visitChildElements(visit);
  }

  root.visitChildElements(visit);
  return avaTourRectOf(found);
}

/// Бир нечта элементнинг умумий жойи (топилмаганлари ташланади); ҳеч бири йўқ — `null`.
Rect? avaTourUnion(Iterable<Rect?> rects) {
  Rect? out;
  for (final r in rects) {
    if (r == null) continue;
    out = out == null ? r : out.expandToInclude(r);
  }
  return out;
}

/// Роботсиз/роботли жойлашув (соф ҳисоб — тест учун): робот (бўлса), карточка тепаси ёки пасти ва энг катта баландлиги.
typedef AvaTourLayout = ({Rect? robot, double? cardTop, double? cardBottom, double cardMaxHeight});

/// Роботли карточкада сарлавҳа қатори робот баландлигида — карточкага шунча кўпроқ жой керак.
double avaTourCardMinSpace({required bool robot}) => kAvaTourCardMinSpace + (robot ? 44 : 0);

/// Элемент жуда баланд бўлса — ёритиш карточкага жой қоладиган баландликкача қисқаради (тепаси сақланади).
Rect avaTourClipHole(Rect hole, Size size, EdgeInsets padding, {required bool robot}) {
  final maxH = avaTourCardBottomLimit(size, padding) - hole.top - 12 - avaTourCardMinSpace(robot: robot);
  if (hole.height <= maxH || maxH < 72) return hole;
  return Rect.fromLTWH(hole.left, hole.top, hole.width, maxH);
}

/// Жойлашув: [hole] `null` — саломлашиш/савол/якун (робот марказда, карточка остида); [robotAt] — ⑦ қадам (робот
/// ўз жойида, ёритиш унинг атрофида). Карточка ёритилган жойни ЁПМАЙДИ: пастида жой етса (ёки кўпроқ бўлса) —
/// пастида, акс ҳолда тепасида; пастки чегараси — [avaTourCardBottomLimit] (пастки менюни ёпмайди).
/// `robot` — роботнинг ЛАНГАРИ (v3): робот аввал шу жойга сузиб боради, кейин карточка унинг остидан очилади ва
/// робот карточканинг тепа қаторида ([avaTourRobotInCard]) тўлиқ ичида қолади. Лангар карточка очиладиган томонда
/// (одатда элементнинг шундоқ остида; остида жой бўлмаса — тепасида), элементни, унинг сарлавҳасини ва ҳаволаларни
/// ёпмайди; [avaBubbleBand] оралиғидан чиқмайди. Карточка тепада бўлса (пастки чети маълум) лангар карточканинг
/// ўлчанган баландлиги [cardHeight] бўйича; у ҳали ўлчанмаган бўлса — `robot: null` (робот аввалги жойида кутади).
/// [fit] — карточканинг ўлчанган баландликлари (`null` — ҳали ўлчанмаган, аввалги қоида): саломлашиш/савол/якунда
/// (ҳеч нарса ёритилмаган, бутун экран хира) карточка мазмунига қараб [avaTourCardSafeBottom] гача ўсади — матн
/// тўлиқ кўринади; қадамларда пастки меню чегараси сақланади, фақат тугмалар сиғмаса (`floor`) карточка ўсади (керак
/// бўлса тепага сурилади) — тугмалар ҳеч қачон карточкадан чиқиб қолмайди. Бунда ҳам сиғмаган матн карточка ичида
/// айланади.
AvaTourLayout avaTourLayout({
  required Size size,
  required EdgeInsets padding,
  required Rect? hole,
  required bool robot,
  Rect? robotAt,
  double? cardHeight,
  AvaTourCardFit? fit,
}) {
  const r = kAvaBubbleSize;
  final band = avaBubbleBand(size, padding);
  final topLimit = padding.top + 8;
  final bottomLimit = avaTourCardBottomLimit(size, padding);
  final safeBottom = avaTourCardSafeBottom(size, padding);
  double clampRobot(double top) => top.clamp(band.top, band.bottom);

  if (robotAt != null) {
    final h = robotAt.inflate(kAvaTourHolePad);
    final above = h.top - 10 - topLimit;
    final below = bottomLimit - h.bottom - 10;
    if (above >= below) {
      return (robot: robotAt, cardTop: null, cardBottom: h.top - 10, cardMaxHeight: math.max(120, above));
    }
    final top = h.bottom + 10;
    return (
      robot: robotAt,
      cardTop: top,
      cardBottom: null,
      cardMaxHeight: _avaTourGrow(math.max(120, below), fit?.floor, safeBottom - top),
    );
  }

  if (hole == null) {
    final robotTop = clampRobot(band.top);
    final rect = robot ? Rect.fromLTWH((size.width - r) / 2, robotTop, r, r) : null;
    final cardTop = robot ? robotTop + r + 8 : math.max(topLimit, band.top);
    return (
      robot: rect,
      cardTop: cardTop,
      cardBottom: null,
      cardMaxHeight: _avaTourGrow(math.max(120, bottomLimit - cardTop), fit?.natural, safeBottom - cardTop),
    );
  }

  // Роботли карточка тепа 120 px оралиғига кирмайди (робот унинг ичида).
  final minTop = robot ? math.max(topLimit, band.top - kAvaTourRobotInset.dy) : topLimit;
  // Жой жуда кам бўлса ҳам карточка камида шунча (камдан-кам: кичик экран, катта шрифт).
  final minCard = robot ? 160.0 : 140.0;
  final belowTop = math.max(hole.bottom + 12, minTop);
  final spaceBelow = bottomLimit - belowTop;
  final spaceAbove = hole.top - 12 - minTop;
  final placeBelow = spaceBelow >= avaTourCardMinSpace(robot: robot) || spaceBelow >= spaceAbove;
  final need = fit?.floor;
  if (placeBelow) {
    var cardTop = math.min(belowTop, bottomLimit - minCard);
    var maxH = _avaTourGrow(bottomLimit - cardTop, need, safeBottom - cardTop);
    if (need != null && need > maxH) {
      // Экран жуда паст / шрифт жуда катта: тугмалар кўринсин — карточка тепага сурилади (камдан-кам; элементнинг
      // пастки қисмини ёпиши мумкин).
      cardTop = math.max(minTop, safeBottom - need);
      maxH = safeBottom - cardTop;
    }
    return (
      robot: robot ? avaTourRobotInCard(cardTop) : null,
      cardTop: cardTop,
      cardBottom: null,
      cardMaxHeight: maxH,
    );
  }
  var cardBottom = math.max(hole.top - 12, minTop + minCard);
  if (need != null && need > cardBottom - minTop) {
    // Тепада ҳам жой кам (элемент экрандан баланд, паст экран): тугмалар кўринсин — карточка пастга ўсади.
    cardBottom = math.max(cardBottom, math.min(minTop + need, safeBottom));
  }
  final maxH = cardBottom - minTop;
  final h = cardHeight == null ? null : math.min(cardHeight, maxH);
  return (
    robot: robot && h != null ? avaTourRobotInCard(cardBottom - h) : null,
    cardTop: null,
    cardBottom: cardBottom,
    cardMaxHeight: maxH,
  );
}

enum _Phase { greet, persona, step, finish }

class AvaTourView extends StatefulWidget {
  const AvaTourView({super.key, required this.config});

  final AvaTourConfig config;

  static const cardKey = ValueKey('ava_tour_card');

  /// Карточканинг ёйилиш қатлами ([AvaTourUnroll], улуш — [avaTourCardUnroll] `unroll`).
  static const cardRevealKey = ValueKey('ava_tour_card_reveal');

  /// Карточка тепа четидаги нур ([AvaTourBeam]).
  static const beamKey = ValueKey('ava_tour_beam');
  static const robotKey = ValueKey('ava_tour_robot');
  static const robotSlotKey = ValueKey('ava_tour_robot_slot');
  static const scrimKey = ValueKey('ava_tour_scrim');
  static const startKey = ValueKey('ava_tour_start');
  static const laterKey = ValueKey('ava_tour_later');
  static const registerKey = ValueKey('ava_tour_register');
  static const personaSkipKey = ValueKey('ava_tour_persona_skip');
  static const nextKey = ValueKey('ava_tour_next');
  static const skipKey = ValueKey('ava_tour_skip');
  static const closeKey = ValueKey('ava_tour_close');
  static const ctaKey = ValueKey('ava_tour_cta');
  static const counterKey = ValueKey('ava_tour_counter');
  static const beginKey = ValueKey('ava_tour_begin');

  /// Карточка матни (жой етмаса айланади) ва унинг давоми бор томонидаги сўниш қатламлари.
  static const bodyKey = ValueKey('ava_tour_body');
  static const fadeTopKey = ValueKey('ava_tour_fade_top');
  static const fadeBottomKey = ValueKey('ava_tour_fade_bottom');
  static Key personaKey(AvaTourPersona p) => ValueKey('ava_tour_persona_${p.name}');

  @override
  State<AvaTourView> createState() => _AvaTourViewState();
}

class _AvaTourViewState extends State<AvaTourView> with TickerProviderStateMixin {
  AvaTourConfig get _cfg => widget.config;
  List<AvaTourStepSpec> get _steps => _cfg.steps;

  _Phase _phase = _Phase.greet;
  int _i = 0;
  AvaTourPersona? _persona;

  /// Ёритилган элемент (глобал); `null` — йўқ (саломлашиш, савол, якун ёки элемент ҳали ўлчанмаган).
  Rect? _target;

  /// Ўтиш кетмоқда (карточка йиғилиши → сурилиш/ўлчаш → робот сузиши → карточка очилиши) — карточка босилмайди.
  bool _moving = true;
  int _gen = 0;
  String? _adPrice;
  bool _ended = false;

  /// Охирги чизилган ёритиш ва хиралик — кейинги қадам элементи ўлчангунча шу ерда кутади. [_clear] — ⑦ қадам
  /// (эга 2026-12-18): хира қатлам тўлиқ шаффоф, ҳалқа йўқ.
  Rect? _lastHole;
  bool _clear = false;

  /// Карточканинг очиқлиги: 0 — йиғиқ (кўринмайди), 1 — тўлиқ очиқ ([avaTourCardUnroll]: нур → ёйилиш).
  /// Очилиши [kAvaTourCardOpen], йиғилиши [kAvaTourCardClose]; «ҳаракатни камайтириш»да — дарҳол.
  late final AnimationController _reveal =
      AnimationController(vsync: this, duration: kAvaTourCardOpen, reverseDuration: kAvaTourCardClose);

  /// Робот сузиши [_from] → [_to] ([kAvaTourMove], [kAvaTourCurve]).
  late final AnimationController _float = AnimationController(vsync: this, duration: kAvaTourMove, value: 1);
  Rect? _from;
  Rect? _to;

  /// Робот лангарга етиб келди — энди жорий жойлашув лангарида туради (кеч қайта ўлчанса ҳам ортидан юради).
  bool _settled = false;

  /// Охирги чизилган робот жойи — кейинги сузиш шу ердан бошланади.
  Rect? _shownRobot;

  /// Расмлар кеч юкланиб жой силжиса — бир марта қайта ўлчаш (ёпилганда бекор қилинади).
  Timer? _remeasure;

  /// Карточканинг ўлчанган баландлиги — карточка элемент тепасида бўлса (пастки чети маълум) робот лангари шундан.
  /// Қадам алмашганда тозаланади.
  double? _cardHeight;

  void _onCardSize(Size s) {
    if (!mounted || (_cardHeight != null && (_cardHeight! - s.height).abs() < 0.5)) return;
    setState(() => _cardHeight = s.height);
  }

  /// Карточка қисмларининг табиий баландликлари ([_CardPart]) — қайси ҳолат карточкасига тегишли ([_partsTag]);
  /// ҳолат алмашганда янгидан ўлчанади ([_fit]).
  String? _partsTag;
  final Map<_CardPart, double> _parts = {};

  /// Жорий ҳолат карточкасининг калити (AnimatedSwitcher ва ўлчовлар учун бир хил).
  String get _cardTag => '${_phase.name}_$_i';

  void _onPart(String tag, _CardPart part, Size s) {
    if (!mounted || tag != _cardTag) return;
    final old = _partsTag == tag ? _parts[part] : null;
    if (old != null && (old - s.height).abs() < 0.5) return;
    setState(() {
      if (_partsTag != tag) {
        _partsTag = tag;
        _parts.clear();
      }
      _parts[part] = s.height;
    });
  }

  /// Жорий карточканинг ўлчанган баландликлари; ҳали ўлчанмаган — `null`.
  AvaTourCardFit? get _fit {
    if (_partsTag != _cardTag) return null;
    final body = _parts[_CardPart.body];
    final footer = _parts[_CardPart.footer];
    final header = _phase == _Phase.step ? _parts[_CardPart.header] : 0.0;
    if (body == null || footer == null || header == null) return null;
    return (natural: header + body + footer, floor: header + math.min(body, kAvaTourCardMinBody) + footer);
  }

  @override
  void initState() {
    super.initState();
    // Биринчи кадрда робот пуфакча турган жойида — кейин саломлашиш жойига сузиб келади, карточка остидан очилади.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_arrive(++_gen));
    });
    final load = _cfg.adPrice;
    if (load != null) {
      unawaited(load().then((v) {
        if (mounted && v != null) setState(() => _adPrice = v);
      }, onError: (Object e) => debugPrint('[AvaTour] AD_PRICE_FAILED: $e')));
    }
  }

  @override
  void dispose() {
    _gen++;
    _remeasure?.cancel();
    _reveal.dispose();
    _float.dispose();
    super.dispose();
  }

  void _end(AvaTourEnd end, {AvaTourStepId? step}) {
    if (_ended) return;
    _ended = true;
    debugPrint('[AvaTour] end=${end.name} step=${step?.name ?? (_phase == _Phase.step ? _steps[_i].id.name : '-')}');
    Navigator.of(context).pop(AvaTourOutcome(end, step: step, persona: _persona));
  }

  void _pickPersona(AvaTourPersona p) {
    _persona = p;
    unawaited(_goStep(0));
  }

  bool get _reduce => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  bool _live(int gen) => mounted && gen == _gen;

  /// Анимация охиригача кутилади; виджет ёпилса (тикер бекор) — `false`.
  Future<bool> _run(TickerFuture f) async {
    try {
      await f.orCancel;
      return true;
    } on TickerCanceled {
      return false;
    }
  }

  /// Карточка робот остига йиғилади.
  Future<void> _closeCard() async {
    if (_reduce) {
      _reveal.value = 0;
      return;
    }
    await _run(_reveal.reverse());
  }

  /// Карточка робот остидан очилади.
  Future<void> _openCard() async {
    if (_reduce) {
      _reveal.value = 1;
      return;
    }
    await _run(_reveal.forward());
  }

  /// Робот ҳозир турган жойида қотади (кейинги қадам ўлчангунча жойлашув ўзгарса ҳам қимирламайди).
  void _pin() {
    final r = _shownRobot;
    if (r == null) return;
    _from = r;
    _to = r;
    _settled = false;
    _float.value = 1;
  }

  /// Робот [to] га сузиб боради (ҳаракатни камайтириш ёқиқ — дарҳол).
  Future<void> _floatTo(Rect to) async {
    final from = _shownRobot ?? to;
    setState(() {
      _from = from;
      _to = to;
      _settled = false;
    });
    if (_reduce || from == to) {
      _float.value = 1;
      return;
    }
    await _run(_float.forward(from: 0));
  }

  /// Жорий ҳолат лангари ([avaTourLayout] `robot`); карточка элемент тепасида бўлса — у ўлчангунча бир неча кадр
  /// кутади. `null` — робот йўқ, ўлчанмади ёки ўтиш эскирди.
  Future<Rect?> _anchor(int gen) async {
    if (!_cfg.robot) return null;
    for (var k = 0; k < 6; k++) {
      if (!mounted || gen != _gen) return null;
      final r = _geometry(MediaQuery.of(context)).layout.robot;
      if (r != null) return r;
      await WidgetsBinding.instance.endOfFrame;
    }
    debugPrint('[AvaTour] ANCHOR_UNMEASURED');
    return null;
  }

  /// Карточка қисмлари ўлчангунча кутади (одатда битта кадр) — жойлашув ва лангар карточканинг ҳақиқий
  /// баландлиги бўйича бўлсин ([AvaTourCardFit]). Ўлчанмаса ҳам (6 кадр) — аввалги қоида билан давом этади.
  Future<void> _awaitFit(int gen) async {
    for (var k = 0; k < 6 && _live(gen) && _fit == null; k++) {
      await WidgetsBinding.instance.endOfFrame;
    }
    if (_live(gen) && _fit == null) debugPrint('[AvaTour] CARD_UNMEASURED $_cardTag');
  }

  /// Ўтиш охири: робот лангарга сузиб боради → карточка унинг остидан очилади → тугмалар ёқилади.
  /// `false` — ўтиш эскирди ёки тур ёпилди.
  Future<bool> _arrive(int gen) async {
    await _awaitFit(gen);
    if (!_live(gen)) return false;
    final to = await _anchor(gen);
    if (!_live(gen)) return false;
    if (to != null) await _floatTo(to);
    if (!_live(gen)) return false;
    setState(() => _settled = true);
    await _openCard();
    if (!_live(gen)) return false;
    setState(() => _moving = false);
    return true;
  }

  /// Янги ҳолатга ўтиш боши: карточка робот остига йиғилади, робот шу жойида қотади. `false` — эскирди.
  Future<bool> _leave(int gen) async {
    _remeasure?.cancel();
    setState(() => _moving = true);
    await _closeCard();
    if (!_live(gen)) return false;
    setState(_pin);
    return true;
  }

  Future<void> _goStep(int i) async {
    if (i >= _steps.length) {
      await _finish();
      return;
    }
    final gen = ++_gen;
    final s = _steps[i];
    if (!await _leave(gen)) return;
    setState(() {
      _phase = _Phase.step;
      _i = i;
      _target = null;
      _cardHeight = null;
    });
    _cfg.onStep?.call(s.id);
    if (s.id != AvaTourStepId.robot) {
      try {
        await _cfg.scrollTo(s.id);
      } catch (e) {
        debugPrint('[AvaTour] SCROLL_FAILED ${s.id.name}: $e');
      }
    }
    await WidgetsBinding.instance.endOfFrame;
    if (!_live(gen)) return;
    final rect = _measure(s.id);
    if (rect == null) {
      // Элемент топилмади (масалан, кечикиб яширилди) — кейинги қадам.
      debugPrint('[AvaTour] TARGET_NOT_FOUND ${s.id.name}');
      unawaited(_goStep(i + 1));
      return;
    }
    // Ёритиш янги элементга ўтади (робот сузиши билан бир вақтда); карточка йиғиқ ҳолда жойлашиб ўлчанади.
    setState(() => _target = rect);
    if (!await _arrive(gen)) return;
    _remeasure = Timer(const Duration(milliseconds: 350), () {
      if (!_live(gen)) return;
      final again = _measure(s.id);
      if (again != null && again != _target) setState(() => _target = again);
    });
  }

  Rect? _measure(AvaTourStepId id) {
    if (id == AvaTourStepId.robot) {
      final f = _cfg.robotRect;
      if (f == null) return null;
      final mq = MediaQuery.of(context);
      return f(mq.size, mq.padding);
    }
    return _cfg.rectOf(id);
  }

  Future<void> _finish() async {
    final gen = ++_gen;
    _cfg.onStep?.call(null);
    if (!await _leave(gen)) return;
    setState(() {
      _phase = _Phase.finish;
      _target = null;
      _cardHeight = null;
    });
    await _arrive(gen);
  }

  void _next() {
    if (_moving) return;
    if (_i >= _steps.length - 1) {
      unawaited(_finish());
    } else {
      unawaited(_goStep(_i + 1));
    }
  }

  /// Жорий ҳолат учун ёритиш ва жойлашув (build ва ўтиш кетма-кетлиги бир хил ҳисоблайди).
  ({Rect? hole, AvaTourLayout layout, bool robotStep}) _geometry(MediaQueryData mq) {
    final step = _phase == _Phase.step ? _steps[_i] : null;
    final robotStep = step?.id == AvaTourStepId.robot;
    final t = _target;
    final hole = step == null || t == null
        ? null
        : robotStep
            ? t.inflate(kAvaTourHolePad)
            : avaTourClipHole(t.inflate(kAvaTourHolePad), mq.size, mq.padding, robot: _cfg.robot);
    final layout = avaTourLayout(
      size: mq.size,
      padding: mq.padding,
      hole: robotStep ? null : hole,
      robot: _cfg.robot,
      robotAt: robotStep ? t : null,
      cardHeight: _cardHeight,
      // Карточка ҳали ўлчанмаган (янги ҳолатнинг биринчи кадри; карточка ўша пайтда йиғиқ ёки кўриниши алмашмоқда) —
      // энг катта жой берилади: ўлчаш кадрида ҳам тугмалар сиқилиб тошмайди. Лангар ўлчангандан кейин олинади
      // ([_awaitFit]).
      fit: _fit ?? const (natural: double.infinity, floor: double.infinity),
    );
    return (hole: hole, layout: layout, robotStep: robotStep);
  }

  /// Робот жойи: биринчи кадр — пуфакча жойи [rest] (у ердан сузиб келади); сузиш пайтида [_from] → [_to];
  /// етиб келгач — жорий лангар (карточка тепада ва ҳали ўлчанмаган бўлса — охирги жойи).
  Rect? _robotRect(AvaTourLayout layout, Rect? rest) {
    final to = _to;
    if (to == null) return rest ?? layout.robot;
    if (_settled) return layout.robot ?? to;
    return Rect.lerp(_from ?? to, to, kAvaTourCurve.transform(_float.value));
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final size = mq.size;
    final reduce = mq.disableAnimations;
    final g = _geometry(mq);
    final layout = g.layout;
    final step = _phase == _Phase.step ? _steps[_i] : null;
    // Қадам элементи ҳали ўлчанмаган (сурилиш/ўлчаш) — ёритиш аввалги жойида кутади, карточка йўқ.
    final pending = step != null && _target == null;
    if (!pending) {
      _lastHole = g.hole;
      // ⑦ (робот — элементнинг ўзи, эга 2026-12-18): хиралаштириш йўқ — қатлам шаффоф, ҳалқа йўқ.
      _clear = g.robotStep;
    }
    final hole = _lastHole;
    final centre = Rect.fromCenter(center: size.center(Offset.zero), width: 0, height: 0);
    final rest = _to == null && _cfg.robot ? _cfg.robotRect?.call(size, mq.padding) : null;

    return PopScope(
      canPop: false,
      // «Орқага»: саломлашишда — «Кейинроқ», қолган ҳолатда — ёпиш.
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _end(_phase == _Phase.greet ? AvaTourEnd.later : AvaTourEnd.closed);
      },
      child: Material(
        type: MaterialType.transparency,
        child: Stack(children: [
          // Хиралаштириш + ёритиш; ҳамма босишни ушлайди (остидаги экран босилмайди).
          Positioned.fill(
            child: GestureDetector(
              key: AvaTourView.scrimKey,
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: TweenAnimationBuilder<double>(
                // ⑦ — хира қатлам силлиқ йўқолади (ва кейинги ҳолатда қайтади).
                tween: Tween(end: _clear ? 0.0 : 1.0),
                duration: reduce ? Duration.zero : const Duration(milliseconds: 450),
                curve: Curves.easeInOutCubic,
                builder: (context, dim, _) => TweenAnimationBuilder<Rect?>(
                  tween: RectTween(end: hole ?? centre),
                  duration: reduce ? Duration.zero : const Duration(milliseconds: 450),
                  curve: Curves.easeInOutCubic,
                  builder: (context, rect, _) => CustomPaint(
                    painter: AvaTourScrimPainter(hole: rect, dim: dim),
                    size: Size.infinite,
                  ),
                ),
              ),
            ),
          ),
          if (!pending)
            Positioned(
              left: kAvaTourCardSide,
              right: kAvaTourCardSide,
              top: layout.cardTop,
              bottom: layout.cardBottom == null ? null : size.height - layout.cardBottom!,
              child: IgnorePointer(
                ignoring: _moving,
                child: AnimatedBuilder(
                  animation: _reveal,
                  // Гилам: карточка тепа четидан пастга ёйилади ([AvaTourUnroll]); тепа чети бўйлаб нур ([AvaTourBeam]).
                  // Карточка ҳамиша тўлиқ ўлчамда жойлашади (кесиш — фақат чизишда): тепада турган карточка жойи ва
                  // робот лангари ўзгармайди.
                  builder: (context, child) {
                    final v = avaTourCardUnroll(_reveal.value);
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        AvaTourUnroll(key: AvaTourView.cardRevealKey, fraction: v.unroll, child: child!),
                        Positioned(
                          left: 0,
                          right: 0,
                          top: -kAvaTourBeamHeight / 2,
                          height: kAvaTourBeamHeight,
                          child: AvaTourBeam(key: AvaTourView.beamKey, fraction: v.beam, opacity: v.beamOpacity),
                        ),
                      ],
                    );
                  },
                  child: _SizeReporter(
                    onSize: _onCardSize,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: layout.cardMaxHeight),
                      child: AnimatedSwitcher(
                        // Матн фақат очиқ карточкада алмашса (салом → савол) силлиқ; йиғиқ ҳолда — дарҳол (ўлчам тоза).
                        duration: reduce || _reveal.value < 1 ? Duration.zero : const Duration(milliseconds: 200),
                        child: KeyedSubtree(
                          key: ValueKey(_cardTag),
                          child: _card(context, step),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          // Робот карточкадан (ва нурдан) кейин чизилади — қадамда карточка ичидаги ўрнида (сарлавҳа ёнида) кўринади,
          // ⑦ да ўз жойида.
          if (_cfg.robot)
            AnimatedBuilder(
              animation: _float,
              builder: (context, child) {
                final r = _robotRect(layout, rest);
                _shownRobot = r;
                return Positioned(
                  left: r?.left ?? 0,
                  top: r?.top ?? 0,
                  width: kAvaBubbleSize,
                  height: kAvaBubbleSize,
                  child: Opacity(opacity: r == null ? 0 : 1, child: child),
                );
              },
              child: IgnorePointer(
                child: AvaRobot(
                  key: AvaTourView.robotKey,
                  size: kAvaBubbleSize,
                  mood: _phase == _Phase.greet || _phase == _Phase.finish ? AvaRobotMood.happy : AvaRobotMood.idle,
                  animate: !reduce,
                  sway: !reduce,
                ),
              ),
            ),
        ]),
      ),
    );
  }

  // ─── Карточка ──────────────────────────────────────────────────────────────

  /// Карточка: қадамда — сарлавҳа қатори (робот ўрни, сарлавҳа, «×»; айланмайди), матн (жой етмаса — ўзи айланади,
  /// айлантириш чизиғи ва сўниш билан — [_AvaTourScrollBody]) ва остида доим кўринадиган тугмалар қатори. Учала
  /// қисмнинг табиий баландлиги ўлчанади ([_onPart] → [AvaTourCardFit]) — карточка мазмунига қараб жойлашади.
  Widget _card(BuildContext context, AvaTourStepSpec? step) {
    final c = context.ava;
    final tag = _cardTag;
    (Widget?, Widget, Widget) plain((Widget, Widget) b) => (null, b.$1, b.$2);
    final (header, content, footer) = switch (_phase) {
      _Phase.greet => plain(_greet(context)),
      _Phase.persona => plain(_personaQ(context)),
      _Phase.step => _stepBody(context, step!),
      _Phase.finish => plain(_finishBody(context)),
    };
    Widget part(_CardPart p, Widget child) => _SizeReporter(onSize: (s) => _onPart(tag, p, s), child: child);
    return Container(
      key: AvaTourView.cardKey,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 30, offset: Offset(0, 10))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (header != null) part(_CardPart.header, header),
              Flexible(
                child: _AvaTourScrollBody(
                  child: part(
                    _CardPart.body,
                    Padding(padding: EdgeInsets.fromLTRB(14, header == null ? 14 : 4, 14, 0), child: content),
                  ),
                ),
              ),
              part(_CardPart.footer, Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 14), child: footer)),
            ],
          ),
        ),
      ),
    );
  }

  TextStyle _h(BuildContext context) =>
      TextStyle(fontSize: 15, fontWeight: FontWeight.w700, height: 1.3, color: context.ava.ink);
  TextStyle _p(BuildContext context) => TextStyle(fontSize: 13.5, height: 1.5, color: context.ava.ink);
  TextStyle _sub(BuildContext context) => TextStyle(fontSize: 13, height: 1.5, color: context.ava.ink2);

  Widget _btn(String label, VoidCallback? onTap, {Key? key, bool primary = false}) {
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
    const pad = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
    const text = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700);
    if (primary) {
      return FilledButton(
        key: key,
        onPressed: onTap,
        style: FilledButton.styleFrom(
          // Асосий тугма — мавзу тугмаси (эга 2026-12-13: `c.button`; қўлда тўқ сариқ эмас — app_colors_usage_test).
          backgroundColor: context.ava.button,
          foregroundColor: context.ava.brandInk,
          padding: pad,
          minimumSize: const Size(44, 40),
          shape: shape,
          textStyle: text,
        ),
        child: Text(label),
      );
    }
    return OutlinedButton(
      key: key,
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: context.ava.ink,
        side: BorderSide(color: context.ava.line),
        padding: pad,
        minimumSize: const Size(44, 40),
        shape: shape,
        textStyle: text,
      ),
      child: Text(label),
    );
  }

  (Widget, Widget) _greet(BuildContext context) {
    final reg = _cfg.registered;
    final name = _cfg.firstName.trim();
    final title = reg && name.isNotEmpty
        ? context.tr('tour_greet_title_reg').replaceAll('{name}', name)
        : context.tr('tour_greet_title_guest');
    return (
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: _h(context)),
          const SizedBox(height: 8),
          Text(context.tr(reg ? 'tour_greet_reg_p1' : 'tour_greet_guest_p1'), style: _p(context)),
          const SizedBox(height: 8),
          Text(context.tr(reg ? 'tour_greet_reg_p2' : 'tour_greet_guest_p2'), style: _p(context)),
          const SizedBox(height: 8),
          Text(context.tr(reg ? 'tour_greet_reg_sub' : 'tour_greet_guest_sub'), style: _sub(context)),
        ],
      ),
      Wrap(spacing: 6, runSpacing: 6, children: [
        _btn(context.tr('tour_btn_start'), () => setState(() => _phase = _Phase.persona),
            key: AvaTourView.startKey, primary: true),
        if (!reg) _btn(context.tr('tour_btn_register'), () => _end(AvaTourEnd.register), key: AvaTourView.registerKey),
        _btn(context.tr('tour_btn_later'), () => _end(AvaTourEnd.later), key: AvaTourView.laterKey),
      ]),
    );
  }

  (Widget, Widget) _personaQ(BuildContext context) {
    return (
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.tr('tour_persona_title'), style: _h(context)),
          const SizedBox(height: 8),
          Text(context.tr('tour_persona_body'), style: _p(context)),
        ],
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final p in AvaTourPersona.values)
              _btn(context.tr(kAvaTourPersonaLabelKeys[p]!), () => _pickPersona(p), key: AvaTourView.personaKey(p)),
          ]),
          const SizedBox(height: 4),
          TextButton(
            key: AvaTourView.personaSkipKey,
            onPressed: () => _pickPersona(AvaTourPersona.all),
            style: TextButton.styleFrom(foregroundColor: AvaLight.brandText, padding: EdgeInsets.zero),
            child: Text(context.tr('skip')),
          ),
        ],
      ),
    );
  }

  (Widget, Widget, Widget) _stepBody(BuildContext context, AvaTourStepSpec s) {
    final n = _steps.length;
    final mine = avaTourMineKey(_persona, s.id);
    final sub = s.id == AvaTourStepId.wallet && _adPrice != null
        ? context.tr(kAvaTourWalletSubPriceKey).replaceAll('{price}', _adPrice!)
        : context.tr(s.subKey);
    final last = _i >= n - 1;
    final ctaRegister = avaTourCtaIsRegister(s, registered: _cfg.registered);
    final cta = s.ctaKey;
    final enabled = !_moving;
    // Робот шу ўринга келади ([avaTourRobotInCard]); ⑦ қадамда робот ўз жойида — ўрин йўқ.
    final slot = _cfg.robot && s.id != AvaTourStepId.robot;
    final header = Padding(
      padding: slot
          ? EdgeInsets.fromLTRB(kAvaTourRobotInset.dx, kAvaTourRobotInset.dy, 4, 0)
          : const EdgeInsets.fromLTRB(14, 4, 4, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (slot) ...[
            const SizedBox(key: AvaTourView.robotSlotKey, width: kAvaBubbleSize, height: kAvaBubbleSize),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: slot ? kAvaBubbleSize : 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: EdgeInsets.only(top: slot ? 0 : 10),
                  child: Text(context.tr(s.titleKey), style: _h(context)),
                ),
              ),
            ),
          ),
          IconButton(
            key: AvaTourView.closeKey,
            tooltip: context.tr('close'),
            icon: Icon(Icons.close_rounded, color: context.ava.ink2),
            onPressed: () => _end(AvaTourEnd.closed),
          ),
        ],
      ),
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (mine != null) ...[
          const SizedBox(height: 4),
          Container(
            key: const ValueKey('ava_tour_mine'),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            decoration: BoxDecoration(color: AvaLight.brandSoft, borderRadius: BorderRadius.circular(10)),
            child: Text(
              context.tr('tour_mine_prefix').replaceAll('{text}', context.tr(mine)),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AvaLight.brandText),
            ),
          ),
        ],
        const SizedBox(height: 8),
        Text(context.tr(s.bodyKey), style: _p(context)),
        const SizedBox(height: 6),
        Text(sub, key: const ValueKey('ava_tour_sub'), style: _sub(context)),
      ],
    );
    final footer = Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 8,
      spacing: 8,
      children: [
        Text(
          context.tr('tour_counter').replaceAll('{i}', '${_i + 1}').replaceAll('{n}', '$n'),
          key: AvaTourView.counterKey,
          style: TextStyle(fontSize: 13, color: context.ava.ink2, fontFeatures: const [FontFeature.tabularFigures()]),
        ),
        Wrap(spacing: 6, runSpacing: 6, children: [
          _btn(context.tr('skip'), () => _end(AvaTourEnd.skipped), key: AvaTourView.skipKey),
          if (cta != null)
            ctaRegister
                ? _btn(context.tr('tour_btn_register'), enabled ? () => _end(AvaTourEnd.register) : null,
                    key: AvaTourView.ctaKey)
                : _btn(context.tr(cta), enabled ? () => _end(AvaTourEnd.cta, step: s.id) : null,
                    key: AvaTourView.ctaKey),
          _btn(context.tr(last ? 'tour_btn_finish' : 'next'), enabled ? _next : null,
              key: AvaTourView.nextKey, primary: true),
        ]),
      ],
    );
    return (header, text, footer);
  }

  (Widget, Widget) _finishBody(BuildContext context) {
    return (
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.tr('tour_finish_title'), style: _h(context)),
          const SizedBox(height: 8),
          Text(context.tr('tour_finish_body'), style: _p(context)),
          if (_cfg.robot) ...[
            const SizedBox(height: 6),
            Text(context.tr('tour_finish_sub'), style: _sub(context)),
          ],
        ],
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: _btn(context.tr('tour_btn_begin'), () => _end(AvaTourEnd.finished),
            key: AvaTourView.beginKey, primary: true),
      ),
    );
  }
}

/// Хира қатлам йўли: [full] ичи, [hole] дан ташқари (even-odd; [Path.combine] ишлатилмайди — вебда бузуқ).
Path avaTourScrimPath(Rect full, RRect hole) => Path()
  ..fillType = PathFillType.evenOdd
  ..addRect(full)
  ..addRRect(hole);

/// Хиралаштириш ва ёритиш: [hole] атрофи хира, ичи очиқ, чети #FFA500 чизиқ ва ташқи нур. [hole] кенглиги ~0 —
/// бутун экран хира (саломлашиш, савол, якун).
/// [dim] — хиралик улуши (1 — одатдаги, 0 — қатлам тўлиқ шаффоф, ҳеч нарса чизилмайди: ⑦ қадам, эга 2026-12-18 —
/// «хира қатлам, ҳалқа ва доира йўқ»; оралиқ — силлиқ ўтиш).
class AvaTourScrimPainter extends CustomPainter {
  const AvaTourScrimPainter({required this.hole, this.dim = 1});

  final Rect? hole;
  final double dim;

  @override
  void paint(Canvas canvas, Size size) {
    final k = dim.clamp(0.0, 1.0);
    if (k <= 0) return;
    final h = hole;
    final full = Offset.zero & size;
    final shade = Paint()..color = kAvaTourDim.withValues(alpha: kAvaTourDim.a * k);
    if (h == null || h.width < 1 || h.height < 1) {
      canvas.drawRect(full, shade);
      return;
    }
    final rr = RRect.fromRectAndRadius(h, const Radius.circular(kAvaTourHoleRadius));
    // Битта even-odd йўл (экран + тешик): вебда (CanvasKit) [Path.combine] (difference) тешик экран ичида бўлса
    // кесмасди — ёритилган элемент ҳам хира қоларди (2026-12-17 веб текшируви).
    canvas.drawPath(avaTourScrimPath(full, rr), shade);
    // Ташқи нур (прототип: 0 0 22px 8px rgba(255,165,0,.55)) ва 3 px чизиқ.
    canvas.drawRRect(
      rr.inflate(4),
      Paint()
        ..color = kAvaTourGlow.withValues(alpha: 0.55 * k)
        ..maskFilter = const MaskFilter.blur(BlurStyle.outer, 11),
    );
    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = kAvaTourGlow.withValues(alpha: k),
    );
  }

  @override
  bool shouldRepaint(AvaTourScrimPainter old) => old.hole != hole || old.dim != dim;
}

/// Карточканинг «гилам» ёйилиши: [child] ҳамиша тўлиқ ўлчамда жойлашади (ўлчаш ва лангар ўзгармайди), чизишда эса
/// фақат тепадан [fraction] баландлиги кўринади (мазмун тепадан пастга очилади). 0 — ҳеч нарса (сояси ҳам) кўринмайди,
/// 1 — кесиш йўқ (тўлиқ соя билан).
class AvaTourUnroll extends StatelessWidget {
  const AvaTourUnroll({super.key, required this.fraction, required this.child});

  final double fraction;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      fraction >= 1 ? child : ClipRect(clipper: _AvaTourUnrollClipper(fraction), child: child);
}

class _AvaTourUnrollClipper extends CustomClipper<Rect> {
  const _AvaTourUnrollClipper(this.fraction);

  final double fraction;

  /// Ён ва тепа соя учун захира (карточка сояси blur 30) — фақат ёйилиш бошлангач.
  static const _shadow = 40.0;

  @override
  Rect getClip(Size size) {
    final f = fraction.clamp(0.0, 1.0);
    if (f <= 0) return Rect.fromLTWH(0, 0, size.width, 0);
    return Rect.fromLTRB(-_shadow, -_shadow, size.width + _shadow, size.height * f);
  }

  @override
  bool shouldReclip(_AvaTourUnrollClipper old) => old.fraction != fraction;
}

/// Карточка тепа четидаги нур: чап четдан [fraction] узунликда (чапдан ўнгга ўсади, йиғилишда ўнгдан чапга —
/// роботга — қисқаради), оқ чизиқ ва атрофида #FFA500 юмшоқ нур; [opacity] — карточка ёйилгани сари сўнади.
class AvaTourBeam extends StatelessWidget {
  const AvaTourBeam({super.key, required this.fraction, required this.opacity});

  final double fraction;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final f = fraction.clamp(0.0, 1.0);
    final o = opacity.clamp(0.0, 1.0);
    if (f <= 0 || o <= 0) return const SizedBox.shrink();
    return IgnorePointer(
      child: Opacity(
        opacity: o,
        child: Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: f,
            heightFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xFFFFFFFF),
                borderRadius: BorderRadius.circular(kAvaTourBeamHeight),
                boxShadow: [
                  BoxShadow(color: kAvaTourGlow.withValues(alpha: 0.85), blurRadius: 8, spreadRadius: 1.5),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Карточканинг ўлчанадиган қисмлари ([AvaTourCardFit]).
enum _CardPart { header, body, footer }

/// Карточка матни: жой етмаса ўзи айланади — ўнгда доим кўринадиган айлантириш чизиғи ва давоми бор томонда
/// карточка рангига юмшоқ сўниш (2026-12-18, эга телефони — катта шрифт: матн кўриниш чегарасида ярим қатордан
/// кесилгандек турарди, айланиши билинмасди). Матн сиғса — чизиқ ҳам, сўниш ҳам йўқ (одатдаги кўриниш).
class _AvaTourScrollBody extends StatefulWidget {
  const _AvaTourScrollBody({required this.child});

  final Widget child;

  @override
  State<_AvaTourScrollBody> createState() => _AvaTourScrollBodyState();
}

class _AvaTourScrollBodyState extends State<_AvaTourScrollBody> {
  final _ctrl = ScrollController();

  /// Тепада / пастда яширин матн бор.
  bool _before = false;
  bool _after = false;

  /// Сўниш баландлиги (жуда паст ойнада — ойнанинг 30 % идан ошмайди, матн кўриниб турсин).
  static const _fade = 24.0;
  double _fadeH = _fade;

  static double _fadeFor(ScrollMetrics m) => math.min(_fade, m.viewportDimension * 0.3);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollMetrics m, int depth) {
    if (depth != 0) return false;
    final before = m.extentBefore > 0.5;
    final after = m.extentAfter > 0.5;
    if (before == _before && after == _after && (_fadeFor(m) - _fadeH).abs() < 0.5) return false;
    void apply() {
      if (!mounted) return;
      final p = _ctrl.hasClients ? _ctrl.position : m;
      setState(() {
        _before = p.extentBefore > 0.5;
        _after = p.extentAfter > 0.5;
        _fadeH = _fadeFor(p);
      });
    }

    // Layout пайтида келган хабар — кадр охирида (build'ни layout ичида бошламаслик учун).
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => apply());
    } else {
      apply();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final surface = context.ava.surface;
    Widget fade(Key key, bool show, {required bool top}) => IgnorePointer(
          child: AnimatedOpacity(
            key: key,
            opacity: show ? 1 : 0,
            duration: const Duration(milliseconds: 150),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: top ? Alignment.topCenter : Alignment.bottomCenter,
                  end: top ? Alignment.bottomCenter : Alignment.topCenter,
                  colors: [surface, surface.withValues(alpha: 0)],
                ),
              ),
            ),
          ),
        );
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _onScroll(n.metrics, n.depth),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _onScroll(n.metrics, n.depth),
        child: Scrollbar(
          controller: _ctrl,
          thumbVisibility: true,
          child: Stack(
            // Эни карточкадек (матн ва чизиқ ўнг четда), баландлиги — матнча, жой етмаса қолган жойча.
            fit: StackFit.passthrough,
            children: [
              // Вебда/компьютерда ўзи қўшиладиган иккинчи чизиқ бўлмасин (чизиқ — шу Scrollbar).
              ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
                child: SingleChildScrollView(key: AvaTourView.bodyKey, controller: _ctrl, child: widget.child),
              ),
              Positioned(
                  left: 0, right: 0, top: 0, height: _fadeH, child: fade(AvaTourView.fadeTopKey, _before, top: true)),
              Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: _fadeH,
                  child: fade(AvaTourView.fadeBottomKey, _after, top: false)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Болани ўлчайди: ўлчами ўзгарса (биринчи layout ҳам) — кадрдан кейин [onSize] (карточка тепада бўлса робот жойи
/// унинг баландлигидан; AnimatedSwitcher алмашганда ўлчам build'сиз ўзгаради).
class _SizeReporter extends SingleChildRenderObjectWidget {
  const _SizeReporter({required this.onSize, required Widget super.child});

  final ValueChanged<Size> onSize;

  @override
  _RenderSizeReporter createRenderObject(BuildContext context) => _RenderSizeReporter(onSize);

  @override
  void updateRenderObject(BuildContext context, _RenderSizeReporter renderObject) => renderObject.onSize = onSize;
}

class _RenderSizeReporter extends RenderProxyBox {
  _RenderSizeReporter(this.onSize);

  ValueChanged<Size> onSize;
  Size? _last;

  @override
  void performLayout() {
    super.performLayout();
    if (size == _last) return;
    _last = size;
    final s = size;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onSize(s);
    });
  }
}
