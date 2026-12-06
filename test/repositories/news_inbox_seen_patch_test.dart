import 'package:ava_gurlan/models/user_model.dart';
import 'package:ava_gurlan/repositories/news_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Аудит K3 (2026-12-07): «Хабарлар» очилганда — БИТТА ёзув ва фақат ўзгарган майдонлар; ҳеч нарса ўзгармаса —
/// ёзув йўқ (аввал ҳар очилишда 6–12 та `users/{uid}` ёзуви, ҳар бири 2 та триггер).
void main() {
  final t0 = DateTime.utc(2026, 12, 1, 8);

  UserModel user({
    DateTime? news,
    DateTime? messages,
    DateTime? orders,
    int? seq,
    int? badge,
  }) =>
      UserModel(
        id: '998901234567',
        lastNewsReadAt: news,
        lastMessagesReadAt: messages,
        lastOrderNewsReadAt: orders,
        lastSeenBroadcastSeq: seq,
        homeBadgePersonal: badge,
      );

  Map<String, dynamic>? patch(UserModel? u, {int? seq = 7, int? dialog = 0, int? orders = 0, bool support = false}) =>
      NewsRepository.inboxSeenPatch(
        user: u,
        broadcastSeq: seq,
        unreadDialog: dialog,
        unreadOrders: orders,
        supportUnread: support,
      );

  final allRead = user(news: t0, messages: t0, orders: t0, seq: 7, badge: 0);

  test('ҳаммаси аллақачон ўқилган — ёзув ЙЎҚ (null)', () {
    expect(patch(allRead), isNull);
  });

  test('янги умумий хабар (seq ўсди) — фақат янгиликлар майдонлари', () {
    final p = patch(allRead, seq: 8)!;
    expect(p.keys.toSet(), {'lastNewsReadAt', 'lastSeenBroadcastSeq'});
    expect(p['lastSeenBroadcastSeq'], 8);
    expect(p['lastNewsReadAt'], isA<FieldValue>());
  });

  test('ўқилмаган мурожаат ва буюртма — иккала вақт, белги ўзгармаган бўлса ёзилмайди', () {
    final p = patch(allRead, dialog: 2, orders: 1)!;
    expect(p.keys.toSet(), {'lastMessagesReadAt', 'lastOrderNewsReadAt'});
  });

  test('бош белги: ёрдам чатида жавоб бор — 1; ўқилган бўлса 0 га туширилади', () {
    expect(patch(allRead, support: true), {'homeBadgePersonal': 1, 'updatedAt': isA<FieldValue>()});
    final stale = user(news: t0, messages: t0, orders: t0, seq: 7, badge: 5);
    final p = patch(stale)!;
    expect(p['homeBadgePersonal'], 0);
    expect(p.containsKey('lastMessagesReadAt'), isFalse);
  });

  test('ҳужжат йўқ ёки ўқилмади (null) — ҳаммаси ёзилади (аввалги хатти-ҳаракат)', () {
    final p = patch(null)!;
    expect(p.keys.toSet(), {
      'lastNewsReadAt',
      'lastSeenBroadcastSeq',
      'lastMessagesReadAt',
      'lastOrderNewsReadAt',
      'homeBadgePersonal',
      'updatedAt',
    });
    expect(p['homeBadgePersonal'], 0);
  });

  test('чегара: ўқиш вақти йўқ (биринчи марта) — вақт ёзилади, ўқилмаганлар 0 бўлса ҳам', () {
    final p = patch(user(seq: 7, badge: 0))!;
    expect(p.keys.toSet(), {'lastNewsReadAt', 'lastSeenBroadcastSeq', 'lastMessagesReadAt', 'lastOrderNewsReadAt'});
  });

  test('сон номаълум (сўров хато) — вақт ёзилади (ўқилди деб белгилаш аввалгидек)', () {
    final p = patch(allRead, dialog: null, orders: null)!;
    expect(p.keys.toSet(), {'lastMessagesReadAt', 'lastOrderNewsReadAt'});
  });

  test('ҳисоблагич ўқилмади (seq null) — 0 ЁЗИЛМАЙДИ (бош белги ёлғон 999 бўлмасин)', () {
    expect(patch(allRead, seq: null), isNull, reason: 'вақт бор — ўзгартириш шарт эмас');
    final p = patch(user(messages: t0, orders: t0, seq: 7, badge: 0), seq: null)!;
    expect(p.keys.toSet(), {'lastNewsReadAt'});
  });

  test('ўчирилганлар оқими чекланган (энг янги 500)', () {
    expect(NewsRepository.dismissedLimit, 500);
  });
}
