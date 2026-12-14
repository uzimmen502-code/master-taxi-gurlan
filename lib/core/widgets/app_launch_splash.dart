import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../features/splash_ad/splash_ad.dart';
import '../../features/splash_ad/splash_ad_cache.dart';
import '../brand_labels.dart';
import '../theme/ava_tokens.dart';

/// Илова очилишидаги РЕКЛАМА ЎРНИ (эга 2026-11-28; аввалги ~1.8 с лого анимацияси ўрнига).
///
///  * РАСМЛИ реклама (намуна/уй, админ ёки пуллик — фарқи йўқ) — эга 2026-12-14: расм экранда ЧИЗИЛГАН пайтдан
///    аниқ [displayDuration] (3,5 с) туради, кейин илова тайёр бўлса ([ready]) ёпилади; тайёр бўлмаса — тайёр
///    бўлгунча кутади (ярим қурилган илова кўрсатилмайди). Расм чизилмаса (бузилган файл) — кўрсатиш ҳисобланмайди.
///  * Расмсиз ПУЛЛИК реклама ([SplashAd.paid], матн) — биринчи кадрдан [displayDuration], кейин [ready].
///  * Расм ЙЎҚ (намуна/админ матни, сукут матни) — эга 2026-12-13 («а» варианти): илова тайёр бўлиши билан
///    ёпилади ([ready] — `MaterialApp` уйи биринчи марта чизилди, таржималар юкланган), лекин [quickMinDuration] дан
///    эрта эмас (лип этиб кўринмасин). [ready] берилмаса (тестлар) — [displayDuration].
///  * «Ўтказиб юбориш» тугмаси ЙЎҚ. Пастки «Реклама бериш» тугмаси ЙЎҚ (эга 2026-11-28). [onAdvertise] — намуна
///    реклама, сукут матни (креатив йўқ) ёки ҲАВОЛАСИЗ пуллик креатив майдонининг исталган жойи босилганда (splash
///    ёпилади, кейин пуллик харид оқими). Ҳаволали (`https://`) пуллик креатив — рекламачи ҳаволаси ([onOpenAd];
///    PROPOSED, эга ҳал қилади). Илова ҳали тайёр бўлмаса босиш эслаб қолинади ва тайёр бўлган заҳоти бажарилади.
///  * Креатив ФАҚАТ кешдан ([launch], `main()` да олдиндан ўқилган, расм [warmUpImage] билан олдиндан декодланган) —
///    тармоқ кутилмайди; йўқ бўлса сукут матни «Бу ерда сизнинг рекламангиз бўлиши мумкин».
///  * Намуна (уй) реклама ([SplashAd.house]): босилса — «Реклама бериш» оқими; «Реклама» белгиси кўрсатилмайди.
///  * OS native launch screen — шу ранг ([AvaLight.brand] = `@color/splash_bg` #FFA500), оқ «тирқиш» йўқ.
///
/// Тил/биринчи кадр: [child] (`MaterialApp`) оверлей остида шаффоф ҳолда қурилади (анимациялари splash пайтида
/// тўхтатилган — [TickerMode]); таржималар шу пайтда юкланади, қурилма тили «лип» этиб кўринмайди. Оверлей матнлари
/// [lang] бўйича (main()да prefs'дан синхрон олинган тил), чунки бу ерда `AppLocalizations` ҳали йўқ.
class AppLaunchSplash extends StatefulWidget {
  const AppLaunchSplash({
    super.key,
    required this.child,
    this.onFinished,
    this.launch,
    this.lang = 'uz_Cyrl',
    this.onAdvertise,
    this.onOpenAd,
    this.onShown,
    this.ready,
  });

  final Widget child;

  /// Splash overlay yopilganda (bir marta) — FCM/notification shu paytda.
  final VoidCallback? onFinished;

  /// Кешдаги рекламачи креативи (`null` — сукут матни).
  final SplashAdLaunch? launch;

  /// `uz_Cyrl` | `uz_Latn` | `ru`.
  final String lang;

  /// Намуна/сукут банери босилди — «Реклама бериш» оқими (splash аллақачон ёпилган).
  final VoidCallback? onAdvertise;

  /// Креатив босилди ва унда ҳавола бор (splash аллақачон ёпилган).
  final ValueChanged<SplashAd>? onOpenAd;

  /// Рекламачи креативи экранга чиқди (кўрсатишлар йиғмаси учун) — бир марта.
  final ValueChanged<SplashAd>? onShown;

  /// Илова тайёр (`true` бўлгач) — splash шундан ОЛДИН ёпилмайди ([SplashReadySignal]).
  final ValueListenable<bool>? ready;

  /// Реклама креативи экранда туриш вақти — ЯГОНА манба: splash, харид экрани, «Реклама бериш» маркази ва админ
  /// матнлари ([displaySecondsLabel]) шуни ўқийди. Расмли рекламада — расм ЧИЗИЛГАН пайтдан.
  /// Тарих: 2 с → 3 с → 5 с (11-28) → 4 с (12-01, «5 секунддан 4 секундга ўзгартир»).
  // Эга 2026-12-14: «Ҳозирги реклама учун қўйилган расм 3.5 секунд кўринсин (эртага шунга қараб реклама олинадику)».
  static const Duration displayDuration = Duration(milliseconds: 3500);

  /// [displayDuration] матнда (3 тил): «3,5» (ўзбек ва рус — ўнлик вергул), бутун сония бўлса «4».
  static String get displaySecondsLabel => secondsLabel(displayDuration);

  /// Сонияни матнга: 0,1 с аниқликда, ўнлик вергул билан.
  @visibleForTesting
  static String secondsLabel(Duration d) {
    final tenths = (d.inMilliseconds / 100).round();
    return tenths % 10 == 0 ? '${tenths ~/ 10}' : '${tenths ~/ 10},${tenths % 10}';
  }

  /// Расм йўқ ва пуллик эмас бўлганда энг кам кўриниш (эга 2026-12-13, «а»): илова бундан тезроқ тайёр бўлса ҳам — шу пайтгача.
  static const Duration quickMinDuration = Duration(milliseconds: 800);

  /// `main()` биринчи кадрдан олдин реклама расмини декодлашни шунча кутади ([warmUpImage]); ошиб кетса — splash
  /// барибир чизилади, расм декодланган заҳоти чиқади (3,5 с ўшандан бошланади). Native экран ҳам шу рангда.
  static const Duration warmUpBudget = Duration(milliseconds: 300);

  /// Реклама расмини биринчи кадрдан ОЛДИН декодлайди (фақат маҳаллий байтлар — тармоқ йўқ). [Image.memory] ўша
  /// [bytes] нусхаси билан [ImageCache] дан синхрон олади — расм splash'нинг БИРИНЧИ Flutter кадрида чизилади.
  /// `true` — тайёр; `false` — декодланмади (бузилган файл — splash матнли кўринишга тушади).
  static Future<bool> warmUpImage(Uint8List bytes) {
    final done = Completer<bool>();
    final stream = MemoryImage(bytes).resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    void settle(bool ok, [ImageInfo? info]) {
      if (done.isCompleted) {
        info?.dispose();
        return;
      }
      done.complete(ok);
      // `precacheImage` каби: биринчи кадр чизилгунча тирик туради (кешдан чиқиб кетмасин).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        info?.dispose();
        stream.removeListener(listener);
      });
    }

    listener = ImageStreamListener((info, _) => settle(true, info), onError: (_, __) => settle(false));
    stream.addListener(listener);
    return done.future;
  }

  static const Key overlayKey = ValueKey('splash-ad-overlay');
  /// Креатив майдони босиладиган бўлса — шу калит (намуна/сукут: «Реклама бериш»; ҳаволали креатив: ҳавола).
  static const Key tapAreaKey = ValueKey('splash-ad-tap-area');
  static const Key tapHintKey = ValueKey('splash-ad-tap-hint');
  static const Key imageKey = ValueKey('splash-ad-image');
  static const Key textKey = ValueKey('splash-ad-text');
  static const Key placeholderKey = ValueKey('splash-ad-placeholder');

  @override
  State<AppLaunchSplash> createState() => _AppLaunchSplashState();
}

class _AppLaunchSplashState extends State<AppLaunchSplash> {
  bool _overlayVisible = true;

  /// Энг кам кўриниш таймери: расмли реклама — расм чизилгандан [AppLaunchSplash.displayDuration]; расмсиз — [_textHold].
  Timer? _holdTimer;
  bool _holdDone = false;

  /// Захира: расм ҳеч чизилмаса ҳам (декодлаш осилиб қолса) splash абадий турмасин.
  Timer? _imageWait;

  /// Расм биринчи марта чизилган кадр режалаштирилди / чизилди / декодланмади.
  bool _imageFrameSeen = false;
  bool _imagePainted = false;
  bool _imageFailed = false;

  /// Илова тайёр бўлмасдан босилган креатив — тайёр бўлгач бажарилади.
  VoidCallback? _pendingTap;

  bool get _hasImage => widget.launch?.imageBytes != null;

  /// [AppLaunchSplash.ready] берилмаса (тестлар) — доим тайёр деб ҳисобланади.
  bool get _ready => widget.ready?.value ?? true;

  /// Расмсиз ҳолат: пуллик матн ёки тайёрлик белгиси йўқ — [AppLaunchSplash.displayDuration]; акс ҳолда
  /// [AppLaunchSplash.quickMinDuration] (кейин — илова тайёр бўлиши билан).
  Duration get _textHold => widget.ready == null || widget.launch?.ad.paid == true
      ? AppLaunchSplash.displayDuration
      : AppLaunchSplash.quickMinDuration;

  @override
  void initState() {
    super.initState();
    widget.ready?.addListener(_onReadyChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_overlayVisible) return;
      // Расмли реклама: вақт ва кўрсатиш — расм ЧИЗИЛГАНДА ([_onImagePainted]), биринчи кадрда эмас.
      if (_hasImage) {
        // Олдиндан декодланган расм биринчи кадрдаёқ чизилади; [AppLaunchSplash.displayDuration] ичида ҳам
        // чизилмаса — расмсиз ҳолатдек давом этади (кеч чизилса — ўшандан яна тўлиқ вақт).
        _imageWait = Timer(AppLaunchSplash.displayDuration, () {
          if (!_imagePainted) _startHold(_textHold);
        });
        return;
      }
      final ad = widget.launch?.ad;
      if (ad != null) widget.onShown?.call(ad); // матнли креатив экранда
      _startHold(_textHold);
    });
  }

  @override
  void didUpdateWidget(covariant AppLaunchSplash oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ready != widget.ready) {
      oldWidget.ready?.removeListener(_onReadyChanged);
      widget.ready?.addListener(_onReadyChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onReadyChanged();
      });
    }
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _imageWait?.cancel();
    widget.ready?.removeListener(_onReadyChanged);
    super.dispose();
  }

  void _startHold(Duration d) {
    if (_holdTimer != null || _holdDone) return;
    _holdTimer = Timer(d, () {
      _holdDone = true;
      _maybeFinish();
    });
  }

  /// `Image.frameBuilder` расм кадрини берди — шу кадр чизилгач ([addPostFrameCallback]) вақт бошланади.
  void _onImageFrame() {
    if (_imageFrameSeen) return;
    _imageFrameSeen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _onImagePainted());
  }

  /// Расм экранда (эга 2026-12-14): кўрсатиш бир марта ёзилади ва аниқ [AppLaunchSplash.displayDuration] бошланади.
  void _onImagePainted() {
    if (!mounted || !_overlayVisible || _imagePainted || _imageFailed) return;
    _imagePainted = true;
    _imageWait?.cancel();
    widget.onShown?.call(widget.launch!.ad);
    // Ҳар доим расм чизилган пайтдан тўлиқ вақт (захира ушлаб туриш бошланган бўлса ҳам — қайта).
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdDone = false;
    _startHold(AppLaunchSplash.displayDuration);
  }

  /// Расм декодланмади — матнли/сукут кўриниш; кўрсатиш ҳисобланмайди (расм чизилмаган).
  void _onImageError() {
    if (_imageFailed || _imagePainted) return;
    _imageFailed = true;
    _imageWait?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _overlayVisible) _startHold(_textHold);
    });
  }

  void _onReadyChanged() {
    if (!_ready) return;
    final tap = _pendingTap;
    if (tap != null) {
      _pendingTap = null;
      tap();
      return;
    }
    _maybeFinish();
  }

  /// Энг кам вақт ўтди ВА илова тайёр — ёпилади.
  void _maybeFinish() {
    if (_holdDone && _ready) _finish();
  }

  void _finish() {
    if (!mounted || !_overlayVisible) return;
    _holdTimer?.cancel();
    _imageWait?.cancel();
    setState(() => _overlayVisible = false);
    widget.onFinished?.call();
  }

  void _advertise() {
    if (!_ready) {
      _pendingTap = _advertise;
      return;
    }
    _finish();
    widget.onAdvertise?.call();
  }

  void _openAd(SplashAd ad) {
    if (!_ready) {
      _pendingTap = () => _openAd(ad);
      return;
    }
    _finish();
    widget.onOpenAd?.call(ad);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Splash остидаги илова анимациялари (масалан, бош экран «олон») splash пайтида юрмайди — биринчи кадр ва
          // реклама расми учун UI оқими бўш қолади (аудит 2026-12-12, №5); ёпилгач бошланади.
          TickerMode(
            enabled: !_overlayVisible,
            child: Opacity(opacity: _overlayVisible ? 0 : 1, child: widget.child),
          ),
          if (_overlayVisible)
            _SplashAdOverlay(
              key: AppLaunchSplash.overlayKey,
              launch: widget.launch,
              lang: widget.lang,
              onAdvertise: _advertise,
              onOpenAd: _openAd,
              onImageFrame: _onImageFrame,
              onImageError: _onImageError,
            ),
        ],
      ),
    );
  }
}

/// Пуллик креатив босилганда рекламачи ҳаволаси очиладими (фақат `https://`). Акс ҳолда — «Реклама бериш».
/// PROPOSED (эга 2026-11-28 тасдиқлагунча): ҳавола бор бўлса — ҳавола (харид экранида «Ҳавола» майдони сотилади).
bool splashTapOpensLink(SplashAd ad) => ad.linkUrl.startsWith('https://');

class _SplashAdOverlay extends StatelessWidget {
  const _SplashAdOverlay({
    super.key,
    required this.launch,
    required this.lang,
    required this.onAdvertise,
    required this.onOpenAd,
    required this.onImageFrame,
    required this.onImageError,
  });

  final SplashAdLaunch? launch;
  final String lang;
  final VoidCallback onAdvertise;
  final ValueChanged<SplashAd> onOpenAd;

  /// Расм кадри тайёр (чизилмоқда) / расм декодланмади.
  final VoidCallback onImageFrame;
  final VoidCallback onImageError;

  @override
  Widget build(BuildContext context) {
    final l = launch;
    final ad = l?.ad;
    final text = ad?.textFor(lang) ?? '';
    final bytes = l?.imageBytes;
    final Widget content;
    if (ad != null && bytes != null) {
      content = ClipRRect(
        borderRadius: BorderRadius.circular(AvaRadius.banner),
        child: Image.memory(
          bytes,
          key: AppLaunchSplash.imageKey,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          // Олдиндан декодланган бўлса ([AppLaunchSplash.warmUpImage]) — биринчи кадрдаёқ `frame != null`.
          frameBuilder: (_, child, frame, __) {
            if (frame != null) onImageFrame();
            return child;
          },
          errorBuilder: (_, __, ___) {
            onImageError();
            return _Message(text: text.isNotEmpty ? text : SplashAdTexts.placeholder(lang));
          },
        ),
      );
    } else if (ad != null && text.isNotEmpty) {
      content = _Message(key: AppLaunchSplash.textKey, text: text, large: true);
    } else {
      // Кешда креатив йўқ — сукут матни + босиш ишораси (пастки тугма олиб ташланди, эга 2026-11-28).
      content = Column(
        key: AppLaunchSplash.placeholderKey,
        mainAxisSize: MainAxisSize.min,
        children: [
          _Message(text: SplashAdTexts.placeholder(lang)),
          const SizedBox(height: 18),
          // UI/UX аудит 2026-11-28: белги матн БИЛАН бир қаторда (WidgetSpan) — аввал Row'да матн 2 қаторга
          // ўтганда белги экран четида «осилиб» қоларди (ru, 360 px).
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text.rich(
              TextSpan(children: [
                const WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: Icon(Icons.touch_app_rounded, color: AvaLight.brandInk, size: 22),
                  ),
                ),
                TextSpan(text: SplashAdTexts.tapHint(lang)),
              ]),
              key: AppLaunchSplash.tapHintKey,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontFamily: AvaFont.family, color: AvaLight.brandInk, fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      );
    }
    // Эга 2026-11-28: пастдаги «Реклама бериш» тугмаси ОЛИБ ТАШЛАНДИ; «босилганда реклама бериш экрани очилсин»:
    //  * намуна (уй) реклама, сукут матни (креатив йўқ) ёки ҳаволасиз пуллик креатив — «Реклама бериш» оқими;
    //  * пуллик креативда рекламачи тўлаб қўйган `https://` ҳавола бўлса — ўша ҳавола (PROPOSED: харид экранида
    //    «Ҳавола» майдони сотилади; эга «ҳаммаси харидга» деса — фақат [splashTapOpensLink] ўзгаради).
    final house = ad != null && ad.house;
    final opensLink = ad != null && !house && splashTapOpensLink(ad);
    final advertises = !opensLink;

    return Material(
      color: AvaLight.brand,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            children: [
              Row(
                children: [
                  const Text(
                    BrandLabels.brand,
                    style: TextStyle(
                      // UI/UX аудит 2026-11-28: splash MaterialApp'дан ташқарида — илова шрифти (Inter) аниқ берилади.
                      fontFamily: AvaFont.family,
                      color: AvaLight.brandInk,
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2.0,
                    ),
                  ),
                  const Spacer(),
                  if (ad != null && !house)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AvaLight.brandInk.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        SplashAdTexts.adLabel(lang),
                        style: const TextStyle(
                            fontFamily: AvaFont.family, color: AvaLight.brandInk, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              // Бутун креатив майдони ҲАР ДОИМ босилади (расм ҳали чизилмаган бўлса ҳам).
              Expanded(
                child: Semantics(
                  button: true,
                  label: advertises ? SplashAdTexts.advertise(lang) : null,
                  child: GestureDetector(
                    key: AppLaunchSplash.tapAreaKey,
                    behavior: HitTestBehavior.opaque,
                    onTap: advertises ? onAdvertise : () => onOpenAd(ad),
                    child: Center(child: content),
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

class _Message extends StatelessWidget {
  const _Message({super.key, required this.text, this.large = false});

  final String text;
  final bool large;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Text(
        text,
        textAlign: TextAlign.center,
        maxLines: 6,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: AvaFont.family,
          color: AvaLight.brandInk,
          fontSize: large ? 28 : 24,
          fontWeight: FontWeight.w800,
          height: 1.25,
        ),
      ),
    );
  }
}

/// Илова «тайёр» белгиси (эга 2026-12-13, «а»): [child] биринчи марта чизилгач [ready] `true` бўлади.
/// `MaterialApp` уйини ўраш учун — `Localizations` таржималар юклангунча уйни қурмайди, демак белги келганда
/// экран тўғри тилда тайёр. [AppLaunchSplash] бундан олдин ёпилмайди (реклама расми бўлса — унинг 3,5 с идан кейин).
class SplashReadySignal extends StatefulWidget {
  const SplashReadySignal({super.key, required this.ready, required this.child});

  final ValueNotifier<bool> ready;
  final Widget child;

  @override
  State<SplashReadySignal> createState() => _SplashReadySignalState();
}

class _SplashReadySignalState extends State<SplashReadySignal> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.ready.value = true);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
