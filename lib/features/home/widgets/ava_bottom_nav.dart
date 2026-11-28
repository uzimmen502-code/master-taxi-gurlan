import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';

// «＋» → «Менинг бизнесим» варағи ва унинг танловлари — алоҳида файлда;
// эски импортлар (`ava_bottom_nav.dart`) ўзгармасин деб қайта экспорт.
export 'ava_business_sheet.dart';

/// Пастки менюнинг таблари.
enum AvaNavTab { home, avagram, create, messages, cabinet }

/// Бош · AVAGram · Қўшиш (＋) · Хабарлар · Профиль (эга 2026-11-20: «Кабинет» → «Профиль»,
/// «＋» тагида кўринадиган ёрлиқ). Таб номи кодда `cabinet` бўлиб қолади (ички ном).
///
/// Буюртмалар — «Хабарлар» табида (фильтр «Буюртмалар»).
/// «Ҳамён» ҳам бу ерда йўқ: у коддан ўчирилмаган, фақат интерфейсда
/// яширилган (AVA AI ва EV ичидаги «тўлдириш» ишлайверади).
class AvaBottomNav extends StatelessWidget {
  const AvaBottomNav({
    super.key,
    required this.current,
    required this.onTap,
    this.messagesBadge = 0,
  });

  final AvaNavTab current;
  final void Function(AvaNavTab tab) onTap;

  /// Ўқилмаган хабарлар сони; 0 бўлса белги кўринмайди.
  final int messagesBadge;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.line)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            _NavItem(
              tab: AvaNavTab.home,
              icon: Icons.home_outlined,
              activeIcon: Icons.home_rounded,
              label: context.tr('home_nav_home'),
              current: current,
              onTap: onTap,
            ),
            _NavItem(
              tab: AvaNavTab.avagram,
              icon: Icons.play_circle_outline_rounded,
              activeIcon: Icons.play_circle_fill_rounded,
              label: context.tr('home_nav_avagram'),
              current: current,
              onTap: onTap,
            ),
            _CreateItem(onTap: () => onTap(AvaNavTab.create)),
            _NavItem(
              tab: AvaNavTab.messages,
              icon: Icons.chat_bubble_outline_rounded,
              activeIcon: Icons.chat_bubble_rounded,
              label: context.tr('home_nav_messages'),
              current: current,
              onTap: onTap,
              badge: messagesBadge,
            ),
            _NavItem(
              tab: AvaNavTab.cabinet,
              icon: Icons.person_outline_rounded,
              activeIcon: Icons.person_rounded,
              label: context.tr('home_nav_cabinet'),
              current: current,
              onTap: onTap,
            ),
          ],
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.tab,
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.current,
    required this.onTap,
    this.badge = 0,
  });

  final AvaNavTab tab;
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final AvaNavTab current;
  final void Function(AvaNavTab tab) onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final active = current == tab;
    // Фаол бўлмаган таб: `ink3` (#9E9E9E) оқда ≈2.7:1 берарди, 11 px матн
    // учун 4.5:1 керак — `ink2` (#6B6B6B) ≈5.3:1.
    final color = active ? c.brand : c.ink2;
    // Эга 2026-11-29: фаол ёрлиқ МАТНИ brandText (тўқ сариқ #FFA500 оқда ≈1.97:1 — AA эмас); белги бренд рангида қолади.
    final labelColor = active ? c.brandText : c.ink2;
    // Экран ўқувчи белгидаги сонни ёрлиқ билан бирга ўқийди («Хабарлар,
    // 3 та ўқилмаган»), яланғоч рақамни эмас.
    final semanticLabel = badge > 0
        ? '$label, ${context.tr('home_nav_unread').replaceAll('{n}', badge > 99 ? '99+' : '$badge')}'
        : label;

    return Expanded(
      child: Semantics(
        button: true,
        selected: active,
        label: semanticLabel,
        // Кўринадиган ёрлиқ ва рақам иккинчи марта ўқилмасин.
        excludeSemantics: true,
        child: InkWell(
          onTap: () => onTap(tab),
          child: ConstrainedBox(
            // Тизим шрифти катта бўлганда панел ўсади, лекин ёрлиқ
            // қирқилмайди ва «BOTTOM OVERFLOWED» чиқмайди.
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _IconWithBadge(
                    icon: active ? activeIcon : icon,
                    color: color,
                    badge: badge,
                    badgeColor: c.danger,
                    // Қизил (#C0332E) устида тўқ `brandInk` ≈3.2:1 эди, 9 px
                    // матн учун кам; `surface` (оқ) ≈5.6:1.
                    badgeInk: c.surface,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: AvaText.navLabel.copyWith(color: labelColor),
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

class _IconWithBadge extends StatelessWidget {
  const _IconWithBadge({
    required this.icon,
    required this.color,
    required this.badge,
    required this.badgeColor,
    required this.badgeInk,
  });

  final IconData icon;
  final Color color;
  final int badge;
  final Color badgeColor;
  final Color badgeInk;

  @override
  Widget build(BuildContext context) {
    final iconWidget = Icon(icon, size: 22, color: color);
    if (badge <= 0) return iconWidget;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        iconWidget,
        Positioned(
          right: -6,
          top: -3,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            constraints: const BoxConstraints(minWidth: 15),
            decoration: BoxDecoration(
              color: badgeColor,
              borderRadius: BorderRadius.circular(AvaRadius.chip),
            ),
            child: Text(
              badge > 99 ? '99+' : '$badge',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 9,
                height: 1.2,
                fontWeight: FontWeight.w700,
                color: badgeInk,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// «＋» — марказдаги қўшиш тугмаси.
class _CreateItem extends StatelessWidget {
  const _CreateItem({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final label = context.tr('home_nav_create');
    return Expanded(
      child: Semantics(
        button: true,
        label: label,
        // Кўринадиган ёрлиқ иккинчи марта ўқилмасин.
        excludeSemantics: true,
        child: InkWell(
          key: const ValueKey('ava_nav_create'),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            // `heightFactor` ШАРТ: усиз `Center` бўш (loose) чегараларда
            // МАКСИМАЛ баландликни олади. `Scaffold.bottomNavigationBar`га
            // эса бутун экран баландлиги loose қилиб берилади — натижада
            // меню бутун саҳифани эгаллаб, бош саҳифани ёпиб қўйган эди
            // (2026-09-25, қурилмада: «Қўшиш» тугмаси 0..2340 px).
            child: Center(
              heightFactor: 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Ёрлиқ бошқа табларникига бир қаторда турсин: жой иконка
                    // баландлигида (22), тўқ сариқ квадрат юқорига 8 px чиқади.
                    SizedBox(
                      height: 22,
                      child: OverflowBox(
                        maxHeight: 30,
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          width: 34,
                          height: 30,
                          decoration: BoxDecoration(
                            color: c.brand,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(Icons.add_rounded, size: 22, color: c.brandInk),
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    // Эга 2026-11-20: «＋» тагида кўринадиган «Қўшиш» ёрлиғи.
                    Text(
                      label,
                      key: const ValueKey('ava_nav_create_label'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: AvaText.navLabel.copyWith(color: c.ink2),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
