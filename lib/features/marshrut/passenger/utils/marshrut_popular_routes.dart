import '../models/marshrut_route_pair.dart';

/// Mashhur marshrut yo'nalishlari (statik ro'yxat, backend kerak emas).
///
/// Аудит M5 (2026-12-07): рўйхат фақат ГУРЛАН учун ёзилган (манзиллар `GurlanPlaces` дан), лекин ҳар қандай ҳудуддаги
/// фойдаланувчига кўрсатиларди (Тошкентдаги одамга «Гурлан бозори → Урганч»). Энди тезкор йўналишлар фақат
/// фойдаланувчининг ФАОЛ ҳудуди шу туман бўлса берилади; бошқа ҳудуд учун йўналиш ўйлаб топилмайди — бўш.
class MarshrutPopularRoutes {
  MarshrutPopularRoutes._();

  /// Рўйхат тегишли туман — `geo_districts` ID'си (серверда ҳам шу: `functions/index.js` Гурлан МФЙ қидирув
  /// ёзувлари `geo.districtId: 'gurlan'`).
  static const String districtId = 'gurlan';

  static const List<MarshrutRoutePair> routes = [
    MarshrutRoutePair(from: 'Гурлан бозори', to: 'Урганч'),
    MarshrutRoutePair(from: 'Гурлан автовокзали', to: 'Хива'),
    MarshrutRoutePair(from: 'Обод МФЙ', to: 'Гурлан бозори'),
    MarshrutRoutePair(from: 'Гурлан бозори', to: 'Нукус'),
  ];

  /// Фаол ҳудуд тумани [activeDistrictId] учун тезкор йўналишлар; бошқа/номаълум туман — бўш.
  static List<MarshrutRoutePair> forDistrict(String activeDistrictId) =>
      activeDistrictId.trim() == districtId ? routes : const [];
}
