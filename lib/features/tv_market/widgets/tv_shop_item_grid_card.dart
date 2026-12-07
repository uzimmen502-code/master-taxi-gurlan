import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../models/tv_shop.dart';
import '../screens/product_clip_player_screen.dart';
import 'product_video_badge.dart';
import 'tv_shop_photo_gallery.dart';
import '../../../core/theme/app_theme.dart';
import '../../ads/widgets/market_corner_badge.dart';
import '../../ads/widgets/market_grid.dart';
import '../../favorites/domain/favorite_ref.dart';
import '../../favorites/widgets/favorite_heart.dart';
import '../../product_badges/product_badge.dart';

/// Очиқ дўкон / Аҳоли бозори — 2 устунли товар плиткаси.
class TvShopItemGridCard extends StatelessWidget {
  const TvShopItemGridCard({
    super.key,
    required this.item,
    this.highlight = false,
    this.showShopBadge = false,
    required this.onTap,
    this.cornerBadge = '',
    this.locationLabel = '',
  });

  /// Тепа ўнгда бозор белгиси (Аралашда «Мол»/«Мошина»/«Гўшт»/«Деҳқон», 8-босқич). Бўш — йўқ.
  final String cornerBadge;

  /// Пастки чапда нисбий жой (туман/вилоят). Бўш — йўқ.
  final String locationLabel;

  final TvShopItem item;
  final bool highlight;
  final bool showShopBadge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cover = item.coverPhotoUrl;
    final photos = item.displayPhotos.length;
    final priceText = item.priceLabel(context.tr);
    // Карта кўриниши Аҳоли бозоридаги бошқа карталар (AdCard,
    // PlatformMarketCard) билан бир хил: Card, соя 2, радиус 12, расм
    // `contain` (четлари қирқилмайди, эга 2026-10-19). Ажратиб турадиган
    // ягона жой — `highlight` рамкаси.
    return Card(
      clipBehavior: Clip.antiAlias,
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: highlight
            ? const BorderSide(color: AvaLight.ok, width: 1.6)
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: onTap,
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: MarketGridMetrics.imageAspect,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    cover.isEmpty
                        ? const ColoredBox(
                            color: AppColors.cardImageBg,
                            child: Icon(Icons.image_outlined, size: 36),
                          )
                        : ColoredBox(
                            color: AppColors.cardImageBg,
                            child: TvShopNetworkImage.card(
                              url: cover,
                              fit: BoxFit.contain,
                            ),
                          ),
                    if (showShopBadge)
                      Positioned(
                        left: 6,
                        top: 6,
                        child: _Pill(
                          text: context.tr('tv_shop_mine'),
                          color: AvaLight.ok,
                          // Оқ матн яшил фонда ≈5.3:1 (қора ≈3.9:1 эди).
                          fg: Colors.white,
                        ),
                      ),
                    if (cornerBadge.isNotEmpty) MarketCornerBadge(text: cornerBadge),
                    // Белги (эга 2026-11-19): тепа чап, «Меники» бўлса — унинг остида.
                    ProductBadgeOverlay(data: item.badge, top: showShopBadge ? 30 : 6),
                    if (locationLabel.isNotEmpty) MarketLocationPill(text: locationLabel),
                    FavoriteHeartOverlay(favorite: FavoriteRef.fromShopItem(item)),
                    if (photos > 1)
                      Positioned(
                        // ❤ пастки ўнгда — расм сони унинг чапида.
                        right: 40,
                        bottom: 6,
                        child: _Pill(
                          text: '$photos',
                          color: Colors.black54,
                          fg: Colors.white,
                        ),
                      ),
                    // Маҳсулот видеоси (эга 2026-12-07): ягона белги «▶ 0:10»; босилса — ФАҚАТ шу товар видеоси.
                    if (item.video != null || item.hasVideo)
                      Align(
                        alignment: Alignment.center,
                        child: ProductVideoBadge(
                          key: ValueKey('shop_item_video_${item.id}'),
                          seconds: item.video?.seconds ?? 0,
                          alignment: Alignment.center,
                          onTap: () => openShopItemClip(context, item, onDetails: onTap),
                        ),
                      ),
                  ],
                ),
              ),
              MarketCardText(
                title: item.title,
                titleLines: 2,
                price: priceText.isEmpty ? null : priceText,
                oldPrice: item.badge.strikePrice(DateTime.now()),
                // Нарх ранги бошқа карталардагидек (AdCard — primaryText).
              ),
            ],
          ),
      ),
    );
  }
}

/// Дўкон/бозор товари видеоси — битта клип режимида; «Батафсил» — карточканинг ўз очилиши ([onDetails]).
Future<void> openShopItemClip(BuildContext context, TvShopItem item, {VoidCallback? onDetails}) {
  final price = item.priceLabel(context.tr);
  return openProductClip(
    context,
    clipId: item.videoClipId,
    title: item.title,
    priceText: price,
    actionLabel: onDetails == null ? '' : context.tr('product_video_details'),
    onAction: onDetails == null
        ? null
        : (ctx) {
            Navigator.of(ctx).pop();
            onDetails();
          },
  );
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.text,
    required this.color,
    required this.fg,
  });

  final String text;
  final Color color;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: fg,
          fontSize: 11,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}
