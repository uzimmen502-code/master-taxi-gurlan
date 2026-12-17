import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../supermarket/widgets/sm_widgets.dart' show smPricePerUnit;
import 'ava_digest_model.dart';

/// «Бугун AVA'да» кўриниши учун тайёр маълумот (ҳисоб — [ava_digest_model.dart] да; бу ерда фақат кўрсатиш).
@immutable
class AvaDigestView {
  const AvaDigestView({
    required this.now,
    required this.day,
    this.firstName = '',
    this.districtLabel = '',
    this.regionLabel = '',
    this.waiting = const [],
    this.news = const [],
    this.prices = const [],
    this.groupNames = const {},
    this.opportunities = const [],
    this.offers = const [],
    this.featured,
    this.loadOther,
  });

  final DateTime now;
  final int day;
  final String firstName;
  final String districtLabel;
  final String regionLabel;
  final List<AvaDigestRow> waiting;
  final List<AvaDigestRow> news;
  final List<AvaDigestPrice> prices;

  /// Гуруҳ id → ном (таксономиядан; номсиз гуруҳ [prices] га тушмайди).
  final Map<String, String> groupNames;
  final List<AvaDigestRow> opportunities;

  /// Кун имконияти: тартибланган рўйхат ва бугунгиси.
  final List<AvaDigestOffer> offers;
  final AvaDigestOffer? featured;

  /// 4-бўлим (фақат тўлиқ экранда; гуруҳ ҳужжатлари шунда ўқилади). `null` — бўлим йўқ.
  final Future<List<({AvaDigestOtherRegion row, String regionName})>> Function()? loadOther;

  bool get hasAnything =>
      waiting.isNotEmpty || news.isNotEmpty || prices.isNotEmpty || opportunities.isNotEmpty || featured != null;
}

/// Ихчам кўринишда ҳар бўлимдан энг кўпи билан.
const kAvaDigestCompactRows = 3;

/// Нарх матн ичида қатор охирида бўлинмасин (2026-12-17 веб текшируви: «14 / 000 сўм», «12 / 000 сўм/кг»):
/// бўшлиқлар узилмас бўшлиққа (U+00A0) алмашади. Фақат сатр ичидаги нархлар учун (ўнг устундаги нарх бўлинмайди).
String avaDigestNoBreak(String s) => s.replaceAll(' ', ' ');

typedef AvaDigestActionRun = void Function(AvaDigestAction action);

/// Сарлавҳа: «Хайрли тонг, <исм>» · туман · сана.
class AvaDigestHeader extends StatelessWidget {
  const AvaDigestHeader({super.key, required this.view, this.trailing});

  final AvaDigestView view;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    final greet = context.tr(avaDigestGreetingKey(view.now));
    final title = view.firstName.isEmpty ? '$greet!' : '$greet, ${view.firstName}!';
    final sub = [
      if (view.districtLabel.isNotEmpty) view.districtLabel,
      formatDateShort(view.now).split(' ').first,
    ].join(' · ');
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(context.tr('digest_title'),
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: t.brandText)),
          const SizedBox(height: 2),
          Text(title,
              key: const ValueKey('digest_greeting'),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: t.ink)),
          Text(sub, style: TextStyle(fontSize: 12.5, color: t.ink2)),
        ]),
      ),
      if (trailing != null) trailing!,
    ]);
  }
}

/// Бўлимлар (ихчам ёки тўлиқ). Бўш бўлим — йўқ. [pricesKey] — «Бугун нима арзон» шу ерга суради.
class AvaDigestSections extends StatelessWidget {
  const AvaDigestSections({super.key, required this.view, required this.onAction, this.full = false, this.pricesKey});

  final AvaDigestView view;
  final AvaDigestActionRun onAction;
  final bool full;
  final GlobalKey? pricesKey;

  List<T> _cap<T>(List<T> l) => full || l.length <= kAvaDigestCompactRows ? l : l.sublist(0, kAvaDigestCompactRows);

  @override
  Widget build(BuildContext context) {
    final v = view;
    final prices = full ? v.prices : v.prices.take(kAvaDigestPricesCard).toList();
    final children = <Widget>[
      if (v.waiting.isNotEmpty) ...[
        _title(context, 'digest_s_waiting', 'digest_sec_waiting'),
        for (final r in _cap(v.waiting)) _rowTile(context, r),
      ],
      if (v.news.isNotEmpty) ...[
        _title(context, 'digest_s_news', 'digest_sec_news'),
        for (final r in _cap(v.news)) _rowTile(context, r),
      ],
      if (prices.isNotEmpty) ...[
        KeyedSubtree(
          key: pricesKey,
          child: _title(
            context,
            v.regionLabel.isEmpty ? 'digest_s_prices_plain' : 'digest_s_prices',
            'digest_sec_prices',
            params: {'region': v.regionLabel},
            sub: context.tr('digest_prices_sub'),
          ),
        ),
        for (final p in prices) _priceTile(context, p),
      ],
      if (full && v.loadOther != null) _OtherRegions(load: v.loadOther!, names: v.groupNames, onAction: onAction),
      if (v.opportunities.isNotEmpty) ...[
        _title(context, 'digest_s_opps', 'digest_sec_opps'),
        for (final r in v.opportunities) _rowTile(context, r),
      ],
      if (v.featured != null) ...[
        _title(context, 'digest_s_tip', 'digest_sec_tip'),
        _offerTile(context, v.featured!, featured: true),
        if (full && v.offers.length > 1) ...[
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 2),
            child: Text(context.tr('digest_tip_more'),
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: context.ava.ink2)),
          ),
          for (final o in v.offers)
            if (o.id != v.featured!.id) _offerTile(context, o),
        ],
      ],
    ];
    if (children.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(context.tr('digest_empty'), key: const ValueKey('digest_empty')),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }

  Widget _title(BuildContext context, String key, String id, {Map<String, String> params = const {}, String? sub}) {
    final t = context.ava;
    return Padding(
      key: ValueKey(id),
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(context.trMsg(key, params: params),
            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: t.ink)),
        if (sub != null) Text(sub, style: TextStyle(fontSize: 11.5, color: t.ink3)),
      ]),
    );
  }

  String _rowText(BuildContext context, AvaDigestRow r) {
    final params = Map<String, String>.from(r.params);
    if (r.kind == AvaDigestRowKind.favoriteDrop) {
      params['old'] = avaDigestNoBreak(formatPrice(int.tryParse(params['old'] ?? '') ?? 0));
      params['new'] = avaDigestNoBreak(formatPrice(int.tryParse(params['new'] ?? '') ?? 0));
    }
    if (r.kind == AvaDigestRowKind.parcelSent || r.kind == AvaDigestRowKind.parcelIncoming) {
      params['status'] = avaDigestParcelStatus(context, params['status'] ?? '');
    }
    return context.trMsg(r.textKey, params: params);
  }

  Widget _rowTile(BuildContext context, AvaDigestRow r) => _Line(
        key: ValueKey('digest_row_${r.id}'),
        text: _rowText(context, r),
        onTap: () => onAction(r.action),
      );

  Widget _priceTile(BuildContext context, AvaDigestPrice p) {
    final t = context.ava;
    final name = view.groupNames[p.row.groupId] ?? '';
    final pct = p.changePercent;
    final change = pct == null || pct == 0 ? '—' : (pct < 0 ? '↓ ${-pct}%' : '↑ $pct%');
    final changeColor = pct == null || pct == 0 ? t.ink3 : (pct < 0 ? const Color(0xFF15803D) : const Color(0xFFB91C1C));
    return InkWell(
      key: ValueKey('digest_price_${p.row.groupId}'),
      onTap: () => onAction(AvaDigestAction.nav('supermarket.group', {'groupId': p.row.groupId})),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: t.ink)),
              if (p.fromViewerDistrict && view.districtLabel.isNotEmpty)
                Text(
                  context.trMsg('digest_from_district', params: {'district': view.districtLabel}),
                  key: ValueKey('digest_from_district_${p.row.groupId}'),
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: t.brandText),
                ),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(smPricePerUnit(context, p.row.price, p.row.unit),
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: t.ink)),
            Text(change, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: changeColor)),
          ]),
        ]),
      ),
    );
  }

  Widget _offerTile(BuildContext context, AvaDigestOffer o, {bool featured = false}) {
    final t = context.ava;
    return Container(
      key: ValueKey('digest_offer_${o.id}'),
      margin: const EdgeInsets.only(top: 6),
      decoration: BoxDecoration(
        color: featured ? t.brandSoft : t.surface2,
        borderRadius: BorderRadius.circular(12),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => onAction(o.action),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(children: [
            Expanded(
              child: Text(context.tr(o.textKey),
                  style: TextStyle(fontSize: 13.5, fontWeight: featured ? FontWeight.w700 : FontWeight.w500, color: t.ink)),
            ),
            Icon(Icons.chevron_right_rounded, color: t.ink3),
          ]),
        ),
      ),
    );
  }
}

/// Жўнатма ҳолати матни: мавжуд `logistics_status_*` калитлари; `problem` — алоҳида.
String avaDigestParcelStatus(BuildContext context, String status) {
  if (status == 'problem') return context.tr('digest_parcel_problem');
  return context.tr('logistics_status_$status').toLowerCase();
}

class _Line extends StatelessWidget {
  const _Line({super.key, required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 6, right: 8),
            child: Container(width: 6, height: 6, decoration: BoxDecoration(color: t.brand, shape: BoxShape.circle)),
          ),
          Expanded(child: Text(text, style: TextStyle(fontSize: 13.5, color: t.ink, height: 1.3))),
          Icon(Icons.chevron_right_rounded, size: 18, color: t.ink3),
        ]),
      ),
    );
  }
}

/// 4-бўлим: «Бошқа вилоятларда энг арзон» + «маълумот учун» изоҳи (харидор фақат ўз вилоятидан буюртма беради).
class _OtherRegions extends StatefulWidget {
  const _OtherRegions({required this.load, required this.names, required this.onAction});

  final Future<List<({AvaDigestOtherRegion row, String regionName})>> Function() load;
  final Map<String, String> names;
  final AvaDigestActionRun onAction;

  @override
  State<_OtherRegions> createState() => _OtherRegionsState();
}

class _OtherRegionsState extends State<_OtherRegions> {
  late final Future<List<({AvaDigestOtherRegion row, String regionName})>> _f = widget.load();

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    return FutureBuilder<List<({AvaDigestOtherRegion row, String regionName})>>(
      future: _f,
      builder: (context, snap) {
        final rows = snap.data ?? const [];
        if (rows.isEmpty) return const SizedBox.shrink();
        return Column(key: const ValueKey('digest_sec_other'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('digest_s_other'), style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: t.ink)),
              Text(context.tr('digest_other_note'), style: TextStyle(fontSize: 11.5, color: t.ink3)),
            ]),
          ),
          for (final x in rows)
            _Line(
              key: ValueKey('digest_other_${x.row.groupId}'),
              text: '${widget.names[x.row.groupId] ?? ''} — ${context.trMsg('digest_other_sub', params: {
                    'own': avaDigestNoBreak(smPricePerUnit(context, x.row.ownPrice, x.row.unit)),
                    'region': x.regionName,
                    'price': avaDigestNoBreak(smPricePerUnit(context, x.row.other.price, x.row.unit)),
                  })}',
              onTap: () => widget.onAction(AvaDigestAction.nav('supermarket.group', {'groupId': x.row.groupId})),
            ),
        ]);
      },
    );
  }
}

/// Карточка («катта» 1–7 кун; «ихчам» Г — 8-кундан): [Барчаси] → тўлиқ экран, [×] — ёпиш.
class AvaDigestCard extends StatelessWidget {
  const AvaDigestCard({
    super.key,
    required this.view,
    required this.mode,
    required this.onAction,
    required this.onAll,
    required this.onClose,
    this.onTour,
  });

  final AvaDigestView view;
  final AvaDigestShow mode;
  final AvaDigestActionRun onAction;
  final VoidCallback onAll;
  final VoidCallback onClose;

  /// Тур тугамаган бўлса — [Иловани таништир] (прототип: «тур 1-куни тугамаса, ичида туради»).
  final VoidCallback? onTour;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    final size = MediaQuery.sizeOf(context);
    final big = mode == AvaDigestShow.big;
    // Ихчам «Г»: ярим экранча; катта: экраннинг 85 % гача.
    final maxH = size.height * (big ? 0.85 : 0.55);
    return Material(
      key: ValueKey(big ? 'digest_card_big' : 'digest_card_compact'),
      color: t.surface,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      elevation: 8,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH, maxWidth: 520),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 6, 0),
            child: AvaDigestHeader(
              view: view,
              trailing: IconButton(
                key: const ValueKey('digest_close'),
                tooltip: context.tr('digest_close'),
                icon: const Icon(Icons.close_rounded),
                onPressed: onClose,
              ),
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: AvaDigestSections(view: view, onAction: onAction, full: false),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Row(children: [
              if (onTour != null)
                TextButton(
                  key: const ValueKey('digest_tour'),
                  onPressed: onTour,
                  child: Text(context.tr('robot_btn_tour')),
                ),
              const Spacer(),
              FilledButton(
                key: const ValueKey('digest_all'),
                style: FilledButton.styleFrom(backgroundColor: t.button, foregroundColor: t.brandInk),
                onPressed: onAll,
                child: Text(context.tr('digest_all')),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Тўлиқ экран (6 бўлим, барча таклифлар, бошқа вилоятлар). [scrollToPrices] — «Бугун нима арзон».
class AvaDigestScreen extends StatefulWidget {
  const AvaDigestScreen({super.key, required this.view, required this.onAction, this.scrollToPrices = false});

  final AvaDigestView view;
  final AvaDigestActionRun onAction;
  final bool scrollToPrices;

  @override
  State<AvaDigestScreen> createState() => _AvaDigestScreenState();
}

class _AvaDigestScreenState extends State<AvaDigestScreen> {
  final _pricesKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.scrollToPrices) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = _pricesKey.currentContext;
        if (c != null && mounted) unawaited(Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 300)));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    return Scaffold(
      key: const ValueKey('digest_screen'),
      backgroundColor: t.bg,
      appBar: AppBar(title: Text(context.tr('digest_title'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          AvaDigestHeader(view: widget.view),
          AvaDigestSections(view: widget.view, onAction: widget.onAction, full: true, pricesKey: _pricesKey),
        ],
      ),
    );
  }
}
