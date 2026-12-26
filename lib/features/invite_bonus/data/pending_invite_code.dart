import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/app_share.dart' show kAvaWebHost;

/// «Таклиф бонуси» (эга 2026-12-26): янги фойдаланувчи кимнинг ҳаволаси орқали келгани — таклиф КОДИ.
/// Икки йўл билан келади, иккаласи ҳам фақат шу ерга САҚЛАЙДИ (экран очилмайди, фойдаланувчига ҳеч нарса кўрсатилмайди):
/// 1) Play Install Referrer `ava_ref=<code>` — мавжуд бир марталик ўқиш (`InstallReferrerLink.checkOnce`);
/// 2) Android App Link `https://master-taxi-gurlan.web.app/r/<code>` — AndroidManifest `/r/` ва `main.dart` оқими.
/// Код қурилмада қолади (илова қайта очилса ҳам) — телефон сессияси пайдо бўлгач `InviteClaimRunner` серверга юборади.
///
/// Биринчи сақланган код устувор: муддати ўтмаган код турганда кейин келган бошқа код уни АЛМАШТИРМАЙДИ (эга қарори:
/// бонус — фойдаланувчи ҚАЙСИ ҳавола орқали ўрнатган бўлса ўшанга; ўрнатиш ҳаволаси ҳар доим биринчи келади).
class PendingInviteCode {
  PendingInviteCode._();

  /// Сервер `CODE_RE` (functions/invite_bonus.js): 10 белги, Crockford base32 (i, l, o, u йўқ), кичик ҳарф.
  static final codeRe = RegExp(r'^[0-9a-hjkmnp-tv-z]{10}$');

  /// Install Referrer калити (сервер `REFERRER_KEY`).
  static const referrerKey = 'ava_ref';

  /// Ҳавола йўлининг биринчи бўлаги (сервер `PAGE_PATH` = `/r`).
  static const pathSegment = 'r';

  /// App Link хости (manifest ва `web/.well-known/assetlinks.json` билан бир хил).
  static const host = kAvaWebHost;

  /// Сақланган код шунча вақтдан кейин барибир ўчирилади (сервер жавобидан қатъи назар).
  static const maxAge = Duration(days: 14);

  static const prefsCodeKey = 'invite_pending_code';
  static const prefsAtKey = 'invite_pending_code_at_ms';

  /// Янги код сақланди — бош саҳифа тинглайди (илова ишлаб турганда ҳавола босилса).
  static final ValueNotifier<int> arrivals = ValueNotifier<int>(0);

  /// Ёзиш/ўчириш навбати: ҳавола оқими ва юборувчи бир-бирининг устидан ёзмайди.
  static Future<void> _queue = Future<void>.value();

  /// Сервер `normCode` билан бир хил: четдаги бўшлиқсиз, кичик ҳарф → қолип. Нотўғри — `null`.
  static String? normalize(String? raw) {
    final c = (raw ?? '').trim().toLowerCase();
    return codeRe.hasMatch(c) ? c : null;
  }

  /// `https://<хост>/r/<code>` → код; бизники эмас ёки нотўғри — `null`.
  static String? codeFromUri(Uri uri) {
    if (uri.scheme != 'https' || uri.host != host) return null;
    final seg = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (seg.length != 2 || seg.first != pathSegment) return null;
    return normalize(seg[1]);
  }

  /// Install Referrer: `ava_ref=<code>` (Play бир марта декод қилади; тўлиқ кодланган бўлса — бир марта очамиз).
  static String? codeFromReferrer(String? referrer) {
    var s = (referrer ?? '').trim();
    if (s.isEmpty || s.length > 512) return null;
    try {
      if (!s.contains('=') && s.contains('%')) s = Uri.decodeComponent(s);
      return normalize(Uri.splitQueryString(s)[referrerKey]);
    } catch (_) {
      return null;
    }
  }

  /// Муддати ўтганми: `ёши ≥ 14 кун` (роппа-роса 14 кун — ўтган).
  static bool isExpired(int storedAtMs, int nowMs) => nowMs - storedAtMs >= maxAge.inMilliseconds;

  /// App Link → сақлаш. `false` — бизнинг таклиф ҳаволаси эмас.
  static Future<bool> captureAppLink(Uri uri, {SharedPreferences? prefs, DateTime Function()? now}) {
    final code = codeFromUri(uri);
    if (code == null) return Future<bool>.value(false);
    return _store(code, 'app_link', prefs, now);
  }

  /// Install Referrer → сақлаш. `false` — referrer'да таклиф коди йўқ.
  static Future<bool> captureInstallReferrer(String? referrer, {SharedPreferences? prefs, DateTime Function()? now}) {
    final code = codeFromReferrer(referrer);
    if (code == null) return Future<bool>.value(false);
    return _store(code, 'install_referrer', prefs, now);
  }

  static Future<bool> _store(String code, String source, SharedPreferences? prefs, DateTime Function()? now) =>
      _enqueue(() async {
        try {
          final p = prefs ?? await SharedPreferences.getInstance();
          final nowMs = (now ?? DateTime.now)().millisecondsSinceEpoch;
          final old = normalize(p.getString(prefsCodeKey));
          final oldAt = p.getInt(prefsAtKey);
          if (old != null && oldAt != null && !isExpired(oldAt, nowMs)) {
            _log('capture', 'source=$source result=${old == code ? 'duplicate' : 'kept_first'}');
            return true;
          }
          await p.setString(prefsCodeKey, code);
          await p.setInt(prefsAtKey, nowMs);
          _log('capture', 'source=$source result=stored');
          arrivals.value++;
        } catch (e) {
          _log('capture', 'source=$source result=error ${e.runtimeType}');
        }
        return true;
      });

  /// Сақланган код ва сақланган вақти; йўқ ёки бузуқ — `null`. Муддатни чақирувчи текширади ([isExpired]).
  static Future<({String code, int atMs})?> read({SharedPreferences? prefs}) => _enqueue(() async {
        try {
          final p = prefs ?? await SharedPreferences.getInstance();
          final code = normalize(p.getString(prefsCodeKey));
          final at = p.getInt(prefsAtKey);
          return (code == null || at == null) ? null : (code: code, atMs: at);
        } catch (_) {
          return null;
        }
      });

  /// Кодни ўчириш. [code] — фақат ШУ код турган бўлса ўчирилади (орада бошқаси сақланган бўлса тегилмайди).
  static Future<void> drop({required String code, required String reason, SharedPreferences? prefs}) =>
      _enqueue(() async {
        try {
          final p = prefs ?? await SharedPreferences.getInstance();
          if (normalize(p.getString(prefsCodeKey)) != code) return;
          await p.remove(prefsCodeKey);
          await p.remove(prefsAtKey);
          _log('drop', 'reason=$reason');
        } catch (e) {
          _log('drop', 'reason=$reason result=error ${e.runtimeType}');
        }
      });

  /// Android: `AppLinks().uriLinkStream` (broadcast нусха — дўкон ва шажара ҳаволалари ҳам шу оқимни тинглайди).
  static StreamSubscription<Uri> listenAppLinks(Stream<Uri> links) => links.listen(
        (uri) => unawaited(captureAppLink(uri)),
        onError: (Object e) => debugPrint('[PendingInviteCode] app link stream: ${e.runtimeType}'),
      );

  static Future<T> _enqueue<T>(Future<T> Function() job) {
    final done = _queue.then((_) => job());
    _queue = done.then<void>((_) {}, onError: (Object _) {});
    return done;
  }

  // Код — таклиф қилувчини аниқлайди: логга ЁЗИЛМАЙДИ (CLAUDE.md §24).
  static void _log(String action, String rest) => debugPrint('[PendingInviteCode] action=$action $rest');

  @visibleForTesting
  static void resetForTest() => _queue = Future<void>.value();
}
