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
import 'sm_partner_service.dart';

/// «Супермаркетга чиқариш» (эга 2026-11-28, а-вариант) — тасдиқланган Улгуржи сотувчиси ЎЗ таклифларини AVA
/// Супермаркетга қўяди: қўлда (гуруҳ/нав/сифат/қадоқ/нарх/қолдиқ/ҳолат) ёки Excel. Харидор «AVA Супермаркет»ни
/// кўради; модерациядан ўтгач сотувга чиқади. Тўлов кейинга қолдирилган (матнда айтилади).
class SmPartnerScreen extends StatefulWidget {
  const SmPartnerScreen(
      {super.key, this.service, this.loadTaxonomy, this.pickFile, this.bulkImagesScreen, this.addPhotos, this.loadCatalog});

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

  @override
  void initState() {
    super.initState();
    _load();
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
        if (mounted) {
          setState(() {
            _tx = tx;
            _reg = reg;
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
      final offers = await (widget.loadCatalog ?? (SmTaxonomy tx) => FirebaseSupermarketApi().loadOffers(tx))(_tx);
      return _catalogVarieties = smUsedVarieties(offers).toList();
    } catch (e) {
      debugPrint('[SmPartner] catalog varieties: $e');
      return const [];
    }
  }

  Future<void> _edit([SmPartnerOffer? o]) async {
    final catalog = await _loadCatalogVarieties();
    if (!mounted) return;
    final used = [
      ...catalog,
      for (final x in _offers)
        if (x.varietyNames.isNotEmpty) (x.groupId, (id: x.varietyId, names: x.varietyNames)),
    ];
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) =>
          SmPartnerOfferDialog(service: _svc, taxonomy: _tx, initial: o, addPhotos: widget.addPhotos, usedVarieties: used),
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
              ? _JoinCard(info: _reg!, onDone: _load)
              : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                children: [
                  Text(context.tr('smp_intro'), key: const ValueKey('smp_intro'), style: TextStyle(color: Colors.grey.shade700)),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(_error!, key: const ValueKey('smp_error'), style: const TextStyle(color: Colors.red)),
                    ),
                  const SizedBox(height: 8),
                  if (_reg != null) _PartnerHeader(info: _reg!, taxonomy: _tx, onEdit: _editProfile),
                  // Буюртмалар (эга 2026-12-03, 2-босқич): тайёрлаш ва «Тайёр» — ҳаммаси тайёр бўлса курьерга авто чиқади.
                  if (_reg != null)
                    Card(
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
                    ),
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
                          _modLabel(o.moderation),
                          if (o.moderation == 'rejected' && o.moderationReason.isNotEmpty) o.moderationReason,
                          // Эга 2026-12-03: тугаган маҳсулотни кутаётган харидорлар — миқдорни киритса, уларга хабар боради.
                          if (o.waitCount > 0) context.tr('smp_wait_count').replaceAll('{n}', '${o.waitCount}'),
                        ].join('\n')),
                        isThreeLine: true,
                        // Эга 2026-12-03 «ўчириш қўш»: таҳрирлаш + ўчириш.
                        trailing: PopupMenuButton<String>(
                          key: ValueKey('smp_offer_menu_${o.sku}'),
                          enabled: !_busy,
                          onSelected: (v) => v == 'delete' ? _delete(o) : _edit(o),
                          itemBuilder: (ctx) => [
                            PopupMenuItem(value: 'edit', child: Text(ctx.tr('smp_edit'))),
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

  Future<void> _leave() async {
    if (!await _confirm2('smpr_leave_title', 'smpr_leave_body', 'smpr_leave')) return;
    await _run(() async {
      await _svc.leave();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('smpr_left_done'))));
      await _load();
    });
  }
}

/// Таклиф шакли (яратиш/таҳрирлаш). SKU — ҳамкорнинг ўз коди (ўзгармайди).
class SmPartnerOfferDialog extends StatefulWidget {
  const SmPartnerOfferDialog(
      {super.key, required this.service, required this.taxonomy, this.initial, this.addPhotos, this.usedVarieties = const []});

  /// Сотувчилар аллақачон ёзган навлар (гуруҳ id, нав) — тайёр тугмалар учун ([smVarietySuggestions]).
  final List<(String, SmVarietyRef)> usedVarieties;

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
  final _varOther = TextEditingController();
  bool _varOtherMode = false;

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
      });

  void _onVarOther(String text) => setState(() {
        final v = smMatchVariety(text, _varSuggestions) ?? smVarietyFromText(text);
        _varId = v?.id ?? '';
        _varNames = v == null ? {} : {...v.names};
      });

  /// Озиқ-овқатда «нав», бошқа йўналишларда «тур» (эга 2026-12-02): калит охирига `_type`.
  String _vk(String key) => widget.taxonomy.isFoodGroup(_group) ? key : '${key}_type';

  Widget _varietyPicker(BuildContext context, String lang) {
    final list = _varSuggestions;
    final matched = _varOtherMode ? smMatchVariety(_varOther.text, list) : null;
    return Padding(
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
      ]),
    );
  }
  late final Map<String, TextEditingController> _q = {
    for (final l in const ['uz_Cyrl', 'uz_Latn', 'ru']) l: TextEditingController(text: _o?.qualityNames[l] ?? ''),
  };
  late final _pack = TextEditingController(text: _o?.packLabel ?? '');
  late final _price = TextEditingController(text: _o == null ? '' : '${_o.price}');
  late final _stock = TextEditingController(text: _o?.stock == null ? '' : '${_o!.stock}');
  late String _status = _o?.partnerStatus ?? 'active';
  // '' — гуруҳники (сервер). Номаълум сақланган қиймат ҳам '' кўринади.
  late String _unit = smKnownUnit(_o?.unit);
  // «Гуруч — деҳқондан» (эга 2026-11-29): ҳақиқий сурат + сифат тавсифи, ҳосил йили, қадоқлар, энг кам буюртма.
  late final _desc = TextEditingController(text: _o?.description ?? '');
  late final _harvest = TextEditingController(text: _o?.harvestYear == null ? '' : '${_o!.harvestYear}');
  late final _packs = TextEditingController(text: (_o?.packs ?? const []).map((v) => smFormatNum(v)).join(', '));
  late final _minQty = TextEditingController(text: _o?.minQty == null ? '' : smFormatNum(_o!.minQty!));
  // Гуруҳ хусусиятлари (эга 2026-12-01, 4-қадам): қийматлар матн сифатида; майдонлар танланган гуруҳ таърифидан.
  late final Map<String, String> _attrs = {...?_o?.attrs};
  final Map<String, TextEditingController> _attrCtl = {};
  TextEditingController _attrController(String key) =>
      _attrCtl.putIfAbsent(key, () => TextEditingController(text: _attrs[key] ?? ''));

  List<Widget> _attrFields(BuildContext context, String lang) {
    final defs = widget.taxonomy.group(_group)?.attrs ?? const <SmGroupAttr>[];
    if (defs.isEmpty) return const [];
    return [
      Padding(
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
    final deco = InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true);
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
          onChanged: (v) => _attrs[a.key] = v,
        );
    }
  }
  late final List<String> _images = [...?_o?.imageUrls];
  bool _uploading = false;
  List<String> _problems = const [];
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_sku, _varOther, _pack, _price, _stock, _desc, _harvest, _packs, _minQty, ..._q.values, ..._attrCtl.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_group.isNotEmpty && _varId.isEmpty) return setState(() => _problems = [_vk('smp_err_variety_pick')]);
    final r = smPartnerOfferFromForm(
      sku: _sku.text,
      groupId: _group,
      varietyId: _varId,
      varietyNames: _varNames,
      qualityNames: {for (final e in _q.entries) e.key: e.value.text},
      packLabel: _pack.text,
      price: _price.text,
      stock: _stock.text,
      status: _status,
      unit: _unit,
      description: _desc.text,
      imageUrls: _images,
      harvestYear: _harvest.text,
      packs: _packs.text,
      minQty: _minQty.text,
      attrs: _attrs,
      groupAttrs: widget.taxonomy.group(_group)?.attrs ?? const [],
    );
    if (r.problems.isNotEmpty) return setState(() => _problems = r.problems);
    setState(() {
      _busy = true;
      _problems = const [];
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

  Widget _tf(String key, String label, TextEditingController c,
          {TextInputType? kb, bool enabled = true, int maxLines = 1, String? hint}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          key: ValueKey('smp_f_$key'),
          controller: c,
          enabled: enabled,
          keyboardType: kb,
          maxLines: maxLines,
          decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder(), isDense: true),
        ),
      );

  /// Ҳақиқий суратлар (≤5) — мавжуд `wholesale_products/{sellerId}/` Storage йўли (ҳамкор = Улгуржи сотувчиси).
  Future<void> _addPhotos() async {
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
        padding: const EdgeInsets.only(bottom: 8),
        child: Wrap(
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
      );

  @override
  Widget build(BuildContext context) {
    final lang = context.contentLang;
    final groups = [for (final c in widget.taxonomy.categories) ...c.groups];
    return AlertDialog(
      title: Text(context.tr(_o == null ? 'smp_add' : 'smp_edit')),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: DropdownButtonFormField<String>(
                key: const ValueKey('smp_f_category'),
                initialValue: widget.taxonomy.categories.any((x) => x.id == _cat) ? _cat : null,
                isExpanded: true,
                decoration: InputDecoration(labelText: context.tr('smp_f_category'), border: const OutlineInputBorder(), isDense: true),
                items: [for (final x in widget.taxonomy.categories) DropdownMenuItem(value: x.id, child: Text(x.name(lang)))],
                onChanged: (v) => setState(() {
                  _cat = v ?? '';
                  if (widget.taxonomy.group(_group)?.categoryId != _cat) _group = '';
                }),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: DropdownButtonFormField<String>(
                // Категория ўзгарса — рўйхат янгидан қурилади (initialValue фақат биринчи марта ўқилади).
                key: ValueKey(_cat.isEmpty ? 'smp_f_group' : 'smp_f_group_$_cat'),
                initialValue: groups.any((g) => g.id == _group) ? _group : null,
                isExpanded: true,
                decoration: InputDecoration(labelText: context.tr('smp_f_group'), border: const OutlineInputBorder(), isDense: true),
                items: [
                  for (final g in groups)
                    if (_cat.isEmpty || g.categoryId == _cat) DropdownMenuItem(value: g.id, child: Text(g.name(lang))),
                ],
                onChanged: (v) => setState(() {
                  _group = v ?? '';
                  _cat = widget.taxonomy.group(_group)?.categoryId ?? _cat;
                  // Бошқа гуруҳнинг нави қолиб кетмасин (эркин ёзилгани сақланади).
                  if (!_varOtherMode) {
                    _varId = '';
                    _varNames = {};
                  }
                }),
              ),
            ),
            if (_group.isNotEmpty) _varietyPicker(context, lang),
            _tf('quality_uz_Cyrl', '${context.tr('smp_f_quality')} (кирилл)', _q['uz_Cyrl']!),
            _tf('quality_uz_Latn', '${context.tr('smp_f_quality')} (lotin)', _q['uz_Latn']!),
            _tf('quality_ru', '${context.tr('smp_f_quality')} (рус)', _q['ru']!),
            _tf('pack', context.tr('smp_f_pack'), _pack),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: DropdownButtonFormField<String>(
                key: const ValueKey('smp_f_unit'),
                initialValue: _unit,
                decoration: InputDecoration(labelText: context.tr('smp_f_unit'), border: const OutlineInputBorder(), isDense: true),
                items: [
                  DropdownMenuItem(value: '', child: Text(context.tr('smp_unit_group_default'))),
                  for (final u in kSmUnitIds) DropdownMenuItem(value: u, child: Text(context.tr('sm_unit_$u'))),
                ],
                onChanged: (v) => setState(() => _unit = v ?? ''),
              ),
            ),
            _tf('price', context.tr('smp_f_price'), _price, kb: TextInputType.number),
            // Эга 2026-12-03: сотиладиган миқдор — харидорга «Қолди: N», ҳар буюртмада тизим ўзи камайтиради.
            _tf('stock', context.tr('smp_f_stock'), _stock,
                kb: const TextInputType.numberWithOptions(decimal: true), hint: context.tr('smp_f_stock_hint')),
            _photos(context),
            ..._attrFields(context, lang),
            _tf('description', context.tr('smp_f_description'), _desc, maxLines: 3, hint: context.tr('smp_f_description_hint')),
            _tf('harvest', context.tr('smp_f_harvest'), _harvest, kb: TextInputType.number),
            _tf('packs', context.tr('smp_f_packs'), _packs, hint: '1, 2, 3, 5, 10'),
            _tf('min_qty', context.tr('smp_f_min_qty'), _minQty, kb: const TextInputType.numberWithOptions(decimal: true)),
            DropdownButtonFormField<String>(
              key: const ValueKey('smp_f_status'),
              initialValue: _status,
              decoration: InputDecoration(labelText: context.tr('smp_f_status'), border: const OutlineInputBorder(), isDense: true),
              items: [
                for (final s in const ['active', 'out_of_stock', 'hidden'])
                  DropdownMenuItem(value: s, child: Text(context.tr('smp_status_$s'))),
              ],
              onChanged: (v) => setState(() => _status = v ?? _status),
            ),
            for (final p in _problems) Text(context.tr(p), style: const TextStyle(color: Colors.red, fontSize: 12)),
            if (_error != null) Text(_error!, key: const ValueKey('smp_f_error'), style: const TextStyle(color: Colors.red)),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(context.tr('smp_cancel'))),
        FilledButton(key: const ValueKey('smp_f_save'), onPressed: _busy ? null : _save, child: Text(context.tr('smp_save'))),
      ],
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
    final rate = _pct(r['partnerBps']).isNotEmpty ? _pct(r['partnerBps']) : _pct(r['defaultBps']);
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