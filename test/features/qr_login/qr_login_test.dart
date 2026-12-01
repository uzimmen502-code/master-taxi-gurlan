// Компьютерда QR орқали кириш (эга 2026-11-28) — соф ёрдамчилар + виджет тестлари (Firebase'сиз).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/qr_login/data/qr_login_api.dart';
import 'package:ava_gurlan/features/qr_login/data/qr_web_session_store.dart';
import 'package:ava_gurlan/features/qr_login/services/qr_login_flow.dart';
import 'package:ava_gurlan/features/qr_login/services/qr_session_keeper.dart';
import 'package:ava_gurlan/features/qr_login/services/qr_web_auth.dart';
import 'package:ava_gurlan/features/qr_login/qr_login_codes.dart';
import 'package:ava_gurlan/features/qr_login/screens/qr_login_confirm_screen.dart';
import 'package:ava_gurlan/features/qr_login/screens/qr_web_login_screen.dart';
import 'package:ava_gurlan/features/qr_login/screens/web_sessions_screen.dart';
import 'package:ava_gurlan/features/qr_login/widgets/qr_web_login_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';
import 'fake_qr_api.dart';

void main() {
  final d = JsonL10nDelegate();
  String t(String k) => d.tr(k);

  group('соф', () {
    test('QR матни: AVAQR1:<32 hex>, бошқаси рад', () {
      final sid = 'a' * 32;
      expect(parseQrLoginPayload('AVAQR1:$sid'), sid);
      expect(parseQrLoginPayload('AVAQR1:${'A' * 32}'), sid);
      expect(parseQrLoginPayload(' AVAQR1:$sid '), sid);
      expect(parseQrLoginPayload('AVAQR1:${'a' * 31}'), '');
      expect(parseQrLoginPayload('AVAQR1:${'g' * 32}'), '');
      expect(parseQrLoginPayload('https://evil.example/$sid'), '');
      expect(parseQrLoginPayload(null), '');
    });

    test('сервер коди → l10n калити (номаълум → умумий)', () {
      expect(qrLoginErrorKey('QR_SESSION_OTHER_USER'), 'qrl_err_other_user');
      expect(qrLoginErrorKey('QR_SESSION_NOT_PENDING'), 'qrl_err_used');
      expect(qrLoginErrorKey('DEVICE_NOT_BOUND'), 'qrl_not_main_phone');
      expect(qrLoginErrorKey('QR_LOGIN_DISABLED'), 'qrl_disabled');
      expect(qrLoginErrorKey('internal'), 'qrl_err_generic');
      expect(qrLoginErrorKey(null), 'qrl_err_generic');
    });

    test('watch ҳолати', () {
      expect(qrWatchStateOf('approved'), QrWatchState.approved);
      expect(qrWatchStateOf('cancelled'), QrWatchState.expired);
      expect(qrWatchStateOf('bogus'), QrWatchState.unknown);
    });

    test('qrl_* калитлари 3 тилда бир хил ва экранларда ишлатилганлари бор', () {
      Map<String, dynamic> load(String l) =>
          jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;
      final langs = {for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) l: load(l)};
      Set<String> qrl(Map<String, dynamic> m) => m.keys.where((k) => k.startsWith('qrl_')).toSet();
      final base = qrl(langs['uz_Cyrl']!);
      expect(base.length, greaterThanOrEqualTo(40));
      expect(qrl(langs['uz_Latn']!), base);
      expect(qrl(langs['ru']!), base);
      final used = <String>{};
      for (final f in Directory('lib/features/qr_login').listSync(recursive: true).whereType<File>()) {
        used.addAll(RegExp(r"(?<!ValueKey\()'(qrl_[a-z_]+)'").allMatches(f.readAsStringSync()).map((m) => m.group(1)!));
      }
      used.addAll(['qrl_sessions_title', 'qrl_sessions_sub']); // profile_screen.dart
      for (final k in used) {
        for (final l in langs.keys) {
          expect((langs[l]![k] ?? '').toString(), isNotEmpty, reason: '$l.$k');
        }
      }
    });
  });

  group('web сессия излари (доимий кириш йўқ)', () {
    test('save → load → wasQrLogin; clear → ҳаммаси йўқ (жим қайта кириш сири сақланмайди)', () async {
      SharedPreferences.setMockInitialValues({});
      await QrWebSessionStore.save(const QrWebSession(webSessionId: 'w1', phone: '998901234567', heartbeatIntervalMs: 300000));
      final s = await QrWebSessionStore.load();
      expect(s?.webSessionId, 'w1');
      expect(s?.heartbeatIntervalMs, 300000);
      expect(await QrWebSessionStore.wasQrLogin(), isTrue);
      final p = await SharedPreferences.getInstance();
      expect(p.getKeys().where((k) => k.contains('secret')), isEmpty);
      await QrWebSessionStore.clear();
      expect(await QrWebSessionStore.load(), isNull);
      expect(await QrWebSessionStore.wasQrLogin(), isFalse);
    });

    test('телефонда (веб эмас) clearAfterBrowserRestart ҳеч нарса қилмайди', () async {
      SharedPreferences.setMockInitialValues({'user_phone': '998901234567', QrWebSessionStore.kFlag: true});
      expect(await QrWebAuth.clearAfterBrowserRestart(), isFalse);
      expect((await SharedPreferences.getInstance()).getString('user_phone'), '998901234567');
    });
  });

  group('телефон: тасдиқлаш экрани', () {
    Future<FakeQrApi> open(WidgetTester tester, {FakeQrApi? api}) async {
      final a = api ?? FakeQrApi();
      await tester.pumpWidget(l10nApp(
        delegate: d,
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  final r = await Navigator.of(ctx).push<bool>(
                    MaterialPageRoute(builder: (_) => QrLoginConfirmScreen(sid: 'a' * 32, api: a)),
                  );
                  ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('result:$r')));
                },
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      return a;
    }

    testWidgets('сарлавҳа, браузер, жой, огоҳлантириш, «1 та компьютер»; пул блоки ҳақида ёзув ЙЎҚ', (tester) async {
      await open(tester);
      expect(find.text(t('qrl_confirm_title')), findsOneWidget);
      expect(find.text('Chrome · Windows'), findsOneWidget);
      expect(find.text('Urgench'), findsOneWidget);
      expect(find.text(t('qrl_confirm_warning')), findsOneWidget);
      // Эга 2026-11-29: 7 тагача (сон серверники); «1 та компьютер» матни йўқ.
      expect(find.text(t('qrl_confirm_one_computer').replaceAll('{max}', '7')), findsOneWidget);
      expect(find.textContaining('1 та компьютер'), findsNothing);
      // Эга 2026-11-28: QR тасдиғидан кейин пул чиқими блоки йўқ.
      expect(t('qrl_confirm_outflow'), 'qrl_confirm_outflow', reason: 'калит олиб ташланган');
      expect(find.textContaining('24'), findsNothing);
    });

    testWidgets('«Тасдиқлайман» → decide(true), экран true билан ёпилади', (tester) async {
      final api = await open(tester);
      await tester.tap(find.byKey(const ValueKey('qrl_confirm_yes')));
      await tester.pumpAndSettle();
      expect(api.decisions, [true]);
      expect(find.text('result:true'), findsOneWidget);
    });

    testWidgets('«Бекор қилиш» → decide(false), false', (tester) async {
      final api = await open(tester);
      await tester.tap(find.byKey(const ValueKey('qrl_confirm_no')));
      await tester.pumpAndSettle();
      expect(api.decisions, [false]);
      expect(find.text('result:false'), findsOneWidget);
    });

    testWidgets('бошқа телефон сканерлаган — хато матни, тасдиқ тугмаси йўқ', (tester) async {
      final api = FakeQrApi()..peekError = const QrLoginException('QR_SESSION_OTHER_USER');
      await open(tester, api: api);
      expect(find.text(t('qrl_err_other_user')), findsOneWidget);
      expect(find.byKey(const ValueKey('qrl_confirm_yes')), findsNothing);
      expect(api.decisions, isEmpty);
    });

    testWidgets('тасдиқ рад этилса (масалан бир вақтда иккинчи) — хато кўрсатилади, экран очиқ', (tester) async {
      final api = FakeQrApi()..decideError = const QrLoginException('QR_SESSION_NOT_PENDING');
      await open(tester, api: api);
      await tester.tap(find.byKey(const ValueKey('qrl_confirm_yes')));
      await tester.pumpAndSettle();
      expect(find.text(t('qrl_err_used')), findsOneWidget);
      expect(find.text('result:true'), findsNothing);
    });
  });

  group('телефон: «Компьютерда кириш»', () {
    testWidgets('рўйхат, «Чиқиш» → тасдиқ → revoke(w1)', (tester) async {
      final api = FakeQrApi();
      await tester.pumpWidget(l10nApp(delegate: d, home: WebSessionsScreen(api: api)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('qrl_scan_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('qrl_session_w1')), findsOneWidget);
      // Эга 2026-11-28: аниқ «Компьютерни тизимдан чиқариш» тугмаси.
      expect(find.descendant(of: find.byKey(const ValueKey('qrl_logout_w1')), matching: find.text(t('qrl_disconnect'))), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('qrl_logout_w1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('qrl_logout_yes')));
      await tester.pumpAndSettle();
      expect(api.revokedIds, ['w1']);
      expect(find.text(t('qrl_logout_done')), findsOneWidget);
    });

    testWidgets('сканер → тасдиқлаш экрани → тасдиқ → «тасдиқланди»', (tester) async {
      final api = FakeQrApi();
      await tester.pumpWidget(l10nApp(
        delegate: d,
        home: WebSessionsScreen(api: api, scan: (_) async => 'b' * 32),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('qrl_scan_btn')));
      await tester.pumpAndSettle();
      expect(find.text(t('qrl_confirm_title')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('qrl_confirm_yes')));
      await tester.pump();
      await tester.pump();
      expect(api.decisions, [true]);
      expect(find.text(t('qrl_confirm_done')), findsOneWidget);
      await tester.pump(const Duration(seconds: 4)); // рўйхатни кечиктириб янгилаш
      expect(api.listCalls, 2);
    });

    testWidgets('босқич OFF — «ёпиқ» матни, сканер йўқ; фаол сессиядан чиқиш барибир мумкин', (tester) async {
      final api = FakeQrApi()
        ..list = const QrWebSessionsList(enabled: false, canManage: true, items: [
          QrWebSessionItem(webSessionId: 'w9', browserLabel: 'Edge · Windows'),
        ]);
      await tester.pumpWidget(l10nApp(delegate: d, home: WebSessionsScreen(api: api)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('qrl_disabled_text')), findsOneWidget);
      expect(find.byKey(const ValueKey('qrl_scan_btn')), findsNothing);
      expect(find.byKey(const ValueKey('qrl_logout_w9')), findsOneWidget);
    });

    testWidgets('асосий телефон эмас (canManage=false) — сканер ва «Чиқиш» йўқ', (tester) async {
      final api = FakeQrApi()
        ..list = const QrWebSessionsList(enabled: true, canManage: false, items: [
          QrWebSessionItem(webSessionId: 'w2'),
        ]);
      await tester.pumpWidget(l10nApp(delegate: d, home: WebSessionsScreen(api: api)));
      await tester.pumpAndSettle();
      // Эга 2026-12-01 (web фақат QR): изоҳ қутиси + «Шу телефонни асосий қилиш» → админ кўриб чиқиши.
      expect(find.byKey(const ValueKey('qrl_not_main_box')), findsOneWidget);
      expect(find.text(t('qrl_not_main_explain')), findsOneWidget);
      expect(find.byKey(const ValueKey('qrl_scan_btn')), findsNothing);
      expect(find.byKey(const ValueKey('qrl_logout_w2')), findsNothing);
      await tester.ensureVisible(find.byKey(const ValueKey('qrl_make_main_btn')));
      await tester.tap(find.byKey(const ValueKey('qrl_make_main_btn')));
      await tester.pumpAndSettle();
      // 1-чақирув — экран очилганда автомат (autoOnly, сервер кўчира олмади), 2-чи — тугма.
      expect(api.makeMainAutoOnly, [true, false]);
      expect(find.byKey(const ValueKey('qrl_make_main_sent')), findsOneWidget);
      expect(find.byKey(const ValueKey('qrl_make_main_btn')), findsNothing, reason: 'такрор юборилмайди');
    });

    testWidgets('эга 12-02: рақам браузерга боғланган — экран очилиши билан телефон асосий, дарҳол «Сканерлаш»', (tester) async {
      final api = FakeQrApi()
        ..list = const QrWebSessionsList(enabled: true, canManage: false, items: [])
        ..makeMainAutoStatus = 'already_bound'
        ..listAfterAuto = const QrWebSessionsList(enabled: true, canManage: true, items: []);
      await tester.pumpWidget(l10nApp(delegate: d, home: WebSessionsScreen(api: api)));
      await tester.pumpAndSettle();
      expect(api.makeMainAutoOnly, [true]);
      expect(find.byKey(const ValueKey('qrl_scan_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('qrl_not_main_box')), findsNothing);
    });

    testWidgets('асосий телефон — автомат чақирув йўқ', (tester) async {
      final api = FakeQrApi();
      await tester.pumpWidget(l10nApp(delegate: d, home: WebSessionsScreen(api: api)));
      await tester.pumpAndSettle();
      expect(api.makeMainCalls, 0);
    });
  });

  group('веб: QR экрани', () {
    testWidgets('QR кўринади → scanned → approved → consume(sid, secret) → onSignedIn', (tester) async {
      final api = FakeQrApi();
      QrConsumeResult? signed;
      await tester.pumpWidget(l10nApp(
        delegate: d,
        home: QrWebLoginScreen(api: api, onSignedIn: (_, r) async => signed = r),
      ));
      await tester.pump();
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text(t('qrl_web_step2')), findsOneWidget);
      expect(find.text(t('qrl_web_note')), findsOneWidget);
      expect(find.text(t('qrl_web_limit_note').replaceAll('{max}', '7')), findsOneWidget, reason: 'эга 2026-11-29: 7 тагача');
      expect(t('qrl_web_note'), isNot(contains('1 та')));
      expect(t('qrl_web_note'), contains('QR'));
      api.watchCtrl.add('scanned');
      await tester.pump();
      expect(find.text(t('qrl_web_scanned')), findsOneWidget);
      api.watchCtrl.add('approved');
      await tester.pump();
      await tester.pump();
      expect(api.consumed, ['${'sid1'.padRight(32, '0')}|secret1']);
      expect(signed?.customToken, 't');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('телефонда рад этилди — матн ва «Янги QR код», consume йўқ', (tester) async {
      final api = FakeQrApi();
      await tester.pumpWidget(l10nApp(delegate: d, home: QrWebLoginScreen(api: api, onSignedIn: (_, __) async {})));
      await tester.pump();
      api.watchCtrl.add('rejected');
      await tester.pump();
      expect(find.text(t('qrl_web_rejected')), findsOneWidget);
      expect(api.consumed, isEmpty);
      await tester.tap(find.byKey(const ValueKey('qrl_refresh')));
      await tester.pump();
      expect(api.starts, 2);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('муддат: ўзи янгиланади ($kQrAutoRefreshMax марта), кейин тугма', (tester) async {
      final api = FakeQrApi();
      await tester.pumpWidget(l10nApp(delegate: d, home: QrWebLoginScreen(api: api, onSignedIn: (_, __) async {})));
      await tester.pump();
      for (var i = 0; i < kQrAutoRefreshMax; i++) {
        api.watchCtrl.add('expired');
        await tester.pump();
        await tester.pump();
      }
      expect(api.starts, kQrAutoRefreshMax + 1);
      api.watchCtrl.add('expired');
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('qrl_refresh')), findsOneWidget);
      expect(find.text(t('qrl_web_expired')), findsOneWidget);
      expect(api.starts, kQrAutoRefreshMax + 1, reason: 'чексиз янгиланмайди');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('consume рад (replay/эскирган) — хато ва қайта QR тугмаси', (tester) async {
      final api = FakeQrApi()..consumeError = const QrLoginException('QR_SESSION_NOT_PENDING');
      var signedIn = false;
      await tester.pumpWidget(l10nApp(delegate: d, home: QrWebLoginScreen(api: api, onSignedIn: (_, __) async => signedIn = true)));
      await tester.pump();
      api.watchCtrl.add('approved');
      await tester.pump();
      await tester.pump();
      expect(signedIn, isFalse);
      expect(find.text(t('qrl_err_used')), findsOneWidget);
      expect(find.byKey(const ValueKey('qrl_refresh')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('сервер OFF — «ёпиқ» матни', (tester) async {
      final api = FakeQrApi()..startError = const QrLoginException('QR_LOGIN_DISABLED');
      await tester.pumpWidget(l10nApp(delegate: d, home: QrWebLoginScreen(api: api, onSignedIn: (_, __) async {})));
      await tester.pump();
      await tester.pump();
      expect(find.text(t('qrl_disabled')), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
    });
  });

  // ── Админ панел QR орқали (эга 2026-11-29, «2»-вариант) ──
  group('админ QR: соф', () {
    test('target: фақат аниқ admin; бошқаси user; хато кодлари', () {
      expect(qrTargetOf('admin'), kQrTargetAdmin);
      expect(qrTargetOf(' ADMIN '), kQrTargetAdmin);
      for (final v in [null, '', 'user', 'superadmin', 1]) {
        expect(qrTargetOf(v), kQrTargetUser, reason: '$v');
      }
      expect(qrLoginErrorKey('QR_ADMIN_ROLE_REQUIRED'), 'qrl_err_admin_role');
      expect(qrLoginErrorKey('QR_ADMIN_CONFIRM_REQUIRED'), 'qrl_err_update_app');
    });
  });

  group('админ QR: телефон', () {
    Future<FakeQrApi> openAdmin(WidgetTester tester, {FakeQrApi? api}) async {
      final a = (api ?? FakeQrApi())
        ..peekResult = const QrPeekResult(
          sid: 'a',
          browserLabel: 'Chrome · Windows',
          approxCity: 'Urgench',
          createdAtMs: 1,
          expiresAtMs: 2,
          target: kQrTargetAdmin,
          maxSessions: 10,
        );
      await tester.pumpWidget(l10nApp(delegate: d, home: QrLoginConfirmScreen(sid: 'a' * 32, api: a)));
      await tester.pumpAndSettle();
      return a;
    }

    testWidgets('админ QR — «Админ панелга кириш» матни, белги, бошқа огоҳлантириш; оддий матн ЙЎҚ', (tester) async {
      await openAdmin(tester);
      expect(find.text(t('qrl_admin_confirm_title')), findsOneWidget);
      expect(find.text(t('qrl_confirm_title')), findsNothing);
      expect(find.byKey(const ValueKey('qrl_admin_badge')), findsOneWidget);
      expect(find.text(t('qrl_admin_confirm_warning')), findsOneWidget);
      expect(find.text(t('qrl_admin_confirm_yes')), findsOneWidget);
      expect(find.byIcon(Icons.admin_panel_settings_rounded), findsOneWidget);
      for (final k in ['qrl_admin_confirm_title', 'qrl_admin_confirm_warning', 'qrl_admin_badge']) {
        expect(t(k), isNot(k), reason: 'l10n калити бор: $k');
      }
    });

    testWidgets('админ QR — «10 тагача» изоҳи; эски сервер (maxSessions 0) — изоҳ йўқ', (tester) async {
      await openAdmin(tester);
      expect(find.text(t('qrl_admin_confirm_one_computer').replaceAll('{max}', '10')), findsOneWidget);
      final api = FakeQrApi()..peekResult = const QrPeekResult(sid: 'a', browserLabel: 'X');
      await tester.pumpWidget(l10nApp(delegate: d, home: QrLoginConfirmScreen(sid: 'a' * 32, api: api)));
      await tester.pumpAndSettle();
      expect(find.textContaining('{max}'), findsNothing);
      expect(find.text(t('qrl_confirm_one_computer').replaceAll('{max}', '0')), findsNothing);
    });

    testWidgets('админ QR тасдиғи серверга target=admin билан кетади (confirmTarget)', (tester) async {
      final api = await openAdmin(tester);
      await tester.tap(find.byKey(const ValueKey('qrl_confirm_yes')));
      await tester.pumpAndSettle();
      expect(api.decisions, [true]);
      expect(api.decideTargets, [kQrTargetAdmin]);
    });

    testWidgets('оддий QR тасдиғи — target=user (confirmTarget юборилмайди)', (tester) async {
      final api = FakeQrApi();
      await tester.pumpWidget(l10nApp(delegate: d, home: QrLoginConfirmScreen(sid: 'a' * 32, api: api)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('qrl_admin_badge')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('qrl_confirm_yes')));
      await tester.pumpAndSettle();
      expect(api.decideTargets, [kQrTargetUser]);
    });

    testWidgets('админ роли йўқ — сервер хатоси матни, тасдиқ тугмаси йўқ', (tester) async {
      final api = FakeQrApi()..peekError = const QrLoginException('QR_ADMIN_ROLE_REQUIRED');
      await tester.pumpWidget(l10nApp(delegate: d, home: QrLoginConfirmScreen(sid: 'a' * 32, api: api)));
      await tester.pumpAndSettle();
      expect(find.text(t('qrl_err_admin_role')), findsOneWidget);
      expect(find.byKey(const ValueKey('qrl_confirm_yes')), findsNothing);
    });

    testWidgets('эга 2026-11-29: бир нечта компьютер — ҳаммаси рўйхатда, ҳар бирида «Чиқиш», «ҳаммасидан чиқиш»', (tester) async {
      final api = FakeQrApi()
        ..list = QrWebSessionsList(enabled: true, canManage: true, items: [
          for (var i = 1; i <= 7; i++) QrWebSessionItem(webSessionId: 'u$i', browserLabel: 'Chrome · Windows'),
          for (var i = 1; i <= 3; i++) QrWebSessionItem(webSessionId: 'a$i', browserLabel: 'Edge · Windows', target: kQrTargetAdmin),
        ]);
      await tester.pumpWidget(l10nApp(delegate: d, home: WebSessionsScreen(api: api)));
      await tester.pumpAndSettle();
      expect(find.text(t('qrl_sessions_active')), findsOneWidget);
      expect(t('qrl_sessions_active'), endsWith('lar'), reason: 'кўплик (харнесс uz_Latn)');
      for (final id in ['u1', 'u7', 'a3']) {
        await tester.scrollUntilVisible(find.byKey(ValueKey('qrl_logout_$id')), 200);
        expect(find.byKey(ValueKey('qrl_logout_$id')), findsOneWidget);
      }
      await tester.scrollUntilVisible(find.byKey(const ValueKey('qrl_logout_all')), 200);
      expect(find.byKey(const ValueKey('qrl_logout_all')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('qrl_logout_a3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('qrl_logout_yes')));
      await tester.pumpAndSettle();
      expect(api.revokedIds, ['a3']);
    });

    testWidgets('«Компьютерда кириш» рўйхатида админ сессия белгиланади', (tester) async {
      final api = FakeQrApi()
        ..list = const QrWebSessionsList(enabled: true, canManage: true, items: [
          QrWebSessionItem(webSessionId: 'wa', browserLabel: 'Chrome · Windows', target: kQrTargetAdmin),
          QrWebSessionItem(webSessionId: 'wu', browserLabel: 'Edge · Windows'),
        ]);
      await tester.pumpWidget(l10nApp(delegate: d, home: WebSessionsScreen(api: api)));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byKey(const ValueKey('qrl_session_wa')), matching: find.textContaining(t('qrl_admin_badge'))),
          findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('qrl_session_wu')), matching: find.textContaining(t('qrl_admin_badge'))),
          findsNothing);
    });
  });

  group('QrLoginFlow / QrSessionKeeper (ягона манба)', () {
    test('flow: target start\'га узатилади; onConsumed хатоси — тўхтайди, калит', () async {
      final api = FakeQrApi();
      final flow = QrLoginFlow(
        api: api,
        target: kQrTargetAdmin,
        onConsumed: (_) async => throw const QrLoginException('QR_ADMIN_ROLE_REQUIRED'),
      );
      await flow.begin();
      expect(api.startTargets, [kQrTargetAdmin]);
      expect(flow.qr?.target, kQrTargetAdmin);
      api.watchCtrl.add('approved');
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(api.consumed.length, 1);
      expect(flow.stopped, isTrue);
      expect(flow.errorKey, 'qrl_err_admin_role');
      flow.dispose();
    });

    test('keeper: дарҳол heartbeat; тармоқ хатоси — тугамайди; сервер «тугади» — onEnded бир марта', () async {
      final api = FakeQrApi()..heartbeatError = Exception('offline');
      var ended = 0;
      final auth = StreamController<bool>();
      final status = StreamController<String?>();
      final k = QrSessionKeeper(
        api: api,
        webSessionId: 'w1',
        onEnded: () => ended++,
        signedInChanges: auth.stream,
        isSignedIn: () => true,
        statusOf: (_) => status.stream,
      )..start();
      await Future<void>.delayed(Duration.zero);
      expect(api.heartbeats, ['w1']);
      expect(ended, 0);
      api.heartbeatError = const QrLoginException('QR_WEB_SESSION_INVALID');
      expect(await k.beat(), isFalse);
      expect(await k.beat(), isFalse);
      expect(ended, 1);
      expect(k.isRunning, isFalse);
      unawaited(auth.close());
      unawaited(status.close()); // ҳеч ким тингламаган — await қилинмайди
    });

    test('keeper: сессия ҳужжати active эмас ёки Firebase чиқди — onEnded', () async {
      for (final scenario in ['revoked', 'missing', 'signed_out']) {
        final api = FakeQrApi();
        var ended = 0;
        final auth = StreamController<bool>();
        final status = StreamController<String?>();
        QrSessionKeeper(
          api: api,
          webSessionId: 'w1',
          onEnded: () => ended++,
          signedInChanges: auth.stream,
          isSignedIn: () => true,
          statusOf: (_) => status.stream,
        ).start();
        auth.add(true);
        await Future<void>.delayed(Duration.zero);
        status.add('active');
        await Future<void>.delayed(Duration.zero);
        expect(ended, 0, reason: scenario);
        if (scenario == 'revoked') status.add('revoked');
        if (scenario == 'missing') status.add(null);
        if (scenario == 'signed_out') auth.add(false);
        await Future<void>.delayed(Duration.zero);
        expect(ended, 1, reason: scenario);
        await auth.close();
        await status.close();
      }
    });
  });

  group('веб: кириш тугмаси', () {
    setUp(QrWebLoginEntry.resetProbeCache);

    testWidgets('веб + босқич ёқиқ — тугма, босилса QR экрани', (tester) async {
      final api = FakeQrApi();
      await tester.pumpWidget(l10nApp(delegate: d, home: Scaffold(body: QrWebLoginEntry(api: api, forceWeb: true))));
      await tester.pump();
      expect(find.byKey(const ValueKey('qrl_web_entry')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('qrl_web_entry')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(t('qrl_web_title')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('босқич OFF — ҳеч нарса', (tester) async {
      final api = FakeQrApi()..probe = false;
      await tester.pumpWidget(l10nApp(delegate: d, home: Scaffold(body: QrWebLoginEntry(api: api, forceWeb: true))));
      await tester.pump();
      expect(find.byKey(const ValueKey('qrl_web_entry')), findsNothing);
    });

    testWidgets('телефон иловасида (веб эмас) — ҳеч нарса, probe чақирилмайди', (tester) async {
      final api = FakeQrApi();
      await tester.pumpWidget(l10nApp(delegate: d, home: Scaffold(body: QrWebLoginEntry(api: api))));
      await tester.pump();
      expect(find.byKey(const ValueKey('qrl_web_entry')), findsNothing);
    });
  });
}
