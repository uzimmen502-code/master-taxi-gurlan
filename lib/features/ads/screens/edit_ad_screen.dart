import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/user_error.dart';
import '../models/ad_model.dart';
import '../repositories/ads_repository.dart';
import '../services/ads_storage_service.dart';
import '../widgets/ad_district_field.dart';

/// Edit existing cheap product ad.
class EditAdScreen extends StatefulWidget {
  const EditAdScreen({super.key, required this.ad});

  final AdModel ad;

  @override
  State<EditAdScreen> createState() => _EditAdScreenState();
}

class _EditAdScreenState extends State<EditAdScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _descCtrl;

  final List<String> _keptUrls = [];
  final List<XFile> _newImages = [];
  bool _loading = false;

  /// Маҳсулот ҳудуди — эга нотўғри танлаган бўлса тузата олади.
  AdDistrictValue _district = AdDistrictValue.empty;

  @override
  void initState() {
    super.initState();
    final ad = widget.ad;
    _district = AdDistrictValue(
      districtId: ad.districtId,
      regionId: ad.regionId,
      // Ёрлиқ эълонда сақланмайди — фойдаланувчи қайта танласа тўлади.
      label: ad.districtId.isEmpty ? '' : ad.districtId,
    );
    _titleCtrl = TextEditingController(text: ad.title);
    _priceCtrl = TextEditingController(text: '${ad.price}');
    _descCtrl = TextEditingController(text: ad.description);
    _keptUrls.addAll(ad.imageUrls);
  }

  int get _totalImages => _keptUrls.length + _newImages.length;

  Future<void> _pickImages() async {
    if (_totalImages >= AdModel.maxImages) {
      // Аввал матн қотирилган эди («5 та») — учала тилдаги калитга ўтказилди.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('create_ad_images_max'))),
      );
      return;
    }
    final picked = await ImagePicker().pickMultiImage(
      imageQuality: 85,
      limit: AdModel.maxImages - _totalImages,
    );
    if (picked.isEmpty) return;
    setState(() {
      _newImages.addAll(picked);
      while (_totalImages > AdModel.maxImages) {
        _newImages.removeLast();
      }
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_totalImages < 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('adsx_min_one_photo')),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    setState(() => _loading = true);
    try {
      final repo = context.read<AdsRepository>();
      final storage = context.read<AdsStorageService>();
      final ad = widget.ad;

      final removedUrls = ad.imageUrls.where((u) => !_keptUrls.contains(u)).toList();
      if (removedUrls.isNotEmpty) {
        await storage.deleteAdImages(
          ownerId: ad.ownerId,
          imageUrls: removedUrls,
        );
      }

      var urls = List<String>.from(_keptUrls);
      if (_newImages.isNotEmpty) {
        final uploaded = await storage.uploadImages(
          ownerId: ad.ownerId,
          images: _newImages,
        );
        urls = [...urls, ...uploaded];
      }

      final title = _titleCtrl.text.trim();
      final patch = <String, dynamic>{
        'title': title,
        'description': _descCtrl.text.trim(),
        'price': int.parse(_priceCtrl.text.trim()),
        'imageUrls': urls,
      };
      // Ҳудуд ўзгартирилган бўлса — эга нотўғри жойни тузатяпти.
      // Қоида `districtId` ни `geo_districts` бўйича текширади.
      if (!_district.isEmpty && _district.districtId != ad.districtId) {
        patch['districtId'] = _district.districtId;
        if (_district.regionId.isNotEmpty) {
          patch['regionId'] = _district.regionId;
        }
      }
      // Фаол эълон таҳрири — қайта модерация.
      if (ad.isActive) {
        patch['status'] = 'pending';
      }
      await repo.updateAd(ad.id, patch);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ad.isActive
                ? context.tr('adsx_saved_remoderation')
                : context.tr('saved'),
          ),
        ),
      );
      Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(userErrorMessage(context, e,
                fallbackKey: 'create_ad_err_generic')),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _priceCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('edit')),
        backgroundColor: AppColors.appBar,
        foregroundColor: AppColors.onPrimary,
      ),
      body: Form(
        key: _formKey,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ..._keptUrls.map(
                        (url) => Stack(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              // contain: расм четлари қирқилмайди (ега 2026-10-19).
                              child: ColoredBox(
                                color: AppColors.cardImageBg,
                                child: CachedNetworkImage(
                                  imageUrl: url,
                                  width: 72,
                                  height: 72,
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                            Positioned(
                              right: 0,
                              top: 0,
                              child: IconButton(
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: _loading
                                    ? null
                                    : () =>
                                        setState(() => _keptUrls.remove(url)),
                              ),
                            ),
                          ],
                        ),
                      ),
                      ...List.generate(_newImages.length, (i) {
                        final f = _newImages[i];
                        return Stack(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: ColoredBox(
                                color: AppColors.cardImageBg,
                                child: kIsWeb
                                    ? Image.network(
                                        f.path,
                                        width: 72,
                                        height: 72,
                                        fit: BoxFit.contain,
                                      )
                                    : Image.file(
                                        File(f.path),
                                        width: 72,
                                        height: 72,
                                        fit: BoxFit.contain,
                                      ),
                              ),
                            ),
                            Positioned(
                              right: 0,
                              top: 0,
                              child: IconButton(
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: _loading
                                    ? null
                                    : () => setState(
                                        () => _newImages.removeAt(i)),
                              ),
                            ),
                          ],
                        );
                      }),
                      OutlinedButton.icon(
                        onPressed: _loading ? null : _pickImages,
                        icon: const Icon(Icons.add_photo_alternate),
                        label: Text(context.tr('tv_shop_photos_add')),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _titleCtrl,
                    maxLength: 120,
                    decoration: InputDecoration(
                        labelText: context.tr('create_ad_name_label')),
                    validator: (v) {
                      final t = v?.trim() ?? '';
                      if (t.length < 3) {
                        return context.tr('create_ad_name_short');
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _priceCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                        labelText: context.tr('adsx_price_sum_label')),
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) {
                        return context.tr('create_ad_price_required');
                      }
                      final n = int.tryParse(v.trim());
                      if (n == null) return context.tr('create_ad_price_digits');
                      if (n < 1) return context.tr('create_ad_price_positive');
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _descCtrl,
                    maxLines: 4,
                    maxLength: 2000,
                    decoration: InputDecoration(
                        labelText: context.tr('create_ad_desc_label')),
                    validator: (v) {
                      final t = v?.trim() ?? '';
                      if (t.length < 3) {
                        return context.tr('create_ad_desc_short');
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  // Маҳсулот ҳудуди — нотўғри бўлса шу ердан тузатилади.
                  AdDistrictField(
                    value: _district,
                    onChanged: (v) => setState(() => _district = v),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    context.trMsg('adsx_phone_fixed',
                        params: {'phone': widget.ad.phone}),
                    style:
                        TextStyle(fontSize: 13, color: Colors.grey.shade600),
                  ),
                ],
              ),
            ),
            Container(
              padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + bottomPad),
              decoration: BoxDecoration(
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 12,
                    offset: const Offset(0, -3),
                  ),
                ],
              ),
              child: FilledButton(
                onPressed: _loading ? null : _save,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.buttonFill,
                  minimumSize: const Size.fromHeight(48),
                ),
                child: _loading
                    ? const SizedBox(
                        height: 22,
                        width: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.onPrimary,
                        ),
                      )
                    : Text(context.tr('save')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
