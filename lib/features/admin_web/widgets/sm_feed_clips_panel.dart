import 'package:cloud_functions/cloud_functions.dart' show FirebaseFunctionsException;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'product_video_stage_bar.dart' show AdminProductVideoService;

/// «AVAGram'га (Супермаркет видеолари)» (эга 2026-12-08): СМ таклифи видеоси Супермаркетда дарҳол кўринади, AVAGram
/// лентасига эса фақат шу ердаги «Рухсат» билан чиқади. Ёзиш — сервер (`adminSetTvClipFeedApproval`, аудит), рўйхат —
/// `adminListSmFeedClips`. Матнлар — админ конвенцияси (Кирилл).

/// Сервер хато коди → админ матни.
String smFeedErrorText(Object e) {
  final code = e is FirebaseFunctionsException ? e.message ?? e.code : '$e';
  if (code.contains('CLIP_NOT_SM_OFFER')) return 'Бу видео Супермаркет таклифига тегишли эмас.';
  if (code.contains('CLIP_NOT_FOUND')) return 'Видео топилмади (ўчирилган бўлиши мумкин).';
  if (code.contains('INVALID_REQUEST')) return 'Сўров нотўғри. Саҳифани янгиланг.';
  return 'Амални бажариб бўлмади. Қайта уриниб кўринг.';
}

/// Рад этиш сабаби (ихтиёрий); `null` — бекор.
class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog();

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        key: const ValueKey('smfeed_reason_dialog'),
        title: const Text('Лентага рад этиш сабаби'),
        content: SizedBox(
          width: 420,
          child: TextField(
            key: const ValueKey('smfeed_reason'),
            controller: _ctrl,
            maxLength: 300,
            decoration: const InputDecoration(
              labelText: 'Сабаб (ихтиёрий)',
              helperText: 'Видео Супермаркетда кўринишда қолади — фақат AVAGram лентасига чиқмайди.',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Бекор')),
          FilledButton(
            key: const ValueKey('smfeed_reason_ok'),
            onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
            child: const Text('Рад этиш'),
          ),
        ],
      );
}

class SmFeedClipsPanel extends StatefulWidget {
  const SmFeedClipsPanel({super.key, this.service});

  final AdminProductVideoService? service;

  @override
  State<SmFeedClipsPanel> createState() => _SmFeedClipsPanelState();
}

class _SmFeedClipsPanelState extends State<SmFeedClipsPanel> {
  late final AdminProductVideoService _svc = widget.service ?? AdminProductVideoService();
  String _state = 'pending';
  List<Map<String, dynamic>> _clips = const [];
  String? _cursor;
  bool _loading = true;
  String? _error;
  final Set<String> _busy = {};
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await _svc.listSmFeedClips(state: _state, cursor: more ? _cursor : null);
      if (!mounted || seq != _seq) return;
      setState(() {
        _clips = more ? [..._clips, ...r.clips] : r.clips;
        _cursor = r.nextCursor;
      });
    } catch (e) {
      if (mounted && seq == _seq) setState(() => _error = smFeedErrorText(e));
    } finally {
      if (mounted && seq == _seq) setState(() => _loading = false);
    }
  }

  Future<String?> _askReason() => showDialog<String>(context: context, builder: (_) => const _ReasonDialog());

  Future<void> _decide(Map<String, dynamic> c, String decision) async {
    final id = '${c['clipId']}';
    var reason = '';
    if (decision == 'reject') {
      final r = await _askReason();
      if (r == null) return;
      reason = r;
    }
    setState(() => _busy.add(id));
    try {
      await _svc.setFeedApproval(clipId: id, decision: decision, reason: reason);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(decision == 'approve' ? 'AVAGram лентасига рухсат берилди: ${c['title'] ?? ''}' : 'Лентага рад этилди: ${c['title'] ?? ''}'),
      ));
      // Ҳолат ўзгарди — жорий фильтр рўйхатидан чиқади.
      setState(() => _clips = [for (final x in _clips) if ('${x['clipId']}' != id) x]);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: Colors.red, content: Text(smFeedErrorText(e))));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  String _date(Object? ms) {
    if (ms is! num) return '—';
    final d = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
    String two(int x) => x.toString().padLeft(2, '0');
    return '${two(d.day)}.${two(d.month)} ${two(d.hour)}:${two(d.minute)}';
  }

  Widget _card(Map<String, dynamic> c) {
    final id = '${c['clipId']}';
    final poster = '${c['posterUrl'] ?? ''}';
    final video = '${c['videoUrl'] ?? ''}';
    final busy = _busy.contains(id);
    final reason = '${c['feedApprovalReason'] ?? ''}'.trim();
    return Container(
      key: ValueKey('smfeed_clip_$id'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFE0E0E0))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: 72,
            height: 96,
            color: const Color(0xFFEEEEEE),
            child: poster.isEmpty
                ? const Icon(Icons.play_circle_outline, color: Colors.black38)
                : Image.network(poster, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.play_circle_outline, color: Colors.black38)),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${c['title'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
            const SizedBox(height: 2),
            Text('${c['ownerName'] ?? ''} · ${c['districtId'] ?? ''} · ${_date(c['createdAtMs'])}',
                style: const TextStyle(fontSize: 12, color: Colors.black54)),
            Text('Таклиф: ${c['productId'] ?? ''}', style: const TextStyle(fontSize: 12, color: Colors.black54)),
            if (reason.isNotEmpty) Text('Сабаб: $reason', style: const TextStyle(fontSize: 12, color: Colors.red)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 6, children: [
              if (video.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => launchUrl(Uri.parse(video), mode: LaunchMode.externalApplication),
                  icon: const Icon(Icons.play_arrow, size: 18),
                  label: const Text('Кўриш'),
                ),
              if (_state != 'approved')
                FilledButton.icon(
                  key: ValueKey('smfeed_approve_$id'),
                  onPressed: busy ? null : () => _decide(c, 'approve'),
                  icon: const Icon(Icons.check, size: 18),
                  label: const Text('Рухсат'),
                ),
              if (_state != 'rejected')
                OutlinedButton.icon(
                  key: ValueKey('smfeed_reject_$id'),
                  onPressed: busy ? null : () => _decide(c, 'reject'),
                  style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
                  icon: const Icon(Icons.block, size: 18),
                  label: const Text('Рад'),
                ),
            ]),
          ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text(
          'Супермаркет таклифи видеолари Супермаркетда дарҳол кўринади. AVAGram лентасига — фақат «Рухсат» берилгач.',
          style: TextStyle(color: Colors.black54, fontSize: 12.5),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          for (final (v, l) in const [('pending', 'Кутилмоқда'), ('approved', 'Рухсат берилган'), ('rejected', 'Рад этилган')])
            ChoiceChip(
              key: ValueKey('smfeed_state_$v'),
              label: Text(l),
              selected: _state == v,
              onSelected: (_) {
                if (_state == v) return;
                setState(() => _state = v);
                _load();
              },
            ),
        ]),
        const SizedBox(height: 10),
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_error!, style: const TextStyle(color: Colors.red))),
        Expanded(
          child: _clips.isEmpty
              ? Center(child: _loading ? const CircularProgressIndicator() : const Text('Видео йўқ', key: ValueKey('smfeed_empty')))
              : ListView(key: const ValueKey('smfeed_list'), children: [
                  ..._clips.map(_card),
                  if (_cursor != null)
                    Center(
                      child: OutlinedButton(
                        key: const ValueKey('smfeed_more'),
                        onPressed: _loading ? null : () => _load(more: true),
                        child: const Text('Яна юклаш'),
                      ),
                    ),
                ]),
        ),
      ]),
    );
  }
}
