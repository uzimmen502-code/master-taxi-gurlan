// Телефонсиз AVAGram лентаси (эга 2026-12-15 «ҳа, қил»): CDN `feed/v2` клипида `ownerPhone` йўқ, `ownerUid` бор.
// Махфийлик 2-қисм (эга 2026-12-15, шартнома `docs/privacy2_contract.md`): эгалик — uid бўйича (Firestore'даги
// `ownerUid` rules билан қулфланган — энди ўқилади); телефон иловада олинмайди (қўнғироқ — `revealContact`,
// `privacy2_app_test.dart`); исм/расм — сервер визиткасидан ёки `tv_public_profiles_u/{uid}` дан.
import 'dart:convert';

import 'package:ava_gurlan/features/tv_market/models/tv_clip.dart';
import 'package:ava_gurlan/features/tv_market/repositories/tv_public_profiles_repository.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_clip_geo.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_clip_owner.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_feed_cdn.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_owner_name.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

// Firebase Auth uid шакли (28 та тасодифий ҳарф/рақам).
const uidA = 'Xq7PzR2mK9bT4wLs8VnD3cYh1J0a';
const uidB = 'Bv5NcE1rQ8tW3yUi6oPa2sDf7GhK';

TvClip clip(String id, {String ownerPhone = '', String ownerUid = '', TvFeedOwner? owner, String ownerName = ''}) =>
    TvClip(
      id: id,
      videoUrl: '',
      posterUrl: '',
      title: 't',
      price: 0,
      districtId: 'g',
      districtLabel: 'Гурлан',
      ownerPhone: ownerPhone,
      ownerName: ownerName,
      category: 'product',
      feedOwner: owner,
      ownerUid: ownerUid,
    );

void main() {
  group('tvClipIsMine', () {
    test('uid\'сиз эски клип — телефон бўйича (ўтиш даври fallback\'и)', () {
      final c = clip('a', ownerPhone: '998901111111');
      expect(tvClipIsMine(c, mePhone: '901111111', meUid: 'x'), isTrue);
      expect(tvClipIsMine(c, mePhone: '998902222222', meUid: 'x'), isFalse);
    });

    test('uid бор — Auth uid бўйича; бошқа uid — йўқ (телефон мос келса ҳам)', () {
      final c = clip('a', ownerUid: uidA, ownerPhone: '998901111111');
      expect(tvClipIsMine(c, mePhone: '998901111111', meUid: uidA), isTrue);
      expect(tvClipIsMine(c, mePhone: '998901111111', meUid: uidB), isFalse);
    });

    test('меҳмон (телефон/uid йўқ) — ҲЕЧ ҚАЧОН «ўзиники» эмас (phonesMatch("", "") == true тузоғи)', () {
      expect(tvClipIsMine(clip('a', ownerUid: uidA), mePhone: '', meUid: null), isFalse);
      expect(tvClipIsMine(clip('a'), mePhone: '', meUid: ''), isFalse, reason: 'uid ҳам, телефон ҳам йўқ v2 клип');
      expect(tvClipIsMine(clip('a', ownerPhone: '998901111111'), mePhone: '', meUid: null), isFalse);
    });
  });

  group('tvSameOwner', () {
    test('иккаласида uid — фақат uid; бирида йўқ — телефон; бирор томон номаълум — йўқ', () {
      expect(tvSameOwner(aUid: uidA, bUid: uidA), isTrue);
      expect(tvSameOwner(aUid: uidA, aPhone: '998901111111', bUid: uidB, bPhone: '998901111111'), isFalse);
      expect(tvSameOwner(aUid: uidA, aPhone: '998901111111', bPhone: '901111111'), isTrue,
          reason: 'b томонда uid ҳали йўқ (backfill) — телефон');
      expect(tvSameOwner(aUid: uidA, bPhone: '998901111111'), isFalse);
      expect(tvSameOwner(), isFalse);
    });
  });

  group('TvClip — ownerUid (махфийлик 2-қисм)', () {
    test('Firestore ҳужжатидаги ownerUid ЎҚИЛАДИ (rules қулфлаган); toMap бўш бўлмаса ёзади', () {
      final c = TvClip.fromMap('a', {'ownerPhone': '998901111111', 'ownerUid': ' $uidA '});
      expect(c.ownerUid, uidA);
      expect(clip('a', ownerUid: uidA).toMap()['ownerUid'], uidA);
      expect(clip('a').toMap().containsKey('ownerUid'), isFalse, reason: 'uid номаълум — майдон ёзилмайди (сервер қўяди)');
      expect(TvClip.fromMap('b', {'ownerUid': 5}).ownerUid, '', reason: 'нотўғри тур — бўш');
    });

    test('copyWith: ownerPhone/ownerUid алмашади, бошқалари сақланади', () {
      final c = clip('a', ownerUid: uidA, owner: const TvFeedOwner(publicName: 'Ali'));
      final r = c.copyWith(ownerPhone: '998901111111');
      expect([r.ownerPhone, r.ownerUid, r.feedOwner!.publicName], ['998901111111', uidA, 'Ali']);
      expect(c.copyWith(title: 'x').ownerUid, uidA);
    });
  });

  group('hydrateTvPublisherNames — uid кўзгуси', () {
    final phoneReads = <String>[];
    final uidReads = <String>[];
    setUp(() {
      phoneReads.clear();
      uidReads.clear();
      TvPublicProfilesRepository.clearCardsCache();
      TvPublicProfilesRepository.clearUidCardsCache();
      TvClipGeo.clearOwnerCache();
      TvPublicProfilesRepository.readCardOverride = (id) async {
        phoneReads.add(id);
        return const TvPublicCard(name: 'Vali');
      };
      TvPublicProfilesRepository.readUidCardOverride = (uid) async {
        uidReads.add(uid);
        return TvPublicCard(name: uid == uidA ? 'Ali (u)' : '', photoUrl: 'https://p/u.jpg');
      };
    });
    tearDown(() {
      TvPublicProfilesRepository.readCardOverride = null;
      TvPublicProfilesRepository.readUidCardOverride = null;
    });

    test('тўлиқ сервер визиткаси — профил ЎҚИЛМАЙДИ; uid\'сиз эски клип — телефон ҳужжатидан', () async {
      final h = await hydrateTvPublisherNames([
        clip('a', ownerUid: uidA, owner: const TvFeedOwner(publicName: 'Ali Valiyev', photoUrl: 'https://p/a.jpg')),
        clip('b', ownerUid: uidB, owner: const TvFeedOwner(publicName: '', shopName: 'Bek Savdo')),
        clip('c', ownerUid: uidB, ownerName: 'Дилшод', owner: const TvFeedOwner(publicName: 'Bek')),
        clip('d'),
        clip('e', ownerPhone: '998902222222'),
      ]);
      expect(uidReads, isEmpty);
      expect(phoneReads, ['998902222222'], reason: 'фақат uid\'сиз (эски) клип эгаси');
      expect(h.clips.map((c) => c.ownerName), ['Ali Valiyev', 'Bek Savdo', 'Дилшод', '', 'Vali']);
      expect(h.clips.first.ownerPhotoUrl, 'https://p/a.jpg');
    });

    test('визиткасиз uid клип (Firestore) — `tv_public_profiles_u/{uid}`, телефон ҳужжати ЎҚИЛМАЙДИ; кешланади', () async {
      final h = await hydrateTvPublisherNames([
        clip('f1', ownerUid: uidA, ownerPhone: '998901111111'),
        clip('f2', ownerUid: uidA),
      ]);
      expect(uidReads, [uidA]);
      expect(phoneReads, isEmpty);
      expect(h.clips.map((c) => c.ownerName), ['Ali (u)', 'Ali (u)']);
      expect(h.publicNames[uidA], 'Ali (u)');
      await hydrateTvPublisherNames([clip('f3', ownerUid: uidA)]);
      expect(uidReads, [uidA], reason: 'сеанс кеши');
      expect(
        tvPublisherOverlayName(clip: clip('f4', ownerUid: uidA), viewerPhone: '', viewerDisplayName: '', publicNames: h.publicNames),
        'Ali (u)',
      );
    });
  });

  group('уч-қадам: CDN v2 JSON → клип → эга амаллари', () {
    setUp(TvFeedCdn.resetVersionMemo);
    tearDown(() {
      TvFeedCdn.getOverride = null;
      TvFeedCdn.resetVersionMemo();
    });

    test('v2 саҳифа: телефон йўқ; «ўзиники» uid бўйича', () async {
      final body = {
        'v': 'v2',
        'districtId': 'gurlan',
        'tab': 'all',
        'page': 1,
        'pages': 1,
        'total': 2,
        'builtAtMs': DateTime.now().millisecondsSinceEpoch,
        'clips': [
          {'id': 'm1', 'ownerUid': uidA, 'ownerPublicName': 'Men', 'hlsUrl': 'https://video.ava-uz.com/processed/m1/r/master.m3u8'},
          {'id': 'o1', 'ownerUid': uidB, 'ownerPublicName': 'Boshqa', 'showPhone': true,
            'hlsUrl': 'https://video.ava-uz.com/processed/o1/r/master.m3u8'},
        ],
      };
      final raw = jsonEncode(body);
      expect(RegExp(r'\d{9,}').hasMatch(raw.replaceAll(RegExp(r'"builtAtMs":\d+'), '')), isFalse);
      TvFeedCdn.getOverride = (url) async => url.pathSegments[1] == 'v2'
          ? http.Response(raw, 200, headers: {'content-type': 'application/json; charset=utf-8'})
          : http.Response('', 404);
      final page = await TvFeedCdn.fetchPage(districtId: 'gurlan', categories: null);
      final byId = {for (final c in page!.clips) c.id: c};
      expect(byId.values.every((c) => c.ownerPhone.isEmpty), isTrue);
      expect(byId['o1']!.ownerUid, uidB);
      expect(tvClipIsMine(byId['m1']!, mePhone: '998901111111', meUid: uidA), isTrue);
      expect(tvClipIsMine(byId['o1']!, mePhone: '998901111111', meUid: uidA), isFalse);
    });
  });
}
