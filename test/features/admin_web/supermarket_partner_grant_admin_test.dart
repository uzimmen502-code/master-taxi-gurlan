// Эга 2026-12-25 («Админ ҳамкорга Супермаркетда сотиш ҳуқуқини беради», намуна 1–2-экран): «Ҳамкор қўшиш» диалоги
// (телефон → топилди / топилмади → йўналишлар; «Ҳаммаси» белгиланса қолганлари ўчади → изоҳ → «Рухсат бериш»),
// рўйхатдаги «Админ рухсати» ва «Манзил: кутилмоқда» белгилари, «Йўналишлар» диалоги. Сервер — фейк.
import 'package:ava_gurlan/features/admin_web/screens/supermarket_partner_grant_admin.dart';
import 'package:ava_gurlan/features/admin_web/screens/supermarket_partner_registry_admin.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_supermarket_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _k(String k) => find.byKey(ValueKey(k));

const _dirs = [
  (id: 'food', name: 'Озиқ-овқат'),
  (id: 'household_chem', name: 'Тозалаш ва ювиш воситалари'),
  (id: 'hygiene_kids', name: 'Шахсий гигиена'),
  (id: 'home_goods', name: 'Уй-рўзғор буюмлари'),
  (id: 'perfume', name: 'Парфюмерия'),
];

class _Fake extends AdminSupermarketService {
  final findCalls = <String>[];
  final grantCalls = <Map<String, dynamic>>[];
  final dirCalls = <Map<String, dynamic>>[];
  int listCalls = 0;

  /// Телефон → `adminFindUserForSmGrant` жавоби (йўқ — топилмади).
  final users = <String, Map<String, dynamic>>{
    '998911112233': {
      'user': {'uid': 'u1', 'name': 'Алишер К.', 'districtId': 'gurlan', 'districtName': 'Гурлан тумани'},
      'partner': null,
    },
    '998902222222': {
      'user': {'uid': 'u2', 'name': 'Барака', 'districtId': 'urganch', 'districtName': 'Урганч шаҳри'},
      'partner': {'state': 'active', 'grantedByAdmin': false, 'directionsAll': false, 'directions': ['food']},
    },
    '998903333333': {
      'user': {'uid': 'u3', 'name': 'Собир', 'districtId': 'gurlan', 'districtName': 'Гурлан тумани'},
      'partner': {'state': 'suspended', 'grantedByAdmin': true, 'directionsAll': true, 'directions': <String>[]},
    },
  };

  @override
  Future<Map<String, dynamic>> listSmPartners() async {
    listCalls++;
    return {
      'ok': true,
      'partners': [
        // Админ қўшган, созлаш тугамаган: дўкон номи, мақом, СТИР, манзил йўқ.
        {
          'partnerId': '998911112233', 'ownerName': 'Алишер К.', 'districtName': 'Гурлан', 'state': 'offer_update', 'status': 'active',
          'directions': const <String>[], 'grantedByAdmin': true, 'directionsAll': true, 'setupDone': false,
          'grant': {'by': 'admin1', 'atMs': 1766620800000, 'note': 'бозордаги савдогар'},
        },
        // Админ қўшган, созлаган.
        {
          'partnerId': '998914445566', 'companyName': 'Нодира дўкони', 'districtName': 'Гурлан', 'state': 'active', 'status': 'active',
          'directions': ['food', 'perfume'], 'directionNames': ['Озиқ-овқат', 'Парфюмерия'], 'grantedByAdmin': true,
          'directionsAll': false, 'setupDone': true, 'offerAcceptedVersion': 'partner-offer-v2',
        },
        // Ўзи рўйхатдан ўтган (эски қатор — янги майдонлар йўқ).
        {
          'partnerId': '998902222222', 'companyName': '«Барака» МЧЖ', 'legalStatus': 'legal_entity', 'ownerName': 'Каримов', 'districtName': 'Урганч',
          'regionName': 'Хоразм', 'directions': ['food'], 'directionNames': ['Озиқ-овқат'], 'state': 'active', 'status': 'active',
          'offerAcceptedVersion': 'partner-offer-v2', 'newerOfferAvailable': false,
        },
      ],
      'counts': {'total': 3, 'active': 2, 'suspended': 0, 'offer_update': 1, 'left': 0},
      'flow': {'autoReady': true, 'lowStockPct': 20},
    };
  }

  @override
  Future<List<({String id, String name})>> loadSmDirections() async => _dirs;

  @override
  Future<Map<String, dynamic>> findUserForSmGrant(String phone) async {
    findCalls.add(phone);
    final u = users[phone.length == 9 ? '998$phone' : phone];
    return u == null ? {'ok': true, 'found': false} : {'ok': true, 'found': true, ...u};
  }

  @override
  Future<Map<String, dynamic>> grantSmPartner({
    required String phone,
    required bool directionsAll,
    List<String> directions = const [],
    String note = '',
  }) async {
    grantCalls.add({'phone': phone, 'directionsAll': directionsAll, 'directions': directions, 'note': note});
    return {'ok': true};
  }

  @override
  Future<Map<String, dynamic>> setSmPartnerDirections(String partnerId, {required bool directionsAll, List<String> directions = const []}) async {
    dirCalls.add({'partnerId': partnerId, 'directionsAll': directionsAll, 'directions': directions});
    return {'ok': true};
  }
}

Future<_Fake> _pump(WidgetTester t) async {
  await t.binding.setSurfaceSize(const Size(1200, 1600));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final svc = _Fake();
  await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SmPartnerRegistrySection(service: svc)))));
  await t.pumpAndSettle();
  return svc;
}

bool? _checked(WidgetTester t, String key) => t.widget<CheckboxListTile>(_k(key)).value;
bool _enabled(WidgetTester t, String key) => t.widget<CheckboxListTile>(_k(key)).onChanged != null;
bool _grantEnabled(WidgetTester t) => t.widget<FilledButton>(_k('smpg_a_grant')).onPressed != null;

void main() {
  test('smGrantPhone: 9 ёки 998 билан 12 рақам; бошқаси — null', () {
    expect([smGrantPhone('+998 91 111-22-33'), smGrantPhone('911112233'), smGrantPhone('91 111 22 3'), smGrantPhone('791111122334'), smGrantPhone('')],
        ['998911112233', '911112233', null, null, null]);
  });

  testWidgets('рўйхат: «Админ рухсати» ва «Манзил: кутилмоқда» белгилари; ўзи рўйхатдан ўтганда — йўқ; «null» чиқмайди', (t) async {
    await _pump(t);
    // Созлаш тугамаган: ном — эгасининг исми, белгилар бор, «йўналишлар: ҳаммаси», изоҳ.
    final wait = _k('smpa_998911112233');
    expect(find.descendant(of: wait, matching: find.text('Алишер К.')), findsWidgets);
    expect(find.descendant(of: _k('smpa_grant_998911112233'), matching: find.text('Админ рухсати')), findsOneWidget);
    expect(find.descendant(of: _k('smpa_setup_998911112233'), matching: find.text('Манзил: кутилмоқда')), findsOneWidget);
    expect(find.descendant(of: wait, matching: find.textContaining('йўналишлар: ҳаммаси')), findsOneWidget);
    expect(find.descendant(of: wait, matching: find.textContaining('Изоҳ: бозордаги савдогар')), findsOneWidget);
    expect(find.descendant(of: _k('smpa_state_998911112233'), matching: find.text('Янги оферта кутилмоқда')), findsOneWidget);
    // Созлаган: «Админ рухсати» бор, «кутилмоқда» йўқ, йўналиш номлари.
    expect(_k('smpa_grant_998914445566'), findsOneWidget);
    expect(_k('smpa_setup_998914445566'), findsNothing);
    expect(find.descendant(of: _k('smpa_998914445566'), matching: find.textContaining('Озиқ-овқат, Парфюмерия')), findsOneWidget);
    // Ўзи рўйхатдан ўтган: белгилар йўқ, мақом ва оферта аввалгидек.
    expect(_k('smpa_grant_998902222222'), findsNothing);
    expect(_k('smpa_setup_998902222222'), findsNothing);
    expect(find.descendant(of: _k('smpa_998902222222'), matching: find.textContaining('Юридик шахс · Каримов · Урганч, Хоразм · Озиқ-овқат')), findsOneWidget);
    expect(find.descendant(of: _k('smpa_offer_998902222222'), matching: find.text('Оферта v2')), findsOneWidget);
    expect(find.descendant(of: _k('smpa_state_998902222222'), matching: find.text('Фаол')), findsOneWidget);
    expect(find.textContaining('null'), findsNothing);
    for (final id in ['998911112233', '998914445566', '998902222222']) {
      expect(_k('smpa_dirs_$id'), findsOneWidget);
      expect(_k('smpa_suspend_$id'), findsOneWidget);
    }
  });

  testWidgets('«Ҳамкор қўшиш»: рақам тўлиқ эмас / топилмади / топилди; «Ҳаммаси» — қолганлари ўчади; рухсат — тўғри чақирув', (t) async {
    final svc = await _pump(t);
    await t.tap(_k('smpa_grant_add'));
    await t.pumpAndSettle();
    expect(_k('smpg_a_dialog'), findsOneWidget);
    expect(_grantEnabled(t), isFalse);
    expect(find.textContaining('СТИР ва ҳуқуқий мақом сўралмайди'), findsOneWidget);
    expect(find.textContaining('админ журналига ёзилади'), findsOneWidget);
    expect(_checked(t, 'smpg_dir_all'), isTrue, reason: 'эга 2026-12-25: «Ҳаммаси» олдиндан белгиланган');

    await t.enterText(_k('smpg_a_phone'), '91 111');
    await t.tap(_k('smpg_a_find'));
    await t.pumpAndSettle();
    expect(_k('smpg_a_error'), findsOneWidget);
    expect(svc.findCalls, isEmpty, reason: 'тўлиқ бўлмаган рақам серверга юборилмайди');

    await t.enterText(_k('smpg_a_phone'), '+998 90 000 00 00');
    await t.tap(_k('smpg_a_find'));
    await t.pumpAndSettle();
    expect(_k('smpg_a_not_found'), findsOneWidget);
    expect(_k('smpg_a_found'), findsNothing);
    expect(_grantEnabled(t), isFalse);

    await t.enterText(_k('smpg_a_phone'), '+998 91 111 22 33');
    await t.pump();
    expect(_k('smpg_a_not_found'), findsNothing, reason: 'рақам ўзгарса эски натижа олинади');
    await t.tap(_k('smpg_a_find'));
    await t.pumpAndSettle();
    expect(find.descendant(of: _k('smpg_a_found'), matching: find.text('Топилди: Алишер К. · Гурлан тумани')), findsOneWidget);
    expect(_k('smpg_a_already'), findsNothing);
    expect(_grantEnabled(t), isTrue, reason: 'сукут «Ҳаммаси» — топилгач дарҳол рухсат бериш мумкин');
    await t.tap(_k('smpg_dir_all'));
    await t.pump();
    expect([_checked(t, 'smpg_dir_all'), _grantEnabled(t)], [false, false], reason: 'белги олинса — йўналиш танланмаган');

    await t.tap(_k('smpg_dir_food'));
    await t.tap(_k('smpg_dir_perfume'));
    await t.pump();
    expect([_checked(t, 'smpg_dir_food'), _checked(t, 'smpg_dir_perfume'), _grantEnabled(t)], [true, true, true]);
    await t.tap(_k('smpg_dir_all'));
    await t.pump();
    expect(_checked(t, 'smpg_dir_all'), isTrue);
    for (final d in _dirs) {
      expect([_checked(t, 'smpg_dir_${d.id}'), _enabled(t, 'smpg_dir_${d.id}')], [false, false], reason: '«Ҳаммаси» — ${d.id} ўчади');
    }
    await t.enterText(_k('smpg_a_note'), ' бозордаги савдогар ');
    await t.tap(_k('smpg_a_grant'));
    await t.pumpAndSettle();
    expect(svc.grantCalls.single, {'phone': '998911112233', 'directionsAll': true, 'directions': <String>[], 'note': 'бозордаги савдогар'});
    expect(_k('smpg_a_dialog'), findsNothing);
    expect(t.widget<Text>(_k('smpa_msg')).data, 'Рухсат берилди: Алишер К.');
    expect(svc.listCalls, 2, reason: 'рўйхат қайта юкланади');
  });

  testWidgets('«Ҳамкор қўшиш»: танланган йўналишлар — таксономия тартибида; рақам ўзгарса рухсат тугмаси ўчади', (t) async {
    final svc = await _pump(t);
    await t.tap(_k('smpa_grant_add'));
    await t.pumpAndSettle();
    await t.enterText(_k('smpg_a_phone'), '911112233');
    await t.tap(_k('smpg_a_find'));
    await t.pumpAndSettle();
    expect(svc.findCalls.single, '911112233');
    await t.tap(_k('smpg_dir_all')); // сукут «Ҳаммаси» — аввал белгиси олинади
    await t.pump();
    await t.tap(_k('smpg_dir_perfume'));
    await t.tap(_k('smpg_dir_food'));
    await t.pump();
    expect(_grantEnabled(t), isTrue);
    await t.enterText(_k('smpg_a_phone'), '911112234');
    await t.pump();
    expect(_grantEnabled(t), isFalse, reason: 'рухсат фақат ТОПИЛГАН рақамга берилади');
    await t.enterText(_k('smpg_a_phone'), '911112233');
    await t.tap(_k('smpg_a_find'));
    await t.pumpAndSettle();
    await t.tap(_k('smpg_a_grant'));
    await t.pumpAndSettle();
    expect(svc.grantCalls.single, {'phone': '911112233', 'directionsAll': false, 'directions': ['food', 'perfume'], 'note': ''});
  });

  // Эга 2026-12-25: «Ҳаммаси олдиндан белгилансин».
  testWidgets('«Ҳамкор қўшиш»: сукут «Ҳаммаси» — ўзгартирмасдан рухсат; аввалги ҳамкор танлови янги қидирувга юқмайди', (t) async {
    final svc = await _pump(t);
    await t.tap(_k('smpa_grant_add'));
    await t.pumpAndSettle();
    // Аввал мавжуд ҳамкор (фақат «Озиқ-овқат») — унинг танлови кўрсатилади.
    await t.enterText(_k('smpg_a_phone'), '998902222222');
    await t.tap(_k('smpg_a_find'));
    await t.pumpAndSettle();
    expect([_checked(t, 'smpg_dir_all'), _checked(t, 'smpg_dir_food')], [false, true]);
    // Кейин ҳали ҳамкор бўлмаган рақам — яна сукут «Ҳаммаси» (админ танловга тегмаган).
    await t.enterText(_k('smpg_a_phone'), '998911112233');
    await t.tap(_k('smpg_a_find'));
    await t.pumpAndSettle();
    expect([_checked(t, 'smpg_dir_all'), _checked(t, 'smpg_dir_food'), _grantEnabled(t)], [true, false, true]);
    await t.tap(_k('smpg_a_grant'));
    await t.pumpAndSettle();
    expect(svc.grantCalls.single, {'phone': '998911112233', 'directionsAll': true, 'directions': <String>[], 'note': ''});
  });

  testWidgets('«Ҳамкор қўшиш»: аллақачон ҳамкор — жорий йўналишлари кўрсатилади; тўхтатилган — рухсат берилмайди', (t) async {
    final svc = await _pump(t);
    await t.tap(_k('smpa_grant_add'));
    await t.pumpAndSettle();
    await t.enterText(_k('smpg_a_phone'), '998902222222');
    await t.tap(_k('smpg_a_find'));
    await t.pumpAndSettle();
    expect(find.descendant(of: _k('smpg_a_already'), matching: find.textContaining('аллақачон ҳамкор')), findsOneWidget);
    expect([_checked(t, 'smpg_dir_food'), _checked(t, 'smpg_dir_all'), _grantEnabled(t)], [true, false, true]);

    await t.enterText(_k('smpg_a_phone'), '998903333333');
    await t.tap(_k('smpg_a_find'));
    await t.pumpAndSettle();
    expect(find.descendant(of: _k('smpg_a_already'), matching: find.textContaining('тўхтатилган')), findsOneWidget);
    expect(_grantEnabled(t), isFalse);
    expect(svc.grantCalls, isEmpty);
  });

  testWidgets('«Йўналишлар»: жорий танлов билан очилади; сақлаш — adminSetSmPartnerDirections', (t) async {
    final svc = await _pump(t);
    await t.tap(_k('smpa_dirs_998914445566'));
    await t.pumpAndSettle();
    expect(_k('smpg_d_dialog'), findsOneWidget);
    expect(find.text('«Нодира дўкони» — йўналишлар'), findsOneWidget);
    expect([_checked(t, 'smpg_dir_all'), _checked(t, 'smpg_dir_food'), _checked(t, 'smpg_dir_perfume'), _checked(t, 'smpg_dir_home_goods')],
        [false, true, true, false]);
    await t.tap(_k('smpg_dir_perfume'));
    await t.tap(_k('smpg_dir_home_goods'));
    await t.pump();
    await t.tap(_k('smpg_d_save'));
    await t.pumpAndSettle();
    expect(svc.dirCalls.single, {'partnerId': '998914445566', 'directionsAll': false, 'directions': ['food', 'home_goods']});
    expect(_k('smpg_d_dialog'), findsNothing);
    expect(t.widget<Text>(_k('smpa_msg')).data, 'Йўналишлар сақланди');

    // «Ҳаммаси» берилган ҳамкор: белги қўйилган, қолганлари ўчиқ; ҳаммаси олиб ташланса — сақлаб бўлмайди.
    await t.tap(_k('smpa_dirs_998911112233'));
    await t.pumpAndSettle();
    expect([_checked(t, 'smpg_dir_all'), _enabled(t, 'smpg_dir_food')], [true, false]);
    await t.tap(_k('smpg_dir_all'));
    await t.pump();
    expect(t.widget<FilledButton>(_k('smpg_d_save')).onPressed, isNull, reason: 'камида битта йўналиш');
    await t.tap(_k('smpg_dir_hygiene_kids'));
    await t.pump();
    await t.tap(_k('smpg_d_save'));
    await t.pumpAndSettle();
    expect(svc.dirCalls.last, {'partnerId': '998911112233', 'directionsAll': false, 'directions': ['hygiene_kids']});
  });
}
