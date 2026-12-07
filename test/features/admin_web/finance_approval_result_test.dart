// Moliya — ikkinchi tasdiq javobi va xato matnlari (ega 2026-12-07).
import 'package:ava_gurlan/features/admin_web/utils/finance_approval_result.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('isFinancePendingApproval', () {
    test('pending javob — muvaffaqiyat EMAS', () {
      expect(isFinancePendingApproval({'ok': true, 'pendingApproval': true}), isTrue);
      expect(isFinancePendingApproval({'ok': true, 'status': 'pending_approval'}), isTrue);
    });
    test('oddiy javob / null / boshqa tur — pending emas', () {
      expect(isFinancePendingApproval({'ok': true, 'bonusBalance': 1000}), isFalse);
      expect(isFinancePendingApproval({'ok': true, 'status': 'approved'}), isFalse);
      expect(isFinancePendingApproval(null), isFalse);
      expect(isFinancePendingApproval('pending_approval'), isFalse);
    });
  });

  group('matnlar', () {
    test('server messages bo\'lsa — o\'sha (uz_Cyrl standart)', () {
      final t = financePendingApprovalText(null, {
        'pendingApproval': true,
        'messages': {'uz_Cyrl': 'Сервер матни', 'uz_Latn': 'Server matni', 'ru': 'Текст сервера'},
      });
      expect(t, 'Сервер матни');
    });
    test('server messages yo\'q — standart «Иккинчи тасдиқ кутилмоқда»', () {
      expect(financePendingApprovalText(null, {'pendingApproval': true}),
          startsWith('Иккинчи тасдиқ кутилмоқда'));
      expect(kFinancePendingApprovalMessages.keys, containsAll(['uz_Cyrl', 'uz_Latn', 'ru']));
    });
    test('xato: details.messages → message → code', () {
      final withMsgs = FirebaseFunctionsException(
        message: 'raw',
        code: 'permission-denied',
        details: {
          'errorCode': 'FINANCE_SELF_OPERATION_FORBIDDEN',
          'messages': {'uz_Cyrl': 'Ўз ҳамёнингиз', 'uz_Latn': 'Öz hamyoningiz', 'ru': 'Свой кошелёк'},
        },
      );
      expect(financeErrorText(null, withMsgs), 'Ўз ҳамёнингиз');
      final plain = FirebaseFunctionsException(message: 'raw', code: 'internal');
      expect(financeErrorText(null, plain), 'raw');
      expect(financeErrorText(null, StateError('x')), contains('x'));
    });
  });
}
