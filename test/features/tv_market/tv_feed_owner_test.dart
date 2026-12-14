// Эга визиткаси CDN лентасида (эга 2026-12-15): сервер `tv_public_profiles`/`tv_shops`ни бир марта ўқиб
// лента JSON'ига қўяди — илова визиткаси бор эгалар профилини ЎҚИМАЙДИ, йўғини аввалгидек ўқийди.
import 'package:ava_gurlan/features/tv_market/models/tv_clip.dart';
import 'package:ava_gurlan/features/tv_market/repositories/tv_public_profiles_repository.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_clip_geo.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_owner_name.dart';
import 'package:flutter_test/flutter_test.dart';

TvClip clip(String id, {String ownerPhone = '998901111111', String ownerName = '', TvFeedOwner? owner}) =>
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
    );

void main() {
  /// Профил ўқишлари (Firestore ўрнига) — қайси эга неча марта ўқилди.
  final reads = <String>[];
  var profiles = <String, TvPublicCard>{};

  setUp(() {
    reads.clear();
    profiles = {};
    TvPublicProfilesRepository.clearCardsCache();
    TvClipGeo.clearOwnerCache();
    TvPublicProfilesRepository.readCardOverride = (id) async {
      reads.add(id);
      return profiles[id] ?? const TvPublicCard();
    };
  });
  tearDown(() => TvPublicProfilesRepository.readCardOverride = null);

  group('TvFeedOwner.fromFeedJson — CDN JSON', () {
    test('калит йўқ (эски сервер / эга ўқилмаган) — null', () {
      expect(TvFeedOwner.fromFeedJson({'id': 'c1', 'ownerName': 'Ali'}), isNull);
      expect(TvFeedOwner.fromFeedJson({'ownerPublicName': 5}), isNull);
    });

    test('исм + расм (четдаги бўшлиқсиз), дўкон ўқилмаган — shopName null', () {
      final o = TvFeedOwner.fromFeedJson({'ownerPublicName': 'Ali Valiyev', 'ownerPhotoUrl': ' https://p/a.jpg '})!;
      expect([o.publicName, o.shopName, o.photoUrl], ['Ali Valiyev', null, 'https://p/a.jpg']);
      expect(o.displayName, 'Ali Valiyev');
    });

    test('профил исми бўш — дўкон номи; иккаласи бўш — "" (ўқилмайди, бўш кўрсатилади)', () {
      expect(TvFeedOwner.fromFeedJson({'ownerPublicName': '', 'ownerShopName': 'Bek Savdo'})!.displayName,
          'Bek Savdo');
      expect(TvFeedOwner.fromFeedJson({'ownerPublicName': '', 'ownerShopName': ''})!.displayName, '');
    });

    test('исм яроқсиз (@nick, «Фойдаланувчи»), дўкон ўқилмаган — тўлиқ эмас (null): илова ўзи ўқийди', () {
      expect(TvFeedOwner.fromFeedJson({'ownerPublicName': '@nick'})!.displayName, isNull);
      expect(TvFeedOwner.fromFeedJson({'ownerPublicName': 'Фойдаланувчи'})!.displayName, isNull);
      expect(TvFeedOwner.fromFeedJson({'ownerPublicName': ''})!.displayName, isNull);
    });

    test('дўкон номи ҳам яроқсиз қоидадан ўтади', () {
      expect(TvFeedOwner.fromFeedJson({'ownerPublicName': '', 'ownerShopName': '@shop'})!.displayName, '');
    });
  });

  group('TvClip.feedOwner', () {
    test('Firestore йўли (fromMap) — сервер майдонлари ОЛИНМАЙДИ', () {
      final c = TvClip.fromMap('c1', {'ownerPhone': '998901111111', 'ownerPublicName': 'Soxta'});
      expect(c.feedOwner, isNull);
    });

    test('copyWith/withStats визиткани сақлайди', () {
      const o = TvFeedOwner(publicName: 'Ali');
      final c = clip('c1', owner: o);
      expect(c.copyWith(ownerName: 'X').feedOwner, same(o));
      expect(c.withStats(null).feedOwner, same(o));
    });
  });

  group('tvFeedOwnerCards', () {
    test('каноник id бўйича; тўлиқ бўлмаган ва визиткасиз клиплар киритилмайди', () {
      final cards = tvFeedOwnerCards([
        clip('a', ownerPhone: '90 123 45 67', owner: const TvFeedOwner(publicName: 'Ali', photoUrl: 'https://p/a.jpg')),
        clip('b', ownerPhone: '998902222222', owner: const TvFeedOwner(publicName: '@nick')),
        clip('c', ownerPhone: '998903333333'),
        clip('d', ownerPhone: '', owner: const TvFeedOwner(publicName: 'Bo‘sh telefon')),
      ]);
      expect(cards.keys, ['998901234567']);
      expect([cards['998901234567']!.name, cards['998901234567']!.photoUrl], ['Ali', 'https://p/a.jpg']);
    });
  });

  group('fetchCards(known)', () {
    test('known эгалар ўқилмайди ва кешланмайди; қолганлари бир мартадан ўқилади', () async {
      profiles['998902222222'] = const TvPublicCard(name: 'Vali', photoUrl: 'https://p/v.jpg');
      final repo = TvPublicProfilesRepository();
      final out = await repo.fetchCards(
        ['998901111111', '+998 90 111 11 11', '998902222222'],
        known: {'998901111111': const TvPublicCard(name: 'Ali')},
      );
      expect(reads, ['998902222222']);
      expect(out['998901111111']!.name, 'Ali');
      expect(out['998902222222']!.name, 'Vali');
      // Кешланмаган: known'сиз кейинги чақирув уни ўқийди (кеш фақат ўқилганлар учун).
      await repo.fetchCards(['998901111111', '998902222222']);
      expect(reads, ['998902222222', '998901111111']);
    });

    test("янги кеш (≤ cardsTtl) known'дан устун — ўқиш ҳам йўқ", () async {
      profiles['998901111111'] = const TvPublicCard(name: 'Ali (янги)');
      final repo = TvPublicProfilesRepository();
      await repo.fetchCards(['998901111111']);
      final out = await repo.fetchCards(['998901111111'], known: {'998901111111': const TvPublicCard(name: 'Ali (эски)')});
      expect(reads, ['998901111111']);
      expect(out['998901111111']!.name, 'Ali (янги)');
    });
  });

  group('hydrateTvPublisherNames', () {
    test('ҲАММА клипда сервер визиткаси — профил ЎҚИЛМАЙДИ; исм ва расм қўйилади', () async {
      final clips = [
        clip('c1', owner: const TvFeedOwner(publicName: 'Ali Valiyev', photoUrl: 'https://p/a.jpg')),
        clip('c2', owner: const TvFeedOwner(publicName: 'Ali Valiyev', photoUrl: 'https://p/a.jpg')),
        clip('c3', ownerPhone: '998902222222', owner: const TvFeedOwner(publicName: '', shopName: 'Bek Savdo')),
        clip('c4', ownerPhone: '998903333333', owner: const TvFeedOwner(publicName: '', shopName: '')),
      ];
      final h = await hydrateTvPublisherNames(clips);
      expect(reads, isEmpty);
      expect(h.clips.map((c) => c.ownerName), ['Ali Valiyev', 'Ali Valiyev', 'Bek Savdo', '']);
      expect(h.clips.map((c) => c.ownerPhotoUrl), ['https://p/a.jpg', 'https://p/a.jpg', '', '']);
      expect(h.publicNames, {'998901111111': 'Ali Valiyev', '998902222222': 'Bek Savdo'});
    });

    test('визиткасиз клиплар (Firestore / эски сервер) — аввалгидек ҳар эга БИР марта ўқилади', () async {
      profiles['998901111111'] = const TvPublicCard(name: 'Ali Valiyev', photoUrl: 'https://p/a.jpg');
      final h = await hydrateTvPublisherNames([clip('c1'), clip('c2'), clip('c3', ownerPhone: '998902222222')]);
      expect(reads..sort(), ['998901111111', '998902222222']);
      expect(h.clips.map((c) => c.ownerName), ['Ali Valiyev', 'Ali Valiyev', '']);
      expect(h.clips.first.ownerPhotoUrl, 'https://p/a.jpg');
    });

    test('аралаш: фақат визиткаси йўқ ёки тўлиқ бўлмаган эгалар ўқилади', () async {
      profiles['998902222222'] = const TvPublicCard(name: 'Vali');
      profiles['998903333333'] = const TvPublicCard(name: 'Dilshod Do‘kon');
      final h = await hydrateTvPublisherNames([
        clip('c1', owner: const TvFeedOwner(publicName: 'Ali')),
        // Шу эганинг Firestore клипи ҳам ўқилмайди — визитка CDN клипидан маълум.
        clip('c1b'),
        clip('c2', ownerPhone: '998902222222'),
        clip('c3', ownerPhone: '998903333333', owner: const TvFeedOwner(publicName: '@nick')),
      ]);
      expect(reads..sort(), ['998902222222', '998903333333']);
      expect(h.clips.map((c) => c.ownerName), ['Ali', 'Ali', 'Vali', 'Dilshod Do‘kon']);
    });

    test('клипдаги ownerName устун (аввалгидек) — визитка уни алмаштирмайди', () async {
      final h = await hydrateTvPublisherNames([
        clip('c1', ownerName: 'Дилшод', owner: const TvFeedOwner(publicName: 'Ali', photoUrl: 'https://p/a.jpg')),
      ]);
      expect(reads, isEmpty);
      expect([h.clips.single.ownerName, h.clips.single.ownerPhotoUrl], ['Дилшод', 'https://p/a.jpg']);
    });
  });
}
