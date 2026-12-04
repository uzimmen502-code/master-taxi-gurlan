import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show BoxHitTestResult, RenderProxyBox;

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import 'service_circle_tile.dart';

/// Бўлимнинг ҳолати.
/// Бозор маҳсулотлари — ЁНГА сурилувчи ИККИ қатор (эга қарори,
/// 2026-09-27: «махсулотлар қатори 2 га оширилсин»).
///
/// Тўлдириш УСТУН бўйича: 1-маҳсулот тепада, 2-си остида, 3-си кейинги
/// устун тепасида. Шунда энг янги моллар доим чап томонда тўпланади —
/// ёнга сурилувчи витриналарда одатий тартиб (горизонтал `GridView`
/// айнан шундай тўлдиради).
///
/// Маҳсулот [minForTwoRows] дан кам бўлса БИТТА қаторга тушади: акс
/// ҳолда 2 та мол учун 500px бўш жой эгалланиб, иккинчи қатор ярим-ёрти
/// осилиб қоларди (улгуржи ва Хитой бозорида ҳозир 0 та мол бор).
class AvaProductShelf extends StatelessWidget {
  const AvaProductShelf({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    required this.rowHeight,
    this.controller,
    this.itemWidth = 148,
    this.gap = 8,
  });

  final int itemCount;
  final Widget Function(BuildContext, int) itemBuilder;

  /// Чексиз скролл учун — бўлим охирига етганда яна маҳсулот юклайди
  /// (`_onScroll`). Узатилмаса ўша хусусият ишламай қолади.
  final ScrollController? controller;

  /// БИТТА қаторнинг баландлиги (`avaTileListHeight`).
  final double rowHeight;

  final double itemWidth;
  final double gap;

  /// Шунчадан кам бўлса иккинчи қатор очилмайди.
  static const int minForTwoRows = 5;

  @override
  Widget build(BuildContext context) {
    if (itemCount == 0) return const SizedBox.shrink();
    final twoRows = itemCount >= minForTwoRows;
    final rows = twoRows ? 2 : 1;
    return SizedBox(
      height: rowHeight * rows + (twoRows ? gap : 0),
      child: GridView.builder(
        controller: controller,
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        // Горизонтал гридда `crossAxisCount` — ҚАТОРЛАР сони,
        // `mainAxisExtent` эса карточка ЭНИ.
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: rows,
          mainAxisExtent: itemWidth,
          mainAxisSpacing: gap,
          crossAxisSpacing: gap,
        ),
        itemCount: itemCount,
        itemBuilder: itemBuilder,
      ),
    );
  }
}

/// Эълон қаторлари турадиган БОТИҚ майдон (эга қарори, 2026-09-27).
///
/// Ботиқлик ҳар бир қаторга эмас, уларнинг УМУМИЙ майдонига берилади —
/// шунинг учун қатор баландлиги (14px), шрифт (12px) ва оралиқ (1px)
/// ўзгармайди.
///
/// ─── УЧ ҚАВАТ (эга қарори, 2026-09-29 — «D» сояси + «1c» рамка) ───
///
/// • Саҳифа фони — [AvaColors.bg] (2026-10-07 дан `#FFF0D1`, аввал `#F3F5F8`).
/// • ОҚ РАМКА — устки қават, виджетнинг ўзи чизади ([AvaColors.surface]).
/// • Ички майдон — БИРИНЧИ қават. Фони [AvaColors.surface2], рамкадан
///   бир поғона тўқроқ: қават фарқи рангдан ҳам сезилади.
///
/// Рамка НИМА УЧУН кўшилди: `AvaSection` — шунчаки `Column`, унинг фони
/// йўқ, яъни бўлимлар тўғридан-тўғри саҳифа фонида турарди. Майдон
/// (`#EEF1F6`) билан саҳифа (`#F3F5F8`) фарқи каналларига 5/4/2 — деярли
/// кўринмас эди, ва чуқурликни ёлғиз соя кўтариб турарди. Оқ билан
/// фарқ 17/14/9, яъни уч баробар кучли. (Тарихий қийматлар; 2026-10-07
/// дан илиқ нейтраллар — қаранг: `AvaLight.surface2`.)
///
/// «1c» — рамкада ҳошия ҳам, соя ҳам ЙЎҚ: фақат ранг поғонаси. Энг арзон
/// чизиш ва энг тинч кўриниш (эга танлови).
///
/// Соя майдоннинг ЎЗ ЧЕГАРАСИДА кесилади ва матнга ёйилмайди. Аввалги
/// ечим тепадан пастга 20px градиент чизар эди — у чуқурлик эмас,
/// биринчи икки қатор устидаги хиралик бўлиб кўринарди (эга, 2026-09-29).
///
/// Flutter'да CSS'даги `box-shadow: inset` нинг муқобили ЙЎҚ: `BoxShadow`
/// фақат ташқарига тушади. Шунинг учун соя [_InsetShadowPainter] да
/// қўлда чизилади — майдон шакли қирқим қилиб қўйилади ва соя ўша
/// қирқим ичида қолади.
///
/// Аввал ҳар бўлим шу кўринишни ўз ичида, қўлда ясар эди (бешта бир хил
/// `Container`) — энди битта жойда. Уни олтита бўлим ишлатади.
class AvaInsetPanel extends StatelessWidget {
  const AvaInsetPanel({super.key, required this.child});

  final Widget child;

  /// Соя тасмасининг кенглиги. Силжиш ва хиралик шундан ҳисобланади,
  /// яъни чуқурликни БИТТА сон бошқаради.
  static const double band = 4;

  /// Соянинг пастга силжиши — ёруғлик тепадан тушгандек кўринсин.
  static const double _dy = band * 0.5;

  /// Хиралик радиуси — CSS'даги `blur-radius` билан бир хил маънода.
  static const double _blur = band * 1.6;

  /// Оқ рамканинг ички бўшлиғи. Бўлим шунинг ИККИ баробарига узаяди
  /// (10px да +20px, олтита бўлимда ~120px) — камайтирмоқчи бўлсангиз
  /// фақат шу сонга тегинг.
  static const double framePad = 10;

  /// Ички майдон радиуси — рамканикидан кичикроқ, шунда ичкарига
  /// жойлашган бўлиб кўринади.
  static const double _innerRadius = 10;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final innerRadius = BorderRadius.circular(_innerRadius);
    // УСТКИ ҚАВАТ — оқ рамка. Ҳошия ҳам, соя ҳам йўқ («1c»): қават
    // фарқини рангнинг ўзи кўтаради.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(AvaRadius.card),
      ),
      child: Padding(
        padding: const EdgeInsets.all(framePad),
        // Қирқим аввалги ечимда ҳам бор эди
        // (`clipBehavior: Clip.antiAlias`) — бола виджет юмалоқ
        // бурчакдан чиқиб кетмасин.
        child: ClipRRect(
          borderRadius: innerRadius,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: c.surface2,
              borderRadius: innerRadius,
            ),
            child: CustomPaint(
              // `foregroundPainter` — соя матн УСТИДАН чизилади, лекин у
              // чеккадаги тасмада қолгани учун матнга тегмайди.
              foregroundPainter: _InsetShadowPainter(
                color: c.insetShadow,
                radius: _innerRadius,
                dy: _dy,
                blur: _blur,
              ),
              child: Padding(
                // Вертикал 4 → 6: матн соя тасмасига кирмасин. Қатор
                // баландлиги ва шрифт ўзгармайди.
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Ички соя — [AvaInsetPanel] учун.
///
/// Ишлаш тартиби: майдон шакли қирқим қилиб қўйилади, сўнг унинг ичига
/// «тешикли» шакл хираланган ҳолда чизилади. Тешикнинг чети хираланганда
/// соя майдон ичига қараб тушади, қирқим эса уни чегарада тўхтатади:
/// на ташқарига чиқади, на матнга ёйилади.
class _InsetShadowPainter extends CustomPainter {
  const _InsetShadowPainter({
    required this.color,
    required this.radius,
    required this.dy,
    required this.blur,
  });

  final Color color;
  final double radius;

  /// Соянинг пастга силжиши.
  final double dy;

  /// Хиралик радиуси.
  final double blur;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    canvas.save();
    // Қирқим — соя шу чегарадан ташқарига чиқа олмайди.
    canvas.clipRRect(rrect);
    // Ташқи тўртбурчак билан майдон шакли орасидаги «ҳалқа». Ҳалқа
    // хираланганда унинг ички чети майдонга соя бўлиб тушади.
    //
    // `drawDRRect` — `Path.combine(difference)` ЭМАС (2026-10-08): веб
    // рендерери айирилган йўлни тешигисиз, бутун тўртбурчак қилиб чизарди
    // — 55% соя бутун майдонни ва матнни қоплаб, панел лой рангида
    // кўринарди (эга скриншоти). Мобил Skia'да хато йўқ эди.
    final outer = RRect.fromRectAndRadius(
      rrect.outerRect.inflate(blur * 2 + dy + 1),
      Radius.zero,
    );
    canvas.drawDRRect(
      outer,
      rrect.shift(Offset(0, dy)),
      Paint()
        ..color = color
        // `MaskFilter.blur` сигма билан ишлайди, CSS эса радиус билан:
        // сигма ≈ радиус / 2.
        ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, blur / 2),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_InsetShadowPainter old) =>
      old.color != color ||
      old.radius != radius ||
      old.dy != dy ||
      old.blur != blur;
}

/// Бўлим ичидаги қаторлар — [visibleRows] таси кўринади, қолгани ЁНГА
/// суриб кўрилади (эга қарори, 2026-09-27).
///
/// НЕГА ЁНГА, ПАСТГА ЭМАС. Аввал бу ерда вертикал `SingleChildScrollView`
/// бор эди. Бош саҳифанинг ўзи ҳам вертикал скролл — Flutter'да бир хил
/// йўналишдаги иккита скролл ичма-ич турса, бармоқ ичкаридаги рўйхат
/// устида бўлганда ҳаракатни ЎША ушлаб қолади ва рўйхат охирига етганда
/// ҳам қолган ҳаракат отасига ЎТМАЙДИ. Натижада фойдаланувчи саҳифани
/// пастга сура олмай қолар эди (эга қурилмада сезди).
///
/// Горизонтал саҳифалашда бундай тўқнашув умуман йўқ: вертикал ҳаракат
/// доим саҳифага, горизонтал ҳаракат доим шу виджетга тегишли.
///
/// Охирги саҳифада ЯНА ёнга сурилса — [onOpenModule] чақирилади, яъни
/// бўлимнинг тўлиқ экрани очилади («Барчаси →» билан бир хил жой).
class AvaRowPager extends StatefulWidget {
  const AvaRowPager({
    super.key,
    required this.rows,
    required this.rowHeight,
    this.visibleRows = 5,
    this.rowGap = 1,
    this.onOpenModule,
  });

  /// Тайёр қаторлар. Оралиқни виджетнинг ўзи қўяди — чақирувчида
  /// `SizedBox(height: 1)` керак эмас.
  final List<Widget> rows;

  /// Битта қаторнинг баландлиги ([textRow] ёки [avatarRow]).
  final double rowHeight;

  /// Битта саҳифада нечта қатор.
  final int visibleRows;

  /// Қаторлар ораси.
  final double rowGap;

  /// Охирги саҳифадан яна ёнга сурилганда — модул экрани.
  final VoidCallback? onOpenModule;

  /// Нуқта + бир сатр матн: [AvaText.feedRow] нинг қатор баландлиги
  /// тизим шрифти 100% бўлгандаги ҳолати.
  ///
  /// ТЎҒРИДАН-ТЎҒРИ ИШЛАТМАНГ — [textRowHeight] ни чақиринг.
  static const double textRow = 14;

  /// Матнли қатор баландлиги — тизим шрифти билан БИРГА ўсади.
  ///
  /// НЕГА: `AvaText.feedRow` (12px, height 14/12) 100% шрифтда айнан
  /// 14px жой эгаллайди — яъни [textRow] га тиқ-тиқ сиғади, захира йўқ.
  /// Фойдаланувчи тизим шрифтини 130% қилса қатор 18.2px бўлади ва
  /// қатъий 14px қутига сиғмай, ҳарфларнинг пастки думлари («р», «у»)
  /// КЕСИЛАДИ.
  ///
  /// Қурилмада топилди (2026-09-27, TECNO LH7n, `font_scale=1.3`).
  /// Эски виджет тестлари буни тутмаган эди: улар фақат
  /// `takeException()` ни, яъни «тошиб кетиш хатоси» ни текширарди —
  /// кесилиш эса хато чиқармайди, чунки `SizedBox` жимгина қирқади.
  /// Танишув бўлимида ҳам АЙНАН шу баландлик ишлатилади (эга қарори,
  /// 2026-09-27: «қаторлар орасидаги масофа бошқа бўлимдагидек бўлсин»).
  /// Олдин у алоҳида `avatarRow = 28` эди — бош ҳарф доираси қаторни
  /// керагидан икки баробар баланд қилиб юборарди.
  static double textRowHeight(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(textRow);

  /// Модулга ўтиш учун охирги саҳифадан кейин сурилиши керак бўлган масофа.
  static const double _openThreshold = 56;

  @override
  State<AvaRowPager> createState() => _AvaRowPagerState();
}

class _AvaRowPagerState extends State<AvaRowPager> {
  final _controller = PageController();
  int _page = 0;
  double _overscroll = 0;
  bool _opened = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<List<Widget>> get _pages {
    final out = <List<Widget>>[];
    for (var i = 0; i < widget.rows.length; i += widget.visibleRows) {
      out.add(widget.rows.sublist(
        i,
        (i + widget.visibleRows).clamp(0, widget.rows.length),
      ));
    }
    return out;
  }

  double get _height =>
      widget.visibleRows * widget.rowHeight +
      (widget.visibleRows - 1) * widget.rowGap;

  bool _onScroll(ScrollNotification n) {
    final pages = _pages.length;
    if (n is OverscrollNotification) {
      // Фақат ОХИРГИ саҳифадан ўнгга сурилганда (мусбат overscroll).
      if (_page >= pages - 1 && n.overscroll > 0) {
        _overscroll += n.overscroll;
        if (!_opened &&
            _overscroll > AvaRowPager._openThreshold &&
            widget.onOpenModule != null) {
          _opened = true;
          widget.onOpenModule!.call();
        }
      }
    } else if (n is ScrollEndNotification) {
      _overscroll = 0;
      _opened = false;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final pages = _pages;
    if (pages.isEmpty) return const SizedBox.shrink();

    // Битта саҳифагина бўлса — саҳифалаш ҳам, нуқталар ҳам ортиқча.
    if (pages.length == 1) {
      return _Page(rows: pages.first, rowHeight: widget.rowHeight, gap: widget.rowGap);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: _height,
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: PageView.builder(
              controller: _controller,
              // `PageScrollPhysics` — саҳифага ёпишиш (усиз рўйхат эркин
              // сурилиб, қаторлар ярим-ёрти кўриниб қоларди).
              // `ClampingScrollPhysics` ота сифатида — сакраш (bounce)
              // бўлмайди, лекин четга урилганда `OverscrollNotification`
              // келаверади; модулга ўтиш айнан шунга таянади.
              physics: const PageScrollPhysics(
                parent: ClampingScrollPhysics(),
              ),
              itemCount: pages.length,
              onPageChanged: (i) => setState(() => _page = i),
              itemBuilder: (_, i) => _Page(
                rows: pages[i],
                rowHeight: widget.rowHeight,
                gap: widget.rowGap,
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < pages.length; i++) ...[
              if (i > 0) const SizedBox(width: 4),
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: i == _page ? 14 : 5,
                height: 5,
                decoration: BoxDecoration(
                  color: i == _page ? c.brand : c.line,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

/// Битта саҳифа — тепадан бошлаб терилган қаторлар.
class _Page extends StatelessWidget {
  const _Page({required this.rows, required this.rowHeight, required this.gap});

  final List<Widget> rows;
  final double rowHeight;
  final double gap;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) SizedBox(height: gap),
          SizedBox(height: rowHeight, child: rows[i]),
        ],
      ],
    );
  }
}

enum AvaSectionStatus {
  /// Маълумот юкланмоқда.
  loading,

  /// Маълумот бор — [AvaSection.child] кўрсатилади.
  ready,

  /// Маълумот йўқ — бўлим ўз ўрнида қолади, битта ихчам қаторга айланади.
  empty,

  /// Юклашда хатолик — ихчам қатор + «Қайта уриниш».
  error,
}

/// Бош саҳифанинг бўлим каркаси: сарлавҳа + «Барчаси →» + 4 та ҳолат.
///
/// Тавсиф талаби: «Бўш бўлим ўз ўрнида қолади ва битта ихчам қаторга
/// айланади». Шунинг учун [AvaSectionStatus.empty] да ҳам сарлавҳа
/// кўринади — бўлим саҳифадан йўқолиб кетмайди ва рўйхат «сакрамайди».
class AvaSection extends StatelessWidget {
  const AvaSection({
    super.key,
    required this.title,
    required this.status,
    this.child,
    this.onSeeAll,
    this.onRetry,
    this.emptyLabel,
    this.skeletonRows = 3,
    this.moduleId,
  });

  final String title;
  final AvaSectionStatus status;

  /// Сарлавҳа олдидаги ихчам ранг доира учун модул (`'intercity'`,
  /// `'jobs'` …). `null` бўлса доира чизилмайди — эски чақирувлар
  /// ўзгаришсиз ишлайверади.
  ///
  /// Доира хизматлар рўйхатидагиси билан АЙНАН бир хил ранг ва расмда
  /// бўлади ([ServiceCircleBadge]), фақат кичик — шунда бўлим ва
  /// хизматлар блоки бир-бирига боғланиб туради.
  final String? moduleId;

  /// `status == ready` бўлганда кўрсатиладиган мазмун.
  final Widget? child;

  /// «Барчаси →» — бўлимнинг тўлиқ саҳифасини очади. `null` бўлса тугма йўқ.
  final VoidCallback? onSeeAll;

  /// Хатолик ҳолатида қайта уриниш.
  final VoidCallback? onRetry;

  /// Бўш ҳолат матни; берилмаса `home_section_empty`.
  final String? emptyLabel;

  /// Юкланиш ҳолатидаги «скелет» қаторлар сони.
  final int skeletonRows;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    // Эга 2026-11-29: ягона бўлим сарлавҳаси — [HomeSectionFrame] (сарлавҳа ↔ мазмун 1 px, ўнгда «Барчаси ›»
    // 14/600 brandText, босиш ≥ 48). Тизим шрифти жуда катта бўлса — фақат стрелка (сарлавҳа қирқилмасин).
    final compact = MediaQuery.textScalerOf(context).scale(11) > 15;
    final see = onSeeAll;
    final label = compact ? '' : context.tr('home_section_see_all');
    return HomeSectionFrame(
      title: _Header(title: title, moduleId: moduleId),
      link: see == null
          ? null
          : HomeSectionLink(
              label: label,
              semanticsLabel: context.tr('home_section_see_all'),
              onTap: see,
            ),
      linkLabel: label,
      body: switch (status) {
          AvaSectionStatus.ready =>
            child ?? const SizedBox.shrink(),
          AvaSectionStatus.loading => _Skeleton(rows: skeletonRows),
          AvaSectionStatus.empty => AvaNoticeRow(
              text: emptyLabel ?? context.tr('home_section_empty'),
              icon: Icons.inbox_outlined,
              color: c.ink3,
            ),
          AvaSectionStatus.error => AvaNoticeRow(
              text: context.tr('home_section_error'),
              icon: Icons.cloud_off_rounded,
              color: c.warn,
              actionLabel:
                  onRetry == null ? null : context.tr('home_section_retry'),
              onAction: onRetry,
            ),
        },
    );
  }
}

/// Бўлим сарлавҳаси қатори ↔ мазмун (эга 2026-11-29: «1 px бўлсин»).
const double kHomeSectionTitleGap = 1;

/// Бош саҳифа бўлимлари орасидаги масофа — ҲАММАСИДА бир хил (эга 2026-11-29: «12рх»; аввал аралаш 4 / 20).
const double kHomeSectionGap = 12;

/// Сарлавҳа қатори энг кам баландлиги (18/600 бир қатор = 22.5 px; 2026-10-26 «Вариант А» 24).
const double kHomeSectionHeaderBand = 24;

/// Ўнг ҳаволанинг босиш майдони баландлиги (≥ 48). Кўринадиган қатор 24 px қолади: майдон пастга —
/// мазмуннинг юқори-ўнг бурчагига (ҳавола энида) 24 px кириб туради, оралиқ 1 px бузилмайди.
const double kHomeSectionLinkTap = 48;

/// Ўнг ҳавола («Барчаси ›», «Барча хизматлар ›») — 14/600, ранги `brandText` (эга 2026-11-29: бренд тўқ сариқ
/// фақат фон/тугма; матн — brandText).
const TextStyle kHomeSectionLinkStyle = TextStyle(fontSize: 14, fontWeight: FontWeight.w600, height: 1.25);
const double _kLinkPadLeft = 8;
const double _kLinkArrowGap = 4;
const double _kLinkMinWidth = 48;

/// Ҳавола эни (ёрлиқ + стрелка) — сарлавҳа шунча жойни бўшатади.
double homeSectionLinkWidth(BuildContext context, String label) {
  var w = _kLinkPadLeft + _ThickArrow._size.width;
  if (label.isNotEmpty) {
    final tp = TextPainter(
      text: TextSpan(text: label, style: DefaultTextStyle.of(context).style.merge(kHomeSectionLinkStyle)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    w += tp.width + _kLinkArrowGap;
    tp.dispose();
  }
  return (w < _kLinkMinWidth ? _kLinkMinWidth : w).ceilToDouble();
}

/// Ягона бўлим рамкаси (эга 2026-11-29): чапда сарлавҳа, ўнгда ихтиёрий ҳавола, остида мазмун (1 px).
/// Ҳавола [Stack] устида чизилади — босиш майдони 48 px, лекин сарлавҳа қатори 24 px қолади.
class HomeSectionFrame extends StatelessWidget {
  const HomeSectionFrame({
    super.key,
    required this.title,
    required this.body,
    this.link,
    this.linkLabel = '',
    this.maxLinkFraction = 0.45,
    this.bodyAboveLink = false,
  });

  final Widget title;
  final Widget body;

  /// Эга 2026-12-04: мазмун ҳаволадан КЕЙИН чизилади — «Бозорлар» одамчалари гаплари «Барча хизматлар ›»
  /// устидан ўтади. Босиш тартиби ўзгармайди: ҳавола майдонидаги ([kHomeSectionLinkTap]) босиш ҳаволага.
  final bool bodyAboveLink;

  /// Одатда [HomeSectionLink]; ўзи босиш майдонини тўлдиради ([kHomeSectionLinkTap] баланд).
  final Widget? link;

  /// Ҳавола энини ўлчаш учун ёрлиқ (бўш — фақат стрелка).
  final String linkLabel;

  /// Ҳавола бўлим энининг шу улушидан кенг бўлмайди (узун таржима сарлавҳани сиқмасин).
  final double maxLinkFraction;

  @override
  Widget build(BuildContext context) {
    final l = link;
    return LayoutBuilder(builder: (context, box) {
      var linkW = l == null ? 0.0 : homeSectionLinkWidth(context, linkLabel);
      if (l != null && box.maxWidth.isFinite) {
        final cap = box.maxWidth * maxLinkFraction;
        if (linkW > cap) linkW = cap;
      }
      final column = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: kHomeSectionHeaderBand),
            child: Row(
              children: [
                Expanded(child: title),
                if (l != null) SizedBox(width: linkW + AvaSpace.gap),
              ],
            ),
          ),
          const SizedBox(height: kHomeSectionTitleGap),
          body,
        ],
      );
      if (l == null) return column;
      final linkSlot = Positioned(
        top: 0,
        right: 0,
        width: linkW,
        height: kHomeSectionLinkTap,
        child: l,
      );
      if (bodyAboveLink) {
        return Stack(children: [linkSlot, _LinkHitHole(width: linkW, height: kHomeSectionLinkTap, child: column)]);
      }
      return Stack(children: [column, linkSlot]);
    });
  }
}

/// Юқори-ўнг [width]×[height] тўртбурчакда болага босиш бермайди — у остидаги ҳаволага ўтади
/// ([HomeSectionFrame.bodyAboveLink]: чизиш тартиби алмашса ҳам ҳавола майдони аввалгидек).
class _LinkHitHole extends SingleChildRenderObjectWidget {
  const _LinkHitHole({required this.width, required this.height, required Widget super.child});

  final double width;
  final double height;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderLinkHitHole(width, height);

  @override
  void updateRenderObject(BuildContext context, _RenderLinkHitHole renderObject) => renderObject
    ..width = width
    ..height = height;
}

class _RenderLinkHitHole extends RenderProxyBox {
  _RenderLinkHitHole(this.width, this.height);

  double width;
  double height;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (position.dx >= size.width - width && position.dy < height) return false;
    return super.hitTest(result, position: position);
  }
}

/// Ўнг ҳавола: ёрлиқ + қалин стрелка (brandText), кўринадиган қисми юқори 24 px полосада (сарлавҳа билан
/// бир қаторда), босиш майдони ота-она берган ўлчамда (48 px).
class HomeSectionLink extends StatelessWidget {
  const HomeSectionLink({
    super.key,
    required this.label,
    required this.onTap,
    this.semanticsLabel,
    this.inkKey,
    this.labelKey,
    this.arrowKey,
  });

  final String label;
  final VoidCallback? onTap;
  final String? semanticsLabel;
  final Key? inkKey;
  final Key? labelKey;
  final Key? arrowKey;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Semantics(
      button: true,
      label: semanticsLabel ?? label,
      excludeSemantics: true,
      child: InkWell(
        key: inkKey,
        onTap: onTap,
        borderRadius: BorderRadius.circular(AvaRadius.search),
        child: Align(
          alignment: Alignment.topRight,
          child: SizedBox(
            height: kHomeSectionHeaderBand,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (label.isNotEmpty) ...[
                  Flexible(
                    child: Text(
                      label,
                      key: labelKey,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: kHomeSectionLinkStyle.copyWith(color: c.brandText),
                    ),
                  ),
                  const SizedBox(width: _kLinkArrowGap),
                ],
                KeyedSubtree(key: arrowKey, child: _ThickArrow(color: c.brandText)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Сарлавҳанинг чап қисми (ихтиёрий модул белгиси + «:» ли сарлавҳа).
class _Header extends StatelessWidget {
  const _Header({required this.title, this.moduleId});

  final String title;
  final String? moduleId;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final id = moduleId;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (id != null && hasServiceGlyph(id)) ...[
          ServiceCircleBadge(moduleId: id),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: SectionTitleText(
            title: sectionTitleWithColon(title),
            style: AvaText.homeSectionTitle.copyWith(color: c.ink),
          ),
        ),
      ],
    );
  }
}

/// Бош саҳифа бўлим сарлавҳаси ҲАММАСИДА охирида «:» (эга, 2026-10-20: «ягона услуб», «Кўчмас мулк кластери:» каби).
/// Матн калитлари плиткалар билан умумий бўлгани учун икки нуқта шу ерда қўшилади; аллақачон бўлса — такрорланмайди.
String sectionTitleWithColon(String title) {
  final t = title.trimRight();
  return t.isEmpty || t.endsWith(':') ? title : '$t:';
}

/// Бўлим сарлавҳаси: сиғмаса аввал озгина кичраяди, кўп кичрайиши керак
/// бўлса — 2 қаторга ўтади. Аввал фақат «…» билан қирқиларди: қурилмада
/// «Яқиндаги эълон…», «Яқиндаги хизма…», «Кўчмас мулк кла…» (эга, 2026-10-18).
enum SectionTitleFit { asIs, shrink, wrap }

class SectionTitleText extends StatelessWidget {
  const SectionTitleText({super.key, required this.title, required this.style});

  final String title;
  final TextStyle style;

  /// Кичрайтириш ЙЎҚ (1.0): ҳамма бўлим сарлавҳаси БИР ХИЛ шрифтда (14/600 — [AvaText.homeSectionTitle], 2026-10-26 гача 16/600; «Кўчмас мулк кластери» каби) —
  /// сиғмаса 2 қаторга ўтади (эга, 2026-10-19: «бўлим сарлавҳалари шрифтлари бир хил бўлсин»). Аввал 0.8 эди ва
  /// узун сарлавҳалар («Яқиндаги Кафе-Ресторанлар:») бошқаларидан кичик чиқарди.
  static const minScale = 1.0;

  /// Сарлавҳа ([natural] кенглик) [maxWidth] га қандай жойлашади.
  @visibleForTesting
  static SectionTitleFit fitFor(double natural, double maxWidth) {
    if (!maxWidth.isFinite || natural <= maxWidth) return SectionTitleFit.asIs;
    return maxWidth / natural >= minScale
        ? SectionTitleFit.shrink
        : SectionTitleFit.wrap;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final maxWidth = constraints.maxWidth;
      final painter = TextPainter(
        text: TextSpan(
          text: title,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final natural = painter.width;
      painter.dispose();

      switch (fitFor(natural, maxWidth)) {
        case SectionTitleFit.asIs:
          return Text(title,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
        case SectionTitleFit.shrink:
          return FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(title, maxLines: 1, softWrap: false, style: style),
          );
        case SectionTitleFit.wrap:
          return Text(title,
              maxLines: 2, overflow: TextOverflow.ellipsis, style: style);
      }
    });
  }
}

/// «Барчаси» стрелкасининг тест калити.
///
/// Аввал тестлар `Icons.arrow_forward_rounded` ни излаган эди; стрелка
/// энди чизилгани учун иконка йўқ. Калит — барқарор нишон: ичидаги
/// чизиш усули ўзгарса ҳам тест синмайди.
const Key kSeeAllArrowKey = ValueKey('ava_see_all_arrow');

/// Қалин ўнг стрелка.
///
/// `Icon(Icons.arrow_forward_rounded)` ишлатилмайди: `MaterialIcons` —
/// СТАТИК шрифт, шунинг учун `Icon(weight: …)` унга таъсир қилмайди ва
/// стрелка ингичка бўлиб қолаверарди. Бу ерда у чизилади — қалинлик
/// [stroke] билан аниқ бошқарилади.
class _ThickArrow extends StatelessWidget {
  const _ThickArrow({required this.color});

  final Color color;

  /// Чизиқ қалинлиги — стандарт иконка ~1.5 эди.
  static const double stroke = 2.4;
  static const Size _size = Size(15, 13);

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      key: kSeeAllArrowKey,
      size: _size,
      painter: _ThickArrowPainter(color: color),
    );
  }
}

class _ThickArrowPainter extends CustomPainter {
  const _ThickArrowPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = _ThickArrow.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final cy = size.height / 2;
    // Учи ўткир кўринмаслиги учун чизиқ четдан ярим қалинлик чекинади.
    final pad = _ThickArrow.stroke / 2;
    final tipX = size.width - pad;
    final headBack = tipX - size.height * 0.42;

    // Танаси.
    canvas.drawLine(Offset(pad, cy), Offset(tipX, cy), p);
    // Учи (˅ шакли ёнбошига).
    canvas.drawPath(
      Path()
        ..moveTo(headBack, pad)
        ..lineTo(tipX, cy)
        ..lineTo(headBack, size.height - pad),
      p,
    );
  }

  @override
  bool shouldRepaint(covariant _ThickArrowPainter old) => old.color != color;
}

/// Бўш / хатолик ҳолатининг ихчам қатори.
class AvaNoticeRow extends StatelessWidget {
  const AvaNoticeRow({
    super.key,
    required this.text,
    required this.icon,
    required this.color,
    this.actionLabel,
    this.onAction,
  });

  final String text;
  final IconData icon;
  final Color color;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Container(
      constraints: const BoxConstraints(minHeight: AvaTap.minSize),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(AvaRadius.card),
        border: Border.all(color: c.line),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: AvaSpace.gap),
          Expanded(
            child: Text(
              text,
              style: AvaText.caption.copyWith(color: c.ink2),
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: AvaSpace.gap),
            InkWell(
              onTap: onAction,
              borderRadius: BorderRadius.circular(AvaRadius.chip),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Text(
                  actionLabel!,
                  // Эга 2026-11-29: бренд тўқ сариқ матн эмас — brandText (AA контраст).
                  style: AvaText.caption.copyWith(color: c.brandText),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Юкланиш «скелети» — мазмун келгунча жой эгаллаб туради, шунда рўйхат
/// маълумот келганда сакрамайди.
class _Skeleton extends StatelessWidget {
  const _Skeleton({required this.rows});

  final int rows;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Column(
      children: [
        for (var i = 0; i < rows; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == rows - 1 ? 0 : 8),
            child: Container(
              height: 58,
              decoration: BoxDecoration(
                color: c.surface2,
                borderRadius: BorderRadius.circular(AvaRadius.card),
              ),
            ),
          ),
      ],
    );
  }
}
