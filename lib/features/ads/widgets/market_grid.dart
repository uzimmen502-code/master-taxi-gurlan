import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

/// Бозор катакчаларининг ЯГОНА ўлчам қоидаси (Аҳоли бозори, Улгуржи бозор,
/// Хитой бозори).
///
/// Аввал катак баландлиги кенгликка пропорционал (`childAspectRatio`), матн
/// блоки эса dp да доимий эди — экран кенгайган сайин катак остида бўш жой
/// ўсарди (393 dp да 12–32 dp). Энди баландлик = расм (кенглик / 1.2) + матн
/// блокининг ҳақиқий баландлиги, шунинг учун бўш жой экран кенглигига
/// боғлиқ эмас.
class MarketGridMetrics {
  MarketGridMetrics._();

  /// Расм нисбати (кенглик / баландлик).
  static const double imageAspect = 1.2;

  /// Матн блокининг ички чети.
  static const double textPad = 8;

  /// Шрифт масштаби чегараси: катта тизим шрифтида ёзув кесилмасин, лекин
  /// катак ҳам чексиз ўсмасин.
  static const double textScaleCap = 1.3;

  static const double titleSize = 13;
  static const double priceSize = 13;
  static const double captionSize = 12;
  static const double lineHeight = 1.2;
  static const double lineGap = 2;

  /// Матн блокининг баландлиги: икки схеманинг каттаси —
  ///   • сарлавҳа (1 қатор) + нарх + изоҳ;
  ///   • сарлавҳа (2 қатор) + нарх.
  static double textBlockHeight(BuildContext context) {
    final s = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: textScaleCap);
    final title = s.scale(titleSize * lineHeight);
    final price = s.scale(priceSize * lineHeight);
    final caption = s.scale(captionSize * lineHeight);
    final threeLines = title + lineGap + price + lineGap + caption;
    final twoLineTitle = 2 * title + lineGap + price;
    final content = threeLines > twoLineTitle ? threeLines : twoLineTitle;
    // +2: шрифт қатор баландликларининг яхлитланиш захираси.
    return (content + 2 * textPad + 2).ceilToDouble();
  }

  /// Катакнинг тўлиқ баландлиги.
  static double cellExtent(BuildContext context, double cellWidth) =>
      (cellWidth / imageAspect + textBlockHeight(context)).ceilToDouble();
}

/// Катак ичидаги матн блоки: сарлавҳа, нарх, изоҳ. Баландлиги
/// [MarketGridMetrics.textBlockHeight] га тенг — `Spacer` йўқ.
class MarketCardText extends StatelessWidget {
  const MarketCardText({
    super.key,
    required this.title,
    this.titleLines = 1,
    this.price,
    this.caption,
    this.priceColor = AppColors.primaryText,
    this.oldPrice,
  });

  /// Чегирма (эга 2026-11-20): асос нарх чизилган ҳолда, жорий (чегирмали) нарх қизил ва бир оз баландда.
  final String? oldPrice;

  final String title;
  final int titleLines;
  final String? price;
  final String? caption;
  final Color priceColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MarketGridMetrics.textBlockHeight(context),
      child: Padding(
        padding: const EdgeInsets.all(MarketGridMetrics.textPad),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: MarketGridMetrics.textScaleCap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: titleLines,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: MarketGridMetrics.titleSize,
                  height: MarketGridMetrics.lineHeight,
                ),
              ),
              if (price != null && price!.isNotEmpty) ...[
                const SizedBox(height: MarketGridMetrics.lineGap),
                if (oldPrice == null || oldPrice!.isEmpty)
                  Text(
                    price!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: priceColor,
                      fontWeight: FontWeight.w700,
                      fontSize: MarketGridMetrics.priceSize,
                      height: MarketGridMetrics.lineHeight,
                    ),
                  )
                else
                  DiscountPriceLine(price: price!, oldPrice: oldPrice!),
              ],
              if (caption != null && caption!.isNotEmpty) ...[
                const SizedBox(height: MarketGridMetrics.lineGap),
                Text(
                  caption!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: MarketGridMetrics.captionSize,
                    height: MarketGridMetrics.lineHeight,
                    color: Colors.grey.shade600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Икки устунли бозор тўри: катак баландлиги [MarketGridMetrics] дан.
class MarketProductGrid extends StatelessWidget {
  const MarketProductGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.padding = const EdgeInsets.all(12),
    this.spacing = 10,
    this.footer,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final EdgeInsets padding;
  final double spacing;

  /// Тўр охиридаги (у билан бирга айланадиган) блок — масалан «Натижа кам — кенгроқ ҳудуд» таклифи. Аввал у
  /// тўрнинг тагида ҚОТИБ турар ва экраннинг пастки қисмини эгаллаб, катакларни ёпарди (Аралаш, аудит 12-07).
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final cellWidth = (box.maxWidth - padding.horizontal - spacing) / 2;
        final footer = this.footer;
        if (footer != null) {
          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: padding,
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: spacing,
                    crossAxisSpacing: spacing,
                    mainAxisExtent: MarketGridMetrics.cellExtent(context, cellWidth),
                  ),
                  delegate: SliverChildBuilderDelegate(itemBuilder, childCount: itemCount),
                ),
              ),
              SliverToBoxAdapter(child: footer),
            ],
          );
        }
        return GridView.builder(
          padding: padding,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: spacing,
            crossAxisSpacing: spacing,
            mainAxisExtent: MarketGridMetrics.cellExtent(context, cellWidth),
          ),
          itemCount: itemCount,
          itemBuilder: itemBuilder,
        );
      },
    );
  }
}

/// Чегирмали нарх қатори (эга 2026-11-20): «9 000» қизил (катта, бир оз баланд) + «10 000» чизилган (кичик, кул ранг).
/// Битта қатор — карточка баландлиги ([MarketGridMetrics]) ўзгармайди.
class DiscountPriceLine extends StatelessWidget {
  const DiscountPriceLine({super.key, required this.price, required this.oldPrice, this.fontSize = MarketGridMetrics.priceSize});

  final String price;
  final String oldPrice;
  final double fontSize;

  static const Color red = Color(0xFFE53935);

  @override
  Widget build(BuildContext context) {
    return Row(
      key: const ValueKey('discount_price_line'),
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Flexible(
          child: Text(
            price,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: red, fontWeight: FontWeight.w800, fontSize: fontSize, height: MarketGridMetrics.lineHeight),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          oldPrice,
          key: const ValueKey('discount_old_price'),
          maxLines: 1,
          style: TextStyle(
            color: Colors.grey.shade600,
            fontSize: fontSize - 3,
            height: MarketGridMetrics.lineHeight,
            decoration: TextDecoration.lineThrough,
          ),
        ),
      ],
    );
  }
}