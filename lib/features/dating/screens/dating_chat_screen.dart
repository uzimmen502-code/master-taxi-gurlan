import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/user_error.dart';
import '../../../models/dating_match.dart';
import '../../../repositories/dating_repository.dart';
import '../../circles/utils/circle_paged_feed.dart';
import 'dating_profile_form_screen.dart' show datingAccent;

/// Match chat — faqat o'zaro qiziqish bildirgan ikki taraf.
class DatingChatScreen extends StatefulWidget {
  const DatingChatScreen({
    super.key,
    required this.myUid,
    required this.match,
    this.repository,
  });

  final String myUid;
  final DatingMatch match;

  /// Тест учун алмаштириладиган репозиторий (бўлмаса — [DatingRepository]).
  final DatingRepository? repository;

  @override
  State<DatingChatScreen> createState() => _DatingChatScreenState();
}

class _DatingChatScreenState extends State<DatingChatScreen> {
  late final DatingRepository _repo = widget.repository ?? DatingRepository();
  final _ctrl = TextEditingController();
  bool _sending = false;

  /// Тезлик аудити 2-тўлқин (эга 2026-12-15): битта барқарор listener (initState'да) — энг янги
  /// [DatingRepository.datingChatPageSize] та; эскилари «Олдинги хабарлар» билан бетма-бет. Бирлаштириш —
  /// давралар лентасидаги [CirclePagedFeed] (ойнадан сурилиб чиққан хабар йўқолмайди).
  static const _newest = 8640000000000000;
  final _feed = CirclePagedFeed<DatingMessage>(
    idOf: (m) => m.id,
    keyOf: (m) => m.createdAt?.millisecondsSinceEpoch ?? _newest,
  );
  StreamSubscription<List<DatingMessage>>? _sub;
  bool _loadingOlder = false;

  @override
  void initState() {
    super.initState();
    _sub = _repo.watchLatestMessages(widget.match.id).listen(
      (list) {
        if (!mounted) return;
        setState(() => _feed.onLive(
              list,
              full: list.length >= DatingRepository.datingChatPageSize,
            ));
      },
      onError: (Object e) => debugPrint('[DatingChat] DATING_CHAT_STREAM_FAILED: $e'),
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _loadOlder() async {
    final before = _feed.oldest?.createdAt;
    if (before == null || _loadingOlder) return;
    setState(() => _loadingOlder = true);
    try {
      final page = await _repo.fetchOlderMessages(widget.match.id, before: before);
      if (mounted) {
        setState(() => _feed.addOlder(
              page,
              full: page.length >= DatingRepository.datingChatPageSize,
            ));
      }
    } catch (e) {
      debugPrint('[DatingChat] DATING_CHAT_LOAD_OLDER_FAILED: $e');
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(userErrorMessage(context, e))));
      }
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  Widget _olderButton() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: _loadingOlder
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : TextButton.icon(
                  key: const ValueKey('dating_chat_load_older'),
                  onPressed: _loadOlder,
                  icon: const Icon(Icons.history),
                  label: Text(context.tr('chat_load_older')),
                ),
        ),
      );

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    _ctrl.clear();
    try {
      await _repo.sendMessage(
        matchId: widget.match.id,
        senderId: widget.myUid,
        text: text,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(userErrorMessage(context, e,
                fallbackKey: 'dating_message_failed'))));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final otherName = widget.match.otherName(widget.myUid);
    return Scaffold(
      backgroundColor: const Color(0xFFF7F4F6),
      appBar: AppBar(
        title: Text(otherName.isEmpty ? context.tr('bottom_chat') : otherName),
        backgroundColor: datingAccent,
        foregroundColor: Colors.white,
      ),
      body: Column(
        children: [
          Expanded(
            child: Builder(
              builder: (context) {
                // Янгидан эскига: reverse рўйхатда 0-элемент — энг пастда (энг янги).
                final msgs = _feed.items;
                if (msgs.isEmpty) {
                  return Center(
                    child: Text(context.tr('dating_chat_empty'),
                        style: TextStyle(color: Colors.grey.shade600)),
                  );
                }
                final canLoadOlder = _feed.canLoadOlder;
                return ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.all(12),
                  itemCount: msgs.length + (canLoadOlder ? 1 : 0),
                  itemBuilder: (_, i) {
                    if (i >= msgs.length) return _olderButton();
                    final m = msgs[i];
                    final mine = m.senderId == widget.myUid;
                    return Align(
                      alignment:
                          mine ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 3),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 9),
                        constraints: BoxConstraints(
                            maxWidth:
                                MediaQuery.of(context).size.width * 0.74),
                        decoration: BoxDecoration(
                          color: mine ? datingAccent : Colors.white,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          m.text,
                          style: TextStyle(
                              color: mine ? Colors.white : Colors.black87),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
                      minLines: 1,
                      maxLines: 4,
                      decoration: InputDecoration(
                        hintText: context.tr('dating_message_hint'),
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filled(
                    style:
                        IconButton.styleFrom(backgroundColor: datingAccent),
                    onPressed: _sending ? null : _send,
                    icon: const Icon(Icons.send, color: Colors.white),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
