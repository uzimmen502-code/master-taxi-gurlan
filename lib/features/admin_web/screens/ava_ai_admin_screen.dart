import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/formatters.dart' show canonicalPhoneId;
import '../../ops_report/ops_cost_report_admin_section.dart' show UzCyrlAppLocalizationsDelegate;
import '../services/admin_assistant_service.dart';
import '../services/admin_callable.dart';

// Админ — «AVA AI» созламалари (эга 2026-12-15, С7): суҳбат модели, агент босқичи (off → internal → pilot →
// public), синовчилар, пилот туманлар, кунлик бюджет, нарх қидириш босқичи, кунлик лимитлар. Ёзиш фақат
// callable орқали; экран текширади, тасдиқ сўрайди ва фақат ўзгарган майдонларни юборади.

const kAvaAiAgentStages = ['off', 'internal', 'pilot', 'public'];
const kAvaAiPriceSearchStages = ['off', 'internal', 'public'];

/// OpenAI reasoning даражалари (сервер қийматни ўзи текширади; бошқа қиймат келса рўйхатга қўшилади).
const kAvaAiReasoningEfforts = ['none', 'minimal', 'low', 'medium', 'high'];

final _modelRe = RegExp(r'^[A-Za-z0-9._:-]{1,64}$');
final _districtRe = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
final _intRe = RegExp(r'^\d{1,6}$');
final _usdRe = RegExp(r'^\d{1,6}([.,]\d{1,2})?$');

/// `settings/assistant` нинг админ таҳрирлайдиган қисми. Бюджет — цент (бутун сон, 8-банд); симда USD.
@immutable
class AvaAiSettings {
  const AvaAiSettings({
    this.enabled = false,
    this.model = '',
    this.utilityModel = '',
    this.reasoningEffort = '',
    this.utilityReasoningEffort = '',
    this.agentStage = 'off',
    this.agentTesterIds = const [],
    this.agentPilotDistrictIds = const [],
    this.dailyBudgetCents = 0,
    this.priceSearchStage = 'off',
    this.freeDailyLimit = 0,
    this.proDailyLimit = 0,
  });

  final bool enabled;
  final String model;
  final String utilityModel;
  final String reasoningEffort;
  final String utilityReasoningEffort;
  final String agentStage;
  final List<String> agentTesterIds;
  final List<String> agentPilotDistrictIds;
  final int dailyBudgetCents;
  final String priceSearchStage;
  final int freeDailyLimit;
  final int proDailyLimit;

  static String _s(Object? v) => v is String ? v.trim() : '';
  static int _i(Object? v) => v is num ? v.toInt() : 0;
  static List<String> _l(Object? v) =>
      v is List ? v.map((e) => '$e'.trim()).where((e) => e.isNotEmpty).toList(growable: false) : const [];

  factory AvaAiSettings.fromMap(Map<String, dynamic> m) => AvaAiSettings(
        enabled: m['enabled'] == true,
        model: _s(m['model']),
        utilityModel: _s(m['utilityModel']),
        reasoningEffort: _s(m['reasoningEffort']),
        utilityReasoningEffort: _s(m['utilityReasoningEffort']),
        agentStage: _s(m['agentStage']).isEmpty ? 'off' : _s(m['agentStage']),
        agentTesterIds: _l(m['agentTesterIds']),
        agentPilotDistrictIds: _l(m['agentPilotDistrictIds']),
        dailyBudgetCents: m['dailyBudgetUsd'] is num ? ((m['dailyBudgetUsd'] as num) * 100).round() : 0,
        priceSearchStage: _s(m['priceSearchStage']).isEmpty ? 'off' : _s(m['priceSearchStage']),
        freeDailyLimit: _i(m['freeDailyLimit']),
        proDailyLimit: _i(m['proDailyLimit']),
      );

  /// Симдаги қиймат: бутун доллар — `int`, акс ҳолда 2 хонали каср.
  static num usdWire(int cents) => cents % 100 == 0 ? cents ~/ 100 : cents / 100;

  static String usdText(int cents) {
    final whole = cents ~/ 100;
    final rest = cents % 100;
    return rest == 0 ? '$whole' : '$whole.${rest.toString().padLeft(2, '0')}';
  }

  Map<String, Object> toWire() => {
        'enabled': enabled,
        'model': model,
        'utilityModel': utilityModel,
        'reasoningEffort': reasoningEffort,
        'utilityReasoningEffort': utilityReasoningEffort,
        'agentStage': agentStage,
        'agentTesterIds': agentTesterIds,
        'agentPilotDistrictIds': agentPilotDistrictIds,
        'dailyBudgetUsd': usdWire(dailyBudgetCents),
        'priceSearchStage': priceSearchStage,
        'freeDailyLimit': freeDailyLimit,
        'proDailyLimit': proDailyLimit,
      };

  /// [old] дан фарқ қиладиган майдонлар (рўйхатлар тартибсиз солиштирилади).
  Map<String, Object> changesFrom(AvaAiSettings old) {
    final a = toWire();
    final b = old.toWire();
    bool same(Object x, Object? y) {
      if (x is List && y is List) return setEquals(x.toSet(), y.toSet()) && x.length == y.length;
      return x == y;
    }

    return {for (final e in a.entries) if (!same(e.value, b[e.key])) e.key: e.value};
  }
}

/// Майдон → ёрлиқ калити (тасдиқ ойнасида ҳам).
const kAvaAiFieldLabelKeys = {
  'enabled': 'ai_admin_enabled',
  'model': 'ai_admin_model',
  'utilityModel': 'ai_admin_utility_model',
  'reasoningEffort': 'ai_admin_reasoning',
  'utilityReasoningEffort': 'ai_admin_utility_reasoning',
  'agentStage': 'ai_admin_agent_stage',
  'agentTesterIds': 'ai_admin_testers',
  'agentPilotDistrictIds': 'ai_admin_pilot_districts',
  'dailyBudgetUsd': 'ai_admin_budget',
  'priceSearchStage': 'ai_admin_price_search_stage',
  'freeDailyLimit': 'ai_admin_free_limit',
  'proDailyLimit': 'ai_admin_pro_limit',
};

/// Қатор, вергул ёки нуқтали вергул билан ажратилган қийматлар (рақам ичидаги бўшлиқ сақланади).
List<String> _tokens(String raw) =>
    raw.split(RegExp(r'[\n\r,;]+')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

/// Синовчи телефонлари → канон `998XXXXXXXXX` (такрорсиз). Нотўғриси бўлса — `bad` да.
({List<String> ids, String? bad}) parseAvaAiPhones(String raw) {
  final out = <String>[];
  for (final t in _tokens(raw)) {
    final digits = t.replaceAll(RegExp(r'\D'), '');
    final id = canonicalPhoneId(digits);
    if (t.replaceAll(RegExp(r'[\d+\-() ]'), '').isNotEmpty || !RegExp(r'^998\d{9}$').hasMatch(id)) {
      return (ids: out, bad: t);
    }
    if (!out.contains(id)) out.add(id);
  }
  return (ids: out, bad: null);
}

({List<String> ids, String? bad}) parseAvaAiDistricts(String raw) {
  final out = <String>[];
  for (final t in _tokens(raw)) {
    if (!_districtRe.hasMatch(t)) return (ids: out, bad: t);
    if (!out.contains(t)) out.add(t);
  }
  return (ids: out, bad: null);
}

/// «3», «2.5», «2,50» → цент; нотўғри — `null`.
int? parseAvaAiUsdCents(String raw) {
  final t = raw.trim();
  if (!_usdRe.hasMatch(t)) return null;
  final parts = t.replaceAll(',', '.').split('.');
  final whole = int.parse(parts[0]);
  final frac = parts.length > 1 ? int.parse(parts[1].padRight(2, '0')) : 0;
  return whole * 100 + frac;
}

String _errorCode(Object e) =>
    e is AdminCallableException ? (e.reason.isNotEmpty ? e.reason : e.code) : 'CLIENT_ERROR';

/// Админ панел бўлими: AppLocalizations уланмаган админда матнлар uz_Cyrl (ops_cost_report каби).
class AvaAiAdminSection extends StatelessWidget {
  const AvaAiAdminSection({super.key, this.service});

  final AdminAssistantService? service;

  @override
  Widget build(BuildContext context) => Localizations.override(
        context: context,
        delegates: const [UzCyrlAppLocalizationsDelegate()],
        child: AvaAiAdminScreen(service: service),
      );
}

class AvaAiAdminScreen extends StatefulWidget {
  const AvaAiAdminScreen({super.key, this.service});

  /// Тестда фейк callable билан; сукут — `FirebaseFunctions.instance` (us-central1).
  final AdminAssistantService? service;

  @override
  State<AvaAiAdminScreen> createState() => _AvaAiAdminScreenState();
}

class _AvaAiAdminScreenState extends State<AvaAiAdminScreen> {
  late final AdminAssistantService _svc = widget.service ?? AdminAssistantService();
  final _form = GlobalKey<FormState>();

  AvaAiSettings? _loaded;
  String? _loadError;
  bool _saving = false;

  /// Сервердан янги қийматлар келганда майдонлар қайта қурилади (dropdown initialValue).
  int _rev = 0;

  bool _enabled = false;
  String _reasoning = '';
  String _utilityReasoning = '';
  String _agentStage = 'off';
  String _priceStage = 'off';
  final _model = TextEditingController();
  final _utilityModel = TextEditingController();
  final _testers = TextEditingController();
  final _districts = TextEditingController();
  final _budget = TextEditingController();
  final _freeLimit = TextEditingController();
  final _proLimit = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_model, _utilityModel, _testers, _districts, _budget, _freeLimit, _proLimit]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loadError = null;
      _loaded = null;
    });
    try {
      _apply(AvaAiSettings.fromMap(await _svc.load()));
    } catch (e) {
      debugPrint('[AvaAiAdmin] AI_ADMIN_LOAD_FAILED: ${_errorCode(e)}');
      if (mounted) setState(() => _loadError = _errorCode(e));
    }
  }

  void _apply(AvaAiSettings s) {
    if (!mounted) return;
    setState(() {
      _rev++;
      _loaded = s;
      _enabled = s.enabled;
      _reasoning = s.reasoningEffort;
      _utilityReasoning = s.utilityReasoningEffort;
      _agentStage = s.agentStage;
      _priceStage = s.priceSearchStage;
      _model.text = s.model;
      _utilityModel.text = s.utilityModel;
      _testers.text = s.agentTesterIds.join('\n');
      _districts.text = s.agentPilotDistrictIds.join('\n');
      _budget.text = AvaAiSettings.usdText(s.dailyBudgetCents);
      _freeLimit.text = '${s.freeDailyLimit}';
      _proLimit.text = '${s.proDailyLimit}';
    });
  }

  AvaAiSettings _draft() => AvaAiSettings(
        enabled: _enabled,
        model: _model.text.trim(),
        utilityModel: _utilityModel.text.trim(),
        reasoningEffort: _reasoning,
        utilityReasoningEffort: _utilityReasoning,
        agentStage: _agentStage,
        agentTesterIds: parseAvaAiPhones(_testers.text).ids,
        agentPilotDistrictIds: parseAvaAiDistricts(_districts.text).ids,
        dailyBudgetCents: parseAvaAiUsdCents(_budget.text) ?? 0,
        priceSearchStage: _priceStage,
        freeDailyLimit: int.tryParse(_freeLimit.text.trim()) ?? 0,
        proDailyLimit: int.tryParse(_proLimit.text.trim()) ?? 0,
      );

  String _show(String field, Object? v) {
    if (v is bool) return context.tr(v ? 'ai_admin_on' : 'ai_admin_off');
    if (v is List) return v.isEmpty ? '—' : v.join(', ');
    if (field == 'agentStage' || field == 'priceSearchStage') return context.tr('ai_admin_stage_$v');
    final s = '$v';
    return s.isEmpty ? '—' : s;
  }

  Future<void> _save() async {
    final loaded = _loaded;
    if (loaded == null || _saving) return;
    final messenger = ScaffoldMessenger.of(context);
    if (!(_form.currentState?.validate() ?? false)) {
      messenger.showSnackBar(SnackBar(content: Text(context.tr('ai_admin_fix_errors'))));
      return;
    }
    final changes = _draft().changesFrom(loaded);
    if (changes.isEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(context.tr('ai_admin_no_changes'))));
      return;
    }
    final before = loaded.toWire();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('ai_admin_confirm_title')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final e in changes.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    '${ctx.tr(kAvaAiFieldLabelKeys[e.key]!)}: ${_show(e.key, before[e.key])} → ${_show(e.key, e.value)}',
                    key: ValueKey('ai_admin_change_${e.key}'),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('ai_admin_cancel'))),
          FilledButton(
            key: const ValueKey('ai_admin_confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.tr('ai_admin_confirm_ok')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final savedText = context.tr('ai_admin_saved');
    final failedText = context.tr('ai_admin_save_failed');
    setState(() => _saving = true);
    try {
      final fresh = await _svc.update(changes);
      if (fresh != null) {
        _apply(AvaAiSettings.fromMap(fresh));
      } else {
        _apply(AvaAiSettings.fromMap(await _svc.load()));
      }
      messenger.showSnackBar(SnackBar(content: Text(savedText)));
    } catch (e) {
      debugPrint('[AvaAiAdmin] AI_ADMIN_SAVE_FAILED: ${_errorCode(e)}');
      messenger.showSnackBar(SnackBar(
        key: const ValueKey('ai_admin_save_error'),
        content: Text(failedText.replaceAll('{code}', _errorCode(e))),
      ));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _required(String? v) => (v ?? '').trim().isEmpty ? context.tr('ai_admin_err_required') : null;

  String? _modelCheck(String? v) =>
      _required(v) ?? (_modelRe.hasMatch(v!.trim()) ? null : context.tr('ai_admin_err_model'));

  String? _intCheck(String? v) =>
      _required(v) ?? (_intRe.hasMatch(v!.trim()) ? null : context.tr('ai_admin_err_int'));

  Widget _dropdown(String key, String label, String value, List<String> options, ValueChanged<String> onChanged,
      {String Function(String v)? text}) {
    final items = [...options, if (value.isNotEmpty && !options.contains(value)) value];
    return DropdownButtonFormField<String>(
      key: ValueKey(key),
      initialValue: value.isEmpty ? null : value,
      decoration: InputDecoration(labelText: label),
      items: [for (final o in items) DropdownMenuItem(value: o, child: Text(text?.call(o) ?? o))],
      onChanged: (v) {
        if (v != null) setState(() => onChanged(v));
      },
      validator: (v) => (v ?? '').isEmpty ? context.tr('ai_admin_err_required') : null,
    );
  }

  Widget _section(String titleKey, List<Widget> children) => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(context.tr(titleKey), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
            const SizedBox(height: 8),
            for (final c in children) Padding(padding: const EdgeInsets.only(top: 8), child: c),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final loaded = _loaded;
    Widget body;
    if (_loadError != null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(context.tr('ai_admin_load_failed').replaceAll('{code}', _loadError!),
              key: const ValueKey('ai_admin_load_error')),
          TextButton(onPressed: _load, child: Text(context.tr('ai_admin_reload'))),
        ]),
      );
    } else if (loaded == null) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      String stage(String v) => context.tr('ai_admin_stage_$v');
      body = Form(
        key: _form,
        child: ListView(key: ValueKey('ai_admin_form_$_rev'), padding: const EdgeInsets.all(16), children: [
          _section('ai_admin_section_chat', [
            SwitchListTile(
              key: const ValueKey('ai_admin_enabled'),
              contentPadding: EdgeInsets.zero,
              title: Text(context.tr('ai_admin_enabled')),
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),
            TextFormField(
              key: const ValueKey('ai_admin_model'),
              controller: _model,
              decoration: InputDecoration(labelText: context.tr('ai_admin_model')),
              validator: _modelCheck,
            ),
            _dropdown('ai_admin_reasoning', context.tr('ai_admin_reasoning'), _reasoning, kAvaAiReasoningEfforts,
                (v) => _reasoning = v),
            TextFormField(
              key: const ValueKey('ai_admin_utility_model'),
              controller: _utilityModel,
              decoration: InputDecoration(labelText: context.tr('ai_admin_utility_model')),
              validator: _modelCheck,
            ),
            _dropdown('ai_admin_utility_reasoning', context.tr('ai_admin_utility_reasoning'), _utilityReasoning,
                kAvaAiReasoningEfforts, (v) => _utilityReasoning = v),
          ]),
          _section('ai_admin_section_agent', [
            _dropdown('ai_admin_agent_stage', context.tr('ai_admin_agent_stage'), _agentStage, kAvaAiAgentStages,
                (v) => _agentStage = v,
                text: stage),
            TextFormField(
              key: const ValueKey('ai_admin_testers'),
              controller: _testers,
              minLines: 2,
              maxLines: 6,
              decoration: InputDecoration(labelText: context.tr('ai_admin_testers')),
              validator: (v) {
                final bad = parseAvaAiPhones(v ?? '').bad;
                return bad == null ? null : context.tr('ai_admin_err_phones').replaceAll('{value}', bad);
              },
            ),
            TextFormField(
              key: const ValueKey('ai_admin_pilot_districts'),
              controller: _districts,
              minLines: 2,
              maxLines: 6,
              decoration: InputDecoration(labelText: context.tr('ai_admin_pilot_districts')),
              validator: (v) {
                final bad = parseAvaAiDistricts(v ?? '').bad;
                return bad == null ? null : context.tr('ai_admin_err_districts').replaceAll('{value}', bad);
              },
            ),
            TextFormField(
              key: const ValueKey('ai_admin_budget'),
              controller: _budget,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: context.tr('ai_admin_budget'),
                helperText: context.tr('ai_admin_budget_hint'),
                helperMaxLines: 2,
              ),
              validator: (v) => _required(v) ??
                  (parseAvaAiUsdCents(v!) == null ? context.tr('ai_admin_err_usd') : null),
            ),
          ]),
          _section('ai_admin_section_limits', [
            _dropdown('ai_admin_price_search_stage', context.tr('ai_admin_price_search_stage'), _priceStage,
                kAvaAiPriceSearchStages, (v) => _priceStage = v,
                text: stage),
            TextFormField(
              key: const ValueKey('ai_admin_free_limit'),
              controller: _freeLimit,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(labelText: context.tr('ai_admin_free_limit')),
              validator: _intCheck,
            ),
            TextFormField(
              key: const ValueKey('ai_admin_pro_limit'),
              controller: _proLimit,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(labelText: context.tr('ai_admin_pro_limit')),
              validator: _intCheck,
            ),
          ]),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const ValueKey('ai_admin_save'),
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.save_outlined),
            label: Text(context.tr('ai_admin_save')),
          ),
        ]),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('ai_admin_title')),
        actions: [
          IconButton(
            tooltip: context.tr('ai_admin_reload'),
            onPressed: _saving ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: body,
    );
  }
}
