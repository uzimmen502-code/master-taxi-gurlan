import 'package:ava_gurlan/core/theme/ava_tokens.dart' show AvaLight;
import 'package:ava_gurlan/features/admin_web/screens/device_approvals_screen.dart';
import 'package:ava_gurlan/features/onboarding/screens/device_admin_review_screen.dart';
import 'package:ava_gurlan/features/onboarding/widgets/device_binding_conflict_sheet.dart';
import 'package:ava_gurlan/repositories/device_binding_repository.dart';
import 'package:ava_gurlan/services/device_fingerprint_service.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Qurilma xavfsizligi: admin tasdig'i ekrani (ega 2026-12-20 — «eski telefon» yo'llari yo'q),
/// admin «Қурилма тасдиқлари» (navbat + Авто/Мануал). Firebase'siz; lokalizatsiya
/// delegati ulanmagan — `context.tr` kalitni qaytaradi.

void _tallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _pumpLauncher(WidgetTester tester, Widget screen) async {
  _tallSurface(tester);
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (ctx) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => Navigator.push(
                ctx, MaterialPageRoute<bool>(builder: (_) => screen)),
            child: const Text('OPEN'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('OPEN'));
  await tester.pumpAndSettle();
}

class _FakeApi implements DeviceApprovalsApi {
  _FakeApi(this.items);
  final List<DeviceApprovalItem> items;
  final decisions = <Map<String, Object>>[];

  final phones = <String>[];

  @override
  Future<List<DeviceApprovalItem>> list(String status, {String phone = ''}) async {
    phones.add(phone);
    if (phone.isNotEmpty) return items.where((e) => e.phone == phone).toList();
    return items.where((e) => e.status == status && e.channel == 'admin_review').toList();
  }

  @override
  Future<void> decide({
    required String requestId,
    required bool approve,
    String note = '',
    String identityCheck = '',
  }) async {
    decisions.add({
      'requestId': requestId,
      'approve': approve,
      'note': note,
      'identityCheck': identityCheck,
    });
  }

  String mode = 'manual';
  bool failGetMode = false;
  final setModes = <String>[];

  @override
  Future<String> getMode() async {
    if (failGetMode) throw Exception('network');
    return mode;
  }

  @override
  Future<String> setMode(String m) async {
    setModes.add(m);
    return mode = m;
  }
}

const _snap = DeviceFingerprintSnapshot(hash: 'a', components: {});

DeviceAdminReviewScreen _screen(DeviceBindingCheckResult r, DeviceAdminReviewRequest req) =>
    DeviceAdminReviewScreen(result: r, phone: '998911000001', snapshot: _snap, request: req);

const _phoneOther = DeviceBindingCheckResult(status: DeviceBindingStatus.phoneBoundOtherDevice);
const _deviceOther = DeviceBindingCheckResult(status: DeviceBindingStatus.deviceBoundOtherPhone);

FirebaseFunctionsException _ex(String code, String c) =>
    FirebaseFunctionsException(code: code, message: 'x', details: {'code': c});

void main() {
  // Эга 2026-12-20: «Эски телефонингиздан тасдиқланг / Эски телефоним йўқ … бунақа қадам умуман бўлмасин»;
  // «телефон олдин бошқа рақамга боғланган бўлса админ тасдиғи қолсин».
  group('Админ тасдиғи экрани (эски телефон йўллари йўқ)', () {
    testWidgets('қурилма бошқа рақамга боғланган — сўров АВТОМАТ юборилади, «юборилди» + [Ёпиш]', (tester) async {
      var calls = 0;
      await _pumpLauncher(
        tester,
        _screen(_deviceOther, () async {
          calls++;
          return const DeviceTransferRequestResult(status: 'pending', requestId: 'r1', channel: 'admin_review');
        }),
      );
      expect(calls, 1, reason: 'тугма босилмасдан');
      expect(find.byKey(const ValueKey('dev_review_sent')), findsOneWidget);
      // AVA кўриниши: крем фон, бренд тугма (стандарт Material эмас).
      expect(tester.widget<Scaffold>(find.byType(Scaffold).last).backgroundColor, AvaLight.brandSoft);
      expect(find.widgetWithText(FilledButton, 'close'), findsOneWidget);
      expect(find.text('ob_dev_admin_sent'), findsOneWidget);
      expect(find.byKey(const ValueKey('dev_review_retry')), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing, reason: 'чексиз кутиш йўқ');
      // Эски телефон йўллари йўқ.
      expect(find.text('ob_dev_no_old_phone'), findsNothing);
      expect(find.text('ob_dev_confirm_old'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('dev_review_close')));
      await tester.pumpAndSettle();
      expect(find.text('OPEN'), findsOneWidget);
    });

    testWidgets('рақам бошқа қурилмада (қўлда режим) — ўша экран, сўров юборилади', (tester) async {
      var calls = 0;
      await _pumpLauncher(
        tester,
        _screen(_phoneOther, () async {
          calls++;
          return const DeviceTransferRequestResult(status: 'pending', requestId: 'r2');
        }),
      );
      expect(calls, 1);
      expect(find.text('ob_dev_admin_sent'), findsOneWidget);
    });

    testWidgets('кунлик лимит — оддий матн, қайта уриниш йўқ', (tester) async {
      await _pumpLauncher(
        tester,
        _screen(_deviceOther, () async => throw _ex('resource-exhausted', 'ADMIN_REVIEW_LIMIT')),
      );
      expect(find.byKey(const ValueKey('dev_review_limit')), findsOneWidget);
      expect(find.text('ob_dev_review_limit'), findsOneWidget);
      expect(find.byKey(const ValueKey('dev_review_retry')), findsNothing);
      expect(find.byKey(const ValueKey('dev_review_close')), findsOneWidget);
    });

    testWidgets('24 соат рад этилган (сервер жавоби) — оддий матн', (tester) async {
      await _pumpLauncher(
        tester,
        _screen(_phoneOther, () async => throw _ex('failed-precondition', 'DEVICE_DENIED_24H')),
      );
      expect(find.byKey(const ValueKey('dev_review_denied')), findsOneWidget);
      expect(find.text('ob_dev_denied_body'), findsOneWidget);
    });

    testWidgets('текширувда рад этилган / вақтинча чекланган — сўров юборилмайди', (tester) async {
      var calls = 0;
      Future<DeviceTransferRequestResult> req() async {
        calls++;
        return const DeviceTransferRequestResult(status: 'pending', requestId: 'x');
      }

      await _pumpLauncher(
        tester,
        _screen(
            const DeviceBindingCheckResult(
                status: DeviceBindingStatus.blocked, code: 'DEVICE_DENIED_24H', reason: 'owner_rejected'),
            req),
      );
      expect(find.text('ob_dev_denied_title'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('dev_review_close')));
      await tester.pumpAndSettle();
      await _pumpLauncher(tester, _screen(const DeviceBindingCheckResult(status: DeviceBindingStatus.blocked), req));
      expect(find.byKey(const ValueKey('dev_review_blocked')), findsOneWidget);
      expect(find.text('ob_dev_blocked_body'), findsOneWidget);
      expect(calls, 0);
    });

    testWidgets('хато → қисқа матн + «Қайта уриниш» → юборилди', (tester) async {
      final results = <Object>[StateError('net'), const DeviceTransferRequestResult(status: 'pending', requestId: 'r3')];
      await _pumpLauncher(
        tester,
        _screen(_deviceOther, () async {
          final r = results.removeAt(0);
          if (r is DeviceTransferRequestResult) return r;
          throw r;
        }),
      );
      expect(find.byKey(const ValueKey('dev_review_failed')), findsOneWidget);
      expect(find.text('ob_dev_admin_failed'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('dev_review_retry')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dev_review_sent')), findsOneWidget);
      expect(results, isEmpty);
    });

    testWidgets('сўров ID қайтмади — хато ҳолати (сохта «юборилди» йўқ)', (tester) async {
      await _pumpLauncher(
        tester,
        _screen(_deviceOther, () async => const DeviceTransferRequestResult(status: 'pending', requestId: '')),
      );
      expect(find.byKey(const ValueKey('dev_review_failed')), findsOneWidget);
    });

    testWidgets('қурилма аллақачон шу рақамда — экран true билан ёпилади (кириш давом этади)', (tester) async {
      _tallSurface(tester);
      bool? popped;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async => popped = await Navigator.push<bool>(
                ctx,
                MaterialPageRoute<bool>(
                    builder: (_) =>
                        _screen(_deviceOther, () async => const DeviceTransferRequestResult(status: 'already_bound', requestId: '')))),
            child: const Text('OPEN'),
          ),
        ),
      ));
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
      expect(popped, isTrue);
    });

    test('server ichki kodlari → 3 tildagi kalit', () {
      expect(deviceSecurityErrorKey(_ex('failed-precondition', 'DEVICE_DENIED_24H')), 'ob_dev_denied_body');
      expect(deviceSecurityErrorKey(_ex('resource-exhausted', 'ADMIN_REVIEW_LIMIT')), 'ob_dev_review_limit');
      expect(deviceSecurityErrorKey(_ex('resource-exhausted', 'DEVICE_BINDING_RATE_LIMITED')), 'err_too_many');
    });
  });

  group('Admin «Қурилма тасдиқлари»', () {
    const normal = DeviceApprovalItem(
      requestId: 'q1',
      phone: '998911000001',
      name: 'Ali',
      newDeviceLabel: 'Xiaomi Redmi 12',
      platform: 'android',
      note: 'telefon o\'g\'irlandi',
      canDecide: true,
      decidable: true,
      accountExists: true,
    );
    const privileged = DeviceApprovalItem(
      requestId: 'q2',
      phone: '998911000002',
      role: 'admin',
      privileged: true,
      canDecide: false,
      decidable: true,
    );

    testWidgets('ro\'yxat; admin raqami — faqat superadmin (tugma o\'chiq)',
        (tester) async {
      _tallSurface(tester);
      final api = _FakeApi([normal, privileged]);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: DeviceApprovalsScreen(api: api)),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Қурилма тасдиқлари'), findsOneWidget);
      expect(find.textContaining('998911000001'), findsOneWidget);
      expect(find.textContaining('telefon o\'g\'irlandi'), findsOneWidget);
      expect(find.textContaining('АДМИН РАҚАМИ'), findsOneWidget);
      expect(find.text('Фақат superadmin қарор қилади.'), findsOneWidget);
      final btn = tester.widget<ButtonStyleButton>(find.byKey(const Key('devApprove_q2')));
      expect(btn.onPressed, isNull);
    });

    testWidgets('Тасдиқлаш → шахс текшируви матни билан decide()', (tester) async {
      _tallSurface(tester);
      final api = _FakeApi([normal]);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: DeviceApprovalsScreen(api: api)),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('devApprove_q1')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('devApprovalIdentity')), 'qo\'ng\'iroq qilindi');
      await tester.tap(find.byKey(const Key('devApprovalConfirm')));
      await tester.pumpAndSettle();
      expect(api.decisions, hasLength(1));
      expect(api.decisions.single['approve'], true);
      expect(api.decisions.single['requestId'], 'q1');
      expect(api.decisions.single['identityCheck'], 'qo\'ng\'iroq qilindi');
    });

    testWidgets('рақам бўйича қидирув: эски APK peer сўрови топилади ва тасдиқланади',
        (tester) async {
      _tallSurface(tester);
      const peer = DeviceApprovalItem(
        requestId: 'q9',
        phone: '998911000009',
        status: 'expired',
        channel: 'old_device_push',
        decidable: true,
        canDecide: true,
      );
      final api = _FakeApi([normal, peer]);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: DeviceApprovalsScreen(api: api)),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('devApproval_q9')), findsNothing);
      await tester.enterText(find.byKey(const Key('devApprovalPhoneSearch')), '998911000009');
      await tester.tap(find.byKey(const Key('devApprovalPhoneSearchGo')));
      await tester.pumpAndSettle();
      expect(api.phones.last, '998911000009');
      expect(find.byKey(const Key('devApproval_q9')), findsOneWidget);
      expect(find.textContaining('эски қурилмадан тасдиқлаш сўрови'), findsOneWidget);
      await tester.tap(find.byKey(const Key('devApprove_q9')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('devApprovalConfirm')));
      await tester.pumpAndSettle();
      expect(api.decisions.single['requestId'], 'q9');
    });

    testWidgets('Рад этиш → approve=false', (tester) async {
      _tallSurface(tester);
      final api = _FakeApi([normal]);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: DeviceApprovalsScreen(api: api)),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('devReject_q1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('devApprovalConfirm')));
      await tester.pumpAndSettle();
      expect(api.decisions.single['approve'], false);
    });

    // Эга 2026-12-04: «Авто/Мануал» тугмаси («Фақат ўша модель»).
    group('Авто/Мануал режими', () {
      Future<_FakeApi> pump(WidgetTester tester, {String mode = 'manual', bool fail = false}) async {
        _tallSurface(tester);
        final api = _FakeApi([normal])
          ..mode = mode
          ..failGetMode = fail;
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: DeviceApprovalsScreen(api: api))));
        await tester.pumpAndSettle();
        return api;
      }

      String hint(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('devApprovalModeHint'))).data!;

      testWidgets('Мануал → Авто: огоҳлантириш ойнаси, «Ёқиш» → setMode(auto), изоҳ алмашади', (tester) async {
        final api = await pump(tester);
        expect(hint(tester), startsWith('Мануал'));
        await tester.tap(find.text('Авто'));
        await tester.pumpAndSettle();
        expect(find.text('Авто режимни ёқасизми?'), findsOneWidget);
        expect(find.textContaining('бегона телефон'), findsOneWidget, reason: 'хавф айтилади');
        await tester.tap(find.byKey(const Key('devApprovalModeConfirm')));
        await tester.pumpAndSettle();
        expect(api.setModes, ['auto']);
        expect(hint(tester), startsWith('Авто'));
      });

      testWidgets('Авто ойнасида «Бекор қилиш» → режим ўзгармайди', (tester) async {
        final api = await pump(tester);
        await tester.tap(find.text('Авто'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Бекор қилиш'));
        await tester.pumpAndSettle();
        expect(api.setModes, isEmpty);
        expect(hint(tester), startsWith('Мануал'));
      });

      testWidgets('Авто → Мануал: ойнасиз, дарҳол', (tester) async {
        final api = await pump(tester, mode: 'auto');
        expect(hint(tester), startsWith('Авто'));
        await tester.tap(find.text('Мануал'));
        await tester.pumpAndSettle();
        expect(find.text('Авто режимни ёқасизми?'), findsNothing);
        expect(api.setModes, ['manual']);
        expect(hint(tester), startsWith('Мануал'));
      });

      testWidgets('режимни юклаб бўлмади → тугма йўқ, «қайта» билан тикланади', (tester) async {
        final api = await pump(tester, fail: true);
        expect(find.text('юклаб бўлмади'), findsOneWidget);
        expect(find.byKey(const Key('devApprovalModeToggle')), findsNothing);
        api.failGetMode = false;
        await tester.tap(find.byKey(const Key('devApprovalModeRetry')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('devApprovalModeToggle')), findsOneWidget);
        expect(find.byKey(const Key('devApproval_q1')), findsOneWidget, reason: 'рўйхат ишлайверади');
      });
    });
  });
}
