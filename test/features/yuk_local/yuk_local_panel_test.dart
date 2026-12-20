import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/yuk_intercity/models/yuk_listing.dart';
import 'package:ava_gurlan/features/yuk_local/models/yuk_local_driver.dart';
import 'package:ava_gurlan/features/yuk_local/repositories/yuk_local_drivers_repository.dart';
import 'package:ava_gurlan/features/yuk_local/screens/yuk_local_nearby_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// «Туман ичида юк» модернизацияси (эга 2026-12-20): сегмент, тур фильтри,
/// бўш ҳолатлар, намуна яширилиши, меҳмон, «Юким бор» рўйхати.
const _me = '998901112233';
final _noon = DateTime(2026, 12, 20, 12, 0);

class _FakeRepo implements YukLocalDriversRepository {
  _FakeRepo({this.drivers = const [], this.cargo = const [], this.myCargo = const [], this.mine = const []});

  final List<YukLocalDriver> drivers;
  final List<YukListing> cargo;
  final List<YukListing> myCargo;
  final List<YukLocalDriver> mine;
  int publicCalls = 0;
  int watchCalls = 0;

  @override
  Stream<List<YukLocalDriver>> watchScoped(GeoScope scope, {int limit = 200}) {
    watchCalls++;
    return Stream.value(drivers);
  }

  @override
  Stream<List<YukLocalDriver>> watchMine(String ownerId) => Stream.value(mine);

  @override
  Stream<List<YukListing>> watchMyCargo(String ownerId) => Stream.value(myCargo);

  @override
  Stream<List<YukListing>> watchCargoScoped(GeoScope scope, {int limit = 200}) => Stream.value(cargo);

  @override
  Future<List<YukLocalDriver>> listPublic(GeoScope scope) async {
    publicCalls++;
    // Сервер ПИИсиз қайтаради — тестда ҳам телефон/эга бўш.
    return [
      for (final d in drivers)
        YukLocalDriver.fromFirestore(d.id, {
          'vehicleType': d.vehicleType,
          'ownerId': '',
          'capacityKg': d.capacityKg,
          'lat': d.lat,
          'lng': d.lng,
          'workStartMinutes': d.workStartMinutes,
          'workEndMinutes': d.workEndMinutes,
          'loadStatus': d.loadStatus.wire,
        }),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

YukLocalDriver _d(
  String id, {
  String type = 'gazel',
  String owner = '998907770000',
  YukLocalLoadStatus status = YukLocalLoadStatus.empty,
  int start = 0,
  int end = 1440,
  bool demo = false,
}) =>
    YukLocalDriver(
      id: id,
      ownerId: owner,
      ownerName: 'Ali',
      phone: '+$owner',
      vehicleType: type,
      plateNumber: '90A$id',
      capacityKg: 800,
      bodyLengthM: 0,
      bodyWidthM: 0,
      bodyHeightM: 0,
      acceptRadiusKm: 20,
      loadStatus: status,
      lat: 41.85,
      lng: 60.40,
      locationLabel: '',
      workStartMinutes: start,
      workEndMinutes: end,
      expiresAt: DateTime(2027, 1, 1),
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 1),
      isDemo: demo,
    );

YukListing _cargo(String id, {String owner = '998905550000', DateTime? depart, DateTime? expires}) => YukListing(
      id: id,
      type: YukListingType.cargo,
      from: 'Бозор',
      to: 'Маҳалла',
      stops: const [],
      vehicleType: 'other',
      ownerId: owner,
      ownerName: 'Vali',
      phone: '+$owner',
      status: YukListingStatus.active,
      cargo: 'Ун $id',
      weightKg: 1000,
      createdAt: _noon,
      expiresAt: expires ?? _noon.add(const Duration(days: 4)),
      departDate: depart ?? _noon,
      fromLat: 41.85,
      fromLng: 60.40,
    );

Future<void> _pump(WidgetTester t, _FakeRepo repo, {String ownerId = _me, VoidCallback? onRegister}) async {
  await t.binding.setSurfaceSize(const Size(420, 2400));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: Scaffold(
      body: YukLocalNearbyPanel(
        ownerId: ownerId,
        ownerName: 'Me',
        ownerPhone: ownerId.isEmpty ? '' : '+$ownerId',
        repository: repo,
        debugCoords: (lat: 41.84, lng: 60.39),
        debugNow: _noon,
        onRegister: onRegister,
      ),
    ),
  ));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('сегмент: «Машина керак» / «Машинам бор»; доимий изоҳ йўқ', (t) async {
    await _pump(t, _FakeRepo(drivers: [_d('a')]));
    expect(find.byKey(const ValueKey('yuk_lc_seg_need')), findsOneWidget);
    expect(find.byKey(const ValueKey('yuk_lc_seg_have')), findsOneWidget);
    expect(find.byKey(const ValueKey('yuk_local_intro')), findsNothing);
    expect(find.byKey(const ValueKey('yuk_local_call_a')), findsOneWidget);
  });

  testWidgets('тур чипи бўйича фильтр; топилмаса — (в) «Бу турдаги машина топилмади»', (t) async {
    await _pump(t, _FakeRepo(drivers: [_d('a', type: 'labo'), _d('b', type: 'gazel')]));
    await t.ensureVisible(find.byKey(const ValueKey('yuk_lc_chip_labo')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('yuk_lc_chip_labo')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('yuk_local_call_a')), findsOneWidget);
    expect(find.byKey(const ValueKey('yuk_local_call_b')), findsNothing);
    await t.ensureVisible(find.byKey(const ValueKey('yuk_lc_chip_traktor')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('yuk_lc_chip_traktor')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('yuk_lc_empty_match')), findsOneWidget);
  });

  testWidgets('қидирув (эга 12-20 «қидирув бўлгани яхши»): давлат рақами; топилмаса — тозалаш', (t) async {
    await _pump(t, _FakeRepo(drivers: [_d('a1'), _d('b2', type: 'labo')]));
    expect(find.byKey(const ValueKey('yuk_lc_search')), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('yuk_lc_search')), '90ab2');
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('yuk_local_call_b2')), findsOneWidget);
    expect(find.byKey(const ValueKey('yuk_local_call_a1')), findsNothing);
    await t.enterText(find.byKey(const ValueKey('yuk_lc_search')), 'zzz');
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('yuk_lc_empty_search')), findsOneWidget);
    await t.tap(find.text('yuk_local_search_clear').last);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('yuk_local_call_a1')), findsOneWidget);
    expect(find.byKey(const ValueKey('yuk_local_call_b2')), findsOneWidget);
  });

  testWidgets('«Машинам бор»: юк матни бўйича қидирув; бўлим алмашса сўров тозаланади', (t) async {
    await _pump(t, _FakeRepo(drivers: [_d('a1')], cargo: [_cargo('un'), _cargo('sement')]));
    await t.enterText(find.byKey(const ValueKey('yuk_lc_search')), 'zzz');
    await t.tap(find.byKey(const ValueKey('yuk_lc_seg_have')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('yuk_lc_cargo_call_un')), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('yuk_lc_search')), 'sement');
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('yuk_lc_cargo_call_sement')), findsOneWidget);
    expect(find.byKey(const ValueKey('yuk_lc_cargo_call_un')), findsNothing);
  });

  testWidgets('«Ҳозир ишлаяпти» — банд машина яширилади', (t) async {
    await _pump(t, _FakeRepo(drivers: [_d('a'), _d('b', status: YukLocalLoadStatus.busy)]));
    expect(find.byKey(const ValueKey('yuk_local_call_b')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('yuk_lc_now_free')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('yuk_local_call_a')), findsOneWidget);
    expect(find.byKey(const ValueKey('yuk_local_call_b')), findsNothing);
  });

  testWidgets('(а) 0 эълон — «Туманингизда ҳали машина эълони йўқ» + вилоят + эгага ишора', (t) async {
    await _pump(t, _FakeRepo());
    expect(find.byKey(const ValueKey('yuk_lc_empty_none')), findsOneWidget);
    expect(find.text('yuk_lc_owner_hint'), findsOneWidget);
    // «Юким бор» доим таклиф қилинади.
    expect(find.byKey(const ValueKey('yuk_lc_cargo_cta')), findsOneWidget);
  });

  testWidgets('намуна (isDemo) рўйхатда ҳам, ҳисобда ҳам йўқ — бўш ҳолат (а)', (t) async {
    await _pump(t, _FakeRepo(drivers: [_d('demo', demo: true)]));
    expect(find.byKey(const ValueKey('yuk_local_call_demo')), findsNothing);
    expect(find.byKey(const ValueKey('yuk_lc_empty_none')), findsOneWidget);
  });

  testWidgets('(б) ҳаммаси иш вақтидан ташқари — «Ҳозир иш вақтида машина йўқ»', (t) async {
    await _pump(t, _FakeRepo(drivers: [_d('n', start: 7 * 60, end: 9 * 60)]));
    expect(find.byKey(const ValueKey('yuk_lc_empty_night')), findsOneWidget);
    expect(find.byKey(const ValueKey('yuk_local_call_n')), findsNothing);
  });

  testWidgets('ўз машина эълони «Машина керак»да йўқ, «Машинам бор»да бор', (t) async {
    final mine = _d('m', owner: _me);
    await _pump(t, _FakeRepo(drivers: [mine], mine: [mine]));
    expect(find.byKey(const ValueKey('yuk_local_call_m')), findsNothing);
    await t.tap(find.byKey(const ValueKey('yuk_lc_seg_have')));
    await t.pumpAndSettle();
    expect(find.text('yuk_lc_my_cars'), findsOneWidget);
    expect(find.byKey(const ValueKey('yuk_local_add_btn')), findsOneWidget);
  });

  testWidgets('«Машинам бор»: юк эълонлари; ўзиники, ўтган ва муддати тугагани йўқ', (t) async {
    final yesterday = _noon.subtract(const Duration(days: 1));
    await _pump(
      t,
      _FakeRepo(cargo: [
        _cargo('ok'),
        _cargo('own', owner: _me),
        _cargo('old', depart: yesterday),
        _cargo('exp', expires: _noon.subtract(const Duration(minutes: 1))),
      ]),
    );
    await t.tap(find.byKey(const ValueKey('yuk_lc_seg_have')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('yuk_lc_cargo_call_ok')), findsOneWidget);
    expect(find.byKey(const ValueKey('yuk_lc_cargo_call_own')), findsNothing);
    expect(find.byKey(const ValueKey('yuk_lc_cargo_call_old')), findsNothing);
    expect(find.byKey(const ValueKey('yuk_lc_cargo_call_exp')), findsNothing);
  });

  testWidgets('«Машина керак»: ўз юк эълонлари ўчириш тугмаси билан', (t) async {
    await _pump(t, _FakeRepo(myCargo: [_cargo('mc', owner: _me)]));
    expect(find.text('yuk_lc_my_cargo'), findsOneWidget);
    expect(find.byKey(const ValueKey('yuk_lc_cargo_delete_mc')), findsOneWidget);
  });

  group('меҳмон', () {
    testWidgets('рўйхатни кўради (сервердан, Firestore оқими йўқ); қўнғироқ — рўйхатдан ўтиш', (t) async {
      var asked = 0;
      final repo = _FakeRepo(drivers: [_d('g')]);
      await _pump(t, repo, ownerId: '', onRegister: () => asked++);
      expect(repo.publicCalls, greaterThan(0));
      expect(repo.watchCalls, 0);
      expect(find.byKey(const ValueKey('yuk_local_call_g')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('yuk_local_call_g')));
      await t.pumpAndSettle();
      expect(asked, 1);
      // Карта меҳмонга исм/рақам кўрсатмайди (сервер бермайди).
      expect(find.text('Ali · 90Ag'), findsNothing);
    });

    testWidgets('«Машинам бор» ва «Юким бор» — рўйхатдан ўтиш сўралади', (t) async {
      var asked = 0;
      await _pump(t, _FakeRepo(), ownerId: '', onRegister: () => asked++);
      await t.tap(find.byKey(const ValueKey('yuk_lc_cargo_cta')));
      await t.pumpAndSettle();
      expect(asked, 1);
      await t.tap(find.byKey(const ValueKey('yuk_lc_seg_have')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('yuk_local_guest_message')), findsOneWidget);
      expect(find.byKey(const ValueKey('yuk_local_add_btn')), findsNothing);
    });
  });
}
