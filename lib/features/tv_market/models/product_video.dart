/// Маҳсулот ҳужжатидаги видео белгиси (эга 2026-12-07): сервер `platform_products`, `tv_shop_items`,
/// `wholesale_products` ҳужжатларига `video: {clipId, posterUrl, seconds}` ни ёзади (клиент ЁЗМАЙДИ),
/// ҳамкор рўйхати (`partnerListSupermarketOffers`) ҳам шу шаклда қайтаради. Каталог карточкаси клипни
/// алоҳида ўқимасдан белгини шундан кўрсатади (N+1 йўқ).
class ProductVideoRef {
  const ProductVideoRef({required this.clipId, this.posterUrl = '', this.seconds = 0});

  final String clipId;
  final String posterUrl;

  /// Сервер ўлчаган давомийлик, бутун сония: 0 = номаълум, акс ҳолда 1..10.
  final int seconds;

  /// `clipId` йўқ/бўш ёки шакл нотўғри бўлса — `null` (белги кўрсатилмайди).
  static ProductVideoRef? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['clipId'];
    if (id is! String || id.trim().isEmpty) return null;
    final poster = raw['posterUrl'];
    final s = raw['seconds'];
    final secs = s is num ? s.round() : 0;
    return ProductVideoRef(
      clipId: id.trim(),
      posterUrl: poster is String ? poster : '',
      seconds: secs < 0 ? 0 : secs,
    );
  }

  /// «0:10», «0:07»; давомийлик номаълум бўлса бўш.
  String get label {
    if (seconds <= 0) return '';
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  bool operator ==(Object other) =>
      other is ProductVideoRef && other.clipId == clipId && other.posterUrl == posterUrl && other.seconds == seconds;

  @override
  int get hashCode => Object.hash(clipId, posterUrl, seconds);
}
