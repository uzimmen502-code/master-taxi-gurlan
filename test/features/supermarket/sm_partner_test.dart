// «AVA Супермаркет» ҳамкор модели (эга 2026-11-28): намуна сотилмайди, ҳамкор шакли ва экрани.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ava_gurlan/features/admin_web/services/admin_supermarket_service.dart' show SmImportPreview, SmImportResult, kSmImportMaxBytes;
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_cabinet.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_registration.dart' show SmPartnerRegInfo;
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_screen.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../restaurants/restaurants_l10n_harness.dart';

Map<String, String> _n(String s) => {'uz_Cyrl': s, 'uz_Latn': s, 'ru': s};

final _tx = SmTaxonomy.fromMap({
  'version': 1,
  'categories': [
    {
      'id': 'vegetables', 'order': 1, 'icon': 'vegetables', 'names': _n('Сабзавот'),
      'groups': [
        {'id': 'potato', 'order': 1, 'names': _n('Картошка'), 'unit': 'kg', 'step': 0.5, 'weighed': true, 'synonyms': []},
      ],
    },
  ],
});

class _FakePartner extends SmPartnerService {
  List<SmPartnerOffer> offers = [];
  final upserts = <(String, Map<String, dynamic>)>[];
  final previews = <String>[];
  final confirms = <String>[];

  @override
  Future<List<SmPartnerOffer>> myOffers() async => offers;

  /// Эга 2026-12-03: кабинет фақат фаол «AVA ҳамкори»га (бу тестлар — фаол ҳамкор).
  @override
  Future<SmPartnerRegInfo> registration({String? districtId, String? businessId}) async => SmPartnerRegInfo.fromMap({
        'offerVersion': 'partner-offer-v1',
        'state': 'active',
        'partner': {'companyName': 'Ферма', 'legalStatus': 'farm', 'directions': <String>[]},
        'supermarketOpen': true,
      });

  @override
  Future<String> upsert(String sku, Map<String, dynamic> offer, {bool createOnly = false, num? stockSeen}) async {
    upserts.add((sku, offer));
    offers = [
      SmPartnerOffer.fromMap({'productId': 'ps_k_$sku', 'sku': sku, 'name': 'Картошка Қизил', 'price': offer['price'], 'smGroupId': 'potato', 'stock': 10, 'smModeration': 'pending'}),
    ];
    return 'ps_k_$sku';
  }

  @override
  Future<SmImportPreview> importPreview({required String fileName, required Uint8List bytes, required String clientRequestId}) async {
    previews.add(fileName);
    return SmImportPreview.fromMap({
      'batchId': 'smi_x',
      'counts': {'total': 2, 'ready': 1, 'errors': 1, 'create': 1, 'update': 0},
      'rows': [
        {'row': 3, 'sku': 'bad', 'action': 'error', 'errors': ['SKU_NOT_OWNED']},
      ],
    });
  }

  @override
  Future<SmImportResult> importConfirm(String batchId) async {
    confirms.add(batchId);
    return SmImportResult.fromMap({'status': 'done', 'counts': {'created': 1, 'updated': 0, 'error': 1}});
  }
}

/// Деҳқон офертаси бор ҳамкор (эски кабинет карточкани кўрсатарди).
class _FarmPartner extends _FakePartner {
  int farmCalls = 0;

  @override
  Future<({List<SmPartnerOrder> orders, int pending})> myOrders() async => (orders: const <SmPartnerOrder>[], pending: 0);

  @override
  Future<SmFarmerOfferInfo> farmerOffer() async {
    farmCalls++;
    return SmFarmerOfferInfo.fromMap({
      'offerVersion': 'rice-offer-v1',
      'text': {'uz_Cyrl': ['Оферта матни']},
      'contract': null,
    });
  }
}

/// Кабинет `_load` сонини санайди (myOffers ҳар юклашда бир марта).
class _CountingPartner extends _FakePartner {
  _CountingPartner(this.onLoad);
  final void Function() onLoad;

  @override
  Future<List<SmPartnerOffer>> myOffers() async {
    onLoad();
    return offers;
  }

  @override
  Future<({List<SmPartnerOrder> orders, int pending})> myOrders() async => (orders: const <SmPartnerOrder>[], pending: 0);
}

void main() {
  test('намуна: харидорга кўринади (visible), лекин сотилмайди (available false), ёрлиқ «Намуна»', () {
    final o = SmOffer.fromMap('pp_1', {'smGroupId': 'potato', 'smStatus': 'active', 'price': 5000, 'stock': 10, 'smSample': true}, group: _tx.group('potato'));
    expect([o.sample, o.visible, o.available], [true, true, false]);
    expect(smUnavailableKey(o), 'sm_sample_badge');
    final p = SmOffer.fromMap('ps_1', {'smGroupId': 'potato', 'smStatus': 'active', 'price': 5000, 'stock': 10}, group: _tx.group('potato'));
    expect([p.sample, p.available, smUnavailableKey(p)], [false, true, 'sm_out_of_stock']);
  });

  test('ҳамкор шакли: тўғри → сервер offer; хатолар калит билан', () {
    final ok = smPartnerOfferFromForm(
      sku: 'kart-1', groupId: 'potato', varietyId: 'red', varietyNames: _n('Қизил'), qualityNames: const {},
      packLabel: '', price: '6 000', stock: '12,5', status: 'active', imageUrls: const ['https://x/p.jpg'],
    );
    expect(ok.problems, isEmpty);
    expect(ok.offer, {
      'smGroupId': 'potato', 'smVariety': {'id': 'red', 'names': _n('Қизил')}, 'price': 6000, 'stock': 12.5, 'smStatus': 'active',
      // Эга 2026-11-29: тавсиф ва суратлар ҳар доим юборилади (ҳамкор ўчирса — серверда ҳам ўчсин).
      'description': '', 'imageUrls': <String>['https://x/p.jpg'],
    });
    final bad = smPartnerOfferFromForm(
      sku: 'a b', groupId: '', varietyId: 'Red!', varietyNames: const {'uz_Cyrl': 'x'}, qualityNames: const {'ru': 'x'},
      packLabel: '', price: '0', stock: '-1', status: 'zzz',
    );
    expect(bad.problems.toSet(), {'smp_err_sku', 'smp_err_group', 'smp_err_variety_id', 'smp_err_variety_name', 'smp_err_quality', 'smp_err_price', 'smp_err_stock', 'smp_err_photo_required'});
  });

  test('шакл ихчам (эга 2026-12-03): йўналиш фильтри, «1 қадоқ» нархи, яшириш — мазмун ўзгармайди', () {
    final tx = SmTaxonomy.fromMap({
      'departments': [
        {'id': 'food', 'order': 1, 'names': _n('Озиқ'), 'categoryIds': ['vegetables']},
        {'id': 'home', 'order': 2, 'names': _n('Уй'), 'categoryIds': ['hygiene']},
      ],
      'categories': [
        {'id': 'vegetables', 'order': 1, 'names': _n('Сабзавот'), 'groups': []},
        {'id': 'hygiene', 'order': 2, 'names': _n('Гигиена'), 'groups': []},
        {'id': 'other', 'order': 3, 'names': _n('Бошқа'), 'groups': []},
      ],
    });
    expect(tx.partnerCategoryAllowed('vegetables', ['food']), isTrue);
    expect(tx.partnerCategoryAllowed('hygiene', ['food']), isFalse);
    expect(tx.partnerCategoryAllowed('other', ['food']), isTrue, reason: 'йўналишсиз категория — чекланмайди (сервер каби)');
    expect(tx.partnerCategoryAllowed('hygiene', null), isTrue);
    ({Map<String, dynamic> offer, List<String> problems}) f(String packQty, [String kind = 'bag']) => smPartnerOfferFromForm(
        sku: 'm1', groupId: 'rice', varietyId: 'lazer', varietyNames: _n('Лазер'), qualityNames: const {}, packLabel: '5 кг',
        price: '95000', stock: '40', status: 'active', imageUrls: const ['https://x/p.jpg'], packQty: packQty, packUnit: 'kg',
        packKind: kind);
    final ok = f('5').offer;
    expect([ok['unit'], ok['packQty'], ok['packUnit'], ok['packKind'], ok['qtyStep'], ok['weighed']], ['pack', 5, 'kg', 'bag', 1, false]);
    expect(f('0').problems, ['smp_err_pack_qty']);
    expect(f('').problems, ['smp_err_pack_qty']);
    expect(f('5', '').problems, ['smp_err_pack_kind'], reason: '«қадоқ» эмас — қоп/пачка/… танланади (эга 2026-12-03)');
    expect(SmOffer.fromMap('x', {...ok, 'smStatus': 'active'}).packKind, 'bag');
    const o = SmPartnerOffer(productId: 'p', sku: 'm1', name: 'Гуруч Лазер', price: 95000, groupId: 'rice', stock: 3, unit: 'kg',
        varietyId: 'lazer', varietyNames: {'uz_Cyrl': 'Лазер'}, attrs: {'grain': 'long'});
    final h = smPartnerOfferWithStatus(o, 'hidden');
    expect([h['smStatus'], h['name'], h['price'], h['stock'], h['unit']], ['hidden', 'Гуруч Лазер', 95000, 3, 'kg']);
    expect(h.containsKey('smAttrs'), isFalse, reason: 'сервер жорийсини сақлайди');
  });

  testWidgets('экран: маҳсулот қўшиш → upsert, рўйхатда «Текширувда»; Excel: preview → confirm', (t) async {
    await t.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final d = JsonL10nDelegate();
    final svc = _FakePartner();
    await t.pumpWidget(l10nApp(
      delegate: d,
      home: SmPartnerScreen(
        service: svc,
        loadTaxonomy: () async => _tx,
        pickFile: () async => (name: 'p.xlsx', bytes: Uint8List.fromList([1, 2, 3])),
        addPhotos: () async => ['https://x/p.jpg'],
        loadCatalog: (_) async => const [],
      ),
    ));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_empty')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('smp_add')));
    await t.pumpAndSettle();
    // Эга 2026-12-08: «Бу нима?» қидируви; рўйхат/«Бошқа нав» — «Рўйхатдан танлаш» орқали.
    await t.tap(find.byKey(const ValueKey('smp_what_manual')));
    await t.pumpAndSettle();
    // Битта категория — ўзи танланади (эга 2026-12-03: фақат ҳамкор йўналишлари).
    await t.tap(find.byKey(const ValueKey('smp_f_group_vegetables')));
    await t.pumpAndSettle();
    await t.tap(find.text('Картошка').last);
    await t.pumpAndSettle();
    // Эга 2026-12-02: битта «Нави» — эркин ном; id ва лотин ёзуви автомат. Эга 2026-12-13: гуруҳда тайёр нав йўқ —
    // «Бошқа нав» тугмасиз, ёзиш майдони дарров.
    expect(find.byKey(const ValueKey('smp_variety_other')), findsNothing);
    await t.enterText(find.byKey(const ValueKey('smp_f_variety_other')), 'Қизил');
    await t.enterText(find.byKey(const ValueKey('smp_f_price')), '6000');
    await t.enterText(find.byKey(const ValueKey('smp_f_stock')), '10');
    // Эга 2026-12-01: расмсиз — сақланмайди (серверга юборилмайди).
    await t.tap(find.byKey(const ValueKey('smp_f_save')));
    await t.pumpAndSettle();
    expect(svc.upserts, isEmpty);
    expect(find.textContaining(d.tr('smp_err_photo_required')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('smp_f_photos')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('smp_f_save')));
    await t.pumpAndSettle();
    final sku = svc.upserts.single.$1;
    expect(sku, startsWith('m'), reason: 'артикулни тизим яратади');
    expect(svc.upserts.single.$2['imageUrls'], ['https://x/p.jpg']);
    expect(svc.upserts.single.$2['price'], 6000);
    expect(svc.upserts.single.$2['smVariety'], {'id': 'qizil', 'names': {'uz_Cyrl': 'Қизил', 'uz_Latn': 'Qizil', 'ru': 'Қизил'}});
    expect(find.byKey(ValueKey('smp_offer_$sku')), findsOneWidget);
    expect(find.byKey(ValueKey('smp_offer_state_${sku}_review')), findsOneWidget, reason: '«Текширувда» белгиси');
    // Эга 2026-12-07: Excel — кабинет пастидаги ихчам қатор → алоҳида 3 қадамли экран.
    expect(find.byKey(const ValueKey('smp_pick')), findsNothing);
    await t.tap(find.byKey(const ValueKey('smp_bulk_row')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('smp_pick')));
    await t.pumpAndSettle();
    expect(svc.previews, ['p.xlsx']);
    // CLAUDE.md 25: ички код эмас — фойдаланувчи матни.
    expect(find.textContaining(d.tr('smimp_err_sku_not_owned')), findsOneWidget);
    expect(find.textContaining('SKU_NOT_OWNED'), findsNothing);
    await t.tap(find.byKey(const ValueKey('smp_confirm')));
    await t.pumpAndSettle();
    expect(svc.confirms, ['smi_x']);
    expect(find.byKey(const ValueKey('smp_result')), findsOneWidget);
  });

  testWidgets('эга 2026-12-07: кабинетда «Гуруч — деҳқондан: оммавий оферта» карточкаси йўқ, оферта юкланмайди', (t) async {
    await t.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final d = JsonL10nDelegate();
    final svc = _FarmPartner();
    await t.pumpWidget(l10nApp(delegate: d, home: SmPartnerScreen(service: svc, loadTaxonomy: () async => _tx)));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_orders_row')), findsOneWidget, reason: 'кабинет юкланди');
    expect(find.byKey(const ValueKey('smp_farm_card')), findsNothing);
    expect(find.text(d.tr('smp_farm_title')), findsNothing);
    expect(svc.farmCalls, 0, reason: 'partnerGetSmFarmerOffer кабинетда чақирилмайди');
    expect(find.byKey(const ValueKey('smp_bulk_row')), findsOneWidget, reason: 'Excel қатори ўз жойида (эга 2026-12-07: пастда)');
  });

  testWidgets('Excel: 7 МБ дан катта файл серверга юборилмайди (эга 2026-11-28), 7 МБ аниқ — юборилади', (t) async {
    await t.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final d = JsonL10nDelegate();
    final svc = _FakePartner();
    var size = kSmImportMaxBytes + 1;
    await t.pumpWidget(l10nApp(
      delegate: d,
      home: SmPartnerScreen(
        service: svc,
        loadTaxonomy: () async => _tx,
        pickFile: () async => (name: 'big.xlsx', bytes: Uint8List(size)),
      ),
    ));
    await t.pumpAndSettle();
    expect(kSmImportMaxBytes, 7 * 1024 * 1024);
    await t.tap(find.byKey(const ValueKey('smp_bulk_row')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('smp_pick')));
    await t.pumpAndSettle();
    expect(svc.previews, isEmpty);
    expect(find.text(d.tr('wsimp_err_file_too_large')), findsOneWidget);
    size = kSmImportMaxBytes;
    await t.tap(find.byKey(const ValueKey('smp_pick')));
    await t.pumpAndSettle();
    expect(svc.previews, ['big.xlsx']);
  });

  // ── Кабинет қайта дизайни (эга 2026-12-07 «маъқул») ──
  SmPartnerOffer po(String sku, {String mod = 'approved', String ps = 'active', String st = 'active', num? stock = 10, String unit = 'kg', String kind = ''}) =>
      SmPartnerOffer.fromMap({
        'productId': 'ps_k_$sku', 'sku': sku, 'name': 'Маҳсулот $sku', 'price': 18000, 'smGroupId': 'potato', 'stock': stock,
        'smModeration': mod, 'smPartnerStatus': ps, 'smStatus': st, 'unit': unit, if (kind.isNotEmpty) 'packKind': kind,
      });

  test('ҳолат белгиси: сотувда / текширувда / тугаган / яширин / рад — тартиб ва чегаралар', () {
    expect(smpOfferState(po('a')), SmpOfferState.onSale);
    expect(smpOfferState(po('b', stock: 0)), SmpOfferState.out, reason: 'чегара: 0 — тугаган');
    expect(smpOfferState(po('b2', stock: 0.5)), SmpOfferState.onSale, reason: 'чегара: 0,5 кг қолди — сотувда');
    expect(smpOfferState(po('c', stock: null)), SmpOfferState.out, reason: 'миқдорсиз — сервер 0 деб ҳисоблайди');
    expect(smpOfferState(po('d', st: 'out_of_stock')), SmpOfferState.out, reason: 'сервер автоматик «тугади»');
    expect(smpOfferState(po('e', mod: 'pending', st: 'hidden')), SmpOfferState.review);
    expect(smpOfferState(po('f', mod: 'pending', ps: 'hidden', st: 'hidden')), SmpOfferState.hidden, reason: 'ҳамкор яширгани устун');
    expect(smpOfferState(po('g', mod: 'rejected', ps: 'hidden')), SmpOfferState.rejected, reason: 'рад — энг муҳими');
    expect(smpOfferState(po('h', st: 'hidden')), SmpOfferState.hidden);
    expect(SmPartnerOffer.fromMap(const {'sku': 'x'}).status, '', reason: 'эски жавоб — smStatus йўқ');
  });

  testWidgets('кабинет: ҳолатлар қатори санайди, босилса фильтр; «Барчаси»; расм + белги; Excel фақат пастдаги қатор', (t) async {
    await t.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final d = JsonL10nDelegate();
    final svc = _FakePartner()
      ..offers = [
        po('s1'), po('s2', unit: 'pack', kind: 'bag'), po('r1', mod: 'pending', st: 'hidden'), po('o1', stock: 0), po('h1', ps: 'hidden', st: 'hidden'),
      ];
    await t.pumpWidget(l10nApp(delegate: d, home: SmPartnerScreen(service: svc, loadTaxonomy: () async => _tx)));
    await t.pumpAndSettle();
    Text txt(String k) => t.widget<Text>(find.byKey(ValueKey(k)));
    expect([txt('smp_stat_on_sale_n').data, txt('smp_stat_review_n').data, txt('smp_stat_out_n').data], ['2', '1', '1']);
    expect(txt('smp_products_title').data, d.tr('smp_products_title').replaceAll('{n}', '5'));
    expect(find.byKey(const ValueKey('smp_offer_state_s1_onSale')), findsOneWidget);
    expect(find.byKey(const ValueKey('smp_offer_state_h1_hidden')), findsOneWidget);
    expect(find.byKey(const ValueKey('smp_offer_img_s1')), findsOneWidget, reason: 'расм ўрни (расмсиз — белги)');
    expect(find.textContaining('/${d.tr('sm_pack_kind_bag')}'), findsOneWidget, reason: '«сўм/қоп»');
    expect(find.textContaining(d.tr('smp_left').replaceAll('{n}', '10')), findsWidgets);
    // Excel тугмалари кабинетда йўқ — фақат ихчам қатор.
    for (final k in ['smp_template', 'smp_pick', 'smp_bulk_images']) {
      expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
    }
    expect(find.byKey(const ValueKey('smp_bulk_row')), findsOneWidget);
    expect(find.byKey(const ValueKey('smp_add')), findsOneWidget);
    // Фильтр: «Тугаган» плиткаси → фақат o1; қайта босилса — барчаси.
    await t.tap(find.byKey(const ValueKey('smp_stat_out')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_offer_o1')), findsOneWidget);
    expect(find.byKey(const ValueKey('smp_offer_s1')), findsNothing);
    await t.tap(find.byKey(const ValueKey('smp_stat_out')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_offer_s1')), findsOneWidget);
    // Эга 2026-12-08: фақат 3 ҳолат (+ яширин) — «Рад этилди» фильтри йўқ (рад — «Текширилмоқда» ичида).
    await t.tap(find.byKey(const ValueKey('smp_filter')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_filter_rejected')), findsNothing);
    await t.tap(find.byKey(const ValueKey('smp_filter_review')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_offer_r1')), findsOneWidget);
    expect(find.byKey(const ValueKey('smp_offer_s1')), findsNothing);
    await t.tap(find.byKey(const ValueKey('smp_filter')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('smp_filter_all')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_offer_h1')), findsOneWidget);
    expect(find.byKey(const ValueKey('smp_offer_s1')), findsOneWidget);
  });

  testWidgets('Excel экрани: 3 қадам; тасдиқ — «N тасини юклаш», натижадан кейин кабинет янгиланади', (t) async {
    await t.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final d = JsonL10nDelegate();
    var loads = 0;
    final svc = _CountingPartner(() => loads++);
    await t.pumpWidget(l10nApp(
      delegate: d,
      home: SmPartnerScreen(service: svc, loadTaxonomy: () async => _tx, pickFile: () async => (name: 'p.xlsx', bytes: Uint8List.fromList([1]))),
    ));
    await t.pumpAndSettle();
    expect(loads, 1);
    await t.tap(find.byKey(const ValueKey('smp_bulk_row')));
    await t.pumpAndSettle();
    for (final n in [1, 2, 3]) {
      expect(find.byKey(ValueKey('smp_step_$n')), findsOneWidget);
      expect(find.byKey(ValueKey('smp_step_${n}_todo')), findsOneWidget);
    }
    await t.tap(find.byKey(const ValueKey('smp_pick')));
    await t.pumpAndSettle();
    expect(find.text(d.tr('smp_import_confirm_n').replaceAll('{n}', '1')), findsOneWidget, reason: 'create 1 + update 0');
    await t.tap(find.byKey(const ValueKey('smp_confirm')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_result')), findsOneWidget);
    expect(loads, 2, reason: 'импортдан кейин кабинет рўйхати янгиланди');
    expect(find.byKey(const ValueKey('smp_step_2_todo')), findsOneWidget, reason: '1 та хато — қадам тугамаган');
  });

  test('smp_* ва sm_sample_badge калитлари 3 тилда; uz_Latn янги алифбода', () {
    Map<String, dynamic> j(String l) => jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;
    final c = j('uz_Cyrl').keys.where((k) => k.startsWith('smp_') || k == 'sm_sample_badge').toSet();
    expect(c.length, greaterThanOrEqualTo(40));
    expect(j('uz_Latn').keys.where((k) => k.startsWith('smp_') || k == 'sm_sample_badge').toSet(), c);
    expect(j('ru').keys.where((k) => k.startsWith('smp_') || k == 'sm_sample_badge').toSet(), c);
    final latn = j('uz_Latn');
    for (final k in c) {
      expect(RegExp(r"o'|g'|sh|ch", caseSensitive: false).hasMatch('${latn[k]}'), isFalse, reason: k);
    }
  });

  testWidgets('шакл (эга 2026-12-01): аввал категория — гуруҳлар фақат шу категориядан; гуруҳ танланса категория ўзи', (t) async {
    await t.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final tx = SmTaxonomy.fromMap({
      'categories': [
        {'id': 'vegetables', 'order': 1, 'icon': 'vegetables', 'names': _n('Сабзавот'), 'groups': [
          {'id': 'potato', 'order': 1, 'names': _n('Картошка'), 'unit': 'kg', 'step': 1, 'weighed': true, 'synonyms': []},
        ]},
        {'id': 'personal_hygiene', 'order': 2, 'icon': 'hygiene', 'mixed': true, 'names': _n('Шахсий гигиена'), 'groups': [
          {'id': 'soap', 'order': 1, 'names': _n('Совунлар'), 'unit': 'piece', 'step': 1, 'weighed': false, 'synonyms': []},
          {'id': 'toothpaste', 'order': 2, 'names': _n('Тиш пасталари'), 'unit': 'piece', 'step': 1, 'weighed': false, 'synonyms': []},
        ]},
      ],
    });
    await t.pumpWidget(l10nApp(
      delegate: JsonL10nDelegate(),
      home: Scaffold(body: SmPartnerOfferDialog(service: _FakePartner(), taxonomy: tx)),
    ));
    await t.pumpAndSettle();
    // Эга 2026-12-08: категория/гуруҳ рўйхати — «Рўйхатдан танлаш» ичида.
    await t.tap(find.byKey(const ValueKey('smp_what_manual')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('smp_f_category')));
    await t.pumpAndSettle();
    await t.tap(find.text('Шахсий гигиена').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('smp_f_group_personal_hygiene')));
    await t.pumpAndSettle();
    expect(find.text('Тиш пасталари'), findsWidgets);
    expect(find.text('Картошка'), findsNothing, reason: 'бошқа категория гуруҳи кўринмайди');
    await t.tap(find.text('Тиш пасталари').last);
    await t.pumpAndSettle();
    expect(t.widget<DropdownButtonFormField<String>>(find.byKey(const ValueKey('smp_f_group_personal_hygiene'))).initialValue, 'toothpaste');
  });

  testWidgets('шакл (эга 2026-12-01, 4-қадам): гуруҳ хусусиятлари майдонлари; мажбурийси бўш — юборилмайди; тўлдирилгач smAttrs', (t) async {
    await t.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final tx = SmTaxonomy.fromMap({
      'categories': [
        {'id': 'meat_fish', 'order': 1, 'icon': 'meat', 'names': _n('Гўшт'), 'groups': [
          {'id': 'beef', 'order': 1, 'names': _n('Мол гўшти'), 'unit': 'kg', 'step': 0.5, 'weighed': true, 'synonyms': [], 'attrs': [
            {'key': 'cut', 'names': _n('Қисми'), 'type': 'select', 'required': true, 'options': [
              {'id': 'leg', 'names': _n('Сон')}, {'id': 'ribs', 'names': _n('Қовурға')},
            ]},
            {'key': 'origin', 'names': _n('Келиб чиқиши'), 'type': 'text'},
          ]},
        ]},
      ],
    });
    final svc = _FakePartner();
    await t.pumpWidget(l10nApp(
      delegate: JsonL10nDelegate(),
      home: Scaffold(body: SmPartnerOfferDialog(service: svc, taxonomy: tx, addPhotos: () async => ['https://x/p.jpg'])),
    ));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_attr_cut')), findsNothing, reason: 'гуруҳ танланмаган');
    await t.tap(find.byKey(const ValueKey('smp_what_manual')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('smp_f_group_meat_fish')));
    await t.pumpAndSettle();
    await t.tap(find.text('Мол гўшти').last);
    await t.pumpAndSettle();
    // Эга 2026-12-08: гуруҳ хусусиятлари — «Қўшимча (ихтиёрий)» ичида (ёпиқ).
    expect(find.byKey(const ValueKey('smp_attr_cut')), findsNothing);
    await t.ensureVisible(find.byKey(const ValueKey('smp_more')));
    await t.tap(find.byKey(const ValueKey('smp_more')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_attr_cut')), findsOneWidget);
    expect(find.byKey(const ValueKey('smp_attr_origin')), findsOneWidget);
    // Эга 2026-12-13: тайёр нав йўқ — ёзиш майдони дарров.
    await t.enterText(find.byKey(const ValueKey('smp_f_variety_other')), 'Лаҳм');
    await t.enterText(find.byKey(const ValueKey('smp_f_price')), '90000');
    await t.enterText(find.byKey(const ValueKey('smp_f_stock')), '5');
    await t.ensureVisible(find.byKey(const ValueKey('smp_f_photos')));
    await t.tap(find.byKey(const ValueKey('smp_f_photos')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('smp_attr_origin')), 'Гурлан');
    await t.ensureVisible(find.byKey(const ValueKey('smp_f_save')));
    await t.tap(find.byKey(const ValueKey('smp_f_save')));
    await t.pumpAndSettle();
    expect(svc.upserts, isEmpty, reason: 'мажбурий «Қисми» бўш');
    await t.ensureVisible(find.byKey(const ValueKey('smp_attr_cut')));
    await t.tap(find.byKey(const ValueKey('smp_attr_cut')));
    await t.pumpAndSettle();
    await t.tap(find.text('Қовурға').last);
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const ValueKey('smp_f_save')));
    await t.tap(find.byKey(const ValueKey('smp_f_save')));
    await t.pumpAndSettle();
    expect(svc.upserts.single.$2['smAttrs'], {'cut': 'ribs', 'origin': 'Гурлан'});
  });
}