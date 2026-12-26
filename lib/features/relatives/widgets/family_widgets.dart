import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../data/family_view.dart';
import '../l10n/kinship_l10n.dart';

/// «Қариндошларим» экранлари учун умумий кўриниш (эга тасдиқлаган макет, 2026-12-24): оқ карточка, ингичка чегара,
/// 16 px бурчак; ранглар — илова токенлари ([AvaLight]); йўналиш белгилари — макетдаги юмшоқ ранглар.
abstract final class FamilyStyle {
  static const radius = 16.0;

  /// Йўналиш белгиси ранглари (макет: Main.dc.html) — фон / белги.
  static const sideColors = <String, (Color, Color)>{
    'close': (Color(0xFFFFE2B3), Color(0xFF7A4300)),
    'father': (Color(0xFFDCE8F7), Color(0xFF1F4E8C)),
    'mother': (Color(0xFFF3E1EC), Color(0xFF7A2E5A)),
    'spouse': (Color(0xFFE3F3EA), Color(0xFF1E5E3A)),
    'other': (Color(0xFFEFE7DA), Color(0xFF5F5A55)),
  };

  /// Вафот этган одам — кулранг доира (макет).
  static const deceased = (Color(0xFFEFEDEA), Color(0xFF5F5A55));

  static (Color, Color) colorsFor(String side) => sideColors[side] ?? sideColors['close']!;

  static IconData sideIcon(String side) => switch (side) {
        'close' => Icons.home_outlined,
        'spouse' => Icons.join_inner_rounded,
        'other' => Icons.diversity_3_outlined,
        _ => Icons.person_outline_rounded,
      };

  static BoxDecoration card() => BoxDecoration(
        color: AvaLight.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: AvaLight.line),
      );

  static const secondary = TextStyle(fontSize: 13, color: AvaLight.ink2, height: 1.3);
}

/// Доира: сурат ёки биринчи ҳарф; вафот этган — кулранг.
class FamilyAvatar extends StatelessWidget {
  const FamilyAvatar({super.key, required this.person, this.side = 'close', this.size = 44});

  final FamilyPersonInfo person;
  final String side;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = person.isDeceased ? FamilyStyle.deceased : FamilyStyle.colorsFor(side);
    final name = person.name.trim();
    final initial = name.isEmpty ? '?' : name.characters.first.toUpperCase();
    final photo = person.photoUrl.isNotEmpty && !person.isDeceased ? person.photoUrl : '';
    return ExcludeSemantics(
      child: CircleAvatar(
        radius: size / 2,
        backgroundColor: bg,
        backgroundImage: photo.isEmpty ? null : NetworkImage(photo),
        child: photo.isEmpty
            ? Text(initial, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: size * 0.42))
            : null,
      ),
    );
  }
}

/// «AVA'да» белгиси (ҳисобга уланган одам).
class FamilyAvaBadge extends StatelessWidget {
  const FamilyAvaBadge({super.key});

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('famn_ava_badge'),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: AvaLight.okSoft, borderRadius: BorderRadius.circular(10)),
        child: Text(
          context.tr('famn_ava_badge'),
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AvaLight.ok),
        ),
      );
}

/// Одам қатори (йўналиш экрани): доира, исм, «Укангиз · 38 ёш», «AVA'да».
class FamilyPersonTile extends StatelessWidget {
  const FamilyPersonTile({super.key, required this.row, this.onTap});

  final FamilyRow row;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final sub = KinshipL10n.subtitle(context, row);
    return InkWell(
      key: ValueKey('famn_person_${row.id}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              FamilyAvatar(person: row, side: row.side, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      KinshipL10n.name(context, row),
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: AvaLight.ink),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (sub.isNotEmpty) Text(sub, style: FamilyStyle.secondary, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
              if (row.claimed) ...[const SizedBox(width: 8), const FamilyAvaBadge()],
            ],
          ),
        ),
      ),
    );
  }
}

/// Ихчам бир хил чип (макет v2: 32 px баланд, 14 px матн).
class FamilyChip extends StatelessWidget {
  const FamilyChip({super.key, required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? AvaLight.brand : AvaLight.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: selected ? AvaLight.brand : const Color(0xFFD9D2C8)),
            ),
            child: Text(
              label,
              maxLines: 1,
              style: TextStyle(
                fontSize: 14,
                color: AvaLight.brandInk,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      );
}

/// Асосий тугма ([AvaLight.button] фони, тўқ матн — [AvaLight.brandInk]).
class FamilyPrimaryButton extends StatelessWidget {
  const FamilyPrimaryButton({super.key, required this.label, required this.onPressed, this.icon, this.busy = false});

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool busy;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 52,
        width: double.infinity,
        child: FilledButton(
          style: FilledButton.styleFrom(
            // Илова қоидаси (app_colors_usage_test): тугма фони — [AvaLight.button], тўқ сариқ (brand) эмас.
            backgroundColor: AvaLight.button,
            foregroundColor: AvaLight.brandInk,
            disabledBackgroundColor: AvaLight.line,
            disabledForegroundColor: AvaLight.ink2,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          onPressed: busy ? null : onPressed,
          child: busy
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4))
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 8)],
                    Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
                  ],
                ),
        ),
      );
}

/// Оддий оқ тепа қатор (макет: 56 px, оқ, пастда ингичка чизиқ).
PreferredSizeWidget familyAppBar(BuildContext context, String title, {List<Widget> actions = const [], String? subtitle}) =>
    AppBar(
      backgroundColor: AvaLight.surface,
      foregroundColor: AvaLight.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const Border(bottom: BorderSide(color: AvaLight.line)),
      title: subtitle == null
          // Эга 2026-12-26: сарлавҳа «Яқинларим — Оила шажараси» узун — тор экранда кесилмасин, сиғмаса кичраяди.
          ? FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(title, maxLines: 1, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w500)),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
                Text(subtitle, style: FamilyStyle.secondary),
              ],
            ),
      actions: actions,
    );
