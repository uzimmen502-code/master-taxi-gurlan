import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart' show FirebaseFunctionsException;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/admin_all_orders_service.dart';
import '../services/admin_auth_service.dart';
import '../services/admin_role_service.dart';
import '../services/device_binding_admin_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';

class UsersDevicesScreen extends StatefulWidget {
  const UsersDevicesScreen({super.key});

  @override
  State<UsersDevicesScreen> createState() => _UsersDevicesScreenState();
}

class _UsersDevicesScreenState extends State<UsersDevicesScreen> {
  static const _blue = AppColors.primary;
  static const _wideBreakpoint = 1000.0;

  late final PageController _pageCtrl;
  int _pageIndex = 0;

  /// Қурилмалар ва «Кўп қурилмали» устунлари учун битта сўров (эга 2026-12-06: Firestore stream
  /// эмас — `adminListDeviceBindings`; очилганда бир марта + «Янгилаш»).
  final _bindingService = DeviceBindingAdminService();
  late Future<AdminDeviceBindingsPage> _bindings;

  @override
  void initState() {
    super.initState();
    _pageCtrl = PageController();
    _bindings = _bindingService.listBindings();
  }

  void _reloadBindings() {
    setState(() => _bindings = _bindingService.listBindings());
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _header(),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= _wideBreakpoint) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Expanded(child: _UsersColumnPanel()),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _DevicesColumnPanel(
                            bindings: _bindings, onRefresh: _reloadBindings),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _MultiDeviceUsersColumnPanel(
                            bindings: _bindings, onRefresh: _reloadBindings),
                      ),
                    ],
                  ),
                );
              }
              return Column(
                children: [
                  _narrowColumnStrip(),
                  Expanded(
                    child: PageView(
                      controller: _pageCtrl,
                      onPageChanged: (i) => setState(() => _pageIndex = i),
                      children: [
                        SizedBox(
                          width: constraints.maxWidth,
                          child: const Padding(
                            padding: EdgeInsets.fromLTRB(8, 8, 4, 8),
                            child: _UsersColumnPanel(),
                          ),
                        ),
                        SizedBox(
                          width: constraints.maxWidth,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
                            child: _DevicesColumnPanel(
                                bindings: _bindings, onRefresh: _reloadBindings),
                          ),
                        ),
                        SizedBox(
                          width: constraints.maxWidth,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
                            child: _MultiDeviceUsersColumnPanel(
                                bindings: _bindings, onRefresh: _reloadBindings),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _narrowColumnStrip() {
    const labels = [
      'Фойдаланувчилар',
      'Қурилмалар',
      'Кўп қурилмали',
    ];
    const icons = [
      Icons.people_alt_outlined,
      Icons.phonelink_lock,
      Icons.devices_other,
    ];
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: List.generate(3, (i) {
          final active = i == _pageIndex;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: FilterChip(
              avatar: Icon(icons[i], size: 18, color: active ? AppColors.primaryText : null),
              label: Text(labels[i], style: const TextStyle(fontSize: 12)),
              selected: active,
              onSelected: (_) {
                setState(() => _pageIndex = i);
                _pageCtrl.animateToPage(
                  i,
                  duration: const Duration(milliseconds: 280),
                  curve: Curves.easeOut,
                );
              },
              selectedColor: _blue.withValues(alpha: 0.15),
              checkmarkColor: AppColors.primaryText,
            ),
          );
        }),
      ),
    );
  }

  Widget _header() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 14),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: _blue.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(Icons.manage_accounts_outlined, color: AppColors.primaryText),
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Фойдаланувчилар ва қурилмалар',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                SizedBox(height: 3),
                Text(
                  'Фойдаланувчилар, қурилмалар ва бир рақамдан кўп қурилма',
                  style: TextStyle(color: Colors.black54),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _UsersColumnPanel extends StatelessWidget {
  const _UsersColumnPanel();

  static const _accent = AppColors.primaryText;

  @override
  Widget build(BuildContext context) {
    return _ListColumnShell(
      title: 'Фойдаланувчилар',
      icon: Icons.people_alt_outlined,
      accent: _accent,
      stream: FirebaseFirestore.instance
          .collection('users')
          .orderBy('updatedAt', descending: true)
          .limit(200)
          .snapshots(),
      emptyText: 'Фойдаланувчилар топилмади',
      itemBuilder: (_, doc) => _UserCard(doc: doc),
    );
  }
}

/// Қурилмалар устунлари умумий қобиғи (эга 2026-12-06): маълумот `adminListDeviceBindings` дан
/// (очилганда бир марта + «Янгилаш»), `device_bindings` Firestore stream эмас (rules клиент
/// `list` ини ёпади). Тўлиқ hash кўрсатилмайди — фақат `keyPrefix`.
class _BindingsColumnShell extends StatelessWidget {
  const _BindingsColumnShell({
    required this.title,
    required this.icon,
    required this.bindings,
    required this.onRefresh,
    required this.countLabel,
    required this.body,
    this.note,
  });

  final String title;
  final IconData icon;
  final Future<AdminDeviceBindingsPage> bindings;
  final VoidCallback onRefresh;
  final String Function(AdminDeviceBindingsPage page) countLabel;
  final Widget Function(AdminDeviceBindingsPage page) body;
  final Widget Function(AdminDeviceBindingsPage? page)? note;

  static const _accent = AppColors.primaryText;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AdminDeviceBindingsPage>(
      future: bindings,
      builder: (context, snap) {
        final page = snap.data;
        final loading = snap.connectionState != ConnectionState.done;
        final Widget content;
        if (snap.hasError && !loading) {
          content = Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(_bindingsErrorText(snap.error), textAlign: TextAlign.center),
            ),
          );
        } else if (page == null) {
          content = const Center(child: CircularProgressIndicator());
        } else {
          content = body(page);
        }
        return DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _accent.withValues(alpha: 0.35), width: 1.5),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: _accent.withValues(alpha: 0.1),
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(icon, color: _accent, size: 22),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            title,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: _accent,
                            ),
                          ),
                        ),
                        if (page != null)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              countLabel(page),
                              style: const TextStyle(fontWeight: FontWeight.bold, color: _accent),
                            ),
                          ),
                        IconButton(
                          tooltip: 'Янгилаш',
                          onPressed: loading ? null : onRefresh,
                          icon: const Icon(Icons.refresh, color: _accent),
                        ),
                      ],
                    ),
                    if (note != null) note!(page),
                    if (loading && page != null)
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: LinearProgressIndicator(minHeight: 2),
                      ),
                  ],
                ),
              ),
              Expanded(child: content),
            ],
          ),
        );
      },
    );
  }
}

String _bindingsErrorText(Object? error) {
  if (error is FirebaseFunctionsException) {
    return 'Қурилмаларни юклаб бўлмади: ${error.message ?? error.code}';
  }
  return 'Қурилмаларни юклаб бўлмади. «Янгилаш» ни босинг.';
}

class _DevicesColumnPanel extends StatelessWidget {
  const _DevicesColumnPanel({required this.bindings, required this.onRefresh});

  final Future<AdminDeviceBindingsPage> bindings;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return _BindingsColumnShell(
      title: 'Қурилмалар',
      icon: Icons.phonelink_lock,
      bindings: bindings,
      onRefresh: onRefresh,
      countLabel: (p) =>
          p.total > p.items.length ? '${p.items.length}/${p.total}' : '${p.items.length}',
      note: (p) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          // Avvalgi «Avtomatik tasdiqlash» kaliti olib tashlandi: ega 2026-11-28 xavfsizlik qarori —
          // server `deviceBindingAutoApprove` ni E'TIBORSIZ qoldiradi (yangi qurilma faqat «Бу сизми?»
          // yoki admin «Қурилма тасдиқлари» orqali). Kalit ko'rinib tursa, admin uni ishlaydi deb o'ylardi.
          const Text(
            'Янги қурилма автоматик тасдиқланмайди: фойдаланувчи эски телефонида «Бу сизми?» '
            'саволига жавоб беради ёки админ «Қурилма тасдиқлари» бўлимида кўриб чиқади.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
          if (p != null && p.legacyCount > 0) ...[
            const SizedBox(height: 6),
            Text(
              'Эски форматдаги қаторлар: ${p.legacyCount} та — migration керак (уларда амаллар ўчиқ).',
              style: TextStyle(fontSize: 12, color: Colors.orange.shade900),
            ),
          ],
        ],
      ),
      body: (page) {
        if (page.items.isEmpty) {
          return const _EmptyState(
            text: 'Қурилма боғланмаси йўқ\nФойдаланувчи кодни тасдиқлагач шу ерда чиқади',
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: page.items.length,
          itemBuilder: (_, i) => _DeviceBindingCard(item: page.items[i], onChanged: onRefresh),
        );
      },
    );
  }
}

/// Admin CF: `users/{docId}` bilan mos telefon.
String _adminPhoneForCf(BuildContext context) {
  final auth = context.read<AdminAuthService>();
  if (auth.phoneDigits != null && auth.phoneDigits!.isNotEmpty) {
    return auth.phoneDigits!;
  }
  final d = phoneDigits(auth.phone ?? '');
  return d.length >= 9 ? d : '';
}

/// Бир телефон рақамига 2+ қурилма (эга 2026-12-06: аввал `userId`/`signals` бўйича эди — бу майдонлар
/// энди келмайди, гуруҳ — телефон бўйича).
class _MultiDeviceUsersColumnPanel extends StatelessWidget {
  const _MultiDeviceUsersColumnPanel({required this.bindings, required this.onRefresh});

  final Future<AdminDeviceBindingsPage> bindings;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return _BindingsColumnShell(
      title: 'Кўп қурилмали',
      icon: Icons.devices_other,
      bindings: bindings,
      onRefresh: onRefresh,
      countLabel: (p) => '${groupAdminDeviceBindingsByPhone(p.items).length}',
      body: (page) {
        final groups = groupAdminDeviceBindingsByPhone(page.items);
        if (groups.isEmpty) {
          return _EmptyState(
            text: 'Бир рақамда 2+ қурилма йўқ\n(охирги ${page.items.length} та ичида)',
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: groups.length,
          itemBuilder: (_, i) => _MultiDeviceUserCard(phone: groups[i].phone, devices: groups[i].devices),
        );
      },
    );
  }
}

class _MultiDeviceUserCard extends StatelessWidget {
  const _MultiDeviceUserCard({required this.phone, required this.devices});

  final String phone;
  final List<AdminDeviceBindingItem> devices;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.orange.shade200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  backgroundColor: Colors.orange.shade50,
                  child: Icon(Icons.warning_amber_rounded,
                      color: Colors.orange.shade800, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(
                        phone,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.orange.shade50,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${devices.length} та қурилма',
                          style: TextStyle(
                            color: Colors.orange.shade900,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'Қурилмалар:',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.grey.shade700,
              ),
            ),
            const SizedBox(height: 6),
            for (var i = 0; i < devices.length; i++) ...[
              _DeviceBindingLine(device: devices[i], index: i + 1),
              if (i < devices.length - 1) const SizedBox(height: 6),
            ],
          ],
        ),
      ),
    );
  }
}

class _DeviceBindingLine extends StatelessWidget {
  const _DeviceBindingLine({required this.device, required this.index});

  final AdminDeviceBindingItem device;
  final int index;

  @override
  Widget build(BuildContext context) {
    final details = [device.platform, device.verifiedMethod, if (device.legacy) 'эски формат']
        .where((v) => v.isNotEmpty)
        .join(' • ');

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$index. ${_keyPrefixLabel(device)}'
            '${device.label.isNotEmpty ? ' · ${device.label}' : ''}',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          if (details.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              details,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            'Охирги: ${_formatMs(device.lastSeenAtMs)} • '
            '${device.isBlocked ? 'блокланган' : 'active'}',
            style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
          ),
        ],
      ),
    );
  }
}

class _ListColumnShell extends StatelessWidget {
  const _ListColumnShell({
    required this.title,
    required this.icon,
    required this.accent,
    required this.stream,
    required this.emptyText,
    required this.itemBuilder,
  });

  final String title;
  final IconData icon;
  final Color accent;
  final Stream<QuerySnapshot<Map<String, dynamic>>> stream;
  final String emptyText;
  final Widget Function(BuildContext, QueryDocumentSnapshot<Map<String, dynamic>>)
      itemBuilder;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.35), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.1),
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(14)),
            ),
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: stream,
              builder: (_, countSnap) {
                final total = countSnap.data?.docs.length;
                return Row(
                  children: [
                    Icon(icon, color: accent, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: accent,
                        ),
                      ),
                    ),
                    if (total != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          '$total',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: accent,
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: stream,
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting &&
                    !snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('Хатолик: ${snap.error}'),
                    ),
                  );
                }
                final docs = snap.data?.docs ?? const [];
                if (docs.isEmpty) {
                  return _EmptyState(text: emptyText);
                }
                return ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: docs.length,
                  itemBuilder: (ctx, i) => itemBuilder(ctx, docs[i]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _UserCard extends StatelessWidget {
  const _UserCard({required this.doc});

  final QueryDocumentSnapshot<Map<String, dynamic>> doc;

  @override
  Widget build(BuildContext context) {
    final d = doc.data();
    final phone = _readString(d['phone']);
    final name = _readString(d['name']);
    final birthDate = _readString(d['birthDate']);
    final role =
        _readString(d['role']).isEmpty ? 'user' : _readString(d['role']);
    final gender = _readString(d['gender']);
    final updatedAt = _parseDate(d['updatedAt']);
    final createdAt = _parseDate(d['createdAt']);
    final address =
        _addressSummary(d['address'], _readString(d['legacyAddress']));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _InfoCard(
          icon: Icons.person_outline,
          title: name.isEmpty ? doc.id : name,
          chips: [
            _ChipData(role, _roleColor(role)),
            if (birthDate.isNotEmpty)
              _ChipData('Туғилган: $birthDate', Colors.pink),
          ],
          rows: [
            _InfoRow('User ID', doc.id),
            _InfoRow('Телефон', _dash(phone)),
            _InfoRow('Жинс', _dash(_genderLabel(gender))),
            _InfoRow('Манзил', _dash(address)),
            _InfoRow('Яратилган', _formatDateTime(createdAt)),
            _InfoRow('Янгиланган', _formatDateTime(updatedAt)),
          ],
        ),
        if (role != 'superadmin')
          _UserRoleActions(
            userId: doc.id,
            phone: phone.isNotEmpty ? phone : doc.id,
            currentRole: role,
          ),
      ],
    );
  }
}

class _UserRoleActions extends StatefulWidget {
  const _UserRoleActions({
    required this.userId,
    required this.phone,
    required this.currentRole,
  });

  final String userId;
  final String phone;
  final String currentRole;

  @override
  State<_UserRoleActions> createState() => _UserRoleActionsState();
}

class _UserRoleActionsState extends State<_UserRoleActions> {
  final _roleService = AdminRoleService();
  bool _busy = false;

  static const Map<String, String> _roleLabels = {
    'admin': 'Admin',
    'finance': 'Buxgalter',
    'auditor': 'Auditor',
    'seller': 'Sotuvchi',
    'superadmin': 'Super Admin',
    'user': 'Oddiy',
  };

  Future<void> _setRole(String role) async {
    final auth = context.read<AdminAuthService>();
    final adminPhone = auth.phone ?? '';
    if (adminPhone.isEmpty) return;

    final label = _roleLabels[role] ?? role;
    final isRemove = role == 'user';
    final isAdminGrant = role == 'admin';
    final title = isRemove ? 'Rolni olib tashlash' : '$label roli';
    final body = isRemove
        ? '${widget.phone} dan rol olib tashlanib, oddiy '
            'foydalanuvchi qilinsinmi?'
        : isAdminGrant
            ? '${widget.phone} рақамига Admin roli berilsinmi?\n\n'
                '/admin/ га кириш учун унга superadmin шахсий PIN '
                'бериши керак («PIN бериш»).'
            : '${widget.phone} рақамига $label roli berilsinmi?';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Бекор'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(isRemove ? 'Olib tashlash' : 'Berish'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _busy = true);
    final err = await _roleService.setUserRole(
      adminPhone: adminPhone,
      targetPhone: widget.phone,
      role: role,
    );
    if (!mounted) return;
    setState(() => _busy = false);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: err == null ? AppColors.primary : Colors.red,
        content: Text(
          err ??
              (isRemove
                  ? '✅ Rol olib tashlandi: ${widget.phone}'
                  : '✅ $label roli berildi: ${widget.phone}'),
          style: TextStyle(color: err == null ? AppColors.onPrimary : null),
        ),
      ),
    );

    if (err == null && isAdminGrant && mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Админ кириш'),
          content: Text(
            '${widget.phone} энди Admin.\n\n'
            'Компьютерда /admin/ га кириш: телефон рақами + шахсий PIN.\n'
            'PIN\'ни superadmin «PIN бериш» тугмаси билан беради; '
            'админ кирганидан кейин уни ўзи алмаштиради.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Тушундим'),
            ),
          ],
        ),
      );
    }
  }

  static const _panelRoles = {
    'admin', 'superadmin', 'dispatcher', 'finance', 'auditor',
  };

  /// Superadmin: panel roli bor одамга янги PIN (D-1). PIN фақат шу ерда
  /// БИР МАРТА кўринади — серверда хеш.
  Future<void> _issuePin() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('PIN бериш'),
        content: Text(
          '${widget.phone} учун янги PIN яратилсинми?\n\n'
          'Эски PIN (агар бўлса) ишламай қолади, қулф ечилади.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Бекор'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Яратиш'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final res = await _roleService.setAdminPin(targetPhone: widget.phone);
    if (!mounted) return;
    setState(() => _busy = false);
    if (res.error != null || res.pin == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        backgroundColor: Colors.red,
        content: Text(res.error ?? 'PIN олинмади'),
      ));
      return;
    }
    final pin = res.pin!;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Янги PIN'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${widget.phone}:'),
            const SizedBox(height: 8),
            SelectableText(
              pin,
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.bold,
                letterSpacing: 4,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Бу PIN фақат ҳозир кўринади. Админга шахсан етказинг — у '
              'биринчи киришда ўзиникига алмаштиради.',
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () => Clipboard.setData(ClipboardData(text: pin)),
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Нусха'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Тайёр'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final role = widget.currentRole;
    final auth = context.watch<AdminAuthService>();
    if (!auth.canManageUsers) {
      return const SizedBox.shrink();
    }
    final canPriv = auth.canAssignPrivilegedRoles;

    return Padding(
      padding: const EdgeInsets.only(left: 4, right: 4, bottom: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (canPriv) ...[
            _roleBtn('admin', Icons.admin_panel_settings, AppColors.primaryText, role),
            _roleBtn('finance', Icons.account_balance, AvaLight.ok, role),
            _roleBtn('auditor', Icons.fact_check, Colors.indigo, role),
          ],
          _roleBtn('seller', Icons.point_of_sale, Colors.orange.shade800, role),
          if (canPriv && _panelRoles.contains(role))
            OutlinedButton.icon(
              onPressed: _busy ? null : _issuePin,
              icon: const Icon(Icons.pin_outlined, size: 18),
              label: const Text('PIN бериш', style: TextStyle(fontSize: 12)),
            ),
          // D-ALL-6/9: бўлим рухсати — admin ва superadmin беради, фақат
          // панел ролли ходимга.
          if (_panelRoles.contains(role) && role != 'superadmin')
            _SectionGrantToggle(phone: widget.phone),
          if (role != 'user')
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _setRole('user'),
              icon: const Icon(Icons.person_off_outlined, size: 18),
              label: const Text('Rolni olib tashlash',
                  style: TextStyle(fontSize: 12)),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.red.shade700,
                side: BorderSide(color: Colors.red.shade200),
              ),
            ),
          if (_busy)
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
        ],
      ),
    );
  }

  Widget _roleBtn(String role, IconData icon, Color color, String current) {
    final active = current == role;
    final label = _roleLabels[role] ?? role;
    return OutlinedButton.icon(
      onPressed: _busy || active ? null : () => _setRole(role),
      icon: Icon(icon, size: 18),
      label: Text(active ? '$label ✓' : label,
          style: const TextStyle(fontSize: 12)),
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        backgroundColor: active ? color.withValues(alpha: 0.08) : null,
        side: BorderSide(color: color.withValues(alpha: active ? 0.9 : 0.5)),
      ),
    );
  }
}

/// «Барча буюртмалар» бўлим рухсати (`adminSetSectionGrant`, audit билан).
class _SectionGrantToggle extends StatefulWidget {
  const _SectionGrantToggle({required this.phone});

  final String phone;

  @override
  State<_SectionGrantToggle> createState() => _SectionGrantToggleState();
}

class _SectionGrantToggleState extends State<_SectionGrantToggle> {
  static const _section = 'all_orders';
  late final Stream<bool> _granted =
      context.read<AdminSectionGrantsService>().watchFor(widget.phone, _section);
  bool _busy = false;

  Future<void> _toggle(bool grant) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(grant ? 'Рухсат бериш' : 'Рухсатни олиш'),
        content: Text(grant
            ? '${widget.phone} га «Барча буюртмалар» (фақат кўриш) рухсати берилсинми?'
            : '${widget.phone} дан «Барча буюртмалар» рухсати олинсинми?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Бекор')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(grant ? 'Бериш' : 'Олиш')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final err = await AdminSectionGrantsService.setGrant(
      targetPhone: widget.phone,
      section: _section,
      granted: grant,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      backgroundColor: err == null ? AppColors.primary : Colors.red,
      content: Text(
        err ?? (grant ? '✅ Рухсат берилди: ${widget.phone}' : '✅ Рухсат олинди: ${widget.phone}'),
        style: TextStyle(color: err == null ? AppColors.onPrimary : null),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<bool>(
      stream: _granted,
      builder: (context, snap) {
        final granted = snap.data == true;
        return OutlinedButton.icon(
          onPressed: _busy || !snap.hasData ? null : () => _toggle(!granted),
          icon: Icon(granted ? Icons.check_circle : Icons.list_alt, size: 18),
          label: Text(
            granted ? 'Барча буюртмалар ✓ (олиш)' : 'Барча буюртмалар: рухсат',
            style: const TextStyle(fontSize: 12),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: granted ? AvaLight.ok : Colors.blueGrey.shade700,
          ),
        );
      },
    );
  }
}

class _DeviceBindingCard extends StatefulWidget {
  const _DeviceBindingCard({required this.item, required this.onChanged});

  final AdminDeviceBindingItem item;

  /// Амал муваффақиятли бўлса — рўйхат қайта юкланади (аввал Firestore stream ўзи янгиланарди).
  final VoidCallback onChanged;

  @override
  State<_DeviceBindingCard> createState() => _DeviceBindingCardState();
}

class _DeviceBindingCardState extends State<_DeviceBindingCard> {
  final _service = DeviceBindingAdminService();
  bool _busy = false;

  AdminDeviceBindingItem get item => widget.item;

  Future<void> _run(Future<String?> Function() action, String okMsg) async {
    if (_busy || !item.actionable) return;
    final adminPhone = _adminPhoneForCf(context);
    if (adminPhone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Admin telefon topilmadi — paneldan chiqib qayta kiring'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    setState(() => _busy = true);
    final err = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(err ?? okMsg,
            style: TextStyle(color: err == null ? AppColors.onPrimary : null)),
        backgroundColor: err == null ? AppColors.button : Colors.red,
        duration: Duration(seconds: err == null ? 2 : 5),
      ),
    );
    if (err == null) widget.onChanged();
  }

  Future<void> _autoApprove() async {
    final adminPhone = _adminPhoneForCf(context);
    await _run(
      () => _service.autoApprove(
        adminPhone: adminPhone,
        deviceFingerprintHash: item.ref,
        phone: item.phone.isNotEmpty ? item.phone : null,
      ),
      'Avtomatik tasdiqlandi',
    );
  }

  Future<void> _manualApprove() async {
    final adminPhone = _adminPhoneForCf(context);
    final ctrl = TextEditingController(text: item.phone);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Qo\'lda tasdiqlash'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: 'Telefon raqami (998...)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Bekor'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Tasdiqlash'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(
      () => _service.manualApprove(
        adminPhone: adminPhone,
        deviceFingerprintHash: item.ref,
        phone: ctrl.text.trim(),
      ),
      'Qo\'lda tasdiqlandi',
    );
    ctrl.dispose();
  }

  Future<void> _unblock() async {
    final adminPhone = _adminPhoneForCf(context);
    await _run(
      () => _service.unblock(
        adminPhone: adminPhone,
        deviceFingerprintHash: item.ref,
      ),
      'Blok ochildi',
    );
  }

  Future<void> _reject() async {
    final adminPhone = _adminPhoneForCf(context);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rad etish'),
        content: const Text(
          'Bu qurilma binding o\'chirilsinmi? Foydalanuvchi qayta SMS bilan bog\'lanishi kerak.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Bekor'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Rad etish'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    await _run(
      () => _service.reject(
        adminPhone: adminPhone,
        deviceFingerprintHash: item.ref,
      ),
      'Binding rad etildi',
    );
  }

  @override
  Widget build(BuildContext context) {
    final actionable = item.actionable;
    final prefix = _keyPrefixLabel(item);

    return _InfoCard(
      icon: Icons.phonelink_lock,
      title: item.label.isNotEmpty ? item.label : prefix,
      chips: [
        if (item.isBlocked)
          const _ChipData('BLOKLANGAN', Colors.red)
        else
          const _ChipData('active', AvaLight.ok),
        if (item.legacy || item.ref.isEmpty)
          _ChipData('ЭСКИ ФОРМАТ', Colors.orange.shade800),
        if (item.verifiedMethod.isNotEmpty)
          _ChipData(item.verifiedMethod, Colors.deepPurple),
        if (item.failedAttempts > 0)
          _ChipData('Urinish: ${item.failedAttempts}', Colors.orange),
      ],
      rows: [
        _InfoRow('Калит', prefix),
        _InfoRow('Телефон', _dash(item.phone)),
        _InfoRow('Қурилма', _dash(item.label)),
        _InfoRow('Платформа', _dash(item.platform)),
        _InfoRow('Usul', _dash(item.verifiedMethod)),
        _InfoRow('Рўйхатдан ўтган', _formatMs(item.firstRegisteredAtMs)),
        _InfoRow('Охирги кўрилган', _formatMs(item.lastSeenAtMs)),
        _InfoRow('Янгиланган', _formatMs(item.updatedAtMs)),
      ],
      footerActions: _busy
          ? const [
              Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(),
              ),
            ]
          : [
              if (!actionable)
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 6),
                  child: Text(
                    'Эски форматдаги қатор: амаллар migration\'дан кейин ишлайди.',
                    style: TextStyle(fontSize: 12, color: Colors.orange.shade900),
                  ),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: actionable ? _autoApprove : null,
                    icon: const Icon(Icons.flash_on, size: 16),
                    label: const Text('Avtomatik tasdiqlash'),
                  ),
                  ElevatedButton.icon(
                    onPressed: actionable ? _manualApprove : null,
                    icon: const Icon(Icons.check, size: 16),
                    label: const Text('Qo\'lda tasdiqlash'),
                  ),
                  if (item.isBlocked || item.failedAttempts > 0)
                    OutlinedButton.icon(
                      onPressed: actionable ? _unblock : null,
                      icon: const Icon(Icons.lock_open, size: 16),
                      label: const Text('Blokni ochish'),
                    ),
                  OutlinedButton.icon(
                    onPressed: actionable ? _reject : null,
                    icon: const Icon(Icons.close, size: 16),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.red,
                    ),
                    label: const Text('Rad etish'),
                  ),
                ],
              ),
            ],
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.icon,
    required this.title,
    required this.rows,
    this.chips = const [],
    this.footerActions = const [],
  });

  final IconData icon;
  final String title;
  final List<_InfoRow> rows;
  final List<_ChipData> chips;
  final List<Widget> footerActions;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.grey.shade200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              backgroundColor: const Color(0xFFE3F2FD),
              child: Icon(icon, color: AppColors.primaryText),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (chips.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final chip in chips)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: chip.color.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              chip.label,
                              style: TextStyle(
                                color: chip.color,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  for (final row in rows) _InfoLine(row: row),
                  if (footerActions.isNotEmpty) ...footerActions,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.row});

  final _InfoRow row;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 118,
            child: Text(
              row.label,
              style: TextStyle(
                color: Colors.grey.shade600,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              row.value,
              style: const TextStyle(fontSize: 13, height: 1.25),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.info_outline, size: 52, color: Colors.grey.shade400),
          const SizedBox(height: 10),
          Text(text, style: const TextStyle(fontSize: 16)),
        ],
      ),
    );
  }
}

class _InfoRow {
  const _InfoRow(this.label, this.value);

  final String label;
  final String value;
}

class _ChipData {
  const _ChipData(this.label, this.color);

  final String label;
  final Color color;
}

String _readString(dynamic value) => value?.toString().trim() ?? '';

DateTime? _parseDate(dynamic value) {
  if (value is Timestamp) return value.toDate();
  if (value is String) return DateTime.tryParse(value);
  return null;
}

String _formatDateTime(DateTime? value) {
  if (value == null) return '—';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${value.year}-${two(value.month)}-${two(value.day)} '
      '${two(value.hour)}:${two(value.minute)}';
}

String _dash(String value) => value.trim().isEmpty ? '—' : value.trim();

String _genderLabel(String value) {
  switch (value) {
    case 'male':
      return 'Эркак';
    case 'female':
      return 'Аёл';
    default:
      return value;
  }
}

Color _roleColor(String role) {
  switch (role) {
    case 'admin':
    case 'superadmin':
      return Colors.red;
    case 'driver':
      return Colors.deepPurple;
    case 'courier':
      return AvaLight.ok;
    default:
      return Colors.blueGrey;
  }
}

String _addressSummary(dynamic value, String legacy) {
  if (value is Map) {
    final map = Map<String, dynamic>.from(value);
    final parts = [
      _readString(map['district']),
      _readString(map['mfy']),
      _readString(map['street']),
      _readString(map['house']),
    ].where((v) => v.isNotEmpty).toList();
    if (parts.isNotEmpty) return parts.join(', ');
  }
  return legacy;
}

String _formatMs(int? ms) =>
    _formatDateTime(ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms));

/// To'liq hash ko'rsatilmaydi (ega 2026-12-06): faqat server bergan 8 belgilik prefiks.
String _keyPrefixLabel(AdminDeviceBindingItem item) =>
    item.keyPrefix.isEmpty ? _dash('') : '${item.keyPrefix}\u2026';
