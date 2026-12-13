// Эга 2026-12-08 (кўриниш тасдиқланган): СМ ҳамкор томони соддалаштириш — 3 қадамли шакл («Бу нима?» қидируви,
// «Бошқа нав», мажбурий хусусиятлар «Қўшимча»ни очади), «Кўп маҳсулот (20+)» + «Бозордан олиш» навбати, 3 ҳолат
// (рад — «Тузатиш керак»), оферта бир марта («Шартнома» қатори), `newerOfferAvailable` эслатмаси; «Олиб келганда
// тўлаш» (payload, натижа, хато калитлари, экран).
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/core/utils/formatters.dart' show formatMoney;
import 'package:ava_gurlan/core/utils/order_receipt_format.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_holiday.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_variety.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_cabinet.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_registration.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_screen.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_checkout_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_order_placed_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/tv_market/services/product_video_access.dart';
import 'package:ava_gurlan/features/tv_market/widgets/product_video_tile.dart';
import 'package:ava_gurlan/models/order_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';
import '../wholesale/wholesale_orders_fakes.dart' show FakeGeo;
import 'sm_fixture.dart';
import 'sm_partner_fakes.dart';

Map<String, String> _n(String c, [String? l, String? r]) => {'uz_Cyrl': c, 'uz_Latn': l ?? c, 'ru': r ?? c};
Finder _k(String k) => find.byKey(ValueKey(k));

final _tx = SmTaxonomy.fromMap({
  'version': 1,
  'categories': [
    {
      'id': 'grains', 'order': 1, 'names': _n('Ёрма'),
      'groups': [
        {'id': 'rice', 'order': 1, 'names': _n('Гуруч', 'Guruç', 'Рис'), 'unit': 'kg', 'step': 1, 'varieties': [
          {'id': 'lazer', 'names': _n('Лазер', 'Lazer')},
          {'id': 'lazer_oq', 'names': _n('Лазер оқ', 'Lazer oq')},
          {'id': 'kenja', 'names': _n('Кенжа', 'Kenja')},
        ]},
        {'id': 'flour', 'order': 2, 'names': _n('Ун', 'Un', 'Мука'), 'unit': 'kg', 'step': 1},
      ],
    },
    {
      'id': 'meat', 'order': 2, 'names': _n('Гўшт'),
      'groups': [
        {'id': 'beef', 'order': 1, 'names': _n('Мол гўшти', 'Mol göşti'), 'unit': 'kg', 'step': 1, 'varieties': [
          {'id': 'leg', 'names': _n('Сон', 'Son')},
        ], 'attrs': [
          {'key': 'cut', 'names': _n('Қисми'), 'type': 'select', 'required': true, 'options': [
            {'id': 'ribs', 'names': _n('Қовурға')},
            {'id': 'leg', 'names': _n('Сон қисми')},
          ]},
        ]},
      ],
    },
  ],
});

class _Svc extends FakeSmPartnerService {
  _Svc({this.newer = false, List<SmPartnerOffer>? offers})
      : _offers = offers ?? [],
        super(state: 'active');
  final bool newer;
  final List<SmPartnerOffer> _offers;
  final upserts = <Map<String, dynamic>>[];
  final skus = <String>[];

  @override
  Future<SmPartnerRegInfo> registration({String? districtId, String? businessId}) async {
    final r = await super.registration(districtId: districtId, businessId: businessId);
    return SmPartnerRegInfo(
      offerVersion: r.offerVersion, text: r.text, state: r.state, partner: r.partner == null ? null : {...r.partner!, 'stir': '305123456'},
      prefill: r.prefill, supermarketOpen: r.supermarketOpen, rates: r.rates, newerOfferAvailable: newer,
    );
  }

  @override
  Future<List<SmPartnerOffer>> myOffers() async => _offers;

  @override
  Future<String> upsert(String sku, Map<String, dynamic> offer, {bool createOnly = false, num? stockSeen}) async {
    upserts.add(offer);
    skus.add(sku);
    return 'ps_$sku';
  }
}

Future<void> _openForm(WidgetTester t, _Svc svc,
    {SmOfferPrefill? prefill, SmPartnerOffer? initial, Future<void> Function(BuildContext, String)? addVideo}) async {
  await t.binding.setSurfaceSize(const Size(800, 2400));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(l10nApp(
    delegate: JsonL10nDelegate(),
    home: Scaffold(
        body: SmPartnerOfferDialog(
            service: svc,
            taxonomy: _tx,
            addPhotos: () async => ['https://x/p.jpg'],
            prefill: prefill,
            initial: initial,
            addVideo: addVideo)),
  ));
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String key) async {
  await t.ensureVisible(_k(key));
  await t.pumpAndSettle();
  await t.tap(_k(key));
  await t.pumpAndSettle();
}

SmPartnerOffer _po(String sku, {String mod = 'approved', String reason = '', num stock = 10}) => SmPartnerOffer.fromMap({
      'productId': 'p_$sku', 'sku': sku, 'name': 'Маҳсулот $sku', 'price': 18000, 'smGroupId': 'rice', 'stock': stock,
      'smModeration': mod, 'smModerationReason': reason, 'smStatus': stock > 0 ? 'active' : 'out_of_stock', 'unit': 'kg',
    });

SupermarketController _controller({FakeSupermarketApi? api}) {
  final c = SupermarketController(api: api ?? FakeSupermarketApi());
  c.setCatalogForTest(smTaxonomyFixture, smOffersFixture(), access: smAccessFixture);
  c.deliveryArea = const GeoArea(regionId: 'xorazm', districtId: 'gurlan', districtLabel: 'Гурлан');
  return c;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // ─── A. «Бу нима?» ─────────────────────────────────────────────────────────
  group('«Бу нима?» қидируви (соф)', () {
    final groups = [for (final c in _tx.categories) ...c.groups];
    List<String> ids(String q) => [for (final h in smWhatSuggestions(q, groups, const [])) '${h.group.id}/${h.variety?.id ?? ''}'];

    test('кирилл/лотин, бир неча сўз; аввал нав номи бошланганлари', () {
      expect(ids('лаз'), ['rice/lazer', 'rice/lazer_oq']);
      expect(ids('lazer'), ['rice/lazer', 'rice/lazer_oq'], reason: 'ёзув фарқсиз');
      expect(ids('гуруч кен'), ['rice/kenja']);
      expect(ids('гуруч').first, 'rice/lazer', reason: 'гуруҳ номи — барча навлари');
    });

    test('навсиз гуруҳ — гуруҳнинг ўзи; топилмади/бўш — рўйхат йўқ; сотувчилар ёзган нав ҳам', () {
      expect(ids('ун'), contains('flour/'));
      expect(ids('кунжут'), isEmpty);
      expect(ids('   '), isEmpty);
      final used = [('rice', (id: 'devzira', names: _n('Девзира', 'Devzira')))];
      expect([for (final h in smWhatSuggestions('девз', groups, used)) h.variety?.id], ['devzira']);
      expect(smWhatSuggestions('гуруч', groups, const [], limit: 2).length, 2);
    });
  });

  group('3 қадамли шакл', () {
    testWidgets('таклиф танланса — гуруҳ+нав+бирлик ўзи; нарх ёзуви бирлик билан; сақлаш → smGroupId/smVariety', (t) async {
      final svc = _Svc();
      await _openForm(t, svc);
      final d = JsonL10nDelegate();
      for (final n in [1, 2, 3]) {
        expect(_k('smp_step_$n'), findsOneWidget);
      }
      expect(_k('smp_f_category'), findsNothing, reason: 'рўйхат — «Рўйхатдан танлаш» ичида');
      await t.enterText(_k('smp_f_what'), 'лаз');
      await t.pumpAndSettle();
      expect(_k('smp_what_hit_rice_lazer'), findsOneWidget);
      await _tap(t, 'smp_what_hit_rice_lazer');
      final picked = t.widget<Text>(_k('smp_what_picked')).data!;
      expect(picked, contains('Guruç › Lazer'), reason: 'тест тили — uz_Latn (гуруҳ › нав)');
      expect(picked, contains(d.tr('sm_unit_kg')));
      expect(find.textContaining(d.tr('smp_f_price_per').replaceAll('{unit}', d.tr('sm_unit_kg'))), findsOneWidget);
      await _tap(t, 'smp_f_photos');
      await t.enterText(_k('smp_f_price'), '18000');
      await t.enterText(_k('smp_f_stock'), '120');
      expect(find.text(d.tr('smp_publish')), findsOneWidget, reason: 'битта «Жойлаштириш» тугмаси');
      await _tap(t, 'smp_f_save');
      expect(svc.upserts.single['smGroupId'], 'rice');
      expect(svc.upserts.single['smVariety'], {'id': 'lazer', 'names': _n('Лазер', 'Lazer')});
      expect(svc.upserts.single['price'], 18000);
    });

    // Эга 2026-12-13 («Таклиф» намунаси): навсиз таклиф — яшил карточка, нав танлови остида (рўйхат режимига ўтмайди).
    testWidgets('навсиз таклиф (Ун): яшил карточка; тайёр нав йўқ — ёзиш майдони дарров, «Бошқа нав» тугмасиз', (t) async {
      final svc = _Svc();
      await _openForm(t, svc);
      final d = JsonL10nDelegate();
      await t.enterText(_k('smp_f_what'), 'Ун');
      await t.pumpAndSettle();
      await _tap(t, 'smp_what_hit_flour_');
      final picked = t.widget<Text>(_k('smp_what_picked')).data!;
      expect(picked, startsWith('Un'));
      expect(picked, isNot(contains('›')), reason: 'карточкада фақат гуруҳ');
      expect(_k('smp_f_group_grains'), findsNothing, reason: 'рўйхат режимига ўтмайди');
      expect(_k('smp_f_category'), findsNothing);
      expect(_k('smp_variety_other'), findsNothing, reason: 'тайёр нав йўқ — тугма эмас, майдон');
      expect(_k('smp_f_variety_other'), findsOneWidget);
      // Сарлавҳа («Нави») устида — майдон ичида такрорланмайди.
      expect(t.widget<TextField>(_k('smp_f_variety_other')).decoration!.labelText, isNull);
      expect(find.text(d.tr('smp_variety_other_hint')), findsOneWidget);
      await t.enterText(_k('smp_f_variety_other'), 'Кунжут');
      await t.pumpAndSettle();
      expect(_k('smp_f_variety_other'), findsOneWidget, reason: 'ёзиш пайтида майдон тугмага алмашиб кетмайди');
      expect(_k('smp_variety_other'), findsNothing);
      expect(find.textContaining(d.tr('smp_variety_match').split('{name}').last), findsNothing,
          reason: 'янги ном — «мавжуд нав танланади» эмас');
      await _tap(t, 'smp_f_photos');
      await t.enterText(_k('smp_f_price'), '9000');
      await t.enterText(_k('smp_f_stock'), '3');
      await _tap(t, 'smp_f_save');
      expect(svc.upserts.single['smGroupId'], 'flour');
      expect(svc.upserts.single['smVariety'], {'id': 'kunjut', 'names': {'uz_Cyrl': 'Кунжут', 'uz_Latn': 'Kunjut', 'ru': 'Кунжут'}});
    });

    testWidgets('«Ўзгартириш» — қайта қидирув; топилмади → «Рўйхатдан танлаш»: ёзилган ном «Бошқа нав» бўлади', (t) async {
      final svc = _Svc();
      await _openForm(t, svc);
      await t.enterText(_k('smp_f_what'), 'Ун');
      await t.pumpAndSettle();
      await _tap(t, 'smp_what_hit_flour_');
      await _tap(t, 'smp_what_change');
      expect(_k('smp_what_picked'), findsNothing);
      expect(_k('smp_f_variety_other'), findsNothing, reason: 'танлов бекор — нав майдони ҳам йўқ');
      expect(_k('smp_f_what'), findsOneWidget);
      await t.enterText(_k('smp_f_what'), 'Кунжут');
      await t.pumpAndSettle();
      expect(_k('smp_what_none'), findsOneWidget);
      await _tap(t, 'smp_what_manual');
      // Танлов бекор қилинган — гуруҳ рўйхатдан танланади; ёзилган ном «Бошқа нав» майдонида.
      await _tap(t, 'smp_f_group');
      await t.tap(find.text('Ёрма → Un').last);
      await t.pumpAndSettle();
      expect(t.widget<TextField>(_k('smp_f_variety_other')).controller!.text, 'Кунжут');
      await _tap(t, 'smp_f_photos');
      await t.enterText(_k('smp_f_price'), '9000');
      await t.enterText(_k('smp_f_stock'), '3');
      await _tap(t, 'smp_f_save');
      expect(svc.upserts.single['smGroupId'], 'flour');
      expect(svc.upserts.single['smVariety'], {'id': 'kunjut', 'names': {'uz_Cyrl': 'Кунжут', 'uz_Latn': 'Kunjut', 'ru': 'Кунжут'}});
    });

    // Навсиз таклиф қидирувда фақат тайёр нави йўқ гуруҳга чиқади (smWhatSuggestions); тайёр нав тугмалари карточка
    // остида — эски таклифда (гуруҳ бор, нав йўқ).
    testWidgets('эски таклиф: гуруҳ бор, нав йўқ — карточка ва нав тугмалари; навсиз сақланмайди, хато нав ёнида', (t) async {
      final svc = _Svc();
      await _openForm(t, svc, initial: _po('s1'));
      final picked = t.widget<Text>(_k('smp_what_picked')).data!;
      expect(picked, startsWith('Guruç'));
      expect(picked, isNot(contains('›')));
      expect(_k('smp_f_what'), findsNothing);
      for (final v in ['lazer', 'lazer_oq', 'kenja']) {
        expect(_k('smp_variety_$v'), findsOneWidget);
      }
      expect(_k('smp_variety_other'), findsOneWidget);
      expect(_k('smp_f_variety_other'), findsNothing, reason: 'тайёр навлар бор — майдон «Бошқа нав»да');
      await _tap(t, 'smp_f_photos');
      await _tap(t, 'smp_f_save');
      expect(svc.upserts, isEmpty);
      expect(_k('smp_err_at_variety'), findsOneWidget);
      await _tap(t, 'smp_variety_kenja');
      expect(_k('smp_err_at_variety'), findsNothing);
      expect(t.widget<Text>(_k('smp_what_picked')).data!, isNot(contains('›')), reason: 'нав — тугмада, карточкада эмас');
      await _tap(t, 'smp_f_save');
      expect(svc.upserts.single['smGroupId'], 'rice');
      expect(svc.upserts.single['smVariety'], {'id': 'kenja', 'names': _n('Кенжа', 'Kenja')});
    });

    testWidgets('таҳрир: ўз нави (тайёр рўйхатда йўқ) — сақланади; рўйхат режимида тугма бўлиб туради', (t) async {
      final svc = _Svc();
      final offer = SmPartnerOffer.fromMap({
        'productId': 'p_s2', 'sku': 's2', 'price': 9000, 'smGroupId': 'flour', 'stock': 3, 'unit': 'kg',
        'smVariety': {'id': 'oliy', 'names': _n('Олий', 'Oliy')}, 'imageUrls': ['https://x/p.jpg'],
        'smModeration': 'approved', 'smStatus': 'active',
      });
      await _openForm(t, svc, initial: offer);
      expect(t.widget<Text>(_k('smp_what_picked')).data!, contains('Un › Oliy'));
      await _tap(t, 'smp_what_change');
      await _tap(t, 'smp_what_manual');
      await _tap(t, 'smp_f_group');
      await t.tap(find.text('Ёрма → Un').last);
      await t.pumpAndSettle();
      expect(_k('smp_variety_oliy'), findsOneWidget, reason: 'таклифнинг ўз нави — тугма');
      expect(_k('smp_f_variety_other'), findsNothing);
      await _tap(t, 'smp_variety_oliy');
      await _tap(t, 'smp_f_save');
      expect(svc.upserts.single['smVariety'], {'id': 'oliy', 'names': _n('Олий', 'Oliy')});
    });

    testWidgets('2-қадам сарлавҳаси — «Маҳсулот номини ёзинг»', (t) async {
      await _openForm(t, _Svc());
      final d = JsonL10nDelegate();
      expect(t.widget<Text>(_k('smp_step_2')).data, d.tr('smp_what_title'));
      expect(d.tr('smp_what_title'), 'Mahsulot nomini yozing');
    });

    testWidgets('нарх остида «50 000 сўм — 1 кг учун»; «Нарх нимага» 3-қадамда (Қўшимча ёпиқ); қоп — «1 қоп учун»', (t) async {
      final svc = _Svc();
      await _openForm(t, svc);
      final d = JsonL10nDelegate();
      await t.enterText(_k('smp_f_what'), 'лаз');
      await t.pumpAndSettle();
      await _tap(t, 'smp_what_hit_rice_lazer');
      expect(_k('smp_price_preview'), findsNothing, reason: 'нарх ёзилмаган');
      await t.enterText(_k('smp_f_price'), '50000');
      await t.pumpAndSettle();
      String preview(String unit) =>
          d.tr('smp_price_preview').replaceAll('{price}', formatMoney(50000)).replaceAll('{unit}', unit);
      expect(t.widget<Text>(_k('smp_price_preview')).data, preview(d.tr('sm_unit_kg')));
      // «Қўшимча» очилмаган — «Нарх нимага» тугмалари шу ерда.
      expect(_k('smp_attr_cut'), findsNothing);
      expect(_k('smp_price_unit'), findsOneWidget);
      expect(_k('smp_f_pack_qty'), findsNothing);
      await _tap(t, 'smp_price_bag');
      expect(t.widget<Text>(_k('smp_price_preview')).data, preview(d.tr('sm_pack_kind_bag')));
      expect(_k('smp_f_pack_qty'), findsOneWidget);
      // Тартиб: нарх → кўриниш → «Нарх нимага» → қопдаги миқдор → миқдор.
      final ys = [for (final k in ['smp_f_price', 'smp_price_preview', 'smp_price_unit', 'smp_f_pack_qty', 'smp_f_stock']) t.getTopLeft(_k(k)).dy];
      expect([...ys]..sort(), ys);
      await t.enterText(_k('smp_f_price'), '');
      await t.pumpAndSettle();
      expect(_k('smp_price_preview'), findsNothing);
    });

    // Эга 2026-12-13: видео — расмлар қаторида; янги таклифда белгиланади, «Жойлаштириш»дан кейин видео экрани ўзи очилади.
    testWidgets('янги таклиф: «Видео» катаги белгиланади → сақлангач видео экрани шу маҳсулот id билан', (t) async {
      addTearDown(ProductVideoAccessService.debugReset);
      ProductVideoAccessService.debugSet(const ProductVideoAccess(enabled: true));
      final svc = _Svc();
      final opened = <(String, int)>[];
      await _openForm(t, svc, addVideo: (_, id) async => opened.add((id, svc.upserts.length)));
      final d = JsonL10nDelegate();
      expect(_k('smp_video_want'), findsOneWidget);
      expect(_k('smp_video_after_save'), findsNothing);
      // Расм ва видео катаклари бир қаторда.
      expect(t.getTopLeft(_k('smp_video_want')).dy, t.getTopLeft(_k('smp_f_photos')).dy);
      await _tap(t, 'smp_video_want');
      expect(find.text(d.tr('bizprod_video_after_save')), findsOneWidget);
      await t.enterText(_k('smp_f_what'), 'лаз');
      await t.pumpAndSettle();
      await _tap(t, 'smp_what_hit_rice_lazer');
      await _tap(t, 'smp_f_photos');
      await t.enterText(_k('smp_f_price'), '18000');
      await t.enterText(_k('smp_f_stock'), '10');
      await _tap(t, 'smp_f_save');
      expect(svc.upserts, hasLength(1));
      expect(opened, hasLength(1));
      expect(opened.single.$1, 'ps_${svc.skus.single}', reason: 'upsert қайтарган productId');
      expect(opened.single.$2, 1, reason: 'видео экрани — таклиф сақлангандан КЕЙИН');
      expect(svc.upserts.single.containsKey('video'), isFalse, reason: 'видео белгисини сервер ёзади');
    });

    testWidgets('белгиланмаса — видео экрани очилмайди; қайта босилса белги олинади', (t) async {
      addTearDown(ProductVideoAccessService.debugReset);
      ProductVideoAccessService.debugSet(const ProductVideoAccess(enabled: true));
      final svc = _Svc();
      final opened = <String>[];
      await _openForm(t, svc, addVideo: (_, id) async => opened.add(id));
      await _tap(t, 'smp_video_want');
      await _tap(t, 'smp_video_want');
      expect(_k('smp_video_after_save'), findsNothing);
      await t.enterText(_k('smp_f_what'), 'лаз');
      await t.pumpAndSettle();
      await _tap(t, 'smp_what_hit_rice_lazer');
      await _tap(t, 'smp_f_photos');
      await t.enterText(_k('smp_f_price'), '18000');
      await t.enterText(_k('smp_f_stock'), '10');
      await _tap(t, 'smp_f_save');
      expect(svc.upserts, hasLength(1));
      expect(opened, isEmpty);
    });

    testWidgets('байроқ ўчиқ — видео катаги йўқ', (t) async {
      addTearDown(ProductVideoAccessService.debugReset);
      ProductVideoAccessService.debugSet(ProductVideoAccess.disabled);
      await _openForm(t, _Svc());
      expect(_k('smp_video_want'), findsNothing);
      expect(find.byKey(ProductVideoTile.tileKey), findsNothing);
      expect(_k('smp_f_photos'), findsOneWidget);
    });

    testWidgets('сақланган таклиф — расмлар қаторида видео катаги (белгилаш эмас)', (t) async {
      addTearDown(ProductVideoAccessService.debugReset);
      ProductVideoAccessService.debugSet(const ProductVideoAccess(enabled: true));
      await _openForm(t, _Svc(), initial: _po('s1'));
      expect(_k('smp_video_want'), findsNothing);
      expect(_k('smp_video_tile_p_s1'), findsOneWidget);
      expect(t.getTopLeft(_k('smp_video_tile_p_s1')).dy, t.getTopLeft(_k('smp_f_photos')).dy);
    });

    testWidgets('мажбурий хусусият бўш — сақланмайди, «Қўшимча» ўзи очилади ва майдон кўринади', (t) async {
      final svc = _Svc();
      await _openForm(t, svc);
      await t.enterText(_k('smp_f_what'), 'сон');
      await t.pumpAndSettle();
      await _tap(t, 'smp_what_hit_beef_leg');
      expect(_k('smp_attr_cut'), findsNothing, reason: '«Қўшимча» ёпиқ');
      await _tap(t, 'smp_f_photos');
      await t.enterText(_k('smp_f_price'), '90000');
      await t.enterText(_k('smp_f_stock'), '5');
      await _tap(t, 'smp_f_save');
      expect(svc.upserts, isEmpty);
      expect(_k('smp_attr_cut'), findsOneWidget, reason: 'хато — «Қўшимча» очилди');
      await _tap(t, 'smp_attr_cut');
      await t.tap(find.text('Қовурға').last);
      await t.pumpAndSettle();
      await _tap(t, 'smp_f_save');
      expect(svc.upserts.single['smAttrs'], {'cut': 'ribs'});
    });

    testWidgets('бозор маҳсулотидан кўчириш: қидирув номи билан тўлдирилган, нарх ва расм бор', (t) async {
      await _openForm(t, _Svc(),
          prefill: const SmOfferPrefill(name: 'Гуруч Лазер', price: 18000, imageUrls: ['https://x/p.jpg']));
      expect(t.widget<TextField>(_k('smp_f_what')).controller!.text, 'Гуруч Лазер');
      expect(_k('smp_what_hit_rice_lazer'), findsOneWidget);
      expect(t.widget<TextField>(_k('smp_f_price')).controller!.text, '18000');
    });
  });

  // ─── B, C, D. Кабинет ─────────────────────────────────────────────────────
  group('кабинет', () {
    Future<_Svc> openCabinet(WidgetTester t, {bool newer = false, List<SmPartnerOffer>? offers, List<SmMarketPick> picks = const []}) async {
      await t.binding.setSurfaceSize(const Size(800, 2600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final svc = _Svc(newer: newer, offers: offers);
      await t.pumpWidget(l10nApp(
        delegate: JsonL10nDelegate(),
        home: SmPartnerScreen(
          service: svc,
          loadTaxonomy: () async => _tx,
          loadCatalog: (_) async => const [],
          loadFarmerGroups: () async => const {},
          loadMarketProducts: () async => picks,
        ),
      ));
      await t.pumpAndSettle();
      return svc;
    }

    testWidgets('«Кўп маҳсулот (20+)» бўлими: Excel ва «Бозордан олиш» — рўйхат остида', (t) async {
      await openCabinet(t);
      final d = JsonL10nDelegate();
      expect(_k('smp_bulk_section'), findsOneWidget);
      expect(find.text(d.tr('smp_bulk_section')), findsOneWidget);
      expect(_k('smp_bulk_row'), findsOneWidget);
      expect(_k('smp_from_market_row'), findsOneWidget);
    });

    testWidgets('«Бозордан олиш»: белгиланганлар навбат билан; сақланса — кейингиси, бекор қилинса — навбат тўхтайди', (t) async {
      final svc = await openCabinet(t, picks: const [
        SmMarketPick(id: 'm1', source: 'market', title: 'Гуруч Лазер', price: 18000, imageUrls: ['https://x/1.jpg']),
        SmMarketPick(id: 'w1', source: 'wholesale', title: 'Кенжа гуруч', price: 16000, imageUrls: ['https://x/2.jpg']),
        SmMarketPick(id: 'm2', source: 'market', title: 'Ун', price: 7000),
      ]);
      await _tap(t, 'smp_from_market_row');
      expect(t.widget<FilledButton>(_k('smp_from_market_go')).onPressed, isNull, reason: 'ҳеч нарса белгиланмаган');
      await t.tap(_k('smp_pick_market:m1'));
      await t.tap(_k('smp_pick_wholesale:w1'));
      await t.pumpAndSettle();
      await t.tap(_k('smp_from_market_go'));
      await t.pumpAndSettle();
      // 1-маҳсулот шакли — ном қидирувда.
      expect(t.widget<TextField>(_k('smp_f_what')).controller!.text, 'Гуруч Лазер');
      await _tap(t, 'smp_what_hit_rice_lazer');
      await t.enterText(_k('smp_f_stock'), '5');
      await _tap(t, 'smp_f_save');
      expect(svc.upserts.single['imageUrls'], ['https://x/1.jpg']);
      // 2-маҳсулот шакли ўзи очилди; бекор — навбат тугайди.
      expect(t.widget<TextField>(_k('smp_f_what')).controller!.text, 'Кенжа гуруч');
      await t.tap(_k('smp_f_close'));
      await t.pumpAndSettle();
      expect(_k('smp_f_what'), findsNothing);
      expect(svc.upserts.length, 1);
    });

    testWidgets('бозорда маҳсулот йўқ — изоҳ', (t) async {
      await openCabinet(t);
      await _tap(t, 'smp_from_market_row');
      expect(_k('smp_from_market_empty'), findsOneWidget);
    });

    test('3 ҳолат: рад этилган — «Текширилмоқда»; калитлар; фильтрда «Рад» йўқ', () {
      expect(smpSellerState(_po('r', mod: 'rejected')), SmpOfferState.review);
      expect(smpSellerState(_po('a')), SmpOfferState.onSale);
      expect(smpSellerState(_po('o', stock: 0)), SmpOfferState.out);
      expect(smpStateKey(SmpOfferState.review), 'smp_st_review');
      expect(smpStateKey(SmpOfferState.rejected), 'smp_st_review');
      expect(smpStateKey(SmpOfferState.out), 'smp_st_out_enter');
      expect(kSmpSellerStates.contains(SmpOfferState.rejected), isFalse);
    });

    testWidgets('рад этилган маҳсулот: «Текширилмоқда» белгиси + «Тузатиш керак: сабаб»; сабабсиз — умумий матн', (t) async {
      await openCabinet(t, offers: [_po('r1', mod: 'rejected', reason: 'Расм аниқ эмас'), _po('r2', mod: 'rejected'), _po('a1')]);
      final d = JsonL10nDelegate();
      expect(_k('smp_offer_state_r1_review'), findsOneWidget);
      expect(t.widget<Text>(_k('smp_offer_fix_r1')).data, d.tr('smp_fix_reason').replaceAll('{reason}', 'Расм аниқ эмас'));
      expect(t.widget<Text>(_k('smp_offer_fix_r2')).data, d.tr('smp_fix_needed'));
      expect(t.widget<Text>(_k('smp_stat_review_n')).data, '2');
      expect(find.text(d.tr('smp_st_out_enter')), findsOneWidget, reason: 'учинчи плитка ёзуви');
    });

    testWidgets('янги оферта таҳрири — тўсмайдиган эслатма, босилса матн; йўқ бўлса — кўринмайди', (t) async {
      await openCabinet(t, newer: true);
      expect(_k('smpr_newer_offer'), findsOneWidget);
      expect(_k('smp_add'), findsOneWidget, reason: 'кабинет тўсилмаган');
      await _tap(t, 'smpr_newer_offer');
      expect(_k('smpr_offer_dialog'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await openCabinet(t);
      expect(_k('smpr_newer_offer'), findsNothing);
    });
  });

  group('оферта бир марта — «Шартнома» қатори', () {
    test('жавоб: newerOfferAvailable / offerAcceptedVersion; йўқ — false / бўш', () {
      final a = SmPartnerRegInfo.fromMap({'state': 'active', 'newerOfferAvailable': true, 'offerAcceptedVersion': 'v1'});
      expect([a.newerOfferAvailable, a.offerAcceptedVersion], [true, 'v1']);
      final b = SmPartnerRegInfo.fromMap({'state': 'active'});
      expect([b.newerOfferAvailable, b.offerAcceptedVersion], [false, '']);
    });

    Future<FakeSmPartnerService> openProfile(WidgetTester t, String state) async {
      await t.binding.setSurfaceSize(const Size(500, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final svc = FakeSmPartnerService(state: state);
      await t.pumpWidget(l10nApp(
        delegate: JsonL10nDelegate(),
        home: SmPartnerRegisterScreen(service: svc, loadTaxonomy: () async => kSmprTaxonomy, geoRepository: FakeGeo(), openCabinet: false),
      ));
      await t.pumpAndSettle();
      return svc;
    }

    testWidgets('фаол ҳамкор: оферта матни ва белги йўқ, «Шартнома» қатори матнни очади; сақлашда белги сўралмайди', (t) async {
      final svc = await openProfile(t, 'active');
      expect(_k('smpr_offer_text'), findsNothing);
      expect(_k('smpr_accept'), findsNothing);
      await _tap(t, 'smpr_contract_row');
      expect(_k('smpr_offer_dialog'), findsOneWidget);
      expect(find.textContaining('AVA Супермаркетда сотувчи бўлиш'), findsOneWidget);
      await t.tap(find.text(JsonL10nDelegate().tr('ok')).last);
      await t.pumpAndSettle();
      await t.enterText(_k('smpr_stir'), '305123456');
      await _tap(t, 'smpr_submit');
      expect(svc.registered.length, 1, reason: 'аввал қабул қилинган — қайта белги талаб қилинмайди');
    });

    testWidgets('янги ҳамкор: оферта матни ва белги бор, «Шартнома» қатори йўқ', (t) async {
      await openProfile(t, 'none');
      expect(_k('smpr_offer_text'), findsOneWidget);
      expect(_k('smpr_accept'), findsOneWidget);
      expect(_k('smpr_contract_row'), findsNothing);
    });
  });

  // ─── 4. «Олиб келганда тўлаш» ──────────────────────────────────────────────
  group('«Олиб келганда тўлаш»', () {
    test('payload: ҳамёнда майдон йўқ (= wallet), on_delivery — аниқ ва бонус ўчиқ; байрам payload ҳам', () {
      final c = _controller()..addToCart('p1', 1000);
      final w = smOrderPayload(clientRequestId: 'k', cart: c.cart, address: const {});
      expect([w.containsKey('paymentMethod'), w['useIncentive']], [false, true]);
      final p = smOrderPayload(clientRequestId: 'k', cart: c.cart, address: const {}, paymentMethod: smPayOnDelivery);
      expect([p['paymentMethod'], p['useIncentive']], ['on_delivery', false]);
      final h = smHolidayOrderPayload(clientRequestId: 'k', cart: c.cart, address: const {}, deliveryDate: '2027-05-06',
          paymentMethod: smPayOnDelivery);
      expect(h['paymentMethod'], 'on_delivery');
    });

    test('натижа: paymentMethod/cashDue/paymentStatus; эски жавоб — wallet', () {
      final r = SmPlaceResult.fromMap({'orderId': 'o', 'total': 52000, 'paymentMethod': 'on_delivery', 'cashDue': 52000, 'paymentStatus': 'unpaid'});
      expect([r.payOnDelivery, r.cashDue, r.paymentStatus], [true, 52000, 'unpaid']);
      final old = SmPlaceResult.fromMap({'orderId': 'o', 'total': 1});
      expect([old.payOnDelivery, old.paymentMethod, old.cashDue], [false, 'wallet', 0]);
    });

    test('хато кодлари → 3 тилдаги матн калитлари', () {
      Map<String, dynamic> j(String l) => jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;
      final langs = [j('uz_Cyrl'), j('uz_Latn'), j('ru')];
      for (final code in ['PAYMENT_METHOD_INVALID', 'ON_DELIVERY_NOT_FOR_GIFT', 'ON_DELIVERY_CASH_CARD_ONLY']) {
        final key = kSmErrorKeys[code];
        expect(key, isNotNull, reason: code);
        for (final m in langs) {
          expect('${m[key] ?? ''}', isNotEmpty, reason: '$code $key');
        }
      }
    });

    testWidgets('экран: «Олиб келганда тўлаш» — бонус ва ҳамён етишмовчилиги йўқ, тугма ёқиқ, payload on_delivery', (t) async {
      final api = FakeSupermarketApi();
      final c = _controller(api: api)..addToCart('p1', 1000);
      await t.binding.setSurfaceSize(const Size(420, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: SmCheckoutScreen(initialPin: kSmTestPin, controller: c, balance: Stream.value(0), incentive: Stream.value(5000), pickArea: (_) async => null),
      ));
      await t.pumpAndSettle();
      await t.enterText(_k('sm_addr_phone'), '+998 90 123 45 67');
      await t.pump();
      expect(_k('sm_wallet_short'), findsOneWidget, reason: 'сукут — ҳамён, баланс 0');
      expect(_k('sm_incentive_estimate'), findsOneWidget);
      await _tap(t, 'sm_pay_on_delivery');
      expect(_k('sm_wallet_short'), findsNothing);
      expect(_k('sm_incentive_estimate'), findsNothing, reason: 'бонус кўрсатилмайди');
      expect(_k('sm_cash_due'), findsOneWidget);
      expect(_k('sm_balance'), findsNothing);
      await t.ensureVisible(_k('sm_confirm'));
      expect(t.widget<FilledButton>(_k('sm_confirm')).onPressed, isNotNull);
      await t.tap(_k('sm_confirm'));
      await t.pumpAndSettle();
      expect(api.payloads.single['paymentMethod'], 'on_delivery');
      expect(api.payloads.single['useIncentive'], isFalse);
    });

    testWidgets('совға: «Олиб келганда тўлаш» ўчиқ (босилса ҳам ҳамён қолади)', (t) async {
      final dated = SmAccess(
        allowed: true,
        feePercent: 11,
        slots: smAccessFixture.slots,
        dateSlots: const {'2027-05-06': [SmSlot(id: 's9', names: {}, startMin: 600, endMin: 720, day: '')]},
      );
      final c = SupermarketController(api: FakeSupermarketApi(access: dated));
      c.setCatalogForTest(smTaxonomyFixture, smOffersFixture(), access: dated);
      c.deliveryArea = const GeoArea(regionId: 'xorazm', districtId: 'gurlan', districtLabel: 'Гурлан');
      c.addToCart('p1', 1000);
      await t.binding.setSurfaceSize(const Size(420, 2600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: SmCheckoutScreen(
          initialPin: kSmTestPin, controller: c, balance: Stream.value(10000000), incentive: Stream.value(0),
          today: DateTime(2027, 5, 5), holiday: const SmHolidayCheckout(asGift: true),
        ),
      ));
      await t.pumpAndSettle();
      expect(find.text('sm_pay_on_delivery_gift'), findsOneWidget);
      await _tap(t, 'sm_pay_on_delivery');
      expect(_k('sm_cash_due'), findsNothing);
      expect(_k('sm_hold'), findsOneWidget);
    });

    testWidgets('тасдиқ экрани: «Олиб келганда тўланади» суммаси', (t) async {
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: SmOrderPlacedScreen(
          result: const SmPlaceResult(orderId: 'ord1', goodsTotal: 40000, fee: 4000, hold: 44000, paymentMethod: 'on_delivery', cashDue: 44000),
          lines: const [],
          onContinue: () {},
        ),
      ));
      await t.pumpAndSettle();
      expect(_k('sm_placed_cash_due'), findsOneWidget);
      expect(_k('sm_placed_hold'), findsNothing);
      expect(t.widget<Text>(_k('sm_placed_sub')).data, 'sm_placed_sub_pod');
    });

    test('буюртма: payOnDelivery ўқилади; чекда «Олиб келганда тўланади: N»', () {
      const o = OrderModel(id: 'o1', type: 'platform', subtype: 'supermarket', total: 52000, status: 'new', items: [],
          cashDue: 52000, payOnDelivery: true);
      String tr(String k, {Map<String, String> params = const {}}) =>
          params.entries.fold(k == 'sm_pay_on_delivery_due' ? 'POD {amount}' : k, (s, e) => s.replaceAll('{${e.key}}', e.value));
      final lines = OrderReceiptFormat.lines(o, tr: tr);
      expect(lines.where((l) => l.startsWith('POD ')).length, 1);
      expect(lines.any((l) => l.startsWith('rcpt_cash_due')), isFalse);
    });
  });
}
