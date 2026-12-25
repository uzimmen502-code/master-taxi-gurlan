import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/admin_callable.dart';
import '../services/admin_family_network_service.dart';
import '../utils/finance_approval_result.dart' show financeLangKey;
import 'ava_family_bonus_panel.dart' show familyBonusDateTime;

// Админ — «Оила тармоғи: чегаралар» (эга 2026-12-25): оилавий хабарлар кунлик чегараси (§17в) ва альбом расмлари
// чегаралари. ФАҚАТ `limits` таҳрирланади — босқичлар (stages) ва оила тармоғининг бошқа созламаларига бу экран
// тегмайди (улар сервер қайтаргандек айнан қайта юборилади). Сабаб мажбурий (≥3 белги; серверда admin_audit, §41).
// Текширув ва ёзиш — СЕРВЕРда (`adminSetFamilyNetworkSettings`, версия CAS); бу ерда фақат форма (§44).

const _langs = ['uz_Cyrl', 'uz_Latn', 'ru'];
const _kReasonMin = 3;
const _kReasonMax = 300;

const _t = <String, List<String>>{
  // uz_Cyrl, uz_Latn, ru
  'title': ['Оила тармоғи: чегаралар', "Oila tarmog'i: chegaralar", 'Семейная сеть: лимиты'],
  'intro': [
    'Оилавий хабарлар ва альбом расмлари учун чегаралар (серверда текширилади). Бу ерда фақат шу учта чегара ўзгартирилади — оила тармоғининг бошқа созламаларига тегилмайди.',
    "Oilaviy xabarlar va albom rasmlari uchun chegaralar (serverda tekshiriladi). Bu yerda faqat shu uchta chegara o'zgartiriladi — oila tarmog'ining boshqa sozlamalariga tegilmaydi.",
    'Лимиты для семейных сообщений и фото в альбомах (проверяются на сервере). Здесь меняются только эти три лимита — остальные настройки семейной сети не затрагиваются.',
  ],
  'version': ['версия', 'versiya', 'версия'],
  'updated': ['Охирги ўзгариш: {at} · {by}', "Oxirgi o'zgarish: {at} · {by}", 'Последнее изменение: {at} · {by}'],
  'notSaved': [
    'Созлама ҳали сақланмаган — сукут қийматлар кўрсатилмоқда.',
    "Sozlama hali saqlanmagan — sukut qiymatlar ko'rsatilmoqda.",
    'Настройка ещё не сохранена — показаны значения по умолчанию.',
  ],
  'messages': [
    'Бир кишидан кунига янги оилавий хабар, энг кўпи',
    "Bir kishidan kuniga yangi oilaviy xabar, eng ko'pi",
    'Новых семейных сообщений от одного человека в день, максимум',
  ],
  'messagesHint': [
    '{min}–{max}; сукут {def}. Кун — Тошкент вақти бўйича.',
    "{min}–{max}; sukut {def}. Kun — Toshkent vaqti bo'yicha.",
    '{min}–{max}; по умолчанию {def}. День — по времени Ташкента.',
  ],
  'photosMessage': ['Бир альбомга (хабарга) расм, энг кўпи', "Bir albomga (xabarga) rasm, eng ko'pi", 'Фото в одном альбоме (сообщении), максимум'],
  'photosPerson': ['Бир альбомга бир кишидан расм, энг кўпи', "Bir albomga bir kishidan rasm, eng ko'pi", 'Фото от одного человека в одном альбоме, максимум'],
  'rangeHint': ['{min}–{max}; сукут {def}', '{min}–{max}; sukut {def}', '{min}–{max}; по умолчанию {def}'],
  'errRange': ['Бутун сон киритинг: {min}–{max}.', 'Butun son kiriting: {min}–{max}.', 'Введите целое число: {min}–{max}.'],
  'reason': [
    'Ўзгариш сабаби (мажбурий, камида 3 белги)',
    "O'zgarish sababi (majburiy, kamida 3 belgi)",
    'Причина изменения (обязательно, минимум 3 символа)',
  ],
  'save': ['Сақлаш', 'Saqlash', 'Сохранить'],
  'saved': ['Сақланди: версия {v}.', 'Saqlandi: versiya {v}.', 'Сохранено: версия {v}.'],
  'noChange': ['Ўзгариш йўқ.', "O'zgarish yo'q.", 'Изменений нет.'],
  'reload': ['Янгилаш', 'Yangilash', 'Обновить'],
  'loadFail': ['Юклаб бўлмади. Қайта уриниб кўринг.', "Yuklab bo'lmadi. Qayta urinib ko'ring.", 'Не удалось загрузить. Попробуйте ещё раз.'],
  'saveFail': ['Сақлаб бўлмади. Қайта уриниб кўринг.', "Saqlab bo'lmadi. Qayta urinib ko'ring.", 'Не удалось сохранить. Попробуйте ещё раз.'],
  'denied': ['Рухсат йўқ (фақат admin/superadmin).', "Ruxsat yo'q (faqat admin/superadmin).", 'Нет доступа (только admin/superadmin).'],
  'conflict': [
    'Созламани бошқа админ ўзгартирган (ҳозирги версия {v}). «Янгилаш»ни босинг — янги қийматлар юкланади, кейин ўзгаришни қайта киритинг.',
    "Sozlamani boshqa admin o'zgartirgan (hozirgi versiya {v}). «Yangilash»ni bosing — yangi qiymatlar yuklanadi, keyin o'zgarishni qayta kiriting.",
    'Настройку изменил другой админ (текущая версия {v}). Нажмите «Обновить» — загрузятся новые значения, затем внесите изменение заново.',
  ],
  'invalid': ['Сервер қийматларни қабул қилмади: {errors}', 'Server qiymatlarni qabul qilmadi: {errors}', 'Сервер не принял значения: {errors}'],
};

/// Экран матни (тест учун ҳам).
String familyNetworkLimitsText(String lang, String key, [Map<String, String> args = const {}]) {
  var s = (_t[key] ?? [key, key, key])[_langs.contains(lang) ? _langs.indexOf(lang) : 0];
  args.forEach((a, v) => s = s.replaceAll('{$a}', v));
  return s;
}

class FamilyNetworkLimitsAdminScreen extends StatefulWidget {
  const FamilyNetworkLimitsAdminScreen({super.key, this.service, this.initialLang});

  /// Тестда фейк callable билан; сукут — `FirebaseFunctions.instance`.
  final AdminFamilyNetworkService? service;

  /// `uz_Cyrl` / `uz_Latn` / `ru`; берилмаса — экран тили ([financeLangKey]).
  final String? initialLang;

  @override
  State<FamilyNetworkLimitsAdminScreen> createState() => _FamilyNetworkLimitsAdminScreenState();
}

class _FamilyNetworkLimitsAdminScreenState extends State<FamilyNetworkLimitsAdminScreen> {
  late final AdminFamilyNetworkService _svc = widget.service ?? AdminFamilyNetworkService();
  String? _lang;

  FamilyNetworkSettingsState? _state;
  bool _loadFailed = false;
  bool _busy = false;
  bool _conflict = false;
  String? _msg;
  bool _msgError = false;

  late final _ctl = {for (final k in kFamilyNetworkLimitKeys) k: TextEditingController()..addListener(_changed)};
  late final _reason = TextEditingController()..addListener(_changed);

  void _changed() {
    if (mounted) setState(() {});
  }

  String tr(String k, [Map<String, String> args = const {}]) => familyNetworkLimitsText(_lang ?? 'uz_Cyrl', k, args);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _lang ??= widget.initialLang ?? financeLangKey(context);
  }

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    _reason.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loadFailed = false);
    try {
      final s = await _svc.get();
      if (!mounted) return;
      setState(() {
        _state = s;
        _conflict = false;
        for (final k in kFamilyNetworkLimitKeys) {
          _ctl[k]!.text = '${s.limits[k]}';
        }
        _reason.text = '';
      });
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  /// Бўш ёки чегарадан ташқари — null (сақлаш ўчиқ).
  int? _value(String key) {
    final s = _state;
    final v = int.tryParse(_ctl[key]!.text.trim());
    if (s == null || v == null) return null;
    final (min, max) = s.bounds[key]!;
    return v >= min && v <= max ? v : null;
  }

  bool get _reasonOk {
    final n = _reason.text.trim().length;
    return n >= _kReasonMin && n <= _kReasonMax;
  }

  bool get _valid => kFamilyNetworkLimitKeys.every((k) => _value(k) != null);

  void _say(String m, bool err) => setState(() {
        _msg = m;
        _msgError = err;
      });

  Future<void> _save() async {
    final s = _state;
    if (s == null || !_valid || !_reasonOk || _conflict) return;
    final limits = FamilyNetworkLimits(
      messagesPerDayMax: _value('messagesPerDayMax')!,
      photosPerMessage: _value('photosPerMessage')!,
      photosPerPerson: _value('photosPerPerson')!,
    );
    setState(() => _busy = true);
    try {
      final r = await _svc.setLimits(s, limits, reason: _reason.text.trim());
      if (!mounted) return;
      setState(() => _busy = false);
      if (!r.changed) return _say(tr('noChange'), false);
      await _load();
      if (mounted) _say(tr('saved', {'v': '${r.version}'}), false);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      final ex = e is AdminCallableException ? e : null;
      switch (ex?.reason) {
        case 'FAMILY_VERSION_CONFLICT':
          // Админ ёзган қиймат ўчирилмайди: аввал огоҳлантириш, янги қийматлар — «Янгилаш» босилганда.
          setState(() => _conflict = true);
          _say(tr('conflict', {'v': '${adminInt(ex?.details?['version']) ?? '?'}'}), true);
        case 'FAMILY_SETTINGS_INVALID':
          final errs = ex?.details?['errors'];
          _say(tr('invalid', {'errors': errs is List ? errs.join(', ') : ''}), true);
        default:
          final denied = ex != null && (ex.code == 'permission-denied' || ex.code == 'unauthenticated');
          _say(tr(denied ? 'denied' : 'saveFail'), true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _state;
    if (s == null) {
      if (_loadFailed) {
        return Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(tr('loadFail'), key: const ValueKey('fnl_load_error')),
            TextButton(onPressed: _load, child: Text(tr('reload'))),
          ]),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Row(children: [
            Flexible(child: Text(tr('title'), key: const ValueKey('fnl_title'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20))),
            const SizedBox(width: 8),
            Text('(${tr('version')} ${s.version})', key: const ValueKey('fnl_version'), style: const TextStyle(color: Colors.black54)),
            const Spacer(),
            SegmentedButton<String>(
              key: const ValueKey('fnl_lang'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'uz_Cyrl', label: Text('Кир')),
                ButtonSegment(value: 'uz_Latn', label: Text('Lot')),
                ButtonSegment(value: 'ru', label: Text('Рус')),
              ],
              selected: {_lang ?? 'uz_Cyrl'},
              onSelectionChanged: (v) => setState(() => _lang = v.first),
            ),
            const SizedBox(width: 8),
            IconButton(key: const ValueKey('fnl_reload'), tooltip: tr('reload'), onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh)),
          ]),
          const SizedBox(height: 4),
          Text(tr('intro'), style: const TextStyle(color: Colors.black54)),
          if (s.updatedAtMs case final ms?)
            Text(tr('updated', {'at': familyBonusDateTime(ms), 'by': s.updatedBy}), style: const TextStyle(color: Colors.black54, fontSize: 12)),
          if (!s.exists)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(tr('notSaved'), key: const ValueKey('fnl_not_saved'), style: TextStyle(color: Colors.orange.shade900)),
            ),
          if (_msg != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(children: [
                Flexible(
                  child: Text(_msg!,
                      key: const ValueKey('fnl_msg'),
                      style: TextStyle(color: _msgError ? Colors.red.shade700 : Colors.green.shade800, fontWeight: FontWeight.w600)),
                ),
                if (_conflict)
                  TextButton.icon(
                    key: const ValueKey('fnl_conflict_reload'),
                    onPressed: _busy ? null : _load,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: Text(tr('reload')),
                  ),
              ]),
            ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _field(s, 'messagesPerDayMax', 'fnl_messages', tr('messages'), 'messagesHint'),
                const SizedBox(height: 14),
                _field(s, 'photosPerMessage', 'fnl_photos_message', tr('photosMessage'), 'rangeHint'),
                const SizedBox(height: 14),
                _field(s, 'photosPerPerson', 'fnl_photos_person', tr('photosPerson'), 'rangeHint'),
                const Divider(height: 28),
                TextField(
                  key: const ValueKey('fnl_reason'),
                  controller: _reason,
                  enabled: !_busy,
                  maxLength: _kReasonMax,
                  decoration: InputDecoration(labelText: tr('reason'), border: const OutlineInputBorder(), isDense: true),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    key: const ValueKey('fnl_save'),
                    onPressed: !_busy && !_conflict && _valid && _reasonOk ? _save : null,
                    icon: _busy
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.save),
                    label: Text(tr('save')),
                  ),
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _field(FamilyNetworkSettingsState s, String key, String widgetKey, String label, String hintKey) {
    final (min, max) = s.bounds[key]!;
    final args = {'min': '$min', 'max': '$max', 'def': '${s.defaults[key]}'};
    return TextField(
      key: ValueKey(widgetKey),
      controller: _ctl[key],
      enabled: !_busy,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
      decoration: InputDecoration(
        labelText: label,
        helperText: tr(hintKey, args),
        errorText: _value(key) == null ? tr('errRange', args) : null,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
    );
  }
}
