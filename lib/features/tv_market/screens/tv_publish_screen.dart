import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:video_compress/video_compress.dart';
import 'package:video_player/video_player.dart';

import '../../../core/geo/geo_names.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/idempotent_create.dart';
import '../../../core/utils/photo_upload_queue.dart';
import '../../../core/utils/user_error.dart';
import '../../../shared/widgets/celebration_dialog.dart';
import '../../../shared/widgets/wallet_topup_ui.dart';
import '../../../repositories/user_repository.dart';
import '../models/tv_ad_prefill.dart';
import '../models/tv_clip.dart';
import '../models/tv_shop.dart';
import '../repositories/tv_clips_repository.dart';
import '../repositories/tv_shop_repository.dart';
import '../services/tv_ad_service.dart';
import '../services/tv_clip_compress.dart';
import '../services/tv_clip_geo.dart';
import '../services/tv_clip_owner.dart' show tvMyAuthUid;
import '../services/tv_owner_name.dart';
import '../services/tv_publish_rules.dart';
import '../services/tv_social.dart';
import '../services/tv_storage_service.dart';
import '../utils/tv_clip_search.dart';
import '../utils/tv_news_detector.dart';
import '../widgets/tv_ad_tier_picker.dart';
import '../widgets/tv_social_picker.dart';
import '../widgets/tv_social_withdraw_card.dart';
import '../../my_shop/seller_tg_channel.dart';
import '../widgets/tv_clip_poster.dart';
import '../../../core/theme/ava_tokens.dart';

/// Биринчи AVAGram видеоси табриги (эга, 2026-10-31: «биринчи муваффақият» лаҳзаси, БИР МАРТА).
///
/// Фақат ЯНГИ видео дарҳол ФАОЛ бўлганда ([active]; текширувга кетгани — йўқ), шу қурилмада шу эга
/// учун биринчи марта ([CelebrationOnce], `first_clip_<телефон>`) ВА серверда эганинг бошқа клипи
/// йўқ бўлса ([ownerClipIds] да [clipId] дан бошқаси йўқ) — илова янгилангач эски муаллифга
/// «Биринчи видеонгиз» деб нотўғри чиқмасин. Текширув йиқилса/кечикса ([timeout]) — табриксиз.
/// Ҳеч қачон хато отмайди (жойлаш аллақачон муваффақиятли). `true` — ойна кўрсатилди ва ёпилди.
Future<bool> maybeCelebrateFirstClip(
  BuildContext context, {
  required String ownerPhone,
  required String clipId,
  required bool active,
  required Future<List<String>> Function() ownerClipIds,
  Duration timeout = const Duration(seconds: 4),
}) async {
  try {
    if (!active || ownerPhone.isEmpty || clipId.isEmpty) return false;
    if (!await CelebrationOnce.claim('first_clip_$ownerPhone')) return false;
    final ids = await ownerClipIds().timeout(timeout);
    if (ids.any((id) => id != clipId)) return false;
    if (!context.mounted) return false;
    await showCelebration(
      context,
      icon: Icons.videocam_rounded,
      title: context.tr('tv_first_clip_title'),
      subtitle: context.tr('tv_first_clip_sub'),
      buttonLabel: context.tr('tv_first_clip_continue'),
    );
    return true;
  } catch (e) {
    debugPrint('[TvPublish] first clip celebration $e');
    return false;
  }
}

/// TV Market — видео жойлаш экрани.
class TvPublishScreen extends StatefulWidget {
  const TvPublishScreen({
    super.key,
    this.attachItemId = '',
    this.editClip,
    this.hideShopOption = false,
    this.linkKind = '',
    this.linkId = '',
    this.linkItemId = '',
    this.organicOnly = false,
    this.onClipCreated,
    this.adPrefill,
    this.adPlacement = '',
    this.productVideo = false,
  });

  /// Маҳсулот видеоси (≤10 с, эга 2026-12-07): клип `productVideo: true` билан яратилади ва чегара
  /// [tvClipProductMaxUploadSeconds]. `linkKind == 'sm_offer'` ҳам доим маҳсулот видеоси.
  final bool productVideo;

  /// «Реклама бериш» марказидан (эга 2026-11-29): `home_banner` — пуллик «Эълон» режими, тариф Home
  /// олдиндан танланган ва «Бош экран банери» изоҳи; `avagram` — пуллик режим, изоҳ билан. Бўш — аввалгидек.
  /// Таҳрир ([editClip]) ва [organicOnly] да эътиборга олинмайди. Тўлов мантиғи ўзгармайди (`publishTvAd`).
  final String adPlacement;
  static const adPlacementHomeBanner = 'home_banner';
  static const adPlacementAvagram = 'avagram';
  static const adPlacementIntroKey = ValueKey('tv-ad-placement-intro');
  static const adHomeTierOffKey = ValueKey('tv-ad-home-tier-off');

  /// Берилса — экран пуллик «Эълон» (реклама) режимида очилади ва ном/нарх/тавсиф шундан тўлдирилади
  /// (Бизнес харитаси маҳсулотидан «Реклама қилиш»). Таҳрир ([editClip]) режимида эътиборга олинмайди.
  final TvAdPrefill? adPrefill;

  /// Клип яратилгач ЯНГИ клипнинг ID'сини қайтаради (оддий видео — `tv_clips.add`,
  /// пуллик реклама — CF `publishTvAd` жавоби). Чақирувчи боғлашни шу ID билан
  /// аниқ қилади: аввал «энг сўнгги клип» деб тахмин қилинарди (бир вақтда
  /// икки клип бўлса адашиши мумкин эди).
  final ValueChanged<String>? onClipCreated;

  /// Видео ЭГАСИНИНГ ўз эълонига/ресторанига қўшилаётган бўлса: клип яратилганда
  /// `linkKind`/`linkId` шу заҳоти ёзилади (алоҳида иккинчи ёзув ва "энг сўнгги
  /// клип" тахмини йўқ). Қиймат ва маъно — [TvClip.linkKind].
  final String linkKind;
  final String linkId;

  /// Таом видеосида (`restaurant_item`) — таом id, клипга `linkItemId` бўлиб ёзилади.
  final String linkItemId;

  /// `true` — фақат оддий видео (Товар/Хизмат): пуллик реклама ва 24 соатлик
  /// «Янгилик» сегментлари кўринмайди ва матндан автотаклиф ишламайди. Боғланган
  /// видео эълон каби узоқ яшаши ва реклама тўловига тушмаслиги учун.
  final bool organicOnly;

  /// Мавжуд товар/хизматга яна ролик қўшиш.
  final String attachItemId;

  /// Берилса — жойлаш эмас, шу роликни таҳрирлаш.
  final TvClip? editClip;

  /// `true` — «Дўкон очиш» блоки кўрсатилмайди (масалан улгуржи бозор
  /// оқимидан очилганда — у ерда маҳсулот аллақачон `wholesale_products`да,
  /// `tv_shop_items`да дубликат яратилмасин).
  final bool hideShopOption;

  @override
  State<TvPublishScreen> createState() => _TvPublishScreenState();
}

class _TvPublishScreenState extends State<TvPublishScreen>
    with WidgetsBindingObserver {
  /// Матн чегаралари — қидирув токенлари ихтиёрий узунликдаги матндан
  /// қурилмаслиги ва Firestore ҳужжати шишиб кетмаслиги учун.
  static const _titleMaxLen = 80;
  static const _descMaxLen = 500;

  final _formKey = GlobalKey<FormState>();
  final _titleCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();
  final _descCtrl = TextEditingController();

  final _picker = ImagePicker();
  final _storageService = TvStorageService();

  XFile? _videoFile;
  VideoPlayerController? _previewCtrl;
  String _category = 'product';

  /// `true` — эга Товар/Хизмат/Эълон/Янгилик сегментидан бирини ўзи
  /// босган (🟡8). Шунгача сарлавҳа/тавсифда янгилик калит сўзи топилса
  /// `_category` авто «Янгилик»га (ёки йўқолса «Товар»га) ўтиб туради —
  /// шунчаки таклиф, тасдиқ эмас.
  bool _categoryTouched = false;
  bool _publishing = false;
  double _uploadProgress = 0;
  String _publishStage = '';

  /// Прогресс аниқ фоиз кўрсатадими (compress/upload босқичлари).
  /// Аввал бу `_publishStage` матни ичидан «юклан»/«upload» сўзи
  /// қидириб аниқланарди — рус тилида ишламай қоларди.
  bool _progressDeterminate = false;
  bool _openShop = false;
  final _socialNetworks = <String>{};

  /// «Рухсат бераман» (7-босқич): тармоқ танланган бўлса шарт; янги тармоқ қўшилса қайта сўралади.
  bool _socialConsentChecked = false;

  /// Сотувчининг уланган Telegram канали (`@nom`, 2026-10-25) — бўлса «Менинг каналим» чипи; бўш — йўқ.
  String _sellerChannel = '';

  bool get _sellerChannelOffered => TvPublishRules.sellerChannelOffered(
        category: _category,
        channelConnected: _sellerChannel.isNotEmpty,
      );

  /// Клипга ёзиладиган тармоқлар (тур «Янгилик»ка ўтса «Менинг каналим» тушиб қолади).
  Set<String> get _effectiveSocialNetworks => TvPublishRules.effectiveSocialNetworks(
        _socialNetworks,
        sellerChannelOffered: _sellerChannelOffered,
      );

  /// Белги қайси тармоқлар кўрсатилганда қўйилган. Тур алмашиб «Менинг каналим» қайта пайдо бўлса (белги уни
  /// айтмаган матнга қўйилган) — белги яроқсиз, қайта сўралади. Тармоқ олиб ташланса — белги қолади.
  Set<String> _consentNets = const {};

  bool get _consentValid => _socialConsentChecked && _consentNets.containsAll(_effectiveSocialNetworks);
  String _attachItemId = '';
  final _productPhotos = <XFile>[];
  List<TvShopItem> _myItems = const [];
  final _shopRepo = TvShopRepository();

  /// Янги товар ва клип ID'лари — экран очилганда БИР марта (тезлик аудити 2026-12-15, C): тармоқ узилиб
  /// «Жойлаш» қайта босилса ҳам ўша ID — иккинчи товар/клип яратилмайди.
  late final String _newShopItemId = newFirestoreAutoId();
  late final String _newClipId = newFirestoreAutoId();
  final _clipCreator = IdempotentCreator();

  /// Товар расмлари танлангач орқа фонда юкланади (B); ёзилмаганлари экран ёпилганда ўчирилади.
  late final PhotoUploadQueue _photoUploads = PhotoUploadQueue(
    upload: (path) => _storageService.uploadShopPhotoFromPath(ownerPhone: _publisherPhone(), path: path),
    delete: _storageService.deleteShopPhoto,
    onChanged: () {
      if (mounted) setState(() {});
    },
  );

  List<String> get _productPhotoPaths => [for (final f in _productPhotos) f.path];

  static String _publisherPhone() {
    final user = FirebaseAuth.instance.currentUser;
    return canonicalPhoneId(user?.phoneNumber ?? user?.uid ?? '');
  }

  /// Юкланган видео ва постер (қайта уринишда қайта сиқилмайди ва юкланмайди). [source] — танланган файл йўли.
  ({String source, String videoUrl, String posterUrl, String localPath})? _uploadedVideo;

  /// Видео ёзувга (клип `set` ёки `publishTvAd`) юборилиб натижа НОМАЪЛУМ қолди (таймаут/тармоқ) — клип
  /// яратилган бўлиши мумкин, видео Storage'дан ўчирилмайди.
  bool _videoMaybeUsed = false;

  /// Шу видео билан юборилган ёзувлардан бирининг натижаси номаълум қолган (таймаут/тармоқ) — доимий белги.
  bool _videoUncertain = false;

  /// Ёзув йиқилди. Сервер АНИҚ рад этган ва бу видео билан аввал номаълум натижа бўлмаган — клип яратилмагани
  /// аниқ, видео ёзувга тушмаган ҳисобланади. Акс ҳолда ўчирилмайди: аввалги ёзув кечикиб етиб келган ва
  /// кейингиси UPDATE сифатида рад этилган бўлиши мумкин.
  void _afterWriteFailed(Object e) {
    if (isDefiniteWriteRejection(e) && !_videoUncertain) {
      _videoMaybeUsed = false;
    } else {
      _videoUncertain = true;
    }
  }

  /// Ҳеч бир ёзувга тушмаган юкланган видеони ўчириш (янги видео танланди ёки экран ташлаб кетилди).
  void _dropUploadedVideo() {
    final v = _uploadedVideo;
    _uploadedVideo = null;
    if (v != null && !_videoMaybeUsed) {
      unawaited(TvStorageService().deleteClipFiles(videoUrl: v.videoUrl, posterUrl: v.posterUrl));
    }
    _videoMaybeUsed = false;
    _videoUncertain = false;
  }
  String _districtPreview = '';
  String _districtPreviewId = '';

  /// Жойлашув ёрлиғи фойдаланувчи тилида (сақланадигани — кирилл).
  String _districtShown(BuildContext context) => _isEdit
      ? GeoNames.district(widget.editClip!.districtId, context.contentLang,
          fallback: widget.editClip!.districtLabel)
      : GeoNames.district(_districtPreviewId, context.contentLang,
          fallback: _districtPreview);

  String _adTier = tvAdTiers.first;
  int _adDurationDays = tvAdDurationOptions.first;
  String _adScope = tvAdScopes.first;
  Map<String, Map<int, int>> _adPricing = {
    for (final e in tvAdTierPricingDefault.entries) e.key: Map.of(e.value),
  };
  Map<String, num> _adScopeMultiplier = Map.of(tvAdScopeMultiplierDefault);
  int _walletBalance = 0;
  StreamSubscription<int>? _balanceSub;
  String _adIdempotencyKey = '';
  bool _showPhone = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _attachItemId = widget.attachItemId;
    final pre = widget.adPrefill;
    if (pre != null && widget.editClip == null && !widget.organicOnly) {
      _category = 'ad';
      _categoryTouched = true; // автотаклиф «Янгилик»ка ўтказмасин
      _titleCtrl.text = pre.title;
      _priceCtrl.text = pre.price > 0 ? '${pre.price}' : '';
      _descCtrl.text = pre.description;
    }
    if (_fromAdCenter) {
      _category = 'ad';
      _categoryTouched = true;
      if (widget.adPlacement == TvPublishScreen.adPlacementHomeBanner) _adTier = 'home';
    }
    if (widget.organicOnly) {
      _category = TvPublishRules.organicCategory(widget.linkKind);
      _categoryTouched = true; // автотаклиф «Янгилик»ка ўтказмасин
    }
    final edit = widget.editClip;
    if (edit != null) {
      _titleCtrl.text = edit.title;
      _priceCtrl.text = edit.price > 0 ? '${edit.price}' : '';
      _descCtrl.text = edit.description;
      // `ad` / `news` категорияси таҳрирда ўзгармайди — аввал улар
      // «product»га айлантириб юбориларди (пуллик реклама ўз тарифини,
      // янгилик эса ўз лентасини йўқотарди).
      _category = _categoryLocked
          ? edit.category
          : (edit.category == 'service' ? 'service' : 'product');
      _showPhone = edit.showPhone;
      // Таҳрирда сегмент қулф — авто-таклиф ишламасин.
      _categoryTouched = true;
    }
    _titleCtrl.addListener(_suggestCategoryFromText);
    _descCtrl.addListener(_suggestCategoryFromText);
    unawaited(_loadShop());
    unawaited(_loadAdContext());
    unawaited(_loadSellerChannel());
  }

  /// «Менинг каналим» чипи учун: эганинг уланган Telegram канали (хато — чип кўринмайди, жойлаш тўхтамайди).
  Future<void> _loadSellerChannel() async {
    if (_isEdit) return;
    final prefs = await SharedPreferences.getInstance();
    final phone = canonicalPhoneId(prefs.getString('user_phone') ?? '');
    final handle = await loadConnectedSellerChannel(phone);
    if (mounted && handle.isNotEmpty) setState(() => _sellerChannel = handle);
  }

  /// Сарлавҳа/тавсифда янгилик калит сўзи топилса — сегментни «Янгилик»га
  /// таклиф қилади; топилмаса «Товар»га қайтаради. Фақат эга ҳали
  /// сегментни ўзи танламаган ва дўкон/маҳсулот банд қилмаган пайтда
  /// (🟡8 — таклиф, эганинг ўз танлови устидан ёзилмайди).
  void _suggestCategoryFromText() {
    if (_isEdit || _categoryTouched || _category == 'ad') return;
    if (_openShop || _attachItemId.isNotEmpty) return;
    final looksNews =
        tvLooksLikeNews(_titleCtrl.text.trim(), _descCtrl.text.trim());
    final suggested = looksNews ? 'news' : 'product';
    if (_category != suggested) setState(() => _category = suggested);
  }

  Future<void> _loadAdContext() async {
    _adIdempotencyKey = const Uuid().v4();
    final results = await Future.wait([
      TvAdService.loadPricing(),
      TvAdService.loadScopeMultiplier(),
    ]);
    if (mounted) {
      setState(() {
        _adPricing = results[0] as Map<String, Map<int, int>>;
        _adScopeMultiplier = results[1] as Map<String, num>;
      });
    }
    final prefs = await SharedPreferences.getInstance();
    final phone = canonicalPhoneId(prefs.getString('user_phone') ?? '');
    if (phone.isEmpty) return;
    // Баланс — жонли обуна (аввал `.first` билан бир марта ўқиларди:
    // бошқа экранда ҳамённи тўлдириб қайтганда эскирган қиймат
    // «Жойлаш» тугмасини блоклаб турарди).
    _balanceSub = UserRepository().watchBonusBalance(phone).listen(
      (balance) {
        if (mounted) setState(() => _walletBalance = balance);
      },
      onError: (Object e) => debugPrint('[TvPublish] wallet $e'),
    );
  }

  Future<void> _loadShop() async {
    if (_isEdit) return;
    final prefs = await SharedPreferences.getInstance();
    final phone = canonicalPhoneId(prefs.getString('user_phone') ?? '');
    if (phone.isEmpty) return;
    try {
      final exists = await _shopRepo.hasShop(phone);
      final items =
          exists ? await _shopRepo.fetchByOwner(phone) : const <TvShopItem>[];
      final geo = await TvClipGeo.resolveForPublisher(ownerPhone: phone);
      if (!mounted) return;
      setState(() {
        _districtPreview = geo.districtLabel;
        _districtPreviewId = geo.districtId;
        // Боғланаётган ўз товари `pending` бўлса ҳам рўйхатда (prefill ва тур шундан; 2026-11-19).
        _myItems = TvPublishRules.pickableItems(items, _attachItemId);
        // Дўкон блоки яширин бўлса (боғланган видео) режим ҳам ёқилмайди.
        if (exists && !widget.hideShopOption) _openShop = true;
        if (_attachItemId.isNotEmpty) _openShop = true;
        if (_attachItemId.isNotEmpty) {
          for (final it in _myItems) {
            if (it.id == _attachItemId) {
              _titleCtrl.text = it.title;
              _priceCtrl.text = it.price > 0 ? '${it.price}' : '';
              _descCtrl.text = it.description;
              _category = it.kind;
              break;
            }
          }
        }
      });
    } catch (e) {
      debugPrint('[TvPublish] shop $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final ctrl = _previewCtrl;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    if (state == AppLifecycleState.resumed) {
      ctrl.play();
    } else {
      ctrl.pause();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // Ташлаб кетилди: ёзувга тушмаган товар расмлари ва видео Storage'да эгасиз қолмасин.
    unawaited(_photoUploads.close());
    _dropUploadedVideo();
    unawaited(_balanceSub?.cancel());
    _titleCtrl.dispose();
    _priceCtrl.dispose();
    _descCtrl.dispose();
    _previewCtrl?.dispose();
    super.dispose();
  }

  /// Шу жойлаш турининг максимал давомийлиги: таом видеоси 60 сония, қолгани — умумий чегара.
  /// Авторитетли кесиш серверда (`tv_clip_limits.js`); бу ерда — фойдаланувчи олдиндан билиши ва
  /// узун видеони бекорга юкламаслиги учун.
  int get _maxSeconds => tvClipMaxSecondsFor(widget.linkKind, productVideo: _productVideo);

  /// Маҳсулот видеоси режими (≤10 с): параметр ёки `sm_offer` боғланиши.
  bool get _productVideo => widget.productVideo || widget.linkKind == tvClipLinkKindSmOffer;

  Future<void> _pickVideo(ImageSource source) async {
    final file = await _picker.pickVideo(
      source: source,
      maxDuration: Duration(seconds: _maxSeconds),
    );
    if (file == null) return;

    _previewCtrl?.dispose();
    final ctrl = VideoPlayerController.file(File(file.path));
    await ctrl.initialize();
    ctrl.setLooping(true);
    ctrl.play();

    if (!mounted) {
      ctrl.dispose();
      return;
    }
    setState(() {
      _videoFile = file;
      _previewCtrl = ctrl;
    });

    // `maxDuration` камерада ёзишни тўхтатади, лекин галереядан
    // танлашда уни ҳар платформа ҳам ҳурмат қилмайди — узун видео шу
    // ерга етиб келиши мумкин. Ҳақиқий кесиш серверда бўлади;
    // фойдаланувчи буни юклашдан ОЛДИН билиши керак, акс ҳолда узун
    // видеони мобил интернетда бекорга юклайди.
    final tooLong = _productVideo
        ? !productVideoDurationOk(ctrl.value.duration)
        : ctrl.value.duration.inSeconds > _maxSeconds;
    if (tooLong && ctrl.value.duration > Duration.zero) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _maxSeconds < 60
                ? context.tr('tv_publish_will_trim_seconds').replaceAll('{seconds}', '$_maxSeconds')
                : context.tr('tv_publish_will_trim').replaceAll(
                      '{minutes}',
                      '${_maxSeconds ~/ 60}',
                    ),
          ),
          duration: const Duration(seconds: 5),
        ),
      );
    }
  }

  void _showPickerSheet() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.videocam_rounded),
              title: Text(context.tr('tv_publish_camera')),
              onTap: () {
                Navigator.pop(ctx);
                _pickVideo(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.video_library_rounded),
              title: Text(context.tr('tv_publish_gallery')),
              onTap: () {
                Navigator.pop(ctx);
                _pickVideo(ImageSource.gallery);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickProductPhotos() async {
    final room = TvShopItem.maxPhotos - _productPhotos.length;
    if (room <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('tv_shop_photos_max'))),
      );
      return;
    }
    final picked = await pickGalleryPhotos(room: room, imageQuality: 88);
    if (picked.isEmpty || !mounted) return;
    setState(() {
      _productPhotos.addAll(picked);
    });
    // Танлангач дарров юклаш бошланади (тезлик аудити 2026-12-15, B).
    _photoUploads.start([for (final f in picked) f.path]);
  }

  bool get _isEdit => widget.editClip != null;

  /// `ad`/`news` — таҳрирда категория ўзгартирилмайди (сегмент ҳам
  /// кўрсатилмайди): реклама тарифи ва янгилик лентаси сақланиб қолсин.
  bool get _categoryLocked {
    final c = widget.editClip?.category;
    return c == 'ad' || c == 'news';
  }

  /// «Реклама бериш» марказидан пуллик режимда очилдими (таҳрир/органик эмас).
  bool get _fromAdCenter =>
      widget.editClip == null &&
      !widget.organicOnly &&
      (widget.adPlacement == TvPublishScreen.adPlacementHomeBanner ||
          widget.adPlacement == TvPublishScreen.adPlacementAvagram);

  /// Марказ танлаган жой изоҳи (тариф пикери устида): қаерда кўриниши; «Бош экран банери»да
  /// бош экранга тушмайдиган тариф танланса — огоҳлантириш.
  List<Widget> _adPlacementIntro(BuildContext context) {
    if (!_fromAdCenter || _category != 'ad') return const [];
    final home = widget.adPlacement == TvPublishScreen.adPlacementHomeBanner;
    final c = context.ava;
    return [
      Container(
        key: TvPublishScreen.adPlacementIntroKey,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: c.brandSoft,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: c.brand),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(home ? Icons.view_carousel_rounded : Icons.play_circle_outline_rounded,
                color: c.brandText, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                context.tr(home ? 'adc_home_intro' : 'adc_avagram_intro'),
                style: TextStyle(color: c.ink, fontSize: 13, height: 1.3),
              ),
            ),
          ],
        ),
      ),
      if (home && !TvClip.homeAdTiers.contains(_adTier)) ...[
        const SizedBox(height: 8),
        Text(
          context.tr('adc_home_tier_off'),
          key: TvPublishScreen.adHomeTierOffKey,
          style: TextStyle(
              color: Theme.of(context).colorScheme.error,
              fontWeight: FontWeight.w600,
              fontSize: 13),
        ),
      ],
      const SizedBox(height: 12),
    ];
  }

  int get _adSelectedPrice {
    final base = _adPricing[_adTier]?[_adDurationDays] ??
        tvAdTierPricingDefault[_adTier]?[_adDurationDays] ??
        0;
    final mult = _adScopeMultiplier[_adScope] ??
        tvAdScopeMultiplierDefault[_adScope] ??
        1;
    return (base * mult).round();
  }

  bool get _adInsufficientBalance {
    if (_category != 'ad' || _isEdit) return false;
    return _adSelectedPrice > 0 && _walletBalance < _adSelectedPrice;
  }

  Future<({String videoUrl, String posterUrl, String localPath})>
      _uploadPickedVideo(
    String phone,
  ) async {
    setState(() {
      _publishStage = context.tr('tv_publish_compressing');
      _uploadProgress = 0;
      _progressDeterminate = true;
    });
    final compressed = await TvClipCompress.forUpload(
      _videoFile!.path,
      maxSeconds: _maxSeconds,
      onProgress: (p) {
        if (mounted) setState(() => _uploadProgress = p);
      },
    );
    if (!mounted) {
      throw StateError('unmounted');
    }
    setState(() {
      _publishStage = context.tr('tv_publish_thumbnail');
      _progressDeterminate = false;
    });
    final thumbBytes = await TvClipCompress.thumbnailBytes(compressed.path);
    setState(() {
      _publishStage = context.tr('tv_publish_uploading');
      _uploadProgress = 0;
      _progressDeterminate = true;
    });
    final videoUrl = await _storageService.uploadVideo(
      ownerPhone: phone,
      filePath: compressed.path,
      onProgress: (p) {
        if (mounted) setState(() => _uploadProgress = p);
      },
    );
    var posterUrl = '';
    if (thumbBytes != null && thumbBytes.isNotEmpty) {
      if (mounted) {
        setState(() {
          _publishStage = context.tr('tv_publish_poster');
          _progressDeterminate = false;
        });
      }
      posterUrl = await _storageService.uploadPoster(
        ownerPhone: phone,
        bytes: thumbBytes,
      );
    }
    return (
      videoUrl: videoUrl,
      posterUrl: posterUrl,
      localPath: compressed.path
    );
  }

  /// Юкловчи ўз видеосини серверда трансkodlash тугамасдан туриб ҳам
  /// (ЛОКАЛ файлдан, тармоққа қайтмасдан) дарҳол кўра олади — [В-4] 0-босқич,
  /// 3-банд. Умумий лента/[TvPlayerPool]га умуман тегмайди — бошқаларга
  /// клип ҳамон "processing" ҳолатида кўринади.
  Future<void> _showLocalPreview(String localPath) async {
    if (!mounted || localPath.isEmpty || !File(localPath).existsSync()) return;
    final controller = VideoPlayerController.file(File(localPath));
    try {
      await controller.initialize();
      if (!mounted) return;
      await controller.setLooping(true);
      await controller.play();
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.black,
        isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
          // Тик (9:16) видеонинг AspectRatio баландлиги матн+тугма билан
          // бирга экрандан ошиб кетиб, "BOTTOM OVERFLOWED" сариқ-қора чизиқ
          // берарди. Видеони Flexible + варақа баландлигини 88% билан
          // чегаралаб қўямиз — видео бўш жойга сиғадиган даражада кичраяди,
          // матн ва тугма доим кўринади.
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.88,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: AspectRatio(
                    aspectRatio: controller.value.aspectRatio,
                    child: VideoPlayer(controller),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                  child: Text(
                    sheetContext.tr('tv_publish_local_preview_hint'),
                    textAlign: TextAlign.center,
                    style:
                        const TextStyle(color: Colors.white70, fontSize: 12.5),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      child: Text(
                          sheetContext.tr('understand')),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      debugPrint('[TvPublish] local preview $e');
    } finally {
      await controller.dispose();
    }
  }

  Future<void> _saveEdit() async {
    if (!_formKey.currentState!.validate()) {
      // Bug fix: ilgari bu yerda hech qanday ko'rinadigan reaksiya bo'lmasdi
      // — foydalanuvchi tugmani bossa, forma validatsiyasi jim muvaffaqiyatsiz
      // tugagach (mas. nom bo'sh), ekranda faqat kichik qizil matn chiqardi,
      // uni ko'rmasa "hech narsa bo'lmadi" deb o'ylashi mumkin edi.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('tv_publish_fill_required'))),
      );
      return;
    }
    final clip = widget.editClip!;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('err_auth'))),
      );
      return;
    }

    setState(() {
      _publishing = true;
      _uploadProgress = 0;
      _publishStage = '';
    });

    var newVideoUrl = '';
    var newPosterUrl = '';
    var saved = false;
    try {
      final phone = canonicalPhoneId(user.phoneNumber ?? user.uid);
      var videoUrl = clip.videoUrl;
      var posterUrl = clip.posterUrl;
      if (_videoFile != null) {
        final uploaded = await _uploadPickedVideo(phone);
        videoUrl = uploaded.videoUrl;
        if (uploaded.posterUrl.isNotEmpty) posterUrl = uploaded.posterUrl;
        newVideoUrl = uploaded.videoUrl;
        newPosterUrl = uploaded.posterUrl;
      }

      final title = _titleCtrl.text.trim();
      final price = int.tryParse(_priceCtrl.text.trim()) ?? 0;
      final description = _descCtrl.text.trim();
      final tokens = TvClipSearch.buildTokens(
        title: title,
        description: description,
        districtLabel: clip.districtLabel,
        category: _category,
        ownerName: clip.ownerName,
        mfy: clip.mfy ?? '',
      );
      await TvClipsRepository().updateOwnClip(
        clipId: clip.id,
        title: title,
        price: price,
        description: description,
        category: _category,
        searchTokens: tokens,
        showPhone: _showPhone,
        videoUrl: _videoFile != null ? videoUrl : null,
        posterUrl: _videoFile != null ? posterUrl : null,
      );
      saved = true;
      // Реклама клипининг ном/нархи/тавсифи боғланган каталог маҳсулотини ЎЗГАРТИРМАЙДИ (реклама — вақтинчалик матн,
      // каталог — доимий): синхронлаш фақат оддий товар/хизмат клиплари учун.
      if (clip.shopItemId.isNotEmpty && clip.category != 'ad') {
        try {
          await _shopRepo.updateItem(clip.shopItemId, {
            'title': title,
            'price': price,
            'description': description,
            'kind': _category,
          });
        } catch (e) {
          debugPrint('[TvPublish] shop item patch $e');
        }
      }
      if (_videoFile != null) {
        unawaited(TvStorageService().deleteClipFiles(
          videoUrl: clip.videoUrl,
          posterUrl: clip.posterUrl,
        ));
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('tv_publish_saved'))),
      );
      Navigator.pop(
        context,
        clip.copyWith(
          title: title,
          price: price,
          description: description,
          category: _category,
          videoUrl: videoUrl,
          posterUrl: posterUrl,
          searchTokens: tokens,
          showPhone: _showPhone,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('tv_publish_save_failed'))),
      );
      debugPrint('[TvPublish] save $e');
    } finally {
      // Сақлаш йиқилса — янги юкланган файл «етим» қолмасин (эски
      // видео эса жойида қолади, чунки ёзув ўзгармаган).
      if (!saved && newVideoUrl.isNotEmpty) {
        unawaited(TvStorageService().deleteClipFiles(
          videoUrl: newVideoUrl,
          posterUrl: newPosterUrl,
        ));
      }
      if (mounted) {
        setState(() {
          _publishing = false;
          _progressDeterminate = false;
        });
      }
    }
  }

  Future<void> _publish() async {
    // Қайта кириш ҳимояси (C-2): тугма `_publishing` да ўчади, лекин бир кадр ичидаги
    // иккинчи босиш эски `onPressed` орқали келиши мумкин — иккинчи клип ёзилмасин.
    if (_publishing) return;
    if (widget.editClip != null) {
      await _saveEdit();
      return;
    }
    if (!_formKey.currentState!.validate()) {
      // Bug fix: xuddi shu sabab — jim validatsiya muvaffaqiyatsizligi
      // "tugma bosilganda hech narsa bo'lmadi" deb ko'rinardi.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('tv_publish_fill_required'))),
      );
      return;
    }
    if (_videoFile == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('tv_publish_pick_video'))),
      );
      return;
    }
    if (TvPublishRules.socialConsentMissing(
      category: _category,
      networks: _effectiveSocialNetworks,
      consentChecked: _consentValid,
    )) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('tv_social_consent_required'))),
      );
      return;
    }

    // «Эълон» — дўкон/витрина оқимидан мустақил. Аввал дўкони бор
    // фойдаланувчида `_openShop` авто-`true` бўлиб қолар ва эълон
    // жойлашда «камида 1 та расм» хатоси чиқарарди (расм UI'си эса
    // эълон режимида умуман кўрсатилмайди).
    final isAd = _category == 'ad';
    // «Янгилик» энди эга ўзи танлайдиган очиқ сегмент (🟡8) — авто-калит
    // сўз бўйича таклиф қилинади, лекин якуний манба шу ерда `_category`.
    final isNews = _category == 'news';
    final title = _titleCtrl.text.trim();
    final description = _descCtrl.text.trim();

    final wantsShopItem = _attachItemId.isNotEmpty || _productPhotos.isNotEmpty;
    final shopMode = TvPublishRules.shopMode(
      isAd: isAd,
      isNews: isNews,
      openShop: _openShop,
      attachItemId: _attachItemId,
      hideShopOption: widget.hideShopOption,
    );
    if (shopMode && !wantsShopItem) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('tv_shop_photo_required'))),
      );
      return;
    }

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('err_auth'))),
      );
      return;
    }

    setState(() {
      _publishing = true;
      _uploadProgress = 0;
      _publishStage = context.tr('tv_publish_compressing');
    });

    // Юкланган видео [_uploadedVideo]да сақланади: хато бўлса қайта уриниш уни қайта сиқмайди ва юкламайди
    // (тезлик аудити 2026-12-15). Ёзувга тушмагани экран ёпилганда ўчирилади ([_dropUploadedVideo]); ёзувга
    // юборилиб натижаси номаълум қолгани ([_videoMaybeUsed]) — ўчирилмайди.
    var completed = false;
    var writeSent = false;
    try {
      final phoneRaw = user.phoneNumber ?? user.uid;
      final phone = canonicalPhoneId(phoneRaw);
      final geo = await TvClipGeo.resolveForPublisher(ownerPhone: phone);
      final districtId = geo.districtId;
      final districtLabel = geo.districtLabel;

      final ownerName = await resolveLocalTvOwnerGivenName(phone: phone);
      final ownerDisplay = tvOwnerDisplayName(ownerName);

      final source = _videoFile!.path;
      if (_uploadedVideo != null && _uploadedVideo!.source != source) _dropUploadedVideo();
      var uploaded = _uploadedVideo;
      if (uploaded == null) {
        final up = await _uploadPickedVideo(phone);
        uploaded = (source: source, videoUrl: up.videoUrl, posterUrl: up.posterUrl, localPath: up.localPath);
        _uploadedVideo = uploaded;
      }
      if (!mounted) return;
      final videoUrl = uploaded.videoUrl;
      final posterUrl = uploaded.posterUrl;

      if (isAd) {
        setState(() {
          _publishStage = context.tr('tv_ad_publishing');
          _progressDeterminate = false;
        });
        // Видео ёзувга юборилмоқда: жавоб келмаса (таймаут) клип серверда яратилган бўлиши мумкин.
        writeSent = true;
        _videoMaybeUsed = true;
        // Реклама модерациядан ўтмайди — CF тўлов заҳоти `active` қилиб
        // яратади (🔴1/3 қарори). `scope`/`regionId` — CF'да нархни қайта
        // текшириш ва feed'да «вилоят»/«республика» бирлаштириш учун.
        final result = await TvAdService.publishTvAd(
          idempotencyKey: _adIdempotencyKey,
          videoUrl: videoUrl,
          posterUrl: posterUrl,
          title: title,
          price: int.tryParse(_priceCtrl.text.trim()) ?? 0,
          districtId: districtId,
          districtLabel: districtLabel,
          ownerName: ownerDisplay,
          description: description,
          durationDays: _adDurationDays,
          tier: _adTier,
          scope: _adScope,
          regionId: geo.regionId,
          showPhone: _showPhone,
          shopItemId: widget.adPrefill?.shopItemId ?? '',
          socialNoticeVersion: TvSocial.adNoticeVersion,
          searchTokens: TvClipSearch.buildTokens(
            title: title,
            description: description,
            districtLabel: districtLabel,
            category: 'ad',
            ownerName: ownerDisplay,
          ),
        );
        completed = true;
        _uploadedVideo = null; // клипга тегишли — энди ўчирилмайди
        final adClipId = (result['clipId'] ?? '').toString().trim();
        if (adClipId.isNotEmpty) widget.onClipCreated?.call(adClipId);
        if (!mounted) return;
        final paid = (result['price'] as num?)?.toInt() ?? 0;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              paid > 0
                  ? context
                      .tr('tv_ad_published_paid')
                      .replaceAll('{price}', formatMoney(paid))
                  : context.tr('tv_ad_published_free'),
            ),
          ),
        );
        await _showLocalPreview(uploaded.localPath);
        if (!mounted) return;
        await VideoCompress.deleteAllCache();
        if (!mounted) return;
        Navigator.pop(context, true);
        return;
      }

      // `product` / `service` / авто-`news` йўли.
      final settingsSnap = await FirebaseFirestore.instance
          .collection('settings')
          .doc('app')
          .get();
      final autoApprove = settingsSnap.data()?['tvAutoApprove'] == true;

      String shopItemId = _attachItemId;
      var newShopItem = false;
      // Розилик ва тармоқлар — экранда кўрсатилганлар (тур «Янгилик» бўлса «Менинг каналим»сиз).
      final socialNets = _effectiveSocialNetworks;
      var clipPrice = int.tryParse(_priceCtrl.text.trim()) ?? 0;
      if (!mounted) return;

      if (shopMode) {
        setState(
            () => _publishStage = context.tr('tv_publish_photo_uploading'));
        await _shopRepo.ensureShop(
          ownerPhone: phone,
          name: ownerDisplay,
        );
        if (_attachItemId.isEmpty) {
          // Танлангач юклаш бошланган — фақат тугамаганлари кутилади, йиқилгани қайта юкланади (B).
          final photoUrls = await _photoUploads.urlsFor(_productPhotoPaths);
          _photoUploads.commit(photoUrls);
          shopItemId = await _shopRepo.createItem(
            TvShopItem(
              // Экран очилгандаги ID — қайта уриниш иккинчи товар яратмайди (C).
              id: _newShopItemId,
              ownerPhone: phone,
              ownerName: ownerDisplay,
              title: title,
              price: clipPrice,
              photoUrl: photoUrls.isNotEmpty ? photoUrls.first : '',
              photoUrls: photoUrls,
              kind: _category,
              districtId: districtId,
              districtLabel: districtLabel,
              description: description,
              socialConsent: socialNets.isNotEmpty,
              // «Бозорлар» 2b (эга 2026-11-15): дўкон товари ДОИМ олдиндан модерацияда; `tvAutoApprove` фақат
              // клипга тегишли (эга қарори 6 — клип мантиғи ўзгармайди).
              status: 'pending',
            ),
          );
          newShopItem = true;
          // Товар яратилди — клип ёзиш кейин йиқилса, қайта уриниш ИККИНЧИ товар
          // яратмасин: шу товарга боғланади (аудит C-2, такрорий юборишга қарши).
          _attachItemId = shopItemId;
        } else {
          final existing = await _shopRepo.fetchItem(_attachItemId);
          if (existing != null && existing.price > 0) {
            clipPrice = existing.price;
          }
        }
      }

      // 5. Firestore'га ёзиш
      final clip = TvClip(
        id: '',
        videoUrl: videoUrl,
        posterUrl: posterUrl,
        title: title,
        price: clipPrice,
        districtId: districtId,
        districtLabel: districtLabel,
        ownerPhone: phone,
        // Махфийлик 2-қисм (эга 2026-12-15, шартнома §2): оммавий эга калити — Auth uid (rules `== request.auth.uid`).
        ownerUid: tvMyAuthUid(),
        ownerName: ownerDisplay,
        category: _category,
        expiresAt:
            isNews ? DateTime.now().add(const Duration(hours: 24)) : null,
        description: description,
        // Эга 2026-12-08: СМ таклифи видеоси алоҳида модерациясиз — `tvAutoApprove`дан қатъи назар дарҳол `active`
        // (rules `tvClipSmOfferVideo`); AVAGram лентасига — фақат админ рухсати (feedApproval — сервер ёзади).
        status: tvClipCreateStatus(linkKind: widget.linkKind, productVideo: _productVideo, autoApprove: autoApprove),
        showPhone: _showPhone,
        shopItemId: shopItemId,
        linkKind: widget.linkKind,
        linkId: widget.linkId,
        linkItemId: widget.linkItemId,
        productVideo: _productVideo,
        socialConsent: socialNets.isNotEmpty,
        socialNetworks: socialNets.toList(),
        searchTokens: TvClipSearch.buildTokens(
          title: title,
          description: description,
          districtLabel: districtLabel,
          category: _category,
          ownerName: ownerDisplay,
        ),
      );

      // Экран очилгандаги ID + `set` + таймаут (C): қайта уринишда клип серверда бор ва ўзиники бўлса иккинчи
      // ёзув юборилмайди (rules: эга янгилашида `createdAt`/`status` ўзгармайди — тўлиқ `set` рад этиларди).
      final clipRef = FirebaseFirestore.instance.collection('tv_clips').doc(_newClipId);
      final clipData = {
        ...clip.toMap(),
        ...TvPublishRules.socialConsentFields(
          networks: socialNets,
          version: TvPublishRules.socialConsentVersion(socialNets),
          serverTime: FieldValue.serverTimestamp(),
        ),
      };
      writeSent = true;
      _videoMaybeUsed = true;
      await _clipCreator.create(
        id: clipRef.id,
        write: () => clipRef.set(clipData),
        check: () => checkOwnDoc(clipRef, isMine: (d) => canonicalPhoneId('${d['ownerPhone'] ?? ''}') == phone),
      );
      completed = true;
      _uploadedVideo = null; // клипга тегишли — энди ўчирилмайди
      widget.onClipCreated?.call(clipRef.id);
      if (shopItemId.isNotEmpty) {
        await _shopRepo.addClipToItem(
          itemId: shopItemId,
          clipId: clipRef.id,
        );
      }

      if (!mounted) return;
      final lines = <String>[
        context.tr(clip.status == 'active' ? 'tv_publish_success' : 'tv_publish_pending'),
        if (newShopItem) context.tr('listing_mod_submitted'),
      ];
      if (isNews) {
        lines.add(context.tr('tv_publish_marked_news'));
      }
      if (socialNets.isNotEmpty) {
        lines.add(context.tr('tv_social_queued'));
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(lines.join('\n'))),
      );
      // Биринчи видео табриги (эга, 2026-10-31) — фақат дарҳол ФАОЛ бўлганда; текширувга
      // кетган видеода одатдаги snack қолади. Ойна ёпилгач оқим ўзгармайди (превью → `pop(true)`).
      await maybeCelebrateFirstClip(
        context,
        ownerPhone: phone,
        clipId: clipRef.id,
        active: clip.status == 'active',
        ownerClipIds: () async => [
          for (final c in await TvClipsRepository().fetchByOwner(phone, limit: 2)) c.id,
        ],
      );
      if (!mounted) return;
      await _showLocalPreview(uploaded.localPath);
      if (!mounted) return;
      await VideoCompress.deleteAllCache();
      if (!mounted) return;
      Navigator.pop(context, true);
    } on FirebaseFunctionsException catch (e) {
      if (writeSent && !completed) _afterWriteFailed(e);
      final msg = e.message == 'SHOP_ITEM_INVALID'
          ? (mounted ? context.tr('tv_ad_shop_item_invalid') : '')
          : e.code == 'failed-precondition' && e.message == 'insufficient_balance'
              ? (mounted ? context.tr('tv_ad_insufficient_balance') : '')
              : (mounted ? userErrorMessage(context, e) : '');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (writeSent && !completed) _afterWriteFailed(e);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userErrorMessage(context, e))),
      );
    } finally {
      // Клип яратилмаган бўлса юкланган видео/постер аввал дарров ўчириларди; энди қайта уриниш учун сақланади
      // (баланс тўлдирилгач ёки тармоқ қайтгач қайта юкланмайди). Экран ёпилган бўлса — ёзувга тушмагани шу ерда
      // ўчади (dispose юклаш тугашидан олдин ўтиб кетган бўлиши мумкин).
      if (!mounted) _dropUploadedVideo();
      if (mounted) {
        setState(() {
          _publishing = false;
          _progressDeterminate = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Вебда янги видео юклаб бўлмайди (`dart:io File`, `VideoPlayerController.file`, `putFile`) —
    // эга, 2026-10-30, Q-2: «фақат иловада». Таҳрир (файлсиз) вебда ҳам ишлайди.
    if (kIsWeb && !_isEdit) return const _TvPublishAppOnly();
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        leading: const BackButton(color: Colors.black87),
        title: Text(
          context.tr(_isEdit
              ? 'tv_publish_edit_title'
              : _productVideo
                  ? 'product_video_publish_title'
                  : 'tv_publish_title'),
        ),
        backgroundColor: Colors.white,
        foregroundColor: Colors.black87,
        iconTheme: const IconThemeData(color: Colors.black87),
        actionsIconTheme: const IconThemeData(color: Colors.black87),
        elevation: 0.5,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _VideoPreviewCard(
                controller: _previewCtrl,
                editPosterUrl: _isEdit ? widget.editClip!.posterUrl : null,
                onPick: _publishing ? null : _showPickerSheet,
                hint: _productVideo && !_isEdit ? context.tr('product_video_limit_hint') : '',
              ),
              const SizedBox(height: 20),
              ..._fields(context),
              const SizedBox(height: 10),
              _LocationCard(
                label: _districtShown(context),
                showHint: !_isEdit,
              ),
              if (_isEdit && tvSocialTargets(widget.editClip!).isNotEmpty) ...[
                const SizedBox(height: 12),
                TvSocialWithdrawCard(
                  clip: widget.editClip!,
                  onWithdraw: () => TvClipsRepository().withdrawSocialConsent(widget.editClip!.id),
                ),
              ],
              const SizedBox(height: 20),
              // Тур танлаш ва унга боғлиқ созламалар (тариф пикери ёки
              // дўкон/ижтимоий тармоқлар) энг охирида — «Тасдиқлаш»дан
              // тўғридан-тўғри олдин: эга умумий маълумотни (ном/нарх/
              // тавсиф/жойлашув) аввал тўлдиради, кейин турни танлайди.
              if (TvPublishRules.showCategorySelector(
                categoryLocked: _categoryLocked,
                organicOnly: widget.organicOnly,
              )) ...[
                _categorySelector(context),
                const SizedBox(height: 16),
              ],
              if (!_isEdit && _category == 'ad') ...[
                ..._adPlacementIntro(context),
                TvAdTierPicker(
                  selectedTier: _adTier,
                  selectedDays: _adDurationDays,
                  pricing: _adPricing,
                  walletBalance: _walletBalance,
                  enabled: !_publishing,
                  onTierChanged: (t) => setState(() => _adTier = t),
                  onDaysChanged: (d) => setState(() => _adDurationDays = d),
                  selectedScope: _adScope,
                  scopeMultiplier: _adScopeMultiplier,
                  districtLabel: _districtShown(context),
                  onScopeChanged: (s) => setState(() => _adScope = s),
                  onTopUp: () => openWalletTopUp(Navigator.of(context)),
                  onTopUpAmount: (a) =>
                      openWalletTopUp(Navigator.of(context), suggestedAmount: a),
                ),
                const SizedBox(height: 12),
                const _AdSocialNotice(),
                const SizedBox(height: 16),
              ],
              if (!_isEdit && _category != 'ad') ...[
                // Дўкон/маҳсулот — «Янгилик»га тегишли эмас (24 соатда
                // ўзи ўчади, витринага боғланмайди).
                if (_category != 'news' && !widget.hideShopOption)
                  ..._shopSection(context),
                TvSocialPicker(
                  selected: _effectiveSocialNetworks,
                  sellerChannel: _sellerChannelOffered ? _sellerChannel : '',
                  consent: _consentValid,
                  onToggle: (id, on) => setState(() {
                    if (on) {
                      _socialNetworks.add(id);
                      // Янги тармоққа рози бўлганини алоҳида тасдиқласин.
                      _socialConsentChecked = false;
                    } else {
                      _socialNetworks.remove(id);
                    }
                  }),
                  onConsent: (v) => setState(() {
                    _socialConsentChecked = v;
                    _consentNets = {..._effectiveSocialNetworks};
                  }),
                ),
              ],
              const SizedBox(height: 8),
              if (_publishing) ...[
                _PublishProgress(
                  determinate: _progressDeterminate,
                  progress: _uploadProgress,
                  stage: _publishStage,
                ),
                const SizedBox(height: 16),
              ],
              _SubmitButton(
                isEdit: _isEdit,
                busy: _publishing,
                enabled: !_publishing && !_adInsufficientBalance,
                onPressed: _publish,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Ном / нарх / тавсиф / телефонни кўрсатиш — контроллерларга боғлиқ
  /// бўлгани учун State ичида қолади.
  List<Widget> _fields(BuildContext context) => [
        TextFormField(
          controller: _titleCtrl,
          maxLength: _titleMaxLen,
          decoration: InputDecoration(
            labelText: context.tr('tv_publish_name'),
            counterText: '',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
          validator: (v) => (v ?? '').trim().isEmpty
              ? context.tr('tv_publish_name_required')
              : null,
        ),
        const SizedBox(height: 14),
        // Эълон режимида бу МАҲСУЛОТ нархи (реклама нархи тариф×муддатдан
        // келади), шунинг учун ёрлиқ аниқлаштирилади.
        TextFormField(
          controller: _priceCtrl,
          keyboardType: TextInputType.number,
          enabled: _isEdit || _attachItemId.isEmpty,
          maxLength: 12,
          decoration: InputDecoration(
            labelText: context.tr(
              _category == 'ad'
                  ? 'tv_publish_price_product'
                  : 'tv_publish_price',
            ),
            suffixText: context.tr('currency_sum'),
            counterText: '',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 14),
        TextFormField(
          controller: _descCtrl,
          maxLines: 3,
          maxLength: _descMaxLen,
          decoration: InputDecoration(
            labelText: context.tr('tv_publish_description'),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 14),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: _showPhone,
          onChanged: (v) => setState(() => _showPhone = v),
          title: Text(
            context.tr('tv_publish_show_phone'),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          subtitle: Text(
            context.tr('tv_publish_show_phone_hint'),
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
        ),
        const SizedBox(height: 8),
      ];

  /// Тури — `ad`/`news` таҳририда ўзгартирилмайди. «Янгилик» фақат янги
  /// жойлашда танланади (🟡8) — авто-таклиф қилинади, лекин эга босса
  /// шу танлов қотиб қолади (_categoryTouched).
  ///
  /// 4-сегмент (иконка билан) торроқ телефонларда, айниқса рус тилида,
  /// сўз ўртасидан бўлиниб кетарди («Тов-ар»). Иконкалар олиб ташланди
  /// ва матн кичрайтирилди — тор экранда ҳам 1 қаторда сиғади.
  Widget _categorySelector(BuildContext context) => SegmentedButton<String>(
        // Танланган сегментдаги ✓ белгиси (showSelectedIcon) ортиқча жой
        // ейди — фон ранги (яшил тонланиш) танловни аллақачон кўрсатади.
        showSelectedIcon: false,
        style: SegmentedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          textStyle:
              const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
        segments: [
          ButtonSegment(
            value: 'product',
            label: Text(context.tr('tv_publish_product')),
          ),
          ButtonSegment(
            value: 'service',
            label: Text(context.tr('tv_publish_service')),
          ),
          if (!_isEdit && !widget.organicOnly)
            ButtonSegment(
              value: 'ad',
              label: Text(context.tr('tv_ad_label')),
            ),
          if (!_isEdit && !widget.organicOnly)
            ButtonSegment(
              value: 'news',
              label: Text(context.tr('tv_publish_news')),
            ),
        ],
        selected: {_category},
        onSelectionChanged: (v) => setState(() {
          _category = v.first;
          _categoryTouched = true;
        }),
      );

  /// «Дўкон очиш» блоки: мавжуд товарни танлаш ёки янги товар расмлари.
  List<Widget> _shopSection(BuildContext context) {
    final shopOn = _openShop || _attachItemId.isNotEmpty;
    return [
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        value: shopOn,
        onChanged: _attachItemId.isNotEmpty
            ? null
            : (v) => setState(() {
                  _openShop = v;
                  if (!v) {
                    _attachItemId = '';
                    _productPhotos.clear();
                  }
                }),
        title: Text(
          context.tr('tv_shop_open'),
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        subtitle: Text(context.tr('tv_shop_open_hint')),
      ),
      if (shopOn) ...[
        // Боғланган товар рўйхатда топилмаса (масалан эски саҳифадан ташқарида) — Dropdown қиймати рўйхатда
        // бўлмаслиги assert'га олиб келарди; танлов кўрсатилмайди, боғланиш ўзи сақланади.
        if (_myItems.isNotEmpty && (_attachItemId.isEmpty || _myItems.any((e) => e.id == _attachItemId))) ...[
          const SizedBox(height: 8),
          Text(
            context.tr('tv_shop_existing_item'),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          InputDecorator(
            decoration: InputDecoration(
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                isExpanded: true,
                value: _attachItemId,
                items: [
                  DropdownMenuItem(
                    value: '',
                    child: Text(context.tr('tv_shop_new_item')),
                  ),
                  for (final it in _myItems)
                    DropdownMenuItem(
                      value: it.id,
                      child: Text(it.title, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: widget.attachItemId.isNotEmpty
                    ? null
                    : _onExistingItemPicked,
              ),
            ),
          ),
        ],
        if (_attachItemId.isEmpty) ...[
          const SizedBox(height: 12),
          Text(
            context.tr('tv_shop_photo'),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            context.tr('tv_shop_photos_hint'),
            style: TextStyle(
              color: Colors.grey.shade600,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
          _ProductPhotoStrip(
            photos: _productPhotos,
            enabled: !_publishing,
            onAdd: _pickProductPhotos,
            onRemove: (i) => setState(() => _productPhotos.removeAt(i)),
          ),
          PhotoUploadProgressLine(queue: _photoUploads, paths: _productPhotoPaths),
        ],
      ],
      const SizedBox(height: 8),
    ];
  }

  /// Мавжуд товар танланганда — форма шу товар маълумотлари билан тўлади.
  void _onExistingItemPicked(String? id) {
    setState(() {
      _attachItemId = id ?? '';
      if (_attachItemId.isEmpty) return;
      final it = _myItems.firstWhere((e) => e.id == _attachItemId);
      _titleCtrl.text = it.title;
      _priceCtrl.text = it.price > 0 ? '${it.price}' : '';
      _descCtrl.text = it.description;
      _category = it.kind;
      _productPhotos.clear();
    });
  }
}

/// Танланган видео превьюси; таҳрирда — эски постер «алмаштириш» ёзуви билан.
class _VideoPreviewCard extends StatelessWidget {
  const _VideoPreviewCard({
    required this.controller,
    required this.editPosterUrl,
    required this.onPick,
    this.hint = '',
  });

  final VideoPlayerController? controller;
  final String? editPosterUrl;
  final VoidCallback? onPick;

  /// Бўш эмас бўлса — танлаш матни остида кичик изоҳ (маҳсулот видеоси: «10 сониягача»).
  final String hint;

  @override
  Widget build(BuildContext context) {
    final ctrl = controller;
    final ready = ctrl != null && ctrl.value.isInitialized;
    return GestureDetector(
      onTap: onPick,
      child: Container(
        height: 280,
        decoration: BoxDecoration(
          color: Colors.grey.shade100,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.grey.shade300),
        ),
        clipBehavior: Clip.antiAlias,
        child: ready
            ? Stack(
                fit: StackFit.expand,
                children: [
                  Center(
                    child: AspectRatio(
                      aspectRatio: ctrl.value.aspectRatio,
                      child: VideoPlayer(ctrl),
                    ),
                  ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: const BoxDecoration(
                        color: Colors.black54,
                        shape: BoxShape.circle,
                      ),
                      child:
                          const Icon(Icons.edit, color: Colors.white, size: 18),
                    ),
                  ),
                ],
              )
            : editPosterUrl != null
                ? Stack(
                    fit: StackFit.expand,
                    children: [
                      TvClipPoster(url: editPosterUrl!),
                      ColoredBox(
                        color: Colors.black26,
                        child: Center(
                          child: Text(
                            context.tr('tv_publish_replace_video'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ),
                    ],
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.video_call_rounded,
                          size: 56, color: Colors.grey.shade400),
                      const SizedBox(height: 8),
                      Text(
                        context.tr('tv_publish_pick_video'),
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (hint.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(hint, style: TextStyle(color: Colors.grey.shade600, fontSize: 13)),
                      ],
                    ],
                  ),
      ),
    );
  }
}

/// Товар расмлари тасмаси — биринчиси муқова.
class _ProductPhotoStrip extends StatelessWidget {
  const _ProductPhotoStrip({
    required this.photos,
    required this.enabled,
    required this.onAdd,
    required this.onRemove,
  });

  final List<XFile> photos;
  final bool enabled;
  final VoidCallback onAdd;
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 108,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (var i = 0; i < photos.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.file(
                      File(photos[i].path),
                      width: 108,
                      height: 108,
                      fit: BoxFit.cover,
                      // 108 px катак — шу ўлчамда декод (тезлик аудити 2026-12-15).
                      cacheWidth: thumbCacheWidth(context, 108),
                    ),
                  ),
                  if (i == 0)
                    Positioned(
                      left: 6,
                      bottom: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          context.tr('tv_shop_cover'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    right: -4,
                    top: -4,
                    child: Material(
                      color: Colors.black87,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: enabled ? () => onRemove(i) : null,
                        child: const SizedBox(
                          width: 26,
                          height: 26,
                          child: Icon(Icons.close_rounded,
                              size: 16, color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (photos.length < TvShopItem.maxPhotos)
            GestureDetector(
              onTap: enabled ? onAdd : null,
              child: Container(
                width: 108,
                height: 108,
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.add_photo_alternate_outlined,
                        size: 32, color: Colors.grey.shade500),
                    const SizedBox(height: 4),
                    Text(
                      '${photos.length}/${TvShopItem.maxPhotos}',
                      style: TextStyle(
                        color: Colors.grey.shade700,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Пуллик реклама AVA'нинг расмий тармоқларига ҳам чиқиши — тўловдан олдин
/// очиқ айтилади (7-босқич; тармоқлар рўйхати сервер билан бир: [TvSocial.adForced]).
class _AdSocialNotice extends StatelessWidget {
  const _AdSocialNotice();

  @override
  Widget build(BuildContext context) {
    final names = [for (final id in TvSocial.adForced) context.tr(TvSocial.labelKey(id))].join(', ');
    return Row(
      key: const ValueKey('tv_ad_social_notice'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline_rounded, size: 18, color: Colors.grey.shade700),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            context.tr('tv_ad_social_notice').replaceAll('{networks}', names),
            style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
          ),
        ),
      ],
    );
  }
}

/// Ролик қайси ҳудудга бириктирилиши.
class _LocationCard extends StatelessWidget {
  const _LocationCard({required this.label, required this.showHint});

  final String label;
  final bool showHint;

  @override
  Widget build(BuildContext context) {
    final has = label.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.grey.shade50,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.grey.shade200),
          ),
          child: Row(
            children: [
              const Icon(Icons.location_on, color: Colors.grey, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  has ? label : context.tr('tv_publish_no_location'),
                  style: TextStyle(
                    fontSize: 14,
                    color: has ? Colors.black87 : Colors.grey,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (showHint) ...[
          const SizedBox(height: 6),
          Text(
            context.tr('tv_publish_location_hint'),
            style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
          ),
        ],
      ],
    );
  }
}

/// Юклаш прогресси — сиқиш босқичида фоиз номаълум (indeterminate).
class _PublishProgress extends StatelessWidget {
  const _PublishProgress({
    required this.determinate,
    required this.progress,
    required this.stage,
  });

  final bool determinate;
  final double progress;
  final String stage;

  @override
  Widget build(BuildContext context) {
    final pct = (progress * 100).toInt();
    final showPct = progress > 0 && progress < 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LinearProgressIndicator(
          value: determinate ? progress : null,
          backgroundColor: Colors.grey.shade200,
          color: AvaLight.ok,
          minHeight: 6,
          borderRadius: BorderRadius.circular(3),
        ),
        const SizedBox(height: 8),
        Text(
          stage.isNotEmpty ? '$stage${showPct ? ' $pct%' : ''}' : '$pct%',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13,
            color: Colors.grey.shade700,
          ),
        ),
      ],
    );
  }
}

class _SubmitButton extends StatelessWidget {
  const _SubmitButton({
    required this.isEdit,
    required this.busy,
    required this.enabled,
    required this.onPressed,
  });

  final bool isEdit;
  final bool busy;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 52,
      child: ElevatedButton.icon(
        onPressed: enabled ? onPressed : null,
        icon: busy
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white),
              )
            : Icon(isEdit ? Icons.save_rounded : Icons.publish_rounded),
        label: Text(
          context.tr(isEdit ? 'tv_publish_save' : 'tv_publish_submit'),
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: AvaLight.ok,
          foregroundColor: Colors.black,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          elevation: 2,
        ),
      ),
    );
  }
}

/// Вебда янги видео жойлаш ўрнига (эга, 2026-10-30, Q-2): сабаб ва орқага қайтиш.
class _TvPublishAppOnly extends StatelessWidget {
  const _TvPublishAppOnly();

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: Text(context.tr('tv_publish_title'))),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(AvaSpace.screen),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.phone_android_rounded, size: 48, color: c.brandText),
                const SizedBox(height: 12),
                Text(
                  context.tr('home_create_video_app_only'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16, height: 1.4, color: c.ink),
                ),
                const SizedBox(height: 16),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(120, 48)),
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: Text(context.tr('back')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}