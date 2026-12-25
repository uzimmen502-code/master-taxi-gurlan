import 'package:cloud_functions/cloud_functions.dart' show FirebaseFunctionsException;
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/phone_verify_prompt.dart';
import '../../../repositories/service_config_repository.dart';
import '../../wholesale/widgets/ship_from_fields.dart';
import '../data/supermarket_repository.dart';
import '../domain/sm_taxonomy.dart';
import 'sm_grant_setup_screen.dart';
import 'sm_partner_screen.dart';
import 'sm_partner_service.dart';

/// «AVA ҳамкори» (эга 2026-12-03): AVA'да сотмоқчи бўлган ҲАР ҚАНДАЙ фойдаланувчи — ариза йўқ, рўйхатдан ўтиш →
/// оферта → ДАРҲОЛ фаол. Мақом (5 та), ном, Ф.И.Ш., харитадаги жой (мажбурий), йўналишлар. Ҳаммаси серверда
/// текширилади (`partnerRegisterSupermarket`); бу ерда — фақат майдон ёнида хато кўрсатиш учун.

/// Ҳуқуқий мақомлар (сервер `LEGAL_STATUSES` билан бир хил тартиб; матн — `smpr_legal_<id>`).
const kSmLegalStatuses = ['legal_entity', 'yatt', 'farm', 'dehqon', 'self_employed'];

/// `partnerGetSmRegistration` жавоби.
class SmPartnerRegInfo {
  const SmPartnerRegInfo({
    required this.offerVersion,
    required this.text,
    this.state = 'none',
    this.partner,
    this.prefill = const {},
    this.supermarketOpen,
    this.rates,
    this.newerOfferAvailable = false,
    this.offerAcceptedVersion = '',
    this.grantedByAdmin = false,
    this.grantNeedsSetup = false,
  });

  /// Админ берган рухсат (эга 2026-12-25; сервер `grant: {byAdmin, needsSetup}` — хом қийматлар; эски жавобда `grant`
  /// йўқ — иккаласи false ва ҳаммаси аввалгидек). Қарор учун — [isAdminGranted] ва [needsSetup].
  final bool grantedByAdmin;
  final bool grantNeedsSetup;

  /// Ҳамкорлик админ рухсати билан берилган ва ҳужжат амалда (эга 2026-12-25): бу ҳамкор тўлиқ рўйхатдан ўтиш шаклини
  /// (СТИР, ҳуқуқий мақом) КЎРМАЙДИ — маълумоти қисқа экранда. Чиқиб кетган (`left`) ёки ҳужжатсиз (`none`) — одатдаги
  /// ўзи рўйхатдан ўтиш йўли (янги рухсатни админ беради).
  bool get isAdminGranted => grantedByAdmin && (state == 'active' || state == 'offer_update' || state == 'suspended');

  /// Админ рухсат берган, лекин ҳамкор қисқа созлашни (дўкон номи, манзил, харита, шартлар) ҳали тугатмаган
  /// (эга 2026-12-25). Тўхтатилган ҳамкорда — йўқ (сервер созлашни фақат `status:'active'` ҳужжатга қабул қилади).
  bool get needsSetup => grantNeedsSetup && (state == 'active' || state == 'offer_update');

  /// Ҳамкор қабул қилган оферта версияси (сервер; эски жавобда йўқ — бўш).
  final String offerAcceptedVersion;

  /// Офертанинг янги таҳрири бор (эга 2026-12-08, сервер майдони): кичик, тўсмайдиган эслатма. Эски жавобда йўқ — false.
  final bool newerOfferAvailable;

  final String offerVersion;
  final Map<String, List<String>> text;

  /// none | active | suspended | offer_update | left (эга 2026-12-03: ҳамкорликни ўзи тугатган).
  final String state;

  /// Тўхтатиш сабаби (админ ёзган, эга 2026-12-03 «сабабини кўрсатиш»).
  String get statusReason => '${partner?['statusReason'] ?? ''}'.trim();
  final Map<String, dynamic>? partner;
  final Map<String, dynamic> prefill;

  /// Ҳамкор туманида супермаркет очиқми (ёпиқ — «маҳсулотларингиз очилганда кўринади», эга 2026-12-03).
  /// `null` — туман номаълум (эга 2026-12-03 «жиддий хато»: янги фойдаланувчига «очилмаган» чиқмасин).
  final bool? supermarketOpen;
  final Map<String, dynamic>? rates;

  /// Эга 2026-12-25: қисқа созлаш тугамагунча ҳамкор «фаол» ҳисобланмайди (сервер ҳолати `active` бўлса ҳам).
  bool get isActive => state == 'active' && !needsSetup;
  List<String> textFor(String lang) => text[lang] ?? text['uz_Cyrl'] ?? const [];

  /// Ҳамкор танлаган йўналишлар (сервер `partner.directions`); йўқ — `null`.
  List<String>? get directions {
    final d = partner?['directions'];
    return d is List ? [for (final x in d) '$x'] : null;
  }

  /// Эга 2026-12-13 (2b): бозорда маҳсулот Супермаркет шакли билан қўшиладими — СЕРВЕР ҳолати бўйича фаол ҳамкор
  /// (тўхтатилган, янги офертани кутаётган, чиққан — йўқ), шу бозор йўналишини танлаган ([SmTaxonomy.departmentForMarket];
  /// сервер `directionAllowed` ҳам шуни талаб қилади). Туманида Супермаркет ёпиқ бўлса — йўқ: маҳсулот ҳеч кимга
  /// кўринмай қолмасин (бозор шакли аввалгидек).
  bool usesSmFormFor(String market, SmTaxonomy tx) => isActive && inSmDirection(market, tx);

  /// Шу бозор ҳамкорга берилган Супермаркет йўналишидами ва тумани ёпиқ эмасми — ҳолатдан ҚАТЪИ НАЗАР
  /// (эга 2026-12-25: бозор «+»ида қисқа созлаш фақат шу бозор йўналиши берилган ҳамкорга кўрсатилади).
  bool inSmDirection(String market, SmTaxonomy tx) {
    if (supermarketOpen == false) return false;
    final dep = tx.departmentForMarket(market);
    return dep != null && (directions?.contains(dep) ?? false);
  }

  /// Формага бошланғич қиймат: ҳамкор маълумоти ёки (янги бўлса) Улгуржи профилидан олдиндан тўлдириш.
  Map<String, dynamic> get initial => partner ?? prefill;

  factory SmPartnerRegInfo.fromMap(Map m) {
    final t = m['text'] is Map ? m['text'] as Map : const {};
    final g = m['grant'] is Map ? m['grant'] as Map : const {};
    return SmPartnerRegInfo(
      offerVersion: '${m['offerVersion'] ?? ''}',
      text: {for (final e in t.entries) if (e.value is List) '${e.key}': [for (final s in e.value as List) '$s']},
      state: '${m['state'] ?? 'none'}',
      partner: m['partner'] is Map ? Map<String, dynamic>.from(m['partner'] as Map) : null,
      prefill: m['prefill'] is Map ? Map<String, dynamic>.from(m['prefill'] as Map) : const {},
      supermarketOpen: m['supermarketOpen'] is bool ? m['supermarketOpen'] as bool : null,
      rates: m['rates'] is Map ? Map<String, dynamic>.from(m['rates'] as Map) : null,
      newerOfferAvailable: m['newerOfferAvailable'] == true,
      offerAcceptedVersion: '${m['offerAcceptedVersion'] ?? ''}',
      grantedByAdmin: g['byAdmin'] == true,
      grantNeedsSetup: g['needsSetup'] == true,
    );
  }
}

/// Майдон хатолари (соф; калит — майдон, қиймат — lang калити). Бўш — хато йўқ.
Map<String, String> smPartnerRegProblems({
  required String legalStatus,
  required String companyName,
  required String ownerName,
  required ShipFromDraft place,
  required List<String> directions,
  required bool accepted,
  String stir = '',
}) =>
    {
      if (!kSmLegalStatuses.contains(legalStatus)) 'legal': 'smpr_err_legal',
      // СТИР — фақат Супермаркет ҳамкорлигида, мажбурий (эга 2026-12-03): 9 рақам.
      if (!RegExp(r'^\d{9}$').hasMatch(stir.replaceAll(RegExp(r'\s'), ''))) 'stir': 'smpr_err_stir',
      if (companyName.trim().length < 2) 'company': 'smpr_err_company',
      if (ownerName.trim().length < 3) 'owner': 'smpr_err_owner',
      if (place.validate(requireCoords: true) != null) 'place': place.validate(requireCoords: true)!,
      if (directions.isEmpty) 'directions': 'smpr_err_directions',
      if (!accepted) 'offer': 'smpr_err_offer',
    };

class SmPartnerRegisterScreen extends StatefulWidget {
  const SmPartnerRegisterScreen(
      {super.key,
      this.service,
      this.loadTaxonomy,
      this.openCabinet = true,
      this.geoRepository,
      this.businessId,
      this.offerPrefill,
      this.initialInfo});

  final SmPartnerService? service;

  /// Кабинет ҳозиргина олган `partnerGetSmRegistration` жавоби (эга 2026-12-07 «кеч очилади»): берилса — шакл шу
  /// маълумот билан ДАРҲОЛ очилади, сервер қайта сўралмайди. [businessId] билан ишлатилмайди (у бошқа олдиндан
  /// тўлдириш беради). Юбориш барибир серверда текширилади (оферта версияси эскирган бўлса — OFFER_VERSION_CHANGED).
  final SmPartnerRegInfo? initialInfo;

  /// Қайси бизнес объектидан (завод/дўкон) келди (эга 2026-12-03): ном, манзил, жой шу профилдан олдиндан тўлдирилади.
  final String? businessId;

  /// Бозор маҳсулотидан «ҳамкорлик орқали кўчириш» (эга 2026-12-03): рўйхатдан ўтгач кабинетда шу маҳсулот шакли очилади.
  final SmOfferPrefill? offerPrefill;

  /// Тест учун (вилоят/туман рўйхати); сукут — Firestore `geo_*`.
  final ServiceConfigRepository? geoRepository;

  /// Тест учун; сукут — `taxonomy/supermarket` (йўналишлар).
  final Future<SmTaxonomy> Function()? loadTaxonomy;

  /// Муваффақиятдан кейин кабинетни очиш (сукут); `false` — фақат `true` қайтаради.
  final bool openCabinet;

  @override
  State<SmPartnerRegisterScreen> createState() => _SmPartnerRegisterScreenState();
}

class _SmPartnerRegisterScreenState extends State<SmPartnerRegisterScreen> {
  late final SmPartnerService _svc = widget.service ?? SmPartnerService();
  final _company = TextEditingController();
  final _owner = TextEditingController();
  final _stir = TextEditingController();
  String _businessId = '';
  SmPartnerRegInfo? _info;
  SmTaxonomy _tx = SmTaxonomy.empty;
  String _legal = '';
  ShipFromDraft _place = shipFromDraftFromCurrentArea();
  final Set<String> _dirs = {};
  bool _accepted = false;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  Map<String, String> _problems = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _company.dispose();
    _owner.dispose();
    _stir.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // Параллел (эга 2026-12-03: «юкланиши чўзилиб турипти»). Эга 2026-12-07 «жуда кеч очилади»: кабинетдан келса —
      // унинг жавоби (сервер қайта сўралмайди); таксономия — супермаркет каталоги кешидан (158 KB қайта ўқилмайди).
      final given = (widget.businessId ?? '').isEmpty ? widget.initialInfo : null;
      final infoF = given != null ? Future.value(given) : _svc.registration(businessId: widget.businessId);
      final txF = (widget.loadTaxonomy ?? smTaxonomyCachedOrLoad)();
      final both = await Future.wait<Object>([infoF, txF]);
      final info = both[0] as SmPartnerRegInfo;
      final tx = both[1] as SmTaxonomy;
      if (!mounted) return;
      final m = info.initial;
      double? d(Object? v) => v is num ? v.toDouble() : null;
      setState(() {
        _info = info;
        _tx = tx;
        _company.text = '${m['companyName'] ?? ''}';
        _owner.text = '${m['ownerName'] ?? ''}';
        _stir.text = '${m['stir'] ?? ''}';
        _businessId = '${m['businessId'] ?? widget.businessId ?? ''}';
        // Эга 2026-12-03: мақом ЯНГИДАН танланади (Улгуржи профилидан олинмайди); ҳамкор таҳририда — ўзиники.
        _legal = info.partner == null ? '' : '${m['legalStatus'] ?? ''}';
        final region = '${m['regionId'] ?? ''}';
        final district = '${m['districtId'] ?? ''}';
        if (district.isNotEmpty) {
          _place = ShipFromDraft(regionId: region, districtId: district, address: '${m['address'] ?? ''}', lat: d(m['lat']), lng: d(m['lng']));
        }
        if (m['directions'] is List) _dirs.addAll([for (final x in m['directions'] as List) '$x']);
      });
    } catch (e) {
      if (mounted) setState(() => _error = _err(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Танланган туманда супермаркет очиқми (эга 2026-12-03): сервер жавоби; хато — номаълум (ёзув кўрсатилмайди).
  bool? _openForDistrict;
  int _districtSeq = 0;

  Future<void> _checkDistrict(String districtId) async {
    final seq = ++_districtSeq;
    setState(() => _openForDistrict = null);
    if (districtId.isEmpty) return;
    try {
      final r = await _svc.registration(districtId: districtId);
      if (mounted && seq == _districtSeq) setState(() => _openForDistrict = r.supermarketOpen);
    } catch (e) {
      debugPrint('[SmPartnerRegister] SM_DISTRICT_CHECK_FAILED: $e');
    }
  }

  String _err(Object e) {
    if (e is FirebaseFunctionsException && e.details is Map) {
      final m = (e.details as Map)['messages'];
      if (m is Map && m[context.contentLang] != null) return '${m[context.contentLang]}';
    }
    return context.tr('smpr_err_generic');
  }

  Future<void> _submit() async {
    final info = _info;
    if (info == null || _busy) return;
    final problems = smPartnerRegProblems(
      legalStatus: _legal,
      companyName: _company.text,
      ownerName: _owner.text,
      place: _place,
      directions: _dirs.toList(),
      accepted: _accepted || _offerAccepted,
      stir: _stir.text,
    );
    setState(() {
      _problems = problems;
      _error = null;
    });
    if (problems.isNotEmpty) return;
    setState(() => _busy = true);
    try {
      await _svc.register(
        offerVersion: info.offerVersion,
        registration: {
          'legalStatus': _legal,
          'companyName': _company.text.trim(),
          'ownerName': _owner.text.trim(),
          'regionId': _place.regionId,
          'districtId': _place.districtId,
          'address': _place.address.trim(),
          'lat': _place.lat,
          'lng': _place.lng,
          'directions': [for (final d in _tx.departments) if (_dirs.contains(d.id)) d.id],
          'stir': _stir.text.replaceAll(RegExp(r'\s'), ''),
          if (_businessId.isNotEmpty) 'businessId': _businessId,
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('smpr_done'))));
      if (widget.openCabinet) {
        await Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => SmPartnerScreen(offerPrefill: widget.offerPrefill)));
      } else {
        Navigator.pop(context, true);
      }
    } catch (e) {
      // Ega 2026-12-06: raqam tasdiqlanmagan — Telegram orqali tasdiqlash oynasi.
      if (mounted && await handlePhoneNotVerified(context, e)) return;
      if (mounted) setState(() => _error = _err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Фаол ҳамкор жорий офертани аллақачон қабул қилган (сервер `active` — жорий версия қабул қилинган; янги версия
  /// мажбурий бўлса ҳолат `offer_update` бўлади ва белги яна сўралади).
  bool get _offerAccepted => _info?.state == 'active' && _info?.partner != null;

  Widget _fieldError(String key) {
    final p = _problems[key];
    if (p == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(context.tr(p), key: ValueKey('smpr_err_$key'), style: TextStyle(color: AppColors.error, fontSize: 12)),
    );
  }

  Widget _title(String key) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 6),
        child: Text(context.tr(key), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
      );

  /// Ихчам майдон (эга 2026-12-03 «ихчамлаштирилсин»): зич, белгилар ҳисоблагичи кўринмайди (чегара — maxLength).
  InputDecoration _input(String labelKey, String problemKey) => InputDecoration(
        labelText: context.tr(labelKey),
        isDense: true,
        counterText: '',
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: const OutlineInputBorder(),
        errorText: _problems[problemKey] == null ? null : context.tr(_problems[problemKey]!),
      );

  /// Қисқа экрандан кейин (эга 2026-12-25) — рўйхатдан ўтгандан кейингидек: кабинет ёки `true` билан ёпиш.
  Future<void> _afterGrantSetup() async {
    if (!mounted) return;
    if (widget.openCabinet) {
      await Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => SmPartnerScreen(offerPrefill: widget.offerPrefill)));
    } else {
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final lang = context.contentLang;
    // Эга 2026-12-25: админ рухсат берган ҳамкор тўлиқ шаклни (СТИР, ҳуқуқий мақом) кўрмайди — шу экран ўрнида
    // қисқа созлаш / маълумот экрани.
    if (!_loading && info != null && info.isAdminGranted) {
      return SmGrantSetupScreen(
        info: info,
        service: _svc,
        geoRepository: widget.geoRepository,
        taxonomy: _tx,
        onDone: _afterGrantSetup,
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(context.tr(info != null && info.partner != null ? 'smpr_title_edit' : 'smpr_title'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : info == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_error ?? context.tr('smpr_err_generic'), textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      FilledButton(onPressed: _load, child: Text(context.tr('wholesale_retry'))),
                    ]),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                  children: [
                    Text(context.tr('smpr_intro'), style: TextStyle(color: AppColors.sectionMuted, fontSize: 13, height: 1.3)),
                    if (info.state == 'suspended')
                      _Note(
                          key: const ValueKey('smpr_suspended'),
                          text: info.statusReason.isEmpty
                              ? context.tr('smpr_suspended')
                              : '${context.tr('smpr_suspended')}\n${context.tr('smpr_suspended_reason').replaceAll('{reason}', info.statusReason)}',
                          color: AppColors.error),
                    if (info.state == 'left')
                      _Note(key: const ValueKey('smpr_left'), text: context.tr('smpr_left_note'), color: Colors.blueGrey.shade700),
                    if (info.state == 'offer_update')
                      _Note(key: const ValueKey('smpr_offer_update'), text: context.tr('smpr_offer_update'), color: Colors.orange.shade800),
                    _title('smpr_step_who'),
                    Wrap(spacing: 6, runSpacing: 4, children: [
                      for (final s in kSmLegalStatuses)
                        ChoiceChip(
                          key: ValueKey('smpr_legal_$s'),
                          label: Text(context.tr('smpr_legal_$s'), style: const TextStyle(fontSize: 13)),
                          selected: _legal == s,
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                          onSelected: (_) => setState(() => _legal = s),
                        ),
                    ]),
                    _fieldError('legal'),
                    const SizedBox(height: 12),
                    TextField(
                      key: const ValueKey('smpr_stir'),
                      controller: _stir,
                      maxLength: 11,
                      keyboardType: TextInputType.number,
                      decoration: _input('smpr_stir', 'stir'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const ValueKey('smpr_company'),
                      controller: _company,
                      maxLength: 120,
                      decoration: _input('smpr_company', 'company'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const ValueKey('smpr_owner'),
                      controller: _owner,
                      maxLength: 120,
                      decoration: _input('smpr_owner', 'owner'),
                    ),
                    _title('smpr_step_where'),
                    ShipFromFields(
                      geoRepository: widget.geoRepository,
                      compact: true,
                      value: _place,
                      locationRequired: true,
                      titleKey: 'smpr_place_title',
                      helpKey: 'smpr_place_help',
                      onChanged: (v) {
                        final changed = v.districtId != _place.districtId;
                        setState(() => _place = v);
                        if (changed) _checkDistrict(v.districtId);
                      },
                    ),
                    _fieldError('place'),
                    _title('smpr_step_what'),
                    Wrap(spacing: 6, runSpacing: 4, children: [
                      for (final d in _tx.departments)
                        FilterChip(
                          key: ValueKey('smpr_dir_${d.id}'),
                          label: Text(localizedName(d.names, lang, fallback: context.tr('sm_dept_${d.id}')),
                              style: const TextStyle(fontSize: 13)),
                          selected: _dirs.contains(d.id),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                          onSelected: (v) => setState(() => v ? _dirs.add(d.id) : _dirs.remove(d.id)),
                        ),
                    ]),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(context.tr('smpr_dirs_hint').replaceAll('{n}', '${_dirs.length}'),
                          style: TextStyle(color: AppColors.sectionMuted, fontSize: 12)),
                    ),
                    _fieldError('directions'),
                    // Эга 2026-12-08: оферта бир марта — қабул қилган фаол ҳамкорга матн ва белги қайта кўрсатилмайди;
                    // «Шартнома» қатори орқали кўради. Янги таҳрир бўлса — тўсмайдиган эслатма.
                    if (_offerAccepted) ...[
                      const SizedBox(height: 12),
                      SmContractRow(info: info),
                      if (info.newerOfferAvailable) SmNewerOfferNotice(info: info),
                    ] else ...[
                    _title('smpr_step_offer'),
                    Container(
                      key: const ValueKey('smpr_offer_text'),
                      constraints: const BoxConstraints(maxHeight: 170),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: Colors.grey.shade300),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Scrollbar(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            for (final p in info.textFor(lang))
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(p, style: const TextStyle(fontSize: 12.5, height: 1.3)),
                              ),
                          ]),
                        ),
                      ),
                    ),
                    CheckboxListTile(
                      key: const ValueKey('smpr_accept'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      visualDensity: VisualDensity.compact,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _accepted,
                      onChanged: (v) => setState(() => _accepted = v == true),
                      title: Text(context.tr('smpr_accept'), style: const TextStyle(fontSize: 13.5)),
                    ),
                    _fieldError('offer'),
                    ],
                    // Эга 2026-12-03 («жиддий хато» тузатилди): фақат ТАНЛАНГАН туманда ҳақиқатан ёпиқ бўлса; номаълум — йўқ.
                    if ((_openForDistrict ?? info.supermarketOpen) == false && info.state != 'active')
                      _Note(key: const ValueKey('smpr_closed'), text: context.tr('smpr_region_closed'), color: Colors.blueGrey.shade700),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(_error!, key: const ValueKey('smpr_error'), style: TextStyle(color: AppColors.error)),
                      ),
                    const SizedBox(height: 10),
                    FilledButton(
                      key: const ValueKey('smpr_submit'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                      onPressed: _busy || info.state == 'suspended' ? null : _submit,
                      child: _busy
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(context.tr(info.partner != null ? 'smpr_save' : 'smpr_submit')),
                    ),
                  ],
                ),
    );
  }
}

/// Оферта матни (сервер — ягона манба, `partnerGetSmRegistration.text`) — фақат кўриш учун.
Future<void> showSmPartnerOfferText(BuildContext context, SmPartnerRegInfo info) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('smpr_offer_dialog'),
        title: Text(ctx.tr('smpr_contract')),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              for (final p in info.textFor(ctx.contentLang))
                Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(p, style: const TextStyle(fontSize: 13.5, height: 1.35))),
            ]),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('ok')))],
      ),
    );

/// «Шартнома» қатори (эга 2026-12-08): қабул қилинган офертани кўриш (кабинетда матн қайта кўрсатилмайди).
class SmContractRow extends StatelessWidget {
  const SmContractRow({super.key, required this.info});

  final SmPartnerRegInfo info;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.grey.shade300)),
        child: ListTile(
          key: const ValueKey('smpr_contract_row'),
          dense: true,
          leading: const Icon(Icons.description_outlined),
          title: Text(context.tr('smpr_contract'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
          subtitle: Text(context.tr('smpr_contract_accepted')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showSmPartnerOfferText(context, info),
        ),
      );
}

/// «Офертанинг янги таҳрири бор — кўриш» (эга 2026-12-08): кичик, тўсмайдиган эслатма; сервер `newerOfferAvailable`.
class SmNewerOfferNotice extends StatelessWidget {
  const SmNewerOfferNotice({super.key, required this.info});

  final SmPartnerRegInfo info;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: InkWell(
          key: const ValueKey('smpr_newer_offer'),
          borderRadius: BorderRadius.circular(8),
          onTap: () => showSmPartnerOfferText(context, info),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(color: Colors.blue.shade50, borderRadius: BorderRadius.circular(8)),
            child: Row(children: [
              Icon(Icons.info_outline, size: 18, color: Colors.blue.shade800),
              const SizedBox(width: 8),
              Expanded(
                child: Text(context.tr('smpr_newer_offer'),
                    style: TextStyle(color: Colors.blue.shade900, fontSize: 13, fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        ),
      );
}

class _Note extends StatelessWidget {
  const _Note({super.key, required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8)),
        child: Text(text, style: TextStyle(color: color, fontSize: 13)),
      );
}

/// Эга 2026-12-03: «Ҳамкор бўлинг» таклифи — моли Супермаркетга мос бозорларнинг сотиш шаклида (Аралаш онлайн дўкон,
/// Деҳқон, Гўшт, Маиший техника — кичик техника). Электроника — Супермаркетда йўналиш йўқ (эга: «ҳозирча қўшмаслик —
/// маъқул»), таклиф кўрсатилмайди. Бўш — бозор танланмаган (Аралаш).
const kSmPartnerOfferMarkets = {'', 'farm', 'meat', 'appliances', 'business_map'};

/// Бизнес каталогида таклиф (эга 2026-12-03: «фақат Супермаркетга мос бозорлар ва заводларда; кафе ва хизматларда
/// чиқмасин») — савдо, ишлаб чиқариш, қишлоқ хўжалиги объектлари.
const kSmPartnerOfferBusinessCategories = {'retail', 'manufacturing', 'agriculture'};

/// Ягона таклиф картаси (эга 2026-12-03: «барча жойларда Супермаркет ҳамкорлик таклифи бир хил кўринишда бўлсин —
/// фойдаланувчи адашмасин»): маҳсулот шакли, сақлангандан кейин, завод саҳифаси, Улгуржи кабинети, Супермаркет бош экрани.
/// Ҳамкор ҳолати сервердан (мавжуд 5 дақиқалик кеш); ҳолат номаълум/хато — «none» (таклиф — зарарсиз).
/// [showForPartners] `false` — кабинети борларга кўрсатилмайди (маҳсулот шакли тепаси); [prefill] — бозор маҳсулотидан
/// «ҳамкорлик орқали кўчириш»: фаол ҳамкорга «Супермаркетга ҳам қўшиш», бошқаларга — рўйхатдан ўтгач ўша шакл.
class SmPartnerOfferTile extends StatefulWidget {
  const SmPartnerOfferTile(
      {super.key, this.businessId, this.prefill, this.showForPartners = false, @visibleForTesting this.loadState});

  final String? businessId;
  final SmOfferPrefill? prefill;
  final bool showForPartners;
  final Future<String> Function()? loadState;

  @override
  State<SmPartnerOfferTile> createState() => _SmPartnerOfferTileState();
}

class _SmPartnerOfferTileState extends State<SmPartnerOfferTile> {
  String? _state = SupermarketAccessCache.cached?.partnerState;

  @override
  void initState() {
    super.initState();
    (widget.loadState ?? () => SupermarketAccessCache.get(FirebaseSupermarketApi()).then((a) => a.partnerState))()
        .then((s) => mounted ? setState(() => _state = s) : null, onError: (Object e) => debugPrint('[SmPartnerOffer] $e'));
  }

  @override
  Widget build(BuildContext context) {
    final s = _state ?? 'none';
    if (!widget.showForPartners && (s == 'active' || s == 'suspended' || s == 'offer_update')) return const SizedBox.shrink();
    return KeyedSubtree(
      key: const ValueKey('sm_partner_offer_tile'),
      child: SmBecomePartnerBanner(state: s, businessId: widget.businessId, prefill: widget.prefill),
    );
  }
}

/// «AVA ҳамкори бўлинг!» картаси — ЯГОНА кўриниш (эга 2026-12-03). Ҳамкор бўлса — «Ҳамкор кабинети» (ёки [prefill]
/// бўлса — «Супермаркетга ҳам қўшиш»). [state] — getSupermarketAccess.partnerState.
class SmBecomePartnerBanner extends StatelessWidget {
  const SmBecomePartnerBanner({super.key, this.state = 'none', this.businessId, this.prefill});

  final String state;
  final String? businessId;
  final SmOfferPrefill? prefill;

  /// Кабинети бор ҳамкор (фаол, тўхтатилган, янги офертани кутаётган) — кабинетга (тўхтатилган сабабни кўради);
  /// эга 2026-12-03 аудит: тўхтатилганга «Ҳамкор бўлинг» дейилмасин.
  bool get _hasCabinet => state == 'active' || state == 'suspended' || state == 'offer_update';

  /// Тугма очадиган саҳифа. Эга 2026-12-13 («узоқ жараён бўлмасин»): фаол ҳамкор + кўчириш — кабинет эмас, шаклнинг
  /// ўзи (тез йўл); кабинети бор бошқа ҳолатлар — кабинет; қолганлар — рўйхатдан ўтиш.
  @visibleForTesting
  Widget target() {
    final p = prefill;
    if (p != null && state == 'active') return SmPartnerQuickAddScreen(prefill: p);
    if (_hasCabinet) return SmPartnerScreen(partnerStateHint: state);
    return SmPartnerRegisterScreen(businessId: businessId, offerPrefill: prefill);
  }

  void _open(BuildContext context) => Navigator.push(context, MaterialPageRoute(builder: (_) => target()));

  @override
  Widget build(BuildContext context) {
    final active = _hasCabinet;
    final copy = prefill != null && state == 'active';
    return Container(
      key: const ValueKey('sm_partner_banner'),
      margin: const EdgeInsets.only(top: 12, bottom: 4),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.35)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.handshake_outlined, color: AppColors.primary, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(context.tr(copy ? 'smpr_copy_title' : (active ? 'smpr_cabinet' : 'smpr_banner_title')),
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          ),
        ]),
        if (!active || copy) ...[
          const SizedBox(height: 4),
          Text(context.tr(copy ? 'smpr_copy_body' : 'smpr_banner_body'), style: const TextStyle(fontSize: 12.5, height: 1.3)),
        ],
        const SizedBox(height: 10),
        FilledButton(
          key: const ValueKey('sm_partner_banner_btn'),
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 38),
            padding: const EdgeInsets.symmetric(horizontal: 18),
            visualDensity: VisualDensity.compact,
          ),
          onPressed: () => _open(context),
          child: Text(context.tr(copy ? 'smpr_copy_cta' : (active ? 'smpr_cabinet_open' : 'smpr_banner_cta')),
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }
}
