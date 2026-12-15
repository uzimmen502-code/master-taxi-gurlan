import 'package:flutter/material.dart';

import '../../../../core/l10n/l10n_extension.dart';
import 'ava_card_common.dart';

/// «Тасдиқ» карточкаси (L3/L4, макет 3): модул номи, сарлавҳа, маҳсулот/хизмат сатрлари (ўнгда бутун сўм), чизиқ
/// остида қалин «Жами … сўм»; пастда тўқ сариқ «Тасдиқлайман» (мавжуд callable) ёки «Кўриш ва тасдиқлаш» (мавжуд
/// checkout тўлдирилиб очилади — пул ўша экранда), ёнида «Очиш». Бажарилгач — яшил «✓ Бажарилди» ва «Кўриш».
class AvaConfirmCard extends AvaCardWidget {
  const AvaConfirmCard({
    super.key,
    required super.card,
    required super.conversationId,
    required super.messageId,
    super.onResult,
    super.now,
  });

  @override
  State<AvaConfirmCard> createState() => _AvaConfirmCardState();
}

class _AvaConfirmCardState extends State<AvaConfirmCard> with AvaCardRunner<AvaConfirmCard> {
  @override
  Widget build(BuildContext context) {
    final p = AvaCardPalette.of(context);
    final buttons = cardButtons(context);
    final state = stateLine(context);
    final total = card.totalAmount;
    return AvaCardFrame(
      key: ValueKey('ava_card_${card.id}'),
      eyebrow: avaCardModuleLabel(context, card.module),
      children: [
        if (card.title.isNotEmpty) Text(card.title, style: AvaCardText.title(p)),
        if (card.subtitle.isNotEmpty) Text(card.subtitle, style: AvaCardText.muted(p)),
        if (card.lines.isNotEmpty)
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (i, l) in card.lines.indexed) ...[
              if (i > 0) const SizedBox(height: 4),
              avaCardLine(context, l),
            ],
          ]),
        if (total != null)
          Container(
            padding: const EdgeInsets.only(top: 8),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: p.border))),
            child: AvaCardLineRow(
              key: ValueKey('ava_card_total_${card.id}'),
              label: context.tr('ava_card_total'),
              value: avaCardMoney(context, total, withCurrency: true),
              bold: true,
            ),
          ),
        if (buttons != null) buttons,
        if (state != null) state,
        if (card.note.isNotEmpty) AvaCardNote(card.note),
      ],
    );
  }
}
