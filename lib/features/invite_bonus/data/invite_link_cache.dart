import 'dart:async';
import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/firebase_functions_client.dart';
import '../../../core/utils/formatters.dart';
import 'invite_bonus_api.dart';

/// Қурилмадаги охирги `getMyInviteLink` жавоби: кимники ([owner] — рақам ID), қачон олинган ([atMs]) ва ўзи.
@immutable
class InviteLinkSnapshot {
  const InviteLinkSnapshot({required this.owner, required this.atMs, required this.state});

  final String owner;
  final int atMs;
  final InviteLinkState state;
}

/// «Таклиф бонуси» ҳолатининг қурилма кеши (эга 2026-12-26; SharedPreferences — лойиҳанинг маҳаллий сақлаш усули,
/// намуна: `HomeCardHints`). Профил қатори ва бош саҳифа карточкаси ФАҚАТ шу кешдан чизилади — экран очилишида
/// тармоқ чақируви йўқ. Янгиланиш: бош саҳифадан кўпи билан 24 соатда бир марта ([refreshIfStale]) ва улашиш варағи
/// ҳар очилганда ([refresh]). Firestore'дан ўқиш йўқ.
///
/// ФАҚАТ кўрсатиш учун: бонус бериш/бермаслик барибир серверда ҳал қилинади (CLAUDE.md §18, §44).
class InviteLinkCache {
  InviteLinkCache._();

  static const prefsKey = 'invite_link_state_v1';

  /// Кеш яроқлилик муддати. Шундан эски жавобдаги бонус ҳолатига ИШОНИЛМАЙДИ ([visibleFor]): админ дастурни
  /// ўчирса, офлайн қурилма ҳам кўпи билан шу муддатдан кейин бонус ёзувини кўрсатмай қўяди.
  static const ttl = Duration(hours: 24);

  /// Охирги ҳолат — профил қатори ва бош саҳифа тинглайди.
  static final ValueNotifier<InviteLinkSnapshot?> current = ValueNotifier<InviteLinkSnapshot?>(null);

  static String _homeAttemptOwner = '';
  static int? _homeAttemptAtMs;
  static String _inflightOwner = '';
  static Future<InviteLinkState>? _inflight;

  /// Рақам → кеш эгаси калити; телефон сессияси йўқ (меҳмон) — бўш.
  static String ownerOf(String phone) {
    final id = canonicalPhoneId(phone);
    return id.length >= 9 ? id : '';
  }

  /// Янги: `0 ≤ ёши < 24 соат` (роппа-роса 24 соат — эскирган; соат орқага сурилган бўлса ҳам эскирган).
  static bool isFresh(int atMs, int nowMs) {
    final age = nowMs - atMs;
    return age >= 0 && age < ttl.inMilliseconds;
  }

  /// Илова ишга тушганда (runApp'дан олдин) — фақат SharedPreferences, тармоқсиз.
  static Future<void> load({SharedPreferences? prefs}) async {
    try {
      final p = prefs ?? await SharedPreferences.getInstance();
      final raw = p.getString(prefsKey);
      if (raw == null || raw.isEmpty) return;
      final m = jsonDecode(raw);
      if (m is! Map) return;
      final owner = '${m['owner'] ?? ''}';
      final at = m['atMs'];
      final state = InviteLinkState.fromMap(m['state']);
      if (owner.isEmpty || at is! num || state == null) return;
      current.value = InviteLinkSnapshot(owner: owner, atMs: at.toInt(), state: state);
    } catch (_) {
      // Кеш йўқ ёки бузуқ — сервер жавоби кутилади; бонус кўрсатилмайди.
    }
  }

  /// Экранда ҲОЗИР кўрсатиш мумкин бўлган ҳолат (шу рақам учун): кеш янги — ўзи; эскирган — ўша ҳавола, лекин
  /// бонуссиз ([InviteLinkState.withoutBonus]); бошқа рақамники ёки йўқ — `null`.
  static InviteLinkState? visibleFor(String phone, {DateTime? now}) {
    final snap = current.value;
    final owner = ownerOf(phone);
    if (snap == null || owner.isEmpty || snap.owner != owner) return null;
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    return isFresh(snap.atMs, nowMs) ? snap.state : snap.state.withoutBonus();
  }

  /// Бош саҳифа: кеш эскирган бўлсагина янгилайди — кўпи билан 24 соатда бир марта. Муваффақиятсиз уриниш ҳам шу
  /// илова очилишида такрорланмайди (ҳар бош саҳифа очилишида тармоққа чиқилмайди). Хато — жим (лог).
  /// Қайтаради: тармоқ чақируви бошландими.
  static Future<bool> refreshIfStale({
    required String phone,
    InviteBonusApi? api,
    DateTime Function()? now,
    SharedPreferences? prefs,
  }) async {
    final owner = ownerOf(phone);
    if (owner.isEmpty) return false;
    final nowMs = (now ?? DateTime.now)().millisecondsSinceEpoch;
    final snap = current.value;
    if (snap != null && snap.owner == owner && isFresh(snap.atMs, nowMs)) return false;
    final attemptAt = _homeAttemptAtMs;
    if (_homeAttemptOwner == owner && attemptAt != null && isFresh(attemptAt, nowMs)) return false;
    _homeAttemptOwner = owner;
    _homeAttemptAtMs = nowMs;
    try {
      await refresh(phone: phone, api: api, now: now, prefs: prefs, source: 'home');
    } catch (e) {
      // [refresh] ўзи лог ёзган; бош саҳифада хато кўрсатилмайди. Аноним сессия — тармоққа чиқилмади: уриниш
      // сарфланмади (телефон сессияси пайдо бўлгач қайта).
      if (inviteErrorIsLocalSkip(e)) {
        _homeAttemptAtMs = null;
        return false;
      }
    }
    return true;
  }

  /// Сервердан янги ҳолат (улашиш варағи — ҳар очилганда). Бир вақтдаги иккинчи чақирув ўша сўровни кутади.
  /// Меҳмон — тармоққа чиқилмайди, `PHONE_REQUIRED` ташланади.
  static Future<InviteLinkState> refresh({
    required String phone,
    InviteBonusApi? api,
    DateTime Function()? now,
    SharedPreferences? prefs,
    String source = 'sheet',
  }) {
    final owner = ownerOf(phone);
    if (owner.isEmpty) {
      return Future<InviteLinkState>.error(FirebaseFunctionsException(
        code: 'unauthenticated',
        message: AvaFunctions.anonSkippedMessage,
        details: const <String, dynamic>{'code': AvaFunctions.phoneRequiredCode},
      ));
    }
    final running = _inflight;
    if (running != null && _inflightOwner == owner) return running;
    final future = _fetch(owner, api ?? const FirebaseInviteBonusApi(), now ?? DateTime.now, prefs, source);
    _inflightOwner = owner;
    _inflight = future;
    // Тугагач бўшатилади; хато ҳам чақирувчига ўзгармай етади.
    unawaited(future.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
      if (identical(_inflight, future)) _inflight = null;
    }));
    return future;
  }

  static Future<InviteLinkState> _fetch(
    String owner,
    InviteBonusApi api,
    DateTime Function() now,
    SharedPreferences? prefs,
    String source,
  ) async {
    final sw = Stopwatch()..start();
    try {
      final state = await api.getMyInviteLink();
      final atMs = now().millisecondsSinceEpoch;
      current.value = InviteLinkSnapshot(owner: owner, atMs: atMs, state: state);
      try {
        final p = prefs ?? await SharedPreferences.getInstance();
        await p.setString(prefsKey, jsonEncode(<String, dynamic>{'owner': owner, 'atMs': atMs, 'state': state.toMap()}));
      } catch (_) {
        // Сақлаб бўлмади — шу сессияда хотирадаги ҳолат ишлайди.
      }
      _log(source, 'ok enabled=${state.bonusOn}', sw);
      return state;
    } catch (e) {
      _log(source, 'error errorCode=${inviteErrorCode(e)}', sw);
      rethrow;
    }
  }

  // Рақам, код ва ҳавола логга ЁЗИЛМАЙДИ (CLAUDE.md §24).
  static void _log(String source, String result, Stopwatch sw) =>
      debugPrint('[InviteLink] action=refresh source=$source result=$result durationMs=${sw.elapsedMilliseconds}');

  @visibleForTesting
  static void resetForTest() {
    current.value = null;
    _homeAttemptOwner = '';
    _homeAttemptAtMs = null;
    _inflightOwner = '';
    _inflight = null;
  }
}
