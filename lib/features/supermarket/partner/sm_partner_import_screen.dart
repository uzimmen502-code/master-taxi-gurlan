import 'dart:math';

import 'package:cloud_functions/cloud_functions.dart' show FirebaseFunctionsException;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show Uint8List;
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../admin_web/services/admin_supermarket_service.dart' show SmImportPreview, SmImportResult, kSmImportMaxBytes;
import '../../bulk_images/bulk_images_screen.dart';
import '../../bulk_images/bulk_images_service.dart' show BulkImagesScope;
import '../domain/sm_import_errors.dart';
import 'sm_partner_service.dart';

/// Ҳамкор хатоси → фойдаланувчи матни (сервер `messages` 3 тилда; ички код кўрсатилмайди — CLAUDE.md 25).
String smpErrorText(BuildContext context, Object e) {
  final lang = context.contentLang;
  if (e is FirebaseFunctionsException && e.details is Map) {
    final d = e.details as Map;
    final m = d['messages'];
    if (m is Map && m[lang] != null) return '${m[lang]}';
    if ('${d['code']}' == 'PARTNER_NOT_APPROVED') return context.tr('smp_not_approved');
  }
  return context.tr('smp_err_generic');
}

/// «Кўп маҳсулот қўшиш» (эга 2026-12-07, кабинет қайта дизайни «маъқул»): аввал кабинетнинг тепасидаги Excel блоки —
/// энди алоҳида 3 қадамли экран: 1) шаблон, 2) файл + текширув натижаси + юклаш, 3) расмлар (оммавий юклаш экрани).
/// Бизнес мантиқ ЎЗГАРМАДИ: ўша callable'лар (импорт шаблони / текширув / тасдиқ) ва ўша [BulkImagesScreen].
class SmPartnerImportScreen extends StatefulWidget {
  const SmPartnerImportScreen({super.key, required this.service, this.pickFile, this.bulkImagesScreen, this.onChanged});

  final SmPartnerService service;

  /// Тест учун; сукут — тизим файл танлагичи (.xlsx).
  final Future<({String name, Uint8List bytes})?> Function()? pickFile;

  /// Тест учун: «Расмларни оммавий юклаш» экрани (сукут — [BulkImagesScreen] smPartner).
  final Widget Function()? bulkImagesScreen;

  /// Маҳсулотлар ўзгарди (импорт ёки расмлар) — кабинет рўйхатини янгилайди.
  final Future<void> Function()? onChanged;

  @override
  State<SmPartnerImportScreen> createState() => _SmPartnerImportScreenState();
}

class _SmPartnerImportScreenState extends State<SmPartnerImportScreen> {
  bool _busy = false;
  String? _error;
  bool _templateDone = false;
  bool _photosDone = false;
  SmImportPreview? _preview;
  SmImportResult? _result;

  Future<void> _run(Future<void> Function() job) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await job();
    } catch (e) {
      if (mounted) setState(() => _error = smpErrorText(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _template() => _run(() async {
        final t = await widget.service.importTemplate();
        await Share.shareXFiles([
          XFile.fromData(t.bytes, name: t.fileName, mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'),
        ], fileNameOverrides: [t.fileName]);
        if (mounted) setState(() => _templateDone = true);
      });

  Future<void> _pickAndPreview() async {
    final f = await (widget.pickFile ?? _systemPick)();
    if (f == null || !mounted) return;
    // Катта файл юборилмайди (callable 10 МБ чегарасидан ошса умумий хато чиқарди) — эга 2026-11-28: 7 МБ.
    if (f.bytes.length > kSmImportMaxBytes) {
      setState(() => _error = context.tr('wsimp_err_file_too_large'));
      return;
    }
    final rid = 'smp${DateTime.now().microsecondsSinceEpoch}${Random().nextInt(1 << 20)}';
    await _run(() async {
      final p = await widget.service.importPreview(fileName: f.name, bytes: f.bytes, clientRequestId: rid);
      if (mounted) {
        setState(() {
          _preview = p;
          _result = null;
        });
      }
    });
  }

  Future<void> _confirm() => _run(() async {
        final r = await widget.service.importConfirm(_preview!.batchId);
        if (!mounted) return;
        setState(() {
          _result = r;
          if (!r.isPartial) _preview = null;
        });
        await widget.onChanged?.call();
      });

  Future<void> _openBulkImages() async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => widget.bulkImagesScreen?.call() ?? const BulkImagesScreen(scope: BulkImagesScope.smPartner)),
    );
    if (changed == true) {
      if (mounted) setState(() => _photosDone = true);
      await widget.onChanged?.call();
    }
  }

  static Future<({String name, Uint8List bytes})?> _systemPick() async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['xlsx'], withData: true);
    final f = picked?.files.single;
    final bytes = f?.bytes;
    if (f == null || bytes == null) return null;
    return (name: f.name, bytes: bytes);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final p = _preview;
    final r = _result;
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: Text(context.tr('smp_bulk_screen_title'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Text(context.tr('smp_bulk_intro'), style: TextStyle(fontSize: 15, height: 1.35, color: c.ink)),
          const SizedBox(height: 12),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(_error!, key: const ValueKey('smp_error'), style: TextStyle(color: c.danger, fontSize: 14)),
            ),
          _StepCard(
            n: 1,
            done: _templateDone,
            title: context.tr('smp_step1_title'),
            body: context.tr('smp_step1_body'),
            children: [
              OutlinedButton.icon(
                key: const ValueKey('smp_template'),
                onPressed: _busy ? null : _template,
                icon: const Icon(Icons.download_rounded),
                label: Text(context.tr('smp_import_template')),
              ),
            ],
          ),
          _StepCard(
            n: 2,
            done: r != null && r.failed == 0 && !r.isPartial,
            title: context.tr('smp_step2_title'),
            body: context.tr('smp_step2_body'),
            children: [
              FilledButton.icon(
                key: const ValueKey('smp_pick'),
                onPressed: _busy ? null : _pickAndPreview,
                icon: const Icon(Icons.upload_file_rounded),
                label: Text(context.tr('smp_import_pick')),
              ),
              if (p != null)
                _Note(
                  key: const ValueKey('smp_preview_box'),
                  color: p.errors > 0 ? c.warnSoft : c.okSoft,
                  children: [
                    Text(
                      context
                          .tr('smp_import_preview')
                          .replaceAll('{create}', '${p.create}')
                          .replaceAll('{update}', '${p.update}')
                          .replaceAll('{errors}', '${p.errors}'),
                      key: const ValueKey('smp_preview'),
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.ink),
                    ),
                    for (final row in p.errorRows.take(20))
                      Text('#${row.row} ${row.key}: ${smImportErrorsText(row.errors, context.tr)}',
                          style: TextStyle(color: c.danger, fontSize: 13)),
                  ],
                ),
              if (p != null && p.canConfirm)
                FilledButton(
                  key: const ValueKey('smp_confirm'),
                  onPressed: _busy ? null : _confirm,
                  child: Text(context.tr('smp_import_confirm_n').replaceAll('{n}', '${p.create + p.update}')),
                ),
              if (r != null)
                _Note(
                  color: r.failed > 0 ? c.warnSoft : c.okSoft,
                  children: [
                    Text(
                      context
                          .tr('smp_import_done')
                          .replaceAll('{created}', '${r.created}')
                          .replaceAll('{updated}', '${r.updated}')
                          .replaceAll('{errors}', '${r.failed}'),
                      key: const ValueKey('smp_result'),
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.ink),
                    ),
                  ],
                ),
              if (_busy) const LinearProgressIndicator(key: ValueKey('smp_import_busy')),
            ],
          ),
          _StepCard(
            n: 3,
            done: _photosDone,
            title: context.tr('smp_step3_title'),
            body: context.tr('smp_step3_body'),
            children: [
              OutlinedButton.icon(
                key: const ValueKey('smp_bulk_images'),
                onPressed: _busy ? null : _openBulkImages,
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(context.tr('smp_step3_btn')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Қадам карточкаси: рақам (бажарилса — белги), сарлавҳа, изоҳ, амаллар.
class _StepCard extends StatelessWidget {
  const _StepCard({required this.n, required this.done, required this.title, required this.body, required this.children});

  final int n;
  final bool done;
  final String title;
  final String body;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Container(
      key: ValueKey('smp_step_$n'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: c.line)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CircleAvatar(
          key: ValueKey(done ? 'smp_step_${n}_done' : 'smp_step_${n}_todo'),
          radius: 15,
          backgroundColor: done ? c.ok : c.brand,
          child: done
              ? const Icon(Icons.check_rounded, size: 18, color: Colors.white)
              : Text('$n', style: TextStyle(fontWeight: FontWeight.w800, color: c.brandInk)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.ink)),
            const SizedBox(height: 4),
            Text(body, style: TextStyle(fontSize: 14, height: 1.35, color: c.ink2)),
            for (final w in children) ...[const SizedBox(height: 10), w],
          ]),
        ),
      ]),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({super.key, required this.color, required this.children});

  final Color color;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(10)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      );
}
