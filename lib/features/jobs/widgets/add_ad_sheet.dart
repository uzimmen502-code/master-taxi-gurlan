import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../models/job_ad.dart';
import '../../../core/theme/app_theme.dart';
import '../controllers/jobs_controller.dart';
import '../jobs_colors.dart';
import '../jobs_sections.dart';
import '../screens/jobs_my_ads_screen.dart';
import 'urgent_toggle.dart';
import '../../tv_market/services/tv_clip_link.dart';
import '../../tv_market/widgets/tv_clip_link_widgets.dart';

/// Янги эълон қўшиш bottom sheet — тур танлаш.
///
/// Хато йўли: турни танлашсиз эълон юбормайди. Ҳар бир тур ўз муддатига эга.
/// Юборилди: сервер ҳолати (`active` — дарҳол лентада, бошқаси — текширувда); `null` — юборилмади (йўриқнома
/// маслаҳати учун, эга 2026-12-20 G2).
/// [initialTitle] (эга 2026-12-23, «AVA ёрдамчиси»): сарлавҳа олдиндан ёзилади; юбориш — фақат фойдаланувчи босса.
Future<String?> showAddAdSheet({
  required BuildContext context,
  required JobsController controller,
  AdKind? presetKind,
  String initialTitle = '',
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetCtx) => Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(sheetCtx).viewInsets.bottom),
      child: ChangeNotifierProvider<JobsController>.value(
        value: controller,
        child: _AddAdView(presetKind: presetKind, initialTitle: initialTitle),
      ),
    ),
  );
}

class _AddAdView extends StatefulWidget {
  const _AddAdView({this.presetKind, this.initialTitle = ''});

  final AdKind? presetKind;
  final String initialTitle;

  @override
  State<_AddAdView> createState() => _AddAdViewState();
}

class _AddAdViewState extends State<_AddAdView> {
  late final _titleCtrl = TextEditingController(text: widget.initialTitle.trim());
  final _textCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();

  late AdKind _kind = widget.presetKind ?? AdKind.ad;
  bool _isUrgent = false;
  bool _submitting = false;

  /// Шу варақа учун бир марта: тармоқ узилиб тугма қайта босилганда эълон
  /// такрорланмасин (сервер `requestId` бўйича дубликатни аниқлайди).
  final String _requestSeed = JobsController.newRequestSeed();

  /// Эълондан кейин видео жойлаш (ихтиёрий, [TvClipLink]).
  bool _withVideo = false;

  Color get _color => JobsColors.accentFor(_kind);

  String get _titleHint {
    switch (_kind) {
      case AdKind.work:
        return context.tr('jobs_form_title_hint_work');
      case AdKind.service:
        return context.tr('jobs_form_title_hint_service');
      case AdKind.ad:
        return context.tr('jobs_form_title_hint_ad');
    }
  }

  String get _hint {
    switch (_kind) {
      case AdKind.work:
        return context.tr('jobs_form_text_hint_work');
      case AdKind.service:
        return context.tr('jobs_form_text_hint_service');
      case AdKind.ad:
        return context.tr('jobs_form_text_hint_ad');
    }
  }

  int get _visibleDays {
    if (_isUrgent && _kind.userCanMarkUrgent) {
      return AdKindX.urgentExpiryDays;
    }
    return _kind.expiresInDays;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _textCtrl.dispose();
    _priceCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final c = context.read<JobsController>();
    setState(() => _submitting = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final withVideo = _withVideo;
    final kind = _kind;
    final result = await c.submitAd(
      type: _kind.key,
      title: _titleCtrl.text,
      text: _textCtrl.text,
      priceText: _priceCtrl.text,
      isUrgent: _isUrgent && _kind.userCanMarkUrgent,
      requestSeed: _requestSeed,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (!result.success) {
      final key = result.error ?? 'jobs_err_post';
      messenger.showSnackBar(SnackBar(
        content: Text(context.trMsg(key)),
        // Кунлик лимит — огоҳлантириш (олдинги "⚠️" матн текширувининг ўрнига).
        backgroundColor: key.startsWith('jobs_err_daily_limit')
            ? Colors.orange.shade800
            : JobsColors.urgent,
        behavior: SnackBarBehavior.floating,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ));
      return;
    }
    final live = result.status == 'active';
    // Матнлар варақа ёпилишидан ОЛДИН (ёпилгандан кейин context яроқсиз).
    final message =
        context.tr(JobsSections.postedKeyFor(kind, live: live));
    final viewLabel = context.tr('jobs_view_my');
    navigator.pop(live ? 'active' : 'review');
    messenger.showSnackBar(SnackBar(
      content: Text(message, style: const TextStyle(color: JobsColors.onBar)),
      backgroundColor: _color,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      // Текширувга кетган эълон умумий рўйхатда кўринмайди — шахсий рўйхатга ўтиш.
      action: live
          ? null
          : SnackBarAction(
              label: viewLabel,
              textColor: Colors.white,
              onPressed: () => pushJobsMyAds(navigator, c),
            ),
    ));
    // Ихтиёрий видео: эълон ЯРАТИЛДИ; видео бекор қилинса/йиқилса таъсир йўқ.
    final adId = result.adId ?? '';
    if (withVideo && adId.isNotEmpty) {
      await TvClipLink.publish(
        navigator,
        kind: kind == AdKind.service
            ? TvClipLink.kindService
            : TvClipLink.kindAd,
        linkId: adId,
      );
    }
  }

  InputDecoration _fieldDecoration({
    required String label,
    required String hint,
    bool showCounter = true,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      hintStyle: const TextStyle(
          color: JobsColors.hint, fontSize: AppText.bodyMedium),
      labelStyle: const TextStyle(
        color: JobsColors.muted,
        fontWeight: FontWeight.w600,
      ),
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: JobsColors.border)),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: JobsColors.border)),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: _color, width: 1.5)),
      filled: true,
      fillColor: JobsColors.fieldFill,
      counterText: showCounter ? null : '',
    );
  }

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.sizeOf(context).height * 0.92;
    return SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxH),
          child: Material(
            color: JobsColors.surface,
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(24)),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Center(
                        child: Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                                color: JobsColors.border,
                                borderRadius: BorderRadius.circular(2))),
                      ),
                      const SizedBox(height: 14),
                      if (widget.presetKind == null)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(context.tr('jobs_form_type'),
                              style: const TextStyle(
                                  fontSize: AppText.labelSmall,
                                  fontWeight: FontWeight.w600,
                                  color: JobsColors.ink)),
                        )
                      else
                        Row(
                          children: [
                            Text(_kind.emoji,
                                style: const TextStyle(fontSize: 22)),
                            const SizedBox(width: 8),
                            Text(
                              context.tr(JobsSections.kindLabelKey(_kind)),
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: AppText.bodyLarge,
                                color: JobsColors.accentTextFor(_kind),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.presetKind == null) ...[
                          const SizedBox(height: 6),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: AdKindX.userPanelKinds.map((k) {
                                final sel = k == _kind;
                                final col = JobsColors.accentFor(k);
                                return Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: GestureDetector(
                                    onTap: () => setState(() {
                                      _kind = k;
                                      if (!k.userCanMarkUrgent) {
                                        _isUrgent = false;
                                      }
                                    }),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 10,
                                      ),
                                      decoration: BoxDecoration(
                                        color:
                                            sel ? col : JobsColors.fieldFill,
                                        borderRadius:
                                            BorderRadius.circular(10),
                                        border: Border.all(
                                          color:
                                              sel ? col : JobsColors.border,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(k.emoji,
                                              style: const TextStyle(
                                                  fontSize: 18)),
                                          const SizedBox(width: 6),
                                          Text(
                                              context.tr(
                                                  JobsSections.kindLabelKey(k)),
                                              style: TextStyle(
                                                fontSize: AppText.labelTiny,
                                                fontWeight: FontWeight.bold,
                                                color: sel
                                                    ? JobsColors.onBar
                                                    : JobsColors.muted,
                                              )),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],
                        TextField(
                          controller: _titleCtrl,
                          maxLength: 80,
                          textInputAction: TextInputAction.next,
                          style: const TextStyle(
                            color: JobsColors.ink,
                            fontWeight: FontWeight.w700,
                          ),
                          decoration: _fieldDecoration(
                            label: context.tr('jobs_form_title_label'),
                            hint: _titleHint,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _textCtrl,
                          maxLines: 4,
                          maxLength: 300,
                          style: const TextStyle(color: JobsColors.ink),
                          decoration: _fieldDecoration(
                            label: context.tr('jobs_form_text_label'),
                            hint: _hint,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _priceCtrl,
                          maxLength: 40,
                          style: const TextStyle(color: JobsColors.ink),
                          decoration: _fieldDecoration(
                            label: context.tr(_kind == AdKind.ad
                                ? 'jobs_form_price_ad'
                                : 'jobs_form_price_service'),
                            hint: context.tr(_kind == AdKind.ad
                                ? 'jobs_form_price_hint_ad'
                                : 'jobs_form_price_hint_service'),
                            showCounter: false,
                          ).copyWith(
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                          ),
                        ),
                        if (_kind.userCanMarkUrgent) ...[
                          const SizedBox(height: 10),
                          UrgentToggle(
                            isUrgent: _isUrgent,
                            onTap: () =>
                                setState(() => _isUrgent = !_isUrgent),
                          ),
                        ],
                        if (_kind == AdKind.ad || _kind == AdKind.service)
                          VideoOptionTile(
                            value: _withVideo,
                            onChanged: (v) => setState(() => _withVideo = v),
                          ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ElevatedButton.icon(
                        onPressed: _submitting ? null : _submit,
                        icon: _submitting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: JobsColors.onBar))
                            : const Icon(Icons.send, size: 18),
                        label: Text(
                          context.tr(_submitting
                              ? 'jobs_submitting'
                              : JobsSections.submitKeyFor(_kind)),
                          style: const TextStyle(
                              fontSize: AppText.bodyLarge,
                              fontWeight: FontWeight.bold),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.buttonFill,
                          foregroundColor: JobsColors.onBar,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Center(
                        child: Text(
                          context
                              .tr('jobs_visible_days')
                              .replaceAll('{days}', '$_visibleDays')
                              .replaceAll('{limit}',
                                  '${JobsController.dailyAdLimit}'),
                          style: const TextStyle(
                              fontSize: AppText.labelTiny,
                              color: JobsColors.muted),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
