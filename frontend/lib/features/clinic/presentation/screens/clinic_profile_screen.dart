import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../../../core/widgets/gs_cached_network_image.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/services/session_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/denta_guru_logo.dart';
import '../../../../core/widgets/responsive_modal_sheet.dart';
import '../../../../core/widgets/single_line_phone_text.dart';
import '../../../patient/presentation/widgets/referred_patients_sheet.dart';
import '../../../patient/presentation/widgets/share_app_section.dart';
import '../widgets/clinic_refer_patient_sheet.dart';
import '../widgets/gs_health_clinic_views.dart';

class ClinicProfileScreen extends StatefulWidget {
  @visibleForTesting
  static Future<Uint8List?> Function()? debugPickProfileImageOverride;

  const ClinicProfileScreen({super.key});

  @override
  State<ClinicProfileScreen> createState() => _ClinicProfileScreenState();
}

class _ClinicProfileScreenState extends State<ClinicProfileScreen> {
  final PatientProblemService _problemService = PatientProblemService();

  static const String clinicalHelplineNumber = '+911800200100';

  bool _isSavingProfile = false;
  Uint8List? _localProfilePhotoBytes;
  String? _localProfilePhotoUrl;
  bool _profilePhotoRemoved = false;

  ({Uint8List? bytes, String? url}) _resolveClinicProfilePhoto() {
    if (_profilePhotoRemoved) return (bytes: null, url: null);
    if (_localProfilePhotoBytes != null && _localProfilePhotoBytes!.isNotEmpty) {
      return (bytes: _localProfilePhotoBytes, url: null);
    }
    if (_localProfilePhotoUrl != null && _localProfilePhotoUrl!.trim().isNotEmpty) {
      return (bytes: null, url: _localProfilePhotoUrl!.trim());
    }
    final meta = SessionService().currentSession?.metadata ?? const <String, dynamic>{};
    final rawUrl = (meta['profilePhoto'] ?? meta['profile_photo'] ?? meta['avatarUrl'] ?? '')
        .toString()
        .trim();
    if (rawUrl.isNotEmpty && rawUrl.toLowerCase() != 'null') {
      return (bytes: null, url: rawUrl);
    }
    return (bytes: null, url: null);
  }

  Future<Uint8List?> _pickClinicProfileImage(ImageSource source) async {
    if (ClinicProfileScreen.debugPickProfileImageOverride != null) {
      return ClinicProfileScreen.debugPickProfileImageOverride!();
    }
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: source,
      maxWidth: 512,
      imageQuality: 80,
    );
    if (picked == null) return null;
    final bytes = await picked.readAsBytes();
    return bytes.isNotEmpty ? bytes : null;
  }

  Future<bool> _persistClinicProfilePhotoChange(
    BuildContext context, {
    Uint8List? newPhotoBytes,
    bool removePhoto = false,
  }) async {
    final clinic = _resolveCurrentClinic();
    final messenger = ScaffoldMessenger.of(context);
    final currentName = _resolveManagerName(clinic);
    final currentPhone = _resolveManagerPhone(clinic);
    final currentLoc = _resolveManagerLocation(clinic);

    String? uploadedUrl;
    if (!removePhoto && newPhotoBytes != null && newPhotoBytes.isNotEmpty) {
      final uploadRes = await ApiService().uploadProfilePhotoToStorage(
        bytes: newPhotoBytes,
        filename: 'clinic_${clinic?.id ?? "profile"}_avatar.jpg',
        folder: 'avatars',
      );
      if (uploadRes['success'] != true ||
          (uploadRes['url'] ?? '').toString().trim().isEmpty) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              (uploadRes['message'] ?? 'Could not upload profile photo to Supabase Storage.').toString(),
            ),
            backgroundColor: AppTheme.gsRed,
          ),
        );
        return false;
      }
      uploadedUrl = uploadRes['url'].toString().trim();
    }

    final apiRes = await ApiService().updateClinicManagerProfile(
      name: currentName.isNotEmpty ? currentName : 'Clinic Manager',
      phone: currentPhone.isNotEmpty ? currentPhone : '+919000000000',
      location: currentLoc.isNotEmpty ? currentLoc : 'India',
      profilePhoto: uploadedUrl,
      removeProfilePhoto: removePhoto,
    );

    if (apiRes['success'] != true) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            (apiRes['message'] ?? 'Could not update profile photo.').toString(),
          ),
          backgroundColor: AppTheme.gsRed,
        ),
      );
      return false;
    }

    final serverUser = apiRes['user'] is Map
        ? Map<String, dynamic>.from(apiRes['user'] as Map)
        : const <String, dynamic>{};
    final persistedUrl = removePhoto
        ? ''
        : (serverUser['profilePhoto'] ?? uploadedUrl ?? '').toString().trim();

    await SessionService().updateSessionUser(
      additionalMetadata: {
        'profilePhoto': persistedUrl,
      },
    );

    if (mounted) {
      setState(() {
        if (removePhoto) {
          _profilePhotoRemoved = true;
          _localProfilePhotoBytes = null;
          _localProfilePhotoUrl = null;
        } else {
          _profilePhotoRemoved = false;
          _localProfilePhotoBytes = newPhotoBytes;
          _localProfilePhotoUrl = persistedUrl.isNotEmpty ? persistedUrl : null;
        }
      });
    }

    messenger.showSnackBar(
      SnackBar(
        content: Text(removePhoto ? 'Profile photo removed.' : 'Profile photo updated.'),
        backgroundColor: AppTheme.gsNavy,
      ),
    );
    return true;
  }

  void _showClinicProfilePhotoSheet(BuildContext context) {
    final currentPhoto = _resolveClinicProfilePhoto();
    final hasPhoto = (currentPhoto.bytes != null && currentPhoto.bytes!.isNotEmpty) ||
        (currentPhoto.url != null && currentPhoto.url!.trim().isNotEmpty);
    bool isUpdating = false;

    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final messenger = ScaffoldMessenger.of(context);
            Future<void> handlePick(ImageSource source) async {
              try {
                final bytes = await _pickClinicProfileImage(source);
                if (bytes == null || bytes.isEmpty) return;
                if (bytes.length > 5 * 1024 * 1024) {
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text('Profile photo exceeds the 5 MB limit.'),
                      backgroundColor: AppTheme.gsRed,
                    ),
                  );
                  return;
                }
                if (!ctx.mounted) return;
                setSheetState(() => isUpdating = true);
                if (!context.mounted) return;
                final ok = await _persistClinicProfilePhotoChange(
                  context,
                  newPhotoBytes: bytes,
                );
                if (sheetCtx.mounted && ok) {
                  Navigator.of(sheetCtx).pop();
                } else if (ctx.mounted) {
                  setSheetState(() => isUpdating = false);
                }
              } catch (e) {
                if (ctx.mounted) setSheetState(() => isUpdating = false);
                messenger.showSnackBar(
                  SnackBar(
                    content: Text('Unable to select photo: $e'),
                    backgroundColor: AppTheme.gsRed,
                  ),
                );
              }
            }

            Future<void> handleDelete() async {
              final confirmed = await showDialog<bool>(
                context: ctx,
                builder: (dlgCtx) => AlertDialog(
                  title: const Text('Remove Profile Photo?'),
                  content: const Text(
                    'Your clinic profile picture will be removed and replaced with your initials.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(dlgCtx).pop(false),
                      child: const Text('Cancel'),
                    ),
                    ElevatedButton(
                      key: const Key('clinic_confirm_remove_photo_btn'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.gsRed,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => Navigator.of(dlgCtx).pop(true),
                      child: const Text('Remove'),
                    ),
                  ],
                ),
              );
              if (confirmed != true || !ctx.mounted) return;
              setSheetState(() => isUpdating = true);
              if (!context.mounted) return;
              final ok = await _persistClinicProfilePhotoChange(
                context,
                removePhoto: true,
              );
              if (sheetCtx.mounted && ok) {
                Navigator.of(sheetCtx).pop();
              } else if (ctx.mounted) {
                setSheetState(() => isUpdating = false);
              }
            }

            return Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              padding: EdgeInsets.fromLTRB(
                20,
                16,
                20,
                responsiveSheetBottomPadding(ctx, extra: 20),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Profile Photo',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textDark,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        onPressed: isUpdating ? null : () => Navigator.of(sheetCtx).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (isUpdating)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(
                        child: CircularProgressIndicator(color: AppTheme.gsNavy),
                      ),
                    )
                  else ...[
                    ListTile(
                      key: const Key('clinic_photo_option_gallery'),
                      leading: const Icon(Icons.photo_library_outlined, color: AppTheme.gsNavy),
                      title: Text(hasPhoto ? 'Change Photo from Gallery' : 'Upload Photo from Gallery'),
                      onTap: () => handlePick(ImageSource.gallery),
                    ),
                    if (!kIsWeb)
                      ListTile(
                        key: const Key('clinic_photo_option_camera'),
                        leading: const Icon(Icons.camera_alt_outlined, color: AppTheme.gsNavy),
                        title: const Text('Take a Photo'),
                        onTap: () => handlePick(ImageSource.camera),
                      ),
                    if (hasPhoto)
                      ListTile(
                        key: const Key('clinic_photo_option_remove'),
                        leading: const Icon(Icons.delete_outline_rounded, color: AppTheme.gsRed),
                        title: const Text(
                          'Remove Photo',
                          style: TextStyle(
                            color: AppTheme.gsRed,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onTap: handleDelete,
                      ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  void initState() {
    super.initState();
    _problemService.addListener(_onServiceChanged);
    _problemService.syncClinicsFromApi();
    _problemService.syncDoctorsFromApi();
    _problemService.syncAdminReferralsFromApi();
  }

  @override
  void dispose() {
    _problemService.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  // ── Resolve Data Helpers ──

  ClinicModel? _resolveCurrentClinic() {
    // 1. Authoritative resolution via Clinic ID, Owner User ID, Registered Phone, or non-placeholder Clinic Name
    final resolved = _problemService.resolveClinic();
    if (resolved != null) return resolved;

    final session = SessionService().currentSession;
    final authClinicId = _problemService.authenticatedClinicId.trim();
    final authClinicName = _problemService.authenticatedClinicName.trim();

    if (authClinicId.isNotEmpty) {
      for (final c in _problemService.allClinics) {
        if (c.id == authClinicId || c.userId == authClinicId) return c;
      }
    }

    if (authClinicName.isNotEmpty &&
        authClinicName.toLowerCase() != 'patient' &&
        authClinicName.toLowerCase() != 'clinic') {
      for (final c in _problemService.allClinics) {
        if (c.clinicName.trim().toLowerCase() == authClinicName.toLowerCase()) {
          return c;
        }
      }
    }

    if (session != null) {
      final sessionClinicName = (session.metadata['clinicName'] ?? session.metadata['clinic_name'] ?? '').toString().trim();
      if (sessionClinicName.isNotEmpty &&
          sessionClinicName.toLowerCase() != 'patient' &&
          sessionClinicName.toLowerCase() != 'clinic') {
        for (final c in _problemService.allClinics) {
          if (c.clinicName.trim().toLowerCase() == sessionClinicName.toLowerCase()) {
            return c;
          }
        }
      }
      for (final c in _problemService.allClinics) {
        if (c.userId.isNotEmpty && (c.userId == session.userId || c.userId == session.canonicalUserId)) {
          return c;
        }
      }
    }

    // NEVER leak another clinic's profile to a non-admin Clinic account!
    final isAdmin = (session?.role.toLowerCase().contains('admin') ?? false) || _problemService.isAdminMode;
    if (isAdmin && _problemService.allClinics.isNotEmpty) {
      return _problemService.allClinics.first;
    }

    return null;
  }

  String _resolveManagerName(ClinicModel? clinic) {
    final session = SessionService().currentSession;
    if (session?.name != null && session!.name!.trim().isNotEmpty) {
      return session.name!.trim();
    }
    User? supaUser;
    try {
      supaUser = Supabase.instance.client.auth.currentUser;
    } catch (_) {}
    final supaName = supaUser?.userMetadata?['name']?.toString();
    if (supaName != null && supaName.trim().isNotEmpty) {
      return supaName.trim();
    }
    if (clinic != null && clinic.clinicName.trim().isNotEmpty) {
      final base = clinic.clinicName.replaceAll('Dental Clinic', '').replaceAll('Clinic', '').trim();
      return base.isNotEmpty ? '$base Clinic Manager' : 'Clinic Manager';
    }
    return _problemService.authenticatedClinicName.trim().isNotEmpty
        ? '${_problemService.authenticatedClinicName.trim()} Manager'
        : 'Clinic Manager';
  }

  String _resolveManagerPhone(ClinicModel? clinic) {
    final session = SessionService().currentSession;
    if (_problemService.authenticatedClinicPhone.trim().isNotEmpty) {
      return _problemService.authenticatedClinicPhone.trim();
    }
    if (session?.phone != null && session!.phone!.trim().isNotEmpty) {
      return session.phone!.trim();
    }
    User? supaUser;
    try {
      supaUser = Supabase.instance.client.auth.currentUser;
    } catch (_) {}
    if (supaUser?.phone != null && supaUser!.phone!.trim().isNotEmpty) {
      return supaUser.phone!.trim();
    }
    if (clinic != null && clinic.phone.trim().isNotEmpty) {
      return clinic.phone.trim();
    }
    return '';
  }

  String _resolveManagerLocation(ClinicModel? clinic) {
    final session = SessionService().currentSession;
    final metaLoc = session?.metadata['location']?.toString() ??
        session?.metadata['city']?.toString();
    if (metaLoc != null && metaLoc.trim().isNotEmpty) {
      return metaLoc.trim();
    }
    User? supaUser;
    try {
      supaUser = Supabase.instance.client.auth.currentUser;
    } catch (_) {}
    final supaLoc = supaUser?.userMetadata?['location']?.toString() ??
        supaUser?.userMetadata?['city']?.toString();
    if (supaLoc != null && supaLoc.trim().isNotEmpty) {
      return supaLoc.trim();
    }
    if (clinic != null && clinic.location.trim().isNotEmpty) {
      final loc = clinic.location.trim();
      if (loc.contains(',')) {
        return loc.split(',').last.trim();
      }
      return loc;
    }
    if (_problemService.authenticatedClinicLocation.trim().isNotEmpty) {
      final loc = _problemService.authenticatedClinicLocation.trim();
      if (loc.contains(',')) {
        return loc.split(',').last.trim();
      }
      return loc;
    }
    return '';
  }

  String _getInitials(String name) {
    final clean = name.trim();
    if (clean.isEmpty) return 'CM';
    final parts = clean.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return clean.substring(0, clean.length >= 2 ? 2 : 1).toUpperCase();
  }

  // ── Edit Clinic Manager Profile ──

  Future<void> _showEditManagerProfileSheet(BuildContext context) async {
    final clinic = _resolveCurrentClinic();
    final initialName = _resolveManagerName(clinic);
    final initialPhone = _resolveManagerPhone(clinic);
    final initialLocation = _resolveManagerLocation(clinic);
    final initialPhoto = _resolveClinicProfilePhoto();
    Uint8List? pendingPhotoBytes;
    bool pendingRemovePhoto = false;

    final nameCtrl = TextEditingController(text: initialName);
    final phoneCtrl = TextEditingController(text: initialPhone);
    final locationCtrl = TextEditingController(text: initialLocation);
    final formKey = GlobalKey<FormState>();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        return Theme(
          data: AppTheme.lightTheme,
          child: StatefulBuilder(
            builder: (ctx, setSheetState) {
              const inputTextStyle = TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFF0F172A),
              );
              InputDecoration buildClinicProfileFieldDecoration({
                required String labelText,
                required String hintText,
                required IconData icon,
              }) {
                return InputDecoration(
                  labelText: labelText,
                  hintText: hintText,
                  labelStyle: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF475569),
                  ),
                  floatingLabelStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.gsNavy,
                  ),
                  hintStyle: const TextStyle(
                    fontSize: 13.5,
                    color: Color(0xFF64748B),
                  ),
                  prefixIcon: Icon(icon, color: AppTheme.gsNavy, size: 20),
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: AppTheme.gsNavy, width: 1.8),
                  ),
                );
              }

              return ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: responsiveSheetMaxHeight(sheetCtx, factor: 0.90),
                ),
                child: Padding(
                  padding: EdgeInsets.only(
                    left: 20,
                    right: 20,
                    top: 16,
                    bottom: responsiveSheetBottomPadding(sheetCtx, extra: 24),
                  ),
              child: SingleChildScrollView(
                child: Form(
                  key: formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 44,
                          height: 4,
                          decoration: BoxDecoration(
                            color: const Color(0xFFCBD5E1),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'Edit Profile',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Update clinic manager contact and location information',
                        style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                      ),
                      const SizedBox(height: 16),
                      // Profile Photo Preview + Upload / Change / Remove
                      Builder(
                        builder: (ctx) {
                          final previewBytes = pendingRemovePhoto
                              ? null
                              : (pendingPhotoBytes ?? initialPhoto.bytes);
                          final previewUrl = (pendingRemovePhoto || pendingPhotoBytes != null)
                              ? null
                              : initialPhoto.url;
                          final hasPreviewPhoto =
                              (previewBytes != null && previewBytes.isNotEmpty) ||
                                  (previewUrl != null && previewUrl.trim().isNotEmpty);
                          final previewInitials = Center(
                            child: Text(
                              _getInitials(nameCtrl.text.trim().isNotEmpty ? nameCtrl.text.trim() : initialName),
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF012A58),
                              ),
                            ),
                          );
                          return Row(
                            children: [
                              Container(
                                width: 64,
                                height: 64,
                                decoration: const BoxDecoration(
                                  color: Color(0x14012A58),
                                  shape: BoxShape.circle,
                                ),
                                child: (previewBytes != null && previewBytes.isNotEmpty)
                                    ? ClipOval(
                                        child: Image.memory(
                                          previewBytes,
                                          width: 64,
                                          height: 64,
                                          fit: BoxFit.cover,
                                          gaplessPlayback: true,
                                          errorBuilder: (_, __, ___) => previewInitials,
                                        ),
                                      )
                                    : (previewUrl != null && previewUrl.trim().isNotEmpty)
                                        ? ClipOval(
                                            child: GsCachedNetworkImage(
                                              imageUrl: previewUrl,
                                              width: 64,
                                              height: 64,
                                              fit: BoxFit.cover,
                                              placeholder: previewInitials,
                                              errorWidget: previewInitials,
                                            ),
                                          )
                                        : previewInitials,
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Profile Photo',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 6,
                                      children: [
                                        OutlinedButton.icon(
                                          key: const Key('clinic_edit_profile_change_photo_button'),
                                          onPressed: _isSavingProfile
                                              ? null
                                              : () async {
                                                  try {
                                                    final bytes = await _pickClinicProfileImage(ImageSource.gallery);
                                                    if (bytes == null || bytes.isEmpty) return;
                                                    if (bytes.length > 5 * 1024 * 1024) {
                                                      if (context.mounted) {
                                                        ScaffoldMessenger.of(context).showSnackBar(
                                                          const SnackBar(
                                                            content: Text('Profile photo exceeds the 5 MB limit.'),
                                                            backgroundColor: AppTheme.gsRed,
                                                          ),
                                                        );
                                                      }
                                                      return;
                                                    }
                                                    setSheetState(() {
                                                      pendingPhotoBytes = bytes;
                                                      pendingRemovePhoto = false;
                                                    });
                                                  } catch (e) {
                                                    if (context.mounted) {
                                                      ScaffoldMessenger.of(context).showSnackBar(
                                                        SnackBar(
                                                          content: Text('Unable to select photo: $e'),
                                                          backgroundColor: AppTheme.gsRed,
                                                        ),
                                                      );
                                                    }
                                                  }
                                                },
                                          icon: Icon(
                                            hasPreviewPhoto ? Icons.edit_outlined : Icons.add_a_photo_outlined,
                                            size: 15,
                                          ),
                                          label: Text(hasPreviewPhoto ? 'Change' : 'Upload'),
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor: AppTheme.gsNavy,
                                            side: const BorderSide(color: AppTheme.gsNavy),
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                            minimumSize: const Size(0, 32),
                                            textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                          ),
                                        ),
                                        if (hasPreviewPhoto)
                                          OutlinedButton.icon(
                                            key: const Key('clinic_edit_profile_remove_photo_button'),
                                            onPressed: _isSavingProfile
                                                ? null
                                                : () {
                                                    setSheetState(() {
                                                      pendingPhotoBytes = null;
                                                      pendingRemovePhoto = true;
                                                    });
                                                  },
                                            icon: const Icon(Icons.delete_outline_rounded, size: 15),
                                            label: const Text('Remove'),
                                            style: OutlinedButton.styleFrom(
                                              foregroundColor: AppTheme.gsRed,
                                              side: const BorderSide(color: AppTheme.gsRed),
                                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                              minimumSize: const Size(0, 32),
                                              textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 20),
                      TextFormField(
                        key: const Key('clinic_edit_name_input'),
                        controller: nameCtrl,
                        style: inputTextStyle,
                        cursorColor: AppTheme.gsNavy,
                        scrollPadding: const EdgeInsets.only(bottom: 120),
                        decoration: buildClinicProfileFieldDecoration(
                          labelText: 'Manager Name',
                          hintText: 'e.g. Bandra Clinic Manager',
                          icon: Icons.person_outline_rounded,
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter manager name' : null,
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        key: const Key('clinic_edit_phone_input'),
                        controller: phoneCtrl,
                        style: inputTextStyle,
                        cursorColor: AppTheme.gsNavy,
                        keyboardType: TextInputType.phone,
                        scrollPadding: const EdgeInsets.only(bottom: 120),
                        decoration: buildClinicProfileFieldDecoration(
                          labelText: 'Registered Mobile Number',
                          hintText: 'e.g. +919000000100',
                          icon: Icons.phone_outlined,
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter phone number' : null,
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        key: const Key('clinic_edit_location_input'),
                        controller: locationCtrl,
                        style: inputTextStyle,
                        cursorColor: AppTheme.gsNavy,
                        scrollPadding: const EdgeInsets.only(bottom: 120),
                        decoration: buildClinicProfileFieldDecoration(
                          labelText: 'City / Location',
                          hintText: 'e.g. Mumbai',
                          icon: Icons.location_on_outlined,
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter location' : null,
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: ElevatedButton(
                          key: const Key('clinic_save_profile_button'),
                          onPressed: _isSavingProfile
                              ? null
                              : () async {
                                  if (!formKey.currentState!.validate()) return;
                                  setSheetState(() => _isSavingProfile = true);
                                  setState(() => _isSavingProfile = true);

                                  final updatedName = nameCtrl.text.trim();
                                  final updatedPhone = phoneCtrl.text.trim();
                                  final updatedLoc = locationCtrl.text.trim();

                                  // 0. If a new photo was selected, upload it to Supabase `dentaguru-storage/avatars/` first
                                  String? uploadedPhotoUrl;
                                  if (!pendingRemovePhoto && pendingPhotoBytes != null && pendingPhotoBytes!.isNotEmpty) {
                                    final uploadRes = await ApiService().uploadProfilePhotoToStorage(
                                      bytes: pendingPhotoBytes!,
                                      filename: 'clinic_${clinic?.id ?? "profile"}_avatar.jpg',
                                      folder: 'avatars',
                                    );
                                    if (uploadRes['success'] != true ||
                                        (uploadRes['url'] ?? '').toString().trim().isEmpty) {
                                      if (sheetCtx.mounted) {
                                        setSheetState(() => _isSavingProfile = false);
                                      }
                                      if (mounted) {
                                        setState(() => _isSavingProfile = false);
                                      }
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              uploadRes['message']?.toString() ?? 'Failed to upload profile photo.',
                                            ),
                                            backgroundColor: Colors.red.shade700,
                                          ),
                                        );
                                      }
                                      return;
                                    }
                                    uploadedPhotoUrl = uploadRes['url'].toString().trim();
                                  }

                                  // 1. Authoritative Authenticated Express Backend Update (no direct Supabase users.update)
                                  final apiRes = await ApiService().updateClinicManagerProfile(
                                    name: updatedName,
                                    phone: updatedPhone,
                                    location: updatedLoc,
                                    profilePhoto: uploadedPhotoUrl,
                                    removeProfilePhoto: pendingRemovePhoto,
                                  );

                                  if (apiRes['success'] != true) {
                                    if (sheetCtx.mounted) {
                                      setSheetState(() => _isSavingProfile = false);
                                    }
                                    if (mounted) {
                                      setState(() => _isSavingProfile = false);
                                    }
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            apiRes['message']?.toString() ?? 'Failed to update profile.',
                                          ),
                                          backgroundColor: Colors.red.shade700,
                                        ),
                                      );
                                    }
                                    return;
                                  }

                                  final serverUser = apiRes['user'] is Map
                                      ? Map<String, dynamic>.from(apiRes['user'] as Map)
                                      : const <String, dynamic>{};
                                  final savedName = (serverUser['name']?.toString().trim().isNotEmpty == true)
                                      ? serverUser['name'].toString().trim()
                                      : updatedName;
                                  final savedPhone = (serverUser['phone']?.toString().trim().isNotEmpty == true)
                                      ? serverUser['phone'].toString().trim()
                                      : updatedPhone;
                                  final savedLoc = (serverUser['location']?.toString().trim().isNotEmpty == true)
                                      ? serverUser['location'].toString().trim()
                                      : updatedLoc;

                                  final persistedPhotoUrl = pendingRemovePhoto
                                      ? ''
                                      : (serverUser['profilePhoto'] ?? uploadedPhotoUrl ?? '').toString().trim();

                                  // 2. Sync Persistent Local Session with confirmed server values
                                  await SessionService().updateSessionUser(
                                    name: savedName,
                                    phone: savedPhone,
                                    additionalMetadata: {
                                      'location': savedLoc,
                                      'city': savedLoc,
                                      'managerName': savedName,
                                      if (pendingRemovePhoto)
                                        'profilePhoto': ''
                                      else if (persistedPhotoUrl.isNotEmpty)
                                        'profilePhoto': persistedPhotoUrl,
                                    },
                                  );
                                  if (mounted && (pendingRemovePhoto || pendingPhotoBytes != null)) {
                                    setState(() {
                                      if (pendingRemovePhoto) {
                                        _profilePhotoRemoved = true;
                                        _localProfilePhotoBytes = null;
                                        _localProfilePhotoUrl = null;
                                      } else {
                                        _profilePhotoRemoved = false;
                                        _localProfilePhotoBytes = pendingPhotoBytes;
                                        _localProfilePhotoUrl = persistedPhotoUrl.isNotEmpty ? persistedPhotoUrl : null;
                                      }
                                    });
                                  }

                                  // 3. Update Clinic Cache in PatientProblemService
                                  if (clinic != null) {
                                    final clinicRes = await _problemService.updateClinicDetails(
                                      clinicId: clinic.id,
                                      clinicName: clinic.clinicName,
                                      location: clinic.location,
                                    );
                                    if (clinicRes['success'] != true) {
                                      if (mounted) {
                                        setState(() {
                                          _isSavingProfile = false;
                                        });
                                      }
                                      if (sheetCtx.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(
                                            content: Text((clinicRes['message'] ?? 'Failed to update clinic profile.').toString()),
                                            backgroundColor: AppTheme.gsRed,
                                          ),
                                        );
                                      }
                                      return;
                                    }
                                  }

                                  if (mounted) {
                                    setState(() {
                                      _isSavingProfile = false;
                                    });
                                  }
                                  if (sheetCtx.mounted) {
                                    Navigator.pop(sheetCtx);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('Profile updated successfully.'),
                                        backgroundColor: AppTheme.gsNavy,
                                      ),
                                    );
                                  }
                                },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF012A58),
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          child: _isSavingProfile
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                )
                              : const Text(
                                  'Save changes',
                                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              ),
            );
          },
        ),
        );
      },
    );
  }

  // ── Edit Clinic Details ──

  Future<void> _openEditClinicDetailsSheet(BuildContext context) async {
    final clinic = _resolveCurrentClinic();
    final cId = clinic?.id ?? _problemService.authenticatedClinicId;
    final cName = (clinic?.clinicName.trim().isNotEmpty == true)
        ? clinic!.clinicName.trim()
        : _problemService.authenticatedClinicName.trim();
    final cLoc = (clinic?.location.trim().isNotEmpty == true)
        ? clinic!.location.trim()
        : _problemService.authenticatedClinicLocation.trim();
    final sessionMetaCover =
        (SessionService().currentSession?.metadata['coverImageUrl'] ?? '').toString().trim();
    final cCover = _problemService.clinicCoverUrlFor(
      cId,
      cName,
      fallbackUrl: (clinic?.coverImageUrl.trim().isNotEmpty == true)
          ? clinic!.coverImageUrl
          : sessionMetaCover,
    );
    final cCoverBytes = _problemService.clinicCoverBytesFor(cId, cName);
    final sessionMeta = SessionService().currentSession?.metadata ?? const <String, dynamic>{};
    final metaDeptIds = (sessionMeta['departmentIds'] is List)
        ? (sessionMeta['departmentIds'] as List).map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    final metaDepts = (sessionMeta['departments'] is List)
        ? (sessionMeta['departments'] as List).map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    final initDeptIds = (clinic?.departmentIds.isNotEmpty == true) ? clinic!.departmentIds : metaDeptIds;
    final initDeptNames = (clinic?.services.isNotEmpty == true) ? clinic!.services : metaDepts;

    final initCity = (clinic?.city.trim().isNotEmpty == true)
        ? clinic!.city.trim()
        : (sessionMeta['city'] ?? '').toString().trim();
    final initDistrict = (clinic?.district.trim().isNotEmpty == true)
        ? clinic!.district.trim()
        : (sessionMeta['district'] ?? '').toString().trim();
    final initState = (clinic?.state.trim().isNotEmpty == true)
        ? clinic!.state.trim()
        : (sessionMeta['state'] ?? '').toString().trim();
    final initPincode = (clinic?.pincode.trim().isNotEmpty == true)
        ? clinic!.pincode.trim()
        : (sessionMeta['pincode'] ?? '').toString().trim();
    final initCountry = (clinic?.country.trim().isNotEmpty == true)
        ? clinic!.country.trim()
        : ((sessionMeta['country'] ?? 'India').toString().trim().isNotEmpty
            ? (sessionMeta['country'] ?? 'India').toString().trim()
            : 'India');
    final initPlaceId = (clinic?.placeId.trim().isNotEmpty == true)
        ? clinic!.placeId.trim()
        : (sessionMeta['placeId'] ?? sessionMeta['place_id'] ?? '').toString().trim();
    final double? initLat = clinic?.latitude ?? double.tryParse((sessionMeta['latitude'] ?? '').toString());
    final double? initLng = clinic?.longitude ?? double.tryParse((sessionMeta['longitude'] ?? '').toString());

    await showEditClinicDetailsSheet(
      context: context,
      clinicId: cId,
      initialName: cName,
      initialLocation: cLoc,
      initialCity: initCity,
      initialDistrict: initDistrict,
      initialState: initState,
      initialPincode: initPincode,
      initialCountry: initCountry,
      initialLatitude: initLat,
      initialLongitude: initLng,
      initialPlaceId: initPlaceId,
      initialCoverUrl: cCover,
      initialCoverBytes: cCoverBytes,
      availableDepartments: _problemService.activeSpecialties,
      initialDepartmentIds: initDeptIds,
      initialDepartmentNames: initDeptNames,
      onSave: ({
        required String name,
        required String location,
        required String coverUrl,
        Uint8List? coverBytes,
        bool removeCoverPhoto = false,
        List<String> departmentIds = const [],
        List<String> departmentNames = const [],
      }) async {
        final messenger = ScaffoldMessenger.maybeOf(context);
        final res = await _problemService.updateClinicDetails(
          clinicId: cId,
          clinicName: name,
          location: location,
          previousClinicName: cName,
          coverImageUrl: removeCoverPhoto ? '' : coverUrl,
          coverImageBytes: removeCoverPhoto ? null : coverBytes,
          removeCoverPhoto: removeCoverPhoto,
          departmentIds: departmentIds,
          departments: departmentNames,
        );
        if (res['success'] != true) {
          messenger?.showSnackBar(
            SnackBar(
              content: Text((res['message'] ?? 'Failed to save clinic details.').toString()),
              backgroundColor: AppTheme.gsRed,
            ),
          );
        }
      },
      onSaveWithLocation: ({
        required String name,
        required String location,
        required String city,
        required String district,
        required String state,
        required String pincode,
        required String country,
        double? latitude,
        double? longitude,
        required String placeId,
        required String coverUrl,
        Uint8List? coverBytes,
        bool removeCoverPhoto = false,
        List<String> departmentIds = const [],
        List<String> departmentNames = const [],
      }) async {
        final messenger = ScaffoldMessenger.maybeOf(context);
        final res = await _problemService.updateClinicDetails(
          clinicId: cId,
          clinicName: name,
          location: location,
          city: city,
          district: district,
          state: state,
          pincode: pincode,
          country: country,
          latitude: latitude,
          longitude: longitude,
          placeId: placeId,
          previousClinicName: cName,
          coverImageUrl: removeCoverPhoto ? '' : coverUrl,
          coverImageBytes: removeCoverPhoto ? null : coverBytes,
          removeCoverPhoto: removeCoverPhoto,
          departmentIds: departmentIds,
          departments: departmentNames,
        );
        if (res['success'] != true) {
          messenger?.showSnackBar(
            SnackBar(
              content: Text((res['message'] ?? 'Failed to save clinic details.').toString()),
              backgroundColor: AppTheme.gsRed,
            ),
          );
          return;
        }
        if (SessionService().currentSession?.role.toLowerCase().contains('clinic') == true) {
          await SessionService().updateSessionUser(
            name: name,
            additionalMetadata: {
              'clinicName': name,
              'clinic_name': name,
              'clinicAddress': location,
              'location': location,
              'city': city,
              'district': district,
              'state': state,
              'pincode': pincode,
              'country': country,
              if (latitude != null) 'latitude': latitude,
              if (longitude != null) 'longitude': longitude,
              'placeId': placeId,
              'coverImageUrl': removeCoverPhoto ? '' : coverUrl,
              'departmentIds': departmentIds,
              'departments': departmentNames,
            },
          );
        }
        if (mounted) {
          setState(() {});
          messenger?.showSnackBar(
            const SnackBar(
              content: Text('Clinic details & location saved.'),
              backgroundColor: AppTheme.gsNavy,
            ),
          );
        }
      },
    );
  }

  // ── Patient Referrals ──

  void _openPatientReferrals(BuildContext context) {
    final clinic = _resolveCurrentClinic();
    final clinicName = clinic?.clinicName ?? _problemService.authenticatedClinicName;
    final referrals = _problemService.clinicReferralsFor(clinicName: clinicName);

    showClinicReferralsSheet(
      context: context,
      clinicName: clinicName.isNotEmpty ? clinicName : 'Clinic Facility',
      referrals: referrals,
      onOpenReferralDirectory: () => ReferredPatientsSheet.show(context),
    );
  }

  // ── Call Helpline ──

  Future<void> _callHelpline() async {
    const helpline = clinicalHelplineNumber;
    final uri = Uri.parse('tel:$helpline');
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Helpline: $helpline (24/7 Clinical Care Helpline)'),
              backgroundColor: AppTheme.gsNavy,
            ),
          );
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Helpline: $helpline (24/7 Clinical Care Helpline)'),
            backgroundColor: AppTheme.gsNavy,
          ),
        );
      }
    }
  }

  // ── Logout Flow ──

  Future<void> _confirmAndSignOut(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Log out of Clinic Account?',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: Color(0xFF0F172A),
          ),
        ),
        content: const Text(
          'Are you sure you want to log out from this clinic management portal session?',
          style: TextStyle(fontSize: 14, color: Color(0xFF475569), height: 1.4),
        ),
        actions: [
          TextButton(
            key: const Key('cancel_logout_button'),
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text(
              'Cancel',
              style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.gsNavy),
            ),
          ),
          ElevatedButton(
            key: const Key('confirm_logout_button'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFE3434),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('Log out', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    await _problemService.clearClinicSession();
    await SessionService().clearSession();

    if (!mounted || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Signed out from Clinic account.'),
        backgroundColor: AppTheme.gsNavy,
      ),
    );
    try {
      context.go('/login');
    } catch (_) {}
  }

  // ── Terms & Privacy Dialogs ──

  void _showTermsDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Terms of Use',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
        ),
        content: const SingleChildScrollView(
          child: Text(
            'GS HEALTH CLINIC PARTNER TERMS OF SERVICE\n\n'
            '1. Clinic Facilities & Listings\n'
            'Participating clinics must maintain accurate operational hours, doctor associations, and facility disclosures on the GS HEALTH platform.\n\n'
            '2. Patient Data & E-Prescriptions\n'
            'All patient records, referrals, and diagnostic files received are strictly confidential and governed by Indian Medical Council & Telemedicine Practice Guidelines.\n\n'
            '3. Specialist Referrals & Consultations\n'
            'Referrals transmitted through the GS HEALTH network must be acknowledged promptly by authorized clinical personnel.',
            style: TextStyle(fontSize: 13.5, color: Color(0xFF334155), height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close', style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.gsNavy)),
          ),
        ],
      ),
    );
  }

  void _showPrivacyDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Privacy Policy',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
        ),
        content: const SingleChildScrollView(
          child: Text(
            'GS HEALTH CLINICAL PRIVACY POLICY\n\n'
            '1. Information Collection\n'
            'We collect clinic operational information, manager contact credentials, and verified doctor rosters to provide streamlined appointment management and patient referral exchange.\n\n'
            '2. Storage & Encryption\n'
            'All medical records, patient consultation requests, and diagnostic scans are protected with end-to-end encryption in compliance with healthcare data protection standards.\n\n'
            '3. Third-Party Sharing\n'
            'Clinical data is never sold or shared with non-authorized commercial entities.',
            style: TextStyle(fontSize: 13.5, color: Color(0xFF334155), height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close', style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.gsNavy)),
          ),
        ],
      ),
    );
  }

  // ── Delete Account Flow ──

  Future<void> _confirmAndDeleteClinicAccount(BuildContext context) async {
    final clinic = _resolveCurrentClinic();
    final clinicId = clinic?.id ?? _problemService.authenticatedClinicId;
    final clinicName = clinic?.clinicName ?? _problemService.authenticatedClinicName;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Delete clinic account?',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: Color(0xFF0F172A),
          ),
        ),
        content: const Text(
          'Are you sure you want to permanently delete your GS HEALTH Clinic account, facility records, and practice listings? This action cannot be undone.',
          style: TextStyle(fontSize: 14, color: Color(0xFF475569), height: 1.4),
        ),
        actions: [
          TextButton(
            key: const Key('cancel_delete_clinic_account_button'),
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text(
              'Cancel',
              style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.gsNavy),
            ),
          ),
          ElevatedButton(
            key: const Key('confirm_delete_clinic_account_button'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFE3434),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('Delete account', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    await _problemService.deleteCurrentClinicAccount(
      clinicId: clinicId,
      clinicName: clinicName,
    );
    await SessionService().clearSession();

    if (!mounted || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Your Clinic account has been permanently deleted.'),
        backgroundColor: AppTheme.gsNavy,
      ),
    );
    try {
      context.go('/login');
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final clinic = _resolveCurrentClinic();
    final clinicId = clinic?.id ?? _problemService.authenticatedClinicId;
    final clinicName = (clinic?.clinicName.trim().isNotEmpty == true)
        ? clinic!.clinicName.trim()
        : (_problemService.authenticatedClinicName.trim().isNotEmpty
            ? _problemService.authenticatedClinicName.trim()
            : 'Clinic Profile');
    final clinicAddress = (clinic?.location.trim().isNotEmpty == true)
        ? clinic!.location.trim()
        : (_problemService.authenticatedClinicLocation.trim().isNotEmpty
            ? _problemService.authenticatedClinicLocation.trim()
            : 'Location not specified');
    final isFeatured = _problemService.isClinicFeaturedFor(
      clinicId,
      clinicName,
      modelValue: clinic?.isFeatured ?? false,
    );
    final sessionMetaCover =
        (SessionService().currentSession?.metadata['coverImageUrl'] ?? '').toString().trim();
    final clinicCoverUrl = _problemService.clinicCoverUrlFor(
      clinicId,
      clinicName,
      fallbackUrl: (clinic?.coverImageUrl.trim().isNotEmpty == true)
          ? clinic!.coverImageUrl
          : sessionMetaCover,
    );
    final clinicCoverBytes = _problemService.clinicCoverBytesFor(clinicId, clinicName);
    final sessionMeta = SessionService().currentSession?.metadata ?? const <String, dynamic>{};
    final List<String> clinicDepartments = (() {
      final raw = (clinic?.services.isNotEmpty == true)
          ? clinic!.services
          : ((sessionMeta['departments'] is List)
              ? (sessionMeta['departments'] as List).map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
              : const <String>[]);
      final seen = <String>{};
      final list = <String>[];
      for (final d in raw) {
        final clean = d.trim();
        if (clean.isNotEmpty && seen.add(clean.toLowerCase())) list.add(clean);
      }
      list.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      return list;
    })();

    final managerName = _resolveManagerName(clinic);
    final managerPhone = _resolveManagerPhone(clinic);
    final managerLocation = _resolveManagerLocation(clinic);
    final initials = _getInitials(managerName);

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        bottom: true,
        child: SingleChildScrollView(
          key: const Key('clinic_profile_scroll_view'),
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Top Header Navigation ──
              Row(
                children: [
                  InkWell(
                    key: const Key('clinic_profile_back_button'),
                    onTap: () {
                      if (Navigator.of(context).canPop()) {
                        Navigator.of(context).pop();
                      } else {
                        context.go('/clinic');
                      }
                    },
                    borderRadius: BorderRadius.circular(22),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: const Center(
                        child: Icon(Icons.chevron_left_rounded, color: Color(0xFF0F172A), size: 28),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Text(
                    'Profile',
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                      letterSpacing: -0.4,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // ── 1. Profile Header Card (Clinic Manager) ──
              Container(
                key: const Key('clinic_manager_profile_card'),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  children: [
                    // Editable Circular Clinic Avatar (Upload / Change / Remove)
                    Builder(
                      builder: (context) {
                        final photo = _resolveClinicProfilePhoto();
                        final hasPhoto = (photo.bytes != null && photo.bytes!.isNotEmpty) ||
                            (photo.url != null && photo.url!.trim().isNotEmpty);
                        final initialsWidget = Center(
                          child: Text(
                            initials,
                            style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF012A58),
                              letterSpacing: 0.5,
                            ),
                          ),
                        );
                        return Stack(
                          clipBehavior: Clip.none,
                          children: [
                            InkWell(
                              key: const Key('clinic_profile_avatar_edit_button'),
                              customBorder: const CircleBorder(),
                              onTap: () => _showClinicProfilePhotoSheet(context),
                              child: Container(
                                width: 86,
                                height: 86,
                                decoration: const BoxDecoration(
                                  color: Color(0x14012A58),
                                  shape: BoxShape.circle,
                                ),
                                child: (photo.bytes != null && photo.bytes!.isNotEmpty)
                                    ? ClipOval(
                                        child: Image.memory(
                                          photo.bytes!,
                                          width: 86,
                                          height: 86,
                                          fit: BoxFit.cover,
                                          gaplessPlayback: true,
                                          errorBuilder: (_, __, ___) => initialsWidget,
                                        ),
                                      )
                                    : (photo.url != null && photo.url!.trim().isNotEmpty)
                                        ? ClipOval(
                                            child: GsCachedNetworkImage(
                                              imageUrl: photo.url!,
                                              width: 86,
                                              height: 86,
                                              fit: BoxFit.cover,
                                              placeholder: initialsWidget,
                                              errorWidget: initialsWidget,
                                            ),
                                          )
                                        : initialsWidget,
                              ),
                            ),
                            Positioned(
                              right: -2,
                              bottom: -2,
                              child: InkWell(
                                key: const Key('clinic_profile_avatar_camera_badge'),
                                customBorder: const CircleBorder(),
                                onTap: () => _showClinicProfilePhotoSheet(context),
                                child: Container(
                                  width: 30,
                                  height: 30,
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: const Color(0xFFE2E8F0)),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(alpha: 0.12),
                                        blurRadius: 6,
                                        offset: const Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                  child: Icon(
                                    hasPhoto ? Icons.edit_rounded : Icons.camera_alt_rounded,
                                    size: 15,
                                    color: AppTheme.gsNavy,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 14),
                    Text(
                      managerName,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                        letterSpacing: -0.3,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    // Role Badge
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0x14012A58),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        'Clinic',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF012A58),
                        ),
                      ),
                    ),
                    if (managerPhone.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.phone_outlined, size: 16, color: Color(0xFF64748B)),
                          const SizedBox(width: 6),
                          Flexible(
                            child: SingleLinePhoneText(
                              managerPhone.startsWith('+') ? managerPhone : '+$managerPhone',
                              alignment: Alignment.center,
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w500,
                                color: Color(0xFF475569),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (managerLocation.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.location_on_outlined, size: 16, color: Color(0xFF64748B)),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              managerLocation,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: Color(0xFF64748B),
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 18),
                    // Edit Profile Button
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        key: const Key('clinic_edit_profile_button'),
                        onPressed: () => _showEditManagerProfileSheet(context),
                        icon: const Icon(Icons.edit_note_rounded, size: 20, color: Color(0xFF1E293B)),
                        label: const Text(
                          'Edit profile',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0x14012A58),
                          elevation: 0,
                          side: const BorderSide(color: Color(0x40012A58)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // ── 2. Clinic Details Card ──
              Container(
                key: const Key('clinic_facility_details_card'),
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'CLINIC',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF64748B),
                        letterSpacing: 0.8,
                      ),
                    ),
                    if (clinicCoverBytes != null || clinicCoverUrl.trim().isNotEmpty) ...[
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Container(
                          key: const Key('clinic_profile_cover_photo'),
                          height: 156,
                          width: double.infinity,
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: clinicCoverBytes != null
                              ? Image.memory(clinicCoverBytes, fit: BoxFit.cover)
                              : GsCachedNetworkImage(
                                  imageUrl: clinicCoverUrl.trim(),
                                  fit: BoxFit.cover,
                                  cacheWidth: 800,
                                  errorWidget: const Center(
                                    child: Icon(
                                      Icons.local_hospital_outlined,
                                      size: 32,
                                      color: Color(0xFF94A3B8),
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      clinicName,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Icon(Icons.location_on_outlined, size: 16, color: Color(0xFF64748B)),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            clinicAddress,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: Color(0xFF64748B),
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    // Featured Clinic Badge (Only if clinic is actually featured)
                    if (isFeatured) ...[
                      const SizedBox(height: 12),
                      Container(
                        key: const Key('clinic_featured_badge'),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: const Color(0x14FE3434),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0x40FE3434)),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.star_rounded, size: 14, color: Color(0xFFFE3434)),
                            SizedBox(width: 4),
                            Text(
                              'FEATURED CLINIC',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFFFE3434),
                                letterSpacing: 0.6,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (clinicDepartments.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Column(
                        key: const Key('clinic_profile_departments_section'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'DEPARTMENTS',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF64748B),
                              letterSpacing: 0.7,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: clinicDepartments.map((dept) {
                              return Container(
                                key: Key('clinic_profile_dept_chip_$dept'),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: const Color(0x14012A58),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: const Color(0x33012A58)),
                                ),
                                child: Text(
                                  dept,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF012A58),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 16),
                    // Edit Clinic Details Button
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: OutlinedButton.icon(
                        key: const Key('clinic_edit_details_button'),
                        onPressed: () => _openEditClinicDetailsSheet(context),
                        icon: const Icon(Icons.apartment_rounded, size: 18, color: Color(0xFF0F172A)),
                        label: const Text(
                          'Edit clinic details',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: Colors.white,
                          side: const BorderSide(color: Color(0xFFE2E8F0)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // ── 3a. Refer Patient Menu Card (Clinic/Hospital Accounts Only) ──
              if (SessionService().currentSession == null ||
                  SessionService().currentSession!.role.trim().toLowerCase().contains('clinic') ||
                  _problemService.isClinicMode) ...[
                InkWell(
                  key: const Key('clinic_profile_refer_patient_button'),
                  onTap: () {
                    final activeClinic = _resolveCurrentClinic();
                    final cId = activeClinic?.id ?? _problemService.authenticatedClinicId;
                    ClinicReferPatientSheet.show(
                      context,
                      clinicId: cId,
                      clinicName: clinicName,
                      clinicPhone: _resolveManagerPhone(activeClinic),
                      clinicAddress: clinicAddress,
                      onReferralSubmitted: () {
                        _problemService.syncClinicReferralsFromApi(clinicId: cId, clinicName: clinicName);
                      },
                    );
                  },
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppTheme.gsNavy.withValues(alpha: 0.25)),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.person_add_alt_1_rounded, color: AppTheme.gsNavy, size: 21),
                        SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Refer Patient',
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0F172A),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Refer a clinic patient to another clinic or specialist doctor',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF64748B),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, size: 22, color: Color(0xFF94A3B8)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],

              // ── 3. Patient Referrals Menu Card ──
              InkWell(
                key: const Key('clinic_patient_referrals_button'),
                onTap: () => _openPatientReferrals(context),
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.alt_route_rounded, color: Color(0xFF012A58), size: 20),
                      SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          'Patient referrals',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, size: 22, color: Color(0xFF94A3B8)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // ── 3c. Share App Button (Clinic Profile) ──
              InkWell(
                key: const Key('clinic_profile_share_app_button'),
                onTap: () => ShareAppSection.openClinicShareApp(context),
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.share_rounded, color: Color(0xFF012A58), size: 20),
                      SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Share App',
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0F172A),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Share GS Health via WhatsApp, Instagram, Facebook & more',
                              style: TextStyle(
                                fontSize: 12,
                                color: Color(0xFF64748B),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, size: 22, color: Color(0xFF94A3B8)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // ── 4. Need Help Support Card ──
              Container(
                key: const Key('clinic_helpline_card'),
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'NEED HELP?',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF64748B),
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 8),
                    InkWell(
                      onTap: _callHelpline,
                      child: const Text(
                        'Call our 24/7 clinical care helpline for medical emergencies, appointments and consultations.',
                        style: TextStyle(
                          fontSize: 14,
                          color: Color(0xFF475569),
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // ── 5. Account Action Buttons ──

              // Log out Button
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton.icon(
                  key: const Key('clinic_logout_button'),
                  onPressed: () => _confirmAndSignOut(context),
                  icon: const Icon(Icons.logout_rounded, color: Color(0xFFFE3434), size: 18),
                  label: const Text(
                    'Log out',
                    style: TextStyle(
                      color: Color(0xFFFE3434),
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0x14FE3434),
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                ),
              ),
              const SizedBox(height: 10),

              // Terms of Use
              SizedBox(
                width: double.infinity,
                height: 52,
                child: OutlinedButton.icon(
                  key: const Key('clinic_terms_button'),
                  onPressed: () => _showTermsDialog(context),
                  icon: const Icon(Icons.description_outlined, color: Color(0xFF0F172A), size: 18),
                  label: const Text(
                    'Terms of Use',
                    style: TextStyle(
                      color: Color(0xFF0F172A),
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: Color(0xFFE2E8F0)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                ),
              ),
              const SizedBox(height: 10),

              // Privacy Policy
              SizedBox(
                width: double.infinity,
                height: 52,
                child: OutlinedButton.icon(
                  key: const Key('clinic_privacy_button'),
                  onPressed: () => _showPrivacyDialog(context),
                  icon: const Icon(Icons.shield_outlined, color: Color(0xFF0F172A), size: 18),
                  label: const Text(
                    'Privacy Policy',
                    style: TextStyle(
                      color: Color(0xFF0F172A),
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: Color(0xFFE2E8F0)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                ),
              ),
              const SizedBox(height: 10),

              // Delete My Account
              SizedBox(
                width: double.infinity,
                height: 52,
                child: OutlinedButton.icon(
                  key: const Key('clinic_delete_account_button'),
                  onPressed: () => _confirmAndDeleteClinicAccount(context),
                  icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFF0F172A), size: 18),
                  label: const Text(
                    'Delete my account',
                    style: TextStyle(
                      color: Color(0xFF0F172A),
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: Color(0xFFE2E8F0)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                ),
              ),
              const SizedBox(height: 24),

              // ── 6. GS HEALTH Footer Logo ──
              const Center(
                child: GsHealthLogo(
                  height: 58,
                  alignment: Alignment.center,
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}
