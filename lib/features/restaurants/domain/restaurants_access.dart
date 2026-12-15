// «Кафе-Ресторан» модулига кириш дарвозаси — БИТТА манба (бош экран
// бўлими ва курьер панели баннери шуни ишлатади, 7-қоида):
//   модул очиқ (`isOpenable`)            → ҳамма;
//   «Тез кунда»/«Ҳамкорлик» (`isVisible`) → фақат INTERNAL синовчи
//                                           (сервер `getRestaurantsAccess`);
//   яширин                                → йўқ.

import '../../../core/service_config_holder.dart';

const kRestaurantsModuleId = 'restaurants';

/// INTERNAL босқичдаги бронь ва бўлимлар кўриниши — СЕРВЕР ҳисоблайди (махфийлик 2-қисм S3, эга 2026-12-15;
/// шартнома `docs/privacy2_contract.md` §4.4): `getRestaurantsAccess({features: true})` → `{bookings, sections}`.
/// Илова синовчилар рўйхатини (`settings/*.testerIds`) ЎҚИМАЙДИ. Меҳмон/хато — [none] (ёпиқ томон).
class RestaurantTesterAccess {
  const RestaurantTesterAccess({this.bookings = false, this.sections = const {}});

  static const none = RestaurantTesterAccess();

  /// INTERNAL бронь шу фойдаланувчига очиқми.
  final bool bookings;

  /// Шу фойдаланувчига кўринадиган бўлим калитлари (сервер ҳисоблаган).
  final Set<String> sections;

  factory RestaurantTesterAccess.fromMap(Map<String, dynamic> d) => RestaurantTesterAccess(
        bookings: d['bookings'] == true,
        sections: {
          if (d['sections'] is List)
            for (final s in d['sections'] as List)
              if (s is String && s.isNotEmpty) s,
        },
      );
}

/// `accessCheck` — сервер синовчи текшируви ([RestaurantsRepository.hasAccess]);
/// фақат модул кўриниб, лекин очиқ бўлмаганда чақирилади.
Future<bool> resolveRestaurantsAccess({
  required Future<bool> Function() accessCheck,
}) async {
  if (ServiceConfigHolder.isOpenable(kRestaurantsModuleId)) return true;
  if (!ServiceConfigHolder.isVisible(kRestaurantsModuleId)) return false;
  return accessCheck();
}
