// Эга 2026-12-25 («Админ ҳамкорга Супермаркетда сотиш ҳуқуқини беради», намуна 3-экран): админ рухсат берган ҳамкор
// тўлиқ рўйхатдан ўтиш шаклини (СТИР, ҳуқуқий мақом) КЎРМАЙДИ — кабинет, тез қўшиш, бозор «+»и ва рўйхатдан ўтиш
// экрани ўрнида қисқа созлаш (дўкон номи, туман, манзил, харита, битта тасдиқ); созлаш тугамагунча «фаол» эмас ва
// дискка «фаол» деб ёзилмайди; эски сервер жавоби (`grant`сиз) — аввалгидек. Сервер — фейк.
import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/business_map/screens/business_product_form_screen.dart';
import 'package:ava_gurlan/features/my_shop/my_shop_entry.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_grant_setup_screen.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_registration.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_screen.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';
import 'package:ava_gurlan/features/wholesale/widgets/ship_from_fields.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';
import '../wholesale/wholesale_orders_fakes.dart' show FakeGeo;
import 'sm_partner_fakes.dart';

Finder _k(String k) => find.byKey(ValueKey(k));

/// Калитли матн виджетининг ёзуви (хато қаторлари).
String? _text(WidgetTester t, String k) => t.widget<Text>(_k(k)).data;

const _place = {'regionId': 'xorazm', 'districtId': 'gurlan', 'address': 'Бозор кўчаси, 12-уй', 'lat': 41.84, 'lng': 60.39};

/// `partnerGetSmRegistration` жавоби: админ рухсат берган ҳамкор. [saved] — созлашда ёзилган маълумот (ҳужжатда).
Map<String, dynamic> _regMap({
  String state = 'offer_update',
  bool needsSetup = true,
  List<String> dirs = const ['food'],
  Map<String, dynamic> saved = const {},
  Map<String, dynamic>? prefill,
  bool withGrant = true,
}) =>
    {
      'offerVersion': 'partner-offer-v1',
      'text': const {
        'uz_Cyrl': ['Ҳамкорлик шартлари: 1-банд.'],
      },
      'state': state,
      'partner': {'partnerId': '998913000009', 'status': state == 'suspended' ? 'suspended' : 'active', 'directions': dirs, ...saved},
      'prefill': prefill,
      'supermarketOpen': saved.isEmpty ? null : true,
      if (withGrant) 'grant': {'byAdmin': true, 'needsSetup': needsSetup},
    };

SmPartnerRegInfo _info({
  String state = 'offer_update',
  bool needsSetup = true,
  List<String> dirs = const ['food'],
  Map<String, dynamic> saved = const {},
  Map<String, dynamic>? prefill,
  bool withGrant = true,
}) =>
    SmPartnerRegInfo.fromMap(_regMap(state: state, needsSetup: needsSetup, dirs: dirs, saved: saved, prefill: prefill, withGrant: withGrant));

/// Сохта сервер: созлаш сақлангач ҳамкор фаол (сервер `partnerCompleteGrantSetup` каби).
class _GrantSvc extends FakeSmPartnerService {
  _GrantSvc({this.needsSetup = true, this.dirs = const ['food'], this.failSetup, String serverState = 'offer_update'})
      : super(state: serverState);

  bool needsSetup;
  final List<String> dirs;
  final Object? failSetup;
  final setups = <Map<String, dynamic>>[];
  int regCalls = 0, registerCalls = 0;
  Map<String, dynamic> _saved = const {};

  @override
  Future<SmPartnerRegInfo> registration({String? districtId, String? businessId}) async {
    regCalls++;
    return _info(
      state: state,
      needsSetup: needsSetup,
      dirs: dirs,
      saved: _saved,
      // Эски профилдан олдиндан тўлдириш (сервер берса) — созлашда ном ва жой тайёр туради.
      prefill: needsSetup ? {'companyName': 'Алишер дўкони', ..._place} : null,
    );
  }

  @override
  Future<void> completeGrantSetup({
    required String companyName,
    required String regionId,
    required String districtId,
    required String address,
    required double? lat,
    required double? lng,
    required bool accept,
    required String offerVersion,
  }) async {
    if (failSetup != null) throw failSetup!;
    setups.add({
      'companyName': companyName, 'regionId': regionId, 'districtId': districtId, 'address': address,
      'lat': lat, 'lng': lng, 'accept': accept, 'offerVersion': offerVersion,
    });
    _saved = {'companyName': companyName, 'regionId': regionId, 'districtId': districtId, 'address': address, 'lat': lat, 'lng': lng};
    needsSetup = false;
    state = 'active';
  }

  @override
  Future<void> register({required String offerVersion, required Map<String, dynamic> registration}) async {
    registerCalls++;
    return super.register(offerVersion: offerVersion, registration: registration);
  }

  @override
  Future<String> upsert(String sku, Map<String, dynamic> offer, {bool createOnly = false, num? stockSeen}) async => 'ps_$sku';
}

void _tall(WidgetTester t, [Size size = const Size(420, 2200)]) {
  t.view.physicalSize = size * 2;
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
}

Future<void> _pumpSetup(
  WidgetTester t,
  SmPartnerRegInfo info,
  _GrantSvc svc, {
  Future<void> Function()? onDone,
  VoidCallback? onMarketForm,
  double scale = 1,
  String lang = 'uz_Latn',
}) async {
  await t.pumpWidget(l10nApp(
    delegate: JsonL10nDelegate(lang),
    textScale: scale,
    home: SmGrantSetupScreen(
      info: info,
      service: svc,
      geoRepository: FakeGeo(),
      taxonomy: kSmprTaxonomy,
      onDone: onDone,
      onMarketForm: onMarketForm,
      locate: () async => (lat: 41.84, lng: 60.39),
    ),
  ));
  await t.pumpAndSettle();
}

void main() {
  final tr = JsonL10nDelegate().tr;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SupermarketAccessCache.resetForTest();
    // Фойдаланувчининг жорий тумани — созлашда туман шундан олдиндан танланади.
    ServiceConfigHolder.setForTest(regionId: 'xorazm', districtId: 'gurlan');
  });
  tearDown(() => ServiceConfigHolder.setForTest());

  group('SmPartnerRegInfo: grant', () {
    test('grant йўқ (эски сервер) — аввалгидек', () {
      final active = _info(state: 'active', withGrant: false);
      expect([active.isActive, active.needsSetup, active.isAdminGranted, active.grantedByAdmin], [true, false, false, false]);
      expect(active.usesSmFormFor('farm', kSmprTaxonomy), isTrue);
      final upd = _info(withGrant: false);
      expect([upd.isActive, upd.needsSetup, upd.isAdminGranted], [false, false, false]);
    });

    test('needsSetup — фаол эмас (сервер ҳолати active бўлса ҳам); созлангач — фаол', () {
      for (final st in ['offer_update', 'active']) {
        final r = _info(state: st);
        expect([r.isActive, r.needsSetup, r.isAdminGranted], [false, true, true], reason: st);
        expect(r.usesSmFormFor('farm', kSmprTaxonomy), isFalse, reason: st);
        expect(r.inSmDirection('farm', kSmprTaxonomy), isTrue, reason: 'йўналиш берилган — ҳолатдан қатъи назар');
      }
      final done = _info(state: 'active', needsSetup: false, saved: _place);
      expect([done.isActive, done.needsSetup, done.isAdminGranted], [true, false, true]);
      expect(done.usesSmFormFor('farm', kSmprTaxonomy), isTrue);
      expect(_info(dirs: const ['household_chem']).inSmDirection('farm', kSmprTaxonomy), isFalse);
    });

    test('тўхтатилган — созлаш сўралмайди; чиқиб кетган / ҳужжатсиз — рухсат амалда эмас (ўзи рўйхатдан ўтиш йўли)', () {
      final susp = _info(state: 'suspended');
      expect([susp.needsSetup, susp.isAdminGranted, susp.isActive], [false, true, false]);
      for (final st in ['left', 'none']) {
        final r = _info(state: st);
        expect([r.needsSetup, r.isAdminGranted, r.isActive], [false, false, false], reason: st);
      }
    });
  });

  test('SmAccess: grant.needsSetup → partnerHint «созлаш кутилмоқда»; grant йўқ — partnerState', () {
    final wait = SmAccess.fromMap({'allowed': true, 'partnerState': 'offer_update', 'grant': {'byAdmin': true, 'needsSetup': true}});
    expect([wait.partnerState, wait.partnerNeedsSetup, wait.partnerHint], ['offer_update', true, kSmPartnerSetupHint]);
    final activeWait = SmAccess.fromMap({'allowed': true, 'partnerState': 'active', 'grant': {'byAdmin': true, 'needsSetup': true}});
    expect(activeWait.partnerHint, kSmPartnerSetupHint, reason: '«фаол» деб қаралмайди');
    final done = SmAccess.fromMap({'allowed': true, 'partnerState': 'active', 'grant': {'byAdmin': true, 'needsSetup': false}});
    expect([done.partnerNeedsSetup, done.partnerHint], [false, 'active']);
    final old = SmAccess.fromMap({'allowed': true, 'partnerState': 'active'});
    expect([old.partnerNeedsSetup, old.partnerHint], [false, 'active']);
    final susp = SmAccess.fromMap({'allowed': true, 'partnerState': 'suspended', 'grant': {'byAdmin': true, 'needsSetup': true}});
    expect(susp.partnerHint, 'suspended');
  });

  test('smGrantSetupProblems: ном 2–120, жой (харита мажбурий), тасдиқ', () {
    const ok = ShipFromDraft(regionId: 'xorazm', districtId: 'gurlan', address: 'Бозор кўчаси, 12', lat: 41.84, lng: 60.39);
    expect(smGrantSetupProblems(companyName: 'Алишер дўкони', place: ok, accepted: true), isEmpty);
    final p = smGrantSetupProblems(
        companyName: 'А', place: const ShipFromDraft(regionId: 'xorazm', districtId: 'gurlan', address: 'Бозор 12'), accepted: false);
    expect(p, {'company': 'smpr_err_company', 'place': 'wholesale_err_location_required', 'offer': 'smpg_err_accept'});
    expect(smGrantSetupProblems(companyName: 'Д' * 121, place: ok, accepted: true).keys, ['company']);
    expect(smGrantSetupProblems(companyName: 'Дўкон', place: const ShipFromDraft(), accepted: true)['place'], 'wholesale_err_region_required');
  });

  group('SmPartnerRegDisk', () {
    test('needsSetup ҳолати дискдан «фаол» бўлиб ўқилмайди (сервер ҳолати active бўлса ҳам)', () async {
      const phone = '998901234567';
      await SmPartnerRegDisk.write(phone, _info(state: 'active'));
      final wait = await SmPartnerRegDisk.read(phone);
      expect([wait!.isActive, wait.needsSetup], [false, true]);
      await SmPartnerRegDisk.write(phone, _info());
      expect((await SmPartnerRegDisk.read(phone))!.isActive, isFalse);
      // Созлангач — фаол; grant'сиз эски жавоб — аввалгидек фаол.
      await SmPartnerRegDisk.write(phone, _info(state: 'active', needsSetup: false, saved: _place));
      final done = await SmPartnerRegDisk.read(phone);
      expect([done!.isActive, done.needsSetup, done.directions], [true, false, ['food']]);
      await SmPartnerRegDisk.write(phone, _info(state: 'active', withGrant: false));
      expect((await SmPartnerRegDisk.read(phone))!.isActive, isTrue);
      final raw = (await SharedPreferences.getInstance()).getString(SmPartnerRegDisk.keyFor(phone))!;
      expect(raw.contains('grant'), isFalse, reason: 'grant йўқ жавобда ортиқча майдон ёзилмайди');
      expect(raw.contains('Бозор'), isFalse, reason: 'манзил дискка ёзилмайди (40-банд)');
    });
  });

  group('қисқа созлаш экрани', () {
    testWidgets('шакл йўқ: СТИР/мақом/йўналиш танлови йўқ; текширув; тасдиқ белгиси шарт; сақлаш — тўғри маълумот', (t) async {
      _tall(t);
      final svc = _GrantSvc();
      var done = 0;
      await _pumpSetup(t, _info(), svc, onDone: () async => done++);
      expect(find.text(tr('smpg_title')), findsOneWidget);
      expect(find.text(tr('smpg_lead')), findsOneWidget);
      for (final k in ['smpr_stir', 'smpr_owner', 'smpr_legal_yatt', 'smpr_dir_food', 'smpg_dirs', 'smpr_offer_text']) {
        expect(_k(k), findsNothing, reason: k);
      }
      expect(find.byType(FilterChip), findsNothing);
      expect(find.text('Гурлан'), findsOneWidget, reason: 'туман фойдаланувчи туманидан олдиндан');

      await t.tap(_k('smpg_submit'));
      await t.pump();
      expect(find.text(tr('smpr_err_company')), findsOneWidget);
      expect(_text(t, 'smpg_err_place'), tr('wholesale_err_address_required'));
      expect(_k('smpg_err_offer'), findsOneWidget);
      expect(svc.setups, isEmpty);

      await t.enterText(_k('smpg_company'), '  Алишер дўкони ');
      await t.enterText(_k('ship-address-0'), 'Бозор кўчаси, 12-уй');
      await t.tap(_k('smpg_submit'));
      await t.pump();
      expect(_text(t, 'smpg_err_place'), tr('wholesale_err_location_required'), reason: 'харитадаги жой мажбурий');
      expect(svc.setups, isEmpty);

      await t.tap(find.text(tr('ship_locate_short')));
      await t.pumpAndSettle();
      await t.tap(_k('smpg_submit'));
      await t.pump();
      expect(_k('smpg_err_place'), findsNothing);
      expect(find.text(tr('smpg_err_accept')), findsOneWidget, reason: 'тасдиқ белгисисиз сақланмайди');
      expect(svc.setups, isEmpty);

      await t.tap(_k('smpg_accept'));
      await t.pump();
      await t.tap(_k('smpg_submit'));
      await t.pumpAndSettle();
      expect(svc.setups.single, {
        'companyName': 'Алишер дўкони', 'regionId': 'xorazm', 'districtId': 'gurlan', 'address': 'Бозор кўчаси, 12-уй',
        'lat': 41.84, 'lng': 60.39, 'accept': true, 'offerVersion': 'partner-offer-v1',
      }, reason: 'СТИР, мақом, эгасининг исми, йўналишлар юборилмайди');
      expect(svc.registerCalls, 0);
      expect(done, 1);
    });

    testWidgets('«Шартларни ўқиш» — оферта матни (сервердан); сервер хатоси — экранда қолади', (t) async {
      _tall(t);
      final svc = _GrantSvc(failSetup: Exception('boom'));
      var done = 0;
      await _pumpSetup(t, _info(prefill: {'companyName': 'Алишер дўкони', ..._place}), svc, onDone: () async => done++);
      await t.tap(_k('smpg_terms'));
      await t.pumpAndSettle();
      expect(find.descendant(of: _k('smpr_offer_dialog'), matching: find.text('Ҳамкорлик шартлари: 1-банд.')), findsOneWidget);
      await t.tap(find.text(tr('ok')));
      await t.pumpAndSettle();
      await t.tap(_k('smpg_accept'));
      await t.pump();
      await t.tap(_k('smpg_submit'));
      await t.pumpAndSettle();
      expect(_text(t, 'smpg_error'), tr('smpr_err_generic'));
      expect(done, 0);
    });

    testWidgets('таҳрир (созлангандан кейин): йўналишлар фақат кўрсатилади, тасдиқ қайта сўралмайди, СТИР йўқ', (t) async {
      _tall(t);
      final svc = _GrantSvc(needsSetup: false, serverState: 'active');
      await _pumpSetup(
          t,
          _info(state: 'active', needsSetup: false, dirs: const ['food', 'perfume'], saved: {'companyName': 'Алишер дўкони', ..._place}),
          svc,
          onDone: () async {});
      expect(find.text(tr('smpr_title_edit')), findsOneWidget);
      expect(_k('smpg_hero'), findsNothing);
      expect(_k('smpg_accept'), findsNothing);
      expect(_k('smpr_stir'), findsNothing);
      expect(find.descendant(of: _k('smpg_dirs'), matching: find.text('Oziq-ovqat')), findsOneWidget);
      expect(find.descendant(of: _k('smpg_dirs'), matching: find.text('Parfyumeriya')), findsOneWidget);
      expect(find.descendant(of: _k('smpg_dirs'), matching: find.byType(InkWell)), findsNothing, reason: 'босиб бўлмайди');
      expect(find.text(tr('smpg_dirs_admin')), findsOneWidget);
      expect(_k('smpr_contract_row'), findsOneWidget);
      await t.enterText(_k('smpg_company'), 'Алишер савдо');
      await t.tap(_k('smpg_submit'));
      await t.pumpAndSettle();
      expect([svc.setups.single['companyName'], svc.setups.single['accept'], svc.setups.single['districtId']], ['Алишер савдо', false, 'gurlan']);
    });

    testWidgets('катта шрифт 2.0, 360×800: тошмайди (3 тил; хатолар кўринганда ҳам)', (t) async {
      _tall(t, const Size(360, 800));
      for (final lang in ['uz_Latn', 'uz_Cyrl', 'ru']) {
        final svc = _GrantSvc();
        await _pumpSetup(t, _info(), svc, scale: 2, lang: lang, onDone: () async {}, onMarketForm: () {});
        expect(t.takeException(), isNull, reason: lang);
        await t.ensureVisible(_k('smpg_submit'));
        await t.pumpAndSettle();
        await t.tap(_k('smpg_submit'));
        await t.pumpAndSettle();
        expect(_k('smpg_err_offer'), findsOneWidget, reason: lang);
        await t.ensureVisible(_k('smpg_market_form'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '$lang — хатолар билан');
        // Таҳрир кўриниши (йўналишлар + «Шартнома» қатори).
        await _pumpSetup(
            t,
            _info(state: 'active', needsSetup: false, dirs: const ['food', 'household_chem', 'home_goods'], saved: {'companyName': 'Алишер дўкони', ..._place}),
            svc,
            scale: 2,
            lang: lang,
            onDone: () async {});
        await t.ensureVisible(_k('smpg_submit'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '$lang — таҳрир');
        await t.pumpWidget(const SizedBox());
      }
    });
  });

  group('needsSetup йўналтириш', () {
    testWidgets('кабинет: рўйхатдан ўтиш картаси ўрнида қисқа созлаш; тайёр — кабинет фаол ва маҳсулот шакли очилади', (t) async {
      _tall(t, const Size(800, 2400));
      final svc = _GrantSvc();
      await t.pumpWidget(l10nApp(
          home: SmPartnerScreen(
        service: svc,
        loadTaxonomy: () async => kSmprTaxonomy,
        loadCatalog: (_) async => const [],
        loadFarmerGroups: () async => const {},
        geoRepository: FakeGeo(),
      )));
      await t.pumpAndSettle();
      expect(_k('smp_grant_setup'), findsOneWidget);
      expect(_k('smp_join_btn'), findsNothing, reason: 'тўлиқ шаклга йўл йўқ');
      expect(_k('smp_add'), findsNothing, reason: 'созлаш тугамагунча маҳсулот қўшилмайди');
      expect(find.text('Алишер дўкони'), findsOneWidget, reason: 'эски профилдан олдиндан');
      await t.tap(_k('smpg_accept'));
      await t.pump();
      await t.tap(_k('smpg_submit'));
      await t.pumpAndSettle();
      expect(svc.setups, hasLength(1));
      expect(_k('smp_grant_setup'), findsNothing);
      expect(_k('smp_partner_header'), findsOneWidget);
      expect(find.byType(SmPartnerOfferDialog), findsOneWidget, reason: 'дарҳол маҳсулот қўшади');
    });

    testWidgets('кабинет (созланган): СТИР эслатмаси ва мақом йўқ; «Таҳрир» — қисқа экран (тўлиқ шакл эмас)', (t) async {
      _tall(t);
      final svc = _GrantSvc(needsSetup: false, serverState: 'active');
      await svc.completeGrantSetup(
          companyName: 'Алишер дўкони', regionId: 'xorazm', districtId: 'gurlan', address: 'Бозор кўчаси, 12-уй',
          lat: 41.84, lng: 60.39, accept: true, offerVersion: 'partner-offer-v1');
      await t.pumpWidget(l10nApp(
          home: SmPartnerScreen(service: svc, loadTaxonomy: () async => kSmprTaxonomy, geoRepository: FakeGeo())));
      await t.pumpAndSettle();
      expect(_k('smp_partner_header'), findsOneWidget);
      expect(_k('smp_stir_missing'), findsNothing, reason: 'СТИР сўралмайди');
      expect(find.descendant(of: _k('smp_partner_header'), matching: find.textContaining('smpr_legal_')), findsNothing);
      expect(find.descendant(of: _k('smp_partner_header'), matching: find.text('Oziq-ovqat')), findsOneWidget);
      await t.tap(_k('smp_edit_profile'));
      await t.pumpAndSettle();
      expect(find.byType(SmGrantSetupScreen), findsOneWidget);
      expect(find.byType(SmPartnerRegisterScreen), findsNothing);
      expect(_k('smpr_stir'), findsNothing);
    });

    testWidgets('эски жавоб (grant йўқ, offer_update) — кабинет аввалгидек: рўйхатдан ўтиш картаси', (t) async {
      await t.pumpWidget(l10nApp(
          home: SmPartnerScreen(service: FakeSmPartnerService(state: 'offer_update'), loadTaxonomy: () async => kSmprTaxonomy)));
      await t.pumpAndSettle();
      expect(_k('smp_join_btn'), findsOneWidget);
      expect(_k('smp_grant_setup'), findsNothing);
    });

    testWidgets('рўйхатдан ўтиш экрани: админ рухсат берган ҳамкорга — қисқа созлаш (СТИР, мақом йўқ)', (t) async {
      _tall(t);
      final svc = _GrantSvc();
      await t.pumpWidget(l10nApp(
          home: SmPartnerRegisterScreen(service: svc, loadTaxonomy: () async => kSmprTaxonomy, geoRepository: FakeGeo(), openCabinet: false)));
      await t.pumpAndSettle();
      expect(find.byType(SmGrantSetupForm), findsOneWidget);
      for (final k in ['smpr_stir', 'smpr_owner', 'smpr_legal_yatt', 'smpr_submit']) {
        expect(_k(k), findsNothing, reason: k);
      }
    });

    Future<({List<Widget> market, List<SmPartnerRegInfo> cached})> openQuick(WidgetTester t, _GrantSvc svc, {String? market}) async {
      // Маҳсулот шакли мавжуд тестлардагидек кенг юзада (тест шрифти ҳар белгини 1em қилади).
      _tall(t, const Size(800, 2400));
      final pushedMarket = <Widget>[];
      final cached = <SmPartnerRegInfo>[];
      await t.pumpWidget(l10nApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              key: const ValueKey('go'),
              onPressed: () => Navigator.push<bool>(
                ctx,
                MaterialPageRoute(
                  builder: (_) => SmPartnerQuickAddScreen(
                    market: market,
                    marketForm: market == null
                        ? null
                        : (title) {
                            final w = Scaffold(key: const ValueKey('market_form'), body: Text('market:$title'));
                            pushedMarket.add(w);
                            return w;
                          },
                    service: svc,
                    loadTaxonomy: () async => kSmprTaxonomy,
                    loadFarmerGroups: () async => const {},
                    loadCatalog: () async => const [],
                    addPhotos: () async => ['https://x/p.jpg'],
                    loadCachedRegistration: () async => null,
                    saveCachedRegistration: (r) async => cached.add(r),
                    geoRepository: FakeGeo(),
                  ),
                ),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ));
      await t.tap(_k('go'));
      await t.pumpAndSettle();
      return (market: pushedMarket, cached: cached);
    }

    testWidgets('тез қўшиш: шакл ўрнида қисқа созлаш; тайёр — ҳолат сервердан қайта ва маҳсулот шакли', (t) async {
      final svc = _GrantSvc();
      final r = await openQuick(t, svc);
      expect(_k('smp_quick_setup'), findsOneWidget);
      expect(find.byType(SmPartnerOfferDialog), findsNothing);
      expect(r.cached.single.isActive, isFalse, reason: 'кешга «фаол» деб берилмайди');
      await t.tap(_k('smpg_accept'));
      await t.pump();
      await t.tap(_k('smpg_submit'));
      await t.pumpAndSettle();
      expect(svc.setups, hasLength(1));
      expect(svc.regCalls, 2, reason: 'созлашдан кейин ҳолат сервердан янгидан');
      expect(_k('smp_quick_setup'), findsNothing);
      expect(find.byType(SmPartnerOfferDialog), findsOneWidget, reason: 'келган жойига давом — маҳсулот шакли');
      expect(r.cached.last.isActive, isTrue);
    });

    testWidgets('бозор «+»и: йўналиши берилган — қисқа созлаш (бозор шаклига йўл бор); берилмаган — бозор шакли', (t) async {
      final svc = _GrantSvc();
      final r = await openQuick(t, svc, market: 'farm');
      expect(_k('smp_quick_setup'), findsOneWidget);
      expect(r.market, isEmpty);
      await t.tap(_k('smpg_market_form'));
      await t.pumpAndSettle();
      expect(_k('market_form'), findsOneWidget, reason: 'созламасдан ҳам бозорга эълон бериш тўсилмайди');
      expect(svc.setups, isEmpty);

      await t.pumpWidget(const SizedBox());
      final other = _GrantSvc(dirs: const ['household_chem']);
      await openQuick(t, other, market: 'farm');
      expect(_k('smp_quick_setup'), findsNothing);
      expect(_k('market_form'), findsOneWidget, reason: 'бу бозор йўналиши берилмаган — аввалгидек бозор шакли');
    });

    testWidgets('openNewProduct: «созлаш кутилмоқда» белгиси — тез йўл (ҳолат сервердан сўралади); эски offer_update — бозор шакли', (t) async {
      Future<({Widget screen, int regCalls})> run(String state) async {
        final pushed = <Widget>[];
        var regCalls = 0;
        await t.pumpWidget(MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => openNewProduct(
                  context,
                  market: 'farm',
                  ownPhone: () async => '998901111111',
                  loadName: (_) async => 'Дўкон',
                  push: (s) async => pushed.add(s),
                  smPartnerState: () async => state,
                  smCachedRegistration: (_) async => null,
                  smRegistration: (_) async {
                    regCalls++;
                    return _info();
                  },
                ),
                child: const Text('go'),
              ),
            ),
          ),
        ));
        await t.tap(find.text('go'));
        await t.pumpAndSettle();
        return (screen: pushed.single, regCalls: regCalls);
      }

      final setup = await run(kSmPartnerSetupHint);
      expect(setup.screen, isA<SmPartnerQuickAddScreen>());
      expect((setup.screen as SmPartnerQuickAddScreen).market, 'farm');
      expect((setup.screen as SmPartnerQuickAddScreen).registration, isNotNull);
      expect(setup.regCalls, 1);
      final old = await run('offer_update');
      expect(old.screen, isA<BusinessProductFormScreen>());
      expect(old.regCalls, 0, reason: 'ортиқча сервер чақируви йўқ');
    });
  });
}
