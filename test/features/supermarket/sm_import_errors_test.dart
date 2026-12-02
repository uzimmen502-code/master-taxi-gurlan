// «AVA Супермаркет» Excel импорти: сервер коди → фойдаланувчи матни (CLAUDE.md 25).
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/supermarket/domain/sm_import_errors.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _j(String l) => jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;

void main() {
  test('код → калит; «CODE offer.path» шакли; номаълум/бўш → умумий', () {
    expect(smImportErrorKey('PHOTO_REQUIRED'), 'smimp_err_photo_required');
    expect(smImportErrorKey('GROUP_UNKNOWN'), 'smimp_err_group_unknown');
    expect(smImportErrorKey('PRICE_INVALID offer.price'), 'smimp_err_price_invalid');
    expect(smImportErrorKey(' IMAGE_TIMEOUT '), 'smimp_err_image_timeout');
    expect(smImportErrorKey('UNKNOWN_KEY offer.x'), 'smimp_err_generic');
    expect(smImportErrorKey('SOMETHING_NEW'), 'smimp_err_generic');
    expect(smImportErrorKey(''), 'smimp_err_generic');
  });

  test('қатор матни: таржима, «, » билан, такрор матн бир марта, ички код кўринмайди', () {
    final m = _j('uz_Cyrl');
    String tr(String k) => '${m[k] ?? k}';
    final s = smImportErrorsText(['SKU_DUPLICATE', 'NAME_TOO_LONG', 'VARIETY_TOO_LONG', 'X_NEW', 'Y_NEW'], tr);
    expect(s, '${m['smimp_err_sku_duplicate']}, ${m['smimp_err_name_too_long']}, ${m['smimp_err_generic']}');
    expect(RegExp(r'[A-Z]{2,}_[A-Z]').hasMatch(s), isFalse);
    expect(smImportErrorsText(const [], tr), '');
  });

  test('сервер инвентари (supermarket_import.js / supermarket.js / sm_farmer_direct.js / IMAGE_*) — ҳаммаси қамралган', () {
    const server = [
      'SKU_REQUIRED', 'SKU_INVALID', 'SKU_DUPLICATE', 'SKU_NOT_SUPERMARKET', 'SKU_NOT_OWNED', 'OFFER_NOT_OWNED',
      'GROUP_ID_INVALID', 'GROUP_UNKNOWN', 'CATEGORY_ID_INVALID', 'CATEGORY_MISMATCH', 'TAXONOMY_MISSING',
      'FARMER_CONTRACT_REQUIRED', 'VARIETY_INVALID', 'VARIETY_ID_INVALID', 'VARIETY_TOO_LONG', 'NAME_MISSING',
      'NAME_TOO_LONG', 'NAME_INVALID', 'QUALITY_MISSING', 'QUALITY_TOO_LONG', 'DESCRIPTION_INVALID',
      'PACK_LABEL_INVALID', 'UNIT_INVALID', 'STEP_INVALID', 'WEIGHED_INVALID', 'PACK_QTY_INVALID', 'PACK_UNIT_INVALID',
      'HARVEST_YEAR_INVALID', 'PACKS_INVALID', 'MIN_QTY_INVALID', 'PRICE_REQUIRED', 'PRICE_NOT_INT', 'PRICE_INVALID',
      'STOCK_REQUIRED', 'STOCK_INVALID', 'SM_STATUS_INVALID', 'PURCHASE_PRICE_REQUIRED', 'PURCHASE_PRICE_INVALID',
      'SUPPLIER_INVALID', 'IMAGE_URL_INVALID', 'IMAGE_URLS_INVALID', 'IMAGE_FETCH_FAILED', 'IMAGE_BLOCKED_HOST',
      'IMAGE_TOO_LARGE', 'IMAGE_NOT_IMAGE', 'IMAGE_TIMEOUT', 'PHOTO_REQUIRED', 'WRITE_FAILED',
    ];
    for (final c in server) {
      expect(smImportErrorKey(c), isNot('smimp_err_generic'), reason: c);
    }
  });

  test('ҳар бир калит 3 тилда, бўш эмас; uz_Latn янги алифбода; калитлар тўплами бир хил', () {
    final keys = {for (final c in kSmImportErrorCodes) smImportErrorKey(c), 'smimp_err_generic'};
    final c = _j('uz_Cyrl'), l = _j('uz_Latn'), r = _j('ru');
    for (final m in [c, l, r]) {
      for (final k in keys) {
        expect((m[k] as String?)?.trim().isNotEmpty, isTrue, reason: k);
      }
    }
    Set<String> sm(Map<String, dynamic> m) => m.keys.where((k) => k.startsWith('smimp_')).toSet();
    expect(sm(c), keys);
    expect(sm(l), keys);
    expect(sm(r), keys);
    for (final k in keys) {
      expect(RegExp(r"o'|g'|sh|ch", caseSensitive: false).hasMatch('${l[k]}'), isFalse, reason: k);
      expect(RegExp('[а-яА-ЯёЁ]').hasMatch('${l[k]}'), isFalse, reason: 'uz_Latn кирилл: $k');
    }
  });

  test('хусусият хатоси (эга 2026-12-03): матнда устун [attr_<калит>]; калитсиз — устунсиз', () {
    String tr(String k) => {
          'smimp_err_attr_required': 'Мажбурий хусусият бўш {col}',
          'smimp_err_attr_value_invalid': 'Хусусият қиймати нотўғри {col}',
          'smimp_err_price_required': 'Нарх йўқ',
        }[k] ??
        k;
    expect(smImportErrorsText(['ATTR_REQUIRED volume_ml'], tr), 'Мажбурий хусусият бўш [attr_volume_ml]');
    expect(smImportErrorsText(['ATTR_VALUE_INVALID cleaner_form', 'PRICE_REQUIRED'], tr),
        'Хусусият қиймати нотўғри [attr_cleaner_form], Нарх йўқ');
    expect(smImportErrorsText(['ATTR_REQUIRED'], tr), 'Мажбурий хусусият бўш');
    expect(smImportErrorsText(['ATTR_REQUIRED Bad!'], tr), 'Мажбурий хусусият бўш', reason: 'нотўғри калит кўрсатилмайди');
  });
}