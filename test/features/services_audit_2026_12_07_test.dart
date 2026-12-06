// «Барча хизматлар» аудити (12-07) тузатишлари: V4 мой ёқилғи ёрлиғи, V11 суғурта (дарҳол чизиш), V12 Аралаш
// (банер тўр охирида, СМ гуруҳи → орқага Аралаш), V7 қариндошлар (оқимлар, ensureMyTree), V13 эски эълонлар.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/ads/models/ad_model.dart';
import 'package:ava_gurlan/features/ads/repositories/ads_repository.dart';
import 'package:ava_gurlan/features/ads/widgets/market_grid.dart';
import 'package:ava_gurlan/features/car_insurance/car_insurance_service.dart';
import 'package:ava_gurlan/features/car_insurance/screens/car_insurance_screen.dart';
import 'package:ava_gurlan/features/car_insurance/widgets/car_insurance_home_section.dart';
import 'package:ava_gurlan/features/circles/utils/circle_paged_feed.dart';
import 'package:ava_gurlan/features/oil_change/data/oil_car_options.dart';
import 'package:ava_gurlan/repositories/circles_repository.dart';
import 'package:ava_gurlan/features/relatives/screens/relatives_screen.dart';
import 'package:ava_gurlan/features/relatives/widgets/tree_link_invite_indicator.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_group_entry_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_group_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/supermarket_home_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_widgets.dart';
import 'package:ava_gurlan/models/tree_link_invite.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'restaurants/restaurants_l10n_harness.dart';
import 'supermarket/sm_fixture.dart';

class _InsSvc extends CarInsuranceService {
  _InsSvc(this.result);
  final Completer<InsuranceState> result;
  int calls = 0;

  @override
  Future<InsuranceState> myState() {
    calls++;
    return result.future;
  }
}

InsuranceState _ins({bool available = true}) => InsuranceState.fromMap({
      'available': available,
      'tariffVersion': 3,
      'options': [
        {'policyType': 'osago', 'vehicleType': 'car', 'termMonths': 12, 'price': 200000},
      ],
      'car': {'brand': 'Chevrolet', 'model': 'Cobalt', 'year': 2020, 'plate': '01 A 123 BC', 'complete': true},
    });

Map<String, dynamic> _lang(String l) =>
    jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;

void main() {
  group('V4 мой: ёқилғи ёрлиғи (хом калит «oil_fuel_ev» экранга чиқмайди)', () {
    String tr(String k) => 'T:$k';
    test('маълум калитлар — матн; ev ҳам', () {
      expect(OilCarOptions.fuelLabel('petrol', tr), 'T:oil_fuel_petrol');
      expect(OilCarOptions.fuelLabel(' EV ', tr), 'T:oil_fuel_ev');
    });
    test('номаълум ва бўш — бўш (чип кўрсатилмайди)', () {
      expect(OilCarOptions.fuelLabel('diesel', tr), '');
      expect(OilCarOptions.fuelLabel('', tr), '');
    });
    test('барча ёрлиқ калитлари 3 тилда бор', () {
      for (final l in const ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = _lang(l);
        for (final f in OilCarOptions.labeledFuels) {
          expect((m['oil_fuel_$f'] as String?)?.trim(), isNotEmpty, reason: '$l oil_fuel_$f');
        }
      }
      expect(_lang('uz_Latn')['oil_fuel_ev'], 'Elektr');
    });
  });

  group('V11 суғурта: экран дарҳол чизилади', () {
    setUp(resetCarInsuranceStateCache);

    testWidgets('сессиядаги ҳолат — ДАРҲОЛ кўринади; янги ҳолат келгунча ариза тугмаси ўчиқ', (t) async {
      await t.binding.setSurfaceSize(const Size(800, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final pending = Completer<InsuranceState>();
      final svc = _InsSvc(pending);
      await t.pumpWidget(l10nApp(
        home: CarInsuranceScreen(
          phone: '998901234567',
          service: svc,
          requestsStream: const Stream.empty(),
          initialState: _ins(),
        ),
      ));
      await t.pump();
      expect(find.byKey(const ValueKey('ins_car')), findsOneWidget, reason: 'спиннер эмас — маълум ҳолат');
      expect(find.byKey(const ValueKey('ins_refreshing')), findsOneWidget);
      expect(t.widget<FilledButton>(find.byKey(const ValueKey('ins_request_submit'))).onPressed, isNull,
          reason: 'янги ҳолат келгунча ҳолатга боғлиқ амал йўқ');
      expect(svc.calls, 1, reason: 'янги ҳолат барибир сўралади');

      pending.complete(_ins());
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('ins_refreshing')), findsNothing);
      expect(t.widget<FilledButton>(find.byKey(const ValueKey('ins_request_submit'))).onPressed, isNotNull);
    });

    testWidgets('ҳолат йўқ: бўш спиннер эмас — экран шакли ва аризалар (параллел)', (t) async {
      final pending = Completer<InsuranceState>();
      final reqs = StreamController<List<InsuranceRequest>>();
      addTearDown(reqs.close);
      await t.pumpWidget(l10nApp(
        home: CarInsuranceScreen(phone: '998901234567', service: _InsSvc(pending), requestsStream: reqs.stream),
      ));
      await t.pump();
      expect(find.byKey(const ValueKey('ins_loading')), findsOneWidget);
      reqs.add([
        InsuranceRequest.fromMap('ins_b', {'status': 'requested', 'policyType': 'osago', 'termMonths': 6, 'price': 120000}),
      ]);
      await t.pump();
      expect(find.byKey(const ValueKey('ins_my_requests')), findsOneWidget, reason: 'аризалар ҳолатни кутмайди');
      pending.complete(_ins(available: false));
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('ins_not_available')), findsOneWidget);
    });

    testWidgets('янги ҳолат хато, кўрсатилгани бор — мазмун қолади, «Қайта уриниш»', (t) async {
      final pending = Completer<InsuranceState>();
      await t.pumpWidget(l10nApp(
        home: CarInsuranceScreen(
            phone: '998901234567', service: _InsSvc(pending), requestsStream: const Stream.empty(), initialState: _ins()),
      ));
      await t.pump();
      pending.completeError(StateError('offline'));
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('ins_car')), findsOneWidget);
      expect(find.byKey(const ValueKey('ins_reload')), findsOneWidget);
    });

    test('охирги маълум ҳолат: муваффақиятли — эслаб қолинади (кеш тозаланса ҳам); хато — йўқ', () async {
      expect(carInsuranceLastKnown('998901234567'), isNull);
      await carInsuranceStateCached('998901234567', loader: () async => throw StateError('x'));
      expect(carInsuranceLastKnown('998901234567'), isNull, reason: 'хато эслаб қолинмайди');
      await carInsuranceStateCached('998901234567', loader: () async => _ins());
      expect(carInsuranceLastKnown('998901234567')?.available, isTrue);
      await carInsuranceStateCached('998901234567', loader: () async => throw StateError('x'), refresh: true);
      expect(carInsuranceLastKnown('998901234567')?.available, isTrue, reason: 'охирги муваффақиятлиси қолади');
      expect(carInsuranceLastKnown(''), isNull);
      resetCarInsuranceStateCache();
      expect(carInsuranceLastKnown('998901234567'), isNull);
    });
  });

  group('V12 Аралаш: «натижа кам» таклифи тўр охирида', () {
    Widget grid({Widget? footer, int n = 20}) => MaterialApp(
          home: Scaffold(
            body: MarketProductGrid(
              itemCount: n,
              footer: footer,
              itemBuilder: (_, i) => Container(key: ValueKey('cell_$i'), color: Colors.grey),
            ),
          ),
        );

    testWidgets('кўп катак: таклиф дастлаб кўринмайди (катакларни ёпмайди), охирига айлантирилса — бор', (t) async {
      await t.pumpWidget(grid(footer: const SizedBox(key: ValueKey('hint'), height: 150, child: Text('hint'))));
      expect(find.byKey(const ValueKey('hint')), findsNothing);
      await t.scrollUntilVisible(find.byKey(const ValueKey('hint')), 300);
      expect(find.byKey(const ValueKey('hint')), findsOneWidget);
    });

    testWidgets('кам катак: таклиф дарҳол катаклардан кейин; footer йўқ — аввалги GridView', (t) async {
      await t.pumpWidget(grid(n: 2, footer: const SizedBox(key: ValueKey('hint'), height: 50)));
      expect(find.byKey(const ValueKey('hint')), findsOneWidget);
      expect(t.getTopLeft(find.byKey(const ValueKey('hint'))).dy,
          greaterThan(t.getBottomLeft(find.byKey(const ValueKey('cell_0'))).dy));
      await t.pumpWidget(grid(n: 2));
      expect(find.byType(GridView), findsOneWidget);
    });
  });

  group('V12 Аралаш → СМ гуруҳи: орқага — Аралаш', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({'user_phone': '+998901234567'});
      smDiskImageCache = false;
    });
    tearDown(() => smDiskImageCache = true);

    SupermarketController ctrl() {
      final c = SupermarketController(api: FakeSupermarketApi());
      c.setCatalogForTest(smTaxonomyFixture, smOffersFixture(), access: smAccessFixture);
      return c;
    }

    testWidgets('гуруҳ тўғридан-тўғри (илдиз маршрут СМ номи билан); «Орқага» — аввалги экран', (t) async {
      final c = ctrl();
      final groupId = smTaxonomyFixture.categories.first.groups.first.id;
      late NavigatorState nav;
      await t.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          nav = Navigator.of(context);
          return const Scaffold(body: Text('aralash'));
        }),
      ));
      unawaited(openSmGroupDirect(nav, groupId: groupId, controller: c));
      await t.pumpAndSettle();
      expect(find.byType(SmGroupScreen), findsOneWidget);
      expect(find.byType(SupermarketHomeScreen), findsNothing, reason: 'бош саҳифа остида эмас');
      String? top;
      nav.popUntil((r) {
        top ??= r.settings.name;
        return true;
      });
      expect(top, kSmHomeRouteName, reason: 'пастки «Асосий» шу экранга қайтади');
      nav.pop();
      await t.pumpAndSettle();
      expect(find.text('aralash'), findsOneWidget, reason: 'битта «Орқага» — Аралаш');
    });

    testWidgets('гуруҳ каталогда йўқ — одатдаги Супермаркет бош саҳифаси', (t) async {
      await t.pumpWidget(MaterialApp(home: SmGroupEntryScreen(groupId: 'no_such_group', controller: ctrl())));
      await t.pump();
      expect(find.byType(SupermarketHomeScreen), findsOneWidget);
    });
  });

  group('V7 қариндошлар', () {
    testWidgets('таклифлар сони: ота экран қайта чизилганда оқим ҚАЙТА ОЧИЛМАЙДИ', (t) async {
      var opened = 0;
      final ctrl = StreamController<List<TreeLinkInvite>>.broadcast();
      addTearDown(ctrl.close);
      late StateSetter rebuild;
      await t.pumpWidget(MaterialApp(
        home: StatefulBuilder(builder: (context, set) {
          rebuild = set;
          return TreeLinkInviteCount(
            userId: '998901234567',
            watch: (_) {
              opened++;
              return ctrl.stream;
            },
            builder: (_, n) => Text('n=$n'),
          );
        }),
      ));
      for (var i = 0; i < 5; i++) {
        rebuild(() {});
        await t.pump();
      }
      expect(opened, 1);
      expect(find.text('n=0'), findsOneWidget);
    });

    test('ensureMyTree — сессияда телефон учун бир марта; хато бўлса қайта', () {
      RelativesScreen.resetTreeEnsuredForTest();
      expect(RelativesScreen.claimTreeEnsure('998901234567'), isTrue);
      expect(RelativesScreen.claimTreeEnsure('998901234567'), isFalse, reason: 'иккинчи очилишда чақирилмайди');
      expect(RelativesScreen.claimTreeEnsure('998907654321'), isTrue, reason: 'бошқа телефон');
      RelativesScreen.releaseTreeEnsure('998901234567');
      expect(RelativesScreen.claimTreeEnsure('998901234567'), isTrue, reason: 'хатодан кейин қайта');
      RelativesScreen.resetTreeEnsuredForTest();
    });

    test('манба қулфи: оқимлар build() ичида яратилмайди; «Менинг яқинларим» формани очмайди', () {
      final src = File('lib/features/relatives/screens/relatives_screen.dart').readAsStringSync();
      expect(src.contains('stream: _repo.watchPeople('), isFalse);
      expect(src.contains('stream: _repo.watchEvents('), isFalse);
      final catalog = File('lib/features/home/home_services_catalog.dart').readAsStringSync();
      expect(catalog.contains('a.push(const RelativesScreen())'), isTrue,
          reason: 'хизматлар рўйхатидан openAddForm йўқ (форма фақат бош саҳифа «туғилган кун» карточкасидан)');
    });
  });

  group('V8 давра: «Аввалгиларини кўрсатиш» — ҳеч бир ёзув йўқолмайди', () {
    // Ёзув: (id, вақт). Лента — янгиси биринчи.
    CirclePagedFeed<(String, int)> feed({bool olderFirst = false}) =>
        CirclePagedFeed<(String, int)>(idOf: (e) => e.$1, keyOf: (e) => e.$2, olderFirst: olderFirst);
    List<String> ids(CirclePagedFeed<(String, int)> f) => [for (final e in f.items) e.$1];

    test('лента: live бет + эски бетлар; охирги бет тўла келмаса — тугма йўқ', () {
      final f = feed();
      expect(f.canLoadOlder, isFalse, reason: 'бўш');
      f.onLive([('p5', 5), ('p4', 4)], full: true);
      expect(f.canLoadOlder, isTrue);
      expect(f.oldest!.$1, 'p4', reason: 'курсор — энг эски кўрсатилгани');
      f.addOlder([('p3', 3), ('p2', 2)], full: true);
      expect(ids(f), ['p5', 'p4', 'p3', 'p2']);
      expect(f.canLoadOlder, isTrue);
      f.addOlder([('p1', 1)], full: false);
      expect(ids(f), ['p5', 'p4', 'p3', 'p2', 'p1']);
      expect(f.canLoadOlder, isFalse);
    });

    test('live бет тўла эмас — аввалгилари йўқ (чегара)', () {
      final f = feed()..onLive([('p1', 1)], full: false);
      expect(f.canLoadOlder, isFalse);
    });

    test('янги пост келиб ойнадан эскиси чиқса — у йўқолмайди (бўшлиқ йўқ); ўчирилгани чиқади', () {
      final f = feed()..onLive([('p5', 5), ('p4', 4)], full: true);
      f.addOlder([('p2', 2)], full: true);
      // p6 келди, live ойна (2 та) p4 ни чиқарди — у p5 ва p2 орасида қолиши керак.
      f.onLive([('p6', 6), ('p5', 5)], full: true);
      expect(ids(f), ['p6', 'p5', 'p4', 'p2']);
      // p5 ўчирилди (ойна ичида) — кўринмайди; ойна p4 ни яна олиб келди — такрорланмайди.
      f.onLive([('p6', 6), ('p4', 4)], full: true);
      expect(ids(f), ['p6', 'p4', 'p2']);
      // Эски бетдаги p2 иловада ўчирилди.
      f.remove('p2');
      expect(ids(f), ['p6', 'p4']);
    });

    test('учрашувлар (сана ўсиш тартибида): эскилари рўйхат бошида, курсор — энг биринчиси', () {
      final f = feed(olderFirst: true)..onLive([('e3', 3), ('e4', 4)], full: true);
      expect(f.oldest!.$1, 'e3');
      f.addOlder([('e1', 1), ('e2', 2)], full: false);
      expect(ids(f), ['e1', 'e2', 'e3', 'e4']);
      expect(f.canLoadOlder, isFalse);
      // Кейинги санали учрашув қўшилди — e3 ойнадан чиқди, лекин e2 ва e4 орасида қолади.
      f.onLive([('e4', 4), ('e5', 5)], full: true);
      expect(ids(f), ['e1', 'e2', 'e3', 'e4', 'e5']);
    });

    test('эски бет live билан такрорланмайди', () {
      final f = feed()..onLive([('p3', 3), ('p2', 2)], full: true);
      f.addOlder([('p2', 2), ('p1', 1)], full: true);
      expect(ids(f), ['p3', 'p2', 'p1']);
    });
  });

  group('V13 эски (ҳудудсиз) эълонлар', () {
    AdModel ad(String id, String district) => AdModel.fromMap(id, {
          'title': id,
          'price': 1000,
          'status': 'active',
          'districtId': district,
        });

    test('фақат ҳудудсизлари; бўш рўйхат — бўш', () {
      final out = AdsRepository.unstampedOnly([ad('a', ''), ad('b', 'gurlan'), ad('c', '  ')]);
      expect(out.map((a) => a.id), ['a', 'c']);
      expect(AdsRepository.unstampedOnly(const []), isEmpty);
    });

    test('манба қулфи: эски эълонлар listener эмас (бир марталик + кеш)', () {
      final src = File('lib/features/ads/repositories/ads_repository.dart').readAsStringSync();
      expect(src.contains('legacy: () => getActiveAds('), isFalse);
      expect(src.contains('legacy: () => Stream.fromFuture(_legacyUnstamped())'), isTrue);
    });
  });

  group('манба қулфлари (оқимлар state\'да, чексиз ўқиш йўқ)', () {
    String src(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');

    test('V1 Аралаш / «Менинг машинам» бутун каталогни ўқимайди', () {
      final repo = src('lib/repositories/platform_products_repository.dart');
      final market = RegExp(r'Future<List<PlatformProduct>> fetchForMarket[\s\S]*?\n  }\n').firstMatch(repo)!.group(0)!;
      expect(market.contains('fetchCatalog('), isFalse);
      expect(src('lib/features/incentives/screens/auto_hub_screen.dart').contains('fetchCatalog()'), isFalse);
    });

    test('V2 EV харита: бутун мамлакат listener\'и йўқ', () {
      final c = src('lib/features/ev_charging/controllers/ev_charging_map_controller.dart');
      expect(c.contains('watchAllActive('), isFalse);
      expect(c.contains('.listen('), isFalse);
    });

    test('V4–V8: build() ичида Firestore оқими яратилмайди', () {
      expect(src('lib/features/oil_change/screens/oil_change_home_screen.dart').contains('stream: _repo.watchVehicles('), isFalse);
      expect(src('lib/features/oil_change/screens/oil_change_home_screen.dart').contains('stream: _catalogRepo.watchActive()'), isFalse);
      expect(src('lib/features/agro_pickup/screens/milk_pickup_orders_screen.dart').contains('.watchForCustomer(phone),\n'), isFalse);
      expect(src('lib/features/incentives/screens/auto_hub_screen.dart').contains('stream: grants.snapshots()'), isFalse);
      expect(RegExp(r'stream: _repo\.watch').hasMatch(src('lib/features/circles/screens/circle_screen.dart')), isFalse);
      expect(src('lib/features/circles/screens/circles_list_screen.dart').contains('future: _loadCircles(ids)'), isFalse);
    });

    test('V8 давра лентаси/альбом/учрашувлар — саҳифали: live бет чегарали, эскилари курсор билан', () {
      final r = src('lib/repositories/circles_repository.dart');
      expect(RegExp(r'watchPostsPage[\s\S]*?\.limit\(firstPage\)').hasMatch(r), isTrue);
      expect(RegExp(r'watchPhotosPage[\s\S]*?\.limit\(firstPage\)').hasMatch(r), isTrue);
      expect(RegExp(r'watchEventsPage[\s\S]*?\.limitToLast\(firstPage\)').hasMatch(r), isTrue);
      expect(RegExp(r'fetchOlderPosts[\s\S]*?startAfterDocument\(after\)\.limit\(olderPage\)').hasMatch(r), isTrue);
      expect(RegExp(r'fetchOlderPhotos[\s\S]*?startAfterDocument\(after\)\.limit\(olderPage\)').hasMatch(r), isTrue);
      expect(RegExp(r'fetchOlderEvents[\s\S]*?endBeforeDocument\(before\)\.limitToLast\(olderPage\)').hasMatch(r), isTrue);
      expect(CirclesRepository.olderPage, 50);
      expect(CirclesRepository.firstPage, lessThanOrEqualTo(200));
    });

    test('V3 хотира — чегарали', () {
      expect(src('lib/features/assistant/services/assistant_service.dart').contains('.limit(memoryLimit)'), isTrue);
    });
  });
}
