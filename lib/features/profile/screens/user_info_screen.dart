import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/widgets/birth_date_important_notice.dart';
import '../../../l10n/app_localizations.dart';
import '../controllers/profile_controller.dart';
import '../widgets/language_settings_tile.dart';
import 'address_edit_screen.dart';
import '../../../core/theme/app_theme.dart';
import '../../../repositories/driver_repository.dart';
import '../../../repositories/user_repository.dart';
import '../../../services/location_service.dart';

/// [UserInfoScreen] ни профил ташқарисидан очиш (эга 2026-11-27: бош саҳифа «Туғилган кунингизни
/// киритинг» карточкаси). Профил экранидаги ўша [ProfileController] (ўша репозиторийлар) яратилиб
/// юкланади; туғилган сана шу экрандаги мавжуд йўл билан сақланади (`saveBirthDateOrRequest`).
Future<void> openUserInfoScreen(BuildContext context) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ChangeNotifierProvider<ProfileController>(
        create: (ctx) => ProfileController(
          driverRepo: ctx.read<DriverRepository>(),
          userRepo: ctx.read<UserRepository>(),
          locationService: ctx.read<LocationService>(),
        )..load(),
        child: const UserInfoScreen(),
      ),
    ),
  );
}

/// Фойдаланувчи маълумотлари — исм/жинс/роль/манзил.
///
/// Profile экранидан "Фойдаланувчи маълумотлари" картаси орқали очилади.
/// Эски ProfileScreen'нинг info section'и бу йерга кўчирилди.
class UserInfoScreen extends StatefulWidget {
  const UserInfoScreen({super.key});

  @override
  State<UserInfoScreen> createState() => _UserInfoScreenState();
}

class _UserInfoScreenState extends State<UserInfoScreen> {

  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _birthDateCtrl = TextEditingController();

  bool _primed = false;
  bool _editing = false;
  bool _saving = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _birthDateCtrl.dispose();
    super.dispose();
  }

  void _prime(ProfileController c) {
    if (_primed) return;
    _nameCtrl.text = c.name;
    _phoneCtrl.text = c.phone;
    _birthDateCtrl.text = c.birthDate;
    _primed = true;
  }

  String _formatBirthDate(DateTime value) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(value.day)}.${two(value.month)}.${value.year}';
  }

  DateTime? _parseBirthDate(String value) {
    // Ikkala formatni ham qo'llaydi: `DD.MM.YYYY` va eski `YYYY-MM-DD`.
    final dot = RegExp(r'^(\d{1,2})\.(\d{1,2})\.(\d{4})$').firstMatch(value);
    if (dot != null) {
      final d = int.tryParse(dot.group(1)!);
      final mo = int.tryParse(dot.group(2)!);
      final y = int.tryParse(dot.group(3)!);
      if (y == null || mo == null || d == null) return null;
      try {
        final parsed = DateTime(y, mo, d);
        if (parsed.year != y || parsed.month != mo || parsed.day != d) {
          return null;
        }
        return parsed;
      } catch (_) {
        return null;
      }
    }
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
    if (m == null) return null;
    final y = int.tryParse(m.group(1)!);
    final mo = int.tryParse(m.group(2)!);
    final d = int.tryParse(m.group(3)!);
    if (y == null || mo == null || d == null) return null;
    try {
      final parsed = DateTime(y, mo, d);
      if (parsed.year != y || parsed.month != mo || parsed.day != d) {
        return null;
      }
      return parsed;
    } catch (_) {
      return null;
    }
  }

  Future<void> _pickBirthDate(ProfileController c) async {
    // Сана ҳали киритилмаган фойдаланувчи — календардан олдин «Муҳим эслатма!» (эга 2026-12-25; бир марта).
    if (c.birthDate.trim().isEmpty) {
      final pending = await birthDateNoticePending();
      if (!mounted) return;
      if (pending) {
        await showBirthDateImportantNotice(context);
        if (!mounted) return;
      }
    }
    final loc = AppLocalizations.of(context)!;
    final now = DateTime.now();
    final initial = _parseBirthDate(c.birthDate) ?? DateTime(now.year - 25);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1920),
      lastDate: now,
      helpText: loc.translate('profile_birth_date_picker_help'),
      cancelText: loc.translate('cancel'),
      confirmText: loc.translate('profile_birth_date_picker_confirm'),
    );
    if (picked == null || !mounted) return;

    final formatted = _formatBirthDate(picked);
    final ok = await c.saveBirthDateOrRequest(formatted);
    if (!mounted) return;
    if (ok && c.birthDate == formatted) {
      _birthDateCtrl.text = formatted;
    }
    final err = c.consumeError();
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.trMsg(err)), backgroundColor: Colors.red),
      );
      return;
    }
    final msg = c.consumeSuccess();
    if (msg != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.trMsg(msg),
            style: const TextStyle(color: AppColors.onPrimary),
          ),
          backgroundColor: AppColors.button,
        ),
      );
    }
  }

  Future<void> _requestGenderChange() async {
    final c = context.read<ProfileController>();
    final loc = AppLocalizations.of(context)!;
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(loc.translate('prof_gender_change_title')),
        content: Text(loc.translate('prof_gender_change_body')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(loc.translate('cancel')),
          ),
          for (final g in const ['male', 'female'])
            if (g != c.gender)
              FilledButton(
                key: ValueKey('prof_gender_pick_$g'),
                onPressed: () => Navigator.pop(ctx, g),
                child: Text(loc.translate(g)),
              ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    await c.requestGenderChange(picked);
    if (!mounted) return;
    final err = c.consumeError();
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.trMsg(err)), backgroundColor: Colors.red),
      );
      return;
    }
    final msg = c.consumeSuccess();
    if (msg != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.trMsg(msg), style: const TextStyle(color: AppColors.onPrimary)),
          backgroundColor: AppColors.button,
        ),
      );
    }
  }

  Future<void> _save() async {
    final c = context.read<ProfileController>();
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final ok = await c.save(
      newName: _nameCtrl.text,
      newPhone: _phoneCtrl.text,
      newAddress: c.address,
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      _editing = false;
    });
    if (ok) {
      _phoneCtrl.text = c.phone;
      final loc = AppLocalizations.of(context)!;
      messenger.showSnackBar(SnackBar(
        content: Text(
          loc.translate('saved'),
          style: const TextStyle(color: AppColors.onPrimary),
        ),
        backgroundColor: AppColors.button,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final c = context.watch<ProfileController>();
    _prime(c);

    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(
        title: Text(
          loc.translate('profile_user_info_title'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        titleSpacing: 0,
        backgroundColor: AppColors.appBar,
        foregroundColor: AppColors.onPrimary,
        actions: [
          if (!_editing)
            IconButton(
              icon: const Icon(Icons.edit, color: AppColors.onPrimary),
              tooltip: loc.translate('save'),
              onPressed: () => setState(() => _editing = true),
            )
          else ...[
            // Edit режимида иккита текстли тугма — экранда тор бўлиб қолмасин
            // деб иконкалaштирилди (бутун жой эгaллaмaйди).
            IconButton(
              icon: Icon(Icons.close, color: AppColors.onPrimary.withValues(alpha: 0.7)),
              tooltip: loc.translate('cancel'),
              onPressed: () {
                _nameCtrl.text = c.name;
                _phoneCtrl.text = c.phone;
                setState(() => _editing = false);
              },
            ),
            IconButton(
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: AppColors.onPrimary),
                    )
                  : const Icon(Icons.check, color: AppColors.onPrimary),
              tooltip: loc.translate('save'),
              onPressed: _saving ? null : _save,
            ),
          ],
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withValues(alpha: 0.07),
                  blurRadius: 12,
                  offset: const Offset(0, 4)),
            ],
          ),
          child: Column(children: [
            _row(
              icon: Icons.person_outline,
              label: loc.translate('name'),
              child: _editing
                  ? _input(_nameCtrl, loc.translate('enter_name'),
                      TextInputType.name)
                  : Text(c.name.isEmpty ? '—' : c.name,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w500)),
            ),
            const Divider(height: 24),
            _row(
              icon: Icons.phone_outlined,
              label: loc.translate('phone'),
              child: _editing
                  ? _input(
                      _phoneCtrl,
                      loc.translate('enter_phone'),
                      TextInputType.phone,
                      formatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[\d\+\s]')),
                      ],
                    )
                  : Text(c.phone.isEmpty ? '—' : c.phone,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w500)),
            ),
            const Divider(height: 24),
            _row(
              icon: Icons.person,
              label: loc.translate('gender'),
              // Жинс рўйхатдан ўтишда бир марта; ўзгартириш — админ тасдиғи учун сўров (эга 2026-11-03).
              child: Row(children: [
                Expanded(
                  child: Text(
                      c.gender == 'female'
                          ? loc.translate('female')
                          : loc.translate('male'),
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w500)),
                ),
                if (_editing)
                  TextButton(
                    key: const ValueKey('prof_gender_change_request'),
                    onPressed: _requestGenderChange,
                    child: Text(loc.translate('prof_gender_change_btn')),
                  ),
              ]),
            ),
            const Divider(height: 24),
            _row(
              icon: Icons.cake_outlined,
              label: loc.translate('profile_birth_date_label'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.birthDate.isEmpty
                        ? loc.translate('profile_not_entered')
                        : c.birthDate,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: c.birthDate.isEmpty
                          ? Colors.orange.shade700
                          : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    loc.translate('profile_birth_date_hint'),
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.35,
                      color: Colors.grey.shade600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: c.isSaving ? null : () => _pickBirthDate(c),
                    icon: const Icon(Icons.calendar_month, size: 16),
                    label: Text(
                      c.birthDate.isEmpty
                          ? loc.translate('profile_birth_date_add')
                          : loc.translate('profile_birth_date_change_request'),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 24),
            const LanguageSettingsTile(),
            const Divider(height: 24),
            _row(
              icon: Icons.badge_outlined,
              label: loc.translate('role'),
              child: Text(_roleLabel(context, c.role, loc),
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w500)),
            ),
            const Divider(height: 24),
            _row(
              icon: Icons.location_on_outlined,
              label: loc.translate('profile_home_address_label'),
              child: InkWell(
                onTap: () => AddressGate.edit(context, c),
                child: Row(children: [
                  Expanded(
                    child: Text(
                      c.addressDisplay.isEmpty
                          ? loc.translate('profile_address_tap_to_fill')
                          : c.addressDisplay,
                      style: TextStyle(
                        fontSize: 14,
                        color: c.addressDisplay.isEmpty
                            ? Colors.orange.shade700
                            : Colors.black87,
                        fontStyle: c.addressDisplay.isEmpty
                            ? FontStyle.italic
                            : FontStyle.normal,
                      ),
                    ),
                  ),
                  const Icon(Icons.edit_location_alt,
                      color: AppColors.primaryText, size: 18),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _row(
      {required IconData icon,
      required String label,
      required Widget child}) {
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
            color: AvaLight.okSoft,
            borderRadius: BorderRadius.circular(10)),
        child: Icon(icon, color: AppColors.primaryText, size: 18),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey.shade500,
                    fontWeight: FontWeight.w500)),
            const SizedBox(height: 4),
            child,
          ],
        ),
      ),
    ]);
  }

  Widget _input(
      TextEditingController ctrl, String hint, TextInputType type,
      {List<TextInputFormatter>? formatters}) {
    return TextField(
      controller: ctrl,
      keyboardType: type,
      inputFormatters: formatters,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 13),
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: Colors.grey.shade300)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppColors.primaryText)),
      ),
    );
  }

  String _roleLabel(BuildContext context, String role, AppLocalizations loc) {
    switch (role) {
      case 'superadmin':
        return AppLocalizations.tr(context, 'role_superadmin');
      case 'dispatcher':
        return AppLocalizations.tr(context, 'role_dispatcher');
      case 'support':
        return AppLocalizations.tr(context, 'role_support');
      case 'accountant':
        return AppLocalizations.tr(context, 'role_accountant');
      case 'moderator':
        return AppLocalizations.tr(context, 'role_moderator');
      case 'admin':
        return AppLocalizations.tr(context, 'admin_role');
      case 'driver':
        return loc.translate('driver_role');
      case 'courier':
        return AppLocalizations.tr(context, 'courier_role');
      default:
        return loc.translate('user_role');
    }
  }
}
