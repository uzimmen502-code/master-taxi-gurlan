// «AVA ҳамкори» (эга 2026-12-03) тестлари учун сохта сервислар (Firebase'сиз).
import 'package:ava_gurlan/features/admin_web/services/admin_supermarket_service.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_registration.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';

Map<String, String> _n(String c, String l, String r) => {'uz_Cyrl': c, 'uz_Latn': l, 'ru': r};

final kSmprTaxonomy = SmTaxonomy.fromMap({
  'version': 1,
  'categories': [
    {
      'id': 'grain', 'order': 1, 'icon': 'grain', 'names': _n('Ун, гуруч, дон', 'Un, guruç, don', 'Мука, рис, крупы'),
      'groups': [
        {'id': 'rice', 'order': 1, 'names': _n('Гуруч', 'Guruç', 'Рис'), 'unit': 'kg', 'step': 1, 'weighed': false, 'synonyms': <String>[]},
      ],
    },
    {
      'id': 'home_cleaning', 'order': 2, 'icon': 'household', 'mixed': true, 'names': _n('Тозалаш', 'Tozalaş', 'Уборка'),
      'groups': [
        {'id': 'cleaner', 'order': 1, 'names': _n('Тозалагич', 'Tozalagiç', 'Чистящее'), 'unit': 'piece', 'step': 1, 'weighed': false, 'synonyms': <String>[]},
      ],
    },
  ],
  'departments': [
    {'id': 'food', 'order': 0, 'names': _n('Озиқ-овқат', 'Oziq-ovqat', 'Продукты'), 'categoryIds': ['grain']},
    {'id': 'household_chem', 'order': 1, 'names': _n('Тозалаш ва ювиш воситалари', 'Tozalaş va yuviş vositalari', 'Чистящие и моющие средства'), 'categoryIds': ['home_cleaning']},
    {'id': 'hygiene_kids', 'order': 2, 'names': _n('Шахсий гигиена', 'Şaxsiy gigiyena', 'Личная гигиена'), 'categoryIds': <String>[]},
    {'id': 'home_goods', 'order': 3, 'names': _n('Уй-рўзғор буюмлари', 'Uy-rözğor buyumlari', 'Товары для дома'), 'categoryIds': <String>[]},
    {'id': 'perfume', 'order': 4, 'names': _n('Парфюмерия', 'Parfyumeriya', 'Парфюмерия'), 'categoryIds': <String>[]},
  ],
});

const _offerText = {
  'uz_Cyrl': [
    'AVA Супермаркетда сотувчи бўлиш (AVA ҳамкори) оммавий офертаси. Шартнома ADANA МЧЖ ҚК номидан тузилади.',
    '1. Сиз маҳсулотларингизни AVA платформаси орқали сотасиз; харидорга етказишни AVA курьери бажаради.',
    '2. Нархни ўзингиз белгилайсиз.',
    '5. AVA амалга оширилган савдодан воситачилик ҳақини олади.',
  ],
};

class FakeSmPartnerService extends SmPartnerService {
  FakeSmPartnerService({
    this.state = 'none',
    this.supermarketOpen = true,
    this.prefill = const {
      'companyName': 'Олтин Шоли', 'ownerName': 'Алиев Вали', 'regionId': 'xorazm', 'districtId': 'gurlan',
      'address': 'Навбаҳор МФЙ, 5-уй', 'lat': 41.84, 'lng': 60.39,
    },
    this.failRegister,
  });

  String state;
  final bool supermarketOpen;
  final Map<String, dynamic> prefill;
  final Object? failRegister;
  final registered = <Map<String, dynamic>>[];

  Map<String, dynamic> get _partner => {
        'partnerId': '998913000001', 'legalStatus': 'farm', 'companyName': 'Олтин Шоли ф/х', 'ownerName': 'Алиев Вали',
        'regionId': 'xorazm', 'districtId': 'gurlan', 'address': 'Навбаҳор МФЙ, 5-уй', 'lat': 41.84, 'lng': 60.39,
        'directions': ['food'], 'status': state == 'suspended' ? 'suspended' : 'active', 'state': state,
      };

  @override
  Future<SmPartnerRegInfo> registration({String? districtId, String? businessId}) async => SmPartnerRegInfo.fromMap({
        'offerVersion': 'partner-offer-v1',
        'text': _offerText,
        'state': state,
        'partner': state == 'none' ? null : _partner,
        'prefill': state == 'none' ? prefill : null,
        'supermarketOpen': supermarketOpen,
        'rates': state == 'active' ? {'partnerBps': null, 'defaultBps': 1000, 'departments': {'food': 800}} : null,
      });

  @override
  Future<void> register({required String offerVersion, required Map<String, dynamic> registration}) async {
    if (failRegister != null) throw failRegister!;
    registered.add({'offerVersion': offerVersion, ...registration});
    state = 'active';
  }

  @override
  Future<List<SmPartnerOffer>> myOffers() async => const [];

  /// 2-босқич (эга 2026-12-03): буюртмалар.
  List<SmPartnerOrder> orders = [
    SmPartnerOrder.fromMap({
      'orderId': 'ordA1', 'no': 'ABC123', 'status': 'new', 'createdAtMs': DateTime(2026, 12, 3, 14, 20).millisecondsSinceEpoch,
      'ready': false, 'partsTotal': 2, 'partsReady': 0,
      'lines': [
        {'productId': 'ps_l5', 'name': 'Гуруч Лазер', 'qty': 5, 'unit': 'кг'},
        {'productId': 'ps_k2', 'name': 'Гуруч Кенжа', 'qty': 2, 'unit': 'кг'},
      ],
    }),
    SmPartnerOrder.fromMap({
      'orderId': 'ordB2', 'no': 'XYZ789', 'status': 'ready', 'createdAtMs': DateTime(2026, 12, 2, 10, 5).millisecondsSinceEpoch,
      'ready': true, 'partsTotal': 1, 'partsReady': 1, 'lines': [{'name': 'Гуруч Лазер', 'qty': 10, 'unit': 'кг'}],
    }),
  ];
  final readyCalls = <String>[];
  String readyResult = 'accepted';

  @override
  Future<({List<SmPartnerOrder> orders, int pending})> myOrders() async =>
      (orders: orders, pending: orders.where((o) => o.canMarkReady).length);

  bool readyAll = false;

  final weightCalls = <Map<String, num>>[];
  final shortageCalls = <(String, String, num)>[];

  @override
  Future<void> reportShortage(String orderId, String productId, num availableQty) async =>
      shortageCalls.add((orderId, productId, availableQty));

  @override
  Future<({String status, bool allReady})> markReady(String orderId, {Map<String, num> weights = const {}}) async {
    readyCalls.add(orderId);
    weightCalls.add(weights);
    final res = (status: readyResult, allReady: readyAll);
    orders = [
      for (final o in orders)
        o.orderId == orderId
            ? SmPartnerOrder(orderId: o.orderId, no: o.no, status: readyResult, createdAt: o.createdAt, ready: true,
                partsTotal: o.partsTotal, partsReady: o.partsReady + 1, allReady: readyAll, lines: o.lines)
            : o,
    ];
    return res;
  }

  @override
  Future<SmFarmerOfferInfo> farmerOffer() async => throw Exception('farmer offer off in test');
}

class FakeSmAdminService extends AdminSupermarketService {
  final statusCalls = <(String, String, String)>[];
  final savedRates = <(int, Map<String, dynamic>)>[];

  @override
  Future<Map<String, dynamic>> listSmPartners() async => {
        'counts': {'total': 3, 'active': 2, 'suspended': 1, 'offer_update': 0},
        'partners': [
          {'partnerId': '998913000001', 'companyName': 'Хоразм гуруч савдоси', 'ownerName': 'Алиев Вали', 'legalStatus': 'farm',
            'districtId': 'gurlan', 'districtName': 'Гурлан тумани', 'regionName': 'Хоразм вилояти', 'directions': ['food'], 'directionNames': ['Озиқ-овқат'], 'status': 'active', 'state': 'active'},
          {'partnerId': '998913000002', 'companyName': 'Маиший маҳсулотлар дўкони', 'ownerName': 'Каримова Нилуфар', 'legalStatus': 'yatt',
            'districtId': 'urganch', 'districtName': 'Урганч шаҳри', 'regionName': 'Хоразм вилояти', 'directions': ['household_chem', 'home_goods'], 'directionNames': ['Тозалаш ва ювиш воситалари', 'Уй-рўзғор буюмлари'], 'status': 'active', 'state': 'active'},
          {'partnerId': '998913000003', 'companyName': 'Маҳаллий деҳқон хўжалиги', 'ownerName': 'Собиров Ботир', 'legalStatus': 'dehqon',
            'districtId': 'gurlan', 'districtName': 'Гурлан тумани', 'regionName': 'Хоразм вилояти', 'directions': ['food'], 'directionNames': ['Озиқ-овқат'], 'status': 'suspended', 'statusReason': 'Сифат шикояти', 'state': 'suspended'},
        ],
        'flow': {'autoReady': flowAuto, 'version': 1},
      };

  bool flowAuto = true;
  final flowCalls = <bool>[];
  final pctCalls = <int>[];

  @override
  Future<void> setSmLowStockPct(int pct) async => pctCalls.add(pct);

  @override
  Future<void> setSmPartnerFlow(bool autoReady) async {
    flowCalls.add(autoReady);
    flowAuto = autoReady;
  }

  @override
  Future<void> setSmPartnerStatus(String partnerId, String status, {String reason = ''}) async =>
      statusCalls.add((partnerId, status, reason));

  @override
  Future<Map<String, dynamic>> getSmCommission() async => {
        'rates': {
          'version': 3, 'defaultBps': 1000, 'departments': {'food': 800, 'household_chem': 1000}, 'categories': <String, int>{},
          'groups': {'rice': 200}, 'partners': {'998913000001': 500},
        },
        'departments': [
          for (final d in kSmprTaxonomy.departments) {'id': d.id, 'names': d.names, 'categoryIds': d.categoryIds},
        ],
        'categories': [
          for (final c in kSmprTaxonomy.categories)
            {'id': c.id, 'names': c.names, 'groups': [for (final g in c.groups) {'id': g.id, 'names': g.names}]},
        ],
        'partners': [
          {'partnerId': '998913000001', 'companyName': 'Хоразм гуруч савдоси'},
          {'partnerId': '998913000002', 'companyName': 'Маиший маҳсулотлар дўкони'},
        ],
      };

  @override
  Future<void> setSmCommission(int expectedVersion, Map<String, dynamic> rates) async => savedRates.add((expectedVersion, rates));

  // Мавжуд модерация бўлими (шу таб ичида).
  @override
  Future<List<SmPartnerQueueItem>> partnerModerationQueue({int limit = 200}) async => const [];
  @override
  Future<bool> partnerAutoApprove() async => false;
  @override
  Future<List<String>> sampleCandidates() async => const [];
}
