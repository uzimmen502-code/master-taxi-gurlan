/// AVA AI агенти — сервер ↔ илова шартномаси v1 (эга 2026-12-15, С1–С10 /
/// Қ1–Қ24). Ягона манба ҳужжати: docs/ava_ai_contract_v1.md. Сервердаги
/// нусха: functions/ava_ai/contract.js — id ёки майдон номи ўзгарса,
/// учаласи бир merge'да ўзгаради.
///
/// Тамойил: AI таклиф қилади → фойдаланувчи босади → илова мавжуд
/// callable'ни ўз токени билан чақиради. Нарх фақат сервер маълумотидан.
library;

/// Илова тушунадиган карточка версияси (`assistantChat.cardsVersion`).
const int kAvaCardsVersion = 1;

const Set<String> kAvaCardTypes = {
  'open',
  'compare',
  'confirm',
  'status',
  'plan',
};

/// Навигация нишонлари (L2). Номаълум id — карточка/қатор яширилади.
const Set<String> kAvaTargetIds = {
  'intercity.search',
  'local_taxi.home',
  'marshrut.home',
  'yuk_local.home',
  'yuk_intercity.home',
  'supermarket.home',
  'supermarket.group',
  'supermarket.basket',
  'food_city.home',
  'holiday.basket',
  'market.home',
  'wholesale.home',
  'restaurants.list',
  'restaurant.page',
  'realty.home',
  'realty.listing',
  'realty.my',
  'shop.item',
  'jobs.home',
  'vacancies.home',
  'car_insurance.home',
  'logistics.home',
  'logistics.order',
  'demand.composer',
  'tutors.home',
  'relatives.home',
  'ev.map',
  'wallet.home',
  'price_search.home',
  'aralash.home',
  'bread.home',
  'carpet.home',
  'milk.home',
  'oil_change.home',
  'order.supermarket',
  'order.restaurant',
  'order.wholesale',
  'order.business',
  'order.courier',
  'order.intercity',
  'order.local_taxi',
  'orders.all',
};

/// prefill (L3): мавжуд сават/шакл тўлдирилиб мавжуд checkout очилади —
/// пул қадами ўша экранда.
const Set<String> kAvaPrefillActionIds = {
  'sm.checkout',
  'restaurant.checkout',
  'wholesale.checkout',
  'holiday.checkout',
};

/// call (L4): «Тасдиқлайман» мавжуд callable'ни чақиради.
const Set<String> kAvaCallActionIds = {
  'intercity.book',
  'restaurant.book',
  'demand.create',
  'sm.waitlist',
  'realty.alert',
  'sm.list_save',
  'order.cancel',
  'intercity.cancel',
  'restaurant.cancel',
};

Map<String, dynamic> _map(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : const <String, dynamic>{};

String _str(Object? v) => v is String ? v : '';

int? _int(Object? v) => v is num ? v.toInt() : null;

/// Навигация нишони.
class AvaTarget {
  const AvaTarget(this.id, [this.params = const {}]);

  final String id;
  final Map<String, dynamic> params;

  bool get isKnown => kAvaTargetIds.contains(id);

  String? param(String key) {
    final v = params[key];
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty ? null : s;
  }

  static AvaTarget? fromMap(Object? raw) {
    final m = _map(raw);
    final id = _str(m['id']);
    if (id.isEmpty) return null;
    return AvaTarget(id, _map(m['params']));
  }
}

/// Карточка амали. [idemKey] — сервер карточка яратилганда беради.
class AvaCardAction {
  const AvaCardAction({
    required this.id,
    this.payload = const {},
    this.idemKey = '',
    this.expectedAmount,
  });

  final String id;
  final Map<String, dynamic> payload;
  final String idemKey;
  final int? expectedAmount;

  bool get isPrefill => kAvaPrefillActionIds.contains(id);
  bool get isCall => kAvaCallActionIds.contains(id);
  bool get isKnown => isPrefill || isCall;

  static AvaCardAction? fromMap(Object? raw) {
    final m = _map(raw);
    final id = _str(m['id']);
    if (id.isEmpty) return null;
    return AvaCardAction(
      id: id,
      payload: _map(m['payload']),
      idemKey: _str(m['idemKey']),
      expectedAmount: _int(_map(m['expected'])['amount']),
    );
  }
}

class AvaCardLine {
  const AvaCardLine({required this.label, required this.value, this.amount});

  final String label;
  final String value;
  final int? amount;

  static AvaCardLine fromMap(Object? raw) {
    final m = _map(raw);
    return AvaCardLine(
      label: _str(m['label']),
      value: _str(m['value']),
      amount: _int(m['amount']),
    );
  }
}

class AvaCardRow {
  const AvaCardRow({
    required this.id,
    required this.title,
    this.subtitle = '',
    this.value = '',
    this.amount,
    this.badge = '',
    this.target,
    this.action,
    this.state = 'new',
  });

  final String id;
  final String title;
  final String subtitle;
  final String value;
  final int? amount;

  /// best | ok | warn | info | gray
  final String badge;
  final AvaTarget? target;
  final AvaCardAction? action;
  final String state;

  static AvaCardRow fromMap(Object? raw) {
    final m = _map(raw);
    return AvaCardRow(
      id: _str(m['id']),
      title: _str(m['title']),
      subtitle: _str(m['subtitle']),
      value: _str(m['value']),
      amount: _int(m['amount']),
      badge: _str(m['badge']),
      target: AvaTarget.fromMap(m['target']),
      action: AvaCardAction.fromMap(m['action']),
      state: _str(m['state']).isEmpty ? 'new' : _str(m['state']),
    );
  }
}

/// `assistant_messages/{id}.cards[]` ва `assistantChat` жавобидаги `cards`.
class AvaCard {
  const AvaCard({
    required this.id,
    required this.type,
    this.module = '',
    this.title = '',
    this.subtitle = '',
    this.note = '',
    this.lines = const [],
    this.totalAmount,
    this.target,
    this.action,
    this.rows = const [],
    this.expiresAt,
    this.state = 'new',
    this.refId = '',
  });

  final String id;

  /// open | compare | confirm | status | plan
  final String type;
  final String module;
  final String title;
  final String subtitle;
  final String note;
  final List<AvaCardLine> lines;
  final int? totalAmount;
  final AvaTarget? target;
  final AvaCardAction? action;
  final List<AvaCardRow> rows;
  final DateTime? expiresAt;

  /// new | done | failed | cancelled — серверда `assistantCardResult` янгилайди.
  final String state;
  final String refId;

  bool get isKnownType => kAvaCardTypes.contains(type);

  bool isExpired([DateTime? now]) =>
      expiresAt != null && (now ?? DateTime.now()).isAfter(expiresAt!);

  static AvaCard? fromMap(Object? raw) {
    final m = _map(raw);
    final id = _str(m['id']);
    final type = _str(m['type']);
    if (id.isEmpty || !kAvaCardTypes.contains(type)) return null;
    final exp = _int(m['expiresAt']);
    return AvaCard(
      id: id,
      type: type,
      module: _str(m['module']),
      title: _str(m['title']),
      subtitle: _str(m['subtitle']),
      note: _str(m['note']),
      lines: (m['lines'] is List ? m['lines'] as List : const [])
          .map(AvaCardLine.fromMap)
          .toList(growable: false),
      totalAmount: _int(_map(m['total'])['amount']),
      target: AvaTarget.fromMap(m['target']),
      action: AvaCardAction.fromMap(m['action']),
      rows: (m['rows'] is List ? m['rows'] as List : const [])
          .map(AvaCardRow.fromMap)
          .toList(growable: false),
      expiresAt: exp == null ? null : DateTime.fromMillisecondsSinceEpoch(exp),
      state: _str(m['state']).isEmpty ? 'new' : _str(m['state']),
      refId: _str(m['refId']),
    );
  }

  /// Номаълум турлар ташлаб юборилади (эски/янги сервер фарқи — илова йиқилмайди).
  static List<AvaCard> listFrom(Object? raw) => (raw is List ? raw : const [])
      .map(AvaCard.fromMap)
      .whereType<AvaCard>()
      .toList(growable: false);
}

/// Карточка манзили — `assistantCardResult` учун.
class AvaCardRef {
  const AvaCardRef({
    required this.conversationId,
    required this.messageId,
    required this.cardId,
    this.rowId,
  });

  final String conversationId;
  final String messageId;
  final String cardId;
  final String? rowId;
}

class AvaActionResult {
  const AvaActionResult({
    required this.ok,
    this.refId,
    this.errorCode,
    this.cancelled = false,
    this.followUp,
  });

  const AvaActionResult.cancelled()
      : ok = false,
        refId = null,
        errorCode = null,
        cancelled = true,
        followUp = null;

  final bool ok;
  final String? refId;
  final String? errorCode;

  /// Фойдаланувчи ўзи қайтди (хато эмас).
  final bool cancelled;

  /// Муваффақиятдан кейин очиш мумкин бўлган экран (масалан `order.*`).
  final AvaTarget? followUp;
}
