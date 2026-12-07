import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import 'tv_player_pool.dart';

/// AVAGram устида варақ/диалог очилганда жорий клипни ПАУЗАДА ушлаб туриш ва ёпилганда ўша жойидан давом
/// эттириш (эга 2026-12-07: «ўша жойидан давом этсин»). Аввал ҳар қандай варақ плеерни бўшатарди — видео
/// бошидан бошланарди.
///
/// Хотира: ушлаб турилганда pool'да фақат жорий клип плеери қолади (NEXT prefetch бўшатилади) — яъни ≤1
/// ExoPlayer (умумий чегара [TvPlayerPool.maxReady] = 2 бузилмайди). Плеерлар барибир бўшатилса (хотира
/// етишмаса, варақ ичидан тўлиқ экран очилса) — [released] позицияни эслаб қолади ва янги плеер шу жойга
/// ўтказилади ([takeResumePoint]).
class TvHeldPlayback {
  VideoPlayerController? _ctrl;
  String _url = '';
  bool _resumePlay = false;
  String _seekUrl = '';
  Duration _seekTo = Duration.zero;
  bool _seekPlay = true;

  /// Ҳозир паузада ушлаб турилган плеер борми.
  bool get isHolding => _ctrl != null;

  /// Варақ/диалог очилди: [url] плеери сақланади (пауза, овозсиз), қолганлари бўшатилади.
  /// [userPaused] — фойдаланувчи видеони ўзи тўхтатган эди: ёпилганда ҳам тўхтаганича қолади.
  Future<void> hold(TvPlayerPool pool, String url, {bool userPaused = false}) async {
    final ctrl = url.isEmpty ? null : pool[url];
    final ok = ctrl != null && ctrl.value.isInitialized;
    _ctrl = ok ? ctrl : null;
    _url = ok ? url : '';
    _resumePlay = ok && !userPaused;
    // Жорий клип ҳали тайёрланаётган бўлса ҳам сақланади (бекор қилинмайди) — ёпилганда тайёр плеер ишлатилади.
    pool.markWanted([if (url.isNotEmpty) url]);
    pool.pauseAll();
    await pool.evictUnwanted();
  }

  /// Варақ ёпилди. `true` — ўша плеер ўша жойидан давом этди (ёки фойдаланувчи паузаси сақланди);
  /// `false` — ушлаб турилган плеер йўқ/алмашган, чақирувчи клипни одатдагидек қайта ишга туширади.
  bool resume(TvPlayerPool pool, String url) {
    final ctrl = _ctrl;
    final heldUrl = _url;
    final play = _resumePlay;
    _ctrl = null;
    _url = '';
    _resumePlay = false;
    if (ctrl == null || url.isEmpty || url != heldUrl) return false;
    // Pool плеерни бўшатиб (ёки бошқа экран учун қайта яратиб) улгурган бўлса — бу плеер энди ишлатилмайди.
    if (!identical(pool[url], ctrl) || !ctrl.value.isInitialized) return false;
    if (play) unawaited(_play(pool, ctrl));
    return true;
  }

  static Future<void> _play(TvPlayerPool pool, VideoPlayerController ctrl) async {
    try {
      await pool.applyOutputVolume(ctrl, muted: false);
      await ctrl.play();
    } catch (e) {
      // Шу орада бўшатилган (dispose) бўлиши мумкин — тўхтатадиган нарса ҳам йўқ.
      debugPrint('[TvHeldPlayback] resume race (disposed?): $e');
    }
  }

  /// Плеерлар барибир бўшатиляпти. [keepPosition] — варақ ҳали очиқ (хотира етишмади, варақ ичидан тўлиқ
  /// экран очилди): ушлаб турилган клип позицияси эслаб қолинади, қайтганда янги плеер шу жойга ўтади.
  /// Таб алмашиш / илова фонга кетишда `false` — у ерда хатти-ҳаракат ўзгармайди.
  void released({required bool keepPosition}) {
    final ctrl = _ctrl;
    if (keepPosition && ctrl != null && ctrl.value.isInitialized && ctrl.value.position > Duration.zero) {
      _seekUrl = _url;
      _seekTo = ctrl.value.position;
      // Фойдаланувчи ўзи тўхтатган бўлса — янги плеер ҳам шу жойда ТЎХТАГАНИЧА қолади.
      _seekPlay = _resumePlay;
    } else if (!keepPosition) {
      _clearSeek();
    }
    _ctrl = null;
    _url = '';
    _resumePlay = false;
  }

  /// Тўлиқ экран очилиш олдидан (эга 2026-12-07): ўйнаётган/тўхтатилган [ctrl] позицияси эслаб қолинади —
  /// қайтганда янги плеер шу жойдан, фойдаланувчи ўзи тўхтатган бўлса ([userPaused]) — паузада.
  /// Паузада ушлаб турилган плеер бўлса, унинг ҳолати ([released] каби) устун.
  void remember(String url, VideoPlayerController? ctrl, {required bool userPaused}) {
    final held = _ctrl;
    if (held != null && identical(held, ctrl)) {
      released(keepPosition: true);
      return;
    }
    if (url.isEmpty || ctrl == null || !ctrl.value.isInitialized || ctrl.value.position <= Duration.zero) return;
    _seekUrl = url;
    _seekTo = ctrl.value.position;
    _seekPlay = !userPaused;
  }

  /// Клип қайта ишга туширилаётганда: шу [url] учун эслаб қолинган позиция ва ўйнатиш керакми
  /// (`play == false` — фойдаланувчи паузаси сақланади), ёки `null`. Бошқа клип — эслаб қолингани ташланади.
  /// Ўчирмайди: қўлланганидан кейин [clearResumePoint] (иккинчи `_activate` биринчисини бекор қилса ҳам йўқолмасин).
  ({Duration position, bool play})? peekResumePoint(String url) {
    if (_seekUrl.isEmpty) return null;
    if (_seekUrl != url || _seekTo <= Duration.zero) {
      _clearSeek();
      return null;
    }
    return (position: _seekTo, play: _seekPlay);
  }

  void clearResumePoint() => _clearSeek();

  /// [peekResumePoint] + [clearResumePoint].
  ({Duration position, bool play})? takeResumePoint(String url) {
    final r = peekResumePoint(url);
    _clearSeek();
    return r;
  }

  void _clearSeek() {
    _seekUrl = '';
    _seekTo = Duration.zero;
    _seekPlay = true;
  }
}
