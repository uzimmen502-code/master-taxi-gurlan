import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'invite_bonus_api.dart';
import 'invite_link_cache.dart';
import 'pending_invite_code.dart';

/// Сақланган таклиф коди билан ҲОЗИР нима қилинади (соф қарор — [planInviteClaim]).
enum InviteClaimPlan {
  /// Код йўқ.
  idle,

  /// Код 14 кундан эски — ўчирилади, серверга юборилмайди.
  expire,

  /// Телефон сессияси йўқ (меҳмон) — код сақланади, чақирув йўқ.
  waitPhone,

  /// Шу илова очилишида уриниш бўлган — кейинги очилишда.
  waitNextStart,

  /// `claimInvite` чақирилади.
  call,
}

/// Соф қарор. Тартиб муҳим: муддат ҳар доим биринчи (14 кундан кейин код барибир ўчади), сўнг телефон, сўнг
/// «бир очилишда бир уриниш».
InviteClaimPlan planInviteClaim({
  required bool hasCode,
  required int storedAtMs,
  required int nowMs,
  required bool hasPhoneSession,
  required bool attemptedThisStart,
}) {
  if (!hasCode) return InviteClaimPlan.idle;
  if (PendingInviteCode.isExpired(storedAtMs, nowMs)) return InviteClaimPlan.expire;
  if (!hasPhoneSession) return InviteClaimPlan.waitPhone;
  if (attemptedThisStart) return InviteClaimPlan.waitNextStart;
  return InviteClaimPlan.call;
}

/// Соф: сервер жавобидан кейин код ўчириладими. Қабул қилинди (берилди ёки кутмоқда — сервер ўзи якунлайди) ёки
/// якуний рад — ўчади; `final: false` / тармоқ — қолади.
bool inviteClaimDropsCode(InviteClaimOutcome outcome) => outcome != InviteClaimOutcome.retryLater;

/// Бир ишга туширишнинг натижаси (лог ва тест учун).
enum InviteClaimRun { idle, expired, waitPhone, waitNextStart, busy, accepted, rejectedFinal, retryLater }

/// Сақланган кодни серверга юборувчи (эга 2026-12-26). Чақирув жойлари — бош саҳифа: биринчи кадрдан кейин (бошқа
/// кутаётган ҳаволалар қаторида), телефон сессияси пайдо бўлганда ва илова ишлаб турганда янги код келганда.
///
/// Таклиф қилинган одамга ҲЕЧ ҚАЧОН хато кўрсатилмайди; илова ишга тушишини кутдирмайди (чақирувчи `unawaited`);
/// ҳеч қачон хато ташламайди. Бир илова очилишида кўпи билан БИТТА тармоқ уриниши. Такрор чақирув хавфсиз —
/// сервер бир одамга битта даъво сақлайди (`ALREADY_CLAIMED` — якуний рад).
class InviteClaimRunner {
  InviteClaimRunner._();

  static bool _attempted = false;
  static bool _running = false;

  static Future<InviteClaimRun> run({
    required String phone,
    InviteBonusApi? api,
    DateTime Function()? now,
    SharedPreferences? prefs,
  }) async {
    if (_running) return InviteClaimRun.busy;
    _running = true;
    final sw = Stopwatch()..start();
    try {
      final stored = await PendingInviteCode.read(prefs: prefs);
      final plan = planInviteClaim(
        hasCode: stored != null,
        storedAtMs: stored?.atMs ?? 0,
        nowMs: (now ?? DateTime.now)().millisecondsSinceEpoch,
        hasPhoneSession: InviteLinkCache.ownerOf(phone).isNotEmpty,
        attemptedThisStart: _attempted,
      );
      if (stored == null) return InviteClaimRun.idle;
      switch (plan) {
        case InviteClaimPlan.idle:
          return InviteClaimRun.idle;
        case InviteClaimPlan.expire:
          await PendingInviteCode.drop(code: stored.code, reason: 'expired', prefs: prefs);
          return InviteClaimRun.expired;
        case InviteClaimPlan.waitPhone:
          return InviteClaimRun.waitPhone;
        case InviteClaimPlan.waitNextStart:
          return InviteClaimRun.waitNextStart;
        case InviteClaimPlan.call:
          break;
      }
      // Тармоққа чиқишдан ОЛДИН белгиланади: параллел иккинчи чақирув ҳам уринмайди.
      _attempted = true;
      InviteClaimOutcome outcome;
      String detail;
      try {
        final data = await (api ?? const FirebaseInviteBonusApi()).claimInvite(stored.code);
        outcome = inviteClaimOutcomeOfResponse(data);
        detail = 'status=${_statusOf(data)}';
      } catch (e) {
        if (inviteErrorIsLocalSkip(e)) {
          // Аноним сессия — тармоққа чиқилмади: уриниш сарфланмади, телефон пайдо бўлгач қайта.
          _attempted = false;
          _log('skipped_no_session', sw);
          return InviteClaimRun.waitPhone;
        }
        outcome = inviteClaimOutcomeOfError(e);
        detail = 'errorCode=${inviteErrorCode(e)}';
      }
      if (inviteClaimDropsCode(outcome)) {
        await PendingInviteCode.drop(code: stored.code, reason: outcome.name, prefs: prefs);
      }
      _log('${outcome.name} $detail', sw);
      return switch (outcome) {
        InviteClaimOutcome.accepted => InviteClaimRun.accepted,
        InviteClaimOutcome.rejectedFinal => InviteClaimRun.rejectedFinal,
        InviteClaimOutcome.retryLater => InviteClaimRun.retryLater,
      };
    } catch (e) {
      _log('error ${e.runtimeType}', sw);
      return InviteClaimRun.retryLater;
    } finally {
      _running = false;
    }
  }

  static String _statusOf(Object? data) {
    final s = data is Map ? data['status'] : null;
    return (s == 'granted' || s == 'pending') ? '$s' : 'unknown';
  }

  // Рақам ва код логга ЁЗИЛМАЙДИ (CLAUDE.md §24).
  static void _log(String result, Stopwatch sw) =>
      debugPrint('[InviteClaim] action=claim result=$result durationMs=${sw.elapsedMilliseconds}');

  @visibleForTesting
  static void resetForTest() {
    _attempted = false;
    _running = false;
  }
}
