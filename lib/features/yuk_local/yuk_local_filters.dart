import '../yuk_shared/yuk_vehicle_types.dart';
import 'models/yuk_local_driver.dart';

/// «Туман ичида юк» — машина тури чиплари (эга 2026-12-20, тасдиқланган намуна).
///
/// Чип = мавжуд турлар рўйхатидан ([kYukVehicleTypes]) АЙНАН шу код; рўйхатда
/// алоҳида чипи йўқ қолган турлар (fura, bort, pickup…) — «Бошқа». Тур коди
/// Firestore'да ўзгармайди — бу фақат кўрсатиш/фильтр гуруҳи.
enum YukLocalTypeChip { all, moto, labo, gazel, isuzu, samosval, traktor, other }

const Map<YukLocalTypeChip, String> _chipCode = {
  YukLocalTypeChip.moto: 'moto',
  YukLocalTypeChip.labo: 'labo',
  YukLocalTypeChip.gazel: 'gazel',
  YukLocalTypeChip.isuzu: 'isuzu',
  YukLocalTypeChip.samosval: 'samosval',
  YukLocalTypeChip.traktor: 'traktor',
};

/// Эълон шаклидаги танлов (Ҳаммаси йўқ).
const List<YukLocalTypeChip> kYukLocalFormChips = [
  YukLocalTypeChip.moto,
  YukLocalTypeChip.labo,
  YukLocalTypeChip.gazel,
  YukLocalTypeChip.isuzu,
  YukLocalTypeChip.samosval,
  YukLocalTypeChip.traktor,
  YukLocalTypeChip.other,
];

String yukLocalChipLabelKey(YukLocalTypeChip c) => 'yuk_lc_chip_${c.name}';

/// Машина тури коди қайси чипга тушади.
YukLocalTypeChip yukLocalChipOf(String vehicleType) {
  final code = normalizeYukVehicleType(vehicleType);
  for (final e in _chipCode.entries) {
    if (e.value == code) return e.key;
  }
  return YukLocalTypeChip.other;
}

bool yukLocalChipMatches(YukLocalTypeChip chip, String vehicleType) =>
    chip == YukLocalTypeChip.all || yukLocalChipOf(vehicleType) == chip;

/// Шаклда чип танланганда ёзиладиган код. «Бошқа» танланса ва аввалги код
/// ҳам «Бошқа» гуруҳида бўлса (масалан `fura`) — аввалгиси сақланади.
String yukLocalVehicleForChip(YukLocalTypeChip chip, {String previous = ''}) {
  final code = _chipCode[chip];
  if (code != null) return code;
  final prev = previous.trim().isEmpty ? '' : normalizeYukVehicleType(previous);
  if (prev.isNotEmpty && yukLocalChipOf(prev) == YukLocalTypeChip.other) return prev;
  return 'other';
}

/// Рўйхат бўш бўлганда қайси хабар (эга 2026-12-20, 2-банд).
enum YukLocalEmptyKind {
  /// Рўйхат бўш эмас.
  none,

  /// (а) Доирада умуман машина эълони йўқ.
  noListings,

  /// (б) Эълонлар бор, лекин ҳаммаси иш вақтидан ташқари (яширилган).
  offHours,

  /// (в) Иш вақтидагилар бор, танланган тур / «Ҳозир ишлаяпти» бўйича йўқ.
  noMatch,
}

class YukLocalEmptyState {
  const YukLocalEmptyState(this.kind, {this.nextStartMinutes});

  final YukLocalEmptyKind kind;

  /// [YukLocalEmptyKind.offHours]: энг эрта иш бошланиши (кун бошидан дақиқа),
  /// маълум бўлмаса `null`.
  final int? nextStartMinutes;
}

/// Рўйхат фильтри ва бўш ҳолат — соф мантиқ (тест қилинади).
class YukLocalListFilter {
  YukLocalListFilter._();

  /// [working] — иш вақтидаги (сараланган) машиналар; чип ва «Ҳозир ишлаяпти»
  /// (= «Бўш», банд эмас — тасдиқланган намуна) бўйича.
  static List<YukLocalDriverRanked> apply(
    List<YukLocalDriverRanked> working, {
    YukLocalTypeChip chip = YukLocalTypeChip.all,
    bool onlyFree = false,
  }) {
    return working
        .where((r) => yukLocalChipMatches(chip, r.driver.vehicleType))
        .where((r) => !onlyFree || r.driver.loadStatus == YukLocalLoadStatus.empty)
        .toList();
  }

  /// [workingCount] — иш вақтидагилар (фильтргача); [offHours] — шу доирадаги,
  /// фақат иш вақти сабабли яширилганлар; [visibleCount] — фильтрдан кейин.
  static YukLocalEmptyState resolve({
    required int workingCount,
    required int visibleCount,
    required List<YukLocalDriver> offHours,
    DateTime? now,
  }) {
    if (visibleCount > 0) return const YukLocalEmptyState(YukLocalEmptyKind.none);
    if (workingCount > 0) return const YukLocalEmptyState(YukLocalEmptyKind.noMatch);
    if (offHours.isEmpty) return const YukLocalEmptyState(YukLocalEmptyKind.noListings);
    return YukLocalEmptyState(
      YukLocalEmptyKind.offHours,
      nextStartMinutes: nextStart(offHours, now: now),
    );
  }

  /// Ҳозирдан кейин энг тез иш бошлайдиган машинанинг бошланиш вақти.
  static int? nextStart(List<YukLocalDriver> drivers, {DateTime? now}) {
    final t = now ?? DateTime.now();
    final m = t.hour * 60 + t.minute;
    int? best;
    int? bestWait;
    for (final d in drivers) {
      final start = d.workStartMinutes.clamp(0, 24 * 60 - 1);
      final wait = (start - m + 24 * 60) % (24 * 60);
      if (bestWait == null || wait < bestWait) {
        bestWait = wait;
        best = start;
      }
    }
    return best;
  }
}
