// «Тилла бозори» эълон формаси (эга 2026-12-18): қадамлар, текширув (мусбат/манфий/чегара), расм 0/1/7/8, камера,
// муқова/ўчириш, кўриб чиқишда рақам изоҳи (розилик қадами ЙЎҚ — эга қарори), нашр (pending, 3 ўлчам), таҳрир ва
// эга амаллари (сотилди / архив — фақат `status`; архивдан қайтариш — сервер).
import 'package:ava_gurlan/features/ads/widgets/ad_district_field.dart' show AdDistrictValue;
import 'package:ava_gurlan/features/gold_market/domain/gold_market.dart';
import 'package:ava_gurlan/features/gold_market/screens/gold_listing_form_screen.dart';
import 'package:ava_gurlan/features/markets/domain/market_taxonomy.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_shop.dart';
import 'package:ava_gurlan/features/tv_market/repositories/tv_shop_repository.dart';
import 'package:ava_gurlan/features/tv_market/services/listing_renew_service.dart';
import 'package:ava_gurlan/features/tv_market/services/shop_photo_pipeline.dart' show ShopPhotoProcessException;
import 'package:ava_gurlan/features/tv_market/services/tv_storage_service.dart' show ShopPhotoSet;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeShop implements TvShopRepository {
  TvShopItem? created;
  final List<Map<String, dynamic>> patches = [];
  final List<String> ensured = [];

  @override
  Future<void> ensureShop({required String ownerPhone, required String name}) async => ensured.add(name);

  @override
  Future<String> createItem(TvShopItem item) async {
    created = item;
    return item.id;
  }

  @override
  Future<void> updateItem(String itemId, Map<String, dynamic> p) async => patches.add(p);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

ShopPhotoSet _set(String path) => ShopPhotoSet(thumb: 'https://s/${path}_t.jpg', card: 'https://s/${path}_m.jpg', zoom: 'https://s/${path}_z.jpg');

class _Harness {
  final shop = _FakeShop();
  final uploaded = <String>[];
  final deleted = <String>[];
  final renewCalls = <Map<String, dynamic>>[];
  final videos = <String>[];

  /// [GoldListingFormScreen.onCreated] чақириқлари (бўлим) ва воқеалар тартиби (видео / яратилди).
  final createdCats = <String>[];
  final events = <String>[];
  List<String> gallery = ['p1.jpg'];
  Object? uploadError;
  bool? result;
  bool popped = false;
}

Future<_Harness> _open(
  WidgetTester t, {
  TvShopItem? existing,
  String? category,
  bool startAtDetails = false,
  _Harness? h,
}) async {
  final hh = h ?? _Harness();
  await t.binding.setSurfaceSize(const Size(420, 1400));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final form = GoldListingFormScreen(
    ownerPhone: '998901234567',
    existing: existing,
    initialCategory: category,
    startAtDetails: startAtDetails,
    onCreated: (c) {
      hh.createdCats.add(c);
      hh.events.add('created');
    },
    repository: hh.shop,
    loadTaxonomy: () async => MarketTaxonomy.empty,
    loadSellerName: () async => 'Профиль Исми',
    loadShopName: (_) async => 'Дўконим',
    initialDistrict: const AdDistrictValue(districtId: 'gurlan', regionId: 'xorazm', label: 'Гурлан тумани, Хоразм'),
    pickDistrict: (_, __) async => const AdDistrictValue(districtId: 'urganch', regionId: 'xorazm', label: 'Урганч, Хоразм'),
    pickGallery: (room) async => hh.gallery.take(room).toList(),
    pickCamera: () async => 'cam1.jpg',
    uploadSet: (phone, path) async {
      if (hh.uploadError != null) throw hh.uploadError!;
      hh.uploaded.add(path);
      return _set(path.replaceAll('.jpg', ''));
    },
    deleteSet: (urls) async => hh.deleted.addAll(urls),
    addVideo: (_, id) async {
      hh.videos.add(id);
      hh.events.add('video');
    },
    renewService: ListingRenewService(invoke: (name, payload) async {
      hh.renewCalls.add({'name': name, ...payload});
      return null;
    }),
    newItemId: 'gold-new-1',
  );
  await t.pumpWidget(MaterialApp(
    home: Builder(
      builder: (ctx) => Scaffold(
        body: TextButton(
          onPressed: () async {
            hh.result = await Navigator.of(ctx).push<bool>(MaterialPageRoute<bool>(builder: (_) => form));
            hh.popped = true;
          },
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
  return hh;
}

Finder _k(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester t, String key) async {
  await t.ensureVisible(_k(key));
  await t.pumpAndSettle();
  await t.tap(_k(key));
  await t.pumpAndSettle();
}

Future<void> _enter(WidgetTester t, String key, String text) async {
  await t.ensureVisible(_k(key));
  await t.enterText(_k(key), text);
  await t.pump();
}

String? _errorOf(WidgetTester t, String key) => t.widget<TextField>(_k(key)).decoration?.errorText;

Future<void> _fillDetails(WidgetTester t, {String weight = '3,24', String price = '4860000'}) async {
  await _enter(t, 'gold-title', 'Олтин узук');
  await _enter(t, 'gold-weight', weight);
  await _enter(t, 'gold-price', price);
  await _tap(t, 'gold-opt-purity-585');
  await _tap(t, 'gold-opt-stone-cubic_zirconia');
}

void main() {
  testWidgets('4 қадам; бўлим танланмаса — олдинга ўтмайди; бўлим босилса — тафсилотлар', (t) async {
    await _open(t);
    expect(_k('gold-step-category'), findsOneWidget);
    expect(find.text('gold_form_step'), findsOneWidget, reason: 'калит матнида {n}/{total} йўқ — тестда калитнинг ўзи');
    await _tap(t, 'gold-next');
    expect(_k('gold-form-error'), findsOneWidget);
    expect(_k('gold-step-category'), findsOneWidget);
    for (final id in kGoldCategoryIds) {
      expect(_k('gold-cat-$id'), findsOneWidget, reason: id);
    }
    await _tap(t, 'gold-cat-rings');
    expect(_k('gold-step-details'), findsOneWidget);
    // Узукда ўлчам бор, занжир узунлиги ва комплект йўқ.
    expect(_k('gold-opt-ring_size'), findsOneWidget);
    expect(_k('gold-chain-len'), findsNothing);
    expect(_k('gold-opt-set_kind'), findsNothing);
    // Сотувчи исми профилдан (D7), таҳрирланади.
    expect(t.widget<TextField>(_k('gold-seller')).controller!.text, 'Профиль Исми');
    await t.scrollUntilVisible(_k('gold-seller-entered-note'), 300,
        scrollable: find.descendant(of: _k('gold-step-details'), matching: find.byType(Scrollable)).first);
    expect(_k('gold-seller-entered-note'), findsOneWidget);
  });

  testWidgets('тафсилотлар: бўш — хатолар; вазн 0 → min; 5 000,001 → max; 0,001 → ўтади', (t) async {
    await _open(t, category: 'earrings');
    await _tap(t, 'gold-cat-earrings');
    await _tap(t, 'gold-next');
    expect(_k('gold-step-details'), findsOneWidget, reason: 'хатода қадам алмашмайди');
    expect(_errorOf(t, 'gold-title'), 'market_err_required');
    expect(_errorOf(t, 'gold-weight'), 'market_err_required');
    expect(_errorOf(t, 'gold-price'), 'market_err_required');

    await _enter(t, 'gold-title', 'Сирға');
    await _enter(t, 'gold-price', '100');
    await _enter(t, 'gold-weight', '0');
    await _tap(t, 'gold-next');
    expect(_errorOf(t, 'gold-weight'), 'gold_err_weight_min');

    await _enter(t, 'gold-weight', '5000,001');
    await _tap(t, 'gold-next');
    expect(_errorOf(t, 'gold-weight'), 'gold_err_weight_max');

    await _enter(t, 'gold-weight', '0,001');
    await _tap(t, 'gold-next');
    expect(_k('gold-step-media'), findsOneWidget);
  });

  testWidgets('нарх 0 — хато (тилла: мажбурий > 0); занжир узунлиги чегараси', (t) async {
    await _open(t, category: 'neck_chains');
    await _tap(t, 'gold-cat-neck_chains');
    await _enter(t, 'gold-title', 'Занжир');
    await _enter(t, 'gold-weight', '10');
    await _enter(t, 'gold-price', '0');
    await _enter(t, 'gold-chain-len', '29');
    await _tap(t, 'gold-next');
    expect(_errorOf(t, 'gold-price'), 'gold_err_price');
    expect(_errorOf(t, 'gold-chain-len'), 'gold_err_chain_len');
    expect(_k('gold-opt-ring_size'), findsNothing);
  });

  testWidgets('расм: 0 — ўтмайди; галереядан 8 → 7 та; камера 7 да йўқ; муқова ва ўчириш', (t) async {
    final h = await _open(t);
    await _tap(t, 'gold-cat-rings');
    await _fillDetails(t);
    await _tap(t, 'gold-next');
    expect(_k('gold-step-media'), findsOneWidget);
    await _tap(t, 'gold-next');
    expect(_k('gold-photo-error'), findsOneWidget, reason: '0 расм');

    h.gallery = [for (var i = 1; i <= 8; i++) 'g$i.jpg'];
    await _tap(t, 'gold-photo-gallery');
    expect(find.text('gold_photos_count'), findsOneWidget);
    // Рўйхат горизонтал ва ялқов (кўринмаганлари қурилмайди) — сонини виджетдан текширамиз.
    expect(t.widget<ReorderableListView>(_k('gold-photo-list')).itemCount, 7, reason: '8-расм сиғмайди');
    expect(_k('gold-photo-g1.jpg'), findsOneWidget);
    expect(_k('gold-photo-camera'), findsNothing, reason: '7 та — қўшиш тугмалари йўқ');
    expect(_k('gold-photo-gallery'), findsNothing);
    await t.pumpAndSettle();
    expect(h.uploaded, [for (var i = 1; i <= 7; i++) 'g$i.jpg'], reason: 'танлангач дарров орқа фонда юкланади; g8 — йўқ');

    // Муқова: 3-расм биринчи бўлади.
    await t.tap(_k('gold-photo-make-cover-2'));
    await t.pumpAndSettle();
    expect(t.getTopLeft(_k('gold-photo-g3.jpg')).dx, lessThan(t.getTopLeft(_k('gold-photo-g1.jpg')).dx));
    expect(_k('gold-photo-cover-badge'), findsOneWidget);

    // Ўчириш: 7 → 6, камера тугмаси қайтади; камерадан қўшиш.
    await t.tap(_k('gold-photo-remove-1'));
    await t.pumpAndSettle();
    expect(_k('gold-photo-g1.jpg'), findsNothing);
    expect(t.widget<ReorderableListView>(_k('gold-photo-list')).itemCount, 6);
    await _tap(t, 'gold-photo-camera');
    expect(t.widget<ReorderableListView>(_k('gold-photo-list')).itemCount, 7);
    expect(h.uploaded.last, 'cam1.jpg');
    await _tap(t, 'gold-next');
    expect(_k('gold-step-review'), findsOneWidget);
  });

  testWidgets('кўриб чиқиш: рақам изоҳи бор, розилик танлови ЙЎҚ; нашр — pending, 3 ўлчам, муқова тартиби', (t) async {
    final h = await _open(t);
    await _tap(t, 'gold-cat-rings');
    await _fillDetails(t);
    await _tap(t, 'gold-opt-ring_size-17.5');
    await _enter(t, 'gold-landmark', 'Марказий бозор олди');
    await _tap(t, 'gold-district');
    await _tap(t, 'gold-next');
    h.gallery = ['a.jpg', 'b.jpg'];
    await _tap(t, 'gold-photo-gallery');
    await t.tap(_k('gold-photo-make-cover-1'));
    await t.pumpAndSettle();
    await _tap(t, 'gold-video-toggle');
    await _tap(t, 'gold-next');
    expect(_k('gold-step-review'), findsOneWidget);
    expect(_k('gold-review-phone-info'), findsOneWidget);
    expect(find.text('gold_review_phone_info'), findsOneWidget);
    expect(find.textContaining('showPhone'), findsNothing);
    expect(find.byType(Radio<bool>), findsNothing);
    expect(find.descendant(of: _k('gold-review-weight'), matching: find.text('3,24 gold_unit_g')), findsOneWidget);
    expect(find.byIcon(Icons.shopping_cart_outlined), findsNothing);
    expect(find.byIcon(Icons.shopping_cart), findsNothing);

    await _tap(t, 'gold-publish');
    final c = h.shop.created!;
    expect(c.id, 'gold-new-1');
    expect(c.status, 'pending');
    expect(c.market, 'gold');
    expect(c.category, 'rings');
    expect(c.price, 4860000);
    expect(c.attrs['weight_mg'], 3240);
    expect(c.attrs['ring_size'], '17.5');
    expect(c.attrs['purity'], '585');
    expect(c.photoUrls, ['https://s/b_m.jpg', 'https://s/a_m.jpg'], reason: 'муқова — 2-расм');
    expect(c.photoThumbs, ['https://s/b_t.jpg', 'https://s/a_t.jpg']);
    expect(c.photoZoom, ['https://s/b_z.jpg', 'https://s/a_z.jpg']);
    expect(c.sellerName, 'Профиль Исми');
    expect(c.landmark, 'Марказий бозор олди');
    expect(c.districtId, 'urganch');
    expect(c.districtLabel, 'Урганч');
    expect(c.regionId, 'xorazm');
    expect(c.ownerName, 'Дўконим');
    expect(h.shop.ensured, ['Дўконим']);
    expect(c.toMap().containsKey('showPhone'), isFalse);
    expect(h.videos, ['gold-new-1'], reason: 'видео — мавжуд маҳсулот видеоси оқими');
    expect(h.result, isTrue);
    expect(h.deleted, isEmpty, reason: 'ёзувга юборилган расмлар ўчирилмайди');
  });

  testWidgets('расм тайёрланмади (EXIF/сиқиш хатоси) — эълон ЁЗИЛМАЙДИ, фойдаланувчига хато', (t) async {
    final h = await _open(t);
    h.uploadError = const ShopPhotoProcessException('PHOTO_DECODE_FAILED');
    await _tap(t, 'gold-cat-bangles');
    await _fillDetails(t);
    await _tap(t, 'gold-next');
    await _tap(t, 'gold-photo-gallery');
    await _tap(t, 'gold-next');
    await _tap(t, 'gold-publish');
    expect(h.shop.created, isNull);
    expect(find.text('photo_process_failed'), findsOneWidget);
    expect(h.popped, isFalse);
  });

  TvShopItem existing({String status = 'active'}) => TvShopItem.fromMap('g1', {
        'ownerPhone': '998901234567',
        'ownerName': 'S',
        'title': 'Олтин узук',
        'price': 4860000,
        'photoUrls': ['https://s/a_m.jpg', 'https://s/b_m.jpg'],
        'photoThumbs': ['https://s/a_t.jpg', 'https://s/b_t.jpg'],
        'photoZoom': ['https://s/a_z.jpg', 'https://s/b_z.jpg'],
        'kind': 'product',
        'districtId': 'gurlan',
        'districtLabel': 'Гурлан тумани',
        'regionId': 'xorazm',
        'market': 'gold',
        'category': 'rings',
        'attrs': {'weight_mg': 3240, 'purity': '585', 'ring_size': '17'},
        'sellerName': 'Дилноза',
        'status': status,
      });

  testWidgets('таҳрир: тафсилотлардан бошланади, қийматлар тўлдирилган; ном ўзгарса — фақат контент патчи', (t) async {
    final h = await _open(t, existing: existing());
    expect(_k('gold-step-details'), findsOneWidget);
    expect(t.widget<TextField>(_k('gold-weight')).controller!.text, '3,24');
    expect(t.widget<TextField>(_k('gold-seller')).controller!.text, 'Дилноза');
    await _enter(t, 'gold-title', 'Олтин узук 585');
    await _tap(t, 'gold-next');
    expect(_k('gold-photo-https://s/a_m.jpg'), findsOneWidget);
    await _tap(t, 'gold-next');
    await _tap(t, 'gold-publish');
    final p = h.shop.patches.single;
    expect(p['title'], 'Олтин узук 585');
    for (final k in ['status', 'market', 'photoUrls', 'photoThumbs', 'photoZoom', 'ownerPhone']) {
      expect(p.containsKey(k), isFalse, reason: k);
    }
    expect(h.uploaded, isEmpty, reason: 'мавжуд расмлар қайта юкланмайди');
    expect(h.result, isTrue);
  });

  testWidgets('эга амали «Сотилди»: тасдиқ → фақат {status: sold}', (t) async {
    final h = await _open(t, existing: existing());
    await _tap(t, 'gold-owner-menu');
    expect(_k('gold-owner-unarchive'), findsNothing);
    await _tap(t, 'gold-owner-sold');
    await _tap(t, 'gold-confirm-ok');
    expect(h.shop.patches.single, {'status': 'sold'});
    expect(h.result, isTrue);
  });

  testWidgets('эга амали «Архивлаш» (сотилгандан ҳам): фақат {status: archived}', (t) async {
    final h = await _open(t, existing: existing(status: 'sold'));
    expect(_k('gold-status-banner'), findsOneWidget);
    await _tap(t, 'gold-owner-menu');
    expect(_k('gold-owner-sold'), findsNothing, reason: 'сотилган қайта «сотилди» бўлмайди');
    await _tap(t, 'gold-owner-archived');
    await _tap(t, 'gold-confirm-ok');
    expect(h.shop.patches.single, {'status': 'archived'});
  });

  testWidgets('архивдан қайтариш — сервер renewMarketListing (pending), клиент статус ёзмайди', (t) async {
    final h = await _open(t, existing: existing(status: 'archived'));
    await _tap(t, 'gold-owner-menu');
    await _tap(t, 'gold-owner-unarchive');
    await _tap(t, 'gold-confirm-ok');
    expect(h.renewCalls.single, {'name': 'renewMarketListing', 'collection': 'tv_shop_items', 'id': 'g1'});
    expect(h.shop.patches, isEmpty);
    expect(h.result, isTrue);
  });

  testWidgets('бекор қилинса — ҳеч нарса ёзилмайди', (t) async {
    final h = await _open(t, existing: existing());
    await _tap(t, 'gold-owner-menu');
    await _tap(t, 'gold-owner-archived');
    await t.tap(find.text('cancel'));
    await t.pumpAndSettle();
    expect(h.shop.patches, isEmpty);
    expect(h.popped, isFalse);
  });

  // Эга 2026-12-18 (2-тур): витрина «+» / «Яна қўшиш» — бўлим танланган ҳолда тафсилотлардан; янги эълон ёзилгач
  // `onCreated` (бўлим) — «Яна қўшиш» ойнаси учун.
  group('2-тур: тафсилотлардан бошлаш ва onCreated', () {
    testWidgets('startAtDetails + тўғри бўлим — тафсилотлардан; «Орқага» — бўлим қадами (алмаштириш мумкин)', (t) async {
      await _open(t, category: 'earrings', startAtDetails: true);
      expect(_k('gold-step-details'), findsOneWidget);
      expect(_k('gold-step-category'), findsNothing);
      expect(t.widget<Text>(_k('gold-details-category')).data, 'earrings',
          reason: 'танланган бўлим кўринади (тестда таржимасиз — ID)');
      await _tap(t, 'gold-back');
      expect(_k('gold-step-category'), findsOneWidget);
      await _tap(t, 'gold-cat-rings');
      expect(_k('gold-step-details'), findsOneWidget);
      expect(_k('gold-opt-ring_size'), findsOneWidget, reason: 'бўлим алмашди — узук ўлчами');
    });

    testWidgets('startAtDetails, лекин бўлим нотўғри/йўқ — бўлим қадамидан', (t) async {
      await _open(t, category: 'cars', startAtDetails: true);
      expect(_k('gold-step-category'), findsOneWidget);
    });

    testWidgets('бўлим берилган, startAtDetails йўқ — аввалгидек бўлим қадами (бўлим белгиланган)', (t) async {
      await _open(t, category: 'rings');
      expect(_k('gold-step-category'), findsOneWidget);
      await _tap(t, 'gold-next');
      expect(_k('gold-step-details'), findsOneWidget, reason: 'бўлим олдиндан танланган');
    });

    testWidgets('янги эълон: onCreated БИР марта шу бўлим билан, видеодан олдин; форма видеодан КЕЙИН ёпилади', (t) async {
      final h = await _open(t, category: 'earrings', startAtDetails: true);
      await _fillDetails(t);
      await _tap(t, 'gold-next');
      await _tap(t, 'gold-photo-gallery');
      await _tap(t, 'gold-video-toggle');
      await _tap(t, 'gold-next');
      await _tap(t, 'gold-publish');
      expect(h.shop.created!.category, 'earrings');
      expect(h.createdCats, ['earrings']);
      expect(h.events, ['created', 'video'], reason: 'ойна форма ёпилгач (видеодан кейин) чиқади');
      expect(h.result, isTrue);
    });

    testWidgets('ёзиш хатоси — onCreated чақирилмайди', (t) async {
      final h = await _open(t, category: 'earrings', startAtDetails: true);
      h.uploadError = const ShopPhotoProcessException('PHOTO_DECODE_FAILED');
      await _fillDetails(t);
      await _tap(t, 'gold-next');
      await _tap(t, 'gold-photo-gallery');
      await _tap(t, 'gold-next');
      await _tap(t, 'gold-publish');
      expect(h.createdCats, isEmpty);
      expect(h.popped, isFalse);
    });

    testWidgets('таҳрир — onCreated чақирилмайди (ойна йўқ, аввалгидек)', (t) async {
      final h = await _open(t, existing: existing());
      await _tap(t, 'gold-next');
      await _tap(t, 'gold-next');
      await _tap(t, 'gold-publish');
      expect(h.shop.created, isNull);
      expect(h.createdCats, isEmpty);
      expect(h.result, isTrue);
    });
  });
}
