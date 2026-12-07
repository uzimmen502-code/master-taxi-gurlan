// Контент умри (эга 2026-12-07):
//  (4) муддати ўтган Аралаш эълони 3 ой очилмаса расмлари ўчади — модел белгиси, «Сурат қўшиб янгилаш», PHOTOS_REQUIRED;
//  (3) даврадан чиққан фойдаланувчи ўз албом суратини ўчира олади — «Менинг давра суратларим» экрани ва сервиси.

import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/business_map/domain/business.dart';
import 'package:ava_gurlan/features/business_map/domain/business_category.dart';
import 'package:ava_gurlan/features/business_map/screens/business_products_screen.dart';
import 'package:ava_gurlan/features/circles/screens/circles_hub_screen.dart';
import 'package:ava_gurlan/features/circles/screens/my_circle_photos_screen.dart';
import 'package:ava_gurlan/features/circles/services/my_circle_photos_service.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_shop.dart';
import 'package:ava_gurlan/features/tv_market/repositories/tv_shop_repository.dart';
import 'package:ava_gurlan/features/tv_market/services/listing_renew_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeShop implements TvShopRepository {
  _FakeShop(this.items);

  final List<TvShopItem> items;

  @override
  Future<List<TvShopItem>> fetchByBusiness(String businessId,
          {String ownerPhone = '', bool onlyActive = true, int limit = 200}) async =>
      TvShopRepository.visibleBusinessItems(items, ownerPhone: ownerPhone, onlyActive: onlyActive);

  @override
  Future<TvShop?> fetchShop(String ownerPhone) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

const _owner = '998901111111';
final _biz = Business(
  id: 'b1',
  ownerId: _owner,
  name: 'Дўкон',
  category: BusinessCategory.retail,
  phone: '998901234567',
  lat: 41.3,
  lng: 69.2,
  districtId: 'gurlan',
);

Map<String, dynamic> _doc({List<String> photos = const [], Object? purgedAt, String status = 'expired'}) => {
      'ownerPhone': _owner,
      'title': 'Олма',
      'price': 1000,
      'kind': 'product',
      'status': status,
      'businessId': 'b1',
      'photoUrls': photos,
      if (purgedAt != null) 'photosPurgedAt': purgedAt,
      'createdAt': Timestamp.fromDate(DateTime(2026, 11, 1)),
    };

Map<String, dynamic> _lang(String l) =>
    jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(420 * 2, 1600 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(key: UniqueKey(), theme: AppTheme.light, home: home));
  await tester.pumpAndSettle();
}

void main() {
  group('(4) Аралаш: 3 ойдан кейин расм тозаланган эълон', () {
    test('модел: photosPurgedAt ўқилади; расмсиз — needsPhotosToRenew; расм қўшилган / ҳеч тозаланмаган — йўқ; toMap ёзмайди', () {
      final purged = TvShopItem.fromMap('i1', _doc(purgedAt: Timestamp.fromDate(DateTime(2027, 3, 1))));
      expect(purged.photosPurgedAt, DateTime(2027, 3, 1));
      expect(purged.needsPhotosToRenew, isTrue);
      expect(TvShopItem.fromMap('i2', _doc(purgedAt: Timestamp.fromDate(DateTime(2027)), photos: ['https://e/n.jpg'])).needsPhotosToRenew,
          isFalse);
      expect(TvShopItem.fromMap('i3', _doc()).needsPhotosToRenew, isFalse, reason: 'hech qachon tozalanmagan');
      expect(TvShopItem.fromMap('i4', _doc(purgedAt: 'buzuq')).photosPurgedAt, isNull);
      expect(purged.toMap().containsKey('photosPurgedAt'), isFalse);
    });

    test('renewErrorKey: PHOTOS_REQUIRED → listing_renew_photos_required; бошқалари ўзгармади', () {
      FirebaseFunctionsException fx(String c, String d) =>
          FirebaseFunctionsException(code: c, message: 'server', details: {'code': d});
      expect(renewErrorKey(fx('failed-precondition', 'PHOTOS_REQUIRED')), 'listing_renew_photos_required');
      expect(renewErrorKey(fx('failed-precondition', 'LISTING_NOT_EXPIRED')), 'listing_mod_renew_not_expired');
    });

    testWidgets('сотувчи рўйхати: тозаланган эълонда изоҳ + «Сурат қўшиб янгилаш» (сервер чақирилмайди); оддий expired — «Янгилаш»',
        (tester) async {
      var calls = 0;
      final shop = _FakeShop([
        TvShopItem.fromMap('pg', _doc(purgedAt: Timestamp.fromDate(DateTime(2027)))),
        TvShopItem.fromMap('ex', _doc(photos: ['https://e/a.jpg'])),
      ]);
      await _pump(
        tester,
        BusinessProductsScreen(
          business: _biz,
          repository: shop,
          renewService: ListingRenewService(invoke: (_, __) async {
            calls++;
            return null;
          }),
          formScreen: (_, existing, __) => Scaffold(body: Text('FORM ${existing?.id}')),
        ),
      );
      expect(find.byKey(const ValueKey('bizprod_photos_purged_pg')), findsOneWidget);
      expect(find.byKey(const ValueKey('bizprod_renew_pg')), findsNothing);
      expect(find.byKey(const ValueKey('bizprod_renew_ex')), findsOneWidget);
      expect(find.byKey(const ValueKey('bizprod_photos_purged_ex')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('bizprod_renew_add_photos_pg')));
      await tester.pumpAndSettle();
      expect(find.text('FORM pg'), findsOneWidget);
      expect(calls, 0);
    });
  });

  group('(3) Менинг давра суратларим', () {
    Map<String, Object?> row(String id, {bool member = true, String title = 'Синф'}) => {
          'circleId': 'c_$id',
          'photoId': id,
          'url': 'https://e/$id.jpg',
          'circleTitle': title,
          'member': member,
          'createdAtMs': 1000,
        };

    test('сервис: рўйхат ўқилади (бузуқ қатор ташланади), ўчириш тўғри payload билан', () async {
      final calls = <String, Map<String, dynamic>>{};
      final s = MyCirclePhotosService(invoke: (name, p) async {
        calls[name] = p;
        if (name == MyCirclePhotosService.listCallable) {
          return {
            'items': [row('a'), row('b', member: false), {'circleId': '', 'photoId': 'x'}, 'junk'],
          };
        }
        return {'ok': true};
      });
      final items = await s.list();
      expect(items.map((e) => e.photoId), ['a', 'b']);
      expect(items[1].member, isFalse);
      expect(items[0].createdAt, DateTime.fromMillisecondsSinceEpoch(1000));
      await s.delete(items[1]);
      expect(calls[MyCirclePhotosService.deleteCallable], {'circleId': 'c_b', 'photoId': 'b'});
    });

    test('хато калити: тармоқ → err_network; бошқа (NOT_YOUR_PHOTO) → circ_my_photos_delete_failed', () {
      expect(myCirclePhotoErrorKey(FirebaseFunctionsException(code: 'unavailable', message: 'x')), 'err_network');
      expect(
          myCirclePhotoErrorKey(
              FirebaseFunctionsException(code: 'permission-denied', message: 'x', details: {'code': 'NOT_YOUR_PHOTO'})),
          'circ_my_photos_delete_failed');
    });

    testWidgets('экран: суратлар ва «чиққансиз» белгиси; ўчириш тасдиқдан кейин — рўйхатдан олинади', (tester) async {
      final deleted = <String>[];
      final s = MyCirclePhotosService(invoke: (name, p) async {
        if (name == MyCirclePhotosService.listCallable) return {'items': [row('a'), row('b', member: false)]};
        deleted.add('${p['photoId']}');
        return {'ok': true};
      });
      await _pump(tester, MyCirclePhotosScreen(service: s));
      expect(find.byKey(const ValueKey('my_circle_photo_a')), findsOneWidget);
      expect(find.byKey(const ValueKey('my_circle_photo_b')), findsOneWidget);
      expect(find.text('circ_my_photos_left'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('my_circle_photo_delete_b')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('my_circle_photo_delete_ok')));
      await tester.pumpAndSettle();
      expect(deleted, ['b']);
      expect(find.byKey(const ValueKey('my_circle_photo_b')), findsNothing);
      expect(find.text('circ_my_photos_deleted'), findsOneWidget);
    });

    testWidgets('экран: ўчириш бекор қилинса — сервер чақирилмайди; хато бўлса — сурат қолади', (tester) async {
      var deletes = 0;
      final s = MyCirclePhotosService(invoke: (name, p) async {
        if (name == MyCirclePhotosService.listCallable) return {'items': [row('a')]};
        deletes++;
        throw FirebaseFunctionsException(code: 'internal', message: 'x', details: {'code': 'CIRCLE_PHOTO_DELETE_FAILED'});
      });
      await _pump(tester, MyCirclePhotosScreen(service: s));
      await tester.tap(find.byKey(const ValueKey('my_circle_photo_delete_a')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('no'));
      await tester.pumpAndSettle();
      expect(deletes, 0);
      await tester.tap(find.byKey(const ValueKey('my_circle_photo_delete_a')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('my_circle_photo_delete_ok')));
      await tester.pumpAndSettle();
      expect(deletes, 1);
      expect(find.byKey(const ValueKey('my_circle_photo_a')), findsOneWidget);
      expect(find.text('circ_my_photos_delete_failed'), findsOneWidget);
    });

    testWidgets('экран: бўш рўйхат — изоҳ', (tester) async {
      await _pump(tester, MyCirclePhotosScreen(service: MyCirclePhotosService(invoke: (_, __) async => {'items': []})));
      expect(find.text('circ_my_photos_empty'), findsOneWidget);
    });

    testWidgets('давралар хаби: «Менинг давра суратларим» картаси бор', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await _pump(tester, const CirclesHubScreen());
      expect(find.byKey(const ValueKey('circles_hub_my_photos')), findsOneWidget);
    });
  });

  test('янги калитлар 3 тилда (uz_Cyrl, uz_Latn, ru), бўш эмас', () {
    const keys = [
      'listing_photos_purged_hint', 'listing_renew_add_photos', 'listing_renew_photos_required',
      'circ_my_photos_title', 'circ_my_photos_subtitle', 'circ_my_photos_hint', 'circ_my_photos_empty',
      'circ_my_photos_left', 'circ_my_photos_circle', 'circ_my_photos_delete_title', 'circ_my_photos_delete_body',
      'circ_my_photos_deleted', 'circ_my_photos_delete_failed', 'circ_my_photos_retry',
    ];
    for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
      final m = _lang(l);
      for (final k in keys) {
        expect((m[k] as String?)?.trim().isNotEmpty, isTrue, reason: '$l: $k');
      }
    }
  });
}
