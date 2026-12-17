import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:uuid/uuid.dart';

import '../agent/ava_ai_contract.dart';
import '../models/assistant_chat_context.dart';
import '../models/assistant_conversation.dart';
import '../models/assistant_message.dart';
import '../models/assistant_status.dart';
import '../models/price_offer.dart';

/// «AVA ёрдамчиси» — Cloud Functions wrapper (`functions/assistant_chat.js`).
///
/// Тариф/лимит мантиғи фақат серверда; бу класс сўров юборади ва
/// [AssistantStatus]ни қайтаради. Хатолар [AssistantException] сифатида
/// (`code` — сервер `HttpsError` message/details.reason).
class AssistantService {
  AssistantService({FirebaseFunctions? functions, FirebaseFirestore? db})
      : _functions = functions ?? FirebaseFunctions.instance,
        _db = db ?? FirebaseFirestore.instance;

  final FirebaseFunctions _functions;
  final FirebaseFirestore _db;
  static const _uuid = Uuid();

  DocumentReference<Map<String, dynamic>> _user(String uid) =>
      _db.collection('users').doc(uid);

  /// Суҳбатлар рўйхати (ChatGPT чап панели) — охирги янгиланган биринчи.
  Stream<List<AssistantConversation>> watchConversations(String uid) {
    return _user(uid)
        .collection('assistant_conversations')
        .orderBy('updatedAt', descending: true)
        .limit(300)
        .snapshots()
        .map((s) => s.docs.map(AssistantConversation.fromDoc).toList());
  }

  /// Битта суҳбат ҳужжати (сарлавҳа учун) — бутун рўйхат (300 та) эмас, фақат шу ҳужжат.
  Stream<AssistantConversation?> watchConversation(String uid, String conversationId) {
    return _user(uid)
        .collection('assistant_conversations')
        .doc(conversationId)
        .snapshots()
        .map((d) => d.exists ? AssistantConversation.fromDoc(d) : null);
  }

  /// Чат бети (тезлик аудити 2-тўлқин, эга 2026-12-15): эски суҳбат очилганда энг янги 50 та; «Олдинги
  /// хабарлар» ойнани шунча кенгайтиради (аввал ҳар очилишда 400 та ўқиларди).
  static const messagesPageSize = 50;

  /// Битта суҳбат хабарлари — фақат сервер ёзади (`firestore.rules`). Энг янги [limit] та, эскидан янгига.
  Stream<List<AssistantMessage>> watchMessages(
    String uid,
    String conversationId, {
    int limit = messagesPageSize,
  }) {
    return _user(uid)
        .collection('assistant_conversations')
        .doc(conversationId)
        .collection('assistant_messages')
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .snapshots()
        .map((s) => s.docs.map(AssistantMessage.fromDoc).toList().reversed.toList());
  }

  /// Хотира — аввалги суҳбатлардан сақланган фактлар. Сервер хотирани `maxMemoryFacts` (сукут 60) гача
  /// қисқартиради; [memoryLimit] — фақат ўқиш чегараси (чексиз listener бўлмасин).
  static const memoryLimit = 200;

  Stream<List<AssistantMemoryItem>> watchMemory(String uid) {
    return _user(uid)
        .collection('assistant_memory')
        .orderBy('createdAt', descending: true)
        .limit(memoryLimit)
        .snapshots()
        .map((s) => s.docs.map(AssistantMemoryItem.fromDoc).toList());
  }

  Future<AssistantStatus> getStatus() async {
    final res = await _call('assistantGetStatus', const {});
    return AssistantStatus.fromMap(res);
  }

  /// Хабар юбориш → жавоб матни + янгиланган ҳолат. [conversationId] бўш
  /// бўлса сервер янги суҳбат очади (id жавобда). [lang] — карточка матнлари тили (`uz_Cyrl|uz_Latn|ru`),
  /// [context] — қайси экрандан келди (шартнома v1 §1, эга 2026-12-15).
  Future<AssistantReply> send(
    String text, {
    String? conversationId,
    String? lang,
    AssistantChatContext? context,
  }) async {
    final res = await _call(
      'assistantChat',
      chatPayload(text, conversationId: conversationId, lang: lang, context: context),
    );
    return AssistantReply(
      reply: (res['reply'] ?? '') as String,
      messageId: (res['messageId'] ?? '') as String,
      conversationId: (res['conversationId'] ?? '') as String,
      status: AssistantStatus.fromMap(
          Map<String, dynamic>.from(res['status'] as Map? ?? const {})),
      cards: AvaCard.listFrom(res['cards']),
    );
  }

  static const _langs = {'uz_Cyrl', 'uz_Latn', 'ru'};

  /// `assistantChat` сўрови (шартнома v1 §1). `cardsVersion` — шу илова тушунадиган карточка версияси: сервер
  /// карточкани фақат шунда беради (эски APK юбормайди — фақат матн, бугунгидек).
  static Map<String, dynamic> chatPayload(
    String text, {
    String? conversationId,
    String? lang,
    AssistantChatContext? context,
  }) {
    final ctx = context?.toPayload();
    return {
      'text': text.trim(),
      if (conversationId != null && conversationId.isNotEmpty) 'conversationId': conversationId,
      'cardsVersion': kAvaCardsVersion,
      'lang': _langs.contains(lang) ? lang : 'uz_Cyrl',
      if (ctx != null) 'context': ctx,
    };
  }

  /// Бир сессияда юборилган натижалар (`conv/msg/card/row/result`) — такрор чақирилмайди.
  final Set<String> _cardResultsSent = {};

  /// Карточка тугмаси натижаси → `assistantCardResult` (шартнома v1 §1). Сервер идемпотент (такрор — no-op); илова
  /// ҳам бир сессияда бир хил натижани қайта юбормайди. Хато фойдаланувчига кўрсатилмайди — фақат логга (амал ўзи
  /// бажарилган ёки бажарилмаган; карточка ҳолати кейинги очилишда сервердан келади).
  Future<void> cardResult(
    AvaCardRef ref,
    String result, {
    String? refId,
    String? errorCode,
  }) async {
    final key = '${ref.conversationId}/${ref.messageId}/${ref.cardId}/${ref.rowId ?? ''}/$result';
    if (_cardResultsSent.contains(key)) return;
    try {
      await _call('assistantCardResult', cardResultPayload(ref, result, refId: refId, errorCode: errorCode));
      _cardResultsSent.add(key);
    } catch (e) {
      debugPrint('[Assistant] ASSISTANT_CARD_RESULT_FAILED card=${ref.cardId} row=${ref.rowId ?? '-'} '
          'result=$result err=${e is AssistantException ? e.code : e.runtimeType}');
    }
  }

  static final _refIdRe = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  /// `assistantCardResult` сўрови. `refId` шартномадаги шаклда бўлмаса — юборилмайди (сервер рад этмасин).
  static Map<String, dynamic> cardResultPayload(
    AvaCardRef ref,
    String result, {
    String? refId,
    String? errorCode,
  }) =>
      {
        'conversationId': ref.conversationId,
        'messageId': ref.messageId,
        'cardId': ref.cardId,
        if (ref.rowId != null && ref.rowId!.isNotEmpty) 'rowId': ref.rowId,
        'result': result,
        if (refId != null && _refIdRe.hasMatch(refId)) 'refId': refId,
        if (errorCode != null && errorCode.isNotEmpty)
          'errorCode': errorCode.length > 64 ? errorCode.substring(0, 64) : errorCode,
      };

  /// Сервер `PRICING_ACK` — бу илова муддатли пасс матнини (кунлар сервер пакетидан) кўрсатади; pass_v3 — 10 кун (эски «доимий» матнли
  /// илова сотиб ололмайди, `app_update_required`).
  static const pricingAck = 'pass_v3';

  /// Pro пакетни ҳамёндан сотиб олиш (идемпотент).
  Future<AssistantPurchaseResult> buyPackage(String packageId) async {
    final res = await _call('assistantBuyPackage', {
      'packageId': packageId,
      'idempotencyKey': _uuid.v4(),
      'pricingAck': pricingAck,
    });
    return AssistantPurchaseResult(
      paidUntil: DateTime.fromMillisecondsSinceEpoch(
          (res['paidUntil'] as num?)?.toInt() ?? 0),
      balance: (res['balance'] as num?)?.toInt() ?? 0,
      debited: (res['debited'] as num?)?.toInt() ?? 0,
    );
  }

  /// «Нарх қидириш» (Plus). [districtId] — харидор тумани (тепадаги ҳудуд); [lat]/[lng] — бўлса
  /// шу туман ичидаги етказишни ҳисоблаш учун (бўлмаса сервер «нарх ҳали йўқ» қайтаради).
  Future<PriceSearchResult> priceSearch({
    required String query,
    required String districtId,
    double? lat,
    double? lng,
  }) async {
    final res = await _call('assistantPriceSearch', {
      'query': query.trim(),
      'districtId': districtId,
      if (lat != null && lng != null) 'lat': lat,
      if (lat != null && lng != null) 'lng': lng,
      // AVA Супермаркет таклифлари ҳам (эга 2026-12-18). Сервер бу белгисиз SM қайтармайди (APK 148 SM таклифини
      // нотўғри экранда очарди); эски сервер майдонни эътиборсиз қолдиради.
      'includeSupermarket': true,
    });
    return PriceSearchResult.fromMap(res);
  }

  Future<void> deleteConversation(String conversationId) async {
    await _call('assistantDeleteConversation', {'conversationId': conversationId});
  }

  Future<void> renameConversation(String conversationId, String title) async {
    await _call('assistantRenameConversation', {
      'conversationId': conversationId,
      'title': title.trim(),
    });
  }

  /// [memoryId] = `*` — ҳаммасини ўчириш.
  Future<void> deleteMemory(String memoryId) async {
    await _call('assistantDeleteMemory', {'memoryId': memoryId});
  }

  Future<Map<String, dynamic>> _call(
    String name,
    Map<String, dynamic> data,
  ) async {
    try {
      final result = await _functions
          .httpsCallable(
            name,
            options: HttpsCallableOptions(timeout: const Duration(seconds: 90)),
          )
          .call(data);
      return Map<String, dynamic>.from(result.data as Map? ?? const {});
    } on FirebaseFunctionsException catch (e) {
      final details = e.details is Map
          ? Map<String, dynamic>.from(e.details as Map)
          : const <String, dynamic>{};
      final reason = (details['reason'] ?? e.message ?? e.code).toString();
      throw AssistantException(reason, details: details, firebaseCode: e.code);
    }
  }
}

class AssistantReply {
  const AssistantReply({
    required this.reply,
    required this.messageId,
    required this.conversationId,
    required this.status,
    this.cards = const [],
  });
  final String reply;
  final String conversationId;

  /// `users/{uid}/assistant_messages/{messageId}` — typewriter учун.
  final String messageId;
  final AssistantStatus status;

  /// AI агент карточкалари (шартнома v1 §1) — хабар ҳужжатидагиси билан бир хил; ҳужжат келгунча шу кўрсатилади.
  final List<AvaCard> cards;
}

class AssistantPurchaseResult {
  const AssistantPurchaseResult({
    required this.paidUntil,
    required this.balance,
    required this.debited,
  });
  final DateTime paidUntil;
  final int balance;
  final int debited;
}

/// Сервер хатоси. [code] қийматлари: `daily_limit`, `too_fast`,
/// `insufficient_balance`, `assistant_disabled`, `api_key_missing`,
/// `upstream_unavailable`, `upstream_rate_limited`, `text_too_long`, …
class AssistantException implements Exception {
  const AssistantException(
    this.code, {
    this.details = const {},
    this.firebaseCode = '',
  });

  final String code;
  final Map<String, dynamic> details;
  final String firebaseCode;

  bool get isDailyLimit => code == 'daily_limit';
  bool get isInsufficientBalance => code == 'insufficient_balance';
  bool get isPlusRequired => code == 'plus_required';

  @override
  String toString() => 'AssistantException($code)';
}
