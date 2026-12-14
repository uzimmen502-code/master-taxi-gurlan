// «AVA устамаси» → «Сотувчилар» (эга 2026-12-08): сотувчи даражасидаги устама. Рўйхат (ном + мақом, туман, телефон охири,
// маҳсулот/буюртма сони, ҳолат, устама %), қатор → тафсилот (тўлиқ телефон, СТИР — adminGetSmSeller). Сақлашдан олдин
// таъсир превьюси («N маҳсулотга таъсир қилади · масалан 18 000 → 18 900», юқорига 100 гача). Ҳисоб ва аудит — серверда
// (adminListSmSellers / adminGetSmSeller / adminSetSmMarkup level=seller). Матнлар — ота таб [tr] орқали 3 тилда.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/utils/formatters.dart';
import '../services/admin_supermarket_service.dart';
import 'supermarket_markup_admin_tab.dart' show smMarkupBpsText, smMarkupPercentToBps, smMarkupPreviewPrice;
import 'supermarket_partner_registry_admin.dart' show kSmLegalLabels, smOfferVersionLabel;

/// Сервер `markupPct` (фоиз, сон ёки null) → бутун bps (1 % = 100); нотўғри — null.
int? smSellerPctToBps(Object? pct) => pct is num && pct >= 0 ? (pct * 100).round() : null;

/// bps → сервер `pct` (бутун бўлса — int, акс ҳолда 2 хонали каср): 1500 → 15, 250 → 2.5, null → null.
num? smSellerBpsToPct(int? bps) => bps == null ? null : (bps % 100 == 0 ? bps ~/ 100 : bps / 100);

/// Сотувчи устамаси ўзгарса таъсир қиладиган маҳсулотлар: шу сотувчиники (`products[].sellerKey` = ҳамкор калити,
/// телефон эмас) ва ўз (маҳсулот) устамаси йўқлари. Қаторларда `sellerKey` бўлмаса (эски сервер) — `null` (сон
/// рўйхатдаги `productsCount`дан олинади).
List<Map<String, dynamic>>? smSellerAffectedRows(List<Map<String, dynamic>> rows, String sellerKey) {
  if (sellerKey.isEmpty || !rows.any((r) => r.containsKey('sellerKey'))) return null;
  return [
    for (final r in rows)
      if ('${r['sellerKey'] ?? ''}' == sellerKey && r['markupLevel'] != 'product') r,
  ];
}

/// Экрандаги қатор калити: ҳамкор калити (телефон — `uid` — ҳеч қаерда кўрсатилмайди, фақат сақлашда юборилади).
String _rowKey(Map<String, dynamic> s) => '${s['sellerKey'] ?? ''}';

/// Сервер `status` (ҳамкор ҳужжатидаги хом қиймат: active | suspended | left) → матн калити. 'left' — «Чиқиб кетган»
/// (аввал «Тўхтатилган» кўринарди); қолган номаълум қиймат — аввалгидек «Тўхтатилган».
String smSellerStatusKey(Object? status) => switch ('$status') {
      'active' => 'sellerActive',
      'left' => 'sellerLeft',
      _ => 'sellerSuspended',
    };

class SmMarkupSellersView extends StatefulWidget {
  const SmMarkupSellersView({
    super.key,
    required this.service,
    required this.tr,
    required this.version,
    required this.maxBps,
    required this.rows,
    required this.onSaved,
  });

  final AdminSupermarketService service;
  final String Function(String key, [Map<String, String> args]) tr;

  /// `markup.version` (ота таб юклаган) — сақлашда `expectedVersion`.
  final int version;
  final int maxBps;

  /// `adminGetSmMarkup.products[]` — превью учун (ҳамкор нархи, даража, `sellerKey`).
  final List<Map<String, dynamic>> rows;

  /// Сақлангандан ёки версия тўқнашувидан кейин ота таб қайта юклайди.
  final Future<void> Function() onSaved;

  @override
  State<SmMarkupSellersView> createState() => _SmMarkupSellersViewState();
}

class _SmMarkupSellersViewState extends State<SmMarkupSellersView> {
  final _search = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _sellers = const [];
  String? _cursor;
  bool _loading = true;
  bool _busy = false;
  String? _msg;
  bool _msgError = false;
  int _seq = 0;
  final Map<String, TextEditingController> _edit = {};

  String tr(String k, [Map<String, String> a = const {}]) => widget.tr(k, a);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    for (final c in _edit.values) {
      c.dispose();
    }
    super.dispose();
  }

  List<Map<String, dynamic>> _list(Object? v) => [for (final x in (v is List ? v : const [])) if (x is Map) Map<String, dynamic>.from(x)];

  Future<void> _load({bool more = false}) async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      if (!more) _msg = null;
    });
    try {
      final r = await widget.service.listSmSellers(cursor: more ? _cursor : null, query: _search.text);
      if (!mounted || seq != _seq) return;
      final next = _list(r['sellers']);
      setState(() {
        _sellers = more ? [..._sellers, ...next] : next;
        final c = '${r['nextCursor'] ?? ''}';
        _cursor = c.isEmpty ? null : c;
        if (!more) {
          for (final c in _edit.values) {
            c.dispose();
          }
          _edit.clear();
        }
      });
    } catch (_) {
      if (mounted && seq == _seq) _say(tr('loadFail'), true);
    } finally {
      if (mounted && seq == _seq) setState(() => _loading = false);
    }
  }

  void _say(String m, bool err) => setState(() {
        _msg = m;
        _msgError = err;
      });

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _load);
  }

  int? _savedBps(Map<String, dynamic> s) => smSellerPctToBps(s['markupPct']);

  TextEditingController _ctl(Map<String, dynamic> s) => _edit.putIfAbsent(
      _rowKey(s), () => TextEditingController(text: smMarkupBpsText(_savedBps(s)))..addListener(() => setState(() {})));

  /// Таҳрирдаги қиймат: null — бўш (гуруҳ/категорияга қайтади), -1 — нотўғри.
  int? _cur(Map<String, dynamic> s) {
    final c = _edit[_rowKey(s)];
    return c == null ? _savedBps(s) : smMarkupPercentToBps(c.text, maxBps: widget.maxBps);
  }

  bool _changed(Map<String, dynamic> s) {
    final v = _cur(s);
    return v != -1 && v != _savedBps(s);
  }

  String _money(int v) => '${formatPrice(v)} ${tr('sum')}';

  /// Превью матни: «N маҳсулотга таъсир қилади · масалан 18 000 → 18 900» (ёки олиб ташланганда — гуруҳ/категорияга қайтади).
  String smPreviewText(Map<String, dynamic> s, int? bps) {
    final rows = smSellerAffectedRows(widget.rows, _rowKey(s));
    final n = rows?.length ?? ((s['productsCount'] as num?)?.toInt() ?? 0);
    if (bps == null) return tr('sellerRemoveAffects', {'n': '$n'});
    final head = tr('sellerAffects', {'n': '$n'});
    final sample = rows?.where((r) => ((r['partnerPrice'] as num?)?.toInt() ?? 0) > 0).firstOrNull;
    if (sample == null) return head;
    final p = (sample['partnerPrice'] as num).toInt();
    return '$head · ${tr('sellerExample', {'a': _money(p), 'b': _money(smMarkupPreviewPrice(p, bps))})}';
  }

  Future<void> _save(Map<String, dynamic> s, int? bps) async {
    if (bps == -1) return _say(tr('invalid', {'max': '${widget.maxBps ~/ 100}'}), true);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('smmk_seller_confirm'),
        title: Text(tr('confirmTitle')),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${s['name'] ?? ''} — ${bps == null ? tr('removed') : '${smMarkupBpsText(bps)} %'}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(smPreviewText(s, bps), key: const ValueKey('smmk_seller_preview')),
            const SizedBox(height: 8),
            Text(tr('sellerOrder'), style: const TextStyle(color: Colors.black54, fontSize: 12)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tr('reset'))),
          FilledButton(key: const ValueKey('smmk_seller_confirm_ok'), onPressed: () => Navigator.of(ctx).pop(true), child: Text(tr('confirmOk'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      await widget.service.setSmSellerMarkup(sellerUid: '${s['uid']}', pct: smSellerBpsToPct(bps), expectedVersion: widget.version);
      await widget.onSaved();
      await _load();
      if (mounted) _say(tr('saved'), false);
    } catch (e) {
      final conflict = '$e'.contains('SETTINGS_VERSION_CONFLICT');
      if (conflict) await widget.onSaved();
      if (mounted) _say(tr(conflict ? 'conflict' : 'saveFail'), true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openDetail(Map<String, dynamic> s) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _SellerDetailDialog(
        service: widget.service,
        seller: s,
        tr: widget.tr,
        maxBps: widget.maxBps,
        controller: _ctl(s),
        onSave: (bps) {
          Navigator.of(ctx).pop();
          _save(s, bps);
        },
      ),
    );
  }

  Widget _status(Map<String, dynamic> s) {
    final key = smSellerStatusKey(s['status']);
    final (MaterialColor c, Color fg) = switch (key) {
      'sellerActive' => (Colors.green, Colors.green.shade800),
      'sellerLeft' => (Colors.blueGrey, Colors.blueGrey.shade700),
      _ => (Colors.red, Colors.red.shade700),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(tr(key), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg)),
    );
  }

  Widget _row(Map<String, dynamic> s) {
    final uid = _rowKey(s);
    final c = _ctl(s);
    final bad = _cur(s) == -1;
    final legal = kSmLegalLabels['${s['legalForm'] ?? ''}'] ?? '${s['legalForm'] ?? ''}';
    final district = '${s['districtName'] ?? s['districtId'] ?? ''}';
    return InkWell(
      key: ValueKey('smmk_seller_$uid'),
      onTap: () => _openDetail(s),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFEEEEEE)))),
        child: Row(children: [
          Expanded(
            flex: 4,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${s['name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
              if (legal.isNotEmpty) Text(legal, style: const TextStyle(fontSize: 12, color: Colors.black54)),
            ]),
          ),
          Expanded(flex: 2, child: Text(district, style: const TextStyle(fontSize: 13))),
          SizedBox(width: 80, child: Text('••${s['phoneLast4'] ?? ''}', style: const TextStyle(fontSize: 13))),
          SizedBox(
            width: 90,
            child: Text('${(s['productsCount'] as num?)?.toInt() ?? 0} / ${(s['ordersCount'] as num?)?.toInt() ?? 0}',
                textAlign: TextAlign.center, style: const TextStyle(fontSize: 13)),
          ),
          SizedBox(width: 110, child: Align(alignment: Alignment.centerLeft, child: _status(s))),
          SizedBox(
            width: 92,
            child: TextField(
              key: ValueKey('smmk_seller_pct_$uid'),
              controller: c,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                suffixText: '%',
                hintText: tr('sellerFallback'),
                hintStyle: const TextStyle(fontSize: 11),
                errorText: bad ? '' : null,
                border: const OutlineInputBorder(),
                contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              ),
            ),
          ),
          SizedBox(
            width: 44,
            child: _changed(s)
                ? IconButton(
                    key: ValueKey('smmk_seller_save_$uid'),
                    tooltip: tr('save'),
                    onPressed: _busy ? null : () => _save(s, _cur(s)),
                    icon: const Icon(Icons.save, size: 20, color: Color(0xFF2E7D32)),
                  )
                : const SizedBox.shrink(),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        SizedBox(
          width: 320,
          child: TextField(
            key: const ValueKey('smmk_seller_search'),
            controller: _search,
            onChanged: _onSearch,
            decoration: InputDecoration(
                isDense: true, prefixIcon: const Icon(Icons.search), hintText: tr('sellerSearch'), border: const OutlineInputBorder()),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(tr('sellerOrder'),
              key: const ValueKey('smmk_seller_order'), style: const TextStyle(color: Colors.black54, fontSize: 12.5, fontWeight: FontWeight.w600)),
        ),
      ]),
      if (_msg != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_msg!, key: const ValueKey('smmk_seller_msg'), style: TextStyle(color: _msgError ? Colors.red : const Color(0xFF2E7D32))),
        ),
      const SizedBox(height: 8),
      Container(
        color: const Color(0xFFFAFAFA),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: DefaultTextStyle.merge(
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: Colors.black54),
          child: Row(children: [
            Expanded(flex: 4, child: Text(tr('seller'))),
            Expanded(flex: 2, child: Text(tr('sellerDistrict'))),
            SizedBox(width: 80, child: Text(tr('sellerPhone'))),
            SizedBox(width: 90, child: Text(tr('sellerCounts'), textAlign: TextAlign.center)),
            SizedBox(width: 110, child: Text(tr('sellerStatus'))),
            SizedBox(width: 136, child: Text(tr('markupPct'))),
          ]),
        ),
      ),
      Expanded(
        child: _sellers.isEmpty
            ? Center(child: _loading ? const CircularProgressIndicator() : Text(tr('sellerEmpty')))
            : ListView(key: const ValueKey('smmk_seller_list'), children: [
                ..._sellers.map(_row),
                if (_cursor != null)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Center(
                      child: OutlinedButton(
                        key: const ValueKey('smmk_seller_more'),
                        onPressed: _loading ? null : () => _load(more: true),
                        child: Text(tr('sellerMore')),
                      ),
                    ),
                  ),
              ]),
      ),
    ]);
  }
}

/// Тафсилот: тўлиқ телефон ва СТИР (фақат шу ерда сўралади — adminGetSmSeller), устама майдони, сақлаш.
class _SellerDetailDialog extends StatefulWidget {
  const _SellerDetailDialog({
    required this.service,
    required this.seller,
    required this.tr,
    required this.maxBps,
    required this.controller,
    required this.onSave,
  });

  final AdminSupermarketService service;
  final Map<String, dynamic> seller;
  final String Function(String key, [Map<String, String> args]) tr;
  final int maxBps;
  final TextEditingController controller;
  final ValueChanged<int?> onSave;

  @override
  State<_SellerDetailDialog> createState() => _SellerDetailDialogState();
}

class _SellerDetailDialogState extends State<_SellerDetailDialog> {
  Map<String, dynamic>? _full;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    widget.service.getSmSeller('${widget.seller['uid']}').then(
          (r) => mounted ? setState(() => _full = r) : null,
          onError: (Object e) => mounted ? setState(() => _failed = true) : null,
        );
  }

  Widget _kv(String k, String v, {Key? key, Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 150, child: Text(k, style: const TextStyle(color: Colors.black54))),
          Expanded(child: Text(v, key: key, style: TextStyle(fontWeight: FontWeight.w600, color: color))),
        ]),
      );

  /// «v2» / «v1 (янгиси бор)» — фақат adminGetSmSeller жавобида (рўйхатда йўқ); юкланмоқда — [pending].
  String _offerText(Map<String, dynamic> s, String pending) {
    if (_full == null) return pending;
    final v = smOfferVersionLabel(s['offerAcceptedVersion']);
    if (v.isEmpty) return '—';
    return s['newerOfferAvailable'] == true ? '$v ${widget.tr('sellerOfferNewer')}' : v;
  }

  @override
  Widget build(BuildContext context) {
    final tr = widget.tr;
    final s = {...widget.seller, ...?_full};
    final bps = smMarkupPercentToBps(widget.controller.text, maxBps: widget.maxBps);
    final legal = kSmLegalLabels['${s['legalForm'] ?? ''}'] ?? '${s['legalForm'] ?? ''}';
    final pending = _full == null && !_failed ? '…' : '—';
    return AlertDialog(
      key: const ValueKey('smmk_seller_detail'),
      title: Text('${s['name'] ?? ''}'),
      content: SizedBox(
        width: 480,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _kv(tr('sellerLegal'), legal),
          _kv(tr('sellerDistrict'), '${s['districtName'] ?? s['districtId'] ?? ''}'),
          _kv(tr('sellerPhone'), '${s['phone'] ?? ''}'.isEmpty ? pending : '${s['phone']}', key: const ValueKey('smmk_seller_phone')),
          _kv(tr('sellerStir'), '${s['stir'] ?? ''}'.isEmpty ? pending : '${s['stir']}', key: const ValueKey('smmk_seller_stir')),
          _kv(tr('sellerCounts'), '${(s['productsCount'] as num?)?.toInt() ?? 0} / ${(s['ordersCount'] as num?)?.toInt() ?? 0}'),
          _kv(tr('sellerStatus'), tr(smSellerStatusKey(s['status'])), key: const ValueKey('smmk_seller_status')),
          _kv(tr('sellerOffer'), _offerText(s, pending),
              key: const ValueKey('smmk_seller_offer'), color: s['newerOfferAvailable'] == true ? Colors.orange.shade900 : null),
          if (_failed) Text(tr('loadFail'), style: const TextStyle(color: Colors.red, fontSize: 12)),
          const SizedBox(height: 12),
          Row(children: [
            Text('${tr('markupPct')}  '),
            SizedBox(
              width: 110,
              child: TextField(
                key: const ValueKey('smmk_seller_detail_pct'),
                controller: widget.controller,
                onChanged: (_) => setState(() {}),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  isDense: true,
                  suffixText: '%',
                  hintText: tr('sellerFallback'),
                  errorText: bps == -1 ? '' : null,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
          ]),
          const SizedBox(height: 6),
          Text(tr('sellerOrder'), style: const TextStyle(color: Colors.black54, fontSize: 12)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('sellerClose'))),
        FilledButton(
          key: const ValueKey('smmk_seller_detail_save'),
          onPressed: bps == -1 ? null : () => widget.onSave(bps),
          child: Text(tr('save')),
        ),
      ],
    );
  }
}
