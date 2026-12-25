// Админ «Оила тармоғи: чегаралар» (эга 2026-12-25): `adminGetFamilyNetworkSettings` → `limits` формаси →
// МАВЖУД `adminSetFamilyNetworkSettings {settings, expectedVersion, reason}`. `settings` — сервер қайтарган объект,
// фақат `limits` алмаштирилган (босқичларга тегилмайди); сабаб мажбурий (≥3); версия зиддияти ва нотўғри қиймат.
import 'dart:io';

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/admin_web/screens/family_network_limits_admin_screen.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_callable.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_family_network_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _settings({int messages = 50}) => {
      'stages': {'messages': 'public', 'albums': 'pilot', 'robotBirthdays': 'off', 'robotCeremonies': 'off'},
      'internalPhones': ['998901112233'],
      'pilotDistrictIds': ['gurlan'],
      'limits': {'photosPerMessage': 300, 'photosPerPerson': 50, 'messagesPerDayMax': messages},
      'levelOffsets': {
        '1': [0, 1],
        '2': [0],
        '3': [0],
        '4': [0],
      },
      'level4Push': false,
      'ceremonyOffsets': [0, 1, 3],
      'pushHour': 9,
      'summaryMinuteOfDay': 540,
      'closeMaxLevel': 2,
      'replaceHolidayBirthdayPush': false,
    };

class _Fake implements AdminCallable {
  _Fake({this.failGet = false, this.setError, this.exists = true});

  final bool failGet;
  AdminCallableException? setError;
  final bool exists;
  int version = 7;
  int messages = 50;
  final calls = <(String, Map<String, dynamic>)>[];

  int get gets => calls.where((c) => c.$1 == AdminFamilyNetworkService.getName).length;
  List<Map<String, dynamic>> get sets => [for (final c in calls) if (c.$1 == AdminFamilyNetworkService.setName) c.$2];

  @override
  Future<Map<String, dynamic>> call(String name, Map<String, dynamic> payload) async {
    calls.add((name, payload));
    if (name == AdminFamilyNetworkService.getName) {
      if (failGet) throw const AdminCallableException('permission-denied', 'FAMILY_PERMISSION_DENIED', 'no');
      return {
        'ok': true,
        'exists': exists,
        'version': exists ? version : 0,
        'settings': _settings(messages: messages),
        'defaults': {
          'limits': {'photosPerMessage': 300, 'photosPerPerson': 50, 'messagesPerDayMax': 50},
        },
        'bounds': {
          'photosPerMessage': [1, 2000],
          'photosPerPerson': [1, 2000],
          'messagesPerDayMax': [1, 1000],
        },
        'updatedAtMs': exists ? 1766570000000 : null,
        'updatedBy': exists ? '***4567' : '',
      };
    }
    final err = setError;
    if (err != null) {
      setError = null;
      if (err.reason == 'FAMILY_VERSION_CONFLICT') {
        version = 9;
        messages = 70;
      }
      throw err;
    }
    final lim = (payload['settings'] as Map)['limits'] as Map;
    final changed = lim['messagesPerDayMax'] != messages;
    messages = lim['messagesPerDayMax'] as int;
    if (changed) version++;
    return {'ok': true, 'changed': changed, 'version': version};
  }
}

Future<void> _pump(WidgetTester t, _Fake f, {String lang = 'uz_Cyrl'}) async {
  await t.binding.setSurfaceSize(const Size(1200, 1600));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: Scaffold(body: FamilyNetworkLimitsAdminScreen(service: AdminFamilyNetworkService(callable: f), initialLang: lang)),
  ));
  await t.pumpAndSettle();
}

String _field(WidgetTester t, String key) => t.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;
String? _fieldError(WidgetTester t, String key) => t.widget<TextField>(find.byKey(ValueKey(key))).decoration!.errorText;
bool _saveEnabled(WidgetTester t) => t.widget<ButtonStyleButton>(find.byKey(const ValueKey('fnl_save'))).onPressed != null;
String _msg(WidgetTester t) => t.widget<Text>(find.byKey(const ValueKey('fnl_msg'))).data!;

void main() {
  testWidgets('юклаш: учта чегара, версия; босқич калитлари ЙЎҚ', (t) async {
    final f = _Fake();
    await _pump(t, f);
    expect(f.calls.single.$1, 'adminGetFamilyNetworkSettings');
    expect(f.calls.single.$2, isEmpty);
    expect(find.text('Оила тармоғи: чегаралар'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const ValueKey('fnl_version'))).data, '(версия 7)');
    expect(_field(t, 'fnl_messages'), '50');
    expect(_field(t, 'fnl_photos_message'), '300');
    expect(_field(t, 'fnl_photos_person'), '50');
    expect(find.byType(Switch), findsNothing, reason: 'босқичлар бу ерда бошқарилмайди');
    expect(find.textContaining('public'), findsNothing);
    expect(_saveEnabled(t), isFalse, reason: 'сабаб йўқ');
  });

  testWidgets('сақлаш: settings айнан қайтади, фақат limits ўзгаради; expectedVersion ва сабаб', (t) async {
    final f = _Fake();
    await _pump(t, f);
    await t.enterText(find.byKey(const ValueKey('fnl_messages')), '80');
    await t.enterText(find.byKey(const ValueKey('fnl_reason')), 'аб');
    await t.pump();
    expect(_saveEnabled(t), isFalse, reason: 'сабаб 3 белгидан кам');
    await t.enterText(find.byKey(const ValueKey('fnl_reason')), '  Спам кўпайди  ');
    await t.pump();
    expect(_saveEnabled(t), isTrue);
    await t.tap(find.byKey(const ValueKey('fnl_save')));
    await t.pumpAndSettle();
    final sent = f.sets.single;
    expect(sent.keys.toSet(), {'settings', 'expectedVersion', 'reason'});
    expect(sent['expectedVersion'], 7);
    expect(sent['reason'], 'Спам кўпайди');
    final expected = _settings()..['limits'] = {'photosPerMessage': 300, 'photosPerPerson': 50, 'messagesPerDayMax': 80};
    expect(sent['settings'], expected, reason: 'бошқа калитлар (stages ва ҳ.к.) айнан сервер қайтаргандек');
    expect(_msg(t), 'Сақланди: версия 8.');
    expect(f.gets, 2, reason: 'сақлагач қайта юклайди');
    expect(t.widget<Text>(find.byKey(const ValueKey('fnl_version'))).data, '(версия 8)');
    expect(_field(t, 'fnl_messages'), '80');
    expect(_field(t, 'fnl_reason'), '');
  });

  testWidgets('чегара: хабар 1…1000, расм 1…2000 — хато матни ва «Сақлаш» ўчиқ', (t) async {
    final f = _Fake();
    await _pump(t, f);
    await t.enterText(find.byKey(const ValueKey('fnl_reason')), 'синов');
    for (final (v, ok) in [('0', false), ('1001', false), ('', false), ('1', true), ('1000', true)]) {
      await t.enterText(find.byKey(const ValueKey('fnl_messages')), v);
      await t.pump();
      expect(_saveEnabled(t), ok, reason: 'messagesPerDayMax=$v');
      expect(_fieldError(t, 'fnl_messages'), ok ? isNull : 'Бутун сон киритинг: 1–1000.');
    }
    await t.enterText(find.byKey(const ValueKey('fnl_photos_message')), '2001');
    await t.pump();
    expect(_fieldError(t, 'fnl_photos_message'), 'Бутун сон киритинг: 1–2000.');
    expect(_saveEnabled(t), isFalse);
    await t.enterText(find.byKey(const ValueKey('fnl_photos_message')), '2000');
    await t.enterText(find.byKey(const ValueKey('fnl_photos_person')), '0');
    await t.pump();
    expect(_fieldError(t, 'fnl_photos_person'), 'Бутун сон киритинг: 1–2000.');
    expect(_saveEnabled(t), isFalse);
    expect(f.sets, isEmpty);
  });

  testWidgets('ўзгариш йўқ: сервер changed:false → «Ўзгариш йўқ.»', (t) async {
    final f = _Fake();
    await _pump(t, f);
    await t.enterText(find.byKey(const ValueKey('fnl_reason')), 'синов');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('fnl_save')));
    await t.pumpAndSettle();
    expect(f.sets, hasLength(1));
    expect(_msg(t), 'Ўзгариш йўқ.');
  });

  testWidgets('версия зиддияти: огоҳлантириш + «Янгилаш»; янгилангунча сақлаш ўчиқ, киритилган қиймат йўқолмайди', (t) async {
    final f = _Fake(
      setError: const AdminCallableException('failed-precondition', 'FAMILY_VERSION_CONFLICT', 'x',
          details: {'code': 'FAMILY_VERSION_CONFLICT', 'version': 9}),
    );
    await _pump(t, f);
    await t.enterText(find.byKey(const ValueKey('fnl_messages')), '80');
    await t.enterText(find.byKey(const ValueKey('fnl_reason')), 'синов');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('fnl_save')));
    await t.pumpAndSettle();
    expect(_msg(t), contains('бошқа админ ўзгартирган'));
    expect(_msg(t), contains('версия 9'));
    expect(find.byKey(const ValueKey('fnl_conflict_reload')), findsOneWidget);
    expect(_field(t, 'fnl_messages'), '80', reason: 'админ ёзгани ўчмайди');
    expect(_saveEnabled(t), isFalse, reason: 'эски версия устига қайта юборилмайди');
    expect(f.gets, 1);
    await t.tap(find.byKey(const ValueKey('fnl_conflict_reload')));
    await t.pumpAndSettle();
    expect(f.gets, 2);
    expect(t.widget<Text>(find.byKey(const ValueKey('fnl_version'))).data, '(версия 9)');
    expect(_field(t, 'fnl_messages'), '70', reason: 'сервердаги янги қиймат');
    expect(find.byKey(const ValueKey('fnl_conflict_reload')), findsNothing);
  });

  testWidgets('FAMILY_SETTINGS_INVALID: тушунарли матн + сервер рўйхати; рухсат йўқ', (t) async {
    final f = _Fake(
      setError: const AdminCallableException('invalid-argument', 'FAMILY_SETTINGS_INVALID', 'x',
          details: {'code': 'FAMILY_SETTINGS_INVALID', 'errors': ['LIMITS_INVALID limits']}),
    );
    await _pump(t, f);
    await t.enterText(find.byKey(const ValueKey('fnl_reason')), 'синов');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('fnl_save')));
    await t.pumpAndSettle();
    expect(_msg(t), 'Сервер қийматларни қабул қилмади: LIMITS_INVALID limits');
    expect(_saveEnabled(t), isTrue, reason: 'тузатиб қайта юбориш мумкин');

    f.setError = const AdminCallableException('permission-denied', 'FAMILY_PERMISSION_DENIED', 'x');
    await t.tap(find.byKey(const ValueKey('fnl_save')));
    await t.pumpAndSettle();
    expect(_msg(t), 'Рухсат йўқ (фақат admin/superadmin).');
  });

  testWidgets('юклаш хатоси → матн ва «Янгилаш»; ҳали сақланмаган созлама → изоҳ, версия 0', (t) async {
    await _pump(t, _Fake(failGet: true));
    expect(find.byKey(const ValueKey('fnl_load_error')), findsOneWidget);
    expect(find.byKey(const ValueKey('fnl_save')), findsNothing);
  });

  testWidgets('ҳали сақланмаган созлама: изоҳ, expectedVersion 0', (t) async {
    final f = _Fake(exists: false);
    await _pump(t, f);
    expect(find.byKey(const ValueKey('fnl_not_saved')), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('fnl_messages')), '60');
    await t.enterText(find.byKey(const ValueKey('fnl_reason')), 'Биринчи созлаш');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('fnl_save')));
    await t.pumpAndSettle();
    expect(f.sets.single['expectedVersion'], 0);
  });

  testWidgets('3 тил: лотин ва рус', (t) async {
    await _pump(t, _Fake(), lang: 'uz_Latn');
    expect(find.text("Oila tarmog'i: chegaralar"), findsOneWidget);
    await t.tap(find.text('Рус'));
    await t.pumpAndSettle();
    expect(find.text('Семейная сеть: лимиты'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('fnl_messages')), '0');
    await t.pump();
    expect(_fieldError(t, 'fnl_messages'), 'Введите целое число: 1–1000.');
    for (final k in ['title', 'intro', 'messages', 'photosMessage', 'photosPerson', 'reason', 'conflict', 'invalid', 'denied']) {
      final all = [for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) familyNetworkLimitsText(l, k)];
      expect(all.toSet().length, 3, reason: k);
    }
  });

  group('админ панел бўлими (манба матни — admin_shell `dart:html` импорт қилади)', () {
    final src = File('lib/features/admin_web/screens/admin_shell.dart').readAsStringSync().replaceAll('\r\n', '\n');

    test('мавжуд «Фойдаланувчилар ва созламалар» гуруҳида, admin + superadmin (`users`)', () {
      final i = src.indexOf("label: 'Оила тармоғи: чегаралар',");
      expect(i, greaterThan(0));
      final block = src.substring(src.lastIndexOf('_AdminSection(', i), src.indexOf('\n    ),', i));
      expect(block, contains("group: 'Фойдаланувчилар ва созламалар',"));
      expect(block, contains('access: _SectionAccess.users,'));
    });

    test('бўлим номи → FamilyNetworkLimitsAdminScreen', () {
      final i = src.indexOf("if (section.label == 'Оила тармоғи: чегаралар') {");
      expect(i, greaterThan(0));
      expect(src.substring(i, src.indexOf('}', i)), contains('return const FamilyNetworkLimitsAdminScreen();'));
      expect(src, contains("import 'family_network_limits_admin_screen.dart';"));
    });
  });
}
