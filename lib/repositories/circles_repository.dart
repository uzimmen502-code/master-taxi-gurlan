import 'package:cloud_firestore/cloud_firestore.dart';

import '../features/circles/utils/circle_type_spec.dart';
import '../models/circle.dart';
import '../models/circle_chat_message.dart';
import '../models/circle_event.dart';
import '../models/circle_member.dart';
import '../models/circle_photo.dart';
import '../models/circle_post.dart';

/// Ёзув + унинг ҳужжати (кейинги «аввалгилари» бети учун курсор).
typedef CircleDoc<T> = ({T item, DocumentSnapshot<Map<String, dynamic>> snap});

/// Бир бет: ёзувлар (сервер тартибида) ва бет тўлиқми (аввалгилари бўлиши мумкин).
typedef CirclePageResult<T> = ({List<CircleDoc<T>> docs, bool full});

/// "Mening yaqinlarim" — Circle (Davra) dvigateli. MVP: sinfdoshlar.
///
/// Avto-qo'shilish: foydalanuvchi maktab + yil kiritsa, deterministik davra
/// ID hosil bo'ladi (`SchoolNormalizer`); davra bor bo'lsa qo'shiladi, yo'q
/// bo'lsa yaratiladi (birinchi a'zo — owner). Adashsa `leaveCircle`.
///
/// userId — har joyda `canonicalPhoneId` (998...), `users` doc id bilan bir xil.
class CirclesRepository {
  CirclesRepository({FirebaseFirestore? db})
      : _db = db ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _circles =>
      _db.collection('circles');

  Future<Circle?> getCircle(String circleId) async {
    final snap = await _circles.doc(circleId).get();
    return snap.exists ? Circle.fromDoc(snap) : null;
  }

  /// Avto-qo'shilishdan oldin "mavjud davra taklifi" — deterministik ID bo'yicha.
  Future<Circle?> suggestCircle({
    required CircleTypeSpec spec,
    required Map<String, String> inputs,
  }) {
    return getCircle(spec.buildKey(inputs));
  }

  Stream<Circle?> watchCircle(String circleId) {
    return _circles
        .doc(circleId)
        .snapshots()
        .map((s) => s.exists ? Circle.fromDoc(s) : null);
  }

  /// Davraga avto-qo'shilish (yoki yaratish). Tipga bog'liq kalit/sarlavha/meta
  /// `CircleTypeSpec` orqali keladi — bitta dvigatel barcha tiplarni qo'llaydi.
  /// Atomik tranzaksiya: davrani yaratadi/topadi + a'zolik + memberCount.
  Future<Circle> joinOrCreateCircle({
    required CircleTypeSpec spec,
    required Map<String, String> inputs,
    required CircleMember member,
  }) async {
    final id = spec.buildKey(inputs);
    final circleRef = _circles.doc(id);
    final memberRef = circleRef.collection('members').doc(member.userId);

    await _db.runTransaction((tx) async {
      final cSnap = await tx.get(circleRef);
      final mSnap = await tx.get(memberRef);
      final circleIsNew = !cSnap.exists;

      if (circleIsNew) {
        final circle = Circle(
          id: id,
          type: spec.type,
          title: spec.buildTitle(inputs),
          normKey: id,
          meta: spec.buildMeta(inputs),
          ownerId: member.userId,
        );
        final map = circle.toCreateMap();
        map['memberCount'] = 1; // birinchi a'zo
        tx.set(circleRef, map);
      } else if (!mSnap.exists) {
        tx.set(
          circleRef,
          {
            'memberCount': FieldValue.increment(1),
            'updatedAt': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );
      }

      final role = circleIsNew
          ? 'owner'
          : ((mSnap.data()?['role'] as String?) ?? 'member');
      tx.set(
        memberRef,
        member.toWriteMap(overrideRole: role),
        SetOptions(merge: true),
      );
    });

    final fresh = await circleRef.get();
    return Circle.fromDoc(fresh);
  }

  /// "Adashdim" — davradan chiqish (a'zolikni o'chirish + sanoqni kamaytirish).
  Future<void> leaveCircle({
    required String circleId,
    required String userId,
  }) async {
    final circleRef = _circles.doc(circleId);
    final memberRef = circleRef.collection('members').doc(userId);
    await _db.runTransaction((tx) async {
      final mSnap = await tx.get(memberRef);
      if (!mSnap.exists) return;
      tx.delete(memberRef);
      tx.set(
        circleRef,
        {
          'memberCount': FieldValue.increment(-1),
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
    });
  }

  /// Foydalanuvchi a'zo bo'lgan davralarning ID'lari (collectionGroup).
  Stream<List<String>> watchMyCircleIds(String userId) {
    return _db
        .collectionGroup('members')
        .where('userId', isEqualTo: userId)
        .snapshots()
        .map((s) => s.docs
            .map((d) => d.reference.parent.parent?.id)
            .whereType<String>()
            .toList(growable: false));
  }

  Stream<List<CircleMember>> watchMembers(String circleId) {
    return _circles
        .doc(circleId)
        .collection('members')
        .where('status', isEqualTo: 'active')
        .snapshots()
        .map((s) => s.docs.map(CircleMember.fromDoc).toList(growable: false));
  }

  /// Лента/альбом/учрашувлар — саҳифали (аудит 12-07: чексиз listener эди; эга 2026-12-07: ҳеч бир ёзув
  /// йўқолмасин). Энг янги [firstPage] таси real-time, қолгани «Аввалгиларини кўрсатиш» билан [olderPage] тадан
  /// (курсор бўйича бир марталик ўқиш).
  static const firstPage = 50;
  static const olderPage = 50;

  static CirclePageResult<T> _page<T>(
    QuerySnapshot<Map<String, dynamic>> s,
    T Function(DocumentSnapshot<Map<String, dynamic>>) from,
    int limit,
  ) =>
      (docs: [for (final d in s.docs) (item: from(d), snap: d)], full: s.docs.length >= limit);

  Query<Map<String, dynamic>> _postsQ(String circleId) =>
      _circles.doc(circleId).collection('posts').orderBy('createdAt', descending: true);

  /// Энг янги постлар (real-time).
  Stream<CirclePageResult<CirclePost>> watchPostsPage(String circleId) => _postsQ(circleId)
      .limit(firstPage)
      .snapshots()
      .map((s) => _page(s, CirclePost.fromDoc, firstPage));

  /// [after] дан эскироқ постлар (бир марта).
  Future<CirclePageResult<CirclePost>> fetchOlderPosts(
    String circleId,
    DocumentSnapshot<Map<String, dynamic>> after,
  ) async =>
      _page(await _postsQ(circleId).startAfterDocument(after).limit(olderPage).get(), CirclePost.fromDoc, olderPage);

  Future<void> createPost({
    required String circleId,
    required CirclePost post,
  }) async {
    await _circles
        .doc(circleId)
        .collection('posts')
        .add(post.toCreateMap());
  }

  Future<void> deletePost({
    required String circleId,
    required String postId,
  }) async {
    await _circles.doc(circleId).collection('posts').doc(postId).delete();
  }

  // ── Uchrashuvlar ──
  Query<Map<String, dynamic>> _eventsQ(String circleId) =>
      _circles.doc(circleId).collection('events').orderBy('dateTime', descending: false);

  /// Сана бўйича энг кейинги учрашувлар (ўсиш тартибида, real-time; эскилари — [fetchOlderEvents]).
  Stream<CirclePageResult<CircleEvent>> watchEventsPage(String circleId) => _eventsQ(circleId)
      .limitToLast(firstPage)
      .snapshots()
      .map((s) => _page(s, CircleEvent.fromDoc, firstPage));

  /// [before] дан аввалги (сана бўйича) учрашувлар, ўсиш тартибида (бир марта).
  Future<CirclePageResult<CircleEvent>> fetchOlderEvents(
    String circleId,
    DocumentSnapshot<Map<String, dynamic>> before,
  ) async =>
      _page(await _eventsQ(circleId).endBeforeDocument(before).limitToLast(olderPage).get(), CircleEvent.fromDoc,
          olderPage);

  Future<void> createEvent({
    required String circleId,
    required CircleEvent event,
  }) async {
    await _circles.doc(circleId).collection('events').add(event.toCreateMap());
  }

  /// RSVP — faqat o'z javobini o'zgartiradi (attendees.{userId}).
  Future<void> setRsvp({
    required String circleId,
    required String eventId,
    required String userId,
    required String status, // 'yes' | 'no' | 'maybe'
  }) async {
    await _circles
        .doc(circleId)
        .collection('events')
        .doc(eventId)
        .update({'attendees.$userId': status});
  }

  Future<void> deleteEvent({
    required String circleId,
    required String eventId,
  }) async {
    await _circles.doc(circleId).collection('events').doc(eventId).delete();
  }

  // ── Fotoalbom ──
  Query<Map<String, dynamic>> _albumQ(String circleId) =>
      _circles.doc(circleId).collection('album').orderBy('createdAt', descending: true);

  /// Энг янги расмлар (real-time).
  Stream<CirclePageResult<CirclePhoto>> watchPhotosPage(String circleId) => _albumQ(circleId)
      .limit(firstPage)
      .snapshots()
      .map((s) => _page(s, CirclePhoto.fromDoc, firstPage));

  /// [after] дан эскироқ расмлар (бир марта).
  Future<CirclePageResult<CirclePhoto>> fetchOlderPhotos(
    String circleId,
    DocumentSnapshot<Map<String, dynamic>> after,
  ) async =>
      _page(await _albumQ(circleId).startAfterDocument(after).limit(olderPage).get(), CirclePhoto.fromDoc, olderPage);

  Future<void> addPhoto({
    required String circleId,
    required CirclePhoto photo,
  }) async {
    await _circles.doc(circleId).collection('album').add(photo.toCreateMap());
  }

  Future<void> deletePhoto({
    required String circleId,
    required String photoId,
  }) async {
    await _circles.doc(circleId).collection('album').doc(photoId).delete();
  }

  // ── Guruh chat ──
  Stream<List<CircleChatMessage>> watchChat(String circleId) {
    return _circles
        .doc(circleId)
        .collection('chat')
        .orderBy('createdAt')
        .limitToLast(200)
        .snapshots()
        .map((s) =>
            s.docs.map(CircleChatMessage.fromDoc).toList(growable: false));
  }

  Future<void> sendChat({
    required String circleId,
    required String senderId,
    required String senderName,
    required String text,
  }) async {
    await _circles.doc(circleId).collection('chat').add(
          CircleChatMessage(
            id: '',
            senderId: senderId,
            senderName: senderName,
            text: text,
          ).toCreateMap(),
        );
  }

  /// Shikoyat — admin web panelda ko'riladi/hal qilinadi (`reports`).
  Future<void> report({
    required String circleId,
    required String targetType, // 'member' | 'post' | 'circle'
    required String targetId,
    required String reporterId,
    String reason = '',
  }) async {
    await _db.collection('reports').add({
      'module': 'circles',
      'circleId': circleId,
      'targetType': targetType,
      'targetId': targetId,
      'reporterId': reporterId,
      'reason': reason,
      'status': 'open',
      'createdAt': FieldValue.serverTimestamp(),
    });
  }
}
