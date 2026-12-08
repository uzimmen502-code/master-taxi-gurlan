// Эга 2026-12-08: таклиф саҳифаси галереяси — биринчи расм, кейин видео (фақат постер + ▶ 0:10), кейин қолган расмлар;
// варақлаганда видео юкланмайди/ижро этилмайди — фақат босилганда. Алоҳида видео белгиси йўқ; миниатюрада ▶.
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_offer_detail_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/tv_market/models/product_video.dart';
import 'package:ava_gurlan/features/tv_market/widgets/product_video_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import 'sm_fixture.dart';

Map<String, String> _n(String s) => {'uz_Cyrl': s, 'uz_Latn': s, 'ru': s};
Finder _k(String k) => find.byKey(ValueKey(k));

final _tx = SmTaxonomy.fromMap({
  'categories': [
    {'id': 'grains', 'order': 1, 'names': _n('Ёрма'), 'groups': [
      {'id': 'rice', 'order': 1, 'names': _n('Гуруч'), 'unit': 'kg', 'step': 1},
    ]},
  ],
});

SmOffer _o({List<String> imgs = const ['https://x/1.jpg', 'https://x/2.jpg', 'https://x/3.jpg'], bool video = true}) => SmOffer.fromMap('r1', {
      'name': 'Гуруч Лазер',
      'smGroupId': 'rice',
      'smVariety': {'id': 'lazer', 'names': _n('Лазер')},
      'unit': 'kg',
      'smStatus': 'active',
      'stock': 40,
      'price': 18000,
      'imageUrls': imgs,
      if (video) 'video': {'clipId': 'clip1', 'posterUrl': 'https://x/poster.jpg', 'seconds': 10},
    }, group: _tx.group('rice'));

Future<List<int>> _open(WidgetTester t, SmOffer o) async {
  SharedPreferences.setMockInitialValues({});
  await t.binding.setSurfaceSize(const Size(420, 1200));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final c = SupermarketController(api: FakeSupermarketApi());
  c.setCatalogForTest(_tx, [o], access: const SmAccess(allowed: true));
  final opened = <int>[];
  await t.pumpWidget(MaterialApp(home: SmOfferDetailScreen(controller: c, offer: o, openVideo: opened.add)));
  await t.pumpAndSettle();
  return opened;
}

void main() {
  test('тартиб: расм → видео → қолган расмлар; расмсиз — фақат видео; видеосиз — ўзгармайди', () {
    const v = ProductVideoRef(clipId: 'c', posterUrl: 'p.jpg', seconds: 10);
    expect(smDetailGallery(['a', 'b', 'c'], v), [(url: 'a', video: false), (url: 'p.jpg', video: true), (url: 'b', video: false), (url: 'c', video: false)]);
    expect(smDetailGallery(['a'], v), [(url: 'a', video: false), (url: 'p.jpg', video: true)]);
    expect(smDetailGallery(const [], v), [(url: 'p.jpg', video: true)]);
    expect(smDetailGallery(['a', 'b'], null), [(url: 'a', video: false), (url: 'b', video: false)]);
  });

  testWidgets('2-элемент — видео постери; ҳисоблагич видеони санайди; миниатюрада ▶; алоҳида белги йўқ', (t) async {
    await _open(t, _o());
    expect(find.text('1 / 4'), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      expect(_k('sm_detail_thumb_$i'), findsOneWidget);
    }
    expect(find.descendant(of: _k('sm_detail_thumb_1'), matching: _k('sm_detail_thumb_video')), findsOneWidget);
    expect(find.descendant(of: _k('sm_detail_thumb_0'), matching: _k('sm_detail_thumb_video')), findsNothing);
    expect(find.byType(ProductVideoBadge), findsNothing);
    expect(_k('sm_detail_video'), findsNothing);
  });

  testWidgets('варақлаб видеога келинса — ижро йўқ (VideoPlayer яратилмайди), босилса — миқдор билан очилади', (t) async {
    final opened = await _open(t, _o());
    await t.drag(_k('sm_detail_photos'), const Offset(-500, 0));
    await t.pumpAndSettle();
    expect(find.text('2 / 4'), findsOneWidget);
    expect(_k('sm_detail_video_item'), findsOneWidget);
    expect(find.text('0:10'), findsOneWidget);
    expect(find.byType(VideoPlayer), findsNothing);
    expect(opened, isEmpty);
    await t.tap(_k('sm_detail_video_item'));
    await t.pumpAndSettle();
    expect(opened.length, 1);
    expect(opened.single, greaterThan(0), reason: 'саҳифадаги миқдор');
  });

  testWidgets('миниатюра бўйича: видео миниатюраси босилса — видео элементига ўтади (ижросиз)', (t) async {
    final opened = await _open(t, _o());
    await t.tap(_k('sm_detail_thumb_1'));
    await t.pumpAndSettle();
    expect(find.text('2 / 4'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('расмсиз, видеоли — ягона элемент постер; ҳисоблагич ва миниатюралар йўқ', (t) async {
    final opened = await _open(t, _o(imgs: const []));
    expect(_k('sm_detail_video_item'), findsOneWidget);
    expect(_k('sm_detail_photo_counter'), findsNothing);
    expect(_k('sm_detail_thumb_0'), findsNothing);
    await t.tap(_k('sm_detail_video_item'));
    expect(opened.length, 1);
  });

  testWidgets('видеосиз — аввалгидек: 3 расм, видео элементи йўқ', (t) async {
    await _open(t, _o(video: false));
    expect(find.text('1 / 3'), findsOneWidget);
    expect(_k('sm_detail_video_item'), findsNothing);
    expect(_k('sm_detail_thumb_video'), findsNothing);
  });
}
