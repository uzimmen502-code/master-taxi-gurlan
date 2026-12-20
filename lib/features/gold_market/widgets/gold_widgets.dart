import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/data_url_image.dart';
import '../../assistant/guide/ava_guide.dart' show AvaGuideSpot;
import '../../favorites/domain/favorite_ref.dart';
import '../../favorites/favorites_controller.dart';
import '../../favorites/widgets/favorite_heart.dart' show toggleFavoriteWithFeedback;
import '../../tv_market/widgets/tv_shop_photo_gallery.dart' show cardDecodeWidth;
import '../domain/gold_market.dart';
import '../gold_theme.dart';

/// «Тилла бозори» экранларининг умумий тепа қатори (тасдиқланган расм): ← | AVA | сарлавҳа ёки «Тилла бозори ›
/// Сирғалар» | 🔍 | ❤ N (фақат тилла ❤, D10). САВАТ белгиси ЙЎҚ (§18). [trailing] — қизил «+» ([GoldAddButton],
/// 1- ва 2-экран; 3–5-экранлар, солиштириш ва қидирувда йўқ).
class GoldTopBar extends StatelessWidget implements PreferredSizeWidget {
  const GoldTopBar({
    super.key,
    required this.title,
    this.crumb,
    this.onSearch,
    required this.onFavorites,
    this.favorites,
    this.trailing,
    this.favoritesSpot,
  });

  /// Бўлим йўриқномаси (эга 2026-12-20, G2): ❤ тугмаси ёритиладиган элемент калити (фақат 1-экранда).
  final String? favoritesSpot;

  /// Сарлавҳа (ёки нон ушоғининг биринчи қисми).
  final String title;

  /// Нон ушоғининг иккинчи қисми («Сирғалар»); бўлмаса — оддий сарлавҳа.
  final String? crumb;
  final VoidCallback? onSearch;
  final VoidCallback onFavorites;
  final FavoritesController? favorites;
  final Widget? trailing;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    final titleStyle = TextStyle(
      color: GoldDark.ink,
      fontSize: crumb == null ? 19 : 15,
      fontWeight: FontWeight.w700,
      height: 1.1,
    );
    return Material(
      color: GoldDark.bg,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 56,
          child: Row(
            children: [
              if (canPop)
                IconButton(
                  key: const ValueKey('gold-back'),
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const Icon(Icons.arrow_back_rounded, color: GoldDark.ink),
                  onPressed: () => Navigator.of(context).maybePop(),
                )
              else
                const SizedBox(width: 14),
              const GoldAvaMark(),
              Container(
                width: 1.2,
                height: 22,
                margin: const EdgeInsets.symmetric(horizontal: 10),
                color: GoldDark.muted.withValues(alpha: 0.6),
              ),
              // Узун сарлавҳа/нон ушоғи қирқилмайди — жойга сиғгунча кичраяди (тасдиқланган расмдаги каби тўлиқ).
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: crumb == null
                      ? Text(title, maxLines: 1, style: titleStyle)
                      : Row(mainAxisSize: MainAxisSize.min, children: [
                          Text(title, maxLines: 1, style: titleStyle),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 2),
                            child: Icon(Icons.chevron_right_rounded, size: 18, color: GoldDark.muted),
                          ),
                          Text(crumb!,
                              key: const ValueKey('gold-crumb'),
                              maxLines: 1,
                              style: titleStyle.copyWith(color: GoldDark.gold)),
                        ]),
                ),
              ),
              if (onSearch != null)
                IconButton(
                  key: const ValueKey('gold-search'),
                  tooltip: context.tr('search'),
                  icon: const Icon(Icons.search_rounded, color: GoldDark.ink, size: 26),
                  onPressed: onSearch,
                ),
              if (favoritesSpot == null)
                GoldFavButton(controller: favorites, onTap: onFavorites)
              else
                AvaGuideSpot(
                    id: favoritesSpot!, radius: 24, child: GoldFavButton(controller: favorites, onTap: onFavorites)),
              if (trailing != null) trailing!,
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
  }
}

/// Тепа қатордаги қизил «+» (сотувчи — тилла эълони формаси). 1-экран ва 2-экран (витрина, эга 2026-12-18 2-тур)
/// БИР ХИЛ кўринишда — шу виджет. Ранги бозорлардаги қизил «+» билан бир хил (`market_screen.dart`).
class GoldAddButton extends StatelessWidget {
  const GoldAddButton({super.key = const ValueKey('gold-add'), required this.onTap});

  static const red = Color(0xFFF44336);

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 2),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 44,
          height: 48,
          child: Center(
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(color: red, borderRadius: BorderRadius.circular(9)),
              child: Tooltip(
                message: context.tr('gold_add'),
                child: const Icon(Icons.add, color: Colors.white, size: 20),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// ❤ ва қизил ҳисоблагич — фақат тилла ❤ ([FavoritesController.countForMarket], D10). Босилса — «Танланган
/// дизайнлар» (4-экран). Ҳисоблагич 0 бўлса белги йўқ, юрак қолади.
class GoldFavButton extends StatefulWidget {
  const GoldFavButton({super.key, this.controller, required this.onTap});

  final FavoritesController? controller;
  final VoidCallback onTap;

  @override
  State<GoldFavButton> createState() => _GoldFavButtonState();
}

class _GoldFavButtonState extends State<GoldFavButton> {
  FavoritesController get _c => widget.controller ?? FavoritesController.instance;

  @override
  void initState() {
    super.initState();
    _c.ensureStarted();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final n = _c.countForMarket(kGoldMarketId);
        final label = '${context.tr('gold_selected_title')}: $n';
        return Semantics(
          button: true,
          label: label,
          child: InkResponse(
            key: const ValueKey('gold-fav-count'),
            radius: 24,
            onTap: widget.onTap,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  const Icon(Icons.favorite_border_rounded, color: GoldDark.ink, size: 27),
                  if (n > 0)
                    Positioned(
                      right: 4,
                      top: 5,
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 19, minHeight: 19),
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: GoldDark.badge,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: GoldDark.bg, width: 1.5),
                        ),
                        child: Text(
                          n > 99 ? '99+' : '$n',
                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Расм: ассет (`assets/…`, бўлим расми) ёки тармоқ (диск кеши — бир расм ҳар экранда қайта юкланмайди).
/// [placeholderUrl] (320 px нусха) — катта расм юклангунча кўрсатилади. Декод кенглиги — кўринадиган кенглик ×
/// DPR ([cardDecodeWidth], [maxDecode] гача).
class GoldNetImage extends StatelessWidget {
  const GoldNetImage({
    super.key,
    required this.url,
    this.placeholderUrl = '',
    this.fit = BoxFit.cover,
    this.maxDecode = 900,
  });

  final String url;
  final String placeholderUrl;
  final BoxFit fit;
  final int maxDecode;

  static Widget _box() => const ColoredBox(
        color: GoldDark.surface2,
        child: Center(child: Icon(Icons.diamond_outlined, color: GoldDark.goldDeep, size: 28)),
      );

  @override
  Widget build(BuildContext context) {
    final u = url.trim();
    if (u.startsWith('assets/')) {
      return Image.asset(u, fit: fit, width: double.infinity, height: double.infinity, errorBuilder: (_, __, ___) => _box());
    }
    if (!isHttpImageUrl(u)) return _box();
    return LayoutBuilder(builder: (context, c) {
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
      final w = cardDecodeWidth(c.maxWidth, dpr, max: maxDecode);
      final thumb = placeholderUrl.trim();
      return CachedNetworkImage(
        imageUrl: u,
        fit: fit,
        width: double.infinity,
        height: double.infinity,
        memCacheWidth: w,
        fadeInDuration: const Duration(milliseconds: 150),
        placeholder: (_, __) => thumb.isNotEmpty && thumb != u && isHttpImageUrl(thumb)
            ? CachedNetworkImage(
                imageUrl: thumb,
                fit: fit,
                width: double.infinity,
                height: double.infinity,
                memCacheWidth: w < 320 ? w : 320,
                fadeInDuration: Duration.zero,
                placeholder: (_, __) => _box(),
                errorWidget: (_, __, ___) => _box(),
              )
            : _box(),
        errorWidget: (_, __, ___) => _box(),
      );
    });
  }
}

/// Саҳифа нуқталари (энг кўпи [maxDots] та; кўп бўлса жорий атрофидаги ойна).
class GoldDots extends StatelessWidget {
  const GoldDots({super.key, required this.count, required this.index, this.maxDots = 5});

  final int count;
  final int index;
  final int maxDots;

  @override
  Widget build(BuildContext context) {
    if (count <= 1) return const SizedBox(height: 8);
    final n = count < maxDots ? count : maxDots;
    var start = index - n ~/ 2;
    if (start < 0) start = 0;
    if (start + n > count) start = count - n;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = start; i < start + n; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: i == index ? 20 : 8,
            height: 8,
            decoration: BoxDecoration(
              color: i == index ? GoldDark.gold : GoldDark.muted.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
      ],
    );
  }
}

/// Доира ичидаги ўқ (→) тугмаси (2-экран).
class GoldArrowButton extends StatelessWidget {
  const GoldArrowButton({super.key, required this.onTap, required this.tooltip, this.size = 48});

  final VoidCallback onTap;
  final String tooltip;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        radius: size / 2 + 4,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: GoldDark.ink, width: 1.8),
          ),
          child: Icon(Icons.arrow_forward_rounded, color: GoldDark.ink, size: size * 0.5),
        ),
      ),
    );
  }
}

/// Олтин тугма (асосий) ёки оч крем тугма (иккинчи даражали) — 4/5-экранлар.
class GoldPillButton extends StatelessWidget {
  const GoldPillButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    this.primary = true,
    this.height = 52,
    this.fontSize = 14,
  });

  final String label;

  /// `null` — белгисиз (тор карточкада матн учун жой).
  final IconData? icon;
  final double fontSize;
  final VoidCallback? onTap;
  final bool primary;
  final double height;

  @override
  Widget build(BuildContext context) {
    const fg = GoldDark.goldInk;
    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: Material(
        color: Colors.transparent,
        child: Ink(
          height: height,
          decoration: BoxDecoration(
            gradient: primary ? GoldDark.goldGradient : null,
            color: primary ? null : const Color(0xFFF6EBCF),
            borderRadius: BorderRadius.circular(height / 2),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(height / 2),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    Icon(icon, color: fg, size: 22),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: fontSize, height: 1.15),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Катта расм устидаги ❤ доираси (2/3-экран, тасдиқланган расм: бўш — оқ ҳалқа, танланган — қизил доира). Мантиқ —
/// мавжуд ❤ ([toggleFavoriteWithFeedback]: меҳмонга кириш таклифи, оптимистик, хатода қайтади, икки марта
/// қўшилмайди — калит `tv_shop_items_<id>`).
class GoldHeart extends StatefulWidget {
  const GoldHeart({super.key, required this.favorite, this.controller, this.size = 52, this.onAdded});

  final FavoriteRef favorite;
  final FavoritesController? controller;
  final double size;

  /// ❤ қўйилди (аввал йўқ эди, энди бор) — йўриқнома маслаҳати учун (эга 2026-12-20, G2).
  final VoidCallback? onAdded;

  @override
  State<GoldHeart> createState() => _GoldHeartState();
}

class _GoldHeartState extends State<GoldHeart> {
  FavoritesController get _c => widget.controller ?? FavoritesController.instance;

  @override
  void initState() {
    super.initState();
    _c.ensureStarted();
  }

  @override
  Widget build(BuildContext context) {
    final key = widget.favorite.key;
    final s = widget.size;
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final on = _c.isFavorite(key);
        return Semantics(
          button: true,
          toggled: on,
          label: context.tr(on ? 'fav_remove' : 'fav_add'),
          child: InkResponse(
            key: ValueKey('gold-heart-$key'),
            radius: s / 2 + 4,
            onTap: () async {
              final was = _c.isFavorite(key);
              await toggleFavoriteWithFeedback(context, widget.favorite, controller: _c);
              if (!was && _c.isFavorite(key) && mounted) widget.onAdded?.call();
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: s,
              height: s,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: on ? GoldDark.badge : const Color(0x55000000),
                border: Border.all(color: on ? const Color(0xFFFF8A80) : GoldDark.ink, width: 2),
              ),
              child: Icon(
                on ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: Colors.white,
                size: s * 0.5,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Тор жойдаги ном (1-экран бўлим карточкаси, тасдиқланган расмдаги каби «Бўйин / занжирлари»): сўз ўртасидан
/// бўлинмайди — ном энг кўпи 2 қаторга сўз бўйича тенг бўлинади ([goldSplitTwoLines]) ва блок жойга сиғгунча
/// бир хил кичраяди (чизилган шрифт бўйича — веб шрифт алмашса ҳам тўғри).
class GoldFitWordsText extends StatelessWidget {
  const GoldFitWordsText(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final lines = goldSplitTwoLines(text);
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final l in lines) Text(l, maxLines: 1, softWrap: false, style: style)],
      ),
    );
  }
}

/// Номни сўзлар бўйича энг кўпи 2 қаторга бўлади (узунроқ қатор энг қисқа бўладиган жойдан). Бир сўз — 1 қатор.
List<String> goldSplitTwoLines(String text) {
  final words = text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.length <= 1) return [text.trim()];
  var best = 1;
  var bestLen = 1 << 30;
  for (var i = 1; i < words.length; i++) {
    final a = words.sublist(0, i).join(' ').length;
    final b = words.sublist(i).join(' ').length;
    final m = a > b ? a : b;
    if (m < bestLen) {
      bestLen = m;
      best = i;
    }
  }
  return [words.sublist(0, best).join(' '), words.sublist(best).join(' ')];
}

/// Кичик изоҳ қатори (сотувчи киритган маълумот, ҳолат).
class GoldStatusNote extends StatelessWidget {
  const GoldStatusNote({super.key, required this.text, this.icon = Icons.info_outline_rounded});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: GoldDark.muted),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text, style: const TextStyle(color: GoldDark.muted, fontSize: 12.5, height: 1.3)),
        ),
      ],
    );
  }
}
