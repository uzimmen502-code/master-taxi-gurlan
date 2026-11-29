// Админ панелга QR орқали кириш (эга 2026-11-29, «2»-вариант) — Firebase'сиз виджет ва соф тестлар.
import 'package:ava_gurlan/features/admin_web/services/admin_auth_service.dart';
import 'package:ava_gurlan/features/admin_web/widgets/admin_qr_login_panel.dart';
import 'package:ava_gurlan/features/qr_login/data/qr_login_api.dart';
import 'package:ava_gurlan/features/qr_login/qr_login_codes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../qr_login/fake_qr_api.dart';

void main() {
  group('restoreModeFor (соф)', () {
    test('PIN белгиси — PIN; QR белгиси + сессия ID — QR; бошқа uid / ID йўқ — тикланмайди', () {
      expect(AdminAuthService.restoreModeFor(uid: 'u1', pinUid: 'u1'), AdminRestoreMode.pin);
      expect(AdminAuthService.restoreModeFor(uid: 'u1', qrUid: 'u1', qrWebSessionId: 'ws'), AdminRestoreMode.qr);
      expect(AdminAuthService.restoreModeFor(uid: 'u1', qrUid: 'u1'), AdminRestoreMode.none, reason: 'сессия ID йўқ');
      expect(AdminAuthService.restoreModeFor(uid: 'u1', qrUid: 'u2', qrWebSessionId: 'ws'), AdminRestoreMode.none,
          reason: 'илова (/) сессияси бошқа uid — панел очилмайди');
      expect(AdminAuthService.restoreModeFor(uid: 'u1'), AdminRestoreMode.none,
          reason: 'илова QR сессияси (белгисиз) панелни PIN/QR\'сиз очмайди');
      expect(AdminAuthService.restoreModeFor(uid: '', pinUid: '', qrUid: ''), AdminRestoreMode.none);
      expect(AdminAuthService.restoreModeFor(uid: 'u1', pinUid: 'u1', qrUid: 'u1', qrWebSessionId: 'ws'),
          AdminRestoreMode.pin);
    });
  });

  group('AdminQrLoginPanel', () {
    Future<void> pump(WidgetTester tester, FakeQrApi api, Future<String?> Function(QrConsumeResult) onSignedIn) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: AdminQrLoginPanel(api: api, onSignedIn: onSignedIn))),
      ));
      await tester.pump();
    }

    testWidgets('admin target билан QR сўрайди, QR ва 3 қадам кўринади', (tester) async {
      final api = FakeQrApi();
      await pump(tester, api, (_) async => null);
      expect(api.startTargets, [kQrTargetAdmin]);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('QR орқали кириш'), findsOneWidget);
      expect(find.textContaining('Компьютерда кириш'), findsWidgets);
      expect(find.byKey(const ValueKey('admin_qr_limit_note')), findsOneWidget);
      expect(find.textContaining('10 тагача'), findsOneWidget, reason: 'эга 2026-11-29: админ 10 тагача');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('scanned → «телефонда тасдиқланг»; approved → consume → onSignedIn (PIN\'сиз)', (tester) async {
      final api = FakeQrApi()
        ..consumeResult = const QrConsumeResult(
          customToken: 't', phone: '998901234567', webSessionId: 'wsA', target: kQrTargetAdmin, role: 'admin');
      QrConsumeResult? got;
      await pump(tester, api, (r) async {
        got = r;
        return null;
      });
      api.watchCtrl.add('scanned');
      await tester.pump();
      expect(find.text(adminQrText('qrl_web_scanned')), findsOneWidget);
      api.watchCtrl.add('approved');
      await tester.pump();
      await tester.pump();
      expect(api.consumed.length, 1);
      expect(got?.webSessionId, 'wsA');
      expect(got?.target, kQrTargetAdmin);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('onSignedIn хато қайтарса — матн ва «Янги QR код»', (tester) async {
      final api = FakeQrApi();
      await pump(tester, api, (_) async => 'Сизда админ панел роли йўқ.');
      api.watchCtrl.add('approved');
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(find.text('Сизда админ панел роли йўқ.'), findsOneWidget);
      expect(find.byKey(const ValueKey('admin_qr_refresh')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('admin_qr_refresh')));
      await tester.pump();
      expect(api.starts, 2);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('consume рад (роль олинган) — сервер коди хом кўрсатилмайди', (tester) async {
      final api = FakeQrApi()..consumeError = const QrLoginException('QR_ADMIN_ROLE_REQUIRED');
      var signed = false;
      await pump(tester, api, (_) async {
        signed = true;
        return null;
      });
      api.watchCtrl.add('approved');
      await tester.pump();
      await tester.pump();
      expect(signed, isFalse);
      expect(find.text(adminQrText('qrl_err_admin_role')), findsOneWidget);
      expect(find.textContaining('QR_ADMIN'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('сервер OFF / admin калит ёпиқ — «ёпиқ» матни (PIN йўли пастда қолади)', (tester) async {
      final api = FakeQrApi()..startError = const QrLoginException('QR_LOGIN_DISABLED');
      await pump(tester, api, (_) async => null);
      await tester.pump();
      expect(find.text(adminQrText('qrl_disabled')), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
    });

    testWidgets('телефонда рад этилди — consume йўқ', (tester) async {
      final api = FakeQrApi();
      await pump(tester, api, (_) async => null);
      api.watchCtrl.add('rejected');
      await tester.pump();
      expect(find.text(adminQrText('qrl_web_rejected')), findsOneWidget);
      expect(api.consumed, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
