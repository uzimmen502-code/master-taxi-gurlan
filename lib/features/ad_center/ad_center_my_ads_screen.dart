import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/theme/ava_tokens.dart';
import '../../core/utils/formatters.dart';
import '../splash_ad/splash_ad.dart' show SplashAdTexts;
import '../splash_ad/splash_ad_purchase_screen.dart' show SplashBuyTexts, MySplashAdsScreenStatus;
import '../splash_ad/splash_ad_purchase_service.dart';
import '../tv_market/models/tv_clip.dart';
import '../tv_market/repositories/tv_clips_repository.dart';
import 'ad_center_screen.dart' show AdPlacementKind, AdPlacementKindText;

/// Бош экран банери видеоси клип ID си олди қўшимчаси (сервер `splash_ads.js` `bannerClipIdOf`).
const String kHomeBannerClipPrefix = 'hb_';

/// Тошкент куни `YYYY-MM-DD` (splash саналари ҳам шу кун бўйича).
String adCenterDay(DateTime t) => t.toUtc().add(const Duration(hours: 5)).toIso8601String().substring(0, 10);

/// «Менинг рекламаларим» битта қатори — жойидан қатъи назар бир шакл.
@immutable
class AdCenterMyAd {
  const AdCenterMyAd({
    required this.id,
    required this.placement,
    required this.status,
    required this.sortDay,
    this.title = '',
    this.imageUrl = '',
    this.splash,
    this.clip,
  });

  final String id;
  final AdPlacementKind placement;

  /// `pending` | `scheduled` | `active` | `ended` | `rejected` (`SplashBuyTexts` калитлари).
  final String status;
  final String sortDay;
  final String title;
  final String imageUrl;
  final SplashAdOrderView? splash;
  final TvClip? clip;

  /// Splash буюртмаси (мавжуд ҳолат қоидаси — [MySplashAdsScreenStatus]).
  factory AdCenterMyAd.fromSplash(SplashAdOrderView o, String today) => AdCenterMyAd(
        id: 'splash_${o.orderId}',
        placement: switch (o.placement) {
          AdPlacementIds.homeTopTicker => AdPlacementKind.homeTopTicker,
          AdPlacementIds.homeBanner => AdPlacementKind.homeBanner,
          _ => AdPlacementKind.splash,
        },
        status: MySplashAdsScreenStatus.of(o, today),
        sortDay: o.startDay,
        title: o.text,
        imageUrl: o.imageUrl,
        splash: o,
      );

  /// AVAGram реклама клипи — «AVAGram видео» (эга 2026-11-29: бош экран банери энди алоҳида расмли реклама; Home
  /// тарифлари AVAGram'нинг бош экран бўлимидаги ўрнида қолади).
  factory AdCenterMyAd.fromClip(TvClip c, DateTime now) => AdCenterMyAd(
        id: 'clip_${c.id}',
        placement: AdPlacementKind.avagram,
        status: adCenterClipStatus(c, now),
        sortDay: c.createdAt == null ? '' : adCenterDay(c.createdAt!),
        title: c.title,
        imageUrl: c.posterUrl,
        clip: c,
      );
}

/// Реклама клипи ҳолати: блокланган — рад; `pending` — модерацияда; муддати ўтган ёки `expired` — тугаган.
String adCenterClipStatus(TvClip c, DateTime now) {
  if (c.isBlocked) return 'rejected';
  if (c.status == 'pending') return 'pending';
  if (c.isExpired) return 'ended';
  final e = c.expiresAt;
  if (e != null && !now.isBefore(e)) return 'ended';
  return 'active';
}

/// Иккала манбани бирлаштириш: санаси янгиси юқорида.
List<AdCenterMyAd> adCenterMergeMyAds(
  List<SplashAdOrderView> splash,
  List<TvClip> clips,
  DateTime now,
) {
  final today = adCenterDay(now);
  final out = [
    for (final o in splash) AdCenterMyAd.fromSplash(o, today),
    // Бош экран банери видеоси (`hb_{orderId}`, сервер `bannerClipIdOf`) — банер қаторининг ўзида, алоҳида эмас.
    for (final c in clips)
      if (c.isAd && !c.id.startsWith(kHomeBannerClipPrefix)) AdCenterMyAd.fromClip(c, now),
  ];
  out.sort((a, b) {
    final d = b.sortDay.compareTo(a.sortDay);
    return d != 0 ? d : a.id.compareTo(b.id);
  });
  return out;
}

/// Манба (тестда сохтаси).
abstract class AdCenterMyAdsSource {
  Future<String> phone();
  Future<List<SplashAdOrderView>> splashOrders();
  Future<List<TvClip>> ownClips(String phone);
}

class LiveAdCenterMyAdsSource implements AdCenterMyAdsSource {
  const LiveAdCenterMyAdsSource();

  @override
  Future<String> phone() async =>
      canonicalPhoneId((await SharedPreferences.getInstance()).getString('user_phone') ?? '');

  @override
  Future<List<SplashAdOrderView>> splashOrders() => SplashAdPurchaseService().myOrders();

  /// Кўришлар сони — клип + `tv_clip_stats` дельтаси (K1, эга 2026-12-07); дельта фақат реклама
  /// клиплари учун ўқилади (экранда фақат улар кўрсатилади).
  @override
  Future<List<TvClip>> ownClips(String phone) async {
    final repo = TvClipsRepository();
    final all = await repo.fetchByOwner(phone);
    final ads = await repo.withStats([for (final c in all) if (c.isAd) c]);
    final byId = {for (final c in ads) c.id: c};
    return [for (final c in all) byId[c.id] ?? c];
  }
}

/// «Менинг рекламаларим» — барча жойлар бирга (эга 2026-11-29), ҳар қаторда жой номи.
class AdCenterMyAdsScreen extends StatefulWidget {
  const AdCenterMyAdsScreen({super.key, this.source, this.now});

  final AdCenterMyAdsSource? source;
  final DateTime Function()? now;

  static Key rowKey(String id) => ValueKey('adc-my-$id');
  static const partialKey = ValueKey('adc-my-partial');

  @override
  State<AdCenterMyAdsScreen> createState() => _AdCenterMyAdsScreenState();
}

class _AdCenterMyAdsScreenState extends State<AdCenterMyAdsScreen> {
  late final AdCenterMyAdsSource _src = widget.source ?? const LiveAdCenterMyAdsSource();
  bool _loading = true;
  bool _needLogin = false;
  bool _partial = false;
  bool _failed = false;
  List<AdCenterMyAd> _rows = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
      _partial = false;
    });
    final phone = await _src.phone();
    if (!mounted) return;
    if (phone.length < 9) {
      setState(() {
        _loading = false;
        _needLogin = true;
      });
      return;
    }
    // Ҳар манба алоҳида: бири йиқилса, иккинчиси барибир кўрсатилади.
    var splashOk = true;
    var clipsOk = true;
    final results = await Future.wait([
      _src.splashOrders().catchError((Object e) {
        debugPrint('[AdCenterMyAds] AD_CENTER_MY_SPLASH_FAILED: $e');
        splashOk = false;
        return <SplashAdOrderView>[];
      }),
      _src.ownClips(phone).catchError((Object e) {
        debugPrint('[AdCenterMyAds] AD_CENTER_MY_CLIPS_FAILED: $e');
        clipsOk = false;
        return <TvClip>[];
      }),
    ]);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = !splashOk && !clipsOk;
      _partial = splashOk != clipsOk;
      _rows = adCenterMergeMyAds(
        results[0] as List<SplashAdOrderView>,
        results[1] as List<TvClip>,
        (widget.now ?? DateTime.now)(),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.contentLang;
    String t(String k, {Object? n}) => SplashBuyTexts.of(k, lang, n: n);
    final Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_needLogin) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(SplashAdTexts.needLogin(lang), textAlign: TextAlign.center),
        ),
      );
    } else if (_failed) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(t('loadFailed')),
          TextButton(onPressed: _load, child: Text(t('retry'))),
        ]),
      );
    } else {
      body = RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (_partial)
              Padding(
                key: AdCenterMyAdsScreen.partialKey,
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(children: [
                  Expanded(child: Text(context.tr('adc_my_partial'))),
                  TextButton(onPressed: _load, child: Text(t('retry'))),
                ]),
              ),
            if (_rows.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 80),
                child: Center(child: Text(t('empty'))),
              ),
            for (final r in _rows) ...[
              _MyAdRow(row: r),
              const SizedBox(height: 8),
            ],
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(t('myAds'))),
      body: body,
    );
  }
}

class _MyAdRow extends StatelessWidget {
  const _MyAdRow({required this.row});

  final AdCenterMyAd row;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final lang = context.contentLang;
    String t(String k, {Object? n}) => SplashBuyTexts.of(k, lang, n: n);
    final color = switch (row.status) {
      'active' => c.ok,
      'rejected' => c.danger,
      'ended' => c.ink3,
      _ => c.warn,
    };
    final lines = <String>[];
    final o = row.splash;
    final clip = row.clip;
    if (o != null) {
      final area = o.areaLevel == 'district'
          ? t('districtsN', n: o.districtCount)
          : t(o.areaLevel == 'region' ? 'region' : 'republic');
      final ticker = o.placement == AdPlacementIds.homeTopTicker;
      if (ticker && o.caption.isNotEmpty) lines.add(o.caption);
      lines
        ..add('${o.startDay} → ${o.endDay} · ${t('days', n: o.days)} · $area')
        // Тепа банерда кўрсатиш статистикаси йўқ (сервер ҳисобламайди).
        ..add(ticker ? formatMoney(o.amount) : '${formatMoney(o.amount)} · ${t('impressions')}: ${o.impressions}');
      if (row.status == 'rejected') {
        lines.add('${t('reason')}: ${o.rejectReason} · ${t('refunded')}: ${formatMoney(o.refundWallet)}');
      }
    } else if (clip != null) {
      final parts = <String>[
        context.tr('tv_ad_tier_${clip.adTier}'),
        if (clip.adDurationDays > 0) t('days', n: clip.adDurationDays),
        if (clip.expiresAt != null) context.tr('adc_until').replaceAll('{date}', adCenterDay(clip.expiresAt!)),
      ];
      lines
        ..add(parts.join(' · '))
        ..add(context.tr('adc_views').replaceAll('{n}', '${clip.viewCount}'));
      if (row.status == 'rejected' && clip.rejectReason.isNotEmpty) {
        lines.add('${t('reason')}: ${clip.rejectReason}');
      }
    }
    return Material(
      key: AdCenterMyAdsScreen.rowKey(row.id),
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AvaRadius.card),
        side: BorderSide(color: c.line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 56,
                height: 56,
                child: row.imageUrl.isEmpty
                    ? ColoredBox(color: c.surface2, child: Icon(Icons.campaign_outlined, color: c.ink2))
                    : Image.network(row.imageUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) =>
                            ColoredBox(color: c.surface2, child: Icon(Icons.campaign_outlined, color: c.ink2))),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Жой номи — ҳар қаторда (эга: «қайси банерга эканлиги кўриниб турсин»).
                  Container(
                    key: ValueKey('adc-my-place-${row.id}'),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(6)),
                    child: Text(context.tr(row.placement.nameKey),
                        style: TextStyle(color: c.brandText, fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(height: 4),
                  Text(t(row.status), style: TextStyle(color: color, fontWeight: FontWeight.w700)),
                  if (row.title.isNotEmpty)
                    Text(row.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.ink)),
                  for (final l in lines) Text(l, style: TextStyle(color: c.ink2, fontSize: 12.5)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
