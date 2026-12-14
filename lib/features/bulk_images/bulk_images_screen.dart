import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/l10n/l10n_extension.dart';
import 'bulk_images_service.dart';

/// «Расмларни оммавий юклаш» (эга 2026-11-29): файллар/ZIP танлаш → staging'га юклаш (прогресс) → текширув
/// жадвали (мос / мос эмас / хато) → «Тасдиқлаш» → натижа. Улгуржи/Хитой, супермаркет админи ва ҳамкорида бир хил.
class BulkImagesScreen extends StatefulWidget {
  const BulkImagesScreen({super.key, required this.scope, this.market, this.businessId, this.service, this.pickFiles, this.newRequestId});

  /// [BulkImagesScope.business] — шу объект каталоги (эга 2026-11-29).
  final String? businessId;

  final BulkImagesScope scope;

  /// Улгуржи: `wholesale` | `china`; супермаркетда `null`.
  final String? market;

  /// Тест учун алмаштирилади.
  final BulkImagesService? service;
  final Future<List<BulkPickedFile>?> Function()? pickFiles;
  final String Function()? newRequestId;

  @override
  State<BulkImagesScreen> createState() => _BulkImagesScreenState();
}

class _BulkImagesScreenState extends State<BulkImagesScreen> {
  late final BulkImagesService _svc = widget.service ?? BulkImagesService();

  bool _busy = false;
  String _busyText = '';
  String? _errorKey;
  List<BulkSkipped> _skipped = const [];
  BulkImagesPreview? _preview;
  BulkImagesResult? _result;
  bool _changed = false;

  Future<void> _run(Future<void> Function() fn) async {
    setState(() {
      _busy = true;
      _errorKey = null;
    });
    try {
      await fn();
    } catch (e) {
      debugPrint('[BulkImages] ${widget.scope.name} failed: $e');
      if (mounted) setState(() => _errorKey = bulkImagesErrorKey(bulkImagesExceptionCode(e)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _busyAs(String text) {
    if (mounted) setState(() => _busyText = text);
  }

  static Future<List<BulkPickedFile>?> _systemPick() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'zip'],
      allowMultiple: true,
      withData: true,
    );
    if (picked == null) return null;
    return [
      for (final f in picked.files)
        if (f.bytes != null) (name: f.name, bytes: f.bytes!),
    ];
  }

  Future<void> _pick() async {
    final picked = await (widget.pickFiles ?? _systemPick)();
    if (picked == null || picked.isEmpty || !mounted) return;
    final requestId = (widget.newRequestId ?? BulkImagesService.newRequestId)();
    final preparing = context.tr('bimg_preparing');
    final checking = context.tr('bimg_checking');
    final uploading = context.tr('bimg_uploading');
    String progress(int done, int total) => uploading.replaceAll('{done}', '$done').replaceAll('{total}', '$total');
    await _run(() async {
      _busyAs(preparing);
      // ZIP — алоҳида isolate'да (2-тўлқин, эга 2026-12-15): 100 МБ гача архивда экран қотмайди.
      final prep = await prepareBulkImageFilesAsync(picked);
      if (!mounted) return;
      setState(() {
        _skipped = prep.skipped;
        _preview = null;
        _result = null;
      });
      if (prep.files.isEmpty) throw const BulkImagesException('NO_FILES');
      _busyAs(progress(0, prep.files.length));
      await _svc.upload(
        requestId: requestId,
        files: prep.files,
        onProgress: (done, all) => _busyAs(progress(done, all)),
      );
      _busyAs(checking);
      final p = await _svc.preview(widget.scope, requestId: requestId, market: widget.market, businessId: widget.businessId);
      if (mounted) setState(() => _preview = p);
    });
  }

  Future<void> _confirm() async {
    final batchId = _result?.batchId ?? _preview?.batchId ?? '';
    if (batchId.isEmpty) return;
    await _run(() async {
      _busyAs(context.tr('bimg_importing'));
      final r = await _svc.confirm(widget.scope, batchId, businessId: widget.businessId);
      if (!mounted) return;
      setState(() {
        _result = r;
        _changed = _changed || r.replaced + r.added > 0;
      });
    });
  }

  void _reset() => setState(() {
        _preview = null;
        _result = null;
        _skipped = const [];
        _errorKey = null;
      });

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) Navigator.pop(context, _changed);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('bimg_title')),
          leading: BackButton(onPressed: _busy ? null : () => Navigator.pop(context, _changed)),
        ),
        body: ListView(
          key: const ValueKey('bimg-list'),
          padding: const EdgeInsets.all(16),
          children: [
            if (_result != null)
              ..._resultView(_result!)
            else if (_preview != null)
              ..._previewView(_preview!)
            else
              ..._startView(),
            if (_busy) ...[
              const SizedBox(height: 16),
              Row(children: [
                const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 12),
                Expanded(child: Text(_busyText, key: const ValueKey('bimg-busy'))),
              ]),
            ],
            if (_errorKey != null) ...[
              const SizedBox(height: 16),
              Container(
                key: const ValueKey('bimg-error'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10)),
                child: Text(context.tr(_errorKey!), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w600)),
              ),
            ],
            if (_skipped.isNotEmpty) ..._skippedView(),
          ],
        ),
      ),
    );
  }

  List<Widget> _startView() {
    final single = widget.scope.maxSlots == 1;
    return [
      Text(
        single ? context.tr('bimg_rule_help_single') : context.tr('bimg_rule_help').replaceAll('{max}', '${widget.scope.maxSlots}'),
        key: const ValueKey('bimg-help'),
      ),
      const SizedBox(height: 8),
      Text(context.tr('bimg_replace_note'), style: TextStyle(fontSize: 13, color: Colors.grey.shade700)),
      const SizedBox(height: 16),
      FilledButton.icon(
        key: const ValueKey('bimg-pick'),
        onPressed: _busy ? null : _pick,
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        icon: const Icon(Icons.photo_library_outlined),
        label: Text(context.tr('bimg_pick_btn')),
      ),
    ];
  }

  Widget _chip(String label, int value, [Color? color]) {
    final c = color ?? Colors.black87;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(20)),
      child: Text('$label: $value', style: TextStyle(color: c, fontWeight: FontWeight.w600)),
    );
  }

  String _rowText(BulkImageRow r) {
    if (r.isError) {
      return (r.errors.isEmpty ? const ['WRITE_FAILED'] : r.errors).map((c) => context.tr(bulkImagesErrorKey(c))).toSet().join(' · ');
    }
    final key = switch (r.status) {
      'replace' => 'bimg_row_replace',
      'add' => 'bimg_row_add',
      'replaced' => 'bimg_row_replaced',
      'added' => 'bimg_row_added',
      'unchanged' => 'bimg_row_unchanged',
      _ => 'bimg_row_pending',
    };
    return context.tr(key).replaceAll('{n}', '${r.position}');
  }

  Widget _rowTile(BulkImageRow r) => ListTile(
        key: ValueKey('bimg-row-${r.file}'),
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: Icon(r.isError ? Icons.error_outline : Icons.check_circle_outline, color: r.isError ? Colors.red : Colors.green),
        title: Text([r.file, if (r.title.isNotEmpty) r.title].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(_rowText(r), style: TextStyle(color: r.isError ? Colors.red : null)),
      );

  List<Widget> _previewView(BulkImagesPreview p) => [
        Text(context.tr('bimg_preview_title'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          _chip(context.tr('bimg_count_ready'), p.ready, Colors.green),
          _chip(context.tr('bimg_count_errors'), p.errors, Colors.red),
          _chip(context.tr('bimg_count_replace'), p.replace),
          _chip(context.tr('bimg_count_add'), p.add),
          _chip(context.tr('bimg_count_products'), p.products),
        ]),
        const SizedBox(height: 12),
        FilledButton(
          key: const ValueKey('bimg-confirm'),
          onPressed: _busy || !p.canConfirm ? null : _confirm,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          child: Text(p.canConfirm ? context.tr('bimg_confirm_btn').replaceAll('{n}', '${p.ready}') : context.tr('bimg_nothing')),
        ),
        TextButton(
          key: const ValueKey('bimg-reset'),
          onPressed: _busy ? null : _reset,
          style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          child: Text(context.tr('bimg_choose_other')),
        ),
        if (p.errorRows.isNotEmpty) ...[
          Text(context.tr('bimg_unmatched_title'), style: const TextStyle(fontWeight: FontWeight.w700)),
          for (final r in p.errorRows) _rowTile(r),
          const SizedBox(height: 8),
        ],
        if (p.okRows.isNotEmpty) ...[
          Text(context.tr('bimg_matched_title'), style: const TextStyle(fontWeight: FontWeight.w700)),
          for (final r in p.okRows) _rowTile(r),
        ],
        const SizedBox(height: 12),
        Text(
          context.tr('bimg_quota').replaceAll('{used}', '${p.quotaUsed}').replaceAll('{max}', '${p.quotaMax}'),
          style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
        ),
      ];

  List<Widget> _resultView(BulkImagesResult r) => [
        Icon(r.isPartial ? Icons.hourglass_bottom : Icons.check_circle_outline, size: 48, color: r.isPartial ? Colors.orange : Colors.green),
        const SizedBox(height: 8),
        Text(
          context.tr(r.isPartial ? 'bimg_result_partial' : 'bimg_result_done'),
          key: const ValueKey('bimg-result'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
          _chip(context.tr('bimg_count_replaced'), r.replaced, Colors.green),
          _chip(context.tr('bimg_count_added'), r.added, Colors.green),
          _chip(context.tr('bimg_count_unchanged'), r.unchanged),
          _chip(context.tr('bimg_count_errors'), r.failed, Colors.red),
          if (r.pending > 0) _chip(context.tr('bimg_count_pending'), r.pending, Colors.orange),
        ]),
        if ((widget.scope == BulkImagesScope.wholesale || widget.scope == BulkImagesScope.business) &&
            r.replaced + r.added > 0) ...[
          const SizedBox(height: 8),
          Text(context.tr('bimg_moderation_note'), textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: Colors.grey.shade700)),
        ],
        const SizedBox(height: 12),
        if (r.isPartial)
          FilledButton(
            key: const ValueKey('bimg-continue'),
            onPressed: _busy ? null : _confirm,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: Text(context.tr('bimg_continue_btn')),
          )
        else
          FilledButton(
            key: const ValueKey('bimg-done'),
            onPressed: () => Navigator.pop(context, _changed),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: Text(context.tr('bimg_done_btn')),
          ),
        if (r.errorRows.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(context.tr('bimg_unmatched_title'), style: const TextStyle(fontWeight: FontWeight.w700)),
          for (final e in r.errorRows) _rowTile(e),
        ],
      ];

  List<Widget> _skippedView() => [
        const SizedBox(height: 16),
        Text(context.tr('bimg_skipped_title').replaceAll('{n}', '${_skipped.length}'),
            key: const ValueKey('bimg-skipped'), style: const TextStyle(fontWeight: FontWeight.w700)),
        for (final s in _skipped.take(200))
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.block, color: Colors.orange),
            title: Text(s.name),
            subtitle: Text(context.tr(bulkImagesErrorKey(s.code))),
          ),
      ];
}
