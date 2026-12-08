import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

/// «Маҳсулот видеоси (10 с)» босқичи (эга 2026-12-07): `adminGetProductVideoConfig` / `adminSetProductVideoConfig`
/// (сервер ёзади ва аудит қилади). Ўчиқ — маҳсулот шаклларида 10 сониялик видео плиткаси йўқ (бугунгидек).
class AdminProductVideoService {
  AdminProductVideoService({FirebaseFunctions? functions}) : _functions = functions;

  final FirebaseFunctions? _functions;
  FirebaseFunctions get _fns => _functions ?? FirebaseFunctions.instance;

  Future<({String stage, List<String> internalPhones, List<String> pilotDistrictIds})> load() async {
    final r = await _fns.httpsCallable('adminGetProductVideoConfig').call<Object?>();
    final d = r.data is Map ? r.data as Map : const {};
    List<String> list(Object? v) => v is List ? [for (final e in v) '$e'] : const [];
    return (
      stage: '${d['stage'] ?? 'off'}',
      internalPhones: list(d['internalPhones']),
      pilotDistrictIds: list(d['pilotDistrictIds']),
    );
  }

  Future<void> save({required String stage, required List<String> internalPhones, required List<String> pilotDistrictIds}) async {
    await _fns.httpsCallable('adminSetProductVideoConfig').call<Object?>({
      'stage': stage,
      'internalPhones': internalPhones,
      'pilotDistrictIds': pilotDistrictIds,
    });
  }

  /// «AVAGram'га (Супермаркет видеолари)» (эга 2026-12-08): { state?: pending|approved|rejected, cursor? } →
  /// {clips:[{clipId,title,ownerName,productId,posterUrl,videoUrl,hlsUrl,districtId,createdAtMs,feedApproval,
  /// feedApprovalReason}], nextCursor}.
  Future<({List<Map<String, dynamic>> clips, String? nextCursor})> listSmFeedClips({String state = 'pending', String? cursor}) async {
    final r = await _fns.httpsCallable('adminListSmFeedClips').call<Object?>({
      'state': state,
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
    });
    final d = r.data is Map ? r.data as Map : const {};
    final next = '${d['nextCursor'] ?? ''}';
    return (
      clips: [for (final c in (d['clips'] is List ? d['clips'] as List : const [])) if (c is Map) Map<String, dynamic>.from(c)],
      nextCursor: next.isEmpty ? null : next,
    );
  }

  /// Лентага рухсат: decision approve | reject (сабаб ихтиёрий) → янги feedApproval. Идемпотент (сервер).
  Future<String> setFeedApproval({required String clipId, required String decision, String reason = ''}) async {
    final r = await _fns.httpsCallable('adminSetTvClipFeedApproval').call<Object?>({
      'clipId': clipId,
      'decision': decision,
      if (reason.trim().isNotEmpty) 'reason': reason.trim(),
    });
    final d = r.data is Map ? r.data as Map : const {};
    return '${d['feedApproval'] ?? ''}';
  }
}

class ProductVideoStageBar extends StatefulWidget {
  const ProductVideoStageBar({super.key, this.service});

  final AdminProductVideoService? service;

  @override
  State<ProductVideoStageBar> createState() => _ProductVideoStageBarState();
}

class _ProductVideoStageBarState extends State<ProductVideoStageBar> {
  late final AdminProductVideoService _svc = widget.service ?? AdminProductVideoService();
  final _phones = TextEditingController();
  final _pilot = TextEditingController();
  String _stage = 'off';
  bool _loaded = false;
  bool _busy = false;
  String? _error;

  static const _labels = {'off': 'Ўчиқ', 'internal': 'Ички', 'pilot': 'Пилот', 'public': 'Ҳамма'};

  @override
  void dispose() {
    _phones.dispose();
    _pilot.dispose();
    super.dispose();
  }

  List<String> _split(String s) => [for (final p in s.split(RegExp(r'[,\s]+'))) if (p.trim().isNotEmpty) p.trim()];

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final c = await _svc.load();
      if (!mounted) return;
      setState(() {
        _stage = _labels.containsKey(c.stage) ? c.stage : 'off';
        _phones.text = c.internalPhones.join(', ');
        _pilot.text = c.pilotDistrictIds.join(', ');
        _loaded = true;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Юкланмади. Қайта уриниб кўринг.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _svc.save(stage: _stage, internalPhones: _split(_phones.text), pilotDistrictIds: _split(_pilot.text));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Созлама сақланди')));
    } catch (e) {
      final denied = e is FirebaseFunctionsException && e.code == 'permission-denied';
      if (mounted) setState(() => _error = denied ? 'Рухсат йўқ (фақат админ).' : 'Сақланмади. Қайта уриниб кўринг.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('product-video-stage-bar'),
      margin: const EdgeInsets.fromLTRB(18, 4, 18, 4),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
      child: ExpansionTile(
        title: const Text('Маҳсулот видеоси (10 с)', style: TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(_loaded ? 'Босқич: ${_labels[_stage]}' : 'Маҳсулот шаклларида 10 сониялик видео — босқичма-босқич'),
        onExpansionChanged: (open) {
          if (open && !_loaded && !_busy) _load();
        },
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Ўчиқ — шакллар бугунгидек. Ички — фақат рўйхатдаги телефонлар. Пилот — танланган туманлар. Ҳамма — барча сотувчилар.',
            style: TextStyle(color: Colors.black54),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            for (final st in _labels.keys)
              ChoiceChip(
                key: ValueKey('product-video-stage-$st'),
                label: Text(_labels[st]!),
                selected: _stage == st,
                onSelected: _busy || !_loaded ? null : (_) => setState(() => _stage = st),
              ),
          ]),
          const SizedBox(height: 10),
          TextField(
            controller: _phones,
            enabled: _loaded,
            decoration: const InputDecoration(labelText: 'Ички синовчилар (998…, вергул билан)', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _pilot,
            enabled: _loaded,
            decoration: const InputDecoration(labelText: 'Пилот туманлар ID (вергул билан)', border: OutlineInputBorder()),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: Colors.red)),
          ],
          const SizedBox(height: 10),
          Row(children: [
            FilledButton(
              key: const ValueKey('product-video-stage-save'),
              onPressed: _busy || !_loaded ? null : _save,
              child: const Text('Босқични сақлаш'),
            ),
            const SizedBox(width: 8),
            if (_busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            if (!_loaded && !_busy) TextButton(onPressed: _load, child: const Text('Юклаш')),
          ]),
        ],
      ),
    );
  }
}
