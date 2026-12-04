import 'dart:math';

import 'package:cloud_functions/cloud_functions.dart' show FirebaseFunctionsException;
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/foundation.dart' show Uint8List;
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../chat/screens/chat_screen.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/formatters.dart';
import '../../admin_web/services/admin_supermarket_service.dart' show SmImportPreview, SmImportResult, kSmImportMaxBytes;
import '../../bulk_images/bulk_images_screen.dart';
import '../../bulk_images/bulk_images_service.dart' show BulkImagesScope;
import '../../wholesale/services/wholesale_storage_service.dart';
import 'sm_farmer_offer_dialog.dart';
import 'sm_partner_orders_screen.dart';
import 'sm_partner_registration.dart';
import '../data/supermarket_repository.dart';
import '../domain/sm_import_errors.dart';
import '../domain/sm_offer.dart';
import '../domain/sm_taxonomy.dart';
import '../domain/sm_variety.dart';
import '../widgets/sm_showcase_widgets.dart' show SmShowcaseOfferCard;
import 'sm_partner_service.dart';

/// «Супермаркетга чиқариш» (эга 2026-11-28, а-вариант) — тасдиқланган Улгуржи сотувчиси ЎЗ таклифларини AVA
/// Супермаркетга қўяди: қўлда (гуруҳ/нав/сифат/қадоқ/нарх/қолдиқ/ҳолат) ёки Excel. Харидор «AVA Супермаркет»ни
/// кўради; модерациядан ўтгач сотувга чиқади. Тўлов кейинга қолдирилган (матнда айтилади).
class SmPartnerScreen extends StatefulWidget {
  const SmPartnerScreen(
      {super.key,
      this.service,
      this.loadTaxonomy,
      this.pickFile,
      this.bulkImagesScreen,
      this.addPhotos,
      this.loadCatalog,
      this.loadFarmerGroups,
      this.offerPrefill});

  /// Бозор/Улгуржи маҳсулотидан «ҳамкорлик орқали кўчириш» (эга 2026-12-03): кабинет юклангач — шу маҳсулот шакли
  /// (ном, расм, нарх, тавсиф тўлдирилган) ўзи очилади; ҳамкор фаол бўлмаса — очилмайди.
  final SmOfferPrefill? offerPrefill;

  /// Тест учун: деҳқон гуруҳлари; сукут — `getSupermarketAccess` кеши.
  final Future<Set<String>> Function()? loadFarmerGroups;

  /// Тест учун: каталог таклифлари (навлар тугмалари учун); сукут — [FirebaseSupermarketApi.loadOffers].
  final Future<List<SmOffer>> Function(SmTaxonomy tx)? loadCatalog;

  /// Тест учун: расм танлаш+юклаш (сукут — галерея → Storage). Юкланган ҳаволалар қайтади.
  final Future<List<String>> Function()? addPhotos;

  final SmPartnerService? service;

  /// Тест учун: «Расмларни оммавий юклаш» экрани (сукут — [BulkImagesScreen] smPartner).
  final Widget Function()? bulkImagesScreen;

  /// Тест учун; сукут — `taxonomy/supermarket`.
  final Future<SmTaxonomy> Function()? loadTaxonomy;
  final Future<({String name, Uint8List bytes})?> Function()? pickFile;

  @override
  State<SmPartnerScreen> createState() => _SmPartnerScreenState();
}

class _SmPartnerScreenState extends State<SmPartnerScreen> {
  late final SmPartnerService _svc = widget.service ?? SmPartnerService();
  SmTaxonomy _tx = SmTaxonomy.empty;
  List<SmPartnerOffer> _offers = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;
  SmImportPreview? _preview;
  SmImportResult? _result;

  /// «Гуруч — деҳқондан» оферта ҳолати (эски сервер / хато — null, карточка кўрсатилмайди).
  SmFarmerOfferInfo? _farm;

  /// «AVA ҳамкори» ҳолати (эга 2026-12-03); фаол бўлмаса — рўйхатдан ўтиш карточкаси (таклифлар юкланмайди).
  SmPartnerRegInfo? _reg;

  /// «Тайёр» кутаётган буюртмалар (эга 2026-12-03).
  int _pendingOrders = 0;

  /// Фаол бўлмаган ҳамкорнинг буюртмалари сони (аудит «тузат»): бўлса — кабинетда «Буюртмалар» қатори қолади.
  int _ordersTotal = 0;

  @override
  void initState() {
    super.initState();
    _load().then((_) {
      // Бозор маҳсулотидан кўчириш (эга 2026-12-03): фаол ҳамкорга — тўлдирилган шакл бир марта очилади.
      if (mounted && widget.offerPrefill != null && _reg != null && _reg!.isActive) _edit(null, widget.offerPrefill);
    });
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // Параллел (эга 2026-12-03: «юкланиши чўзилиб турипти») — кетма-кет совуқ старт вақтлари қўшилмасин.
      final txF = (widget.loadTaxonomy ?? () => FirebaseSupermarketApi().loadTaxonomy())();
      final regF = _svc.registration();
      final tx = await txF;
      final reg = await regF;
      if (!reg.isActive) {
        // Эга 2026-12-03 аудит «тузат»: тўхтатилган / чиққан / янги офертани кутаётган ҳамкор ҳам бажарилаётган
        // буюртмаларини кўради ва топширади (сервер forOrders рухсат беради); рўйхатдан ўтмаган — хато → 0.
        final orders = await _svc.myOrders().then<({int pending, int total})>((r) => (pending: r.pending, total: r.orders.length),
            onError: (Object e) => (pending: 0, total: 0));
        if (mounted) {
          setState(() {
            _tx = tx;
            _reg = reg;
            _pendingOrders = orders.pending;
            _ordersTotal = orders.total;
          });
        }
        return;
      }
      final offersF = _svc.myOffers();
      final farmF = _svc.farmerOffer().then<SmFarmerOfferInfo?>((v) => v, onError: (Object e) {
        debugPrint('[SmPartner] farmer offer: $e');
        return null;
      });
      // «Тайёр» кутаётган буюртмалар сони (эга 2026-12-03, 2-босқич); хато — 0 (кабинет ишлайверади).
      final ordersF = _svc.myOrders().then<int>((r) => r.pending, onError: (Object e) {
        debugPrint('[SmPartner] orders: $e');
        return 0;
      });
      final offers = await offersF;
      final farm = await farmF;
      final pendingOrders = await ordersF;
      if (!mounted) return;
      setState(() {
        _tx = tx;
        _reg = reg;
        _offers = offers;
        _farm = farm;
        _pendingOrders = pendingOrders;
      });
    } catch (e) {
      if (mounted) setState(() => _error = _err(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _err(Object e) {
    final lang = context.contentLang;
    if (e is FirebaseFunctionsException && e.details is Map) {
      final d = e.details as Map;
      final m = d['messages'];
      if (m is Map && m[lang] != null) return '${m[lang]}';
      if ('${d['code']}' == 'PARTNER_NOT_APPROVED') return context.tr('smp_not_approved');
    }
    return context.tr('smp_err_generic');
  }

  Future<void> _run(Future<void> Function() job) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await job();
    } catch (e) {
      if (mounted) setState(() => _error = _err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Ҳамкор маълумотини таҳрирлаш (мақом, манзил, йўналишлар) — ўша рўйхатдан ўтиш саҳифаси.
  Future<void> _editProfile() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => SmPartnerRegisterScreen(service: _svc, loadTaxonomy: widget.loadTaxonomy, openCabinet: false)),
    );
    if (saved == true) await _load();
  }

  /// Оммавий оферта (эга 2026-11-29): ўқиш → маълумот → тасдиқ (имзо).
  Future<void> _openFarmOffer() async {
    final info = _farm;
    if (info == null) return;
    final no = await showDialog<String>(context: context, builder: (_) => SmFarmerOfferDialog(service: _svc, info: info));
    if (no == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('smp_farm_done').replaceAll('{no}', no))));
    await _load();
  }

  /// Бошқа сотувчилар ёзган навлар (эга 2026-12-02) — каталогдан, бир марта; хато бўлса — бўш (форма ишлайверади).
  List<(String, SmVarietyRef)>? _catalogVarieties;

  Future<List<(String, SmVarietyRef)>> _loadCatalogVarieties() async {
    final cached = _catalogVarieties;
    if (cached != null) return cached;
    try {
      // Умумий каталог кеши (эга 2026-12-04 «тезроқ очилсин»): супермаркетда юкланган бўлса — 2000 таклиф қайта ўқилмайди.
      final offers = await (widget.loadCatalog ??
          (SmTaxonomy tx) async => (await SmCatalogCache.get(FirebaseSupermarketApi.shared)).data.offers)(_tx);
      return _catalogVarieties = smUsedVarieties(offers).toList();
    } catch (e) {
      debugPrint('[SmPartner] catalog varieties: $e');
      return const [];
    }
  }

  /// Деҳқон гуруҳлари (сервер `getSupermarketAccess.farmerDirect`, кешдан); хато — бўш (деҳқон майдонлари кўринмайди).
  Future<Set<String>> _loadFarmerGroups() async {
    final hook = widget.loadFarmerGroups;
    if (hook != null) return hook();
    try {
      return (await SupermarketAccessCache.get(FirebaseSupermarketApi())).farmerDirect.groupIds;
    } catch (e) {
      debugPrint('[SmPartner] farmer groups: $e');
      return const {};
    }
  }

  Future<void> _edit([SmPartnerOffer? o, SmOfferPrefill? prefill]) async {
    final farmerF = _loadFarmerGroups();
    final catalog = await _loadCatalogVarieties();
    final farmerGroups = await farmerF;
    if (!mounted) return;
    final p = _reg?.partner;
    final dirs = p != null && p['directions'] is List ? [for (final x in p['directions'] as List) '$x'] : null;
    final used = [
      ...catalog,
      for (final x in _offers)
        if (x.varietyNames.isNotEmpty) (x.groupId, (id: x.varietyId, names: x.varietyNames)),
    ];
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => SmPartnerOfferDialog(
          service: _svc,
          taxonomy: _tx,
          initial: o,
          addPhotos: widget.addPhotos,
          usedVarieties: used,
          directions: dirs,
          farmerGroupIds: farmerGroups,
          prefill: prefill),
    );
    if (saved == true) await _load();
  }

  Future<void> _template() => _run(() async {
        final t = await _svc.importTemplate();
        await Share.shareXFiles([
          XFile.fromData(t.bytes, name: t.fileName, mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'),
        ], fileNameOverrides: [t.fileName]);
      });

  Future<void> _pickAndPreview() async {
    final f = await (widget.pickFile ?? _systemPick)();
    if (f == null || !mounted) return;
    // Катта файл юборилмайди (callable 10 МБ чегарасидан ошса умумий хато чиқарди) — эга 2026-11-28: 7 МБ.
    if (f.bytes.length > kSmImportMaxBytes) {
      setState(() => _error = context.tr('wsimp_err_file_too_large'));
      return;
    }
    final rid = 'smp${DateTime.now().microsecondsSinceEpoch}${Random().nextInt(1 << 20)}';
    await _run(() async {
      final p = await _svc.importPreview(fileName: f.name, bytes: f.bytes, clientRequestId: rid);
      if (mounted) {
        setState(() {
          _preview = p;
          _result = null;
        });
      }
    });
  }

  Future<void> _confirm() => _run(() async {
        final r = await _svc.importConfirm(_preview!.batchId);
        if (!mounted) return;
        setState(() {
          _result = r;
          if (!r.isPartial) _preview = null;
        });
        await _load();
      });

  Future<void> _openBulkImages() async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => widget.bulkImagesScreen?.call() ?? const BulkImagesScreen(scope: BulkImagesScope.smPartner)),
    );
    if (changed == true) await _load();
  }

  static Future<({String name, Uint8List bytes})?> _systemPick() async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['xlsx'], withData: true);
    final f = picked?.files.single;
    final bytes = f?.bytes;
    if (f == null || bytes == null) return null;
    return (name: f.name, bytes: bytes);
  }

  String _modLabel(String m) => context.tr(switch (m) {
        'approved' => 'smp_mod_approved',
        'rejected' => 'smp_mod_rejected',
        _ => 'smp_mod_pending',
      });

  @override
  Widget build(BuildContext context) {
    final lang = context.contentLang;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('smp_title'))),
      floatingActionButton: _reg != null && !_reg!.isActive
          ? null
          : FloatingActionButton.extended(
        key: const ValueKey('smp_add'),
        onPressed: _busy || _loading ? null : () => _edit(),
        icon: const Icon(Icons.add),
        label: Text(context.tr('smp_add')),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _reg != null && !_reg!.isActive
              ? (_ordersTotal > 0
                  ? ListView(padding: const EdgeInsets.all(12), children: [_ordersRow(context), _JoinCard(info: _reg!, onDone: _load)])
                  : _JoinCard(info: _reg!, onDone: _load))
              : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                children: [
                  // Эга 2026-12-03: кириш матни олиб ташланди (тўлов «кейинроқ» деган эски ва нотўғри гап эди).
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(_error!, key: const ValueKey('smp_error'), style: const TextStyle(color: Colors.red)),
                    ),
                  if (_reg != null) _PartnerHeader(info: _reg!, taxonomy: _tx, onEdit: _editProfile),
                  // Буюртмалар (эга 2026-12-03, 2-босқич): тайёрлаш ва «Тайёр» — ҳаммаси тайёр бўлса курьерга авто чиқади.
                  if (_reg != null) _ordersRow(context),
                  if (_farm != null)
                    SmFarmerContractCard(
                      info: _farm!,
                      onOpen: _openFarmOffer,
                    ),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(context.tr('smp_import_title'), style: const TextStyle(fontWeight: FontWeight.w700)),
                        Wrap(spacing: 8, children: [
                          TextButton.icon(
                            key: const ValueKey('smp_template'),
                            onPressed: _busy ? null : _template,
                            icon: const Icon(Icons.download),
                            label: Text(context.tr('smp_import_template')),
                          ),
                          TextButton.icon(
                            key: const ValueKey('smp_pick'),
                            onPressed: _busy ? null : _pickAndPreview,
                            icon: const Icon(Icons.upload_file),
                            label: Text(context.tr('smp_import_pick')),
                          ),
                          // «Расмларни оммавий юклаш» (эга 2026-11-29): ўз таклифларига, SKU файл номи бўйича.
                          TextButton.icon(
                            key: const ValueKey('smp_bulk_images'),
                            onPressed: _busy ? null : _openBulkImages,
                            icon: const Icon(Icons.photo_library_outlined),
                            label: Text(context.tr('bimg_entry')),
                          ),
                        ]),
                        if (_preview != null) ...[
                          Text(
                            context
                                .tr('smp_import_preview')
                                .replaceAll('{create}', '${_preview!.create}')
                                .replaceAll('{update}', '${_preview!.update}')
                                .replaceAll('{errors}', '${_preview!.errors}'),
                            key: const ValueKey('smp_preview'),
                          ),
                          for (final r in _preview!.errorRows.take(20))
                            Text('#${r.row} ${r.key}: ${smImportErrorsText(r.errors, context.tr)}', style: const TextStyle(color: Colors.red, fontSize: 12)),
                          if (_preview!.canConfirm)
                            FilledButton(
                              key: const ValueKey('smp_confirm'),
                              onPressed: _busy ? null : _confirm,
                              child: Text(context.tr('smp_import_confirm')),
                            ),
                        ],
                        if (_result != null)
                          Text(
                            context
                                .tr('smp_import_done')
                                .replaceAll('{created}', '${_result!.created}')
                                .replaceAll('{updated}', '${_result!.updated}')
                                .replaceAll('{errors}', '${_result!.failed}'),
                            key: const ValueKey('smp_result'),
                          ),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_offers.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(context.tr('smp_empty'), key: const ValueKey('smp_empty'), textAlign: TextAlign.center),
                    ),
                  for (final o in _offers)
                    Card(
                      key: ValueKey('smp_offer_${o.sku}'),
                      child: ListTile(
                        title: Text(o.name),
                        subtitle: Text([
                          '${_tx.group(o.groupId)?.name(lang) ?? o.groupId} · ${formatMoney(o.price)} · ${o.stock ?? 0}',
                          [_modLabel(o.moderation), if (o.partnerStatus == 'hidden') context.tr('smp_status_hidden')].join(' · '),
                          if (o.moderation == 'rejected' && o.moderationReason.isNotEmpty) o.moderationReason,
                          // Эга 2026-12-03: тугаган маҳсулотни кутаётган харидорлар — миқдорни киритса, уларга хабар боради.
                          if (o.waitCount > 0) context.tr('smp_wait_count').replaceAll('{n}', '${o.waitCount}'),
                        ].join('\n')),
                        isThreeLine: true,
                        // Эга 2026-12-03 «ўчириш қўш»: таҳрирлаш + ўчириш.
                        trailing: PopupMenuButton<String>(
                          key: ValueKey('smp_offer_menu_${o.sku}'),
                          enabled: !_busy,
                          onSelected: (v) => switch (v) {
                            'delete' => _delete(o),
                            'hide' => _setHidden(o, true),
                            'show' => _setHidden(o, false),
                            _ => _edit(o),
                          },
                          itemBuilder: (ctx) => [
                            PopupMenuItem(value: 'edit', child: Text(ctx.tr('smp_edit'))),
                            // Эга 2026-12-03: «Ҳолат» майдони ўрнига — яшириш/қайтариш шу менюда.
                            PopupMenuItem(
                              key: ValueKey('smp_offer_hide_${o.sku}'),
                              value: o.partnerStatus == 'hidden' ? 'show' : 'hide',
                              child: Text(ctx.tr(o.partnerStatus == 'hidden' ? 'smp_show' : 'smp_hide')),
                            ),
                            PopupMenuItem(
                              key: ValueKey('smp_offer_delete_${o.sku}'),
                              value: 'delete',
                              child: Text(ctx.tr('smp_delete'), style: const TextStyle(color: Colors.red)),
                            ),
                          ],
                        ),
                        onTap: _busy ? null : () => _edit(o),
                      ),
                    ),
                  // Ҳамкорликни тугатиш (эга 2026-12-03, оферта 9-банд): бажарилмаган буюртма бўлса — сервер рад этади.
                  if (_reg != null) ...[
                    const SizedBox(height: 24),
                    Center(
                      child: TextButton.icon(
                        key: const ValueKey('smp_leave'),
                        onPressed: _busy ? null : _leave,
                        icon: const Icon(Icons.logout, color: Colors.red),
                        label: Text(context.tr('smpr_leave'), style: const TextStyle(color: Colors.red)),
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
  }

  // Эга 2026-12-03 аудит «тузат»: фаол бўлмаган ҳамкор кабинетида ҳам шу қатор.
  Widget _ordersRow(BuildContext context) => Card(
                      child: ListTile(
                        key: const ValueKey('smp_orders_row'),
                        dense: true,
                        leading: const Icon(Icons.receipt_long_outlined),
                        title: Text(context.tr('smpo_title'), style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(context.tr(_pendingOrders > 0 ? 'smpo_row_pending' : 'smpo_row_none')
                            .replaceAll('{n}', '$_pendingOrders')),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          if (_pendingOrders > 0)
                            Container(
                              key: const ValueKey('smp_orders_badge'),
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(color: Colors.orange.shade700, borderRadius: BorderRadius.circular(10)),
                              child: Text('$_pendingOrders', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                            ),
                          const Icon(Icons.chevron_right),
                        ]),
                        onTap: () async {
                          await Navigator.push(context, MaterialPageRoute(builder: (_) => SmPartnerOrdersScreen(service: _svc)));
                          if (mounted) await _load();
                        },
                      ),
                    );

  Future<bool> _confirm2(String titleKey, String bodyKey, String okKey) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(ctx.tr(titleKey)),
          content: Text(ctx.tr(bodyKey)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
            FilledButton(
              key: const ValueKey('smp_confirm_yes'),
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ctx.tr(okKey)),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _delete(SmPartnerOffer o) async {
    if (!await _confirm2('smp_delete_title', 'smp_delete_body', 'smp_delete')) return;
    await _run(() async {
      await _svc.deleteOffer(o.sku);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('smp_deleted'))));
      await _load();
    });
  }

  /// Сотувдан яшириш / қайтариш (эга 2026-12-03): таклиф ўзгармайди, фақат ҳолат; қайтарилганда — миқдорга қараб.
  Future<void> _setHidden(SmPartnerOffer o, bool hidden) => _run(() async {
        await _svc.upsert(o.sku, smPartnerOfferWithStatus(o, hidden ? 'hidden' : ((o.stock ?? 0) > 0 ? 'active' : 'out_of_stock')),
            stockSeen: o.stock);
        await _load();
      });

  Future<void> _leave() async {
    if (!await _confirm2('smpr_leave_title', 'smpr_leave_body', 'smpr_leave')) return;
    await _run(() async {
      await _svc.leave();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('smpr_left_done'))));
      await _load();
    });
  }
}

/// Таклиф шакли (яратиш/таҳрирлаш). Эга 2026-12-03 («сотувчини кўп толиқтирма»): категория → гуруҳ → нав → сурат →
/// нарх (1 бирлик / 1 қадоқ) → миқдор → гуруҳ маълумотлари; сифат, тавсиф, деҳқон майдонлари — «Қўшимча (ихтиёрий)».
/// Артикул, бирлик, ҳолат — тизим ўзи (ҳолат: миқдор 0 → «Тугади», яшириш — рўйхат менюсида).
class SmPartnerOfferDialog extends StatefulWidget {
  const SmPartnerOfferDialog(
      {super.key,
      required this.service,
      required this.taxonomy,
      this.initial,
      this.addPhotos,
      this.usedVarieties = const [],
      this.directions,
      this.farmerGroupIds = const {},
      this.prefill});

  /// Бозор/Улгуржи маҳсулотидан кўчириш (эга 2026-12-03): ном («Бошқа нав»), расм, нарх, тавсиф тўлдирилади.
  final SmOfferPrefill? prefill;

  /// Сотувчилар аллақачон ёзган навлар (гуруҳ id, нав) — тайёр тугмалар учун ([smVarietySuggestions]).
  final List<(String, SmVarietyRef)> usedVarieties;

  /// Ҳамкор танлаган йўналишлар (эга 2026-12-03): фақат шуларнинг категориялари; `null` — чекланмайди.
  final List<String>? directions;

  /// Деҳқон гуруҳлари (сервер `farmerDirect.groupIds`): ҳосил йили, қадоқлар, энг кам буюртма фақат шуларда.
  final Set<String> farmerGroupIds;

  /// Тест учун (сукут — галерея → Storage).
  final Future<List<String>> Function()? addPhotos;
  final SmPartnerService service;
  final SmTaxonomy taxonomy;
  final SmPartnerOffer? initial;

  @override
  State<SmPartnerOfferDialog> createState() => _SmPartnerOfferDialogState();
}

class _SmPartnerOfferDialogState extends State<SmPartnerOfferDialog> {
  late final SmPartnerOffer? _o = widget.initial;
  // Эга 2026-12-03 («сотувчи кодни қаердан олади?»): қўлда қўшишда артикулни ТИЗИМ ўзи яратади (майдон кўрсатилмайди);
  // ўз коди фақат Excel импортида (сотувчининг ҳисоб тизими билан мослаштириш). Таҳрирда — мавжуд код.
  late final _sku = TextEditingController(text: _o?.sku ?? smNewPartnerSku());
  late String _group = _o?.groupId ?? '';
  // Эга 2026-12-01: аввал категория, кейин гуруҳ (173 гуруҳни битта рўйхатда эмас). Гуруҳ танланса — категория ўзи.
  late String _cat = widget.taxonomy.group(_group)?.categoryId ?? '';
  // Нав (эга 2026-12-02): битта «Нави» — тайёр нав тугмаси ёки «Бошқа нав» (эркин ном → id, иккинчи ёзув автомат).
  late String _varId = _o?.varietyId ?? '';
  late Map<String, String> _varNames = {...?_o?.varietyNames};
  late final _varOther = TextEditingController(text: widget.prefill?.name ?? '');
  late bool _varOtherMode = (widget.prefill?.name ?? '').trim().isNotEmpty;

  // Сифат — битта майдон (эга 2026-12-03): қолган ёзувларни тизим ўзи ясайди ([smVarietyFromText]).
  final _quality = TextEditingController();
  String _qualityInitial = '';
  bool _didInit = false;

  // «Нарх нимага?» (эга 2026-12-03): 1 бирлик (гуруҳники) ёки 1 қадоқ.
  // Эски «қадоқ» (миқдорсиз) ҳам қадоқ бўлиб қолади — нарх маъноси жимгина «1 кг»га ўзгармасин (миқдорни сўрайди).
  late bool _byPack = _o?.unit == 'pack';
  late String _packKind = _o?.packKind ?? '';
  late final _packQty = TextEditingController(text: _o?.packQty == null ? '' : smFormatNum(_o!.packQty!));
  // Эски шаклда танланган бошқа бирлик (масалан «г») — сақланади (нарх маъноси ўзгармасин).
  late String _legacyUnit = () {
    final u = smKnownUnit(_o?.unit);
    final gu = widget.taxonomy.group(_group)?.unit ?? '';
    return u == gu || (u == 'pack' && kSmPackUnits.contains(gu)) ? '' : u;
  }();
  late final bool _hidden = _o?.partnerStatus == 'hidden';

  late final _price = TextEditingController(
      text: _o != null ? '${_o.price}' : ((widget.prefill?.price ?? 0) > 0 ? '${widget.prefill!.price}' : ''));
  late final _stock = TextEditingController(text: _o?.stock == null ? '' : smFormatNum(_o!.stock!));
  late final _desc = TextEditingController(text: _o?.description ?? widget.prefill?.description ?? '');
  late final _harvest = TextEditingController(text: _o?.harvestYear == null ? '' : '${_o!.harvestYear}');
  late final _packs = TextEditingController(text: (_o?.packs ?? const []).map((v) => smFormatNum(v)).join(', '));
  late final _minQty = TextEditingController(text: _o?.minQty == null ? '' : smFormatNum(_o!.minQty!));
  late final Map<String, String> _attrs = {...?_o?.attrs};
  final Map<String, TextEditingController> _attrCtl = {};
  late final List<String> _images = [...?(_o?.imageUrls ?? widget.prefill?.imageUrls)];
  late bool _moreOpen = _o != null && (_o.qualityNames.isNotEmpty || _o.description.isNotEmpty || _hasFarmerData);
  bool _uploading = false;
  String? _error;
  bool _busy = false;

  // Хато майдон ёнида (эга 2026-12-03): майдон → lang калити; биринчисига айлантирилади.
  Map<String, String> _fieldErr = const {};
  final Map<String, GlobalKey> _keys = {};
  GlobalKey _k(String field) => _keys.putIfAbsent(field, GlobalKey.new);
  static const _order = [
    'group', 'variety', 'photos', 'pack_kind', 'pack_qty', 'price', 'stock', 'attrs', 'quality', 'description', 'harvest', 'packs', 'min_qty',
  ];
  static const _moreFields = {'quality', 'description', 'harvest', 'packs', 'min_qty'};
  static const _problemField = {
    'smp_err_group': 'group',
    'smp_err_variety_id': 'variety',
    'smp_err_variety_name': 'variety',
    'smp_err_variety_pick': 'variety',
    'smp_err_variety_pick_type': 'variety',
    'smp_err_photo_required': 'photos',
    'smp_err_pack_qty': 'pack_qty',
    'smp_err_pack_kind': 'pack_kind',
    'smp_err_price': 'price',
    'smp_err_stock': 'stock',
    'smp_err_attr_required': 'attrs',
    'smp_err_quality': 'quality',
    'smp_err_description': 'description',
    'smp_err_harvest_year': 'harvest',
    'smp_err_packs': 'packs',
    'smp_err_min_qty': 'min_qty',
  };

  String? _errText(String field) => _fieldErr[field] == null ? null : context.tr(_fieldErr[field]!);

  void _clearErr(String field) {
    if (_fieldErr.containsKey(field)) setState(() => _fieldErr = {..._fieldErr}..remove(field));
  }

  bool get _hasFarmerData => _o != null && (_o.harvestYear != null || _o.packs.isNotEmpty || _o.minQty != null);
  bool get _showFarmer => widget.farmerGroupIds.contains(_group) || _hasFarmerData;
  String get _groupUnit => widget.taxonomy.group(_group)?.unit ?? '';
  bool get _packAllowed => kSmPackUnits.contains(_groupUnit) && _legacyUnit.isEmpty;
  bool get _packMode => _byPack && _packAllowed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didInit) return;
    _didInit = true;
    final q = _o?.qualityNames ?? const <String, String>{};
    _qualityInitial = q[context.contentLang] ?? q['uz_Cyrl'] ?? (q.isEmpty ? '' : q.values.first);
    _quality.text = _qualityInitial;
  }

  @override
  void dispose() {
    for (final c in [_sku, _varOther, _quality, _packQty, _price, _stock, _desc, _harvest, _packs, _minQty, ..._attrCtl.values]) {
      c.dispose();
    }
    super.dispose();
  }

  List<SmVarietyRef> get _varSuggestions {
    final list = smVarietySuggestions(widget.taxonomy.group(_group), widget.usedVarieties);
    // Таҳрирланаётган таклифнинг нави рўйхатда бўлмаса ҳам тугма бўлиб турсин.
    if (_varId.isNotEmpty && _varNames.isNotEmpty && !list.any((v) => v.id == _varId)) {
      return [...list, (id: _varId, names: _varNames)];
    }
    return list;
  }

  void _pickVariety(SmVarietyRef v) => setState(() {
        _varOtherMode = false;
        _varId = v.id;
        _varNames = {...v.names};
        _fieldErr = {..._fieldErr}..remove('variety');
      });

  void _onVarOther(String text) => setState(() {
        final v = smMatchVariety(text, _varSuggestions) ?? smVarietyFromText(text);
        _varId = v?.id ?? '';
        _varNames = v == null ? {} : {...v.names};
        _fieldErr = {..._fieldErr}..remove('variety');
      });

  /// Озиқ-овқатда «нав», бошқа йўналишларда «тур» (эга 2026-12-02): калит охирига `_type`.
  String _vk(String key) => widget.taxonomy.isFoodGroup(_group) ? key : '${key}_type';

  Widget _errLine(String field) {
    final t = _errText(field);
    if (t == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(t, key: ValueKey('smp_err_at_$field'), style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
    );
  }

  Widget _varietyPicker(BuildContext context, String lang) {
    final list = _varSuggestions;
    final matched = _varOtherMode ? smMatchVariety(_varOther.text, list) : null;
    return Padding(
      key: _k('variety'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(context.tr(_vk('smp_variety_title')), style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final v in list)
            ChoiceChip(
              key: ValueKey('smp_variety_${v.id}'),
              label: Text(localizedName(v.names, lang, fallback: v.id)),
              selected: !_varOtherMode && v.id == _varId,
              onSelected: (_) => _pickVariety(v),
            ),
          ChoiceChip(
            key: const ValueKey('smp_variety_other'),
            label: Text(context.tr(_vk('smp_variety_other'))),
            selected: _varOtherMode,
            onSelected: (_) => setState(() {
              _varOtherMode = true;
              _varOther.clear();
              _varId = '';
              _varNames = {};
            }),
          ),
        ]),
        if (_varOtherMode) ...[
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('smp_f_variety_other'),
            controller: _varOther,
            autofocus: true,
            onChanged: _onVarOther,
            decoration: InputDecoration(
              labelText: context.tr(_vk('smp_variety_title')),
              hintText: context.tr(_vk('smp_variety_other_hint')),
              border: const OutlineInputBorder(),
              isDense: true,
              helperText: matched != null
                  ? context.tr('smp_variety_match').replaceAll('{name}', localizedName(matched.names, lang, fallback: matched.id))
                  : null,
            ),
          ),
        ],
        _errLine('variety'),
      ]),
    );
  }

  TextEditingController _attrController(String key) =>
      _attrCtl.putIfAbsent(key, () => TextEditingController(text: _attrs[key] ?? ''));

  List<Widget> _attrFields(BuildContext context, String lang) {
    final defs = widget.taxonomy.group(_group)?.attrs ?? const <SmGroupAttr>[];
    if (defs.isEmpty) return const [];
    return [
      Padding(
        key: _k('attrs'),
        padding: const EdgeInsets.only(top: 4, bottom: 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(context.tr('smp_attrs_title'), style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      ),
      for (final a in defs)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _attrField(context, a, lang),
        ),
    ];
  }

  Widget _attrField(BuildContext context, SmGroupAttr a, String lang) {
    final label = '${a.name(lang)}${a.unit.isNotEmpty ? ' (${a.unit})' : ''}${a.required ? ' *' : ''}';
    final missing = _fieldErr.containsKey('attrs') && a.required && (_attrs[a.key] ?? '').trim().isEmpty;
    final deco = InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
      isDense: true,
      errorText: missing ? context.tr('smp_err_attr_required') : null,
    );
    void changed(String v) {
      _attrs[a.key] = v;
      if (missing && v.trim().isNotEmpty) setState(() {});
    }

    switch (a.type) {
      case 'select':
        return DropdownButtonFormField<String>(
          key: ValueKey('smp_attr_${a.key}'),
          initialValue: a.options.any((o) => o.id == _attrs[a.key]) ? _attrs[a.key] : null,
          isExpanded: true,
          decoration: deco,
          items: [for (final o in a.options) DropdownMenuItem(value: o.id, child: Text(localizedName(o.names, lang, fallback: o.id)))],
          onChanged: (v) => setState(() => _attrs[a.key] = v ?? ''),
        );
      case 'date':
        return TextField(
          key: ValueKey('smp_attr_${a.key}'),
          controller: _attrController(a.key),
          readOnly: true,
          decoration: deco.copyWith(hintText: context.tr('smp_date_pick'), suffixIcon: const Icon(Icons.event_outlined)),
          onTap: () async {
            final now = DateTime.now();
            final cur = DateTime.tryParse(_attrs[a.key] ?? '');
            final d = await showDatePicker(
                context: context, initialDate: cur ?? now, firstDate: DateTime(now.year - 3), lastDate: DateTime(now.year + 5));
            if (d == null || !mounted) return;
            final iso = '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
            setState(() {
              _attrs[a.key] = iso;
              _attrController(a.key).text = iso;
            });
          },
        );
      default:
        return TextField(
          key: ValueKey('smp_attr_${a.key}'),
          controller: _attrController(a.key),
          keyboardType: a.type == 'number' ? const TextInputType.numberWithOptions(decimal: true) : null,
          decoration: deco,
          onChanged: changed,
        );
    }
  }

  /// Сифат 3 ёзувда: ўзгармаган — аввалгиси (рус таржимаси бўлса сақланади); янги — кирилл/лотин автомат, рус = кирилл.
  Map<String, String> _qualityNames() {
    final t = _quality.text.trim();
    if (t.isEmpty) return const {};
    final initial = _o?.qualityNames ?? const <String, String>{};
    if (t == _qualityInitial && initial.length == 3) return initial;
    return smVarietyFromText(t)?.names ?? {for (final l in const ['uz_Cyrl', 'uz_Latn', 'ru']) l: t};
  }

  String _unitLabel(String u) => u.isEmpty ? '' : context.tr('sm_unit_$u');

  /// Қадоқ ёзуви (харидорга «5 кг»): ўзгармаган қадоқда — аввалгиси; бирлик нархида — эски ёзув (агар қадоқ бўлмаган бўлса).
  String _packLabel() {
    final o = _o;
    if (!_packMode) return o == null || o.unit == 'pack' ? '' : o.packLabel;
    final q = num.tryParse(_packQty.text.trim().replaceAll(',', '.'));
    if (q == null) return '';
    if (o != null && o.unit == 'pack' && o.packQty == q && o.packLabel.isNotEmpty) return o.packLabel;
    return '${smFormatNum(q)} ${_unitLabel(_groupUnit)}';
  }

  String _status() {
    if (_hidden) return 'hidden';
    final st = num.tryParse(_stock.text.trim().replaceAll(',', '.'));
    return st != null && st > 0 ? 'active' : 'out_of_stock';
  }

  ({Map<String, dynamic> offer, List<String> problems}) _form() => smPartnerOfferFromForm(
        sku: _sku.text,
        groupId: _group,
        varietyId: _varId,
        varietyNames: _varNames,
        qualityNames: _qualityNames(),
        packLabel: _packLabel(),
        price: _price.text,
        stock: _stock.text,
        status: _status(),
        unit: _packMode ? '' : _legacyUnit,
        description: _desc.text,
        imageUrls: _images,
        harvestYear: _showFarmer ? _harvest.text : '',
        packs: _showFarmer ? _packs.text : '',
        minQty: _minQty.text,
        attrs: _attrs,
        groupAttrs: widget.taxonomy.group(_group)?.attrs ?? const [],
        packQty: _packMode ? _packQty.text : '',
        packUnit: _packMode ? _groupUnit : '',
        packKind: _packMode ? _packKind : '',
      );

  void _showProblems(List<String> problems) {
    final errs = <String, String>{};
    final general = <String>[];
    for (final p in problems) {
      final f = _problemField[p];
      if (f == null) {
        general.add(context.tr(p));
      } else {
        errs.putIfAbsent(f, () => p);
      }
    }
    setState(() {
      _fieldErr = errs;
      _error = general.isEmpty ? null : general.join('\n');
      if (errs.keys.any(_moreFields.contains)) _moreOpen = true;
    });
    final first = _order.firstWhere(errs.containsKey, orElse: () => '');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _keys[first]?.currentContext;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 250), alignment: 0.1);
      }
    });
  }

  Future<void> _save() async {
    final r = _form();
    final problems = [
      if (_group.isNotEmpty && _varId.isEmpty) _vk('smp_err_variety_pick'),
      ...r.problems.where((p) => !(_group.isNotEmpty && _varId.isEmpty && p.startsWith('smp_err_variety'))),
    ];
    if (problems.isNotEmpty) return _showProblems(problems);
    setState(() {
      _busy = true;
      _fieldErr = const {};
      _error = null;
    });
    try {
      // Эга 2026-12-03 аудит: янги маҳсулот мавжуд артикулни устидан ёзмайди; таҳрирда кўрилган миқдор (ўзгармаса —
      // орада сотилгани сақланади).
      await widget.service.upsert(_sku.text.trim(), r.offer,
          createOnly: widget.initial == null, stockSeen: widget.initial?.stock);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      final lang = context.contentLang;
      var msg = context.tr('smp_err_generic');
      if (e is FirebaseFunctionsException && e.details is Map && (e.details as Map)['messages'] is Map) {
        msg = '${((e.details as Map)['messages'] as Map)[lang] ?? msg}';
      }
      if (mounted) setState(() => _error = msg);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// «Харидорга қандай кўринади» (эга 2026-12-03 «майли кўрсин»): каталогдаги карточканинг ўзи.
  Future<void> _preview() async {
    final group = widget.taxonomy.group(_group);
    final lang = context.contentLang;
    final offer = SmOffer.fromMap('preview', {..._form().offer, 'smStatus': 'active'}, group: group);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('smp_preview_dialog'),
        contentPadding: const EdgeInsets.all(16),
        content: SizedBox(
          // Каталог тўрининг битта катаги ўлчамида.
          width: 190,
          height: 380,
          child: SmShowcaseOfferCard(
            offer: offer,
            groupName: group?.name(lang) ?? '',
            lang: lang,
            now: DateTime.now(),
            onOpen: () {},
            onQuickAdd: (_) {},
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('ok')))],
      ),
    );
  }

  Widget _tf(String field, String label, TextEditingController c,
          {TextInputType? kb, int maxLines = 1, String? hint, int? maxLength}) =>
      Padding(
        key: _k(field),
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          key: ValueKey('smp_f_$field'),
          controller: c,
          keyboardType: kb,
          maxLines: maxLines,
          maxLength: maxLength,
          onChanged: (_) => _clearErr(field),
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            border: const OutlineInputBorder(),
            isDense: true,
            counterText: '',
            errorText: _errText(field),
          ),
        ),
      );

  /// Ҳақиқий суратлар (≤5) — мавжуд `wholesale_products/{sellerId}/` Storage йўли (ҳамкор = Улгуржи сотувчиси).
  Future<void> _addPhotos() async {
    _clearErr('photos');
    final hook = widget.addPhotos;
    if (hook != null) {
      final urls = await hook();
      if (mounted) setState(() => _images.addAll(urls.take(5 - _images.length)));
      return;
    }
    final phone = (FirebaseAuth.instance.currentUser?.phoneNumber ?? '').replaceAll('+', '');
    if (phone.isEmpty) return;
    final picked = await ImagePicker().pickMultiImage(imageQuality: 85);
    if (picked.isEmpty || !mounted) return;
    setState(() => _uploading = true);
    try {
      final urls = await WholesaleStorageService().uploadImages(sellerId: phone, images: picked.take(5 - _images.length).toList());
      if (mounted) setState(() => _images.addAll(urls));
    } catch (_) {
      if (mounted) setState(() => _error = context.tr('smp_err_photo'));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Widget _photos(BuildContext context) => Padding(
        key: _k('photos'),
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (var i = 0; i < _images.length; i++)
                Stack(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.network(_images[i], width: 72, height: 72, fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const SizedBox(width: 72, height: 72)),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    child: InkWell(
                      onTap: () => setState(() => _images.removeAt(i)),
                      child: const CircleAvatar(radius: 11, child: Icon(Icons.close, size: 14)),
                    ),
                  ),
                ]),
              if (_images.length < 5)
                OutlinedButton.icon(
                  key: const ValueKey('smp_f_photos'),
                  onPressed: _uploading ? null : _addPhotos,
                  icon: _uploading
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.add_a_photo_outlined),
                  label: Text(context.tr('smp_f_photos')),
                ),
            ],
          ),
          _errLine('photos'),
        ]),
      );

  // Эга 2026-12-03 («қадоқни ҳаммаям тушунмайди»): битта қатор — 1 кг · 1 қоп · 1 пачка · 1 шиша · 1 қути · 1 банка.
  Widget _priceFor(BuildContext context) => Padding(
        key: _k('pack_kind'),
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(context.tr('smp_price_for'), style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            ChoiceChip(
              key: const ValueKey('smp_price_unit'),
              label: Text('1 ${_unitLabel(_groupUnit)}'),
              selected: !_byPack,
              onSelected: (_) => setState(() {
                _byPack = false;
                _fieldErr = {..._fieldErr}
                  ..remove('pack_qty')
                  ..remove('pack_kind');
              }),
            ),
            for (final k in kSmPackKinds)
              ChoiceChip(
                key: ValueKey('smp_price_$k'),
                label: Text('1 ${context.tr('sm_pack_kind_$k')}'),
                selected: _byPack && _packKind == k,
                onSelected: (_) => setState(() {
                  _byPack = true;
                  _packKind = k;
                  _fieldErr = {..._fieldErr}..remove('pack_kind');
                }),
              ),
          ]),
          _errLine('pack_kind'),
        ]),
      );

  String get _kindLabel => _packKind.isEmpty ? _unitLabel('pack') : context.tr('sm_pack_kind_$_packKind');

  @override
  Widget build(BuildContext context) {
    final lang = context.contentLang;
    final tx = widget.taxonomy;
    // Эга 2026-12-03: фақат ҳамкор танлаган йўналишлар категориялари (сервер ҳам DIRECTION_NOT_SELECTED билан рад этади).
    final cats = [
      for (final c in tx.categories)
        if (c.groups.isNotEmpty && (c.id == _cat || tx.partnerCategoryAllowed(c.id, widget.directions))) c,
    ];
    if (_cat.isEmpty && cats.length == 1) _cat = cats.first.id;
    final groups = [for (final c in cats) if (_cat.isEmpty || c.id == _cat) ...c.groups];
    final pack = _packMode;
    final qtyUnit = pack ? _kindLabel :_unitLabel(_legacyUnit.isNotEmpty ? _legacyUnit : _groupUnit);
    final more = [
      _tf('quality', context.tr('smp_f_quality_one'), _quality, maxLength: 30),
      _tf('description', context.tr('smp_f_description'), _desc, maxLines: 3, hint: context.tr('smp_f_description_hint')),
      // Энг кам буюртма — барча ҳамкорларга (эга 2026-12-03 «тузат»: заводлар учун ҳам); ҳосил йили, қадоқлар — деҳқонга.
      _tf('min_qty', context.tr('smp_f_min_qty'), _minQty, kb: const TextInputType.numberWithOptions(decimal: true)),
      if (_showFarmer) ...[
        _tf('harvest', context.tr('smp_f_harvest'), _harvest, kb: TextInputType.number),
        _tf('packs', context.tr('smp_f_packs'), _packs, hint: '1, 2, 3, 5, 10'),
      ],
    ];
    // Эга 2026-12-04: шакл телефонда бутун экранни эгаллайди (кичик ойна эмас); кенг экранда — 600 px устун.
    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            key: const ValueKey('smp_f_close'),
            icon: const Icon(Icons.close),
            tooltip: context.tr('smp_cancel'),
            onPressed: () => Navigator.of(context).pop(false),
          ),
          title: Text(context.tr(_o == null ? 'smp_add' : 'smp_edit')),
        ),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(_error!, key: const ValueKey('smp_f_error'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: DropdownButtonFormField<String>(
                key: const ValueKey('smp_f_category'),
                initialValue: cats.any((x) => x.id == _cat) ? _cat : null,
                isExpanded: true,
                decoration: InputDecoration(labelText: context.tr('smp_f_category'), border: const OutlineInputBorder(), isDense: true),
                items: [for (final x in cats) DropdownMenuItem(value: x.id, child: Text(x.name(lang)))],
                onChanged: (v) => setState(() {
                  _cat = v ?? '';
                  if (tx.group(_group)?.categoryId != _cat) _group = '';
                }),
              ),
            ),
            Padding(
              key: _k('group'),
              padding: const EdgeInsets.only(bottom: 8),
              child: DropdownButtonFormField<String>(
                // Категория ўзгарса — рўйхат янгидан қурилади (initialValue фақат биринчи марта ўқилади).
                key: ValueKey(_cat.isEmpty ? 'smp_f_group' : 'smp_f_group_$_cat'),
                initialValue: groups.any((g) => g.id == _group) ? _group : null,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: context.tr('smp_f_group'),
                  border: const OutlineInputBorder(),
                  isDense: true,
                  errorText: _errText('group'),
                ),
                items: [for (final g in groups) DropdownMenuItem(value: g.id, child: Text(g.name(lang)))],
                onChanged: (v) => setState(() {
                  _group = v ?? '';
                  _cat = tx.group(_group)?.categoryId ?? _cat;
                  _legacyUnit = '';
                  _fieldErr = {..._fieldErr}..remove('group');
                  // Бошқа гуруҳнинг нави қолиб кетмасин (эркин ёзилгани сақланади).
                  if (!_varOtherMode) {
                    _varId = '';
                    _varNames = {};
                  }
                }),
              ),
            ),
            if (_group.isNotEmpty) _varietyPicker(context, lang),
            _photos(context),
            if (_group.isNotEmpty && _packAllowed) _priceFor(context),
            if (pack)
              _tf('pack_qty', context.tr('smp_pack_qty').replaceAll('{kind}', _kindLabel).replaceAll('{unit}', _unitLabel(_groupUnit)), _packQty,
                  kb: const TextInputType.numberWithOptions(decimal: true)),
            _tf(
                'price',
                qtyUnit.isEmpty ? context.tr('smp_f_price') : context.tr('smp_f_price_per').replaceAll('{unit}', qtyUnit),
                _price,
                kb: TextInputType.number),
            // Эга 2026-12-03: миқдор 0 — «Тугади»; ҳар буюртмада тизим ўзи камайтиради.
            _tf('stock', qtyUnit.isEmpty ? context.tr('smp_f_stock') : context.tr('smp_f_stock_in').replaceAll('{unit}', qtyUnit),
                _stock,
                kb: const TextInputType.numberWithOptions(decimal: true), hint: context.tr('smp_f_stock_hint')),
            ..._attrFields(context, lang),
            InkWell(
              key: const ValueKey('smp_more'),
              onTap: () => setState(() => _moreOpen = !_moreOpen),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(children: [
                  Expanded(child: Text(context.tr('smp_more_optional'), style: const TextStyle(fontWeight: FontWeight.w600))),
                  Icon(_moreOpen ? Icons.expand_less : Icons.expand_more),
                ]),
              ),
            ),
            if (_moreOpen) ...more,
            if (_group.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('smp_preview_btn'),
                  onPressed: _preview,
                  icon: const Icon(Icons.visibility_outlined),
                  label: Text(context.tr('smp_preview')),
                ),
              ),
              ]),
            ),
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(children: [
              Expanded(
                child: OutlinedButton(onPressed: () => Navigator.of(context).pop(false), child: Text(context.tr('smp_cancel'))),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(key: const ValueKey('smp_f_save'), onPressed: _busy ? null : _save, child: Text(context.tr('smp_save'))),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Админ билан боғланиш — мавжуд ёрдам чати (`support_chats/{phone}`, push'даги каби [ChatScreen]).
Future<void> _openSupport(BuildContext context) async {
  final nav = Navigator.of(context);
  final prefs = await SharedPreferences.getInstance();
  final phone = phoneDigits(prefs.getString('user_phone') ?? '');
  if (phone.length < 9) return;
  await nav.push(MaterialPageRoute<void>(builder: (_) => ChatScreen(targetPhone: phone)));
}

/// Ҳамкор эмас / тўхтатилган / янги оферта (эга 2026-12-03): таклифлар ўрнига — рўйхатдан ўтишга чақирув.
class _JoinCard extends StatelessWidget {
  const _JoinCard({required this.info, required this.onDone});

  final SmPartnerRegInfo info;
  final Future<void> Function() onDone;

  @override
  Widget build(BuildContext context) {
    final suspended = info.state == 'suspended';
    final key = switch (info.state) {
      'suspended' => 'smpr_suspended',
      'offer_update' => 'smpr_offer_update',
      'left' => 'smpr_left_note',
      _ => 'smpr_join_body',
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(suspended ? Icons.block : Icons.handshake_outlined, size: 40, color: suspended ? Colors.red : Colors.orange),
          const SizedBox(height: 8),
          Text(context.tr('smpr_banner_title'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(context.tr(key), key: const ValueKey('smp_join_text'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 13.5, height: 1.3)),
          // Тўхтатиш сабаби (эга 2026-12-03 «сабабини кўрсатиш мумкинми» → ҳа) + админ билан боғланиш.
          if (suspended && info.statusReason.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(context.tr('smpr_suspended_reason').replaceAll('{reason}', info.statusReason),
                key: const ValueKey('smp_suspended_reason'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.red)),
          ],
          if (suspended) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('smp_contact_admin'),
              onPressed: () => _openSupport(context),
              icon: const Icon(Icons.support_agent),
              label: Text(context.tr('smpr_contact_admin')),
            ),
          ],
          if (!suspended) ...[
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('smp_join_btn'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 22)),
              onPressed: () async {
                final ok = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(builder: (_) => const SmPartnerRegisterScreen(openCabinet: false)),
                );
                if (ok == true) await onDone();
              },
              child: Text(context.tr(info.state == 'offer_update' ? 'smpr_offer_update_cta' : 'smpr_banner_cta')),
            ),
          ],
        ]),
      ),
    );
  }
}

/// Кабинет боши: ном, мақом, «Фаол», йўналишлар, воситачилик ҳақи (админ белгилаган), супермаркет ёпиқ бўлса — изоҳ.
class _PartnerHeader extends StatelessWidget {
  const _PartnerHeader({required this.info, required this.taxonomy, required this.onEdit});

  final SmPartnerRegInfo info;
  final SmTaxonomy taxonomy;
  final VoidCallback onEdit;

  String _pct(Object? bps) => bps is num ? '${smFormatNum(bps / 100)} %' : '';

  @override
  Widget build(BuildContext context) {
    final p = info.partner ?? const {};
    final lang = context.contentLang;
    final dirs = [for (final x in (p['directions'] is List ? p['directions'] as List : const [])) '$x'];
    final dirNames = [
      for (final d in taxonomy.departments)
        if (dirs.contains(d.id)) localizedName(d.names, lang, fallback: context.tr('sm_dept_${d.id}')),
    ];
    final r = info.rates ?? const {};
    // Эга 2026-12-03 аудит «тузат»: буюртмага муҳрланадиган ставка (ҳамкор > гуруҳ > категория > йўналиш > умумий).
    final ranges = smPartnerRateRanges(r, taxonomy, dirs);
    String pctRange((String, int, int) x) => x.$2 == x.$3 ? _pct(x.$2) : '${smFormatNum(x.$2 / 100)}–${_pct(x.$3)}';
    final sameAll = ranges.isNotEmpty && ranges.every((x) => x.$2 == ranges.first.$2 && x.$3 == ranges.first.$3);
    final rate = ranges.isEmpty
        ? ''
        : sameAll
            ? pctRange(ranges.first)
            : [
                for (final x in ranges)
                  '${localizedName(taxonomy.departments.firstWhere((d) => d.id == x.$1).names, lang, fallback: context.tr('sm_dept_${x.$1}'))} ${pctRange(x)}',
              ].join(', ');
    return Card(
      key: const ValueKey('smp_partner_header'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${p['companyName'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: Colors.green.shade50, borderRadius: BorderRadius.circular(10)),
              child: Text(context.tr('smpr_state_active'), style: TextStyle(color: Colors.green.shade800, fontSize: 11.5, fontWeight: FontWeight.w700)),
            ),
            // Таҳрир — ихчам белги (эга 2026-12-03 «ихчамлаштирилсин»).
            IconButton(
              key: const ValueKey('smp_edit_profile'),
              tooltip: context.tr('smpr_edit'),
              visualDensity: VisualDensity.compact,
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined, size: 18),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              [context.tr('smpr_legal_${p['legalStatus'] ?? ''}'), ...dirNames].join(' · '),
              style: TextStyle(color: Colors.grey.shade700, fontSize: 12.5),
            ),
          ),
          if (rate.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(context.tr('smpr_rate').replaceAll('{rate}', rate),
                  key: const ValueKey('smp_rate'), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
            ),
          // Эга 2026-12-03: СТИР ҳамкорликда мажбурий — аввал рўйхатдан ўтганларга эслатма (профилни таҳрирлаш — ўша форма).
          if ('${p['stir'] ?? ''}'.trim().isEmpty)
            Container(
              key: const ValueKey('smp_stir_missing'),
              margin: const EdgeInsets.only(top: 6, right: 8),
              padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
              decoration: BoxDecoration(color: Colors.orange.shade50, borderRadius: BorderRadius.circular(8)),
              child: Row(children: [
                Expanded(
                  child: Text(context.tr('smpr_stir_missing'),
                      style: TextStyle(color: Colors.orange.shade900, fontSize: 12.5, fontWeight: FontWeight.w600)),
                ),
                TextButton(
                  key: const ValueKey('smp_stir_add'),
                  onPressed: onEdit,
                  child: Text(context.tr('smpr_stir_add')),
                ),
              ]),
            ),
          if (info.supermarketOpen == false)
            Container(
              margin: const EdgeInsets.only(top: 6, right: 8),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(color: Colors.blueGrey.shade50, borderRadius: BorderRadius.circular(8)),
              child: Text(context.tr('smpr_region_closed'), style: TextStyle(color: Colors.blueGrey.shade700, fontSize: 12, height: 1.3)),
            ),
        ]),
      ),
    );
  }
}