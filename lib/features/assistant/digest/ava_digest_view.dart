import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../supermarket/widgets/sm_widgets.dart' show smPricePerUnit, smUnitLabel;
import '../floating/ava_robot.dart' show AvaRobot;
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
    this.dayTip,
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

  /// 2–7-кун: эга хабари ([avaDayTipFor]) — «Кун имконияти» шу (бўлса [featured] ўрнига; янги ойна йўқ).
  final AvaDayTip? dayTip;

  /// 4-бўлим (фақат тўлиқ экранда; гуруҳ ҳужжатлари шунда ўқилади). `null` — бўлим йўқ.
  final Future<List<({AvaDigestOtherRegion row, String regionName})>> Function()? loadOther;

  bool get hasAnything =>
      waiting.isNotEmpty ||
      news.isNotEmpty ||
      prices.isNotEmpty ||
      opportunities.isNotEmpty ||
      featured != null ||
      dayTip != null;

  /// Ихчам «Г» карточкада кўрсатиладиган қисм борми («Кун имконияти» намунада йўқ — фақат тўлиқ экранда).
  bool get hasCompact => waiting.isNotEmpty || news.isNotEmpty || prices.isNotEmpty || opportunities.isNotEmpty;
}

/// Катта карточкада ([AvaDigestSections] `full: false`) ҳар бўлимдан энг кўпи билан. Ихчам «Г» карточканинг ўз
/// чегаралари бор ([kAvaDigestCompactWaiting] ва б.).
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

/// Бўлимлар (ихчам ёки тўлиқ). Бўш бўлим — йўқ. [newsKey] — робот «Ҳудудингиздаги янгиликлар» шу ерга суради.
class AvaDigestSections extends StatelessWidget {
  const AvaDigestSections({super.key, required this.view, required this.onAction, this.full = false, this.newsKey});

  final AvaDigestView view;
  final AvaDigestActionRun onAction;
  final bool full;
  final GlobalKey? newsKey;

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
        KeyedSubtree(key: newsKey, child: _title(context, 'digest_s_news', 'digest_sec_news')),
        for (final r in _cap(v.news)) _rowTile(context, r),
      ],
      if (prices.isNotEmpty) ...[
        _title(
          context,
          v.regionLabel.isEmpty ? 'digest_s_prices_plain' : 'digest_s_prices',
          'digest_sec_prices',
          params: {'region': v.regionLabel},
          sub: context.tr('digest_prices_sub'),
        ),
        for (final p in prices)
          _PriceTile(key: ValueKey('digest_price_${p.row.groupId}'), price: p, view: v, onAction: onAction),
      ],
      if (full && v.loadOther != null) _OtherRegions(load: v.loadOther!, names: v.groupNames, onAction: onAction),
      if (v.opportunities.isNotEmpty) ...[
        _title(context, 'digest_s_opps', 'digest_sec_opps'),
        for (final r in v.opportunities) _rowTile(context, r),
      ],
      if (v.dayTip != null || v.featured != null) ...[
        _title(context, 'digest_s_tip', 'digest_sec_tip'),
        if (v.dayTip != null) _dayTipTile(context, v.dayTip!) else _offerTile(context, v.featured!, featured: true),
        if (full && v.offers.any((o) => o.id != v.featured?.id)) ...[
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 2),
            child: Text(context.tr('digest_tip_more'),
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: context.ava.ink2)),
          ),
          for (final o in v.offers)
            if (o.id != v.featured?.id) _offerTile(context, o),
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

  Widget _rowTile(BuildContext context, AvaDigestRow r) => _Line(
        key: ValueKey('digest_row_${r.id}'),
        text: _avaDigestRowText(context, r),
        onTap: () => onAction(r.action),
      );

  /// 2–7-кун эга хабари: матн ва мавжуд оқимга тугма (намуна `MSG.b`, «Қидириш ›»).
  Widget _dayTipTile(BuildContext context, AvaDayTip tip) {
    final t = context.ava;
    final spec = kAvaDayTips[tip]!;
    return Container(
      key: ValueKey('digest_day_tip_${tip.name}'),
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(color: t.brandSoft, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(context.tr(spec.textKey),
            style: TextStyle(fontSize: 13.5, height: 1.35, fontWeight: FontWeight.w700, color: t.ink)),
        const SizedBox(height: 6),
        OutlinedButton(
          key: const ValueKey('digest_day_tip_go'),
          style: OutlinedButton.styleFrom(
            foregroundColor: t.ink,
            side: BorderSide(color: t.brand),
            visualDensity: VisualDensity.compact,
            textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
          onPressed: () => onAction(spec.action),
          child: Text('${context.tr(spec.buttonKey)} ›'),
        ),
      ]),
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

/// Қатор матни (катта карточка, ихчам карточка ва тўлиқ экран — бир манба).
String _avaDigestRowText(BuildContext context, AvaDigestRow r) {
  final params = Map<String, String>.from(r.params);
  if (r.kind == AvaDigestRowKind.favoriteDrop) {
    params['old'] = avaDigestNoBreak(formatPrice(int.tryParse(params['old'] ?? '') ?? 0));
    params['new'] = avaDigestNoBreak(formatPrice(int.tryParse(params['new'] ?? '') ?? 0));
  }
  if (r.kind == AvaDigestRowKind.parcelSent || r.kind == AvaDigestRowKind.parcelIncoming) {
    params['status'] = avaDigestParcelStatus(context, params['status'] ?? '');
  }
  // S5 робот: исмсиз тугун — қариндошлик номи (`kin_<code>`, сервер коди).
  if ((params['name'] ?? '').isEmpty && (params['code'] ?? '').isNotEmpty) params['name'] = context.tr('kin_${params['code']}');
  return context.trMsg(r.textKey, params: params);
}

/// Бир нечта сон қаторини бир қаторга йиғиш ([AvaDigestRow.shortKey]; «2 та янги бизнес, 12 та эълон»). Биринчи ҳарф
/// бош ҳарф (рус тилида «объявления: 22, …» — кичик ҳарф билан бошланади).
String avaDigestSummaryLine(BuildContext context, Iterable<AvaDigestRow> rows, String separator) {
  final s = [
    for (final r in rows) context.trMsg(r.shortKey.isEmpty ? r.textKey : r.shortKey, params: r.params),
  ].join(separator);
  return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}

/// Нарх қатори. Тўлиқ (катта карточка, тўлиқ экран): ном + «<Туман>дан» | «13 500 сўм/кг» + «↓ 3%».
/// [dense] — ихчам «Г»: бир сатр «Гуруч, кг  Гурландан | 13 500 ↓» (намунадагидек сўмсиз, ўзгариш фақат ўқ билан).
class _PriceTile extends StatelessWidget {
  const _PriceTile({super.key, required this.price, required this.view, required this.onAction, this.dense = false});

  final AvaDigestPrice price;
  final AvaDigestView view;
  final AvaDigestActionRun onAction;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    final p = price;
    final name = view.groupNames[p.row.groupId] ?? '';
    final pct = p.changePercent;
    final changeColor = pct == null || pct == 0 ? t.ink3 : (pct < 0 ? const Color(0xFF15803D) : const Color(0xFFB91C1C));
    final mark = p.fromViewerDistrict && view.districtLabel.isNotEmpty
        ? Text(
            context.trMsg('digest_from_district', params: {'district': view.districtLabel}),
            key: ValueKey('digest_from_district_${p.row.groupId}'),
            maxLines: dense ? 1 : null,
            overflow: dense ? TextOverflow.ellipsis : null,
            style: TextStyle(fontSize: dense ? 12 : 11.5, fontWeight: FontWeight.w700, color: t.brandText),
          )
        : null;
    final Widget body;
    if (dense) {
      final unit = smUnitLabel(context, p.row.unit);
      final arrow = pct == null || pct == 0 ? '' : (pct < 0 ? '↓' : '↑');
      body = Row(children: [
        Expanded(
          child: Row(children: [
            Flexible(
              child: Text(unit.isEmpty ? name : '$name, $unit',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, color: t.ink)),
            ),
            if (mark != null) ...[const SizedBox(width: 8), Flexible(child: mark)],
          ]),
        ),
        const SizedBox(width: 8),
        Text(avaDigestNoBreak(formatPrice(p.row.price)),
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: t.ink)),
        if (arrow.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(arrow,
                key: ValueKey('digest_price_change_${p.row.groupId}'),
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: changeColor)),
          ),
      ]);
    } else {
      final change = pct == null || pct == 0 ? '—' : (pct < 0 ? '↓ ${-pct}%' : '↑ $pct%');
      body = Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: t.ink)),
            if (mark != null) mark,
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(smPricePerUnit(context, p.row.price, p.row.unit),
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: t.ink)),
          Text(change, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: changeColor)),
        ]),
      ]);
    }
    return InkWell(
      onTap: () => onAction(AvaDigestAction.nav('supermarket.group', {'groupId': p.row.groupId})),
      borderRadius: BorderRadius.circular(8),
      child: Padding(padding: EdgeInsets.symmetric(vertical: dense ? 5 : 6), child: body),
    );
  }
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

/// Карточка («катта» 1–7 кун; «ихчам» Г — 8-кундан): [Барчаси] → тўлиқ экран, [×] — ёпиш. Ихчамда [Эртага] ҳам
/// [onClose]: карточка кунига бир марта чиқади (белги кўрсатишдан олдин ёзилади) — ёпилгач эртагача чиқмайди.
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
    if (mode != AvaDigestShow.big) return _AvaDigestCompactCard(card: this);
    final t = context.ava;
    // Катта: экраннинг 85 % гача.
    final maxH = MediaQuery.sizeOf(context).height * 0.85;
    return Material(
      key: const ValueKey('digest_card_big'),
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

/// Ихчам «Г» сарлавҳаси: «Хайрли тонг, <исм> · <туман>» (исм ёки туман йўқ — тушиб қолади).
String avaDigestCompactGreeting(BuildContext context, AvaDigestView v) {
  final greet = context.tr(avaDigestGreetingKey(v.now));
  final head = v.firstName.isEmpty ? greet : '$greet, ${v.firstName}';
  return v.districtLabel.isEmpty ? head : '$head · ${v.districtLabel}';
}

/// Ихчам карточка «Г» (8-кундан; эга маъқуллаган намуна 2026-12-17 — «Г вариантдагидек»): ярим экранча, бир қарашда,
/// одатда айлантирмасдан (кичик экран / катта шрифтда — айланади, кесилмайди). Тартиб: робот + сарлавҳа + [×];
/// «Сизни кутаётганлар» ≤ 2 қатор; «Ҳудуд янгиликлари» БИТТА қатор; «<Вилоят>да бугун энг арзон» 3 нарх (↓/↑,
/// «<Туман>дан»); «Сиз учун имкониятлар» БИТТА қатор (≤ 2 сон); [Барчаси] [Эртага]. Бўш қисм — йўқ; «Кун
/// имконияти» — фақат тўлиқ экранда. Йиғма қаторлар босилса — тўлиқ экран (ҳар сон ўз қатори билан ўша ерда).
class _AvaDigestCompactCard extends StatelessWidget {
  const _AvaDigestCompactCard({required this.card});

  final AvaDigestCard card;

  static IconData _icon(AvaDigestRowKind k) => switch (k) {
        AvaDigestRowKind.favoriteDrop => Icons.trending_down_rounded,
        AvaDigestRowKind.search => Icons.search_rounded,
        AvaDigestRowKind.views => Icons.visibility_outlined,
        AvaDigestRowKind.parcelSent || AvaDigestRowKind.parcelIncoming => Icons.local_shipping_outlined,
        AvaDigestRowKind.birthday => Icons.cake_outlined,
        AvaDigestRowKind.familyEvent => Icons.event_note_outlined,
        _ => Icons.circle_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    final v = card.view;
    final waiting = v.waiting.take(kAvaDigestCompactWaiting).toList();
    final news = avaDigestSummaryLine(context, v.news.take(kAvaDigestCompactNews), ', ');
    final prices = v.prices.take(kAvaDigestPricesCard).toList();
    final opps = avaDigestSummaryLine(context, v.opportunities.take(kAvaDigestCompactOpps), ' · ');
    var first = true;
    Widget sec(String id, String text) {
      final top = first;
      first = false;
      return Container(
        key: ValueKey(id),
        margin: EdgeInsets.only(top: top ? 2 : 8),
        padding: EdgeInsets.only(top: top ? 0 : 8, bottom: 2),
        decoration: top ? null : BoxDecoration(border: Border(top: BorderSide(color: t.line, width: 0.8))),
        child: Text(text, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: t.ink2)),
      );
    }

    final body = <Widget>[
      if (waiting.isNotEmpty) ...[
        sec('digest_sec_waiting', context.tr('digest_s_waiting')),
        for (final r in waiting)
          _CompactLine(
            key: ValueKey('digest_row_${r.id}'),
            icon: _icon(r.kind),
            text: _avaDigestRowText(context, r),
            maxLines: 2,
            onTap: () => card.onAction(r.action),
          ),
      ],
      if (news.isNotEmpty) ...[
        sec('digest_sec_news', context.tr('digest_s_news_compact')),
        _CompactLine(
          key: const ValueKey('digest_news_line'),
          icon: Icons.storefront_outlined,
          text: news,
          maxLines: 1,
          onTap: card.onAll,
        ),
      ],
      if (prices.isNotEmpty) ...[
        sec(
          'digest_sec_prices',
          context.trMsg(v.regionLabel.isEmpty ? 'digest_s_prices_plain' : 'digest_s_prices',
              params: {'region': v.regionLabel}),
        ),
        for (final p in prices)
          _PriceTile(
              key: ValueKey('digest_price_${p.row.groupId}'), price: p, view: v, onAction: card.onAction, dense: true),
      ],
      if (opps.isNotEmpty) ...[
        sec('digest_sec_opps', context.tr('digest_s_opps')),
        _CompactLine(
          key: const ValueKey('digest_opps_line'),
          icon: Icons.work_outline_rounded,
          text: opps,
          maxLines: 1,
          onTap: card.onAll,
        ),
      ],
    ];
    return Material(
      key: const ValueKey('digest_card_compact'),
      color: t.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: t.brand, width: 1.5),
      ),
      clipBehavior: Clip.antiAlias,
      elevation: 8,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8, maxWidth: 520),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 4, 0),
            child: Row(children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: t.brandSoft, shape: BoxShape.circle),
                child: const AvaRobot(size: 24, animate: false, dropShadow: false),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  avaDigestCompactGreeting(context, v),
                  key: const ValueKey('digest_greeting'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: t.ink),
                ),
              ),
              IconButton(
                key: const ValueKey('digest_close'),
                tooltip: context.tr('digest_close'),
                icon: const Icon(Icons.close_rounded),
                onPressed: card.onClose,
              ),
            ]),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
            child: Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              FilledButton(
                key: const ValueKey('digest_all'),
                style: FilledButton.styleFrom(backgroundColor: t.button, foregroundColor: t.brandInk),
                onPressed: card.onAll,
                child: Text(context.tr('digest_all')),
              ),
              OutlinedButton(
                key: const ValueKey('digest_tomorrow'),
                style: OutlinedButton.styleFrom(foregroundColor: t.ink2, side: BorderSide(color: t.line)),
                onPressed: card.onClose,
                child: Text(context.tr('digest_tomorrow')),
              ),
              if (card.onTour != null)
                TextButton(
                  key: const ValueKey('digest_tour'),
                  onPressed: card.onTour,
                  child: Text(context.tr('robot_btn_tour')),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Ихчам карточка қатори: белги + матн ([maxLines] — кесилса «…»).
class _CompactLine extends StatelessWidget {
  const _CompactLine({super.key, required this.icon, required this.text, required this.maxLines, required this.onTap});

  final IconData icon;
  final String text;
  final int maxLines;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 1, right: 8),
            child: Icon(icon, size: 18, color: t.brandText),
          ),
          Expanded(
            child: Text(text,
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: t.ink, height: 1.3)),
          ),
        ]),
      ),
    );
  }
}

/// Тўлиқ экран (6 бўлим, барча таклифлар, бошқа вилоятлар). [scrollToNews] — робот «Ҳудудингиздаги янгиликлар»
/// (туман янгиликлари бўлимига суради; бўлим бўш бўлса — экран бошидан).
class AvaDigestScreen extends StatefulWidget {
  const AvaDigestScreen({super.key, required this.view, required this.onAction, this.scrollToNews = false});

  final AvaDigestView view;
  final AvaDigestActionRun onAction;
  final bool scrollToNews;

  @override
  State<AvaDigestScreen> createState() => _AvaDigestScreenState();
}

class _AvaDigestScreenState extends State<AvaDigestScreen> {
  final _newsKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.scrollToNews) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = _newsKey.currentContext;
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
          AvaDigestSections(view: widget.view, onAction: widget.onAction, full: true, newsKey: _newsKey),
        ],
      ),
    );
  }
}
