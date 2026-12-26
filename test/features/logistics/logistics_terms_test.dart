// AVA Почта — жўнатиш шартлари (эга тасдиқлаган матн, 2026-12-17):
//   - матн 3 тилда, uz_Cyrl эга тасдиқлаган матнга АЙНАН тенг (қулф);
//   - матнда фоиз ва энг катта миқдор рақами йўқ (эга: «% / max ёзилмасин»);
//   - «Жўнатиш шартларини ўқидим ва розиман» белгиси МАЖБУРИЙ — белгисиз буюртма юборилмайди;
//   - белги қўйилса `termsAcceptedAt` ва `termsVersion` юборилади (репозиторий тўлови ҳам);
//   - ҳавола шартлар варағини очади.
//
//   flutter test test/features/logistics/logistics_terms_test.dart
//
// Локализация делегати атайлаб йўқ: `context.tr(key)` калитнинг ўзини қайтаради.

import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/logistics/data/logistics_repository.dart';
import 'package:ava_gurlan/features/logistics/domain/logistics_models.dart';
import 'package:ava_gurlan/features/logistics/screens/logistics_send_screen.dart';
import 'package:ava_gurlan/features/logistics/widgets/logistics_terms_sheet.dart';
import 'package:ava_gurlan/models/geo_area.dart';
import 'package:ava_gurlan/repositories/service_config_repository.dart';

/// Эга тасдиқлаган uz_Cyrl матн (2026-12-17) — ўзгартириш фақат эга қарори ва янги версия билан.
const _approvedCyrl = <String, String>{
  'logistics_terms_title': 'AVA Почта — жўнатиш шартлари',
  'logistics_terms_p1':
      "AVA жўнатмангизни AVA'да рўйхатдан ўтган курьерлар орқали етказишни ташкил қилади. Хизмат фақат очиқ туманлар орасида ишлайди.",
  'logistics_terms_p2':
      'Нарх зона ва вазн бўйича ҳисобланади. Ҳақиқий вазн ва ҳажм вазнидан (бўйи × эни × баландлиги, см ÷ 6000) қайси бири катта бўлса, ўшаси олинади. Нарх буюртма пайтида қотирилади.',
  'logistics_terms_p3':
      "Тўлов олдиндан қилинади ва AVA'да сақлаб турилади. Қабул қилувчи етказиш кодини айтгандан кейин курьерларга ўтказилади.",
  'logistics_terms_p4':
      'Жўнатма ичидаги нарса, унинг вазни ва ўлчами ҳақида тўғри маълумот беринг ва жўнатмани яхши қадоқланг. Қуйидагиларни юбориш тақиқланади: қурол ва ўқ-дори; портловчи ва ёнувчи моддалар; гиёҳванд моддалар; нақд пул, қимматбаҳо металл ва тошлар; тирик ҳайвонлар; тез бузиладиган озиқ-овқат; қонун тақиқлаган бошқа нарсалар.',
  'logistics_terms_p5':
      'Жўнатма қийматини кўрсатишингиз мумкин. Унинг ҳақи ва энг катта миқдори тўловдан олдин кўрсатилади.',
  'logistics_terms_p6':
      'Жўнатма йўқолса, сизга кўрсатилган қиймати тўланади. Уни жўнатмани йўқотган курьер тўлайди. Етказиш ҳақи қайтарилмайди.',
  'logistics_terms_p7':
      'Курьер жўнатмани олгунча буюртмани бекор қилсангиз, маблағ AVA ҳисобингизга тўлиқ қайтади. Курьер олгандан кейин бекор қилиб бўлмайди.',
  'logistics_terms_p8': 'Жўнатувчи, қабул қилувчи ва курьер телефонлари фақат шу жўнатмани етказиш учун кўрсатилади.',
  'logistics_terms_p9': "Муаммо бўлса, AVA'га мурожаат қилинг.",
  'logistics_terms_accept': 'Жўнатиш шартларини ўқидим ва розиман',
};

const _langs = ['uz_Cyrl', 'uz_Latn', 'ru'];

Map<String, dynamic> _lang(String lang) =>
    json.decode(File('assets/lang/$lang.json').readAsStringSync()) as Map<String, dynamic>;

Widget _app(Widget child) => MaterialApp(theme: AppTheme.light, home: child);

class _CreateCall {
  _CreateCall(this.termsAcceptedAt, this.termsVersion);
  final DateTime? termsAcceptedAt;
  final String? termsVersion;
}

class _FakeRepo implements LogisticsRepository {
  final List<_CreateCall> created = [];

  @override
  String newRequestId() => 'req-test-0001';

  @override
  Future<LogisticsQuote> quote({
    required LogisticsPoint origin,
    required LogisticsPoint destination,
    required List<ParcelSpec> parcels,
  }) async =>
      LogisticsQuote.fromMap({
        'tariffVersion': 7,
        'total': 25000,
        'parcels': [
          {'customerPrice': 25000}
        ],
      });

  /// Фақат юборилган майдонлар текширилади — жавоб хато (экран шу ерда қолади, навигация йўқ).
  @override
  Future<CreateOrderResult> createOrder({
    required String clientRequestId,
    required LogisticsPoint origin,
    required LogisticsPoint destination,
    required List<ParcelSpec> parcels,
    required String recipientName,
    required String recipientPhone,
    String note = '',
    DateTime? termsAcceptedAt,
    String? termsVersion,
    RecipientPin? recipientLocation,
    RecipientPin? senderLocation,
  }) async {
    created.add(_CreateCall(termsAcceptedAt, termsVersion));
    throw const LogisticsException('unavailable', 'test_stop', 'test');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeGeo implements ServiceConfigRepository {
  @override
  Future<List<GeoRegion>> fetchRegions({bool activeOnly = true}) async =>
      const [GeoRegion(id: 'xorazm', name: 'Xorazm'), GeoRegion(id: 'toshkent_shahri', name: 'Toshkent')];

  @override
  Future<List<GeoDistrict>> fetchDistricts(String regionId, {bool activeOnly = true}) async => switch (regionId) {
        'xorazm' => const [GeoDistrict(id: 'gurlan', regionId: 'xorazm', name: 'Gurlan')],
        'toshkent_shahri' => const [GeoDistrict(id: 'chilonzor', regionId: 'toshkent_shahri', name: 'Chilonzor')],
        _ => const [],
      };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ── Репозиторий тўлови (FirebaseFunctions сохтаси) ──────────────────────

class _FakeResult<T> extends Fake implements HttpsCallableResult<T> {
  _FakeResult(this._data);
  final Object? _data;
  @override
  T get data => _data as T;
}

class _FakeCallable extends Fake implements HttpsCallable {
  _FakeCallable(this.name, this.fns);
  final String name;
  final _FakeFunctions fns;

  @override
  Future<HttpsCallableResult<T>> call<T>([dynamic parameters]) async {
    fns.calls.add((name, Map<String, dynamic>.from(parameters as Map)));
    return _FakeResult<T>(const {'orderId': 'O1', 'shipmentIds': ['S1']});
  }
}

class _FakeFunctions extends Fake implements FirebaseFunctions {
  final calls = <(String, Map<String, dynamic>)>[];

  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) => _FakeCallable(name, this);
}

class _FakeDb extends Fake implements FirebaseFirestore {}

void main() {
  group('Шартлар матни', () {
    test('версия ва калитлар', () {
      expect(kLogisticsTermsVersion, 'logistics_terms_v1_2026-12-17');
      expect(kLogisticsTermsTitleKey, 'logistics_terms_title');
      expect(kLogisticsTermsPointKeys, [for (var i = 1; i <= 9; i += 1) 'logistics_terms_p$i']);
    });

    test('uz_Cyrl — эга тасдиқлаган матнга АЙНАН тенг', () {
      final m = _lang('uz_Cyrl');
      for (final e in _approvedCyrl.entries) {
        expect(m[e.key], e.value, reason: e.key);
      }
    });

    test('ҳамма калит 3 тилда бор ва бўш эмас; 9 банд; divisor 6000 учала тилда', () {
      const keys = [
        'logistics_terms_title',
        ...kLogisticsTermsPointKeys,
        'logistics_terms_accept',
        'logistics_terms_required',
      ];
      for (final lang in _langs) {
        final m = _lang(lang);
        for (final k in keys) {
          expect((m[k] ?? '').toString().trim(), isNotEmpty, reason: '$lang: $k');
        }
        expect(m['logistics_terms_title'].toString(), startsWith('AVA '), reason: lang);
        expect(m['logistics_terms_p2'].toString(), contains('÷ 6000'), reason: lang);
        expect(m.keys.where((k) => k.startsWith('logistics_terms_p')).length, 9, reason: lang);
      }
    });

    test('матнда фоиз ва энг катта миқдор рақами йўқ («1 %», «50 000 000»)', () {
      for (final lang in _langs) {
        final m = _lang(lang);
        final all = [for (final k in [kLogisticsTermsTitleKey, ...kLogisticsTermsPointKeys]) m[k].toString()].join(' ');
        // Оддий, бўлинмас ва тор бўлинмас бўш жойлар олиб ташланади — «50 000 000» ҳар қандай ёзилишда ушланади.
        final compact = all.replaceAll(RegExp(r'[\s  ]'), '');
        expect(all.contains('1 %'), isFalse, reason: lang);
        expect(compact.contains('%'), isFalse, reason: lang);
        expect(compact.contains('50000000'), isFalse, reason: lang);
      }
    });

    // Эга 2026-12-18 («тузат»): ru матнида илованинг қолган қисми каби «посылка»; «горючие» эмас —
    // «легковоспламеняющиеся». Маъно uz_Cyrl билан бир хил.
    test('ru — «посылка» ва «легковоспламеняющиеся» («отправление», «горючие» йўқ)', () {
      final m = _lang('ru');
      final keys = [kLogisticsTermsTitleKey, ...kLogisticsTermsPointKeys, 'logistics_terms_accept', 'logistics_terms_required'];
      for (final k in keys) {
        final v = m[k].toString().toLowerCase();
        expect(v.contains('отправлени'), isFalse, reason: k);
        expect(v.contains('горюч'), isFalse, reason: k);
      }
      for (final k in const ['logistics_terms_p1', 'logistics_terms_p4', 'logistics_terms_p5', 'logistics_terms_p6',
          'logistics_terms_p7', 'logistics_terms_p8']) {
        expect(m[k].toString().contains('посылк'), isTrue, reason: k);
      }
      expect(m['logistics_terms_p4'].toString(), contains('взрывчатые и легковоспламеняющиеся вещества'));
    });
  });

  group('Жўнатиш формаси — мажбурий белги', () {
    Future<void> pick(WidgetTester tester, int dropdown, String text) async {
      final f = find.byType(DropdownButtonFormField<String>).at(dropdown);
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
    }

    Future<void> enter(WidgetTester tester, String label, String v) async {
      final f = find.widgetWithText(TextField, label);
      await tester.ensureVisible(f.first);
      await tester.enterText(f.first, v);
    }

    Future<void> tapText(WidgetTester tester, String text) async {
      final f = find.text(text);
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Future<void> tapKey(WidgetTester tester, String key) async {
      final f = find.byKey(ValueKey(key));
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    bool checked(WidgetTester tester) =>
        tester.widget<Checkbox>(find.byKey(const ValueKey('logistics-terms-check'))).value == true;

    /// Форма тўлиқ тўлдирилади ва нарх олинади («Буюртма бериш» тугмаси чиқади).
    Future<_FakeRepo> openFilled(WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 2800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _FakeRepo();
      await tester.pumpWidget(_app(LogisticsSendScreen(
        ownerId: 'U1',
        repository: repo,
        geoRepository: _FakeGeo(),
        senderArea: const GeoArea(regionId: 'xorazm', districtId: 'gurlan'),
      )));
      await tester.pumpAndSettle();
      await pick(tester, 2, 'Toshkent');
      await pick(tester, 3, 'Chilonzor');
      await enter(tester, 'logistics_weight_g', '800');
      await enter(tester, 'logistics_length_cm', '20');
      await enter(tester, 'logistics_width_cm', '15');
      await enter(tester, 'logistics_height_cm', '10');
      await enter(tester, 'logistics_declared_value', '150000');
      await enter(tester, 'logistics_recipient_name', 'Olim aka');
      await enter(tester, 'logistics_recipient_phone', '+998 90 555 66 77');
      await tester.pump();
      await tapText(tester, 'logistics_get_quote');
      expect(find.text('logistics_place_order'), findsOneWidget);
      return repo;
    }

    testWidgets('белгисиз — хато матни, буюртма юборилмайди; белги қўйилгач — хато йўқолади', (tester) async {
      final repo = await openFilled(tester);
      expect(find.text('logistics_terms_accept'), findsOneWidget);
      expect(checked(tester), isFalse, reason: 'белги олдиндан қўйилмайди');

      await tapText(tester, 'logistics_place_order');
      expect(find.text('logistics_terms_required'), findsOneWidget);
      expect(repo.created, isEmpty);

      await tapKey(tester, 'logistics-terms-check');
      expect(checked(tester), isTrue);
      expect(find.text('logistics_terms_required'), findsNothing);
    });

    testWidgets('белги қўйилса — termsAcceptedAt ва termsVersion юборилади', (tester) async {
      final repo = await openFilled(tester);
      final before = DateTime.now();
      // Матнни босиш ҳам белгини алмаштиради.
      await tapText(tester, 'logistics_terms_accept');
      expect(checked(tester), isTrue);
      await tapText(tester, 'logistics_place_order');
      expect(repo.created, hasLength(1));
      final call = repo.created.single;
      expect(call.termsVersion, kLogisticsTermsVersion);
      expect(call.termsAcceptedAt, isNotNull);
      expect(call.termsAcceptedAt!.isBefore(before.subtract(const Duration(seconds: 1))), isFalse);
    });

    testWidgets('белги олиб ташланса — яна юборилмайди', (tester) async {
      final repo = await openFilled(tester);
      await tapKey(tester, 'logistics-terms-check');
      await tapKey(tester, 'logistics-terms-check');
      expect(checked(tester), isFalse);
      await tapText(tester, 'logistics_place_order');
      expect(find.text('logistics_terms_required'), findsOneWidget);
      expect(repo.created, isEmpty);
    });

    testWidgets('ҳавола шартлар варағини очади: сарлавҳа + 9 банд, «Ёпиш» ёпади, белги ўзгармайди', (tester) async {
      await openFilled(tester);
      await tapKey(tester, 'logistics-terms-link');
      expect(find.byKey(const ValueKey('logistics-terms-sheet')), findsOneWidget);
      final sheet = find.byKey(const ValueKey('logistics-terms-sheet'));
      expect(find.descendant(of: sheet, matching: find.text('logistics_terms_title')), findsOneWidget);
      for (final k in kLogisticsTermsPointKeys) {
        expect(find.descendant(of: sheet, matching: find.text(k)), findsOneWidget, reason: k);
      }
      await tester.tap(find.byKey(const ValueKey('logistics-terms-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('logistics-terms-sheet')), findsNothing);
      expect(checked(tester), isFalse, reason: 'варақни ўқиш розилик эмас');
    });
  });

  group('Репозиторий тўлови', () {
    Future<Map<String, dynamic>> send({DateTime? at, String? version}) async {
      final fns = _FakeFunctions();
      final repo = LogisticsRepository(firestore: _FakeDb(), demandFunctions: fns, escrowFunctions: fns);
      await repo.createOrder(
        clientRequestId: 'req-test-0001',
        origin: const LogisticsPoint(regionId: 'xorazm', districtId: 'gurlan'),
        destination: const LogisticsPoint(regionId: 'toshkent_shahri', districtId: 'chilonzor'),
        parcels: const [],
        recipientName: 'Olim aka',
        recipientPhone: '998905556677',
        termsAcceptedAt: at,
        termsVersion: version,
      );
      expect(fns.calls.single.$1, 'createLogisticsOrder');
      return fns.calls.single.$2;
    }

    test('termsAcceptedAt (UTC ISO) ва termsVersion юборилади', () async {
      final p = await send(at: DateTime.utc(2026, 12, 17, 10, 30), version: kLogisticsTermsVersion);
      expect(p['termsAcceptedAt'], '2026-12-17T10:30:00.000Z');
      expect(p['termsVersion'], 'logistics_terms_v1_2026-12-17');
    });

    test('берилмаса — майдонлар юборилмайди', () async {
      final p = await send();
      expect(p.containsKey('termsAcceptedAt'), isFalse);
      expect(p.containsKey('termsVersion'), isFalse);
      expect((await send(version: '')).containsKey('termsVersion'), isFalse);
    });
  });
}
