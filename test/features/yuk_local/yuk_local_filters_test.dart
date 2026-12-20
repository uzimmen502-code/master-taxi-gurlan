import 'package:ava_gurlan/features/yuk_local/models/yuk_local_driver.dart';
import 'package:ava_gurlan/features/yuk_local/screens/yuk_local_cargo_sheet.dart';
import 'package:ava_gurlan/features/yuk_local/yuk_local_filters.dart';
import 'package:flutter_test/flutter_test.dart';

/// Эга 2026-12-20: тур чиплари, «Ҳозир ишлаяпти», бўш ҳолатлар (а/б/в), «Юким бор» шакли.
YukLocalDriver _d(String id, {String type = 'gazel', YukLocalLoadStatus status = YukLocalLoadStatus.empty, int start = 0, int end = 1440}) =>
    YukLocalDriver(
      id: id,
      ownerId: '99890$id',
      ownerName: '',
      phone: '',
      vehicleType: type,
      plateNumber: '',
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
