import '../models/tv_clip.dart';
import '../models/tv_shop.dart';
import '../services/tv_clip_owner.dart' show tvSameOwner;

/// Видео → маҳсулот (`clip.shopItemId`) боғланиши ишончлими (2026-10-25, 3-босқич): маҳсулот мавжуд, фаол, айнан
/// шу ID ва КЛИП ЭГАСИНИКИ бўлиши шарт. Акс ҳолда `null` — видео бошқа сотувчининг маҳсулотини очмайди
/// (клип ҳужжатидаги `shopItemId` мижоз ёзадиган майдон; сервер фақат реклама клипида текширади).
/// Эгалик (махфийлик 2-қисм, эга 2026-12-15): `ownerUid` бўйича; эски ҳужжатда uid ҳали йўқ — телефон бўйича.
TvShopItem? productForClip(TvClip clip, TvShopItem? item) {
  if (item == null || !item.isActive) return null;
  if (clip.shopItemId.isEmpty || item.id != clip.shopItemId) return null;
  if (!tvSameOwner(aUid: clip.ownerUid, aPhone: clip.ownerPhone, bUid: item.ownerUid, bPhone: item.ownerPhone)) {
    return null;
  }
  return item;
}
