import 'package:flutter/material.dart';

import '../../agent/ava_ai_contract.dart';
import 'ava_card_common.dart';
import 'ava_compare_card.dart';
import 'ava_confirm_card.dart';
import 'ava_open_card.dart';
import 'ava_plan_card.dart';
import 'ava_status_card.dart';

/// Ёрдамчи жавоби остидаги карточкалар (шартнома v1 §2). Номаълум тур [AvaCard.listFrom] да аллақачон ташланган;
/// бу ерда ҳам (янги сервер / эски илова) — кўрсатилмайди, йиқилмайди.
class AvaCardsView extends StatelessWidget {
  const AvaCardsView({
    super.key,
    required this.cards,
    required this.conversationId,
    required this.messageId,
    this.onResult,
    this.now,
  });

  final List<AvaCard> cards;
  final String conversationId;
  final String messageId;
  final AvaCardResultCallback? onResult;
  final DateTime Function()? now;

  Widget? _card(AvaCard c) {
    if (!avaCardHasContent(c)) return null;
    // Ҳолат (тугмадан кейин) экран қайта чизилганда сақлансин — хабар + карточка id бўйича калит.
    final key = ValueKey('ava_card_view_${messageId}_${c.id}');
    return switch (c.type) {
      'open' => AvaOpenCard(
          key: key, card: c, conversationId: conversationId, messageId: messageId, onResult: onResult, now: now),
      'compare' => AvaCompareCard(
          key: key, card: c, conversationId: conversationId, messageId: messageId, onResult: onResult, now: now),
      'confirm' => AvaConfirmCard(
          key: key, card: c, conversationId: conversationId, messageId: messageId, onResult: onResult, now: now),
      'status' => AvaStatusCard(
          key: key, card: c, conversationId: conversationId, messageId: messageId, onResult: onResult, now: now),
      'plan' => AvaPlanCard(
          key: key, card: c, conversationId: conversationId, messageId: messageId, onResult: onResult, now: now),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final widgets = [
      for (final c in cards)
        if (_card(c) case final w?) w,
    ];
    if (widgets.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, w) in widgets.indexed) ...[if (i > 0) const SizedBox(height: 10), w],
      ],
    );
  }
}
