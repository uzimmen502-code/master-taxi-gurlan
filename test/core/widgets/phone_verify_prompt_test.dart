// PHONE_NOT_VERIFIED (ega 2026-12-06): gated callable'lar `failed-precondition` +
// `details = { code: 'PHONE_NOT_VERIFIED', messages: {uz_Cyrl, uz_Latn, ru}, action }` qaytaradi →
// ilova «Рақамни Telegram орқали тасдиқлаш» oynasini ko'rsatadi; boshqa xatolarda — avvalgi xulq.
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/utils/telegram_link_code.dart';
import 'package:ava_gurlan/core/widgets/phone_verify_prompt.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../features/restaurants/restaurants_l10n_harness.dart';

const _messages = {
  'uz_Cyrl': 'Рақамингиз тасдиқланмаган',
  'uz_Latn': 'Raqamingiz tasdiqlanmagan',
  'ru': 'Ваш номер не подтверждён',
};

FirebaseFunctionsException _pnv({Object? messages = _messages}) => FirebaseFunctionsException(
      code: 'failed-precondition',
      message: 'Phone not verified',
      details: {
        'code': 'PHONE_NOT_VERIFIED',
        if (messages != null) 'messages': messages,
        'action': 'telegram_phone_verify',
      },
    );

void main() {
  group('PhoneNotVerified — aniqlash', () {
    test('FirebaseFunctionsException + details.code PHONE_NOT_VERIFIED taniladi', () {
      final info = PhoneNotVerified.of(_pnv());
      expect(info, isNotNull);
      expect(info!.action, 'telegram_phone_verify');
      expect(info.messages, _messages);
    });

    test('boshqa xatolar tanilmaydi (avvalgi xulq saqlanadi)', () {
      expect(
        PhoneNotVerified.of(FirebaseFunctionsException(
          code: 'failed-precondition',
          message: 'x',
          details: {'code': 'KYC_BIRTH_DATE_REQUIRED'},
        )),
        isNull,
      );
      expect(PhoneNotVerified.of(FirebaseFunctionsException(code: 'failed-precondition', message: 'x')), isNull);
      expect(PhoneNotVerified.of(FirebaseFunctionsException(code: 'internal', message: 'x', details: 'PHONE_NOT_VERIFIED')),
          isNull);
      expect(PhoneNotVerified.of(StateError('PHONE_NOT_VERIFIED')), isNull);
      expect(PhoneNotVerified.fromDetails(null), isNull);
      expect(PhoneNotVerified.fromDetails(const {'code': 'phone_not_verified'}), isNull);
    });

    test('o\'ralgan xato details (RestaurantsException.details) ham taniladi', () {
      final info = PhoneNotVerified.fromDetails(const {'code': 'PHONE_NOT_VERIFIED', 'messages': _messages});
      expect(info?.messageFor('ru'), _messages['ru']);
    });

    test('til tanlash: joriy til → uz_Cyrl → null; bo\'sh matn e\'tiborsiz', () {
      final info = PhoneNotVerified.of(_pnv())!;
      expect(info.messageFor('uz_Cyrl'), _messages['uz_Cyrl']);
      expect(info.messageFor('uz_Latn'), _messages['uz_Latn']);
      expect(info.messageFor('ru'), _messages['ru']);
      expect(info.messageFor('en'), _messages['uz_Cyrl']);

      final partial = PhoneNotVerified.of(_pnv(messages: {'uz_Cyrl': 'Кирилл', 'ru': '  '}))!;
      expect(partial.messageFor('ru'), 'Кирилл');
      expect(PhoneNotVerified.of(_pnv(messages: null))!.messageFor('uz_Latn'), isNull);
      expect(PhoneNotVerified.of(_pnv(messages: 'str'))!.messageFor('uz_Latn'), isNull);
    });

    test('yangi matn kalitlari 3 tilda bor va bo\'sh emas', () {
      const keys = [
        'phone_verify_title',
        'phone_verify_body',
        'phone_verify_hint',
        'phone_verify_tg_btn',
        'phone_verify_later',
        'phone_verify_not_opened',
      ];
      for (final lang in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = jsonDecode(File('assets/lang/$lang.json').readAsStringSync()) as Map<String, dynamic>;
        for (final k in keys) {
          expect((m[k] as String?)?.trim().isNotEmpty, isTrue, reason: '$lang: $k');
        }
      }
    });
  });

  group('handlePhoneNotVerified — oyna', () {
    late JsonL10nDelegate l10n;
    setUp(() => l10n = JsonL10nDelegate());

    /// Tugma bosilganda [error] bilan `handlePhoneNotVerified` chaqiriladi; natija [result] ga.
    Future<List<bool>> pump(
      WidgetTester tester,
      Object error, {
      Object? details,
      Future<TelegramLinkCode> Function()? requestLink,
      Future<bool> Function(String? url)? openUrl,
    }) async {
      final result = <bool>[];
      await tester.pumpWidget(l10nApp(
        delegate: l10n,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result.add(await handlePhoneNotVerified(
                context,
                error,
                details: details,
                requestLink: requestLink ?? () async => const TelegramLinkCode(),
                openUrl: openUrl ?? (_) async => false,
              )),
              child: const Text('go'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('boshqa xato — false, oyna yo\'q', (tester) async {
      final result = await pump(tester, FirebaseFunctionsException(code: 'failed-precondition', message: 'x'));
      expect(result, [false]);
      expect(find.byKey(const ValueKey('phone_verify_prompt')), findsNothing);
    });

    testWidgets('PHONE_NOT_VERIFIED — joriy til (uz_Latn) server matni va tugma', (tester) async {
      await pump(tester, _pnv());
      expect(find.byKey(const ValueKey('phone_verify_prompt')), findsOneWidget);
      expect(find.text(_messages['uz_Latn']!), findsOneWidget);
      expect(find.text(l10n.tr('phone_verify_title')), findsOneWidget);
      expect(find.text(l10n.tr('phone_verify_tg_btn')), findsOneWidget);
      expect(l10n.tr('phone_verify_tg_btn'), 'Raqamni Telegram orqali tasdiqlaş');
    });

    testWidgets('server matni yo\'q — ilova matni', (tester) async {
      await pump(tester, _pnv(messages: null));
      expect(find.text(l10n.tr('phone_verify_body')), findsOneWidget);
    });

    testWidgets('o\'ralgan xato (details) — oyna ochiladi', (tester) async {
      await pump(tester, StateError('wrapped'), details: const {'code': 'PHONE_NOT_VERIFIED', 'messages': _messages});
      expect(find.byKey(const ValueKey('phone_verify_prompt')), findsOneWidget);
    });

    testWidgets('«Telegram» → kod so\'raladi, deepLink ochiladi, oyna yopiladi, true', (tester) async {
      var requested = 0;
      final opened = <String?>[];
      final result = await pump(
        tester,
        _pnv(),
        requestLink: () async {
          requested++;
          return const TelegramLinkCode(code: '123456', deepLink: 'https://t.me/Bot?start=link_123456', botUsername: 'Bot');
        },
        openUrl: (url) async {
          opened.add(url);
          return true;
        },
      );
      await tester.tap(find.byKey(const ValueKey('phone_verify_tg')));
      await tester.pumpAndSettle();
      expect(requested, 1);
      expect(opened, ['https://t.me/Bot?start=link_123456']);
      expect(find.byKey(const ValueKey('phone_verify_prompt')), findsNothing);
      expect(result, [true]);
    });

    testWidgets('Telegram ochilmadi — bot sahifasi ham sinaladi, ogohlantirish, oyna ochiq', (tester) async {
      final opened = <String?>[];
      await pump(
        tester,
        _pnv(),
        requestLink: () async => const TelegramLinkCode(deepLink: 'https://t.me/Bot?start=link_1', botUsername: 'Bot'),
        openUrl: (url) async {
          opened.add(url);
          return false;
        },
      );
      await tester.tap(find.byKey(const ValueKey('phone_verify_tg')));
      await tester.pumpAndSettle();
      expect(opened, ['https://t.me/Bot?start=link_1', 'https://t.me/Bot']);
      expect(find.text(l10n.tr('phone_verify_not_opened')), findsOneWidget);
      expect(find.byKey(const ValueKey('phone_verify_prompt')), findsOneWidget);
    });

    testWidgets('kod olinmadi (ro\'yxatdan o\'tmagan) — tushunarli matn, xom xato yo\'q', (tester) async {
      await pump(
        tester,
        _pnv(),
        requestLink: () async => throw FirebaseFunctionsException(
          code: 'failed-precondition',
          message: 'Avval ilovada ro\'yxatdan o\'ting',
        ),
      );
      await tester.tap(find.byKey(const ValueKey('phone_verify_tg')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.tr('prof_err_register_first')), findsOneWidget);
      expect(find.textContaining('failed-precondition'), findsNothing);
    });

    testWidgets('«Кейинроқ» — oyna yopiladi', (tester) async {
      await pump(tester, _pnv());
      await tester.tap(find.byKey(const ValueKey('phone_verify_later')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone_verify_prompt')), findsNothing);
    });
  });
}
