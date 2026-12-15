import 'dart:convert';

import 'package:ava_gurlan/features/tv_market/services/tv_feed_cdn.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// CDN жавобини сохталаштиради.
void stub(int status, Object? body) {
  TvFeedCdn.getOverride = (url) async => http.Response(
        body is String ? body : jsonEncode(body),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
}

Map<String, dynamic> page({
  int v = 1,
  int pages = 2,
  int? builtAtMs,
  List<Object?>? clips,
}) =>
    {
      'v': v == 1 ? 'v1' : 'v$v',
      'districtId': 'gurlan',
      'tab': 'all',
      'page': 1,
      'pages': pages,
      'total': 25,
      'builtAtMs': builtAtMs ?? DateTime.now().millisecondsSinceEpoch,
      'clips': clips ??
          [
            {
              'id': 'c1',
              'title': 'Birinchi',
              'videoUrl': 'https://x/v.mp4',
              'hlsUrl': 'https://video.ava-uz.com/processed/c1/r1/master.m3u8',
              'category': 'product',
              'viewCount': 7,
              'createdAtMs': 1700000000000,
            },
          ],
    };

/// Версия бўйича жавоб (эга 2026-12-15, телефонсиз `v2`): `/feed/v2/…` ва `/feed/v1/…` алоҳида; сўралган URL'лар
/// [log]га ёзилади.
void stubByVersion(Map<String, (int, Object?)> byVersion, List<String> log) {
  TvFeedCdn.getOverride = (url) async {
    log.add(url.toString());
    final v = url.pathSegments.length > 1 ? url.pathSegments[1] : '';
    final r = byVersion[v] ?? (404, '');
    final body = r.$2;
    return http.Response(body is String ? body : jsonEncode(body), r.$1,
        headers: {'content-type': 'application/json; charset=utf-8'});
  };
}

void main() {
  setUp(TvFeedCdn.resetVersionMemo);
  tearDown(() {
    TvFeedCdn.getOverride = null;
    TvFeedCdn.resetVersionMemo();
  });

  group('tabFor — клиентдаги _categoriesForTab билан мослик', () {
    test('null (AVAGram) -> all', () => expect(TvFeedCdn.tabFor(null), 'all'));
    test('бўш рўйхат -> all', () => expect(TvFeedCdn.tabFor([]), 'all'));
    test("['news'] -> news",
        () => expect(TvFeedCdn.tabFor(['news']), 'news'));
    test("['ad'] -> market (эга 2026-11-19: фақат пуллик реклама)", () {
      expect(TvFeedCdn.tabFor(['ad']), 'market');
    });
    test("['product','service','ad'] (эски) -> market", () {
      expect(TvFeedCdn.tabFor(['product', 'service', 'ad']), 'market');
    });
    test('нотаниш комбинация -> null (CDN’да ҳовуз йўқ)', () {
      expect(TvFeedCdn.tabFor(['product']), isNull);
      expect(TvFeedCdn.tabFor(['news', 'ad']), isNull);
    });
  });

  group('URL', () {
    test('йўл сервердаги feedPageKey билан бир хил', () {
      expect(
        TvFeedCdn.pageUrl('gurlan', 'news', 3).toString(),
        'https://video.ava-uz.com/feed/v1/gurlan/news/p3.json',
      );
      expect(
        TvFeedCdn.pageUrl('gurlan', 'news', 3, version: TvFeedCdn.versionV2).toString(),
        'https://video.ava-uz.com/feed/v2/gurlan/news/p3.json',
      );
    });
  });

  group('телефонсиз v2 (эга 2026-12-15) — аввал v2, бўлмаса v1', () {
    Map<String, dynamic> v2page() => page(v: 2, clips: <Object?>[
          {
            'id': 'a',
            'ownerUid': 'uidA000000000000000000000001',
            'ownerPublicName': 'Ali Valiyev',
            'hlsUrl': 'https://video.ava-uz.com/processed/a/r1/master.m3u8',
            'showPhone': true,
          },
        ]);

    test('v2 бор — ундан ўқилади: ownerPhone бўш, ownerUid бор; v1 сўралмайди', () async {
      final log = <String>[];
      stubByVersion({'v2': (200, v2page()), 'v1': (200, page())}, log);
      final r = await TvFeedCdn.fetchPage(districtId: 'gurlan', categories: null);
      expect(r!.clips.single.id, 'a');
      expect(r.clips.single.ownerPhone, '');
      expect(r.clips.single.ownerUid, 'uidA000000000000000000000001');
      expect(r.clips.single.feedOwner!.displayName, 'Ali Valiyev');
      expect(log, ['https://video.ava-uz.com/feed/v2/gurlan/all/p1.json']);
    });

    test('v2 йўқ (404) — v1; кейинги 10 дақиқа v2 сўралмайди, кейин яна уринилади', () async {
      final log = <String>[];
      stubByVersion({'v1': (200, page())}, log);
      final t0 = DateTime.now();
      final a = await TvFeedCdn.fetchPage(districtId: 'gurlan', categories: null, now: t0);
      expect(a!.clips.single.id, 'c1');
      expect(log.map((u) => Uri.parse(u).pathSegments[1]), ['v2', 'v1']);
      log.clear();
      await TvFeedCdn.fetchPage(districtId: 'gurlan', categories: null, now: t0.add(const Duration(minutes: 5)));
      expect(log.map((u) => Uri.parse(u).pathSegments[1]), ['v1'], reason: 'v2 эслаб қолинди — икки сўров йўқ');
      log.clear();
      await TvFeedCdn.fetchPage(
          districtId: 'gurlan', categories: null, now: t0.add(TvFeedCdn.v2RetryAfter + const Duration(seconds: 1)));
      expect(log.map((u) => Uri.parse(u).pathSegments[1]), ['v2', 'v1']);
    });

    test('v2 тармоқ хатоси — v1 ишлатилади, лекин v2 «йўқ» деб эслаб қолинмайди', () async {
      final log = <String>[];
      TvFeedCdn.getOverride = (url) async {
        log.add(url.pathSegments[1]);
        if (url.pathSegments[1] == 'v2') throw Exception('tarmoq');
        return http.Response(jsonEncode(page()), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      };
      expect((await TvFeedCdn.fetchPage(districtId: 'g', categories: null))!.clips.single.id, 'c1');
      expect((await TvFeedCdn.fetchPage(districtId: 'g', categories: null))!.clips.single.id, 'c1');
      expect(log, ['v2', 'v1', 'v2', 'v1']);
    });

    test('v1 JSON ичидаги ownerUid эътиборсиз (фақат v2 дан); v1 клипида ownerPhone аввалгидек', () async {
      final log = <String>[];
      stubByVersion({
        'v1': (200, page(clips: <Object?>[
          {'id': 'x', 'ownerPhone': '998901111111', 'ownerUid': 'soxta'},
        ])),
      }, log);
      final r = await TvFeedCdn.fetchPage(districtId: 'g', categories: null);
      expect(r!.clips.single.ownerPhone, '998901111111');
      expect(r.clips.single.ownerUid, '');
    });

    test("v2 ҳам, v1 ҳам йўқ — null (чақирувчи Firestore'га қайтади)", () async {
      stubByVersion({}, <String>[]);
      expect(await TvFeedCdn.fetchPage(districtId: 'g', categories: null), isNull);
    });
  });

  group('fetchPage — муваффақият', () {
    test('клиплар ўқилади, createdAtMs санага айланади', () async {
      stub(200, page());
      final r = await TvFeedCdn.fetchPage(
          districtId: 'gurlan', categories: null);
      expect(r, isNotNull);
      expect(r!.clips.length, 1);
      expect(r.clips.first.id, 'c1');
      expect(r.clips.first.title, 'Birinchi');
      expect(r.clips.first.viewCount, 7);
      expect(r.clips.first.createdAt,
          DateTime.fromMillisecondsSinceEpoch(1700000000000));
      expect(r.hasMore, isTrue);
    });

    test('охирги саҳифада hasMore false', () async {
      stub(200, page(pages: 1));
      final r = await TvFeedCdn.fetchPage(
          districtId: 'gurlan', categories: null);
      expect(r!.hasMore, isFalse);
    });

    test('эга визиткаси (эга 2026-12-15) — feedOwner + ownerPhotoUrl; йўқ бўлса null', () async {
      stub(
        200,
        page(clips: <Object?>[
          {
            'id': 'a',
            'ownerPhone': '998901111111',
            'ownerName': '',
            'ownerPublicName': 'Ali Valiyev',
            'ownerPhotoUrl': 'https://p/a.jpg',
          },
          {'id': 'b', 'ownerPhone': '998902222222', 'ownerPublicName': '', 'ownerShopName': 'Bek Savdo'},
          {'id': 'c', 'ownerPhone': '998903333333', 'ownerName': 'Eski'},
        ]),
      );
      final r = await TvFeedCdn.fetchPage(districtId: 'gurlan', categories: null);
      final byId = {for (final c in r!.clips) c.id: c};
      expect(byId['a']!.feedOwner!.displayName, 'Ali Valiyev');
      expect(byId['a']!.feedOwner!.photoUrl, 'https://p/a.jpg');
      expect(byId['a']!.ownerPhotoUrl, 'https://p/a.jpg');
      expect(byId['a']!.ownerName, '', reason: 'клипдаги ownerName тегилмайди');
      expect(byId['b']!.feedOwner!.shopName, 'Bek Savdo');
      expect(byId['b']!.feedOwner!.displayName, 'Bek Savdo');
      expect(byId['c']!.feedOwner, isNull, reason: 'эски сервер — илова аввалгидек ўқийди');
    });

    test('бузуқ ёзув ташланади, қолгани ўқилади', () async {
      stub(
        200,
        page(clips: <Object?>[
          {'id': '', 'title': 'id yo\'q'},
          {'title': 'id umuman yo\'q'},
          'satr',
          {'id': 'ok', 'title': 'Yaxshi'},
        ]),
      );
      // `satr` Map эмас — parser уни ўтказиб юборади.
      final r = await TvFeedCdn.fetchPage(
          districtId: 'gurlan', categories: null);
      expect(r!.clips.map((c) => c.id), ['ok']);
    });
  });

  group('fetchPage — ҚАЙТИШ ЙЎЛИ (null қайтариши шарт)', () {
    test('404 — JSON ҳали ёзилмаган', () async {
      stub(404, '');
      expect(
          await TvFeedCdn.fetchPage(districtId: 'g', categories: null), isNull);
    });

    test('бузуқ JSON', () async {
      stub(200, 'bu json emas');
      expect(
          await TvFeedCdn.fetchPage(districtId: 'g', categories: null), isNull);
    });

    test('бошқа схема версияси', () async {
      stub(200, page(v: 3));
      expect(
          await TvFeedCdn.fetchPage(districtId: 'g', categories: null), isNull);
    });

    test('ЭСКИРГАН JSON — builder тўхтаб қолган', () async {
      final old = DateTime.now()
          .subtract(TvFeedCdn.maxAge + const Duration(minutes: 1));
      stub(200, page(builtAtMs: old.millisecondsSinceEpoch));
      expect(
          await TvFeedCdn.fetchPage(districtId: 'g', categories: null), isNull);
    });

    test('builtAtMs йўқ', () async {
      final p = page()..remove('builtAtMs');
      stub(200, p);
      expect(
          await TvFeedCdn.fetchPage(districtId: 'g', categories: null), isNull);
    });

    test('тармоқ хатоси', () async {
      TvFeedCdn.getOverride = (_) async => throw Exception('tarmoq yo\'q');
      expect(
          await TvFeedCdn.fetchPage(districtId: 'g', categories: null), isNull);
    });

    test('туман бўш', () async {
      stub(200, page());
      expect(
          await TvFeedCdn.fetchPage(districtId: '', categories: null), isNull);
    });

    test('нотаниш таб — сўров умуман юборилмайди', () async {
      var called = false;
      TvFeedCdn.getOverride = (_) async {
        called = true;
        return http.Response('', 200);
      };
      final r = await TvFeedCdn.fetchPage(
          districtId: 'g', categories: ['product']);
      expect(r, isNull);
      expect(called, isFalse);
    });
  });
}
