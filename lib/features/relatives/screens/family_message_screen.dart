import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../shared/widgets/load_error_view.dart';
import '../../assistant/screens/assistant_chat_screen.dart';
import '../data/family_api.dart' show familyErrorCode, newFamilyOpId;
import '../data/family_messages_api.dart';
import '../data/family_view_store.dart';
import '../l10n/kinship_l10n.dart';
import '../widgets/family_errors.dart';
import '../widgets/family_widgets.dart';
import 'family_message_compose_screen.dart';
import 'family_messages_screen.dart' show familyTypeIcon, familyWhenText;

/// Расм танлаш ва сиқиш (тестда алмаштирилади): → JPEG байтлари.
typedef FamilyPickPhotos = Future<List<Uint8List>> Function(int max);

Future<List<Uint8List>> _defaultPick(int max) async {
  final files = await ImagePicker().pickMultiImage(limit: max);
  final out = <Uint8List>[];
  for (final f in files.take(max)) {
    final raw = await f.readAsBytes();
    if (kIsWeb) {
      out.add(raw);
      continue;
    }
    // 1280 px, 78 % — альбом учун етарли (egress 37-банд); сиқиб бўлмаса — асл нусха (сервер ≤ 8 MB текширади).
    try {
      out.add(await FlutterImageCompress.compressWithList(raw, minWidth: 1280, minHeight: 1280, quality: 78));
    } catch (_) {
      out.add(raw);
    }
  }
  return out;
}

/// Оилавий хабар тафсилоти (S5): матн, сана/жой, муаллиф; олувчига «Тасдиқлайман» (push ЙЎҚ — муаллифга кунлик хулоса
/// 19:30, эга §17б); муаллифга «Тасдиқлади: N/M» рўйхати, таҳрир ва бекор қилиш; альбом (эга §17а-6: олувчилар ҳам расм
/// қўшади; чегара серверда). Таъзия — табрик тугмалари йўқ (эга §17а-10). Фақат rules рухсат берган ўқишлар.
class FamilyMessageScreen extends StatefulWidget {
  const FamilyMessageScreen({
    super.key,
    required this.store,
    required this.api,
    required this.messageId,
    this.pickPhotos,
    this.openAssistant,
  });

  final FamilyViewStore store;
  final FamilyMessagesApi api;
  final String messageId;
  final FamilyPickPhotos? pickPhotos;

  /// AI табрик (оддий AI лимитлари билан; бўлмаса [AssistantChatScreen]).
  final Future<void> Function(BuildContext context, String prompt)? openAssistant;

  @override
  State<FamilyMessageScreen> createState() => _FamilyMessageScreenState();
}

class _FamilyMessageScreenState extends State<FamilyMessageScreen> {
  FamilyMessage? _m;
  FamilyMessageItem? _mine;
  List<FamilyPhoto> _photos = const [];
  List<FamilyMessageEvent> _history = const [];
  Object? _error;
  bool _loading = true;
  bool _busy = false;
  bool _marked = false;

  String get _uid => widget.store.uid;
  bool get _isAuthor => _mine?.isAuthor == true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final mine = (await widget.api.myMessages(_uid, limit: 30)).where((x) => x.messageId == widget.messageId).firstOrNull;
      final m = await widget.api.message(widget.messageId);
      final photos = m == null ? const <FamilyPhoto>[] : await widget.api.photos(widget.messageId);
      final history = m == null ? const <FamilyMessageEvent>[] : await widget.api.history(widget.messageId);
      if (!mounted) return;
      setState(() {
        _m = m;
        _mine = mine;
        _photos = photos;
        _history = history;
        _loading = false;
      });
      if (m != null && mine != null && mine.unread && !_marked) {
        _marked = true;
        unawaited(widget.api.markRead(widget.messageId, _uid).catchError((Object e) {
          debugPrint('[Family] action=fm_mark_read result=error ${e.runtimeType}');
        }));
      }
    } catch (e) {
      debugPrint('[Family] action=fm_load result=error errorCode=${familyErrorCode(e)} ${e.runtimeType}');
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  Future<void> _run(Future<void> Function() f) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) await showFamilyError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() => _run(() async {
        await widget.api.confirm(widget.messageId);
        if (!mounted) return;
        familySnack(context, context.tr('fam_msg_confirmed'));
        await _load();
      });

  Future<void> _cancel() async {
    final reason = await familyInputDialog<String>(
      context,
      dialogKey: 'fam_cancel_dialog',
      fieldKey: 'fam_cancel_reason',
      confirmKey: 'fam_cancel_yes',
      title: context.tr('fam_msg_cancel_q'),
      hint: context.tr('fam_msg_cancel_reason'),
      maxLength: 300,
      confirmLabel: context.tr('fam_msg_cancel_action'),
      parse: (_, text) => (text.trim(), null),
    );
    if (reason == null || !mounted) return;
    await _run(() async {
      await widget.api.cancel({'opId': newFamilyOpId(), 'messageId': widget.messageId, if (reason.isNotEmpty) 'reason': reason});
      await _load();
    });
  }

  Future<void> _edit() async {
    final m = _m;
    if (m == null) return;
    await Navigator.of(context).push<String>(MaterialPageRoute(
      builder: (_) => FamilyMessageComposeScreen(store: widget.store, api: widget.api, edit: m),
    ));
    if (mounted) await _load();
  }

  Future<void> _showConfirmations() async {
    Map<String, dynamic> r;
    try {
      r = await widget.api.confirmations(widget.messageId);
    } catch (e) {
      if (mounted) await showFamilyError(context, e);
      return;
    }
    if (!mounted) return;
    final view = widget.store.view;
    final list = [for (final c in (r['confirmed'] is List ? r['confirmed'] as List : const [])) if (c is Map) c];
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AvaLight.surface,
      builder: (ctx) => SafeArea(
        child: ListView(
          key: const ValueKey('fam_confirm_sheet'),
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            Text(ctx.tr('fam_msg_confirm_list'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            if (list.isEmpty) Text(ctx.tr('fam_msg_confirm_none'), style: FamilyStyle.secondary),
            for (final c in list)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.check_circle_outline, color: AvaLight.brandText),
                title: Text(() {
                  final row = view?.byId('${c['nodeId'] ?? ''}');
                  return row == null ? ctx.tr('famn_no_name') : KinshipL10n.name(ctx, row);
                }()),
                subtitle: c['atMs'] is int ? Text(KinshipL10n.date(DateTime.fromMillisecondsSinceEpoch(c['atMs'] as int))) : null,
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _addPhotos() async {
    final picked = await (widget.pickPhotos ?? _defaultPick)(kFamilyFilesPerCall);
    if (picked.isEmpty || !mounted) return;
    familySnack(context, context.tr('fam_album_uploading'));
    await _run(() async {
      final opId = newFamilyOpId();
      final files = <Map<String, dynamic>>[];
      for (var i = 0; i < picked.length; i++) {
        final name = familyPhotoFileName(opId, i);
        await widget.api.uploadPhoto(messageId: widget.messageId, uid: _uid, name: name, bytes: picked[i]);
        files.add({'name': name});
      }
      final r = await widget.api.addPhotos({'opId': opId, 'messageId': widget.messageId, 'files': files});
      if (!mounted) return;
      familySnack(context, context.tr('fam_album_added').replaceAll('{n}', '${r['added'] ?? 0}'));
      await _load();
    });
  }

  Future<void> _removePhoto(FamilyPhoto p) async {
    final ok = await familyConfirm(context, title: context.tr('fam_album_remove_q'));
    if (!ok || !mounted) return;
    await _run(() async {
      await widget.api.removePhoto({'opId': newFamilyOpId(), 'messageId': widget.messageId, 'photoId': p.id});
      if (!mounted) return;
      familySnack(context, context.tr('fam_album_removed'));
      await _load();
    });
  }

  Future<void> _greet() async {
    final m = _m;
    if (m == null) return;
    final prompt = context
        .tr('fam_ai_prompt')
        .replaceAll('{author}', m.authorFirstName)
        .replaceAll('{title}', m.title)
        .replaceAll('{type}', context.tr('fam_type_${m.type}'));
    final open = widget.openAssistant;
    if (open != null) {
      await open(context, prompt);
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => AssistantChatScreen(phone: _uid, initialPrompt: prompt),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final m = _m;
    return Scaffold(
      backgroundColor: AvaLight.bg,
      appBar: familyAppBar(context, m == null ? context.tr('fam_msg_title') : context.tr('fam_type_${m.type}'), actions: [
        if (m != null && _isAuthor && !m.isCancelled) ...[
          IconButton(key: const ValueKey('fam_msg_edit_btn'), tooltip: context.tr('fam_msg_edit'), icon: const Icon(Icons.edit_outlined), onPressed: _edit),
          IconButton(
            key: const ValueKey('fam_msg_cancel_btn'),
            tooltip: context.tr('fam_msg_cancel_action'),
            icon: const Icon(Icons.event_busy_outlined),
            onPressed: _cancel,
          ),
        ],
      ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null || m == null
              ? LoadErrorView(error: _error, messageKey: _error == null ? 'fam_msg_not_found' : null, onRetry: _load)
              : RefreshIndicator(onRefresh: _load, child: ListView(padding: const EdgeInsets.all(16), children: _content(m))),
    );
  }

  List<Widget> _content(FamilyMessage m) {
    final when = familyWhenText(m.eventAtMs, m.timeKnown, m.placeText);
    final mine = _mine;
    final canConfirm = mine != null && !mine.isAuthor && !mine.confirmed && !m.isCancelled;
    return [
      if (m.isCancelled)
        Container(
          key: const ValueKey('fam_msg_cancelled_banner'),
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: AvaLight.line, borderRadius: BorderRadius.circular(12)),
          child: Text(
            m.cancelReason.isEmpty ? context.tr('fam_msg_cancelled') : '${context.tr('fam_msg_cancelled')}: ${m.cancelReason}',
            style: const TextStyle(fontWeight: FontWeight.w600, color: AvaLight.ink),
          ),
        ),
      Container(
        decoration: FamilyStyle.card(),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(familyTypeIcon(m.type), color: AvaLight.brandText),
              const SizedBox(width: 8),
              Text(context.tr('fam_type_${m.type}'), style: FamilyStyle.secondary),
            ]),
            const SizedBox(height: 8),
            Text(m.title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AvaLight.ink)),
            if (when.isNotEmpty) ...[const SizedBox(height: 6), Text(when, key: const ValueKey('fam_msg_when'), style: FamilyStyle.secondary)],
            if (m.text.isNotEmpty) ...[const SizedBox(height: 10), Text(m.text, style: const TextStyle(fontSize: 15, height: 1.4))],
            const SizedBox(height: 10),
            Text(
              _isAuthor ? context.tr('fam_msg_mine') : context.tr('fam_msg_from').replaceAll('{name}', m.authorFirstName.isEmpty ? '—' : m.authorFirstName),
              style: FamilyStyle.secondary,
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      if (_isAuthor)
        _tile(
          key: 'fam_msg_confirm_count',
          icon: Icons.how_to_reg_outlined,
          title: context.tr('fam_msg_confirm_count').replaceAll('{n}', '${m.confirmedCount}').replaceAll('{m}', '${m.recipientCount}'),
          onTap: _showConfirmations,
        ),
      if (canConfirm)
        FamilyPrimaryButton(
          key: const ValueKey('fam_msg_confirm_btn'),
          label: context.tr('fam_msg_confirm'),
          icon: Icons.check_rounded,
          busy: _busy,
          onPressed: _confirm,
        ),
      if (mine != null && !mine.isAuthor && mine.confirmed)
        Text(context.tr('fam_msg_confirmed'), key: const ValueKey('fam_msg_confirmed'), style: FamilyStyle.secondary),
      if (!m.isCalm && !m.isCancelled && !_isAuthor && kFamilyGreetTypes.contains(m.type)) ...[
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const ValueKey('fam_msg_greet_ai'),
          onPressed: _greet,
          icon: const Icon(Icons.auto_awesome_outlined),
          label: Text(context.tr('fam_msg_greet_ai')),
        ),
      ],
      const SizedBox(height: 16),
      _albumSection(m),
      if (_history.length > 1) ...[
        const SizedBox(height: 16),
        Text(context.tr('fam_msg_history'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        for (final h in _history)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              [
                context.tr(switch (h.kind) {
                  'create' => 'fam_msg_hist_create',
                  'cancel' => 'fam_msg_hist_cancel',
                  'photo_add' => 'fam_msg_hist_photo',
                  _ => 'fam_msg_hist_update',
                }),
                if (h.atMs != null) KinshipL10n.date(DateTime.fromMillisecondsSinceEpoch(h.atMs!)),
              ].join(' · '),
              style: FamilyStyle.secondary,
            ),
          ),
      ],
    ];
  }

  Widget _albumSection(FamilyMessage m) {
    final canAdd = !m.isCancelled && _mine != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Expanded(
            child: Text('${context.tr('fam_album')} · ${m.photoCount}',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          if (canAdd)
            TextButton.icon(
              key: const ValueKey('fam_album_add'),
              onPressed: _busy ? null : _addPhotos,
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: Text(context.tr('fam_album_add')),
            ),
        ]),
        if (_photos.isEmpty)
          Text(context.tr('fam_album_empty'), key: const ValueKey('fam_album_empty'), style: FamilyStyle.secondary)
        else
          GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
            children: [
              for (final p in _photos)
                GestureDetector(
                  key: ValueKey('fam_photo_${p.id}'),
                  onLongPress: (_isAuthor || (p.uploaderNodeId.isNotEmpty && p.uploaderNodeId == _mineNodeId))
                      ? () => _removePhoto(p)
                      : null,
                  child: _FamilyPhotoTile(api: widget.api, photo: p),
                ),
            ],
          ),
      ],
    );
  }

  /// Олувчининг ўз тугуни (расм ўчириш тугмаси учун; сервер барибир текширади).
  String get _mineNodeId => widget.store.view?.selfId ?? '';

  Widget _tile({required String key, required IconData icon, required String title, required VoidCallback onTap}) => Material(
        color: AvaLight.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(FamilyStyle.radius), side: const BorderSide(color: AvaLight.line)),
        child: ListTile(
          key: ValueKey(key),
          leading: Icon(icon, color: AvaLight.brandText),
          title: Text(title),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: onTap,
        ),
      );
}

class _FamilyPhotoTile extends StatefulWidget {
  const _FamilyPhotoTile({required this.api, required this.photo});
  final FamilyMessagesApi api;
  final FamilyPhoto photo;

  @override
  State<_FamilyPhotoTile> createState() => _FamilyPhotoTileState();
}

class _FamilyPhotoTileState extends State<_FamilyPhotoTile> {
  late final Future<String> _url = widget.api.photoUrl(widget.photo.path);

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: ColoredBox(
          color: AvaLight.line,
          child: FutureBuilder<String>(
            future: _url,
            builder: (_, s) => (s.data ?? '').isEmpty
                ? const Center(child: Icon(Icons.image_outlined, color: AvaLight.ink2))
                : Image.network(s.data!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined)),
          ),
        ),
      );
}
