import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/geo/geo_context.dart';
import '../../ad_center/home_banner_paid.dart';
import '../controllers/home_card_hints.dart';
import '../../ad_center/home_ticker_paid.dart' show homeTickerPaidUnits;
import 'ava_section.dart' show kHomeSectionGap;
import 'home_visibility.dart';

/// Бош саҳифа реклама каруселлари (эга 2026-11-28): «Бозорлар», «Эълон ва хизматлар»,
/// «Транспорт ва логистика» бўлимларидан кейин.
///
/// Айланиш механикаси — эски `PromoCarousel`дан (320d6867, 2026-06-19; 6be8a0a1 да
/// олиб ташланган): виртуал чексиз `PageView`, ўнгдан чапга автоматик ўтиш, тегинилса
/// тўхтайди. Фарқи: эски баннерлар кодда қотирилган 8 та модул эди; энди манба —
/// пуллик бош экран банери (эга 2026-11-29: расм 1120×400, кунлик тариф, модерация — `home_banner_paid`,
/// [HomeBannerPaidAd]). 2026-11-28 даги манба (AVAGram Home тарифи клиплари) ажратилди — у тарифлар AVAGram'нинг
/// бош экран бўлимидаги ўрнида қолади.
///
/// [beforeServices] (эга 2026-11-29: «Агар реклама кўпайса Эълон ва Хизматлар бўлими олдига ҳам битта реклама
/// банери қўш») — 4-карусел. Эга 2026-11-29 (кейинроқ): «4-карусел реклама бўлмаганда ҳам намуна расмлар билан
/// кўринсинми?» — «ҳа»: тўртала карусел доим кўринади (тақсимлаш тартиби — enum тартиби).
enum HomeAdPlacement { markets, services, transport, beforeServices }

/// Айланишдаги улуш (эга 2026-11-29: «кўпроқ тўлаганга фоиз нисбатида устунлик», splash/тепа банер билан бир хил):
/// бир туманга тушадиган кунлик тўлов (сервер ҳисоблайди). Аввалги манба — AVAGram Home тариф даражаси (1/2/3) эди.
int homeAdWeight(HomeBannerPaidAd c) => c.weight < 1 ? 1 : c.weight;

/// Бир карусел ичидаги кетма-кетлик: ҳар банер бир даврда ўз улушига тенг марта ([homeTickerPaidUnits] — ЭКУБ ва
/// 100 гача кичрайтириш, тепа банер билан бир хил), smooth weighted round-robin; кетма-кет бир хил слайд (айлана
/// бўйича ҳам) битта қилинади — карусел ўзига ўзи «ўтмасин».
List<HomeBannerPaidAd> homeAdWeightedSequence(List<HomeBannerPaidAd> bucket) {
  if (bucket.length <= 1) return List.of(bucket);
  final list = [...bucket]..sort((a, b) => a.id.compareTo(b.id));
  final units = homeTickerPaidUnits([for (final c in list) homeAdWeight(c)]);
  final w = {for (var i = 0; i < list.length; i++) list[i].id: units[i]};
  final total = units.fold<int>(0, (s, u) => s + u);
  final cw = {for (final c in list) c.id: 0};
  final out = <HomeBannerPaidAd>[];
  for (var step = 0; step < total; step++) {
    HomeBannerPaidAd? best;
    for (final c in list) {
      cw[c.id] = cw[c.id]! + w[c.id]!;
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

/// Банерларни каруселларга тақсимлаш (эга 2026-11-29 «ким қанча реклама берса шунча карусел»):
/// ҳар банер ФАҚАТ битта каруселда (бир вақтда такрор йўқ); кўпроқ тўлаган банер камроқ «қўшни» билан ўз каруселини
/// бўлишади → кўпроқ кўринади.
/// CONFIRMED (эга 2026-11-29 «ок»): банер каруселлардан кам бўлса — бир хил банер барча каруселда ТАКРОРЛАНМАЙДИ:
/// ҳар банер биттадан каруселга (тартиб: markets → services → transport → beforeServices), қолганларида бўш
/// рўйхат = намуна расмлар.
Map<HomeAdPlacement, List<HomeBannerPaidAd>> homeAdDistribution(List<HomeBannerPaidAd> ads) {
  const active = HomeAdPlacement.values;
  final sorted = [...ads]..sort((a, b) {
      final w = homeAdWeight(b).compareTo(homeAdWeight(a));
      return w != 0 ? w : a.id.compareTo(b.id);
    });
  final buckets = [for (final _ in active) <HomeBannerPaidAd>[]];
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

/// Эга 2026-11-29: «банер кенглиги экран кенглигидан сал кичикроқ ва марказда жойлашсин, чап ва ўнг томондан
/// ён томондаги банерлар чети кўриниб турсин». Карта эни = экран × [kHomeAdCardWidthFraction], нисбат
/// [kHomeAdCardAspect] (эга расмлари 2000×715 ≈ 2,8:1), карталар орасида [kHomeAdCardGap].
const double kHomeAdCardWidthFraction = 0.88;
const double kHomeAdCardAspect = 2.8;
const double kHomeAdCardGap = 8;

/// Кенг экранда (веб/планшет) баннер ҳаддан катта бўлмасин (PROPOSED) — ён карталар кўпроқ кўринади.
const double kHomeAdCardMaxWidth = 560;

/// Экран энидан карта эни.
double homeAdCardWidth(double screenWidth) {
  final w = screenWidth * kHomeAdCardWidthFraction;
  return w < kHomeAdCardMaxWidth ? w : kHomeAdCardMaxWidth;
}

/// Экран энидан карусел (карта) баландлиги.
double homeAdCardHeight(double screenWidth) => homeAdCardWidth(screenWidth) / kHomeAdCardAspect;

/// Расм юкланмаса — splash НАМУНА реклама фони билан бир хил крем ранг (эга 2026-11-28 (3);
/// креатив `house_uz_Latn` фонидан: юқори #FDEEDC → паст #FAE0C2).
const Color kHomeAdPlaceholderBgTop = Color(0xFFFDEEDC);
const Color kHomeAdPlaceholderBgBottom = Color(0xFFFAE0C2);

/// Эга 2026-11-29: «намуна учун реклама банерларига расмлар … ҳар бирига 4 тадан турлича»; эга берган 16 расм
/// (1120×400 WebP). Устида «Бу ерда сизнинг рекламангиз бўлиши мумкин» ва ўнг пастда «Реклама бериш» тугмаси.
/// Каруселда пуллик реклама бўлса намуналар кўринмайди.
const int kHomeAdSamplesPerCarousel = 4;

/// Намуна банердаги «Реклама бериш» тугмаси (эга 2026-11-29 «Б»): тўқ ярим шаффоф фон, баландлик 24.
const Color kHomeAdSampleCtaBg = Color(0x8C000000);
const double kHomeAdSampleCtaHeight = 24;

List<String> homeAdSampleAssets(HomeAdPlacement p) {
  final key = switch (p) {
    HomeAdPlacement.markets => 'markets',
    HomeAdPlacement.services => 'services',
    HomeAdPlacement.transport => 'transport',
    HomeAdPlacement.beforeServices => 'before_services',
  };
  return [
    for (var i = 1; i <= kHomeAdSamplesPerCarousel; i++)
      'assets/images/banners/home_ad_sample_${key}_$i.webp',
  ];
}

/// Битта слайд (UI маълумоти; манбадан мустақил — тестланади): банер расми ва видео бор-йўқлиги.
@immutable
class HomeAdSlide {
  const HomeAdSlide({
    required this.id,
    this.imageUrl = '',
    this.hasVideo = false,
  });

  factory HomeAdSlide.fromBanner(HomeBannerPaidAd b) => HomeAdSlide(id: b.id, imageUrl: b.imageUrl, hasVideo: b.hasVideo);

  final String id;
  final String imageUrl;
  final bool hasVideo;
}

/// Эга 2026-11-29: [homeAdDistribution] ҳар каруселга алоҳида рўйхат беради (такрорсиз; банер кам бўлса — қолган
/// каруселларда намуна расмлар). Бу функция фақат бир рўйхат ичидаги бошланғич слайдни беради.
int homeAdCarouselStart(HomeAdPlacement placement, int count) =>
    count <= 0 ? 0 : placement.index % count;

/// Тўртала карусел учун битта юклагич (бош саҳифа очилганда / тортиб янгилашда 1 сўров, 37-банд).
/// Манба (эга 2026-11-29): пуллик бош экран банерлари `home_banner_paid` — AVAGram клиплари эмас.
class HomeAdCarouselFeed {
  HomeAdCarouselFeed({Future<List<HomeBannerPaidAd>> Function()? load}) : _load = load {
    // Эга 2026-11-30: охирги юкланган рўйхат (телефонда, шу туманда) — скелетсиз дарҳол; сервер жавоби келгач янгиланади.
    final cached = load == null ? HomeCardHints.ads(HomeCardHints.adsBanner) : null;
    if (cached != null) {
      final now = DateTime.now();
      final a = GeoContext.active;
      ads.value = [for (final x in cached) if (x.isEligible(now, a.districtId, a.regionId)) x];
      loaded.value = true;
    }
  }

  final Future<List<HomeBannerPaidAd>> Function()? _load;

  final ValueNotifier<List<HomeBannerPaidAd>> ads = ValueNotifier(const []);

  /// Биринчи юклаш тугадими (муваффақиятли ёки хато билан). Ундан олдин карусел скелет
  /// кўрсатади — намуна расмлар ҳар очилишда бир лаҳза кўриниб, кейин рекламага
  /// алмашиб «лип» этмасин (UI/UX аудит 2026-11-28).
  final ValueNotifier<bool> loaded = ValueNotifier(false);
  bool _loading = false;

  Future<void> refresh() async {
    if (_loading) return;
    _loading = true;
    // Тармоқ осилиб қолса ҳам скелет абадий турмасин — [loadedTimeout] дан кейин намуналар.
    final guard = loaded.value
        ? null
        : Timer(loadedTimeout, () {
            if (!_disposed) loaded.value = true;
          });
    try {
      final list = await (_load?.call() ?? HomeBannerPaidRepository().fetchForActiveArea());
      if (_load == null) unawaited(HomeCardHints.saveAds(HomeCardHints.adsBanner, list));
      if (!_disposed) ads.value = list;
    } catch (e) {
      // Хато — аввалги рўйхат қолади (бўш бўлса — намуна расмлар).
      debugPrint('[HomeAdCarousel] HOME_AD_CAROUSEL_LOAD_FAILED: $e');
    } finally {
      guard?.cancel();
      _loading = false;
      if (!_disposed) loaded.value = true;
    }
  }

  static const loadedTimeout = Duration(seconds: 3);
  bool _disposed = false;

  void dispose() {
    _disposed = true;
    ads.dispose();
    loaded.dispose();
  }
}

/// Карусел: 0 реклама — 4 та намуна расм («Бу ерда сизнинг рекламангиз…» + «Реклама бериш»); 1 — статик;
/// 2+ — ўнгдан чапга автоматик айланади (тегинилганда тўхтайди). Жорий карта марказда, ён карталар чети кўринади.
class HomeAdCarousel extends StatefulWidget {
  const HomeAdCarousel({
    super.key,
    required this.placement,
    required this.slides,
    required this.onOpen,
    required this.onAdvertise,
    this.onVideo,
    this.interval = defaultInterval,
    this.resumeDelay = defaultResumeDelay,
    this.loading = false,
  });

  static const defaultInterval = Duration(seconds: 4);
  static const defaultResumeDelay = Duration(seconds: 8);

  /// Биринчи юклаш тугамаган — скелет (бўш карта), [slides] эътиборсиз.
  final bool loading;

  final HomeAdPlacement placement;
  final List<HomeAdSlide> slides;

  /// Слайд босилди — [slides] ичидаги индекс.
  final void Function(int index) onOpen;

  /// «▶ Видео» босилди (эга 2026-11-29 «иккаласи ҳам») — [slides] ичидаги индекс; видеоси бор слайдларда.
  final void Function(int index)? onVideo;
  final VoidCallback onAdvertise;
  final Duration interval;

  /// Қўйиб юборилгач, автоматик айланиш шунча вақтдан кейин тикланади.
  final Duration resumeDelay;

  @override
  State<HomeAdCarousel> createState() => _HomeAdCarouselState();
}

class _HomeAdCarouselState extends State<HomeAdCarousel> with HomeVisibilityMixin {
  static const _virtualCycles = 10000;

  PageController? _controller;
  Timer? _timer;
  Timer? _startTimer;
  Timer? _resumeTimer;
  bool _touched = false;

  /// Жорий слайд (индикатор нуқталари учун).
  final ValueNotifier<int> _current = ValueNotifier(0);

  /// Пуллик реклама йўқ — намуналар айланади.
  bool get _samples => !widget.loading && widget.slides.isEmpty;

  int get _n => _samples ? kHomeAdSamplesPerCarousel : widget.slides.length;

  /// Контроллер шу [PageController.viewportFraction] билан яратилган (экран эни ўзгарса қайта).
  double _fraction = 1;

  @override
  void initState() {
    super.initState();
    _setup();
  }

  @override
  void didUpdateWidget(HomeAdCarousel old) {
    super.didUpdateWidget(old);
    final oldN = (!old.loading && old.slides.isEmpty) ? kHomeAdSamplesPerCarousel : old.slides.length;
    if (oldN != _n ||
        old.loading != widget.loading ||
        (old.slides.isEmpty != widget.slides.isEmpty) ||
        old.interval != widget.interval) {
      _setup();
    }
  }

  void _setup() {
    _stopAuto();
    _controller?.dispose();
    _controller = null;
    if (widget.loading || _n < 2) return;
    final start = homeAdCarouselStart(widget.placement, _n);
    _current.value = start;
    _controller = PageController(
        initialPage: _virtualCycles * _n + start, viewportFraction: _fraction);
    if (homeVisible) _startAuto();
  }

  /// Автоматик айланиш. Учала карусел бир лаҳзада алмашмасин (кўз чалғимасин): жойлашув бўйича
  /// interval × 0 / ⅓ / ⅔ кечикиш билан бошланади, кейин бир хил интервал.
  void _startAuto() {
    _stopAuto();
    if (_controller == null) return;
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

  void _stopAuto() {
    _timer?.cancel();
    _startTimer?.cancel();
    _timer = null;
    _startTimer = null;
  }

  /// Аудит H7 (2026-12-07): бошқа таб / устида саҳифа / экрандан ташқарида — таймер тўхтайди, кўринганда давом этади.
  @override
  void onHomeVisibilityChanged(bool visible) {
    if (visible) {
      _startAuto();
    } else {
      _stopAuto();
    }
  }

  void _next() {
    final c = _controller;
    if (!mounted || _touched || !homeVisible || c == null || !c.hasClients) return;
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

  /// Экран эни ўзгарса (айланиш/веб ойна) контроллер янги улуш билан қайта яратилади, жорий слайд сақланади.
  void _syncFraction(double fraction) {
    if ((fraction - _fraction).abs() < 1e-6) return;
    _fraction = fraction;
    final old = _controller;
    if (old == null) return;
    final page = old.hasClients ? (old.page?.round() ?? old.initialPage) : old.initialPage;
    _controller = PageController(initialPage: page, viewportFraction: fraction);
    // Эски контроллер PageView'дан кейинги кадрда ажралади — шундан кейин ёпилади.
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  Widget _card(int idx) => _samples
      ? HomeAdSampleCard(
          index: idx,
          asset: homeAdSampleAssets(widget.placement)[idx],
          onAdvertise: widget.onAdvertise)
      : HomeBannerAdCard(
          key: ValueKey('home_ad_slide_${widget.slides[idx].id}'),
          image: widget.slides[idx].imageUrl.isEmpty ? null : homeAdBannerImage(widget.slides[idx].imageUrl),
          hasVideo: widget.slides[idx].hasVideo,
          onTap: () => widget.onOpen(idx),
          onVideo: widget.onVideo == null ? null : () => widget.onVideo!(idx),
        );

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: ValueKey('home_ad_carousel_${widget.placement.name}'),
      // Эга 2026-11-29: бўлимлар орасида ҳаммасида бир хил 12 px.
      padding: const EdgeInsets.only(top: kHomeSectionGap),
      // Эга 2026-11-28 (б): ёзув телефон шрифти катталигидан қатъи назар бир хил ўлчамда.
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.0,
        child: LayoutBuilder(builder: (context, box) {
          // Бош саҳифа 12/16 px ён ички чети ичида — ён карталар экран четигача кўриниши учун
          // карусел экран энига чиқарилади (марказ бир хил, ички чет симметрик).
          final screenW = MediaQuery.sizeOf(context).width;
          final fullW = screenW > box.maxWidth ? screenW : box.maxWidth;
          final cardW = homeAdCardWidth(fullW);
          final h = cardW / kHomeAdCardAspect;
          final cardLeft = (fullW - cardW) / 2;
          _syncFraction((cardW + kHomeAdCardGap) / fullW);

          final Widget body;
          if (widget.loading) {
            body = Center(child: SizedBox(width: cardW, child: const _AdSkeleton()));
          } else if (_n == 1) {
            body = Center(child: SizedBox(width: cardW, child: _card(0)));
          } else {
            body = Listener(
              onPointerDown: _onDown,
              onPointerUp: _onUp,
              onPointerCancel: _onUp,
              child: Stack(
                children: [
                  PageView.builder(
                    key: ValueKey(_samples ? 'home_ad_carousel_samples' : 'home_ad_carousel_pages'),
                    controller: _controller,
                    onPageChanged: (i) => _current.value = i % _n,
                    itemBuilder: (context, i) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: kHomeAdCardGap / 2),
                      child: _card(i % _n),
                    ),
                  ),
                  // Индикатор (UI/UX аудит 2026-11-28) — слайдлар билан сурилмайди, босишни ўтказади.
                  // Намуна: карта чап пастида (матн тепада, тугма ўнгда); пуллик банер: ўнг тепада (пастда «▶ Видео» ва
                  // «Реклама» белгиси).
                  Positioned(
                    left: _samples ? cardLeft + 10 : null,
                    right: _samples ? null : cardLeft + 10,
                    bottom: _samples ? 12 : null,
                    top: _samples ? null : 10,
                    child: IgnorePointer(
                      child: Center(child: HomeAdDots(count: _n, current: _current)),
                    ),
                  ),
                ],
              ),
            );
          }
          return SizedBox(
            height: h,
            child: OverflowBox(
              minWidth: fullW,
              maxWidth: fullW,
              alignment: Alignment.center,
              child: KeyedSubtree(
                key: _samples ? const ValueKey('home_ad_placeholder') : null,
                child: body,
              ),
            ),
          );
        }),
      ),
    );
  }
}

/// Жойлашув бўйича автоматик айланиш кечикиши улуши (интервалдан): markets 0, services ¼, transport ½,
/// beforeServices ¾ (эга 2026-11-29: 4-карусел ҳам — бир лаҳзада алмашмайди).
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
/// Нуқталар шу сонгача; кўп бўлса (эга 2026-11-29: карусел чекловсиз) — ихчам «3 / 14» ҳисоблагич (постер энига сиғади).
const int kHomeAdMaxDots = 10;

class HomeAdDots extends StatelessWidget {
  const HomeAdDots({super.key, required this.count, required this.current});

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
          child: count > kHomeAdMaxDots
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                  child: Text('${cur + 1} / $count',
                      key: const ValueKey('home_ad_dots_counter'),
                      style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600, height: 1.3)),
                )
              : Padding(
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

/// Банер расми декод эни, px — тавсия этилган банер ўлчами (1120×400). Каттароқ юкланган расм хотирага шу энгача
/// кичрайтириб ёзилади, кичиги катталаштирилмайди; диск кеши — илова қайта очилганда қайта юкланмайди (аудит H7).
const int kHomeAdBannerDecodeWidth = 1120;

ImageProvider homeAdBannerImage(String url) =>
    ResizeImage(CachedNetworkImageProvider(url), width: kHomeAdBannerDecodeWidth);

/// Пуллик бош экран банери картаси (эга 2026-11-29): рекламачи расми бутун картада (1120×400, 2,8 : 1); ўнг пастда
/// «Реклама» белгиси; видео бўлса — чап пастда «▶ Видео» тугмаси (босилса — видео), картанинг қолган қисми босилса —
/// рекламачи саҳифаси («иккаласи ҳам»). Харид экранидаги намуна ҳам шу виджет ([image] — хотирадаги расм).
class HomeBannerAdCard extends StatelessWidget {
  const HomeBannerAdCard({super.key, this.image, this.hasVideo = false, this.onTap, this.onVideo});

  final ImageProvider? image;
  final bool hasVideo;
  final VoidCallback? onTap;
  final VoidCallback? onVideo;

  static const videoKey = ValueKey('home_ad_banner_video');

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final img = image;
    return Material(
      color: kHomeAdPlaceholderBgTop,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AvaRadius.card)),
      clipBehavior: Clip.antiAlias,
      child: Stack(fit: StackFit.expand, children: [
        if (img != null)
          Image(
            image: img,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const _CreamFallback(),
          )
        else
          const _CreamFallback(),
        Positioned.fill(
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(onTap: onTap),
          ),
        ),
        Positioned(
          right: 10,
          bottom: 10,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(color: kHomeAdSampleCtaBg, borderRadius: BorderRadius.circular(AvaRadius.chip)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(context.tr('tv_ad_label'),
                    style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
        ),
        if (hasVideo)
          Positioned(
            left: 10,
            bottom: 10,
            child: Material(
              key: videoKey,
              color: kHomeAdSampleCtaBg,
              shape: const StadiumBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onVideo,
                child: SizedBox(
                  height: kHomeAdSampleCtaHeight,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 6, right: 10),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.play_arrow_rounded, size: 18, color: c.brand),
                      const SizedBox(width: 2),
                      Text(context.tr('home_ad_video'),
                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600, height: 1.2)),
                    ]),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

class _CreamFallback extends StatelessWidget {
  const _CreamFallback();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [kHomeAdPlaceholderBgTop, kHomeAdPlaceholderBgBottom],
          ),
        ),
      );
}

/// Намуна баннер (эга 2026-11-29): эга расми бутун картада; чап тепада «Бу ерда сизнинг рекламангиз бўлиши
/// мумкин», ўнг пастда «Реклама бериш» тугмаси. Карта ёки тугма босилса — «Реклама бериш» маркази.
/// Расм устидаги матн ўқилиши учун чап тепадан қорайтириш (расм ранги ҳар хил).
class HomeAdSampleCard extends StatelessWidget {
  const HomeAdSampleCard({
    super.key,
    required this.index,
    required this.asset,
    required this.onAdvertise,
  });

  final int index;
  final String asset;
  final VoidCallback onAdvertise;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final title = context.tr('home_ad_slot_title');
    return Material(
      key: ValueKey('home_ad_sample_$index'),
      color: kHomeAdPlaceholderBgTop,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AvaRadius.card)),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        label: title,
        child: LayoutBuilder(
          builder: (context, box) => Stack(
            fit: StackFit.expand,
            children: [
              Image.asset(
                asset,
                key: ValueKey('home_ad_sample_image_$index'),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [kHomeAdPlaceholderBgTop, kHomeAdPlaceholderBgBottom],
                    ),
                  ),
                ),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment(0.3, 0.7),
                    colors: [Color(0x99000000), Color(0x00000000)],
                  ),
                ),
              ),
              Positioned(
                left: 12,
                top: 10,
                width: box.maxWidth * 0.66,
                child: ExcludeSemantics(
                  child: Text(
                    title,
                    key: ValueKey('home_ad_sample_title_$index'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AvaText.homeCardTitle.copyWith(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                      shadows: const [Shadow(color: Color(0x80000000), blurRadius: 4)],
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(onTap: onAdvertise),
                ),
              ),
              // Эга 2026-11-29 «Б»: тўқ ярим шаффоф таблетка, оқ матн + бренд рангидаги «›»; матн 13 px ўзгармади,
              // майдонча кичикроқ (баландлик 30 → 24, ён чет 14 → 10/6). Карта ўзи ҳам босилади — кичик тугма етарли.
              Positioned(
                right: 10,
                bottom: 10,
                child: Material(
                  key: ValueKey('home_ad_sample_cta_$index'),
                  color: kHomeAdSampleCtaBg,
                  shape: const StadiumBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onAdvertise,
                    child: SizedBox(
                      height: kHomeAdSampleCtaHeight,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 10, right: 6),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Text(
                            context.tr('home_ad_slot_cta'),
                            maxLines: 1,
                            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600, height: 1.2),
                          ),
                          const SizedBox(width: 2),
                          Icon(Icons.chevron_right_rounded, size: 18, color: c.brand),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
