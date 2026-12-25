import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart' show FirebaseFunctionsException;
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/widgets/phone_verify_prompt.dart';
import '../../../repositories/service_config_repository.dart';
import '../../wholesale/widgets/ship_from_fields.dart';
import '../domain/sm_taxonomy.dart';
import 'sm_partner_registration.dart';
import 'sm_partner_service.dart';

/// Админ рухсат берган ҳамкорнинг ҚИСҚА созлаши (эга 2026-12-25, намуна 3-экран): тўлиқ рўйхатдан ўтиш шакли ЙЎҚ —
/// фақат курьер учун керакли жой (дўкон номи, туман, манзил, харитадаги нуқта) ва битта тасдиқ («Ҳамкорлик шартларини
/// қабул қиламан»). СТИР, ҳуқуқий мақом, эгасининг исми сўралмайди; йўналишларни админ бошқаради (бу ерда фақат
/// кўрсатилади). Созлашдан кейинги «маълумотни таҳрирлаш» ҳам шу экран. Ҳаммаси серверда текширилади
/// (`partnerCompleteGrantSetup`); бу ерда — фақат майдон ёнида хато кўрсатиш учун.

/// Майдон хатолари (соф; калит — майдон, қиймат — lang калити). Бўш — хато йўқ. Чегаралар сервердагидек:
/// ном 2–120, туман + манзил 5–300 + Ўзбекистон ичидаги координата ([ShipFromDraft.validate]).
Map<String, String> smGrantSetupProblems({
  required String companyName,
  required ShipFromDraft place,
  required bool accepted,
}) {
  final name = companyName.trim();
  final placeError = place.validate(requireCoords: true);
  return {
    if (name.length < 2 || name.length > 120) 'company': 'smpr_err_company',
    if (placeError != null) 'place': placeError,
    if (!accepted) 'offer': 'smpg_err_accept',
  };
}

/// Қисқа созлаш / маълумот экрани (тўлиқ саҳифа). [onDone] берилмаса — `true` билан ёпилади.
class SmGrantSetupScreen extends StatelessWidget {
  const SmGrantSetupScreen({
    super.key,
    required this.info,
    this.service,
    this.geoRepository,
    this.taxonomy,
    this.onDone,
    this.onMarketForm,
    this.locate,
  });

  final SmPartnerRegInfo info;
  final SmPartnerService? service;

  /// Тест учун (вилоят/туман рўйхати); сукут — Firestore `geo_*`.
  final ServiceConfigRepository? geoRepository;

  /// Йўналиш номлари учун (таҳрирда фақат кўрсатилади); `null` — тил файлидаги сукут номлар.
  final SmTaxonomy? taxonomy;

  /// Сақлангандан кейин (келган жойига давом: тез қўшиш шакли / кабинет).
  final Future<void> Function()? onDone;

  /// Бозор «+»идан келганда: созламасдан бозорнинг ўз шаклида эълон бериш йўли (бозор тўсилмасин).
  final VoidCallback? onMarketForm;

  /// Тест учун (GPS ўрнига).
  final Future<({double lat, double lng})?> Function()? locate;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: context.ava.bg,
        appBar: AppBar(title: Text(context.tr(info.needsSetup ? 'smpg_appbar' : 'smpr_title_edit'))),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              SmGrantSetupForm(
                info: info,
                service: service,
                geoRepository: geoRepository,
                taxonomy: taxonomy,
                onMarketForm: onMarketForm,
                locate: locate,
                onDone: onDone ?? () async => Navigator.pop(context, true),
              ),
            ],
          ),
        ),
      );
}

/// Қисқа созлаш шаклининг ўзи (саҳифасиз — кабинет ичида ҳам ишлатилади). Айлантириш — ўраб турган рўйхатда.
class SmGrantSetupForm extends StatefulWidget {
  const SmGrantSetupForm({
    super.key,
    required this.info,
    required this.onDone,
    this.service,
    this.geoRepository,
    this.taxonomy,
    this.onMarketForm,
    this.locate,
  });

  final SmPartnerRegInfo info;
  final Future<void> Function() onDone;
  final SmPartnerService? service;
  final ServiceConfigRepository? geoRepository;
  final SmTaxonomy? taxonomy;
  final VoidCallback? onMarketForm;
  final Future<({double lat, double lng})?> Function()? locate;

  @override
  State<SmGrantSetupForm> createState() => _SmGrantSetupFormState();
}

class _SmGrantSetupFormState extends State<SmGrantSetupForm> {
  late final SmPartnerService _svc = widget.service ?? SmPartnerService();
  final _company = TextEditingController();
  late ShipFromDraft _place;
  bool _accepted = false;
  bool _busy = false;
  String? _error;
  Map<String, String> _problems = const {};

  /// Биринчи созлаш (намуна 3-экран) ёки созлангандан кейинги таҳрир.
  bool get _firstSetup => widget.info.needsSetup;

  /// Шартлар ҳали қабул қилинмаган (сервер ҳолати `active` эмас) — белги сўралади; қабул қилинган бўлса — йўқ.
  bool get _needAccept => widget.info.state != 'active';

  bool get _suspended => widget.info.state == 'suspended';

  @override
  void initState() {
    super.initState();
    final p = widget.info.partner ?? const <String, dynamic>{};
    final f = widget.info.prefill;
    String s(Map m, String k) => '${m[k] ?? ''}'.trim();
    double? d(Object? v) => v is num ? v.toDouble() : null;
    _company.text = s(p, 'companyName').isNotEmpty ? s(p, 'companyName') : s(f, 'companyName');
    // Жой: ҳамкор ҳужжатидаги (таҳрир) → эски профилдаги → фойдаланувчининг жорий тумани (эга 2026-12-25).
    final src = s(p, 'districtId').isNotEmpty ? p : f;
    _place = s(src, 'districtId').isNotEmpty
        ? ShipFromDraft(
            regionId: s(src, 'regionId'),
            districtId: s(src, 'districtId'),
            address: s(src, 'address'),
            lat: d(src['lat']),
            lng: d(src['lng']),
          )
        : shipFromDraftFromCurrentArea();
  }

  @override
  void dispose() {
    _company.dispose();
    super.dispose();
  }

  String _err(Object e) {
    if (e is FirebaseFunctionsException && e.details is Map) {
      final m = (e.details as Map)['messages'];
      if (m is Map && m[context.contentLang] != null) return '${m[context.contentLang]}';
    }
    return context.tr('smpr_err_generic');
  }

  Future<void> _submit() async {
    if (_busy || _suspended) return;
    final problems = smGrantSetupProblems(
      companyName: _company.text,
      place: _place,
      accepted: !_needAccept || _accepted,
    );
    setState(() {
      _problems = problems;
      _error = null;
    });
    if (problems.isNotEmpty) return;
    setState(() => _busy = true);
    var saved = false;
    try {
      await _svc.completeGrantSetup(
        companyName: _company.text.trim(),
        regionId: _place.regionId,
        districtId: _place.districtId,
        address: _place.address.trim(),
        lat: _place.lat,
        lng: _place.lng,
        accept: _needAccept && _accepted,
        offerVersion: widget.info.offerVersion,
      );
      saved = true;
    } catch (e) {
      debugPrint('[SmGrantSetup] SMP_GRANT_SETUP_FAILED: $e');
      // Рақам тасдиқланмаган — мавжуд тасдиқлаш ойнаси (рўйхатдан ўтишдагидек).
      if (mounted && await handlePhoneNotVerified(context, e)) return;
      if (mounted) setState(() => _error = _err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!saved || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr(_firstSetup ? 'smpr_done' : 'smpg_saved'))));
    await widget.onDone();
  }

  /// Берилган йўналишлар номлари (таксономия тартибида); таксономия йўқ — тил файлидаги сукут ном.
  List<String> _directionNames(BuildContext context) {
    final ids = widget.info.directions ?? const <String>[];
    final tx = widget.taxonomy;
    final lang = context.contentLang;
    if (tx == null || tx.departments.isEmpty) return [for (final id in ids) context.tr('sm_dept_$id')];
    return [
      for (final dep in tx.departments)
        if (ids.contains(dep.id)) localizedName(dep.names, lang, fallback: context.tr('sm_dept_${dep.id}')),
    ];
  }

  Widget _fieldError(String key) {
    final p = _problems[key];
    if (p == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(context.tr(p), key: ValueKey('smpg_err_$key'), style: TextStyle(color: context.ava.danger, fontSize: 12)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final info = widget.info;
    final dirNames = _firstSetup ? const <String>[] : _directionNames(context);
    return Column(
      key: const ValueKey('smpg_form'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_firstSetup)
          Container(
            key: const ValueKey('smpg_hero'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: c.brandSoft,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: c.brand.withValues(alpha: 0.35)),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CircleAvatar(radius: 20, backgroundColor: c.surface, child: Icon(Icons.verified_outlined, color: c.brandText, size: 22)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(context.tr('smpg_title'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, height: 1.2, color: c.ink)),
                  const SizedBox(height: 4),
                  Text(context.tr('smpg_lead'), style: TextStyle(fontSize: 13.5, height: 1.35, color: c.ink2)),
                ]),
              ),
            ]),
          ),
        if (_suspended)
          Container(
            key: const ValueKey('smpg_suspended'),
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: c.dangerSoft, borderRadius: BorderRadius.circular(10)),
            child: Text(
              info.statusReason.isEmpty
                  ? context.tr('smpr_suspended')
                  : '${context.tr('smpr_suspended')}\n${context.tr('smpr_suspended_reason').replaceAll('{reason}', info.statusReason)}',
              style: TextStyle(color: c.danger, fontSize: 13),
            ),
          ),
        const SizedBox(height: 14),
        TextField(
          key: const ValueKey('smpg_company'),
          controller: _company,
          maxLength: 120,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: context.tr('smpg_shop_name'),
            isDense: true,
            counterText: '',
            filled: true,
            fillColor: c.surface,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            border: const OutlineInputBorder(),
            errorText: _problems['company'] == null ? null : context.tr(_problems['company']!),
            errorMaxLines: 3,
          ),
        ),
        const SizedBox(height: 14),
        // Туман ва харитадаги нуқта — рўйхатдан ўтиш шаклидаги танлагичларнинг ўзи ([ShipFromFields]).
        ShipFromFields(
          geoRepository: widget.geoRepository,
          locate: widget.locate,
          compact: true,
          value: _place,
          locationRequired: true,
          titleKey: 'smpg_place_title',
          helpKey: 'smpg_place_help',
          onChanged: (v) => setState(() => _place = v),
        ),
        _fieldError('place'),
        if (dirNames.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(context.tr('smpg_dirs_title'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, color: c.ink)),
          const SizedBox(height: 6),
          // Фақат кўрсатилади (эга 2026-12-25): йўналишларни админ бошқаради — босиб бўлмайди.
          Wrap(key: const ValueKey('smpg_dirs'), spacing: 6, runSpacing: 6, children: [
            for (final name in dirNames)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(color: c.chip, borderRadius: BorderRadius.circular(8)),
                child: Text(name, style: TextStyle(fontSize: 13, color: c.ink)),
              ),
          ]),
          const SizedBox(height: 4),
          Text(context.tr('smpg_dirs_admin'), style: TextStyle(color: c.ink2, fontSize: 12)),
        ],
        if (_needAccept && !_suspended) ...[
          const SizedBox(height: 8),
          CheckboxListTile(
            key: const ValueKey('smpg_accept'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            visualDensity: VisualDensity.compact,
            controlAffinity: ListTileControlAffinity.leading,
            value: _accepted,
            onChanged: (v) => setState(() => _accepted = v == true),
            title: Text(context.tr('smpg_accept'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.ink)),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const ValueKey('smpg_terms'),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: () => showSmPartnerOfferText(context, info),
              child: Text(context.tr('smpg_terms')),
            ),
          ),
          _fieldError('offer'),
        ] else if (!_suspended) ...[
          const SizedBox(height: 12),
          SmContractRow(info: info),
          if (info.newerOfferAvailable) SmNewerOfferNotice(info: info),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_error!, key: const ValueKey('smpg_error'), style: TextStyle(color: c.danger)),
          ),
        const SizedBox(height: 12),
        FilledButton(
          key: const ValueKey('smpg_submit'),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          ),
          onPressed: _busy || _suspended ? null : _submit,
          child: _busy
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(
                  context.tr(_firstSetup ? 'smpg_continue' : 'smpr_save'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
        ),
        if (widget.onMarketForm != null && _firstSetup)
          TextButton(
            key: const ValueKey('smpg_market_form'),
            onPressed: _busy ? null : widget.onMarketForm,
            child: Text(context.tr('smpg_market_form'), textAlign: TextAlign.center),
          ),
      ],
    );
  }
}
