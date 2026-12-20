import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/geo/geo_context.dart';
import '../../../core/geo/module_geo_policy.dart';
import '../../../core/theme/app_theme.dart' show AppColors;
import '../../../core/utils/formatters.dart';
import '../../../services/contact_reveal_service.dart';
import '../../../core/utils/user_error.dart';
import '../../../models/geo_area.dart';
import '../../../repositories/service_config_repository.dart';
import '../../business_map/data/business_repository.dart';
import '../../restaurants/data/restaurants_repository.dart';
import '../../restaurants/domain/restaurant_models.dart';
import '../../restaurants/screens/restaurant_screen.dart';
import '../../wholesale/repositories/wholesale_products_repository.dart';
import '../../wholesale/screens/wholesale_product_detail_screen.dart';
import '../domain/clip_product_link.dart';
import '../models/tv_clip.dart';
import '../models/tv_shop.dart';
import '../repositories/tv_clips_repository.dart';
import '../repositories/tv_shop_repository.dart';
import '../services/shop_stats_recorder.dart';
import '../services/tv_clip_delete.dart';
import '../services/tv_clip_owner.dart';
import '../services/tv_clip_share.dart';
import '../services/tv_clip_view_recorder.dart';
import '../services/tv_feed_cdn.dart';
import '../services/tv_held_playback.dart';
import '../services/tv_network_quality_service.dart';
import '../services/tv_owner_name.dart';
import '../services/tv_player_pool.dart';
import '../services/tv_playback_analytics_recorder.dart';
import '../services/tv_screen_playback.dart';
import '../services/tv_segment_prefetcher.dart';
import '../utils/tv_clip_extras_window.dart';
import '../utils/tv_feed_first_page.dart';
import '../utils/tv_news_unread.dart';
import '../utils/tv_news_window.dart';
import '../utils/tv_swipe_physics.dart';
import '../widgets/tv_clip_overlay.dart';
import '../widgets/tv_comment_sheet.dart';
import '../widgets/tv_feed_empty_view.dart';
import '../widgets/tv_clip_poster.dart';
import '../widgets/tv_play_pause_badge.dart';
import 'tv_channel_screen.dart';
import 'tv_clip_search_screen.dart';
import '../../my_shop/my_shop_presence.dart';
import '../../my_shop/open_my_shop.dart';
import 'tv_publish_screen.dart';
import '../../ad_center/ad_center_screen.dart' show AdCenterScreen, AdPlacementKind;
import 'tv_shop_item_detail_screen.dart';
import 'tv_shop_public_screen.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../assistant/floating/ava_bubble_controller.dart' show AvaBubbleScope;
import '../../assistant/guide/ava_guide.dart';

/// TV Market — тўлиқ экран вертикал видео лента.
class TvMarketFeedScreen extends StatefulWidget {
  const TvMarketFeedScreen({super.key, this.initialClip});

  /// Уйдаги клипдан тўлиқ feedга кирганда — шундан давом этади.
  final TvClip? initialClip;

  @override
  State<TvMarketFeedScreen> createState() => _TvMarketFeedScreenState();
}

class _TvMarketFeedScreenState extends State<TvMarketFeedScreen>
    with
        WidgetsBindingObserver,
        RouteAware,
        TvScreenPlayback,
        SingleTickerProviderStateMixin {
  final _repo = TvClipsRepository();
  late final TabController _tabController;
  bool _firstLoadDone = false;
  // Butun ilova bo'yicha bitta pool (T3: dual-pool OOM xavfi tuzatildi).
  // B-6 dan keyin video faqat shu ekranda ochiladi — bosh sahifada
  // muqovaning o'zi turadi.
  TvPlayerPool get _pool => TvPlayerPool.shared;
  static const _pageSize = 40;
  final _clips = <TvClip>[];
  bool _loading = true;

  /// Сўнгги юклаш хатоси (l10n калити). Аввал хато фақат log'га ёзилиб,
  /// экранда «Ҳозирча видеолар йўқ» чиқарди — тармоқ узилишини «бу
  /// ҳудудда видео йўқ» деб тушуниш мумкин эди.
  String? _loadErrorKey;

  /// Ҳудуд/таб тез алмаштирилганда эски сўровнинг жавоби (ёки хатоси)
  /// янгисини босиб кетмаслиги учун — фақат сўнгги [_loadClips] ёзади.
  int _loadGen = 0;
  // T-5 fix: feedda ~40-41 tadan keyin pastga svayp qilinmay qolgan edi —
  // `_loadClips()` faqat bitta qattiq `limit: 40`li so'rov yuborardi va
  // oxiriga yetganda yangi sahifa yuklovchi hech qanday mexanizm yo'q edi.
  DocumentSnapshot<Map<String, dynamic>>? _cursor;

  /// Вилоят лентасининг туман курсорлари ([TvRegionFeedCursor]) — ҳар [_loadClips]да янгидан.
  TvRegionFeedCursor? _regionCursor;
  bool _hasMore = true;

  /// Лента CDN'даги тайёр JSON'дан ўқиляптими (Phase 3).
  ///
  /// Манба ҳар юклаш циклида БИР МАРТА танланади: биринчи саҳифа
  /// CDN'дан келса, кейингилари ҳам ундан олинади. CDN йиқилса (JSON
  /// ҳали ёзилмаган, тармоқ, эскирган) — Firestore'га қайтамиз ва
  /// шу циклда қайта уринмаймиз. Дубликатларни `_loadMoreClips`
  /// аллақачон фильтрлайди.
  bool _feedFromCdn = false;
  int _cdnPage = 1;
  bool _loadingMore = false;
  int _currentIndex = 0;
  late final PageController _pageCtrl;

  // ── В-4 1-босқич: scroll тезлигига қараб prefetch'ни бошқариш ────────
  // Тез свайп қилаётган фойдаланувчи учун кейинги клипни олдиндан
  // тайёрлаш кўпинча бекорга трафик сарфлайди — у баribир яна свайп
  // қилиб ўтиб кетиши мумкин. Шунинг учун саҳифалар орасидаги вақт
  // жуда қисқа бўлса, шу цикл учун prefetch ўтказиб юборилади.
  static const _fastSwipeThreshold = Duration(milliseconds: 700);
  DateTime? _lastPageChangeAt;
  bool _fastScrolling = false;
  bool _showPlayPause = false;
  Timer? _hideBadgeTimer;
  int _activateGen = 0;
  String _mePhone = '';

  /// [_mePhone] ўқилди (бошланғич клип кўриш ҳисобига тушиши учун уни кутади).
  final _meReady = Completer<void>();
  String _meDisplayName = '';

  /// «Кун янгиликлари» табидаги ўқилмаганлик нуқтаси: ҳудудда энг сўнгги янгилик ва охирги кўрилгани (қурилмада).
  DateTime? _newsLatestAt;
  DateTime? _newsSeenAt;
  final _publicNames = <String, String>{};
  String _filterDistrictId = '';
  List<GeoDistrict> _districts = const [];
  String _filterRegionId = '';
  List<GeoRegion> _regions = const [];
  final _likedIds = <String>{};
  final _savedIds = <String>{};
  final _likeBusy = <String>{};
  final _saveBusy = <String>{};
  final _shopRepo = TvShopRepository();
  final _viewRecorder = TvClipViewRecorder();
  final _playbackAnalytics = TvPlaybackAnalyticsRecorder();
  bool _hasMyShop = false;

  /// Ulanish turiga qarab tanlangan variant ('720p'/'480p'/'360p').
  /// T4: `onConnectivityChanged`ga obuna bo'lib yangilanadi (Wi-Fi↔mobil
  /// almashinuvi endi hisobga olinadi) — lekin faqat KEYINGI prepare
  /// qilinadigan URL uchun; hozir ijro etilayotgan controller uzilmaydi
  /// (to'liq mid-playback adaptive bitrate emas).
  String _quality = '720p';
  StreamSubscription<String>? _qualitySub;

  String _urlFor(TvClip clip) => clip.urlForQuality(_quality);

  @override
  void initState() {
    super.initState();
    tvBindPlayback();
    // Бўлим йўриқномаси (эга 2026-12-20, G2): ① уч таб ② видео ёнидаги тугмалар ③ «Видео жойлаш».
    avaGuideEnter(context, AvaGuideSections.avagram, actions: {AvaGuideActions.publish: () => unawaited(_openPublish())});
    _pageCtrl = PageController();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(_onTabChanged);
    unawaited(_loadQuality());
    _qualitySub = TvNetworkQualityService.watch((q) {
      if (mounted) setState(() => _quality = q);
    });
    unawaited(_loadMe());
    // Ҳудуд лентаси (D-GEO-1, 6-такомиллаштириш): «Туманим» → «Вилоятим» →
    // «Бутун Ўзбекистон», танлов сақланади. Аввал фильтрлар ҳар сафар бўш
    // (Республика) бошланарди ва эсда қолмасди (geo аудит).
    _applyScope(GeoContext.scopeFor(_geoModule));
    unawaited(_loadDistricts());
    unawaited(_loadRegions());
    // Уйдан/ҳаволадан босилган клип — лента сўровини кутмасдан дарҳол (тезлик аудити 12-14, P0-7: аввал у ҳам
    // бутун тармоқ занжири тугагунча қора экран ва спиннер остида турарди). Лента келгач — унинг ортидан.
    final initial = widget.initialClip;
    if (initial != null) {
      _clips.add(initial);
      _loading = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_playInitialClip()));
    }
    _loadClips();
  }

  Future<void> _playInitialClip() async {
    // Телефон (prefs) — кўриш ҳисоби ва «ўз клипи» белгиси учун; одатда бир неча мс.
    await _meReady.future.timeout(const Duration(seconds: 1), onTimeout: () {});
    if (!mounted || _firstLoadDone || _clips.isEmpty || _currentIndex != 0 || !tvCanPlay) return;
    await _activate(0);
  }

  static const _geoModule = 'tv_market';

  void _applyScope(GeoScope s) {
    switch (s.level) {
      case GeoLevel.district:
        _filterRegionId = s.area.regionId;
        _filterDistrictId = s.area.districtId;
      case GeoLevel.region:
        _filterRegionId = s.area.regionId;
        _filterDistrictId = '';
      case GeoLevel.nation:
        _filterRegionId = '';
        _filterDistrictId = '';
    }
  }

  /// Фойдаланувчи фильтрни ўзгартирса — модул танлови сақланади. Фаол
  /// ҳудуддан бошқа жой атайлаб танланган бўлса `pinned`.
  void _persistScope() {
    final active = GeoContext.active;
    final level = _filterDistrictId.isNotEmpty
        ? GeoLevel.district
        : (_filterRegionId.isNotEmpty ? GeoLevel.region : GeoLevel.nation);
    final area = GeoArea(
      regionId: _filterRegionId.isNotEmpty ? _filterRegionId : active.regionId,
      districtId: _filterDistrictId.isNotEmpty ? _filterDistrictId : active.districtId,
    );
    final pinned = level != GeoLevel.nation &&
        (area.regionId != active.regionId ||
            (level == GeoLevel.district && area.districtId != active.districtId));
    unawaited(GeoContext.setScope(
      _geoModule,
      GeoScope(level: level, area: pinned ? area : active, pinned: pinned),
    ));
  }

  /// `null` = AVAGram (ҳамма category). Интерфейс бир хил — фақат манба фарқ.
  List<String>? _categoriesForTab(int index) {
    switch (index) {
      case 1:
        return const ['news'];
      case kTvAdsTabIndex:
        // Эга 2026-11-19: «Реклама ва Эълонлар» — ФАҚАТ пуллик реклама (аввал product/service/ad).
        // Мавжуд индекслар (`category` whereIn билан) шу сўровни ҳам қоплайди.
        return const ['ad'];
      default:
        return null;
    }
  }

  void _onTabChanged() {
    if (_tabController.indexIsChanging) return;
    if (_tabController.index == 1) _markNewsSeen();
    tvOnPlaybackBlocked();
    _held.clearResumePoint(); // бошқа рўйхат — эски позиция керак эмас
    setState(() {
      _clips.clear();
      _loading = true;
      _currentIndex = 0;
    });
    unawaited(_loadClips());
  }

  Future<void> _loadQuality() async {
    final q = await TvNetworkQualityService.preferredQuality();
    if (mounted) setState(() => _quality = q);
  }

  /// Ҳудуддаги энг сўнгги янгиликни кичик сўров билан билади (AVAGram очилганда ва ҳудуд ўзгарганда — тинглагич йўқ).
  Future<void> _refreshNewsBadge() async {
    try {
      _newsSeenAt ??= await TvNewsSeenStore.read();
      final regionId = _filterDistrictId.isEmpty ? _filterRegionId : '';
      // Эга 2026-11-19: нуқта янги товар/хизматда ҳам ёнади — улар учун ҳам кичик сўров
      // (туман/республика ≤3 ўқиш, вилоят — ҳар туманга ≤1).
      final lists = await Future.wait([
        _repo.fetchLatestNews(districtId: _filterDistrictId, regionId: regionId),
        _repo.fetchFreshNonNews(
          districtId: _filterDistrictId,
          regionId: regionId,
          perQuery: _filterDistrictId.isEmpty && regionId.isNotEmpty ? 1 : 3,
        ),
      ]);
      final clips = [for (final l in lists) ...l];
      if (!mounted) return;
      setState(() => _newsLatestAt = newestVisibleNewsAt(clips, mePhone: _mePhone, now: DateTime.now()));
      if (_tabController.index == 1) _markNewsSeen();
    } catch (e) {
      debugPrint('[TvMarketFeed] news badge: $e');
    }
  }

  /// «Кун янгиликлари» очилди — нуқта ўчади (охирги кўрилган вақт олдинга сурилади).
  void _markNewsSeen([DateTime? at]) {
    final target = at ?? _newsLatestAt;
    if (target == null) return;
    final seen = _newsSeenAt;
    if (seen != null && !target.isAfter(seen)) return;
    setState(() => _newsSeenAt = target);
    unawaited(TvNewsSeenStore.markSeen(target));
  }

  Future<void> _loadMe() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _mePhone = phoneDigits(prefs.getString('user_phone') ?? '');
    });
    if (!_meReady.isCompleted) _meReady.complete();
    // Лайк/сақланган ҳолати — телефон маълум бўлиши билан (T4: аввал бу ерда ва `_loadClips`да
    // ИККИ марта тўлиқ ўқиларди; энди ҳар клип бир марта, фақат кўриладиганлари).
    unawaited(_ensureClipExtras(_currentIndex));
    unawaited(_refreshNewsBadge());
    try {
      final hasShop = await _shopRepo.hasShop(_mePhone);
      if (mounted && hasShop != _hasMyShop) {
        setState(() => _hasMyShop = hasShop);
      }
    } catch (e) {
      debugPrint('[TvMarketFeed] shop flag $e');
    }
    final resolved = await resolveLocalTvOwnerGivenName(phone: _mePhone);
    if (mounted && resolved.isNotEmpty) {
      setState(() => _meDisplayName = resolved);
    }
  }

  /// Вилоят/туман рўйхатлари — сеанс кеши (T4, эга 2026-12-07): аввал лента ҲАР очилганда ва ҳар
  /// вилоят алмашганда `geo_regions`/`geo_districts` қайта ўқиларди. Бўш (хато) натижа кешланмайди.
  static Future<List<GeoRegion>>? _regionsMemo;
  static final _districtsMemo = <String, Future<List<GeoDistrict>>>{};

  /// Туманлар рўйхати танланган вилоятга эргашади; вилоят танланмаган
  /// бўлса — фойдаланувчининг ўз вилояти.
  Future<void> _loadDistricts() async {
    final regionId =
        _filterRegionId.isNotEmpty ? _filterRegionId : GeoContext.active.regionId;
    if (regionId.isEmpty) {
      if (mounted) setState(() => _districts = const []);
      return;
    }
    try {
      final list = await (_districtsMemo[regionId] ??=
          ServiceConfigRepository().fetchDistricts(regionId));
      if (list.isEmpty) _districtsMemo.remove(regionId);
      if (!mounted) return;
      setState(() => _districts = list);
    } catch (e) {
      _districtsMemo.remove(regionId);
      debugPrint('[TvMarketFeed] districts $e');
    }
  }

  Future<void> _loadRegions() async {
    try {
      final list = await (_regionsMemo ??= ServiceConfigRepository().fetchRegions());
      if (list.isEmpty) _regionsMemo = null;
      if (!mounted) return;
      setState(() => _regions = list);
    } catch (e) {
      _regionsMemo = null;
      debugPrint('[TvMarketFeed] regions $e');
    }
  }

  /// Кўриладиган клиплар ойнаси (жорий + олдиндагилари) — лайк ҳолати ва ҳисоблагич дельтаси
  /// фақат шулар учун ўқилади (T1/T4, K1; эга 2026-12-07). Аввал ҳар юклаш ва «яна юклаш»да
  /// ДОИМ биринчи 40 клипнинг лайки кетма-кет қайта ўқиларди (41-клипдан кейингиларники эса
  /// ҳеч қачон), сақланганлар рўйхати ҳар сафар тўлиқ.
  static const _extrasAhead = 8;

  /// Ойнада текширилмаган клип топилса — бир йўла шунча клип олдинга олинади (ҳар свайпда
  /// биттадан кичик сўров кетмасин).
  static const _extrasBlock = 16;
  final _likeChecked = <String>{};
  final _statsInflight = <String>{};

  Future<void> _ensureClipExtras(int index) async {
    if (_clips.isEmpty || index < 0 || index >= _clips.length) return;
    final uid = canonicalPhoneId(_mePhone);
    final ids = tvClipExtrasToFetch(
      clips: _clips,
      index: index,
      ahead: _extrasAhead,
      block: _extrasBlock,
      likeChecked: uid.isEmpty ? null : _likeChecked,
      statsInflight: _statsInflight,
    );
    final tasks = <Future<void>>[];
    if (ids.stats.isNotEmpty) {
      _statsInflight.addAll(ids.stats);
      tasks.add(_applyStats(ids.stats));
    }
    if (ids.likes.isNotEmpty) {
      _likeChecked.addAll(ids.likes);
      tasks.add(() async {
        final liked = await _repo.likedClipIds(likerId: uid, clipIds: ids.likes);
        if (mounted && liked.isNotEmpty) setState(() => _likedIds.addAll(liked));
      }());
      // Сақланганлик ҳам шу ойна клиплари учун (тезлик аудити 12-14, P0-7: аввал ҳар очилишда 200 тагача ҳужжат).
      tasks.add(() async {
        try {
          final saved = await _repo.savedClipIds(uid, ids.likes);
          if (mounted && saved.isNotEmpty) setState(() => _savedIds.addAll(saved));
        } catch (e) {
          debugPrint('[TvMarketFeed] saved $e');
        }
      }());
    }
    if (tasks.isNotEmpty) await Future.wait(tasks);
  }

  /// Firestore'дан келган клиплар сонига `tv_clip_stats` дельтасини қўшади (CDN лентасида сервер
  /// аллақачон қўшган — `statsMerged`). Жорий рўйхатдаги клиплар id бўйича янгиланади.
  Future<void> _applyStats(List<String> ids) async {
    try {
      final stats = await _repo.fetchStatsMap(ids);
      if (!mounted) return;
      final want = ids.toSet();
      setState(() {
        for (var i = 0; i < _clips.length; i++) {
          final c = _clips[i];
          if (want.contains(c.id) && !c.statsMerged) _clips[i] = c.withStats(stats[c.id]);
        }
      });
    } finally {
      _statsInflight.removeAll(ids);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    tvSubscribeRoute();
  }

  /// Устида варақ/диалог (ёки илова `inactive`) — жорий клип паузада ушлаб турилади (эга 2026-12-07).
  final _held = TvHeldPlayback();

  @override
  void tvOnPlaybackBlocked() {
    // Ҳар қандай бўшатишда (варақ, тўлиқ экран, қўнғироқ, пастки таб, фонга кетиш — эга 2026-12-07) жорий клип
    // позицияси ва фойдаланувчи паузаси эслаб қолинади: қайтганда янги плеер ўша жойдан (бошидан қайта юкланмайди).
    // Плеерлар барибир бўшатилади (хотира). Клиплар рўйхати алмашса — чақирувчи [TvHeldPlayback.clearResumePoint].
    if (_clips.isNotEmpty && _currentIndex < _clips.length) {
      final ctrl = _activeCtrl;
      final userPaused = _showPlayPause && ctrl != null && ctrl.value.isInitialized && !ctrl.value.isPlaying;
      _held.remember(_urlFor(_clips[_currentIndex]), ctrl, userPaused: userPaused);
    }
    _held.released(keepPosition: true);
    unawaited(_releasePlayers());
  }

  @override
  void tvOnPlaybackPaused() {
    // Ярим йўлдаги `_activate`/prefetch тўхтасин (улар `gen` ва `tvCanPlay`ни текширади).
    _activateGen++;
    if (_clips.isEmpty || _currentIndex >= _clips.length) return;
    final ctrl = _activeCtrl;
    final userPaused = _showPlayPause && ctrl != null && ctrl.value.isInitialized && !ctrl.value.isPlaying;
    unawaited(_held.hold(_pool, _urlFor(_clips[_currentIndex]), userPaused: userPaused));
  }

  Future<void> _releasePlayers() async {
    // Controller dispose bo'lishidan oldin yakuniy analitika yozuvi.
    _playbackAnalytics.detach();
    await _pool.releaseAll();
    if (mounted) setState(() {});
  }

  @override
  void tvOnPlaybackAllowed() {
    if (!tvCanPlay || _clips.isEmpty) return;
    if (_held.resume(_pool, _urlFor(_clips[_currentIndex]))) {
      // Ўша плеер ўша жойидан давом этди; NEXT prefetch (паузада бўшатилган) қайта тайёрланади.
      unawaited(_prefetchAfterHealthy(_activeCtrl, _currentIndex, ++_activateGen));
      return;
    }
    final ctrl = _activeCtrl;
    // Аллақачон ўйнаяпти ёки фойдаланувчи паузасида тайёр турибди (масалан, экран ёпилгач иккинчи чақирув) —
    // қайта ишга туширилмайди (паузадаги видео ўзича ўйнаб кетмасин).
    if (ctrl != null && ctrl.value.isInitialized && (ctrl.value.isPlaying || _showPlayPause)) return;
    unawaited(_activate(_currentIndex));
  }

  /// Учала филтр режими (туман / вилоят / фильтрсиз) учун бир хил
  /// саҳифалаш чақируви — [_loadClips] ва [_loadMoreClips] шуни ишлатади.
  Future<TvClipBatch> _fetchPage({
    required List<String>? categories,
    required DocumentSnapshot<Map<String, dynamic>>? cursor,
  }) {
    // Туман аниқроқ — танланган бўлса вилоят фильтри ортиқча.
    if (_filterDistrictId.isNotEmpty) {
      return _fetchDistrictPage(categories: categories, cursor: cursor);
    }
    if (_filterRegionId.isNotEmpty) {
      // Туман курсорлари [_regionCursor]да — ҳар ҳужжат бир марта ўқилади (`TvClipsRepository.fetchByRegion`).
      final state = _regionCursor?.regionId == _filterRegionId
          ? _regionCursor!
          : (_regionCursor = TvRegionFeedCursor(regionId: _filterRegionId));
      return _repo.fetchByRegion(state: state, limit: _pageSize, categories: categories);
    }
    return _repo.fetchAllActive(
      limit: _pageSize,
      categories: categories,
      cursor: cursor,
    );
  }

  /// Туман лентаси — аввал CDN'даги тайёр JSON, бўлмаса Firestore.
  ///
  /// CDN ИХТИЁРИЙ манба: сервер builder'и деплой қилинмаган бўлса ҳам
  /// (ёки тармоқ йўқ бўлса) лента аввалгидек ишлайверади.
  ///
  /// Биринчи саҳифада CDN ва Firestore параллел ([tvRaceFirstPage], тезлик аудити 12-14, P0-7): CDN асосий
  /// манба; у [kTvCdnHedgeDelay]дан кечикса ёки бермаса — Firestore, аввал келгани кўрсатилади (аввал CDN'нинг
  /// 4 с timeout'и тугагунча кутиларди).
  Future<TvClipBatch> _fetchDistrictPage({
    required List<String>? categories,
    required DocumentSnapshot<Map<String, dynamic>>? cursor,
  }) async {
    Future<TvClipBatch> fromFirestore() => _repo.fetchNearby(
          districtId: _filterDistrictId,
          limit: _pageSize,
          categories: categories,
          regionId: _filterRegionId.isNotEmpty
              ? _filterRegionId
              : GeoContext.active.regionId,
          cursor: cursor,
        );
    TvClipBatch useCdn(TvFeedCdnPage page) {
      _feedFromCdn = true;
      _cdnPage = page.page + 1;
      return TvClipBatch(clips: page.clips, hasMore: page.hasMore);
    }

    if (cursor == null && _cdnPage == 1) {
      final r = await tvRaceFirstPage<TvFeedCdnPage, TvClipBatch>(
        cdn: () => TvFeedCdn.fetchPage(districtId: _filterDistrictId, categories: categories, page: 1),
        firestore: fromFirestore,
      );
      final page = r.cdn;
      if (page != null) return useCdn(page);
      // CDN бермади (ёки Firestore аввал келди) — шу циклда бошқа уринмаймиз.
      _feedFromCdn = false;
      return r.firestore!;
    }
    if (_feedFromCdn) {
      final page = await TvFeedCdn.fetchPage(
        districtId: _filterDistrictId,
        categories: categories,
        page: _cdnPage,
      );
      if (page != null) return useCdn(page);
      // CDN бермади — шу циклда бошқа урин ма.
      _feedFromCdn = false;
    }
    return fromFirestore();
  }

  /// Муаллиф ўз клипини builder'ни КУТМАСДАН кўриши учун.
  ///
  /// CDN'даги JSON ҳар 5 дақиқада янгиланади — усиз одам видео жойлаб,
  /// уни лентада кўрмай, «йўқолди» деб ўйларди. Шунинг учун CDN'дан
  /// ўқилганда ўзининг сўнгги клиплари алоҳида, кичик сўров билан
  /// олиниб, рўйхат бошига қўшилади (1 фойдаланувчи × ≤5 ҳужжат).
  Future<List<TvClip>> _myFreshClips(int tab) async {
    try {
      // CDN сўрови билан параллел бошланади ([_loadClips]) — телефон ҳали [_loadMe]да ўқилмаган бўлиши мумкин.
      final phone =
          _mePhone.isNotEmpty ? _mePhone : phoneDigits((await SharedPreferences.getInstance()).getString('user_phone') ?? '');
      if (phone.isEmpty) return const [];
      final mine = await _repo.fetchByOwner(phone, limit: 5);
      final now = DateTime.now();
      return mine.where((c) {
        // Эга 2026-12-08: СМ таклифи видеоси лентага фақат админ рухсати билан (муаллифга ҳам лентада йўқ).
        if (!c.isActive || !c.isPlayable || c.feedHeld) return false;
        if (_filterDistrictId.isNotEmpty &&
            c.districtId != _filterDistrictId) {
          return false;
        }
        // Таб аъзолиги — ягона қоида (эга 2026-11-19, `tv_news_window.dart`).
        return tvClipInFeedTab(c, tab, now);
      }).toList();
    } catch (e) {
      debugPrint('[TvMarketFeed] my fresh clips: $e');
      return const [];
    }
  }

  /// Биринчи саҳифани таб қоидасига келтиради (эга 2026-11-19, `tv_news_window.dart`):
  ///   * «Кун янгиликлари» — CDN ҳовузида янги товар аллақачон бор (сервер қуради), фақат
  ///     эскирганлари сузилади; Firestore йўлида янги товар/хизмат алоҳида кичик сўров билан
  ///     қўшилади (ҳудуд қамрови аввалгидек: туман / вилоят / республика).
  ///   * «AVAGram» ва «Реклама ва Эълонлар» (пуллик режим) — янги товар/хизмат сузилади.
  ///     Firestore'да буни сўровнинг ўзида қилиб бўлмайди (эски ҳужжатларда `activatedAt` йўқ —
  ///     тенгсизлик уларни ташлаб юборарди), шунинг учун саҳифа жуда қисқарса яна энг кўпи 3
  ///     саҳифа олинади. CDN ҳовузлари серверда шу қоида билан қурилади.
  Future<TvClipBatch> _shapeFirstPage(int tab, TvClipBatch batch) async {
    final now = DateTime.now();
    if (tab == kTvTabNews) {
      if (_feedFromCdn) {
        return TvClipBatch(
          clips: tvFilterForFeedTab(batch.clips, tab, now),
          cursor: batch.cursor,
          hasMore: batch.hasMore,
        );
      }
      final fresh = await _repo.fetchFreshNonNews(
        districtId: _filterDistrictId,
        regionId: _filterDistrictId.isEmpty ? _filterRegionId : '',
        now: now,
      );
      return TvClipBatch(
        clips: tvMergeNewsTab(batch.clips, fresh, now),
        cursor: batch.cursor,
        hasMore: batch.hasMore,
      );
    }
    final out = tvFilterForFeedTab(batch.clips, tab, now);
    var cursor = batch.cursor;
    var hasMore = batch.hasMore;
    var extra = 0;
    while (!_feedFromCdn && hasMore && out.length < 10 && extra < 3 && mounted) {
      extra++;
      final more = await _fetchPage(categories: _categoriesForTab(tab), cursor: cursor);
      cursor = more.cursor;
      hasMore = more.hasMore;
      for (final c in tvFilterForFeedTab(more.clips, tab, now)) {
        if (out.every((e) => e.id != c.id)) out.add(c);
      }
    }
    return TvClipBatch(clips: out, cursor: cursor, hasMore: hasMore);
  }

  Future<void> _loadClips() async {
    final gen = ++_loadGen;
    _cursor = null;
    _regionCursor = null;
    _hasMore = true;
    _feedFromCdn = false;
    _cdnPage = 1;
    _loadErrorKey = null;
    // Бошланғич клип (initState'да дарҳол кўрсатилган) — лента унинг ортидан, ўзи биринчи ўриндан қўзғалмайди.
    final initial = _firstLoadDone ? null : widget.initialClip;
    try {
      final tab = _tabController.index;
      final categories = _categoriesForTab(tab);
      // Ўз янги клиплари (фақат CDN лентасида керак) — CDN сўрови билан ПАРАЛЛЕЛ (тезлик аудити 12-14, P0-7:
      // аввал CDN'дан кейин кетма-кет кутиларди). Firestore ютса — ишлатилмайди (≤5 ўқиш).
      final mineEarly = _filterDistrictId.isNotEmpty ? _myFreshClips(tab) : null;
      var batch = await _fetchPage(categories: categories, cursor: null);
      if (!mounted || gen != _loadGen) return;
      // Эга 2026-11-19: янги (24 соат, `activatedAt`) товар/хизмат — фақат «Кун янгиликлари»да.
      final shaped = await _shapeFirstPage(tab, batch);
      if (!mounted || gen != _loadGen) return;
      batch = shaped;
      final list = <TvClip>[];
      if (initial != null) {
        list.add(initial);
        list.addAll(batch.clips.where((c) => c.id != initial.id));
      } else {
        list.addAll(batch.clips);
      }
      // CDN'даги JSON 5 дақиқагача эскирган бўлиши мумкин — ўз янги
      // клипинг унда ҳали йўқ. Firestore йўлида бунга ҳожат йўқ:
      // у аллақачон энг сўнгги ҳолатни беради.
      if (_feedFromCdn) {
        final mine = await (mineEarly ?? _myFreshClips(tab));
        if (!mounted || gen != _loadGen) return;
        final missing =
            mine.where((m) => list.every((c) => c.id != m.id)).toList();
        // Бошланғич клип ўйнаб турибди — ўз клиплари унинг ортидан; бўлмаса рўйхат бошида (аввалгидек).
        list.insertAll(initial != null ? 1 : 0, missing);
      }
      _firstLoadDone = true;
      if (_tabController.index == 1) {
        // CDN бироз эскирган бўлиши мумкин: кўрсатилган энг сўнгги янгиликкача «кўрилди».
        _markNewsSeen(newestVisibleNewsAt(list, mePhone: '', now: DateTime.now()));
      }
      // Экрандаги бошланғич клип ўйнаяпти — плеер қайта уланмайди (кўриш ва аналитика иккиланмасин).
      final keepActive = initial != null &&
          _currentIndex == 0 &&
          _clips.isNotEmpty &&
          _clips.first.id == initial.id &&
          (_activeCtrl?.value.isInitialized ?? false);
      setState(() {
        _clips
          ..clear()
          ..addAll(list);
        _loading = false;
        _currentIndex = 0;
        _cursor = batch.cursor;
        _hasMore = batch.hasMore;
      });
      if (_clips.isNotEmpty) {
        if (keepActive) {
          _prepareAroundCurrent();
        } else {
          unawaited(_activate(0));
        }
      }
      unawaited(_ensureClipExtras(0));
      unawaited(_hydratePublisherNames(list));
    } catch (e) {
      debugPrint('[TvMarketFeed] load error: $e');
      if (!mounted || gen != _loadGen) return;
      if (initial != null && _clips.length == 1 && _clips.first.id == initial.id) {
        // Бошланғич клип ўйнаб турибди — уни олиб ташламаймиз; лента келмади (умумий хато матни).
        _firstLoadDone = true;
        setState(() => _hasMore = false);
        // [_playInitialClip] энди ўтказиб юборади — плеер ҳали уланмаган бўлса шу ерда.
        if (!(_activeCtrl?.value.isInitialized ?? false)) unawaited(_activate(0));
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(context.tr(userErrorKey(e, fallbackKey: 'err_load_failed')))),
        );
        return;
      }
      // Эски ҳудуднинг клиплари янги ҳудуд номи остида қолмасин —
      // ижро тўхтайди, экранда хато ва «Қайта уриниш» чиқади.
      tvOnPlaybackBlocked();
      _held.clearResumePoint();
      setState(() {
        _clips.clear();
        _currentIndex = 0;
        _loading = false;
        _loadErrorKey = userErrorKey(e, fallbackKey: 'err_load_failed');
      });
    }
  }

  void _retryLoad() {
    setState(() {
      _loading = true;
      _loadErrorKey = null;
    });
    unawaited(_loadClips());
  }

  /// Бўш/хато ҳолатдаги «Орқага»: push қилинган экранни ёпади, пастки
  /// менюдаги таб бўлса `AvaTabShell`нинг PopScope'и «Бош»га қайтаради.
  void _goBack() => unawaited(Navigator.maybePop(context));

  /// Лента охирига яқинлашганда (қаранг: [_onPageChanged]) кейинги
  /// саҳифани юклайди — бўлмаса ~40 тадан кейин пастга свайп қилиб
  /// бўлмай қоларди (T-5).
  Future<void> _loadMoreClips() async {
    if (_loadingMore || !_hasMore || _clips.isEmpty) return;
    _loadingMore = true;
    try {
      final tab = _tabController.index;
      final categories = _categoriesForTab(tab);
      var attempts = 0;
      // Бир уриниш бўш натижа бериши мумкин (ҳамма номзодлар аллақачон
      // кўрсатилган ёки таб қоидасига тушмаган бўлса) — шунга яна бир-икки
      // кейинги саҳифа олинади.
      while (mounted && _hasMore && attempts < 3) {
        attempts++;
        final batch = await _fetchPage(categories: categories, cursor: _cursor);
        if (!mounted) return;
        _cursor = batch.cursor;
        _hasMore = batch.hasMore;
        // Таб қоидаси кейинги саҳифаларда ҳам (эга 2026-11-19): AVAGram'да янги товар йўқ,
        // «Кун янгиликлари»да эскирган товар йўқ.
        final now = DateTime.now();
        final fresh = batch.clips
            .where((c) => tvClipInFeedTab(c, tab, now) && _clips.every((e) => e.id != c.id))
            .toList();
        if (fresh.isEmpty) continue;
        setState(() => _clips.addAll(fresh));
        // T2: фақат ЯНГИ клиплар эгалари (аввал барча клиплар қайта ўқиларди).
        unawaited(_hydratePublisherNames(fresh));
        unawaited(_ensureClipExtras(_currentIndex));
        break;
      }
    } catch (e) {
      debugPrint('[TvMarketFeed] load more error: $e');
    } finally {
      _loadingMore = false;
    }
  }

  VideoPlayerController? get _activeCtrl {
    if (_clips.isEmpty || _currentIndex >= _clips.length) return null;
    return _pool[_urlFor(_clips[_currentIndex])];
  }

  /// `_urlsAround()` билан бир хил клипларга мос `canStartPlayback` харитаси.
  Map<String, bool> _readinessMap() =>
      {for (final c in _clips) _urlFor(c): c.canStartPlayback};

  List<String> _urlsAround(int index) {
    final urls = <String>[];
    void add(int i) {
      if (i >= 0 && i < _clips.length) {
        final url = _urlFor(_clips[i]);
        if (url.isNotEmpty) urls.add(url);
      }
    }

    // CURRENT/NEXT (avval T8: +NEXT+1 ham bor edi). Uchinchi ExoPlayer
    // shunchaki "tayyor turmaydi" — DefaultLoadControl bilan u BUTUN keyingi
    // klipni (50s gacha) fonda yuklab oladi, ya'ni 4G'da joriy klip tarmoqni
    // 3 ga bo'lib olardi (production playbackStats: o'rtacha 6.4% buffer,
    // ba'zi kliplarda 60–100%). Bitta HLS klip 360p'da ~350 kbps — stall
    // faqat tarmoq boshqa yuklarga ketganda bo'ladi. PREVIOUS ataylab
    // preload qilinmaydi.
    add(index);
    add(index + 1);
    return urls;
  }

  /// Joriy controller [position]dan oldinga necha soniya buferlagan.
  static Duration _bufferedAhead(VideoPlayerValue v) {
    var end = Duration.zero;
    for (final r in v.buffered) {
      if (r.end > end) end = r.end;
    }
    final ahead = end - v.position;
    return ahead.isNegative ? Duration.zero : ahead;
  }

  /// Keyingi klipni prefetch qilishdan OLDIN joriy klip "sog'lom"
  /// bo'lishini kutadi: kamida bitta HLS segment (~3s, qarang
  /// `TV_CLIP_HLS_SEGMENT_SECONDS`) oldinga buferlangan va hozir
  /// buferlanmayapti — yoki adaptiv timeout o'tdi (juda sekin tarmoqda
  /// keyingi klipni umuman tayyorlamay qolmaslik uchun). Shunda joriy
  /// video tarmoqni birinchi bo'lib oladi; prefetch faqat undan keyin
  /// boshlanadi. Timeout endi fiksланган emas — В-4 1-босқич: qarang
  /// [TvNetworkQualityService.adaptivePrefetchTimeout].
  static const _prefetchHealthyAhead = Duration(seconds: 3);

  Future<void> _waitUntilHealthy(VideoPlayerController ctrl, int gen) async {
    // `true` — haqiqatan sog'lom tugadi, `false` — hech qachon `check()`
    // sabab bilan yopilmadi (faqat timeout orqali chiqiladi), `null` —
    // avlod eskirdi/xato/unmount — bular tarmoq sifatiga aloqasi yo'q,
    // adaptiv tarixga yozilmaydi.
    final done = Completer<bool?>();
    void check() {
      if (done.isCompleted) return;
      if (gen != _activateGen || !mounted) {
        done.complete(null);
        return;
      }
      final v = ctrl.value;
      if (!v.isInitialized || v.hasError) {
        done.complete(null);
        return;
      }
      final ended = v.duration > Duration.zero &&
          _bufferedAhead(v) + v.position >= v.duration;
      if (!v.isBuffering &&
          (ended || _bufferedAhead(v) >= _prefetchHealthyAhead)) {
        done.complete(true);
      }
    }

    ctrl.addListener(check);
    check();
    try {
      final result =
          await done.future.timeout(TvNetworkQualityService.adaptivePrefetchTimeout());
      if (result == true) TvNetworkQualityService.recordBufferHealth(true);
    } on TimeoutException {
      // Sekin tarmoq — baribir prefetch boshlaymiz, lekin bu holat
      // adaptiv tarixga "sog'lom emas" sifatida yoziladi — keyingi
      // klip(lar) uchun timeout avtomatik uzayadi.
      TvNetworkQualityService.recordBufferHealth(false);
    } finally {
      ctrl.removeListener(check);
    }
  }

  Future<void> _activate(int index) async {
    if (index < 0 || index >= _clips.length || !tvCanPlay) return;
    // Свайп они — «биринчи кадргача кутиш» шу ердан ўлчанади. Пастдаги
    // `attach()` `prepare()` ва `play()`дан КЕЙИН чақирилади, шунинг учун
    // ўлчовни ўша ерда бошлаш кутишнинг деярли ҳаммасини ташлаб юборади
    // (қаранг: `TvPlaybackAnalyticsRecorder.attach`).
    final startedAt = DateTime.now();
    final gen = ++_activateGen;
    // Лайк ҳолати + ҳисоблагич дельтаси шу клип атрофида (сўровсиз, агар аллақачон бор бўлса).
    unawaited(_ensureClipExtras(index));
    final clip = _clips[index];
    final url = _urlFor(clip);
    // Варақ очиқ пайтда плеер бўшатилган бўлса — ўша жойидан (бир марта; бошқа клип бўлса `null`).
    final resumeAt = _held.peekResumePoint(url);
    final keepPaused = resumeAt != null && !resumeAt.play;
    // Yangi generatsiya boshlanishi bilanoq, prepare()dan OLDIN: tez
    // svayp paytida eskirib qolgan oldingi so'rovlarni pool'ga "endi
    // kerak emas" deb bildiradi — ular initialize() tugagan zahoti
    // (retain() kutilmasdan) o'z-o'zidan dispose bo'ladi.
    _pool.markWanted(_urlsAround(index));
    _pool.pauseAllExcept(url);
    _prefetchSegments(index);

    final ctrl = await _pool.prepare(url, isReady: clip.canStartPlayback);
    if (!mounted || gen != _activateGen || _currentIndex != index) return;
    if (!tvCanPlay) {
      _pool.pauseAll();
      _pool.muteAll();
      return;
    }
    if (ctrl != null && ctrl.value.isInitialized) {
      if (!mounted || gen != _activateGen) return;
      // Фойдаланувчи ўзи тўхтатган клип (варақ очиқ пайтда плеер бўшатилган) — паузада қолади, белги кўринади.
      setState(() => _showPlayPause = keepPaused);
      // `play()` await'i davomida app background'ga ketsa,
      // `tvOnPlaybackBlocked` → `releaseAll()` shu controller'ni allaqachon
      // dispose qilgan bo'lishi mumkin — `pause()`/`setVolume()` disposed
      // controller'da exception tashlaydi. Race'ni yutamiz: controller yo'q
      // bo'lsa, to'xtatadigan narsa ham yo'q.
      try {
        if (resumeAt != null) {
          if (resumeAt.position < ctrl.value.duration) await ctrl.seekTo(resumeAt.position);
          _held.clearResumePoint();
        }
        if (!keepPaused) {
          await _pool.applyOutputVolume(ctrl, muted: false);
          await ctrl.play();
          if (!tvCanPlay) {
            await ctrl.pause();
            await ctrl.setVolume(0);
            return;
          }
        }
      } catch (e) {
        debugPrint('[TvFeed] activate race (disposed?): $e');
        return;
      }
    }
    unawaited(_prefetchAfterHealthy(ctrl, index, gen));
    unawaited(_maybePatchOwnerName(clip));
    if (ctrl != null && ctrl.value.isInitialized) {
      _attachViewRecorder(ctrl, clip);
      _playbackAnalytics.attach(
        controller: ctrl,
        clipId: clip.id,
        since: startedAt,
      );
    } else {
      _playbackAnalytics.detach();
    }
  }

  /// HLS segment prefetch (disk, ExoPlayer'siz) — `_prefetchAfterHealthy`dan
  /// farqli, current sog'lom bo'lishini KUTMAYDI: arzon (RAM ≈ 0) va
  /// TECNO/4G o'lchovida NEXT player hech qachon tayyor bo'lmayotgan edi.
  /// NEXT — to'liq, NEXT+1 — faqat playlist/1 segment; tez svaypda NEXT+1 yo'q.
  void _prefetchSegments(int index) {
    String urlAt(int i) =>
        (i >= 0 && i < _clips.length) ? _urlFor(_clips[i]) : '';
    // CURRENT ham ro'yxatda: uning prefetch'i (oldingi NEXT) hozir player
    // bilan birga davom etsin — bekor qilinsa qisman segment qoladi.
    unawaited(TvSegmentPrefetcher.markWanted([
      urlAt(index),
      urlAt(index + 1),
      if (!_fastScrolling) urlAt(index + 2),
    ]));
    final slow = TvSegmentPrefetcher.slowHistory;
    Future<void>? go(int i, {required bool nextPlusOne}) {
      if (i < 0 || i >= _clips.length) return null;
      final clip = _clips[i];
      if (!clip.canStartPlayback) return null;
      final secs = TvSegmentPrefetcher.secondsFor(
        _quality,
        nextPlusOne: nextPlusOne,
        slowHistory: slow,
      );
      if (secs == null) return null;
      return TvSegmentPrefetcher.prefetch(_urlFor(clip), seconds: secs);
    }

    _nextPrefetch = go(index + 1, nextPlusOne: false);
    if (!_fastScrolling) unawaited(go(index + 2, nextPlusOne: true) ?? Future.value());
  }

  /// NEXT segment prefetch'i (native javob — tugaganda). `_prefetchAfterHealthy`
  /// NEXT ExoPlayer instance'ini ochishdan oldin QISQA (≤1 s) kutadi: prefetch
  /// ulgursa init keshdan ~0.3 s; ulgurmasa kutmasdan davom (uzoq kutish sekin
  /// tarmoqda NEXT'ni umuman tayyorlamay qo'ygan edi — o'lchandi).
  Future<void>? _nextPrefetch;
  static const _nextPrefetchGrace = Duration(milliseconds: 1000);

  /// 1) Darhol: kerak bo'lmay qolgan (masalan, oldingi) controller'larni
  ///    bo'shatish — xotira + tarmoq. 2) Joriy klip sog'lom bo'lgach (yoki
  ///    timeout) — keyingi klipni fonda tayyorlash.
  Future<void> _prefetchAfterHealthy(
    VideoPlayerController? ctrl,
    int index,
    int gen,
  ) async {
    await _pool.evictUnwanted();
    if (ctrl != null) await _waitUntilHealthy(ctrl, gen);
    if (!mounted || gen != _activateGen || !tvCanPlay) return;
    final pending = _nextPrefetch;
    if (pending != null) {
      await pending.timeout(_nextPrefetchGrace, onTimeout: () {}).catchError((_) {});
      if (!mounted || gen != _activateGen || !tvCanPlay) return;
    }
    if (_fastScrolling) {
      // Foydalanuvchi tez svayp qilmoqda — keyingi klipni oldindan
      // tayyorlash ko'pincha bekorga trafik sarflaydi (u ustidan
      // o'tib ketishi mumkin). Shu sikl uchun prefetch o'tkazib
      // yuboriladi; svayp sekinlashgach, keyingi `_activate()`
      // odatdagidek prefetch qiladi.
      return;
    }
    await _pool.retain(_urlsAround(index), isReady: _readinessMap());
  }

  /// Жорий клип ўйнаб турибди, рўйхат эса ҳозир келди (бошланғич клип): фақат кейинги клип тайёрланади — плеер,
  /// кўриш ҳисоби ва аналитика қайта уланмайди.
  void _prepareAroundCurrent() {
    if (!tvCanPlay) return;
    final i = _currentIndex;
    _pool.markWanted(_urlsAround(i));
    _prefetchSegments(i);
    unawaited(_prefetchAfterHealthy(_activeCtrl, i, _activateGen));
  }

  void _attachViewRecorder(VideoPlayerController ctrl, TvClip clip) {
    if (_isOwner(clip)) return;
    final uid = _meId;
    if (uid.isEmpty) return;
    final clipId = clip.id;
    _viewRecorder.attach(
      controller: ctrl,
      clip: clip,
      viewerId: uid,
      onRecorded: () {
        if (!mounted) return;
        setState(() => tvClipViewCountBump(_clips, clipId));
      },
    );
  }

  void _onPageChanged(int index) {
    final now = DateTime.now();
    _fastScrolling = _lastPageChangeAt != null &&
        now.difference(_lastPageChangeAt!) < _fastSwipeThreshold;
    _lastPageChangeAt = now;
    _hideBadgeTimer?.cancel();
    _showPlayPause = false;
    _currentIndex = index;
    HapticFeedback.lightImpact();
    setState(() {});
    unawaited(_activate(index));
    if (index >= _clips.length - 3) {
      unawaited(_loadMoreClips());
    }
  }

  void _togglePlayPause() {
    if (!tvCanPlay) return;
    final ctrl = _activeCtrl;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    _hideBadgeTimer?.cancel();
    if (ctrl.value.isPlaying) {
      ctrl.pause();
      setState(() => _showPlayPause = true);
    } else {
      unawaited(_pool.applyOutputVolume(ctrl, muted: false));
      ctrl.play();
      setState(() => _showPlayPause = true);
      _hideBadgeTimer = Timer(const Duration(milliseconds: 700), () {
        if (!mounted) return;
        if (_activeCtrl?.value.isPlaying == true) {
          setState(() => _showPlayPause = false);
        }
      });
    }
  }

  Future<void> _onContact(TvClip clip) async {
    tvOnPlaybackBlocked();
    // Махфийлик 2-қисм (эга 2026-12-15, шартнома §4.1): рақам фақат сервердан (`revealContact`, клип бўйича —
    // фаол, муддати ўтмаган, `showPhone`); сақланмайди. Хато — фойдаланувчи тилида.
    await revealAndCall(context, kind: ContactRevealKind.clip, id: clip.id);
    if (mounted && tvCanPlay) tvOnPlaybackAllowed();
  }

  /// Телефонсиз CDN клипида (эга 2026-12-15) — Auth uid бўйича ([tvClipIsMine]).
  bool _isOwner(TvClip clip) =>
      tvClipIsMine(clip, mePhone: _mePhone, meUid: tvMyAuthUid());

  bool _showShopBtn(TvClip clip) => true;

  /// [subset] эгаларининг исм/расм/тумани. Натижа ЖОРИЙ рўйхатга id бўйича қўлланади (аввал
  /// бутун рўйхат кутиш олдидаги нусха билан алмаштириларди — шу пайтда қўшилган клиплар ва
  /// лайк/кўриш бампи йўқолиши мумкин эди).
  Future<void> _hydratePublisherNames(List<TvClip> subset) async {
    if (subset.isEmpty) return;
    final hydrated = await hydrateTvPublisherNames(List<TvClip>.of(subset));
    if (!mounted) return;
    final byId = {for (final c in hydrated.clips) c.id: c};
    setState(() {
      _publicNames.addAll(hydrated.publicNames);
      for (var i = 0; i < _clips.length; i++) {
        final h = byId[_clips[i].id];
        if (h == null) continue;
        _clips[i] = _clips[i].copyWith(
          ownerName: h.ownerName,
          ownerPhotoUrl: h.ownerPhotoUrl,
          districtId: h.districtId,
          districtLabel: h.districtLabel,
        );
      }
    });
  }

  String _overlayName(TvClip clip) {
    return tvPublisherOverlayName(
      clip: clip,
      viewerPhone: _mePhone,
      viewerDisplayName: _meDisplayName,
      publicNames: _publicNames,
      viewerUid: tvMyAuthUid(),
    );
  }

  Future<void> _maybePatchOwnerName(TvClip clip) async {
    if (!_isOwner(clip) || _meDisplayName.isEmpty) return;
    final stored = tvOwnerDisplayName(clip.ownerName);
    if (stored == _meDisplayName) return;
    try {
      await _repo.patchOwnerName(clipId: clip.id, ownerName: _meDisplayName);
      if (!mounted) return;
      final i = _clips.indexWhere((c) => c.id == clip.id);
      if (i >= 0) {
        setState(() {
          _clips[i] = _clips[i].copyWith(ownerName: _meDisplayName);
        });
      }
    } catch (e) {
      debugPrint('[TvMarketFeed] patch name $e');
    }
  }

  /// Ўз клипини таҳрирлаш/ўчиришдан олдин — тўлиқ Firestore ҳужжати (эга 2026-12-15): CDN клипида тавсиф,
  /// `shopItemId` йўқ, телефонсиз `feed/v2`да эса хом видео/постер URL'и ҳам йўқ (уларсиз таҳрир тавсифни
  /// ўчириб юборарди, ўчиришда эски файллар/товар боғи қоларди). Ўқилмаса — ўша клип (аввалгидек).
  Future<TvClip> _fullOwnClip(TvClip clip) async {
    try {
      final list = await _repo.fetchByIds([clip.id], max: 1);
      if (list.isNotEmpty) return list.first;
    } catch (e) {
      debugPrint('[TvMarketFeed] full clip $e');
    }
    return clip;
  }

  Future<void> _onDelete(TvClip tapped) async {
    // Тасдиқ диалоги очилганда видео паузада, «Бекор»да ўша жойидан давом этади (`didPushNext`/`didPopNext`,
    // эга 2026-12-07) — бу ерда алоҳида тўхтатиш/ишга тушириш йўқ.
    try {
      final clip = await _fullOwnClip(tapped);
      if (!mounted) return;
      final deleted = await confirmDeleteTvClip(context, clip);
      if (!deleted || !mounted) return;
      final i = _clips.indexWhere((c) => c.id == clip.id);
      if (i >= 0) _clips.removeAt(i);
      if (_clips.isEmpty) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('tv_market_delete_done'))),
        );
        return;
      }
      final next = i.clamp(0, _clips.length - 1);
      _currentIndex = next;
      setState(() {});
      if (_pageCtrl.hasClients) {
        _pageCtrl.jumpToPage(next);
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('tv_market_delete_done'))),
      );
      if (tvCanPlay) unawaited(_activate(next));
    } catch (e) {
      debugPrint('[TvMarketFeed] delete $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('tv_market_delete_failed'))),
        );
        if (tvCanPlay) tvOnPlaybackAllowed();
      }
    }
  }

  Future<void> _onEdit(TvClip tapped) async {
    tvOnPlaybackBlocked();
    final clip = await _fullOwnClip(tapped);
    if (!mounted) return;
    final updated = await Navigator.push<TvClip>(
      context,
      MaterialPageRoute(
        builder: (_) => TvPublishScreen(editClip: clip),
      ),
    );
    if (!mounted) return;
    if (updated != null) {
      final i = _clips.indexWhere((c) => c.id == updated.id);
      if (i >= 0) {
        setState(() => _clips[i] = updated);
      }
    }
    if (tvCanPlay) tvOnPlaybackAllowed();
  }

  Future<void> _openSearch() async {
    tvOnPlaybackBlocked();
    final clip = await Navigator.push<TvClip>(
      context,
      MaterialPageRoute(
        builder: (_) => TvClipSearchScreen(
          districtId: _filterDistrictId,
          districtLabel: _filterChipLabel(),
        ),
      ),
    );
    if (!mounted) return;
    if (clip == null) {
      if (tvCanPlay) tvOnPlaybackAllowed();
      return;
    }
    final existing = _clips.indexWhere((c) => c.id == clip.id);
    if (existing >= 0) {
      _currentIndex = existing;
      setState(() {});
      if (_pageCtrl.hasClients) _pageCtrl.jumpToPage(existing);
      unawaited(_activate(existing));
      return;
    }
    setState(() {
      _clips.insert(0, clip);
      _currentIndex = 0;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_pageCtrl.hasClients) _pageCtrl.jumpToPage(0);
      unawaited(_activate(0));
    });
  }

  Future<void> _openPublish() async {
    tvOnPlaybackBlocked();
    // Эга 2026-11-29: «Реклама ва Эълонлар» табида жойлаш — «Реклама бериш» маркази, «AVAGram видео» танланган
    // (оддий видео бошқа табларда аввалгидек).
    if (_tabController.index == kTvAdsTabIndex) {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const AdCenterScreen(initial: AdPlacementKind.avagram)),
      );
      return;
    }
    final result = await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const TvPublishScreen()),
    );
    if (!mounted) return;
    if (result == true) {
      await _loadClips();
    } else if (tvCanPlay) {
      tvOnPlaybackAllowed();
    }
  }

  String get _meId => canonicalPhoneId(_mePhone);

  /// Йўриқнома (эга 2026-12-20, G2): лента бўш (хатосиз) — биринчи бўлиб видео жойлаш маслаҳати (бир марта).
  /// Ҳеч нарса қурмайди.
  Widget? _guideEmpty() {
    if (_loadErrorKey == null) {
      avaGuideTip(context, AvaGuideSections.avagram, AvaGuideTriggers.tvEmpty,
          actions: {AvaGuideActions.publish: () => unawaited(_openPublish())});
    }
    return null;
  }

  Future<void> _onLike(TvClip clip) async {
    final uid = _meId;
    if (uid.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('tv_market_like_need_auth'))),
      );
      return;
    }
    if (!_likeBusy.add(clip.id)) return;
    final was = _likedIds.contains(clip.id);
    // Йўриқнома (G2): биринчи ёқтириш — сақлаш тугмаси маслаҳати (бир марта).
    if (!was) avaGuideTip(context, AvaGuideSections.avagram, AvaGuideTriggers.tvLike);
    setState(() {
      if (was) {
        _likedIds.remove(clip.id);
      } else {
        _likedIds.add(clip.id);
      }
      final i = _clips.indexWhere((c) => c.id == clip.id);
      if (i >= 0) {
        final n = _clips[i].likeCount + (was ? -1 : 1);
        _clips[i] = _clips[i].copyWith(likeCount: n < 0 ? 0 : n);
      }
    });
    try {
      final liked = await _repo.toggleLike(clipId: clip.id, likerId: uid);
      if (!mounted) return;
      setState(() {
        if (liked) {
          _likedIds.add(clip.id);
        } else {
          _likedIds.remove(clip.id);
        }
      });
    } catch (e) {
      debugPrint('[TvMarketFeed] like $e');
      if (!mounted) return;
      setState(() {
        if (was) {
          _likedIds.add(clip.id);
        } else {
          _likedIds.remove(clip.id);
        }
        final i = _clips.indexWhere((c) => c.id == clip.id);
        if (i >= 0) {
          final n = _clips[i].likeCount + (was ? 1 : -1);
          _clips[i] = _clips[i].copyWith(likeCount: n < 0 ? 0 : n);
        }
      });
    } finally {
      _likeBusy.remove(clip.id);
    }
  }

  Future<void> _onComment(TvClip clip) async {
    final uid = _meId;
    if (uid.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('tv_comment_need_auth'))),
      );
      return;
    }
    await openTvCommentSheet(
      context,
      clip: clip,
      viewerPhone: uid,
      viewerDisplayName: _meDisplayName,
      onCommentAdded: () {
        final i = _clips.indexWhere((c) => c.id == clip.id);
        if (i >= 0 && mounted) {
          setState(() {
            _clips[i] = _clips[i].copyWith(
              commentCount: _clips[i].commentCount + 1,
            );
          });
        }
      },
    );
  }

  /// «Улашиш» — фақат **видео файл** юборилади (эга қарори, 2026-09-24).
  /// Аввалги «ҳавола / видео» танлов варақаси олиб ташланди: босилиши билан
  /// видео тайёрланади ва тизим улашиш ойнаси очилади (Telegram каналига
  /// видеонинг ўзи + [kAvaShareCta] матни кетади).
  Future<void> _onShare(TvClip clip) async {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.tr('tv_share_preparing'))),
    );
    try {
      await shareTvClipVideo(clip);
    } catch (e) {
      debugPrint('[TvMarketFeed] share $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('tv_market_share_failed'))),
        );
      }
    }
  }

  Future<void> _onSave(TvClip clip) async {
    final uid = _meId;
    if (uid.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('tv_market_save_need_auth'))),
      );
      return;
    }
    if (!_saveBusy.add(clip.id)) return;
    final was = _savedIds.contains(clip.id);
    setState(() {
      if (was) {
        _savedIds.remove(clip.id);
      } else {
        _savedIds.add(clip.id);
      }
    });
    try {
      final saved = await _repo.toggleSave(userId: uid, clipId: clip.id);
      if (!mounted) return;
      setState(() {
        if (saved) {
          _savedIds.add(clip.id);
        } else {
          _savedIds.remove(clip.id);
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr(saved ? 'tv_market_saved' : 'tv_market_unsaved'),
          ),
        ),
      );
    } catch (e) {
      debugPrint('[TvMarketFeed] save $e');
      if (!mounted) return;
      setState(() {
        if (was) {
          _savedIds.add(clip.id);
        } else {
          _savedIds.remove(clip.id);
        }
      });
    } finally {
      _saveBusy.remove(clip.id);
    }
  }

  Future<void> _onOpenShop(TvClip tapped) async {
    tvOnPlaybackBlocked();
    final clip = tapped;
    final owner = _isOwner(clip);

    if (owner) {
      await _openOwnShop();
    } else {
      // Махфийлик 2-қисм (эга 2026-12-15, шартнома §3): канал/дўкон эга uid'и бўйича (телефон олинмайди).
      // Ўтиш даври fallback'и: uid'и ҳали йўқ эски клип (Firestore/v1 лента, backfill'гача) — аввалги телефон йўли.
      final uid = clip.ownerUid;
      if (uid.isEmpty && clip.ownerPhone.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('err_load_failed'))),
        );
        if (tvCanPlay) tvOnPlaybackAllowed();
        return;
      }
      // Дўкон саҳифаси (2026-10-25): дўкон кўзгуси (`tv_shops_u`) бўлмаса ҳам — видео маҳсулотга боғланган ёки
      // сотувчининг фаол маҳсулоти бор бўлса (йўналиш дўкони ҳам шу ерга тушади) — умумий канал эмас, онлайн дўкон.
      final hasShop = uid.isNotEmpty ? await _ownerHasShopByUid(uid, clip) : await _ownerHasShopByPhone(clip);
      if (!mounted) return;
      final displayName = _overlayName(clip);
      final district = clip.districtLabel.trim();
      final Widget screen = hasShop
          ? TvShopPublicScreen(
              ownerUid: uid,
              ownerPhone: uid.isEmpty ? clip.ownerPhone : '',
              highlightItemId: clip.shopItemId,
              ownerDisplayName: displayName,
              districtLabel: district,
              districtId: clip.districtId,
              source: 'video',
            )
          : TvChannelScreen(
              ownerUid: uid,
              ownerPhone: uid.isEmpty ? clip.ownerPhone : '',
              ownerDisplayName: displayName,
              districtLabel: district,
              districtId: clip.districtId,
              highlightClipId: clip.id,
              isOwner: false,
            );
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => screen),
      );
    }

    if (owner && mounted) {
      try {
        final ok = await _shopRepo.hasShop(_mePhone);
        if (mounted && ok != _hasMyShop) {
          setState(() => _hasMyShop = ok);
        }
      } catch (_) {}
    }
    if (mounted && tvCanPlay) tvOnPlaybackAllowed();
  }

  /// uid бўйича: дўкон кўзгуси (`tv_shops_u`), клип маҳсулотга боғланган ёки эганинг фаол маҳсулоти бор
  /// (`count`, фақат тенгликлар). Ўқиб бўлмаса — канал.
  Future<bool> _ownerHasShopByUid(String uid, TvClip clip) async {
    if (clip.shopItemId.isNotEmpty) return true;
    try {
      if (await _shopRepo.fetchShopByUid(uid) != null) return true;
      return await _shopRepo.countActiveByOwnerUid(uid) > 0;
    } catch (e) {
      debugPrint('[TvFeed] shop by uid: $e');
      return false;
    }
  }

  /// Эски йўл (uid'и ҳали йўқ клип): `tv_shops/{телефон}` ёки йўналиш дўкони (меҳмон ўқий олмайди — канал).
  Future<bool> _ownerHasShopByPhone(TvClip clip) async {
    if (clip.shopItemId.isNotEmpty) return true;
    try {
      if (await _shopRepo.hasShop(clip.ownerPhone)) return true;
      return (await BusinessRepository().fetchByOwner(canonicalPhoneId(clip.ownerPhone))).any((b) => !b.isBlocked);
    } catch (e) {
      debugPrint('[TvFeed] businesses: $e');
      return false;
    }
  }

  /// Эганинг ўз видеосидаги «Дўкон» тугмаси — «＋» менюсидаги билан БИР ХИЛ
  /// «Менинг дўконим» оқими (`openMyShop`): дўконлар рўйхати, дўкони йўқ бўлса —
  /// биринчи кириш. Аввал бу тугма фақат AVAGram мини-дўконини очар эди; у энди
  /// рўйхатдаги «AVAGram дўкони» бандида.
  Future<void> _openOwnShop() async {
    final phone = canonicalPhoneId(_mePhone);
    if (phoneDigits(phone).length < 9) return;
    final presence = await MyShopPresence.load(phone);
    if (!mounted) return;
    await openMyShop(
      context,
      phone: phone,
      presence: presence,
      preferMain: true,
      push: (screen) => Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (_) => screen),
      ),
    );
  }
  /// Клип каталог маҳсулотига боғланган (`clip.shopItemId`) — маҳсулотнинг ўзи очилади (2026-10-25). Маҳсулот
  /// клип эгасиники бўлиши шарт (видео бегона маҳсулотга адашиб боғланмасин), фаол бўлмаса — «вақтинча мавжуд эмас».
  /// Маҳсулот экранидаги дўкон тугмаси шу маҳсулотнинг ЎЗ йўналишини очади.
  Future<void> _onOpenProduct(TvClip clip) async {
    tvOnPlaybackBlocked();
    TvShopItem? item;
    try {
      item = await _shopRepo.fetchItem(clip.shopItemId);
    } catch (e) {
      debugPrint('[TvFeed] product: $e');
    }
    // Маҳсулот эгаси = клип эгаси — uid бўйича (махфийлик 2-қисм; эски ҳужжатда — телефон, [productForClip]).
    if (!mounted) return;
    final valid = productForClip(clip, item);
    if (valid == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('product_unavailable'))),
      );
      if (tvCanPlay) tvOnPlaybackAllowed();
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => TvShopItemDetailScreen(item: valid, showShopButton: true, source: 'video')),
    );
    if (mounted && tvCanPlay) tvOnPlaybackAllowed();
  }

  /// Клип улгуржи маҳсулотга боғланган — тафсилотга ўтиш (фаол бўлмаса
  /// ёки ўчирилган бўлса — огоҳлантириш).
  Future<void> _onOpenWholesale(TvClip clip) async {
    tvOnPlaybackBlocked();
    final product =
        await WholesaleProductsRepository().fetchById(clip.wholesaleProductId);
    if (!mounted) return;
    if (product == null || !product.isActive) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('tv_market_wholesale_unavailable'))),
      );
      if (tvCanPlay) tvOnPlaybackAllowed();
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => WholesaleProductDetailScreen(product: product),
      ),
    );
    if (mounted && tvCanPlay) tvOnPlaybackAllowed();
  }

  /// Клип кафе-ресторанга (ёки унинг таомига) боғланган — рестораннинг менюсига ўтиш (эга,
  /// 2026-10-19: «АВАГрамдаги видео босилса кафе-ресторандаги эгасига олиб келсин»). Ресторан
  /// тасдиқланмаган/ёпилган бўлса ёки ўқиб бўлмаса — огоҳлантириш (қоида: тасдиқланмаган ресторанни
  /// фақат а'золари ўқийди, шунинг учун рухсат хатоси ҳам «мавжуд эмас» деб қаралади).
  Future<void> _onOpenRestaurant(TvClip clip) async {
    tvOnPlaybackBlocked();
    Restaurant? restaurant;
    try {
      restaurant = await RestaurantsRepository().getRestaurant(clip.linkId);
    } catch (_) {
      restaurant = null;
    }
    if (!mounted) return;
    if (restaurant == null || !restaurant.isApproved) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('tv_market_restaurant_unavailable'))),
      );
      if (tvCanPlay) tvOnPlaybackAllowed();
      return;
    }
    final r = restaurant;
    ShopStatsRecorder.restaurantView(restaurantId: r.id, source: 'video');
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => RestaurantScreen(restaurant: r)),
    );
    if (mounted && tvCanPlay) tvOnPlaybackAllowed();
  }

  Future<void> _pickDistrictFilter() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1A1A1A),
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: ListView(
            children: [
              ListTile(
                title: Text(
                  context.tr('tv_market_all_districts'),
                  style: const TextStyle(color: Colors.white),
                ),
                trailing: _filterDistrictId.isEmpty
                    ? const Icon(Icons.check_rounded, color: Colors.white)
                    : null,
                onTap: () => Navigator.pop(ctx, ''),
              ),
              for (final d in _districts)
                ListTile(
                  title: Text(
                    d.nameFor(context.contentLang),
                    style: const TextStyle(color: Colors.white),
                  ),
                  trailing: _filterDistrictId == d.id
                      ? const Icon(Icons.check_rounded, color: Colors.white)
                      : null,
                  onTap: () => Navigator.pop(ctx, d.id),
                ),
            ],
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    setState(() {
      _filterDistrictId = picked;
      _loading = true;
    });
    _persistScope();
    unawaited(_refreshNewsBadge());
    await _loadClips();
  }

  /// Пастки тугмадаги матн. Фильтр қўйилмаган ҳолатда қисқа шакл
  /// («Туманлар») ишлатилади — тугма ихчам бўлиши керак. Танлаш
  /// ойнасидаги «барчаси» банди эса тўлиқ шаклда («Барча туманлар»)
  /// қолади, у ерда маъно аниқ бўлиши муҳимроқ.
  String _filterChipLabel() {
    for (final d in _districts) {
      if (d.id == _filterDistrictId) return d.nameFor(context.contentLang);
    }
    return context.tr('tv_market_districts_short');
  }

  Future<void> _pickRegionFilter() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1A1A1A),
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: ListView(
            children: [
              ListTile(
                title: Text(
                  context.tr('tv_market_all_regions'),
                  style: const TextStyle(color: Colors.white),
                ),
                trailing: _filterRegionId.isEmpty
                    ? const Icon(Icons.check_rounded, color: Colors.white)
                    : null,
                onTap: () => Navigator.pop(ctx, ''),
              ),
              for (final r in _regions)
                ListTile(
                  title: Text(
                    r.nameFor(context.contentLang),
                    style: const TextStyle(color: Colors.white),
                  ),
                  trailing: _filterRegionId == r.id
                      ? const Icon(Icons.check_rounded, color: Colors.white)
                      : null,
                  onTap: () => Navigator.pop(ctx, r.id),
                ),
            ],
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    setState(() {
      _filterRegionId = picked;
      // Туман вилоятга тегишли — вилоят ўзгарса эски туман фильтри
      // бошқа вилоятники бўлиб қолиши мумкин, шунинг учун тозаланади.
      _filterDistrictId = '';
      _loading = true;
    });
    _persistScope();
    unawaited(_refreshNewsBadge());
    await _loadDistricts();
    await _loadClips();
  }

  /// Пастки қатордаги ҳудуд фильтрлари: [туман] [вилоят]. Тор экранда
  /// сиқилиб, матни қисқаради — қатор бузилмайди.
  Widget _areaFilters() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: _AreaFilterChip(
            label: _filterChipLabel(),
            onTap: _pickDistrictFilter,
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: _AreaFilterChip(
            label: _regionChipLabel(),
            onTap: _pickRegionFilter,
          ),
        ),
      ],
    );
  }

  /// Клип эгасининг кўрсатиладиган исми. Аввал overlay исми, у бўш
  /// бўлса клипдаги `ownerName` — эски мантиқ айнан сақланади.
  ///
  /// Профил блоки AppBar'дан ўнг тугмалар устунига кўчди: у ерда ҳар
  /// бир саҳифа ўз эгасини чизади, шунинг учун свайп пайтида исм
  /// кечикмайди (аввал `_currentIndex` фақат свайп тугагач янгиланарди).
  String _ownerDisplayName(TvClip clip) {
    final labeled = tvOwnerDisplayName(_overlayName(clip));
    return labeled.isNotEmpty ? labeled : tvOwnerDisplayName(clip.ownerName);
  }

  /// Қаранг: [_filterChipLabel] — қисқа/тўлиқ шакл изоҳи.
  String _regionChipLabel() {
    for (final r in _regions) {
      if (r.id == _filterRegionId) return r.nameFor(context.contentLang);
    }
    return context.tr('tv_market_regions_short');
  }

  @override
  void dispose() {
    tvUnbindPlayback();
    _viewRecorder.dispose();
    _playbackAnalytics.dispose();
    _hideBadgeTimer?.cancel();
    _qualitySub?.cancel();
    // `_pool` endi shared (T3) — instance'ni emas, faqat shu screen ishlatgan
    // controller'larni bo'shatamiz; boshqa screen (Home) o'zi qayta prepare
    // qiladi (`didPopNext` → `tvOnPlaybackAllowed`).
    unawaited(_pool.releaseAll());
    _pageCtrl.dispose();
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AvaBubbleScope(hidden: true, child: Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        titleSpacing: 0,
        // Сарлавҳа бўш: ҳудуд фильтрлари пастки қаторга, эга профили
        // эса ўнг тугмалар устунига (хатчўп остига) кўчирилган.
        actions: [
          IconButton(
            tooltip: context.tr('tv_market_search'),
            onPressed: _openSearch,
            icon: const _BoldIcon(Icons.search_rounded, size: 26),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _PublishArrowHint(),
                const SizedBox(width: 4),
                AvaGuideSpot(
                  id: AvaGuideSpots.tvPublish,
                  radius: 22,
                  child: Tooltip(
                  message: context.tr('tv_publish_fab'),
                  // Кўриниши 30% кичик (43→30), лекин БОСИШ МАЙДОНИ 44×44
                  // бўлиб қолади — акс ҳолда тугма Material'нинг минимал
                  // ўлчамидан (48dp) анча кичик бўлиб, тегиш қийинлашарди.
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: _openPublish,
                      borderRadius: BorderRadius.circular(22),
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: Center(
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFF1744),
                              borderRadius: BorderRadius.circular(10),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x80FF1744),
                                  blurRadius: 6,
                                  offset: Offset(0, 2),
                                ),
                              ],
                            ),
                            child: const Icon(
                              Icons.videocam_rounded,
                              color: Colors.white,
                              size: 17.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                ),
              ],
            ),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: AvaGuideSpot(id: AvaGuideSpots.tvTabs, radius: 8, child: TabBar(
            controller: _tabController,
            isScrollable: false,
            // Material 3 таблар қатори остига тўлиқ кенгликдаги
            // ажратувчи чизиқ чизади — у олиб ташланди. Яшил
            // индикатор (қайси таб очиқлиги) жойида қолади.
            dividerHeight: 0,
            indicatorColor: AvaLight.ok,
            indicatorWeight: 2.5,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white60,
            labelPadding: const EdgeInsets.symmetric(horizontal: 4),
            labelStyle: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 11.5,
              height: 1.15,
            ),
            unselectedLabelStyle: const TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 11.5,
              height: 1.15,
            ),
            tabs: [
              tvFeedTabLabel(context.tr('tv_tab_avagram')),
              tvFeedTabLabel(
                context.tr('tv_tab_news'),
                badgeKey: const ValueKey('tv_news_unread_dot'),
                showBadge: tvNewsHasUnread(latest: _newsLatestAt, seen: _newsSeenAt),
                badgeLabel: context.tr('tv_news_unread'),
              ),
              tvFeedTabLabel(context.tr('tv_tab_ads')),
            ],
          )),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Colors.white))
          : _clips.isEmpty
              // Ҳудуд тугмалари одатда клип ичида чизилади — бўш/хато
              // ҳолатда ҳам кўринсин, акс ҳолда видеоси йўқ ҳудуд
              // танланса, бошқасига қайтиб бўлмасди (танлов сақланади).
              ? _guideEmpty() ?? TvFeedEmptyView(
                  errorKey: _loadErrorKey,
                  onPublish: _openPublish,
                  onRetry: _retryLoad,
                  onBack: _goBack,
                  filters: _areaFilters(),
                )
              : PageView.builder(
                  controller: _pageCtrl,
                  scrollDirection: Axis.vertical,
                  physics: const TvSwipePhysics(
                    parent: BouncingScrollPhysics(),
                    commitFraction: 0.075,
                  ),
                  itemCount: _clips.length,
                  onPageChanged: _onPageChanged,
                  itemBuilder: (context, index) {
                    final clip = _clips[index];
                    final isActive = index == _currentIndex;
                    final ctrl = _pool[_urlFor(clip)];
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        TvClipPoster(
                          url: clip.posterUrl,
                          fit: BoxFit.contain,
                        ),
                        if (!clip.canStartPlayback)
                          const TvClipProcessingBadge(),
                        if (isActive &&
                            ctrl != null &&
                            ctrl.value.isInitialized)
                          // Видео ҲЕЧ ҚАЧОН қирқилмайди: ўз нисбати билан
                          // марказда туради, тепа-пастда (ёки ён томонда)
                          // тим қора фон қолади. Постер ҳам `contain` —
                          // қора йўлакда қирқилган расм кўринмайди.
                          Center(
                            child: AspectRatio(
                              aspectRatio: ctrl.value.aspectRatio,
                              child: VideoPlayer(ctrl),
                            ),
                          ),
                        if (isActive)
                          Positioned.fill(
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onTap: _togglePlayPause,
                            ),
                          ),
                        TvClipOverlay(
                          clip: clip,
                          ownerName: _ownerDisplayName(clip),
                          isOwner: _isOwner(clip),
                          filters: _areaFilters(),
                          liked: _likedIds.contains(clip.id),
                          saved: _savedIds.contains(clip.id),
                          onContact: () => _onContact(clip),
                          onDelete: () => _onDelete(clip),
                          onEdit: () => _onEdit(clip),
                          onLike: () => _onLike(clip),
                          onComment: () => _onComment(clip),
                          onShare: () => _onShare(clip),
                          onSave: () => _onSave(clip),
                          onOpenShop: _showShopBtn(clip)
                              ? () => _onOpenShop(clip)
                              : null,
                          onOpenWholesale: clip.wholesaleProductId.isNotEmpty
                              ? () => _onOpenWholesale(clip)
                              : null,
                          onOpenRestaurant: clip.isRestaurantLinked
                              ? () => _onOpenRestaurant(clip)
                              : null,
                          onOpenProduct: clip.shopItemId.isNotEmpty
                              ? () => _onOpenProduct(clip)
                              : null,
                        ),
                        if (isActive)
                          TvPlayPauseBadge(
                            playing: ctrl?.value.isPlaying ?? false,
                            visible: _showPlayPause,
                            onTap: _togglePlayPause,
                          ),
                      ],
                    );
                  },
                ),
    ));
  }
}

/// «Реклама ва Эълонлар» таби индекси ([_categoriesForTab] даги case 2).
const int kTvAdsTabIndex = 2;

/// Таб ёзуви (матн қутиси) остидан яшил индикатор чизиғигача, px (эга 2026-11-06: 1 px).
const double kTvTabLabelGap = 1;

/// Таб баландлиги (Flutter `Tab` стандарти, матнли таб) — ёзув шу қутининг ПАСТИГА қўйилади.
const double _kTvTabHeight = 46;

/// Узун ёрлиқлар (мас. «Реклама ва эълонлар») экранга сиғиши учун 2
/// қаторга ўралади — қирқилмайди, isScrollable шарт эмас. Ёзув таб ўртасида
/// эмас, пастида: индикатор чизиғигача [kTvTabLabelGap].
@visibleForTesting
Tab tvFeedTabLabel(String text, {Key? badgeKey, bool showBadge = false, String badgeLabel = ''}) {
  final label = Text(
    text,
    textAlign: TextAlign.center,
    maxLines: 2,
    softWrap: true,
    overflow: TextOverflow.ellipsis,
  );
  // widthFactor: 1 — ёзув кенглигича қолади (индикатор ёзув остида, таб бўйлаб эмас).
  Widget atBottom(Widget child) => SizedBox(
        height: _kTvTabHeight,
        child: Align(
          alignment: Alignment.bottomCenter,
          widthFactor: 1,
          child: Padding(padding: const EdgeInsets.only(bottom: kTvTabLabelGap), child: child),
        ),
      );
  if (!showBadge) return Tab(height: _kTvTabHeight, child: atBottom(label));
  // Ўқилмаган янгилик: ёзув ёнида кичик нуқта (Semantics — экран ўқувчи учун).
  return Tab(
    height: _kTvTabHeight,
    child: atBottom(Semantics(
      label: badgeLabel,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: label),
          const SizedBox(width: 4),
          Container(
            key: badgeKey,
            width: 8,
            height: 8,
            decoration: const BoxDecoration(color: AppColors.error, shape: BoxShape.circle),
          ),
        ],
      ),
    )),
  );
}

/// Ҳудуд фильтри тугмаси — туман ва вилоят учун бир хил.
class _AreaFilterChip extends StatelessWidget {
  const _AreaFilterChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(9, 6, 4, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 11.5,
                  ),
                ),
              ),
              const Icon(
                Icons.arrow_drop_down_rounded,
                color: Colors.white,
                size: 18,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Камерага қараган қалин қизил стрелка — «шу ердан қўшинг».
/// Ўлчами 30% кичрайтирилди (31×20 → 21.7×14).
class _PublishArrowHint extends StatelessWidget {
  const _PublishArrowHint();

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(21.7, 14),
      painter: _ThickRightArrowPainter(),
    );
  }
}

/// «Қалин» иконка. `MaterialIcons` — static шрифт, шунинг учун
/// `Icon(weight: ...)` унга таъсир қилмайди. Бир глифни атрофга
/// [spread] пиксел силжитиб бир неча марта чизамиз — натижада ҳарф
/// йўғонлашади (шрифт алмаштирмасдан).
class _BoldIcon extends StatelessWidget {
  const _BoldIcon(this.icon, {this.size = 26});

  final IconData icon;
  final double size;

  /// Глиф неча пиксел силжитиб такрорланади.
  static const _spread = 0.7;

  @override
  Widget build(BuildContext context) {
    final glyph = Icon(icon, color: Colors.white, size: size);
    return Stack(
      alignment: Alignment.center,
      children: [
        for (final o in const [
          Offset(-_spread, 0),
          Offset(_spread, 0),
          Offset(0, -_spread),
          Offset(0, _spread),
        ])
          Transform.translate(offset: o, child: glyph),
        Icon(
          icon,
          color: Colors.white,
          size: size,
          shadows: const [Shadow(blurRadius: 4, color: Colors.black54)],
        ),
      ],
    );
  }
}

class _ThickRightArrowPainter extends CustomPainter {
  static const _red = Color(0xFFFF1744);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = _red
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final shadow = Paint()
      ..color = const Color(0x73000000)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);

    final shaftH = size.height * 0.42;
    final shaftW = size.width * 0.52;
    final cy = size.height / 2;

    final path = Path()
      ..moveTo(0, cy - shaftH / 2)
      ..lineTo(shaftW, cy - shaftH / 2)
      ..lineTo(shaftW, 0)
      ..lineTo(size.width, cy)
      ..lineTo(shaftW, size.height)
      ..lineTo(shaftW, cy + shaftH / 2)
      ..lineTo(0, cy + shaftH / 2)
      ..close();

    canvas.drawPath(path.shift(const Offset(0, 1.5)), shadow);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
