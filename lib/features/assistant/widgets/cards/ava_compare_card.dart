import 'package:flutter/material.dart';

import '../../../../core/l10n/l10n_extension.dart';
import '../../agent/ava_ai_contract.dart';
import 'ava_card_common.dart';

/// «Солиштириш» карточкаси (L3, макет 2): «Солиштириш · N та» ёзуви, ҳар таклиф бир қатор — чапда номи ва изоҳи,
/// ўнгда сервер суммаси (бир хил энли рақам) ва остида кичик изоҳ қиймати; энг арзони (`best`) яшил фонли қатор.
/// Нишонли қатор босилади (ўнгда «›»); пастда карточка амали (масалан «Кўриш ва тасдиқлаш» — фақат тайёрлаш).
class AvaCompareCard extends AvaCardWidget {
  const AvaCompareCard({
    super.key,
    required super.card,
    required super.conversationId,
    required super.messageId,
    super.onResult,
    super.now,
  });

  @override
  State<AvaCompareCard> createState() => _AvaCompareCardState();
}

class _AvaCompareCardState extends State<AvaCompareCard> with AvaCardRunner<AvaCompareCard> {
  Widget _row(BuildContext context, AvaCardRow r) {
    final p = AvaCardPalette.of(context);
    final best = r.badge == 'best';
    final amountText = r.amount != null ? avaCardMoney(context, r.amount!) : null;
    final big = amountText ?? (r.value.isNotEmpty ? r.value : '—');
    final small = amountText != null && r.value.isNotEmpty && r.value != amountText ? r.value : '';
    final tapTarget = usableTarget(r.target) && r.action == null ? r.target : null;
    final btn = r.action != null ? rowButton(context, r) : null;
    final rowState = stateLine(context, r.id);
    final (dot, _) = p.badge(r.badge);
    Widget content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (!best && r.badge.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(top: 6, right: 6),
              child: Container(width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
            ),
          ],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r.title, style: AvaCardText.rowTitle(p)),
              if (r.subtitle.isNotEmpty) Text(r.subtitle, style: AvaCardText.small(p)),
            ]),
          ),
          const SizedBox(width: 10),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(big, textAlign: TextAlign.right, style: AvaCardText.amount(p, bold: true)),
            if (small.isNotEmpty)
              Text(small, textAlign: TextAlign.right, style: AvaCardText.small(p)),
          ]),
          if (tapTarget != null)
            Padding(
              padding: const EdgeInsets.only(left: 2, top: 1),
              child: Icon(Icons.chevron_right_rounded, size: 20, color: p.muted),
            ),
        ]),
        if (btn != null) ...[const SizedBox(height: 6), Align(alignment: Alignment.centerLeft, child: btn)],
        if (rowState != null) ...[const SizedBox(height: 4), rowState],
      ]),
    );
    if (tapTarget != null) {
      final off = locked(r.id);
      content = InkWell(
        key: ValueKey('ava_card_row_target_${card.id}_${r.id}'),
        borderRadius: BorderRadius.circular(8),
        onTap: off ? null : () => openTarget(tapTarget),
        child: content,
      );
    }
    return Container(
      decoration: best
          ? BoxDecoration(color: p.okSoft, borderRadius: BorderRadius.circular(8))
          : BoxDecoration(border: Border(top: BorderSide(color: p.border))),
      child: Material(type: MaterialType.transparency, child: content),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = AvaCardPalette.of(context);
    final rows = visibleRows;
    final buttons = cardButtons(context);
    final state = stateLine(context);
    return AvaCardFrame(
      key: ValueKey('ava_card_${card.id}'),
      eyebrow: context.trMsg('ava_card_compare', params: {'count': '${rows.length}'}),
      children: [
        if (card.title.isNotEmpty) Text(card.title, style: AvaCardText.title(p)),
        if (card.subtitle.isNotEmpty) Text(card.subtitle, style: AvaCardText.muted(p)),
        if (rows.isNotEmpty)
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final r in rows) _row(context, r),
          ]),
        for (final l in card.lines) avaCardLine(context, l),
        if (card.totalAmount != null)
          AvaCardLineRow(
            label: context.tr('ava_card_total'),
            value: avaCardMoney(context, card.totalAmount!, withCurrency: true),
            bold: true,
          ),
        if (buttons != null) buttons,
        if (state != null) state,
        if (card.note.isNotEmpty) AvaCardNote(card.note),
      ],
    );
  }
}
