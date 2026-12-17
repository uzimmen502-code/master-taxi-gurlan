// Эга 2026-12-17: «ёши ва жинсини киритишни мажбурий қил» — рўйхатдан ўтган фойдаланувчида туғилган сана ёки жинс
// бўш бўлса, бош саҳифада ёпиб бўлмайдиган «ёш ва жинс» ойнаси. Меҳмонга — йўқ.
import 'dart:async';
import 'dart:io';

import 'package:ava_gurlan/features/profile/controllers/profile_controller.dart';
import 'package:ava_gurlan/features/profile/widgets/profile_required_sheet.dart';
import 'package:ava_gurlan/models/user_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeWriter implements ProfileGateWriter {
  final calls = <String>[];
  Object? genderError;
  Object? birthError;
  Completer<void>? hold;

  @override
  Future<void> setGender(String uid, String gender) async {
    calls.add('gender:$uid:$gender');
    if (genderError != null) throw genderError!;
  }

  @override
  Future<void> setBirthDate(String uid, String birthDate) async {
    calls.add('birth:$uid:$birthDate');
    if (hold != null) await hold!.future;
    if (birthError != null) throw birthError!;
  }
}

const _phone = '998901234567';

void main() {
  group('дарвоза: profileGateNeedFor', () {
    test('сана бўш — сана сўралади, жинс бор — сўралмайди', () {
      final n = profileGateNeedFor(hasUser: true, phoneDigits: _phone, birthDate: '', genderSet: true);
      expect(n, const ProfileGateNeed(birthDate: true, gender: false));
      expect(n.any, isTrue);
    });
    test('сана null (майдон йўқ) — сана сўралади', () {
      expect(profileGateNeedFor(hasUser: true, phoneDigits: _phone, birthDate: null, genderSet: true).birthDate, isTrue);
    });
    test('жинс бўш — жинс сўралади, сана бор — сўралмайди', () {
      final n = profileGateNeedFor(hasUser: true, phoneDigits: _phone, birthDate: '15.03.1971', genderSet: false);
      expect(n, const ProfileGateNeed(birthDate: false, gender: true));
    });
    test('иккаласи бўш — иккаласи', () {
      expect(profileGateNeedFor(hasUser: true, phoneDigits: _phone, birthDate: ' ', genderSet: false), ProfileGateNeed.both);
    });
    test('иккаласи бор — ойна йўқ', () {
      final n = profileGateNeedFor(hasUser: true, phoneDigits: _phone, birthDate: '15.03.1971', genderSet: true);
      expect(n, ProfileGateNeed.none);
      expect(n.any, isFalse);
    });
    test('эски Timestamp сана (сатр эмас) — киритилган деб ҳисобланади', () {
      expect(profileGateNeedFor(hasUser: true, phoneDigits: _phone, birthDate: DateTime(1990), genderSet: true).any, isFalse);
    });
    test('меҳмон (телефонсиз ёки қисқа рақам) — ҳеч қачон', () {
      expect(profileGateNeedFor(hasUser: true, phoneDigits: '', birthDate: '', genderSet: false), ProfileGateNeed.none);
      expect(profileGateNeedFor(hasUser: true, phoneDigits: '12345678', birthDate: '', genderSet: false), ProfileGateNeed.none);
    });
    test('users ҳужжати юкланмаган — сўралмайди', () {
      expect(profileGateNeedFor(hasUser: false, phoneDigits: _phone, birthDate: '', genderSet: false), ProfileGateNeed.none);
    });
  });

  group('UserModel.genderSet', () {
    test('қўлда яратилган модел — true (ойна чиқмайди)', () {
      expect(const UserModel(id: 'x').genderSet, isTrue);
    });
    test('fromDoc: фақат male/female белгиланган ҳисобланади (майдон йўқ — эски сукут male, лекин genderSet false)', () {
      final src = File('lib/models/user_model.dart').readAsStringSync();
      expect(src.contains("genderSet: d['gender'] == 'male' || d['gender'] == 'female'"), isTrue);
    });
  });

  group('текширув: validateProfileGateInput (онбординг қоидаси)', () {
    String? v({ProfileGateNeed need = ProfileGateNeed.both, String gender = 'female', String birth = '15.05.1995'}) =>
        validateProfileGateInput(need: need, gender: gender, birthDate: birth);

    test('тўғри — ўтади', () => expect(v(), isNull));
    test('жинс керак, танланмаган — ob_err_gender', () => expect(v(gender: ''), 'ob_err_gender'));
    test('жинс керак эмас — бўш бўлса ҳам ўтади', () {
      expect(v(need: const ProfileGateNeed(birthDate: true, gender: false), gender: ''), isNull);
    });
    test('сана бўш — ob_err_birth_required', () => expect(v(birth: '  '), 'ob_err_birth_required'));
    test('келажак ва 1900 дан олдин — ob_birth_invalid_format; чегара 01.01.1900 ва бугун — ўтади', () {
      final now = DateTime.now();
      final tomorrow = DateTime(now.year, now.month, now.day + 1);
      expect(v(birth: '${tomorrow.day}.${tomorrow.month}.${tomorrow.year}'), 'ob_birth_invalid_format');
      expect(v(birth: '31.12.1899'), 'ob_birth_invalid_format');
      expect(v(birth: '01.01.1900'), isNull);
      expect(v(birth: '${now.day}.${now.month}.${now.year}'), isNull);
      expect(v(birth: '31.02.2000'), 'ob_birth_invalid_format');
    });
    test('сана керак эмас — текширилмайди', () {
      expect(v(need: const ProfileGateNeed(birthDate: false, gender: true), birth: ''), isNull);
    });
  });

  group('сақлаш: saveProfileGate (мавжуд ёзиш йўллари)', () {
    test('иккаласи керак — аввал жинс, кейин сана', () async {
      final w = _FakeWriter();
      final r = await saveProfileGate(
          writer: w, uid: _phone, need: ProfileGateNeed.both, gender: 'male', birthDate: ' 15.05.1995 ');
      expect(r, isNull);
      expect(w.calls, ['gender:$_phone:male', 'birth:$_phone:15.05.1995']);
    });
    test('фақат сана керак — жинс ЁЗИЛМАЙДИ (бир марта белгиланади, кейин админ орқали)', () async {
      final w = _FakeWriter();
      final r = await saveProfileGate(
          writer: w,
          uid: _phone,
          need: const ProfileGateNeed(birthDate: true, gender: false),
          gender: 'female',
          birthDate: '15.05.1995');
      expect(r, isNull);
      expect(w.calls, ['birth:$_phone:15.05.1995']);
    });
    test('нотўғри киритма — ҳеч нарса ёзилмайди', () async {
      final w = _FakeWriter();
      expect(await saveProfileGate(writer: w, uid: _phone, need: ProfileGateNeed.both, gender: '', birthDate: ''),
          'ob_err_gender');
      expect(w.calls, isEmpty);
    });
    test('сана серверда аллақачон бор (birth_date_locked) — тўлдирилган деб ҳисобланади', () async {
      final w = _FakeWriter()..birthError = StateError('birth_date_locked');
      expect(
          await saveProfileGate(
              writer: w,
              uid: _phone,
              need: const ProfileGateNeed(birthDate: true, gender: false),
              gender: '',
              birthDate: '15.05.1995'),
          isNull);
    });
    test('ёзиш хатоси (rules/тармоқ) — pgate_save_failed (стек фойдаланувчига чиқмайди)', () async {
      final w = _FakeWriter()..genderError = Exception('permission-denied');
      expect(
          await saveProfileGate(
              writer: w, uid: _phone, need: ProfileGateNeed.both, gender: 'male', birthDate: '15.05.1995'),
          'pgate_save_failed');
      expect(w.calls, ['gender:$_phone:male'], reason: 'жинс йиқилса сана ёзилмайди');
    });
    test('осилиб қолган ёзув — вақт тугаса pgate_save_failed', () async {
      final w = _FakeWriter()..hold = Completer<void>();
      expect(
          await saveProfileGate(
              writer: w,
              uid: _phone,
              need: const ProfileGateNeed(birthDate: true, gender: false),
              gender: '',
              birthDate: '15.05.1995',
              timeout: const Duration(milliseconds: 20)),
          'pgate_save_failed');
    });
  });

  group('варақ: ёпиб бўлмайди, сақланса ёпилади', () {
    Future<_FakeWriter> pump(WidgetTester t, {ProfileGateNeed need = ProfileGateNeed.both, String gender = ''}) async {
      final w = _FakeWriter();
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey('open'),
                onPressed: () async {
                  final saved =
                      await showProfileRequiredSheet(ctx, uid: _phone, need: need, currentGender: gender, writer: w);
                  w.calls.add('result:$saved');
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.byKey(const ValueKey('open')));
      await t.pumpAndSettle();
      return w;
    }

    testWidgets('«орқага» ва ташқарига босиш ёпмайди; бўш сақлаш — хато', (t) async {
      final w = await pump(t);
      expect(find.byKey(const ValueKey('pgate_sheet')), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('pgate_sheet')), findsOneWidget);
      await t.tapAt(const Offset(10, 10));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('pgate_sheet')), findsOneWidget);
      // «Кейинроқ» йўқ.
      expect(find.text('tour_btn_later'), findsNothing);
      await t.tap(find.byKey(ProfileRequiredSheet.saveKey));
      await t.pumpAndSettle();
      expect(find.byKey(ProfileRequiredSheet.errorKey), findsOneWidget);
      expect(find.text('ob_err_gender'), findsOneWidget);
      expect(w.calls, isEmpty);
    });

    testWidgets('жинс + сана киритилиб сақланса — ёзилади ва ёпилади', (t) async {
      final w = await pump(t);
      await t.tap(find.byKey(ProfileRequiredSheet.genderKey('female')));
      await t.enterText(find.byKey(ProfileRequiredSheet.birthFieldKey), '15051995');
      await t.pump();
      expect(find.text('15.05.1995'), findsOneWidget, reason: 'КК.ОО.ЙЙЙЙ формати');
      await t.tap(find.byKey(ProfileRequiredSheet.saveKey));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('pgate_sheet')), findsNothing);
      expect(w.calls, ['gender:$_phone:female', 'birth:$_phone:15.05.1995', 'result:true']);
    });

    testWidgets('жинс бор — кўрсатилади, ўзгармайди; фақат сана сўралади', (t) async {
      final w = await pump(t, need: const ProfileGateNeed(birthDate: true, gender: false), gender: 'male');
      expect(find.byKey(const ValueKey('pgate_gender_locked')), findsOneWidget);
      await t.tap(find.byKey(ProfileRequiredSheet.genderKey('female')));
      await t.enterText(find.byKey(ProfileRequiredSheet.birthFieldKey), '01.01.1980');
      await t.tap(find.byKey(ProfileRequiredSheet.saveKey));
      await t.pumpAndSettle();
      expect(w.calls, ['birth:$_phone:01.01.1980', 'result:true']);
    });

    testWidgets('фақат жинс керак — сана майдони йўқ', (t) async {
      await pump(t, need: const ProfileGateNeed(birthDate: false, gender: true));
      expect(find.byKey(ProfileRequiredSheet.birthFieldKey), findsNothing);
    });
  });

  group('профил: календардан келган КК.ОО.ЙЙЙЙ сана қабул қилинади (bug 2026-12-17)', () {
    final now = DateTime(2026, 12, 17);
    test('КК.ОО.ЙЙЙЙ ва эски ЙЙЙЙ-ОО-КК — ўтади', () {
      expect(ProfileController.isValidProfileBirthDate('15.03.1971', now: now), isTrue);
      expect(ProfileController.isValidProfileBirthDate('1971-03-15', now: now), isTrue);
    });
    test('келажак, 1920 дан олдин, нотўғри кун — ўтмайди', () {
      expect(ProfileController.isValidProfileBirthDate('18.12.2026', now: now), isFalse);
      expect(ProfileController.isValidProfileBirthDate('31.12.1919', now: now), isFalse);
      expect(ProfileController.isValidProfileBirthDate('31.02.2000', now: now), isFalse);
      expect(ProfileController.isValidProfileBirthDate('', now: now), isFalse);
    });
  });
}
