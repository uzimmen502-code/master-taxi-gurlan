import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

import '../../../core/firebase_functions_client.dart';

/// «Таклиф бонуси» (эга 2026-12-26): шахсий таклиф ҳаволаси ва бонус ҳолати — `getMyInviteLink` жавоби
/// (functions/invite_bonus.js). Ҳавола дастур ўчиқ бўлса ҳам берилади; [enabled] — бонус ШУ фойдаланувчи учун
/// ёқилганми (босқич / синовчи / туман — фақат сервер ҳал қилади). [amount] ва [maxPerInviter] фақат [enabled]
/// бўлганда келади. Сумма — бутун сон (CLAUDE.md §8); иловада ҳеч қандай сумма ёки чегара ёзиб қўйилмаган.
@immutable
class InviteLinkState {
  const InviteLinkState({
    required this.code,
    required this.url,
    required this.enabled,
    this.amount,
    this.maxPerInviter,
    this.rewardedCount = 0,
  });

  final String code;

  /// `https://<хост>/r/<code>` — улашиладиган ҳавола.
  final String url;
  final bool enabled;
  final int? amount;
  final int? maxPerInviter;

  /// Бонус берилган таклифлар сони.
  final int rewardedCount;

  /// Бонус ёзувини кўрсатиш мумкин: сервер «ёқилган» деди ВА сумма маълум. Акс ҳолда бонус ҳақида ҲЕЧ НАРСА
  /// кўрсатилмайди (қатор изоҳи, варақ, бош саҳифа карточкаси — ҳаммаси шу битта шартга қарайди).
  bool get bonusOn => enabled && (amount ?? 0) > 0;

  /// Шу ҳаволанинг бонуссиз кўриниши (кеш эскирганда: ҳавола ўзгармайди, бонус ҳолати эса номаълум).
  InviteLinkState withoutBonus() =>
      InviteLinkState(code: code, url: url, enabled: false, rewardedCount: rewardedCount);

  /// Сервер жавоби ёки қурилма кеши → ҳолат; ҳавола ёки код йўқ/нотўғри — `null`.
  static InviteLinkState? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final code = '${raw['code'] ?? ''}'.trim();
    final url = '${raw['url'] ?? ''}'.trim();
    if (code.isEmpty || !url.startsWith('https://')) return null;
    final enabled = raw['enabled'] == true;
    return InviteLinkState(
      code: code,
      url: url,
      enabled: enabled,
      amount: enabled ? _positiveInt(raw['amount']) : null,
      maxPerInviter: enabled ? _positiveInt(raw['maxPerInviter']) : null,
      rewardedCount: _positiveInt(raw['rewardedCount']) ?? 0,
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'code': code,
        'url': url,
        'enabled': enabled,
        'amount': amount,
        'maxPerInviter': maxPerInviter,
        'rewardedCount': rewardedCount,
      };
}

/// Мусбат БУТУН сон; каср, манфий, ноль ёки сон эмас — `null` (пул ҳеч қачон каср эмас).
int? _positiveInt(Object? v) =>
    (v is num && v.isFinite && v > 0 && v == v.truncateToDouble()) ? v.toInt() : null;

/// Сервер жавоби кутилган шаклда эмас (ҳавола йўқ) — чақирувчи «юклаб бўлмади» ҳолатини кўрсатади.
class InviteBonusBadResponse implements Exception {
  const InviteBonusBadResponse();

  @override
  String toString() => 'InviteBonusBadResponse';
}

/// `claimInvite` натижасининг иловага керакли ягона маъноси: сақланган код билан нима қилинади.
enum InviteClaimOutcome {
  /// `{ok: true, status: granted | pending}` — сервер даъвони сақлади ва ўзи якунлайди → код ўчирилади.
  accepted,

  /// Рад, `details.final == true` — бу код энди ҳеч қачон ишламайди → код ўчирилади.
  rejectedFinal,

  /// Рад `final: false` / `final` йўқ / тармоқ хатоси — код сақланади, кейинги илова очилишида қайта.
  retryLater,
}

/// Муваффақиятли жавоб → натижа (соф). Кутилмаган шакл — эҳтиёт йўли: код сақланади.
InviteClaimOutcome inviteClaimOutcomeOfResponse(Object? data) =>
    data is Map && data['ok'] == true ? InviteClaimOutcome.accepted : InviteClaimOutcome.retryLater;

/// Хато → натижа (соф): фақат сервернинг аниқ `final: true` белгиси кодни ўчиради.
InviteClaimOutcome inviteClaimOutcomeOfError(Object error) =>
    _details(error)['final'] == true ? InviteClaimOutcome.rejectedFinal : InviteClaimOutcome.retryLater;

/// Ички диагностика коди (лог учун): `details.code` (масалан `NOT_NEW_USER`), бўлмаса Functions коди ёки хато тури.
String inviteErrorCode(Object error) {
  final code = _details(error)['code'];
  if (code is String && code.isNotEmpty) return code;
  if (error is FirebaseFunctionsException) return error.code;
  return error.runtimeType.toString();
}

/// Телефон сессияси йўқ: сервер `PHONE_REQUIRED` ёки аноним сессияда тармоққа чиқмай ташланган ўша хато.
bool inviteErrorIsPhoneRequired(Object error) => inviteErrorCode(error) == AvaFunctions.phoneRequiredCode;

/// Чақирув тармоққа чиқмаган (аноним сессия, [AvaFunctions.callUsPhoneOnly]) — «уриниш» ҳисобланмайди.
bool inviteErrorIsLocalSkip(Object error) =>
    error is FirebaseFunctionsException && error.message == AvaFunctions.anonSkippedMessage;

Map<dynamic, dynamic> _details(Object error) {
  if (error is FirebaseFunctionsException) {
    final d = error.details;
    if (d is Map) return d;
  }
  return const <dynamic, dynamic>{};
}

/// Иккита фойдаланувчи callable'и. Firestore'дан тўғридан-тўғри ўқиш ЙЎҚ (ҳамма ҳолат шу жавобларда).
abstract class InviteBonusApi {
  /// `getMyInviteLink({})`. Хато: `PHONE_REQUIRED` (телефон сессияси йўқ), тармоқ, [InviteBonusBadResponse].
  Future<InviteLinkState> getMyInviteLink();

  /// `claimInvite({code})` — хом жавоб (`{ok, status, reason?}`); рад — `FirebaseFunctionsException`
  /// (`details {code, messages, final}`). Талқин: [inviteClaimOutcomeOfResponse] / [inviteClaimOutcomeOfError].
  Future<Object?> claimInvite(String code);
}

/// Сервер: us-central1 (functions/invite_bonus.js `functions.https.onCall`) — [AvaFunctions.callUsPhoneOnly].
class FirebaseInviteBonusApi implements InviteBonusApi {
  const FirebaseInviteBonusApi({FirebaseFunctions? functions}) : _functions = functions;

  final FirebaseFunctions? _functions;

  @override
  Future<InviteLinkState> getMyInviteLink() async {
    final res =
        await AvaFunctions.callUsPhoneOnly<Object?>('getMyInviteLink', const <String, dynamic>{}, _functions);
    final state = InviteLinkState.fromMap(res.data);
    if (state == null) throw const InviteBonusBadResponse();
    return state;
  }

  @override
  Future<Object?> claimInvite(String code) async {
    final res =
        await AvaFunctions.callUsPhoneOnly<Object?>('claimInvite', <String, dynamic>{'code': code}, _functions);
    return res.data;
  }
}
