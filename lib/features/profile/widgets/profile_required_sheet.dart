import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart' show parseBirthDate;
import '../../../repositories/user_repository.dart';
import '../../onboarding/controllers/onboarding_controller.dart';
import '../../onboarding/widgets/birth_date_input_formatter.dart';
import 'birth_date_required_prompt.dart' show birthDateMissing;

/// Мажбурий «ёш ва жинс» ойнаси (эга 2026-12-17: «ёши ва жинсини киритишни мажбурий қил»).
///
/// Рўйхатдан ўтган фойдаланувчида `users/{id}.birthDate` бўш ЁКИ `gender` белгиланмаган бўлса — бош саҳифа очилганда
/// ёпиб бўлмайдиган варақ («Кейинроқ» йўқ). Меҳмон — ҳеч қачон. Ёзиш — МАВЖУД йўллар: жинс бўш бўлса
/// [UserRepository.updateProfile] (`gender`), сана бўш бўлса [UserRepository.setBirthDateIfEmpty] (rules
/// `ownerBirthDateLockOk`: эгаси фақат бўш санани ёзади). Жинс бор бўлса — кўрсатилади, ўзгармайди (Профилда админ
/// тасдиғи билан, `birthdate_change_requests` kind='gender').
@immutable
class ProfileGateNeed {
  const ProfileGateNeed({required this.birthDate, required this.gender});

  /// Туғилган сана сўралади.
  final bool birthDate;

  /// Жинс сўралади.
  final bool gender;

  bool get any => birthDate || gender;

  static const none = ProfileGateNeed(birthDate: false, gender: false);
  static const both = ProfileGateNeed(birthDate: true, gender: true);

  @override
  bool operator ==(Object other) => other is ProfileGateNeed && other.birthDate == birthDate && other.gender == gender;

  @override
  int get hashCode => Object.hash(birthDate, gender);

  @override
  String toString() => 'ProfileGateNeed(birthDate: $birthDate, gender: $gender)';
}

/// Ойна нимани сўрайди (соф функция — тест учун). Фақат телефон билан рўйхатдан ўтган (≥ 9 рақам) ва `users/{id}`
/// ҳужжати юкланган ([hasUser]) фойдаланувчи; меҳмон ёки ҳужжат йўқ — ҳеч нарса. Сана қоидаси —
/// [birthDateMissing] (бош саҳифа карточкаси ва сервер `birthday_prompt` билан бир хил: `null`/бўш = йўқ).
ProfileGateNeed profileGateNeedFor({
  required bool hasUser,
  required String phoneDigits,
  required Object? birthDate,
  required bool genderSet,
}) {
  if (!hasUser || phoneDigits.length < 9) return ProfileGateNeed.none;
  return ProfileGateNeed(birthDate: birthDateMissing(birthDate), gender: !genderSet);
}

/// Ойна киритмаларини текшириш (соф функция): онбординг қоидаси билан бир хил
/// ([OnboardingController.validateBirthDateRequired]). → l10n калити ёки `null`.
String? validateProfileGateInput({
  required ProfileGateNeed need,
  required String gender,
  required String birthDate,
}) {
  if (need.gender && gender != 'male' && gender != 'female') return 'ob_err_gender';
  if (need.birthDate) return OnboardingController.validateBirthDateRequired(birthDate);
  return null;
}

/// Ойна ёзувлари (тест учун алмаштирилади).
abstract class ProfileGateWriter {
  Future<void> setGender(String uid, String gender);

  /// Сана аллақачон бошқа қиймат билан қулфланган бўлса — `StateError('birth_date_locked')`.
  Future<void> setBirthDate(String uid, String birthDate);
}

/// Мавжуд ёзиш йўллари ([UserRepository]) + қурилмадаги нусха (`user_gender`, `user_birth_date` — бошқа экранлар
/// шуни ўқийди; хатоси — фақат логда).
class RepoProfileGateWriter implements ProfileGateWriter {
  RepoProfileGateWriter(this._repo);

  final UserRepository _repo;

  @override
  Future<void> setGender(String uid, String gender) async {
    await _repo.updateProfile(uid: uid, gender: gender);
    await _savePref('user_gender', gender);
  }

  @override
  Future<void> setBirthDate(String uid, String birthDate) async {
    await _repo.setBirthDateIfEmpty(uid: uid, birthDate: birthDate);
    await _savePref('user_birth_date', birthDate);
  }

  static Future<void> _savePref(String key, String value) async {
    try {
      await (await SharedPreferences.getInstance()).setString(key, value);
    } catch (e) {
      debugPrint('[ProfileGate] PREF_SAVE_FAILED $key: $e');
    }
  }
}

/// Вебдаги кўриш ҳолати (`?ava_preview=gate`) — ҳеч нарса ёзмайди.
class PreviewProfileGateWriter implements ProfileGateWriter {
  const PreviewProfileGateWriter();

  @override
  Future<void> setGender(String uid, String gender) async {}

  @override
  Future<void> setBirthDate(String uid, String birthDate) async {}
}

/// Битта ёзув кутиладиган энг кўп вақт (офлайнда осилиб қолмасин — хато кўрсатилади, қайта уриниш мумкин).
const kProfileGateWriteTimeout = Duration(seconds: 20);

/// Сақлаш: аввал текширув, кейин жинс (керак бўлса), кейин сана (керак бўлса). Сана сервердa аллақачон бор
/// (`birth_date_locked`) — тўлдирилган деб ҳисобланади. Қисман сақланса — қолгани кейинги очилишда яна сўралади
/// (ойна ҳар бир майдонни алоҳида текширади). → l10n калити ёки `null` (сақланди).
Future<String?> saveProfileGate({
  required ProfileGateWriter writer,
  required String uid,
  required ProfileGateNeed need,
  required String gender,
  required String birthDate,
  Duration timeout = kProfileGateWriteTimeout,
}) async {
  final invalid = validateProfileGateInput(need: need, gender: gender, birthDate: birthDate);
  if (invalid != null) return invalid;
  try {
    if (need.gender) await writer.setGender(uid, gender).timeout(timeout);
    if (need.birthDate) {
      try {
        await writer.setBirthDate(uid, birthDate.trim()).timeout(timeout);
      } on StateError catch (e) {
        if (e.message != 'birth_date_locked') rethrow;
        debugPrint('[ProfileGate] BIRTH_DATE_ALREADY_SET');
      }
    }
  } catch (e) {
    debugPrint('[ProfileGate] PROFILE_GATE_SAVE_FAILED: $e');
    return 'pgate_save_failed';
  }
  return null;
}

/// Ёпиб бўлмайдиган варақ: ташқарига босиш, суриш ва «орқага» ёпмайди. `true` — сақланди.
/// [currentGender] — ҳужжатдаги жинс ([ProfileGateNeed.gender] `false` бўлса кўрсатилади, ўзгармайди).
Future<bool> showProfileRequiredSheet(
  BuildContext context, {
  required String uid,
  required ProfileGateNeed need,
  String currentGender = '',
  ProfileGateWriter? writer,
}) async {
  final w = writer ?? RepoProfileGateWriter(UserRepository());
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isDismissible: false,
    enableDrag: false,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.ava.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AvaRadius.sheet))),
    builder: (_) => ProfileRequiredSheet(uid: uid, need: need, currentGender: currentGender, writer: w),
  );
  return saved == true;
}

class ProfileRequiredSheet extends StatefulWidget {
  const ProfileRequiredSheet({
    super.key,
    required this.uid,
    required this.need,
    required this.writer,
    this.currentGender = '',
  });

  final String uid;
  final ProfileGateNeed need;
  final ProfileGateWriter writer;
  final String currentGender;

  static const saveKey = ValueKey('pgate_save');
  static const birthFieldKey = ValueKey('pgate_birth');
  static const errorKey = ValueKey('pgate_error');
  static Key genderKey(String g) => ValueKey('pgate_gender_$g');

  @override
  State<ProfileRequiredSheet> createState() => _ProfileRequiredSheetState();
}

class _ProfileRequiredSheetState extends State<ProfileRequiredSheet> {
  final _birth = TextEditingController();
  late String _gender = widget.need.gender ? '' : widget.currentGender;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _birth.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final initial = parseBirthDate(_birth.text) ?? DateTime(now.year - 25);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isAfter(now) ? now : initial,
      firstDate: DateTime(1900),
      lastDate: now,
      helpText: context.tr('ob_birth_picker'),
    );
    if (picked == null || !mounted) return;
    String two(int n) => n.toString().padLeft(2, '0');
    setState(() {
      _birth.text = '${two(picked.day)}.${two(picked.month)}.${picked.year}';
      _error = null;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final err = await saveProfileGate(
      writer: widget.writer,
      uid: widget.uid,
      need: widget.need,
      gender: _gender,
      birthDate: _birth.text,
    );
    if (!mounted) return;
    if (err == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _saving = false;
      _error = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final need = widget.need;
    final labelStyle = TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.ink2);
    Widget pill(String value, String emoji, String labelKey) {
      final on = _gender == value;
      final enabled = need.gender && !_saving;
      return Expanded(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: ProfileRequiredSheet.genderKey(value),
            borderRadius: BorderRadius.circular(999),
            onTap: enabled
                ? () => setState(() {
                      _gender = value;
                      _error = null;
                    })
                : null,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: on ? AvaLight.brandSoft : AvaLight.chip,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: on ? AvaLight.brand : Colors.transparent, width: 1.5),
              ),
              child: Column(children: [
                Text(emoji, style: const TextStyle(fontSize: 22)),
                const SizedBox(height: 2),
                Text(
                  context.tr(labelKey),
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                    color: on || need.gender ? c.ink : c.ink2,
                  ),
                ),
              ]),
            ),
          ),
        ),
      );
    }

    return PopScope(
      // Эга 2026-12-17: ёпиб бўлмайди — «орқага» ҳам ёпмайди.
      canPop: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
          child: Column(
            key: const ValueKey('pgate_sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.tr('pgate_title'),
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: c.ink),
              ),
              const SizedBox(height: 6),
              Text(context.tr('pgate_body'), style: TextStyle(fontSize: 14, height: 1.4, color: c.ink2)),
              const SizedBox(height: 16),
              Text(context.tr('ob_gender_label'), style: labelStyle),
              const SizedBox(height: 8),
              Row(children: [
                pill('male', '👨', 'gender_male'),
                const SizedBox(width: 10),
                pill('female', '👩', 'gender_female'),
              ]),
              if (!need.gender) ...[
                const SizedBox(height: 6),
                Text(
                  context.tr('pgate_gender_locked'),
                  key: const ValueKey('pgate_gender_locked'),
                  style: TextStyle(fontSize: 12, color: c.ink2),
                ),
              ],
              if (need.birthDate) ...[
                const SizedBox(height: 16),
                Text(context.tr('ob_birth_enter'), style: labelStyle),
                const SizedBox(height: 8),
                TextField(
                  key: ProfileRequiredSheet.birthFieldKey,
                  controller: _birth,
                  enabled: !_saving,
                  keyboardType: TextInputType.number,
                  inputFormatters: [BirthDateInputFormatter()],
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.ink),
                  decoration: InputDecoration(
                    hintText: context.tr('ob_birth_input_hint'),
                    prefixIcon: Icon(Icons.cake_outlined, color: c.ink2),
                    suffixIcon: IconButton(
                      key: const ValueKey('pgate_calendar'),
                      tooltip: context.tr('ob_birth_calendar'),
                      icon: const Icon(Icons.calendar_month_rounded),
                      onPressed: _saving ? null : _pickDate,
                    ),
                    filled: true,
                    fillColor: AvaLight.chip,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  ),
                ),
                const SizedBox(height: 8),
                Text(context.tr('ob_birth_benefit'), style: TextStyle(fontSize: 12.5, height: 1.35, color: c.ink2)),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  context.tr(_error!),
                  key: ProfileRequiredSheet.errorKey,
                  style: const TextStyle(fontSize: 13, color: AvaLight.danger, fontWeight: FontWeight.w600),
                ),
              ],
              const SizedBox(height: 18),
              FilledButton(
                key: ProfileRequiredSheet.saveKey,
                onPressed: _saving ? null : _save,
                style: FilledButton.styleFrom(
                  backgroundColor: AvaLight.button,
                  foregroundColor: AvaLight.brandInk,
                  minimumSize: const Size.fromHeight(48),
                ),
                child: _saving
                    ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.2))
                    : Text(context.tr('save'), style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
