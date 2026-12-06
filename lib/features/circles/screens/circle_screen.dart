import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/user_error.dart';
import '../../../models/circle.dart';
import '../../../models/circle_chat_message.dart';
import '../../../models/circle_event.dart';
import '../../../models/circle_member.dart';
import '../../../models/circle_photo.dart';
import '../../../models/circle_post.dart';
import '../../../repositories/circles_repository.dart';
import '../services/circle_album_storage.dart';
import '../utils/circle_paged_feed.dart';

/// Davra ekrani: A'zolar + Lenta + Uchrashuvlar + Albom. Leave + shikoyat.
class CircleScreen extends StatefulWidget {
  const CircleScreen({super.key, required this.circleId, required this.phone});

  final String circleId;
  final String phone;

  static const _accent = Color(0xFF6A4C93);

  @override
  State<CircleScreen> createState() => _CircleScreenState();
}

class _CircleScreenState extends State<CircleScreen> {
  final _repo = CirclesRepository();
  final _album = CircleAlbumStorage();
  final _picker = ImagePicker();
  final _postCtrl = TextEditingController();
  final _chatCtrl = TextEditingController();
  String _myName = '';
  bool _sending = false;
  bool _uploading = false;
  bool _chatSending = false;

  /// 6 та оқим state'да (аудит 12-07): аввал build() ичида яратиларди — ҳар setState'да (юбориш, юклаш, исм)
  /// ва ҳар давра snapshot'ида барча listener'лар қайта очиларди.
  late final Stream<Circle?> _circle = _repo.watchCircle(widget.circleId);
  late final Stream<List<CircleMember>> _members = _repo.watchMembers(widget.circleId);
  late final Stream<CirclePageResult<CirclePost>> _posts = _repo.watchPostsPage(widget.circleId);
  late final Stream<CirclePageResult<CircleEvent>> _events = _repo.watchEventsPage(widget.circleId);
  late final Stream<CirclePageResult<CirclePhoto>> _photos = _repo.watchPhotosPage(widget.circleId);
  late final Stream<List<CircleChatMessage>> _chat = _repo.watchChat(widget.circleId);

  /// Лента/альбом/учрашувлар саҳифали (эга 2026-12-07: ҳеч бир ёзув йўқолмасин) — энг янги бет real-time,
  /// эскилари «Аввалгиларини кўрсатиш» билан.
  static const _newest = 8640000000000000;
  final _postsFeed = CirclePagedFeed<CircleDoc<CirclePost>>(
    idOf: (d) => d.snap.id,
    keyOf: (d) => d.item.createdAt?.millisecondsSinceEpoch ?? _newest,
  );
  final _photosFeed = CirclePagedFeed<CircleDoc<CirclePhoto>>(
    idOf: (d) => d.snap.id,
    keyOf: (d) => d.item.createdAt?.millisecondsSinceEpoch ?? _newest,
  );
  // Санасиз учрашув Firestore тартибида энг бошида (энг эски).
  final _eventsFeed = CirclePagedFeed<CircleDoc<CircleEvent>>(
    idOf: (d) => d.snap.id,
    keyOf: (d) => d.item.dateTime?.millisecondsSinceEpoch ?? -_newest,
    olderFirst: true,
  );
  final Set<String> _loadingOlder = {};

  Future<void> _loadOlder<T>(
    String name,
    CirclePagedFeed<CircleDoc<T>> feed,
    Future<CirclePageResult<T>> Function(DocumentSnapshot<Map<String, dynamic>> cursor) fetch,
  ) async {
    final cursor = feed.oldest;
    if (cursor == null || _loadingOlder.contains(name)) return;
    setState(() => _loadingOlder.add(name));
    try {
      final page = await fetch(cursor.snap);
      if (mounted) setState(() => feed.addOlder(page.docs, full: page.full));
    } catch (e) {
      debugPrint('[Circle] CIRCLE_LOAD_OLDER_FAILED $name: $e');
      if (mounted) _snack(userErrorMessage(context, e));
    } finally {
      if (mounted) setState(() => _loadingOlder.remove(name));
    }
  }

  Widget _olderButton(String name, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: _loadingOlder.contains(name)
              ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
              : TextButton.icon(
                  key: ValueKey('circ_older_$name'),
                  onPressed: onTap,
                  icon: const Icon(Icons.history),
                  label: Text(context.tr('circ_load_older')),
                ),
        ),
      );

  @override
  void initState() {
    super.initState();
    _loadMyName();
  }

  Future<void> _loadMyName() async {
    try {
      final snap = await FirebaseFirestore.instance
          .collection('users')
          .doc(widget.phone)
          .get();
      final name = (snap.data()?['name'] ?? '').toString();
      if (name.isNotEmpty && mounted) setState(() => _myName = name);
    } catch (_) {}
  }

  @override
  void dispose() {
    _postCtrl.dispose();
    _chatCtrl.dispose();
    super.dispose();
  }

  // ─────────────────────────── Actions ───────────────────────────

  Future<void> _leave(Circle c) async {
    final ok = await _confirm(
        context.tr('circ_leave_title'),
        context.trMsg('circ_leave_body', params: {'title': c.title}),
        context.tr('circ_leave_confirm'),
        danger: true);
    if (ok != true) return;
    await _repo.leaveCircle(circleId: widget.circleId, userId: widget.phone);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _report({
    required String targetType,
    required String targetId,
  }) async {
    final reasonCtrl = TextEditingController();
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(ctx.tr('ad_report_title')),
          content: TextField(
            controller: reasonCtrl,
            maxLines: 3,
            decoration: InputDecoration(
              hintText: ctx.tr('circ_report_hint'),
              border: const OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(ctx.tr('cancel'))),
            ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(ctx.tr('submit'))),
          ],
        ),
      );
      if (ok != true) return;
      await _repo.report(
        circleId: widget.circleId,
        targetType: targetType,
        targetId: targetId,
        reporterId: widget.phone,
        reason: reasonCtrl.text.trim(),
      );
      if (mounted) _snack(context.tr('circ_report_sent'));
    } finally {
      reasonCtrl.dispose();
    }
  }

  Future<void> _sendPost() async {
    final text = _postCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await _repo.createPost(
        circleId: widget.circleId,
        post: CirclePost(
          id: '',
          authorId: widget.phone,
          authorName: _myName,
          text: text,
        ),
      );
      _postCtrl.clear();
    } catch (e) {
      if (mounted) _snack(userErrorMessage(context, e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendChat() async {
    final text = _chatCtrl.text.trim();
    if (text.isEmpty || _chatSending) return;
    setState(() => _chatSending = true);
    try {
      await _repo.sendChat(
        circleId: widget.circleId,
        senderId: widget.phone,
        senderName: _myName,
        text: text,
      );
      _chatCtrl.clear();
    } catch (e) {
      if (mounted) _snack(userErrorMessage(context, e));
    } finally {
      if (mounted) setState(() => _chatSending = false);
    }
  }

  Future<void> _createEvent() async {
    final titleCtrl = TextEditingController();
    final placeCtrl = TextEditingController();
    DateTime? picked;

    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: Text(ctx.tr('circ_event_add')),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: titleCtrl,
                    decoration: InputDecoration(
                        labelText: ctx.tr('circ_event_title_label'),
                        border: const OutlineInputBorder()),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: placeCtrl,
                    decoration: InputDecoration(
                        labelText: ctx.tr('circ_event_place_label'),
                        border: const OutlineInputBorder()),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.event),
                    label: Text(picked == null
                        ? ctx.tr('circ_event_pick_date')
                        : _fmtTime(picked)),
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: ctx,
                        initialDate: DateTime.now(),
                        firstDate:
                            DateTime.now().subtract(const Duration(days: 1)),
                        lastDate:
                            DateTime.now().add(const Duration(days: 365 * 2)),
                      );
                      if (d == null) return;
                      if (!ctx.mounted) return;
                      final t = await showTimePicker(
                          context: ctx, initialTime: TimeOfDay.now());
                      setLocal(() {
                        picked = DateTime(d.year, d.month, d.day, t?.hour ?? 0,
                            t?.minute ?? 0);
                      });
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(ctx.tr('cancel'))),
              ElevatedButton(
                onPressed: () {
                  if (titleCtrl.text.trim().isEmpty) return;
                  Navigator.pop(ctx, true);
                },
                child: Text(ctx.tr('save')),
              ),
            ],
          ),
        ),
      );

      if (saved != true) return;
      await _repo.createEvent(
        circleId: widget.circleId,
        event: CircleEvent(
          id: '',
          title: titleCtrl.text.trim(),
          place: placeCtrl.text.trim(),
          createdBy: widget.phone,
          createdByName: _myName,
          dateTime: picked,
          attendees: {widget.phone: 'yes'},
        ),
      );
    } finally {
      titleCtrl.dispose();
      placeCtrl.dispose();
    }
  }

  Future<void> _addPhoto() async {
    if (_uploading) return;
    final XFile? file =
        await _picker.pickImage(source: ImageSource.gallery, imageQuality: 90);
    if (file == null) return;
    setState(() => _uploading = true);
    try {
      final res =
          await _album.uploadImage(circleId: widget.circleId, image: file);
      await _repo.addPhoto(
        circleId: widget.circleId,
        photo: CirclePhoto(
          id: '',
          uploaderId: widget.phone,
          uploaderName: _myName,
          url: res.url,
          storagePath: res.path,
        ),
      );
    } catch (e) {
      if (mounted) {
        _snack(userErrorMessage(context, e,
            fallbackKey: 'circ_photo_upload_failed'));
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  // ─────────────────────────── Build ───────────────────────────

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Circle?>(
      stream: _circle,
      builder: (context, snap) {
        final circle = snap.data;
        final isOwner = circle?.ownerId == widget.phone;
        return DefaultTabController(
          length: 5,
          child: Scaffold(
            appBar: AppBar(
              backgroundColor: CircleScreen._accent,
              foregroundColor: Colors.white,
              title: Text(circle?.title ?? context.tr('circ_default_title')),
              actions: [
                PopupMenuButton<String>(
                  onSelected: (v) {
                    if (v == 'leave' && circle != null) _leave(circle);
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                        value: 'leave',
                        child: Text(context.tr('circ_leave_title'))),
                  ],
                ),
              ],
              bottom: TabBar(
                isScrollable: true,
                indicatorColor: Colors.white,
                tabs: [
                  Tab(text: context.tr('circ_tab_members')),
                  Tab(text: context.tr('circ_tab_feed')),
                  Tab(text: context.tr('circ_tab_events')),
                  Tab(text: context.tr('circ_tab_album')),
                  Tab(text: context.tr('bottom_chat')),
                ],
              ),
            ),
            body: TabBarView(
              children: [
                _membersTab(),
                _feedTab(isOwner),
                _eventsTab(isOwner),
                _albumTab(isOwner),
                _chatTab(),
              ],
            ),
          ),
        );
      },
    );
  }

  // ── A'zolar ──
  Widget _membersTab() {
    return StreamBuilder<List<CircleMember>>(
      stream: _members,
      builder: (context, snap) {
        final members = snap.data ?? const <CircleMember>[];
        for (final m in members) {
          if (m.userId == widget.phone &&
              m.fullName.isNotEmpty &&
              _myName.isEmpty) {
            _myName = m.fullName;
          }
        }
        if (snap.connectionState == ConnectionState.waiting &&
            members.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }
        if (members.isEmpty) {
          return Center(child: Text(context.tr('circ_no_members')));
        }
        return ListView.separated(
          padding: const EdgeInsets.all(12),
          itemCount: members.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (_, i) => _memberTile(members[i]),
        );
      },
    );
  }

  Widget _memberTile(CircleMember m) {
    final isMe = m.userId == widget.phone;
    final subtitle = [
      ...m.extraValues,
      if (m.phoneVisible && m.phone.isNotEmpty) '📞 ${m.phone}',
    ].join(' · ');
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: CircleScreen._accent.withValues(alpha: 0.15),
        child: Text(
          m.fullName.isNotEmpty
              ? m.fullName.characters.first.toUpperCase()
              : '?',
          style: const TextStyle(
              color: CircleScreen._accent, fontWeight: FontWeight.bold),
        ),
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
                m.fullName.isEmpty ? context.tr('circ_unnamed') : m.fullName,
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
          if (m.isOwner) ...[
            const SizedBox(width: 6),
            const Icon(Icons.star, size: 14, color: Colors.amber),
          ],
        ],
      ),
      subtitle: subtitle.isEmpty ? null : Text(subtitle),
      trailing: isMe
          ? null
          : IconButton(
              icon: const Icon(Icons.flag_outlined, size: 20),
              tooltip: context.tr('ad_report_title'),
              onPressed: () =>
                  _report(targetType: 'member', targetId: m.userId),
            ),
    );
  }

  // ── Lenta ──
  Widget _feedTab(bool isOwner) {
    return Column(
      children: [
        Expanded(
          child: StreamBuilder<CirclePageResult<CirclePost>>(
            stream: _posts,
            builder: (context, snap) {
              final page = snap.data;
              if (page != null) _postsFeed.onLive(page.docs, full: page.full);
              final posts = [for (final d in _postsFeed.items) d.item];
              if (snap.connectionState == ConnectionState.waiting &&
                  posts.isEmpty) {
                return const Center(child: CircularProgressIndicator());
              }
              if (posts.isEmpty) {
                return Center(child: Text(context.tr('circ_no_posts')));
              }
              final more = _postsFeed.canLoadOlder;
              return ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: posts.length + (more ? 1 : 0),
                itemBuilder: (_, i) => i < posts.length
                    ? _postTile(posts[i], isOwner)
                    : _olderButton('posts', () => _loadOlder('posts', _postsFeed,
                        (c) => _repo.fetchOlderPosts(widget.circleId, c))),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _postCtrl,
                    minLines: 1,
                    maxLines: 4,
                    decoration: InputDecoration(
                      hintText: context.tr('circ_post_hint'),
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  style: IconButton.styleFrom(
                      backgroundColor: CircleScreen._accent),
                  onPressed: _sending ? null : _sendPost,
                  icon: const Icon(Icons.send, color: Colors.white),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _postTile(CirclePost p, bool isOwner) {
    final canDelete = p.authorId == widget.phone || isOwner;
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                      p.authorName.isEmpty
                          ? context.tr('circ_member_default')
                          : p.authorName,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                ),
                Text(_fmtTime(p.createdAt),
                    style:
                        TextStyle(fontSize: 11, color: Colors.grey.shade500)),
                PopupMenuButton<String>(
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.more_horiz, size: 18),
                  onSelected: (v) {
                    if (v == 'delete') {
                      _repo.deletePost(circleId: widget.circleId, postId: p.id);
                      setState(() => _postsFeed.remove(p.id));
                    } else if (v == 'report') {
                      _report(targetType: 'post', targetId: p.id);
                    }
                  },
                  itemBuilder: (_) => [
                    if (canDelete)
                      PopupMenuItem(
                          value: 'delete', child: Text(context.tr('delete'))),
                    if (!canDelete)
                      PopupMenuItem(
                          value: 'report',
                          child: Text(context.tr('ad_report_title'))),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(p.text),
          ],
        ),
      ),
    );
  }

  // ── Uchrashuvlar ──
  Widget _eventsTab(bool isOwner) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _createEvent,
              icon: const Icon(Icons.add),
              label: Text(context.tr('circ_event_add')),
            ),
          ),
        ),
        Expanded(
          child: StreamBuilder<CirclePageResult<CircleEvent>>(
            stream: _events,
            builder: (context, snap) {
              final page = snap.data;
              if (page != null) _eventsFeed.onLive(page.docs, full: page.full);
              final events = [for (final d in _eventsFeed.items) d.item];
              if (snap.connectionState == ConnectionState.waiting &&
                  events.isEmpty) {
                return const Center(child: CircularProgressIndicator());
              }
              if (events.isEmpty) {
                return Center(child: Text(context.tr('circ_no_events')));
              }
              // Сана ўсиш тартибида — аввалги учрашувлар тугмаси рўйхат бошида.
              final head = _eventsFeed.canLoadOlder ? 1 : 0;
              return ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                itemCount: events.length + head,
                itemBuilder: (_, i) => i < head
                    ? _olderButton('events', () => _loadOlder('events', _eventsFeed,
                        (c) => _repo.fetchOlderEvents(widget.circleId, c)))
                    : _eventTile(events[i - head], isOwner),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _eventTile(CircleEvent e, bool isOwner) {
    final my = e.rsvpOf(widget.phone);
    final canDelete = e.createdBy == widget.phone || isOwner;
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(e.title,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 15)),
                ),
                if (canDelete)
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 20),
                    onPressed: () {
                      _repo.deleteEvent(circleId: widget.circleId, eventId: e.id);
                      setState(() => _eventsFeed.remove(e.id));
                    },
                  ),
              ],
            ),
            if (e.dateTime != null)
              Text('🗓 ${_fmtTime(e.dateTime)}',
                  style: TextStyle(color: Colors.grey.shade700)),
            if (e.place.isNotEmpty)
              Text('📍 ${e.place}',
                  style: TextStyle(color: Colors.grey.shade700)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                _rsvpChip(e, 'yes', context.tr('circ_rsvp_yes'), my),
                _rsvpChip(e, 'maybe', context.tr('circ_rsvp_maybe'), my),
                _rsvpChip(e, 'no', context.tr('no'), my),
                Padding(
                  padding: const EdgeInsets.only(left: 4, top: 6),
                  child: Text('✅ ${e.yesCount}',
                      style: TextStyle(color: Colors.grey.shade600)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _rsvpChip(CircleEvent e, String value, String label, String? my) {
    final selected = my == value;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      selectedColor: CircleScreen._accent.withValues(alpha: 0.2),
      onSelected: (_) => _repo.setRsvp(
        circleId: widget.circleId,
        eventId: e.id,
        userId: widget.phone,
        status: value,
      ),
    );
  }

  // ── Albom ──
  Widget _albumTab(bool isOwner) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _uploading ? null : _addPhoto,
              icon: _uploading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.add_a_photo_outlined),
              label: Text(_uploading
                  ? context.tr('loading')
                  : context.tr('circ_add_photo')),
            ),
          ),
        ),
        Expanded(
          child: StreamBuilder<CirclePageResult<CirclePhoto>>(
            stream: _photos,
            builder: (context, snap) {
              final page = snap.data;
              if (page != null) _photosFeed.onLive(page.docs, full: page.full);
              final photos = [for (final d in _photosFeed.items) d.item];
              if (snap.connectionState == ConnectionState.waiting &&
                  photos.isEmpty) {
                return const Center(child: CircularProgressIndicator());
              }
              if (photos.isEmpty) {
                return Center(child: Text(context.tr('circ_no_photos')));
              }
              return CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.all(12),
                    sliver: SliverGrid(
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (_, i) => _photoTile(photos[i], isOwner),
                        childCount: photos.length,
                      ),
                    ),
                  ),
                  if (_photosFeed.canLoadOlder)
                    SliverToBoxAdapter(
                      child: _olderButton('album', () => _loadOlder('album', _photosFeed,
                          (c) => _repo.fetchOlderPhotos(widget.circleId, c))),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _photoTile(CirclePhoto photo, bool isOwner) {
    final canDelete = photo.uploaderId == widget.phone || isOwner;
    return GestureDetector(
      onTap: () => _openPhoto(photo, canDelete),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.network(
          photo.url,
          fit: BoxFit.cover,
          loadingBuilder: (c, child, p) => p == null
              ? child
              : Container(
                  color: Colors.grey.shade200,
                  child: const Center(
                      child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2)))),
          errorBuilder: (c, e, s) => Container(
              color: Colors.grey.shade200,
              child: const Icon(Icons.broken_image, color: Colors.grey)),
        ),
      ),
    );
  }

  void _openPhoto(CirclePhoto photo, bool canDelete) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: InteractiveViewer(child: Image.network(photo.url))),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      photo.uploaderName.isEmpty ? '' : photo.uploaderName,
                      style: TextStyle(color: Colors.grey.shade600),
                    ),
                  ),
                  if (canDelete)
                    TextButton.icon(
                      icon: const Icon(Icons.delete_outline, color: Colors.red),
                      label: Text(ctx.tr('delete'),
                          style: const TextStyle(color: Colors.red)),
                      onPressed: () async {
                        Navigator.pop(ctx);
                        await _repo.deletePhoto(
                            circleId: widget.circleId, photoId: photo.id);
                        if (mounted) setState(() => _photosFeed.remove(photo.id));
                        await _album.deleteByUrl(photo.url);
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Guruh chat ──
  Widget _chatTab() {
    return Column(
      children: [
        Expanded(
          child: StreamBuilder<List<CircleChatMessage>>(
            stream: _chat,
            builder: (context, snap) {
              final msgs = snap.data ?? const <CircleChatMessage>[];
              if (snap.connectionState == ConnectionState.waiting &&
                  msgs.isEmpty) {
                return const Center(child: CircularProgressIndicator());
              }
              if (msgs.isEmpty) {
                return Center(child: Text(context.tr('circ_no_messages')));
              }
              return ListView.builder(
                reverse: true,
                padding: const EdgeInsets.all(12),
                itemCount: msgs.length,
                itemBuilder: (_, i) => _chatBubble(msgs[msgs.length - 1 - i]),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _chatCtrl,
                    minLines: 1,
                    maxLines: 4,
                    decoration: InputDecoration(
                      hintText: context.tr('circ_chat_hint'),
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  style: IconButton.styleFrom(
                      backgroundColor: CircleScreen._accent),
                  onPressed: _chatSending ? null : _sendChat,
                  icon: const Icon(Icons.send, color: Colors.white),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _chatBubble(CircleChatMessage m) {
    final isMe = m.senderId == widget.phone;
    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.74),
        decoration: BoxDecoration(
          color: isMe
              ? CircleScreen._accent.withValues(alpha: 0.9)
              : Colors.grey.shade200,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (!isMe && m.senderName.isNotEmpty)
              Text(m.senderName,
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: CircleScreen._accent)),
            Text(m.text,
                style: TextStyle(color: isMe ? Colors.white : Colors.black87)),
            Text(_fmtTime(m.createdAt),
                style: TextStyle(
                    fontSize: 9,
                    color: isMe ? Colors.white70 : Colors.grey.shade500)),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────── Helpers ───────────────────────────

  Future<bool?> _confirm(String title, String body, String okLabel,
      {bool danger = false}) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ctx.tr('no'))),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: danger
                ? ElevatedButton.styleFrom(
                    backgroundColor: Colors.red, foregroundColor: Colors.white)
                : null,
            child: Text(okLabel),
          ),
        ],
      ),
    );
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  String _fmtTime(DateTime? t) {
    if (t == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.day)}.${two(t.month)}.${t.year} ${two(t.hour)}:${two(t.minute)}';
  }
}
