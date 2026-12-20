import 'package:flutter/material.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/theme/ava_tokens.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/app_launch_splash.dart' show AppLaunchSplash;
import '../assistant/floating/ava_bubble_controller.dart' show AvaBubbleModules, AvaBubbleScope;
import '../assistant/guide/ava_guide.dart';
import '../splash_ad/splash_ad_actions.dart';
import '../splash_ad/splash_ad_purchase_screen.dart' show SplashBuyTexts;
import '../splash_ad/splash_ad_purchase_service.dart';
import '../tv_market/screens/tv_publish_screen.dart';
import '../tv_market/services/tv_ad_service.dart';
import 'ad_center_my_ads_screen.dart';

/// «Реклама бериш» маркази (эга 2026-11-29: «битта “Реклама бериш” маркази — шу маъқул, фақат қайси банерга
/// эканлиги фойдаланувчига кўриниб турсин»). Янги тўлов мантиғи ЙЎҚ — ҳар жой мавжуд харид оқимини очади:
///   * [AdPlacementKind.splash] — `SplashAdPurchaseScreen` (`splash_ads.js`, кунлик тариф × ҳудуд, ҳамён, модерация);
///   * [AdPlacementKind.homeTopTicker] — ўша `SplashAdPurchaseScreen`, жой `home_top_ticker` (эга 2026-11-29 «қўш»;
///     ўз тарифи, креатив — сарлавҳа/изоҳ/логотип/ҳавола);
///   * [AdPlacementKind.homeBanner] — эга 2026-11-29: ўша `SplashAdPurchaseScreen`, жой `home_banner` (расм 1120×400
///     мажбурий, дўкон/бизнес ёки ҳавола, ихтиёрий видео; кунлик тариф). Аввалги AVAGram Home тарифи йўли ажратилди;
///   * [AdPlacementKind.avagram] — AVAGram пуллик реклама (ҳамма тарифлар).
/// Нарх «...дан» — ўша оқимлар ишлатадиган манбалардан (сервер `splashAdGetPurchaseInfo`, `settings/app.tvAdPricing`),
/// клиент ўзи нарх ўйлаб топмайди; якуний нарх тўловдан олдин сервер ҳисоблайди.
enum AdPlacementKind { splash, homeTopTicker, homeBanner, avagram }

extension AdPlacementKindText on AdPlacementKind {
  String get nameKey => switch (this) {
        AdPlacementKind.splash => 'adc_splash_name',
        AdPlacementKind.homeTopTicker => 'adc_ticker_name',
        AdPlacementKind.homeBanner => 'adc_home_name',
        AdPlacementKind.avagram => 'adc_avagram_name',
      };
  String get whereKey => switch (this) {
        AdPlacementKind.splash => 'adc_splash_where',
        AdPlacementKind.homeTopTicker => 'adc_ticker_where',
        AdPlacementKind.homeBanner => 'adc_home_where',
        AdPlacementKind.avagram => 'adc_avagram_where',
      };

  /// Сервер жойи (`splash_ads.js` PLACEMENTS) — фақат `splash_ads` харид оқимидагилар учун.
  String? get serverPlacement => switch (this) {
        AdPlacementKind.splash => AdPlacementIds.splash,
        AdPlacementKind.homeTopTicker => AdPlacementIds.homeTopTicker,
        AdPlacementKind.homeBanner => AdPlacementIds.homeBanner,
        _ => null,
      };
}

/// Энг арзон кунлик splash нархи — фақат СОТИЛАДИГАН даражалар ([SplashAdPurchaseInfo.areaLevels]; ягона жойда
/// эга 2026-12-01 — фақат республика). Харид ёпиқ ёки тариф йўқ — `null`.
int? adCenterSplashFrom(SplashAdPurchaseInfo info) {
  if (!info.available) return null;
  int? best;
  for (final l in info.areaLevels) {
    final v = info.perDay[l];
    if (v != null && v > 0 && (best == null || v < best)) best = v;
  }
  return best;
}

/// AVAGram реклама «...дан» нархи: [tiers] × мавжуд муддатлар ичида энг арзони (ўз тумани кўпайтмаси билан) —
/// `TvPublishScreen._adSelectedPrice` билан бир хил формула. Нарх топилмаса — `null`; 0 — бепул.
({int price, int days})? adCenterTvFrom(
  Map<String, Map<int, int>> pricing,
  Map<String, num> scopeMultiplier,
  Iterable<String> tiers,
) {
  final mult = scopeMultiplier['district'] ?? tvAdScopeMultiplierDefault['district'] ?? 1;
  ({int price, int days})? best;
  for (final t in tiers) {
    for (final d in tvAdDurationOptions) {
      final base = pricing[t]?[d] ?? tvAdTierPricingDefault[t]?[d];
      if (base == null) continue;
      final p = (base * mult).round();
      if (best == null || p < best.price || (p == best.price && d < best.days)) best = (price: p, days: d);
    }
  }
  return best;
}

/// Нарх манбаи (тестда сохтаси).
abstract class AdCenterPriceSource {
  /// [placement] — [AdPlacementIds].
  Future<SplashAdPurchaseInfo> splashInfo(String placement);
  Future<({Map<String, Map<int, int>> pricing, Map<String, num> scope})> tvPricing();
}

class LiveAdCenterPriceSource implements AdCenterPriceSource {
  const LiveAdCenterPriceSource();

  @override
  Future<SplashAdPurchaseInfo> splashInfo(String placement) => SplashAdPurchaseService().getInfo(placement: placement);

  @override
  Future<({Map<String, Map<int, int>> pricing, Map<String, num> scope})> tvPricing() async {
    final r = await Future.wait([TvAdService.loadPricing(), TvAdService.loadScopeMultiplier()]);
    return (pricing: r[0] as Map<String, Map<int, int>>, scope: r[1] as Map<String, num>);
  }
}

/// Марказни очиш — ҳар кириш нуқтаси тегишли жойни олдиндан танлайди.
Future<void> openAdCenter(NavigatorState nav, AdPlacementKind initial) =>
    nav.push(MaterialPageRoute<void>(builder: (_) => AdCenterScreen(initial: initial)));

class AdCenterScreen extends StatefulWidget {
  const AdCenterScreen({
    super.key,
    this.initial,
    this.prices,
    this.onOpen,
    this.onMyAds,
  });

  /// Кириш нуқтаси танлаган жой (ажратиб кўрсатилади).
  final AdPlacementKind? initial;
  final AdCenterPriceSource? prices;

  /// Тест учун: «Давом этиш» босилганда (бўлмаса — мавжуд харид оқими очилади).
  final void Function(AdPlacementKind kind)? onOpen;
  final VoidCallback? onMyAds;

  static Key tileKey(AdPlacementKind k) => ValueKey('adc-tile-${k.name}');
  static Key priceKey(AdPlacementKind k) => ValueKey('adc-price-${k.name}');
  static const selectedBannerKey = ValueKey('adc-selected-banner');
  static const continueKey = ValueKey('adc-continue');
  static const myAdsKey = ValueKey('adc-my-ads');

  @override
  State<AdCenterScreen> createState() => _AdCenterScreenState();
}

class _AdCenterScreenState extends State<AdCenterScreen> {
  late final AdCenterPriceSource _src = widget.prices ?? const LiveAdCenterPriceSource();
  late AdPlacementKind? _selected = widget.initial;

  // Нархлар алоҳида юкланади: бири йиқилса, бошқаси барибир кўринади.
  final Map<String, SplashAdPurchaseInfo> _splash = {};
  final Set<String> _splashFailed = {};
  final Set<String> _splashNeedLogin = {};
  ({Map<String, Map<int, int>> pricing, Map<String, num> scope})? _tv;
  bool _tvFailed = false;

  /// Танланган жой экрандан пастда қолмасин (масалан «AVAGram видео») — очилганда кўринадиган қилинади.
  final Map<AdPlacementKind, GlobalKey> _tileAnchors = {for (final k in AdPlacementKind.values) k: GlobalKey()};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _selected == null ? null : _tileAnchors[_selected]!.currentContext;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(ctx, alignment: 0.5, duration: Duration.zero);
      }
    });
    for (final p in const [AdPlacementIds.splash, AdPlacementIds.homeTopTicker, AdPlacementIds.homeBanner]) {
      _src.splashInfo(p).then((v) {
        if (mounted) setState(() => _splash[p] = v);
      }, onError: (Object e) {
        debugPrint('[AdCenter] AD_CENTER_SPLASH_INFO_FAILED $p: $e');
        // Кирмаган фойдаланувчи (эга 2026-11-29, аудит №15): «Нархни кўриш учун рўйхатдан ўтинг».
        final needLogin = e is SplashAdPurchaseError && e.code.toUpperCase() == 'UNAUTHENTICATED';
        if (mounted) setState(() => (needLogin ? _splashNeedLogin : _splashFailed).add(p));
      });
    }
    _src.tvPricing().then((v) {
      if (mounted) setState(() => _tv = v);
    }, onError: (Object e) {
      debugPrint('[AdCenter] AD_CENTER_TV_PRICING_FAILED: $e');
      if (mounted) setState(() => _tvFailed = true);
    });
  }

  /// `null` — ҳали юкланмоқда.
  String? _priceText(AdPlacementKind k) {
    String money(int v) => v == 0 ? context.tr('tv_ad_free') : formatMoney(v);
    switch (k) {
      case AdPlacementKind.splash:
      case AdPlacementKind.homeTopTicker:
      case AdPlacementKind.homeBanner:
        final p = k.serverPlacement!;
        if (_splashNeedLogin.contains(p)) return context.tr('adc_price_need_login');
        if (_splashFailed.contains(p)) return context.tr('adc_price_unknown');
        final info = _splash[p];
        if (info == null) return null;
        if (!info.available) return context.tr('adc_price_closed');
        final from = adCenterSplashFrom(info);
        if (from == null) return context.tr('adc_price_unknown');
        return context.tr('adc_price_per_day').replaceAll('{price}', formatMoney(from));
      case AdPlacementKind.avagram:
        if (_tvFailed) return context.tr('adc_price_unknown');
        final tv = _tv;
        if (tv == null) return null;
        final from = adCenterTvFrom(
          tv.pricing,
          tv.scope,
          tvAdTiers,
        );
        if (from == null) return context.tr('adc_price_unknown');
        return context
            .tr('adc_price_for_days')
            .replaceAll('{days}', '${from.days}')
            .replaceAll('{price}', money(from.price));
    }
  }

  Future<void> _continue() async {
    final k = _selected;
    if (k == null) return;
    if (widget.onOpen != null) {
      widget.onOpen!(k);
      return;
    }
    final nav = Navigator.of(context);
    switch (k) {
      case AdPlacementKind.splash:
      case AdPlacementKind.homeTopTicker:
      case AdPlacementKind.homeBanner:
        await openSplashAdvertise(
          nav,
          lang: context.contentLang,
          myAdsBuilder: (_) => const AdCenterMyAdsScreen(),
          placement: k.serverPlacement!,
        );
      case AdPlacementKind.avagram:
        await nav.push(MaterialPageRoute<void>(
          builder: (_) => const TvPublishScreen(adPlacement: TvPublishScreen.adPlacementAvagram),
        ));
    }
  }

  void _openMyAds() {
    if (widget.onMyAds != null) {
      widget.onMyAds!();
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AdCenterMyAdsScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final sel = _selected;
    // Йўриқнома (эга 2026-12-20, G2): жой танланди — тепадаги ёзув ва «Давом этиш» маслаҳати (бир марта).
    if (sel != null) avaGuideTip(context, AvaGuideSections.adCenter, AvaGuideTriggers.adcSelected);
    return AvaBubbleScope(module: AvaBubbleModules.adCenter, child: AvaGuideEntry(
      section: AvaGuideSections.adCenter,
      child: Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: Text(context.tr('adc_title')),
        actions: [
          TextButton(
            key: AdCenterScreen.myAdsKey,
            onPressed: _openMyAds,
            child: Text(SplashBuyTexts.of('myAds', context.contentLang)),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Танланган жой — доим кўринади (рўйхат айланса ҳам).
            if (sel != null)
              Container(
                key: AdCenterScreen.selectedBannerKey,
                margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: c.brandSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(children: [
                  Icon(Icons.place_rounded, color: c.brandText, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.tr('adc_selected').replaceAll('{name}', context.tr(sel.nameKey)),
                      style: TextStyle(color: c.ink, fontWeight: FontWeight.w700, fontSize: 14),
                    ),
                  ),
                ]),
              ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                children: [
                  Text(context.tr('adc_intro'), style: AvaText.body.copyWith(color: c.ink2)),
                  const SizedBox(height: 12),
                  for (final k in AdPlacementKind.values) ...[
                    _guideTile(
                      k == AdPlacementKind.values.first,
                      _PlacementTile(
                        key: _tileAnchors[k],
                        kind: k,
                        selected: k == sel,
                        price: _priceText(k),
                        onTap: () => setState(() => _selected = k),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: AvaGuideSpot(
                id: AvaGuideSpots.adcContinue,
                radius: 20,
                child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: AdCenterScreen.continueKey,
                  onPressed: sel == null ? null : _continue,
                  style: FilledButton.styleFrom(
                    backgroundColor: c.button,
                    foregroundColor: c.brandInk,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: Text(context.tr('adc_continue'),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ),
              ),
              ),
            ),
          ],
        ),
      ),
    )));
  }

  /// Йўриқнома ① — биринчи жой карточкаси ёритилади.
  Widget _guideTile(bool first, Widget tile) =>
      first ? AvaGuideSpot(id: AvaGuideSpots.adcTile, child: tile) : tile;
}

class _PlacementTile extends StatelessWidget {
  const _PlacementTile({
    super.key,
    required this.kind,
    required this.selected,
    required this.price,
    required this.onTap,
  });

  final AdPlacementKind kind;
  final bool selected;
  final String? price;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final where = context
        .tr(kind.whereKey)
        .replaceAll('{n}', AppLaunchSplash.displaySecondsLabel);
    return Material(
      key: AdCenterScreen.tileKey(kind),
      color: selected ? c.brandSoft : c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AvaRadius.card),
        side: BorderSide(color: selected ? c.brand : c.line, width: selected ? 2 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AdPlacementPreview(kind: kind, highlighted: selected),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(context.tr(kind.nameKey),
                        style: AvaText.homeCardTitle.copyWith(color: c.ink, fontSize: 16)),
                    const SizedBox(height: 4),
                    Text(where, style: AvaText.homeCardCaption.copyWith(color: c.ink2, height: 1.3)),
                    const SizedBox(height: 8),
                    price == null
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(
                            price!,
                            key: AdCenterScreen.priceKey(kind),
                            style: TextStyle(color: c.brandText, fontWeight: FontWeight.w700, fontSize: 14),
                          ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                color: selected ? c.brand : c.ink3,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Жой қаерда кўринишининг кичик чизмаси (телефон экрани; расм файлисиз — виджетлардан).
class AdPlacementPreview extends StatelessWidget {
  const AdPlacementPreview({super.key, required this.kind, this.highlighted = false});

  final AdPlacementKind kind;
  final bool highlighted;

  static const width = 56.0;
  static const height = 100.0;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final screen = switch (kind) {
      AdPlacementKind.splash => _splash(c),
      AdPlacementKind.homeTopTicker => _ticker(c),
      AdPlacementKind.homeBanner => _home(c),
      AdPlacementKind.avagram => _avagram(c),
    };
    return Container(
      key: ValueKey('adc-preview-${kind.name}'),
      width: width,
      height: height,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xFF1F2328),
        borderRadius: BorderRadius.circular(10),
        border: highlighted ? Border.all(color: c.brand, width: 2) : null,
      ),
      // Чизма баландлиги қатъий (ажратиш чегараси 2 px уни сиқмасин — ортиқчаси кесилади).
      child: ClipRRect(
        borderRadius: BorderRadius.circular(7),
        child: OverflowBox(
          alignment: Alignment.topCenter,
          minHeight: height - 6,
          maxHeight: height - 6,
          child: screen,
        ),
      ),
    );
  }

  Widget _splash(AvaColors c) => ColoredBox(
        color: c.brand,
        child: Center(
          child: Container(
            width: 36,
            height: 60,
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(4)),
            child: Icon(Icons.campaign_rounded, color: c.brandText, size: 20),
          ),
        ),
      );

  /// Тепа банер: экран тепасидаги сариқ банер (ҳамён/баннер жойи), пастда қидирув ва бўлимлар.
  Widget _ticker(AvaColors c) {
    Widget row(double h) => Container(
          height: h,
          margin: const EdgeInsets.fromLTRB(4, 3, 4, 0),
          decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(2)),
        );
    return ColoredBox(
      color: c.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          row(5),
          Container(
            height: 20,
            margin: const EdgeInsets.fromLTRB(4, 3, 4, 0),
            decoration: BoxDecoration(color: c.brand, borderRadius: BorderRadius.circular(3)),
            child: const Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: EdgeInsets.only(right: 2),
                child: Icon(Icons.campaign_rounded, color: Colors.white, size: 12),
              ),
            ),
          ),
          row(7),
          row(14),
          row(14),
          row(14),
        ],
      ),
    );
  }

  Widget _home(AvaColors c) {
    Widget row(double h, {bool ad = false}) => Container(
          height: h,
          margin: const EdgeInsets.fromLTRB(4, 3, 4, 0),
          decoration: BoxDecoration(
            color: ad ? c.brand : c.surface2,
            borderRadius: BorderRadius.circular(2),
          ),
          child: ad ? const Icon(Icons.campaign_rounded, color: Colors.white, size: 10) : null,
        );
    return ColoredBox(
      color: c.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          row(8),
          row(14),
          row(14, ad: true),
          row(14),
          row(14, ad: true),
          row(10),
        ],
      ),
    );
  }

  Widget _avagram(AvaColors c) => ColoredBox(
        color: Colors.black,
        child: Stack(
          children: [
            const Center(child: Icon(Icons.play_circle_fill_rounded, color: Colors.white70, size: 26)),
            Positioned(
              left: 4,
              bottom: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                decoration: BoxDecoration(color: c.brand, borderRadius: BorderRadius.circular(3)),
                child: const Icon(Icons.campaign_rounded, color: Colors.white, size: 9),
              ),
            ),
          ],
        ),
      );
}
