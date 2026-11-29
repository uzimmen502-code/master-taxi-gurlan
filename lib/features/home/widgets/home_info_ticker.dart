import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../models/home_ticker_ad.dart';
import '../../ad_center/home_ticker_paid.dart';
import 'home_ad_carousel.dart' show kHomeAdSampleCtaBg;

/// Баннер ўнг томонидаги расм (карнай) — эга чизган (2026-11-20), шаффоф фонли.
/// ЯГОНА алмаштириш нуқтаси: янги версияни `assets/images/home/` га қўйиб, шу йўлни
/// ўзгартириш кифоя (номдаги `_vN` — кешни янгилаш учун; `.svg` ҳам бўлади). Файл топилмаса — иконка.
const String kHomeBannerArtAsset = 'assets/images/home/banner_megaphone_v1.webp';

/// Баннердаги битта матн жуфти: сарлавҳа + изоҳ.
@immutable
class HomeBannerText {
  const HomeBannerText(this.title, this.caption);

  final String title;
  final String caption;

  /// Админ матни (`home_ticker_ads`): «Савол? Жавоб» шаклида бўлса — савол сарлавҳа,
  /// жавоб изоҳ (аввалги «савол ✦ жавоб» анъанаси); акс ҳолда бутун матн сарлавҳа.
  /// Матн КАТТА ҲАРФГА ўгирилмайди (эга 2026-11-20: ALL CAPS йўқ).
  factory HomeBannerText.fromAdText(String text) {
    final t = text.trim();
    final qi = t.indexOf('?');
    if (qi <= 0 || qi >= t.length - 1) return HomeBannerText(t, '');
    return HomeBannerText(t.substring(0, qi + 1).trim(), t.substring(qi + 1).trim());
  }

  @override
  bool operator ==(Object other) =>
      other is HomeBannerText && other.title == title && other.caption == caption;

  @override
  int get hashCode => Object.hash(title, caption);
}

/// Бош экран баннери (ҳамён билан битта 86 px жойда — [HomeWalletTickerSlot]).
///
/// Эга 2026-11-20 «енгил дизайн»: қора хошия ва КАТТА ҲАРФ йўқ; фон `brandSoft`
/// (#FFF3DF), сарлавҳа тўқ semi-bold, изоҳ кичикроқ кулранг, битта тўқ сариқ
/// «Эълон бериш →» тугмаси, ўнгда ~18% кенгликда карнай расми. Фақат МАТН
/// алмашади (юқорига сурилиб сўнади, янгиси пастдан, ~350 мс, ҳар 5 с); расм ва
/// тугма қимирламайди; баннерга тегилганда авто-алмашиш тўхтайди.
///
/// Админ матнлари бўлмаса — эга берган сукут матн ([defaultTexts]).
class HomeInfoTicker extends StatefulWidget {
  const HomeInfoTicker({
    super.key,
    required this.ads,
    this.random,
    this.onCta,
    this.paidAds = const [],
    this.onOpenPaid,
    this.paidEligible,
    this.clock,
  })  : preview = false,
        previewLogo = null,
        _previewAd = null;

  /// Харид формасидаги жонли намуна (эга 2026-11-29): фақат [paidAds] нинг биринчиси, алмашмайди, вақт/ҳудуд
  /// текширилмайди, ҳавола очилмайди. Ҳақиқий банер билан бир хил виджет ва баландлик.
  const HomeInfoTicker.preview({
    super.key,
    required HomeTickerPaidAd ad,
    this.previewLogo,
  })  : ads = const [],
        random = null,
        onCta = null,
        paidAds = const [],
        onOpenPaid = null,
        paidEligible = null,
        clock = null,
        preview = true,
        _previewAd = ad;

  final HomeTickerPaidAd? _previewAd;

  /// Намунада танланган (ҳали юкланмаган) логотип.
  final ImageProvider? previewLogo;
  final bool preview;

  /// Ҳар АЛМАШИШДА қайта текширилади (эга 2026-11-29: тугаган/бошланмаган ёки бошқа ҳудуд рекламаси айланишдан
  /// тушади, қайта ишга туширмасдан). Берилмаса — фақат вақт ойнаси (`startAt ≤ ҳозир < endAt`).
  final bool Function(HomeTickerPaidAd ad, DateTime now)? paidEligible;

  /// Тест учун соат.
  final DateTime Function()? clock;

  final List<HomeTickerAd> ads;

  /// Пуллик реклама (эга 2026-11-29): админ матнлари орасида, улуши ≤ 50 % ([homeTickerRotation]); «Реклама»
  /// белгиси билан; босилса — ҳаволаси ([onOpenPaid]), ҳавола йўқ бўлса ҳеч нарса.
  final List<HomeTickerPaidAd> paidAds;
  final void Function(HomeTickerPaidAd ad)? onOpenPaid;

  /// Тенг устуворликдаги матнларни аралаштириш учун (тестда — seed билан).
  final math.Random? random;

  /// «Реклама бериш →» тугмаси (эга 2026-11-29; аввал «Эълон бериш →»).
  final VoidCallback? onCta;

  /// Кўрсатиш тартиби (эга, 2026-10-26: «Устуворлик» ишласин): юқори устуворлик аввал; тенглари ўзаро аралаш.
  static List<HomeTickerAd> displayOrder(List<HomeTickerAd> ads, math.Random random) {
    final byPriority = <int, List<HomeTickerAd>>{};
    for (final a in ads) {
      byPriority.putIfAbsent(a.priority, () => []).add(a);
    }
    final levels = byPriority.keys.toList()..sort((a, b) => b.compareTo(a));
    return [for (final p in levels) ...(byPriority[p]!..shuffle(random))];
  }

  /// Сукут матн (эга 2026-11-20), 3 тилда — lang калитлари.
  static List<HomeBannerText> defaultTexts(BuildContext context) => [
        HomeBannerText(
          context.tr('home_banner_default_title'),
          context.tr('home_banner_default_caption'),
        ),
      ];

  /// Жой баландлиги — ҳамён картаси билан бир хил (эга, 2026-10-26), ўзгармайди.
  static const height = 86.0;

  /// Ҳар бир матн шунча туради (эга, 2026-10-26: 5 с).
  static const textInterval = Duration(seconds: 5);

  /// Матн алмашиш анимацияси (эга 2026-11-20: 300–400 мс).
  static const textAnimation = Duration(milliseconds: 350);

  /// Расм устуни кенглиги — баннер энининг улуши (эга 2026-11-20, 3-тур: 25%; аввал 18%).
  static const artWidthFactor = 0.25;

  /// Матн ўлчами ҚАТЪИЙ (эга 2026-11-29: кичрайиб 9 px бўлиб қолмасин) — сарлавҳа 16, изоҳ 13, қатор 1.2.
  static const double titleFontSize = 16;
  static const double captionFontSize = 13;
  static const double textLineHeight = 1.2;

  @override
  State<HomeInfoTicker> createState() => _HomeInfoTickerState();
}

class _HomeInfoTickerState extends State<HomeInfoTicker> {
  int _index = 0;
  Timer? _timer;
  bool _touching = false;
  late final math.Random _random = widget.random ?? math.Random();

  /// Тартиб фақат матнлар тўплами ёки устуворлиги ўзгарганда қайта ҳисобланади — ота виджет қайта
  /// чизилганда баннер бошқа матнга сакраб кетмайди.
  List<HomeTickerAd> _ordered = const [];

  /// Админ + пуллик айланиши ([homeTickerRotation]); `null` — сукут матн.
  List<HomeTickerItem?> _rotation = const [];

  static String _signature(List<HomeTickerAd> ads) =>
      (ads.map((a) => '${a.id}:${a.priority}').toList()..sort()).join('|');
  static String _paidSignature(List<HomeTickerPaidAd> ads) =>
      (ads.map((a) => '${a.id}:${a.weight}').toList()..sort()).join('|');

  /// Ҳозир кўрсатиш мумкин бўлган пулликлар ([HomeInfoTicker.paidEligible]); имзоси — ўзгаришни сезиш учун.
  String _liveSignature = '';

  DateTime _now() => (widget.clock ?? DateTime.now)();

  List<HomeTickerPaidAd> _livePaid() {
    final now = _now();
    final ok = widget.paidEligible ??
        (HomeTickerPaidAd a, DateTime t) =>
            a.startAt != null && a.endAt != null && !t.isBefore(a.startAt!) && t.isBefore(a.endAt!);
    return [for (final a in widget.paidAds) if (ok(a, now)) a];
  }

  void _rebuildRotation() {
    if (widget.preview) {
      _rotation = [if (widget._previewAd != null) HomeTickerItem.paid(widget._previewAd!)];
      return;
    }
    final live = _livePaid();
    _liveSignature = _paidSignature(live);
    _rotation = homeTickerRotation(_ordered, live);
  }

  /// Ҳар алмашишда (эга 2026-11-29): тугаган/бошланмаган/ҳудуди мос келмайдиган пуллик айланишдан тушади ёки
  /// бошланган пуллик қўшилади — тўхтатмасдан, жорий ўриндан давом этади.
  void _refreshLive() {
    if (widget.preview || _paidSignature(_livePaid()) == _liveSignature) return;
    _rebuildRotation();
    if (_rotation.isNotEmpty) _index %= _rotation.length;
  }

  @override
  void initState() {
    super.initState();
    _ordered = HomeInfoTicker.displayOrder(widget.ads, _random);
    _rebuildRotation();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant HomeInfoTicker old) {
    super.didUpdateWidget(old);
    if (widget.preview) {
      _rebuildRotation();
      return;
    }
    final paidSame = _paidSignature(old.paidAds) == _paidSignature(widget.paidAds) &&
        old.paidEligible == widget.paidEligible;
    if (identical(old.ads, widget.ads) && paidSame) return;
    if (_signature(old.ads) == _signature(widget.ads) && paidSame) {
      final byId = {for (final a in widget.ads) a.id: a};
      _ordered = [for (final a in _ordered) byId[a.id] ?? a];
      _rebuildRotation();
      return;
    }
    _ordered = HomeInfoTicker.displayOrder(widget.ads, _random);
    _rebuildRotation();
    _index = 0;
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (widget.preview || _touching) return;
    // Битта элемент бўлса ҳам вақт ўтишини кузатамиз, агар пуллик бор бўлса (бошланадиган/тугайдиган).
    if (_rotation.length < 2 && widget.paidAds.isEmpty) return;
    _timer = Timer(HomeInfoTicker.textInterval, () {
      if (!mounted) return;
      setState(() {
        _refreshLive();
        if (_rotation.isNotEmpty) _index = (_index + 1) % _rotation.length;
      });
      _schedule();
    });
  }

  void _setTouching(bool v) {
    if (_touching == v) return;
    _touching = v;
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  HomeTickerItem? get _item => _rotation.isEmpty ? null : _rotation[_index % _rotation.length];

  HomeBannerText _current(BuildContext context) {
    final item = _item;
    if (item == null) return HomeInfoTicker.defaultTexts(context).first;
    final paid = item.paid;
    if (paid != null) return HomeBannerText(paid.title, paid.caption);
    return HomeBannerText.fromAdText(item.admin!.textFor(context.contentLang));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final text = _current(context);
    final paid = _item?.paid;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final textKey = ValueKey('banner_text_${_rotation.isEmpty ? 'default' : _index}');

    return Listener(
      // Тегилганда авто-алмашиш тўхтайди; қўйиб юборилгач қайта 5 с санайди.
      onPointerDown: (_) => _setTouching(true),
      onPointerUp: (_) => _setTouching(false),
      onPointerCancel: (_) => _setTouching(false),
      child: Container(
        key: const ValueKey('home_banner_box'),
        height: HomeInfoTicker.height,
        decoration: BoxDecoration(
          color: c.brandSoft,
          borderRadius: BorderRadius.circular(AvaRadius.banner),
        ),
        clipBehavior: Clip.antiAlias,
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        child: MediaQuery.withClampedTextScaling(
          // 86 px жой қатъий (ҳамён билан алмашади) — катта шрифтда матн КИЧРАЙМАЙДИ, қаторлари камаяди
          // ([homeBannerTextLines], эга 2026-11-29), тугма 1.3 гача катталашади.
          maxScaleFactor: 1.3,
          child: LayoutBuilder(
            builder: (context, box) {
              final artW = (box.maxWidth * HomeInfoTicker.artWidthFactor).clamp(40.0, 120.0);
              return Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: GestureDetector(
                            key: const ValueKey('home_banner_text_tap'),
                            behavior: HitTestBehavior.opaque,
                            // Пуллик реклама: босилса — ҳаволаси; ҳавола йўқ ёки админ матни — ҳеч нарса (аввалгидек).
                            onTap: paid != null && paid.hasLink && widget.onOpenPaid != null
                                ? () => widget.onOpenPaid!(paid)
                                : null,
                            child: ClipRect(
                            child: AnimatedSwitcher(
                              duration: reduceMotion ? Duration.zero : HomeInfoTicker.textAnimation,
                              switchInCurve: Curves.easeOutCubic,
                              switchOutCurve: Curves.easeInCubic,
                              layoutBuilder: (current, previous) => Stack(
                                alignment: Alignment.centerLeft,
                                children: [...previous, if (current != null) current],
                              ),
                              transitionBuilder: (child, animation) {
                                // Кирувчи — пастдан; чиқувчи — юқорига (анимация 1 → 0).
                                final incoming = child.key == textKey;
                                final slide = Tween<Offset>(
                                  begin: incoming ? const Offset(0, 0.6) : const Offset(0, -0.6),
                                  end: Offset.zero,
                                ).animate(animation);
                                return FadeTransition(
                                  opacity: animation,
                                  child: SlideTransition(position: slide, child: child),
                                );
                              },
                              child: _BannerTextBlock(key: textKey, text: text, paid: paid != null),
                            ),
                          ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        _CtaButton(onTap: widget.onCta),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    key: const ValueKey('home_banner_art'),
                    width: artW,
                    height: double.infinity,
                    // Пуллик реклама логотипи бўлса — карнай ўрнида (кичик, кесилмайди).
                    child: paid != null && widget.previewLogo != null
                        ? _PaidLogo(image: widget.previewLogo)
                        : paid != null && paid.logoUrl.isNotEmpty
                            ? _PaidLogo(url: paid.logoUrl)
                            : const _BannerArt(),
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

/// Баннер матни қаторлари (эга 2026-11-29: «кичраймасин», «кесилмасин»): шрифт ҚАТЪИЙ (сарлавҳа 16, изоҳ 13).
/// Устуворлик — СAРЛАВҲА: жой бўлса 2 қаторгача тўлиқ ([titleNeedsLines] — матн ўзи неча қатор сўрайди);
/// изоҳ (1 қатор) фақат сарлавҳадан кейин жой қолса. 2 қатор ҳам сиғмаса — «…».
({int titleLines, bool showCaption}) homeBannerTextLines({
  required double maxHeight,
  required bool hasCaption,
  int titleNeedsLines = 2,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  final titleH = textScaler.scale(HomeInfoTicker.titleFontSize) * HomeInfoTicker.textLineHeight;
  final capH = textScaler.scale(HomeInfoTicker.captionFontSize) * HomeInfoTicker.textLineHeight;
  final fitLines = ((maxHeight + 0.01) / titleH).floor().clamp(1, 2);
  final lines = titleNeedsLines.clamp(1, fitLines);
  final showCaption = hasCaption && maxHeight + 0.01 >= lines * titleH + capH;
  return (titleLines: lines, showCaption: showCaption);
}
class _BannerTextBlock extends StatelessWidget {
  const _BannerTextBlock({super.key, required this.text, this.paid = false});

  final HomeBannerText text;

  /// Пуллик реклама — кичик «Реклама» белгиси (эга 2026-11-29).
  final bool paid;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return LayoutBuilder(builder: (context, box) {
      final scaler = MediaQuery.textScalerOf(context);
      final titleStyle = AvaText.homeCardTitle.copyWith(
          color: c.ink, fontSize: HomeInfoTicker.titleFontSize, height: HomeInfoTicker.textLineHeight);
      final tp = TextPainter(
        text: TextSpan(text: text.title, style: DefaultTextStyle.of(context).style.merge(titleStyle)),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 2,
      )..layout(maxWidth: box.maxWidth);
      final needs = tp.computeLineMetrics().length;
      tp.dispose();
      final fit = homeBannerTextLines(
        maxHeight: box.maxHeight,
        hasCaption: text.caption.isNotEmpty,
        titleNeedsLines: needs,
        textScaler: scaler,
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Пуллик реклама (эга 2026-11-29): кичик «Реклама» белгиси сарлавҳа бошида, ўша қаторда — 86 px
          // баландлик ва қатор ҳисоби ([homeBannerTextLines]) ўзгармайди. Админ матни — оддий [Text] (аввалгидек).
          if (!paid)
            Text(
              text.title,
              key: const ValueKey('home_banner_title'),
              maxLines: fit.titleLines,
              overflow: TextOverflow.ellipsis,
              style: titleStyle,
            )
          else
          Text.rich(
            TextSpan(children: [
              WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Container(
                    key: const ValueKey('home_banner_paid_label'),
                    margin: const EdgeInsets.only(right: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(4)),
                    child: Text(context.tr('tv_ad_label'),
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: c.ink2, height: 1.2)),
                  ),
                ),
              TextSpan(text: text.title),
            ]),
            key: const ValueKey('home_banner_title'),
            maxLines: fit.titleLines,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
          ),
          if (fit.showCaption)
            Text(
              text.caption,
              key: const ValueKey('home_banner_caption'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AvaText.caption.copyWith(
                  fontSize: HomeInfoTicker.captionFontSize, color: c.ink2, height: HomeInfoTicker.textLineHeight),
            ),
        ],
      );
    });
  }
}

class _CtaButton extends StatelessWidget {
  const _CtaButton({required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Material(
      key: const ValueKey('home_banner_cta'),
      color: c.brand,
      borderRadius: BorderRadius.circular(AvaRadius.chip),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AvaRadius.chip),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Text(
            context.tr('home_banner_cta'),
            maxLines: 1,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, height: 1.25, color: c.brandInk),
          ),
        ),
      ),
    );
  }
}

/// Пуллик реклама логотипи (тармоқдан; юкланмаса — карнай).
class _PaidLogo extends StatelessWidget {
  const _PaidLogo({this.url = '', this.image});

  final String url;

  /// Намунада — танланган файл (ҳали юкланмаган).
  final ImageProvider? image;

  @override
  Widget build(BuildContext context) => Center(
        child: ClipRRect(
          key: const ValueKey('home_banner_paid_logo'),
          borderRadius: BorderRadius.circular(10),
          child: Image(
            image: image ?? NetworkImage(url),
            width: 56,
            height: 56,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const _BannerArt(),
          ),
        ),
      );
}

class _BannerArt extends StatelessWidget {
  const _BannerArt();

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(Icons.campaign_rounded, size: 44, color: context.ava.brand);
    if (kHomeBannerArtAsset.isEmpty) return Center(child: fallback);
    return kHomeBannerArtAsset.toLowerCase().endsWith('.svg')
        ? SvgPicture.asset(
            kHomeBannerArtAsset,
            fit: BoxFit.contain,
            placeholderBuilder: (_) => Center(child: fallback),
          )
        : Image.asset(
            kHomeBannerArtAsset,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => Center(child: fallback),
          );
  }
}

/// Тепа карусел админ матни слайди — ўлчамлар (эга 2026-11-30, 2-тур: «Админ матни тўлиқ кўрсатилсин, Мегафон матнга
/// қараб мослаб кичрайтирилсин, "Реклама бериш" майдончаси ҳам пастдаги банерларникидай кўринишда бўлсин лекин янада
/// кичикроқ ўлчамда»).
/// «Реклама бериш»: пастдаги намуна банер тугмаси ([kHomeAdSampleCtaBg], оқ матн + бренд «›»), лекин кичикроқ.
const double kHomeTopTextCtaHeight = 20;
const double kHomeTopTextCtaFontSize = 11;

/// Карнай устуни энг кўпи — слайд энининг улуши (қисқа матнда карнай катта).
const double kHomeTopTextArtMaxFactor = 0.30;

/// Матн сиғмаса шрифт шу улушгача кичраяди (сарлавҳа 16 → 12, изоҳ 13 → 11). PROPOSED: эга 2026-11-29 «кичраймасин»
/// ва 2026-11-30 «тўлиқ кўрсатилсин» орасидаги мувозанат — аввал карнай кичраяди, кейингина шрифт.
const double kHomeTopTextMinScale = 0.75;
const double kHomeTopTextCaptionMinFont = 11;

/// Карнай устуни энг ками (узун матнда — кичик карнай).
const double kHomeTopTextArtMin = 36;

/// Матн жойлашуви: шрифт улуши, карнай устуни эни; [stacked] — тугма пастки қаторда (матн устида эмас, тагида ўнгда),
/// карнай устуни тугмадан тор бўлиши мумкин; [fits] — бутун матн сиғдими.
typedef HomeTopTextLayout = ({double scale, double artWidth, bool stacked, bool fits});

/// Танлов тартиби: аввал шрифт ўлчами (катта яхши), кейин карнай (катта яхши). Ҳар шрифтда: (а) ён жойлашув —
/// карнай устуни тугма энидан тор эмас, тугма карнай остида, матн бутун баландликда; (б) сиғмаса — тугма пастки
/// қаторга тушади, карнай [kHomeTopTextArtMin] гача торайиб матнга жой беради.
HomeTopTextLayout homeTopTextLayout({
  required double width,
  required double height,
  required double ctaWidth,
  required double ctaBand,
  required double Function(double textWidth, double scale) heightAt,
  double gap = 8,
}) {
  final sideMax = math.max(ctaWidth, width * kHomeTopTextArtMaxFactor);
  const scaleStep = 0.05;
  const artStep = 4.0;
  bool ok(double art, double h, double scale) {
    final tw = width - art - gap;
    return tw > 0 && heightAt(tw, scale) <= h + 0.01;
  }

  for (var scale = 1.0; scale >= kHomeTopTextMinScale - 1e-9; scale -= scaleStep) {
    for (var art = sideMax; art >= ctaWidth - 1e-9; art -= artStep) {
      if (ok(art, height, scale)) return (scale: scale, artWidth: art, stacked: false, fits: true);
    }
    for (var art = ctaWidth; art >= kHomeTopTextArtMin - 1e-9; art -= artStep) {
      if (ok(art, height - ctaBand, scale)) return (scale: scale, artWidth: art, stacked: true, fits: true);
    }
  }
  return (scale: kHomeTopTextMinScale, artWidth: kHomeTopTextArtMin, stacked: true, fits: false);
}

/// Тепа карусел (эга 2026-11-30: «битта расм битта матн алмашиб турсин») — админ матни слайди: brandSoft фон, чапда
/// матн ТЎЛИҚ (сарлавҳа + изоҳ), ўнгда карнай ва унинг остида кичик «Реклама бериш ›». Матн ўзи алмашмайди —
/// алмашишни карусел бошқаради. Жуда узун матн (5 қатордан ортиқ) энг кичик шрифтда ҳам сиғмаса — охири «…».
class HomeTickerTextSlide extends StatelessWidget {
  const HomeTickerTextSlide({super.key, required this.text, this.onCta});

  final HomeBannerText text;
  final VoidCallback? onCta;

  static const titleKey = ValueKey('home_top_text_title');
  static const captionKey = ValueKey('home_top_text_caption');
  static const artKey = ValueKey('home_top_text_art');
  static const ctaKey = ValueKey('home_top_text_cta');

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Container(
      key: const ValueKey('home_top_text_slide'),
      decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(AvaRadius.card)),
      clipBehavior: Clip.antiAlias,
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.0,
        child: LayoutBuilder(builder: (context, box) {
          final dir = Directionality.of(context);
          final base = DefaultTextStyle.of(context).style;
          TextStyle titleStyle(double s) => base.merge(AvaText.homeCardTitle.copyWith(
              color: c.ink, fontSize: HomeInfoTicker.titleFontSize * s, height: HomeInfoTicker.textLineHeight));
          TextStyle captionStyle(double s) => base.merge(AvaText.caption.copyWith(
              color: c.ink2,
              fontSize: math.max(kHomeTopTextCaptionMinFont, HomeInfoTicker.captionFontSize * s),
              height: HomeInfoTicker.textLineHeight));
          double measure(String t, TextStyle st, double w) {
            if (t.isEmpty) return 0;
            final tp = TextPainter(text: TextSpan(text: t, style: st), textDirection: dir)..layout(maxWidth: w);
            final h = tp.height;
            tp.dispose();
            return h;
          }

          final ctaW = _SmallCta.widthOf(context);
          const band = kHomeTopTextCtaHeight + 4;
          final layout = homeTopTextLayout(
            width: box.maxWidth,
            height: box.maxHeight,
            ctaWidth: ctaW,
            ctaBand: band,
            heightAt: (w, s) =>
                measure(text.title, titleStyle(s), w) + measure(text.caption, captionStyle(s), w),
          );
          final textH = layout.stacked ? box.maxHeight - band : box.maxHeight;
          final lineH = HomeInfoTicker.titleFontSize * layout.scale * HomeInfoTicker.textLineHeight;
          // Сиғмаса (500 белгигача рухсат, прод матнлари ≤ 123) — сарлавҳа қаторлари чекланади, изоҳ тушиб қолади.
          final maxTitleLines = layout.fits ? null : math.max(1, (textH / lineH).floor());
          final textBlock = Align(
            alignment: Alignment.centerLeft,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(text.title,
                  key: titleKey,
                  maxLines: maxTitleLines,
                  overflow: layout.fits ? TextOverflow.visible : TextOverflow.ellipsis,
                  style: titleStyle(layout.scale)),
              if (text.caption.isNotEmpty && layout.fits)
                Text(text.caption, key: captionKey, style: captionStyle(layout.scale)),
            ]),
          );
          final art = SizedBox(key: artKey, width: layout.artWidth, child: const Center(child: _BannerArt()));
          if (!layout.stacked) {
            return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: textBlock),
              const SizedBox(width: 8),
              SizedBox(
                width: layout.artWidth,
                child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(child: art),
                  const SizedBox(height: 4),
                  _SmallCta(onTap: onCta),
                ]),
              ),
            ]);
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: textBlock),
                const SizedBox(width: 8),
                art,
              ]),
            ),
            const SizedBox(height: 4),
            Align(alignment: Alignment.centerRight, child: _SmallCta(onTap: onCta)),
          ]);
        }),
      ),
    );
  }
}

/// Пастдаги намуна банердаги «Реклама бериш ›» кўриниши (тўқ ярим шаффоф таблетка, оқ матн, бренд «›»), кичикроқ.
class _SmallCta extends StatelessWidget {
  const _SmallCta({required this.onTap});

  final VoidCallback? onTap;

  static const _style = TextStyle(
      color: Colors.white, fontSize: kHomeTopTextCtaFontSize, fontWeight: FontWeight.w600, height: 1.2);
  static const _padL = 8.0, _padR = 3.0, _icon = 15.0, _gap = 1.0;

  /// [Material] ичидаги матн услуби (Material ўз DefaultTextStyle'ини қўяди — ўлчов ва чизиш бир хил бўлсин).
  static TextStyle styleOf(BuildContext context) =>
      (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).merge(_style);

  /// Тугма эни (карнай устуни шундан тор бўлмайди).
  static double widthOf(BuildContext context) {
    final tp = TextPainter(
      text: TextSpan(text: context.tr('home_ad_slot_cta'), style: styleOf(context)),
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    final w = tp.width;
    tp.dispose();
    return (w + _padL + _padR + _icon + _gap).ceilToDouble() + 1;
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      key: HomeTickerTextSlide.ctaKey,
      color: kHomeAdSampleCtaBg,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: kHomeTopTextCtaHeight,
          child: Padding(
            padding: const EdgeInsets.only(left: _padL, right: _padR),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(context.tr('home_ad_slot_cta'), maxLines: 1, style: styleOf(context)),
              const SizedBox(width: _gap),
              Icon(Icons.chevron_right_rounded, size: _icon, color: context.ava.brand),
            ]),
          ),
        ),
      ),
    );
  }
}
