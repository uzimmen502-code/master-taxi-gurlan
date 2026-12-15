import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import '../core/l10n/l10n_extension.dart';
import '../core/utils/phone_launcher.dart';

/// Бошқа одамнинг телефонини очиш — ФАҚАТ сервер `revealContact` орқали (махфийлик 2-қисм, эга 2026-12-15;
/// шартнома `docs/privacy2_contract.md` §4.1). Сервер: телефон билан кириш шарт, мақсад фаол ва алоқа ёқилган,
/// кунлик чеклов (`settings/privacy.revealDailyLimit`), 24 соатда такрори бепул, аудит.
///
/// Очилган рақам ҲЕЧ ЕРДА сақланмайди: [revealAndCall] уни шу заҳоти `tel:`га беради ва ташлаб юборади
/// (экран ҳолатига, кешга ёки логга тушмайди).
abstract final class ContactRevealKind {
  static const clip = 'clip';
  static const shopItem = 'shop_item';

  /// `id` = дўкон эгасининг `ownerUid`'и.
  static const shop = 'shop';

  /// `id` = канал эгасининг `ownerUid`'и.
  static const channel = 'channel';
  static const ad = 'ad';
}

/// Сервер жавоби (`{ok, phone, own, free, used, limit}`).
class ContactRevealResult {
  const ContactRevealResult({required this.phone, this.own = false, this.free = false, this.used = 0, this.limit = 0});

  /// 12 рақам (`998…`).
  final String phone;

  /// Ўзининг эълони/дўкони (ҳисобга олинмайди).
  final bool own;

  /// 24 соат ичида шу мақсад аллақачон очилган (ҳисобга олинмайди).
  final bool free;
  final int used;
  final int limit;
}

/// Сервер хатоси: [code] — `details.code` (ички диагностика коди, масалан `REVEAL_LIMIT`).
class ContactRevealException implements Exception {
  const ContactRevealException(this.code, {this.limit, this.resetAtMs});

  final String code;
  final int? limit;
  final int? resetAtMs;

  @override
  String toString() => 'ContactRevealException($code)';
}

class ContactRevealService {
  ContactRevealService({FirebaseFunctions? functions}) : _functions = functions;

  final FirebaseFunctions? _functions;

  /// Тест учун: callable ўрнига (сўров → жавоб; хато — [FirebaseFunctionsException] ёки [ContactRevealException]).
  @visibleForTesting
  static Future<Map<String, dynamic>> Function(Map<String, dynamic> request)? callOverride;

  Future<ContactRevealResult> reveal({required String kind, required String id}) async {
    final target = id.trim();
    if (target.isEmpty) throw const ContactRevealException('INVALID_REQUEST');
    final req = <String, dynamic>{'kind': kind, 'id': target};
    Map<String, dynamic> data;
    try {
      final o = callOverride;
      if (o != null) {
        data = await o(req);
      } else {
        final res = await (_functions ?? FirebaseFunctions.instance).httpsCallable('revealContact').call<Object?>(req);
        final raw = res.data;
        data = raw is Map ? Map<String, dynamic>.from(raw) : const {};
      }
    } on FirebaseFunctionsException catch (e) {
      throw contactRevealExceptionFrom(e);
    }
    final phone = '${data['phone'] ?? ''}'.replaceAll(RegExp(r'\D'), '');
    if (data['ok'] != true || phone.length < 9) throw const ContactRevealException('TARGET_NOT_FOUND');
    int asInt(Object? v) => v is num ? v.toInt() : 0;
    return ContactRevealResult(
      phone: phone,
      own: data['own'] == true,
      free: data['free'] == true,
      used: asInt(data['used']),
      limit: asInt(data['limit']),
    );
  }
}

/// [FirebaseFunctionsException] → [ContactRevealException] (`details.code`; бўлмаса HTTP ҳолатидан).
ContactRevealException contactRevealExceptionFrom(FirebaseFunctionsException e) {
  final d = e.details is Map ? Map<String, dynamic>.from(e.details as Map) : const <String, dynamic>{};
  var code = '${d['code'] ?? ''}'.trim();
  if (code.isEmpty) {
    code = switch (e.code) {
      'unauthenticated' => 'UNAUTHENTICATED',
      'resource-exhausted' => 'REVEAL_LIMIT',
      'not-found' => 'TARGET_NOT_FOUND',
      'invalid-argument' => 'INVALID_REQUEST',
      _ => 'REVEAL_FAILED',
    };
  }
  return ContactRevealException(
    code,
    limit: d['limit'] is num ? (d['limit'] as num).toInt() : null,
    resetAtMs: d['resetAtMs'] is num ? (d['resetAtMs'] as num).toInt() : null,
  );
}

/// Сервер коди → фойдаланувчи матни калити (3 тилда, `assets/lang`).
String contactRevealErrorKey(String code) => switch (code) {
      'UNAUTHENTICATED' || 'PHONE_LOGIN_REQUIRED' => 'contact_reveal_login_required',
      'REVEAL_LIMIT' => 'contact_reveal_limit',
      'CONTACT_HIDDEN' => 'contact_reveal_hidden',
      'TARGET_NOT_FOUND' || 'TARGET_INACTIVE' => 'contact_reveal_unavailable',
      _ => 'tv_market_call_failed',
    };

/// «Қўнғироқ» тугмаси: сервердан рақамни олади ва дарҳол теради. Хато — фойдаланувчи тилида snackbar
/// (ички код — фақат логда). `true` — терувчи очилди.
Future<bool> revealAndCall(
  BuildContext context, {
  required String kind,
  required String id,
  ContactRevealService? service,
  Future<bool> Function(String phone)? dial,
}) async {
  String? errorKey;
  int? limit;
  var ok = false;
  try {
    final r = await (service ?? ContactRevealService()).reveal(kind: kind, id: id);
    ok = await (dial ?? callPhone)(r.phone);
    if (!ok) errorKey = 'tv_market_call_failed';
  } on ContactRevealException catch (e) {
    debugPrint('[ContactReveal] $kind: ${e.code}');
    errorKey = contactRevealErrorKey(e.code);
    limit = e.limit;
  } catch (e) {
    debugPrint('[ContactReveal] $kind: REVEAL_FAILED $e');
    errorKey = 'tv_market_call_failed';
  }
  if (errorKey != null && context.mounted) {
    var text = context.tr(errorKey);
    if (limit != null) text = text.replaceAll('{limit}', '$limit');
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
  }
  return ok;
}
