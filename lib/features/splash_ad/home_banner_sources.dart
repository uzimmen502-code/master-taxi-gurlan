import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import '../business_map/data/business_repository.dart';
import '../tv_market/models/tv_clip.dart' show tvClipMaxUploadSeconds, tvOwnerDisplayName;
import '../tv_market/services/tv_clip_compress.dart';
import '../tv_market/services/tv_owner_name.dart';
import '../tv_market/services/tv_storage_service.dart';

/// Бош экран банери босилганда очиладиган AVA ичидаги саҳифа (эга 2026-11-29 «б»): онлайн дўкон ёки ўз бизнес
/// объекти. Ҳавола (телефонсиз `publicId`) фақат тўловдан олдин олинади ([HomeBannerTargets.publicIdFor]).
@immutable
class HomeBannerTarget {
  const HomeBannerTarget.shop(this.name) : businessId = '';
  const HomeBannerTarget.business(this.businessId, this.name);

  /// Бўш — онлайн дўкон.
  final String businessId;
  final String name;

  bool get isShop => businessId.isEmpty;
  String get key => isShop ? 'shop' : 'biz_$businessId';
}

/// Рекламачининг AVA ичидаги саҳифалари (тестда сохтаси).
abstract class HomeBannerTargets {
  Future<List<HomeBannerTarget>> mine(String phone);

  /// Мавжуд `getMyShopLink` → доимий ҳавола ID си (сервер эгаликни яна текширади).
  Future<String> publicIdFor(HomeBannerTarget t);
}

class FirestoreHomeBannerTargets implements HomeBannerTargets {
  FirestoreHomeBannerTargets({FirebaseFirestore? db, BusinessRepository? repo}) : _db = db, _repo = repo;

  final FirebaseFirestore? _db;
  final BusinessRepository? _repo;

  @override
  Future<List<HomeBannerTarget>> mine(String phone) async {
    if (phone.isEmpty) return const [];
    final out = <HomeBannerTarget>[];
    try {
      // Онлайн дўкон — фақат номи бор ва блокланмаган бўлса (бўш дўкон ҳаволаси очилмасин).
      final s = await (_db ?? FirebaseFirestore.instance).collection('tv_shops').doc(phone).get();
      final d = s.data();
      final name = '${d?['name'] ?? ''}'.trim();
      if (s.exists && name.isNotEmpty && d?['status'] != 'blocked') out.add(HomeBannerTarget.shop(name));
    } catch (e) {
      debugPrint('[HomeBannerTargets] HOME_BANNER_SHOP_READ_FAILED: $e');
    }
    try {
      for (final b in await (_repo ?? BusinessRepository()).fetchByOwner(phone)) {
        if (!b.isBlocked && b.name.trim().isNotEmpty) out.add(HomeBannerTarget.business(b.id, b.name.trim()));
      }
    } catch (e) {
      debugPrint('[HomeBannerTargets] HOME_BANNER_BIZ_READ_FAILED: $e');
    }
    return out;
  }

  @override
  Future<String> publicIdFor(HomeBannerTarget t) async {
    final url = await (_repo ?? BusinessRepository()).getMyShopLink(businessId: t.businessId);
    final seg = Uri.tryParse(url)?.pathSegments.where((x) => x.isNotEmpty).toList() ?? const [];
    return seg.isEmpty ? '' : seg.last;
  }
}

/// Танланган видео (ҳали юкланмаган) — номи ва давомийлиги кўрсатилади.
@immutable
class PickedBannerVideo {
  const PickedBannerVideo({required this.path, this.name = ''});
  final String path;
  final String name;
}

/// Банер видеоси: танлаш ва юклаш (AVAGram юклаш йўли — `tv_clips/{телефон}/`). Тестда сохтаси.
abstract class HomeBannerVideoSource {
  /// Вебда видео юклаб бўлмайди (мавжуд `TvStorageService.uploadVideo` — файл тизими) — тугма кўрсатилмайди.
  bool get supported;
  Future<PickedBannerVideo?> pick();

  /// → (videoUrl, posterUrl, ownerName).
  Future<({String videoUrl, String posterUrl, String ownerName})> upload(
    String phone,
    PickedBannerVideo video, {
    void Function(double progress)? onProgress,
  });
}

class DefaultHomeBannerVideoSource implements HomeBannerVideoSource {
  @override
  bool get supported => !kIsWeb;

  @override
  Future<PickedBannerVideo?> pick() async {
    final f = await ImagePicker().pickVideo(
      source: ImageSource.gallery,
      maxDuration: const Duration(seconds: tvClipMaxUploadSeconds),
    );
    return f == null ? null : PickedBannerVideo(path: f.path, name: f.name);
  }

  @override
  Future<({String videoUrl, String posterUrl, String ownerName})> upload(
    String phone,
    PickedBannerVideo video, {
    void Function(double progress)? onProgress,
  }) async {
    final storage = TvStorageService();
    final compressed = await TvClipCompress.forUpload(video.path);
    final thumb = await TvClipCompress.thumbnailBytes(compressed.path);
    // Банер видеоси — ҳозирча телефон папкасида (эга 2026-12-15): сервер `splash_ads.js` `storageOwnedBy` фақат
    // `tv_clips/<телефон>/`ни қабул қилади (uid папкаси учун сервер ўзгариши — кейинги қадам, ҳисоботда).
    final videoUrl = await storage.uploadVideo(
        ownerPhone: phone, filePath: compressed.path, onProgress: onProgress, allowUidFolder: false);
    final posterUrl = thumb != null && thumb.isNotEmpty
        ? await storage.uploadPoster(ownerPhone: phone, bytes: thumb, allowUidFolder: false)
        : '';
    final ownerName = tvOwnerDisplayName(await resolveLocalTvOwnerGivenName(phone: phone));
    return (videoUrl: videoUrl, posterUrl: posterUrl, ownerName: ownerName);
  }
}
