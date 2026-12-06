// K1/T1–T6 (аудит, эга 2026-12-07): ҳисоблагич дельтаси, кўриладиган клиплар ойнаси,
// изоҳ рўйхати ва оммавий исм синхронлаш — соф мантиқ.
import 'package:ava_gurlan/features/tv_market/models/tv_clip.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_clip_stats.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_comment.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_owner_name.dart';
import 'package:ava_gurlan/features/tv_market/utils/tv_clip_extras_window.dart';
import 'package:flutter_test/flutter_test.dart';

TvClip _clip(String id, {int views = 0, int likes = 0, int comments = 0, bool merged = false}) =>
    TvClip(
      id: id,
      videoUrl: 'v',
      posterUrl: 'p',
      title: 't',
      price: 0,
      districtId: 'd',
      districtLabel: 'D',
      ownerPhone: '998901112233',
      ownerName: 'A',
      category: 'product',
      viewCount: views,
      likeCount: likes,
      commentCount: comments,
      statsMerged: merged,
    );

void main() {
  group('TvClip.withStats (K1)', () {
    test('йиғинди: клип + дельта, белги қўйилади', () {
      final c = _clip('a', views: 10, likes: 3, comments: 1)
          .withStats(const TvClipStats(viewCount: 4, likeCount: 1, commentCount: 2));
      expect([c.viewCount, c.likeCount, c.commentCount], [14, 4, 3]);
      expect(c.statsMerged, isTrue);
    });
    test('иккинчи марта қўшилмайди (CDN жамлаган ёки аввал жамланган)', () {
      final once = _clip('a', views: 10).withStats(const TvClipStats(viewCount: 4));
      expect(once.withStats(const TvClipStats(viewCount: 4)).viewCount, 14);
      expect(_clip('b', views: 7, merged: true).withStats(const TvClipStats(viewCount: 5)).viewCount, 7);
    });
    test('stats ҳужжати йўқ — сон ўзгармайди, лекин қайта сўралмайди', () {
      final c = _clip('a', views: 5).withStats(null);
      expect(c.viewCount, 5);
      expect(c.statsMerged, isTrue);
    });
    test('манфий лайк дельтаси айирилади, жами 0 дан пастга тушмайди', () {
      expect(_clip('a', likes: 3).withStats(const TvClipStats(likeCount: -1)).likeCount, 2);
      expect(_clip('a', likes: 0).withStats(const TvClipStats(likeCount: -2)).likeCount, 0);
    });
    test('манфий кўриш/изоҳ дельтаси эътиборсиз (rules рухсат бермайди)', () {
      final c = _clip('a', views: 5, comments: 2)
          .withStats(const TvClipStats(viewCount: -3, commentCount: -1));
      expect([c.viewCount, c.commentCount], [5, 2]);
    });
    test('fromMap: CDN JSON `statsMerged`; Firestore ҳужжатида йўқ → false', () {
      final base = <String, dynamic>{'videoUrl': 'v', 'viewCount': 3};
      expect(TvClip.fromMap('x', {...base, 'statsMerged': true}).statsMerged, isTrue);
      expect(TvClip.fromMap('x', base).statsMerged, isFalse);
      expect(TvClip.fromMap('x', base).toMap().containsKey('statsMerged'), isFalse);
    });
    test('TvClipStats.fromMap: сон бўлмаган қиймат — 0', () {
      final s = TvClipStats.fromMap({'viewCount': 'x', 'likeCount': 2.0});
      expect([s.viewCount, s.likeCount, s.commentCount], [0, 2, 0]);
    });
  });

  group('tvClipExtrasToFetch (T1/T4)', () {
    final clips = [for (var i = 0; i < 40; i++) _clip('c$i', merged: i.isOdd)];
    test('биринчи очилиш: блок бўйича (олдинги+16), stats — фақат жамланмаганлари', () {
      final r = tvClipExtrasToFetch(
          clips: clips, index: 0, ahead: 8, block: 16, likeChecked: <String>{}, statsInflight: <String>{});
      expect(r.likes, [for (var i = 0; i < 16; i++) 'c$i']);
      expect(r.stats, [for (var i = 0; i < 16; i += 2) 'c$i']);
    });
    test('ойнада ҳамма текширилган — сўров йўқ', () {
      final checked = {for (var i = 0; i < 16; i++) 'c$i'};
      final r = tvClipExtrasToFetch(
          clips: clips, index: 5, ahead: 8, block: 16, likeChecked: checked, statsInflight: checked);
      expect(r.likes, isEmpty);
      expect(r.stats, isEmpty);
    });
    test('чегара: ойна охири текширилмаган бўлса — кейинги блок', () {
      final checked = {for (var i = 0; i < 16; i++) 'c$i'};
      final r = tvClipExtrasToFetch(
          clips: clips, index: 9, ahead: 8, block: 16, likeChecked: checked, statsInflight: checked);
      expect(r.likes, [for (var i = 16; i < 25; i++) 'c$i']);
    });
    test('фойдаланувчи номаълум (likeChecked null) — лайк сўралмайди', () {
      final r = tvClipExtrasToFetch(
          clips: clips, index: 0, ahead: 8, block: 16, likeChecked: null, statsInflight: <String>{});
      expect(r.likes, isEmpty);
      expect(r.stats, isNotEmpty);
    });
    test('рўйхат охири ва нотўғри индекс — йиқилмайди', () {
      final r = tvClipExtrasToFetch(
          clips: clips, index: 39, ahead: 8, block: 16, likeChecked: <String>{}, statsInflight: <String>{});
      expect(r.likes, ['c38', 'c39']);
      final bad = tvClipExtrasToFetch(
          clips: clips, index: 40, ahead: 8, block: 16, likeChecked: <String>{}, statsInflight: <String>{});
      expect(bad.likes, isEmpty);
    });
  });

  group('изоҳлар (T6)', () {
    const a = TvComment(id: 'a', authorPhone: '1', authorName: 'A');
    const b = TvComment(id: 'b', authorPhone: '1', authorName: 'B');
    test('янгиси рўйхат бошига', () {
      expect(tvCommentsWithNew(const [a], b).map((c) => c.id), ['b', 'a']);
    });
    test('шу id такрорланмайди', () {
      expect(tvCommentsWithNew(const [b, a], b).map((c) => c.id), ['b', 'a']);
    });
  });

  group('оммавий исм синхронлаш (T3)', () {
    final now = DateTime(2026, 12, 7);
    test('ҳеч ёзилмаган — ёзилади', () {
      expect(
          tvPublicNameSyncNeeded(uid: 'u', display: 'Ali', syncedMarker: null, syncedAtMs: null, now: now), isTrue);
    });
    test('шу исм яқинда ёзилган — ёзилмайди', () {
      final at = now.subtract(const Duration(days: 1)).millisecondsSinceEpoch;
      expect(tvPublicNameSyncNeeded(uid: 'u', display: 'Ali', syncedMarker: 'u|Ali', syncedAtMs: at, now: now),
          isFalse);
    });
    test('исм ўзгарган ёки бошқа фойдаланувчи — ёзилади', () {
      final at = now.millisecondsSinceEpoch;
      expect(tvPublicNameSyncNeeded(uid: 'u', display: 'Vali', syncedMarker: 'u|Ali', syncedAtMs: at, now: now),
          isTrue);
      expect(tvPublicNameSyncNeeded(uid: 'x', display: 'Ali', syncedMarker: 'u|Ali', syncedAtMs: at, now: now),
          isTrue);
    });
    test('чегара: 7 кун ўтган — қайта ёзилади', () {
      final at = now.subtract(const Duration(days: 7)).millisecondsSinceEpoch;
      expect(tvPublicNameSyncNeeded(uid: 'u', display: 'Ali', syncedMarker: 'u|Ali', syncedAtMs: at, now: now),
          isTrue);
    });
  });
}
