// «Таклиф бонуси» (эга 2026-12-26): сақланган таклиф кодини серверга юбориш — соф қарор ([planInviteClaim]) ва юборувчи
// ([InviteClaimRunner]). Шартнома (functions/invite_bonus.js `claimInvite`): `{ok, status: granted|pending}` → код
// ўчади; рад `details.final == true` → ўчади; `final: false` / тармоқ → қолади, бир илова очилишида бир уриниш;
// 14 кундан кейин барибир ўчади; меҳмонда чақирув йўқ.
import 'package:ava_gurlan/core/firebase_functions_client.dart';
import 'package:ava_gurlan/features/invite_bonus/data/invite_bonus_api.dart';
import 'package:ava_gurlan/features/invite_bonus/data/invite_claim.dart';
import 'package:ava_gurlan/features/invite_bonus/data/pending_invite_code.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _code = 'abcdefghjk';
const _phone = '998901234567';
final _t0 = DateTime.utc(2026, 12, 26, 10);

class _Api implements InviteBonusApi {
  final codes = <String>[];
  Object? reply = const <String, dynamic>{'ok': true, 'status': 'granted'};
  Object? error;

  @override
  Future<Object?> claimInvite(String code) async {
    codes.add(code);
    final e = error;
    if (e != null) throw e;
    return reply;
  }

  @override
  Future<InviteLinkState> getMyInviteLink() => throw UnimplementedError();
}

/// Сервер рад жавоби: `HttpsError(status, матн, {code, messages, final?})`.
FirebaseFunctionsException _reject(String code, {bool? isFinal, String status = 'failed-precondition'}) =>
    FirebaseFunctionsException(
      code: status,
      message: 'матн',
      details: <String, dynamic>{
        'code': code,
        'messages': const {'uz_Cyrl': 'к', 'uz_Latn': 'l', 'ru': 'р'},
        if (isFinal != null) 'final': isFinal,
      },
    );

Future<SharedPreferences> _stored({DateTime? at, String code = _code}) async {
  SharedPreferences.setMockInitialValues({
    PendingInviteCode.prefsCodeKey: code,
    PendingInviteCode.prefsAtKey: (at ?? _t0).millisecondsSinceEpoch,
  });
  PendingInviteCode.resetForTest();
  InviteClaimRunner.resetForTest();
  return SharedPreferences.getInstance();
}

Future<InviteClaimRun> _run(_Api api, {String phone = _phone, DateTime? now}) =>
    InviteClaimRunner.run(phone: phone, api: api, now: () => now ?? _t0.add(const Duration(minutes: 5)));

void main() {
  group('соф қарор planInviteClaim', () {
    InviteClaimPlan plan({bool code = true, int ageMs = 0, bool phone = true, bool attempted = false}) => planInviteClaim(
          hasCode: code,
          storedAtMs: 1000,
          nowMs: 1000 + ageMs,
          hasPhoneSession: phone,
          attemptedThisStart: attempted,
        );
    final max = PendingInviteCode.maxAge.inMilliseconds;

    test('код йўқ → idle; телефон + код → call', () {
      expect(plan(code: false), InviteClaimPlan.idle);
      expect(plan(), InviteClaimPlan.call);
    });

    test('меҳмон → waitPhone (чақирув йўқ); шу очилишда уриниш бўлган → waitNextStart', () {
      expect(plan(phone: false), InviteClaimPlan.waitPhone);
      expect(plan(attempted: true), InviteClaimPlan.waitNextStart);
      expect(plan(phone: false, attempted: true), InviteClaimPlan.waitPhone);
    });

    test('14 кун чегараси: 1 мс кам — call; роппа-роса 14 кун — expire (меҳмон ва «уринган» бўлса ҳам)', () {
      expect(plan(ageMs: max - 1), InviteClaimPlan.call);
      expect(plan(ageMs: max), InviteClaimPlan.expire);
      expect(plan(ageMs: max, phone: false), InviteClaimPlan.expire);
      expect(plan(ageMs: max, attempted: true), InviteClaimPlan.expire);
      expect(plan(ageMs: max * 3), InviteClaimPlan.expire);
    });
  });

  group('жавоб талқини (соф)', () {
    test('ok → accepted (берилди ҳам, кутмоқда ҳам); кутилмаган шакл → retryLater', () {
      expect(inviteClaimOutcomeOfResponse({'ok': true, 'status': 'granted'}), InviteClaimOutcome.accepted);
      expect(inviteClaimOutcomeOfResponse({'ok': true, 'status': 'pending', 'reason': 'INVITEE_NOT_VERIFIED'}),
          InviteClaimOutcome.accepted);
      expect(inviteClaimOutcomeOfResponse(null), InviteClaimOutcome.retryLater);
      expect(inviteClaimOutcomeOfResponse('ok'), InviteClaimOutcome.retryLater);
      expect(inviteClaimOutcomeOfResponse({'ok': false}), InviteClaimOutcome.retryLater);
    });

    test('рад: фақат final == true — якуний; false / йўқ / тармоқ — қайта', () {
      expect(inviteClaimOutcomeOfError(_reject('NOT_NEW_USER', isFinal: true)), InviteClaimOutcome.rejectedFinal);
      expect(inviteClaimOutcomeOfError(_reject('PROGRAM_OFF', isFinal: false)), InviteClaimOutcome.retryLater);
      expect(inviteClaimOutcomeOfError(_reject('PHONE_REQUIRED', status: 'unauthenticated')), InviteClaimOutcome.retryLater);
      expect(inviteClaimOutcomeOfError(FirebaseFunctionsException(code: 'unavailable', message: 'x')),
          InviteClaimOutcome.retryLater);
      expect(inviteClaimOutcomeOfError(Exception('network')), InviteClaimOutcome.retryLater);
      expect(
        inviteClaimOutcomeOfError(FirebaseFunctionsException(code: 'x', message: 'x', details: const {'final': 'true'})),
        InviteClaimOutcome.retryLater,
        reason: 'фақат мантиқий true',
      );
    });

    test('код ўчириладими: accepted ва rejectedFinal — ҳа; retryLater — йўқ', () {
      expect(inviteClaimDropsCode(InviteClaimOutcome.accepted), isTrue);
      expect(inviteClaimDropsCode(InviteClaimOutcome.rejectedFinal), isTrue);
      expect(inviteClaimDropsCode(InviteClaimOutcome.retryLater), isFalse);
    });

    test('диагностик код ва «телефон керак» белгиси', () {
      expect(inviteErrorCode(_reject('SELF_INVITE', isFinal: true)), 'SELF_INVITE');
      expect(inviteErrorCode(FirebaseFunctionsException(code: 'unavailable', message: 'x')), 'unavailable');
      expect(inviteErrorIsPhoneRequired(_reject('PHONE_REQUIRED', status: 'unauthenticated')), isTrue);
      expect(inviteErrorIsPhoneRequired(_reject('PROGRAM_OFF', isFinal: false)), isFalse);
      expect(inviteErrorIsLocalSkip(_reject('PHONE_REQUIRED', status: 'unauthenticated')), isFalse,
          reason: 'сервер жавоби — тармоқ уриниши бўлган');
    });
  });

  group('InviteClaimRunner', () {
    test('код йўқ → idle, чақирув йўқ', () async {
      SharedPreferences.setMockInitialValues({});
      PendingInviteCode.resetForTest();
      InviteClaimRunner.resetForTest();
      final api = _Api();
      expect(await _run(api), InviteClaimRun.idle);
      expect(api.codes, isEmpty);
    });

    test('берилди → accepted, сақланган код юборилади ва ўчади', () async {
      final prefs = await _stored();
      final api = _Api();
      expect(await _run(api), InviteClaimRun.accepted);
      expect(api.codes, [_code]);
      expect(prefs.getString(PendingInviteCode.prefsCodeKey), isNull);
      expect(prefs.getInt(PendingInviteCode.prefsAtKey), isNull);
      // Кейинги чақирувда юборадиган нарса йўқ.
      expect(await _run(api), InviteClaimRun.idle);
      expect(api.codes, hasLength(1));
    });

    test('кутмоқда (pending) → accepted, код ўчади (сервер ўзи якунлайди)', () async {
      final prefs = await _stored();
      final api = _Api()..reply = const {'ok': true, 'status': 'pending', 'reason': 'INVITEE_NOT_VERIFIED'};
      expect(await _run(api), InviteClaimRun.accepted);
      expect(prefs.getString(PendingInviteCode.prefsCodeKey), isNull);
    });

    test('якуний рад (final: true) → код ўчади, хато ташланмайди', () async {
      final prefs = await _stored();
      final api = _Api()..error = _reject('NOT_NEW_USER', isFinal: true);
      expect(await _run(api), InviteClaimRun.rejectedFinal);
      expect(api.codes, [_code]);
      expect(prefs.getString(PendingInviteCode.prefsCodeKey), isNull);
    });

    test('final: false → код қолади; шу очилишда иккинчи уриниш ЙЎҚ; кейинги очилишда — қайта', () async {
      final prefs = await _stored();
      final api = _Api()..error = _reject('PROGRAM_OFF', isFinal: false);
      expect(await _run(api), InviteClaimRun.retryLater);
      expect(prefs.getString(PendingInviteCode.prefsCodeKey), _code);
      expect(await _run(api), InviteClaimRun.waitNextStart);
      expect(await _run(api), InviteClaimRun.waitNextStart);
      expect(api.codes, hasLength(1), reason: 'бир илова очилишида кўпи билан бир уриниш');

      // Илова қайта очилди (хотирадаги белги йўқ) — энди дастур ёқилган.
      InviteClaimRunner.resetForTest();
      api.error = null;
      expect(await _run(api), InviteClaimRun.accepted);
      expect(api.codes, [_code, _code]);
      expect(prefs.getString(PendingInviteCode.prefsCodeKey), isNull);
    });

    test('тармоқ хатоси / final йўқ рад → код қолади, бир уриниш', () async {
      for (final error in <Object>[
        Exception('socket'),
        FirebaseFunctionsException(code: 'unavailable', message: 'x'),
        _reject('PHONE_REQUIRED', status: 'unauthenticated'),
        _reject('ACCOUNT_AGE_UNKNOWN', isFinal: false, status: 'unavailable'),
      ]) {
        final prefs = await _stored();
        final api = _Api()..error = error;
        expect(await _run(api), InviteClaimRun.retryLater, reason: '$error');
        expect(prefs.getString(PendingInviteCode.prefsCodeKey), _code, reason: '$error');
        expect(await _run(api), InviteClaimRun.waitNextStart);
        expect(api.codes, hasLength(1));
      }
    });

    test('меҳмон → чақирув йўқ, код қолади, уриниш сарфланмайди; телефон пайдо бўлгач юборилади', () async {
      final prefs = await _stored();
      final api = _Api();
      expect(await _run(api, phone: ''), InviteClaimRun.waitPhone);
      expect(await _run(api, phone: '12345'), InviteClaimRun.waitPhone);
      expect(api.codes, isEmpty);
      expect(prefs.getString(PendingInviteCode.prefsCodeKey), _code);
      expect(await _run(api), InviteClaimRun.accepted);
      expect(api.codes, [_code]);
    });

    test('аноним сессия (тармоққа чиқилмаган ўтказиб юбориш) — уриниш сарфланмайди', () async {
      final prefs = await _stored();
      final api = _Api()
        ..error = FirebaseFunctionsException(
          code: 'unauthenticated',
          message: AvaFunctions.anonSkippedMessage,
          details: const <String, dynamic>{'code': AvaFunctions.phoneRequiredCode},
        );
      expect(await _run(api), InviteClaimRun.waitPhone);
      expect(prefs.getString(PendingInviteCode.prefsCodeKey), _code);
      api.error = null;
      expect(await _run(api), InviteClaimRun.accepted, reason: 'шу очилишда қайта уриниш мумкин');
    });

    test('14 кун: роппа-роса 14 кун — чақирувсиз ўчади; 1 мс кам — юборилади', () async {
      var prefs = await _stored();
      var api = _Api();
      expect(await _run(api, now: _t0.add(PendingInviteCode.maxAge)), InviteClaimRun.expired);
      expect(api.codes, isEmpty);
      expect(prefs.getString(PendingInviteCode.prefsCodeKey), isNull);

      prefs = await _stored();
      api = _Api();
      final justBefore = _t0.add(PendingInviteCode.maxAge).subtract(const Duration(milliseconds: 1));
      expect(await _run(api, now: justBefore), InviteClaimRun.accepted);
      expect(api.codes, [_code]);
    });

    test('муддати ўтган код меҳмонда ҳам ўчади (чақирувсиз)', () async {
      final prefs = await _stored();
      final api = _Api();
      expect(await _run(api, phone: '', now: _t0.add(const Duration(days: 20))), InviteClaimRun.expired);
      expect(api.codes, isEmpty);
      expect(prefs.getString(PendingInviteCode.prefsCodeKey), isNull);
    });

    test('бир вақтдаги иккинчи чақирув уринмайди (busy)', () async {
      await _stored();
      final api = _Api();
      final first = _run(api);
      expect(await _run(api), InviteClaimRun.busy);
      expect(await first, InviteClaimRun.accepted);
      expect(api.codes, hasLength(1));
    });
  });
}
