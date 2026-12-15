// AI карточка амали юкламасининг оқ рўйхати (шартнома v1 §4, эга 2026-12-15): фақат жадвалдаги майдонлар,
// шахс/нарх/идемпотентлик майдонлари ташланади; мажбурий майдон йўқ — `null`.
import 'package:ava_gurlan/features/assistant/agent/ava_action_payload.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('idemKey', () {
    test('сервер калити ai_<16 hex> — тўғри; бўш/қисқа/белгили — нотўғри', () {
      expect(avaIdemKeyValid('ai_0123456789abcdef'), isTrue);
      expect(avaIdemKeyValid(''), isFalse);
      expect(avaIdemKeyValid('ai_1'), isFalse);
      expect(avaIdemKeyValid('ai_0123/456789abcdef'), isFalse);
      expect(avaIdemKeyValid('a' * 41), isFalse, reason: 'createRealtyAlert калитни 40 белгида кесади');
    });
  });

  group('intercity.book', () {
    final good = {
      'driverId': '998907654321',
      'passengers': 2,
      'pricePerSeat': 120000,
      'fromCity': 'Гурлан',
      'toCity': 'Тошкент',
      'departureTimeMs': 1765800000000,
      'district': 'gurlan',
    };

    test('шахс, нарх жами ва идемпотентлик майдонлари ташланади', () {
      final p = avaSanitizePayload('intercity.book', {
        ...good,
        'userName': 'Бошқа одам',
        'userGender': 'female',
        'userBirthDate': '1990-01-01',
        'userPhone': '998900000000',
        'idempotencyKey': 'server-key',
        'totalAmount': 1,
        'uid': 'x',
      });
      expect(p, good);
    });

    test('мажбурий майдон йўқ / йўловчи 9 / каср нарх — null', () {
      expect(avaSanitizePayload('intercity.book', {...good}..remove('driverId')), isNull);
      expect(avaSanitizePayload('intercity.book', {...good, 'passengers': 9}), isNull);
      expect(avaSanitizePayload('intercity.book', {...good, 'pricePerSeat': 1200.5}), isNull);
      expect(avaSanitizePayload('intercity.book', {...good, 'driverId': '../users/x'}), isNull,
          reason: "ID'да `/` — Firestore йўлига кирмасин");
    });

    test('чегара: 1 ва 8 йўловчи', () {
      expect(avaSanitizePayload('intercity.book', {...good, 'passengers': 1}), isNotNull);
      expect(avaSanitizePayload('intercity.book', {...good, 'passengers': 8}), isNotNull);
    });
  });

  group('sm.checkout', () {
    test('фақат productId+qtyMilli; origin/нарх ташланади; такрорий маҳсулот — биринчиси', () {
      final p = avaSanitizePayload('sm.checkout', {
        'origin': 'catalog',
        'total': 99,
        'items': [
          {'productId': 'o1', 'qtyMilli': 1500, 'price': 1},
          {'productId': 'o1', 'qtyMilli': 3000},
          {'productId': 'o2', 'qtyMilli': 0},
          {'productId': 'o3', 'qtyMilli': 1000},
        ],
      });
      expect(p, {
        'items': [
          {'productId': 'o1', 'qtyMilli': 1500},
          {'productId': 'o3', 'qtyMilli': 1000},
        ],
      });
    });

    test('бўш рўйхат — null', () {
      expect(avaSanitizePayload('sm.checkout', {'items': []}), isNull);
      expect(avaSanitizePayload('sm.checkout', {}), isNull);
    });
  });

  test('restaurant.checkout / wholesale.checkout / holiday.checkout', () {
    expect(
      avaSanitizePayload('restaurant.checkout', {
        'restaurantId': 'r1',
        'items': [
          {'itemId': 'i1', 'qty': 2, 'price': 5},
        ],
        'userName': 'x',
      }),
      {
        'restaurantId': 'r1',
        'items': [
          {'itemId': 'i1', 'qty': 2},
        ],
      },
    );
    expect(avaSanitizePayload('wholesale.checkout', {'productId': 'w1', 'packId': 'p2', 'qty': 10, 'quoteId': 'q'}),
        {'productId': 'w1', 'packId': 'p2', 'qty': 10});
    expect(avaSanitizePayload('wholesale.checkout', {'productId': 'w1', 'packId': 'p0', 'qty': 10}), isNull);
    expect(avaSanitizePayload('holiday.checkout', {'basketId': 'b1', 'guests': 501, 'budget': 300000}),
        {'basketId': 'b1', 'budget': 300000},
        reason: 'меҳмон 1..500 (hb_err_guests) — нотўғриси ташланади');
  });

  test('demand.create: схема майдонлари; contact/termsAcceptedAt/payerSide/clientRequestId/ownerId ташланади', () {
    final p = avaSanitizePayload('demand.create', {
      'module': 'service',
      'clientRequestId': 'server-key',
      'ownerId': '998900000000',
      'regionId': 'x',
      'input': {'type': 'text', 'rawText': 'Кир ювиш машинаси тузатиш', 'voiceUrl': 'http://x'},
      'title': 'Кир машина',
      'contact': {'recipientName': 'A', 'recipientPhone': '998901112233'},
      'termsAcceptedAt': '2026-12-15T00:00:00Z',
      'payerSide': 'sender',
      'budget': {'min': 100000, 'max': 200000.5, 'currency': 'USD', 'priceType': 'fixed'},
      'location': {'lat': 41.8, 'lng': 60.4, 'geohash': 'abc'},
      'attributes': {'brand': 'LG', 'deep': {'a': {'b': {'c': 1}}}},
    });
    expect(p, {
      'module': 'service',
      'input': {'type': 'text', 'rawText': 'Кир ювиш машинаси тузатиш'},
      'title': 'Кир машина',
      'budget': {'min': 100000, 'priceType': 'fixed'},
      'location': {'lat': 41.8, 'lng': 60.4},
      'attributes': {
        'brand': 'LG',
        'deep': {'a': <String, dynamic>{}},
      },
    });
    expect(avaSanitizePayload('demand.create', {'module': 'unknown', 'input': {'type': 'text'}}), isNull);
    expect(avaSanitizePayload('demand.create', {'module': 'service', 'input': {'type': 'voice'}}), isNull);
  });

  test('realty.alert / sm.list_save / sm.waitlist', () {
    expect(
      avaSanitizePayload('realty.alert', {
        'deal': 'rent',
        'lat': 41.5,
        'lng': 60.6,
        'radiusKm': 5,
        'roomsMin': 2,
        'idempotencyKey': 'x',
        'ownerId': 'y',
      }),
      {'deal': 'rent', 'lat': 41.5, 'lng': 60.6, 'radiusKm': 5, 'roomsMin': 2},
    );
    expect(avaSanitizePayload('realty.alert', {'deal': 'buy', 'lat': 1, 'lng': 1, 'radiusKm': 5}), isNull);
    expect(
      avaSanitizePayload('sm.list_save', {
        'name': 'Ҳафталик',
        'items': [
          {'groupId': 'onion', 'qty': 1.5, 'offerId': 'o1', 'price': 7000},
          {'groupId': '', 'qty': 1},
        ],
        'remind': {'enabled': true},
      }),
      {
        'name': 'Ҳафталик',
        'items': [
          {'groupId': 'onion', 'qty': 1.5, 'offerId': 'o1'},
        ],
      },
    );
    expect(avaSanitizePayload('sm.list_save', {'name': 'x' * 41, 'items': [{'groupId': 'g', 'qty': 1}]}), isNull);
    expect(avaSanitizePayload('sm.waitlist', {'productId': 'o1', 'uid': 'x'}), {'productId': 'o1'});
  });

  test('бекор қилиш: сабаб фақат код; эркин матн ташланади', () {
    expect(avaSanitizePayload('intercity.cancel', {'bookingId': 'b1', 'reason': 'passenger_cancel'}),
        {'bookingId': 'b1', 'reason': 'passenger_cancel'});
    expect(avaSanitizePayload('intercity.cancel', {'bookingId': 'b1', 'reason': 'Ҳайдовчи ёмон'}), {'bookingId': 'b1'});
    expect(avaSanitizePayload('order.cancel', {'orderId': 'o1', 'reason': 'x'}), {'orderId': 'o1'},
        reason: 'order.cancel сабаби шартномада қатъий (ai_user) — карточкадан олинмайди');
    expect(avaSanitizePayload('restaurant.cancel', {}), isNull);
  });

  test('номаълум амал — null', () {
    expect(avaSanitizePayload('wallet.topup', {'amount': 1}), isNull);
  });
}
