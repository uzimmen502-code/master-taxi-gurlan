import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/admin_web/screens/supermarket_admin_screen.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_supermarket_service.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/tv_market/services/shop_photo_pipeline.dart' show buildSinglePhotoJpeg;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../supermarket/sm_fixture.dart';

Map<String, String> _n3(String s) => {'uz_Cyrl': s, 'uz_Latn': '$s-lat', 'ru': '$s-ru'};

Map<String, dynamic> _txRaw() => {
      'version': 3,
      'categories': [
        {
          'id': 'vegetables',
          'order': 1,
          'icon': 'vegetables',
          'names': _n3('Сабзавотлар'),
          'groups': [
            {'id': 'onion', 'order': 1, 'names': _n3('Пиёз'), 'unit': 'kg', 'step': 0.5, 'weighed': true, 'synonyms': []},
          ],
        },
      ],
    };

class _FakeAdmin extends AdminSupermarketService {
  final saved = <({String id, SmOfferDraft draft, int? purchase, String? supplier})>[];
  ({SmSettings s, int v, String reason})? savedSettings;
  ({List<dynamic> cats, int v})? savedTx;
  final settled = <(String, List<({String productId, num actualQty})>)>[];
  final removed = <(String, String, String)>[];

  final moderated = <(String, bool, String)>[];
  final autoSet = <bool>[];
  final sampled = <(List<String>, bool)>[];
  final uploads = <(String, int)>[];
  @override
  Future<String?> pickAndUploadOfferImage(String productId, int index) async {
    uploads.add((productId, index));
    return 'https://x/up_$index.jpg';
  }
  @override
  Future<List<SmPartnerQueueItem>> partnerModerationQueue({int limit = 200}) async => [
        SmPartnerQueueItem.fromMap('ps_k_a', {'name': 'Картошка Қизил', 'price': 6000, 'smGroupId': 'potato', 'smPartnerKey': 'k', 'stock': 5}),
      ];
  @override
  Future<void> moderateOffer(String productId, {required bool approve, String reason = ''}) async => moderated.add((productId, approve, reason));
  @override
  Future<bool> partnerAutoApprove() async => false;
  @override
  Future<void> setPartnerAutoApprove(bool enabled) async => autoSet.add(enabled);
  @override
  Future<List<String>> sampleCandidates() async => ['pp_1', 'pp_2'];
  @override
  Future<int> setSample(List<String> productIds, {required bool sample}) async {
    sampled.add((productIds, sample));
    return productIds.length;
  }
  final groupUploads = <String>[];
  @override
  Future<int?> pickAndUploadGroupImage(String groupId) async {
    groupUploads.add(groupId);
    return 1766400000000;
  }
  @override
  String get storageBucket => 'demo.appspot.com';
  @override
  Future<Map<String, dynamic>?> loadTaxonomyRaw() async => _txRaw();
  @override
  Future<void> saveTaxonomy(List<dynamic> categories, int expectedVersion) async =>
      savedTx = (cats: categories, v: expectedVersion);
  @override
  Future<List<SmOffer>> loadOffers(SmTaxonomy tx) async => [offer('o1', price: 5000)];
  @override
  String newProductId() => 'newProd123';
  @override
  Future<Map<String, dynamic>?> loadCost(String productId) async => {'purchasePrice': 4000, 'supplier': 'Деҳқон'};
  @override
  Future<void> saveOffer({
    required String productId,
    required SmOfferDraft draft,
    int? purchasePrice,
    String? supplier,
  }) async =>
      saved.add((id: productId, draft: draft, purchase: purchasePrice, supplier: supplier));
  @override
  Future<SmSettings> loadSettings() async => const SmSettings(
        stage: 'internal',
        testerIds: ['998901234567'],
        districtIds: ['gurlan'],
        slots: [SmSlotDraft(id: 's1000_1200', startMin: 600, endMin: 720)],
        cutoffMin: 60,
        weighHoldBps: 1000,
        version: 4,
      );
  @override
  Future<List<SmDistrictOption>> loadDistrictOptions() async => const [
        SmDistrictOption(id: 'gurlan', label: 'Гурлан тумани (Хоразм)', search: 'gurlan гурлан гурлен'),
        SmDistrictOption(id: 'urganch', label: 'Урганч тумани (Хоразм)', search: 'urganch урганч ургенч'),
        SmDistrictOption(id: 'yangiariq', label: 'Янгиариқ тумани (Хоразм)', search: 'yangiariq янгиариқ'),
      ];
  @override
  Future<void> saveSettings(SmSettings s, {required int expectedVersion, required String reason}) async =>
      savedSettings = (s: s, v: expectedVersion, reason: reason);
  @override
  Future<void> settleWeights(String orderId, List<({String productId, num actualQty})> lines) async =>
      settled.add((orderId, lines));
  @override
  Future<void> removeLine(String orderId, String productId, String reason) async =>
      removed.add((orderId, productId, reason));
}

Finder _k(String k) => find.byKey(ValueKey(k));

Future<void> _big(WidgetTester t) async {
  await t.binding.setSurfaceSize(const Size(1200, 2600));
  addTearDown(() => t.binding.setSurfaceSize(null));
}

SmOfferDraft _d({
  int price = 5000,
  num step = 0.5,
  String group = 'onion',
  num? stock = 10,
  String unit = 'kg',
  String variety = 'red',
  Map<String, String>? vNames,
  Map<String, String> quality = const {},
  List<String> images = const ['https://x/a.jpg'],
}) =>
    SmOfferDraft(
      groupId: group,
      varietyId: variety,
      varietyNames: vNames ?? _n3('Қизил'),
      qualityNames: quality,
      packLabel: '',
      unit: unit,
      qtyStep: step,
      weighed: true,
      stock: stock,
      status: 'active',
      price: price,
      imageUrls: images,
    );

void main() {
  group('соф функциялар', () {
    test('вақт қаторлари: тартиб, такрор йўқ, хато қаторлар; сервер учун 3 тилда ном', () {
      final r = parseSlotLines('15:00-17:00\n10:00 - 12:00\n\n10:00-12:00\n12:00-11:00\nабв\n9:60-10:00');
      expect(r.slots.map((s) => s.id), ['s1000_1200', 's1500_1700']);
      expect(r.slots.first.startMin, 600);
      expect(r.errors, ['12:00-11:00', 'абв', '9:60-10:00']);
      expect(slotLines(r.slots), '10:00-12:00\n15:00-17:00');
      expect(r.slots.first.toMap(), {
        'id': 's1000_1200',
        'names': {'uz_Cyrl': '10:00–12:00', 'uz_Latn': '10:00–12:00', 'ru': '10:00–12:00'},
        'startMin': 600,
        'endMin': 720,
      });
    });

    test('settings: фақат сервер калитлари; версия; текширув (0..720, 0..50, туман ID)', () {
      final s = SmSettings.fromMap({
        'stage': 'pilot',
        'testerIds': ['998901234567'],
        'districtIds': ['gurlan'],
        'slots': [
          {'id': 's1', 'startMin': 600, 'endMin': 720, 'names': _n3('Эрталаб')},
          {'bad': 1},
        ],
        'cutoffMin': 60,
        'weighHoldPercent': 10,
        'version': 7,
        'updatedAt': 'x',
      });
      expect(s.version, 7);
      // Эга 2026-11-28: кўриниш — модул созламаси, етказиш — имкон қадар тез: сақланадиган майдонлар фақат шулар.
      expect(s.toMap().keys.toSet(), {'weighHoldBps', 'courierPayout'});
      expect(s.weighHoldBps, 1000, reason: 'эски weighHoldPercent ×100');
      expect(SmSettings.fromMap({'weighHoldBps': 1250, 'weighHoldPercent': 10}).weighHoldBps, 1250, reason: 'янги майдон устун');
      expect(s.slots.single.names, _n3('Эрталаб'), reason: 'эски ҳужжат ўқилади');
      expect(s.problems(), isEmpty);
      expect(const SmSettings(cutoffMin: 721).problems(), isEmpty, reason: 'cutoff энди сақланмайди');
      expect(const SmSettings(weighHoldBps: 5001).problems(), isNotEmpty);
      expect(const SmSettings(weighHoldBps: 5000).problems(), isEmpty, reason: 'чегара');
      expect(const SmSettings(weighHoldBps: -1).problems(), isNotEmpty);
      expect(SmSettings.fromMap({'stage': 'x'}).stage, 'off');
      expect(SmSettings.fromMap(null).version, 0);
    });

    test('таклиф: текширув сервер кўзгуси (мусбат/манфий/чегара)', () {
      final tx = SmTaxonomy.fromMap(_txRaw());
      expect(_d().validate(tx), isEmpty);
      expect(_d(price: 1).validate(tx), isEmpty, reason: 'чегара: 1 сўм');
      expect(_d(stock: 0).validate(tx), isEmpty, reason: 'чегара: қолдиқ 0');
      expect(_d(price: 0).validate(tx), contains('Нарх бутун сон, 0 дан катта'));
      expect(_d(step: 0).validate(tx), isNotEmpty);
      expect(_d(group: 'nope').validate(tx), contains('Гуруҳ таксономияда йўқ'));
      expect(_d(stock: -1).validate(tx), isNotEmpty);
      expect(_d(stock: null).validate(tx), contains('Қолдиқни киритинг (0 — тугаган)'));
      expect(_d(unit: 'ton').validate(tx), contains('Бирлик нотўғри'));
      expect(_d(variety: 'Red').validate(tx), isNotEmpty, reason: 'ID_RE');
      expect(_d(vNames: const {'uz_Cyrl': 'Қизил'}).validate(tx), contains('Нав номи 3 тилда бўлиши шарт'));
      expect(_d(quality: const {'uz_Cyrl': '1-сорт'}).validate(tx), contains('Сифат — ё 3 тилда, ё бўш'));
    });

    test('таклиф payload — сервер OFFER_KEYS; харид нархи offer ичида эмас', () {
      final o = _d(price: 5500).toOffer();
      expect(o.keys.toSet(), {'smGroupId', 'smVariety', 'packLabel', 'unit', 'qtyStep', 'weighed', 'stock', 'smStatus', 'price', 'imageUrls'});
      expect(o['smVariety'], {'id': 'red', 'names': _n3('Қизил')});
      expect(_d(quality: _n3('1-сорт')).toOffer()['smQuality'], _n3('1-сорт'));
    });

    test('қадоқ миқдори ва бирлиги (эга 2026-11-20): бирга ёки ҳеч бири', () {
      final tx = SmTaxonomy.fromMap(_txRaw());
      SmOfferDraft p(num? q, String u) => SmOfferDraft(
            groupId: 'onion', varietyId: 'red', varietyNames: _n3('Қизил'), qualityNames: const {}, packLabel: '0,9 л',
            unit: 'pack', qtyStep: 1, weighed: false, stock: 5, status: 'active', price: 12000, packQty: q, packUnit: u, imageUrls: const ['https://x/a.jpg']);
      expect(p(0.9, 'l').validate(tx), isEmpty);
      expect(p(0.9, 'l').toOffer()['packQty'], 0.9);
      expect(p(0.9, 'l').toOffer()['packUnit'], 'l');
      expect(p(null, '').toOffer().containsKey('packQty'), isFalse);
      expect(p(0, 'l').validate(tx), contains('Қадоқ миқдори 0 дан катта бўлсин'));
      expect(p(1, '').validate(tx), contains('Қадоқ бирлиги: кг, л ёки дона'));
      expect(p(null, 'kg').validate(tx), isNotEmpty);
    });

    test('расм мажбурий (эга 2026-12-01): расмсиз — хато; расмлар offer.imageUrls га', () {
      final tx = SmTaxonomy.fromMap(_txRaw());
      expect(_d(images: const []).validate(tx), contains('Камида 1 та расм юкланг'));
      expect(_d(images: const ['  ']).validate(tx), contains('Камида 1 та расм юкланг'));
      expect(_d().validate(tx), isNot(contains('Камида 1 та расм юкланг')));
      expect(_d().toOffer()['imageUrls'], ['https://x/a.jpg']);
    });

    test('сервер хатоси → Кирилл матн', () {
      expect(
        smAdminErrorText('x', 'invalid-argument', {
          'code': 'OFFER_INVALID',
          'messages': {'uz_Cyrl': 'Таклиф маълумоти нотўғри.'},
          'errors': ['PRICE_INVALID offer.price'],
        }),
        'Таклиф маълумоти нотўғри. (OFFER_INVALID): PRICE_INVALID offer.price',
      );
      expect(smAdminErrorText('fn', 'internal', null), 'Сервер рад этди (fn): internal');
    });

    test('таксономия JSON текшируви (сервер кўзгуси)', () {
      expect(smTaxonomyJsonProblem(jsonEncode({'categories': _txRaw()['categories']})), isNull);
      expect(smTaxonomyJsonProblem(jsonEncode(_txRaw())), contains('фақат `categories`'), reason: 'version калити');
      expect(smTaxonomyJsonProblem('{'), 'JSON нотўғри');
      expect(smTaxonomyJsonProblem('[]'), isNotNull);
      expect(smTaxonomyJsonProblem('{"categories":[]}'), isNotNull);
      Map<String, dynamic> base() => jsonDecode(jsonEncode({'categories': _txRaw()['categories']})) as Map<String, dynamic>;
      final badUnit = base();
      ((badUnit['categories'] as List).first['groups'] as List).first['unit'] = 'ton';
      expect(smTaxonomyJsonProblem(jsonEncode(badUnit)), contains('бирлик'));
      final dup = base();
      final groups = (dup['categories'] as List).first['groups'] as List;
      groups.add(jsonDecode(jsonEncode(groups.first)));
      expect(smTaxonomyJsonProblem(jsonEncode(dup)), contains('такрорланган'));
      final oneLang = base();
      (oneLang['categories'] as List).first['names'] = {'uz_Cyrl': 'X'};
      expect(smTaxonomyJsonProblem(jsonEncode(oneLang)), contains('3 тилда'));
      final noSyn = base();
      ((noSyn['categories'] as List).first['groups'] as List).first.remove('synonyms');
      expect(smTaxonomyJsonProblem(jsonEncode(noSyn)), contains('synonyms'));
    });

    test('ҳақиқий миқдор ва буюртма қаторлари (сервер шакли)', () {
      expect(smParseActualQty({'a': '1,25', 'b': '2'})!.map((e) => e.actualQty), [1.25, 2]);
      expect(smParseActualQty({'a': '0'}), isNull);
      expect(smParseActualQty({'a': 'x'}), isNull);
      final lines = smOrderLines({
        'items': [
          {'productId': 'a', 'name': 'Пиёз', 'qty': 1.5, 'unit': 'кг', 'smUnit': 'kg', 'weighed': true},
          {'productId': 'b', 'name': 'Сут', 'qty': 2, 'unit': 'пачка', 'smUnit': 'pack'},
          {'productId': 'c', 'name': 'Олма', 'qty': 1, 'smUnit': 'kg', 'weighed': true, 'actualQty': 0.95},
          {'productId': 'd', 'name': 'Нок', 'qty': 1, 'smUnit': 'kg', 'weighed': true, 'removed': {'reason': 'йўқ'}},
        ],
      });
      expect(lines.map((l) => '${l.productId}:${l.unit}:${l.weighed}:${l.removed}'),
          ['a:kg:true:false', 'b:pack:false:false', 'c:kg:true:false', 'd:kg:true:true']);
      expect(smLinesToWeigh(lines).map((l) => l.productId), ['a'], reason: 'тортилган ва олинган қаторлар йўқ');
      expect(smOrderLines({}), isEmpty);
    });

    test('нарх ўзгариши матни', () {
      final o = SmOffer(id: 'x', name: 'x', groupId: 'g', price: 1, priceUpdatedAt: DateTime(2026, 11, 20, 9, 5), priceUpdatedBy: 'abcdefghijk');
      expect(smPriceChangeText(o), 'нарх ўзгарди: 20.11.2026 09:05, abcdefgh…');
      expect(smPriceChangeText(const SmOffer(id: 'x', name: 'x', groupId: 'g', price: 1)), '');
    });
  });

  group('формалар', () {
    testWidgets('таклиф таҳрири: нарх + харид нархи серверга; хато — Кирилл матн', (t) async {
      await _big(t);
      final s = _FakeAdmin();
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SmOffersAdminTab(service: s))));
      await t.pumpAndSettle();
      await t.tap(_k('sm_admin_offer_o1'));
      await t.pumpAndSettle();
      expect(find.text('4000'), findsOneWidget, reason: 'private/cost юкланди');
      await t.enterText(_k('sm_admin_price'), '0');
      await t.tap(_k('sm_admin_save_offer'));
      await t.pumpAndSettle();
      expect(find.text('Нарх бутун сон, 0 дан катта'), findsOneWidget);
      expect(s.saved, isEmpty);
      await t.enterText(_k('sm_admin_price'), '5500');
      await t.enterText(_k('sm_admin_purchase'), '4200');
      // Эга 2026-12-01: расмсиз таклиф (o1) — расм мажбурий.
      await t.tap(_k('sm_admin_save_offer'));
      await t.pumpAndSettle();
      expect(find.text('Камида 1 та расм юкланг'), findsOneWidget);
      expect(s.saved, isEmpty);
      await t.tap(_k('sm_admin_photo_add'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_admin_save_offer'));
      await t.pumpAndSettle();
      expect(s.saved.single.id, 'o1');
      expect(s.saved.single.draft.price, 5500);
      expect(s.saved.single.purchase, 4200);
      expect(s.saved.single.draft.imageUrls, ['https://x/up_0.jpg']);
      expect(s.saved.single.supplier, 'Деҳқон');
    });

    testWidgets('янги таклиф: ID клиентда, 3 тилли нав шарт', (t) async {
      await _big(t);
      final s = _FakeAdmin();
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SmOffersAdminTab(service: s))));
      await t.pumpAndSettle();
      await t.tap(_k('sm_admin_new_offer'));
      await t.pumpAndSettle();
      expect(find.text('Янги таклиф'), findsWidgets);
      await t.tap(_k('sm_admin_group'));
      await t.pumpAndSettle();
      await t.tap(find.text('Пиёз').last);
      await t.pumpAndSettle();
      await t.enterText(_k('sm_admin_variety_id'), 'red');
      await t.enterText(_k('sm_admin_variety_cyr'), 'Қизил');
      await t.enterText(_k('sm_admin_price'), '6000');
      await t.enterText(_k('sm_admin_stock'), '50');
      await t.tap(_k('sm_admin_save_offer'));
      await t.pumpAndSettle();
      expect(find.text('Нав номи 3 тилда бўлиши шарт'), findsOneWidget);
      await t.enterText(_k('sm_admin_variety_lat'), 'Qizil');
      await t.enterText(_k('sm_admin_variety_ru'), 'Красный');
      await t.tap(_k('sm_admin_photo_add'));
      await t.pumpAndSettle();
      expect(s.uploads.single, ('newProd123', 0));
      await t.tap(_k('sm_admin_save_offer'));
      await t.pumpAndSettle();
      expect(s.saved.single.id, 'newProd123');
      expect(s.saved.single.draft.toOffer()['stock'], 50);
      expect(s.saved.single.draft.unit, 'kg', reason: 'гуруҳдан');
      expect(s.saved.single.purchase, isNull);
    });

    testWidgets('созламалар (эга 2026-11-28): босқич/синовчи/туман/вақт оралиғи ЙЎҚ; ушлаш + курьер тўлови, версия ва сабаб билан', (t) async {
      await _big(t);
      final s = _FakeAdmin();
      final fee = _FakeFee(11);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SmSettingsAdminTab(service: s, fee: fee.source))));
      await t.pumpAndSettle();
      for (final k in ['sm_admin_stage_public', 'sm_admin_district_search', 'sm_admin_slot_add', 'sm_admin_slot_start_0', 'sm_admin_cutoff', 'sm_admin_testers']) {
        expect(_k(k), findsNothing, reason: k);
      }
      expect(_k('sm_admin_visibility_note'), findsOneWidget);
      await t.enterText(_k('sm_admin_hold_pct'), '51');
      await t.tap(_k('sm_admin_settings_save'));
      await t.pumpAndSettle();
      expect(s.savedSettings, isNull);
      expect(find.textContaining('Сабаб ёзинг'), findsOneWidget);
      await t.enterText(_k('sm_admin_hold_pct'), '12.345');
      await t.enterText(_k('sm_admin_reason'), 'ушлаш');
      await t.tap(_k('sm_admin_settings_save'));
      await t.pumpAndSettle();
      expect(s.savedSettings, isNull, reason: '3 хона каср — рад');
      await t.enterText(_k('sm_admin_hold_pct'), '12,5');
      await t.tap(_k('sm_admin_settings_save'));
      await t.pumpAndSettle();
      final saved = s.savedSettings!;
      expect([saved.v, saved.reason, saved.s.weighHoldBps], [4, 'ушлаш', 1250]);
      expect(saved.s.toMap().keys.toSet(), {'weighHoldBps', 'courierPayout'});
    });

    testWidgets('етказиш ҳақи % (эга 2026-11-28): жонли қиймат (ягона манба settings/app), таҳрир → мавжуд сервис; нотўғри — рад', (t) async {
      await _big(t);
      final fee = _FakeFee(11);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SmSettingsAdminTab(service: _FakeAdmin(), fee: fee.source))));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(_k('sm_admin_fee_pct')).controller!.text, '11');
      expect(find.textContaining('Ҳозир: 11%'), findsOneWidget);
      expect(find.textContaining('ҳозир 11%'), findsNothing, reason: 'қотирилган матн йўқ');
      await t.enterText(_k('sm_admin_fee_pct'), '101');
      await t.tap(_k('sm_admin_fee_save'));
      await t.pumpAndSettle();
      expect(fee.saved, isEmpty);
      await t.enterText(_k('sm_admin_fee_pct'), '12,5');
      await t.tap(_k('sm_admin_fee_save'));
      await t.pumpAndSettle();
      expect(fee.saved, [12.5]);
      fee.push(12.5);
      await t.pumpAndSettle();
      expect(find.textContaining('Ҳозир: 12.5%'), findsOneWidget);
      expect(smFeePercentText(null), '—');
    });
    test('parseHhMm / HhMmInputFormatter чегаралари', () {
      expect(parseHhMm('00:00'), 0);
      expect(parseHhMm('23:59'), 1439);
      expect(parseHhMm('24:00'), isNull);
      expect(parseHhMm('12:60'), isNull);
      expect(parseHhMm('9:30'), isNull);
      final f = HhMmInputFormatter();
      TextEditingValue up(String o, String n) =>
          f.formatEditUpdate(TextEditingValue(text: o), TextEditingValue(text: n));
      expect(up('0', '09').text, '09:');
      expect(up('09:', '09').text, '09', reason: 'ўчиришда «:» қайта қўшилмайди');
      expect(up('09:3', '09:30').text, '09:30');
      expect(up('09:30', '09:301').text, '09:30');
    });

    testWidgets('таксономия: хулоса; фақат categories + expectedVersion; нотўғри JSON сақланмайди', (t) async {
      await _big(t);
      final s = _FakeAdmin();
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SmTaxonomyAdminTab(service: s))));
      await t.pumpAndSettle();
      expect(find.text('Версия 3 · 1 категория · 1 гуруҳ'), findsOneWidget);
      // Эга 2026-11-28: JSON — «Кенгайтирилган» ичида.
      expect(_k('sm_admin_tx_json'), findsNothing);
      await t.tap(_k('sm_admin_tx_advanced'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_admin_tx_save'));
      await t.pumpAndSettle();
      expect(s.savedTx!.v, 3);
      expect(s.savedTx!.cats.length, 1);
      s.savedTx = null;
      await t.enterText(_k('sm_admin_tx_json'), '{oops');
      await t.tap(_k('sm_admin_tx_save'));
      await t.pumpAndSettle();
      expect(find.text('JSON нотўғри'), findsOneWidget);
      expect(s.savedTx, isNull);
    });

    testWidgets('гуруҳ расми (эга 2026-12-22): юклаш → imageV (қисқа) → сақлаш; олиб ташлаш — майдон йўқ', (t) async {
      await _big(t);
      final s = _FakeAdmin();
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SmTaxonomyAdminTab(service: s))));
      await t.pumpAndSettle();
      await t.tap(_k('sm_admin_tx_cat_vegetables'));
      await t.pumpAndSettle();
      expect(_k('sm_admin_tx_photo_del_onion'), findsNothing, reason: 'расм йўқ');
      await t.tap(_k('sm_admin_tx_photo_onion'));
      await t.pumpAndSettle();
      expect(s.groupUploads, ['onion']);
      final ni = t.widget<Image>(_k('sm_admin_tx_img_onion')).image as NetworkImage;
      expect(ni.url,smStorageMediaUrl('demo.appspot.com', 'platform_images/sm_grp_onion_1766400000000.jpg'));
      await t.tap(_k('sm_admin_tx_photo_del_onion'));
      await t.pumpAndSettle();
      expect(_k('sm_admin_tx_img_onion'), findsNothing, reason: 'олиб ташланди');
      await t.tap(_k('sm_admin_tx_photo_onion'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_admin_tx_form_save'));
      await t.pumpAndSettle();
      final g0 = ((s.savedTx!.cats.single as Map)['groups'] as List).first as Map;
      expect([g0['imageV'], g0.containsKey('imageUrl'), g0['unit']], [1766400000000, false, 'kg']);
    });

    test('гуруҳ расми — соф (эга 2026-12-22): smTxSetGroupImage, smGroupImageUrl, SmGroup.imageV, 800 px JPEG', () {
      final cats = <Map<String, dynamic>>[
        {'id': 'c', 'groups': [{'id': 'g', 'imageUrl': 'https://old/x.jpg', 'unit': 'kg'}]},
      ];
      final set = smTxSetGroupImage(cats, 0, 0, 1766400000000);
      expect((set[0]['groups'] as List).first, {'id': 'g', 'unit': 'kg', 'imageV': 1766400000000});
      expect((smTxSetGroupImage(set, 0, 0, null)[0]['groups'] as List).first, {'id': 'g', 'unit': 'kg'});
      expect(((cats[0]['groups'] as List).first as Map)['imageUrl'], 'https://old/x.jpg', reason: 'асл ўзгармайди');
      // Эски тўлиқ imageUrl устун; imageV — ясалади; ҳеч бири / bucket йўқ — ''.
      expect(smGroupImageUrl(groupId: 'g', imageUrl: 'https://old/x.jpg', imageV: 5, bucket: 'b'), 'https://old/x.jpg');
      expect(smGroupImageUrl(groupId: 'g', imageV: 5, bucket: 'b'),
          'https://firebasestorage.googleapis.com/v0/b/b/o/platform_images%2Fsm_grp_g_5.jpg?alt=media');
      expect([smGroupImageUrl(groupId: 'g', bucket: 'b'), smGroupImageUrl(groupId: 'g', imageV: 5, bucket: '')], ['', '']);
      final g = SmGroup.fromMap({'id': 'g', 'unit': 'kg', 'imageV': 7}, 'c')!;
      expect([g.imageV, g.imageSrc('b')], [7, smStorageMediaUrl('b', 'platform_images/sm_grp_g_7.jpg')]);
      expect(SmGroup.fromMap({'id': 'g', 'unit': 'kg', 'imageV': 'x'}, 'c')!.imageV, 0);
      final big = img.encodePng(img.Image(width: 1600, height: 900));
      final out = img.decodeJpg(buildSinglePhotoJpeg(big))!;
      expect([out.width, out.height], [800, 450]);
      final small = img.decodeJpg(buildSinglePhotoJpeg(img.encodePng(img.Image(width: 300, height: 200))))!;
      expect([small.width, small.height], [300, 200], reason: 'кичик расм катталаштирилмайди');
    });

    testWidgets('«Тоифалар ва гуруҳлар» (эга 2026-11-28): гуруҳ қўшиш (3 тил, бирлик, қадам, тортилади, синоним, бирга) → тартиб → сақлаш expectedVersion билан; фаол таклифли гуруҳ ўчмайди', (t) async {
      await _big(t);
      final s = _FakeAdmin();
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SmTaxonomyAdminTab(service: s))));
      await t.pumpAndSettle();
      await t.tap(_k('sm_admin_tx_cat_vegetables'));
      await t.pumpAndSettle();
      expect(t.widget<IconButton>(_k('sm_admin_tx_del_onion')).onPressed, isNull, reason: 'o1 таклифи фаол');
      expect(t.widget<FilledButton>(_k('sm_admin_tx_form_save')).onPressed, isNull, reason: 'ўзгариш йўқ');
      await t.tap(_k('sm_admin_tx_add_vegetables'));
      await t.pumpAndSettle();
      await t.enterText(_k('sm_admin_txg_id'), 'onion');
      await t.tap(_k('sm_admin_txg_ok'));
      await t.pumpAndSettle();
      expect(find.textContaining('ID банд'), findsOneWidget);
      await t.enterText(_k('sm_admin_txg_id'), 'carrot');
      await t.enterText(_k('sm_admin_txg_name_uz_Cyrl'), 'Сабзи');
      await t.enterText(_k('sm_admin_txg_name_uz_Latn'), 'Sabzi');
      await t.enterText(_k('sm_admin_txg_name_ru'), 'Морковь');
      await t.enterText(_k('sm_admin_txg_step'), '0,5');
      await t.tap(_k('sm_admin_txg_weighed'));
      await t.enterText(_k('sm_admin_txg_synonyms'), 'морковка, sabzi');
      await t.enterText(_k('sm_admin_txg_pairs'), 'onion');
      await t.tap(_k('sm_admin_txg_ok'));
      await t.pumpAndSettle();
      expect(_k('sm_admin_tx_group_carrot'), findsOneWidget);
      await t.tap(_k('sm_admin_tx_up_carrot'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_admin_tx_form_save'));
      await t.pumpAndSettle();
      final saved = s.savedTx!;
      expect(saved.v, 3);
      final gs = ((saved.cats.single as Map)['groups'] as List).cast<Map>();
      expect(gs.map((g) => g['id']), ['carrot', 'onion']);
      expect(gs.map((g) => g['order']), [1, 2]);
      expect(gs.first, {
        'id': 'carrot', 'order': 1, 'names': {'uz_Cyrl': 'Сабзи', 'uz_Latn': 'Sabzi', 'ru': 'Морковь'},
        'unit': 'kg', 'step': 0.5, 'weighed': true, 'synonyms': ['морковка', 'sabzi'], 'pairs': ['onion'],
      });
    });

    test('«Тоифалар ва гуруҳлар» соф ёрдамчилари: суриш, ўчириш (фаол/охирги рад, pairs тозаланади), формадаги хатолар', () {
      List<Map<String, dynamic>> cats() => [
            {'id': 'veg', 'order': 1, 'icon': 'v', 'names': _n3('С'), 'groups': [
              {'id': 'a', 'order': 1, 'names': _n3('A'), 'unit': 'kg', 'step': 1, 'weighed': false, 'synonyms': [], 'pairs': ['b']},
              {'id': 'b', 'order': 2, 'names': _n3('B'), 'unit': 'kg', 'step': 1, 'weighed': false, 'synonyms': []},
            ]},
          ];
      final moved = smTxMoveGroup(cats(), 0, 1, -1);
      expect(((moved[0]['groups'] as List).first as Map)['id'], 'b');
      expect(smTxMoveGroup(cats(), 0, 0, -1)[0]['groups'], cats()[0]['groups'], reason: 'чегарада ўзгармайди');
      expect(smTxRemoveGroup(cats(), 0, 1, {'b'}).error, contains('фаол таклиф'));
      final r = smTxRemoveGroup(cats(), 0, 1, {});
      expect([r.error, (r.cats[0]['groups'] as List).length, ((r.cats[0]['groups'] as List).first as Map)['pairs']], [null, 1, <Object?>[]]);
      expect(smTxRemoveGroup(r.cats, 0, 0, {}).error, contains('камида битта'));
      final bad = smTxGroupFromForm(id: 'X!', names: const {'uz_Cyrl': 'a'}, unit: 'ton', step: '0', weighed: false, synonyms: '', pairs: 'zz', knownIds: {'a'});
      expect(bad.problems.length, greaterThanOrEqualTo(5));
      final ok = smTxGroupFromForm(id: 'milk', names: const {'uz_Cyrl': 'Сут', 'uz_Latn': 'Sut', 'ru': 'Молоко'}, unit: 'l', step: '1', weighed: false, synonyms: 'sut;молоко', pairs: '', knownIds: {'a'});
      expect([ok.problems, ok.group['synonyms'], ok.group.containsKey('pairs')], [<String>[], ['sut', 'молоко'], false]);
      expect(smTaxonomyJsonProblem(jsonEncode({'categories': smTxUpsertGroup(cats(), 0, {...ok.group})})), isNull);
    });

    testWidgets('«Ҳамкорлар» (эга 2026-11-28): навбат — тасдиқлаш/рад (сабаб шарт), автоматик тасдиқ, намуна', (t) async {
      await _big(t);
      final s = _FakeAdmin();
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SmPartnersAdminTab(service: s))));
      await t.pumpAndSettle();
      expect(find.text('Модерация навбати (1)'), findsOneWidget);
      await t.tap(_k('sm_partner_approve_ps_k_a'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_partner_reject_ps_k_a'));
      await t.pumpAndSettle();
      await t.enterText(_k('sm_partner_reject_reason'), 'x');
      await t.tap(_k('sm_partner_reject_ok'));
      await t.pumpAndSettle();
      expect(find.textContaining('Сабаб ёзинг'), findsOneWidget);
      await t.tap(_k('sm_partner_reject_ps_k_a'));
      await t.pumpAndSettle();
      await t.enterText(_k('sm_partner_reject_reason'), 'Расм йўқ');
      await t.tap(_k('sm_partner_reject_ok'));
      await t.pumpAndSettle();
      expect(s.moderated, [('ps_k_a', true, ''), ('ps_k_a', false, 'Расм йўқ')]);
      await t.tap(_k('sm_partner_auto'));
      await t.pumpAndSettle();
      expect(s.autoSet, [true]);
      expect(find.textContaining('эски «AVA» таклифлари: 2'), findsOneWidget);
      await t.tap(_k('sm_partner_mark_samples'));
      await t.pumpAndSettle();
      expect([s.sampled.single.$1, s.sampled.single.$2], [['pp_1', 'pp_2'], true]);
    });

    testWidgets('буюртмалар: тортиш (фақат тортилмаган) ва қаторни олиш; ҳолат ёпиқ — тугма йўқ', (t) async {
      await _big(t);
      final s = _FakeAdmin();
      Map<String, dynamic> order(String id, String status) => {
            'id': id,
            'type': 'platform',
            'subtype': 'supermarket',
            'status': status,
            'itemsTotal': 10000,
            'total': 12100,
            'items': [
              {'productId': 'a', 'name': 'Пиёз', 'qty': 2, 'smUnit': 'kg', 'weighed': true},
              {'productId': 'b', 'name': 'Сут', 'qty': 1, 'smUnit': 'pack'},
            ],
          };
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SmOrdersAdminTab(service: s, orders: Stream.value([order('ord1', 'accepted'), order('ord2', 'delivered')])),
        ),
      ));
      await t.pumpAndSettle();
      expect(find.textContaining('Маҳсулот: '), findsWidgets);
      expect(_k('sm_admin_settle_ord2'), findsNothing);
      expect(_k('sm_admin_remove_ord2_b'), findsNothing);
      await t.tap(_k('sm_admin_settle_ord1'));
      await t.pumpAndSettle();
      await t.enterText(_k('sm_admin_actual_a'), '1,85');
      await t.tap(_k('sm_admin_settle_confirm'));
      await t.pumpAndSettle();
      expect(s.settled.single.$1, 'ord1');
      expect(s.settled.single.$2.single.actualQty, 1.85);
      await t.tap(_k('sm_admin_remove_ord1_b'));
      await t.pumpAndSettle();
      await t.enterText(_k('sm_admin_remove_reason'), 'тугаб қолди');
      await t.tap(_k('sm_admin_remove_confirm'));
      await t.pumpAndSettle();
      expect(s.removed.single, ('ord1', 'b', 'тугаб қолди'));
    });
  });

  test('админ панелда «AVA Супермаркет» бўлими (users рухсати)', () {
    final src = File('lib/features/admin_web/screens/admin_shell.dart').readAsStringSync().replaceAll('\r\n', '\n');
    expect(src.contains("label: 'AVA Супермаркет'"), isTrue);
    expect(src.contains("if (section.label == 'AVA Супермаркет') {\n      return const SupermarketAdminScreen();"), isTrue);
  });
}

class _FakeFee {
  _FakeFee(this.initial);
  final num initial;
  final _ctrl = StreamController<num?>.broadcast();
  final saved = <double>[];
  void push(num v) => _ctrl.add(v);
  late final SmDeliveryFeeSource source = SmDeliveryFeeSource(
    watch: () async* {
      yield initial;
      yield* _ctrl.stream;
    },
    save: (p) async => saved.add(p),
  );
}