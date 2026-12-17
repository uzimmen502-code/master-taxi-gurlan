// AVA LOGISTICS — кузатув занжири (эга 2026-12-17, CONFIRMED).
//
// Сервер шартномаси (`functions_demand/api/logistics.js` → `shipmentChainView`):
//   `getShipmentTracking({shipmentId})`      → `{shipmentId, trackingNumber, status, legCount, legs}`
//   `listIncomingParcels({shipmentId})`      → `parcels[0].legs` (фақат битта посилка режимида)
// Ҳар LEG: `{legId, legIndex, isLast, status, step, courier{name, carModel, carColor, carPlate,
// vehicleType}|null, phone (12 хонали ёки null), canCall, assignedAt, pickedUpAt, completedAt}`.
//
// Телефон ФАҚАТ жўнатувчи / боғланган қабул қилувчи / админга келади (рухсат серверда).
// «Қўнғироқ» тугмаси — сервер `canCall` (курьер ҳозир шу LEG'да: бириктирилган … топширгунча)
// ВА ҳақиқий рақам бўлганда (44-банд: қоида серверда, илова фақат кўрсатади).
//
// Соф Dart (Firestore типлари йўқ) — плагинсиз тестланади.

import '../../demand_offer/domain/demand.dart' show asDemandMap, parseDemandDate, toDemandInt;

/// LEG ҳолати → мижозга содда қадам (сервер `LEG_STEP`). Номаълум қиймат — [unknown].
enum TrackingStep {
  waiting,
  searching,
  assigned,
  pickedUp,
  done,
  cancelled,
  problem,
  unknown;

  static TrackingStep parse(Object? v) {
    switch (v?.toString()) {
      case 'waiting':
        return TrackingStep.waiting;
      case 'searching':
        return TrackingStep.searching;
      case 'assigned':
        return TrackingStep.assigned;
      case 'picked_up':
        return TrackingStep.pickedUp;
      case 'done':
        return TrackingStep.done;
      case 'cancelled':
        return TrackingStep.cancelled;
      case 'problem':
        return TrackingStep.problem;
      default:
        return TrackingStep.unknown;
    }
  }

  /// Матн калити: `logistics_track_step_<wire>`.
  String get l10nKey {
    switch (this) {
      case TrackingStep.pickedUp:
        return 'logistics_track_step_picked_up';
      default:
        return 'logistics_track_step_$name';
    }
  }
}

/// LEG курьерининг ошкора маълумоти (сервер `courierPublicOf`): исм ва машина.
class TrackingCourier {
  const TrackingCourier({
    this.name = '',
    this.carModel = '',
    this.carColor = '',
    this.carPlate = '',
    this.vehicleType = '',
  });

  final String name;
  final String carModel;
  final String carColor;
  final String carPlate;
  final String vehicleType;

  /// «Cobalt, оқ» — модель ва ранг (бўшлари ташлаб юборилади).
  String get carLabel => [carModel, carColor].where((s) => s.trim().isNotEmpty).join(', ');

  static TrackingCourier? fromMap(Object? raw) {
    final m = asDemandMap(raw);
    if (m == null) return null;
    String s(String k) => (m[k] ?? '').toString().trim();
    return TrackingCourier(
      name: s('name'),
      carModel: s('carModel'),
      carColor: s('carColor'),
      carPlate: s('carPlate'),
      vehicleType: s('vehicleType'),
    );
  }
}

/// Занжирнинг битта бўлаги (мижоз учун — «N-курьер»; LEG сўзи кўрсатилмайди, 45-банд).
class TrackingLeg {
  const TrackingLeg({
    required this.legId,
    required this.legIndex,
    required this.isLast,
    required this.status,
    required this.step,
    this.courier,
    this.phone,
    this.canCall = false,
    this.assignedAt,
    this.pickedUpAt,
    this.completedAt,
  });

  final String legId;
  final int legIndex;
  final bool isLast;

  /// Сервер LEG ҳолати (ички; UI [step] бўйича матн танлайди).
  final String status;
  final TrackingStep step;
  final TrackingCourier? courier;

  /// 12 хонали канон рақам (`998XXXXXXXXX`) ёки `null` (курьер йўқ / рухсат йўқ).
  final String? phone;

  /// Сервер: курьер ҲОЗИР шу LEG'да (бириктирилган … топширгунча/етказгунча).
  final bool canCall;
  final DateTime? assignedAt;
  final DateTime? pickedUpAt;
  final DateTime? completedAt;

  /// Рақам кўрсатишга яроқлими (12 рақам, `998` билан). Бошқа шакл — кўрсатилмайди.
  bool get hasPhone {
    final p = phone;
    return p != null && RegExp(r'^998\d{9}$').hasMatch(p);
  }

  /// «Қўнғироқ» тугмаси: сервер рухсат берган ([canCall]) ВА рақам ҳақиқий.
  bool get showCall => canCall && hasPhone;

  factory TrackingLeg.fromMap(Map<String, dynamic> m) {
    final phone = m['phone']?.toString().replaceAll(RegExp(r'\D'), '');
    return TrackingLeg(
      legId: (m['legId'] ?? '').toString(),
      legIndex: toDemandInt(m['legIndex']) ?? 0,
      isLast: m['isLast'] == true,
      status: (m['status'] ?? '').toString(),
      step: TrackingStep.parse(m['step']),
      courier: TrackingCourier.fromMap(m['courier']),
      phone: phone == null || phone.isEmpty ? null : phone,
      canCall: m['canCall'] == true,
      assignedAt: parseDemandDate(m['assignedAt']),
      pickedUpAt: parseDemandDate(m['pickedUpAt']),
      completedAt: parseDemandDate(m['completedAt']),
    );
  }

  /// `legs` массиви → тартибланган рўйхат (`legIndex` бўйича). Нотўғри элемент ташлаб юборилади.
  static List<TrackingLeg> listFrom(Object? raw) {
    if (raw is! List) return const [];
    final out = <TrackingLeg>[
      for (final e in raw)
        if (asDemandMap(e) != null) TrackingLeg.fromMap(asDemandMap(e)!),
    ];
    out.sort((a, b) => a.legIndex.compareTo(b.legIndex));
    return out;
  }
}

/// `getShipmentTracking` жавоби.
class ShipmentTracking {
  const ShipmentTracking({
    required this.shipmentId,
    required this.trackingNumber,
    required this.status,
    required this.legs,
  });

  final String shipmentId;
  final String trackingNumber;
  final String status;
  final List<TrackingLeg> legs;

  factory ShipmentTracking.fromMap(Map<String, dynamic> m) => ShipmentTracking(
        shipmentId: (m['shipmentId'] ?? '').toString(),
        trackingNumber: (m['trackingNumber'] ?? '').toString(),
        status: (m['status'] ?? '').toString(),
        legs: TrackingLeg.listFrom(m['legs']),
      );
}
