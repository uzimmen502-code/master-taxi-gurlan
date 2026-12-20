import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart' show immutable, visibleForTesting;

import 'ava_robot_wander.dart' show AvaJumpPhase, kAvaWanderLandShare, kAvaWanderPushShare;

/// Жонли юз (эга 2026-12-20: «юрганида жонли қараш билан фойдаланувчига, экран марказига, турли бурчакларга
/// қарасин, кўзларини очиб юмушлари, сакраганда жонли чиқиши, кулишлар, кўзини юмиб очишлар, бир кўзини қисишлари
/// барчаси мужассам ва мультфильм қаҳрамонларидай жонли бўлсин») — соф мантиқ (тест учун; чизувчи —
/// `AvaRobotPainter`, вақт — роботнинг ўз тикери, қўшимча таймер йўқ).
///
/// Иккита мустақил йўлак, тасодифий (тестда — seed) ва чексиз (ҳар давра бошқача, такрорланмайди):
/// * қараш ([AvaGaze]): фойдаланувчига (тўғри), экран марказига, тўрт бурчакдан бирига; [kAvaGazeHoldMin]…
///   [kAvaGazeHoldMax] с ушлаб туради, кейин тез ([kAvaGazeSaccade]) бошқасига ўтади (кетма-кет бир хил эмас);
/// * ифода ([AvaFaceAct]): мижжа қоқиш, икки марта қоқиш, секин юмиб-очиш, бир кўзни қисиш, табассум, кулги — ораси
///   [kAvaFaceGapMin]…[kAvaFaceGapMax] с (мижжадан бошқаси кетма-кет такрорланмайди).
/// Сакраш ([AvaFaceCue.jump]): итарилишда кўзлар қисилган (зўр бериш), учишда катта очилган ва оғиз очиқ (завқ),
/// қўнишда кўз юмилиб-очилади, кейин [kAvaLandSmile] с табассум.

/// Қараш ушлаб туриш оралиғи (с) ва бир нуқтадан бошқасига ўтиш (с).
const kAvaGazeHoldMin = 0.7;
const kAvaGazeHoldMax = 2.6;
const kAvaGazeSaccade = 0.14;

/// Кўзларнинг энг катта силжиши (робот 200 бирлигида; аввалги «ўйлаш» қараши ±9).
const kAvaGazeMaxX = 9.0;
const kAvaGazeMaxY = 7.0;

/// Ифодалар ораси (с).
const kAvaFaceGapMin = 1.2;
const kAvaFaceGapMax = 4.2;

/// Қўнгандан кейин табассум (с).
const kAvaLandSmile = 0.9;

/// Учишда кўзлар катталашуви.
const kAvaJumpEyeScale = 1.18;

/// Қаёққа қарайди: фойдаланувчига (тўғри), экран марказига, бурчакларга.
enum AvaGaze { user, centre, topLeft, topRight, bottomLeft, bottomRight }

/// Ифода ва унинг асосий давомийлиги (с).
enum AvaFaceAct {
  blink(0.18),
  doubleBlink(0.46),
  slowBlink(1.1),
  winkLeft(0.6),
  winkRight(0.6),
  smile(1.8),
  laugh(1.0);

  const AvaFaceAct(this.seconds);
  final double seconds;
}

@immutable
class AvaFaceEvent {
  const AvaFaceEvent(this.act, this.t0, this.t1);
  final AvaFaceAct act;
  final double t0;
  final double t1;

  @override
  String toString() => 'AvaFaceEvent(${act.name}, $t0…$t1)';
}

@immutable
class AvaGazeHold {
  const AvaGazeHold(this.gaze, this.t0, this.t1);
  final AvaGaze gaze;
  final double t0;
  final double t1;
}

/// Пуфакчадан (юриш) келадиган ишора: робот маркази экранда ([where], экран марказига нисбатан −1…1 ҳар ўқда),
/// қиялиги ([tilt], радиан — юз шу бурчакда чизилади), сакраш қисми ([jump], [jumpT] 0…1, йўналиш [jumpDir]
/// −1 чапга / +1 ўнгга) ва деворга қўнганидан бери ўтган вақт ([sinceLand], с).
@immutable
class AvaFaceCue {
  const AvaFaceCue({
    this.where = Offset.zero,
    this.tilt = 0,
    this.jump,
    this.jumpT = 0,
    this.jumpDir = 0,
    this.sinceLand = double.infinity,
  });

  final Offset where;
  final double tilt;
  final AvaJumpPhase? jump;
  final double jumpT;
  final double jumpDir;
  final double sinceLand;
}

/// Бир лаҳзадаги юз: кўзлар силжиши ([look], 200 бирликда), очиқлиги ([left], [right]: 0 юмуқ … 1 очиқ),
/// катталиги ([eyeScale]), табассум ([smile] 0…1), очиқ оғиз ([mouthOpen] 0…1) ва кулаётган кўзлар ([arcEyes], ^ ^).
@immutable
class AvaLiveFace {
  const AvaLiveFace({
    this.look = Offset.zero,
    this.left = 1,
    this.right = 1,
    this.eyeScale = 1,
    this.smile = 0,
    this.mouthOpen = 0,
    this.arcEyes = false,
  });

  /// Оддий юз (тўғри қарайди, кўзлар очиқ, оғиз йўқ) — «анимацияни камайтириш»да ҳам шу.
  static const neutral = AvaLiveFace();

  final Offset look;
  final double left;
  final double right;
  final double eyeScale;
  final double smile;
  final double mouthOpen;
  final bool arcEyes;

  @override
  bool operator ==(Object other) =>
      other is AvaLiveFace &&
      other.look == look &&
      other.left == left &&
      other.right == right &&
      other.eyeScale == eyeScale &&
      other.smile == smile &&
      other.mouthOpen == mouthOpen &&
      other.arcEyes == arcEyes;

  @override
  int get hashCode => Object.hash(look, left, right, eyeScale, smile, mouthOpen, arcEyes);

  @override
  String toString() => 'AvaLiveFace(look: $look, l: $left, r: $right, x$eyeScale, smile: $smile, mouth: $mouthOpen'
      '${arcEyes ? ', ^ ^' : ''})';
}

double _ease(double x) => 0.5 - 0.5 * math.cos(math.pi * x.clamp(0.0, 1.0));

/// Калит нуқталар орасида силлиқ ўтиш: [stops] — (фаза, қиймат), фаза ўсиш тартибида.
double _seg(double p, List<(double, double)> stops) {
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

double _lerp(double a, double b, double r) => a + (b - a) * r;

/// Кейинги қараш: [from] дан [kAvaGazeHoldMin]…[kAvaGazeHoldMax] с; [last] дан бошқа (фойдаланувчи 30 %, марказ
/// 26 %, ҳар бурчак 11 %).
AvaGazeHold avaNextGaze(math.Random rng, double from, AvaGaze? last) {
  AvaGaze pick() {
    final r = rng.nextDouble();
    if (r < 0.30) return AvaGaze.user;
    if (r < 0.56) return AvaGaze.centre;
    if (r < 0.67) return AvaGaze.topLeft;
    if (r < 0.78) return AvaGaze.topRight;
    if (r < 0.89) return AvaGaze.bottomLeft;
    return AvaGaze.bottomRight;
  }

  var g = pick();
  for (var i = 0; i < 4 && g == last; i++) {
    g = pick();
  }
  if (g == last) g = AvaGaze.values[(g.index + 1) % AvaGaze.values.length];
  return AvaGazeHold(g, from, from + _lerp(kAvaGazeHoldMin, kAvaGazeHoldMax, rng.nextDouble()));
}

/// Кейинги ифода: [after] дан [kAvaFaceGapMin]…[kAvaFaceGapMax] с кейин; мижжа 44 %, икки марта 10 %, секин 8 %,
/// кўз қисиш 12 % (чап/ўнг), табассум 16 %, кулги 10 %. [last] (мижжадан бошқаси) кетма-кет такрорланмайди —
/// ўрнига мижжа.
AvaFaceEvent avaNextFaceAct(math.Random rng, double after, AvaFaceAct? last) {
  final start = after + _lerp(kAvaFaceGapMin, kAvaFaceGapMax, rng.nextDouble());
  final r = rng.nextDouble();
  var act = r < 0.44
      ? AvaFaceAct.blink
      : r < 0.54
          ? AvaFaceAct.doubleBlink
          : r < 0.62
              ? AvaFaceAct.slowBlink
              : r < 0.68
                  ? AvaFaceAct.winkLeft
                  : r < 0.74
                      ? AvaFaceAct.winkRight
                      : r < 0.90
                          ? AvaFaceAct.smile
                          : AvaFaceAct.laugh;
  if (act == last && act != AvaFaceAct.blink) act = AvaFaceAct.blink;
  final k = act == AvaFaceAct.smile || act == AvaFaceAct.slowBlink ? _lerp(0.8, 1.3, rng.nextDouble()) : 1.0;
  return AvaFaceEvent(act, start, start + act.seconds * k);
}

/// [gaze] нуқтасига қараш учун кўзлар силжиши (200 бирликда): робот [where] да (экран марказига нисбатан −1…1),
/// юз [tilt] бурчакда чизилади (силжиш шунга тескари бурилади — экранда тўғри нуқтага қарайди). Фойдаланувчига ёки
/// нуқта жуда яқин бўлса — тўғри.
Offset avaGazeLook(AvaGaze gaze, Offset where, [double tilt = 0]) {
  final Offset target;
  switch (gaze) {
    case AvaGaze.user:
      return Offset.zero;
    case AvaGaze.centre:
      target = Offset.zero;
    case AvaGaze.topLeft:
      target = const Offset(-1, -1);
    case AvaGaze.topRight:
      target = const Offset(1, -1);
    case AvaGaze.bottomLeft:
      target = const Offset(-1, 1);
    case AvaGaze.bottomRight:
      target = const Offset(1, 1);
  }
  var d = target - where;
  final len = d.distance;
  if (len < 0.2) return Offset.zero;
  d = d / len;
  if (tilt != 0) {
    final c = math.cos(-tilt), s = math.sin(-tilt);
    d = Offset(d.dx * c - d.dy * s, d.dx * s + d.dy * c);
  }
  return Offset(d.dx * kAvaGazeMaxX, d.dy * kAvaGazeMaxY);
}

/// [act] ифодасининг [u] (0…1) пайтидаги юзи, кўзлар [look] га қараган.
AvaLiveFace avaActFace(AvaFaceAct act, double u, Offset look) {
  switch (act) {
    case AvaFaceAct.blink:
      final o = _seg(u, const [(0, 1), (.4, .04), (.6, .04), (1, 1)]);
      return AvaLiveFace(look: look, left: o, right: o);
    case AvaFaceAct.doubleBlink:
      final o = _seg(u, const [(0, 1), (.18, .04), (.34, 1), (.56, 1), (.74, .04), (1, 1)]);
      return AvaLiveFace(look: look, left: o, right: o);
    case AvaFaceAct.slowBlink:
      final o = _seg(u, const [(0, 1), (.38, .04), (.62, .04), (1, 1)]);
      return AvaLiveFace(look: look, left: o, right: o);
    case AvaFaceAct.winkLeft:
    case AvaFaceAct.winkRight:
      final w = _seg(u, const [(0, 1), (.2, 0), (.75, 0), (1, 1)]);
      final grin = _seg(u, const [(0, 0), (.2, .8), (.75, .8), (1, 0)]);
      final other = 1 - 0.12 * grin;
      final left = act == AvaFaceAct.winkLeft;
      return AvaLiveFace(look: look, left: left ? w : other, right: left ? other : w, smile: grin);
    case AvaFaceAct.smile:
      final s = _seg(u, const [(0, 0), (.2, 1), (.8, 1), (1, 0)]);
      return AvaLiveFace(look: look, left: 1 - 0.28 * s, right: 1 - 0.28 * s, smile: s);
    case AvaFaceAct.laugh:
      final k = _seg(u, const [(0, 0), (.12, 1), (.86, 1), (1, 0)]);
      final ha = 0.45 + 0.55 * math.sin(3 * math.pi * u).abs();
      return AvaLiveFace(look: look * 0.4, smile: k, mouthOpen: k * ha, arcEyes: k > 0.5);
  }
}

/// Сакраш юзи: итарилишда кўзлар қисилган ва бораётган томонга қарайди; учишда катта очилган, оғиз очиқ (завқ);
/// қўнишда кўз юмилиб-очилади ва табассум бошланади. [jumpT] — сакраш ичидаги фаза 0…1, [dir] — йўналиш.
AvaLiveFace avaJumpFace(AvaJumpPhase phase, double jumpT, double dir) {
  final toward = Offset(dir.sign * kAvaGazeMaxX, -2);
  switch (phase) {
    case AvaJumpPhase.push:
      final u = (jumpT / kAvaWanderPushShare).clamp(0.0, 1.0);
      final o = 1 - 0.45 * _seg(u, const [(0, 0), (.4, 1), (1, 1)]);
      return AvaLiveFace(look: toward, left: o, right: o, smile: 0.25);
    case AvaJumpPhase.flight:
      return AvaLiveFace(
          look: Offset(toward.dx * 0.6, -4), eyeScale: kAvaJumpEyeScale, smile: 1, mouthOpen: 0.75);
    case AvaJumpPhase.land:
      final u = ((jumpT - (1 - kAvaWanderLandShare)) / kAvaWanderLandShare).clamp(0.0, 1.0);
      final o = _seg(u, const [(0, 1), (.4, .12), (1, .8)]);
      return AvaLiveFace(left: o, right: o, smile: u);
  }
}

/// Жонли юз режиссёри: вақт ([faceAt] нинг `t`и — роботнинг тикер сонияси) бўйича қараш ва ифодаларни тасодифий
/// (берилган [math.Random] — тестда seed) режалаштиради; олдинга фақат [_horizon] с, эскилари ташланади (хотира
/// ўсмайди). Вақт орқага кетса (тикер қайта бошланди) — режа шу пайтдан янгидан (бошқача) тузилади.
class AvaFaceDirector {
  AvaFaceDirector([math.Random? random]) {
    final r = random ?? math.Random();
    // Вебда ҳам хавфсиз чегара (1 << 32 вебда 0 бўлади).
    _gazeRng = math.Random(r.nextInt(0x7fffffff));
    _actRng = math.Random(r.nextInt(0x7fffffff));
  }

  late final math.Random _gazeRng;
  late final math.Random _actRng;
  final _gazes = <AvaGazeHold>[];
  final _acts = <AvaFaceEvent>[];
  double _actEnd = 0;
  AvaFaceAct? _lastAct;
  double _last = double.negativeInfinity;

  static const _horizon = 6.0;
  static const _keep = 2.0;

  /// Тест учун: ҳозир режадаги ифодалар ва қарашлар ([t] гача тузилган).
  @visibleForTesting
  List<AvaFaceEvent> debugActs(double t) {
    _ensure(t);
    return List.unmodifiable(_acts);
  }

  @visibleForTesting
  List<AvaGazeHold> debugGazes(double t) {
    _ensure(t);
    return List.unmodifiable(_gazes);
  }

  void _reset(double t) {
    _gazes
      ..clear()
      // Бошида — фойдаланувчига қарайди.
      ..add(AvaGazeHold(AvaGaze.user, t, t + _lerp(kAvaGazeHoldMin, kAvaGazeHoldMax, _gazeRng.nextDouble())));
    _acts.clear();
    _actEnd = t;
    _lastAct = null;
  }

  void _ensure(double t) {
    if (_gazes.isEmpty || t < _last - 1e-6 || t > _gazes.last.t1 + 30) _reset(t);
    _last = t;
    while (_gazes.last.t1 < t + _horizon) {
      final g = _gazes.last;
      _gazes.add(avaNextGaze(_gazeRng, g.t1, g.gaze));
    }
    while (_actEnd < t + _horizon) {
      final e = avaNextFaceAct(_actRng, _actEnd, _lastAct);
      _acts.add(e);
      _actEnd = e.t1;
      _lastAct = e.act;
    }
    _acts.removeWhere((e) => e.t1 < t - _keep);
    while (_gazes.length > 2 && _gazes[1].t1 < t - _keep) {
      _gazes.removeAt(0);
    }
  }

  Offset _look(double t, AvaFaceCue cue) {
    for (var i = 0; i < _gazes.length; i++) {
      final h = _gazes[i];
      if (t > h.t1) continue;
      final to = avaGazeLook(h.gaze, cue.where, cue.tilt);
      if (i == 0 || t - h.t0 >= kAvaGazeSaccade) return to;
      final from = avaGazeLook(_gazes[i - 1].gaze, cue.where, cue.tilt);
      return Offset.lerp(from, to, _ease((t - h.t0) / kAvaGazeSaccade))!;
    }
    return Offset.zero;
  }

  /// [t] (с) пайтидаги юз; [cue] — пуфакчадан (жойи, сакраш, қўниш).
  AvaLiveFace faceAt(double t, [AvaFaceCue cue = const AvaFaceCue()]) {
    _ensure(t);
    final jump = cue.jump;
    if (jump != null) return avaJumpFace(jump, cue.jumpT, cue.jumpDir);
    final look = _look(t, cue);
    var f = AvaLiveFace(look: look);
    for (final e in _acts) {
      if (t >= e.t0 && t <= e.t1) {
        f = avaActFace(e.act, (t - e.t0) / (e.t1 - e.t0), look);
        break;
      }
    }
    if (cue.sinceLand < kAvaLandSmile) {
      final s = _seg(cue.sinceLand / kAvaLandSmile, const [(0, 1), (.6, 1), (1, 0)]);
      if (s > f.smile && !f.arcEyes) {
        f = AvaLiveFace(
          look: f.look,
          left: math.min(f.left, 1 - 0.25 * s),
          right: math.min(f.right, 1 - 0.25 * s),
          eyeScale: f.eyeScale,
          smile: s,
          mouthOpen: f.mouthOpen,
        );
      }
    }
    return f;
  }
}
