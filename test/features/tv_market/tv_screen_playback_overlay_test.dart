import 'dart:async';

import 'package:ava_gurlan/core/navigation/app_route_observer.dart';
import 'package:ava_gurlan/core/navigation/tab_visibility.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_held_playback.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_player_pool.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_screen_playback.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Эга 2026-12-07: AVAGram устида варақ/диалог очилса видео ТЎХТАЙДИ ва ёпилганда ЎША ЖОЙИДАН давом этади
/// (аввал плеер бўшатилиб, видео бошидан бошланарди). Тўлиқ экран / таб яшириш / фонга кетиш — аввалгидек
/// бўшатиш. Харнесс `TvMarketFeedScreen`даги чақирувларни айнан такрорлайди (mixin + [TvHeldPlayback] + умумий
/// pool); реал ExoPlayer ўрнида [_FakePlatform].
const _a = 'https://cdn.example/clips/a/master.m3u8';
const _b = 'https://cdn.example/clips/b/master.m3u8';
const _pos = Duration(seconds: 5);

class _Feed extends StatefulWidget {
  const _Feed(this.log);
  final List<String> log;

  @override
  State<_Feed> createState() => _FeedState();
}

class _FeedState extends State<_Feed> with WidgetsBindingObserver, RouteAware, TvScreenPlayback {
  final held = TvHeldPlayback();
  TvPlayerPool get pool => TvPlayerPool.shared;

  @override
  void initState() {
    super.initState();
    tvBindPlayback();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    tvSubscribeRoute();
  }

  @override
  void dispose() {
    tvUnbindPlayback();
    super.dispose();
  }

  /// `_activate`нинг pool қисми + NEXT prefetch (`_prefetchAfterHealthy` → `retain`).
  Future<void> startClip() async {
    final resumeAt = held.takeResumePoint(_a);
    final keepPaused = resumeAt != null && !resumeAt.play;
    pool.markWanted([_a, _b]);
    pool.pauseAllExcept(_a);
    final ctrl = await pool.prepare(_a);
    if (ctrl == null || !tvCanPlay) return;
    if (resumeAt != null) await ctrl.seekTo(resumeAt.position);
    if (!keepPaused) {
      await pool.applyOutputVolume(ctrl, muted: false);
      await ctrl.play();
    }
    await pool.retain([_a, _b]);
  }

  @override
  void tvOnPlaybackBlocked() {
    widget.log.add('blocked');
    final c = pool[_a];
    held.remember(_a, c, userPaused: c != null && c.value.isInitialized && !c.value.isPlaying);
    held.released(keepPosition: true);
    unawaited(pool.releaseAll());
  }

  @override
  void tvOnPlaybackPaused() {
    widget.log.add('paused');
    final c = pool[_a];
    final userPaused = c != null && c.value.isInitialized && !c.value.isPlaying;
    unawaited(held.hold(pool, _a, userPaused: userPaused));
  }

  @override
  void tvOnPlaybackAllowed() {
    if (held.resume(pool, _a)) {
      widget.log.add('resumed');
      return;
    }
    widget.log.add('activate');
    unawaited(startClip());
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakePlatform fake;
  final pool = TvPlayerPool.shared;

  setUp(() async {
    fake = _FakePlatform();
    VideoPlayerPlatform.instance = fake;
    unawaited(pool.releaseAll()); // эски (бошқа тест zone'идаги) плеерларни кутмасдан
  });

  /// ExoPlayer dispose (fake платформада ҳам) реал event loop'да тугайди — fake вақт + қисқа реал кутиш.
  /// `releaseAll` плеерларни кетма-кет dispose қилади — ҳар бири алоҳида реал навбат талаб қилади (бир марта
  /// кутиш иккинчи плеерга етмасди), шунинг учун бир неча айланиш.
  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
    }
  }

  Future<_FeedState> start(WidgetTester tester, List<String> log, {ValueNotifier<bool>? visible}) async {
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [appRouteObserver],
      home: visible == null
          ? _Feed(log)
          : ValueListenableBuilder<bool>(
              valueListenable: visible,
              builder: (_, v, __) => TabVisibility(visible: v, child: _Feed(log)),
            ),
    ));
    final state = tester.state<_FeedState>(find.byType(_Feed));
    unawaited(state.startClip());
    await settle(tester);
    final ctrl = pool[_a]!;
    expect(ctrl.value.isPlaying, isTrue);
    expect(pool[_b], isNotNull, reason: 'NEXT prefetch тайёр');
    await ctrl.seekTo(_pos); // 5 сония кўрилди
    await tester.pump();
    return state;
  }

  Future<void> finish(WidgetTester tester) async {
    // Fake zone'да яратилган плеерларни реал zone'да (runAsync) кутиш deadlock берарди — fake + реал навбат билан.
    unawaited(pool.releaseAll());
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  }

  BuildContext ctx(WidgetTester tester) => tester.element(find.byType(_Feed));

  void openSheet(WidgetTester tester) =>
      unawaited(showModalBottomSheet<void>(context: ctx(tester), builder: (_) => const SizedBox(height: 200)));

  testWidgets('варақ очилди — пауза, плеер ва позиция сақланади; ёпилди — ўша жойидан давом', (tester) async {
    final log = <String>[];
    await start(tester, log);
    final ctrl = pool[_a]!;
    final idA = fake.idOf(_a);
    final created = fake.created;

    openSheet(tester);
    await settle(tester);
    expect(log, ['paused']);
    expect(identical(pool[_a], ctrl), isTrue, reason: 'плеер бўшатилмади');
    expect(ctrl.value.isPlaying, isFalse);
    expect(ctrl.value.volume, 0);
    expect(ctrl.value.position, _pos);
    expect(fake.disposed, isNot(contains(idA)));
    expect(pool[_b], isNull, reason: 'варақ очиқ пайтда NEXT prefetch бўшатилади');
    expect(fake.alive, 1, reason: 'варақ очиқ — фақат 1 ExoPlayer');

    Navigator.of(ctx(tester)).pop();
    await settle(tester);
    expect(log, ['paused', 'resumed']);
    expect(identical(pool[_a], ctrl), isTrue);
    expect(ctrl.value.isPlaying, isTrue);
    expect(ctrl.value.volume, 1);
    expect(ctrl.value.position, _pos, reason: 'бошидан эмас — ўша жойидан');
    expect(fake.created, created, reason: 'янги плеер яратилмади');
    await finish(tester);
  });

  testWidgets('фойдаланувчи ўзи тўхтатган видео варақ ёпилгач ҳам тўхтаганича қолади', (tester) async {
    final log = <String>[];
    await start(tester, log);
    final ctrl = pool[_a]!;
    await tester.runAsync(ctrl.pause);
    openSheet(tester);
    await settle(tester);
    Navigator.of(ctx(tester)).pop();
    await settle(tester);
    expect(log, ['paused', 'resumed']);
    expect(identical(pool[_a], ctrl), isTrue);
    expect(ctrl.value.isPlaying, isFalse);
    expect(ctrl.value.position, _pos);
    await finish(tester);
  });

  testWidgets('варақ устида диалог (икки қават) — пауза давом этади, охиргиси ёпилгандагина давом', (tester) async {
    final log = <String>[];
    await start(tester, log);
    final ctrl = pool[_a]!;
    openSheet(tester);
    await settle(tester);
    // Изоҳни ўчириш тасдиғи каби — варақ ичидан диалог.
    final sheetCtx = tester.element(find.byType(BottomSheet));
    unawaited(showDialog<void>(context: sheetCtx, builder: (_) => const AlertDialog(content: Text('?'))));
    await settle(tester);
    expect(log, ['paused']);
    expect(identical(pool[_a], ctrl), isTrue);
    expect(ctrl.value.isPlaying, isFalse);

    Navigator.of(tester.element(find.byType(AlertDialog))).pop();
    await settle(tester);
    expect(log, ['paused'], reason: 'варақ ҳали очиқ');
    expect(ctrl.value.isPlaying, isFalse);

    Navigator.of(ctx(tester)).pop();
    await settle(tester);
    expect(log, ['paused', 'resumed']);
    expect(ctrl.value.isPlaying, isTrue);
    expect(ctrl.value.position, _pos);
    await finish(tester);
  });

  testWidgets('тўлиқ экран (route push) — плеерлар бўшатилади (аввалгидек); қайтганда қайта ишга тушади', (tester) async {
    final log = <String>[];
    await start(tester, log);
    final idA = fake.idOf(_a);
    unawaited(Navigator.of(ctx(tester)).push(MaterialPageRoute<void>(builder: (_) => const Scaffold())));
    await settle(tester);
    expect(log, ['blocked']);
    expect(pool[_a], isNull);
    expect(fake.disposed, contains(idA));
    expect(fake.alive, 0);

    Navigator.of(tester.element(find.byType(Scaffold))).pop();
    await settle(tester);
    expect(log, ['blocked', 'activate']);
    expect(pool[_a]!.value.isPlaying, isTrue);
    expect(pool[_a]!.value.position, _pos, reason: 'тўлиқ экрандан кейин — бошидан эмас, ўша жойидан (эга 2026-12-07)');
    await finish(tester);
  });

  testWidgets('ўзи тўхтатган + тўлиқ экран — қайтганда ўша жойда ва ТЎХТАГАНИЧА (бошидан эмас, ўзи ўйнамайди)',
      (tester) async {
    final log = <String>[];
    await start(tester, log);
    await tester.runAsync(pool[_a]!.pause);
    unawaited(Navigator.of(ctx(tester)).push(MaterialPageRoute<void>(builder: (_) => const Scaffold())));
    await settle(tester);
    expect(log, ['blocked']);
    expect(pool[_a], isNull);

    Navigator.of(tester.element(find.byType(Scaffold))).pop();
    await settle(tester);
    expect(log, ['blocked', 'activate']);
    expect(pool[_a]!.value.position, _pos);
    expect(pool[_a]!.value.isPlaying, isFalse, reason: 'фойдаланувчи паузаси сақланади');
    await finish(tester);
  });

  testWidgets('ўзи тўхтатган + фонга кетди / таб яширилди — қайтганда ўша жойда ва ТЎХТАГАНИЧА', (tester) async {
    final log = <String>[];
    final visible = ValueNotifier<bool>(true);
    addTearDown(visible.dispose);
    await start(tester, log, visible: visible);
    await tester.runAsync(pool[_a]!.pause);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await settle(tester);
    expect(fake.alive, 0, reason: 'фонда плеер ушлаб турилмайди (хотира)');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(pool[_a]!.value.position, _pos);
    expect(pool[_a]!.value.isPlaying, isFalse);

    visible.value = false;
    await settle(tester);
    expect(fake.alive, 0);
    visible.value = true;
    await settle(tester);
    expect(pool[_a]!.value.position, _pos);
    expect(pool[_a]!.value.isPlaying, isFalse, reason: 'пауза таб алмашгандан кейин ҳам сақланади');
    await finish(tester);
  });

  testWidgets('тўлиқ экрандан қайтгач позиция бир марта қўлланади — кейинги ишга тушириш бошидан', (tester) async {
    final log = <String>[];
    await start(tester, log);
    unawaited(Navigator.of(ctx(tester)).push(MaterialPageRoute<void>(builder: (_) => const Scaffold())));
    await settle(tester);
    Navigator.of(tester.element(find.byType(Scaffold))).pop();
    await settle(tester);
    expect(pool[_a]!.value.position, _pos);
    expect(tester.state<_FeedState>(find.byType(_Feed)).held.peekResumePoint(_a), isNull, reason: 'эскирган позиция қолмайди');
    await finish(tester);
  });

  testWidgets('варақ ичидан тўлиқ экран очилди — бўшатилади; ҳаммаси ёпилгач ўша жойидан (seek)', (tester) async {
    final log = <String>[];
    await start(tester, log);
    openSheet(tester);
    await settle(tester);
    final sheetCtx = tester.element(find.byType(BottomSheet));
    unawaited(Navigator.of(sheetCtx).push(MaterialPageRoute<void>(builder: (_) => const Scaffold())));
    await settle(tester);
    expect(log, ['paused', 'blocked']);
    expect(pool[_a], isNull);
    expect(fake.alive, 0, reason: 'устида тўлиқ экран — плеер ушлаб турилмайди');

    Navigator.of(tester.element(find.byType(Scaffold))).pop();
    await settle(tester);
    expect(log, ['paused', 'blocked'], reason: 'варақ ҳали очиқ — ижро йўқ');
    expect(pool[_a], isNull);

    Navigator.of(ctx(tester)).pop();
    await settle(tester);
    expect(log, ['paused', 'blocked', 'activate']);
    expect(pool[_a]!.value.isPlaying, isTrue);
    expect(pool[_a]!.value.position, _pos, reason: 'янги плеер ўша жойга ўтказилди');
    await finish(tester);
  });

  testWidgets('таб яширилди — бўшатилади, позиция эслаб қолинади', (tester) async {
    final log = <String>[];
    final visible = ValueNotifier<bool>(true);
    addTearDown(visible.dispose);
    await start(tester, log, visible: visible);
    visible.value = false;
    await settle(tester);
    expect(log, ['blocked']);
    expect(pool[_a], isNull);
    expect(fake.alive, 0);

    visible.value = true;
    await settle(tester);
    expect(log, ['blocked', 'activate']);
    expect(pool[_a]!.value.position, _pos, reason: 'таб қайтгач — ўша жойидан (эга 2026-12-07)');
    await finish(tester);
  });

  testWidgets('хотира етишмаса: ўйнаётганга тегилмайди; варақ очиқ бўлса бўшатилади ва ўша жойидан', (tester) async {
    final log = <String>[];
    await start(tester, log);
    tester.binding.handleMemoryPressure();
    await tester.pump();
    expect(log, isEmpty, reason: 'ўйнаётган видео бўшатилмайди');
    expect(pool[_a], isNotNull);

    openSheet(tester);
    await settle(tester);
    tester.binding.handleMemoryPressure();
    await settle(tester);
    expect(log, ['paused', 'blocked']);
    expect(fake.alive, 0);

    Navigator.of(ctx(tester)).pop();
    await settle(tester);
    expect(log, ['paused', 'blocked', 'activate']);
    expect(pool[_a]!.value.position, _pos);
    await finish(tester);
  });

  testWidgets('ўзи тўхтатган + варақ очиқда хотира етишмади — янги плеер ўша жойда, лекин ТЎХТАГАНИЧА', (tester) async {
    final log = <String>[];
    await start(tester, log);
    await tester.runAsync(pool[_a]!.pause);
    openSheet(tester);
    await settle(tester);
    tester.binding.handleMemoryPressure();
    await settle(tester);
    expect(log, ['paused', 'blocked']);
    expect(pool[_a], isNull);

    Navigator.of(ctx(tester)).pop();
    await settle(tester);
    expect(log, ['paused', 'blocked', 'activate']);
    expect(pool[_a]!.value.position, _pos);
    expect(pool[_a]!.value.isPlaying, isFalse, reason: 'фойдаланувчи паузаси сақланади');
    await finish(tester);
  });

  testWidgets('таб яширилган пайтда варақ ёпилди — ижро бошланмайди; таб кўрингач давом', (tester) async {
    final log = <String>[];
    final visible = ValueNotifier<bool>(true);
    addTearDown(visible.dispose);
    await start(tester, log, visible: visible);
    openSheet(tester);
    await settle(tester);
    visible.value = false;
    await settle(tester);
    Navigator.of(ctx(tester)).pop();
    await settle(tester);
    expect(log, ['paused', 'blocked'], reason: 'таб кўринмайди — давом этмайди');
    expect(pool[_a], isNull);

    visible.value = true;
    await settle(tester);
    expect(log, ['paused', 'blocked', 'activate']);
    expect(pool[_a]!.value.isPlaying, isTrue);
    await finish(tester);
  });

  testWidgets('илова: inactive (улашиш ойнаси) — пауза/давом; фонга кетса — бўшатилади (аввалгидек)', (tester) async {
    final log = <String>[];
    await start(tester, log);
    final ctrl = pool[_a]!;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await settle(tester);
    expect(log, ['paused']);
    expect(identical(pool[_a], ctrl), isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(log, ['paused', 'resumed']);
    expect(ctrl.value.isPlaying, isTrue);
    expect(ctrl.value.position, _pos);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await settle(tester);
    expect(log, ['paused', 'resumed', 'paused', 'blocked'], reason: 'фонга — бир марта бўшатилади');
    expect(fake.alive, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(log.last, 'activate');
    expect(pool[_a]!.value.position, _pos, reason: 'фондан кейин — ўша жойидан, плеер барибир бўшатилган');
    await finish(tester);
  });

  testWidgets('pool чегараси: варақ очиб-ёпиш циклида ҳеч қачон 2 дан ортиқ ExoPlayer йўқ', (tester) async {
    final log = <String>[];
    await start(tester, log);
    var maxAlive = fake.alive;
    for (var i = 0; i < 5; i++) {
      openSheet(tester);
      await settle(tester);
      maxAlive = fake.alive > maxAlive ? fake.alive : maxAlive;
      expect(fake.alive, lessThanOrEqualTo(1));
      Navigator.of(ctx(tester)).pop();
      await settle(tester);
      // NEXT prefetch қайта (`_prefetchAfterHealthy` → `retain`).
      await tester.runAsync(() => pool.retain([_a, _b]));
      await settle(tester);
      maxAlive = fake.alive > maxAlive ? fake.alive : maxAlive;
    }
    expect(maxAlive, lessThanOrEqualTo(pool.maxReady));
    expect(fake.alive, 2);
    await finish(tester);
  });

  test('isOverlayRoute: варақ/диалог — ҳа; тўлиқ саҳифа ва номаълум — йўқ', () {
    expect(isOverlayRoute(ModalBottomSheetRoute<void>(builder: (_) => const SizedBox(), isScrollControlled: false)),
        isTrue);
    expect(isOverlayRoute(RawDialogRoute<void>(pageBuilder: (_, __, ___) => const SizedBox())), isTrue);
    expect(isOverlayRoute(MaterialPageRoute<void>(builder: (_) => const SizedBox())), isFalse);
    expect(isOverlayRoute(null), isFalse);
    expect(appRouteObserver.pushingRoute, isNull, reason: 'push ташқарисида — null');
  });
}

class _FakePlatform extends VideoPlayerPlatform {
  int _next = 1;
  int created = 0;
  final _idByUri = <String, int>{};
  final _events = <int, StreamController<VideoEvent>>{};
  final _position = <int, Duration>{};
  final disposed = <int>{};

  int idOf(String url) => _idByUri[url] ?? -1;
  int get alive => created - disposed.length;

  @override
  Future<void> init() async {}

  Future<int?> _create(String uri) async {
    final id = _next++;
    created++;
    _idByUri[uri] = id;
    final sc = StreamController<VideoEvent>.broadcast();
    _events[id] = sc;
    Future<void>.delayed(Duration.zero, () {
      if (sc.isClosed) return;
      sc.add(VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 12),
        size: const Size(360, 640),
      ));
    });
    return id;
  }

  @override
  Future<int?> create(DataSource dataSource) => _create(dataSource.uri ?? '');

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) => _create(options.dataSource.uri ?? '');

  @override
  Future<void> dispose(int playerId) async {
    disposed.add(playerId);
    await _events[playerId]?.close();
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId]!.stream;

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async => _position[playerId] = position;

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<Duration> getPosition(int playerId) async => _position[playerId] ?? Duration.zero;

  @override
  Widget buildView(int playerId) => const SizedBox.shrink();

  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox.shrink();

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> setAllowBackgroundPlayback(bool allowBackgroundPlayback) async {}
}
