import 'package:flutter/material.dart';

import '../../../core/theme/ava_tokens.dart';

/// Робот балони (эга 2026-12-23, макет `preview/ava_hello_balloon.html`; аввал — тўқ #1F2328, 232 px): оқ илиқ
/// карточка, тўқ сариқ ҳошия, роботга қараган дум, энг кўпи [kAvaBalloonMaxWidth] (робот ёнидаги жойга сиғдирилади).
/// Бир хил кўриниш — совуқ очилиш саломи, хабарлар ва бўлим йўриқномалари. Фақат шу карточка босилади ([onTap]);
/// ташқарисига тегиш пуфакчага таъсир қилмайди. Кўриниш/йўқолиш (хиралашиш) — пуфакча қатламида.
const kAvaBalloonMaxWidth = 262.0;
const _kBorder = Color(0xFFFFC56B);
const _kInk = Color(0xFF2C2C2A);
const _kText = Color(0xFF5F5E5A);
const _kAccent = Color(0xFF854F0B);
const _kOnBrand = Color(0xFF412402);
const _kClose = Color(0xFFB4B2A9);

/// Гап ичидаги тугма (салом: [Кўриш] / [Кейин]; йўриқнома тугмалари).
@immutable
class AvaBalloonButton {
  const AvaBalloonButton({required this.key, required this.label, required this.onTap, this.primary = false});

  final Key key;
  final String label;
  final VoidCallback onTap;

  /// Асосий амал — тўқ сариқ тўлдирилган; иккинчи даражали — енгил матн тугма (эга 2026-12-23).
  final bool primary;
}

class AvaBubbleBalloon extends StatelessWidget {
  const AvaBubbleBalloon({
    super.key,
    required this.text,
    this.action,
    this.body,
    this.bodyEmphasis,
    this.buttons = const [],
    required this.onTap,
    required this.tailOnRight,
    this.tailAtBottom = false,
    this.maxWidth = kAvaBalloonMaxWidth,
    this.maxLines = 2,
    this.maxHeight,
    this.onClose,
    this.closeLabel = '',
    this.footer,
  });

  /// Матн остидаги қўшимча қатор (кунинг биринчи саломида — 5 та робот амали белгиси; эга 2026-12-23); `null` — йўқ.
  final Widget? footer;

  /// Йўриқнома балони (эга 2026-12-20, G1): узун матн — карточка шу баландликдан ошмайди, мазмуни ичида айланади
  /// (катта шрифтда ҳам тошмайди); `null` — чекловсиз.
  final double? maxHeight;

  /// [×] — балонни ёпиш (бурчакда; сарлавҳа унинг остига кирмайди); `null` — йўқ. [closeLabel] — экран ўқувчиси учун.
  final VoidCallback? onClose;
  final String closeLabel;

  /// Сарлавҳа остидаги оддий матн; `null` — йўқ. [action] дан фарқи — урғусиз, қатор чекловисиз (катта шрифтда
  /// кесилмайди).
  final String? body;

  /// [body] ичида урғули қисм (масалан, янгиликлар сони — қалин, тўқ сариқ; эга 2026-12-23); `null`/топилмаса — йўқ.
  final String? bodyEmphasis;

  /// Пастдаги тугмалар (бўш — йўқ). Одатда бир қатор; катта шрифтда сиғмаса — кейинги қаторга ([Wrap]).
  final List<AvaBalloonButton> buttons;

  /// Гап роботнинг пастки қисмига тенглаштирилган (робот экран пастида — баланд гап юқорига ўсади): дум пастда.
  final bool tailAtBottom;

  final String text;

  /// Сарлавҳа қаторлари (сукут 2; салом — 3: «Хайрли тун, {исм}! Уйқунгиз келмаяптими? 🙂»).
  final int maxLines;

  /// Амал ёзуви (масалан «Кўриш →»); `null` — йўқ.
  final String? action;
  final VoidCallback onTap;

  /// Робот ўнгда — дум карточканинг ўнг томонида, роботга қараб.
  final bool tailOnRight;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    // Битта қатор/хабар (тугмасиз, 2-қаторсиз) — ихчам карточка.
    final compact = body == null && buttons.isEmpty && footer == null;
    final title = Text(
      text,
      key: const ValueKey('ava_bubble_balloon_text'),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: _kInk,
        fontSize: compact ? 14.5 : 15.5,
        fontWeight: compact ? FontWeight.w700 : FontWeight.w800,
        height: 1.3,
      ),
    );
    final column = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      // [×] бурчакда: фақат сарлавҳа унинг остига кирмайди; 2-қатор ва тугмалар — карточканинг тўлиқ энида.
      Padding(padding: EdgeInsets.only(right: onClose != null ? 24 : 0), child: title),
      if (body != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text.rich(
            _bodySpan(body!),
            key: const ValueKey('ava_bubble_balloon_body'),
            style: const TextStyle(color: _kText, fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.4),
          ),
        ),
      if (footer != null) Padding(padding: const EdgeInsets.only(top: 8), child: footer),
      if (buttons.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 11),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [for (final b in buttons) _button(b)],
          ),
        ),
      if (action != null)
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(
            action!,
            key: const ValueKey('ava_bubble_balloon_action'),
            style: const TextStyle(color: _kAccent, fontSize: 13, fontWeight: FontWeight.w800),
          ),
        ),
    ]);
    final padded = Padding(
      padding: compact ? const EdgeInsets.fromLTRB(14, 9, 14, 9) : const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: column,
    );
    final Widget scrolled = maxHeight == null
        ? padded
        // Ички айлантириш пуфакчага «экран айлантирилди» бўлиб етмасин (робот мўраламасин).
        : NotificationListener<ScrollNotification>(
            onNotification: (_) => true,
            child: SingleChildScrollView(key: const ValueKey('ava_bubble_balloon_scroll'), child: padded),
          );
    final close = onClose;
    final card = Container(
      constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight ?? double.infinity),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _kBorder, width: 1.5),
        boxShadow: const [BoxShadow(color: Color(0x24784600), blurRadius: 18, offset: Offset(0, 6))],
      ),
      child: close == null
          ? scrolled
          : Stack(children: [
              scrolled,
              // [×] айлантирилганда ҳам жойида (бурчакда).
              Positioned(top: 0, right: 0, child: _closeButton(close)),
            ]),
    );
    // Дум карточка ҳошиясининг устига 1,5 px киради (ҳошия чизиғи дум остида кўринмайди).
    const tailW = 8.5;
    final tail = CustomPaint(size: const Size(tailW, 16), painter: _TailPainter(pointsRight: tailOnRight));
    final tailOff = compact ? 12.0 : 18.0;
    // Пуфакча қатлами навигатордан ТАШҚАРИДА (Material йўқ): матн мавзу шрифти билан, debug тагчизиқсиз.
    return Material(
      type: MaterialType.transparency,
      child: Semantics(
        button: buttons.isEmpty && footer == null,
        label: text,
        child: GestureDetector(
          key: const ValueKey('ava_bubble_balloon'),
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Stack(clipBehavior: Clip.none, children: [
            Padding(
              padding: EdgeInsets.only(left: tailOnRight ? 0 : tailW - 1.5, right: tailOnRight ? tailW - 1.5 : 0),
              child: card,
            ),
            Positioned(
              left: tailOnRight ? null : 0,
              right: tailOnRight ? 0 : null,
              top: tailAtBottom ? null : tailOff,
              bottom: tailAtBottom ? tailOff : null,
              child: tail,
            ),
          ]),
        ),
      ),
    );
  }

  /// [×]: кичик белги, босиш майдони 40 × 40 (карточка ичида).
  Widget _closeButton(VoidCallback onClose) => Semantics(
        button: true,
        label: closeLabel,
        excludeSemantics: true,
        child: GestureDetector(
          key: const ValueKey('ava_bubble_balloon_close'),
          behavior: HitTestBehavior.opaque,
          onTap: onClose,
          child: const SizedBox(
            width: 40,
            height: 40,
            child: Center(child: Icon(Icons.close_rounded, size: 18, color: _kClose)),
          ),
        ),
      );

  /// 2-қатор: [bodyEmphasis] биринчи учраган жойи қалин, тўқ сариқ.
  InlineSpan _bodySpan(String s) {
    final e = bodyEmphasis ?? '';
    final i = e.isEmpty ? -1 : s.indexOf(e);
    if (i < 0) return TextSpan(text: s);
    return TextSpan(children: [
      TextSpan(text: s.substring(0, i)),
      TextSpan(text: e, style: const TextStyle(color: _kAccent, fontWeight: FontWeight.w800)),
      TextSpan(text: s.substring(i + e.length)),
    ]);
  }

  /// Тугма: босиш майдони камида 40 px баланд (матн катталашса ўсади). Асосий — тўлдирилган тўқ сариқ; иккинчи
  /// даражали — енгил матн тугма.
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
              padding: b.primary
                  ? const EdgeInsets.symmetric(horizontal: 16, vertical: 9)
                  : const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
              decoration:
                  b.primary ? BoxDecoration(color: AvaLight.brand, borderRadius: BorderRadius.circular(12)) : null,
              child: Text(
                b.label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: b.primary ? _kOnBrand : _kAccent,
                  fontSize: b.primary ? 14 : 13.5,
                  fontWeight: b.primary ? FontWeight.w800 : FontWeight.w700,
                  height: 1.25,
                ),
              ),
            ),
          ),
        ),
      );
}

/// Дум: оқ учбурчак, икки қия томони ҳошия рангида (асоси карточка ичида).
class _TailPainter extends CustomPainter {
  const _TailPainter({required this.pointsRight});

  final bool pointsRight;

  @override
  void paint(Canvas canvas, Size size) {
    final x0 = pointsRight ? 0.0 : size.width;
    final x1 = pointsRight ? size.width : 0.0;
    final edge = Path()
      ..moveTo(x0, 0)
      ..lineTo(x1, size.height / 2)
      ..lineTo(x0, size.height);
    canvas.drawPath(Path.from(edge)..close(), Paint()..color = Colors.white);
    canvas.drawPath(
      edge,
      Paint()
        ..color = _kBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_TailPainter old) => old.pointsRight != pointsRight;
}
