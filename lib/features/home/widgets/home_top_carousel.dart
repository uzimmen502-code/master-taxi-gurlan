import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../models/home_ticker_ad.dart';
import '../../ad_center/home_banner_paid.dart';
import '../../ad_center/home_ticker_paid.dart' show homeTickerPaidUnits;
import 'home_ad_carousel.dart';
import 'home_info_ticker.dart';
import 'home_visibility.dart';

/// Тепа карусел слайди тури.
enum HomeTopSlideKind { wallet, paid, sample, text }

/// Тепа карусел битта слайди (UI маълумоти; манбадан мустақил — тестланади).
@immutable
class HomeTopSlide {
  const HomeTopSlide._(this.kind, {this.paid, this.sampleIndex = 0, this.text});

  static const wallet = HomeTopSlide._(HomeTopSlideKind.wallet);
  const HomeTopSlide.paid(HomeBannerPaidAd ad) : this._(HomeTopSlideKind.paid, paid: ad);
  const HomeTopSlide.sample(int index) : this._(HomeTopSlideKind.sample, sampleIndex: index);

  /// [text] `null` — эга берган сукут матн ([HomeInfoTicker.defaultTexts]).
  const HomeTopSlide.text(HomeTickerAd? text) : this._(HomeTopSlideKind.text, text: text);

  final HomeTopSlideKind kind;
  final HomeBannerPaidAd? paid;
  final int sampleIndex;
  final HomeTickerAd? text;

  /// Слайдни таниш учун калит (тест ва `ValueKey`).
  String get id => switch (kind) {
        HomeTopSlideKind.wallet => 'wallet',
        HomeTopSlideKind.paid => 'paid_${paid!.id}',
        HomeTopSlideKind.sample => 'sample_$sampleIndex',
        HomeTopSlideKind.text => 'text_${text?.id ?? 'default'}',
      };
}

/// Тепа карусел намуна расмлари (пуллик реклама бўлмаганда). PROPOSED: эга берган 16 расмдан ҳар каруселдан биттадан
/// (4 та, турли мавзу) — алоҳида тепа намуналари берилмаган.
List<String> homeTopSampleAssets() => [
      for (final p in HomeAdPlacement.values) homeAdSampleAssets(p).first,
    ];

/// Тепа каруселдаги расмлар кетма-кетлиги: ҳар реклама бир даврда ўз улушига тенг марта ([homeTickerPaidUnits] — ЭКУБ
/// ва 100 гача кичрайтириш, splash/пастдаги банерлар билан бир хил), smooth weighted round-robin. Пастдаги
/// [homeAdWeightedSequence] дан фарқи — кетма-кет такрор бирлаштирилмайди: бу ерда расмлар орасида доим матн бор
/// (бирлаштирилса 2 : 1 улуш 1 : 1 бўлиб қолади).
List<HomeBannerPaidAd> homeTopWeightedImages(List<HomeBannerPaidAd> paid) {
  if (paid.length <= 1) return List.of(paid);
  final list = [...paid]..sort((a, b) => a.id.compareTo(b.id));
  final units = homeTickerPaidUnits([for (final c in list) homeAdWeight(c)]);
  final total = units.fold<int>(0, (s, u) => s + u);
  final cw = List<int>.filled(list.length, 0);
  final out = <HomeBannerPaidAd>[];
  for (var step = 0; step < total; step++) {
    var best = 0;
    for (var i = 0; i < list.length; i++) {
      cw[i] += units[i];
      if (cw[i] > cw[best]) best = i;
    }
    cw[best] -= total;
    out.add(list[best]);
  }
  return out;
}

/// Слайдлар тартиби (эга 2026-11-30, «тўғри»): ҳамён → расм → матн → расм → матн → … → яна ҳамён.
/// Расмлар — пуллик тепа банерлар (улуш бўйича, [homeTopWeightedImages]); йўқ бўлса намуна расмлар.
/// Матнлар — админ матнлари ([orderedTexts] — тартибланган); йўқ бўлса сукут матн.
/// Жуфтлар сони = расмлар ва матнлардан каттаси (камроғи айланиб такрорланади).
List<HomeTopSlide> homeTopSlides({
  required List<HomeBannerPaidAd> paid,
  required List<HomeTickerAd> orderedTexts,
  int sampleCount = kHomeAdSamplesPerCarousel,
}) {
  final images = paid.isEmpty
      ? [for (var i = 0; i < sampleCount; i++) HomeTopSlide.sample(i)]
      : [for (final p in homeTopWeightedImages(paid)) HomeTopSlide.paid(p)];
  final texts = orderedTexts.isEmpty
      ? const [HomeTopSlide.text(null)]
      : [for (final t in orderedTexts) HomeTopSlide.text(t)];
  final n = math.max(images.length, texts.length);
  return [
    HomeTopSlide.wallet,
    for (var i = 0; i < n; i++) ...[images[i % images.length], texts[i % texts.length]],
  ];
}

/// Бош экран тепа карусели (эга 2026-11-30: «Энг тепадаги каруселли банерни пастдаги банерларга тенглаштир»).
/// Ўлчам пастдаги каруселлар билан бир хил ([homeAdCardWidth], 2,8 : 1, ён слайдлар чети кўринади); ҳамён ҳам шу
/// баландликда битта слайд («ҳамён ҳам 113 px га баландлашсин, алмашганда пастдагилар сурилмаслиги учун»).
///
/// Вақт (эга 2026-11-30 «маъқул»): очилганда ҳамён [walletHold] (12 с), кейин ҳар слайд [interval] (4 с).
/// Эга 2026-12-08: ҳамён фақат очилганда — биринчи рекламага ўтилгач айланишдан чиқади (кейин фақат расм/матн).
/// [walletReveal] ошса (ҳамёндан қайтганда) — ҳамёнга қайтиб яна [walletHold]. Тегинилса айланиш тўхтайди.
class HomeTopCarousel extends StatefulWidget {
  const HomeTopCarousel({
    super.key,
    required this.wallet,
    required this.texts,
    required this.paid,
    required this.onOpenPaid,
    required this.onAdvertise,
    this.onVideo,
    this.paidEligible,
    this.walletReveal = 0,
    this.hold,
    this.showAdvertise,
    this.random,
    this.interval = defaultInterval,
    this.walletHold = defaultWalletHold,
    this.resumeDelay = HomeAdCarousel.defaultResumeDelay,
  });

  static const defaultInterval = Duration(seconds: 4);
  static const defaultWalletHold = Duration(seconds: 12);

  final Widget wallet;

  /// Админ матнлари (`home_ticker_ads`); тартиб — [HomeInfoTicker.displayOrder] (устуворлик + аралаш).
  final List<HomeTickerAd> texts;

  /// Пуллик тепа банерлар (`home_ticker_paid`, бошланмаганлари ҳам — [paidEligible] ҳар даврда текширади).
  final List<HomeBannerPaidAd> paid;
  final bool Function(HomeBannerPaidAd ad, DateTime now)? paidEligible;
  final void Function(HomeBannerPaidAd ad) onOpenPaid;
  final void Function(HomeBannerPaidAd ad)? onVideo;

  /// Намуна расм ва матн слайдидаги «Реклама бериш».
  final VoidCallback onAdvertise;
  final int walletReveal;

  /// `true` бўлганда айланиш тўхтайди (кўриниб турган слайд қолади) — тур (эга 2026-12-17) ① қадамида ҳамён слайди
  /// ушлаб турилади ([walletReveal] билан ҳамёнга қайтгандан кейин). `null` — аввалгидек.
  final ValueListenable<bool>? hold;

  /// `true` бўлганда «Реклама бериш» тугмаси бор биринчи слайдга (намуна расм ёки матн) ўтиб, шу ерда ушлаб турилади
  /// — тур v2 (эга 2026-12-19) ⑥ «Бизнесингизни танитинг» бети каруселдаги «Реклама бериш»ни ёритади. `null` — йўқ.
  final ValueListenable<bool>? showAdvertise;
  final math.Random? random;
  final Duration interval;
  final Duration walletHold;
  final Duration resumeDelay;

  @override
  State<HomeTopCarousel> createState() => _HomeTopCarouselState();
}

class _HomeTopCarouselState extends State<HomeTopCarousel> with HomeVisibilityMixin {
  static const _virtualCycles = 10000;

  /// Яширин пайтда сўралган кечикиш (масалан ҳамённи 12 с кўрсатиш) — кўринганда шу билан бошланади (аудит H7).
  Duration? _pendingDelay;

  late final math.Random _random = widget.random ?? math.Random();
  List<HomeTickerAd> _ordered = const [];
  String _textSig = '';
  List<HomeTopSlide> _slides = const [HomeTopSlide.wallet];

  /// Янги маълумот (матн/реклама) — давр бошига (0-слайдга) қайтганда қўлланади (айланиш ўртасида сакрамаслик учун).
  bool _dirty = false;

  /// Эга 2026-12-08: ҳамён ФАҚАТ очилганда (ва ҳамёндан қайтганда — [HomeTopCarousel.walletReveal]) кўринади;
  /// биринчи рекламага ўтилгач рўйхатдан олинади — кейин реклама орасида ҳамён йўқ.
  bool _withWallet = true;

  PageController? _controller;
  double _fraction = 1;
  Timer? _timer;
  bool _touched = false;
  final ValueNotifier<int> _current = ValueNotifier(0);

  int get _n => _slides.length;

  static String _sigTexts(List<HomeTickerAd> a) => (a.map((x) => '${x.id}:${x.priority}').toList()..sort()).join('|');

  DateTime _now() => DateTime.now();

  List<HomeBannerPaidAd> _livePaid() {
    final ok = widget.paidEligible;
    if (ok == null) return widget.paid;
    final now = _now();
    return [for (final a in widget.paid) if (ok(a, now)) a];
  }

  List<HomeTopSlide> _compute() {
    final sig = _sigTexts(widget.texts);
    if (sig != _textSig) {
      _textSig = sig;
      _ordered = HomeInfoTicker.displayOrder(widget.texts, _random);
    } else {
      final byId = {for (final a in widget.texts) a.id: a};
      _ordered = [for (final a in _ordered) byId[a.id] ?? a];
    }
    final all = homeTopSlides(paid: _livePaid(), orderedTexts: _ordered);
    return _withWallet ? all : all.sublist(1);
  }

  static String _sigSlides(List<HomeTopSlide> s) => s.map((x) => x.id).join('|');

  @override
  void initState() {
    super.initState();
    _slides = _compute();
    _controller = PageController(initialPage: _virtualCycles * _n, viewportFraction: _fraction);
    _schedule(widget.walletHold);
    widget.showAdvertise?.addListener(_onShowAdvertise);
  }

  /// «Реклама бериш» слайдига ўтиш (тур): ҳамён рўйхатдан олинади ([_onPageChanged] → [_dropWallet]), айланиш тўхтайди.
  void _onShowAdvertise() {
    if (widget.showAdvertise?.value != true || !mounted) return;
    final idx = _slides.indexWhere((s) => s.kind == HomeTopSlideKind.sample || s.kind == HomeTopSlideKind.text);
    final c = _controller;
    if (idx < 0 || c == null || !c.hasClients || _current.value == idx) return;
    c.jumpToPage(_virtualCycles * _n + idx);
  }

  @override
  void didUpdateWidget(HomeTopCarousel old) {
    super.didUpdateWidget(old);
    if (!identical(old.showAdvertise, widget.showAdvertise)) {
      old.showAdvertise?.removeListener(_onShowAdvertise);
      widget.showAdvertise?.addListener(_onShowAdvertise);
    }
    if (old.walletReveal != widget.walletReveal) {
      _applyAndShowWallet();
      return;
    }
    if (!identical(old.texts, widget.texts) || !identical(old.paid, widget.paid)) {
      // Ҳамён кўриниб турганда — дарров (ҳамён ўзгармайди); реклама кўриниб турганда — давр бошида.
      if (_withWallet && _current.value == 0) {
        _rebuildAtWallet(keepTimer: true);
      } else {
        _dirty = true;
      }
    }
  }

  /// Ҳамён слайдида турганда (ёки унга сакраганда) рўйхатни янгилайди; контроллер янги узунликда қайта яратилади.
  void _rebuildAtWallet({bool keepTimer = false}) {
    final next = _compute();
    _dirty = false;
    if (_sigSlides(next) == _sigSlides(_slides)) {
      _slides = next; // Матн таҳрири — ўша тартиб.
      if (mounted) setState(() {});
      return;
    }
    _slides = next;
    _goToWallet();
    if (!keepTimer) _schedule(widget.interval);
    if (mounted) setState(() {});
  }

  void _applyAndShowWallet() {
    _dirty = false;
    _withWallet = true;
    _slides = _compute();
    _goToWallet();
    _schedule(widget.walletHold);
    setState(() {});
  }

  /// Ҳамён слайдига сакраш (янги узунликдаги виртуал саҳифа). Контроллер АЛМАШТИРИЛМАЙДИ: [Scrollable] эски
  /// позициядан пикселни олиб қолади ва янги `initialPage` эътиборсиз қолар эди.
  void _goToWallet() {
    final page = _virtualCycles * _n;
    _current.value = 0;
    final c = _controller;
    if (c != null && c.hasClients) {
      c.jumpToPage(page);
    } else {
      _replaceController(page);
    }
  }

  void _replaceController(int page) {
    final old = _controller;
    _controller = PageController(initialPage: page, viewportFraction: _fraction);
    if (old != null) WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  void _schedule(Duration d) {
    _timer?.cancel();
    _timer = null;
    // Аудит H7: бошқа таб / устида саҳифа / экрандан ташқарида — таймер йўқ; кўринганда давом этади.
    if (!homeVisible) {
      _pendingDelay = d;
      return;
    }
    _pendingDelay = null;
    _timer = Timer(d, _tick);
  }

  @override
  void onHomeVisibilityChanged(bool visible) {
    if (visible) {
      if (!_touched) _schedule(_pendingDelay ?? widget.interval);
    } else {
      _timer?.cancel();
      _timer = null;
      _pendingDelay ??= widget.interval;
    }
  }

  void _tick() {
    if (!mounted) return;
    if (!homeVisible) {
      _pendingDelay ??= widget.interval;
      return;
    }
    final c = _controller;
    if (_touched ||
        widget.hold?.value == true ||
        widget.showAdvertise?.value == true ||
        c == null ||
        !c.hasClients ||
        _n < 2) {
      _schedule(widget.interval);
      return;
    }
    final page = c.page?.round();
    if (page == null) {
      _schedule(widget.interval);
      return;
    }
    // Ўнгдан чапга: кейинги слайд ўнгдан киради (пастдаги каруселлар билан бир хил).
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      c.jumpToPage(page + 1);
    } else {
      c.animateToPage(page + 1, duration: const Duration(milliseconds: 350), curve: Curves.easeInOut);
    }
    _schedule(widget.interval);
  }

  /// Ҳамёндан биринчи рекламага ўтилди — ҳамён рўйхатдан олинади, кўриниб турган слайд ўзгармайди (ўша слайд янги
  /// рўйхатдаги ўрнига анимациясиз сакраб ўтилади).
  void _dropWallet(int idx) {
    if (!_withWallet || idx == 0) return;
    final shownId = _slides[idx].id;
    _withWallet = false;
    _slides = _compute();
    var pos = _slides.indexWhere((s) => s.id == shownId);
    if (pos < 0) pos = 0;
    _current.value = pos;
    final c = _controller;
    final page = _virtualCycles * _n + pos;
    if (c != null && c.hasClients) {
      c.jumpToPage(page);
    } else {
      _replaceController(page);
    }
    if (mounted) setState(() {});
  }

  void _onPageChanged(int i) {
    _current.value = i % _n;
    if (_withWallet && _current.value != 0) {
      final idx = _current.value;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _dropWallet(idx);
      });
      return;
    }
    // Давр бошига қайтди — янги маълумот ва вақт ойнаси (бошланган/тугаган реклама) шу ерда қўлланади.
    if (_current.value == 0 && (_dirty || widget.paidEligible != null)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _current.value == 0) _rebuildAtWallet(keepTimer: true);
      });
    }
  }

  void _onDown(PointerDownEvent _) {
    _touched = true;
    _timer?.cancel();
  }

  void _onUp(PointerEvent _) {
    _touched = false;
    _schedule(widget.resumeDelay);
  }

  @override
  void dispose() {
    widget.showAdvertise?.removeListener(_onShowAdvertise);
    _timer?.cancel();
    _controller?.dispose();
    _current.dispose();
    super.dispose();
  }

  void _syncFraction(double fraction) {
    if ((fraction - _fraction).abs() < 1e-6) return;
    _fraction = fraction;
    final old = _controller;
    final page = old != null && old.hasClients ? (old.page?.round() ?? old.initialPage) : (old?.initialPage ?? 0);
    _replaceController(page);
  }

  Widget _card(BuildContext context, int idx) {
    final s = _slides[idx];
    switch (s.kind) {
      case HomeTopSlideKind.wallet:
        return KeyedSubtree(key: const ValueKey('home_top_wallet'), child: widget.wallet);
      case HomeTopSlideKind.sample:
        final assets = homeTopSampleAssets();
        return HomeAdSampleCard(
          index: s.sampleIndex,
          asset: assets[s.sampleIndex % assets.length],
          onAdvertise: widget.onAdvertise,
        );
      case HomeTopSlideKind.paid:
        final ad = s.paid!;
        return HomeBannerAdCard(
          key: ValueKey('home_top_paid_${ad.id}'),
          image: homeAdBannerImage(ad.imageUrl),
          hasVideo: ad.hasVideo,
          onTap: () => widget.onOpenPaid(ad),
          onVideo: widget.onVideo == null ? null : () => widget.onVideo!(ad),
        );
      case HomeTopSlideKind.text:
        final t = s.text;
        final text = t == null
            ? HomeInfoTicker.defaultTexts(context).first
            : HomeBannerText.fromAdText(t.textFor(context.contentLang));
        return HomeTickerTextSlide(text: text, onCta: widget.onAdvertise);
    }
  }

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.0,
      child: LayoutBuilder(
        key: const ValueKey('home_top_carousel'),
        builder: (context, box) {
          // Пастдаги каруселлар каби экран энига чиқарилади — ён слайдлар экран четигача кўринади.
          final screenW = MediaQuery.sizeOf(context).width;
          final fullW = screenW > box.maxWidth ? screenW : box.maxWidth;
          final cardW = homeAdCardWidth(fullW);
          final h = cardW / kHomeAdCardAspect;
          final cardLeft = (fullW - cardW) / 2;
          _syncFraction((cardW + kHomeAdCardGap) / fullW);
          return SizedBox(
            height: h,
            child: OverflowBox(
              minWidth: fullW,
              maxWidth: fullW,
              alignment: Alignment.center,
              child: Listener(
                onPointerDown: _onDown,
                onPointerUp: _onUp,
                onPointerCancel: _onUp,
                child: Stack(children: [
                  PageView.builder(
                    key: const ValueKey('home_top_carousel_pages'),
                    controller: _controller,
                    // Ҳамён сояси кесилмасин.
                    clipBehavior: Clip.none,
                    onPageChanged: _onPageChanged,
                    itemBuilder: (context, i) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: kHomeAdCardGap / 2),
                      child: _card(context, i % _n),
                    ),
                  ),
                  // Индикатор — ҳамён слайдида йўқ (ҳамён ўз маълумоти билан тўла); расм/матн слайдида ўнг тепада.
                  ValueListenableBuilder<int>(
                    valueListenable: _current,
                    builder: (context, cur, _) => _withWallet && cur == 0
                        ? const SizedBox.shrink()
                        : Positioned(
                            right: cardLeft + 10,
                            top: 8,
                            child: IgnorePointer(child: HomeAdDots(count: _n, current: _current)),
                          ),
                  ),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }
}
