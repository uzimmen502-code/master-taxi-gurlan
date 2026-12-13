import 'package:ava_gurlan/features/home/widgets/ava_business_sheet.dart';
import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart';
import 'package:ava_gurlan/features/home/widgets/service_circle_tile.dart';
import 'package:ava_gurlan/features/tutors/data/tutors_repository.dart';
import 'package:ava_gurlan/features/tutors/domain/tutor.dart';
import 'package:ava_gurlan/features/tutors/screens/tutor_form_screen.dart';
import 'package:ava_gurlan/features/tutors/screens/tutor_list_screen.dart';
import 'package:ava_gurlan/features/tutors/screens/tutor_subjects_screen.dart';
import 'package:ava_gurlan/features/tutors/tutor_catalog.dart';
import 'package:ava_gurlan/features/tutors/widgets/tutor_card_tile.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// «Öquv markazlari va repetitorlar» (ega 2026-11-28). Delegatsiz `context.tr(key)` kalitning özini qaytaradi.

TutorCard _card(
  String id, {
  String name = 'Алиев Вали',
  String district = 'gurlan',
  String region = 'xorazm',
  String scope = 'district',
  String mode = 'offline',
  Map<String, int> prices = const {'individualOffline': 50000},
  Map<String, Object?>? telegram,
  int? subs,
  bool hasPhone = false,
}) =>
    TutorCard.tryFromMap(id, {
      'fullName': name,
      'subjects': ['math'],
      'titles': ['phd'],
      'centerKind': 'independent',
      'scope': scope,
      'districtId': district,
      'regionId': region,
      'lessonMode': mode,
      'prices': prices,
      if (telegram != null) 'telegram': telegram,
      'tg': {'subscribers': subs},
      'hasPhone': hasPhone,
    })!;

Widget _app(Widget child) => MaterialApp(home: child);

Future<void> _scrollTo(WidgetTester t, Key key, {double delta = 200}) async {
  await t.scrollUntilVisible(find.byKey(key), delta, scrollable: find.byType(Scrollable).first);
  await t.pump();
}

void main() {
  group('Katalog va modul', () {
    test('fanlar = server SUBJECTS (11, «Abituriyentlarni tayyorlaş» bilan); unvonlar 9', () {
      expect(kTutorSubjects, [
        'math', 'english', 'russian', 'native_lit', 'physics', 'chemistry',
        'biology', 'history', 'geography', 'informatics', 'abiturient',
      ]);
      expect(kTutorTitles.length, 9);
      expect(kTutorPriceKeys, ['individualOnline', 'individualOffline', 'groupOnline', 'groupOffline']);
      expect(kTutorMinPrice, 10000); // ega 2026-11-29 (server MIN_PRICE)
      expect(kTutorMaxPrice, 10000000);
    });
    test('modul `tutors`: kKnownModuleIds, glif/rang, «＋» darvozasi, bosh sahifa kartoçkasi tartibi', () {
      expect(kKnownModuleIds, contains(kTutorsModuleId));
      expect(hasServiceGlyph('tutors'), isTrue);
      expect(kAvaCreateModules[AvaCreateAction.tutor], ['tutors']);
      final ids = homeAdsServicesCardIds(
        isVisible: (id) => id == 'jobs' || id == 'tutors',
        viewerBirthDate: '',
        restaurantsAllowed: false,
      );
      expect(ids, ['ads', 'vacancies', 'tutors']);
      expect(
        homeAdsServicesCardIds(isVisible: (id) => id == 'jobs', viewerBirthDate: '', restaurantsAllowed: false),
        isNot(contains('tutors')),
      );
    });
  });

  group('Model (sof)', () {
    test('kartoçka: buzuq/ism yöq — null; obunaçi yöq — null (0 emas)', () {
      expect(TutorCard.tryFromMap('x', {'fullName': ' '}), isNull);
      final c = _card('a');
      expect(c.subscribers, isNull);
      expect(c.telegram, isNull);
      expect(_card('b', subs: 1532).subscribers, 1532);
      expect(TutorTelegram.fromMap({'url': 'https://evil.example/x'}), isNull);
    });

    test('narx qatorlari: bir xil onlayn/oflayn — bitta; farqli — alohida; guruh ham', () {
      expect(tutorPriceRows(const TutorPrices(individualOnline: 40000, individualOffline: 40000)),
          [(lesson: 'individual', format: 'any', price: 40000)]);
      expect(tutorPriceRows(const TutorPrices(individualOnline: 40000, individualOffline: 50000, groupOffline: 20000)), [
        (lesson: 'individual', format: 'offline', price: 50000),
        (lesson: 'individual', format: 'online', price: 40000),
        (lesson: 'group', format: 'offline', price: 20000),
      ]);
      expect(const TutorPrices(groupOffline: 20000, individualOnline: 40000).min, 20000);
      expect(const TutorPrices().min, 0);
    });

    test('sörov kalitlari server şakli bilan bir xil', () {
      expect(tutorQueryKeys('math', districtId: 'gurlan', regionId: 'xorazm'),
          ['math|d:gurlan', 'math|r:xorazm', 'math|uz', 'math|on']);
      expect(tutorQueryKeys('math', republic: true), ['math|all']);
      expect(tutorQueryKeys('math'), ['math|uz', 'math|on']);
    });

    test('tartib: tuman → viloyat → Respublika → boşqa (onlayn); kun ičida barqaror, kun özgarsa aylanadi', () {
      final cards = [
        _card('far', district: 'nukus', region: 'qq', mode: 'online', prices: const {'individualOnline': 30000}),
        _card('rep', district: 'chilonzor', region: 'toshkent', scope: 'republic'),
        _card('reg', district: 'urganch', region: 'xorazm', scope: 'region'),
        _card('loc1'),
        _card('loc2'),
      ];
      final a = arrangeTutors(cards, dayKey: '2026-11-28', districtId: 'gurlan', regionId: 'xorazm');
      expect(a.sublist(2).map((c) => c.id), ['reg', 'rep', 'far']);
      expect({a[0].id, a[1].id}, {'loc1', 'loc2'});
      expect(arrangeTutors(cards, dayKey: '2026-11-28', districtId: 'gurlan', regionId: 'xorazm').map((c) => c.id),
          a.map((c) => c.id));
      // 30 kun ičida mahalliy ikkovining tartibi kamida bir marta almaşadi (bir xil ödam doim tepada emas).
      final firsts = {
        for (var d = 1; d <= 30; d++)
          arrangeTutors(cards, dayKey: '2026-12-${d.toString().padLeft(2, '0')}', districtId: 'gurlan', regionId: 'xorazm')
              .first
              .id,
      };
      expect(firsts, {'loc1', 'loc2'});
    });

    test('filtr va saralaş: ism qidiruvi, onlayn/oflayn, narx (0 oxirida), obunaçi (null oxirida)', () {
      final cards = [
        _card('a', name: 'Каримова Зулфия', mode: 'online', prices: const {'individualOnline': 60000}, subs: 10),
        _card('b', name: 'Алиев Вали', mode: 'both', prices: const {'individualOnline': 40000, 'groupOffline': 20000}),
        _card('c', name: 'Тошев Анвар', prices: const {'individualOffline': 30000}, subs: 500),
      ];
      List<String> ids(List<TutorCard> l) => [for (final c in l) c.id];
      expect(ids(arrangeTutors(cards, dayKey: 'd', query: 'али')), ['b']);
      expect(ids(arrangeTutors(cards, dayKey: 'd', mode: TutorModeFilter.online)).toSet(), {'a', 'b'});
      expect(ids(arrangeTutors(cards, dayKey: 'd', mode: TutorModeFilter.offline)).toSet(), {'b', 'c'});
      expect(ids(arrangeTutors(cards, dayKey: 'd', sort: TutorSort.price)), ['b', 'c', 'a']);
      expect(ids(arrangeTutors(cards, dayKey: 'd', sort: TutorSort.subscribers)), ['c', 'a', 'b']);
    });

    test('Telegram havolasi (mijoz tekşiruvi = server qoidasi)', () {
      for (final ok in ['', '@math_ustoz', 't.me/math_ustoz', 'https://t.me/math_ustoz', 'https://t.me/+AbCdEf123456', 't.me/joinchat/AbCdEf123456']) {
        expect(tutorTelegramLooksValid(ok), isTrue, reason: ok);
      }
      for (final bad in ['abc', 't.me/+abc', 'https://evil.example/x y', 't.me/1abc']) {
        expect(tutorTelegramLooksValid(bad), isFalse, reason: bad);
      }
    });

    test('sertifikatlar: katalog = server CERTS; buzuq taşlanadi; kartoçka matni', () {
      expect(kTutorCerts.keys.toSet(), {'english', 'russian', 'math', 'native_lit', 'history', 'physics', 'chemistry', 'biology', 'geography'});
      expect(kTutorCerts['english']!['ielts'], ['5.0', '5.5', '6.0', '6.5', '7.0', '7.5', '8.0', '8.5', '9.0']);
      expect(kTutorCerts['english']!['toefl']!.length, 81);
      expect(kTutorCerts['english']!['toefl']!.first, '40');
      expect(kTutorCerts['russian']!.keys, ['torfl', 'cefr']);
      expect(kTutorCerts['math']!['national'], ['A+', 'A', 'B+', 'B', 'C+', 'C']);
      expect(TutorCertificate.listFrom([
        {'subject': 'english', 'type': 'ielts', 'level': '7.5'},
        {'subject': 'english', 'type': 'ielts', 'level': '9.5'},
        {'subject': 'informatics', 'type': 'national', 'level': 'A'},
        'x',
      ]), [const TutorCertificate(subject: 'english', type: 'ielts', level: '7.5')]);
      expect(tutorCertLevelText('ielts', '7.5', 'IELTS'), 'IELTS 7.5');
      expect(tutorCertLevelText('torfl', '2', 'ТРКИ'), 'ТРКИ-2 (B2)');
      expect(tutorCertLevelText('national', 'A+', 'Миллий сертификат'), 'Миллий сертификат A+');
    });

    test('Toşkent kuni kaliti', () {
      expect(tutorDayKey(DateTime.utc(2026, 11, 28, 18, 59)), '2026-11-28');
      expect(tutorDayKey(DateTime.utc(2026, 11, 28, 19, 0)), '2026-11-29');
    });

    test('server xato kodi → lang kaliti; nomaʼlum → umumiy', () {
      expect(tutorErrorKey(FirebaseFunctionsException(message: 'x', code: 'invalid-argument', details: {'code': 'PRICE_REQUIRED'})),
          'tutor_err_price_required');
      expect(tutorErrorKey(FirebaseFunctionsException(message: 'x', code: 'internal', details: {'code': 'WHAT'})), 'tutor_err_generic');
      expect(tutorErrorKey(Exception('net')), 'tutor_err_generic');
    });
  });

  group('Ekranlar', () {
    testWidgets('fanlar: 11 ta, kabinet tugmasi faqat callback bilan', (t) async {
      await t.pumpWidget(_app(const TutorSubjectsScreen()));
      for (final s in kTutorSubjects.take(5)) {
        expect(find.byKey(ValueKey('tutor_subject_$s')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('tutor_open_cabinet')), findsNothing);
      var opened = 0;
      await t.pumpWidget(_app(TutorSubjectsScreen(onOpenCabinet: () => opened++)));
      await t.tap(find.byKey(const ValueKey('tutor_open_cabinet')));
      expect(opened, 1);
    });

    testWidgets('kartoçka: fan bo‘yiça sertifikat qatori («fan · IELTS 7.5»)', (t) async {
      final c = TutorCard.tryFromMap('c1', {
        'fullName': 'Сертификатли Устоз',
        'subjects': ['english'],
        'lessonMode': 'online',
        'scope': 'republic',
        'prices': {'individualOnline': 60000},
        'certificates': [
          {'subject': 'english', 'type': 'ielts', 'level': '7.5'},
        ],
      })!;
      await t.pumpWidget(_app(Scaffold(body: TutorCardTile(card: c))));
      expect(find.byKey(const ValueKey('tutor_cert_c1_english')), findsOneWidget);
      expect(find.text('tutor_subj_english · tutor_cert_ielts 7.5'), findsOneWidget);
    });

    testWidgets('ro‘yxat: Telegram tugmasi faqat havolasi borda; bosilsa t.me oçiladi; obunaçi yöq — «aniqlanmadi»', (t) async {
      final opened = <Uri>[];
      List<String>? keys;
      await t.pumpWidget(_app(TutorListScreen(
        subject: 'math',
        openUrl: (u) async {
          opened.add(u);
          return true;
        },
        load: (k) async {
          keys = k;
          return [
            _card('tg1', name: 'Каналли Устоз', telegram: {'kind': 'public', 'username': 'kanal_ustoz', 'url': 'https://t.me/kanal_ustoz'}),
            _card('np1', name: 'Каналсиз Устоз', hasPhone: false),
          ];
        },
      )));
      await t.pumpAndSettle();
      expect(keys, contains('math|on'));
      expect(find.byKey(const ValueKey('tutor_tg_tg1')), findsOneWidget);
      expect(find.byKey(const ValueKey('tutor_tg_np1')), findsNothing);
      expect(find.text('tutor_subs_unknown'), findsOneWidget); // faqat havolasi borida
      // Тартиб кунлик айланади (tutorDailyRank): баъзи кунлари бу карточка иккинчи бўлиб, тугма 800×600 тест
      // ойнасидан пастда қолади — фойдаланувчи каби аввал кўринадиган жойга айлантирилади.
      await t.ensureVisible(find.byKey(const ValueKey('tutor_tg_tg1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('tutor_tg_tg1')));
      await t.pump();
      expect(opened.single.toString(), 'https://t.me/kanal_ustoz');
    });

    testWidgets('ro‘yxat: havolasiz kartoçka bosilsa — «Telegram kanali hali qöşilmagan»', (t) async {
      await t.pumpWidget(_app(TutorListScreen(
        subject: 'math',
        openUrl: (_) async => true,
        load: (_) async => [_card('np1')],
      )));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('tutor_card_np1')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('tutor_no_telegram')), findsOneWidget);
    });

    testWidgets('ro‘yxat: Respublika çipi `|all` kalit bilan qayta yuklaydi; böş — xabar', (t) async {
      final calls = <List<String>>[];
      await t.pumpWidget(_app(TutorListScreen(subject: 'physics', load: (k) async {
        calls.add(k);
        return const [];
      })));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('tutor_empty')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('tutor_area_republic')));
      await t.pumpAndSettle();
      expect(calls.last, ['physics|all']);
    });

    testWidgets('forma: tekşiruv (fan/narx), oflayn rejimda onlayn narx katagi yöq; saqlaş — server şakli', (t) async {
      Map<String, dynamic>? saved;
      await t.pumpWidget(_app(TutorFormScreen(phone: '998901112233', save: (p) async => saved = p)));
      await t.enterText(find.byKey(const ValueKey('tutor_name')), 'Алиев Вали');
      await _scrollTo(t, const ValueKey('tutor_form_save'));
      await t.tap(find.byKey(const ValueKey('tutor_form_save')));
      await t.pump();
      expect(find.text('tutor_err_subjects_required'), findsOneWidget);
      expect(saved, isNull);

      await _scrollTo(t, const ValueKey('tutor_form_subject_math'), delta: -200);
      await t.tap(find.byKey(const ValueKey('tutor_form_subject_math')));
      await t.pump();
      expect(find.byKey(const ValueKey('tutor_form_price_individualOnline')), findsNothing);
      await _scrollTo(t, const ValueKey('tutor_form_save'));
      await t.tap(find.byKey(const ValueKey('tutor_form_save')));
      await t.pump();
      // Hudud testda yöq (GeoContext böş) — avval hudud xatosi.
      expect(find.text('tutor_err_area_required'), findsOneWidget);
    });

    testWidgets('forma: mavjud profil bilan — barça maydonlar to‘ldirilgan, saqlaşda server şakli', (t) async {
      Map<String, dynamic>? saved;
      final p = TutorProfile.tryFromMap('998901112233', {
        'fullName': 'Алиев Вали',
        'subjects': ['physics', 'math'],
        'titles': ['phd'],
        'centerKind': 'center',
        'centerName': 'Билим',
        'scope': 'region',
        'districtId': 'gurlan',
        'regionId': 'xorazm',
        'lessonMode': 'both',
        'prices': {'individualOnline': 40000, 'groupOffline': 20000},
        'telegram': {'kind': 'public', 'username': 'kanal_ustoz', 'url': 'https://t.me/kanal_ustoz'},
        'phone': '998901112233',
        'certificates': [
          {'subject': 'physics', 'type': 'national', 'level': 'A+'},
          {'subject': 'english', 'type': 'ielts', 'level': '7.5'}, // fan tanlanmagan — formada tuşadi
          {'subject': 'math', 'type': 'bogus', 'level': 'x'}, // katalogda yöq — taşlanadi
        ],
      })!;
      await t.pumpWidget(_app(TutorFormScreen(phone: '998901112233', initial: p, save: (m) async => saved = m)));
      await _scrollTo(t, const ValueKey('tutor_form_save'));
      await t.tap(find.byKey(const ValueKey('tutor_form_save')));
      await t.pumpAndSettle();
      expect(saved, isNotNull);
      expect(saved!['subjects'], ['math', 'physics']);
      expect(saved!['scope'], 'region');
      expect(saved!['districtId'], 'gurlan');
      expect(saved!['centerName'], 'Билим');
      expect(saved!['prices'], {'individualOnline': 40000, 'individualOffline': 0, 'groupOnline': 0, 'groupOffline': 20000});
      expect(saved!['telegram'], 'https://t.me/kanal_ustoz');
      expect(saved!['phone'], '+998901112233');
      expect(saved!['certificates'], [
        {'subject': 'physics', 'type': 'national', 'level': 'A+'},
      ]);
    });
  });
}
