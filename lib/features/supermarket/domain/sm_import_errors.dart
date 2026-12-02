// «AVA Супермаркет» Excel импорти — сервер диагностика коди → фойдаланувчи матни (CLAUDE.md 25).
// Кодлар манбаси: functions/supermarket_import.js (validateRow / validateSheet / analyse / writeRow),
// functions/supermarket.js (validateOffer / validateCost / upsertOfferTx), sm_farmer_direct.js
// (validateOfferExtras), wholesale_import_images.js (IMAGE_*). Ҳамкор ва админ экрани — ягона helper.

/// Матни бор кодлар; калит — `smimp_err_<code>` (3 тилда, `assets/lang/*.json`).
const kSmImportErrorCodes = <String>{
  // Артикул
  'SKU_REQUIRED', 'SKU_INVALID', 'SKU_DUPLICATE', 'SKU_NOT_SUPERMARKET', 'SKU_NOT_OWNED', 'OFFER_NOT_OWNED',
  // Таксономия
  'GROUP_ID_INVALID', 'GROUP_UNKNOWN', 'CATEGORY_ID_INVALID', 'CATEGORY_MISMATCH', 'TAXONOMY_MISSING',
  'FARMER_CONTRACT_REQUIRED',
  // Нав / сифат / ном
  'VARIETY_INVALID', 'VARIETY_ID_INVALID', 'VARIETY_TOO_LONG', 'NAME_MISSING', 'NAME_TOO_LONG', 'NAME_INVALID',
  'QUALITY_MISSING', 'QUALITY_TOO_LONG', 'DESCRIPTION_INVALID',
  // Бирлик / қадоқ / миқдор
  'PACK_LABEL_INVALID', 'UNIT_INVALID', 'STEP_INVALID', 'WEIGHED_INVALID', 'PACK_QTY_INVALID', 'PACK_UNIT_INVALID',
  'HARVEST_YEAR_INVALID', 'PACKS_INVALID', 'MIN_QTY_INVALID',
  // Нарх / қолдиқ / ҳолат / харид
  'PRICE_REQUIRED', 'PRICE_NOT_INT', 'PRICE_INVALID', 'STOCK_REQUIRED', 'STOCK_INVALID', 'SM_STATUS_INVALID',
  'PURCHASE_PRICE_REQUIRED', 'PURCHASE_PRICE_INVALID', 'SUPPLIER_INVALID',
  // Расм
  'IMAGE_URL_INVALID', 'IMAGE_URLS_INVALID', 'IMAGE_FETCH_FAILED', 'IMAGE_BLOCKED_HOST', 'IMAGE_TOO_LARGE',
  'IMAGE_NOT_IMAGE', 'IMAGE_TIMEOUT', 'PHOTO_REQUIRED',
  // Гуруҳ хусусиятлари (эга 2026-12-03): «ATTR_REQUIRED <калит>» — матнда устун [attr_<калит>]
  'ATTR_REQUIRED', 'ATTR_VALUE_INVALID', 'ATTRS_INVALID',
  // Ёзув
  'WRITE_FAILED',
};

/// Устун кўрсатиладиган хусусият кодлари: матнда `{col}` → `[attr_<калит>]`.
const _kAttrCodes = {'ATTR_REQUIRED', 'ATTR_VALUE_INVALID'};

/// Код → матн калити. `validateOffer` шакли «CODE offer.path» бўлса — биринчи сўз олинади.
/// Номаълум код — умумий матн (ички код фойдаланувчига кўрсатилмайди).
String smImportErrorKey(String code) {
  final c = code.trim().split(' ').first;
  return kSmImportErrorCodes.contains(c) ? 'smimp_err_${c.toLowerCase()}' : 'smimp_err_generic';
}

/// Қатор хатолари → битта матн («, » билан); бир хил матн такрорланмайди. Хусусият хатосида — қайси устун.
String smImportErrorsText(Iterable<String> codes, String Function(String key) tr) => {
      for (final c in codes) _errorText(c, tr),
    }.join(', ');

String _errorText(String code, String Function(String key) tr) {
  final parts = code.trim().split(' ');
  final text = tr(smImportErrorKey(code));
  if (_kAttrCodes.contains(parts.first) && parts.length > 1 && RegExp(r'^[a-z][a-z0-9_]{1,39}$').hasMatch(parts[1])) {
    return text.replaceAll('{col}', '[attr_${parts[1]}]');
  }
  return text.replaceAll(' {col}', '').replaceAll('{col}', '');
}
