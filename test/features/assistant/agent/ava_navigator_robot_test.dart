// «AVA ёрдамчиси» нишонлари (эга 2026-12-23, [kRobotNavSpecs]): AI шартномасидан ташқарида, ҳар бири МАВЖУД
// очувчи; эълон шакли номи олдиндан ёзилади, лекин ҳеч нарса нашр қилинмайди; дарвоза ва телефон навигаторда.
import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/assistant/agent/ava_ai_contract.dart';
import 'package:ava_gurlan/features/assistant/agent/ava_navigator.dart';
import 'package:ava_gurlan/features/assistant/screens/price_search_screen.dart';
import 'package:ava_gurlan/features/factories/screens/factories_screen.dart';
import 'package:ava_gurlan/features/incentives/screens/auto_hub_screen.dart';
import 'package:ava_gurlan/features/jobs/screens/jobs_screen.dart';
import 'package:ava_gurlan/features/realty/screens/add_realty_listing_screen.dart';
import 'package:ava_gurlan/features/tutors/screens/tutor_cabinet_screen.dart';
import 'package:ava_gurlan/features/tv_market/screens/tv_market_feed_screen.dart';
import 'package:ava_gurlan/features/tv_market/services/shop_stats_recorder.dart';
import 'package:ava_gurlan/features/vacancies/screens/vacancy_form_screen.dart';
import 'package:ava_gurlan/features/yuk_local/screens/yuk_local_screen.dart';
import 'package:ava_gurlan/models/job_ad.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _phone = '998901234567';

class _Recorder extends NavigatorObserver {
  final pushed = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => pushed.add(route);
}

class _Fakes {
  _Fakes({this.phone = _phone, this.gate = true, this.tile = true, this.pay = true});

  final String phone;
  final bool gate;
  final bool tile;
  final bool pay;
  final products = <String>[];
  final gates = <String>[];
  final tiles = <String>[];
  final pays = <String>[];
  final searches = <String>[];
  final golds = <String>[];
  final blocked = <String>[];
  final messages = <String>[];
  int phonePrompts = 0;

  AvaNavDeps deps() => AvaNavDeps(
        readPhone: () async => phone,
        rootNavigator: () => null,
        promptPhone: (_) => phonePrompts++,
        showBlocked: (_, m) => blocked.add(m),
        showMessage: (_, k) => messages.add(k),
        openNewProduct: (ctx, {market, category, title}) async => products.add('${market ?? ''}|${category ?? ''}|${title ?? ''}'),
        marketGate: (ctx, id) async {
          gates.add(id);
          return gate;
        },
        openHomeTile: (ctx, id) async {
          tiles.add(id);
          return tile;
        },
        openPayment: (id) async {
          pays.add(id);
          return pay;
        },
        openMarketSearch: (ctx, marketId, {push, initialCategory = '', initialQuery = ''}) async {
          searches.add('$marketId|$initialCategory|$initialQuery');
          if (gate) await push?.call(const Placeholder());
        },
        openGoldView: (ctx, category) async => golds.add(category ?? ''),
      );
}

Future<({BuildContext ctx, _Recorder rec})> _host(WidgetTester tester) async {
  final rec = _Recorder();
  late BuildContext ctx;
  await tester.pumpWidget(MaterialApp(
    navigatorObservers: [rec],
    home: Scaffold(body: Builder(builder: (c) {
      ctx = c;
      return const SizedBox.shrink();
    })),
  ));
  rec.pushed.clear();
  return (ctx: ctx, rec: rec);
}

Widget _page(Route<dynamic> r, BuildContext ctx) => (r as MaterialPageRoute).builder(ctx);

void _modules({Map<String, ModuleStatus> override = const {}}) => ServiceConfigHolder.setForTest(
      defaults: ServiceModuleConfig({for (final id in kKnownModuleIds) id: ModuleStatus.enabled, ...override}),
      enforce: true,
    );

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
    ShopStatsRecorder.sink = (_) async {};
  });
  setUp(_modules);
  tearDown(ServiceConfigHolder.resetForTest);

  test('ёрдамчи нишонлари AI шартномасида йўқ (сервер ва ҳужжат ўзгармайди), бир-бирига тўқнашмайди', () {
    expect(kRobotNavSpecs.keys.where(kAvaTargetIds.contains), isEmpty);
    expect(kAvaNavSpecs.length, 42);
    for (final id in kRobotNavSpecs.keys) {
      expect(AvaTarget(id).isKnown, isFalse, reason: '$id — AI карточкаси бу нишонни очмайди');
    }
  });

  testWidgets('market.add — дарвоза, кейин шакл: бозор, бўлим ва НОМ олдиндан (нашр йўқ)', (tester) async {
    final h = await _host(tester);
    final f = _Fakes();
    final nav = AvaNavigator(deps: f.deps());
    const t = AvaTarget('market.add', {'marketId': 'livestock', 'category': 'cattle', 'title': 'Сигир'});
    expect(nav.canHandle(t), isTrue);
    expect(await nav.open(h.ctx, t), isTrue);
    expect(f.gates, ['livestock']);
    expect(f.products, ['livestock|cattle|Сигир']);
    expect(h.rec.pushed, isEmpty, reason: 'шаклни мавжуд openNewProduct очади');
  });

  testWidgets('market.add бозорсиз (Аралаш) ва тилла; дарвоза ёпиқ — шакл очилмайди; телефонсиз — рақам сўралади',
      (tester) async {
    final h = await _host(tester);
    var f = _Fakes();
    expect(await AvaNavigator(deps: f.deps()).open(h.ctx, const AvaTarget('market.add', {'title': 'Нон'})), isTrue);
    expect(f.products, ['||Нон']);
    expect(f.gates, ['']);
    f = _Fakes();
    expect(await AvaNavigator(deps: f.deps()).open(h.ctx, const AvaTarget('gold.add', {'category': 'rings'})), isTrue);
    expect(f.products, ['gold|rings|']);
    f = _Fakes(gate: false);
    expect(await AvaNavigator(deps: f.deps()).open(h.ctx, const AvaTarget('market.add', {'marketId': 'auto'})), isFalse);
    expect(f.products, isEmpty);
    f = _Fakes(phone: '');
    expect(await AvaNavigator(deps: f.deps()).open(h.ctx, const AvaTarget('market.add', {'marketId': 'auto'})), isFalse);
    expect(f.phonePrompts, 1);
    expect(f.products, isEmpty);
  });

  const expected = <String, Type>{
    'realty.add': AddRealtyListingScreen,
    'vacancy.add': VacancyFormScreen,
    'yuk_local.driver_add': YukLocalScreen,
    'tutors.join': TutorCabinetScreen,
    'price.where': PriceSearchScreen,
    'factories.home': FactoriesScreen,
    'tire.home': AutoHubScreen,
    'tv_market.home': TvMarketFeedScreen,
  };
  for (final e in expected.entries) {
    testWidgets('${e.key} → ${e.value}', (tester) async {
      final h = await _host(tester);
      final f = _Fakes();
      expect(await AvaNavigator(deps: f.deps()).open(h.ctx, AvaTarget(e.key)), isTrue, reason: '${f.blocked} ${f.messages}');
      expect(h.rec.pushed, hasLength(1));
      final page = _page(h.rec.pushed.single, h.ctx);
      expect(page.runtimeType, e.value);
      if (page is YukLocalScreen) expect(page.openPublish, isTrue, reason: '«Машинам бор» варағи дарров');
      if (page is AutoHubScreen) expect(page.initialCategory, 'tire');
    });
  }

  testWidgets('market.search — бозор бўлим ва сўз билан; дарвоза ёпиқ — очилмайди', (tester) async {
    final h = await _host(tester);
    final f = _Fakes();
    const t = AvaTarget('market.search', {'marketId': 'livestock', 'category': 'cattle', 'query': 'сигир'});
    expect(await AvaNavigator(deps: f.deps()).open(h.ctx, t), isTrue);
    expect(f.searches, ['livestock|cattle|сигир']);
    expect(h.rec.pushed, hasLength(1));
    expect(AvaNavigator(deps: f.deps()).canHandle(const AvaTarget('market.search')), isFalse, reason: 'marketId мажбурий');
    final closed = _Fakes(gate: false);
    expect(await AvaNavigator(deps: closed.deps()).open(h.ctx, t), isFalse);
  });

  testWidgets('gold.view — бўлим витринаси; бўлимсиз — тилла бозори', (tester) async {
    final h = await _host(tester);
    final f = _Fakes();
    expect(await AvaNavigator(deps: f.deps()).open(h.ctx, const AvaTarget('gold.view', {'category': 'rings'})), isTrue);
    expect(await AvaNavigator(deps: _Fakes().deps()).open(h.ctx, const AvaTarget('gold.view')), isTrue);
    expect(f.golds, ['rings']);
  });

  testWidgets('jobs.add — хизмат / эълон варағи дарров; services.search — хизматлар шу сўз бўйича', (tester) async {
    final h = await _host(tester);
    final nav = AvaNavigator(deps: _Fakes().deps());
    expect(await nav.open(h.ctx, const AvaTarget('jobs.add', {'kind': 'service', 'title': 'Сантехник'})), isTrue);
    var page = _page(h.rec.pushed.last, h.ctx) as JobsScreen;
    expect(page.kind, AdKind.service);
    expect(page.openAddSheet, isTrue);
    expect(page.initialTitle, 'Сантехник', reason: 'хизмат эълони сарлавҳаси олдиндан');
    expect(AvaNavigator(deps: _Fakes().deps()).canHandle(const AvaTarget('jobs.add')), isFalse, reason: 'kind мажбурий');
    expect(await AvaNavigator(deps: _Fakes().deps()).open(h.ctx, const AvaTarget('services.search', {'query': 'сантехник'})),
        isTrue);
    page = _page(h.rec.pushed.last, h.ctx) as JobsScreen;
    expect(page.kind, AdKind.service);
    expect(page.initialQuery, 'сантехник');
    expect(page.openAddSheet, isFalse);
  });

  testWidgets('курьер, Хитой, танишув — бош саҳифа плиткасининг ўз босилиши; уланмаган — «топилмади»', (tester) async {
    final h = await _host(tester);
    final f = _Fakes();
    for (final id in ['courier.home', 'china.home', 'dating.home']) {
      expect(await AvaNavigator(deps: f.deps()).open(h.ctx, AvaTarget(id)), isTrue, reason: id);
    }
    expect(f.tiles, ['courier', 'china_market', 'dating']);
    final off = _Fakes(tile: false);
    expect(await AvaNavigator(deps: off.deps()).open(h.ctx, const AvaTarget('dating.home')), isFalse);
    expect(off.messages, ['ai_nav_not_found']);
    expect(h.rec.pushed, isEmpty);
  });

  testWidgets('тўловлар — мавжуд ташқи очувчи; очилмаса — мавжуд хабар', (tester) async {
    final h = await _host(tester);
    final f = _Fakes();
    for (final id in ['pay.click', 'pay.payme', 'pay.paynet']) {
      expect(await AvaNavigator(deps: f.deps()).open(h.ctx, AvaTarget(id)), isTrue, reason: id);
    }
    expect(f.pays, ['pay.click', 'pay.payme', 'pay.paynet']);
    final bad = _Fakes(pay: false);
    expect(await AvaNavigator(deps: bad.deps()).open(h.ctx, const AvaTarget('pay.payme')), isFalse);
    expect(bad.messages, ['payme_open_failed']);
  });

  testWidgets('авто ювиш экрани ЙЎҚ — мавжуд «Ҳамкорлик» хабари; модул ёпиқ — дарвоза хабари', (tester) async {
    final h = await _host(tester);
    final f = _Fakes();
    expect(await AvaNavigator(deps: f.deps()).open(h.ctx, const AvaTarget('car_wash.home')), isFalse);
    expect(f.blocked, ['car_wash']);
    _modules(override: {'realty': ModuleStatus.soon});
    final g = _Fakes();
    expect(await AvaNavigator(deps: g.deps()).open(h.ctx, const AvaTarget('realty.add')), isFalse);
    expect(g.blocked, ['realty']);
    expect(h.rec.pushed, isEmpty);
  });
}
