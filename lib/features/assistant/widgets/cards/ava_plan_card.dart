import 'package:flutter/material.dart';

import '../../../../core/l10n/l10n_extension.dart';
import '../../agent/ava_ai_contract.dart';
import 'ava_card_common.dart';

/// «Режа» карточкаси (L3 + L4, макет 5): «Режа · N қадам» ёзуви, ҳар қадам — чапда тўқ доирада рақам, қалин номи,
/// иккиламчи изоҳ (сумма бўлса — бутун сўм), рангли ҳолат чипи (матни — сервер `value`) ва ўз тугмаси: амал бўлса
/// «Тасдиқлайман»/«Кўриш ва тасдиқлаш», нишон бўлса «Очиш». Ҳар қадам АЛОҲИДА тасдиқланади (автоматик қадам йўқ).
class AvaPlanCard extends AvaCardWidget {
  const AvaPlanCard({
    super.key,
    required super.card,
    required super.conversationId,
    required super.messageId,
    super.onResult,
    super.now,
  });

  @override
  State<AvaPlanCard> createState() => _AvaPlanCardState();
}

class _AvaPlanCardState extends State<AvaPlanCard> with AvaCardRunner<AvaPlanCard> {
  Widget _step(BuildContext context, int n, AvaCardRow r) {
    final p = AvaCardPalette.of(context);
    final btn = rowButton(context, r);
    final rowState = stateLine(context, r.id);
    final done = stateOf(r.id) == 'done';
    final sub = [
      if (r.subtitle.isNotEmpty) r.subtitle,
      if (r.amount != null) avaCardMoney(context, r.amount!, withCurrency: true),
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: p.border))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: done ? p.ok : p.text, shape: BoxShape.circle),
          child: done
              ? Icon(Icons.check_rounded, size: 14, color: p.surface)
              : Text('$n', style: AvaCardText.amount(p, bold: true, size: 11).copyWith(color: p.surface)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.title, style: AvaCardText.rowTitle(p)),
            if (sub.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(sub, style: AvaCardText.muted(p).copyWith(fontFeatures: AvaCardText.amount(p).fontFeatures)),
            ],
            if (r.value.isNotEmpty) ...[
              const SizedBox(height: 4),
              AvaBadgeChip(badge: r.badge, text: r.value),
            ],
            if (btn != null) ...[const SizedBox(height: 6), btn],
            if (rowState != null) ...[const SizedBox(height: 4), rowState],
          ]),
        ),
      ]),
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
      eyebrow: context.trMsg('ava_card_plan', params: {'count': '${rows.length}'}),
      children: [
        if (card.title.isNotEmpty) Text(card.title, style: AvaCardText.title(p)),
        if (card.subtitle.isNotEmpty) Text(card.subtitle, style: AvaCardText.muted(p)),
        if (rows.isNotEmpty)
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (i, r) in rows.indexed) _step(context, i + 1, r),
          ]),
        if (buttons != null) buttons,
        if (state != null) state,
        if (card.note.isNotEmpty) AvaCardNote(card.note),
      ],
    );
  }
}
