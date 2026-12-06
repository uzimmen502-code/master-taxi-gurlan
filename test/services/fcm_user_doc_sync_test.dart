import 'package:ava_gurlan/services/fcm_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Эга 2026-12-06: `users/{uid}` FCM ёзуви ҳар ишга тушишда эмас, фақат майдонлар ўзгарганда
/// (ҳар ёзув onUserProfileReady + onUserShellRevived trigger'ларини ишга туширарди).
void main() {
  String sig({String uid = '998901112233', String phone = '+998901112233', String token = 'tokA', String lang = 'uz_Cyrl'}) =>
      fcmUserDocSignature(uid: uid, phone: phone, token: token, lang: lang);

  group('shouldWriteFcmUserDoc', () {
    test('биринчи ўрнатиш (имзо йўқ) — ёзилади', () {
      expect(shouldWriteFcmUserDoc(lastSyncedSignature: null, signature: sig()), isTrue);
    });

    test('ҳаммаси бир хил (оддий қайта очилиш) — ёзилмайди', () {
      expect(shouldWriteFcmUserDoc(lastSyncedSignature: sig(), signature: sig()), isFalse);
    });

    test('токен янгиланди — ёзилади', () {
      expect(shouldWriteFcmUserDoc(lastSyncedSignature: sig(), signature: sig(token: 'tokB')), isTrue);
    });

    test('тил ўзгарди — ёзилади', () {
      expect(shouldWriteFcmUserDoc(lastSyncedSignature: sig(), signature: sig(lang: 'ru')), isTrue);
    });

    test('бошқа рақам (ҳисоб алмашди) ёки рақам шакли ўзгарди — ёзилади', () {
      expect(
        shouldWriteFcmUserDoc(lastSyncedSignature: sig(), signature: sig(uid: '998907778899', phone: '+998907778899')),
        isTrue,
      );
      expect(shouldWriteFcmUserDoc(lastSyncedSignature: sig(), signature: sig(phone: '998901112233')), isTrue);
    });

    test('force (кириш / профил сақлаш) — бир хил бўлса ҳам ёзилади', () {
      expect(shouldWriteFcmUserDoc(lastSyncedSignature: sig(), signature: sig(), force: true), isTrue);
    });
  });

  test('имзо барча ташиладиган майдонларни ўз ичига олади, updatedAt эмас', () {
    expect(sig(), '998901112233|+998901112233|tokA|uz_Cyrl');
    expect(kFcmUserDocSyncKey, isNot('fcm_token'), reason: 'эски калит ёзувдан ОЛДИН сақланарди — маркер бўлолмайди');
  });
}
