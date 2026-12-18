import 'package:flutter/material.dart';

import '../../core/theme/ava_tokens.dart';

/// «Тилла бозори» қора + олтинранг мавзуси (эга 2026-12-18, тасдиқланган 4 экранли расм).
///
/// ФАҚАТ шу модул экранларига ўралади ([GoldMarketTheme]) — бутун илова мавзуси ўзгармайди (мавжуд намуна:
/// `core/theme/product_detail_dark.dart`). Қайта ишлатиладиган виджетлар (❤, видео белгиси, SnackBar) тўғри
/// кўриниши учун [AvaColors] кенгайтмаси ҳам шу палитрага мосланади.
abstract final class GoldDark {
  static const bg = Color(0xFF070605);
  static const surface = Color(0xFF14100A);
  static const surface2 = Color(0xFF211A0F);
  static const line = Color(0xFF3B2F18);

  /// Асосий олтинранг (сарлавҳа, чегара, урғу).
  static const gold = Color(0xFFF2C14E);
  static const goldDeep = Color(0xFFB8862B);
  static const goldInk = Color(0xFF1A1205);
  static const ink = Color(0xFFF7F3EA);
  static const muted = Color(0xFFB9AD94);

  /// ❤ ҳисоблагич белгиси ва фаол юрак (бренд «danger» билан бир хил оила).
  static const badge = Color(0xFFE53935);

  /// Карточка чегараси ва тугмалар учун олтин градиент.
  static const goldGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFFFE6A0), Color(0xFFE2AC3F), Color(0xFFA8731C)],
  );

  /// Расм устидаги ўқиш учун пастки соя.
  static const photoShade = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x00070605), Color(0xCC070605)],
  );

  static const AvaColors ava = AvaColors(
    bg: bg,
    surface: surface,
    surface2: surface2,
    line: line,
    ink: ink,
    inkRow: ink,
    insetEdgeTop: Color(0xFF050403),
    insetEdgeBottom: line,
    insetShadow: Color(0xB8000000),
    ink2: muted,
    ink3: Color(0xFF8C826D),
    brand: gold,
    brandInk: goldInk,
    brandSoft: surface2,
    brandPressed: goldDeep,
    brandText: gold,
    appBar: bg,
    button: gold,
    buttonPressed: goldDeep,
    ok: Color(0xFF6FD3A3),
    okSoft: Color(0xFF173327),
    warn: Color(0xFFF0A868),
    warnSoft: Color(0xFF3A2A18),
    chip: surface2,
    danger: Color(0xFFFF8A80),
    dangerSoft: Color(0xFF3A1D1B),
  );

  static ThemeData theme(ThemeData base) {
    const scheme = ColorScheme.dark(
      primary: gold,
      onPrimary: goldInk,
      secondary: gold,
      onSecondary: goldInk,
      surface: surface,
      onSurface: ink,
      error: Color(0xFFFF8A80),
    );
    return base.copyWith(
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      dividerColor: line,
      appBarTheme: const AppBarTheme(
        backgroundColor: bg,
        foregroundColor: ink,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      textTheme: base.textTheme.apply(bodyColor: ink, displayColor: ink),
      iconTheme: const IconThemeData(color: ink),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: gold),
      snackBarTheme: const SnackBarThemeData(backgroundColor: surface2, contentTextStyle: TextStyle(color: ink)),
      bottomSheetTheme: const BottomSheetThemeData(backgroundColor: surface, modalBackgroundColor: surface),
      extensions: [
        for (final e in base.extensions.values)
          if (e is! AvaColors) e,
        ava,
      ],
    );
  }
}

/// [child]ни тилла мавзусига ўрайди. Тизим шрифти жуда катта бўлса матн [maxTextScale]дан ошмайди (ихчам
/// карточкалар синмасин; мавжуд намуна — `ProductDetailDark.maxTextScale`).
class GoldMarketTheme extends StatelessWidget {
  const GoldMarketTheme({super.key, required this.child});

  final Widget child;

  static const double maxTextScale = 1.15;

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
        maxScaleFactor: maxTextScale,
        child: Theme(data: GoldDark.theme(Theme.of(context)), child: child),
      );
}

/// Олтин градиентли чегараси бор юмалоқ карточка (1-, 2-, 4-экранлар).
class GoldFrame extends StatelessWidget {
  const GoldFrame({
    super.key,
    required this.child,
    this.radius = 16,
    this.border = 1.2,
    this.fill = GoldDark.surface,
    this.highlighted = false,
  });

  final Widget child;
  final double radius;
  final double border;
  final Color fill;

  /// Танланган ҳолат (солиштиришга белгиланган карточка) — қалинроқ чегара.
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final b = highlighted ? border + 1.6 : border;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: GoldDark.goldGradient,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: const [BoxShadow(color: Color(0x40E2AC3F), blurRadius: 10, spreadRadius: -2)],
      ),
      child: Padding(
        padding: EdgeInsets.all(b),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius - b),
          child: ColoredBox(color: fill, child: child),
        ),
      ),
    );
  }
}

/// Олтин ёзувли «AVA» белгиси (тасдиқланган расмдаги каби, бренд ранги).
class GoldAvaMark extends StatelessWidget {
  const GoldAvaMark({super.key, this.size = 24});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'AVA',
      child: ExcludeSemantics(
        child: ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (r) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFFFD36B), AvaLight.brand, Color(0xFFD9820A)],
          ).createShader(r),
          child: Text(
            'AVA',
            style: TextStyle(fontSize: size, fontWeight: FontWeight.w900, letterSpacing: -0.5, height: 1),
          ),
        ),
      ),
    );
  }
}
