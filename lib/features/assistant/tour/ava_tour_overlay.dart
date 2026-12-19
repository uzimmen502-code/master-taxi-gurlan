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
/// * v2 (эга 2026-12-19, намуна `ava_tour_v2.html`): қадамда бир нечта бет — ҳар бетда робот ўша гапга тегишли жойни
///   ёритади (бет алмашганда ҳам юқоридаги кетма-кетлик); карточка: робот ўрни, «② 2 / 7», сарлавҳа, ×; танаси
///   айланади; пастда бет нуқталари, [Ўтказиб юбориш] [‹] [амал — охирги бетда] [Кейинги ›]/[Якун]. Ёритишсиз бетда
///   (⑥ 1–2) — саломлашишдагидек (робот тепада, карточка марказда). Амал ④/⑤ ва якундаги танлов — тур ичидаги танлов
///   варағи. Якун — «Бугун нимадан бошлаймиз?» танлови;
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

/// Карточкадаги робот жойи (карточканинг тепа чети [cardTop] бўйича; [grip] — тепадаги тутқич баландлиги, бўлса).
Rect avaTourRobotInCard(double cardTop, {double grip = 0}) => Rect.fromLTWH(kAvaTourCardSide + kAvaTourRobotInset.dx,
    cardTop + grip + kAvaTourRobotInset.dy, kAvaBubbleSize, kAvaBubbleSize);

// ─── Карточкани катталаштириш (эга 2026-12-19 «маъқул, бошла»; намуна `placeCard` / `wireGrips`) ─────────────────
// Ёритиладиган жойи бор бетда: сарлавҳадаги ⤢ / ⤡ ёки ёритилган жой томонидаги тутқич (тортиш — бармоқ билан
// жонли; қўйиб юборилса яқин ҳолатга ёпишади; тегиш — алмаштиради). Танлов тур охиригача сақланади.

/// Захира: пастки менюни ўлчаб бўлмаганда катта карточка остида меню учун қолдириладиган жой (меню 56 px + «＋»
/// чиқиб турган қисми). Одатда меню ҳақиқий жойидан ўлчанади ([avaTourBigCard] `navTop`) — унинг баландлиги шрифт
/// катталиги ва тизим чизиғи билан ўсади.
const kAvaTourNavBand = 64.0;

/// Катта карточка ва пастки меню орасидаги оралиқ (менюнинг 1 px чизиғи ва катта шрифтда «＋» квадратининг 2 px
/// юқорига чиқиб турган қисми шу ичида).
const kAvaTourNavGap = 8.0;

/// Тутқич (карточканинг ёритилган жой томонидаги чети) баландлиги.
const kAvaTourGripHeight = 18.0;

/// Тортилганда карточка шундан кичраймайди.
const kAvaTourGripMin = 140.0;

/// Қўйиб юборилгач ёпишиш («ҳаракатни камайтириш»да — дарҳол).
const kAvaTourSnap = Duration(milliseconds: 220);

/// Катта карточка: ҳолат қатори остидан пастки меню устигача (тепа ва баландлик, экранда).
/// [navTop] — пастки менюнинг ўлчанган тепа чети (экранда; [avaTourNavTop]); `null` — ўлчаб бўлмади, захира
/// [kAvaTourNavBand].
({double top, double height}) avaTourBigCard(Size size, EdgeInsets padding, {double? navTop}) {
  final top = padding.top + 8;
  final bottom = (navTop ?? size.height - padding.bottom - kAvaTourNavBand) - kAvaTourNavGap;
  return (top: top, height: math.max(kAvaTourGripMin, bottom - top));
}

/// Пастки менюнинг тепа чети — «＋» тугмасининг ўлчанган жойидан ([plus], [AvaTourTarget.plus]; тугма меню қаторининг
/// бутун баландлигини эгаллайди). Ишончсиз ўлчов (йўқ, бўш, экрандан ташқарида, ҳолат қатори остидаги катта карточка
/// учун жой қолмайдиган даражада баланд) — `null` (захира).
double? avaTourNavTop(Rect? plus, Size size, EdgeInsets padding) {
  if (plus == null || plus.isEmpty || !plus.top.isFinite) return null;
  if (plus.top >= size.height || plus.top - kAvaTourNavGap < padding.top + 8 + kAvaTourGripMin) return null;
  return plus.top;
}

/// Тортилган баландлик: тепа тутқич юқорига — катталашади, пастки тутқич пастга — катталашади;
/// [min] (камида [kAvaTourGripMin]; карточкада сарлавҳа ва тугмалар сиғадиган баландлик) … [max] оралиғида.
double avaTourDragHeight(double start, double dy, {required bool topEdge, required double max, double min = 0}) {
  final lo = math.max(kAvaTourGripMin, min);
  return (topEdge ? start - dy : start + dy).clamp(lo, math.max(lo, max)).toDouble();
}

/// Қўйиб юборилганда: баландлик ихчам ва катта ўртасидан катта бўлса — катта (намуна `wireGrips`).
bool avaTourSnapBig({required double height, required double compact, required double big}) =>
    height > (math.min(compact, big) + big) / 2;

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
    this.adTariff,
    this.onTarget,
    this.chipVisible,
    this.sheetItemVisible,
    this.choiceVisible,
    this.startAtFinale = false,
  });

  /// Кўринадиган жойлар бўйича қадамлар ([buildAvaTourSteps]).
  final List<AvaTourStepSpec> steps;

  /// Рўйхатдан ўтганми (саломлашиш исм билан; амал тугмалари).
  final bool registered;
  final String firstName;

  /// Робот кўрсатиладими (`ai_bubble` ёқиқ ва фойдаланувчи ўчирмаган).
  final bool robot;

  /// Ҳақиқий элементнинг экрандаги жойи; `null` — топилмади (бет ўтказиб юборилади).
  final Rect? Function(AvaTourTarget target) rectOf;

  /// Элементни кўринадиган жойга суриш (бош экран скролли); сурилиш тугагач қайтади.
  final Future<void> Function(AvaTourTarget target) scrollTo;

  /// Роботнинг тинч ҳолатдаги жойи (⑦ қадам — пуфакча турадиган жой).
  final Rect Function(Size size, EdgeInsets padding)? robotRect;

  /// ⑥ реклама тарифи жадвали — ЖОНЛИ тарифдан ([avaTourTariffRows]); бўш / `null` / хато — жадвалсиз матн.
  final Future<List<AvaTourTariffRow>> Function()? adTariff;

  /// Бет алмашди: ёритиладиган жой (бош экран: ҳамён бетида карусел ҳамён слайдида ушлаб турилади); `null` — йўқ
  /// (саломлашиш, ёритишсиз бет, якун, ёпилди).
  final ValueChanged<AvaTourTarget?>? onTarget;

  /// «Робот кўрсатади» чипи модули шу ҳудудда кўринадими; `null` — ҳаммаси.
  final bool Function(String moduleId)? chipVisible;

  /// Варақ банди кўринадими (модул дарвозаси — бош экран/＋ менюсидаги); `null` — ҳаммаси.
  final bool Function(AvaTourSheetItem item)? sheetItemVisible;

  /// Якундаги танлов кўринадими (оқими ҳудудда бор); `null` — ҳаммаси. «AVA ёрдамчиси» — робот ўчиқ бўлса ҳам йўқ.
  final bool Function(AvaTourPersona persona)? choiceVisible;

  /// Тур тўғридан-тўғри якун танловидан очилади («Бугун AVA'да» → «Йўналиш танлаш»).
  final bool startAtFinale;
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
  config.onTarget?.call(null);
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
/// айланади. [topGrip] — карточка элемент остида бўлса тепа четидаги тутқич баландлиги (робот ўрни шунча пастда).
AvaTourLayout avaTourLayout({
  required Size size,
  required EdgeInsets padding,
  required Rect? hole,
  required bool robot,
  Rect? robotAt,
  double? cardHeight,
  AvaTourCardFit? fit,
  double topGrip = 0,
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
      robot: robot ? avaTourRobotInCard(cardTop, grip: topGrip) : null,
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


enum _Phase { greet, step, finish }

/// Бет ўрни (қадам ва бет индекси).
typedef _At = ({int si, int pi});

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
  static const nextKey = ValueKey('ava_tour_next');
  static const backKey = ValueKey('ava_tour_back');
  static const skipKey = ValueKey('ava_tour_skip');
  static const closeKey = ValueKey('ava_tour_close');
  static const ctaKey = ValueKey('ava_tour_cta');

  /// Саломлашишда пастдаги «1 / N»; қадамда сарлавҳа устидаги «② 2 / N».
  static const counterKey = ValueKey('ava_tour_counter');
  static const titleKey = ValueKey('ava_tour_title');
  static const dotsKey = ValueKey('ava_tour_dots');
  static const chipsKey = ValueKey('ava_tour_chips');
  static const diagramKey = ValueKey('ava_tour_diagram');
  static const tariffKey = ValueKey('ava_tour_tariff');
  static const beginKey = ValueKey('ava_tour_begin');
  static const sheetKey = ValueKey('ava_tour_sheet');
  static const sheetCancelKey = ValueKey('ava_tour_sheet_cancel');

  /// Карточкани катталаштириш / кичрайтириш (сарлавҳада ⤢ / ⤡) ва тутқич (ёритилган жой томонидаги четда).
  static const expandKey = ValueKey('ava_tour_expand');
  static const gripKey = ValueKey('ava_tour_grip');

  /// Карточка матни (жой етмаса айланади) ва унинг давоми бор томонидаги сўниш қатламлари.
  static const bodyKey = ValueKey('ava_tour_body');
  static const fadeTopKey = ValueKey('ava_tour_fade_top');
  static const fadeBottomKey = ValueKey('ava_tour_fade_bottom');
  static Key choiceKey(AvaTourPersona p) => ValueKey('ava_tour_choice_${p.name}');
  static Key sheetItemKey(AvaTourSheetItem i) => ValueKey('ava_tour_sheet_${i.name}');
  static Key paraKey(String key) => ValueKey('ava_tour_para_$key');

  @override
  State<AvaTourView> createState() => _AvaTourViewState();
}

class _AvaTourViewState extends State<AvaTourView> with TickerProviderStateMixin {
  AvaTourConfig get _cfg => widget.config;
  List<AvaTourStepSpec> get _steps => _cfg.steps;

  late _Phase _phase = _cfg.startAtFinale ? _Phase.finish : _Phase.greet;
  int _si = 0;
  int _pi = 0;

  /// Якундаги танлов (қизиқиш) — «Бошлаш» шундан кейин ёқилади.
  AvaTourPersona? _choice;

  /// Очиқ танлов варағи (④/⑤ амали ёки якундаги танлов); [_sheetFromChoice] — якундан очилди.
  AvaTourCtaTarget? _sheet;
  bool _sheetFromChoice = false;

  /// Якун карточкасигача етиб борилди.
  bool _reachedEnd = false;

  /// Карточка катта (эга 2026-12-19): фойдаланувчи танлови тур охиригача сақланади; янги тур — ихчам.
  bool _expanded = false;

  /// Тортиш пайтидаги ҳолат: қайси чет ([topEdge]), қимирламайдиган чет ([fixed], экранда), бошланғич баландлик,
  /// жорий силжиш ва энг катта силжиш (тегиш ёки тортишни ажратиш учун).
  ({bool topEdge, double fixed, double start, double dy, double moved})? _drag;

  /// Тортиш пайтидаги карточка жойи (тепа ва баландлик, экранда); `null` — одатдаги жойлашув.
  Rect? _box;

  /// Ёпишиш анимацияси [_snapFrom] → [_snapTo] ([kAvaTourSnap]).
  late final AnimationController _snap = AnimationController(vsync: this, duration: kAvaTourSnap)
    ..addListener(_onSnapTick);
  Rect? _snapFrom;
  Rect? _snapTo;

  /// Карточканинг экрандаги жойи (тортиш бошланганда ўлчанади).
  final _cardFrameKey = GlobalKey(debugLabel: 'ava_tour_card_frame');

  /// Пастки менюнинг тепа чети (экранда) — катта карточка шунгача ([avaTourNavTop]); build'дан ташқарида ўлчанади
  /// ([_measureNav]); `null` — ҳали ўлчанмаган ёки ўлчаб бўлмади (захира [kAvaTourNavBand]).
  double? _navTop;
  bool _navUnmeasuredLogged = false;

  /// Ёритилган элемент (глобал); `null` — йўқ (саломлашиш, ёритишсиз бет, якун ёки элемент ҳали ўлчанмаган).
  Rect? _target;

  /// Ўтиш кетмоқда (карточка йиғилиши → сурилиш/ўлчаш → робот сузиши → карточка очилиши) — карточка босилмайди.
  bool _moving = true;
  int _gen = 0;
  List<AvaTourTariffRow> _tariff = const [];
  bool _ended = false;

  /// Охирги чизилган ёритиш ва хиралик — кейинги бет элементи ўлчангунча шу ерда кутади. [_clear] — ⑦ қадам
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
  /// Бет алмашганда тозаланади.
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
  String get _cardTag => '${_phase.name}_${_si}_$_pi';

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
    final header = _parts[_CardPart.header];
    if (body == null || footer == null || header == null) return null;
    return (natural: header + body + footer, floor: header + math.min(body, kAvaTourCardMinBody) + footer);
  }

  AvaTourStepSpec? get _step => _phase == _Phase.step ? _steps[_si] : null;
  AvaTourPage? get _page => _step?.pages[_pi];

  /// Бетда ёритиладиган жой бор — карточкани катталаштириш мумкин (ёритишсиз бет, салом ва якунда — йўқ).
  bool get _expandable => _phase == _Phase.step && _page?.target != null;

  /// Карточка ҳозир катта ҳолатда.
  bool get _big => _expanded && _expandable;

  void _onSnapTick() {
    if (mounted) setState(() {});
  }

  /// Карточканинг жорий кадрдаги жойи: тортилаётган ёки ёпишаётган бўлса — шу; акс ҳолда `null`.
  Rect? get _boxNow {
    final from = _snapFrom;
    final to = _snapTo;
    if (from != null && to != null) return Rect.lerp(from, to, Curves.easeOutCubic.transform(_snap.value));
    return _box;
  }

  @override
  void initState() {
    super.initState();
    if (_cfg.startAtFinale) _reachedEnd = false;
    // Биринчи кадрда робот пуфакча турган жойида — кейин саломлашиш жойига сузиб келади, карточка остидан очилади.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_arrive(++_gen));
    });
    final load = _cfg.adTariff;
    if (load != null) {
      unawaited(load().then((v) {
        if (mounted && v.isNotEmpty) setState(() => _tariff = v);
      }, onError: (Object e) => debugPrint('[AvaTour] AD_TARIFF_FAILED: $e')));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Экран ўлчами, шрифт катталиги ёки тизим чизиғи ўзгарди — пастки меню баландлиги ҳам ўзгаради: кадрдан кейин
    // қайта ўлчанади (биринчи кадрда ҳам).
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureNav());
  }

  @override
  void dispose() {
    _gen++;
    _snap.dispose();
    _remeasure?.cancel();
    _reveal.dispose();
    _float.dispose();
    super.dispose();
  }

  void _end(AvaTourEnd end, {AvaTourCtaTarget? target, AvaTourSheetItem? item, AvaTourPersona? persona}) {
    if (_ended) return;
    _ended = true;
    final where = _phase == _Phase.step ? '${_steps[_si].id.name}.${_pi + 1}' : _phase.name;
    debugPrint('[AvaTour] end=${end.name} at=$where target=${target?.name ?? '-'} item=${item?.name ?? '-'} '
        'persona=${persona?.name ?? '-'}');
    Navigator.of(context).pop(
      AvaTourOutcome(end, target: target, item: item, persona: persona, reachedEnd: _reachedEnd),
    );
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

  /// Робот ҳозир турган жойида қотади (кейинги бет ўлчангунча жойлашув ўзгарса ҳам қимирламайди).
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

  /// Кейинги / олдинги бет (`null` — якун / бошланиш).
  _At? _nextOf(int si, int pi) {
    if (pi < _steps[si].pages.length - 1) return (si: si, pi: pi + 1);
    if (si < _steps.length - 1) return (si: si + 1, pi: 0);
    return null;
  }

  _At? _prevOf(int si, int pi) {
    if (pi > 0) return (si: si, pi: pi - 1);
    if (si > 0) return (si: si - 1, pi: _steps[si - 1].pages.length - 1);
    return null;
  }

  /// Бетга ўтиш. Нишон ўлчанмаса (кечикиб яширилди) — шу бет ўтказилади ([back] — орқага юрганда олдингисига).
  Future<void> _goPage(_At? at, {bool back = false}) async {
    if (at == null) {
      await _finish();
      return;
    }
    final gen = ++_gen;
    final page = _steps[at.si].pages[at.pi];
    _resetResize();
    if (!await _leave(gen)) return;
    setState(() {
      _phase = _Phase.step;
      _si = at.si;
      _pi = at.pi;
      _target = null;
      _cardHeight = null;
      _sheet = null;
    });
    final t = page.target;
    _cfg.onTarget?.call(t);
    if (t != null && t != AvaTourTarget.robot) {
      try {
        await _cfg.scrollTo(t);
      } catch (e) {
        debugPrint('[AvaTour] SCROLL_FAILED ${t.name}: $e');
      }
    }
    await WidgetsBinding.instance.endOfFrame;
    if (!_live(gen)) return;
    _measureNav();
    if (t != null) {
      final rect = _measure(t);
      if (rect == null) {
        debugPrint('[AvaTour] TARGET_NOT_FOUND ${t.name}');
        final prev = back ? _prevOf(at.si, at.pi) : null;
        unawaited(_goPage(prev ?? _nextOf(at.si, at.pi), back: prev != null));
        return;
      }
      // Ёритиш янги элементга ўтади (робот сузиши билан бир вақтда); карточка йиғиқ ҳолда жойлашиб ўлчанади.
      setState(() => _target = rect);
    }
    if (!await _arrive(gen)) return;
    if (t == null) return;
    _remeasure = Timer(const Duration(milliseconds: 350), () {
      if (!_live(gen)) return;
      _measureNav();
      final again = _measure(t);
      if (again != null && again != _target) setState(() => _target = again);
    });
  }

  /// Тортиш / ёпишиш тўхтайди (бет алмашганда) — карточка танланган ҳолатда ([_expanded]) одатдагидек жойлашади.
  void _resetResize() {
    _snap.stop();
    _snapFrom = null;
    _snapTo = null;
    _box = null;
    _drag = null;
  }

  /// Пастки меню тепа четини «＋» тугмасидан ўлчайди (build'дан ташқарида: бет алмашганда, катталаштириш ва тортиш
  /// бошида, экран / шрифт ўзгаргач). Ўлчаб бўлмаса — захира [kAvaTourNavBand] (журналга бир марта ёзилади).
  void _measureNav() {
    if (!mounted) return;
    final mq = MediaQuery.of(context);
    final plus = _cfg.rectOf(AvaTourTarget.plus);
    final top = avaTourNavTop(plus, mq.size, mq.padding);
    if (top == null && !_navUnmeasuredLogged) {
      _navUnmeasuredLogged = true;
      debugPrint('[AvaTour] NAV_UNMEASURED plus=$plus fallback=$kAvaTourNavBand');
    }
    if (top != _navTop) setState(() => _navTop = top);
  }

  /// Катта карточка жойи (пастки меню ўлчанган бўлса — унинг устигача).
  ({double top, double height}) _bigCard(MediaQueryData mq) => avaTourBigCard(mq.size, mq.padding, navTop: _navTop);

  Rect? _measure(AvaTourTarget t) {
    if (t == AvaTourTarget.robot) {
      final f = _cfg.robotRect;
      if (f == null) return null;
      final mq = MediaQuery.of(context);
      return f(mq.size, mq.padding);
    }
    return _cfg.rectOf(t);
  }

  Future<void> _finish() async {
    final gen = ++_gen;
    _cfg.onTarget?.call(null);
    _resetResize();
    if (!await _leave(gen)) return;
    setState(() {
      _phase = _Phase.finish;
      _target = null;
      _cardHeight = null;
      _sheet = null;
      _reachedEnd = true;
    });
    await _arrive(gen);
  }

  void _start() {
    if (_moving) return;
    unawaited(_goPage(_steps.isEmpty ? null : (si: 0, pi: 0)));
  }

  void _next() {
    if (_moving) return;
    unawaited(_goPage(_nextOf(_si, _pi)));
  }

  void _back() {
    if (_moving) return;
    final prev = _prevOf(_si, _pi);
    if (prev != null) unawaited(_goPage(prev, back: true));
  }

  /// Қадам амали: варақли бўлса — варақ (тур ичида, «Бекор қилиш» — карточкага қайтади), акс ҳолда тур тугайди.
  void _cta(AvaTourStepSpec s) {
    if (_moving) return;
    if (avaTourCtaIsRegister(s, registered: _cfg.registered)) {
      _end(AvaTourEnd.register);
      return;
    }
    final target = avaTourCtaTarget(s.id);
    if (kAvaTourSheets.containsKey(target)) {
      setState(() {
        _sheet = target;
        _sheetFromChoice = false;
      });
      return;
    }
    _end(AvaTourEnd.cta, target: target);
  }

  /// Якундаги «Бошлаш»: танлов сақланади ва ўз оқимини очади (меҳмонга фақат рўйхатдан ўтганга бўлган танлов —
  /// «Рўйхатдан ўтиш»).
  void _begin() {
    final p = _choice;
    if (_moving || p == null) return;
    if (!_cfg.registered && avaTourChoiceNeedsRegistration(p)) {
      _end(AvaTourEnd.register, persona: p);
      return;
    }
    final target = avaTourChoiceTarget(p);
    if (kAvaTourSheets.containsKey(target)) {
      setState(() {
        _sheet = target;
        _sheetFromChoice = true;
      });
      return;
    }
    _end(AvaTourEnd.finished, target: target, persona: p);
  }

  void _pickItem(AvaTourSheetItem item) {
    final target = _sheet;
    if (target == null) return;
    if (_sheetFromChoice) {
      _end(AvaTourEnd.finished, target: target, item: item, persona: _choice);
    } else {
      _end(AvaTourEnd.cta, target: target, item: item);
    }
  }

  List<AvaTourSheetItem> _sheetItems(AvaTourCtaTarget target) => [
        for (final i in kAvaTourSheets[target] ?? const <AvaTourSheetItem>[])
          if (_cfg.sheetItemVisible?.call(i) ?? true) i,
      ];

  /// Якундаги танловлар: оқими йўқлари (варағи бўш, робот ўчиқ) кўринмайди.
  List<AvaTourPersona> get _choices => [
        for (final p in AvaTourPersona.values)
          if ((p != AvaTourPersona.ai || _cfg.robot) &&
              (_cfg.choiceVisible?.call(p) ?? true) &&
              (!kAvaTourSheets.containsKey(avaTourChoiceTarget(p)) ||
                  !_cfg.registered ||
                  _sheetItems(avaTourChoiceTarget(p)).isNotEmpty))
            p,
      ];

  /// Жорий ҳолат учун ёритиш ва жойлашув (build ва ўтиш кетма-кетлиги бир хил ҳисоблайди).
  /// [compact] — ихчам жойлашув (катта ҳолатдан қайтишда ёпишиш чегараси учун); [gripTop] — тутқич тепа четдами
  /// (`null` — тутқич йўқ: ёритилмаган бет, салом, якун).
  ({Rect? hole, AvaTourLayout layout, AvaTourLayout compact, bool robotPage, bool? gripTop}) _geometry(
      MediaQueryData mq) {
    final t = _page?.target;
    final robotPage = t == AvaTourTarget.robot;
    final r = _target;
    final expandable = _expandable;
    final hole = t == null || r == null
        ? null
        : robotPage
            ? r.inflate(kAvaTourHolePad)
            : avaTourClipHole(r.inflate(kAvaTourHolePad), mq.size, mq.padding, robot: _cfg.robot);
    final compact = avaTourLayout(
      size: mq.size,
      padding: mq.padding,
      hole: robotPage ? null : hole,
      robot: _cfg.robot,
      robotAt: robotPage ? r : null,
      cardHeight: _cardHeight,
      // Карточка ҳали ўлчанмаган (янги ҳолатнинг биринчи кадри; карточка ўша пайтда йиғиқ ёки кўриниши алмашмоқда) —
      // энг катта жой берилади: ўлчаш кадрида ҳам тугмалар сиқилиб тошмайди. Лангар ўлчангандан кейин олинади
      // ([_awaitFit]).
      fit: _fit ?? const (natural: double.infinity, floor: double.infinity),
      topGrip: expandable ? kAvaTourGripHeight : 0,
    );
    // Тутқич — ёритилган жой томонидаги четда: карточка жой остида бўлса тепада, тепасида бўлса пастда; катта
    // ҳолатда — тепада (намуна `placeCard`).
    final gripTop = !expandable ? null : (_drag?.topEdge ?? (_big || compact.cardTop != null));
    var layout = compact;
    if (_big) {
      final b = _bigCard(mq);
      layout = (
        robot: _cfg.robot ? avaTourRobotInCard(b.top, grip: kAvaTourGripHeight) : null,
        cardTop: b.top,
        cardBottom: null,
        cardMaxHeight: b.height,
      );
    }
    // Тортилаётган / ёпишаётган карточка: робот (карточка ичида бўлса) у билан бирга юради.
    final box = _boxNow;
    if (box != null) {
      final inCard = _cfg.robot && (!robotPage || _big);
      layout = (
        robot: inCard ? avaTourRobotInCard(box.top, grip: gripTop == true ? kAvaTourGripHeight : 0) : layout.robot,
        cardTop: box.top,
        cardBottom: null,
        cardMaxHeight: box.height,
      );
    }
    return (hole: hole, layout: layout, compact: compact, robotPage: robotPage, gripTop: gripTop);
  }

  // ─── Катталаштириш / кичрайтириш ───────────────────────────────────────────

  /// Карточканинг экрандаги жойи (тепа ва баландлик); ўлчанмаган — `null`.
  Rect? _frameRect() {
    final r = avaTourRectOf(_cardFrameKey.currentContext);
    return r == null ? null : Rect.fromLTWH(0, r.top, 0, r.height);
  }

  void _toggleExpand() {
    if (_moving) return;
    _setExpanded(!_expanded);
  }

  /// Ҳолатни алмаштиради; карточка жорий жойидан ([from]) янги ҳолатга ёпишиб ўтади («ҳаракатни камайтириш»да —
  /// дарҳол). ⑦ да робот карточкадаги ўрнига (катта) ёки ўз жойига (ихчам) сузади.
  void _setExpanded(bool v, {Rect? from}) {
    if (!_expandable) return;
    final start = from ?? _frameRect();
    final gen = _gen;
    _measureNav();
    _snap.stop();
    setState(() {
      _expanded = v;
      _drag = null;
      _box = null;
      _snapFrom = null;
      _snapTo = null;
    });
    debugPrint('[AvaTour] card=${v ? 'big' : 'compact'}');
    final g = _geometry(MediaQuery.of(context));
    if (g.robotPage && _cfg.robot) {
      final to = g.layout.robot;
      if (to != null) {
        unawaited(_floatTo(to).then((_) {
          if (_live(gen)) setState(() => _settled = true);
        }));
      }
    }
    if (start == null || _reduce) return;
    final l = g.layout;
    final h = v ? l.cardMaxHeight : math.min(_fit?.natural ?? l.cardMaxHeight, l.cardMaxHeight);
    final top = l.cardTop ?? (l.cardBottom! - h);
    _snapFrom = start;
    _snapTo = Rect.fromLTWH(0, top, 0, h);
    _snap.forward(from: 0).whenComplete(() {
      if (mounted && _live(gen)) {
        setState(() {
          _snapFrom = null;
          _snapTo = null;
        });
      }
    });
  }

  void _dragStart(bool topEdge) {
    if (_moving || !_expandable) return;
    final r = _frameRect();
    if (r == null) return;
    _measureNav();
    _snap.stop();
    setState(() {
      _snapFrom = null;
      _snapTo = null;
      _drag = (topEdge: topEdge, fixed: topEdge ? r.bottom : r.top, start: r.height, dy: 0, moved: 0);
      _box = r;
    });
  }

  /// Бармоқ билан жонли: тутқич чети силжийди, қарама-қарши чет жойида (экрандан чиқмайди).
  void _dragUpdate(double delta) {
    final d = _drag;
    if (d == null) return;
    final mq = MediaQuery.of(context);
    final big = _bigCard(mq);
    final dy = d.dy + delta;
    // Сарлавҳа ва тугмалар ҳамиша сиғади (матн ойнаси кичраяди) — тошиш йўқ.
    final parts = _partsTag == _cardTag ? (_parts[_CardPart.header] ?? 0) + (_parts[_CardPart.footer] ?? 0) : 0.0;
    final h = avaTourDragHeight(d.start, dy, topEdge: d.topEdge, max: big.height, min: parts);
    final top = (d.topEdge ? d.fixed - h : d.fixed).clamp(big.top, big.top + big.height - h).toDouble();
    setState(() {
      _drag = (topEdge: d.topEdge, fixed: d.fixed, start: d.start, dy: dy, moved: math.max(d.moved, dy.abs()));
      _box = Rect.fromLTWH(0, top, 0, h);
    });
  }

  /// Қўйиб юборилди: деярли қимирламаган бўлса — алмаштиради (тегиш); акс ҳолда яқин ҳолатга ёпишади.
  void _dragEnd() {
    final d = _drag;
    final box = _box;
    if (d == null || box == null) return;
    if (d.moved < 4) {
      _setExpanded(!_expanded, from: box);
      return;
    }
    final mq = MediaQuery.of(context);
    final big = _bigCard(mq);
    final compact = _geometry(mq).compact.cardMaxHeight;
    _setExpanded(avaTourSnapBig(height: box.height, compact: compact, big: big.height), from: box);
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
    // Катта ҳолатда ёки тортилаётганда/ёпишаётганда карточка аниқ баландликда (матн ойнаси қолган жойни эгаллайди).
    final fillH = _big || _boxNow != null ? layout.cardMaxHeight : null;
    // Бет элементи ҳали ўлчанмаган (сурилиш/ўлчаш) — ёритиш аввалги жойида кутади, карточка йўқ.
    final pending = _page?.target != null && _target == null;
    if (!pending) {
      _lastHole = g.hole;
      // ⑦ (робот — элементнинг ўзи, эга 2026-12-18): хиралаштириш йўқ — қатлам шаффоф, ҳалқа йўқ.
      _clear = g.robotPage;
    }
    final hole = _lastHole;
    final centre = Rect.fromCenter(center: size.center(Offset.zero), width: 0, height: 0);
    final rest = _to == null && _cfg.robot ? _cfg.robotRect?.call(size, mq.padding) : null;
    final sheet = _sheet;

    return PopScope(
      canPop: false,
      // «Орқага»: варақ очиқ — варақ ёпилади; саломлашишда — «Кейинроқ»; қолган ҳолатда — ёпиш.
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_sheet != null) {
          setState(() => _sheet = null);
          return;
        }
        _end(_phase == _Phase.greet ? AvaTourEnd.later : AvaTourEnd.closed);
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
              // Катта, тортилаётган ёки ёпишаётган карточка — аниқ баландликда (тепа ва баландлик).
              bottom: fillH != null || layout.cardBottom == null ? null : size.height - layout.cardBottom!,
              height: fillH,
              child: KeyedSubtree(
                key: _cardFrameKey,
                child: IgnorePointer(
                ignoring: _moving || sheet != null,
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
                      constraints: BoxConstraints(maxHeight: fillH ?? layout.cardMaxHeight),
                      child: AnimatedSwitcher(
                        // Матн фақат очиқ карточкада алмашса силлиқ; йиғиқ ҳолда — дарҳол (ўлчам тоза).
                        duration: reduce || _reveal.value < 1 ? Duration.zero : const Duration(milliseconds: 200),
                        child: KeyedSubtree(
                          key: ValueKey(_cardTag),
                          // Дарахт тузилиши ўзгармайди (SizedBox доим): тортиш бошланганда тутқич қайта яратилмайди.
                          child: SizedBox(height: fillH, child: _card(context, gripTop: g.gripTop, fill: fillH != null)),
                        ),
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
          // Танлов варағи (④/⑤ амали, якундаги танлов) — карточка ва робот устида, пастдан.
          if (sheet != null) ...[
            const Positioned.fill(child: ColoredBox(color: Color(0x59000000))),
            Positioned(left: 0, right: 0, bottom: 0, child: _sheetView(context, sheet)),
          ],
        ]),
      ),
    );
  }

  // ─── Карточка ──────────────────────────────────────────────────────────────

  /// Карточка: сарлавҳа қатори (робот ўрни, «② 2 / 7», сарлавҳа, «×»; айланмайди), матн (жой етмаса — ўзи айланади,
  /// айлантириш чизиғи ва сўниш билан — [_AvaTourScrollBody]) ва остида доим кўринадиган тугмалар қатори. Учала
  /// қисмнинг табиий баландлиги ўлчанади ([_onPart] → [AvaTourCardFit]) — карточка мазмунига қараб жойлашади.
  /// [gripTop] — тутқич (`true` — тепа четда, `false` — пастки четда, `null` — йўқ); [fill] — карточка аниқ
  /// баландликда (катта / тортилмоқда): матн ойнаси қолган бутун жойни эгаллайди.
  Widget _card(BuildContext context, {bool? gripTop, bool fill = false}) {
    final c = context.ava;
    final tag = _cardTag;
    final (header0, content, footer0) = switch (_phase) {
      _Phase.greet => _greet(context),
      _Phase.step => _stepBody(context, _steps[_si]),
      _Phase.finish => _finishBody(context),
    };
    // Тутқич ўлчанадиган қисм ичида (сарлавҳа ёки тугмалар қатори) — жойлашув уни ҳам ҳисоблайди.
    final header = gripTop == true
        ? Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _grip(context, topEdge: true),
            header0,
          ])
        : header0;
    Widget part(_CardPart p, Widget child) => _SizeReporter(onSize: (s) => _onPart(tag, p, s), child: child);
    Widget footer = Container(
      // Пастки тутқич бўлса — унинг ўзи оралиқ (матнга жой қолсин).
      padding: EdgeInsets.fromLTRB(12, 6, 12, gripTop == false ? 2 : 10),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
      child: footer0,
    );
    if (gripTop == false) {
      footer = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        footer,
        _grip(context, topEdge: false),
      ]);
    }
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
              part(_CardPart.header, header),
              Flexible(
                fit: fill ? FlexFit.tight : FlexFit.loose,
                child: _AvaTourScrollBody(
                  child: part(
                    _CardPart.body,
                    Padding(padding: const EdgeInsets.fromLTRB(14, 2, 14, 6), child: content),
                  ),
                ),
              ),
              part(_CardPart.footer, footer),
            ],
          ),
        ),
      ),
    );
  }

  /// Матн; катта карточкада бироз каттароқ (намуна `.tcard.big .tb` 13,5 → 14,5).
  TextStyle _p(BuildContext context) => TextStyle(fontSize: _big ? 14.5 : 13.5, height: 1.5, color: context.ava.ink);

  Widget _btn(String label, VoidCallback? onTap, {Key? key, bool primary = false, String? tooltip}) {
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
    const pad = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
    const text = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700);
    final Widget b;
    if (primary) {
      b = FilledButton(
        key: key,
        onPressed: onTap,
        style: FilledButton.styleFrom(
          // Асосий тугма — мавзу тугмаси (эга 2026-12-13: `c.button`; қўлда тўқ сариқ эмас — app_colors_usage_test).
          backgroundColor: context.ava.button,
          foregroundColor: context.ava.brandInk,
          padding: pad,
          minimumSize: const Size(44, 40),
          visualDensity: VisualDensity.compact,
          shape: shape,
          textStyle: text,
        ),
        child: Text(label),
      );
    } else {
      b = OutlinedButton(
        key: key,
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          foregroundColor: context.ava.ink,
          side: BorderSide(color: context.ava.line),
          padding: pad,
          minimumSize: const Size(44, 40),
          visualDensity: VisualDensity.compact,
          shape: shape,
          textStyle: text,
        ),
        child: Text(label),
      );
    }
    return tooltip == null ? b : Tooltip(message: tooltip, child: b);
  }

  /// Сарлавҳа қатори: [slot] — робот ўрни (робот шу ерга келади, [avaTourRobotInCard]); [eyebrow] — «② 2 / 7» ва
  /// унинг ўнгида «×»; сарлавҳа остида — қолган бутун эни (2026-12-19, 320 px ва катта шрифтда узун сарлавҳа 5–6
  /// қаторга бўлиниб матнга жой қолмасди).
  Widget _header(BuildContext context,
      {required String eyebrow,
      required String title,
      required bool slot,
      required bool closable,
      bool expandable = false,
      Key? eyebrowKey}) {
    final t = context.ava;
    final top = Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Expanded(
        child: Padding(
          padding: EdgeInsets.only(top: closable ? 0 : 6),
          child: Text(
            eyebrow,
            key: eyebrowKey,
            style: TextStyle(
              fontSize: 11,
              letterSpacing: 0.6,
              fontWeight: FontWeight.w700,
              color: t.brandText,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
      // ⤢ «Катталаштириш» / ⤡ «Кичрайтириш» — ёритиладиган жойи бор бетда (эга 2026-12-19).
      if (expandable)
        IconButton(
          key: AvaTourView.expandKey,
          tooltip: context.tr(_big ? 'tour_collapse' : 'tour_expand'),
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 34, height: 34),
          padding: EdgeInsets.zero,
          icon: Icon(_big ? Icons.close_fullscreen_rounded : Icons.open_in_full_rounded, color: t.brandText, size: 20),
          onPressed: _toggleExpand,
        ),
      if (closable)
        IconButton(
          key: AvaTourView.closeKey,
          tooltip: context.tr('close'),
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 34, height: 34),
          padding: EdgeInsets.zero,
          icon: Icon(Icons.close_rounded, color: t.ink2),
          onPressed: () => _end(AvaTourEnd.closed),
        ),
    ]);
    return Padding(
      padding: slot
          ? EdgeInsets.fromLTRB(kAvaTourRobotInset.dx, kAvaTourRobotInset.dy, 4, 2)
          : const EdgeInsets.fromLTRB(14, 4, 4, 2),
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
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                top,
                Padding(
                  padding: const EdgeInsets.only(right: 10, bottom: 2),
                  child: Text(
                    title,
                    key: AvaTourView.titleKey,
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, height: 1.2, color: t.ink),
                  ),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  /// Тутқич (намуна `.grip`): ёритилган жой томонидаги четда; тортиш — карточка бармоқ билан катталашади/кичраяди,
  /// тегиш (ёки клавиатурада Enter/Space) — ҳолатни алмаштиради.
  Widget _grip(BuildContext context, {required bool topEdge}) {
    final t = context.ava;
    return GestureDetector(
      key: AvaTourView.gripKey,
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) => _dragStart(topEdge),
      onVerticalDragUpdate: (d) => _dragUpdate(d.delta.dy),
      onVerticalDragEnd: (_) => _dragEnd(),
      onVerticalDragCancel: _dragEnd,
      child: Semantics(
        button: true,
        label: context.tr('tour_resize'),
        hint: context.tr(_big ? 'tour_collapse' : 'tour_expand'),
        excludeSemantics: true,
        child: InkWell(
          onTap: _toggleExpand,
          mouseCursor: SystemMouseCursors.resizeUpDown,
          child: SizedBox(
            height: kAvaTourGripHeight,
            child: Center(
              child: Container(
                width: 46,
                height: 5,
                decoration: BoxDecoration(
                  color: t.brand.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Жумлалар ва блоклар (робот ўчиқ бўлса роботга ишора қилувчи жумла йўқ).
  Widget _paras(BuildContext context, List<AvaTourPara> paras) {
    final t = context.ava;
    final out = <Widget>[];
    for (final p in paras) {
      if (p.robotOnly && !_cfg.robot) continue;
      final block = p.block;
      if (block != null) {
        final w = switch (block) {
          AvaTourBlock.diagram => _diagram(context),
          AvaTourBlock.tariff => _tariff.isEmpty ? null : _tariffTable(context),
        };
        if (w != null) out.add(Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: w));
        continue;
      }
      final style = switch (p.style) {
        AvaTourParaStyle.body => _p(context),
        AvaTourParaStyle.strong => _p(context).copyWith(fontWeight: FontWeight.w800),
        AvaTourParaStyle.sub => TextStyle(fontSize: _big ? 13.5 : 12.5, height: 1.5, color: t.ink2),
        AvaTourParaStyle.heading => _p(context).copyWith(fontWeight: FontWeight.w800),
      };
      out.add(Padding(
        padding: EdgeInsets.only(top: p.style == AvaTourParaStyle.heading ? 10 : 6, bottom: 2),
        child: Text(context.tr(p.key), key: AvaTourView.paraKey(p.key), style: style),
      ));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: out);
  }

  /// ⑥ схемаси: Ишлаб чиқарувчи → Сизнинг онлайн дўконингиз → Харидор.
  Widget _diagram(BuildContext context) {
    final t = context.ava;
    Widget box(String key, {bool mid = false}) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            decoration: BoxDecoration(
              color: mid ? t.brand : t.brandSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: mid ? t.brand : t.line),
            ),
            child: Text(
              context.tr(key),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.2,
                fontWeight: FontWeight.w700,
                color: mid ? t.brandInk : t.ink,
              ),
            ),
          ),
        );
    final arrow = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Text('→', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: t.brandText)),
    );
    return Column(key: AvaTourView.diagramKey, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 4),
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          box(kAvaTourDiagramKeys[0]),
          Center(child: arrow),
          box(kAvaTourDiagramKeys[1], mid: true),
          Center(child: arrow),
          box(kAvaTourDiagramKeys[2]),
        ]),
      ),
      const SizedBox(height: 4),
      Text(
        context.tr(kAvaTourDiagramKeys[3]),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12.5, height: 1.4, color: t.ink2),
      ),
    ]);
  }

  /// ⑥ реклама тарифи жадвали — жонли тарифдан ([AvaTourConfig.adTariff]).
  Widget _tariffTable(BuildContext context) {
    final t = context.ava;
    Widget row(Widget a, Widget b) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: a),
            const SizedBox(width: 8),
            b,
          ]),
        );
    return Container(
      key: AvaTourView.tariffKey,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(border: Border.all(color: t.line), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        row(
          Text(context.tr(kAvaTourTariffTitleKey), style: _p(context).copyWith(height: 1.3)),
          Text(context.tr(kAvaTourTariffLiveKey), style: TextStyle(fontSize: 11.5, color: t.ink2)),
        ),
        for (final r in _tariff)
          row(
            Text(context.tr(kAvaTourTariffLevelKeys[r.level]!), style: _p(context).copyWith(height: 1.3)),
            Text(
              context.tr(kAvaTourTariffPerDayKey).replaceAll('{price}', r.price),
              key: ValueKey('ava_tour_tariff_${r.level}'),
              style: _p(context).copyWith(
                height: 1.3,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
      ]),
    );
  }

  /// «Робот кўрсатади» чиплари — фақат шу ҳудудда кўринадиган модуллар.
  Widget? _chips(BuildContext context, AvaTourStepSpec s) {
    final t = context.ava;
    final chips = [
      for (final c in s.chips)
        if (c.module == null || (_cfg.chipVisible?.call(c.module!) ?? true)) c,
    ];
    if (chips.isEmpty) return null;
    return Container(
      key: AvaTourView.chipsKey,
      margin: const EdgeInsets.only(top: 4, bottom: 2),
      padding: const EdgeInsets.fromLTRB(9, 7, 9, 8),
      decoration: BoxDecoration(color: t.brandSoft, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(context.tr('tour_shows'),
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: t.brandText)),
        const SizedBox(height: 4),
        Wrap(spacing: 4, runSpacing: 4, children: [
          for (final c in chips)
            Container(
              key: ValueKey('ava_tour_chip_${c.labelKey}'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: t.surface,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: t.line),
              ),
              child: Text(context.tr(c.labelKey),
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: t.ink)),
            ),
        ]),
      ]),
    );
  }

  /// Бет нуқталари (жорий — чўзиқ).
  Widget _dots(BuildContext context, int n) {
    final t = context.ava;
    return Semantics(
      label: context.tr('tour_page').replaceAll('{i}', '${_pi + 1}').replaceAll('{n}', '$n'),
      child: Row(key: AvaTourView.dotsKey, mainAxisSize: MainAxisSize.min, children: [
        for (var k = 0; k < n; k++)
          Container(
            key: ValueKey('ava_tour_dot_$k${k == _pi ? '_on' : ''}'),
            margin: const EdgeInsets.only(right: 4),
            width: k == _pi ? 14 : 6,
            height: 6,
            decoration: BoxDecoration(
              color: k == _pi ? t.brand : t.line,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
      ]),
    );
  }

  /// Варақ ва якундаги танлов қатори (радио кўринишида).
  Widget _option(BuildContext context, {required Key key, required String label, required bool selected, required VoidCallback onTap}) {
    final t = context.ava;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          key: key,
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              color: selected ? t.brandSoft : t.surface2,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: selected ? t.brand : t.line),
            ),
            child: Row(children: [
              Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                  size: 18, color: selected ? t.brandText : t.ink3),
              const SizedBox(width: 8),
              Expanded(
                child: Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, height: 1.3, color: t.ink)),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  (Widget, Widget, Widget) _greet(BuildContext context) {
    final reg = _cfg.registered;
    final name = _cfg.firstName.trim();
    final title = reg && name.isNotEmpty
        ? context.tr('tour_greet_title_reg').replaceAll('{name}', name)
        : context.tr('tour_greet_title_guest');
    final n = avaTourCount(_steps);
    return (
      _header(
        context,
        eyebrow: '${avaTourCircled(1)} ${context.tr('tour_greet_eyebrow')}',
        title: title,
        slot: false,
        closable: false,
      ),
      _paras(context, kAvaTourGreetParas),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 8,
        spacing: 8,
        children: [
          Text(
            context.tr('tour_counter').replaceAll('{i}', '1').replaceAll('{n}', '$n'),
            key: AvaTourView.counterKey,
            style: TextStyle(fontSize: 12.5, color: context.ava.ink2, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
          Wrap(spacing: 6, runSpacing: 6, children: [
            _btn(context.tr('tour_btn_later'), () => _end(AvaTourEnd.later), key: AvaTourView.laterKey),
            if (!reg) _btn(context.tr('tour_btn_register'), () => _end(AvaTourEnd.register), key: AvaTourView.registerKey),
            _btn(context.tr('tour_btn_start'), _start, key: AvaTourView.startKey, primary: true),
          ]),
        ],
      ),
    );
  }

  (Widget, Widget, Widget) _stepBody(BuildContext context, AvaTourStepSpec s) {
    final page = s.pages[_pi];
    final n = avaTourCount(_steps);
    final no = _si + 2;
    final lastPage = _pi >= s.pages.length - 1;
    final lastStep = _si >= _steps.length - 1;
    final enabled = !_moving;
    final target = page.target;
    // Робот шу ўринга келади ([avaTourRobotInCard]); ёритишсиз бетда — карточка тепасида, ⑦ да — ўз жойида.
    // Катта ҳолатда ⑦ да ҳам — робот карточка сарлавҳасидаги ўрнига киради (ёритилган жой карточка остида қолади).
    final slot = _cfg.robot && target != null && (target != AvaTourTarget.robot || _big);
    final chips = _pi == 0 ? _chips(context, s) : null;
    final header = _header(
      context,
      eyebrow: '${avaTourCircled(no)} ${context.tr('tour_counter').replaceAll('{i}', '$no').replaceAll('{n}', '$n')}',
      eyebrowKey: AvaTourView.counterKey,
      title: context.tr(s.titleKey),
      slot: slot,
      closable: true,
      expandable: _expandable,
    );
    final body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (chips != null) chips,
      _paras(context, page.paras),
    ]);
    final cta = s.ctaKey;
    final ctaRegister = avaTourCtaIsRegister(s, registered: _cfg.registered);
    final back = _prevOf(_si, _pi) != null;
    // Икки қатор (тор экран ва катта шрифтда ҳам ихчам): [‹] нуқталар … [Ўтказиб юбориш]; остида [амал] [Кейинги ›].
    final footer = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      // Wrap — ҳеч қачон тошмайди (жой етмаса [Ўтказиб юбориш] кейинги қаторга).
      Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          if (back) ...[
            _btn('‹', enabled ? _back : null, key: AvaTourView.backKey, tooltip: context.tr('back')),
            const SizedBox(width: 8),
          ],
          _dots(context, s.pages.length),
        ]),
        TextButton(
          key: AvaTourView.skipKey,
          onPressed: () => _end(AvaTourEnd.skipped),
          style: TextButton.styleFrom(
            foregroundColor: context.ava.ink2,
            minimumSize: const Size(44, 36),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            visualDensity: VisualDensity.compact,
            textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
          child: Text(context.tr('skip')),
        ),
      ]),
      const SizedBox(height: 2),
      Wrap(spacing: 6, runSpacing: 6, alignment: WrapAlignment.end, children: [
        if (lastPage && cta != null)
          _btn(context.tr(ctaRegister ? 'tour_btn_register' : cta), enabled ? () => _cta(s) : null,
              key: AvaTourView.ctaKey),
        _btn(lastPage && lastStep ? context.tr('tour_btn_finish') : '${context.tr('next')} ›', enabled ? _next : null,
            key: AvaTourView.nextKey, primary: true),
      ]),
    ]);
    return (header, body, footer);
  }

  (Widget, Widget, Widget) _finishBody(BuildContext context) {
    final choices = _choices;
    return (
      _header(context, eyebrow: context.tr('tour_finish_eyebrow'), title: context.tr('tour_finish_title'), slot: false,
          closable: true),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _paras(context, kAvaTourFinaleParas),
        for (final p in choices)
          _option(
            context,
            key: AvaTourView.choiceKey(p),
            label: context.tr(kAvaTourChoiceKeys[p]!),
            selected: _choice == p,
            onTap: () => setState(() => _choice = p),
          ),
        const SizedBox(height: 4),
      ]),
      Wrap(alignment: WrapAlignment.end, spacing: 6, runSpacing: 6, children: [
        _btn(context.tr('tour_btn_later'), () => _end(AvaTourEnd.later), key: AvaTourView.laterKey),
        _btn(context.tr('tour_btn_begin'), _choice == null || _moving ? null : _begin,
            key: AvaTourView.beginKey, primary: true),
      ]),
    );
  }

  /// Танлов варағи: сарлавҳа (амал номи), «Нимадан бошлаймиз?», бандлар, «Бекор қилиш».
  Widget _sheetView(BuildContext context, AvaTourCtaTarget target) {
    final t = context.ava;
    final items = _sheetItems(target);
    final title = _sheetFromChoice
        ? context.tr(kAvaTourChoiceKeys[_choice] ?? '')
        : context.tr(_steps[_si].ctaKey ?? '');
    final maxH = MediaQuery.sizeOf(context).height * 0.85;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Container(
        key: AvaTourView.sheetKey,
        constraints: BoxConstraints(maxHeight: maxH),
        decoration: BoxDecoration(
          color: t.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          boxShadow: const [BoxShadow(color: Color(0x4D000000), blurRadius: 30, offset: Offset(0, -10))],
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: t.ink)),
              const SizedBox(height: 2),
              Text(context.tr('tour_sheet_sub'), style: TextStyle(fontSize: 12.5, color: t.ink2)),
              const SizedBox(height: 4),
              for (final i in items)
                _option(
                  context,
                  key: AvaTourView.sheetItemKey(i),
                  label: context.tr(kAvaTourSheetItemKeys[i]!),
                  selected: false,
                  onTap: () => _pickItem(i),
                ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: _btn(context.tr('cancel'), () => setState(() => _sheet = null), key: AvaTourView.sheetCancelKey),
              ),
            ]),
          ),
        ),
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
