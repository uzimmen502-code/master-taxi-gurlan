import 'dart:async';

import 'package:flutter/material.dart';

import '../screens/family_claim_screen.dart';
import 'family_api.dart';

/// Шажара таклиф ҳаволаси (S1 §10.1–10.2, K10): `https://master-taxi-gurlan.web.app/i/<token>` (сервер
/// `sendTreeLinkInvite` telegram канали `AVA_PUBLIC_BASE/i/<token>` қайтаради; токен — 32 белги base64url).
/// Уч йўл билан келади — ҳаммаси шу навбатга тушади, бош саҳифа очилгач «Ҳа, бу менман» экрани очилади:
/// 1) Android App Link (`/i/` — AndroidManifest intent-filter), 2) Play Install Referrer `ava_inv=<token>`
/// (сервер `playUrlWithInvite`), 3) иловада ҳаволани қўйиш майдони (§22-14, App Link ишламаса).
/// Дўкон ҳаволаси механизми (`PendingShopLink`) билан бир хил тартиб — алоҳида тизим эмас.
class PendingTreeInvite {
  PendingTreeInvite._();

  /// Сервер `TOKEN_RE` (tree_claim.js): `^[A-Za-z0-9_-]{32}$`.
  static final tokenRe = RegExp(r'^[A-Za-z0-9_-]{32}$');

  /// App Link хости (manifest ва `web/.well-known/assetlinks.json` билан бир хил).
  static const host = 'master-taxi-gurlan.web.app';

  static String? _token;

  /// Янги ҳавола келди — бош саҳифа тинглайди.
  static final ValueNotifier<int> arrivals = ValueNotifier<int>(0);

  /// `/i/<token>` ҳаволасидан токен; бизники эмас ёки нотўғри — `null`.
  static String? tokenFromUri(Uri uri) {
    if (uri.scheme != 'https' || uri.host != host) return null;
    final seg = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (seg.length != 2 || seg.first != 'i') return null;
    return tokenRe.hasMatch(seg[1]) ? seg[1] : null;
  }

  /// Фойдаланувчи қўйган матн: тўлиқ ҳавола, ҳавола бор хабар ёки фақат токен.
  static String? tokenFromText(String text) {
    final t = text.trim();
    if (tokenRe.hasMatch(t)) return t;
    final m = RegExp(r'https://[^\s]+').allMatches(t);
    for (final x in m) {
      final uri = Uri.tryParse(x.group(0)!.replaceAll(RegExp(r'[).,»"]+$'), ''));
      final tok = uri == null ? null : tokenFromUri(uri);
      if (tok != null) return tok;
    }
    return null;
  }

  /// Install Referrer: `ava_inv=<token>` (Play бир марта декод қилади; тўлиқ кодланган бўлса — бир марта очамиз).
  static String? tokenFromReferrer(String? referrer) {
    var s = (referrer ?? '').trim();
    if (s.isEmpty || s.length > 512) return null;
    try {
      if (!s.contains('=') && s.contains('%')) s = Uri.decodeComponent(s);
      final tok = Uri.splitQueryString(s)['ava_inv']?.trim() ?? '';
      return tokenRe.hasMatch(tok) ? tok : null;
    } catch (_) {
      return null;
    }
  }

  /// App Link навбатга. `false` — бизнинг таклиф ҳаволаси эмас.
  static bool captureAppLink(Uri uri) {
    final tok = tokenFromUri(uri);
    if (tok == null) return false;
    _put(tok, 'app_link');
    return true;
  }

  static bool captureInstallReferrer(String? referrer) {
    final tok = tokenFromReferrer(referrer);
    if (tok == null || _token != null) return false;
    _put(tok, 'install_referrer');
    return true;
  }

  static void _put(String token, String source) {
    _token = token;
    // Токен — бир марталик калит: логга ЁЗИЛМАЙДИ (CLAUDE.md §24).
    debugPrint('[PendingTreeInvite] action=capture source=$source');
    arrivals.value++;
  }

  /// Android: `AppLinks().uriLinkStream` (broadcast нусха — дўкон ҳаволаси ҳам шу оқимни тинглайди).
  static StreamSubscription<Uri> listenAppLinks(Stream<Uri> links) => links.listen(
        captureAppLink,
        onError: (Object e) => debugPrint('[PendingTreeInvite] app link stream: ${e.runtimeType}'),
      );

  /// Бош саҳифа: навбатда таклиф бўлса — «Ҳа, бу менман» экрани (бир марта).
  static Future<void> openIfAny(BuildContext context, {FamilyApi? api}) async {
    final tok = take();
    if (tok == null || !context.mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => FamilyClaimScreen(api: api ?? FirebaseFamilyApi(), token: tok),
    ));
  }

  static bool get hasPending => _token != null;

  /// Бир марта олинади.
  static String? take() {
    final t = _token;
    _token = null;
    return t;
  }

  @visibleForTesting
  static void resetForTest() => _token = null;
}
