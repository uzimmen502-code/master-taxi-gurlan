// Эга 2026-12-08: таклиф саҳифаси галереяси — биринчи расм, кейин видео, кейин қолган расмлар. Видео саҳифаси ЖОРИЙ
// бўлгандагина ички плеер яратилади ва ўзи ўйнайди (олдиндан юклаш йўқ); бошқа саҳифага ўтилса — тўхтайди ва
// бўшайди; босилса — тўлиқ плеер. Алоҳида видео белгиси йўқ; миниатюрада ▶.
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_offer_detail_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/tv_market/models/product_video.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_clip.dart';
import 'package:ava_gurlan/features/tv_market/widgets/product_clip_inline_player.dart';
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

const _clip = TvClip(
  id: 'clip1', videoUrl: 'https://x/clip1.mp4', posterUrl: 'https://x/poster.jpg', title: 'Гуруч', price: 0, districtId: 'd',
  districtLabel: 'D', ownerPhone: '998901234567', ownerName: 'A', category: 'product', productVideo: true,
  linkKind: 'sm_offer', linkId: 'r1',
);

/// Платформасиз «тайёр» плеер: play/pause/volume ёзиб боради.
class _FakeCtrl extends VideoPlayerController {
  _FakeCtrl() : super.networkUrl(Uri.parse('https://x/clip1.mp4')) {
    value = const VideoPlayerValue(duration: Duration(seconds: 10), isInitialized: true, size: Size(720, 1280));
  }
  int plays = 0;
  int pauses = 0;
  bool? looping;
  double? volume;

  @override
  Future<void> play() async => plays++;
  @override
  Future<void> pause() async => pauses++;
  @override
  Future<void> setLooping(bool looping) async => this.looping = looping;
  @override
  Future<void> setVolume(double volume) async => this.volume = volume;
}

class _Env {
  final opened = <int>[];
  final fetched = <String>[];
  final players = <_FakeCtrl>[];
}

Future<_Env> _open(WidgetTester t, SmOffer o) async {
  SharedPreferences.setMockInitialValues({});
  await t.binding.setSurfaceSize(const Size(420, 1200));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final c = SupermarketController(api: FakeSupermarketApi());
  c.setCatalogForTest(_tx, [o], access: const SmAccess(allowed: true));
  final env = _Env();
  await t.pumpWidget(MaterialApp(
    home: SmOfferDetailScreen(
      controller: c,
      offer: o,
      openVideo: (q) async => env.opened.add(q),
      videoFetcher: (id) async {
        env.fetched.add(id);
        return _clip;
      },
      videoPrepare: (url) async {
        final p = _FakeCtrl();
        env.players.add(p);
        return p;
      },
    ),
  ));
  await t.pumpAndSettle();
  return env;
}

Future<void> _swipe(WidgetTester t, double dx) async {
  await t.drag(_k('sm_detail_photos'), Offset(dx, 0));
  await t.pumpAndSettle();
}

void main() {
  test('тартиб: расм → видео → қолган расмлар; расмсиз — фақат видео; видеосиз — ўзгармайди', () {
    const v = ProductVideoRef(clipId: 'c', posterUrl: 'p.jpg', seconds: 10);
    expect(smDetailGallery(['a', 'b', 'c'], v), [(url: 'a', video: false), (url: 'p.jpg', video: true), (url: 'b', video: false), (url: 'c', video: false)]);
    expect(smDetailGallery(['a'], v), [(url: 'a', video: false), (url: 'p.jpg', video: true)]);
    expect(smDetailGallery(const [], v), [(url: 'p.jpg', video: true)]);
    expect(smDetailGallery(['a', 'b'], null), [(url: 'a', video: false), (url: 'b', video: false)]);
  });

  testWidgets('очилганда: плеер ЙЎҚ, клип ўқилмайди; ҳисоблагич видеони санайди; миниатюрада ▶; алоҳида белги йўқ', (t) async {
    final env = await _open(t, _o());
    expect(find.text('1 / 4'), findsOneWidget);
    expect(env.fetched, isEmpty);
    expect(env.players, isEmpty);
    expect(find.byType(ProductClipInlinePlayer), findsNothing);
    expect(find.descendant(of: _k('sm_detail_thumb_1'), matching: _k('sm_detail_thumb_video')), findsOneWidget);
    expect(find.byType(ProductVideoBadge), findsNothing);
  });

  testWidgets('расмдан видеога сурилса — плеер яратилади ва ўзи ўйнайди (овоз ўчиқ, айланма); ортга — тўхтайди, бўшайди', (t) async {
    final env = await _open(t, _o());
    await _swipe(t, -500);
    expect(find.text('2 / 4'), findsOneWidget);
    expect(env.fetched, ['clip1']);
    expect(env.players.length, 1);
    final p = env.players.single;
    expect([p.plays, p.looping, p.volume], [1, true, 0.0]);
    expect(_k('sm_detail_video_inline'), findsOneWidget);
    expect(find.byType(VideoPlayer), findsOneWidget);
    expect(env.opened, isEmpty, reason: 'қўшимча босиш шарт эмас');
    await _swipe(t, 500);
    expect(find.text('1 / 4'), findsOneWidget);
    expect(find.byType(ProductClipInlinePlayer), findsNothing);
    expect(p.pauses, greaterThanOrEqualTo(1));
    // Қайта келинса — клип қайта ўқилмайди (кеш), янги плеер.
    await _swipe(t, -500);
    expect(env.fetched, ['clip1']);
    expect(env.players.length, 2);
  });

  testWidgets('3-расмга ўтилса ҳам видео плеери бўшайди; экран ёпилса — тўхтайди', (t) async {
    final env = await _open(t, _o());
    await _swipe(t, -500);
    final p = env.players.single;
    await _swipe(t, -500);
    expect(find.text('3 / 4'), findsOneWidget);
    expect(p.pauses, greaterThanOrEqualTo(1));
    await _swipe(t, 500);
    final p2 = env.players.last;
    await t.pumpWidget(const SizedBox());
    expect(p2.pauses, greaterThanOrEqualTo(1));
  });

  testWidgets('видео миниатюраси босилса — ўтади ва ўзи ўйнайди; ички видео босилса — тўлиқ плеер (миқдор билан)', (t) async {
    final env = await _open(t, _o());
    await t.tap(_k('sm_detail_thumb_1'));
    await t.pumpAndSettle();
    expect(find.text('2 / 4'), findsOneWidget);
    expect(env.players.single.plays, 1);
    await t.tap(_k('sm_detail_video_inline'));
    await t.pumpAndSettle();
    expect(env.opened.length, 1);
    expect(env.opened.single, greaterThan(0));
  });

  testWidgets('расмсиз, видеоли — ягона элемент, очилганда ўзи ўйнайди; ҳисоблагич йўқ', (t) async {
    final env = await _open(t, _o(imgs: const []));
    expect(_k('sm_detail_video_inline'), findsOneWidget);
    expect(env.players.single.plays, 1);
    expect(_k('sm_detail_photo_counter'), findsNothing);
  });

  testWidgets('видеосиз — аввалгидек: 3 расм, плеер йўқ', (t) async {
    final env = await _open(t, _o(video: false));
    expect(find.text('1 / 3'), findsOneWidget);
    await _swipe(t, -500);
    expect(env.players, isEmpty);
    expect(_k('sm_detail_thumb_video'), findsNothing);
  });
}
