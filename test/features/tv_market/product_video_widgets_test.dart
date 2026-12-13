// Маҳсулот видеоси виджетлари (эга 2026-12-07): белги, шакл плиткаси (байроқ ўчиқ — йўқ), битта клип плеери.
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_offer_video_tile.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_showcase_widgets.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_clip.dart';
import 'package:ava_gurlan/features/tv_market/screens/product_clip_player_screen.dart';
import 'package:ava_gurlan/features/tv_market/services/product_video_access.dart';
import 'package:ava_gurlan/features/tv_market/widgets/product_video_badge.dart';
import 'package:ava_gurlan/features/tv_market/widgets/product_video_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../restaurants/restaurants_l10n_harness.dart';

TvClip _clip({
  String id = 'c1',
  String status = 'active',
  String processing = 'ready',
  bool productVideo = true,
  double seconds = 0,
  int duration = 0,
  String owner = '998901234567',
  DateTime? at,
}) =>
    TvClip(
      id: id,
      videoUrl: 'https://example.test/$id.mp4',
      posterUrl: '',
      title: 'Кўк чой',
      price: 0,
      districtId: 'd',
      districtLabel: 'D',
      ownerPhone: owner,
      ownerName: 'A',
      category: 'product',
      status: status,
      processingStatus: processing,
      productVideo: productVideo,
      productVideoSeconds: seconds,
      duration: duration,
      createdAt: at ?? DateTime(2026, 12, 1),
    );

Widget _host(Widget child) => l10nApp(home: Scaffold(body: Center(child: child)));

void main() {
  final l10n = JsonL10nDelegate();
  String tr(String k) => l10n.tr(k);

  tearDown(ProductVideoAccessService.debugReset);

  group('ProductVideoBadge', () {
    testWidgets('сония маълум — «0:10»; номаълум — фақат ▶ (матнсиз)', (t) async {
      await t.pumpWidget(_host(const Column(children: [
        ProductVideoBadge(key: ValueKey('a'), seconds: 10),
        ProductVideoBadge(key: ValueKey('b')),
      ])));
      expect(find.text('0:10'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('b')), matching: find.byType(Text)), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('b')), matching: find.byIcon(Icons.play_arrow_rounded)),
          findsOneWidget);
    });

    testWidgets('босиладиган белги — тап зонаси ≥ 44×44 ва onTap ишлайди', (t) async {
      var taps = 0;
      await t.pumpWidget(_host(ProductVideoBadge(key: const ValueKey('b'), seconds: 7, onTap: () => taps++)));
      final size = t.getSize(find.byKey(const ValueKey('b')));
      expect(size.width, greaterThanOrEqualTo(44));
      expect(size.height, greaterThanOrEqualTo(44));
      await t.tap(find.byKey(const ValueKey('b')));
      expect(taps, 1);
      expect(find.text('0:07'), findsOneWidget);
    });
  });

  group('ProductVideoTile', () {
    testWidgets('байроқ ўчиқ — плитка умуман йўқ (UI йўқ)', (t) async {
      ProductVideoAccessService.debugSet(ProductVideoAccess.disabled);
      var loads = 0;
      await t.pumpWidget(_host(ProductVideoTile(
        linkReady: true,
        loader: () async {
          loads++;
          return const [];
        },
        publisher: () async => false,
      )));
      await t.pump();
      expect(find.byKey(ProductVideoTile.tileKey), findsNothing);
      expect(loads, 1, reason: 'юклаш initState да — лекин UI йўқ');
    });

    testWidgets('байроқ ёқилган, видео йўқ — «＋ Видео / 10 сониягача», босилса жойлаш', (t) async {
      ProductVideoAccessService.debugSet(const ProductVideoAccess(enabled: true, stage: 'public'));
      var published = 0;
      await t.pumpWidget(_host(ProductVideoTile(
        linkReady: true,
        loader: () async => const [],
        publisher: () async {
          published++;
          return false;
        },
      )));
      await t.pump();
      expect(find.byKey(ProductVideoTile.tileKey), findsOneWidget);
      expect(find.text(tr('product_video_add')), findsOneWidget);
      expect(find.text(tr('product_video_add_limit')), findsOneWidget);
      await t.tap(find.byKey(ProductVideoTile.tileKey));
      await t.pump();
      expect(published, 1);
    });

    testWidgets('маҳсулот сақланмаган — «аввал сақланг», босилса хабар, жойлаш йўқ', (t) async {
      var published = 0;
      await t.pumpWidget(_host(ProductVideoTile(
        gated: false,
        linkReady: false,
        loader: () async => const [],
        publisher: () async {
          published++;
          return true;
        },
      )));
      expect(find.text(tr('product_video_save_first_short')), findsOneWidget);
      await t.tap(find.byKey(ProductVideoTile.tileKey));
      await t.pump();
      expect(find.text(tr('product_video_save_first')), findsOneWidget);
      expect(published, 0);
    });

    testWidgets('тайёр клип — белги сервер ўлчаган сония билан; ишланмоқда — ҳолат матни', (t) async {
      await t.pumpWidget(_host(ProductVideoTile(
        gated: false,
        linkReady: true,
        loader: () async => [_clip(seconds: 8.4)],
        publisher: () async => false,
      )));
      await t.pump();
      expect(find.text('0:08'), findsOneWidget);
      await t.pumpWidget(_host(ProductVideoTile(
        key: const ValueKey('p'),
        gated: false,
        linkReady: true,
        loader: () async => [_clip(processing: 'processing')],
        publisher: () async => false,
      )));
      await t.pump();
      expect(find.text(tr('product_video_st_processing')), findsOneWidget);
    });

    testWidgets('янгиси жонли — эски МАҲСУЛОТ видеоси ўчади, эски узун клипга тегилмайди', (t) async {
      final deleted = <String>[];
      await t.pumpWidget(_host(ProductVideoTile(
        gated: false,
        linkReady: true,
        myPhone: '998901234567',
        loader: () async => [
          _clip(id: 'new', at: DateTime(2026, 12, 7)),
          _clip(id: 'oldProduct', at: DateTime(2026, 12, 5)),
          _clip(id: 'legacy', productVideo: false, at: DateTime(2026, 11, 1)),
        ],
        deleter: (c) async => deleted.add(c.id),
        publisher: () async => false,
      )));
      await t.pump();
      expect(deleted, ['oldProduct']);
    });
  });

  group('SmPartnerOfferVideoTile', () {
    testWidgets('байроқ ўчиқ — ҳамкор шаклида ҳеч нарса қўшилмайди', (t) async {
      ProductVideoAccessService.debugSet(ProductVideoAccess.disabled);
      await t.pumpWidget(_host(Row(mainAxisSize: MainAxisSize.min, children: [
        const SmPartnerOfferVideoTile(key: ValueKey('saved'), productId: 'ps_k_s1'),
        SmPartnerOfferVideoTile(productId: '', onWantVideo: () {}),
      ])));
      await t.pump();
      expect(find.byKey(ProductVideoTile.tileKey), findsNothing);
      expect(find.byKey(SmPartnerOfferVideoTile.wantKey), findsNothing);
    });

    // Эга 2026-12-13: видео — расмлар қаторида 72 px катак (алоҳида изоҳли қатор эмас).
    testWidgets('байроқ ёқилган: янги таклиф — белгилаш катаги; сақланган — видео катаги', (t) async {
      ProductVideoAccessService.debugSet(const ProductVideoAccess(enabled: true));
      var taps = 0;
      await t.pumpWidget(_host(SmPartnerOfferVideoTile(productId: '', onWantVideo: () => taps++)));
      await t.pump();
      expect(find.byKey(SmPartnerOfferVideoTile.wantKey), findsOneWidget);
      expect(t.getSize(find.byKey(SmPartnerOfferVideoTile.wantKey)), const Size(72, 72));
      expect(find.text(tr('product_video_add_short')), findsOneWidget);
      await t.tap(find.byKey(SmPartnerOfferVideoTile.wantKey));
      expect(taps, 1);
      // Белгиланган ҳолат — белги.
      await t.pumpWidget(_host(SmPartnerOfferVideoTile(productId: '', wantVideo: true, onWantVideo: () {})));
      await t.pump();
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
      // Чақирувчисиз (белгилаб бўлмайди) — ҳеч нарса.
      await t.pumpWidget(_host(const SmPartnerOfferVideoTile(productId: '')));
      await t.pump();
      expect(find.byKey(SmPartnerOfferVideoTile.wantKey), findsNothing);
      await t.pumpWidget(_host(SmPartnerOfferVideoTile(
          key: const ValueKey('saved'), productId: 'ps_k_s1', loader: () async => const [], publisher: () async => false)));
      await t.pump();
      expect(find.byKey(ProductVideoTile.tileKey), findsOneWidget);
      expect(find.byKey(SmPartnerOfferVideoTile.wantKey), findsNothing);
      expect(find.text(tr('product_video_form_hint')), findsNothing, reason: 'изоҳли қатор йўқ');
    });
  });

  group('ProductClipPlayerScreen', () {
    testWidgets('асосий тугма, ёпиш; лента (PageView) йўқ; плеер очилмаса — хабар', (t) async {
      var actions = 0;
      await t.pumpWidget(l10nApp(
        home: ProductClipPlayerScreen(
          clip: _clip(),
          title: 'Кўк чой №95',
          priceText: '14 000 сўм',
          actionLabel: '＋ Саватга',
          onAction: (_) => actions++,
          prepareOverride: (_) async => null,
        ),
      ));
      await t.pump();
      expect(find.byType(PageView), findsNothing);
      expect(find.text('Кўк чой №95'), findsOneWidget);
      expect(find.text('14 000 сўм'), findsOneWidget);
      expect(find.byKey(ProductClipPlayerScreen.closeKey), findsOneWidget);
      expect(find.text(tr('product_video_play_failed')), findsOneWidget);
      await t.tap(find.byKey(ProductClipPlayerScreen.actionKey));
      expect(actions, 1);
    });

    testWidgets('амал берилмаса тугма йўқ; ишланаётган клип — плеер тайёрланмайди', (t) async {
      var prepared = 0;
      await t.pumpWidget(l10nApp(
        home: ProductClipPlayerScreen(
          clip: _clip(processing: 'processing'),
          prepareOverride: (_) async {
            prepared++;
            return null;
          },
        ),
      ));
      await t.pump();
      expect(find.byKey(ProductClipPlayerScreen.actionKey), findsNothing);
      expect(find.text(tr('product_video_processing_msg')), findsOneWidget);
      expect(prepared, 0);
    });
  });

  group('SM каталог карточкаси', () {
    SmOffer offer({Map<String, Object>? video}) => SmOffer.fromMap('ps_k_s1', {
          'smGroupId': 'g1',
          'name': 'Кўк чой',
          'price': 14000,
          'smStatus': 'active',
          'stock': 10,
          'unit': 'piece',
          if (video != null) 'video': video,
        });

    Future<void> pump(WidgetTester t, SmOffer o, {VoidCallback? onVideo}) => t.pumpWidget(l10nApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 190,
                height: 330,
                child: SmShowcaseOfferCard(
                  offer: o,
                  groupName: 'Чой',
                  lang: 'uz_Latn',
                  now: DateTime(2026, 12, 7),
                  onOpen: () {},
                  onQuickAdd: (_) {},
                  onVideo: onVideo,
                ),
              ),
            ),
          ),
        ));

    testWidgets('video бор — «0:10» белги, босилса onVideo', (t) async {
      var opened = 0;
      await pump(t, offer(video: {'clipId': 'c1', 'posterUrl': '', 'seconds': 10}), onVideo: () => opened++);
      expect(find.byKey(const ValueKey('sm_card_video_ps_k_s1')), findsOneWidget);
      expect(find.text('0:10'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('sm_card_video_ps_k_s1')));
      expect(opened, 1);
    });

    testWidgets('video йўқ — белги йўқ', (t) async {
      await pump(t, offer());
      expect(find.byKey(const ValueKey('sm_card_video_ps_k_s1')), findsNothing);
      expect(find.byType(ProductVideoBadge), findsNothing);
    });
  });
}
