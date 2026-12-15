// ignore_for_file: subtype_of_sealed_class
// Махфийлик 2-қисм, илова (S6, эга 2026-12-15; шартнома `docs/privacy2_contract.md`): бошқа одамнинг телефони
// фақат `revealContact` орқали; эгалик/канал/дўкон — `ownerUid`; обуна — `tvFollow`; изоҳ — `authorUid`.
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/business_map/data/business_repository.dart';
import 'package:ava_gurlan/features/business_map/domain/business.dart';
import 'package:ava_gurlan/features/business_map/domain/business_category.dart';
import 'package:ava_gurlan/features/tv_market/domain/clip_product_link.dart';
import 'package:ava_gurlan/features/tv_market/domain/shop_directions.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_clip.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_comment.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_shop.dart';
import 'package:ava_gurlan/features/tv_market/repositories/tv_clips_repository.dart';
import 'package:ava_gurlan/features/tv_market/repositories/tv_public_profiles_repository.dart';
import 'package:ava_gurlan/features/tv_market/repositories/tv_shop_repository.dart';
import 'package:ava_gurlan/features/tv_market/screens/tv_channel_screen.dart';
import 'package:ava_gurlan/features/tv_market/screens/tv_shop_public_screen.dart';
import 'package:ava_gurlan/features/tv_market/services/shop_stats_recorder.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_clip_owner.dart';
import 'package:ava_gurlan/models/search_index_entry.dart';
import 'package:ava_gurlan/services/contact_reveal_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const uidA = 'Xq7PzR2mK9bT4wLs8VnD3cYh1J0a';
const uidB = 'Bv5NcE1rQ8tW3yUi6oPa2sDf7GhK';
const phoneA = '998901111111';
const phoneB = '998902222222';

FirebaseFunctionsException fx(String httpCode, [Map<String, Object?>? details]) =>
    FirebaseFunctionsException(message: httpCode, code: httpCode, details: details);

TvClip clip(String id, {String ownerUid = '', String ownerPhone = '', String shopItemId = '', String status = 'active'}) =>
    TvClip(
      id: id,
      videoUrl: '',
      posterUrl: '',
      title: 'Клип $id',
      price: 0,
      districtId: 'g',
      districtLabel: 'Гурлан',
      ownerPhone: ownerPhone,
      ownerName: 'Ali',
      category: 'product',
      ownerUid: ownerUid,
      shopItemId: shopItemId,
      status: status,
    );

TvShopItem item(String id, {String ownerUid = '', String ownerPhone = '', String biz = '', String status = 'active'}) =>
    TvShopItem(
      id: id,
      ownerPhone: ownerPhone,
      ownerUid: ownerUid,
      ownerName: 'Ali',
      title: 'Товар $id',
      price: 1000,
      photoUrl: '',
      kind: 'product',
      districtId: 'g',
      districtLabel: '',
      status: status,
      businessId: biz,
    );

void main() {
  tearDown(() {
    ContactRevealService.callOverride = null;
    TvPublicProfilesRepository.followCallOverride = null;
    tvMyAuthUidOverride = null;
    ShopStatsRecorder.sink = null;
    ShopStatsRecorder.resetForTest();
  });

  group('ContactRevealService (revealContact)', () {
    test('сўров {kind, id}; жавоб — 12 рақамли телефон ва белгилар', () async {
      final calls = <Map<String, dynamic>>[];
      ContactRevealService.callOverride = (req) async {
        calls.add(req);
        return {'ok': true, 'phone': '998901234567', 'own': false, 'free': true, 'used': 3, 'limit': 30};
      };
      final r = await ContactRevealService().reveal(kind: ContactRevealKind.clip, id: ' c1 ');
      expect(calls, [
        {'kind': 'clip', 'id': 'c1'}
      ]);
      expect([r.phone, r.free, r.own, r.used, r.limit], ['998901234567', true, false, 3, 30]);
    });

    test('бўш id — сервер чақирилмайди (INVALID_REQUEST); ok=false ёки рақамсиз — TARGET_NOT_FOUND', () async {
      var called = 0;
      ContactRevealService.callOverride = (req) async {
        called++;
        return {'ok': false};
      };
      await expectLater(
        ContactRevealService().reveal(kind: 'shop', id: ''),
        throwsA(isA<ContactRevealException>().having((e) => e.code, 'code', 'INVALID_REQUEST')),
      );
      expect(called, 0);
      await expectLater(
        ContactRevealService().reveal(kind: 'shop', id: uidA),
        throwsA(isA<ContactRevealException>().having((e) => e.code, 'code', 'TARGET_NOT_FOUND')),
      );
    });

    test('сервер хатоси: details.code, limit ва resetAtMs; code бўлмаса — HTTP ҳолатидан', () async {
      ContactRevealService.callOverride =
          (_) async => throw fx('resource-exhausted', {'code': 'REVEAL_LIMIT', 'limit': 30, 'resetAtMs': 1765900000000});
      await expectLater(
        ContactRevealService().reveal(kind: 'clip', id: 'c1'),
        throwsA(isA<ContactRevealException>()
            .having((e) => e.code, 'code', 'REVEAL_LIMIT')
            .having((e) => e.limit, 'limit', 30)
            .having((e) => e.resetAtMs, 'resetAtMs', 1765900000000)),
      );
      expect(contactRevealExceptionFrom(fx('unauthenticated')).code, 'UNAUTHENTICATED');
      expect(contactRevealExceptionFrom(fx('not-found')).code, 'TARGET_NOT_FOUND');
      expect(contactRevealExceptionFrom(fx('internal')).code, 'REVEAL_FAILED');
    });

    test('код → 3 тилли матн калити', () {
      expect(contactRevealErrorKey('UNAUTHENTICATED'), 'contact_reveal_login_required');
      expect(contactRevealErrorKey('PHONE_LOGIN_REQUIRED'), 'contact_reveal_login_required');
      expect(contactRevealErrorKey('REVEAL_LIMIT'), 'contact_reveal_limit');
      expect(contactRevealErrorKey('CONTACT_HIDDEN'), 'contact_reveal_hidden');
      expect(contactRevealErrorKey('TARGET_INACTIVE'), 'contact_reveal_unavailable');
      expect(contactRevealErrorKey('TARGET_NOT_FOUND'), 'contact_reveal_unavailable');
      expect(contactRevealErrorKey('INVALID_REQUEST'), 'tv_market_call_failed');
    });
  });

  group('revealAndCall (виджет)', () {
    Future<List<String>> tapCall(WidgetTester tester, {bool dialOk = true}) async {
      final dialed = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => revealAndCall(ctx, kind: ContactRevealKind.shopItem, id: 'i1', dial: (p) async {
                dialed.add(p);
                return dialOk;
              }),
              child: const Text('call'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('call'));
      await tester.pumpAndSettle();
      return dialed;
    }

    testWidgets('муваффақият — рақам дарҳол терилади, хабар йўқ', (tester) async {
      ContactRevealService.callOverride = (_) async => {'ok': true, 'phone': '998901234567'};
      expect(await tapCall(tester), ['998901234567']);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('кунлик чеклов / кириш керак / яширилган — терилмайди, ўз матни', (tester) async {
      for (final (code, key) in [
        ('REVEAL_LIMIT', 'contact_reveal_limit'),
        ('PHONE_LOGIN_REQUIRED', 'contact_reveal_login_required'),
        ('CONTACT_HIDDEN', 'contact_reveal_hidden'),
        ('TARGET_INACTIVE', 'contact_reveal_unavailable'),
      ]) {
        ContactRevealService.callOverride = (_) async => throw fx('failed-precondition', {'code': code, 'limit': 30});
        expect(await tapCall(tester), isEmpty, reason: code);
        expect(find.text(key), findsOneWidget, reason: code);
        ScaffoldMessenger.of(tester.element(find.text('call'))).clearSnackBars();
        await tester.pumpAndSettle();
      }
    });

    testWidgets('терувчи очилмади — «қўнғироқ қилиб бўлмади»', (tester) async {
      ContactRevealService.callOverride = (_) async => {'ok': true, 'phone': '998901234567'};
      await tapCall(tester, dialOk: false);
      expect(find.text('tv_market_call_failed'), findsOneWidget);
    });
  });

  group('tvFollow', () {
    test('сўров {ownerUid, op}; жавоб following + followerCount', () async {
      final calls = <Map<String, dynamic>>[];
      TvPublicProfilesRepository.followCallOverride = (req) async {
        calls.add(req);
        return {'ok': true, 'following': true, 'followerCount': 7};
      };
      final r = await TvPublicProfilesRepository().follow(uidA, op: 'follow');
      expect(calls, [
        {'ownerUid': uidA, 'op': 'follow'}
      ]);
      expect([r.following, r.followerCount], [true, 7]);
    });

    test('хатолар: кириш керак — needsLogin; SELF_FOLLOW — йўқ; бўш uid — сервер чақирилмайди', () async {
      TvPublicProfilesRepository.followCallOverride =
          (_) async => throw fx('unauthenticated', {'code': 'PHONE_LOGIN_REQUIRED'});
      await expectLater(TvPublicProfilesRepository().follow(uidA, op: 'get'),
          throwsA(isA<TvFollowException>().having((e) => e.needsLogin, 'needsLogin', isTrue)));
      TvPublicProfilesRepository.followCallOverride =
          (_) async => throw fx('failed-precondition', {'code': 'SELF_FOLLOW'});
      await expectLater(TvPublicProfilesRepository().follow(uidA, op: 'follow'),
          throwsA(isA<TvFollowException>().having((e) => e.needsLogin, 'needsLogin', isFalse)));
      var n = 0;
      TvPublicProfilesRepository.followCallOverride = (_) async {
        n++;
        return {'ok': true};
      };
      await expectLater(TvPublicProfilesRepository().follow('', op: 'get'), throwsA(isA<TvFollowException>()));
      expect(n, 0);
    });
  });

  group('Изоҳ — authorUid', () {
    test('янги изоҳ ҳужжати телефонсиз', () {
      final m = const TvComment(id: 'c', authorUid: uidA, authorName: 'Ali', type: 'text', text: 'Салом').toMap();
      expect(m['authorUid'], uidA);
      expect(m.containsKey('authorPhone'), isFalse);
    });

    test('«ўзимники»: uid бўйича; uid\'сиз эски изоҳ — телефон охири бўйича; меҳмон — йўқ', () {
      const mine = TvComment(id: '1', authorUid: uidA, authorName: 'A');
      const other = TvComment(id: '2', authorUid: uidB, authorPhone: phoneA, authorName: 'B');
      const legacy = TvComment(id: '3', authorPhone: '+998 90 111 11 11', authorName: 'C');
      expect(tvCommentIsMine(mine, meUid: uidA, mePhone: phoneB), isTrue);
      expect(tvCommentIsMine(other, meUid: uidA, mePhone: phoneA), isFalse, reason: 'uid бор — телефон эътиборсиз');
      expect(tvCommentIsMine(legacy, meUid: uidA, mePhone: '901111111'), isTrue);
      expect(tvCommentIsMine(legacy, meUid: '', mePhone: ''), isFalse);
      expect(tvCommentIsMine(mine, meUid: '', mePhone: ''), isFalse);
    });
  });

  group('Товар ва дўкон — ownerUid', () {
    test('TvShopItem: Firestore\'дан ўқилади, яратишда ёзилади; uid йўқ — жорий Auth uid; иккаласи бўш — майдон йўқ', () {
      expect(TvShopItem.fromMap('i', {'ownerPhone': phoneA, 'ownerUid': uidA}).ownerUid, uidA);
      expect(TvShopRepository.createItemData(item('i'), authUid: uidB)['ownerUid'], uidB);
      expect(TvShopRepository.createItemData(item('i', ownerUid: uidA), authUid: uidB)['ownerUid'], uidA);
      expect(TvShopRepository.createItemData(item('i'), authUid: '').containsKey('ownerUid'), isFalse);
    });

    test('TvShop.fromUidMirror — телефонсиз кўзгу', () {
      final s = TvShop.fromUidMirror(uidA, {'name': 'Сидабилла', 'status': 'blocked', 'publicId': 'AbCdEfGh23', 'areaLat': 41.5});
      expect([s.ownerPhone, s.ownerUid, s.name, s.isBlocked, s.publicId, s.areaLat], ['', uidA, 'Сидабилла', true, 'AbCdEfGh23', 41.5]);
    });

    test('productForClip: uid бўйича; бегона uid — йўқ; uid\'сиз эски жуфт — телефон бўйича', () {
      final it = item('p1', ownerUid: uidA, ownerPhone: phoneA);
      expect(productForClip(clip('c', ownerUid: uidA, shopItemId: 'p1'), it), same(it));
      expect(productForClip(clip('c', ownerUid: uidB, ownerPhone: phoneA, shopItemId: 'p1'), it), isNull);
      final legacy = item('p2', ownerPhone: phoneA);
      expect(productForClip(clip('c', ownerPhone: phoneA, shopItemId: 'p2'), legacy), same(legacy));
      expect(productForClip(clip('c', ownerUid: uidA, shopItemId: 'p2'), legacy), isNull,
          reason: 'бир томонда uid, бошқасида фақат телефон — ишончсиз');
    });

    test('ShopDirections: uid режими — эга товарларидан олинган объектлар қабул, бегона uid товари йўқ', () {
      final d = ShopDirections.build(shopName: 'С', businesses: [_biz('b1', 'Кийим')]);
      expect([for (final x in d.directions) x.businessId], ['', 'b1']);
      final items = [item('o1', ownerUid: uidA), item('k1', ownerUid: uidA, biz: 'b1'), item('x1', ownerUid: uidB, biz: 'b1')];
      expect([for (final i in d.itemsFor(const ShopSelection.all(), items, ownerUid: uidA)) i.id], ['o1', 'k1']);
    });

    test('SearchIndexEntry: target.ownerUid ўқилади', () {
      final e = SearchIndexEntry.fromFirestore(_Doc('shop_x', {
        'type': 'shop',
        'title': 'Дўкон',
        'target': {'ownerUid': uidA, 'ownerPhone': phoneA, 'businessId': 'b1'},
      }));
      expect([e.targetOwnerUid, e.targetBusinessId], [uidA, 'b1']);
    });
  });

  group('TvChannelScreen — uid режими (виджет)', () {
    Future<void> pump(WidgetTester tester, Widget w) async {
      tester.view.physicalSize = const Size(1000 * 2, 1400 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: w));
      await tester.pumpAndSettle();
    }

    testWidgets('клиплар/профил uid бўйича, обуна — tvFollow, қўнғироқ — revealContact(channel); телефон сўралмайди',
        (tester) async {
      SharedPreferences.setMockInitialValues({'user_phone': phoneA});
      final clips = _FakeClips([clip('c1', ownerUid: uidB)]);
      final profiles = _FakeProfiles();
      final reveals = <Map<String, dynamic>>[];
      ContactRevealService.callOverride = (req) async {
        reveals.add(req);
        return {'ok': true, 'phone': phoneB};
      };
      await pump(
          tester,
          TvChannelScreen(
            ownerUid: uidB,
            clipsRepository: clips,
            profilesRepository: profiles,
            highlightClipId: 'c1',
          ));
      expect(clips.byUid, [uidB]);
      expect(profiles.uidProfileReads, [uidB]);
      expect(profiles.ops, ['get']);
      expect(find.text('tv_channel_follow'), findsOneWidget);

      await tester.tap(find.text('tv_channel_follow'));
      await tester.pumpAndSettle();
      expect(profiles.ops, ['get', 'follow']);
      expect(find.text('tv_channel_following'), findsOneWidget);

      await tester.tap(find.text('tv_shop_contact'));
      await tester.pumpAndSettle();
      expect(reveals, [
        {'kind': 'channel', 'id': uidB}
      ]);
    });

    testWidgets('uid\'сиз эски канал: uid аниқланмаса — обуна тугмаси йўқ, қўнғироқ клип орқали', (tester) async {
      SharedPreferences.setMockInitialValues({'user_phone': phoneA});
      final clips = _FakeClips([clip('c9', ownerPhone: phoneB)]);
      final reveals = <Map<String, dynamic>>[];
      ContactRevealService.callOverride = (req) async {
        reveals.add(req);
        return {'ok': true, 'phone': phoneB};
      };
      await pump(tester, TvChannelScreen(ownerPhone: phoneB, clipsRepository: clips, profilesRepository: _FakeProfiles()));
      expect(clips.byPhone, [phoneB]);
      expect(find.text('tv_channel_follow'), findsNothing);
      await tester.tap(find.text('tv_shop_contact'));
      await tester.pumpAndSettle();
      expect(reveals, [
        {'kind': 'clip', 'id': 'c9'}
      ]);
    });
  });

  group('TvShopPublicScreen — uid режими (виджет)', () {
    Future<void> pump(WidgetTester tester, Widget w) async {
      tester.view.physicalSize = const Size(1000 * 2, 1400 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: w));
      await tester.pumpAndSettle();
    }

    testWidgets('кўзгу + ownerUid товарлари; объектлар товар ID\'ларидан; қўнғироқ — revealContact(shop, uid)', (tester) async {
      SharedPreferences.setMockInitialValues({'user_phone': phoneA});
      final shop = _FakeUidShop(
        mirror: TvShop.fromUidMirror(uidB, const {'name': 'Сидабилла'}),
        items: [item('o1', ownerUid: uidB), item('k1', ownerUid: uidB, biz: 'b1')],
      );
      final biz = _FakeBizById({'b1': _biz('b1', 'Сидабилла — Кийим', owner: phoneB)});
      final reveals = <Map<String, dynamic>>[];
      ContactRevealService.callOverride = (req) async {
        reveals.add(req);
        return {'ok': true, 'phone': phoneB};
      };
      final stats = <Map<String, Object?>>[];
      ShopStatsRecorder.sink = (d) async => stats.add(d);
      await pump(
          tester,
          TvShopPublicScreen(
            ownerUid: uidB,
            shopRepository: shop,
            businessRepository: biz,
            loadChannelInfo: false,
          ));
      expect(shop.uidCalls, [uidB]);
      expect(biz.byIdCalls, ['b1']);
      expect(find.byKey(const ValueKey('shop_dir_b1')), findsOneWidget, reason: 'йўналиш товардан');
      expect(find.text('Товар o1'), findsOneWidget);
      expect(find.byKey(const ValueKey('shop_report')), findsNothing, reason: 'дўкон шикояти телефон калитли — калит йўқ');
      expect(stats, isEmpty, reason: 'recordShopEvent телефон калитли — калит йўқ, ёзилмайди');

      await tester.tap(find.text('tv_shop_contact'));
      await tester.pumpAndSettle();
      expect(reveals, [
        {'kind': 'shop', 'id': uidB}
      ]);
    });

    testWidgets('дўкон кўзгуси ҳали йўқ — қўнғироқ маҳсулот орқали (shop_item)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final shop = _FakeUidShop(mirror: null, items: [item('o1', ownerUid: uidB)]);
      final reveals = <Map<String, dynamic>>[];
      ContactRevealService.callOverride = (req) async {
        reveals.add(req);
        return {'ok': true, 'phone': phoneB};
      };
      await pump(
          tester,
          TvShopPublicScreen(
            ownerUid: uidB,
            shopRepository: shop,
            businessRepository: _FakeBizById(const {}),
            loadChannelInfo: false,
          ));
      await tester.tap(find.text('tv_shop_contact'));
      await tester.pumpAndSettle();
      expect(reveals, [
        {'kind': 'shop_item', 'id': 'o1'}
      ]);
    });
  });
}

Business _biz(String id, String name, {String owner = phoneB}) => Business(
      id: id,
      ownerId: owner,
      name: name,
      category: BusinessCategory.retail,
      phone: '',
      lat: 41.3,
      lng: 69.2,
      address: 'Гурлан',
      openingHours: '',
      status: 'active',
      createdAt: DateTime(2026, 10, 1),
    );

class _Doc extends Fake implements DocumentSnapshot<Map<String, dynamic>> {
  _Doc(this.id, this._data);
  @override
  final String id;
  final Map<String, dynamic> _data;
  @override
  Map<String, dynamic>? data() => _data;
}

class _FakeClips implements TvClipsRepository {
  _FakeClips(this.clips);
  final List<TvClip> clips;
  final byUid = <String>[];
  final byPhone = <String>[];

  @override
  Future<List<TvClip>> fetchByOwnerUid(String ownerUid, {int limit = 50}) async {
    byUid.add(ownerUid);
    return clips;
  }

  @override
  Future<List<TvClip>> fetchByOwner(String phone, {int limit = 50}) async {
    byPhone.add(phone);
    return clips;
  }

  @override
  Future<List<TvClip>> withStats(List<TvClip> clips) async => clips;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

class _FakeProfiles extends TvPublicProfilesRepository {
  final uidProfileReads = <String>[];
  final ops = <String>[];
  var _following = false;

  @override
  Future<TvPublicProfile> fetchProfileByUid(String ownerUid, {bool shopNameFallback = true}) async {
    uidProfileReads.add(ownerUid);
    return const TvPublicProfile(name: 'Bek', followerCount: 4);
  }

  @override
  Future<TvPublicProfile> fetchProfile(String phone, {bool shopNameFallback = true}) async => const TvPublicProfile();

  @override
  Future<({bool following, int followerCount})> follow(String ownerUid, {required String op}) async {
    ops.add(op);
    if (op == 'follow') _following = true;
    if (op == 'unfollow') _following = false;
    return (following: _following, followerCount: _following ? 5 : 4);
  }
}

class _FakeUidShop implements TvShopRepository {
  _FakeUidShop({required this.mirror, required this.items});
  final TvShop? mirror;
  final List<TvShopItem> items;
  final uidCalls = <String>[];

  @override
  Future<TvShop?> fetchShopByUid(String ownerUid) async => mirror;

  @override
  Future<ShopItemsPage> fetchOwnerPageByUid(String ownerUid,
      {int limit = 100, DocumentSnapshot<Map<String, dynamic>>? after}) async {
    uidCalls.add(ownerUid);
    return ShopItemsPage(items: items, cursor: null, hasMore: false);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

class _FakeBizById extends BusinessRepository {
  _FakeBizById(this.rows);
  final Map<String, Business> rows;
  final byIdCalls = <String>[];

  @override
  Future<Business?> fetchById(String businessId) async {
    byIdCalls.add(businessId);
    return rows[businessId];
  }

  @override
  Future<List<Business>> fetchByOwner(String ownerId) async => throw StateError('телефон бўйича сўралмаслиги керак');
}
