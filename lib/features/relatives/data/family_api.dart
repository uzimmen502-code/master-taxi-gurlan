import 'dart:math';

import 'package:cloud_functions/cloud_functions.dart';

/// «Қариндошларим» (оилавий тармоқ, S1 сервер API — `feat/family-network-srv`): ҳамма ёзиш ва ҳисоб СЕРВЕРДА
/// (CLAUDE.md §18, §44). Клиент фақат шу callable'ларни чақиради; номлар ва аргументлар серверникидан
/// (functions/tree_family.js, index.js `sendTreeLinkInvite` / `respondTreeLinkInvite` / `undoTreeOperation`,
/// phone_verification.js `getMyPhoneVerification`) — ўзгартирилмайди.
///
/// Тест учун абстракт: экранлар [FamilyApi] қабул қилади (бўлмаса [FirebaseFamilyApi]).
abstract class FamilyApi {
  /// `getFamilyView({knownFp?, generationsRootId?})` → `{ok, fp, componentId, selfId, notModified?, stale?, rows,
  /// generations?, selfMissing?}`.
  Future<Map<String, dynamic>> getFamilyView({String? knownFp, String? generationsRootId});

  /// `addTreeRelative` (§8) → `{ok, nodeId, touchedIds, placeholderIds, historyId, onAva?, inviteSuggested?}`.
  Future<Map<String, dynamic>> addTreeRelative(Map<String, dynamic> args);

  /// `updateTreePerson` (§9.1) → `{ok, nodeId, changed, historyId?}`.
  Future<Map<String, dynamic>> updateTreePerson(Map<String, dynamic> args);

  /// `setTreeMarriage` (§9.2): `{opId, aId, bId, action:'divorce'|'remove'|'marry', dateMs?}`.
  Future<Map<String, dynamic>> setTreeMarriage(Map<String, dynamic> args);

  /// `setTreePersonDeceased` (§9.3): `{opId, nodeId, isDeceased, deathDateMs?, deathYear?}`.
  Future<Map<String, dynamic>> setTreePersonDeceased(Map<String, dynamic> args);

  /// `sendTreeLinkInvite` v2 (§10.1): `{nodeId, channel:'ava'|'telegram', toPhone?, phoneVerifyAware:true}` →
  /// ava: `{ok, inviteId, alreadySent?}`; telegram: `{ok, inviteId, url, expiresAtMs}`.
  Future<Map<String, dynamic>> sendTreeLinkInvite(Map<String, dynamic> args);

  /// `getTreeInvite({token}|{inviteId})` (§10.2) → `{ok, inviteId, status, inviterFirstName, nodeFirstName, relationCode,
  /// expiresAtMs?, channel, boundToOtherPhone, alreadyInFamily}`.
  Future<Map<String, dynamic>> getTreeInvite({String? token, String? inviteId});

  /// `respondTreeLinkInvite({inviteId}|{token}, accept, phoneVerifyAware:true)` (§10.3) →
  /// `{ok, status, componentId?, personId?, conflicts?, bonus?}`.
  Future<Map<String, dynamic>> respondTreeLinkInvite({String? token, String? inviteId, required bool accept});

  /// `undoTreeOperation({historyId})` → `{ok, alreadyUndone?}`.
  Future<Map<String, dynamic>> undoTreeOperation(String historyId);

  /// `getMyPhoneVerification()` → `{verified, verifiedAtMs, method, gateActive}`.
  Future<Map<String, dynamic>> getMyPhoneVerification();

  /// `ensureMyTree()` → `{ok, componentId, personId, migrated}` (эски рўйхат шажарага кўчади, тугалланмаган claim давоми).
  Future<Map<String, dynamic>> ensureMyTree();

  /// «Хабар ёзиш» (сервер `openFamilyChat`, feat/family-network-srv 7e3ca1f5): бир оиладаги AVA'га уланган тирик
  /// қариндош билан `deal_chats` чати → `chatId`. Рақам жавобда йўқ.
  Future<String> openFamilyChat(String nodeId);
}

class FirebaseFamilyApi implements FamilyApi {
  FirebaseFamilyApi({FirebaseFunctions? functions}) : _fnOverride = functions;

  final FirebaseFunctions? _fnOverride;
  FirebaseFunctions get _fn => _fnOverride ?? FirebaseFunctions.instance;

  Future<Map<String, dynamic>> _call(String name, [Map<String, dynamic>? args]) async {
    final res = await _fn.httpsCallable(name).call<dynamic>(args);
    final data = res.data;
    return data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
  }

  @override
  Future<Map<String, dynamic>> getFamilyView({String? knownFp, String? generationsRootId}) => _call('getFamilyView', {
        if (knownFp != null && knownFp.isNotEmpty) 'knownFp': knownFp,
        if (generationsRootId != null && generationsRootId.isNotEmpty) 'generationsRootId': generationsRootId,
      });

  @override
  Future<Map<String, dynamic>> addTreeRelative(Map<String, dynamic> args) => _call('addTreeRelative', args);

  @override
  Future<Map<String, dynamic>> updateTreePerson(Map<String, dynamic> args) => _call('updateTreePerson', args);

  @override
  Future<Map<String, dynamic>> setTreeMarriage(Map<String, dynamic> args) => _call('setTreeMarriage', args);

  @override
  Future<Map<String, dynamic>> setTreePersonDeceased(Map<String, dynamic> args) =>
      _call('setTreePersonDeceased', args);

  @override
  Future<Map<String, dynamic>> sendTreeLinkInvite(Map<String, dynamic> args) =>
      _call('sendTreeLinkInvite', {...args, 'phoneVerifyAware': true});

  @override
  Future<Map<String, dynamic>> getTreeInvite({String? token, String? inviteId}) => _call('getTreeInvite', {
        if (token != null && token.isNotEmpty) 'token': token,
        if (inviteId != null && inviteId.isNotEmpty) 'inviteId': inviteId,
      });

  @override
  Future<Map<String, dynamic>> respondTreeLinkInvite({String? token, String? inviteId, required bool accept}) =>
      _call('respondTreeLinkInvite', {
        if (token != null && token.isNotEmpty) 'token': token,
        if (inviteId != null && inviteId.isNotEmpty) 'inviteId': inviteId,
        'accept': accept,
        // S0/S1 §22а-4: янги илова телефон тасдиғини билади — PHONE_NOT_VERIFIED (Telegram ойнаси) олади.
        'phoneVerifyAware': true,
      });

  @override
  Future<Map<String, dynamic>> undoTreeOperation(String historyId) =>
      _call('undoTreeOperation', {'historyId': historyId});

  @override
  Future<Map<String, dynamic>> getMyPhoneVerification() => _call('getMyPhoneVerification');

  @override
  Future<Map<String, dynamic>> ensureMyTree() => _call('ensureMyTree');

  @override
  Future<String> openFamilyChat(String nodeId) async {
    final r = await _call('openFamilyChat', {'nodeId': nodeId});
    final id = '${r['chatId'] ?? ''}';
    if (id.isEmpty) throw StateError('openFamilyChat: chatId missing');
    return id;
  }
}

/// Бир амал — бир `opId` (сервер `tree_ops/{uid}_{opId}`: қайта юборилса сақланган натижа, CLAUDE.md §21).
/// Сервер шакли: `^[A-Za-z0-9_.:-]{4,128}$`.
String newFamilyOpId([Random? rnd]) {
  final r = rnd ?? Random.secure();
  final a = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final b = r.nextInt(1 << 32).toRadixString(36);
  final c = r.nextInt(1 << 32).toRadixString(36);
  return 'app-$a-$b$c';
}

/// Сервер хатосининг диагностик коди (`details.code`, масалан `TREE_SPOUSE_EXISTS`). Йўқ — бўш.
String familyErrorCode(Object error) {
  if (error is FirebaseFunctionsException) {
    final d = error.details;
    if (d is Map && d['code'] is String) return d['code'] as String;
  }
  return '';
}

/// Сервер 3 тилда берган матн (`details.messages[lang]`, tree_core.treeError). Йўқ — `null` (клиент ўз матнини олади).
String? familyServerMessage(Object error, String lang) {
  if (error is! FirebaseFunctionsException) return null;
  final d = error.details;
  if (d is! Map) return null;
  final m = d['messages'];
  if (m is! Map) return null;
  final v = m[lang] ?? m['uz_Cyrl'];
  return v is String && v.trim().isNotEmpty ? v.trim() : null;
}
