import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/module_geo_policy.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../tv_market/models/tv_clip.dart';
import '../../tv_market/repositories/tv_clips_repository.dart';
import '../../tv_market/widgets/tv_clip_poster.dart';
import 'ava_section.dart' show kHomeSectionGap;
import 'home_info_ticker.dart' show kHomeBannerArtAsset;

/// Бош саҳифа реклама каруселлари (эга 2026-11-28): «Бозорлар», «Эълон ва хизматлар»,
/// «Транспорт ва логистика» бўлимларидан кейин.
///
/// Айланиш механикаси — эски `PromoCarousel`дан (320d6867, 2026-06-19; 6be8a0a1 да
/// олиб ташланган): виртуал чексиз `PageView`, ўнгдан чапга автоматик ўтиш, тегинилса
/// тўхтайди. Фарқи: эски баннерлар кодда қотирилган 8 та модул эди; энди манба —
/// пуллик реклама (AVAGram `tv_clips`, `category == 'ad'`, тариф «Реклама жойлашуви:
/// Home» — `adTier` `home`/`premium`/`pro_max`, [TvClip.showsOnHome]).
enum HomeAdPlacement { markets, services, transport }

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
/// қўшиш сервер+rules ўзгариши талаб қилади). Шу сабабли учала карусел БИТТА лентани
/// турли бошланғич слайддан кўрсатади: markets → 0, services → 1, transport → 2 (mod N).
int homeAdCarouselStart(HomeAdPlacement placement, int count) =>
    count <= 0 ? 0 : placement.index % count;

/// Учала карусел учун битта юклагич (бош саҳифа очилганда / тортиб янгилашда 1 сўров, 37-банд).
class HomeAdCarouselFeed {
  HomeAdCarouselFeed({Future<List<TvClip>> Function()? load}) : _load = load;

  final Future<List<TvClip>> Function()? _load;

  /// Энг кўпи шунча реклама айланади.
  static const limit = 10;

  final ValueNotifier<List<TvClip>> ads = ValueNotifier(const []);

  /// Биринчи юклаш тугадими (муваффақиятли ёки хато билан). Ундан олдин карусел скелет
  /// кўрсатади — «Реклама бериш» ўрни ҳар очилишда бир лаҳза кўриниб, кейин рекламага
  /// алмашиб «лип» этмасин (UI/UX аудит 2026-11-28).
  final ValueNotifier<bool> loaded = ValueNotifier(false);
  bool _loading = false;

  Future<void> refresh() async {
    if (_loading) return;
    _loading = true;
    // Тармоқ осилиб қолса ҳам скелет абадий турмасин — [loadedTimeout] дан кейин «Реклама бериш» ўрни.
    final guard = loaded.value
        ? null
        : Timer(loadedTimeout, () {
            if (!_disposed) loaded.value = true;
          });
    try {
      final clips = await (_load?.call() ?? _fetch());
      if (!_disposed) ads.value = homeCarouselAds(clips);
    } catch (e) {
      // Хато — аввалги рўйхат қолади (бўш бўлса — «Реклама бериш» ўрни).
      debugPrint('[HomeAdCarousel] HOME_AD_CAROUSEL_LOAD_FAILED: $e');
    } finally {
      guard?.cancel();
      _loading = false;
      if (!_disposed) loaded.value = true;
    }
  }

  static const loadedTimeout = Duration(seconds: 3);
  bool _disposed = false;

  Future<List<TvClip>> _fetch() async {
    // AVAGram бош саҳифа бўлими билан бир хил ҳудуд қоидаси (D-GEO-1) ва мавжуд индекслар.
    final scope = GeoContext.homeScopeFor('tv_market');
    final page = await TvClipsRepository().fetchHomePage(
      districtId: scope.level == GeoLevel.nation ? '' : scope.area.districtId,
      limit: limit,
      categories: const ['ad'],
    );
    return page.clips;
  }

  void dispose() {
    _disposed = true;
    ads.dispose();
    loaded.dispose();
  }
}

/// Реклама слайди постери: карточка ичида [kHomeAdPosterInset] чет билан, бурчаги концентрик
/// (бош саҳифа карточкалари расми билан бир хил тил — [kHomeLiteImageInset]).
const double kHomeAdPosterWidth = 100;
const double kHomeAdPosterInset = 6;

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
    this.loading = false,
  });

  static const defaultInterval = Duration(seconds: 4);
  static const defaultResumeDelay = Duration(seconds: 8);

  /// UI/UX аудит 2026-11-28: 104 → 112 — «Реклама бериш» матни 360 px экранда 3 қаторда тўлиқ
  /// сиғади (аввал «…бўли…» деб кесиларди), постер 100×100. Матн масштаби 1.0 га қисилган
  /// (эга 2026-11-28 «б»), шунинг учун баландлик қатъий.
  static const height = 112.0;

  /// Биринчи юклаш тугамаган — скелет (бўш карта), [slides] эътиборсиз.
  final bool loading;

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
  Timer? _startTimer;
  Timer? _resumeTimer;
  bool _touched = false;

  /// Жорий слайд (индикатор нуқталари учун).
  final ValueNotifier<int> _current = ValueNotifier(0);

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
    _startTimer?.cancel();
    _controller?.dispose();
    _controller = null;
    if (_n < 2) return;
    final start = homeAdCarouselStart(widget.placement, _n);
    _current.value = start;
    _controller = PageController(initialPage: _virtualCycles * _n + start);
    // Учала карусел бир лаҳзада алмашмасин (кўз чалғимасин): жойлашув бўйича
    // interval × 0 / ⅓ / ⅔ кечикиш билан бошланади, кейин бир хил интервал.
    final offset = widget.interval * homeAdCarouselStagger(widget.placement);
    void periodic() => _timer = Timer.periodic(widget.interval, (_) => _next());
    if (offset == Duration.zero) {
      periodic();
    } else {
      _startTimer = Timer(offset, () {
        if (!mounted) return;
        _next();
        periodic();
      });
    }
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
    _startTimer?.cancel();
    _resumeTimer?.cancel();
    _controller?.dispose();
    _current.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (widget.loading) {
      body = const _AdSkeleton();
    } else if (_n == 0) {
      body = _AdPlaceholder(onAdvertise: widget.onAdvertise);
    } else if (_n == 1) {
      body = _AdSlideCard(
          slide: widget.slides.first, onTap: () => widget.onOpen(0));
    } else {
      body = Listener(
        onPointerDown: _onDown,
        onPointerUp: _onUp,
        onPointerCancel: _onUp,
        child: Stack(
          children: [
            PageView.builder(
              key: const ValueKey('home_ad_carousel_pages'),
              controller: _controller,
              onPageChanged: (i) => _current.value = i % _n,
              itemBuilder: (context, i) {
                final idx = i % _n;
                return _AdSlideCard(
                    slide: widget.slides[idx], onTap: () => widget.onOpen(idx));
              },
            ),
            // Индикатор (UI/UX аудит 2026-11-28: аввал N та реклама борлиги кўринмасди) — постер пастида,
            // слайдлар билан бирга сурилмайди; босишни ўтказиб юборади.
            Positioned(
              left: kHomeAdPosterInset,
              width: kHomeAdPosterWidth,
              bottom: kHomeAdPosterInset + 6,
              child: IgnorePointer(
                child: Center(child: _AdDots(count: _n, current: _current)),
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      key: ValueKey('home_ad_carousel_${widget.placement.name}'),
      // Эга 2026-11-29: бўлимлар орасида ҳаммасида бир хил 12 px.
      padding: const EdgeInsets.only(top: kHomeSectionGap),
      // Эга 2026-11-28 (б): ёзув телефон шрифти катталигидан қатъи назар бир хил ўлчамда.
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.0,
        child: SizedBox(height: HomeAdCarousel.height, child: body),
      ),
    );
  }
}

/// Жойлашув бўйича автоматик айланиш кечикиши улуши: markets 0, services ⅓, transport ⅔.
double homeAdCarouselStagger(HomeAdPlacement placement) => placement.index / HomeAdPlacement.values.length;

/// Биринчи юклаш пайтидаги скелет — карусел баландлигида бўш карта (контент сакрамайди).
class _AdSkeleton extends StatelessWidget {
  const _AdSkeleton();

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return DecoratedBox(
      key: const ValueKey('home_ad_skeleton'),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(AvaRadius.card),
      ),
    );
  }
}

/// Слайдлар сони ва жорийси: постер пастида ярим шаффоф тўқ «таблетка» ичида нуқталар
/// (ҳар қандай расм устида ўқилади). Жорийси — кенгроқ, бренд ранги.
class _AdDots extends StatelessWidget {
  const _AdDots({required this.count, required this.current});

  final int count;
  final ValueNotifier<int> current;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: current,
      builder: (context, cur, _) => Semantics(
        label: '${cur + 1} / $count',
        child: DecoratedBox(
          key: const ValueKey('home_ad_dots'),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(AvaRadius.chip),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < count; i++)
                  AnimatedContainer(
                    key: ValueKey('home_ad_dot_$i'),
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 1.5),
                    width: i == cur ? 10 : 5,
                    height: 5,
                    decoration: BoxDecoration(
                      color: i == cur ? AvaLight.brand : Colors.white.withValues(alpha: 0.75),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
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
            // UI/UX аудит 2026-11-28: постер карточка ичида 6 px чет билан, концентрик бурчак — бош саҳифа
            // карточкалари расми (100×64, шу чет) билан бир тил; чегара постер остида қолиб кетмайди.
            Padding(
              padding: const EdgeInsets.all(kHomeAdPosterInset),
              child: ClipRRect(
                key: ValueKey('home_ad_poster_${slide.id}'),
                borderRadius:
                    BorderRadius.circular(AvaRadius.card - kHomeAdPosterInset),
                child: SizedBox(
                  width: kHomeAdPosterWidth,
                  child: slide.imageUrl.isEmpty
                      ? ColoredBox(
                          color: c.surface2,
                          child: Icon(Icons.campaign_rounded,
                              color: c.ink2, size: 32))
                      : TvClipPoster(url: slide.imageUrl),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _AdChip(text: context.tr('tv_ad_label')),
                    const SizedBox(height: 4),
                    Flexible(
                      child: Text(
                        slide.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AvaText.homeCardTitle.copyWith(color: c.ink),
                      ),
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
                          // UI/UX аудит 2026-11-28: 2 қатор 16 px да эга матни 360 px экранда кесиларди
                          // («…бўли…») — 3 қатор, 15/1.2 (3 тилда тўлиқ сиғади).
                          Flexible(
                            child: Text(
                              context.tr('home_ad_slot_title'),
                              key: const ValueKey('home_ad_placeholder_title'),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: AvaText.homeCardTitle.copyWith(
                                  color: kHomeAdPlaceholderInk,
                                  fontSize: 15,
                                  height: 1.2),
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
