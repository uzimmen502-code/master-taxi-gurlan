// Админ «Йўналишлар» таби (эга 2026-12-01): сукут рўйхат, тартиб, категория бандлиги, янги/ўчириш, сақлаш payload, текширув.
import 'package:ava_gurlan/features/admin_web/screens/supermarket_departments_admin_tab.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_supermarket_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, String> _n3(String s) => {'uz_Cyrl': s, 'uz_Latn': '$s-lat', 'ru': '$s-ru'};

Map<String, dynamic> _cat(String id, String name, int order) => {
      'id': id,
      'order': order,
      'icon': id,
      'names': _n3(name),
      'groups': [
        {'id': '${id}_g', 'order': 1, 'names': _n3('$name г'), 'unit': 'kg', 'step': 1, 'weighed': false},
      ],
    };

class _Fake extends AdminSupermarketService {
  _Fake(this.raw);
  Map<String, dynamic>? raw;
  final saves = <(List<Map<String, dynamic>>, int)>[];
  Object? saveError;

  @override
  Future<Map<String, dynamic>?> loadTaxonomyRaw() async => raw;

  @override
  Future<Map<String, String>> defaultDepartmentNames(String id) async => _n3('N_$id');

  @override
  Future<String?> pickAndUploadDepartmentImage(String departmentId) async => 'https://x/$departmentId.jpg';

  @override
  Future<int> saveDepartments(List<Map<String, dynamic>> departments, int expectedVersion) async {
    if (saveError != null) throw saveError!;
    saves.add((departments, expectedVersion));
    raw = {...raw!, 'departments': departments, 'departmentsVersion': expectedVersion + 1, 'departmentsUpdatedBy': '998901234567'};
    return expectedVersion + 1;
  }
}

Finder _k(String k) => find.byKey(ValueKey(k));

Future<void> _pump(WidgetTester t, _Fake s) async {
  await t.binding.setSurfaceSize(const Size(1300, 2400));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(home: Scaffold(body: SmDepartmentsAdminTab(service: s))));
  await t.pumpAndSettle();
}

void main() {
  final cats = [_cat('vegetables', 'Сабзавотлар', 1), _cat('dairy', 'Сут', 2), _cat('household', 'Уй-рўзғор', 3)];

  testWidgets('сервер рўйхати йўқ — сукут 6 та (номлар тил файлидан), household → home_goods; сақлаш — серверга, v0', (t) async {
    final s = _Fake({'version': 2, 'categories': cats});
    await _pump(t, s);
    expect(_k('sm_dept_default_note'), findsOneWidget);
    for (final id in ['food', 'household_chem', 'hygiene_kids', 'home_goods', 'fertilizers_seeds', 'perfume']) {
      expect(_k('sm_dept_row_$id'), findsOneWidget);
    }
    expect(find.text('N_food'), findsWidgets);
    expect(find.descendant(of: _k('sm_dept_state_food'), matching: find.text('Очиқ')), findsOneWidget);
    expect(find.descendant(of: _k('sm_dept_state_perfume'), matching: find.text('Тез орада')), findsOneWidget);
    // «Озиқ-овқат» танланган: household бошқа йўналишда — белгилаб бўлмайди.
    expect(t.widget<CheckboxListTile>(_k('sm_dept_cat_household')).onChanged, isNull);
    expect(t.widget<CheckboxListTile>(_k('sm_dept_cat_dairy')).value, isTrue);
    await t.tap(_k('sm_dept_save'));
    await t.pumpAndSettle();
    final (list, v) = s.saves.single;
    expect(v, 0);
    expect(list.map((d) => d['id']), ['food', 'household_chem', 'hygiene_kids', 'home_goods', 'fertilizers_seeds', 'perfume']);
    expect(list.first['categoryIds'], ['vegetables', 'dairy']);
    expect(list[3]['categoryIds'], ['household']);
    expect(list.map((d) => d['order']), [0, 1, 2, 3, 4, 5]);
    expect(list.first['names'], _n3('N_food'));
    expect(_k('sm_dept_default_note'), findsNothing, reason: 'энди сервер рўйхати');
    expect(_k('sm_dept_last_change'), findsOneWidget);
  });

  testWidgets('тартиб ↑↓, категория кўчириш, расм, ном; янги йўналиш; 3 тил шарт; сервер хатоси кўрсатилади', (t) async {
    final s = _Fake({
      'version': 2,
      'categories': cats,
      'departments': [
        {'id': 'food', 'order': 0, 'names': _n3('Озиқ'), 'categoryIds': ['vegetables', 'dairy']},
        {'id': 'home', 'order': 1, 'names': _n3('Уй'), 'categoryIds': ['household']},
      ],
      'departmentsVersion': 4,
      'departmentsUpdatedBy': '998901234567',
      'departmentsUpdatedAt': Timestamp.fromMillisecondsSinceEpoch(0),
    });
    await _pump(t, s);
    expect(_k('sm_dept_default_note'), findsNothing);
    expect(t.widget<FilledButton>(_k('sm_dept_save')).onPressed, isNull, reason: 'ўзгариш йўқ');
    expect(find.textContaining('998 *** ** 67'), findsNothing);
    expect(find.textContaining('*** ** 67'), findsOneWidget, reason: 'телефон яширилган');
    // «Уй» ни юқорига; «Озиқ»дан dairy'ни олиб, «Уй»га бериш.
    await t.tap(_k('sm_dept_up_home'));
    await t.pumpAndSettle();
    await t.tap(_k('sm_dept_row_food'));
    await t.pumpAndSettle();
    await t.tap(_k('sm_dept_cat_dairy'));
    await t.pumpAndSettle();
    await t.tap(_k('sm_dept_row_home'));
    await t.pumpAndSettle();
    await t.tap(_k('sm_dept_cat_dairy'));
    await t.tap(_k('sm_dept_photo'));
    await t.pumpAndSettle();
    await t.enterText(_k('sm_dept_name_uz_Cyrl'), 'Уй-рўзғор');
    // Янги: нотўғри ID — хато; тўғри — қўшилади, лекин номсиз сақланмайди.
    await t.enterText(_k('sm_dept_new_id'), 'Bad ID');
    await t.tap(_k('sm_dept_add'));
    await t.pumpAndSettle();
    expect(find.textContaining('ID: кичик лотин'), findsOneWidget);
    await t.enterText(_k('sm_dept_new_id'), 'stationery');
    await t.tap(_k('sm_dept_add'));
    await t.pumpAndSettle();
    expect(_k('sm_dept_row_stationery'), findsOneWidget);
    await t.tap(_k('sm_dept_save'));
    await t.pumpAndSettle();
    expect(find.textContaining('номи 3 тилда бўлиши шарт'), findsOneWidget);
    expect(s.saves, isEmpty);
    await t.tap(_k('sm_dept_remove'));
    await t.pumpAndSettle();
    expect(_k('sm_dept_row_stationery'), findsNothing);
    s.saveError = const AdminSupermarketException('Йўналишлар бошқа админ томонидан ўзгартирилган. Саҳифани янгиланг.');
    await t.tap(_k('sm_dept_save'));
    await t.pumpAndSettle();
    expect(find.textContaining('бошқа админ'), findsOneWidget);
    s.saveError = null;
    await t.tap(_k('sm_dept_save'));
    await t.pumpAndSettle();
    final (list, v) = s.saves.single;
    expect(v, 4);
    expect(list.map((d) => d['id']), ['home', 'food']);
    expect(list.first['categoryIds'], ['dairy', 'household'], reason: 'таксономия тартибида');
    expect(list.first['imageUrl'], 'https://x/home.jpg');
    expect((list.first['names'] as Map)['uz_Cyrl'], 'Уй-рўзғор');
    expect(list[1]['categoryIds'], ['vegetables']);
  });
}
