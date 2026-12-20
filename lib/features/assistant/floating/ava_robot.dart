import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'ava_robot_face.dart';

export 'ava_robot_face.dart';

/// AVA AI пуфакчаси — робот боши (эга 2026-12-13: «#FFC75A + ҳаворанг кўз»; канвас тахтаси BubbleRobotPick).
/// Расм файлисиз чизилади: ўлчамлар канвасдаги SVG'дан (viewBox 200×200) олинган.
///
/// Янги кўриниш (эга 2026-12-17, тасдиқланган макет): бош — ШАР (аввал юмалоқ квадрат), ёруғлик тепа-чапдан
/// (ялтироқ доғ ва пастки-ўнг тўқ чет бурилмайди); битта антенна ўрнига бош тепасидаги битта нуқтадан V шаклида
/// иккита антенна (учида шарча). Тик ўқ атрофида айланишда ([AvaRobot.yaw]) силуэт доира бўлиб қолади, юз шар
/// сиртида сурилади, қулоқлар шар атрофида айланади — шар экани кўринади.
///
/// Ҳолатлар (канвасдаги 4 та):
/// * [AvaRobotMood.idle] — кутиш: мижжа қоқади, чапга-ўнгга қарайди, бош оҳиста «нафас олади»;
/// * [AvaRobotMood.listening] — тинглаш: кўзлар уриб туради, қулоқлар ёнида тўлқин;
/// * [AvaRobotMood.thinking] — ўйлаш: юқорига қарайди, пастда «…» юради;
/// * [AvaRobotMood.happy] — хурсанд: кўзлар кулади (^ ^), табассум, сакрайди.
///
/// Пуфакчадаги қўшимча ҳаракатлар (эга 2026-12-14):
/// * [AvaRobot.sway] — экранда тинч турганда енгил тебраниш ([avaSway]: ±3°, ±2 px, 2,4 с) — «тириклик белгиси»;
/// * [AvaRobot.laugh] — мўралашдан қайтганда кулги ва кўз қисиш ([avaLaughFace]);
/// * ер сояси ([AvaRobotGroundShadow]) — робот ҳавода сузиб юргандек; дубулға ортидаги соя пуфакчада йўқ
///   ([AvaRobot.dropShadow]).
///
/// Тезкорлик (аудит P1): ҳар кадрда blur ЙЎҚ — соя ва ёғдулар олдиндан тайёрланган юмшоқ градиент/қатламли чизиқ;
/// бўёқ ва шейдерлар бир марта яратилади; ҳамма ҳаракат роботнинг ўз тикерида ва ўз қатламида ([RepaintBoundary]) —
/// пуфакча қатлами, overlay ва остидаги экран қайта чизилмайди.
enum AvaRobotMood { idle, listening, thinking, happy }

/// Кўз шакли (кулги ва кўз қисишда): очиқ, кулаётган (^), юмуқ (кўз қисилган).
enum AvaRobotEye { open, laugh, closed }

/// Тебраниш (эга 2026-12-14, #3: «экранда турганда енгил тебраниб турсин»): ±3° қиялик, ±2 px тепа-паст
/// (маятникдек: четларда кўтарилади, ўртада пасаяди), давр 2,4 с, синусоида (силлиқ).
const kAvaSwayAngle = 3 * math.pi / 180;
const kAvaSwayLift = 2.0;
const kAvaSwayPeriod = 2.4;

/// Тебраниш бошланиши / тўхташи (сакраш, суриш, мўралаш, кулги бошланганда): амплитуда шу вақтда 0 ↔ 1 (сакраб
/// кетмасин).
const kAvaSwayRampIn = Duration(milliseconds: 400);
const kAvaSwayRampOut = Duration(milliseconds: 120);

/// Кулги (эга 2026-12-14, #2: «мўралашдан экранга қайтганида кулсин ва кўзини қисиб қўйсин»): босилгандан
/// бошлаб 0,75 с — бош 3 марта сакраб чайқалади, оғиз «ҳа-ҳа-ҳа» очилиб-ёпилади; [kAvaWinkFrom]…[kAvaWinkTo]
/// фазада (≈285 мс) бир кўз юмилади (қисади), кейин очилади.
const kAvaLaughDuration = Duration(milliseconds: 750);
const kAvaWinkFrom = 0.35;
const kAvaWinkTo = 0.73;

/// Кулгида бош сакраши (px) ва чайқалиши (радиан).
const kAvaLaughBounce = 3.0;
const kAvaLaughShake = 5 * math.pi / 180;

/// Тебраниш [t] (с) пайтида: қиялик (радиан) ва тепа-паст силжиш (px, + — пастга); [amp] — амплитуда 0…1.
({double angle, double dy}) avaSway(double t, [double amp = 1]) => (angle: _swayAngle(t, amp), dy: _swayDy(t, amp));

double _swayAngle(double t, double amp) {
  if (amp <= 0) return 0.0;
  final w = 2 * math.pi * t / kAvaSwayPeriod;
  return amp * kAvaSwayAngle * math.sin(w);
}

double _swayDy(double t, double amp) {
  if (amp <= 0) return 0.0;
  final w = 2 * math.pi * t / kAvaSwayPeriod;
  return amp * kAvaSwayLift * math.cos(2 * w);
}

/// Кулгида бош сакраши (px, манфий — юқорига) фаза [p] да ([avaLaughFace] нинг `bounce`и); кулги йўқ — 0.
double _laughBounce(double p) {
  if (p <= 0 || p >= kAvaWinkTo) return 0.0;
  final x = p / kAvaWinkTo;
  return -kAvaLaughBounce * math.sin(3 * math.pi * x).abs();
}

/// Бошнинг тепа-паст силжиши (px, манфий — юқорида) [t] (с) пайтида, робот ўлчами [size]: кутишда «нафас» (3,2 с,
/// −3 бирлик) ёки хурсандда сакраш (1,6 с), устига тебраниш ([avaSway], амплитуда [sway]) ва кулги сакраши ([laugh] —
/// кулги фазаси). Робот ([AvaRobotPainter]) ва унинг ер сояси ([AvaRobotGroundShadow]) айнан шуни ишлатади — соя бош
/// билан бир кадрда (битта манба). Ҳар кадрда объект яратмайди.
double avaRobotHeadDy(double t, AvaRobotMood mood, double size, {double sway = 0, double laugh = 0}) {
  final breath = mood == AvaRobotMood.happy
      ? _keys(avaPhase(t, 1.6), const [(0, 0), (.3, -4), (.6, 1), (1, 0)])
      : _keys(avaPhase(t, 3.2), const [(0, 0), (.5, -3), (1, 0)]);
  return breath * size / 200 + _swayDy(t, sway) + _laughBounce(laugh);
}

/// Кулгидаги юз: кўзлар, оғиз очиқлиги ([mouth] 0 — табассум, 0…1 — очиқ оғиз), бош сакраши ([bounce] px,
/// манфий — юқорига) ва чайқалиши ([shake] радиан).
typedef AvaRobotFace = ({AvaRobotEye left, AvaRobotEye right, double mouth, double bounce, double shake});

/// Кулги фазаси [p] (0…1, [kAvaLaughDuration] бўйича) учун юз; кулги йўқ (p ≤ 0 ёки p ≥ 1) — `null`.
/// * 0 … [kAvaWinkFrom] — кулади: кўзлар ^ ^, оғиз очиқ;
/// * [kAvaWinkFrom] … [kAvaWinkTo] — кўз қисади: чап кўз очиқ, ўнг кўз юмуқ, ҳали кулади;
/// * [kAvaWinkTo] … 1 — иккала кўз очиқ, табассум (кейин одатдаги юз).
AvaRobotFace? avaLaughFace(double p) {
  if (p <= 0 || p >= 1) return null;
  final x = p / kAvaWinkTo;
  final ha = p < kAvaWinkTo ? math.sin(3 * math.pi * x) : 0.0;
  final (left, right) = p < kAvaWinkFrom
      ? (AvaRobotEye.laugh, AvaRobotEye.laugh)
      : p < kAvaWinkTo
          ? (AvaRobotEye.open, AvaRobotEye.closed)
          : (AvaRobotEye.open, AvaRobotEye.open);
  return (
    left: left,
    right: right,
    mouth: p < kAvaWinkTo ? 0.45 + 0.55 * ha.abs() : 0.0,
    bounce: _laughBounce(p),
    shake: kAvaLaughShake * ha,
  );
}

/// Шар бошнинг тик ўқ атрофида [yaw] (θ) бурилгандаги жойлашуви (200 бирликда; эга 2026-12-17). Чизувчи айнан шуни
/// ишлатади (тест учун соф ҳисоб):
/// * [facing] — юз томошабинга қараган (cos θ ≥ 0); акс ҳолда орқа қопқоқ кўринади;
/// * [faceX] — юз маркази x = 100 + R·sin θ, [backX] — орқа қопқоқ маркази (қарама-қарши нуқта), [faceScale] — эни
///   |cos θ| (силуэт ўзгармайди — доира);
/// * [ears] — қулоқлар x = 100 + орбита·sin(θ ∓ 90°); [front] — томошабин томонида (бош устида чизилади), йўқ бўлса
///   бош ортида;
/// * [antennaTipsX] — V антенналар учлари: оралиғи cos θ (ёнидан қаралганда устма-уст).
typedef AvaRobotSphere = ({
  bool facing,
  double faceX,
  double backX,
  double faceScale,
  List<({double x, bool front})> ears,
  List<double> antennaTipsX,
});

AvaRobotSphere avaRobotSphere(double yaw) {
  final c = math.cos(yaw);
  final s = math.sin(yaw);
  const r = AvaRobotPainter.kHeadRadius;
  const orbit = AvaRobotPainter.kEarOrbit;
  const spread = AvaRobotPainter.kAntennaSpread;
  return (
    facing: c >= 0,
    faceX: 100 + r * s,
    backX: 100 - r * s,
    faceScale: c.abs(),
    ears: [
      for (final a in [yaw - math.pi / 2, yaw + math.pi / 2]) (x: 100 + orbit * math.sin(a), front: math.cos(a) > 1e-9),
    ],
    antennaTipsX: [100 - spread * c, 100 + spread * c],
  );
}

/// Канвасдаги ранглар (CONFIRMED, эга танлови).
abstract final class AvaRobotColors {
  static const helmetTop = Color(0xFFFFDA8E);
  static const helmetBottom = Color(0xFFFFB938);
  static const helmetEdge = Color(0xFFE5A436);
  static const visorTop = Color(0xFF2C323C);
  static const visorBottom = Color(0xFF0D1015);
  static const eyeTop = Color(0xFF7DF3FF);
  static const eyeBottom = Color(0xFF22D3EE);
  static const earTop = Color(0xFF5A616B);
  static const earBottom = Color(0xFF22262C);
  static const antenna = Color(0xFF4A5058);
}

/// Робот ҳаракати: тикер вақти (с) ва тебраниш амплитудаси (0…1). Роботнинг ўз тикери ёзади; пуфакча буни ўзи яратиб
/// узатса ([AvaRobot.motion]), ер сояси ([AvaRobotGroundShadow]) ҳам шундан ўқийди — бош билан бир кадрда, иккинчи
/// тикерсиз. Эгаси (яратган) [dispose] қилади.
class AvaRobotMotion {
  final time = ValueNotifier<double>(0);
  final sway = ValueNotifier<double>(0);

  void dispose() {
    time.dispose();
    sway.dispose();
  }
}

/// Робот боши. [animate] `false` ёки тизимда анимация ўчирилган бўлса — қимирламайди (ҳар кадр чизилмайди).
class AvaRobot extends StatefulWidget {
  const AvaRobot({
    super.key,
    this.size = 48,
    this.mood = AvaRobotMood.idle,
    this.animate = true,
    this.back = false,
    this.yaw = 0,
    this.sway = false,
    this.laugh,
    this.motion,
    this.dropShadow = true,
    this.sleepy = false,
    this.alert = false,
    this.lively = false,
    this.faceCue,
    this.faceRandom,
  });

  final double size;
  final AvaRobotMood mood;
  final bool animate;

  /// Жонли юз (эга 2026-12-20, пуфакча роботи): кутишда ([AvaRobotMood.idle], тун эмас) кўзлар фойдаланувчига,
  /// экран марказига, бурчакларга қарайди, мижжа қоқади, секин юмиб-очади, кўз қисади, табассум қилади, кулади
  /// ([AvaFaceDirector]; вақт — шу роботнинг тикери). Тикер ишламаса (анимация ўчиқ, «камроқ ҳаракат», пауза) —
  /// оддий тинч юз ([AvaLiveFace.neutral]).
  final bool lively;

  /// Жонли юз учун пуфакчадан ишора (жойи, сакраш, қўниш); ўқилади, тингланмайди (робот ўз тикерида чизилади).
  final ValueListenable<AvaFaceCue>? faceCue;

  /// Жонли юз тасодифийлиги (тестда — seed); берилмаса — янги [math.Random].
  final math.Random? faceRandom;

  /// Тун (эга 2026-12-20, 23:00–03:59 Тошкент): кутишдаги кўзлар уйқусираган (ярим юмуқ).
  final bool sleepy;

  /// Янгилик белгиси (эга 2026-12-20): антенна учлари қизил милтиллайди.
  final bool alert;

  /// Орқа томони — [yaw] га π қўшилгандек (юз шар ортида, ўрнида орқа қопқоқ); юз ҳеч қачон кўзгудагидек тескари
  /// чизилмайди.
  final bool back;

  /// Тик ўқ атрофида бурилиш θ (радиан; эга 2026-12-17, бош — ШАР): силуэт доим доира, юз шар сиртида сурилади
  /// (x = R·sin θ, эни cos θ, ортга ўтганда шар ичида кесилиб йўқолади), қулоқлар шар атрофида айланади
  /// (x = R·sin(θ ± 90°)), V антенналар оралиғи cos θ. Ёруғлик (ялтироқ ва тўқ чет) бурилмайди.
  final double yaw;

  /// Юз томошабиндан тескари томонда (орқаси кўринади).
  bool get facingAway => math.cos(back ? yaw + math.pi : yaw) < 0;

  /// Енгил тебраниш ([avaSway]); роботнинг ўз тикерида (фақат [animate] ва анимация ёқиқ бўлса), ёқилиш/ўчиш
  /// силлиқ ([kAvaSwayRampIn], [kAvaSwayRampOut]).
  final bool sway;

  /// Кулги фазаси 0…1 ([avaLaughFace]); пуфакчадаги битта [AnimationController]. Тингланади — ўзгарганда фақат
  /// робот қатлами қайта чизилади (виджетлар қайта қурилмайди).
  final ValueListenable<double>? laugh;

  /// Ҳаракат ҳолати (берилмаса — роботнинг ўзиники). Пуфакча беради — ер сояси шундан ўқийди.
  final AvaRobotMotion? motion;

  /// Дубулға ортидаги юмшоқ соя (канвас: drop-shadow). Пуфакчада — йўқ (эга 2026-12-14: ўрнига ер сояси —
  /// [AvaRobotGroundShadow]); мини-варақадаги робот — аввалгидек.
  final bool dropShadow;

  @override
  State<AvaRobot> createState() => AvaRobotState();
}

class AvaRobotState extends State<AvaRobot> with SingleTickerProviderStateMixin {
  AvaRobotMotion? _own;

  /// Ўтган вақт (сония) ва тебраниш амплитудаси 0…1 (тикерда [AvaRobot.sway] томон силлиқ ўзгаради). Битта тикер
  /// ҳамма ҳаракатни беради: ҳар ҳаракатнинг ўз даври бор (канвасдаги CSS).
  AvaRobotMotion get _m => widget.motion ?? (_own ??= AvaRobotMotion());
  ValueNotifier<double> get _t => _m.time;
  ValueNotifier<double> get _sway => _m.sway;
  late final _ticker = createTicker(_tick);
  Duration _last = Duration.zero;

  bool get _shouldRun => widget.animate && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  void _tick(Duration elapsed) {
    // Тикер ўчиқ турган (TickerMode) кадрлардан кейин сакраб кетмасин — қадам энг кўпи 1/30 с.
    final dt = math.min((elapsed - _last).inMicroseconds / 1e6, 1 / 30);
    _last = elapsed;
    final target = widget.sway ? 1.0 : 0.0;
    final a = _sway.value;
    if (a < target) {
      _sway.value = math.min(target, a + dt * 1e6 / kAvaSwayRampIn.inMicroseconds);
    } else if (a > target) {
      _sway.value = math.max(target, a - dt * 1e6 / kAvaSwayRampOut.inMicroseconds);
    }
    _t.value = elapsed.inMicroseconds / 1e6;
  }

  void _sync() {
    if (_shouldRun) {
      if (!_ticker.isActive) {
        _last = Duration.zero;
        _ticker.start();
      }
    } else if (_ticker.isActive) {
      _ticker.stop();
      _sway.value = 0;
      _t.value = 0;
    }
  }

  /// Тест учун: ҳозирги тебраниш (қиялик радиан, силжиш px).
  @visibleForTesting
  ({double angle, double dy}) get debugSway => avaSway(_t.value, _sway.value);

  /// Тест учун: ҳозирги кулги юзи (кулги йўқ — `null`); чизувчи айнан шуни чизади.
  @visibleForTesting
  AvaRobotFace? get debugFace => widget.facingAway ? null : avaLaughFace(widget.laugh?.value ?? 0);

  /// Жонли юз режиссёри ([AvaRobot.lively]); ресурс тутмайди (таймер йўқ — вақт тикердан).
  AvaFaceDirector? _director;
  AvaFaceDirector get _live => _director ??= AvaFaceDirector(widget.faceRandom);

  /// Жонли юз чизиладими: [AvaRobot.lively] ва тикер ишлайди (акс ҳолда — тинч оддий юз).
  bool get _liveOn => widget.lively && _shouldRun;

  /// Тест учун: жонли юз ҳозир (чизувчи айнан шуни чизади); жонли эмас — `null`, тикер ишламаса — оддий юз.
  @visibleForTesting
  AvaLiveFace? get debugLiveFace {
    if (!widget.lively) return null;
    if (!_shouldRun) return AvaLiveFace.neutral;
    return _live.faceAt(_t.value, widget.faceCue?.value ?? const AvaFaceCue());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(AvaRobot oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: AvaRobotPainter(
            mood: widget.mood,
            time: _t,
            back: widget.back,
            yaw: widget.yaw,
            sway: _sway,
            laugh: widget.laugh,
            dropShadow: widget.dropShadow,
            sleepy: widget.sleepy,
            alert: widget.alert,
            live: _liveOn ? _live : null,
            cue: widget.faceCue,
          ),
        ),
      );
}

/// Канвасдаги CSS анимациялари: давр (с) ва калит нуқталар.
@visibleForTesting
double avaPhase(double t, double period, [double delay = 0]) {
  final x = (t - delay) / period;
  return x - x.floorToDouble();
}

double _ease(double x) => 0.5 - 0.5 * math.cos(math.pi * x.clamp(0.0, 1.0));

/// Калит нуқталар орасида силлиқ ўтиш (`ease-in-out`): [stops] — (фаза, қиймат), фаза ўсиш тартибида.
double _keys(double p, List<(double, double)> stops) {
  for (var i = 1; i < stops.length; i++) {
    final (p1, v1) = stops[i];
    if (p <= p1) {
      final (p0, v0) = stops[i - 1];
      if (p1 == p0) return v1;
      return v0 + (v1 - v0) * _ease((p - p0) / (p1 - p0));
    }
  }
  return stops.last.$2;
}

/// Эллипс шаклидаги радиал градиент матрицаси: бирлик доира → маркази ([cx], [cy]), ярим ўқлари [rx], [ry].
Float64List _ellipse(double cx, double cy, double rx, double ry) =>
    Float64List.fromList([rx, 0, 0, 0, 0, ry, 0, 0, 0, 0, 1, 0, cx, cy, 0, 1]);

/// Гаусс хиралашган чет профили (blur ўрнига; σ қадамлари: −2σ, −σ, чет, +σ, +2σ, +3σ) — [peak] алфа билан.
List<Color> _softEdge(Color c, double peak) => [
      for (final k in const [1.0, 0.977, 0.841, 0.5, 0.159, 0.023, 0.0]) c.withValues(alpha: peak * k),
    ];

class AvaRobotPainter extends CustomPainter {
  AvaRobotPainter({
    required this.mood,
    required this.time,
    this.back = false,
    this.yaw = 0,
    this.sway,
    this.laugh,
    this.dropShadow = true,
    this.sleepy = false,
    this.alert = false,
    this.live,
    this.cue,
  }) : super(repaint: Listenable.merge([time, laugh]));

  /// [AvaRobot.lively] — кутишда жонли юз (вақт [time] дан); `null` — аввалгидек.
  final AvaFaceDirector? live;

  /// [AvaRobot.faceCue] — ўқилади (қайта чизиш [time] бўйича).
  final ValueListenable<AvaFaceCue>? cue;

  /// [AvaRobot.sleepy] — кутишдаги кўзлар уйқусираган.
  final bool sleepy;

  /// [AvaRobot.alert] — антенна учлари қизил милтиллайди.
  final bool alert;

  static const kAlertColor = Color(0xFFFF3B30);

  final AvaRobotMood mood;
  final ValueListenable<double> time;

  /// Орқа томони: шар, қулоқлар ва антенналар; юз (экран, кўз, табассум) ЙЎҚ — ўрнида орқа қопқоқ ва шамоллатгич.
  final bool back;

  /// Тик ўқ атрофида бурилиш θ ([AvaRobot.yaw]).
  final double yaw;

  /// Тебраниш амплитудаси 0…1 (вақт билан бир тикерда янгиланади).
  final ValueListenable<double>? sway;

  /// Кулги фазаси 0…1 ([avaLaughFace]).
  final ValueListenable<double>? laugh;

  /// Дубулға ортидаги соя ([AvaRobot.dropShadow]).
  final bool dropShadow;

  /// Бош — ШАР (эга 2026-12-17; аввал юмалоқ квадрат): маркази ва радиуси (200 бирликда). Пасти 176 — аввалги
  /// дубулға пасти билан бир хил (ер сояси оралиғи ўзгармайди).
  static const kHeadCenter = Offset(100, 107);
  static const kHeadRadius = 69.0;
  static final _head = Path()..addOval(Rect.fromCircle(center: kHeadCenter, radius: kHeadRadius));

  /// Ялтироқ из (ёруғлик тепа-чапдан, бурилмайди) — шар четига параллел ёй.
  static final _gloss = Path()
    ..addArc(Rect.fromCircle(center: kHeadCenter, radius: kHeadRadius - 9), math.pi * 1.08, math.pi * 0.36);

  static final _visorGloss = Path()
    ..moveTo(62, 82)
    ..cubicTo(72, 75, 84, 73, 96, 73);

  static const _visor = Rect.fromLTWH(46, 70, 108, 84);
  static const _visorGlow = Rect.fromLTWH(50, 74, 100, 72);

  /// Қулоқ (26 × 44, марказга нисбатан) ва унинг маркази шар марказидан шунча узоқда (тинч ҳолатда x = 23 ва 177 —
  /// аввалги жойи).
  static const _ear = Rect.fromLTWH(-13, -22, 26, 44);
  static const kEarOrbit = 77.0;
  static const _earY = 110.0;

  /// V антенналар: битта нуқтадан (бош тепаси) иккита, учида шарча; тинч ҳолатда учлари ±[kAntennaSpread].
  static const kAntennaBase = Offset(100, 42);
  static const _antennaBase = kAntennaBase;
  static const _antennaTipY = 15.0;
  static const kAntennaSpread = 22.0;
  static const _antennaSpread = kAntennaSpread;
  static const _antennaBall = 7.0;

  /// Кулаётган кўз (^) ва кўз қисилгандаги юмуқ кўз (ясси ёй) — кўз марказига нисбатан.
  static final _laughArc = Path()
    ..moveTo(-11, 5)
    ..quadraticBezierTo(0, -9, 11, 5);
  static final _winkArc = Path()
    ..moveTo(-11, 3)
    ..quadraticBezierTo(0, -5, 11, 3);
  static final _smile = Path()
    ..moveTo(90, 131)
    ..quadraticBezierTo(100, 139, 110, 131);

  // ─── Бир марта яратиладиган бўёқлар (ҳар кадрда шейдер/blur йўқ) ────────────

  /// Соя (аввал: helmet + 9 px, MaskFilter.blur σ10, #1F2328 25 %): дубулғага мос эллипсда хиралашган чет профили
  /// бўйича радиал градиент (σ = 10 бирлик: чет 73 × 69 дан 3σ ташқарида 0).
  static const _shadowRect = Rect.fromLTRB(100 - 103, 117 - 99, 100 + 103, 117 + 99);
  static final _shadowPaint = Paint()
    ..shader = ui.Gradient.radial(
      Offset.zero,
      1,
      _softEdge(const Color(0xFF1F2328), 0.25),
      const [0, 0.505, 0.604, 0.703, 0.802, 0.901, 1],
      TileMode.clamp,
      _ellipse(100, 117, 103, 99),
    );

  static final _antennaPaint = Paint()
    ..color = AvaRobotColors.antenna
    ..strokeWidth = 4.5
    ..strokeCap = StrokeCap.round;
  static final _earPaint = Paint()..shader = _earShader(_ear, 1);

  /// Шар: ёруғлик тепа-чапдан (бурилмайди) — оч марказ тепа-чапда, четга томон тўқроқ.
  static final _headRect = Rect.fromCircle(center: kHeadCenter, radius: kHeadRadius);
  static final _helmetPaint = Paint()
    ..shader = const RadialGradient(
      center: Alignment(-0.35, -0.45),
      radius: 1.05,
      colors: [AvaRobotColors.helmetTop, AvaRobotColors.helmetBottom],
    ).createShader(_headRect);

  /// Тўқ чет пастки-ўнгда (бурилмайди; юз устидан ҳам ўтади — шар эканини кўрсатади).
  static final _rimPaint = Paint()
    ..shader = const RadialGradient(
      center: Alignment(-0.3, -0.35),
      radius: 1.25,
      colors: [Color(0x008A5A12), Color(0x008A5A12), Color(0x598A5A12)],
      stops: [0, 0.62, 1],
    ).createShader(_headRect);

  /// Ялтироқ доғ тепа-чапда (бурилмайди).
  static final _spotPaint = Paint()
    ..shader = const RadialGradient(colors: [Color(0xB3FFFFFF), Color(0x00FFFFFF)])
        .createShader(Rect.fromCircle(center: _spotCenter, radius: _spotRadius));
  static const _spotCenter = Offset(68, 62);
  static const _spotRadius = 13.0;
  static final _helmetEdgePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5
    ..color = AvaRobotColors.helmetEdge;
  static final _glossPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 6
    ..strokeCap = StrokeCap.round
    ..color = const Color(0xE6FFFFFF);
  static final _visorPaint = Paint()
    ..shader = const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [AvaRobotColors.visorTop, AvaRobotColors.visorBottom],
    ).createShader(_visor);
  static final _visorGlowPaint = Paint()
    ..shader = const RadialGradient(colors: [Color(0x597DF3FF), Color(0x007DF3FF)]).createShader(_visorGlow);
  static final _visorGlossPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3
    ..strokeCap = StrokeCap.round
    ..color = const Color(0x2EFFFFFF);

  /// Кўз (баландлиги бўйича: 26 — одатий, 20 — ўйлаш): тўлдириш ва ёғду. Ёғду (аввал: MaskFilter.blur σ4,
  /// 70 %) — кўз атрофида эллипс радиал градиент, чети кўздан 3σ = 12 бирлик ташқарида 0.
  static final _eyeFills = <double, Paint>{};
  static final _eyeGlows = <double, Paint>{};
  static Paint _eyeFill(double h) => _eyeFills.putIfAbsent(
      h, () => Paint()..shader = _eyeShader(Rect.fromCenter(center: Offset.zero, width: 20, height: h)));
  static Paint _eyeGlow(double h) => _eyeGlows.putIfAbsent(
        h,
        () => Paint()
          ..shader = ui.Gradient.radial(
            Offset.zero,
            1,
            _softEdge(AvaRobotColors.eyeTop, 0.7),
            const [0, 0.15, 0.32, 0.49, 0.66, 0.83, 1],
            TileMode.clamp,
            _ellipse(0, 0, 22, h / 2 + 12),
          ),
      );
  static Rect _eyeGlowRect(double h) => Rect.fromCenter(center: Offset.zero, width: 44, height: h + 24);

  /// Ёй шаклидаги кўз ва оғиз чизиғи (6,5) ва унинг ёғдуси (аввал: MaskFilter.blur σ4, 60 %) — ўрнига учта кенг
  /// ярим шаффоф чизиқ (хиралашиш профилига яқин).
  static final _arcPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 6.5
    ..strokeCap = StrokeCap.round
    ..shader = _eyeShader(const Rect.fromLTWH(-11, -9, 22, 14));
  static final _arcGlow = [
    for (final (w, a) in const [(22.0, 0.05), (15.0, 0.10), (10.0, 0.22)])
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = AvaRobotColors.eyeTop.withValues(alpha: a),
  ];
  static final _smilePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3.2
    ..strokeCap = StrokeCap.round
    ..color = const Color(0xE67DF3FF);

  /// Кулаётган очиқ оғиз: ичи ярим шаффоф, чети табассум рангида.
  static final _mouthFill = Paint()..color = const Color(0x4D7DF3FF);
  static final _mouthEdge = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3.2
    ..strokeJoin = StrokeJoin.round
    ..color = const Color(0xE67DF3FF);
  static final _mouthGlow = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 9
    ..strokeJoin = StrokeJoin.round
    ..color = AvaRobotColors.eyeTop.withValues(alpha: 0.12);

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final swayAmp = sway?.value ?? 0;
    // Бурилиш ([avaRobotSphere]): юз томони cos θ ≥ 0 — томошабинга қараган.
    final g = avaRobotSphere(back ? yaw + math.pi : yaw);
    final facing = g.facing;
    final laughP = facing ? laugh?.value ?? 0 : 0.0;
    final face = avaLaughFace(laughP);
    canvas.save();
    canvas.scale(size.width / 200, size.height / 200);

    // Бош ҳаракати ([avaRobotHeadDy]: кутишда «нафас», хурсандда сакраш, тебраниш ва кулги сакраши — ер сояси ҳам
    // шундан) ва қиялиги (тебраниш ва кулги чайқалиши) — бош маркази атрофида; дубулға ортидаги соя ҳам бош билан.
    final dy = avaRobotHeadDy(t, mood, size.height, sway: swayAmp, laugh: laughP) * 200 / size.height;
    final angle = _swayAngle(t, swayAmp) + (face?.shake ?? 0);
    if (angle != 0) {
      canvas.translate(100, 108 + dy);
      canvas.rotate(angle);
      canvas.translate(-100, -108);
    } else {
      canvas.translate(0, dy);
    }

    // Соя (канвас: drop-shadow 0 7px 12px rgba(31,35,40,.25)) — тайёр градиент, blur йўқ. Пуфакчада — йўқ (ер сояси).
    if (dropShadow) canvas.drawOval(_shadowRect, _shadowPaint);

    // V антенналар (бош тепасидаги битта нуқтадан; учлари 2.4 с да милтиллайди): оралиғи cos θ — ёнидан қаралганда
    // устма-уст тушади.
    final tipOpacity = _keys(avaPhase(t, 2.4), const [(0, 1), (.5, .55), (1, 1)]);
    // Янгилик (эга 2026-12-20): учлари қизил, 0,8 с да милтиллайди (намунадаги `blink`).
    final tipPaint = alert
        ? (Paint()..color = kAlertColor.withValues(alpha: _keys(avaPhase(t, 0.8), const [(0, 1), (.5, .2), (1, 1)])))
        : (Paint()
          ..shader = _earShader(
              Rect.fromCircle(center: const Offset(100, _antennaTipY), radius: _antennaSpread + _antennaBall),
              tipOpacity));
    for (final tipX in g.antennaTipsX) {
      final tip = Offset(tipX, _antennaTipY);
      canvas.drawLine(_antennaBase, tip, _antennaPaint);
      canvas.drawCircle(tip, _antennaBall, tipPaint);
    }

    // Қулоқлар шар атрофида: x = R·sin(θ ∓ 90°); томошабиндан тескари (ва ён) томондагиси — бошдан олдин (ортида).
    for (final e in g.ears) {
      if (!e.front) _paintEar(canvas, e.x);
    }

    // Бош — шар (#FFC75A асосида, ёруғлик тепа-чапдан).
    canvas.drawPath(_head, _helmetPaint);

    // Юз (ёки орқа қопқоқ) шар сиртида: маркази x = R·sin θ, эни |cos θ|; шар доирасида кесилади.
    canvas.save();
    canvas.clipPath(_head);
    if (facing) {
      _toSurface(canvas, g.faceX, g.faceScale);
      canvas.drawRRect(RRect.fromRectAndRadius(_visor, const Radius.circular(36)), _visorPaint);
      canvas.drawOval(_visorGlow, _visorGlowPaint);
      canvas.drawPath(_visorGloss, _visorGlossPaint);
      if (face != null) {
        _paintLaugh(canvas, face);
      } else {
        _paintFace(canvas, t);
      }
    } else {
      // Орқа томон (θ + π): маркази юзнинг шар бўйича қарама-қарши нуқтаси.
      _toSurface(canvas, g.backX, g.faceScale);
      _paintBack(canvas);
    }
    canvas.restore();

    // Ёруғлик (бурилмайди): тўқ чет пастки-ўнгда, ялтироқ из ва доғ тепа-чапда, чет чизиғи.
    canvas.drawPath(_head, _rimPaint);
    canvas.drawPath(_gloss, _glossPaint);
    canvas.drawCircle(_spotCenter, _spotRadius, _spotPaint);
    canvas.drawPath(_head, _helmetEdgePaint);

    // Олд томондаги қулоқ — бош устида.
    for (final e in g.ears) {
      if (e.front) _paintEar(canvas, e.x);
    }

    // Тинглаш тўлқинлари — бош ёнида (бурилмайди).
    if (facing && face == null && mood == AvaRobotMood.listening) {
      final waveOpacity = _keys(avaPhase(t, 1.4), const [(0, .25), (.5, 1), (1, .25)]);
      final wave = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = AvaRobotColors.eyeBottom.withValues(alpha: waveOpacity);
      canvas.drawPath(
          Path()
            ..moveTo(8, 94)
            ..quadraticBezierTo(2, 108, 8, 122),
          wave);
      canvas.drawPath(
          Path()
            ..moveTo(192, 94)
            ..quadraticBezierTo(198, 108, 192, 122),
          wave);
    }
    canvas.restore();
  }

  /// Шар сиртидаги текислик (юз ёки орқа қопқоқ): маркази [x], эни [scale] марта (тик ўқ — x = 100).
  static void _toSurface(Canvas canvas, double x, double scale) {
    canvas.translate(x, 0);
    canvas.scale(math.max(scale, 1e-3), 1);
    canvas.translate(-100, 0);
  }

  /// Қулоқ маркази [x] да ([avaRobotSphere]).
  static void _paintEar(Canvas canvas, double x) {
    canvas.save();
    canvas.translate(x, _earY);
    canvas.drawRRect(RRect.fromRectAndRadius(_ear, const Radius.circular(13)), _earPaint);
    canvas.restore();
  }

  /// Кайфият бўйича кўзлар ва оғиз (юз текислигида).
  void _paintFace(Canvas canvas, double t) {
    switch (mood) {
      case AvaRobotMood.idle:
        // Тун (эга 2026-12-20): уйқусираган — ярим юмуқ, қаёққадир қарамайди.
        final l = live;
        if (l != null && !sleepy) {
          _paintLive(canvas, l.faceAt(t, cue?.value ?? const AvaFaceCue()));
        } else {
          _paintEyes(canvas, t, look: sleepy ? Offset.zero : _look(t), scale: 1, height: sleepy ? 9 : 26);
        }
      case AvaRobotMood.listening:
        final s = _keys(avaPhase(t, 1.4), const [(0, 1), (.5, 1.12), (1, 1)]);
        _paintEyes(canvas, t, look: Offset.zero, scale: s, height: 26);
      // Тўлқинлар — бош ёнида, [paint] да (шар ташқарисида, кесилмайди).
      case AvaRobotMood.thinking:
        final p = avaPhase(t, 2.6);
        final look = Offset(_keys(p, const [(0, 6), (.5, 9), (1, 6)]), _keys(p, const [(0, -7), (.5, -9), (1, -7)]));
        _paintEyes(canvas, t, look: look, scale: 1, height: 20);
        for (var i = 0; i < 3; i++) {
          final o = _keys(avaPhase(t, 1.2, i * .2), const [(0, .2), (.4, 1), (1, .2)]);
          canvas.drawCircle(
              Offset(86.0 + 14 * i, 134), 2.6, Paint()..color = AvaRobotColors.eyeTop.withValues(alpha: o));
        }
      case AvaRobotMood.happy:
        for (final x in const [80.0, 120.0]) {
          _paintArcEye(canvas, x, _laughArc);
        }
        canvas.drawPath(_smile, _smilePaint);
    }
  }

  /// Ёй шаклидаги кўз (^ ёки юмуқ) ёғдуси билан.
  static void _paintArcEye(Canvas canvas, double x, Path arc, [Offset look = Offset.zero]) {
    canvas.save();
    canvas.translate(x + look.dx, 108 + look.dy);
    for (final g in _arcGlow) {
      canvas.drawPath(arc, g);
    }
    canvas.drawPath(arc, _arcPaint);
    canvas.restore();
  }

  /// Кулги ва кўз қисиш ([avaLaughFace]): кўзлар [AvaRobotEye] бўйича; очиқ оғиз «ҳа-ҳа-ҳа» билан очилиб-ёпилади,
  /// охирида — табассум.
  static void _paintLaugh(Canvas canvas, AvaRobotFace f) {
    for (final (x, eye) in [(80.0, f.left), (120.0, f.right)]) {
      switch (eye) {
        case AvaRobotEye.open:
          canvas.save();
          canvas.translate(x, 108);
          canvas.drawOval(_eyeGlowRect(26), _eyeGlow(26));
          canvas.drawRRect(
            RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 20, height: 26), const Radius.circular(9)),
            _eyeFill(26),
          );
          canvas.restore();
        case AvaRobotEye.laugh:
          _paintArcEye(canvas, x, _laughArc);
        case AvaRobotEye.closed:
          _paintArcEye(canvas, x, _winkArc);
      }
    }
    if (f.mouth > 0) {
      _paintOpenMouth(canvas, f.mouth);
    } else {
      canvas.drawPath(_smile, _smilePaint);
    }
  }

  /// Очиқ оғиз (0…1): юқори лаб — 127 да (ўртаси бироз эгилган), пастки — 6…14 бирлик чуқурликда.
  static void _paintOpenMouth(Canvas canvas, double open) {
    final depth = 6 + 8 * open;
    final mouth = Path()
      ..moveTo(86, 127)
      ..quadraticBezierTo(100, 129, 114, 127)
      ..quadraticBezierTo(100, 127 + 2 * depth, 86, 127)
      ..close();
    canvas.drawPath(mouth, _mouthGlow);
    canvas.drawPath(mouth, _mouthFill);
    canvas.drawPath(mouth, _mouthEdge);
  }

  /// Табассум (0…1) тиниқлиги бўйича бўёқлар (10 даража; ҳар кадрда яратилмайди).
  static final _smileFade = [
    for (var i = 1; i <= 10; i++)
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFF7DF3FF).withValues(alpha: 0.9 * i / 10),
  ];

  /// Жонли юз ([AvaLiveFace]): кўзлар [AvaLiveFace.look] томон сурилган, ҳар бири ўз очиқлигида (юмуқ — ёй
  /// чизиқ), учишда катталашган; кулгида ^ ^; оғиз — очиқ (кулги, завқ) ёки табассум ёйи (0 — оғиз йўқ, аввалги
  /// кутиш юзи каби).
  void _paintLive(Canvas canvas, AvaLiveFace f) {
    const h = 26.0;
    final rr = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 20, height: h), const Radius.circular(9));
    for (final (x, open) in [(80.0, f.left), (120.0, f.right)]) {
      if (f.arcEyes) {
        _paintArcEye(canvas, x, _laughArc, f.look);
      } else if (open < 0.12) {
        _paintArcEye(canvas, x, _winkArc, f.look);
      } else {
        canvas.save();
        canvas.translate(x + f.look.dx, 108 + f.look.dy);
        canvas.scale(f.eyeScale, f.eyeScale * open);
        canvas.drawOval(_eyeGlowRect(h), _eyeGlow(h));
        canvas.drawRRect(rr, _eyeFill(h));
        canvas.restore();
      }
    }
    // Оғиз кўзлар билан бироз бирга сурилади (бош бурилгандек).
    final mx = f.look.dx * 0.35;
    if (f.mouthOpen > 0.02) {
      canvas.save();
      canvas.translate(mx, 0);
      _paintOpenMouth(canvas, f.mouthOpen);
      canvas.restore();
    } else if (f.smile > 0.05) {
      final s = f.smile.clamp(0.0, 1.0);
      final smile = Path()
        ..moveTo(90 + mx - 2 * s, 131)
        ..quadraticBezierTo(100 + mx, 131 + 10 * s, 110 + mx + 2 * s, 131);
      canvas.drawPath(smile, _smileFade[(s * 10).ceil().clamp(1, 10) - 1]);
    }
  }

  /// Дубулға орқаси (эга 2026-12-14): юзсиз — ўртада оч қопқоқ, учта шамоллатгич тирқиши ва пастда винт.
  /// Чап-ўнг симметрик: тик ўқ атрофида айланишда кўзгудагидек чизилса ҳам бир хил кўринади.
  static void _paintBack(Canvas canvas) {
    const panel = Rect.fromLTWH(58, 78, 84, 70);
    canvas.drawRRect(
      RRect.fromRectAndRadius(panel, const Radius.circular(26)),
      Paint()..color = const Color(0x33B7791F),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(panel, const Radius.circular(26)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = AvaRobotColors.helmetEdge,
    );
    final vent = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..color = const Color(0x8C8A5A12);
    for (var i = 0; i < 3; i++) {
      final y = 98.0 + i * 13;
      canvas.drawLine(Offset(80, y), Offset(120, y), vent);
    }
    canvas.drawCircle(const Offset(100, 138), 4, Paint()..color = AvaRobotColors.antenna);
  }

  /// Кутишда қараш (7 с): марказ → чап → марказ → ўнг → марказ.
  static Offset _look(double t) {
    final p = avaPhase(t, 7);
    final x = _keys(
        p, const [(0, 0), (.18, 0), (.24, -9), (.40, -9), (.46, 0), (.58, 0), (.64, 9), (.80, 9), (.86, 0), (1, 0)]);
    final y = _keys(
        p, const [(0, 0), (.18, 0), (.24, 1), (.40, 1), (.46, 0), (.58, 0), (.64, -2), (.80, -2), (.86, 0), (1, 0)]);
    return Offset(x, y);
  }

  /// Мижжа қоқиш (4.2 с): 90 %—96 % оралиғида кўз юмилади.
  static double _blink(double t) => _keys(avaPhase(t, 4.2), const [(0, 1), (.90, 1), (.93, .08), (.96, 1), (1, 1)]);

  void _paintEyes(Canvas canvas, double t, {required Offset look, required double scale, required double height}) {
    final sy = _blink(t) * scale;
    final rr = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: 20, height: height), const Radius.circular(9));
    final glowRect = _eyeGlowRect(height);
    final glow = _eyeGlow(height);
    final fill = _eyeFill(height);
    for (final x in const [80.0, 120.0]) {
      canvas.save();
      canvas.translate(x + look.dx, 108 + look.dy);
      canvas.scale(scale, sy);
      canvas.drawOval(glowRect, glow);
      canvas.drawRRect(rr, fill);
      canvas.restore();
    }
  }

  static Shader _eyeShader(Rect r) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [AvaRobotColors.eyeTop, AvaRobotColors.eyeBottom],
      ).createShader(r);

  static Shader _earShader(Rect r, double opacity) => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          AvaRobotColors.earTop.withValues(alpha: opacity),
          AvaRobotColors.earBottom.withValues(alpha: opacity),
        ],
      ).createShader(r);

  @override
  bool shouldRepaint(AvaRobotPainter old) =>
      old.mood != mood ||
      old.time != time ||
      old.back != back ||
      old.yaw != yaw ||
      old.sway != sway ||
      old.laugh != laugh ||
      old.dropShadow != dropShadow ||
      old.sleepy != sleepy ||
      old.alert != alert ||
      old.live != live ||
      old.cue != cue;
}

/// Ер сояси (эга 2026-12-14: «остидаги соя Роботни сузиб юрганга ўхшатсин, соя шунга мос бўлсин»): роботдан пастда,
/// кўринадиган оралиқ билан, юмшоқ оч эллипс — робот ҳавода сузиб юргандек. Робот юқорида (тебраниш, сакраш, кулги)
/// — соя кичикроқ ва очроқ, пастда — каттароқ ва бироз тўқроқ ([avaGroundShadowScale], [avaGroundShadowAlpha]).
/// Ўлчамлар робот ўлчамига нисбатан; [kAvaShadowAlpha] — тинч турганда энг тўқ жойи (аввалги соя — 0,25).
const kAvaShadowAlpha = 0.16;
const kAvaShadowWidth = 0.62;
const kAvaShadowHeight = 0.12;

/// Соя маркази — робот тепасидан ўлчамнинг 1,03 қисми пастда (дубулға пасти — 0,88: тинч турганда ≈6–8 px оралиқ).
const kAvaShadowCenterY = 1.03;

/// Бош ҳар 1 px кўтарилганда соя шунча кичраяди ва очаради (12 px сакрашда ≈0,64 ўлчам, ≈0,46 тўқлик).
const kAvaShadowShrinkPerPx = 0.03;
const kAvaShadowFadePerPx = 0.045;

const _shadowMinScale = 0.55;
const _shadowMaxScale = 1.1;
const _shadowMinFactor = 0.3;
const _shadowMaxFactor = 1.15;

/// Бош тинч ҳолатидан [rise] px юқорида (манфий — пастда) бўлганда соя ўлчами (1 — тинч).
double avaGroundShadowScale(double rise) =>
    (1 - kAvaShadowShrinkPerPx * rise).clamp(_shadowMinScale, _shadowMaxScale).toDouble();

/// Бош тинч ҳолатидан [rise] px юқорида бўлганда соянинг энг тўқ жойи (алфа; тинч — [kAvaShadowAlpha]).
double avaGroundShadowAlpha(double rise) =>
    kAvaShadowAlpha * (1 - kAvaShadowFadePerPx * rise).clamp(_shadowMinFactor, _shadowMaxFactor);

/// Пуфакчадаги роботнинг ер сояси. Робот айланиши, қиялиги ва сакраши уни қимирлатмайди (ерда қолади) — пуфакча уни
/// шу ўзгаришлардан ташқарида жойлайди ([rectFor]). Бош ҳаракати — [motion], [mood], [laugh] дан ([avaRobotHeadDy]);
/// сакраш баландлиги — [elevation] (px); [fade] 0…1 — мўралаганда 0 (соя йўқ).
///
/// Тезкорлик: ўз қатламида ([RepaintBoundary]) — тебранишда фақат шу қатлам қайта чизилади; blur йўқ; бўёқлар
/// (тўқлик даражаси бўйича) бир марта яратилади — ҳар кадрда объект яратилмайди.
class AvaRobotGroundShadow extends StatelessWidget {
  const AvaRobotGroundShadow({
    super.key,
    required this.robotSize,
    required this.motion,
    this.mood = AvaRobotMood.idle,
    this.laugh,
    this.elevation = 0,
    this.fade = 1,
  });

  final double robotSize;
  final AvaRobotMotion motion;
  final AvaRobotMood mood;
  final ValueListenable<double>? laugh;

  /// Сакраш баландлиги (px, + — юқорига): соя ерда қолади, фақат кичраяди ва очаради.
  final double elevation;

  /// 0…1: мўралаганда 0.
  final double fade;

  /// Соя қутиси (энг катта соя шу ичида) — робот қутисининг чап-юқори бурчагига нисбатан.
  static Rect rectFor(double robotSize) => Rect.fromCenter(
        center: Offset(robotSize / 2, robotSize * kAvaShadowCenterY),
        width: robotSize * kAvaShadowWidth * _shadowMaxScale,
        height: robotSize * kAvaShadowHeight * _shadowMaxScale,
      );

  /// Бош тинч ҳолатидан неча px юқорида (сакраш + бош ҳаракати).
  double get _rise =>
      elevation -
      avaRobotHeadDy(motion.time.value, mood, robotSize, sway: motion.sway.value, laugh: laugh?.value ?? 0);

  /// Тест учун: ҳозирги соя — кўтарилиш (px), ўлчам ва энг тўқ жойи (алфа); чизувчи шундан чизади (тўқлик —
  /// 1/40 қадамли бўёқлардан).
  @visibleForTesting
  ({double rise, double scale, double alpha}) get debugShadow {
    final r = _rise;
    return (rise: r, scale: avaGroundShadowScale(r), alpha: avaGroundShadowAlpha(r) * fade.clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(size: rectFor(robotSize).size, painter: _AvaGroundShadowPainter(this)),
      );
}

class _AvaGroundShadowPainter extends CustomPainter {
  _AvaGroundShadowPainter(this.s) : super(repaint: Listenable.merge([s.motion.time, s.motion.sway, s.laugh]));

  final AvaRobotGroundShadow s;

  static const _unit = Rect.fromLTRB(-1, -1, 1, 1);
  static const _color = Color(0xFF1F2328);

  /// Марказдан четга юмшоқ сўниш (ер сояси профили).
  static const _stops = [0.0, 0.25, 0.5, 0.7, 0.85, 1.0];
  static const _weights = [1.0, 0.92, 0.65, 0.35, 0.12, 0.0];

  /// Тўқлик даражалари (0 … энг тўқ) — ҳар бири бир марта яратилади (ҳар кадрда шейдер йўқ).
  static const _levels = 40;
  static const _maxAlpha = kAvaShadowAlpha * _shadowMaxFactor;
  static final _paints = List<Paint?>.filled(_levels + 1, null);
  static Paint _paint(int level) => _paints[level] ??= Paint()
    ..shader = ui.Gradient.radial(
      Offset.zero,
      1,
      [for (final w in _weights) _color.withValues(alpha: _maxAlpha * level / _levels * w)],
      _stops,
    );

  @override
  void paint(Canvas canvas, Size size) {
    final rise = s._rise;
    final level = (avaGroundShadowAlpha(rise) * s.fade.clamp(0.0, 1.0) / _maxAlpha * _levels).round();
    if (level <= 0) return;
    final k = avaGroundShadowScale(rise) / _shadowMaxScale;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(size.width / 2 * k, size.height / 2 * k);
    canvas.drawOval(_unit, _paint(math.min(level, _levels)));
    canvas.restore();
  }

  /// Соя босилмайди (остидаги экранга ўтади).
  @override
  bool? hitTest(Offset position) => false;

  @override
  bool shouldRepaint(_AvaGroundShadowPainter old) =>
      old.s.elevation != s.elevation ||
      old.s.fade != s.fade ||
      old.s.mood != s.mood ||
      old.s.robotSize != s.robotSize ||
      !identical(old.s.motion, s.motion) ||
      !identical(old.s.laugh, s.laugh);
}

/// Мўралаганда экран четини ушлаб турган қўл (эга 2026-12-14, пуфакча v2): кафт экран ташқарисида, учта бармоқ
/// четдан ичкарига эгилиб чиқади. [fromRight] — ўнг четдаги қўл (бармоқлар чапга қарайди); чапдаги — кўзгудек.
/// Ранглар — қулоқ ранги ([AvaRobotColors.earTop] → [AvaRobotColors.earBottom]).
class AvaRobotHand extends StatelessWidget {
  const AvaRobotHand({super.key, required this.fromRight, this.size = 18});

  final bool fromRight;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size(size, size * 0.9),
        painter: _AvaRobotHandPainter(fromRight: fromRight),
      );
}

class _AvaRobotHandPainter extends CustomPainter {
  const _AvaRobotHandPainter({required this.fromRight});

  final bool fromRight;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    if (!fromRight) {
      // Чап чет — кўзгудек (бармоқлар ўнгга, экран ичига).
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    // 20 × 18 бирликда чизилади; бармоқлар чапда (экран ичида), кафт ўнгда (чет ортида).
    canvas.scale(size.width / 20, size.height / 18);
    final fill = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [AvaRobotColors.earTop, AvaRobotColors.earBottom],
      ).createShader(const Rect.fromLTWH(0, 0, 20, 18));
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = const Color(0xFF15181C);
    // Кафт (чет ортидан кўринган қисми) — юмалоқ.
    final palm = RRect.fromRectAndRadius(const Rect.fromLTWH(12, 0.5, 8, 17), const Radius.circular(5));
    canvas.drawRRect(palm, fill);
    // Учта калта бармоқ — четдан ичкарига эгилган (учлари юмалоқ).
    for (var i = 0; i < 3; i++) {
      final f = RRect.fromRectAndRadius(Rect.fromLTWH(4, 1.2 + i * 5.4, 10.5, 4.8), const Radius.circular(2.4));
      canvas.drawRRect(f, fill);
      canvas.drawRRect(f, edge);
    }
    // Бармоқ учидаги ялтироқ.
    final gloss = Paint()..color = const Color(0x4DFFFFFF);
    for (var i = 0; i < 3; i++) {
      canvas.drawCircle(Offset(6.2, 2.9 + i * 5.4), 1.0, gloss);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AvaRobotHandPainter old) => old.fromRight != fromRight;
}

/// Байрам қалпоғи (эга 2026-12-20, 5-банд; намунадаги `.hat`): бош тепасида кичик конус — пушти, оқ чизиқли,
/// учида оқ попук. Байрам куни (байрам саватчаси календаридан, янги ўқишсиз) пуфакча кўрсатади.
class AvaRobotPartyHat extends StatelessWidget {
  const AvaRobotPartyHat({super.key, this.size = 20});

  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size(size, size * 1.1), painter: const _AvaPartyHatPainter());
}

class _AvaPartyHatPainter extends CustomPainter {
  const _AvaPartyHatPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 20, size.height / 22);
    final cone = Path()
      ..moveTo(10, 3)
      ..lineTo(19, 21)
      ..lineTo(1, 21)
      ..close();
    canvas.drawPath(cone, Paint()..color = const Color(0xFFD6336C));
    canvas.save();
    canvas.clipPath(cone);
    final stripe = Paint()
      ..color = const Color(0xCCFFFFFF)
      ..strokeWidth = 2;
    for (final y in const [10.0, 16.0]) {
      canvas.drawLine(Offset(0, y + 3), Offset(20, y - 3), stripe);
    }
    canvas.restore();
    canvas.drawPath(
        cone,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = const Color(0xFF8E1F48));
    canvas.drawCircle(const Offset(10, 3), 2.8, Paint()..color = Colors.white);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AvaPartyHatPainter old) => false;
}

/// Силкитаётган кафт (эга 2026-12-20: «қулоқдан чиқмасин, билак/таёқча йўқ — танага уланмаган, ёнида сузиб турган
/// қўлқоп кафт»): дубулға рангидаги қўлқоп (бош бармоғи билан) ва пастида калта тўқ манжет ҳалқаси. Пастки ўрта нуқта —
/// силкитиш маркази. Эмодзи эмас — Android ва вебда бир хил чизилади. Қулоқлар жойида қолади.
class AvaRobotWaveHand extends StatelessWidget {
  const AvaRobotWaveHand({super.key, this.width = 20, this.mirror = false});

  final double width;

  /// Бош бармоқ ўнгда (роботнинг ўнг томонидаги кафт).
  final bool mirror;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size(width, width * 1.15), painter: _AvaWaveHandPainter(mirror: mirror));
}

class _AvaWaveHandPainter extends CustomPainter {
  const _AvaWaveHandPainter({required this.mirror});

  final bool mirror;

  static final _goldEdge = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.9
    ..color = AvaRobotColors.helmetEdge;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    if (mirror) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    // 20 × 23 бирликда: кафт (4…16, 1…17), бош бармоқ чапда, манжет ҳалқаси пастда (18…22).
    canvas.scale(size.width / 20, size.height / 23);
    final mitten = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [AvaRobotColors.helmetTop, AvaRobotColors.helmetBottom],
      ).createShader(const Rect.fromLTWH(1, 1, 16, 18));
    // Бош бармоқ — кафтдан олдин, остида.
    final thumb = Rect.fromCenter(center: const Offset(3.6, 11), width: 6, height: 9);
    canvas.save();
    canvas.translate(thumb.center.dx, thumb.center.dy);
    canvas.rotate(-0.5);
    canvas.translate(-thumb.center.dx, -thumb.center.dy);
    canvas.drawOval(thumb, mitten);
    canvas.drawOval(thumb, _goldEdge);
    canvas.restore();
    final palm = RRect.fromRectAndRadius(const Rect.fromLTWH(4, 1, 12.5, 16.5), const Radius.circular(6.25));
    canvas.drawRRect(palm, mitten);
    canvas.drawRRect(palm, _goldEdge);
    // Манжет ҳалқаси (танага уланмаган).
    final cuff = RRect.fromRectAndRadius(const Rect.fromLTWH(4.5, 17.5, 11.5, 4.5), const Radius.circular(2.25));
    canvas.drawRRect(cuff, Paint()..color = AvaRobotColors.earBottom);
    // Ялтироқ.
    canvas.drawCircle(const Offset(8, 5), 1.8, Paint()..color = const Color(0x8CFFFFFF));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AvaWaveHandPainter old) => old.mirror != mirror;
}
