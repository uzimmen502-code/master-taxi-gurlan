import 'package:flutter/material.dart';

import '../../../core/utils/formatters.dart' show formatPrice;
import '../services/admin_family_bonus_service.dart';
import '../utils/finance_approval_result.dart' show financeLangKey;
import 'ava_family_bonus_panel.dart' show familyBonusDateTime, familyBonusText;

/// «AVA бонус» → «Ҳисоботлар» (эга 2026-12-25): энг кўп бонус олганлар, кунлик жадвал ва шубҳали ҳолатлар.
///
/// Фақат ўқиш (`adminGetFamilyBonusReport`, admin + superadmin) — ҳисоб СЕРВЕРда (§44). Ҳар бўлим фақат очилганда
/// (ёки «Янгилаш» босилганда) юкланади — варақ очилиши билан учта сўров кетмайди (§36/§37). Шубҳали ҳолатлар —
/// фақат маълумот: бонусни тўхтатмайди, ҳеч кимни блокламайди. Қатор босилса — [onOpenUser] (рақам «Фойдаланувчи»
/// қидирувида очилади).
class AvaFamilyBonusReportTab extends StatefulWidget {
  const AvaFamilyBonusReportTab({super.key, this.service, this.onOpenUser, this.initialLang});

  final AdminFamilyBonusService? service;
  final ValueChanged<String>? onOpenUser;

  /// `uz_Cyrl` / `uz_Latn` / `ru`; берилмаса — экран тили ([financeLangKey]).
  final String? initialLang;

  @override
  State<AvaFamilyBonusReportTab> createState() => _AvaFamilyBonusReportTabState();
}

const _kFlagsPage = 50;

class _AvaFamilyBonusReportTabState extends State<AvaFamilyBonusReportTab> {
  late final AdminFamilyBonusService _svc = widget.service ?? AdminFamilyBonusService();
  String? _lang;

  List<FamilyBonusTopRow>? _top;
  bool _topLoading = false;
  bool _topFailed = false;

  List<FamilyBonusDayRow>? _days;
  bool _daysLoading = false;
  bool _daysFailed = false;

  List<FamilyBonusFlag>? _flags;
  bool _flagsLoading = false;
  bool _flagsMore = false;
  bool _flagsFailed = false;
  FamilyBonusFlagCursor? _next;
  List<String> _signals = const [];
  String? _signal;

  /// Эски (фильтр алмашгунча юборилган) жавоб янгисини босиб кетмасин.
  int _flagsSeq = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _lang ??= widget.initialLang ?? financeLangKey(context);
  }

  String tr(String k, [Map<String, String> args = const {}]) => familyBonusText(_lang ?? 'uz_Cyrl', k, args);

  /// Луғатда бор бўлса — матн, йўқ бўлса null (номаълум сигнал/тур ўз номи билан кўрсатилади).
  String? _opt(String k) {
    final s = tr(k);
    return s == k ? null : s;
  }

  String _money(int v) => '${formatPrice(v)} ${tr('sum')}';

  Future<void> _loadTop() async {
    setState(() {
      _topLoading = true;
      _topFailed = false;
    });
    try {
      final rows = await _svc.reportTop();
      if (mounted) setState(() => _top = rows);
    } catch (_) {
      if (mounted) setState(() => _topFailed = true);
    } finally {
      if (mounted) setState(() => _topLoading = false);
    }
  }

  Future<void> _loadDaily() async {
    setState(() {
      _daysLoading = true;
      _daysFailed = false;
    });
    try {
      final rows = await _svc.reportDaily();
      if (mounted) setState(() => _days = rows);
    } catch (_) {
      if (mounted) setState(() => _daysFailed = true);
    } finally {
      if (mounted) setState(() => _daysLoading = false);
    }
  }

  Future<void> _loadFlags({bool more = false}) async {
    final seq = ++_flagsSeq;
    final cursor = more ? _next : null;
    setState(() {
      _flagsFailed = false;
      if (more) {
        _flagsMore = true;
      } else {
        _flagsLoading = true;
      }
    });
    try {
      final p = await _svc.reportFlags(limit: _kFlagsPage, cursor: cursor, signal: _signal);
      if (!mounted || seq != _flagsSeq) return;
      setState(() {
        final old = more ? (_flags ?? const <FamilyBonusFlag>[]) : const <FamilyBonusFlag>[];
        final seen = {for (final f in old) f.id};
        _flags = [...old, for (final f in p.flags) if (seen.add(f.id)) f];
        _next = p.nextCursor;
        if (p.signals.isNotEmpty) _signals = p.signals;
        _flagsLoading = false;
        _flagsMore = false;
      });
    } catch (_) {
      if (!mounted || seq != _flagsSeq) return;
      setState(() {
        _flagsLoading = false;
        _flagsMore = false;
        _flagsFailed = true;
      });
    }
  }

  void _pickSignal(String? s) {
    if (_signal == s) return;
    setState(() {
      _signal = s;
      _flags = null;
      _next = null;
    });
    _loadFlags();
  }

  void _openUser(String phone) => widget.onOpenUser?.call(phone);

  static String _dayLabel(String day) =>
      day.length == 8 ? '${day.substring(6, 8)}.${day.substring(4, 6)}.${day.substring(0, 4)}' : day;

  // ── UI ──

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Row(children: [
            Expanded(
              child: Text(tr('tabReports'), key: const ValueKey('fbr_title'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20)),
            ),
            SegmentedButton<String>(
              key: const ValueKey('fbr_lang'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'uz_Cyrl', label: Text('Кир')),
                ButtonSegment(value: 'uz_Latn', label: Text('Lot')),
                ButtonSegment(value: 'ru', label: Text('Рус')),
              ],
              selected: {_lang ?? 'uz_Cyrl'},
              onSelectionChanged: (v) => setState(() => _lang = v.first),
            ),
          ]),
          const SizedBox(height: 4),
          Text(tr('rp_intro'), key: const ValueKey('fbr_intro'), style: const TextStyle(color: Colors.black54)),
          if (widget.onOpenUser != null) Text(tr('rp_tapHint'), style: const TextStyle(color: Colors.black54, fontSize: 12)),
          const SizedBox(height: 12),
          _section(
            id: 'top',
            title: tr('rp_top'),
            icon: Icons.emoji_events_outlined,
            loaded: _top != null,
            loading: _topLoading,
            load: _loadTop,
            children: _topBody(),
          ),
          _section(
            id: 'daily',
            title: tr('rp_daily'),
            icon: Icons.calendar_month_outlined,
            loaded: _days != null,
            loading: _daysLoading,
            load: _loadDaily,
            children: _dailyBody(),
          ),
          _section(
            id: 'flags',
            title: tr('rp_flags'),
            icon: Icons.flag_outlined,
            subtitle: Text(tr('rp_flagsNote'), key: const ValueKey('fbr_flags_note'), style: TextStyle(color: Colors.orange.shade900, fontSize: 12)),
            loaded: _flags != null,
            loading: _flagsLoading || _flagsMore,
            load: _loadFlags,
            children: _flagsBody(),
          ),
        ]),
      ),
    );
  }

  /// Бўлим: сарлавҳа босилганда очилади ва (биринчи марта) юкланади; «Янгилаш» — қайта юклаш.
  Widget _section({
    required String id,
    required String title,
    required IconData icon,
    required bool loaded,
    required bool loading,
    required Future<void> Function() load,
    required List<Widget> children,
    Widget? subtitle,
  }) =>
      Card(
        margin: const EdgeInsets.only(bottom: 12),
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          key: ValueKey('fbr_$id'),
          leading: Icon(icon),
          title: Row(children: [
            Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
            IconButton(
              key: ValueKey('fbr_${id}_refresh'),
              tooltip: tr('reload'),
              onPressed: loading ? null : load,
              icon: const Icon(Icons.refresh, size: 20),
            ),
          ]),
          subtitle: subtitle,
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          onExpansionChanged: (open) {
            if (open && !loaded && !loading) load();
          },
          children: children,
        ),
      );

  Widget _error(String id, VoidCallback retry) => Row(key: ValueKey('fbr_${id}_error'), children: [
        Icon(Icons.error_outline, color: Colors.red.shade700, size: 18),
        const SizedBox(width: 6),
        Flexible(child: Text(tr('loadFail'), style: TextStyle(color: Colors.red.shade700))),
        TextButton(key: ValueKey('fbr_${id}_retry'), onPressed: retry, child: Text(tr('rp_retry'))),
      ]);

  Widget _empty(String id) => Padding(
        key: ValueKey('fbr_${id}_empty'),
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(tr('rp_empty'), style: const TextStyle(color: Colors.black54)),
      );

  String _kind(String key, FamilyBonusKindCounter c) => '${tr(key)}: ${_money(c.grantedAmount)} (${c.grantedCount})';

  List<Widget> _topBody() {
    final rows = _top;
    return [
      if (_topLoading) const LinearProgressIndicator(key: ValueKey('fbr_top_loading')),
      if (_topFailed) _error('top', _loadTop),
      if (rows != null && rows.isEmpty && !_topFailed) _empty('top'),
      if (rows != null)
        for (var i = 0; i < rows.length; i++)
          ListTile(
            key: ValueKey('fbr_top_row_${rows[i].phone}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: SizedBox(width: 32, child: Text('${i + 1}.', textAlign: TextAlign.right)),
            title: Text(
              '${rows[i].phone} · ${_money(rows[i].grantedAmount)} · ${tr('count', {'n': '${rows[i].grantedCount}'})}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text([
              _kind('kind_registration', rows[i].registration),
              _kind('kind_relative', rows[i].relative),
              _kind('kind_car', rows[i].car),
              if (rows[i].lastGrantAtMs case final ms?) '${tr('rp_lastGrant')}: ${familyBonusDateTime(ms)}',
            ].join(' · ')),
            trailing: widget.onOpenUser == null ? null : const Icon(Icons.person_search, size: 20),
            onTap: widget.onOpenUser == null ? null : () => _openUser(rows[i].phone),
          ),
    ];
  }

  /// Сумма (сони); ҳеч нарса бўлмаган кун — «—».
  static String _cell(int amount, [int? count]) {
    if (amount == 0 && (count ?? 0) == 0) return '—';
    return count == null ? formatPrice(amount) : '${formatPrice(amount)} ($count)';
  }

  List<Widget> _dailyBody() {
    final days = _days;
    DataColumn col(String label) => DataColumn(label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)));
    return [
      if (_daysLoading) const LinearProgressIndicator(key: ValueKey('fbr_daily_loading')),
      if (_daysFailed) _error('daily', _loadDaily),
      if (days != null && days.isEmpty && !_daysFailed) _empty('daily'),
      if (days != null && days.isNotEmpty) ...[
        Text(tr('rp_dailyHint'), style: const TextStyle(color: Colors.black54, fontSize: 12)),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            key: const ValueKey('fbr_daily_table'),
            columnSpacing: 22,
            headingRowHeight: 40,
            dataRowMinHeight: 30,
            dataRowMaxHeight: 34,
            columns: [
              col(tr('rp_day')),
              col(tr('cGranted')),
              col(tr('kind_registration')),
              col(tr('kind_relative')),
              col(tr('kind_car')),
              col(tr('cSpent')),
              col(tr('rp_refunded')),
              col(tr('cExpired')),
            ],
            rows: [
              for (final d in days)
                DataRow(cells: [
                  DataCell(Text(_dayLabel(d.day), key: ValueKey('fbr_day_${d.day}'))),
                  DataCell(Text(_cell(d.grantedAmount, d.grantedCount), style: const TextStyle(fontWeight: FontWeight.w600))),
                  DataCell(Text(_cell(d.registration.grantedAmount, d.registration.grantedCount))),
                  DataCell(Text(_cell(d.relative.grantedAmount, d.relative.grantedCount))),
                  DataCell(Text(_cell(d.car.grantedAmount, d.car.grantedCount))),
                  DataCell(Text(_cell(d.spentAmount))),
                  DataCell(Text(_cell(d.refundedAmount))),
                  DataCell(Text(_cell(d.expiredAmount))),
                ]),
            ],
          ),
        ),
      ],
    ];
  }

  List<Widget> _flagsBody() {
    final flags = _flags;
    return [
      Wrap(spacing: 6, runSpacing: 4, children: [
        ChoiceChip(
          key: const ValueKey('fbr_sig_all'),
          label: Text(tr('rp_all')),
          selected: _signal == null,
          onSelected: (_) => _pickSignal(null),
        ),
        for (final s in _signals)
          ChoiceChip(
            key: ValueKey('fbr_sig_$s'),
            label: Text(_opt('sig_$s') ?? s),
            selected: _signal == s,
            onSelected: (_) => _pickSignal(s),
          ),
      ]),
      const SizedBox(height: 6),
      if (_flagsLoading) const LinearProgressIndicator(key: ValueKey('fbr_flags_loading')),
      if (flags != null && flags.isEmpty && !_flagsFailed) _empty('flags'),
      if (flags != null)
        for (final f in flags) _flagRow(f),
      if (_flagsFailed) _error('flags', () => _loadFlags(more: flags != null && flags.isNotEmpty && _next != null)),
      if (flags != null && _next != null && !_flagsFailed)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('fbr_flags_more'),
            onPressed: _flagsMore ? null : () => _loadFlags(more: true),
            icon: _flagsMore
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.expand_more),
            label: Text(tr('rp_more')),
          ),
        ),
    ];
  }

  Widget _flagRow(FamilyBonusFlag f) {
    final primary = f.phone.isNotEmpty ? f.phone : f.otherPhone;
    final other = f.phone.isNotEmpty && f.otherPhone.isNotEmpty && f.otherPhone != f.phone ? f.otherPhone : '';
    final canOpen = widget.onOpenUser != null;
    final facts = [
      [f.phone, f.otherPhone].where((p) => p.isNotEmpty).join(' ↔ '),
      if (f.plateKey.isNotEmpty) tr('rp_plate', {'p': f.plateKey}),
      if (f.bonusKind.isNotEmpty) _opt('kind_${f.bonusKind}') ?? f.bonusKind,
      if (f.count > 0) tr('rp_times', {'n': '${f.count}'}),
      if (f.firstAtMs case final ms?) tr('rp_first', {'at': familyBonusDateTime(ms)}),
      if (f.lastAtMs case final ms?) tr('rp_last', {'at': familyBonusDateTime(ms)}),
    ].where((s) => s.isNotEmpty).join(' · ');
    final hint = _opt('sigx_${f.signal}');
    return ListTile(
      key: ValueKey('fbr_flag_${f.id}'),
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(Icons.flag_outlined, color: Colors.orange.shade800),
      title: Text(_opt('sig_${f.signal}') ?? f.signal, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text([if (hint != null) hint, if (facts.isNotEmpty) facts].join('\n')),
      isThreeLine: hint != null && facts.isNotEmpty,
      trailing: other.isNotEmpty && canOpen
          ? TextButton(key: ValueKey('fbr_flag_${f.id}_other'), onPressed: () => _openUser(other), child: Text(other))
          : null,
      onTap: canOpen && primary.isNotEmpty ? () => _openUser(primary) : null,
    );
  }
}
