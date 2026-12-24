import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';

/// S5 «AVA оилавий тармоғи» — оилавий хабарлар, альбомлар, робот созламалари (сервер `feat/family-network-srv` 180bf364:
/// functions/family_messages.js, family_config.js). Ҳамма ёзиш ва ҳисоб — СЕРВЕРДА (CLAUDE.md §18, §44): олувчилар,
/// чегаралар (≤ 300 расм / киши ≤ 50), push қоидаси, тасдиқ сони. Клиент фақат шу callable'ларни чақиради ва rules
/// рухсат берган ўқишларни қилади (ўз олувчи ёзуви; фаол олувчига — хабар, тарих, расмлар).
///
/// Номлар серверникидан (ўзгартирилмайди): коллекциялар `family_messages`, `family_message_recipients`; Storage
/// `family_albums/{messageId}/{uploaderKey}/{file}.jpg`, `_tmp/` — хабардан олдинги муқова.
const kFamilyMessagesCollection = 'family_messages';
const kFamilyRecipientsCollection = 'family_message_recipients';
const kFamilyAlbumsRoot = 'family_albums';

/// Сервер `family_config.MESSAGE_TYPES` (тартиб — яратиш экранидаги тартиб).
const kFamilyMessageTypes = [
  'wedding', 'circumcision', 'birth', 'birthday', 'gathering', 'hajj_umrah', 'condolence', 'album', 'other',
];

/// Таъзия — оғир-вазмин оҳанг, табрик тугмалари йўқ (эга 12-24 «албатта»; сервер CALM_TYPES).
const kFamilyCalmTypes = {'condolence'};

/// Табрик (AI матн) тугмаси кўрсатиладиган турлар.
const kFamilyGreetTypes = {'wedding', 'circumcision', 'birth', 'birthday', 'hajj_umrah'};

/// Тадбир санаси йўқ тур (альбом).
const kFamilyNoDateTypes = {'album'};

/// Сервер `family_config.TECH`: сарлавҳа ≤ 120, матн ≤ 2000, жой ≤ 200, бир чақирувда ≤ 20 файл, файл ≤ 8 MB.
const kFamilyTitleMax = 120;
const kFamilyTextMax = 2000;
const kFamilyPlaceMax = 200;
const kFamilyFilesPerCall = 20;

/// Йўлда телефон бўлмасин (сервер `uploaderKeyOf`): sha256(uid) нинг 16 hex белгиси.
String familyUploaderKey(String uid) => sha256.convert(utf8.encode(uid)).toString().substring(0, 16);

/// Файл номи (сервер FILE_RE / storage.rules: `[A-Za-z0-9_-]{8,40}.jpg`).
String familyPhotoFileName(String opId, int i) {
  final base = opId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
  final s = '${base.length > 30 ? base.substring(base.length - 30) : base}_$i';
  return '${s.padLeft(8, '0')}.jpg';
}

int? _ms(Object? v) {
  if (v is Timestamp) return v.millisecondsSinceEpoch;
  if (v is int) return v;
  if (v is num && v.isFinite) return v.toInt();
  return null;
}

String _s(Object? v) => v is String ? v : '';

/// Олувчи ёзувидаги қисқа нусха (`family_message_recipients/{mid}_{uid}`; рўйхат хабарнинг ўзини ўқимайди, §36).
@immutable
class FamilyMessageItem {
  const FamilyMessageItem({
    required this.messageId,
    required this.role,
    required this.active,
    required this.type,
    required this.title,
    this.eventAtMs,
    this.timeKnown = false,
    this.placeText = '',
    this.status = 'active',
    this.version = 1,
    this.authorNodeId = '',
    this.authorFirstName = '',
    this.confirmed = false,
    this.readAtMs,
    this.sentAtMs,
  });

  final String messageId;
  final String role;
  final bool active;
  final String type;
  final String title;
  final int? eventAtMs;
  final bool timeKnown;
  final String placeText;
  final String status;
  final int version;
  final String authorNodeId;
  final String authorFirstName;
  final bool confirmed;
  final int? readAtMs;
  final int? sentAtMs;

  bool get isAuthor => role == 'author';
  bool get isCancelled => status == 'cancelled';
  bool get unread => !isAuthor && readAtMs == null;

  /// Бузуқ/эски ёзув йиқитмайди (§26): messageId йўқ — null.
  static FamilyMessageItem? fromMap(Map<String, dynamic> d) {
    final id = _s(d['messageId']);
    if (id.isEmpty) return null;
    final sm = d['summary'] is Map ? Map<String, dynamic>.from(d['summary'] as Map) : const <String, dynamic>{};
    return FamilyMessageItem(
      messageId: id,
      role: _s(d['role']),
      active: d['active'] == true,
      type: kFamilyMessageTypes.contains(sm['type']) ? sm['type'] as String : 'other',
      title: _s(sm['title']),
      eventAtMs: _ms(sm['eventAtMs']),
      timeKnown: sm['timeKnown'] == true,
      placeText: _s(sm['placeText']),
      status: _s(sm['status']).isEmpty ? 'active' : _s(sm['status']),
      version: (sm['version'] is int) ? sm['version'] as int : 1,
      authorNodeId: _s(sm['authorNodeId']),
      authorFirstName: _s(sm['authorFirstName']),
      confirmed: d['confirmed'] == true,
      readAtMs: _ms(d['readAt']),
      sentAtMs: _ms(d['sentAt']),
    );
  }
}

/// Хабарнинг ўзи (`family_messages/{id}`; фақат фаол олувчи ўқийди).
@immutable
class FamilyMessage {
  const FamilyMessage({
    required this.id,
    required this.type,
    required this.title,
    this.text = '',
    this.eventAtMs,
    this.timeKnown = false,
    this.placeText = '',
    this.status = 'active',
    this.cancelReason = '',
    this.version = 1,
    this.authorNodeId = '',
    this.authorFirstName = '',
    this.recipientCount = 0,
    this.confirmedCount = 0,
    this.photoCount = 0,
    this.coverPath = '',
  });

  final String id;
  final String type;
  final String title;
  final String text;
  final int? eventAtMs;
  final bool timeKnown;
  final String placeText;
  final String status;
  final String cancelReason;
  final int version;
  final String authorNodeId;
  final String authorFirstName;
  final int recipientCount;
  final int confirmedCount;
  final int photoCount;
  final String coverPath;

  bool get isCancelled => status == 'cancelled';
  bool get isCalm => kFamilyCalmTypes.contains(type);

  static FamilyMessage fromMap(String id, Map<String, dynamic> d) {
    final place = d['place'] is Map ? Map<String, dynamic>.from(d['place'] as Map) : const <String, dynamic>{};
    int n(Object? v) => v is int && v >= 0 ? v : 0;
    return FamilyMessage(
      id: id,
      type: kFamilyMessageTypes.contains(d['type']) ? d['type'] as String : 'other',
      title: _s(d['title']),
      text: _s(d['text']),
      eventAtMs: _ms(d['eventAt']),
      timeKnown: d['timeKnown'] == true,
      placeText: _s(place['text']),
      status: _s(d['status']).isEmpty ? 'active' : _s(d['status']),
      cancelReason: _s(d['cancelReason']),
      version: d['version'] is int ? d['version'] as int : 1,
      authorNodeId: _s(d['authorNodeId']),
      authorFirstName: _s(d['authorFirstName']),
      recipientCount: n(d['recipientCount']),
      confirmedCount: n(d['confirmedCount']),
      photoCount: n(d['photoCount']),
      coverPath: _s(d['coverPath']),
    );
  }
}

/// Альбом расми (`family_messages/{id}/photos/{photoId}`): фақат Storage йўли — download URL сақланмайди (§23).
@immutable
class FamilyPhoto {
  const FamilyPhoto({required this.id, required this.path, this.uploaderNodeId = '', this.uploaderFirstName = '', this.caption = '', this.createdAtMs});
  final String id;
  final String path;
  final String uploaderNodeId;
  final String uploaderFirstName;
  final String caption;
  final int? createdAtMs;

  static FamilyPhoto? fromMap(String id, Map<String, dynamic> d) {
    final path = _s(d['path']);
    if (path.isEmpty) return null;
    return FamilyPhoto(
      id: id,
      path: path,
      uploaderNodeId: _s(d['uploaderNodeId']),
      uploaderFirstName: _s(d['uploaderFirstName']),
      caption: _s(d['caption']),
      createdAtMs: _ms(d['createdAt']),
    );
  }
}

/// Тарих ёзуви (`history/{id}`): ким, нима ўзгарди.
@immutable
class FamilyMessageEvent {
  const FamilyMessageEvent({required this.kind, required this.version, this.fields = const [], this.atMs});
  final String kind;
  final int version;
  final List<String> fields;
  final int? atMs;
}

/// Робот созламалари (сервер `family_config.normalizeUserSettings`; ҳужжат йўқ — сукут).
@immutable
class FamilyRobotSettings {
  const FamilyRobotSettings({
    this.bdMode = 'auto',
    this.bdDayOf = true,
    this.ceremonyMode = 'auto',
    this.msgPush = true,
    this.pinnedNodeIds = const [],
  });

  static const bdModes = ['auto', 'close', 'all', 'off'];
  static const ceremonyModes = ['auto', 'off'];

  final String bdMode;
  final bool bdDayOf;
  final String ceremonyMode;
  final bool msgPush;
  final List<String> pinnedNodeIds;

  static FamilyRobotSettings fromMap(Object? raw) {
    final m = raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};
    return FamilyRobotSettings(
      bdMode: bdModes.contains(m['bdMode']) ? m['bdMode'] as String : 'auto',
      bdDayOf: m['bdDayOf'] != false,
      ceremonyMode: ceremonyModes.contains(m['ceremonyMode']) ? m['ceremonyMode'] as String : 'auto',
      msgPush: m['msgPush'] != false,
      pinnedNodeIds: [for (final x in (m['pinnedNodeIds'] is List ? m['pinnedNodeIds'] as List : const [])) if (x is String) x],
    );
  }
}

/// `getFamilySettings` жавоби: созлама + шу фойдаланувчига очиқ қисмлар (босқичлар серверда).
@immutable
class FamilySettingsState {
  const FamilySettingsState({this.settings = const FamilyRobotSettings(), this.features = const {}});
  final FamilyRobotSettings settings;
  final Map<String, bool> features;

  bool get messages => features['messages'] == true;
  bool get albums => features['albums'] == true;
  bool get robot => features['robotBirthdays'] == true || features['robotCeremonies'] == true;

  static FamilySettingsState fromMap(Map<String, dynamic> m) {
    final f = m['features'] is Map ? Map<String, dynamic>.from(m['features'] as Map) : const <String, dynamic>{};
    return FamilySettingsState(
      settings: FamilyRobotSettings.fromMap(m['settings']),
      features: {for (final e in f.entries) e.key: e.value == true},
    );
  }
}

/// Тест учун абстракт; экранлар [FamilyMessagesApi] қабул қилади (бўлмаса [FirebaseFamilyMessagesApi]).
abstract class FamilyMessagesApi {
  /// `previewFamilyMessageRecipients({sides, includeNodeIds?, excludeNodeIds?})` → `{total, withAccount, withoutAccount, bySide, nodeIds}`.
  Future<Map<String, dynamic>> preview(Map<String, dynamic> args);

  /// `sendFamilyMessage({opId, type, title, text?, eventAtMs?, timeKnown?, place?, coverPath?, sides, includeNodeIds?, excludeNodeIds?})`
  /// → `{ok, messageId, recipientCount, withoutAccountCount}`.
  Future<Map<String, dynamic>> send(Map<String, dynamic> args);

  /// `updateFamilyMessage({opId, messageId, expectedVersion, patch, includeNodeIds?, removeNodeIds?, addSides?})`.
  Future<Map<String, dynamic>> update(Map<String, dynamic> args);

  /// `cancelFamilyMessage({opId, messageId, reason?})`.
  Future<Map<String, dynamic>> cancel(Map<String, dynamic> args);

  /// `confirmFamilyMessage({messageId})` → `{ok, confirmedCount | already}`.
  Future<Map<String, dynamic>> confirm(String messageId);

  /// `getFamilyMessageConfirmations({messageId})` (муаллиф) → `{recipientCount, confirmedCount, confirmed[{nodeId, atMs}]}`.
  Future<Map<String, dynamic>> confirmations(String messageId);

  /// `addFamilyAlbumPhotos({opId, messageId, files[{name, caption?}]})` → `{added, photoIds}`.
  Future<Map<String, dynamic>> addPhotos(Map<String, dynamic> args);

  /// `removeFamilyAlbumPhoto({opId, messageId, photoId})`.
  Future<Map<String, dynamic>> removePhoto(Map<String, dynamic> args);

  Future<FamilySettingsState> getSettings();

  /// `setFamilySettings({patch})` → сақланган созлама.
  Future<FamilyRobotSettings> setSettings(Map<String, dynamic> patch);

  /// Ўз олувчи ёзувлари — энг янгиси биринчи, бир саҳифа (тинглагичсиз; §36).
  Future<List<FamilyMessageItem>> myMessages(String uid, {int limit = 30});

  /// Ўқилмаган (муаллиф эмас, фаол) хабарлар сони — робот пуфакчаси учун, энг кўпи [limit].
  Future<int> unreadCount(String uid, {int limit = 5});

  Future<FamilyMessage?> message(String messageId);

  Future<List<FamilyMessageEvent>> history(String messageId, {int limit = 30});

  Future<List<FamilyPhoto>> photos(String messageId, {int limit = 60});

  /// Ўз ёзувида `readAt` (rules: фақат шу майдон, == request.time).
  Future<void> markRead(String messageId, String uid);

  /// Расм байтларини Storage'га юклаш (rules: фаол олувчи, янги файл, расм, < 8 MB). → Storage йўли.
  Future<String> uploadPhoto({required String messageId, required String uid, required String name, required Uint8List bytes});

  /// Кўрсатиш учун URL (rules шу пайтда текширади; URL ҳеч қаерда сақланмайди).
  Future<String> photoUrl(String path);
}

class FirebaseFamilyMessagesApi implements FamilyMessagesApi {
  FirebaseFamilyMessagesApi({FirebaseFunctions? functions, FirebaseFirestore? db, FirebaseStorage? storage})
      : _fnOverride = functions,
        _dbOverride = db,
        _stOverride = storage;

  final FirebaseFunctions? _fnOverride;
  final FirebaseFirestore? _dbOverride;
  final FirebaseStorage? _stOverride;
  FirebaseFunctions get _fn => _fnOverride ?? FirebaseFunctions.instance;
  FirebaseFirestore get _db => _dbOverride ?? FirebaseFirestore.instance;
  FirebaseStorage get _st => _stOverride ?? FirebaseStorage.instance;

  /// Сессия кеши: бир расм URL'и қайта сўралмайди.
  static final _urls = <String, String>{};

  Future<Map<String, dynamic>> _call(String name, [Map<String, dynamic>? args]) async {
    final res = await _fn.httpsCallable(name).call<dynamic>(args);
    final data = res.data;
    return data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
  }

  @override
  Future<Map<String, dynamic>> preview(Map<String, dynamic> args) => _call('previewFamilyMessageRecipients', args);

  @override
  Future<Map<String, dynamic>> send(Map<String, dynamic> args) => _call('sendFamilyMessage', args);

  @override
  Future<Map<String, dynamic>> update(Map<String, dynamic> args) => _call('updateFamilyMessage', args);

  @override
  Future<Map<String, dynamic>> cancel(Map<String, dynamic> args) => _call('cancelFamilyMessage', args);

  @override
  Future<Map<String, dynamic>> confirm(String messageId) => _call('confirmFamilyMessage', {'messageId': messageId});

  @override
  Future<Map<String, dynamic>> confirmations(String messageId) =>
      _call('getFamilyMessageConfirmations', {'messageId': messageId});

  @override
  Future<Map<String, dynamic>> addPhotos(Map<String, dynamic> args) => _call('addFamilyAlbumPhotos', args);

  @override
  Future<Map<String, dynamic>> removePhoto(Map<String, dynamic> args) => _call('removeFamilyAlbumPhoto', args);

  @override
  Future<FamilySettingsState> getSettings() async => FamilySettingsState.fromMap(await _call('getFamilySettings'));

  @override
  Future<FamilyRobotSettings> setSettings(Map<String, dynamic> patch) async =>
      FamilyRobotSettings.fromMap((await _call('setFamilySettings', {'patch': patch}))['settings']);

  @override
  Future<List<FamilyMessageItem>> myMessages(String uid, {int limit = 30}) async {
    final q = await _db
        .collection(kFamilyRecipientsCollection)
        .where('uid', isEqualTo: uid)
        .orderBy('sentAt', descending: true)
        .limit(limit)
        .get();
    return [for (final d in q.docs) if (FamilyMessageItem.fromMap(d.data()) case final m?) m];
  }

  @override
  Future<int> unreadCount(String uid, {int limit = 5}) async {
    final list = await myMessages(uid, limit: 10);
    return list.where((m) => m.active && m.unread && !m.isCancelled).take(limit).length;
  }

  @override
  Future<FamilyMessage?> message(String messageId) async {
    final s = await _db.collection(kFamilyMessagesCollection).doc(messageId).get();
    final d = s.data();
    return d == null ? null : FamilyMessage.fromMap(s.id, d);
  }

  @override
  Future<List<FamilyMessageEvent>> history(String messageId, {int limit = 30}) async {
    final q = await _db
        .collection(kFamilyMessagesCollection)
        .doc(messageId)
        .collection('history')
        .orderBy('at', descending: true)
        .limit(limit)
        .get();
    return [
      for (final d in q.docs)
        FamilyMessageEvent(
          kind: _s(d.data()['kind']),
          version: d.data()['v'] is int ? d.data()['v'] as int : 1,
          fields: [
            for (final c in (d.data()['changes'] is List ? d.data()['changes'] as List : const []))
              if (c is Map && c['field'] is String) c['field'] as String,
          ],
          atMs: _ms(d.data()['at']),
        ),
    ];
  }

  @override
  Future<List<FamilyPhoto>> photos(String messageId, {int limit = 60}) async {
    final q = await _db
        .collection(kFamilyMessagesCollection)
        .doc(messageId)
        .collection('photos')
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .get();
    return [for (final d in q.docs) if (FamilyPhoto.fromMap(d.id, d.data()) case final p?) p];
  }

  @override
  Future<void> markRead(String messageId, String uid) => _db
      .collection(kFamilyRecipientsCollection)
      .doc('${messageId}_$uid')
      .update({'readAt': FieldValue.serverTimestamp()});

  @override
  Future<String> uploadPhoto({required String messageId, required String uid, required String name, required Uint8List bytes}) async {
    final path = '$kFamilyAlbumsRoot/$messageId/${familyUploaderKey(uid)}/$name';
    await _st.ref(path).putData(bytes, SettableMetadata(contentType: 'image/jpeg'));
    return path;
  }

  @override
  Future<String> photoUrl(String path) async => _urls[path] ??= await _st.ref(path).getDownloadURL();
}
