/// Туман бўйича ЖОНСИЗ харита расми метаданоти — `district_static_maps/{kind}_{districtId}`
/// (эга 2026-12-06: «сервер ҳар туман учун кунига бир марта харита расмини тайёрлайди, бош экран
/// кешланган расмни кўрсатади»).
///
/// Ёзувчи — фақат сервер (`districtStaticMapsDaily`, functions/district_static_maps.js); клиент
/// фақат ўқийди (firestore.rules: кирган фойдаланувчи). Расмнинг ўзи Storage'да — [imageUrl]
/// токенли юклаб олиш ҳаволаси (ҳавола ўзгармайди, мазмун ўзгарса [signature] ўзгаради).
class DistrictStaticMap {
  const DistrictStaticMap({
    required this.kind,
    required this.districtId,
    required this.imageUrl,
    required this.itemCount,
    required this.markerCount,
    required this.signature,
  });

  /// Ҳозир фақат `realty` (EV — серверда туман майдони йўқ).
  static const kindRealty = 'realty';

  final String kind;
  final String districtId;
  final String imageUrl;

  /// Тумандаги жонли объектлар сони (пин чегарасидан олдин).
  final int itemCount;

  /// Расмдаги пин сони (кўпи билан 60).
  final int markerCount;
  final String signature;

  /// Расм бор — сервер тўлдирган ҳавола ва камида битта пин. Туман бўшаса сервер ҳаволани
  /// бўшатади (`imageUrl: ''`).
  bool get hasImage => imageUrl.startsWith('https://') && markerCount > 0;

  /// `CachedNetworkImage` кеш калити: ҳавола бир хил қолади, янги расм — янги [signature].
  String get cacheKey => 'dsm_${kind}_${districtId}_$signature';

  static String docIdFor(String kind, String districtId) => '${kind}_$districtId';

  factory DistrictStaticMap.fromMap(Map<String, dynamic> d) => DistrictStaticMap(
        kind: (d['kind'] as String?) ?? '',
        districtId: (d['districtId'] as String?) ?? '',
        imageUrl: (d['imageUrl'] as String?) ?? '',
        itemCount: (d['itemCount'] as num?)?.toInt() ?? 0,
        markerCount: (d['markerCount'] as num?)?.toInt() ?? 0,
        signature: (d['signature'] as String?) ?? '',
      );
}
