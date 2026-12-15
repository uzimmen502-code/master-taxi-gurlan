import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/l10n/l10n_extension.dart';
import '../../../../core/theme/ava_tokens.dart';
import '../../../../core/utils/formatters.dart';
import '../../../home/home_directions.dart' show kHomeServiceLabelKeys;
import '../../agent/ava_agent_runtime.dart';
import '../../agent/ava_ai_contract.dart';
import '../assistant_gpt_colors.dart';

/// AI агент карточкалари (шартнома v1 §2, эга 2026-12-15; таклиф макетлари 4-бўлим) — умумий қисм: ранглар, рамка,
/// тугмалар ва тугма босилгандаги йўл.
///
/// Тамойил: AI таклиф қилади → фойдаланувчи босади → илова мавжуд экранни очади ([AvaAgentRuntime.navigator]) ёки
/// мавжуд callable/checkout'ни ўз токени билан чақиради ([AvaAgentRuntime.executor]). Карточка нархни ўзи
/// ҳисобламайди — фақат сервер берган бутун сўм ([AvaCardLine.amount], [AvaCard.totalAmount]).

/// Амал натижаси → `assistantCardResult` ([AssistantService.cardResult]). Хато фойдаланувчига кўрсатилмайди.
typedef AvaCardResultCallback = Future<void> Function(
  AvaCardRef ref,
  String result, {
  String? refId,
  String? errorCode,
});

/// Карточка ранглари — чат палитраси ([GptColors]) + AVA ягона акценти #FFA500 ва ҳолат ранглари (ёруғ/қоронғи).
@immutable
class AvaCardPalette {
  const AvaCardPalette({
    required this.surface,
    required this.border,
    required this.text,
    required this.muted,
    required this.accent,
    required this.onAccent,
    required this.accentInk,
    required this.ok,
    required this.okSoft,
    required this.warn,
    required this.warnSoft,
    required this.info,
    required this.infoSoft,
    required this.danger,
    required this.chip,
  });

  final Color surface;
  final Color border;
  final Color text;
  final Color muted;
  final Color accent;
  final Color onAccent;
  final Color accentInk;
  final Color ok;
  final Color okSoft;
  final Color warn;
  final Color warnSoft;
  final Color info;
  final Color infoSoft;
  final Color danger;
  final Color chip;

  static AvaCardPalette of(BuildContext context) {
    final c = GptColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AvaCardPalette(
      surface: dark ? c.bubble : c.bg,
      border: c.border,
      text: c.text,
      // Ёруғда чат `subtle` (#8E8EA0) кичик матнда AA бермайди — токендаги иккиламчи матн.
      muted: dark ? c.subtle : AvaLight.ink2,
      accent: dark ? AvaDark.brand : AvaLight.brand,
      onAccent: AvaLight.brandInk,
      accentInk: dark ? AvaDark.brandText : AvaLight.brandText,
      ok: dark ? AvaDark.ok : AvaLight.ok,
      okSoft: dark ? AvaDark.okSoft : AvaLight.okSoft,
      warn: dark ? AvaDark.warn : AvaLight.warn,
      warnSoft: dark ? AvaDark.warnSoft : AvaLight.warnSoft,
      // Кўк «маълумот» ранги токенларда йўқ — таклиф макетидаги қиймат.
      info: dark ? const Color(0xFF86AEFF) : const Color(0xFF2858B8),
      infoSoft: dark ? const Color(0xFF1B2944) : const Color(0xFFE6EDFB),
      danger: dark ? AvaDark.danger : AvaLight.danger,
      chip: dark ? AvaDark.chip : AvaLight.chip,
    );
  }

  /// Қатор белгиси (`best|ok|warn|info|gray`) ранги: (матн/нуқта, фон).
  (Color, Color) badge(String b) => switch (b) {
        'best' || 'ok' => (ok, okSoft),
        'warn' => (warn, warnSoft),
        'info' => (info, infoSoft),
        _ => (muted, chip),
      };
}

const _tabular = [FontFeature.tabularFigures()];

/// Карточка матн услублари (чат каби Inter; тизим шрифт ўлчами ҳисобга олинади).
abstract final class AvaCardText {
  static TextStyle eyebrow(AvaCardPalette p) =>
      GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.8, color: p.muted, height: 1.2);
  static TextStyle title(AvaCardPalette p) =>
      GoogleFonts.inter(fontSize: 15.5, fontWeight: FontWeight.w600, color: p.text, height: 1.3);
  static TextStyle body(AvaCardPalette p) => GoogleFonts.inter(fontSize: 14, color: p.text, height: 1.4);
  static TextStyle muted(AvaCardPalette p) => GoogleFonts.inter(fontSize: 13, color: p.muted, height: 1.35);
  static TextStyle small(AvaCardPalette p) => GoogleFonts.inter(fontSize: 12, color: p.muted, height: 1.3);
  static TextStyle rowTitle(AvaCardPalette p) =>
      GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600, color: p.text, height: 1.3);

  /// Сумма — бутун сўм, рақамлар бир хил энли (устунлар текис).
  static TextStyle amount(AvaCardPalette p, {bool bold = false, double size = 14}) => GoogleFonts.inter(
        fontSize: size,
        fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
        color: p.text,
        height: 1.3,
        fontFeatures: _tabular,
      );
}

/// Сумма матни: бутун сўм, мавжуд форматлагич ([formatPrice]). [withCurrency] — «сўм» билан (жами).
String avaCardMoney(BuildContext context, int amount, {bool withCurrency = false}) =>
    withCurrency ? '${formatPrice(amount)} ${context.tr('currency_sum')}' : formatPrice(amount);

/// Модул номи (карточка устидаги кичик ёзув): бош экран плиткаси ёрлиғи ([kHomeServiceLabelKeys] — ягона манба);
/// Супермаркет — ўз сарлавҳаси. Номаълум — бўш (ёзув кўрсатилмайди).
String avaCardModuleLabel(BuildContext context, String module) {
  if (module.isEmpty) return '';
  if (module == 'supermarket') return context.tr('sm_title');
  final key = kHomeServiceLabelKeys[module];
  return key == null ? '' : context.tr(key);
}

/// Нишон/амал шу иловада бажариладими: номаълум id ёки бажарувчи билмайди — тугма/қатор яширилади.
bool avaUsableTarget(AvaTarget? t) => t != null && t.isKnown && AvaAgentRuntime.navigator.canHandle(t);
bool avaUsableAction(AvaCardAction? a) => a != null && a.isKnown && AvaAgentRuntime.executor.canHandle(a);

/// Қаторда номаълум нишон ёки амал бўлса — қатор кўрсатилмайди (шартнома v1 §2); тугмасиз қатор — маълумот.
bool avaRowVisible(AvaCardRow r) =>
    (r.target == null || avaUsableTarget(r.target)) && (r.action == null || avaUsableAction(r.action));

/// Карточка кўрсатиладими. «Очиш»/«Тасдиқ» — фақат ишлайдиган тугмаси бўлса (нишон/амал номаълум — карточка
/// яширилади, шартнома v1 §2; жавоб матни ўзи тушунарли). Солиштириш/ҳолат/режа — кўринадиган қатори, сатри ёки
/// тугмаси қолса (номаълум қаторлар яширилади).
bool avaCardHasContent(AvaCard c) {
  if (avaUsableTarget(c.target) || avaUsableAction(c.action)) return true;
  if (c.type == 'open' || c.type == 'confirm') return false;
  return c.rows.any(avaRowVisible) || c.lines.isNotEmpty || c.totalAmount != null;
}

/// Барча карточка турлари учун умумий кириш.
abstract class AvaCardWidget extends StatefulWidget {
  const AvaCardWidget({
    super.key,
    required this.card,
    required this.conversationId,
    required this.messageId,
    this.onResult,
    this.now,
  });

  final AvaCard card;
  final String conversationId;
  final String messageId;
  final AvaCardResultCallback? onResult;

  /// Тест учун соат (`expiresAt` текшируви).
  final DateTime Function()? now;
}

/// Тугма босилгандаги умумий йўл: нишонни очиш, амални бажариш, натижани серверга бир марта юбориш, ҳолат.
mixin AvaCardRunner<W extends AvaCardWidget> on State<W> {
  static const _kNav = '~nav';

  /// Ишлаётган тугма: '' — карточка амали, `rowId` — қатор амали, [_kNav] — экран очилмоқда. Бу пайтда карточкадаги
  /// ҲАММА тугма ўчиқ (иккинчи босиш йўқ).
  String? _running;

  /// Шу экрандаги натижа (сервер ҳолати келгунча): '' — карточка, `rowId` — қатор.
  final Map<String, String> _local = {};
  final Map<String, AvaTarget> _followUps = {};

  AvaCard get card => widget.card;

  bool get running => _running != null;
  bool runningKey(String? rowId) => _running == (rowId ?? '');
  bool get openingTarget => _running == _kNav;

  bool get expired => card.isExpired((widget.now ?? DateTime.now)());

  bool usableTarget(AvaTarget? t) => avaUsableTarget(t);
  bool usableAction(AvaCardAction? a) => avaUsableAction(a);
  bool rowVisible(AvaCardRow r) => avaRowVisible(r);

  List<AvaCardRow> get visibleRows => [for (final r in card.rows) if (rowVisible(r)) r];

  /// `new|done|failed|cancelled`. `done` — якуний (сервер ёки шу экран); қолгани — шу экрандаги охирги натижа устун.
  String stateOf([String? rowId]) {
    final String server;
    if (rowId == null) {
      server = card.state;
    } else {
      server = card.rows.where((r) => r.id == rowId).map((r) => r.state).firstOrNull ?? 'new';
    }
    final local = _local[rowId ?? ''];
    if (server == 'done' || local == 'done') return 'done';
    return local ?? server;
  }

  /// Тугмалар ўчиқ: ишлаяпти, муддати ўтган (шартнома: `expiresAt` дан кейин), карточка ёки шу қатор бажарилган.
  bool locked([String? rowId]) =>
      running || expired || stateOf() == 'done' || (rowId != null && stateOf(rowId) == 'done');

  AvaTarget? followUpFor([String? rowId]) => _followUps[rowId ?? ''];

  Future<void> openTarget(AvaTarget t) async {
    if (running) return;
    setState(() => _running = _kNav);
    try {
      await AvaAgentRuntime.navigator.open(context, t);
    } catch (e) {
      debugPrint('[AvaCard] AVA_CARD_OPEN_FAILED target=${t.id} card=${card.id} err=${e.runtimeType}');
    } finally {
      if (mounted) setState(() => _running = null);
    }
  }

  /// Амал: бажарувчи мавжуд checkout/callable'ни очади ёки чақиради → натижа `assistantCardResult` га БИР марта
  /// (виджет ёпилган бўлса ҳам) → муваффақиятда кейинги экран ([AvaActionResult.followUp]) таклиф қилинади.
  Future<void> runAction(AvaCardAction a, {String? rowId}) async {
    if (locked(rowId)) return;
    final key = rowId ?? '';
    setState(() => _running = key);
    final ref = AvaCardRef(
      conversationId: widget.conversationId,
      messageId: widget.messageId,
      cardId: card.id,
      rowId: rowId,
    );
    AvaActionResult r;
    try {
      r = await AvaAgentRuntime.executor.run(context, ref, a);
    } catch (e) {
      debugPrint('[AvaCard] AVA_CARD_ACTION_FAILED action=${a.id} card=${card.id} err=${e.runtimeType}');
      r = const AvaActionResult(ok: false, errorCode: 'app_exception');
    }
    final result = r.ok ? 'done' : (r.cancelled ? 'cancelled' : 'failed');
    debugPrint('[AvaCard] action=${a.id} card=${card.id} row=${rowId ?? '-'} result=$result '
        'errorCode=${r.errorCode ?? '-'}');
    final sink = widget.onResult;
    if (sink != null) unawaited(sink(ref, result, refId: r.refId, errorCode: r.errorCode));
    if (!mounted) return;
    setState(() {
      _running = null;
      _local[key] = result;
      final f = r.followUp;
      if (r.ok && f != null && usableTarget(f)) _followUps[key] = f;
    });
  }

  /// Карточка даражасидаги тугмалар: амал (асосий, тўқ сариқ) + нишон («Очиш»; амал бўлса — иккинчи даражали).
  /// Иккаласи ҳам йўқ/номаълум — `null`.
  Widget? cardButtons(BuildContext context) {
    final a = usableAction(card.action) ? card.action : null;
    final t = usableTarget(card.target) ? card.target : null;
    if (a == null && t == null) return null;
    final off = locked();
    final buttons = <Widget>[
      if (a != null)
        AvaCardButton(
          key: ValueKey('ava_card_action_${card.id}'),
          label: context.tr(a.isCall ? 'ava_card_confirm' : 'ava_card_prefill'),
          primary: true,
          loading: runningKey(null),
          onTap: off ? null : () => runAction(a),
        ),
      if (t != null)
        AvaCardButton(
          key: ValueKey('ava_card_target_${card.id}'),
          label: context.tr('ava_card_open'),
          primary: a == null,
          loading: openingTarget,
          onTap: off ? null : () => openTarget(t),
        ),
    ];
    if (buttons.length == 1) return SizedBox(width: double.infinity, child: buttons.single);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(flex: 3, child: buttons[0]),
      const SizedBox(width: 8),
      Expanded(flex: 2, child: buttons[1]),
    ]);
  }

  /// Қатордаги тугма (амал ёки нишон); йўқ — `null`.
  Widget? rowButton(BuildContext context, AvaCardRow r, {bool compact = true}) {
    final a = usableAction(r.action) ? r.action : null;
    final t = usableTarget(r.target) ? r.target : null;
    if (a == null && t == null) return null;
    final off = locked(r.id);
    if (a != null) {
      return AvaCardButton(
        key: ValueKey('ava_card_row_action_${card.id}_${r.id}'),
        label: context.tr(a.isCall ? 'ava_card_confirm' : 'ava_card_prefill'),
        primary: true,
        compact: compact,
        loading: runningKey(r.id),
        onTap: off ? null : () => runAction(a, rowId: r.id),
      );
    }
    return AvaCardButton(
      key: ValueKey('ava_card_row_target_${card.id}_${r.id}'),
      label: context.tr('ava_card_open'),
      primary: false,
      compact: compact,
      loading: false,
      onTap: off ? null : () => openTarget(t!),
    );
  }

  /// Карточка ҳолати ёзуви: бажарилди (+ кейинги экран), бажарилмади, бекор қилинди, муддати ўтди. Янги — `null`.
  Widget? stateLine(BuildContext context, [String? rowId]) {
    final p = AvaCardPalette.of(context);
    final s = stateOf(rowId);
    final suffix = rowId == null ? card.id : '${card.id}_$rowId';
    final follow = followUpFor(rowId);
    final (IconData, Color, String)? spec = switch (s) {
      'done' => (Icons.check_circle_rounded, p.ok, 'ava_card_done'),
      'failed' => (Icons.error_outline_rounded, p.danger, 'ava_card_failed'),
      'cancelled' => (Icons.remove_circle_outline_rounded, p.muted, 'ava_card_cancelled'),
      _ => rowId == null && expired ? (Icons.schedule_rounded, p.muted, 'ava_card_expired') : null,
    };
    if (spec == null) return null;
    final (icon, color, key) = spec;
    return Row(
      key: ValueKey('ava_card_state_${suffix}_$s'),
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(context.tr(key),
              style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600, color: color, height: 1.3)),
        ),
        if (follow != null)
          TextButton(
            key: ValueKey('ava_card_follow_up_$suffix'),
            onPressed: running ? null : () => openTarget(follow),
            style: TextButton.styleFrom(
              foregroundColor: p.accentInk,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(context.tr('ava_card_follow_up'),
                style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600)),
          ),
      ],
    );
  }
}

/// Карточка рамкаси: оқ/қоронғи юза, ингичка чегара, 14 радиус; тепада кичик модул/тур ёзуви.
class AvaCardFrame extends StatelessWidget {
  const AvaCardFrame({super.key, required this.eyebrow, required this.children});

  final String eyebrow;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = AvaCardPalette.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (eyebrow.isNotEmpty) ...[
              Text(eyebrow.toUpperCase(), style: AvaCardText.eyebrow(p)),
              const SizedBox(height: 6),
            ],
            ..._spaced(children),
          ],
        ),
      ),
    );
  }

  static List<Widget> _spaced(List<Widget> xs) => [
        for (final (i, w) in xs.indexed) ...[if (i > 0) const SizedBox(height: 8), w],
      ];
}

/// Карточка изоҳи — кичик, иккиламчи ранг, устида ингичка чизиқ.
class AvaCardNote extends StatelessWidget {
  const AvaCardNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = AvaCardPalette.of(context);
    return Container(
      padding: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: p.border))),
      child: Text(text, style: AvaCardText.small(p)),
    );
  }
}

/// Сатр: ёрлиқ чапда, сумма/қиймат ўнгда (бир хил энли рақамлар).
class AvaCardLineRow extends StatelessWidget {
  const AvaCardLineRow({super.key, required this.label, required this.value, this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final p = AvaCardPalette.of(context);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(
        child: Text(label,
            style: bold ? AvaCardText.rowTitle(p).copyWith(fontWeight: FontWeight.w700) : AvaCardText.body(p)),
      ),
      const SizedBox(width: 12),
      Text(value,
          textAlign: TextAlign.right, style: AvaCardText.amount(p, bold: bold, size: bold ? 15 : 14)),
    ]);
  }
}

/// [AvaCardLine] → сатр (сервер суммаси бўлса — шу, бўлмаса матн қиймати).
Widget avaCardLine(BuildContext context, AvaCardLine l) => AvaCardLineRow(
      label: l.label,
      value: l.amount != null ? avaCardMoney(context, l.amount!) : l.value,
    );

/// Белги чипи (режа қадами ҳолати).
class AvaBadgeChip extends StatelessWidget {
  const AvaBadgeChip({super.key, required this.badge, required this.text});

  final String badge;
  final String text;

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = AvaCardPalette.of(context).badge(badge);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(text, style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w600, color: fg, height: 1.2)),
    );
  }
}

/// Карточка тугмаси: асосий — тўқ сариқ (#FFA500) фон, тўқ матн; иккинчи даражали — чегарали. Ишлаётганда — айланма.
class AvaCardButton extends StatelessWidget {
  const AvaCardButton({
    super.key,
    required this.label,
    required this.primary,
    required this.loading,
    required this.onTap,
    this.compact = false,
  });

  final String label;
  final bool primary;
  final bool loading;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = AvaCardPalette.of(context);
    final pad = EdgeInsets.symmetric(horizontal: compact ? 12 : 14, vertical: compact ? 6 : 10);
    final min = Size(0, compact ? 34 : 42);
    const shape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(10)));
    final child = loading
        ? SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: primary ? p.onAccent : p.text),
          )
        : Text(label,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(fontSize: compact ? 13 : 14, fontWeight: FontWeight.w600, height: 1.25));
    if (primary) {
      return FilledButton(
        onPressed: loading ? null : onTap,
        style: FilledButton.styleFrom(
          backgroundColor: p.accent,
          foregroundColor: p.onAccent,
          disabledBackgroundColor: p.accent.withValues(alpha: 0.35),
          disabledForegroundColor: p.onAccent.withValues(alpha: 0.55),
          padding: pad,
          minimumSize: min,
          shape: shape,
          elevation: 0,
        ),
        child: child,
      );
    }
    return OutlinedButton(
      onPressed: loading ? null : onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: p.text,
        disabledForegroundColor: p.muted.withValues(alpha: 0.7),
        side: BorderSide(color: p.border),
        padding: pad,
        minimumSize: min,
        shape: shape,
      ),
      child: child,
    );
  }
}
