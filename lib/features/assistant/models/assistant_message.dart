import 'package:cloud_firestore/cloud_firestore.dart';

import '../agent/ava_ai_contract.dart';

/// `users/{uid}/assistant_messages/{id}` — сервер ёзади.
class AssistantMessage {
  const AssistantMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.createdAt,
    this.webSearches = 0,
    this.pending = false,
    this.cards = const [],
  });

  final String id;

  /// `user` | `assistant`.
  final String role;
  final String text;
  final DateTime createdAt;
  final int webSearches;

  /// Ҳали серверга етиб бормаган (локал кўрсатиш учун).
  final bool pending;

  /// AI агент карточкалари (шартнома v1 §2, эга 2026-12-15). Ҳолати (`state`) — сервер `assistantCardResult`
  /// билан янгилайди. Номаълум турлар [AvaCard.listFrom] да ташланади; эски хабарларда майдон йўқ — бўш.
  final List<AvaCard> cards;

  bool get isUser => role == 'user';

  factory AssistantMessage.fromDoc(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) =>
      AssistantMessage.fromMap(doc.id, doc.data() ?? const {});

  /// Ҳужжат маълумотидан (тест ва [fromDoc] учун).
  factory AssistantMessage.fromMap(String id, Map<String, dynamic> d) {
    return AssistantMessage(
      id: id,
      role: (d['role'] ?? 'assistant') as String,
      text: (d['text'] ?? '') as String,
      createdAt: (d['createdAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
      webSearches: (d['webSearches'] as num?)?.toInt() ?? 0,
      cards: AvaCard.listFrom(d['cards']),
    );
  }

  factory AssistantMessage.localUser(String text) => AssistantMessage(
        id: 'local_${DateTime.now().microsecondsSinceEpoch}',
        role: 'user',
        text: text,
        createdAt: DateTime.now(),
        pending: true,
      );
}
