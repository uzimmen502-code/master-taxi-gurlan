import 'dart:async';

import 'package:ava_gurlan/core/navigation/home_screen_resolver.dart';
import 'package:ava_gurlan/features/onboarding/screens/guest_start_screen.dart';
import 'package:ava_gurlan/features/qr_login/widgets/qr_web_login_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../qr_login/fake_qr_api.dart';

// Эга 2026-12-20: «Иловани илк бор ўрнатиш орқали киришда АВА Танишув моделини умуман ўчириб ташла, чунки бу вазифа
// аллақачон Робот функциясига ўтган». «Тил ва туман»дан кейин — варақларсиз аноним сессия → бош экран; сессия
// яратилмаса — «Қайта уриниш», бош экранга сессиясиз кирилмайди; вебда QR кириш йўли қолади.

Future<void> _pump(WidgetTester t, Widget w) async {
  await t.pumpWidget(MaterialApp(home: w));
  await t.pump();
}

void main() {
  setUp(QrWebLoginEntry.resetProbeCache);

  testWidgets('биринчи очилиш: кутиш → аноним сессия → бош экран (интро варақлари йўқ)', (t) async {
    var calls = 0, home = 0;
    await t.pumpWidget(MaterialApp(
      home: GuestStartScreen(
        createSession: () async {
          calls++;
          return true;
        },
        openHome: (_) => home++,
      ),
    ));
    expect(find.byKey(const ValueKey('guest_start_wait')), findsOneWidget);
    expect(find.byType(PageView), findsNothing, reason: 'варақлар йўқ');
    await t.pump();
    await t.pump();
    expect(calls, 1);
    expect(home, 1);
    expect(find.byKey(const ValueKey('guest_start_retry')), findsNothing);
  });

  testWidgets('сессия яратилмади — «Қайта уриниш»; бош экранга ўтилмайди; қайта уринишда ўтади', (t) async {
    final results = [false, true];
    var home = 0;
    await _pump(
      t,
      GuestStartScreen(createSession: () async => results.removeAt(0), openHome: (_) => home++),
    );
    await t.pump();
    expect(find.byKey(const ValueKey('guest_start_failed')), findsOneWidget);
    expect(find.byKey(const ValueKey('guest_start_retry')), findsOneWidget);
    expect(home, 0, reason: 'сессиясиз бош экран йўқ');
    await t.tap(find.byKey(const ValueKey('guest_start_retry')));
    await t.pump();
    await t.pump();
    expect(home, 1);
    expect(results, isEmpty);
  });

  testWidgets('сервис хато ташласа ҳам — «Қайта уриниш» (илова қотмайди)', (t) async {
    var home = 0;
    await _pump(t, GuestStartScreen(createSession: () async => throw StateError('net'), openHome: (_) => home++));
    await t.pump();
    expect(find.byKey(const ValueKey('guest_start_retry')), findsOneWidget);
    expect(home, 0);
  });

  testWidgets('икки марта босилса — битта сўров (кутиш пайтида тугма йўқ)', (t) async {
    var calls = 0;
    final pending = Completer<bool>();
    await _pump(
      t,
      GuestStartScreen(
        createSession: () {
          calls++;
          return calls == 1 ? Future.value(false) : pending.future;
        },
        openHome: (_) {},
      ),
    );
    await t.pump();
    expect(calls, 1);
    await t.tap(find.byKey(const ValueKey('guest_start_retry')));
    await t.pump();
    expect(find.byKey(const ValueKey('guest_start_retry')), findsNothing, reason: 'кутиш — тугма йўқ');
    expect(find.byKey(const ValueKey('guest_start_wait')), findsOneWidget);
    expect(calls, 2);
    pending.complete(false);
    await t.pump();
    expect(find.byKey(const ValueKey('guest_start_retry')), findsOneWidget);
  });

  testWidgets('веб: QR орқали кириш тугмаси қолади (сервер ёқиқ бўлса)', (t) async {
    final api = FakeQrApi()..probe = true;
    await _pump(
      t,
      GuestStartScreen(createSession: () async => false, openHome: (_) {}, qrApi: api, qrForceWeb: true),
    );
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey('qrl_web_entry')), findsOneWidget);
  });

  test('қайтган фойдаланувчи / сессия тиклаш ўзгармаган; ҳақиқий биринчи очилиш — guestStart', () {
    HomeScreenKind k({required bool lang, required bool ret, required bool auth, bool anon = false}) =>
        resolveHomeScreenKind(languageSelected: lang, isReturningUser: ret, hasFirebaseAuth: auth, isAnonymousAuth: anon);
    expect(k(lang: false, ret: false, auth: false), HomeScreenKind.languageSelect);
    expect(k(lang: true, ret: false, auth: false), HomeScreenKind.guestStart);
    expect(k(lang: true, ret: false, auth: true, anon: true), HomeScreenKind.home);
    expect(k(lang: true, ret: true, auth: true), HomeScreenKind.home);
    expect(k(lang: true, ret: true, auth: false), HomeScreenKind.authRestore);
    expect(k(lang: true, ret: true, auth: true, anon: true), HomeScreenKind.authRestore);
  });
}
