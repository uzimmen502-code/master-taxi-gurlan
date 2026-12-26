import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/utils/formatters.dart';
import '../../car_insurance/car_insurance_service.dart';
import '../services/admin_family_bonus_service.dart';
import '../services/admin_incentives_service.dart';
import '../services/admin_invite_bonus_service.dart';
import '../utils/finance_approval_result.dart' show financeLangKey;
import 'ava_family_bonus_panel.dart';
import 'ava_family_bonus_report_tab.dart';
import 'ava_invite_bonus_panel.dart';
import 'car_insurance_admin_screen.dart';
import 'holiday_admin_screen.dart';
import 'incentive_programs_admin_screen.dart';

/// Админ — «AVA бонус» (эга 2026-11-30: аёллар, машина эгалари ва қариндошларга бериладиган бонуслар битта «AVA бонус»
/// дастурида: битта ном, битта админ экрани, ҳар вилоятга 200 млрд сўмлик битта умумий бюджет).
/// Ёзиш йўллари ўзгармади: рағбат дастурлари, оила бонуслари, машина кампанияси — ўз callable'лари (admin_audit).
/// Эга 2026-12-24: биринчи варақ — янги «Оилавий бонус» (битта версияли созлама); эски дастурлар варақлари
/// аввал берилган бонусларни кўриш/бекор қилиш учун қолади («Эски: …»).
/// Эга 2026-12-25: иккинчи варақ — «Ҳисоботлар» (энг кўп олганлар, кунлик жадвал, шубҳали ҳолатлар); қатор босилса
/// «Эски: дастурлар» варағидаги «Фойдаланувчи» қидируви шу рақам билан очилади.
/// Эга 2026-12-26: учинчи варақ — «Таклиф бонуси» (шахсий ҳавола орқали келган янги фойдаланувчи учун бонус; сумма,
/// чегара ва бюджетларни админ киритади) — эски варақлардан олдин.
class AvaBonusAdminScreen extends StatefulWidget {
  const AvaBonusAdminScreen({super.key, this.familyBonusService, this.inviteBonusService, this.programsBuilder});

  /// Тестда фейк; сукут — [AdminFamilyBonusService].
  final AdminFamilyBonusService? familyBonusService;

  /// Тестда фейк; сукут — [AdminInviteBonusService].
  final AdminInviteBonusService? inviteBonusService;

  /// Фақат тест учун: «Эски: дастурлар» варағи ўрнига (у Firestore оқимларини тўғридан-тўғри очади).
  @visibleForTesting
  final Widget Function(IncentiveUserLookupController lookup)? programsBuilder;

  @override
  State<AvaBonusAdminScreen> createState() => _AvaBonusAdminScreenState();
}

/// «Эски: дастурлар» варағининг тартиб рақами (варақлар рўйхати билан бирга ўзгаради).
const _kProgramsTab = 3;

class _AvaBonusAdminScreenState extends State<AvaBonusAdminScreen> {
  final _lookup = IncentiveUserLookupController();

  @override
  void dispose() {
    _lookup.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 7,
        child: Builder(
          builder: (tabs) => Scaffold(
            appBar: const _Bar(),
            body: TabBarView(children: [
              AvaFamilyBonusPanel(service: widget.familyBonusService),
              AvaFamilyBonusReportTab(
                service: widget.familyBonusService,
                onOpenUser: (phone) {
                  _lookup.open(phone);
                  DefaultTabController.of(tabs).animateTo(_kProgramsTab);
                },
              ),
              AvaInviteBonusPanel(service: widget.inviteBonusService),
              widget.programsBuilder?.call(_lookup) ??
                  IncentiveProgramsAdminScreen(lookup: _lookup, familyBonusService: widget.familyBonusService),
              const FamilyBonusAdminPanel(),
              const _CarTab(),
              const RegionBudgetsPanel(),
            ]),
          ),
        ),
      );
}

class _Bar extends StatelessWidget implements PreferredSizeWidget {
  const _Bar();

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight + kTextTabBarHeight);

  @override
  Widget build(BuildContext context) {
    final lang = financeLangKey(context);
    String t(String k) => familyBonusText(lang, k);
    String old(String k) => '${t('oldPrefix')}: ${t(k)}';
    return AppBar(
      title: const Text('AVA бонус'),
      bottom: TabBar(isScrollable: true, tabs: [
        Tab(key: const ValueKey('ava_bonus_tab_family_bonus'), text: t('title')),
        Tab(key: const ValueKey('ava_bonus_tab_reports'), text: t('tabReports')),
        Tab(key: const ValueKey('ava_bonus_tab_invite_bonus'), text: inviteBonusText(lang, 'title')),
        Tab(key: const ValueKey('ava_bonus_tab_programs'), text: old('oldTabPrograms')),
        Tab(key: const ValueKey('ava_bonus_tab_family'), text: old('oldTabRelatives')),
        Tab(key: const ValueKey('ava_bonus_tab_car'), text: old('oldTabCar')),
        Tab(key: const ValueKey('ava_bonus_tab_regions'), text: old('oldTabRegions')),
      ]),
    );
  }
}

class _CarTab extends StatelessWidget {
  const _CarTab();

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            'Машинани рўйхатга олган одам бирини танлайди: А) AVA бонуси (сукут 100 000 сўм — шина, мой, аккумулятор ва '
            'Супермаркет + саватча) ёки Б) AVA Сервис марказида мой алмаштириш — кейинги суғуртага чегирма '
            '(1 марта 25 %, 2 марта 50 %, 3 марта 75 %, 4 марта 100 %). Бонус вилоят бюджетидан.',
            style: TextStyle(color: Colors.black54),
          ),
        ),
        Expanded(child: InsuranceSettingsAdminTab(service: CarInsuranceService())),
      ]);
}

/// Вилоятлар бўйича: чегара, берилган, қолган; чегарани ўзгартириш (сабаб билан, admin_audit).
class RegionBudgetsPanel extends StatefulWidget {
  const RegionBudgetsPanel({super.key, this.service});

  final AdminIncentivesService? service;

  @override
  State<RegionBudgetsPanel> createState() => _RegionBudgetsPanelState();
}

class _RegionBudgetsPanelState extends State<RegionBudgetsPanel> {
  late final AdminIncentivesService _svc = widget.service ?? AdminIncentivesService();
  ({int defaultBudget, List<RegionBudget> regions})? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final d = await _svc.regionBudgets();
      if (mounted) setState(() => _data = d);
    } catch (e) {
      if (mounted) setState(() => _error = 'Юклаб бўлмади. Қайта уриниб кўринг.');
    }
  }

  Future<void> _edit(String regionKey, int current) async {
    final budget = TextEditingController(text: '$current');
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Бюджет: ${regionKey == '_none' ? 'вилояти номаълум' : regionKey}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            key: const ValueKey('region_budget_amount'),
            controller: budget,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(labelText: 'Чегара, сўм'),
          ),
          TextField(controller: reason, decoration: const InputDecoration(labelText: 'Сабаб (мажбурий)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Бекор')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Сақлаш')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _svc.setRegionBudget(regionKey, int.tryParse(budget.text) ?? 0, reason.text.trim());
      await _load();
    } catch (e) {
      messenger.showSnackBar(const SnackBar(content: Text('Сақлаб бўлмади: чегара берилгандан кам бўлмасин, сабаб ёзилсин.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [Text(_error!), TextButton(onPressed: _load, child: const Text('Қайта уриниш'))]));
    }
    final d = _data;
    if (d == null) return const Center(child: CircularProgressIndicator());
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('Ҳар вилоят учун сукут чегара: ${formatMoney(d.defaultBudget)}. Барча бонуслар (аёллар, машина, қариндош, '
          'турмуш ўртоғи) битта бюджетдан. Ҳали бонус берилмаган вилоят рўйхатда кўринмайди.',
          style: const TextStyle(color: Colors.black54)),
      const SizedBox(height: 8),
      // D6 (эга): янги «Оилавий бонус» вилоят жамига қўшилади (сервер фақат ҳисоблагични оширади), лекин чегарага
      // етганда ўзи тўхтамайди — эски дастурлардан фарқли. 3 тил: варақ ёрлиқлари билан бир хил механизм.
      Text(familyBonusText(financeLangKey(context), 'regionFamilyNote'),
          key: const ValueKey('region_budget_family_note'), style: TextStyle(color: Colors.orange.shade900, fontWeight: FontWeight.w600)),
      const SizedBox(height: 12),
      if (d.regions.isEmpty) const Text('Ҳали бирорта бонус берилмаган.'),
      for (final r in d.regions)
        Card(
          child: ListTile(
            key: ValueKey('region_budget_${r.regionKey}'),
            title: Text(r.regionKey == '_none' ? 'Вилояти номаълум' : r.regionKey),
            subtitle: Text('Берилган: ${formatMoney(r.granted)} (${r.grantedCount} та) · қолган: ${formatMoney(r.left)} · чегара: ${formatMoney(r.budget)}'),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => _edit(r.regionKey, r.budget),
          ),
        ),
    ]);
  }
}
