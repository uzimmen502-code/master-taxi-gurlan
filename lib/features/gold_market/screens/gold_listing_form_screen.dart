import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/service_config_holder.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/idempotent_create.dart';
import '../../../core/utils/photo_upload_queue.dart';
import '../../../core/utils/user_error.dart';
import '../../ads/widgets/ad_district_field.dart' show AdDistrictValue, pickAdDistrict;
import '../../markets/data/market_listings_source.dart' show resolveRegionIdForDistrict;
import '../../markets/data/market_taxonomy_repository.dart';
import '../../markets/domain/market_taxonomy.dart';
import '../../markets/widgets/market_form_fields.dart' show marketChip, kMarketChipSpacing, kMarketChipRunSpacing;
import '../../my_shop/screens/main_shop_screen.dart' show loadMainShopName;
import '../../tv_market/domain/listing_status_view.dart';
import '../../tv_market/models/tv_shop.dart';
import '../../tv_market/repositories/tv_shop_repository.dart';
import '../../tv_market/screens/tv_publish_screen.dart';
import '../../tv_market/services/listing_renew_service.dart';
import '../../tv_market/services/product_video_access.dart';
import '../../tv_market/services/tv_storage_service.dart';
import '../data/gold_publish_mode.dart';
import '../domain/gold_listing_write.dart';
import '../domain/gold_market.dart';
import '../domain/gold_photos.dart';
import '../gold_labels.dart';
import '../widgets/gold_photo_editor.dart';

/// «Тилла бозори» эълон формаси (эга 2026-12-18, §5): БОСҚИЧМА-БОСҚИЧ — бўлим → маълумотлар → расм/видео → кўриб
/// чиқиш → нашр (`pending`, олдиндан модерация — маиший техника бозори қоидаси). Эга 2026-12-18: розилик қадами ЙЎҚ
/// (D5 бекор) — кўриб чиқишда «харидорлар рақамингизни кўриб қўнғироқ қилади» изоҳи.
///
/// Ёзиш — мавжуд [TvShopRepository] (`createItem` — форма очилгандаги ID билан идемпотент; `updateItem`); янги тизим
/// йўқ. Таҳрирда эга амаллари: «Сотилди», «Архивлаш» (эга `status` ёзади — rules P1), «Архивдан қайтариш» (сервер
/// `renewMarketListing` → `pending`).
class GoldListingFormScreen extends StatefulWidget {
  const GoldListingFormScreen({
    super.key,
    required this.ownerPhone,
    this.existing,
    this.initialCategory,
    this.startAtDetails = false,
    TvShopRepository? repository,
    this.loadTaxonomy,
    this.loadSellerName,
    this.loadShopName,
    this.initialDistrict,
    this.resolveRegionId,
    this.pickDistrict,
    this.pickGallery,
    this.pickCamera,
    this.uploadSet,
    this.deleteSet,
    this.addVideo,
    this.renewService,
    this.newItemId,
    this.onCreated,
  }) : _repo = repository;

  final String ownerPhone;
  final TvShopItem? existing;
  final String? initialCategory;

  /// [initialCategory] тўғри бўлса — бўлим қадами ўтказиб юборилади, форма ТАФСИЛОТЛАРдан бошланади (витрина «+»,
  /// «Яна қўшиш» — эга 2026-12-18 2-тур). «Орқага» — бўлим қадамига (бўлимни алмаштириш мумкин).
  final bool startAtDetails;
  final TvShopRepository? _repo;

  /// Тест учун алмаштириладиган қисмлар (сукут — мавжуд сервислар).
  final Future<MarketTaxonomy> Function()? loadTaxonomy;
  final Future<String> Function()? loadSellerName;
  final Future<String> Function(String phone)? loadShopName;
  final AdDistrictValue? initialDistrict;
  final Future<String> Function(String districtId)? resolveRegionId;
  final Future<AdDistrictValue?> Function(BuildContext context, AdDistrictValue current)? pickDistrict;
  final Future<List<String>> Function(int room)? pickGallery;
  final Future<String?> Function()? pickCamera;
  final Future<ShopPhotoSet> Function(String ownerPhone, String path)? uploadSet;
  final Future<void> Function(Iterable<String> urls)? deleteSet;
  final Future<void> Function(BuildContext context, String itemId)? addVideo;
  final ListingRenewService? renewService;
  final String? newItemId;

  /// ЯНГИ эълон ёзилгач (таҳрирда эмас) — эълон бўлими билан чақирилади. [openGoldListingForm] форма ёпилгач шу
  /// бўлим билан «Яна қўшиш» ойнасини кўрсатади (эга 2026-12-18, 2-тур).
  final void Function(String category)? onCreated;

  @override
  State<GoldListingFormScreen> createState() => _GoldListingFormScreenState();
}

/// Қадамлар.
enum GoldFormStep { category, details, media, review }

class _GoldListingFormScreenState extends State<GoldListingFormScreen> {
  late final TvShopRepository _repo = widget._repo ?? TvShopRepository();
  late final TvStorageService _storage = TvStorageService();

  TvShopItem? get _old => widget.existing;
  bool get _isEdit => _old != null;

  late String _category = _old?.category ?? (kGoldCategoryIds.contains(widget.initialCategory) ? widget.initialCategory! : '');

  late GoldFormStep _step = _isEdit || (widget.startAtDetails && _category.isNotEmpty)
      ? GoldFormStep.details
      : GoldFormStep.category;

  String _attr(String k) {
    final v = _old?.attrs[k];
    return v == null ? '' : '$v';
  }

  late final _title = TextEditingController(text: _old?.title ?? '');
  late final _desc = TextEditingController(text: _old?.description ?? '');
  late final _weight = TextEditingController(
      text: _old?.attrs[GoldAttr.weightMg] is int ? formatGoldWeight(_old!.attrs[GoldAttr.weightMg] as int) : '');
  late final _price = TextEditingController(text: (_old?.price ?? 0) > 0 ? '${_old!.price}' : '');
  late final _chainLen = TextEditingController(text: _attr(GoldAttr.chainLenCm));
  late final _seller = TextEditingController(text: _old?.sellerName ?? '');
  late final _landmark = TextEditingController(text: _old?.landmark ?? '');

  late final Map<String, String> _opt = {
    for (final k in [
      GoldAttr.condition,
      GoldAttr.purity,
      GoldAttr.goldColor,
      GoldAttr.stone,
      GoldAttr.ringSize,
      GoldAttr.setKind,
      GoldAttr.bargain,
      GoldAttr.hasDocs,
    ])
      k: _attr(k),
  };

  late AdDistrictValue _district = _old != null
      ? AdDistrictValue(districtId: _old!.districtId, regionId: _old!.regionId, label: _old!.districtLabel)
      : widget.initialDistrict ??
          AdDistrictValue(
            districtId: ServiceConfigHolder.districtId.trim(),
            regionId: ServiceConfigHolder.regionId.trim(),
            label: ServiceConfigHolder.districtLabel.trim(),
          );

  late List<GoldPhoto> _photos = _old == null ? <GoldPhoto>[] : goldPhotosOf(_old!);

  Map<String, GoldFieldError> _errors = const {};
  String? _photoError;
  String? _error;
  bool _busy = false;
  bool _wantVideo = false;
  bool _pv = ProductVideoAccessService.cached?.enabled ?? false;
  MarketTaxonomy? _taxonomy = MarketTaxonomyRepository.cached;

  /// Янги эълон ID'си — форма очилганда БИР марта (қайта «Нашр» иккинчи эълон яратмайди).
  late final String _newItemId = widget.newItemId ?? newFirestoreAutoId();

  late final GoldPhotoUploads _uploads = GoldPhotoUploads(
    uploadSet: (path) => (widget.uploadSet ?? (phone, p) => _storage.uploadShopPhotoSetFromPath(ownerPhone: phone, path: p))(
        widget.ownerPhone, path),
    deleteSet: widget.deleteSet ?? (widget.uploadSet == null ? _storage.deleteShopPhotoSet : null),
    onChanged: () {
      if (mounted) setState(() {});
    },
  );

  @override
  void initState() {
    super.initState();
    if (widget.loadTaxonomy != null || _taxonomy == null) _loadTaxonomy();
    if (!_isEdit) _prefillSeller();
    // Нашрдан кейинги изоҳ учун авто тасдиқ ҳолати — олдиндан, сеансда бир марта.
    if (!_isEdit) GoldPublishMode.isAuto();
    if (ProductVideoAccessService.cached == null) {
      ProductVideoAccessService.get().then((v) {
        if (mounted && v.enabled != _pv) setState(() => _pv = v.enabled);
      }, onError: (Object e) => debugPrint('[GoldForm] GOLD_VIDEO_ACCESS_FAILED: ${e.runtimeType}'));
    }
  }

  Future<void> _loadTaxonomy() async {
    try {
      final t = await (widget.loadTaxonomy ?? MarketTaxonomyRepository.load)();
      if (mounted) setState(() => _taxonomy = t);
    } catch (e) {
      debugPrint('[GoldForm] GOLD_TAXONOMY_LOAD_FAILED: ${e.runtimeType}');
    }
  }

  static Future<String> _prefsUserName() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getString('user_name') ?? '').trim();
  }

  /// D7: сотувчи исми профилдан (таҳрирланади).
  Future<void> _prefillSeller() async {
    try {
      final name = await (widget.loadSellerName ?? _prefsUserName)();
      if (!mounted || _seller.text.trim().isNotEmpty || name.isEmpty) return;
      final cut = name.length > kGoldSellerNameMax ? name.substring(0, kGoldSellerNameMax) : name;
      setState(() => _seller.text = cut);
    } catch (e) {
      debugPrint('[GoldForm] GOLD_SELLER_NAME_FAILED: ${e.runtimeType}');
    }
  }

  @override
  void dispose() {
    unawaited(_uploads.close());
    for (final c in [_title, _desc, _weight, _price, _chainLen, _seller, _landmark]) {
      c.dispose();
    }
    super.dispose();
  }

  GoldDetailsInput _input() => GoldDetailsInput(
        category: _category,
        title: _title.text,
        description: _desc.text,
        condition: _opt[GoldAttr.condition]!,
        purity: _opt[GoldAttr.purity]!,
        weightText: _weight.text,
        priceText: _price.text,
        goldColor: _opt[GoldAttr.goldColor]!,
        stone: _opt[GoldAttr.stone]!,
        ringSize: _opt[GoldAttr.ringSize]!,
        chainLenText: _chainLen.text,
        setKind: _opt[GoldAttr.setKind]!,
        bargain: _opt[GoldAttr.bargain]!,
        hasDocs: _opt[GoldAttr.hasDocs]!,
        sellerName: _seller.text,
        districtId: _district.districtId,
        landmark: _landmark.text,
      );

  // ── Қадамлар ──

  void _go(GoldFormStep s) => setState(() {
        _step = s;
        _error = null;
      });

  void _next() {
    switch (_step) {
      case GoldFormStep.category:
        if (!kGoldCategoryIds.contains(_category)) {
          setState(() => _error = context.tr('gold_err_category'));
          return;
        }
        _go(GoldFormStep.details);
      case GoldFormStep.details:
        final errs = validateGoldDetails(_input());
        if (errs.isNotEmpty) {
          setState(() {
            _errors = errs;
            _error = context.tr('gold_err_fix_fields');
          });
          return;
        }
        _errors = const {};
        _go(GoldFormStep.media);
      case GoldFormStep.media:
        final e = validateGoldPhotoCount(_photos.length);
        if (e != null) {
          setState(() => _photoError = context.tr(e == GoldFieldError.required ? 'gold_err_photo_min' : 'gold_err_photo_max'));
          return;
        }
        _photoError = null;
        _go(GoldFormStep.review);
      case GoldFormStep.review:
        _publish();
    }
  }

  void _back() {
    if (_step.index == 0 || _busy) return;
    _go(GoldFormStep.values[_step.index - 1]);
  }

  // ── Расмлар ──

  Future<List<String>> _defaultGallery(int room) async {
    final picked = await pickGalleryPhotos(room: room, imageQuality: 92);
    return [for (final f in picked) f.path];
  }

  Future<String?> _defaultCamera() async {
    final f = await ImagePicker().pickImage(
      source: ImageSource.camera,
      maxWidth: kPhotoPickMaxSide,
      maxHeight: kPhotoPickMaxSide,
      imageQuality: 92,
    );
    return f?.path;
  }

  void _addLocal(List<String> paths) {
    final room = kGoldMaxPhotos - _photos.length;
    final added = [
      for (final p in paths.take(room))
        if (p.isNotEmpty && !_photos.any((x) => x.localPath == p)) GoldPhoto.local(p),
    ];
    if (added.isEmpty) return;
    setState(() {
      _photos = [..._photos, ...added];
      _photoError = null;
    });
    // Танлангач дарров орқа фонда юкланади (3 ўлчам) — «Нашр» босилгунча кўпи тайёр.
    _uploads.start([for (final p in added) p.localPath!]);
  }

  Future<void> _pickGallery() async {
    final room = kGoldMaxPhotos - _photos.length;
    if (room <= 0) return;
    try {
      _addLocal(await (widget.pickGallery ?? _defaultGallery)(room));
    } catch (e) {
      debugPrint('[GoldForm] GOLD_PICK_GALLERY_FAILED: ${e.runtimeType}');
    }
  }

  Future<void> _pickCamera() async {
    if (_photos.length >= kGoldMaxPhotos) return;
    try {
      final p = await (widget.pickCamera ?? _defaultCamera)();
      if (p != null) _addLocal([p]);
    } catch (e) {
      debugPrint('[GoldForm] GOLD_PICK_CAMERA_FAILED: ${e.runtimeType}');
      if (mounted) setState(() => _photoError = context.tr('gold_err_camera'));
    }
  }

  // ── Нашр ──

  Future<String> _shopName() async {
    try {
      final n = (await (widget.loadShopName ?? loadMainShopName)(widget.ownerPhone)).trim();
      if (n.isNotEmpty) return n;
    } catch (e) {
      debugPrint('[GoldForm] GOLD_SHOP_NAME_FAILED: ${e.runtimeType}');
    }
    return mounted ? context.tr('my_shop_title') : '';
  }

  Future<GoldPlace> _place() async {
    var region = _district.regionId.trim();
    if (region.isEmpty && _district.districtId.isNotEmpty) {
      region = await (widget.resolveRegionId ?? resolveRegionIdForDistrict)(_district.districtId);
    }
    return GoldPlace(
      districtId: _district.districtId,
      regionId: region,
      districtLabel: goldDistrictLabelOf(_district.label),
    );
  }

  Future<void> _defaultAddVideo(BuildContext context, String itemId) => Navigator.of(context).push(MaterialPageRoute<void>(
      // Мавжуд маҳсулот видеоси оқими (≤10 с, оддий видео) — бошқа бозорлар билан бир хил.
      builder: (_) => TvPublishScreen(attachItemId: itemId, productVideo: _pv, organicOnly: _pv)));

  Future<void> _publish() async {
    if (_busy) return;
    final input = _input();
    final errs = validateGoldDetails(input);
    if (errs.isNotEmpty) {
      return setState(() {
        _errors = errs;
        _step = GoldFormStep.details;
        _error = context.tr('gold_err_fix_fields');
      });
    }
    if (validateGoldPhotoCount(_photos.length) != null) {
      return setState(() {
        _step = GoldFormStep.media;
        _photoError = context.tr('gold_err_photo_min');
      });
    }
    if (widget.ownerPhone.isEmpty) return setState(() => _error = context.tr('bizprod_err_generic'));
    setState(() {
      _busy = true;
      _error = null;
    });
    final started = DateTime.now();
    try {
      final sets = await _uploads.setsFor(_photos);
      final place = await _place();
      String itemId;
      bool submitted;
      if (_isEdit) {
        itemId = _old!.id;
        final patch = buildGoldEditPatch(_old!, input: input, place: place, photos: sets);
        submitted = goldEditResubmits(_old!, patch);
        _uploads.commit(sets);
        await _repo.updateItem(itemId, patch);
      } else {
        final shop = await _shopName();
        await _repo.ensureShop(ownerPhone: widget.ownerPhone, name: shop);
        final tx = _taxonomy;
        final item = buildGoldNewItem(
          id: _newItemId,
          ownerPhone: widget.ownerPhone,
          shopName: shop,
          input: input,
          place: place,
          photos: sets,
          taxonomyVersion: tx?.market(kGoldMarketId) == null ? 0 : tx!.version,
        );
        // Расмлар ёзувга юборилди: натижа номаълум бўлса ҳам (таймаут) улар энди ўчирилмайди.
        _uploads.commit(sets);
        itemId = await _repo.createItem(item);
        submitted = true;
        widget.onCreated?.call(input.category);
      }
      _log(_isEdit ? 'update' : 'create', 'ok', started, itemId: itemId);
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        key: ValueKey(submitted ? 'gold_snack_submitted' : 'gold_snack_saved'),
        content: Text(context.tr(submitted ? 'listing_mod_submitted' : 'bizprod_saved')),
      ));
      if (!_isEdit && _wantVideo) await (widget.addVideo ?? _defaultAddVideo)(context, itemId);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      _log(_isEdit ? 'update' : 'create', 'error', started, code: e.runtimeType.toString());
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = userErrorMessage(context, e, fallbackKey: 'bizprod_err_generic');
      });
    }
  }

  /// Структурали лог (24-банд): телефон/исм ёзилмайди.
  void _log(String action, String result, DateTime started, {String itemId = '', String? code}) => debugPrint(
      '[GoldForm] {"module":"gold_market","action":"$action","itemId":"$itemId","result":"$result"'
      '${code == null ? '' : ',"errorCode":"$code"'},"photos":${_photos.length},'
      '"duration":${DateTime.now().difference(started).inMilliseconds}}');

  // ── Эга амаллари (таҳрирда) ──

  Future<bool> _confirm(String titleKey, String bodyKey) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr(titleKey)),
        content: Text(ctx.tr(bodyKey)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
          TextButton(key: const ValueKey('gold-confirm-ok'), onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.tr('gold_confirm_yes'))),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _ownerAction(String action) async {
    if (_busy || _old == null) return;
    final item = _old!;
    final (titleKey, bodyKey) = switch (action) {
      'sold' => ('gold_action_sold', 'gold_confirm_sold'),
      'archived' => ('gold_action_archive', 'gold_confirm_archive'),
      _ => ('gold_action_unarchive', 'gold_confirm_unarchive'),
    };
    if (!await _confirm(titleKey, bodyKey) || !mounted) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final started = DateTime.now();
    try {
      if (action == 'unarchive') {
        // Эга `pending` ёзолмайди (rules) — сервер ўтказади (идемпотент).
        await (widget.renewService ?? ListingRenewService()).renew(collection: 'tv_shop_items', id: item.id);
      } else {
        await _repo.updateItem(item.id, {'status': action});
      }
      _log('status_$action', 'ok', started, itemId: item.id);
      if (!mounted) return;
      messenger?.showSnackBar(SnackBar(
        content: Text(context.tr(action == 'unarchive' ? 'listing_mod_submitted' : 'gold_status_saved')),
      ));
      Navigator.of(context).pop(true);
    } catch (e) {
      _log('status_$action', 'error', started, itemId: item.id, code: e.runtimeType.toString());
      if (!mounted) return;
      setState(() => _busy = false);
      messenger?.showSnackBar(SnackBar(
        content: Text(action == 'unarchive'
            ? context.tr(renewErrorKey(e))
            : userErrorMessage(context, e, fallbackKey: 'bizprod_err_generic')),
      ));
    }
  }

  Widget? _ownerMenu() {
    final item = _old;
    if (item == null) return null;
    final v = listingStatusView(item);
    final actions = <(String, String)>[
      if (canMarkSold(item)) ('sold', 'gold_action_sold'),
      if (canArchive(item)) ('archived', 'gold_action_archive'),
      if (v.canUnarchive) ('unarchive', 'gold_action_unarchive'),
    ];
    if (actions.isEmpty) return null;
    return PopupMenuButton<String>(
      key: const ValueKey('gold-owner-menu'),
      enabled: !_busy,
      onSelected: _ownerAction,
      itemBuilder: (ctx) => [
        for (final (id, key) in actions) PopupMenuItem(key: ValueKey('gold-owner-$id'), value: id, child: Text(ctx.tr(key))),
      ],
    );
  }

  // ── UI ──

  String? _errText(String field) {
    final e = _errors[field];
    if (e == null) return null;
    final key = switch ((field, e)) {
      (GoldField.weight, GoldFieldError.min) => 'gold_err_weight_min',
      (GoldField.weight, GoldFieldError.max) => 'gold_err_weight_max',
      (GoldField.weight, GoldFieldError.format) => 'gold_err_weight_format',
      (GoldField.price, GoldFieldError.format) || (GoldField.price, GoldFieldError.min) => 'gold_err_price',
      (GoldField.price, GoldFieldError.max) => 'gold_err_price',
      (GoldField.title, GoldFieldError.tooShort) => 'bizprod_err_name',
      (GoldField.chainLen, _) => 'gold_err_chain_len',
      (_, GoldFieldError.tooLong) => 'gold_err_too_long',
      (_, GoldFieldError.required) => 'market_err_required',
      _ => 'gold_err_fix_fields',
    };
    final range = goldChainLenRange(_category);
    return context
        .tr(key)
        .replaceAll('{min}', '${range?.$1 ?? ''}')
        .replaceAll('{max}', '${range?.$2 ?? ''}');
  }

  Widget _sectionTitle(String key, {bool required = false}) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 6),
        child: Text('${context.tr(key)}${required ? ' *' : ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
      );

  /// Ихтиёрий танлов: қайта босилса — бекор (танланмаган).
  Widget _options(String attr, List<String> values) => Wrap(
        key: ValueKey('gold-opt-$attr'),
        spacing: kMarketChipSpacing,
        runSpacing: kMarketChipRunSpacing,
        children: [
          for (final v in values)
            marketChip(
              context,
              key: ValueKey('gold-opt-$attr-$v'),
              label: goldOptionLabel(context, attr, v, taxonomy: _taxonomy),
              selected: _opt[attr] == v,
              onSelected: _busy ? null : (_) => setState(() => _opt[attr] = _opt[attr] == v ? '' : v),
            ),
        ],
      );

  Widget _field(
    String key,
    TextEditingController c, {
    required String labelKey,
    String? errorField,
    bool required = false,
    int? maxLength,
    int maxLines = 1,
    TextInputType? keyboard,
    List<TextInputFormatter>? formatters,
    String? suffix,
    String? helper,
  }) =>
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: TextField(
          key: ValueKey(key),
          controller: c,
          enabled: !_busy,
          maxLength: maxLength,
          maxLines: maxLines,
          minLines: 1,
          keyboardType: keyboard,
          inputFormatters: formatters,
          decoration: InputDecoration(
            labelText: '${context.tr(labelKey)}${required ? ' *' : ''}',
            suffixText: suffix,
            helperText: helper,
            helperMaxLines: 2,
            errorText: errorField == null ? null : _errText(errorField),
            border: const OutlineInputBorder(),
          ),
        ),
      );

  Widget _categoryStep() {
    final ids = goldCategoryIds(_taxonomy);
    final c = context.ava;
    return ListView(
      key: const ValueKey('gold-step-category'),
      padding: const EdgeInsets.all(16),
      children: [
        Text(context.tr('gold_step_category'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 2.8,
          children: [
            for (final id in ids)
              InkWell(
                key: ValueKey('gold-cat-$id'),
                borderRadius: BorderRadius.circular(12),
                onTap: _busy
                    ? null
                    : () {
                        setState(() => _category = id);
                        _next();
                      },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: _category == id ? c.brandSoft : null,
                    border: Border.all(color: _category == id ? c.brand : c.line, width: _category == id ? 1.5 : 1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.centerLeft,
                  child: Text(goldCategoryLabel(context, id, taxonomy: _taxonomy),
                      maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _districtTile() {
    final c = context.ava;
    final empty = _district.districtId.isEmpty;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: InkWell(
        key: const ValueKey('gold-district'),
        borderRadius: BorderRadius.circular(8),
        onTap: _busy
            ? null
            : () async {
                final picked = await (widget.pickDistrict ?? (ctx, cur) => pickAdDistrict(ctx, current: cur))(context, _district);
                if (picked != null && mounted) setState(() => _district = picked);
              },
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: '${context.tr('gold_field_district')} *',
            errorText: _errText(GoldField.district),
            prefixIcon: const Icon(Icons.place_outlined),
            border: const OutlineInputBorder(),
          ),
          child: Text(
            empty ? context.tr('ad_district_choose') : _district.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: empty ? c.ink3 : c.ink, fontWeight: empty ? FontWeight.w400 : FontWeight.w600),
          ),
        ),
      ),
    );
  }

  Widget _detailsStep() {
    final chain = goldChainLenRange(_category);
    final digits = [FilteringTextInputFormatter.digitsOnly];
    return ListView(
      key: const ValueKey('gold-step-details'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Text(goldCategoryLabel(context, _category, taxonomy: _taxonomy),
            key: const ValueKey('gold-details-category'), style: TextStyle(color: context.ava.ink2)),
        _field('gold-title', _title, labelKey: 'gold_field_title', errorField: GoldField.title, required: true, maxLength: kGoldTitleMax),
        _field('gold-weight', _weight,
            labelKey: 'gold_field_weight',
            errorField: GoldField.weight,
            required: true,
            keyboard: const TextInputType.numberWithOptions(decimal: true),
            formatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            suffix: context.tr('gold_unit_g'),
            helper: context.tr('gold_weight_hint')),
        _field('gold-price', _price,
            labelKey: 'gold_field_price',
            errorField: GoldField.price,
            required: true,
            keyboard: TextInputType.number,
            formatters: digits,
            suffix: context.tr('currency_sum')),
        _sectionTitle('gold_field_purity'),
        _options(GoldAttr.purity, kGoldPurities),
        _sectionTitle('gold_field_stone'),
        _options(GoldAttr.stone, kGoldStones),
        _sectionTitle('gold_field_color'),
        _options(GoldAttr.goldColor, kGoldColors),
        _sectionTitle('gold_field_condition'),
        _options(GoldAttr.condition, kGoldConditions),
        if (goldHasRingSize(_category)) ...[
          _sectionTitle('gold_field_ring_size'),
          _options(GoldAttr.ringSize, kGoldRingSizes),
        ],
        if (chain != null)
          _field('gold-chain-len', _chainLen,
              labelKey: 'gold_field_chain_len',
              errorField: GoldField.chainLen,
              keyboard: TextInputType.number,
              formatters: digits,
              suffix: context.tr('gold_unit_cm'),
              helper: '${chain.$1}–${chain.$2} ${context.tr('gold_unit_cm')}'),
        if (goldHasSetKind(_category)) ...[
          _sectionTitle('gold_field_set_kind'),
          _options(GoldAttr.setKind, kGoldSetKinds),
        ],
        _sectionTitle('gold_field_bargain'),
        _options(GoldAttr.bargain, kGoldYesNo),
        _sectionTitle('gold_field_has_docs'),
        _options(GoldAttr.hasDocs, kGoldYesNo),
        _field('gold-desc', _desc,
            labelKey: 'gold_field_description',
            errorField: GoldField.description,
            maxLength: kGoldDescriptionMax,
            maxLines: 4),
        _field('gold-seller', _seller,
            labelKey: 'gold_field_seller_name',
            errorField: GoldField.sellerName,
            required: true,
            maxLength: kGoldSellerNameMax),
        _districtTile(),
        _field('gold-landmark', _landmark,
            labelKey: 'gold_field_landmark',
            errorField: GoldField.landmark,
            maxLength: kGoldLandmarkMax,
            helper: context.tr('gold_landmark_hint')),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(context.tr('gold_seller_entered_note'),
              key: const ValueKey('gold-seller-entered-note'), style: TextStyle(fontSize: 12, color: context.ava.ink2)),
        ),
      ],
    );
  }

  Widget _mediaStep() {
    final c = context.ava;
    return ListView(
      key: const ValueKey('gold-step-media'),
      padding: const EdgeInsets.all(16),
      children: [
        GoldPhotoEditor(
          photos: _photos,
          enabled: !_busy,
          uploads: _uploads.queue,
          onChanged: (list) => setState(() {
            _photos = list;
            _photoError = null;
          }),
          onCamera: _pickCamera,
          onGallery: _pickGallery,
        ),
        if (_photoError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_photoError!, key: const ValueKey('gold-photo-error'), style: TextStyle(color: Colors.red.shade700)),
          ),
        const SizedBox(height: 18),
        // Видео — мавжуд маҳсулот видеоси оқими (≤10 с): янги эълонда нашрдан кейин очилади, таҳрирда — дарров.
        if (_isEdit)
          OutlinedButton.icon(
            key: const ValueKey('gold-video-edit'),
            onPressed: _busy ? null : () => (widget.addVideo ?? _defaultAddVideo)(context, _old!.id),
            icon: const Icon(Icons.videocam_outlined),
            label: Text(context.tr('gold_video_add')),
          )
        else
          CheckboxListTile(
            key: const ValueKey('gold-video-toggle'),
            contentPadding: EdgeInsets.zero,
            value: _wantVideo,
            onChanged: _busy ? null : (v) => setState(() => _wantVideo = v ?? false),
            title: Text(context.tr('gold_video_add')),
            subtitle: Text(context.tr('gold_video_hint'), style: TextStyle(fontSize: 12, color: c.ink2)),
          ),
      ],
    );
  }

  Widget _row(String labelKey, String value, {Key? key}) => value.trim().isEmpty
      ? const SizedBox.shrink()
      : Padding(
          key: key,
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 130, child: Text(context.tr(labelKey), style: TextStyle(color: context.ava.ink2))),
            Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w600))),
          ]),
        );

  Widget _reviewStep() {
    final d = _input();
    final mg = parseGoldWeightMg(d.weightText);
    final price = parseGoldPrice(d.priceText) ?? 0;
    final cover = _photos.isEmpty ? null : _photos.first;
    String opt(String attr) => _opt[attr]!.isEmpty ? '' : goldOptionLabel(context, attr, _opt[attr]!, taxonomy: _taxonomy);
    final c = context.ava;
    return ListView(
      key: const ValueKey('gold-step-review'),
      padding: const EdgeInsets.all(16),
      children: [
        if (cover != null)
          AspectRatio(
            key: const ValueKey('gold-review-cover'),
            aspectRatio: 4 / 3,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: GoldPhotoEditor.photoImage(context, cover, logical: 400, large: true),
            ),
          ),
        const SizedBox(height: 10),
        Text(d.title.trim(), key: const ValueKey('gold-review-title'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(formatMoney(price), key: const ValueKey('gold-review-price'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        _row('gold_field_category', goldCategoryLabel(context, d.category, taxonomy: _taxonomy)),
        _row('gold_field_weight', mg == null ? '' : '${formatGoldWeight(mg)} ${context.tr('gold_unit_g')}',
            key: const ValueKey('gold-review-weight')),
        _row('gold_field_purity', opt(GoldAttr.purity)),
        _row('gold_field_stone', opt(GoldAttr.stone)),
        _row('gold_field_color', opt(GoldAttr.goldColor)),
        _row('gold_field_condition', opt(GoldAttr.condition)),
        if (goldHasRingSize(d.category)) _row('gold_field_ring_size', opt(GoldAttr.ringSize)),
        if (goldChainLenRange(d.category) != null && d.chainLenText.trim().isNotEmpty)
          _row('gold_field_chain_len', '${d.chainLenText.trim()} ${context.tr('gold_unit_cm')}'),
        if (goldHasSetKind(d.category)) _row('gold_field_set_kind', opt(GoldAttr.setKind)),
        _row('gold_field_bargain', opt(GoldAttr.bargain)),
        _row('gold_field_has_docs', opt(GoldAttr.hasDocs)),
        _row('gold_field_seller_name', d.sellerName.trim()),
        _row('gold_field_district', _district.label),
        _row('gold_field_landmark', d.landmark.trim()),
        _row('gold_photos_label', '${_photos.length}'),
        if (d.description.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(d.description.trim()),
        ],
        const SizedBox(height: 14),
        // Эга 2026-12-18 (D5 бекор): розилик танлови йўқ — фақат изоҳ.
        Container(
          key: const ValueKey('gold-review-phone-info'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(10)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.phone_in_talk_outlined, size: 20, color: c.ink),
            const SizedBox(width: 8),
            Expanded(child: Text(context.tr('gold_review_phone_info'))),
          ]),
        ),
        const SizedBox(height: 8),
        Text(context.tr('gold_seller_entered_note'), style: TextStyle(fontSize: 12, color: c.ink2)),
        const SizedBox(height: 4),
        // Авто тасдиқ ёқиқ бўлса — «бир неча сониядан кейин бозорда кўринади» ([GoldPublishMode]).
        FutureBuilder<bool>(
          future: GoldPublishMode.isAuto(),
          builder: (context, snap) => Text(
            context.tr(GoldPublishMode.hintKey(snap.data ?? false)),
            key: const ValueKey('gold-review-publish-hint'),
            style: TextStyle(fontSize: 12, color: c.ink2),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = GoldFormStep.values.length;
    final menu = _ownerMenu();
    final last = _step == GoldFormStep.review;
    final view = _old == null ? null : listingStatusView(_old!);
    final status = view?.labelKey;
    // Сервер рад этган (тилла текшируви, кунлик чек — `rejectReason`, сервер тилида) — мавжуд «сабаб» матни.
    final reason = view?.reason ?? '';
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(context.tr(_isEdit ? 'gold_form_edit_title' : 'gold_form_title')),
          Text(
            context.tr('gold_form_step').replaceAll('{n}', '${_step.index + 1}').replaceAll('{total}', '$total'),
            key: const ValueKey('gold-step-indicator'),
            style: const TextStyle(fontSize: 12),
          ),
        ]),
        actions: [if (menu != null) menu],
      ),
      body: Column(children: [
        if (status != null)
          Container(
            key: const ValueKey('gold-status-banner'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            color: context.ava.brandSoft,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr(status), style: const TextStyle(fontWeight: FontWeight.w600)),
              if (reason.isNotEmpty)
                Text(
                  context.tr('listing_mod_reject_reason').replaceAll('{reason}', reason),
                  key: const ValueKey('gold-reject-reason'),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: Colors.red.shade800),
                ),
            ]),
          ),
        LinearProgressIndicator(value: (_step.index + 1) / total, minHeight: 3),
        Expanded(
          child: switch (_step) {
            GoldFormStep.category => _categoryStep(),
            GoldFormStep.details => _detailsStep(),
            GoldFormStep.media => _mediaStep(),
            GoldFormStep.review => _reviewStep(),
          },
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(_error!, key: const ValueKey('gold-form-error'), style: TextStyle(color: Colors.red.shade700)),
          ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(children: [
              if (_step.index > 0)
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('gold-back'),
                    onPressed: _busy ? null : _back,
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    child: Text(context.tr('gold_back')),
                  ),
                ),
              if (_step.index > 0) const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: FilledButton(
                  key: ValueKey(last ? 'gold-publish' : 'gold-next'),
                  onPressed: _busy ? null : _next,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  child: _busy
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(context.tr(last ? (_isEdit ? 'gold_save' : 'gold_publish') : 'gold_next')),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
