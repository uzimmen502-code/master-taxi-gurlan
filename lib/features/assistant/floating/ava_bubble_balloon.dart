import 'package:flutter/material.dart';

import '../../../core/theme/ava_tokens.dart';

/// Пуфакча гапи (эга 2026-12-14, пуфакча v2, 3-банд): тўқ (#1F2328) юмалоқ карточка роботнинг ИЧКИ томонида,
/// энг кўпи [kAvaBalloonMaxWidth], 1–2 қатор матн ва ихтиёрий амал ёзуви («Кўриш →»). Фақат шу карточка босилади
/// ([onTap]); ташқарисига тегиш пуфакчага таъсир қилмайди. Кўриниш/йўқолиш (6 с, хиралашиш) — пуфакча қатламида.
/// Эни: эга «≈220»; 232 — «Пиёз бугун 12% арзонлашди — 3 200 сўм/кг» нархи билан 2 қаторга сиғсин (расм текшируви).
const kAvaBalloonMaxWidth = 232.0;
const kAvaBalloonColor = Color(0xFF1F2328);

class AvaBubbleBalloon extends StatelessWidget {
  const AvaBubbleBalloon({
    super.key,
    required this.text,
    this.action,
    required this.onTap,
    required this.tailOnRight,
    this.maxWidth = kAvaBalloonMaxWidth,
    this.maxLines = 2,
  });

  final String text;

  /// Матн қаторлари (сукут 2; совуқ очилиш саломи — 3: «Хайрли тун, {исм}! Уйқунгиз келмаяптими? 🙂»).
  final int maxLines;

  /// Амал ёзуви (масалан «Кўриш →»); `null` — йўқ.
  final String? action;
  final VoidCallback onTap;

  /// Робот ўнгда — дум (учбурчак) карточканинг ўнг томонида, роботга қараб.
  final bool tailOnRight;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final card = Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: const EdgeInsets.fromLTRB(12, 9, 11, 9),
      decoration: BoxDecoration(
        color: kAvaBalloonColor,
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [BoxShadow(color: Color(0x26000000), blurRadius: 10, offset: Offset(0, 2))],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          text,
          key: const ValueKey('ava_bubble_balloon_text'),
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600, height: 1.3),
        ),
        if (action != null)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              action!,
              key: const ValueKey('ava_bubble_balloon_action'),
              style: const TextStyle(color: AvaLight.brand, fontSize: 12.5, fontWeight: FontWeight.w800),
            ),
          ),
      ]),
    );
    final tail = CustomPaint(size: const Size(7, 14), painter: _TailPainter(pointsRight: tailOnRight));
    // Пуфакча қатлами навигатордан ТАШҚАРИДА (Material йўқ): матн мавзу шрифти билан, debug тагчизиқсиз.
    return Material(
      type: MaterialType.transparency,
      child: _content(card, tail),
    );
  }

  Widget _content(Widget card, Widget tail) {
    return Semantics(
      button: true,
      label: text,
      child: GestureDetector(
        key: const ValueKey('ava_bubble_balloon'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!tailOnRight) Padding(padding: const EdgeInsets.only(top: 18), child: tail),
            Flexible(child: card),
            if (tailOnRight) Padding(padding: const EdgeInsets.only(top: 18), child: tail),
          ],
        ),
      ),
    );
  }
}

class _TailPainter extends CustomPainter {
  const _TailPainter({required this.pointsRight});

  final bool pointsRight;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Path();
    if (pointsRight) {
      p
        ..moveTo(0, 0)
        ..lineTo(size.width, size.height / 2)
        ..lineTo(0, size.height)
        ..close();
    } else {
      p
        ..moveTo(size.width, 0)
        ..lineTo(0, size.height / 2)
        ..lineTo(size.width, size.height)
        ..close();
    }
    canvas.drawPath(p, Paint()..color = kAvaBalloonColor);
  }

  @override
  bool shouldRepaint(_TailPainter old) => old.pointsRight != pointsRight;
}
