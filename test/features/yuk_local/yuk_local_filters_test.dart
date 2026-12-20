import 'package:ava_gurlan/features/yuk_intercity/models/yuk_listing.dart';
import 'package:ava_gurlan/features/yuk_local/models/yuk_local_driver.dart';
import 'package:ava_gurlan/features/yuk_local/screens/yuk_local_cargo_sheet.dart';
import 'package:ava_gurlan/features/yuk_local/yuk_local_filters.dart';
import 'package:flutter_test/flutter_test.dart';

/// Эга 2026-12-20: тур чиплари, «Ҳозир ишлаяпти», бўш ҳолатлар (а/б/в), «Юким бор» шакли.
YukLocalDriver _d(String id,
        {String type = 'gazel',
        YukLocalLoadStatus status = YukLocalLoadStatus.empty,
        int start = 0,
        int end = 1440,
        String plate = '',
        String name = ''}) =>
    YukLocalDriver(
      id: id,
      ownerId: '99890$id',
      ownerName: name,
      phone: '',
      vehicleType: type,
      plateNumber: plate,
      capacityKg: 500,
      bodyLengthM: 0,
      bodyWidthM: 0,
      bodyHeightM: 0,
      acceptRadiusKm: 20,
      loadStatus: status,
      lat: 41.8,
      lng: 60.4,
      locationLabel: '',
      workStartMinutes: start,
      workEndMinutes: end,
      expiresAt: null,
      createdAt: null,
      updatedAt: null,
    );

YukLocalDriverRanked _r(YukLocalDriver d) =>
    YukLocalDriverRanked(driver: d, straightKm: 1, roadKm: 1.35, etaMinutes: 3, inRadius: true);

void main() {
  group('тур чиплари', () {
    test('аниқ турлар ўз чипида, қолганлари «Бошқа»', () {
      expect(yukLocalChipOf('moto'), YukLocalTypeChip.moto);
      expect(yukLocalChipOf('лабо'), YukLocalTypeChip.labo); // эски кириллча қиймат
      expect(yukLocalChipOf('isuzu'), YukLocalTypeChip.isuzu);
      expect(yukLocalChipOf('fura'), YukLocalTypeChip.other);
      expect(yukLocalChipOf('pickup'), YukLocalTypeChip.other);
      expect(yukLocalChipMatches(YukLocalTypeChip.all, 'fura'), isTrue);
      expect(yukLocalChipMatches(YukLocalTypeChip.gazel, 'labo'), isFalse);
    });

    test('шакл: «Бошқа» аввалги «бошқа» турни сақлайди, аниқ чип — ўз коди', () {
      expect(yukLocalVehicleForChip(YukLocalTypeChip.labo, previous: 'fura'), 'labo');
      expect(yukLocalVehicleForChip(YukLocalTypeChip.other, previous: 'fura'), 'fura');
      expect(yukLocalVehicleForChip(YukLocalTypeChip.other, previous: 'gazel'), 'other');
      expect(yukLocalVehicleForChip(YukLocalTypeChip.other), 'other');
    });
  });

  group('фильтр', () {
    final rows = [
      _r(_d('a', type: 'labo')),
      _r(_d('b', type: 'gazel', status: YukLocalLoadStatus.busy)),
      _r(_d('c', type: 'gazel')),
    ];
    test('тур бўйича', () {
      expect(YukLocalListFilter.apply(rows, chip: YukLocalTypeChip.gazel).map((r) => r.driver.id), ['b', 'c']);
    });
    test('«Ҳозир ишлаяпти» — банд яширилади', () {
      expect(YukLocalListFilter.apply(rows, onlyFree: true).map((r) => r.driver.id), ['a', 'c']);
    });
  });

  group('матн қидируви (эга 2026-12-20 «юк ташишда қидирув бўлгани яхши-ку»)', () {
    final rows = [
      _r(_d('a', plate: '90 A 123 BC', name: 'Азамат', type: 'labo')),
      _r(_d('b', plate: '90 B 777 AA', name: 'Бахтиёр', type: 'isuzu')),
      _r(_d('c', type: 'samosval')), // меҳмон қатори: исм/рақамсиз
    ];
    String label(String code) => {'labo': 'Лабо', 'isuzu': 'Исузу', 'samosval': 'Самосвал'}[code] ?? code;

    test('бўш сўров — ҳаммаси', () {
      expect(YukLocalListFilter.apply(rows, query: '  ').length, 3);
    });
    test('давлат рақами бўлаги (бўшлиқсиз ҳам), исм, тур номи', () {
      expect(YukLocalListFilter.apply(rows, query: '123').map((r) => r.driver.id), ['a']);
      expect(YukLocalListFilter.apply(rows, query: 'b777').map((r) => r.driver.id), ['b']);
      expect(YukLocalListFilter.apply(rows, query: 'бахтиёр').map((r) => r.driver.id), ['b']);
      expect(YukLocalListFilter.apply(rows, query: 'самосвал', vehicleLabel: label).map((r) => r.driver.id), ['c']);
    });
    test('кирилл ↔ лотин: «azamat» кириллча исмни топади', () {
      expect(YukLocalListFilter.apply(rows, query: 'azamat').map((r) => r.driver.id), ['a']);
    });
    test('салбий: мос йўқ; чип + сўров бирга', () {
      expect(YukLocalListFilter.apply(rows, query: 'трактор', vehicleLabel: label), isEmpty);
      expect(YukLocalListFilter.apply(rows, chip: YukLocalTypeChip.labo, query: 'бахтиёр'), isEmpty);
    });
    test('бўш ҳолат: сўров бўйича йўқ — noSearchMatch, сўровсиз — noMatch', () {
      expect(YukLocalListFilter.resolve(workingCount: 2, visibleCount: 0, offHours: const [], searching: true).kind,
          YukLocalEmptyKind.noSearchMatch);
      expect(YukLocalListFilter.resolve(workingCount: 0, visibleCount: 0, offHours: const [], searching: true).kind,
          YukLocalEmptyKind.noListings);
    });
    test('«Юким бор»: юк матни ва қаерга бўйича', () {
      final l = YukListing(
        id: 'x',
        type: YukListingType.cargo,
        from: 'Бозор',
        to: 'Қоровул маҳалла',
        stops: const [],
        vehicleType: '',
        ownerId: '998901112233',
        ownerName: '',
        phone: '',
        status: YukListingStatus.active,
        cargo: '20 қоп ун',
      );
      expect(yukLocalCargoMatchesQuery('ун', l), isTrue);
      expect(yukLocalCargoMatchesQuery('qorovul', l), isTrue);
      expect(yukLocalCargoMatchesQuery('', l), isTrue);
      expect(yukLocalCargoMatchesQuery('цемент', l), isFalse);
    });
  });

  group('бўш ҳолат', () {
    final noon = DateTime(2026, 12, 20, 12, 0);
    test('(а) доирада эълон йўқ', () {
      final s = YukLocalListFilter.resolve(workingCount: 0, visibleCount: 0, offHours: const [], now: noon);
      expect(s.kind, YukLocalEmptyKind.noListings);
    });
    test('(б) ҳаммаси иш вақтидан ташқари — энг эрта бошланиш', () {
      final s = YukLocalListFilter.resolve(
        workingCount: 0,
        visibleCount: 0,
        offHours: [_d('x', start: 7 * 60, end: 9 * 60), _d('y', start: 18 * 60, end: 23 * 60)],
        now: noon,
      );
      expect(s.kind, YukLocalEmptyKind.offHours);
      // 12:00 да: 18:00 — 6 соат, 07:00 — 19 соат кейин → 18:00.
      expect(s.nextStartMinutes, 18 * 60);
    });
    test('(б) чегара: кун ўтиши (23:00 да 07:00 энг яқин)', () {
      expect(
        YukLocalListFilter.nextStart([_d('x', start: 7 * 60), _d('y', start: 22 * 60)], now: DateTime(2026, 1, 1, 23)),
        7 * 60,
      );
    });
    test('(в) иш вақтидагилар бор, фильтр бўйича йўқ', () {
      final s = YukLocalListFilter.resolve(workingCount: 3, visibleCount: 0, offHours: const [], now: noon);
      expect(s.kind, YukLocalEmptyKind.noMatch);
    });
    test('рўйхат бўш эмас — none', () {
      expect(YukLocalListFilter.resolve(workingCount: 1, visibleCount: 1, offHours: const []).kind, YukLocalEmptyKind.none);
    });
  });

  group('«Юким бор» шакли', () {
    const from = (lat: 41.85, lng: 60.39, label: 'Бозор');
    test('тўғри киритма — хато йўқ', () {
      expect(validateYukLocalCargoForm(cargo: '20 қоп ун', weight: '1000', from: from, to: 'Маҳалла'), isNull);
    });
    test('салбий: бўш юк, 0 кг, жойсиз, қаергасиз', () {
      expect(validateYukLocalCargoForm(cargo: ' ', weight: '10', from: from, to: 'x'), 'yuk_lc_err_cargo');
      expect(validateYukLocalCargoForm(cargo: 'ун', weight: '0', from: from, to: 'x'), 'yuk_lc_err_weight');
      expect(validateYukLocalCargoForm(cargo: 'ун', weight: '10', from: null, to: 'x'), 'yuk_lc_err_from');
      expect(validateYukLocalCargoForm(cargo: 'ун', weight: '10', from: from, to: ''), 'yuk_lc_err_to');
    });
    test('чегара: 100000 кг — ok, 100001 — йўқ (сервер билан бир хил)', () {
      expect(validateYukLocalCargoForm(cargo: 'ун', weight: '100000', from: from, to: 'x'), isNull);
      expect(validateYukLocalCargoForm(cargo: 'ун', weight: '100001', from: from, to: 'x'), 'yuk_lc_err_weight');
    });
  });
}
