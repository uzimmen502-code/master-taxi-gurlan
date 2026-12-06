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
}
