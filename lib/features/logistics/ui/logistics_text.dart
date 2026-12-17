// AVA Logistics — матн ёрдамчилари (хато матни, ҳудуд номи, сана).

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../data/logistics_repository.dart';
import '../domain/logistics_models.dart' show LogisticsPoint;

/// Сервер `details.reason` → фойдаланувчи матни (25-банд: ички код
/// кўрсатилмайди). Матни йўқ код — умумий матн.
String logisticsErrorText(BuildContext context, Object error) {
  final key = logisticsErrorKey(error);
  if (key != null) {
    final text = context.tr(key);
    if (text != key) return text;
  }
  return context.tr('logistics_err_generic');
}

/// Хато → матн калити (соф функция, тестланади). Сервер `CODE_ATTEMPTS_LOCKED`
/// (resource-exhausted: нотўғри код уринишлари чегараси) катта ҳарфда келади —
/// унинг калити `logistics_err_<reason>` қолипидан ташқарида
/// (`logistics_code_locked`): паритет фикстураси `callableReasons`да йўқ.
String? logisticsErrorKey(Object error) {
  if (error is! LogisticsException) return null;
  if (error.reason == 'CODE_ATTEMPTS_LOCKED' ||
      (error.code == 'resource-exhausted' && error.reason == error.code)) {
    return 'logistics_code_locked';
  }
  final chain = kLogisticsChainErrorKeys[error.reason];
  if (chain != null) return chain;
  final cash = kLogisticsCashErrorKeys[error.reason];
  if (cash != null) return cash;
  final release = kLogisticsReleaseErrorKeys[error.reason];
  if (release != null) return release;
  final terms = kLogisticsTermsErrorKeys[error.reason];
  if (terms != null) return terms;
  return error.l10nKey;
}

/// Жўнатиш шартлари (`createLogisticsOrder`, сервер rel/149-srv e62f1d7d, эга 2026-12-18): `termsVersion` шакли
/// бузуқ бўлса сервер `terms_version_invalid` билан рад этади — илова эски шартлар версиясини юбораётган бўлади
/// («Иловани янгиланг»). Калит `logistics_err_<reason>` қолипидан ТАШҚАРИДА: бу branch'даги паритет фикстураси
/// сервер branch'идан эски, `callableReasons`да бу код йўқ (release калитлари каби).
const kLogisticsTermsErrorKeys = <String, String>{
  'terms_version_invalid': 'logistics_terms_err_version',
};

/// «Қайта топшираман» (`releaseLogisticsLeg`, эга 2026-12-17) — шу callable'га хос янги сабаблар.
/// `logistics_err_<reason>` қолипидан ТАШҚАРИДА: бу branch'даги паритет фикстураси
/// (`functions_demand/test/fixtures/logistics_parity.json`) сервер branch'идан эски ва `callableReasons`да
/// бу кодлар йўқ — `logistics_err_*` калити паритет тестини бузарди. Умумий сабаблар (`not_assigned`,
/// `shipment_not_ready`, `leg_superseded`) — мавжуд `logistics_err_<reason>` матнлари.
const kLogisticsReleaseErrorKeys = <String, String>{
  'leg_picked_up': 'logistics_release_err_picked_up',
  'leg_not_releasable': 'logistics_release_err_not_releasable',
};

/// S57 нақд етказиш хатолари (`confirmDelivery`, эга 2026-11-14). Чегара сабаби ҳам шу:
/// `logistics_err_<reason>` қолипидан ташқарида — паритет фикстураси `callableReasons`ни бузмайди.
const kLogisticsCashErrorKeys = <String, String>{
  'cash_confirmation_required': 'logistics_cash_err_confirm',
  'cash_state_invalid': 'logistics_cash_err_state',
  'cash_collector_mismatch': 'logistics_cash_err_collector',
};

/// Йўл бўлакларини йиғиш хатолари (сервер катта ҳарфда, эга 2026-11-07).
/// `CODE_ATTEMPTS_LOCKED` каби `logistics_err_<reason>` қолипидан ташқарида —
/// паритет фикстураси `callableReasons`ни бузмаслиги учун.
const kLogisticsChainErrorKeys = <String, String>{
  'CHAIN_LOCKED': 'logistics_chain_err_locked',
  'CHAIN_NOT_LOCKED': 'logistics_chain_err_not_locked',
  'CHAIN_EXPIRED': 'logistics_chain_err_expired',
};

/// `toshkent_shahri` → «Toshkent shahri». Проекцияда фақат ID келади
/// (ижрочи карточкаси учун етарли; мижоз экранида манзил матни бор).
String logisticsGeoLabel(String id) {
  if (id.isEmpty) return '';
  return id
      .split('_')
      .where((w) => w.isNotEmpty)
      .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');
}

/// «Gurlan, Markaz 1 → Toshkent Shahri» — тўлов тасдиғи учун йўналиш матни.
/// Манзил матни бўлса — у; бўлмаса туман (ёки вилоят) ID'сидан [logisticsGeoLabel].
String logisticsRouteLabel(LogisticsPoint? from, LogisticsPoint? to) {
  String one(LogisticsPoint? p) {
    if (p == null) return '';
    if (p.addressText.trim().isNotEmpty) return p.addressText.trim();
    return logisticsGeoLabel(p.districtId.isNotEmpty ? p.districtId : p.regionId);
  }

  final a = one(from);
  final b = one(to);
  if (a.isEmpty && b.isEmpty) return '';
  return '$a → $b';
}

/// «07.10 14:05» — маҳаллий вақт.
String logisticsDateLabel(DateTime? d) {
  if (d == null) return '';
  final l = d.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(l.day)}.${two(l.month)} ${two(l.hour)}:${two(l.minute)}';
}
