import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/module_geo_policy.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../tv_market/models/tv_clip.dart';
import '../../tv_market/repositories/tv_clips_repository.dart';
import '../../tv_market/widgets/tv_clip_poster.dart';
import 'home_info_ticker.dart' show kHomeBannerArtAsset;

/// Бош саҳифа реклама каруселлари (эга 2026-11-28): «Бозорлар», «Эълон ва хизматлар»,
/// «Транспорт ва логистика» бўлимларидан кейин.
///
/// Айланиш механикаси — эски `PromoCarousel`дан (320d6867, 2026-06-19; 6be8a0a1 да
/// олиб ташланган): виртуал чексиз `PageView`, ўнгдан чапга автоматик ўтиш, тегинилса
/// тўхтайди. Фарқи: эски баннерлар кодда қотирилган 8 та модул эди; энди манба —
/// пуллик реклама (AVAGram `tv_clips`, `category == 'ad'`, тариф «Реклама жойлашуви:
/// Home» — `adTier` `home`/`premium`/`pro_max`, [TvClip.showsOnHome]).
///
/// [beforeServices] (эга 2026-11-29: «Агар реклама кўпайса Эълон ва Хизматлар бўлими олдига ҳам битта реклама
/// банери қўш») — 4-карусел, фақат пуллик реклама [kHomeAdFourthCarouselMin] тадан кўп бўлганда кўринади.
enum HomeAdPlacement { markets, services, transport, beforeServices }

/// 4-карусел ([HomeAdPlacement.beforeServices]) шу сондан бошлаб кўринади — ҳар карусел бошқа рекламадан
/// бошлайди, бир вақтда такрор йўқ (PROPOSED 2026-11-29, эга тасдиғи кутилмоқда).
const int kHomeAdFourthCarouselMin = 4;

/// Реклама сонига қараб кўринадиган каруселлар (тартиб — бош саҳифадаги эмас, тақсимлаш тартиби).
List<HomeAdPlacement> homeAdActivePlacements(int adCount) =>
    adCount >= kHomeAdFourthCarouselMin
        ? HomeAdPlacement.values
        : const [HomeAdPlacement.markets, HomeAdPlacement.services, HomeAdPlacement.transport];

bool homeAdPlacementVisible(HomeAdPlacement p, int adCount) =>
    homeAdActivePlacements(adCount).contains(p);

/// Айланишдаги улуш (PROPOSED 2026-11-29: «кўп тўлаган кўпроқ»): тариф даражаси — home 1, premium 2,
/// pro_max 3 (мавжуд [TvClip.adBoostWeight] жадвалидан −1; реклама нархи тариф бўйича ўсади).
int homeAdWeight(TvClip c) {
  final w = c.adBoostWeight - 1;
  return w < 1 ? 1 : w;
}

/// Бир карусел ичидаги кетма-кетлик: smooth weighted round-robin (splash айланиши билан бир хил усул),
/// кетма-кет бир хил слайд (айлана бўйича ҳам) битта қилинади — карусел ўзига ўзи «ўтмасин».
List<TvClip> homeAdWeightedSequence(List<TvClip> bucket) {
  if (bucket.length <= 1) return List.of(bucket);
  final list = [...bucket]..sort((a, b) => a.id.compareTo(b.id));
  final total = list.fold<int>(0, (s, c) => s + homeAdWeight(c));
  final cw = {for (final c in list) c.id: 0};
  final out = <TvClip>[];
  for (var step = 0; step < total; step++) {
    TvClip? best;
    for (final c in list) {
      cw[c.id] = cw[c.id]! + homeAdWeight(c);
      if (best == null || cw[c.id]! > cw[best.id]!) best = c;
    }
    cw[best!.id] = cw[best.id]! - total;
    if (out.isEmpty || out.last.id != best.id) out.add(best);
  }
  while (out.length > 1 && out.last.id == out.first.id) {
    out.removeLast();
  }
  return out;
}

/// Рекламаларни кўринадиган каруселларга тақсимлаш (эга 2026-11-29 «ким қанча реклама берса шунча карусел»):
/// реклама сони каруселлардан кам бўлмаса — ҳар реклама ФАҚАТ битта каруселда (бир вақтда такрор йўқ);
/// оғирроқ (қимматроқ тариф) реклама камроқ «қўшни» билан ўз каруселини бўлишади → кўпроқ кўринади.
/// Кам бўлса (1–2) — учала карусел битта рўйхатни турли бошланғич слайддан кўрсатади (аввалгидек).
Map<HomeAdPlacement, List<TvClip>> homeAdDistribution(List<TvClip> ads) {
  final active = homeAdActivePlacements(ads.length);
  if (ads.length < active.length) {
    return {for (final p in active) p: List.of(ads)};
  }
  final sorted = [...ads]..sort((a, b) {
      final w = homeAdWeight(b).compareTo(homeAdWeight(a));
      return w != 0 ? w : a.id.compareTo(b.id);
    });
  final buckets = [for (final _ in active) <TvClip>[]];
  final totals = List<int>.filled(active.length, 0);
  for (final c in sorted) {
    var best = 0;
    for (var i = 1; i < active.length; i++) {
      if (totals[i] < totals[best] ||
          (totals[i] == totals[best] && buckets[i].length < buckets[best].length)) {
        best = i;
      }
    }
    buckets[best].add(c);
    totals[best] += homeAdWeight(c);
  }
  return {
    for (var i = 0; i < active.length; i++) active[i]: homeAdWeightedSequence(buckets[i]),
  };
}

/// «Реклама бериш» ўрни: мегафон расми (banner_megaphone_v1.webp 400×312) нисбати.
const double kHomeAdPlaceholderArtAspect = 400 / 312;

/// Эга 2026-11-28 (2): мегафон баннернинг ЧАП четига ёпишган, бутун баландликни тўлдиради;
/// эни = баландлик × нисбат, лекин тор экранда карта энининг шу улушидан ошмайди (матнга жой).
const double kHomeAdPlaceholderArtMaxFraction = 0.4;

/// Эга 2026-11-28 (3): «Реклама бериш» ўрни splash НАМУНА реклама фони билан бир хил крем ранг
/// (креатив `house_uz_Latn` фонидан олинган: юқори #FDEEDC → паст #FAE0C2). Фон ёруғ/тўқ
/// мавзуда ўзгармайди, шунинг учун матн ранги ҳам қатъий тўқ.
const Color kHomeAdPlaceholderBgTop = Color(0xFFFDEEDC);
const Color kHomeAdPlaceholderBgBottom = Color(0xFFFAE0C2);
const Color kHomeAdPlaceholderInk = Color(0xFF141414);

/// Мегафон эни (карта ўлчамидан).
double homeAdPlaceholderArtWidth(double cardWidth, double cardHeight) {
  final natural = cardHeight * kHomeAdPlaceholderArtAspect;
  final cap = cardWidth * kHomeAdPlaceholderArtMaxFraction;
  return natural < cap ? natural : cap;
}

/// Битта слайд (UI маълумоти; манбадан мустақил — тестланади).
@immutable
class HomeAdSlide {
  const HomeAdSlide({
    required this.id,
    required this.title,
    this.subtitle = '',
    this.imageUrl = '',
  });

  factory HomeAdSlide.fromClip(TvClip c) => HomeAdSlide(
        id: c.id,
        title: c.title,
        subtitle: c.displayOwnerName(''),
        imageUrl: c.posterUrl,
      );

  final String id;
  final String title;
  final String subtitle;
  final String imageUrl;
}

/// Каруселга тушадиган клиплар: фақат пуллик Home тарифидаги, ижро этиладиган реклама.
List<TvClip> homeCarouselAds(Iterable<TvClip> clips) => [
      for (final c in clips)
        if (c.isAd && c.showsOnHome && c.isPlayable) c,
    ];

/// Жойлашув калити учун маълумот модели ҳозирча йўқ (`tv_clips`да placement майдони йўқ —
/// қўшиш сервер+rules ўзгариши талаб қилади). Реклама каруселлар сонидан кам бўлса (1–2) учала карусел
/// БИТТА лентани турли бошланғич слайддан кўрсатади: markets → 0, services → 1, transport → 2 (mod N);
/// кўп бўлса — [homeAdDistribution] ҳар каруселга алоҳида рўйхат беради (эга 2026-11-29).
int homeAdCarouselStart(HomeAdPlacement placement, int count) =>
    count <= 0 ? 0 : placement.index % count;

/// Учала карусел учун битта юклагич (бош саҳифа очилганда / тортиб янгилашда 1 сўров, 37-банд).
class HomeAdCarouselFeed {
  HomeAdCarouselFeed({Future<List<TvClip>> Function()? load}) : _load = load;

  final Future<List<TvClip>> Function()? _load;

  /// Эга 2026-11-29 «карусел сони чекланмасин»: аввалги 10 та чеклов олиб ташланди — ҳамма пуллик Home
  /// рекламаси саҳифалаб юкланади ([collectAll]). [pageSize] — бир сўров.
  static const pageSize = 30;

  /// Фақат харажат/осилиш ҳимояси (37-банд; PROPOSED): муддати тугаган реклама `expireTvContent` да
  /// `expired` бўлади, шунинг учун фаол пуллик реклама амалда бундан анча кам.
  static const maxAds = 300;
  static const maxPages = 20;

  /// Саҳифалаб йиғиш (тестланади): [page] олдинги саҳифа ва кўрилган id'лар билан навбатдагисини беради.
  static Future<List<TvClip>> collectAll(
    Future<TvClipPage> Function(TvClipPage? prev, Set<String> seen) page, {
    int maxAds = HomeAdCarouselFeed.maxAds,
    int maxPages = HomeAdCarouselFeed.maxPages,
  }) async {
    final out = <TvClip>[];
    final seen = <String>{};
    TvClipPage? prev;
    for (var i = 0; i < maxPages && out.length < maxAds; i++) {
      final p = await page(prev, seen);
      for (final c in p.clips) {
        if (seen.add(c.id) && out.length < maxAds) out.add(c);
      }
      prev = p;
      if (!p.hasMore || p.clips.isEmpty) break;
    }
    return out;
  }

  final ValueNotifier<List<TvClip>> ads = ValueNotifier(const []);
  bool _loading = false;

  Future<void> refresh() async {
    if (_loading) return;
    _loading = true;
    try {
      final clips = await (_load?.call() ?? _fetch());
      ads.value = homeCarouselAds(clips);
    } catch (e) {
      // Хато — аввалги рўйхат қолади (бўш бўлса — «Реклама бериш» ўрни).
      debugPrint('[HomeAdCarousel] HOME_AD_CAROUSEL_LOAD_FAILED: $e');
    } finally {
      _loading = false;
    }
  }

  Future<List<TvClip>> _fetch() async {
    // AVAGram бош саҳифа бўлими билан бир хил ҳудуд қоидаси (D-GEO-1) ва мавжуд индекслар.
    final scope = GeoContext.homeScopeFor('tv_market');
    final repo = TvClipsRepository();
    final districtId = scope.level == GeoLevel.nation ? '' : scope.area.districtId;
    return collectAll((prev, seen) => repo.fetchHomePage(
          districtId: districtId,
          limit: pageSize,
          categories: const ['ad'],
          excludeIds: seen,
          nearbyCursor: prev?.nearbyCursor,
          allCursor: prev?.allCursor,
          nearbyExhausted: prev?.nearbyExhausted ?? false,
        ));
  }

  void dispose() => ads.dispose();
}

/// Карусел: 0 реклама — «Бу ерда сизнинг рекламангиз…» + «Реклама бериш»; 1 — статик;
/// N — ўнгдан чапга автоматик айланади (тегинилганда тўхтайди).
class HomeAdCarousel extends StatefulWidget {
  const HomeAdCarousel({
    super.key,
    required this.placement,
    required this.slides,
    required this.onOpen,
    required this.onAdvertise,
    this.interval = defaultInterval,
    this.resumeDelay = defaultResumeDelay,
  });

  static const defaultInterval = Duration(seconds: 4);
  static const defaultResumeDelay = Duration(seconds: 8);
  static const height = 104.0;

  final HomeAdPlacement placement;
  final List<HomeAdSlide> slides;

  /// Слайд босилди — [slides] ичидаги индекс.
  final void Function(int index) onOpen;
  final VoidCallback onAdvertise;
  final Duration interval;

  /// Қўйиб юборилгач, автоматик айланиш шунча вақтдан кейин тикланади.
  final Duration resumeDelay;

  @override
  State<HomeAdCarousel> createState() => _HomeAdCarouselState();
}

class _HomeAdCarouselState extends State<HomeAdCarousel> {
  static const _virtualCycles = 10000;

  PageController? _controller;
  Timer? _timer;
  Timer? _resumeTimer;
  bool _touched = false;

  int get _n => widget.slides.length;

  @override
  void initState() {
    super.initState();
    _setup();
  }

  @override
  void didUpdateWidget(HomeAdCarousel old) {
    super.didUpdateWidget(old);
    if (old.slides.length != _n || old.interval != widget.interval) _setup();
  }

  void _setup() {
    _timer?.cancel();
    _controller?.dispose();
    _controller = null;
    if (_n < 2) return;
    final start = homeAdCarouselStart(widget.placement, _n);
    _controller = PageController(initialPage: _virtualCycles * _n + start);
    _timer = Timer.periodic(widget.interval, (_) => _next());
  }

  void _next() {
    final c = _controller;
    if (!mounted || _touched || c == null || !c.hasClients) return;
    final page = c.page?.round();
    if (page == null) return;
    // Ўнгдан чапга: кейинги слайд ўнгдан киради.
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      c.jumpToPage(page + 1);
    } else {
      c.animateToPage(page + 1,
          duration: const Duration(milliseconds: 350), curve: Curves.easeInOut);
    }
  }

  void _onDown(PointerDownEvent _) {
    _resumeTimer?.cancel();
    _touched = true;
  }

  void _onUp(PointerEvent _) {
    _resumeTimer?.cancel();
    _resumeTimer = Timer(widget.resumeDelay, () => _touched = false);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _resumeTimer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (_n == 0) {
      body = _AdPlaceholder(onAdvertise: widget.onAdvertise);
    } else if (_n == 1) {
      body = _AdSlideCard(
          slide: widget.slides.first, onTap: () => widget.onOpen(0));
    } else {
      body = Listener(
        onPointerDown: _onDown,
        onPointerUp: _onUp,
        onPointerCancel: _onUp,
        child: PageView.builder(
          key: const ValueKey('home_ad_carousel_pages'),
          controller: _controller,
          itemBuilder: (context, i) {
            final idx = i % _n;
            return _AdSlideCard(
                slide: widget.slides[idx], onTap: () => widget.onOpen(idx));
          },
        ),
      );
    }
    return Padding(
      key: ValueKey('home_ad_carousel_${widget.placement.name}'),
      padding: const EdgeInsets.only(top: AvaSpace.homeSection),
      child: SizedBox(height: HomeAdCarousel.height, child: body),
    );
  }
}

class _AdSlideCard extends StatelessWidget {
  const _AdSlideCard({required this.slide, required this.onTap});

  final HomeAdSlide slide;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final radius = BorderRadius.circular(AvaRadius.card);
    return Material(
      key: ValueKey('home_ad_slide_${slide.id}'),
      color: c.surface,
      shape: RoundedRectangleBorder(
          borderRadius: radius, side: BorderSide(color: c.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 120,
              child: slide.imageUrl.isEmpty
                  ? ColoredBox(
                      color: c.surface2,
                      child:
                          Icon(Icons.campaign_rounded, color: c.ink2, size: 32))
                  : TvClipPoster(url: slide.imageUrl),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _AdChip(text: context.tr('tv_ad_label')),
                    const SizedBox(height: 4),
                    Text(
                      slide.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AvaText.homeCardTitle.copyWith(color: c.ink),
                    ),
                    if (slide.subtitle.isNotEmpty)
                      Text(
                        slide.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AvaText.homeCardCaption.copyWith(color: c.ink2),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 4, right: 8),
              child: Center(
                  child: Icon(Icons.chevron_right_rounded,
                      size: 24, color: c.ink3)),
            ),
          ],
        ),
      ),
    );
  }
}

class _AdChip extends StatelessWidget {
  const _AdChip({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return DecoratedBox(
      decoration: BoxDecoration(
          color: c.brandSoft, borderRadius: BorderRadius.circular(6)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        child: Text(text,
            style: AvaText.homeCardCaption
                .copyWith(color: c.brandText, fontSize: 11)),
      ),
    );
  }
}

class _AdPlaceholder extends StatelessWidget {
  const _AdPlaceholder({required this.onAdvertise});

  final VoidCallback onAdvertise;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final radius = BorderRadius.circular(AvaRadius.card);
    return Material(
      key: const ValueKey('home_ad_placeholder'),
      color: kHomeAdPlaceholderBgTop,
      shape: RoundedRectangleBorder(
          borderRadius: radius, side: BorderSide(color: c.line)),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        key: const ValueKey('home_ad_placeholder_bg'),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [kHomeAdPlaceholderBgTop, kHomeAdPlaceholderBgBottom],
          ),
        ),
        child: InkWell(
          onTap: onAdvertise,
          child: LayoutBuilder(
            builder: (context, box) {
              // Эга 2026-11-28: юқори баннердаги мегафон расми ЧАПДА, кўзгули (ўнгга — матнга қараган).
              // Эга 2026-11-28 (2): чап четга ёпишган (ички ораликсиз), бутун баландликни тўлдиради,
              // бурчакни картанинг Clip.antiAlias и кесади. Тор экранда энни чеклаганда даста томони
              // (кўзгудан кейин — чап чет) кесилади, оғзи ва товуш чизиқлари кўринади.
              final artW =
                  homeAdPlaceholderArtWidth(box.maxWidth, box.maxHeight);
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: artW,
                    child: Transform.flip(
                      key: const ValueKey('home_ad_placeholder_art'),
                      flipX: true,
                      child: Image.asset(
                        kHomeBannerArtAsset,
                        fit: BoxFit.cover,
                        // Кўзгудан олдинги чап = кўзгудан кейинги ўнг (оғиз томони) — шу сақланади.
                        alignment: Alignment.centerLeft,
                        errorBuilder: (_, __, ___) => Icon(
                            Icons.campaign_rounded,
                            size: 36,
                            color: c.brandText),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(0, 8, 12, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(
                            child: Text(
                              context.tr('home_ad_slot_title'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AvaText.homeCardTitle
                                  .copyWith(color: kHomeAdPlaceholderInk),
                            ),
                          ),
                          const SizedBox(height: 6),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: FilledButton(
                              key: const ValueKey('home_ad_placeholder_cta'),
                              onPressed: onAdvertise,
                              style: FilledButton.styleFrom(
                                backgroundColor: c.brand,
                                foregroundColor: c.brandInk,
                                visualDensity: VisualDensity.compact,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(context.tr('home_ad_slot_cta'),
                                  maxLines: 1),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
