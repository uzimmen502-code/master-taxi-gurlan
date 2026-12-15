import 'package:flutter/material.dart';

import '../../../../core/l10n/l10n_extension.dart';
import 'ava_card_common.dart';

/// «Очиш» карточкаси (L2, макет 1): модул номи, сарлавҳа (масалан «Гурлан → Тошкент»), изоҳ қатори ва битта
/// тўлиқ энли тўқ сариқ «Очиш» тугмаси — мавжуд экран параметр билан очилади, ҳеч нарса яратилмайди.
class AvaOpenCard extends AvaCardWidget {
  const AvaOpenCard({
    super.key,
    required super.card,
    required super.conversationId,
    required super.messageId,
    super.onResult,
    super.now,
  });

  @override
  State<AvaOpenCard> createState() => _AvaOpenCardState();
}

class _AvaOpenCardState extends State<AvaOpenCard> with AvaCardRunner<AvaOpenCard> {
  @override
  Widget build(BuildContext context) {
    final p = AvaCardPalette.of(context);
    final buttons = cardButtons(context);
    final state = stateLine(context);
    return AvaCardFrame(
      key: ValueKey('ava_card_${card.id}'),
      eyebrow: avaCardModuleLabel(context, card.module),
      children: [
        if (card.title.isNotEmpty) Text(card.title, style: AvaCardText.title(p)),
        if (card.subtitle.isNotEmpty) Text(card.subtitle, style: AvaCardText.muted(p)),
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
