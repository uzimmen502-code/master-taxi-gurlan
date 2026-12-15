import 'package:flutter/material.dart';

import '../business_map/data/business_repository.dart';
import '../business_map/domain/business.dart';
import '../tv_market/screens/tv_shop_public_screen.dart';
import 'domain/factory_profile.dart';
import 'screens/factory_page_screen.dart';

/// Объект саҳифаси (эга 2026-11-29, «кириш йўлларининг барчасини тузат»): завод (`manufacturing`) — ЎЗ саҳифаси
/// [FactoryPageScreen]; қолган ҳамма тур — аввалгидек онлайн дўкон ([TvShopPublicScreen], шу йўналиш танланган).
/// Харита варағи, глобал қидирув, `/s/<id>` ҳаволаси, вакансия иш берувчиси ва Улгуржи дўкони — шу ягона қоида.
Widget businessPageFor(Business b, {String source = 'other'}) => isFactoryBusiness(b)
    ? FactoryPageScreen(business: b)
    : TvShopPublicScreen(ownerPhone: b.ownerId, businessId: b.id, source: source);

/// Фақат ID маълум бўлганда: объект бир марта ўқилади (1 read). Ўқилмади / йўқ / завод эмас — онлайн дўкон
/// (аввалги хулқ, ҳеч нарса синмайди).
///
/// Махфийлик 2-қисм (эга 2026-12-15): дўкон эгаси [ownerUid] бўйича (ҳавола, қидирув); [ownerPhone] — фақат uid'и
/// ҳали йўқ эски ёзув учун (ўтиш даври). Иккаласи ҳам йўқ, лекин объект ўқилди — объект эгаси (`businesses`, S8).
Future<Widget> resolveBusinessPage({
  String ownerUid = '',
  String ownerPhone = '',
  required String businessId,
  String source = 'other',
  Future<Business?> Function(String businessId)? load,
}) async {
  Widget fallback([String bizOwner = '']) => TvShopPublicScreen(
        ownerUid: ownerUid,
        ownerPhone: ownerUid.isNotEmpty ? '' : (ownerPhone.isNotEmpty ? ownerPhone : bizOwner),
        businessId: businessId,
        source: source,
      );
  if (businessId.isEmpty) return fallback();
  try {
    final b = await (load ?? BusinessRepository().fetchById)(businessId);
    if (b != null && isFactoryBusiness(b)) return FactoryPageScreen(business: b);
    if (b != null) return fallback(b.ownerId);
  } catch (e) {
    debugPrint('[BusinessPage] BUSINESS_PAGE_RESOLVE_FAILED $businessId: $e');
  }
  return fallback();
}

/// Эганинг заводи (бир нечта бўлса — биринчиси, тасдиқланган олдинда); йўқ — `null`. Улгуржи дўконидаги «Завод
/// саҳифаси» тугмаси учун. Эга объектлари ≤ 20 (сервер чегараси) — битта сўров.
Future<Business?> findOwnerFactory(String ownerPhone, {Future<List<Business>> Function(String owner)? load}) async {
  if (ownerPhone.trim().isEmpty) return null;
  try {
    final list = (await (load ?? BusinessRepository().fetchByOwner)(ownerPhone)).where(isFactoryBusiness).toList()
      ..sort((a, b) => (b.producerStatus == ProducerStatus.approved ? 1 : 0) - (a.producerStatus == ProducerStatus.approved ? 1 : 0));
    return list.isEmpty ? null : list.first;
  } catch (e) {
    debugPrint('[BusinessPage] OWNER_FACTORY_LOOKUP_FAILED: $e');
    return null;
  }
}
