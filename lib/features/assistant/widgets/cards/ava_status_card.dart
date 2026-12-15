import 'package:flutter/material.dart';

import '../../../../core/l10n/l10n_extension.dart';
import '../../agent/ava_ai_contract.dart';
import 'ava_card_common.dart';

/// «Ҳолат» карточкаси (L1, макет 4): «Ҳолат» ёзуви ва сарлавҳа (масалан «Фаол буюртмалар»), ҳар буюртма бир қатор —
/// чапда рангли нуқта (белгидан: яшил/сариқ/кўк/кулранг), номи қалин, остида ҳолат матни; ўнгда тўқ сариқ «Очиш»
/// ҳаволаси (мавжуд буюртма экрани). Қатор амали (масалан бекор қилиш) бўлса — қатор остида тугма.
class AvaStatusCard extends AvaCardWidget {
  const AvaStatusCard({
    super.key,
    required super.card,
    required super.conversationId,
    required super.messageId,
    super.onResult,
    super.now,
  });

  @override
  State<AvaStatusCard> createState() => _AvaStatusCardState();
}

class _AvaStatusCardState extends State<AvaStatusCard> with AvaCardRunner<AvaStatusCard> {
  Widget _row(BuildContext context, AvaCardRow r) {
    final p = AvaCardPalette.of(context);
    final (dot, _) = p.badge(r.badge);
    final t = usableTarget(r.target) ? r.target : null;
    final btn = r.action != null ? rowButton(context, r) : null;
    final rowState = stateLine(context, r.id);
    final off = locked(r.id);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: p.border))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Container(width: 9, height: 9, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r.title, style: AvaCardText.rowTitle(p)),
              if (r.subtitle.isNotEmpty) Text(r.subtitle, style: AvaCardText.small(p)),
              if (r.value.isNotEmpty || r.amount != null)
                Text(r.amount != null ? avaCardMoney(context, r.amount!, withCurrency: true) : r.value,
                    style: AvaCardText.amount(p, size: 12.5).copyWith(color: p.muted)),
            ]),
          ),
          if (t != null)
            TextButton(
              key: ValueKey('ava_card_row_target_${card.id}_${r.id}'),
              onPressed: off ? null : () => openTarget(t),
              style: TextButton.styleFrom(
                foregroundColor: p.accentInk,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 36),
              ),
              child: Text(context.tr('ava_card_open'),
                  style: AvaCardText.rowTitle(p).copyWith(color: off ? p.muted : p.accentInk)),
            ),
        ]),
        if (btn != null) ...[
          const SizedBox(height: 6),
          Padding(padding: const EdgeInsets.only(left: 19), child: Align(alignment: Alignment.centerLeft, child: btn)),
        ],
        if (rowState != null) ...[
          const SizedBox(height: 4),
          Padding(padding: const EdgeInsets.only(left: 19), child: rowState),
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = AvaCardPalette.of(context);
    final rows = visibleRows;
    final buttons = cardButtons(context);
    final state = stateLine(context);
    final module = avaCardModuleLabel(context, card.module);
    return AvaCardFrame(
      key: ValueKey('ava_card_${card.id}'),
      eyebrow: module.isNotEmpty ? module : context.tr('ava_card_status'),
      children: [
        if (card.title.isNotEmpty) Text(card.title, style: AvaCardText.title(p)),
        if (card.subtitle.isNotEmpty) Text(card.subtitle, style: AvaCardText.muted(p)),
        if (rows.isNotEmpty)
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final r in rows) _row(context, r),
          ]),
        if (buttons != null) buttons,
        if (state != null) state,
        if (card.note.isNotEmpty) AvaCardNote(card.note),
      ],
    );
  }
}
