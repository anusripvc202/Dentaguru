import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/models/sponsored_ad_model.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/gs_cached_network_image.dart';

/// Full Admin Sponsored Ads Manager sheet:
/// Create, edit, delete, toggle active/inactive, upload/change/remove banner photo,
/// configure title, subtitle, description, badge, link (external URL or internal route),
/// audience (`patient`, `doctor`, `clinic`, `all`), and display order.
Future<void> showAdminSponsoredAdsManagerSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => const _AdminSponsoredAdsManagerSheet(),
  );
}

class _AdminSponsoredAdsManagerSheet extends StatefulWidget {
  const _AdminSponsoredAdsManagerSheet();

  @override
  State<_AdminSponsoredAdsManagerSheet> createState() =>
      _AdminSponsoredAdsManagerSheetState();
}

class _AdminSponsoredAdsManagerSheetState
    extends State<_AdminSponsoredAdsManagerSheet> {
  final ApiService _api = ApiService();
  final PatientProblemService _problemService = PatientProblemService();

  bool _loading = true;
  String? _errorMessage;
  bool _migrationPending = false;
  List<SponsoredAdModel> _ads = const [];

  @override
  void initState() {
    super.initState();
    _loadAds();
  }

  Future<void> _loadAds() async {
    setState(() {
      _loading = true;
      _errorMessage = null;
      _migrationPending = false;
    });
    final res = await _api.fetchAdminSponsoredAds();
    if (!mounted) return;
    if (res['success'] == true) {
      final raw = res['ads'] is List ? res['ads'] as List : const [];
      setState(() {
        _ads = raw
            .whereType<Map>()
            .map((e) => SponsoredAdModel.fromJson(Map<String, dynamic>.from(e)))
            .toList()
          ..sort((a, b) => a.displayOrder.compareTo(b.displayOrder));
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _migrationPending = res['code'] == 'ADS_MIGRATION_PENDING';
        _errorMessage =
            (res['message'] ?? 'Unable to load sponsored ads.').toString();
      });
    }
  }

  Future<void> _toggleActive(SponsoredAdModel ad, bool nextActive) async {
    final res = await _api.updateSponsoredAd(ad.id, {'isActive': nextActive});
    if (!mounted) return;
    if (res['success'] == true) {
      await _loadAds();
      await _problemService.syncSponsoredAdsFromApi();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              (res['message'] ?? 'Failed to update ad status.').toString()),
          backgroundColor: AppTheme.gsRed,
        ),
      );
    }
  }

  Future<void> _deleteAd(SponsoredAdModel ad) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Delete Sponsored Ad?'),
        content: Text('Delete "${ad.title}" permanently?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dCtx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.gsRed,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dCtx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    final res = await _api.deleteSponsoredAd(ad.id);
    if (!mounted) return;
    if (res['success'] == true) {
      await _loadAds();
      await _problemService.syncSponsoredAdsFromApi();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sponsored ad deleted.'),
          backgroundColor: AppTheme.gsNavy,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text((res['message'] ?? 'Failed to delete ad.').toString()),
          backgroundColor: AppTheme.gsRed,
        ),
      );
    }
  }

  Future<void> _openEditor({SponsoredAdModel? existing}) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => _SponsoredAdEditorSheet(existing: existing),
    );
    if (saved == true && mounted) {
      await _loadAds();
      await _problemService.syncSponsoredAdsFromApi();
    }
  }

  String _audienceLabel(String raw) {
    switch (raw.toLowerCase()) {
      case 'doctor':
        return 'Doctors';
      case 'clinic':
        return 'Clinics';
      case 'all':
        return 'All Users';
      default:
        return 'Patients';
    }
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.of(context).size.height * 0.88;
    return ConstrainedBox(
      key: const Key('admin_sponsored_ads_manager_sheet'),
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFCBD5E1),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.campaign_outlined,
                    color: AppTheme.gsNavy, size: 22),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Sponsored Ads Manager',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.gsNavy,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                ElevatedButton.icon(
                  key: const Key('admin_ads_add_btn'),
                  onPressed: _migrationPending ? null : () => _openEditor(),
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('Add Ad',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.gsNavy,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Control banner content, photo, link, audience, and visibility across the app.',
              style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 14),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: AppTheme.gsNavy),
                    )
                  : _errorMessage != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _migrationPending
                                      ? Icons.storage_rounded
                                      : Icons.error_outline_rounded,
                                  size: 36,
                                  color: _migrationPending
                                      ? const Color(0xFFB45309)
                                      : AppTheme.gsRed,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  _errorMessage!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                      fontSize: 13, color: Color(0xFF334155)),
                                ),
                                const SizedBox(height: 12),
                                OutlinedButton.icon(
                                  onPressed: _loadAds,
                                  icon: const Icon(Icons.refresh_rounded,
                                      size: 16),
                                  label: const Text('Retry'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : _ads.isEmpty
                          ? const Center(
                              child: Padding(
                                padding: EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.campaign_outlined,
                                        size: 40, color: Color(0xFF94A3B8)),
                                    SizedBox(height: 8),
                                    Text(
                                      'No sponsored ads configured yet',
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                    SizedBox(height: 4),
                                    Text(
                                      'Tap "Add Ad" to publish your first custom banner with photo and link.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                          fontSize: 12.5,
                                          color: Color(0xFF64748B)),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : ListView.separated(
                              itemCount: _ads.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 10),
                              itemBuilder: (ctx, i) {
                                final ad = _ads[i];
                                return Container(
                                  key: Key('admin_ad_card_${ad.id}'),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: ad.isActive
                                        ? Colors.white
                                        : const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: ad.isActive
                                          ? const Color(0xFFCBD5E1)
                                          : const Color(0xFFE2E8F0),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            child: SizedBox(
                                              width: 56,
                                              height: 56,
                                              child: ad.hasImage
                                                  ? GsCachedNetworkImage(
                                                      imageUrl: ad.imageUrl,
                                                      fit: BoxFit.cover,
                                                    )
                                                  : Container(
                                                      color: const Color(
                                                          0xFFF1F5F9),
                                                      child: const Icon(
                                                        Icons.image_outlined,
                                                        color:
                                                            Color(0xFF64748B),
                                                      ),
                                                    ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  ad.title,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.w800,
                                                    color: AppTheme.gsNavy,
                                                  ),
                                                ),
                                                if (ad.subtitle.isNotEmpty)
                                                  Text(
                                                    ad.subtitle,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: AppTheme.gsRed,
                                                    ),
                                                  ),
                                                const SizedBox(height: 3),
                                                Wrap(
                                                  spacing: 6,
                                                  runSpacing: 4,
                                                  children: [
                                                    _pill(_audienceLabel(
                                                        ad.targetAudience)),
                                                    _pill(
                                                        'Order: ${ad.displayOrder}'),
                                                    if (!ad.isActive)
                                                      _pill('Hidden',
                                                          bg: const Color(
                                                              0xFFFEE2E2),
                                                          fg: AppTheme.gsRed),
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ),
                                          Switch(
                                            value: ad.isActive,
                                            activeThumbColor: AppTheme.gsNavy,
                                            onChanged: (val) =>
                                                _toggleActive(ad, val),
                                          ),
                                        ],
                                      ),
                                      if (ad.description.isNotEmpty) ...[
                                        const SizedBox(height: 6),
                                        Text(
                                          ad.description,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: Color(0xFF475569),
                                          ),
                                        ),
                                      ],
                                      if (ad.hasTargetUrl) ...[
                                        const SizedBox(height: 4),
                                        Row(
                                          children: [
                                            const Icon(Icons.link_rounded,
                                                size: 13,
                                                color: Color(0xFF1D4ED8)),
                                            const SizedBox(width: 4),
                                            Expanded(
                                              child: Text(
                                                ad.targetUrl,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  color: Color(0xFF1D4ED8),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                      const SizedBox(height: 8),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.end,
                                        children: [
                                          OutlinedButton.icon(
                                            key: Key(
                                                'admin_ad_edit_${ad.id}'),
                                            onPressed: () =>
                                                _openEditor(existing: ad),
                                            icon: const Icon(
                                                Icons.edit_outlined,
                                                size: 14),
                                            label: const Text('Edit'),
                                            style: OutlinedButton.styleFrom(
                                              foregroundColor: AppTheme.gsNavy,
                                              side: const BorderSide(
                                                  color: Color(0xFFCBD5E1)),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 10,
                                                      vertical: 6),
                                              minimumSize: const Size(0, 32),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          OutlinedButton.icon(
                                            key: Key(
                                                'admin_ad_delete_${ad.id}'),
                                            onPressed: () => _deleteAd(ad),
                                            icon: const Icon(
                                                Icons.delete_outline_rounded,
                                                size: 14),
                                            label: const Text('Delete'),
                                            style: OutlinedButton.styleFrom(
                                              foregroundColor: AppTheme.gsRed,
                                              side: const BorderSide(
                                                  color: Color(0xFFFECACA)),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 10,
                                                      vertical: 6),
                                              minimumSize: const Size(0, 32),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pill(String label,
      {Color bg = const Color(0xFFF1F5F9), Color fg = const Color(0xFF334155)}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(
        label,
        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: fg),
      ),
    );
  }
}

class _SponsoredAdEditorSheet extends StatefulWidget {
  final SponsoredAdModel? existing;

  const _SponsoredAdEditorSheet({this.existing});

  @override
  State<_SponsoredAdEditorSheet> createState() =>
      _SponsoredAdEditorSheetState();
}

class _SponsoredAdEditorSheetState extends State<_SponsoredAdEditorSheet> {
  final _formKey = GlobalKey<FormState>();
  final _titleCtrl = TextEditingController();
  final _subtitleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _badgeCtrl = TextEditingController();
  final _linkCtrl = TextEditingController();
  final _orderCtrl = TextEditingController();

  String _audience = 'patient';
  bool _isActive = true;
  String _existingImageUrl = '';
  Uint8List? _pickedImageBytes;
  String _pickedImageName = '';
  bool _removedImage = false;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final ad = widget.existing;
    _titleCtrl.text = ad?.title ?? '';
    _subtitleCtrl.text = ad?.subtitle ?? '';
    _descCtrl.text = ad?.description ?? '';
    _badgeCtrl.text = ad?.badgeLabel ?? 'SPONSORED';
    _linkCtrl.text = ad?.targetUrl ?? '';
    _orderCtrl.text = (ad?.displayOrder ?? 0).toString();
    _audience = ad?.targetAudience ?? 'patient';
    _isActive = ad?.isActive ?? true;
    _existingImageUrl = ad?.imageUrl ?? '';
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _subtitleCtrl.dispose();
    _descCtrl.dispose();
    _badgeCtrl.dispose();
    _linkCtrl.dispose();
    _orderCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    try {
      final picker = ImagePicker();
      final file = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
        maxWidth: 1400,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.length > 5 * 1024 * 1024) {
        if (mounted) {
          setState(() => _errorText = 'Image must be 5 MB or smaller.');
        }
        return;
      }
      if (!mounted) return;
      setState(() {
        _pickedImageBytes = bytes;
        _pickedImageName = file.name;
        _removedImage = false;
        _errorText = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _errorText = 'Could not pick image: $e');
      }
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _saving) return;
    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      String finalImageUrl = _removedImage ? '' : _existingImageUrl;
      if (_pickedImageBytes != null && _pickedImageBytes!.isNotEmpty) {
        final upload = await ApiService().uploadSponsoredAdImage(
          bytes: _pickedImageBytes!,
          fileName: _pickedImageName,
        );
        if (upload['success'] != true ||
            (upload['url'] ?? '').toString().trim().isEmpty) {
          if (mounted) {
            setState(() {
              _saving = false;
              _errorText = (upload['message'] ?? 'Failed to upload image.')
                  .toString();
            });
          }
          return;
        }
        finalImageUrl = upload['url'].toString().trim();
      }

      final payload = <String, dynamic>{
        'title': _titleCtrl.text.trim(),
        'subtitle': _subtitleCtrl.text.trim(),
        'description': _descCtrl.text.trim(),
        'badgeLabel': _badgeCtrl.text.trim().isNotEmpty
            ? _badgeCtrl.text.trim()
            : 'SPONSORED',
        'imageUrl': finalImageUrl,
        if (_removedImage && _pickedImageBytes == null) 'removeImage': true,
        'targetUrl': _linkCtrl.text.trim(),
        'targetAudience': _audience,
        'displayOrder': int.tryParse(_orderCtrl.text.trim()) ?? 0,
        'isActive': _isActive,
      };

      final res = widget.existing == null
          ? await ApiService().createSponsoredAd(payload)
          : await ApiService().updateSponsoredAd(widget.existing!.id, payload);

      if (!mounted) return;
      if (res['success'] == true) {
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _saving = false;
          _errorText =
              (res['message'] ?? 'Failed to save sponsored ad.').toString();
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _errorText = 'Error saving ad: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final hasVisibleImage = _pickedImageBytes != null ||
        (!_removedImage && _existingImageUrl.isNotEmpty);

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.86,
        ),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.existing == null
                          ? 'Add Sponsored Ad'
                          : 'Edit Sponsored Ad',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.gsNavy,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _saving ? null : () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Banner Photo Upload / Change / Remove
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: SizedBox(
                                width: 64,
                                height: 64,
                                child: _pickedImageBytes != null
                                    ? Image.memory(_pickedImageBytes!,
                                        fit: BoxFit.cover)
                                    : (!_removedImage &&
                                            _existingImageUrl.isNotEmpty
                                        ? GsCachedNetworkImage(
                                            imageUrl: _existingImageUrl,
                                            fit: BoxFit.cover,
                                          )
                                        : Container(
                                            color: const Color(0xFFE2E8F0),
                                            child: const Icon(
                                                Icons.add_photo_alternate_outlined,
                                                color: Color(0xFF475569)),
                                          )),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  OutlinedButton.icon(
                                    key: const Key('admin_ad_pick_image_btn'),
                                    onPressed: _saving ? null : _pickImage,
                                    icon: const Icon(Icons.upload_rounded,
                                        size: 15),
                                    label: Text(hasVisibleImage
                                        ? 'Change Photo'
                                        : 'Upload Photo'),
                                  ),
                                  if (hasVisibleImage)
                                    TextButton.icon(
                                      key: const Key(
                                          'admin_ad_remove_image_btn'),
                                      onPressed: _saving
                                          ? null
                                          : () => setState(() {
                                                _pickedImageBytes = null;
                                                _pickedImageName = '';
                                                _removedImage = true;
                                              }),
                                      icon: const Icon(Icons.delete_outline,
                                          size: 15),
                                      label: const Text('Remove'),
                                      style: TextButton.styleFrom(
                                          foregroundColor: AppTheme.gsRed),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        key: const Key('admin_ad_title_field'),
                        controller: _titleCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Title *',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Title is required'
                            : null,
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        key: const Key('admin_ad_subtitle_field'),
                        controller: _subtitleCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Subtitle / Tagline',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        key: const Key('admin_ad_description_field'),
                        controller: _descCtrl,
                        minLines: 2,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          labelText: 'Description',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        key: const Key('admin_ad_link_field'),
                        controller: _linkCtrl,
                        keyboardType: TextInputType.url,
                        decoration: const InputDecoration(
                          labelText: 'Target Link (URL or app route)',
                          hintText:
                              'https://example.com or /patient/find-doctors',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        validator: (v) {
                          if (!SponsoredAdModel.isSafeTargetUrl(v)) {
                            return 'Enter a valid https:// URL or /route path';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              key: const Key('admin_ad_audience_field'),
                              initialValue: _audience,
                              decoration: const InputDecoration(
                                labelText: 'Audience',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              items: const [
                                DropdownMenuItem(
                                    value: 'patient', child: Text('Patients')),
                                DropdownMenuItem(
                                    value: 'doctor', child: Text('Doctors')),
                                DropdownMenuItem(
                                    value: 'clinic', child: Text('Clinics')),
                                DropdownMenuItem(
                                    value: 'all', child: Text('All Users')),
                              ],
                              onChanged: (v) =>
                                  setState(() => _audience = v ?? 'patient'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(
                            width: 100,
                            child: TextFormField(
                              key: const Key('admin_ad_order_field'),
                              controller: _orderCtrl,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: const InputDecoration(
                                labelText: 'Order',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        key: const Key('admin_ad_badge_field'),
                        controller: _badgeCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Badge Label',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 6),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Active (visible in app)'),
                        value: _isActive,
                        activeThumbColor: AppTheme.gsNavy,
                        onChanged: (v) => setState(() => _isActive = v),
                      ),
                      if (_errorText != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          _errorText!,
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.gsRed),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                key: const Key('admin_ad_save_btn'),
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.check_rounded, size: 18),
                label: Text(_saving ? 'Saving...' : 'Save Sponsored Ad'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.gsNavy,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
