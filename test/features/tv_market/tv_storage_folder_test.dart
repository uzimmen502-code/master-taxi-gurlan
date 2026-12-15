import 'package:ava_gurlan/features/tv_market/services/tv_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Аудит 2026-12-07: TV юклаш папкаси — токендаги телефон (storage.rules фақат шуни рухсат беради).
void main() {
  group('tvStorageFolder', () {
    test('токендаги рақам устун: сақланган эски рақам эмас (рақам алмашган ҳол)', () {
      expect(tvStorageFolder(ownerPhone: '998901111111', authPhone: '+998902222222'), '998902222222');
    });

    test('токен ва сақланган бир хил — ўзгармайди', () {
      expect(tvStorageFolder(ownerPhone: '998901234567', authPhone: '+998901234567'), '998901234567');
    });

    test('токенсиз (null / бўш) — аввалгидек ownerPhone', () {
      expect(tvStorageFolder(ownerPhone: '998901234567', authPhone: null), '998901234567');
      expect(tvStorageFolder(ownerPhone: '998901234567', authPhone: ''), '998901234567');
    });

    test('чегара: 9 рақамли токен шакли canonical 12 рақамга келтирилади', () {
      expect(tvStorageFolder(ownerPhone: '', authPhone: '901234567'), '998901234567');
    });
  });

  // Эга 2026-12-15: телефонсиз папка — `settings/app.tvMediaUidPaths` ёқилгандагина (rules патчидан кейин).
  group('tvMediaUploadTarget', () {
    const uid = 'Xq7PzR2mK9bT4wLs8VnD3cYh1J0a';
    ({String root, String folder}) t({bool on = true, String? phone = '+998901234567', String? authUid = uid}) =>
        tvMediaUploadTarget(
          legacyRoot: 'tv_clips',
          uidRoot: kTvClipUidRoot,
          uidPaths: on,
          ownerPhone: '998901234567',
          authPhone: phone,
          authUid: authUid,
        );

    test('флаг ЎЧИҚ (сукут) — аввалгидек телефон папкаси', () {
      expect(t(on: false), (root: 'tv_clips', folder: '998901234567'));
    });

    test('флаг ёқилган — tv_clips_u/<Auth uid>; папкада телефон йўқ', () {
      final r = t();
      expect(r, (root: 'tv_clips_u', folder: uid));
      expect(RegExp(r'\d{9,}').hasMatch('${r.root}/${r.folder}'), isFalse);
    });

    test('аноним сессия (токенда телефон йўқ) ёки uid йўқ/яроқсиз — телефон папкаси (rules шуни талаб қилади)', () {
      expect(t(phone: null).root, 'tv_clips');
      expect(t(authUid: null).root, 'tv_clips');
      expect(t(authUid: 'a/b').root, 'tv_clips');
    });

    test('аватар: tv_profile → tv_profile_u', () {
      expect(
        tvMediaUploadTarget(
          legacyRoot: 'tv_profile',
          uidRoot: kTvProfileUidRoot,
          uidPaths: true,
          ownerPhone: '998901234567',
          authPhone: '+998901234567',
          authUid: uid,
        ),
        (root: 'tv_profile_u', folder: uid),
      );
    });
  });
}
