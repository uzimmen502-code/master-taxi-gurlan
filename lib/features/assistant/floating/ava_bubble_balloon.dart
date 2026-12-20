import 'package:flutter/material.dart';

import '../../../core/theme/ava_tokens.dart';

/// Пуфакча гапи (эга 2026-12-14, пуфакча v2, 3-банд): тўқ (#1F2328) юмалоқ карточка роботнинг ИЧКИ томонида,
/// энг кўпи [kAvaBalloonMaxWidth], 1–2 қатор матн ва ихтиёрий амал ёзуви («Кўриш →»). Фақат шу карточка босилади
/// ([onTap]); ташқарисига тегиш пуфакчага таъсир қилмайди. Кўриниш/йўқолиш (6 с, хиралашиш) — пуфакча қатламида.
/// Эни: эга «≈220»; 232 — «Пиёз бугун 12% арзонлашди — 3 200 сўм/кг» нархи билан 2 қаторга сиғсин (расм текшируви).
const kAvaBalloonMaxWidth = 232.0;
const kAvaBalloonColor = Color(0xFF1F2328);

/// Гап ичидаги тугма (совуқ очилиш саломи: [Кўриш] / [Бошқа ёрдам], батч 153 7-банд).
@immutable
class AvaBalloonButton {
  const AvaBalloonButton({required this.key, required this.label, required this.onTap, this.primary = false});

  final Key key;
  final String label;
  final VoidCallback onTap;

  /// Асосий амал — бренд рангида тўлдирилган; иккинчи даражали — оқ контур.
  final bool primary;
}

class AvaBubbleBalloon extends StatelessWidget {
  const AvaBubbleBalloon({
    super.key,
    required this.text,
    this.action,
    this.body,
    this.buttons = const [],
    required this.onTap,
    required this.tailOnRight,
    this.tailAtBottom = false,
    this.maxWidth = kAvaBalloonMaxWidth,
    this.maxLines = 2,
  });

  /// Сарлавҳа остидаги оддий матн (саволли салом); `null` — йўқ. [action] дан фарқи — урғусиз, қатор чекловисиз
  /// (катта шрифтда кесилмайди).
  final String? body;

  /// Пастдаги тугмалар (бўш — йўқ). Катта шрифтда сиғмаса — кейинги қаторга ўтади ([Wrap]).
  final List<AvaBalloonButton> buttons;

  /// Гап роботнинг пастки қисмига тенглаштирилган (робот экран пастида — баланд гап юқорига ўсади): дум пастда.
  final bool tailAtBottom;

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
          // Саволли саломда сарлавҳа урғули (иерархия: сарлавҳа → матн → тугмалар).
          style: TextStyle(
            color: Colors.white,
            fontSize: body != null ? 14 : 13,
            fontWeight: body != null ? FontWeight.w700 : FontWeight.w600,
            height: 1.3,
          ),
        ),
        if (body != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              body!,
              key: const ValueKey('ava_bubble_balloon_body'),
              style: const TextStyle(color: Color(0xDEFFFFFF), fontSize: 13, fontWeight: FontWeight.w500, height: 1.35),
            ),
          ),
        if (buttons.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Wrap(spacing: 8, runSpacing: 6, children: [for (final b in buttons) _button(b)]),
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

  /// Тугма: босиш майдони камида 40 px баланд (матн катталашса ўсади), ичи — гап рангига мос.
  Widget _button(AvaBalloonButton b) => Semantics(
        button: true,
        label: b.label,
        excludeSemantics: true,
        child: GestureDetector(
          key: b.key,
          behavior: HitTestBehavior.opaque,
          onTap: b.onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: b.primary ? AvaLight.brand : Colors.transparent,
                borderRadius: BorderRadius.circular(20),
                border: b.primary ? null : Border.all(color: const Color(0x8CFFFFFF)),
              ),
              child: Text(
                b.label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: b.primary ? kAvaBalloonColor : Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  height: 1.25,
                ),
              ),
            ),
          ),
        ),
      );

  Widget _content(Widget card, Widget tail) {
    final tailPad = tailAtBottom ? const EdgeInsets.only(bottom: 18) : const EdgeInsets.only(top: 18);
    return Semantics(
      button: buttons.isEmpty,
      label: text,
      child: GestureDetector(
        key: const ValueKey('ava_bubble_balloon'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: tailAtBottom ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (!tailOnRight) Padding(padding: tailPad, child: tail),
            Flexible(child: card),
            if (tailOnRight) Padding(padding: tailPad, child: tail),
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
