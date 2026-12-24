import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../shared/widgets/load_error_view.dart';
import '../data/family_messages_api.dart';
import '../data/family_view_store.dart';
import '../l10n/kinship_l10n.dart';
import '../widgets/family_widgets.dart';
import 'family_message_compose_screen.dart';
import 'family_message_screen.dart';
import 'family_robot_settings_screen.dart';

/// «Оилавий хабарлар» рўйхати (S5 5-босқич; эга 2026-12-24 §17а): ўз олувчи ёзувлари (муаллиф ҳам ёзувга эга),
/// энг янгиси биринчи — бир саҳифа сўров, тинглагичсиз (§36). Хабар матни — ёзувдаги қисқа нусхадан (N+1 ўқиш йўқ).
class FamilyMessagesScreen extends StatefulWidget {
  const FamilyMessagesScreen({super.key, required this.store, this.api, this.openMessageId});

  final FamilyViewStore store;
  final FamilyMessagesApi? api;

  /// Push'дан (`screen:'relatives', tab:'messages', messageId`) — тафсилот дарҳол очилади.
  final String? openMessageId;

  @override
  State<FamilyMessagesScreen> createState() => _FamilyMessagesScreenState();
}

class _FamilyMessagesScreenState extends State<FamilyMessagesScreen> {
  late final FamilyMessagesApi _api = widget.api ?? FirebaseFamilyMessagesApi();
  Future<List<FamilyMessageItem>>? _items;
  bool _opened = false;

  String get _uid => widget.store.uid;

  @override
  void initState() {
    super.initState();
    _items = _api.myMessages(_uid);
    final id = widget.openMessageId;
    if (id != null && id.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_opened) {
          _opened = true;
          unawaited(_open(id));
        }
      });
    }
  }

  void _reload() {
    final f = _api.myMessages(_uid);
    if (!mounted) return;
    setState(() {
      _items = f;
    });
  }

  Future<void> _open(String id) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => FamilyMessageScreen(store: widget.store, api: _api, messageId: id),
    ));
    if (mounted) _reload();
  }

  Future<void> _compose() async {
    final sent = await Navigator.of(context).push<String>(MaterialPageRoute(
      builder: (_) => FamilyMessageComposeScreen(store: widget.store, api: _api),
    ));
    if (!mounted) return;
    _reload();
    if (sent != null && sent.isNotEmpty) unawaited(_open(sent));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AvaLight.bg,
        appBar: familyAppBar(context, context.tr('fam_msg_title'), actions: [
          IconButton(
            key: const ValueKey('fam_robot_settings_btn'),
            tooltip: context.tr('fam_robot_settings'),
            icon: const Icon(Icons.notifications_active_outlined),
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => FamilyRobotSettingsScreen(api: _api))),
          ),
        ]),
        body: FutureBuilder<List<FamilyMessageItem>>(
          future: _items,
          builder: (context, snap) {
            if (snap.hasError) return LoadErrorView(error: snap.error, onRetry: _reload);
            if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            final list = [for (final m in snap.data ?? const <FamilyMessageItem>[]) if (m.active) m];
            return Column(
              children: [
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () async {
                      _reload();
                      await _items;
                    },
                    child: list.isEmpty
                        ? ListView(children: [
                            Padding(
                              padding: const EdgeInsets.all(32),
                              child: Text(context.tr('fam_msg_empty'),
                                  key: const ValueKey('fam_msg_empty'), textAlign: TextAlign.center, style: FamilyStyle.secondary),
                            ),
                          ])
                        : ListView.separated(
                            padding: const EdgeInsets.all(16),
                            itemCount: list.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (_, i) => _tile(list[i]),
                          ),
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: FamilyPrimaryButton(
                      key: const ValueKey('fam_msg_compose'),
                      label: context.tr('fam_msg_compose'),
                      icon: Icons.edit_outlined,
                      onPressed: _compose,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      );

  Widget _tile(FamilyMessageItem m) {
    final when = familyWhenText(m.eventAtMs, m.timeKnown, m.placeText);
    final who = m.isAuthor
        ? context.tr('fam_msg_mine')
        : context.tr('fam_msg_from').replaceAll('{name}', m.authorFirstName.isEmpty ? '—' : m.authorFirstName);
    return Material(
      color: AvaLight.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FamilyStyle.radius),
        side: BorderSide(color: m.unread ? AvaLight.brand : AvaLight.line),
      ),
      child: InkWell(
        key: ValueKey('fam_msg_${m.messageId}'),
        borderRadius: BorderRadius.circular(FamilyStyle.radius),
        onTap: () => _open(m.messageId),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(familyTypeIcon(m.type), color: m.isCancelled ? AvaLight.ink2 : AvaLight.brandText),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(context.tr('fam_type_${m.type}'), style: FamilyStyle.secondary),
                    Text(m.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: m.unread ? FontWeight.w700 : FontWeight.w500,
                          color: AvaLight.ink,
                          decoration: m.isCancelled ? TextDecoration.lineThrough : null,
                        )),
                    if (when.isNotEmpty) Text(when, style: FamilyStyle.secondary),
                    Text(m.isCancelled ? '$who · ${context.tr('fam_msg_cancelled')}' : who, style: FamilyStyle.secondary),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// «25.12.2026 · 18:00 · манзил» (сервер `whenText` шакли).
String familyWhenText(int? eventAtMs, bool timeKnown, String place) {
  final parts = <String>[];
  if (eventAtMs != null) {
    final d = DateTime.fromMillisecondsSinceEpoch(eventAtMs);
    parts.add(KinshipL10n.date(d));
    if (timeKnown) parts.add('${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}');
  }
  if (place.trim().isNotEmpty) parts.add(place.trim());
  return parts.join(' · ');
}

IconData familyTypeIcon(String type) => switch (type) {
      'wedding' => Icons.favorite_outline,
      'circumcision' => Icons.celebration_outlined,
      'birth' => Icons.child_friendly_outlined,
      'birthday' => Icons.cake_outlined,
      'gathering' => Icons.groups_outlined,
      'hajj_umrah' => Icons.mosque_outlined,
      'condolence' => Icons.spa_outlined,
      'album' => Icons.photo_library_outlined,
      _ => Icons.event_note_outlined,
    };
