// «Нарх назорати» (эга 2026-12-14, макет тасдиқланган) — админ: шубҳали арзон нархлар ва нарх индекси созламалари.
// Белгиларни сервер ҳар кеча 02:50 (Тошкент) ҳисоблайди (functions/sm_price_index.js, `sm_price_flags`). Ўқиш, қарор
// («Нарх тўғри» / «Таклифни яшириш»), аудит ва созлама текшируви — серверда (adminListSmPriceFlags / adminReviewSmPriceFlag /
// adminGetSmPriceIndexSettings / adminSetSmPriceIndexSettings); экран фақат кўрсатади ва киритади (44-банд).
// Матнлар — Кирилл (админ конвенцияси). Пул — бутун сўм (8-банд). Номлар: гуруҳ/нав — таксономия (`taxonomy/supermarket`,
// бошқа СМ таблари каби), вилоят — `geo_regions` (AdminSupermarketService.loadRegionNames).
import 'package:flutter/material.dart';

import '../../../core/utils/formatters.dart';
import '../../supermarket/domain/sm_taxonomy.dart';
import '../services/admin_supermarket_service.dart';

// ─── Соф ёрдамчилар (тестланади) ─────────────────────────────────────────────

String _str(Object? v) => v is String ? v.trim() : '';

/// Бутун сон (пул, сон): int ёки бутун қийматли num; бошқаси — null (тахмин қилинмайди).
int? _intOf(Object? v) => v is int ? v : (v is num && v.isFinite && v == v.roundToDouble() ? v.toInt() : null);

/// Белги тарихи ёзуви (сервер `history[]`: {day, event, price?, reason?, decision?, by?, prev*}).
class SmPriceFlagEvent {
  const SmPriceFlagEvent({required this.day, required this.event, this.price, this.reason = '', this.decision = ''});
  final String day;
  final String event;
  final int? price;
  final String reason;
  final String decision;

  static SmPriceFlagEvent? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final event = _str(raw['event']);
    if (event.isEmpty) return null;
    return SmPriceFlagEvent(
      day: _str(raw['day']),
      event: event,
      price: _intOf(raw['price']),
      reason: _str(raw['reason']),
      decision: _str(raw['decision']),
    );
  }
}

/// Шубҳали арзон нарх белгиси (adminListSmPriceFlags.flags[]). Ҳар майдон ҳимояли: йўқ/нотўғри тур йиқитмайди (26-банд).
class SmPriceFlag {
  const SmPriceFlag({
    required this.productId,
    this.groupId = '',
    this.varietyId = '',
    this.regionId = '',
    this.unit = '',
    this.name = '',
    this.sellerName = '',
    this.basis = '',
    this.status = '',
    this.active = true,
    this.offerPrice,
    this.price,
    this.medianX2,
    this.pct,
    this.sellers,
    this.firstDay = '',
    this.clearedDay = '',
    this.clearReason = '',
    this.reviewedAtMs,
    this.partnerOffer = false,
    this.priceHold = false,
    this.productExists = true,
    this.history = const [],
  });

  final String productId;
  final String groupId;
  final String varietyId;
  final String regionId;
  final String unit;
  final String name;
  final String sellerName;

  /// 'variety' (нав медианаси) | 'group' (гуруҳ медианаси) | '' (номаълум — кўрсатилмайди).
  final String basis;

  /// 'open' — кўрилмаган; бошқа қиймат — админ қарори.
  final String status;

  /// false — белги ёпилган (clearedDay/clearReason).
  final bool active;

  /// Таклифнинг тўлиқ харидор нархи (қадоқ — бутун қадоқ нархи).
  final int? offerPrice;

  /// Солиштириш бирлиги нархи (`price`, қадоқ — 1 кг/л/дона нархида): медиана ва фоиз шу билан ҳисобланган — экранда
  /// ўртача билан ШУ солиштирилади (қадоқ нархи эмас).
  final int? price;

  /// Медиана × 2 (бутун; ўртача = medianX2 ~/ 2).
  final int? medianX2;
  final num? pct;
  final int? sellers;
  final String firstDay;
  final String clearedDay;
  final String clearReason;
  final int? reviewedAtMs;

  /// Ҳамкор таклифи (йўқ/нотўғри — false: «Таклифни яшириш» кўрсатилмайди — хавфсиз томон).
  final bool partnerOffer;
  final bool priceHold;

  /// Таклиф ҳужжати бор (йўқ майдон — бор деб ўқилади; фақат аниқ false — йўқ).
  final bool productExists;
  final List<SmPriceFlagEvent> history;

  int? get median => medianX2 == null ? null : medianX2! ~/ 2;

  static SmPriceFlag? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = _str(raw['productId']);
    if (id.isEmpty) return null;
    final cleared = _str(raw['clearedDay']);
    return SmPriceFlag(
      productId: id,
      groupId: _str(raw['groupId']),
      varietyId: _str(raw['varietyId']),
      regionId: _str(raw['regionId']),
      unit: _str(raw['unit']),
      name: _str(raw['name']),
      sellerName: _str(raw['sellerName']),
      basis: _str(raw['basis']),
      status: _str(raw['status']),
      active: raw['active'] is bool ? raw['active'] as bool : cleared.isEmpty,
      offerPrice: _intOf(raw['offerPrice']),
      price: _intOf(raw['price']),
      medianX2: _intOf(raw['medianX2']),
      pct: raw['pct'] is num && (raw['pct'] as num).isFinite ? raw['pct'] as num : null,
      sellers: _intOf(raw['sellers']),
      firstDay: _str(raw['firstDay']),
      clearedDay: cleared,
      clearReason: _str(raw['clearReason']),
      reviewedAtMs: _intOf(raw['reviewedAtMs']),
      partnerOffer: raw['partnerOffer'] == true,
      priceHold: raw['priceHold'] == true,
      productExists: raw['productExists'] != false,
      history: raw['history'] is List
          ? (raw['history'] as List).map(SmPriceFlagEvent.fromMap).whereType<SmPriceFlagEvent>().toList()
          : const [],
    );
  }
}

/// 'YYYY-MM-DD' → 'dd.MM' ([withYear] — 'dd.MM.yyyy'); бошқа шакл — ўзи.
String smPriceDayText(String day, {bool withYear = false}) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(day);
  if (m == null) return day;
  return withYear ? '${m[3]}.${m[2]}.${m[1]}' : '${m[3]}.${m[2]}';
}

/// Фоиз: бутун — '62', касрли — '62,5' (бир хона).
/// Сервер каби бутун фоиз, пастга яхлитланган (сервер `pct` — floor; камайишни ошириб кўрсатмайди).
String smPricePctText(num v) => '${v.floor()}';

/// Нарх қисми: бирлик нархи ва ўртача (иккаласи ҳам солиштириш бирлигида); қадоқ нархи бошқача бўлса — алоҳида.
/// Эски/бузуқ белгида `price` йўқ — таклиф нархи кўрсатилади (аввалги кўриниш).
List<String> smPriceFlagMoney(SmPriceFlag f, String unitText) {
  final unit = unitText.isEmpty ? '' : '1 $unitText — ';
  final p = f.price ?? f.offerPrice;
  return [
    if (p != null) f.price != null ? '$unit${formatMoney(p)}' : 'таклиф ${formatMoney(p)}',
    if (f.median != null) 'ўртача ${formatMoney(f.median!)}',
    if (f.price != null && f.offerPrice != null && f.offerPrice != f.price) 'қадоқ нархи ${formatMoney(f.offerPrice!)}',
  ];
}

/// Белги ёпилиш сабаби (сервер planFlagClear: normal | gone | excluded).
String smPriceClearReasonText(String reason) => switch (reason) {
      'normal' => 'нарх меъёрга келди',
      'gone' => 'таклиф ўчирилди',
      'excluded' => 'гуруҳ рўйхатдан чиқарилди',
      _ => reason,
    };

/// Тарих ёзуви матни (нархсиз).
String smPriceEventText(SmPriceFlagEvent e) {
  switch (e.event) {
    case 'flagged':
      return 'Шубҳали деб белгиланди';
    case 'cleared':
      final r = smPriceClearReasonText(e.reason);
      return r.isEmpty ? 'Ёпилди' : 'Ёпилди: $r';
    case 'reflagged':
      return 'Яна шубҳали';
    case 'price_changed':
      return 'Нарх ўзгарди';
    case 'reviewed':
      return switch (e.decision) {
        'ok' => 'Админ: нарх тўғри',
        'hide' => 'Админ: яширилди',
        _ => 'Админ: кўрилди',
      };
    default:
      return e.event;
  }
}

/// Сервер хато коди: AdminSupermarketException.details.code; бўлмаса — матндаги маълум коддан бири ([known]).
String smAdminErrorCode(Object e, Iterable<String> known) {
  if (e is AdminSupermarketException) {
    final c = e.details?['code'];
    if (c is String && c.isNotEmpty) return c;
  }
  final s = '$e';
  for (final k in known) {
    if (s.contains(k)) return k;
  }
  return '';
}

/// Қарор хатоси → админ матни (ички код кўрсатилмайди — 25-банд; код логда).
String smPriceReviewErrorText(Object e) => switch (smAdminErrorCode(e, const ['FLAG_NOT_ACTIVE', 'NOT_PARTNER_OFFER'])) {
      'FLAG_NOT_ACTIVE' => 'Белги аллақачон ёпилган — рўйхат янгиланди',
      'NOT_PARTNER_OFFER' => 'Бу AVA таклифи — уни «Таклифлар»да таҳрирланг',
      _ => 'Бажариб бўлмади. Қайта уриниб кўринг.',
    };

/// Созламадаги бутун майдонлар — сервер `configOf` чегаралари (sm_price_index.js; сервер барибир қайта текширади).
const kSmPriceIntFields = <({String key, String label, int min, int max})>[
  (key: 'outlierPct', label: 'Шубҳали чегара, %', min: 1, max: 90),
  (key: 'minSellers', label: 'Энг кам сотувчи', min: 2, max: 20),
  (key: 'varietyMinOffers', label: 'Нав учун таклиф', min: 2, max: 50),
  (key: 'lowDataBelow', label: '“Маълумот кам” — таклифлар', min: 1, max: 20),
  (key: 'historyDays', label: 'Тарих, кун', min: 8, max: 90),
];

/// Ўзгарса эртанги «Бугун арзонлашди» бир кун бўш турадиган майдонлар (сервер ҳисоб қоидаси калити `ruleKeyOf`).
const kSmPriceRuleKeys = {'outlierPct', 'minSellers', 'varietyMinOffers'};

/// Бутун майдон текшируви (UI ёрдами; ҳақиқат манбаи — сервер): null — тўғри.
String? smPriceIntFieldError(String raw, int min, int max) {
  final s = raw.trim();
  if (s.isEmpty) return 'Қиймат киритинг';
  final v = int.tryParse(s);
  if (v == null) return 'Бутун сон киритинг';
  if (v < min || v > max) return '$min–$max оралиғида';
  return null;
}

/// Фақат ўзгарган калитлар (excludeGroupIds — тўплам сифатида солиштирилади; тартиб ўзгариши — ўзгариш эмас).
Map<String, dynamic> smPriceSettingsDiff(Map<String, dynamic> base, Map<String, dynamic> cur) {
  final out = <String, dynamic>{};
  for (final e in cur.entries) {
    final b = base[e.key];
    final v = e.value;
    if (v is List) {
      final bs = b is List ? {for (final x in b) '$x'} : null;
      final vs = {for (final x in v) '$x'};
      if (bs == null || bs.length != vs.length || !bs.containsAll(vs)) out[e.key] = [for (final x in v) '$x'];
    } else if (b != v) {
      out[e.key] = v;
    }
  }
  return out;
}

// ─── Таб ─────────────────────────────────────────────────────────────────────

const _views = <(String, String)>[('open', 'Кўрилмаган'), ('reviewed', 'Кўрилган'), ('closed', 'Ёпилган')];

const _emptyText = {
  'open': 'Кўрилмаган шубҳали нарх йўқ',
  'reviewed': 'Кўрилган белги йўқ',
  'closed': 'Охирги 30 кунда ёпилган белги йўқ',
};

/// Сервер `limit` юқори чегараси (1..100).
const kSmPriceFlagsLimit = 100;

class SmPriceControlAdminTab extends StatefulWidget {
  const SmPriceControlAdminTab({super.key, required this.service});
  final AdminSupermarketService service;

  @override
  State<SmPriceControlAdminTab> createState() => _SmPriceControlAdminTabState();
}

class _SmPriceControlAdminTabState extends State<SmPriceControlAdminTab> {
  SmTaxonomy _tx = SmTaxonomy.empty;
  Map<String, String> _regions = const {};
  String _view = 'open';
  Map<String, int> _counts = const {};
  List<SmPriceFlag> _flags = const [];
  bool _loading = true;
  bool _failed = false;
  int _seq = 0;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _loadNames();
    _loadFlags();
  }

  /// Номлар манбаи (таксономия, вилоятлар) — хато бўлса id кўрсатилади (рўйхат тўхтамайди).
  Future<void> _loadNames() async {
    try {
      final raw = await widget.service.loadTaxonomyRaw();
      if (mounted) setState(() => _tx = SmTaxonomy.fromMap(raw));
    } catch (e) {
      debugPrint('[SmPriceControl] SM_PRICE_TAXONOMY_LOAD_FAILED: $e');
    }
    try {
      final r = await widget.service.loadRegionNames();
      if (mounted) setState(() => _regions = r);
    } catch (e) {
      debugPrint('[SmPriceControl] SM_PRICE_REGIONS_LOAD_FAILED: $e');
    }
  }

  Future<void> _loadFlags() async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final r = await widget.service.listSmPriceFlags(view: _view, limit: kSmPriceFlagsLimit);
      if (!mounted || seq != _seq) return;
      final c = r['counts'] is Map ? r['counts'] as Map : const {};
      setState(() {
        _counts = {for (final v in _views) v.$1: _intOf(c[v.$1]) ?? 0};
        _flags = r['flags'] is List ? (r['flags'] as List).map(SmPriceFlag.fromMap).whereType<SmPriceFlag>().toList() : const [];
      });
    } catch (e) {
      debugPrint('[SmPriceControl] SM_PRICE_FLAGS_LOAD_FAILED: $e');
      if (mounted && seq == _seq) setState(() => _failed = true);
    } finally {
      if (mounted && seq == _seq) setState(() => _loading = false);
    }
  }

  // Кетма-кет амалда янги натижа эскисининг орқасида навбат кутмасин.
  void _snack(String t) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(t)));

  String _varietyName(SmPriceFlag f) {
    if (f.varietyId.isEmpty) return '';
    final g = _tx.group(f.groupId);
    for (final v in g?.varieties ?? const <SmVarietyRef>[]) {
      if (v.id == f.varietyId) return localizedName(v.names, 'uz_Cyrl', fallback: v.id);
    }
    return f.varietyId;
  }

  String _title(SmPriceFlag f) =>
      [f.name.isEmpty ? f.productId : f.name, _varietyName(f), smUnitText(f.unit)].where((s) => s.isNotEmpty).join(' · ');

  String _details(SmPriceFlag f) {
    final basis = switch (f.basis) {
      'variety' => 'нав бўйича',
      'group' => 'гуруҳ бўйича',
      _ => '',
    };
    return [
      if (f.regionId.isNotEmpty) _regions[f.regionId] ?? f.regionId,
      ...smPriceFlagMoney(f, smUnitText(f.unit)),
      [basis, if (f.sellers != null) '${f.sellers} сотувчи'].where((s) => s.isNotEmpty).join(', '),
      if (f.firstDay.isNotEmpty) '${smPriceDayText(f.firstDay)} дан',
      f.sellerName,
    ].where((s) => s.isNotEmpty).join(' · ');
  }

  Future<bool> _confirm({required String title, required String body, required String ok}) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const ValueKey('smpc_confirm'),
          title: Text(title),
          content: SizedBox(width: 460, child: Text(body)),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Бекор')),
            FilledButton(key: const ValueKey('smpc_confirm_ok'), onPressed: () => Navigator.of(ctx).pop(true), child: Text(ok)),
          ],
        ),
      ) ==
      true;

  Future<void> _review(SmPriceFlag f, String decision) async {
    if (_busy.contains(f.productId)) return;
    final hide = decision == 'hide';
    final money = smPriceFlagMoney(f, smUnitText(f.unit)).join(' · ');
    final ok = await _confirm(
      title: hide ? 'Таклифни яшириш' : 'Нарх тўғри',
      body: hide
          ? 'Таклиф харидорларга кўринмай қолади ва «Таклифлар» навбатида текширувга тушади. Ҳамкорга «Нарх текширувда» хабари боради.'
          : '${_title(f)}${money.isEmpty ? '' : '\n$money'}\n\nБелги «Кўрилган»га ўтади. Сотувчи нархни ўзгартирса, белги яна очилади.',
      ok: hide ? 'Яшириш' : 'Нарх тўғри',
    );
    if (!ok || !mounted) return;
    setState(() => _busy.add(f.productId));
    var refresh = true;
    try {
      final r = await widget.service.reviewSmPriceFlag(f.productId, decision);
      if (!mounted) return;
      _snack(r['changed'] == false
          ? 'Ўзгариш йўқ'
          : hide
              ? 'Таклиф яширилди ва текширувга юборилди'
              : 'Белгиланди: нарх тўғри');
    } catch (e) {
      debugPrint('[SmPriceControl] SM_PRICE_REVIEW_FAILED ${f.productId} $decision: $e');
      // Белги ёпилган — рўйхат эскирган, янгиланади; бошқа хатода — рўйхат ўзгармаган.
      refresh = smAdminErrorCode(e, const ['FLAG_NOT_ACTIVE']) == 'FLAG_NOT_ACTIVE';
      if (mounted) _snack(smPriceReviewErrorText(e));
    } finally {
      if (mounted) setState(() => _busy.remove(f.productId));
    }
    if (refresh && mounted) await _loadFlags();
  }

  Future<void> _history(SmPriceFlag f) => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const ValueKey('smpc_history'),
          title: Text('Тарих — ${_title(f)}'),
          content: SizedBox(
            width: 460,
            child: f.history.isEmpty
                ? const Text('Тарих йўқ')
                : SingleChildScrollView(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      // Янгиси тепада.
                      for (final (i, e) in f.history.reversed.indexed)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            SizedBox(
                              width: 96,
                              child: Text(smPriceDayText(e.day, withYear: true), style: const TextStyle(color: Colors.black54)),
                            ),
                            Expanded(
                              child: Text(
                                [smPriceEventText(e), if (e.price != null) formatMoney(e.price!)].join(' · '),
                                key: ValueKey('smpc_hist_row_$i'),
                              ),
                            ),
                          ]),
                        ),
                    ]),
                  ),
          ),
          actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Ёпиш'))],
        ),
      );

  Widget _badge(String text, {required Color bg, required Color fg, Key? key}) => Container(
        key: key,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg)),
      );

  String _reviewedAt(int ms) {
    // Тошкент вақти (UTC+5, ёзги вақт йўқ) — админ қурилмаси минтақасига боғлиқ эмас.
    final d = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).add(const Duration(hours: 5));
    String two(int x) => x.toString().padLeft(2, '0');
    return '${two(d.day)}.${two(d.month)}.${d.year}';
  }

  Widget _row(SmPriceFlag f) {
    final busy = _busy.contains(f.productId);
    final id = f.productId;
    final chips = <Widget>[
      if (f.priceHold)
        _badge('Яширилган — нарх сабабли',
            bg: Colors.orange.shade50, fg: Colors.orange.shade900, key: ValueKey('smpc_hold_$id')),
      if (!f.partnerOffer)
        _badge('AVA таклифи', bg: Colors.blueGrey.shade50, fg: Colors.blueGrey.shade700, key: ValueKey('smpc_ava_$id')),
      if (!f.productExists)
        _badge('Таклиф топилмади', bg: Colors.grey.shade200, fg: Colors.black54, key: ValueKey('smpc_gone_$id')),
      if (f.active && f.status != 'open' && f.reviewedAtMs != null)
        Text('Кўрилган: ${_reviewedAt(f.reviewedAtMs!)}', style: const TextStyle(fontSize: 12, color: Colors.black54)),
    ];
    return Container(
      key: ValueKey('smpc_flag_$id'),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFEEEEEE)))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text(_title(f), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
          if (f.pct != null)
            Text('−${smPricePctText(f.pct!)} %',
                key: ValueKey('smpc_pct_$id'),
                style: TextStyle(color: Colors.red.shade700, fontWeight: FontWeight.w800, fontSize: 15)),
        ]),
        const SizedBox(height: 2),
        Text(_details(f), key: ValueKey('smpc_details_$id'), style: const TextStyle(fontSize: 13, color: Colors.black54)),
        if (chips.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: chips),
          ),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (f.active) ...[
            FilledButton.tonal(
              key: ValueKey('smpc_ok_$id'),
              onPressed: busy ? null : () => _review(f, 'ok'),
              child: const Text('Нарх тўғри'),
            ),
            if (f.partnerOffer && !f.priceHold && f.productExists)
              OutlinedButton(
                key: ValueKey('smpc_hide_$id'),
                onPressed: busy ? null : () => _review(f, 'hide'),
                child: const Text('Таклифни яшириш'),
              ),
          ] else
            Text(
              [
                'Ёпилди${f.clearedDay.isEmpty ? '' : ' ${smPriceDayText(f.clearedDay, withYear: true)}'}',
                smPriceClearReasonText(f.clearReason),
              ].where((s) => s.isNotEmpty).join(': '),
              key: ValueKey('smpc_closed_$id'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          TextButton(key: ValueKey('smpc_hist_$id'), onPressed: () => _history(f), child: const Text('Тарих')),
          if (busy) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
      ]),
    );
  }

  Widget _flagsCard() => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Шубҳали арзон нархлар', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  Text('ҳар кеча 02:50', style: TextStyle(color: Colors.black54)),
                ]),
              ),
              IconButton(
                  key: const ValueKey('smpc_refresh'), tooltip: 'Янгилаш', onPressed: _loading ? null : _loadFlags, icon: const Icon(Icons.refresh)),
            ]),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              for (final (v, label) in _views)
                ChoiceChip(
                  key: ValueKey('smpc_view_$v'),
                  label: Text('$label ${_counts[v] ?? 0}'),
                  selected: _view == v,
                  onSelected: (_) {
                    if (_view == v) return;
                    setState(() => _view = v);
                    _loadFlags();
                  },
                ),
            ]),
            if (_view == 'closed')
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('Охирги 30 кун', style: TextStyle(fontSize: 12, color: Colors.black54)),
              ),
            const SizedBox(height: 8),
            if (_loading && _flags.isEmpty)
              const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))
            else if (_failed)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Center(
                  child: TextButton(
                    key: const ValueKey('smpc_retry'),
                    onPressed: _loadFlags,
                    child: const Text('Юклаб бўлмади. Қайта уриниш'),
                  ),
                ),
              )
            else if (_flags.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Center(child: Text(_emptyText[_view] ?? '', key: const ValueKey('smpc_empty'))),
              )
            else ...[
              if (_loading) const LinearProgressIndicator(minHeight: 2),
              ..._flags.map(_row),
              if (_flags.length >= kSmPriceFlagsLimit)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('Биринчи $kSmPriceFlagsLimit таси кўрсатилди', style: TextStyle(fontSize: 12, color: Colors.black54)),
                ),
            ],
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(12),
        children: [
          _flagsCard(),
          const SizedBox(height: 12),
          SmPriceSettingsCard(service: widget.service, taxonomy: _tx),
        ],
      );
}

// ─── Созламалар ──────────────────────────────────────────────────────────────

/// «Созламалар» (settings/sm_price_index): юклаш, клиентда чегара текшируви (ёрдам; сервер қайта текширади), фақат
/// ўзгарган калитларни сақлаш.
class SmPriceSettingsCard extends StatefulWidget {
  const SmPriceSettingsCard({super.key, required this.service, required this.taxonomy});
  final AdminSupermarketService service;
  final SmTaxonomy taxonomy;

  @override
  State<SmPriceSettingsCard> createState() => _SmPriceSettingsCardState();
}

class _SmPriceSettingsCardState extends State<SmPriceSettingsCard> {
  final Map<String, TextEditingController> _ctl = {
    for (final f in kSmPriceIntFields) f.key: TextEditingController(),
  };
  Map<String, dynamic> _base = const {};
  Map<String, dynamic> _defaults = const {};
  List<String> _problems = const [];
  bool _enabled = true;
  List<String> _excl = [];
  final Map<String, String> _serverErr = {};
  String? _exclErr;
  bool _loaded = false;
  bool _loadFailed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Ҳар ўзгаришда текширув ва «Сақлаш» ҳолати янгиланади; сервер хатоси шу майдон таҳрирланганда кетади.
    for (final e in _ctl.entries) {
      e.value.addListener(() {
        _serverErr.remove(e.key);
        if (mounted) setState(() {});
      });
    }
    _load();
  }

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  // Кетма-кет амалда янги натижа эскисининг орқасида навбат кутмасин.
  void _snack(String t) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(t)));

  /// Сервер жавобидан бошланғич қиймат (йўқ калит — сервер сукути `defaults`; у ҳам йўқ — бўш, текширув кўрсатади).
  void _apply(Object? raw) {
    final s = raw is Map ? raw : const {};
    Object? pick(String k) => s.containsKey(k) ? s[k] : _defaults[k];
    final enabled = pick('enabled');
    final excl = pick('excludeGroupIds');
    final exclIds = <String>[if (excl is List) for (final x in excl) if (x is String && x.isNotEmpty) x];
    // enabled йўқ/нотўғри тур — ўчиқ кўрсатилади ва бошланғич ҳам ўчиқ (сақлашда ўзича юборилмайди).
    _enabled = enabled == true;
    _base = {
      'enabled': _enabled,
      for (final f in kSmPriceIntFields) f.key: _intOf(pick(f.key)),
      'excludeGroupIds': exclIds,
    };
    for (final f in kSmPriceIntFields) {
      final v = _base[f.key];
      _ctl[f.key]!.text = v == null ? '' : '$v';
    }
    _excl = List.of(exclIds);
    _serverErr.clear();
    _exclErr = null;
  }

  Future<void> _load() async {
    setState(() => _loadFailed = false);
    try {
      final r = await widget.service.getSmPriceIndexSettings();
      if (!mounted) return;
      setState(() {
        _defaults = r['defaults'] is Map ? Map<String, dynamic>.from(r['defaults'] as Map) : const {};
        _problems = [if (r['problems'] is List) for (final p in r['problems'] as List) '$p'];
        _apply(r['settings']);
        _loaded = true;
      });
    } catch (e) {
      debugPrint('[SmPriceControl] SM_PRICE_SETTINGS_LOAD_FAILED: $e');
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  Map<String, dynamic> _current() => {
        'enabled': _enabled,
        for (final f in kSmPriceIntFields) f.key: int.tryParse(_ctl[f.key]!.text.trim()),
        'excludeGroupIds': _excl,
      };

  String? _fieldError(({String key, String label, int min, int max}) f) =>
      smPriceIntFieldError(_ctl[f.key]!.text, f.min, f.max) ?? _serverErr[f.key];

  bool get _valid => kSmPriceIntFields.every((f) => smPriceIntFieldError(_ctl[f.key]!.text, f.min, f.max) == null);

  Future<void> _save() async {
    if (_busy || !_valid) return;
    final diff = smPriceSettingsDiff(_base, _current());
    if (diff.isEmpty) return _snack('Ўзгариш йўқ');
    setState(() {
      _busy = true;
      _serverErr.clear();
      _exclErr = null;
    });
    try {
      final r = await widget.service.setSmPriceIndexSettings(diff);
      if (!mounted) return;
      setState(() {
        if (r['settings'] is Map) {
          _apply(r['settings']);
        } else {
          _base = {..._base, ...diff};
        }
      });
      _snack(r['changed'] == false ? 'Ўзгариш йўқ' : 'Созламалар сақланди');
    } catch (e) {
      debugPrint('[SmPriceControl] SM_PRICE_SETTINGS_SAVE_FAILED: $e');
      if (!mounted) return;
      if (smAdminErrorCode(e, const ['INVALID_SETTINGS']) == 'INVALID_SETTINGS') {
        final d = e is AdminSupermarketException ? e.details : null;
        final field = '${d?['field'] ?? ''}';
        final unknown = [if (d?['unknown'] is List) for (final x in d!['unknown'] as List) '$x'];
        setState(() {
          if (field == 'excludeGroupIds' || unknown.isNotEmpty) {
            _exclErr = unknown.isEmpty ? 'Гуруҳлар рўйхати нотўғри' : 'Таксономияда йўқ гуруҳлар: ${unknown.join(', ')}';
          } else {
            final f = kSmPriceIntFields.where((x) => x.key == field).firstOrNull;
            if (f != null) _serverErr[f.key] = 'Сервер рад этди: ${f.min}–${f.max} оралиғида бутун сон';
          }
        });
        _snack('Сақланмади — белгиланган майдонни текширинг.');
      } else {
        _snack('Сақлаб бўлмади. Қайта уриниб кўринг.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<(String, String)> _groupOptions() => [
        for (final c in widget.taxonomy.categories)
          for (final g in c.groups) (g.id, '${c.name('uz_Cyrl')} → ${g.name('uz_Cyrl')}'),
      ];

  Future<void> _addGroup() async {
    final free = [for (final o in _groupOptions()) if (!_excl.contains(o.$1)) o];
    final picked = await showDialog<String>(context: context, builder: (_) => _GroupPickerDialog(options: free));
    if (picked == null || !mounted) return;
    setState(() {
      _excl = [..._excl, picked];
      _exclErr = null;
    });
  }

  Widget _intField(({String key, String label, int min, int max}) f) {
    final def = _intOf(_defaults[f.key]);
    return SizedBox(
      width: 230,
      child: TextField(
        key: ValueKey('smpc_set_${f.key}'),
        controller: _ctl[f.key],
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          labelText: f.label,
          helperText: '${f.min}–${f.max}${def == null ? '' : ' · сукут $def'}',
          errorText: _fieldError(f),
          errorMaxLines: 2,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (!_loaded && !_loadFailed) {
      body = const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
    } else if (!_loaded) {
      body = Center(
        child: TextButton(key: const ValueKey('smpc_set_retry'), onPressed: _load, child: const Text('Юклаб бўлмади. Қайта уриниш')),
      );
    } else {
      final cur = _current();
      final dirty = smPriceSettingsDiff(_base, cur).isNotEmpty;
      final ruleChanged = kSmPriceRuleKeys.any((k) => cur[k] != _base[k]);
      body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_problems.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'Сақланган созламада хато бор — сервер сукут қийматни ишлатмоқда: ${_problems.join('; ')}',
              key: const ValueKey('smpc_set_problems'),
              style: TextStyle(color: Colors.orange.shade900, fontSize: 12),
            ),
          ),
        SwitchListTile(
          key: const ValueKey('smpc_set_enabled'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Ҳисоб ёқилган'),
          value: _enabled,
          onChanged: _busy ? null : (v) => setState(() => _enabled = v),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 12, runSpacing: 12, children: [
          for (final f in kSmPriceIntFields)
            if (kSmPriceRuleKeys.contains(f.key)) _intField(f),
        ]),
        const SizedBox(height: 8),
        Container(
          key: const ValueKey('smpc_set_rule_warning'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.amber.shade50,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: ruleChanged ? Colors.orange.shade400 : Colors.amber.shade200),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.warning_amber_rounded, size: 18, color: Colors.orange.shade800),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'Бу қийматлар ўзгарса, эртага «Бугун арзонлашди» бир кун бўш туради.',
                style: TextStyle(fontSize: 12.5, color: Colors.orange.shade900, fontWeight: ruleChanged ? FontWeight.w700 : FontWeight.w500),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 16),
        Wrap(spacing: 12, runSpacing: 12, children: [
          for (final f in kSmPriceIntFields)
            if (!kSmPriceRuleKeys.contains(f.key)) _intField(f),
        ]),
        const Divider(height: 28),
        Row(children: [
          const Expanded(child: Text('Нархи солиштирилмайдиган гуруҳлар', style: TextStyle(fontWeight: FontWeight.w700))),
          TextButton.icon(
            key: const ValueKey('smpc_excl_add'),
            onPressed: _busy ? null : _addGroup,
            icon: const Icon(Icons.add),
            label: const Text('Гуруҳ қўшиш'),
          ),
        ]),
        if (_excl.isEmpty) const Text('Рўйхат бўш', style: TextStyle(color: Colors.black54)),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final id in _excl)
            InputChip(
              key: ValueKey('smpc_excl_$id'),
              label: Text(widget.taxonomy.group(id)?.name('uz_Cyrl') ?? '⚠ $id'),
              onDeleted: _busy ? null : () => setState(() => _excl = [for (final x in _excl) if (x != id) x]),
              deleteButtonTooltipMessage: 'Олиб ташлаш',
            ),
        ]),
        if (_exclErr != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_exclErr!, key: const ValueKey('smpc_excl_error'), style: TextStyle(color: Colors.red.shade700)),
          ),
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text('Гуруҳ қўшилса, унинг эски белгилари кечаси ёпилади.', style: TextStyle(fontSize: 12, color: Colors.black54)),
        ),
        const SizedBox(height: 16),
        FilledButton(
          key: const ValueKey('smpc_set_save'),
          onPressed: _busy || !dirty || !_valid ? null : _save,
          child: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Сақлаш'),
        ),
      ]);
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Созламалар', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 8),
          body,
        ]),
      ),
    );
  }
}

/// Гуруҳ танлаш (қидирув билан): «Категория → Гуруҳ» ёки id бўйича.
class _GroupPickerDialog extends StatefulWidget {
  const _GroupPickerDialog({required this.options});
  final List<(String, String)> options;

  @override
  State<_GroupPickerDialog> createState() => _GroupPickerDialogState();
}

class _GroupPickerDialogState extends State<_GroupPickerDialog> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final list = [
      for (final o in widget.options)
        if (q.isEmpty || o.$2.toLowerCase().contains(q) || o.$1.contains(q)) o,
    ];
    return AlertDialog(
      key: const ValueKey('smpc_group_picker'),
      title: const Text('Гуруҳ қўшиш'),
      content: SizedBox(
        width: 460,
        height: 440,
        child: Column(children: [
          TextField(
            key: const ValueKey('smpc_group_search'),
            autofocus: true,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Қидириш', isDense: true, border: OutlineInputBorder()),
            onChanged: (v) => setState(() => _q = v),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: list.isEmpty
                ? const Center(child: Text('Гуруҳ топилмади'))
                : ListView(children: [
                    for (final o in list)
                      ListTile(
                        key: ValueKey('smpc_group_pick_${o.$1}'),
                        dense: true,
                        title: Text(o.$2),
                        onTap: () => Navigator.of(context).pop(o.$1),
                      ),
                  ]),
          ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Бекор'))],
    );
  }
}
