// Телефонсиз AVAGram лентаси (эга 2026-12-15 «ҳа, қил»): CDN `feed/v2` клипида `ownerPhone` йўқ, `ownerUid` бор.
// Эга амаллари барибир ишлайди: «ўз клипи» — Auth uid бўйича; қўнғироқ/канал/маҳсулот — телефон БОСИЛГАНДА клип
// ҳужжатидан (`TvClipOwnerResolver`); исм/расм — сервер визиткасидан (профил ўқилмайди).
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
  final fetches = <String>[];
  var phones = <String, String>{};
  var failFetch = false;

  setUp(() {
    fetches.clear();
    phones = {};
    failFetch = false;
    TvClipOwnerResolver.clearCache();
    TvClipOwnerResolver.fetchOverride = (id) async {
      fetches.add(id);
      if (failFetch) throw Exception('tarmoq');
      return phones[id];
    };
  });
  tearDown(() => TvClipOwnerResolver.fetchOverride = null);

  group('tvClipIsMine', () {
    test('v1/Firestore клипи — телефон бўйича (аввалгидек)', () {
      final c = clip('a', ownerPhone: '998901111111');
      expect(tvClipIsMine(c, mePhone: '901111111', meUid: 'x'), isTrue);
      expect(tvClipIsMine(c, mePhone: '998902222222', meUid: 'x'), isFalse);
    });

    test('v2 клипи — Auth uid бўйича; бошқа uid — йўқ', () {
      final c = clip('a', ownerUid: uidA);
      expect(tvClipIsMine(c, mePhone: '998901111111', meUid: uidA), isTrue);
      expect(tvClipIsMine(c, mePhone: '998901111111', meUid: uidB), isFalse);
    });

    test('меҳмон (телефон/uid йўқ) — ҲЕЧ ҚАЧОН «ўзиники» эмас (phonesMatch("", "") == true тузоғи)', () {
      expect(tvClipIsMine(clip('a', ownerUid: uidA), mePhone: '', meUid: null), isFalse);
      expect(tvClipIsMine(clip('a'), mePhone: '', meUid: ''), isFalse, reason: 'uid ҳам, телефон ҳам йўқ v2 клип');
      expect(tvClipIsMine(clip('a', ownerPhone: '998901111111'), mePhone: '', meUid: null), isFalse);
    });
  });

  group('TvClipOwnerResolver', () {
    test('телефон бор (v1/Firestore) — ўқилмайди', () async {
      final c = clip('a', ownerPhone: '998901111111');
      expect(identical(await TvClipOwnerResolver.withPhone(c), c), isTrue);
      expect(fetches, isEmpty);
    });

    test('v2 — клип ҳужжатидан БИР марта; шу эганинг бошқа клипи ownerUid кешидан (ўқишсиз)', () async {
      phones['a'] = '998901111111';
      final a = await TvClipOwnerResolver.withPhone(clip('a', ownerUid: uidA));
      expect(a.ownerPhone, '998901111111');
      expect(a.ownerUid, uidA);
      final again = await TvClipOwnerResolver.withPhone(clip('a', ownerUid: uidA));
      final b = await TvClipOwnerResolver.withPhone(clip('b', ownerUid: uidA));
      expect([again.ownerPhone, b.ownerPhone], ['998901111111', '998901111111']);
      expect(fetches, ['a']);
    });

    test('ўқиб бўлмади — клип ўзгаришсиз (чақирувчи «бажарилмади» дейди), кешланмайди; кейин тикланади', () async {
      failFetch = true;
      final c = clip('a', ownerUid: uidA);
      expect((await TvClipOwnerResolver.withPhone(c)).ownerPhone, '');
      failFetch = false;
      phones['a'] = '998901111111';
      expect((await TvClipOwnerResolver.withPhone(c)).ownerPhone, '998901111111');
      expect(fetches, ['a', 'a']);
    });

    test('ҳужжат йўқ/телефонсиз — бўш, бошқа эга кешига тегмайди', () async {
      final r = await TvClipOwnerResolver.withPhone(clip('gone', ownerUid: uidB));
      expect(r.ownerPhone, '');
      phones['x'] = '998903333333';
      expect((await TvClipOwnerResolver.withPhone(clip('x', ownerUid: uidB))).ownerPhone, '998903333333');
    });
  });

  group('TvClip — ownerUid фақат CDN дан', () {
    test('Firestore ҳужжатидаги ownerUid ОЛИНМАЙДИ ва toMap\'га ёзилмайди', () {
      final c = TvClip.fromMap('a', {'ownerPhone': '998901111111', 'ownerUid': 'soxta'});
      expect(c.ownerUid, '');
      expect(clip('a', ownerUid: uidA).toMap().containsKey('ownerUid'), isFalse);
    });

    test('copyWith: ownerPhone/ownerUid алмашади, бошқалари сақланади', () {
      final c = clip('a', ownerUid: uidA, owner: const TvFeedOwner(publicName: 'Ali'));
      final r = c.copyWith(ownerPhone: '998901111111');
      expect([r.ownerPhone, r.ownerUid, r.feedOwner!.publicName], ['998901111111', uidA, 'Ali']);
      expect(c.copyWith(title: 'x').ownerUid, uidA);
    });
  });

  group('hydrateTvPublisherNames — телефонсиз клип', () {
    final reads = <String>[];
    setUp(() {
      reads.clear();
      TvPublicProfilesRepository.clearCardsCache();
      TvClipGeo.clearOwnerCache();
      TvPublicProfilesRepository.readCardOverride = (id) async {
        reads.add(id);
        return const TvPublicCard(name: 'Vali');
      };
    });
    tearDown(() => TvPublicProfilesRepository.readCardOverride = null);

    test('визитка клипнинг ўзидан (исм + расм), профил ЎҚИЛМАЙДИ; v1 клипи аввалгидек', () async {
      final h = await hydrateTvPublisherNames([
        clip('a', ownerUid: uidA, owner: const TvFeedOwner(publicName: 'Ali Valiyev', photoUrl: 'https://p/a.jpg')),
        clip('b', ownerUid: uidB, owner: const TvFeedOwner(publicName: '', shopName: 'Bek Savdo')),
        clip('c', ownerUid: uidB, ownerName: 'Дилшод', owner: const TvFeedOwner(publicName: 'Bek')),
        clip('d'),
        clip('e', ownerPhone: '998902222222'),
      ]);
      expect(reads, ['998902222222'], reason: 'фақат телефонли (v1) клип эгаси');
      expect(h.clips.map((c) => c.ownerName), ['Ali Valiyev', 'Bek Savdo', 'Дилшод', '', 'Vali']);
      expect(h.clips.first.ownerPhotoUrl, 'https://p/a.jpg');
    });
  });

  group('уч-қадам: CDN v2 JSON → клип → эга амаллари', () {
    setUp(TvFeedCdn.resetVersionMemo);
    tearDown(() {
      TvFeedCdn.getOverride = null;
      TvFeedCdn.resetVersionMemo();
    });

    test('v2 саҳифа: телефон йўқ; «ўзиники» uid бўйича; қўнғироқ учун телефон босилганда олинади', () async {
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
      expect(tvClipIsMine(byId['m1']!, mePhone: '998901111111', meUid: uidA), isTrue);
      expect(tvClipIsMine(byId['o1']!, mePhone: '998901111111', meUid: uidA), isFalse);
      phones['o1'] = '998905555555';
      final resolved = await TvClipOwnerResolver.withPhone(byId['o1']!);
      expect([resolved.ownerPhone, resolved.showPhone], ['998905555555', true]);
      expect(fetches, ['o1']);
    });
  });
}
