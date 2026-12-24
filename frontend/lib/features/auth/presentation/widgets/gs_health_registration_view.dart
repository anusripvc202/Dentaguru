import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../core/models/medical_specialty_model.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/clinic_directions_helper.dart';
import '../../../../core/utils/record_file_helper.dart';
import '../../../../core/widgets/certificate_upload_card.dart';
import '../../../../core/widgets/denta_guru_logo.dart';
import '../../../clinic/presentation/widgets/clinic_department_selector.dart';

/// Role enum for GS HEALTH authentication and registration.
enum UserRole { patient, dentist, clinic, admin }

/// Canonical GS HEALTH Preferred Languages list matching Patient Profile.
const List<String> kGsHealthLanguages = <String>[
  'English',
  'Hindi',
  'Marathi',
  'Tamil',
  'Telugu',
  'Kannada',
  'Malayalam',
  'Bengali',
  'Gujarati',
  'Punjabi',
  'Urdu',
  'Odia',
];

/// Native-script display labels strictly for Patient Registration → Preferred Communication Languages.
/// Stored and submitted values remain the canonical English keys in [kGsHealthLanguages].
const Map<String, String> kPatientRegistrationNativeLanguageLabels = <String, String>{
  'English': 'English',
  'Hindi': 'हिन्दी',
  'Telugu': 'తెలుగు',
  'Tamil': 'தமிழ்',
  'Kannada': 'ಕನ್ನಡ',
  'Malayalam': 'മലയാളം',
  'Marathi': 'मराठी',
  'Bengali': 'বাংলা',
  'Gujarati': 'ગુજરાતી',
  'Urdu': 'اردو',
};

const Map<String, List<String>> _kPatientNativeLanguageFontFallbacks = <String, List<String>>{
  'Hindi': ['Noto Sans Devanagari', 'Nirmala UI', 'Mangal', 'sans-serif'],
  'Marathi': ['Noto Sans Devanagari', 'Nirmala UI', 'Mangal', 'sans-serif'],
  'Telugu': ['Noto Sans Telugu', 'Nirmala UI', 'Gautami', 'sans-serif'],
  'Tamil': ['Noto Sans Tamil', 'Nirmala UI', 'Latha', 'sans-serif'],
  'Kannada': ['Noto Sans Kannada', 'Nirmala UI', 'Tunga', 'sans-serif'],
  'Malayalam': ['Noto Sans Malayalam', 'Nirmala UI', 'Kartika', 'sans-serif'],
  'Bengali': ['Noto Sans Bengali', 'Nirmala UI', 'Vrinda', 'sans-serif'],
  'Gujarati': ['Noto Sans Gujarati', 'Nirmala UI', 'Shruti', 'sans-serif'],
  'Urdu': ['Noto Nastaliq Urdu', 'Noto Naskh Arabic', 'Segoe UI', 'sans-serif'],
};

/// Patient-friendly chip labels for stored dental specialty values.
/// The stored value (e.g. 'General Dentistry') is what is submitted to the
/// backend, so existing specialty matching keeps working unchanged.
const Map<String, String> _kSpecialtyDisplayLabels = <String, String>{
  'general dentistry': 'General Dentist',
  'orthodontics': 'Orthodontist',
  'endodontics': 'Endodontist',
  'periodontics': 'Periodontist',
  'pediatric dentistry': 'Pediatric Dentist',
  'oral & maxillofacial surgery': 'Oral Surgeon',
  'prosthodontics': 'Prosthodontist',
};

String gsSpecialtyDisplayLabel(String specialty) =>
    _kSpecialtyDisplayLabels[specialty.trim().toLowerCase()] ?? specialty;

/// A registered clinic a dentist may associate with during registration.
class GsRegistrationClinicOption {
  final String id;
  final String name;
  final String location;

  const GsRegistrationClinicOption({
    required this.id,
    required this.name,
    required this.location,
  });
}

class GsHealthRegistrationView extends StatelessWidget {
  final GlobalKey<FormState> formKey;
  final UserRole selectedRole;
  final bool isAuthorizedAdminPortal;
  final bool isOtpVerified;
  final String? verifiedPhone;
  final bool isRegistering;
  final TextEditingController nameController;
  final TextEditingController cityController;
  final TextEditingController? districtController;
  final TextEditingController? stateController;
  final TextEditingController pincodeController;
  final TextEditingController emailController;
  final TextEditingController phoneController;
  final TextEditingController locationController;
  final TextEditingController licenseNoController;
  final TextEditingController qualificationController;
  final TextEditingController clinicNameController;
  final TextEditingController clinicAddressController;
  final TextEditingController experienceController;
  final TextEditingController adminEmployeeIdController;
  final TextEditingController adminDeptController;
  final String selectedAdminRoleType;
  final String? selectedSpecialty;
  final List<String> specialtyOptions;
  final Set<String> selectedLanguages;
  final double? selectedLatitude;
  final double? selectedLongitude;
  final String? selectedMapLocationName;
  final String selectedPlaceId;
  final String? mapLocationErrorText;
  final VoidCallback? onClearMapLocation;
  final Uint8List? pickedImageBytes;
  final String? pickedImageName;
  final Widget Function() mobileOtpSectionBuilder;
  final Widget Function()? doctorContactNumbersBuilder;
  final ValueChanged<UserRole> onRoleSelected;
  final ValueChanged<String> onLanguageToggled;
  final ValueChanged<String> onAdminRoleTypeChanged;
  final ValueChanged<String> onSpecialtyChanged;
  final VoidCallback onPickImage;
  final VoidCallback? onPickCameraImage;
  final VoidCallback? onRemoveImage;
  final String? imageErrorText;
  final VoidCallback onOpenMapPicker;
  final VoidCallback onContinuePressed;
  final VoidCallback onUseAnotherNumber;
  final VoidCallback onOpenAdminSignIn;
  final List<GsRegistrationClinicOption> clinicOptions;
  final ValueChanged<GsRegistrationClinicOption?>? onClinicSelected;
  final List<MedicalSpecialtyModel> clinicDepartmentOptions;
  final List<String> selectedClinicDepartmentIds;
  final List<String> selectedClinicDepartmentNames;
  final void Function(List<String> ids, List<String> names)? onClinicDepartmentsChanged;
  final PickedRecordFile? pickedCertificateFile;
  final String? certificateErrorText;
  final VoidCallback? onPickCertificate;
  final VoidCallback? onRemoveCertificate;

  const GsHealthRegistrationView({
    super.key,
    required this.formKey,
    required this.selectedRole,
    required this.isAuthorizedAdminPortal,
    required this.isOtpVerified,
    required this.verifiedPhone,
    required this.isRegistering,
    required this.nameController,
    required this.cityController,
    this.districtController,
    this.stateController,
    required this.pincodeController,
    required this.emailController,
    required this.phoneController,
    required this.locationController,
    required this.licenseNoController,
    required this.qualificationController,
    required this.clinicNameController,
    required this.clinicAddressController,
    required this.experienceController,
    required this.adminEmployeeIdController,
    required this.adminDeptController,
    required this.selectedAdminRoleType,
    required this.selectedSpecialty,
    required this.specialtyOptions,
    required this.selectedLanguages,
    required this.selectedLatitude,
    required this.selectedLongitude,
    required this.selectedMapLocationName,
    this.selectedPlaceId = '',
    this.mapLocationErrorText,
    this.onClearMapLocation,
    required this.pickedImageBytes,
    required this.pickedImageName,
    required this.mobileOtpSectionBuilder,
    this.doctorContactNumbersBuilder,
    required this.onRoleSelected,
    required this.onLanguageToggled,
    required this.onAdminRoleTypeChanged,
    required this.onSpecialtyChanged,
    required this.onPickImage,
    this.onPickCameraImage,
    this.onRemoveImage,
    this.imageErrorText,
    required this.onOpenMapPicker,
    required this.onContinuePressed,
    required this.onUseAnotherNumber,
    required this.onOpenAdminSignIn,
    this.clinicOptions = const <GsRegistrationClinicOption>[],
    this.onClinicSelected,
    this.clinicDepartmentOptions = const <MedicalSpecialtyModel>[],
    this.selectedClinicDepartmentIds = const <String>[],
    this.selectedClinicDepartmentNames = const <String>[],
    this.onClinicDepartmentsChanged,
    this.pickedCertificateFile,
    this.certificateErrorText,
    this.onPickCertificate,
    this.onRemoveCertificate,
  });

  bool get _isRestrictedAdminSelected =>
      selectedRole == UserRole.admin && !isAuthorizedAdminPortal;

  @override
  Widget build(BuildContext context) {
    final bottomSafe = MediaQuery.viewPaddingOf(context).bottom;
    final hasVerifiedPhone =
        isOtpVerified && verifiedPhone != null && verifiedPhone!.trim().isNotEmpty;

    return Scaffold(
      backgroundColor: Colors.white,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final horizontalPad = constraints.maxWidth < 360 ? 16.0 : 22.0;
            return SingleChildScrollView(
              key: const Key('registration_scroll_view'),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              padding: EdgeInsets.fromLTRB(
                horizontalPad,
                16,
                horizontalPad,
                bottomSafe + 28,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Form(
                    key: formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Center(
                            child: GsHealthLogo(
                              key: Key('reg_gs_health_logo'),
                              height: 82,
                              alignment: Alignment.center,
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        _buildStatusLine(hasVerifiedPhone),
                        const SizedBox(height: 8),
                        _buildHeadline(),
                        const SizedBox(height: 8),
                        Text(
                          'Tell us who you are so we can set things up.',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 15,
                            fontWeight: FontWeight.w400,
                            color: const Color(0xFF475569),
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 22),
                        _buildRoleGrid(),
                        const SizedBox(height: 24),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          switchInCurve: Curves.easeOut,
                          switchOutCurve: Curves.easeIn,
                          child: _buildRoleSection(context),
                        ),
                        const SizedBox(height: 26),
                        _buildBottomActions(),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildStatusLine(bool hasVerifiedPhone) {
    if (hasVerifiedPhone) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.verified_user_rounded,
                size: 15,
                color: AppTheme.gsRed,
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  'Signed in as +91${verifiedPhone!.trim()}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.gsNavy,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: const BoxDecoration(
            color: AppTheme.gsRed,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'Mobile OTP verification required before saving',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: const Color(0xFF475569),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHeadline() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: 'Welcome to\n',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.gsNavy,
                  height: 1.15,
                  letterSpacing: -0.6,
                ),
              ),
              TextSpan(
                text: 'GS ',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.gsNavy,
                  height: 1.15,
                  letterSpacing: -0.6,
                ),
              ),
              TextSpan(
                text: 'HEALTH',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.gsRed,
                  height: 1.15,
                  letterSpacing: -0.6,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Container(
          width: 44,
          height: 4,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(2),
            gradient: const LinearGradient(
              colors: [AppTheme.gsNavy, AppTheme.gsRed],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRoleGrid() {
    return IntrinsicHeight(
      key: const Key('reg_role_grid'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _buildRoleCard(
              cardKey: const Key('reg_role_patient'),
              role: UserRole.patient,
              title: 'Patient',
              subtitle: 'Get triage & book visits',
              icon: Icons.person_rounded,
              unselectedTint: AppTheme.gsNavy,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _buildRoleCard(
              cardKey: const Key('reg_role_dentist'),
              role: UserRole.dentist,
              title: 'Doctor',
              subtitle: 'Manage your patients',
              icon: Icons.medical_services_rounded,
              unselectedTint: AppTheme.gsRed,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _buildRoleCard(
              cardKey: const Key('reg_role_clinic'),
              role: UserRole.clinic,
              title: 'Clinic',
              subtitle: 'Run your practice',
              icon: Icons.local_hospital_rounded,
              unselectedTint: AppTheme.gsNavy,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRoleCard({
    required Key cardKey,
    required UserRole role,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color unselectedTint,
  }) {
    final bool isSelected = selectedRole == role;

    return Semantics(
      button: true,
      selected: isSelected,
      label: '$title role card',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: cardKey,
          borderRadius: BorderRadius.circular(16),
          onTap: () => onRoleSelected(role),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            decoration: BoxDecoration(
              color: isSelected ? const Color(0x14012A58) : Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isSelected ? AppTheme.gsNavy : const Color(0xFFE2E8F0),
                width: isSelected ? 2.0 : 1.2,
              ),
              boxShadow: isSelected
                  ? [
                      BoxShadow(
                        color: AppTheme.gsNavy.withValues(alpha: 0.08),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ]
                  : const [
                      BoxShadow(
                        color: Color(0x060F172A),
                        blurRadius: 5,
                        offset: Offset(0, 2),
                      ),
                    ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppTheme.gsRed
                            : unselectedTint.withValues(alpha: 0.09),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        icon,
                        size: 19,
                        color: isSelected ? Colors.white : unselectedTint,
                      ),
                    ),
                    if (isSelected)
                      Container(
                        padding: const EdgeInsets.all(2),
                        decoration: const BoxDecoration(
                          color: AppTheme.gsNavy,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.check_rounded,
                          size: 11,
                          color: Colors.white,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: isSelected ? AppTheme.gsNavy : const Color(0xFF0F172A),
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w400,
                    color: const Color(0xFF475569),
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRoleSection(BuildContext context) {
    switch (selectedRole) {
      case UserRole.patient:
        return _buildPatientFormSection();
      case UserRole.dentist:
        return _buildDentistFormSection();
      case UserRole.clinic:
        return _buildClinicFormSection();
      case UserRole.admin:
        return _buildPatientFormSection();
    }
  }

  Widget _buildPatientFormSection() {
    return Column(
      key: const ValueKey('patient_form_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildFieldLabel('FULL NAME'),
        const SizedBox(height: 8),
        TextFormField(
          key: const Key('reg_full_name_field'),
          controller: nameController,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          scrollPadding: const EdgeInsets.only(bottom: 120),
          style: _fieldTextStyle(),
          validator: (val) =>
              (val == null || val.trim().isEmpty) ? 'Please enter your name' : null,
          decoration: _fieldDecoration(hintText: 'e.g. Riya Sharma'),
        ),
        const SizedBox(height: 18),
        _buildFieldLabel('CITY'),
        const SizedBox(height: 8),
        TextFormField(
          key: const Key('reg_city_field'),
          controller: cityController,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          scrollPadding: const EdgeInsets.only(bottom: 120),
          style: _fieldTextStyle(),
          validator: (_) => null,
          decoration: _fieldDecoration(hintText: 'e.g. Mumbai'),
        ),
        const SizedBox(height: 18),
        _buildFieldLabel('PREFERRED LANGUAGES'),
        const SizedBox(height: 10),
        _buildPreferredLanguagesWrap(),
        if (!isOtpVerified) ...[
          const SizedBox(height: 20),
          mobileOtpSectionBuilder(),
        ],
      ],
    );
  }

  Widget _buildDentistFormSection() {
    final List<String> sortedSpecialtyOptions =
        MedicalSpecialtyModel.sortSpecialtiesAlphabetically(
      specialtyOptions,
      sortKeyBuilder: gsSpecialtyDisplayLabel,
    );
    final String? effectiveSpecialty = (selectedSpecialty != null &&
            selectedSpecialty!.trim().isNotEmpty &&
            sortedSpecialtyOptions.contains(selectedSpecialty!.trim()))
        ? selectedSpecialty!.trim()
        : null;

    return Column(
      key: const ValueKey('dentist_form_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 0. Profile Image (Optional)
        _buildFieldLabel('PROFILE IMAGE (OPTIONAL)'),
        const SizedBox(height: 8),
        _buildDoctorProfileImageSection(),
        const SizedBox(height: 18),

        // 1. Doctor Name (Mandatory)
        _buildFieldLabel('DOCTOR NAME', isRequired: true),
        const SizedBox(height: 8),
        TextFormField(
          key: const Key('reg_full_name_field'),
          controller: nameController,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          scrollPadding: const EdgeInsets.only(bottom: 120),
          style: _fieldTextStyle(),
          validator: (val) => (val == null || val.trim().isEmpty)
              ? 'Please enter doctor name'
              : null,
          decoration: _fieldDecoration(hintText: 'e.g. Dr. Riya Sharma'),
        ),
        const SizedBox(height: 18),

        // 2. City
        _buildFieldLabel('CITY'),
        const SizedBox(height: 8),
        TextFormField(
          key: const Key('reg_city_field'),
          controller: cityController,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          scrollPadding: const EdgeInsets.only(bottom: 120),
          style: _fieldTextStyle(),
          validator: (val) =>
              (val == null || val.trim().isEmpty) ? 'Please enter city' : null,
          decoration: _fieldDecoration(hintText: 'e.g. Mumbai'),
        ),
        const SizedBox(height: 18),

        // 2b. Email Address (Optional — saved only when explicitly entered)
        _buildFieldLabel('EMAIL ADDRESS (OPTIONAL)'),
        const SizedBox(height: 8),
        TextFormField(
          key: const Key('reg_dentist_email_field'),
          controller: emailController,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          scrollPadding: const EdgeInsets.only(bottom: 120),
          style: _fieldTextStyle(),
          validator: (val) {
            final v = (val ?? '').trim();
            if (v.isEmpty) return null;
            if (!RegExp(r'^\S+@\S+\.\S+$').hasMatch(v)) {
              return 'Please enter a valid email address';
            }
            return null;
          },
          decoration: _fieldDecoration(hintText: 'e.g. dr.riya@clinic.com (optional)'),
        ),
        const SizedBox(height: 18),

        // 3. Languages You Consult In (Mandatory — at least one language)
        _buildFieldLabel('LANGUAGES YOU CONSULT IN', isRequired: true),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Languages Known',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppTheme.gsNavy,
              ),
            ),
            Text(
              '• Select at least one (${selectedLanguages.length} selected)',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: const Color(0xFF64748B),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        FormField<Set<String>>(
          key: const Key('reg_languages_form_field'),
          initialValue: selectedLanguages,
          validator: (_) => selectedLanguages.isEmpty
              ? 'Please select at least one language you consult in'
              : null,
          builder: (field) {
            final showError = field.hasError &&
                field.errorText != null &&
                selectedLanguages.isEmpty;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _DoctorLanguagesCheckboxDropdown(
                  selectedLanguages: selectedLanguages,
                  onLanguageToggled: onLanguageToggled,
                  hasError: showError,
                ),
                if (showError) ...[
                  const SizedBox(height: 8),
                  Text(
                    field.errorText!,
                    key: const Key('reg_languages_error'),
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.gsRed,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
        const SizedBox(height: 20),

        // 4. Speciality (Mandatory)
        _buildFieldLabel('SPECIALITY', isRequired: true),
        const SizedBox(height: 10),
        FormField<String>(
          key: const Key('reg_specialty_form_field'),
          initialValue: effectiveSpecialty,
          validator: (_) =>
              (effectiveSpecialty == null || effectiveSpecialty.isEmpty)
                  ? 'Please select your specialization.'
                  : null,
          builder: (field) {
            final showError = field.hasError &&
                field.errorText != null &&
                (effectiveSpecialty == null || effectiveSpecialty.isEmpty);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: showError ? const EdgeInsets.all(6) : EdgeInsets.zero,
                  decoration: showError
                      ? BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.gsRed, width: 1.5),
                          color: AppTheme.gsRed.withValues(alpha: 0.04),
                        )
                      : null,
                  child: SingleChildScrollView(
                    key: const Key('reg_specialty_scroll'),
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    child: Row(
                      children: [
                        for (int i = 0; i < sortedSpecialtyOptions.length; i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          _buildSelectableChip(
                            key: Key('reg_specialty_chip_${sortedSpecialtyOptions[i]}'),
                            label: gsSpecialtyDisplayLabel(sortedSpecialtyOptions[i]),
                            selected: sortedSpecialtyOptions[i] == effectiveSpecialty,
                            onTap: () {
                              onSpecialtyChanged(sortedSpecialtyOptions[i]);
                              field.didChange(sortedSpecialtyOptions[i]);
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (showError) ...[
                  const SizedBox(height: 8),
                  Text(
                    field.errorText!,
                    key: const Key('reg_specialty_error'),
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.gsRed,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
        const SizedBox(height: 20),

        // 5. Qualification (Mandatory)
        _buildFieldLabel('QUALIFICATION', isRequired: true),
        const SizedBox(height: 8),
        TextFormField(
          key: const Key('reg_qualification_field'),
          controller: qualificationController,
          textCapitalization: TextCapitalization.characters,
          textInputAction: TextInputAction.next,
          scrollPadding: const EdgeInsets.only(bottom: 120),
          style: _fieldTextStyle(),
          validator: (val) => (val == null || val.trim().isEmpty)
              ? 'Please enter qualification'
              : null,
          decoration: _fieldDecoration(hintText: 'e.g. BDS, MDS'),
        ),
        const SizedBox(height: 18),

        // 6. Years of Practice (Optional)
        _buildFieldLabel('YEARS OF PRACTICE (OPTIONAL)'),
        const SizedBox(height: 8),
        TextFormField(
          key: const Key('reg_experience_field'),
          controller: experienceController,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(2),
          ],
          scrollPadding: const EdgeInsets.only(bottom: 120),
          style: _fieldTextStyle(),
          validator: (val) {
            final v = (val ?? '').trim();
            if (v.isEmpty) return null;
            final years = int.tryParse(v);
            if (years == null || years > 70) {
              return 'Enter valid years of practice (0-70)';
            }
            return null;
          },
          decoration: _fieldDecoration(hintText: 'e.g. 6'),
        ),
        const SizedBox(height: 20),

        // 7. Quick Select Registered Clinic (Optional)
        _buildFieldLabel('CLINIC (OPTIONAL)'),
        const SizedBox(height: 10),
        _buildClinicSelector(),
        const SizedBox(height: 18),

        // 8. Clinic Name (Optional)
        _buildFieldLabel('CLINIC NAME (OPTIONAL)'),
        const SizedBox(height: 8),
        TextFormField(
          key: const Key('reg_dentist_clinic_name_field'),
          controller: clinicNameController,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          scrollPadding: const EdgeInsets.only(bottom: 120),
          style: _fieldTextStyle(),
          decoration: _fieldDecoration(hintText: 'e.g. Smile Studio Dental Care'),
        ),
        const SizedBox(height: 16),

        // 9. Clinic Address (Optional)
        _buildFieldLabel('CLINIC ADDRESS (OPTIONAL)'),
        const SizedBox(height: 8),
        TextFormField(
          key: const Key('reg_dentist_clinic_address_field'),
          controller: clinicAddressController,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.next,
          minLines: 2,
          maxLines: 3,
          scrollPadding: const EdgeInsets.only(bottom: 120),
          style: _fieldTextStyle(),
          decoration: _fieldDecoration(hintText: 'Building, street, area, landmark'),
        ),
        const SizedBox(height: 16),

        // 10. State (Optional) & Pincode (Mandatory, Responsive for narrow viewports)
        LayoutBuilder(
          builder: (context, box) {
            final stateField = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildFieldLabel('STATE (OPTIONAL)'),
                const SizedBox(height: 8),
                TextFormField(
                  key: const Key('reg_dentist_state_field'),
                  controller: stateController,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  scrollPadding: const EdgeInsets.only(bottom: 120),
                  style: _fieldTextStyle(),
                  decoration: _fieldDecoration(hintText: 'e.g. Maharashtra'),
                ),
              ],
            );
            final pincodeField = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildFieldLabel('PINCODE *'),
                const SizedBox(height: 8),
                TextFormField(
                  key: const Key('reg_dentist_pincode_field'),
                  controller: pincodeController,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ],
                  scrollPadding: const EdgeInsets.only(bottom: 120),
                  style: _fieldTextStyle(),
                  validator: (val) {
                    final v = (val ?? '').trim();
                    if (v.isEmpty) return 'Please enter 6-digit pincode';
                    if (!ClinicDirectionsHelper.isValidPincode(v)) {
                      return 'Enter 6-digit pincode';
                    }
                    return null;
                  },
                  decoration: _fieldDecoration(hintText: 'e.g. 400050'),
                ),
              ],
            );

            if (box.maxWidth < 330) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  stateField,
                  const SizedBox(height: 16),
                  pincodeField,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: stateField),
                const SizedBox(width: 12),
                Expanded(flex: 2, child: pincodeField),
              ],
            );
          },
        ),
        const SizedBox(height: 18),

        // 11. Clinic Location Map Picker (Optional for Doctor Registration)
        _buildFieldLabel('CLINIC LOCATION ON MAP (OPTIONAL)'),
        const SizedBox(height: 8),
        _buildMapLocationSection(isRequired: false),
        const SizedBox(height: 18),

        if (doctorContactNumbersBuilder != null) ...[
          const SizedBox(height: 18),
          doctorContactNumbersBuilder!(),
        ],

        // 12. Mandatory Medical / Dental Council Registration Certificate
        _buildFieldLabel('MEDICAL / DENTAL COUNCIL REGISTRATION CERTIFICATE *'),
        const SizedBox(height: 8),
        CertificateUploadCard(
          keyPrefix: 'reg_doctor_cert',
          title: _isDentalSpecialty(selectedSpecialty)
              ? 'Dental Council Registration Certificate'
              : 'Medical / Dental Council Registration Certificate',
          subtitle: _isDentalSpecialty(selectedSpecialty)
              ? 'Upload your Dental Council registration certificate for Admin verification.'
              : 'Upload your Medical Council / State Medical Council (or Dental Council) registration certificate.',
          selectedFile: pickedCertificateFile,
          errorText: certificateErrorText,
          enabled: !isRegistering,
          isRequired: true,
          onPickFile: onPickCertificate ?? () {},
          onRemoveFile: onRemoveCertificate,
        ),

        if (!isOtpVerified) ...[
          const SizedBox(height: 20),
          mobileOtpSectionBuilder(),
        ],

        // Review information
        const SizedBox(height: 20),
        _buildDentistReviewNote(),
      ],
    );
  }

  Widget _buildMapLocationSection({bool isRequired = false}) {
    final hasSavedLink = ClinicDirectionsHelper.isGoogleMapsUrl(selectedPlaceId);
    final hasPin = hasSavedLink ||
        ClinicDirectionsHelper.hasValidCoordinates(
          selectedLatitude,
          selectedLongitude,
        );
    final hasError = mapLocationErrorText != null && mapLocationErrorText!.trim().isNotEmpty;

    return Builder(
      builder: (context) => Column(
      key: const Key('reg_dentist_map_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasPin)
          OsmLocationPreviewCard(
            latitude: selectedLatitude,
            longitude: selectedLongitude,
            mapsUrl: hasSavedLink ? selectedPlaceId : '',
            title: (selectedMapLocationName != null && selectedMapLocationName!.trim().isNotEmpty)
                ? selectedMapLocationName!.trim()
                : (clinicNameController.text.trim().isNotEmpty
                    ? clinicNameController.text.trim()
                    : 'Selected Clinic Location'),
            subtitle: clinicAddressController.text.trim(),
            onChangeLocation: isRegistering ? null : onOpenMapPicker,
            onOpenGoogleMaps: () => ClinicDirectionsHelper.launchGoogleMaps(
              context: context,
              latitude: selectedLatitude,
              longitude: selectedLongitude,
              mapsUrl: hasSavedLink ? selectedPlaceId : null,
              placeId: selectedPlaceId,
              clinicName: clinicNameController.text.trim(),
              clinicAddress: clinicAddressController.text.trim(),
              city: cityController.text.trim(),
              district: districtController?.text.trim() ?? '',
              state: stateController?.text.trim() ?? '',
              pincode: pincodeController.text.trim(),
            ),
            onRemoveLocation: isRegistering ? null : onClearMapLocation,
          )
        else
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: hasError ? AppTheme.gsRed : const Color(0xFFE2E8F0),
                width: hasError ? 1.4 : 1.0,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppTheme.gsNavy.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.map_outlined, size: 20, color: AppTheme.gsNavy),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Google Maps / GMB directions link',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF0F172A),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isRequired
                                ? 'Required — paste your Google Business Profile or Google Maps directions link.'
                                : 'Optional — paste your Google Business Profile or Google Maps directions link.',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11.5,
                              color: const Color(0xFF64748B),
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  key: const Key('reg_open_map_picker_button'),
                  onPressed: isRegistering ? null : onOpenMapPicker,
                  icon: const Icon(Icons.add_link_rounded, size: 17),
                  label: const Text(
                    'Add Google Maps Link',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.gsNavy,
                    side: const BorderSide(color: AppTheme.gsNavy, width: 1.2),
                    padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ],
            ),
          ),
        if (hasError) ...[
          const SizedBox(height: 6),
          Text(
            mapLocationErrorText!,
            key: const Key('reg_dentist_map_error'),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTheme.gsRed,
            ),
          ),
        ],
      ],
    ));
  }

  Widget _buildDoctorProfileImageSection() {
    final bool hasImage = pickedImageBytes != null && pickedImageBytes!.isNotEmpty;
    final bool hasError = imageErrorText != null && imageErrorText!.trim().isNotEmpty;
    final String fileLabel = (pickedImageName ?? '').trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const Key('reg_doctor_photo_section'),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: hasError ? AppTheme.gsRed : const Color(0xFFE2E8F0),
              width: hasError ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                key: const Key('reg_doctor_photo_preview'),
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppTheme.gsNavy.withValues(alpha: 0.08),
                  border: Border.all(
                    color: AppTheme.gsNavy.withValues(alpha: 0.25),
                    width: 1.5,
                  ),
                ),
                child: ClipOval(
                  child: hasImage
                      ? Image.memory(
                          pickedImageBytes!,
                          width: 72,
                          height: 72,
                          fit: BoxFit.cover,
                        )
                      : const Icon(
                          Icons.add_a_photo_outlined,
                          size: 28,
                          color: AppTheme.gsNavy,
                        ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hasImage ? 'Profile photo selected' : 'Upload your profile photo',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textDark,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      hasImage && fileLabel.isNotEmpty
                          ? fileLabel
                          : 'Displayed to patients in Find Doctors & your profile.',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        color: const Color(0xFF64748B),
                        height: 1.3,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        ElevatedButton.icon(
                          key: const Key('reg_doctor_pick_gallery_button'),
                          onPressed: isRegistering ? null : onPickImage,
                          icon: const Icon(Icons.photo_library_outlined, size: 15),
                          label: Text(
                            hasImage ? 'Change Photo' : 'Gallery',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.gsNavy,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                        if (!kIsWeb && onPickCameraImage != null)
                          OutlinedButton.icon(
                            key: const Key('reg_doctor_pick_camera_button'),
                            onPressed: isRegistering ? null : onPickCameraImage,
                            icon: const Icon(Icons.camera_alt_outlined, size: 15),
                            label: const Text(
                              'Camera',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.gsNavy,
                              side: const BorderSide(color: AppTheme.gsNavy),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                        if (hasImage && onRemoveImage != null)
                          TextButton.icon(
                            key: const Key('reg_doctor_remove_photo_button'),
                            onPressed: isRegistering ? null : onRemoveImage,
                            icon: const Icon(Icons.delete_outline_rounded, size: 15),
                            label: const Text(
                              'Remove',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: TextButton.styleFrom(
                              foregroundColor: AppTheme.gsRed,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (hasError) ...[
          const SizedBox(height: 6),
          Text(
            imageErrorText!,
            key: const Key('reg_doctor_photo_error'),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTheme.gsRed,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildClinicSelector() {
    final String currentClinic = clinicNameController.text.trim().toLowerCase();
    final bool isIndependent = currentClinic.isEmpty;

    return SingleChildScrollView(
      key: const Key('reg_clinic_scroll'),
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: [
          _buildSelectableChip(
            key: const Key('reg_clinic_chip_independent'),
            label: 'Independent',
            selected: isIndependent,
            onTap: () => onClinicSelected?.call(null),
          ),
          for (final clinic in clinicOptions) ...[
            const SizedBox(width: 8),
            _buildSelectableChip(
              key: Key('reg_clinic_chip_${clinic.id.isNotEmpty ? clinic.id : clinic.name}'),
              label: clinic.name,
              selected: !isIndependent && clinic.name.trim().toLowerCase() == currentClinic,
              onTap: () => onClinicSelected?.call(clinic),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSelectableChip({
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(24),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            constraints: const BoxConstraints(maxWidth: 260),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            decoration: BoxDecoration(
              color: selected ? AppTheme.gsNavy : Colors.white,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: selected ? AppTheme.gsNavy : const Color(0xFFE2E8F0),
                width: 1.2,
              ),
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: selected ? Colors.white : const Color(0xFF1E293B),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDentistReviewNote() {
    return Container(
      key: const Key('reg_dentist_review_note'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.verified_user_rounded, size: 18, color: AppTheme.gsRed),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'New doctor profiles are reviewed by GS HEALTH before they appear to patients.',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                height: 1.45,
                fontWeight: FontWeight.w500,
                color: const Color(0xFF475569),
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool _isDentalSpecialty(String? spec) {
    final lower = (spec ?? '').trim().toLowerCase();
    return lower.contains('dent') ||
        lower.contains('orthodont') ||
        lower.contains('endodont') ||
        lower.contains('periodont') ||
        lower.contains('prosthodont') ||
        lower.contains('oral') ||
        lower.contains('maxillofacial');
  }

  Widget _buildClinicFormSection() {
    return Column(
      key: const ValueKey('clinic_form_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Clinic Name (Mandatory; Independent of Doctor Registration — NO Doctor Name, NO Consultation Type)
        _buildFieldLabel('CLINIC NAME', isRequired: true),
        const SizedBox(height: 8),
        TextFormField(
          key: const Key('reg_clinic_name_field'),
          controller: clinicNameController,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          scrollPadding: const EdgeInsets.only(bottom: 120),
          style: _fieldTextStyle(),
          validator: (val) => (val == null || val.trim().isEmpty)
              ? 'Clinic name is required.'
              : null,
          decoration: _fieldDecoration(
            hintText: 'e.g. Smile Studio Medical Center',
          ),
        ),
        const SizedBox(height: 18),

        // 2. Clinic Address (Required; manual entry always available)
        _buildFieldLabel('CLINIC ADDRESS'),
        const SizedBox(height: 8),
        TextFormField(
          key: const Key('reg_clinic_address_field'),
          controller: clinicAddressController,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.next,
          maxLines: 2,
          scrollPadding: const EdgeInsets.only(bottom: 120),
          style: _fieldTextStyle(),
          validator: (val) => (val == null || val.trim().isEmpty)
              ? 'Please enter clinic address'
              : null,
          decoration: _fieldDecoration(
            hintText: 'Building, street, landmark, area',
          ),
        ),
        const SizedBox(height: 18),

        // 3. City (Mandatory)
        _buildFieldLabel('CITY', isRequired: true),
        const SizedBox(height: 8),
        TextFormField(
          key: const Key('reg_city_field'),
          controller: cityController,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          scrollPadding: const EdgeInsets.only(bottom: 120),
          style: _fieldTextStyle(),
          validator: (val) =>
              (val == null || val.trim().isEmpty) ? 'City is required.' : null,
          decoration: _fieldDecoration(hintText: 'e.g. Mumbai, Bengaluru, Vijayawada'),
        ),
        const SizedBox(height: 18),

        if (districtController != null) ...[
          // 3b. District (Auto-filled from location search or manual entry)
          _buildFieldLabel('DISTRICT'),
          const SizedBox(height: 8),
          TextFormField(
            key: const Key('reg_district_field'),
            controller: districtController,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            scrollPadding: const EdgeInsets.only(bottom: 120),
            style: _fieldTextStyle(),
            decoration: _fieldDecoration(hintText: 'e.g. Visakhapatnam, Bengaluru Urban'),
          ),
          const SizedBox(height: 18),
        ],

        // 4. State (Required)
        _buildFieldLabel('STATE'),
        const SizedBox(height: 8),
        TextFormField(
          key: const Key('reg_state_field'),
          controller: stateController,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          scrollPadding: const EdgeInsets.only(bottom: 120),
          style: _fieldTextStyle(),
          validator: (val) => (val == null || val.trim().isEmpty)
              ? 'Please enter state'
              : null,
          decoration: _fieldDecoration(hintText: 'e.g. Maharashtra'),
        ),
        const SizedBox(height: 18),

        // 5. Pincode (Mandatory 6-digit Indian PIN)
        _buildFieldLabel('PINCODE', isRequired: true),
        const SizedBox(height: 8),
        TextFormField(
          key: const Key('reg_pincode_field'),
          controller: pincodeController,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
          scrollPadding: const EdgeInsets.only(bottom: 120),
          style: _fieldTextStyle(),
          validator: (val) {
            final trimmed = (val ?? '').trim();
            if (trimmed.isEmpty) return 'Pincode is required.';
            if (!RegExp(r'^\d{6}$').hasMatch(trimmed)) {
              return 'Please enter a valid 6-digit pincode.';
            }
            return null;
          },
          decoration: _fieldDecoration(hintText: 'e.g. 400050'),
        ),
        const SizedBox(height: 18),

        // 6. Clinic Departments (Multi-select, Searchable, Alphabetical A–Z)
        if (clinicDepartmentOptions.isNotEmpty && onClinicDepartmentsChanged != null) ...[
          ClinicDepartmentSelector(
            allDepartments: clinicDepartmentOptions,
            selectedDepartmentIds: selectedClinicDepartmentIds,
            selectedDepartmentNames: selectedClinicDepartmentNames,
            onSelectionChanged: onClinicDepartmentsChanged!,
            enabled: !isRegistering,
            keyPrefix: 'reg_clinic',
            helperText: 'Select one or more departments offered by your clinic',
          ),
          const SizedBox(height: 18),
        ],

        // 7. Clinic Location – India-Wide Map & Places Picker (Required)
        _buildFieldLabel('CLINIC LOCATION (INDIA MAP)'),
        const SizedBox(height: 8),
        _buildMapLocationSection(isRequired: true),
        const SizedBox(height: 18),

        // 8. Mandatory DM&HO Registration Certificate
        _buildFieldLabel('DM&HO REGISTRATION CERTIFICATE *'),
        const SizedBox(height: 8),
        CertificateUploadCard(
          keyPrefix: 'reg_clinic_cert',
          title: 'DM&HO Registration Certificate',
          subtitle: 'Upload your clinic/hospital DM&HO registration certificate for Admin approval.',
          selectedFile: pickedCertificateFile,
          errorText: certificateErrorText,
          enabled: !isRegistering,
          isRequired: true,
          onPickFile: onPickCertificate ?? () {},
          onRemoveFile: onRemoveCertificate,
        ),
        const SizedBox(height: 16),
        Container(
          key: const Key('reg_clinic_review_note'),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(Icons.verified_user_rounded, size: 18, color: AppTheme.gsRed),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'New clinics remain hidden from public listings until GS HEALTH Admin verifies and approves the DM&HO certificate.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    height: 1.45,
                    fontWeight: FontWeight.w500,
                    color: const Color(0xFF475569),
                  ),
                ),
              ),
            ],
          ),
        ),

        if (!isOtpVerified) ...[
          const SizedBox(height: 20),
          mobileOtpSectionBuilder(),
        ],
      ],
    );
  }

  Widget _buildPreferredLanguagesWrap() {
    final bool usePatientNativeLabels = selectedRole == UserRole.patient;
    return Wrap(
      key: const Key('reg_languages_wrap'),
      spacing: 8,
      runSpacing: 9,
      children: kGsHealthLanguages.map((lang) {
        final bool isSelected = selectedLanguages.contains(lang);
        final String displayLabel = usePatientNativeLabels
            ? (kPatientRegistrationNativeLanguageLabels[lang] ?? lang)
            : lang;
        final List<String>? fontFallback = usePatientNativeLabels
            ? _kPatientNativeLanguageFontFallbacks[lang]
            : null;
        return Semantics(
          button: true,
          selected: isSelected,
          label: '$lang language option',
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: Key('reg_lang_chip_$lang'),
              borderRadius: BorderRadius.circular(24),
              onTap: () => onLanguageToggled(lang),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 10),
                decoration: BoxDecoration(
                  color: isSelected ? AppTheme.gsRed : Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: isSelected
                        ? AppTheme.gsRed
                        : const Color(0xFFE2E8F0),
                    width: 1.2,
                  ),
                ),
                child: Text(
                  displayLabel,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13.5,
                    height: 1.25,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                    color: isSelected ? Colors.white : const Color(0xFF1E293B),
                  ).copyWith(fontFamilyFallback: fontFallback),
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }


  Widget _buildBottomActions() {
    final bool canContinue = !isRegistering && !_isRestrictedAdminSelected;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 54,
          child: ElevatedButton(
            key: const Key('reg_continue_button'),
            onPressed: canContinue ? onContinuePressed : null,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.gsNavy,
              foregroundColor: Colors.white,
              disabledBackgroundColor: const Color(0xFFE2E8F0),
              disabledForegroundColor: const Color(0xFF94A3B8),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              textStyle: GoogleFonts.plusJakartaSans(
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: isRegistering
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2.2,
                    ),
                  )
                : const Text('Continue'),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 52,
          child: OutlinedButton(
            key: const Key('reg_use_another_number_button'),
            onPressed: isRegistering ? null : onUseAnotherNumber,
            style: OutlinedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: AppTheme.gsNavy,
              side: const BorderSide(color: Color(0xFFE2E8F0), width: 1.3),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              textStyle: GoogleFonts.plusJakartaSans(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.phone_outlined, size: 17, color: AppTheme.gsRed),
                SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Use another number',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFieldLabel(String text, {bool isRequired = false}) {
    final baseStyle = GoogleFonts.plusJakartaSans(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.7,
      color: const Color(0xFF475569),
    );
    if (!isRequired) {
      return Text(text, style: baseStyle);
    }
    return Text.rich(
      TextSpan(
        text: text,
        style: baseStyle,
        children: [
          TextSpan(
            text: ' *',
            style: baseStyle.copyWith(
              color: AppTheme.gsRed,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  TextStyle _fieldTextStyle() {
    return GoogleFonts.plusJakartaSans(
      fontSize: 15.5,
      fontWeight: FontWeight.w500,
      color: const Color(0xFF0F172A),
    );
  }

  InputDecoration _fieldDecoration({
    required String hintText,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      hintText: hintText,
      hintStyle: GoogleFonts.plusJakartaSans(
        fontSize: 15.5,
        fontWeight: FontWeight.w400,
        color: const Color(0xFF94A3B8),
      ),
      filled: true,
      fillColor: const Color(0xFFF8FAFC),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      suffixIcon: suffixIcon,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppTheme.gsNavy, width: 1.8),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppTheme.gsRed, width: 1.3),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppTheme.gsRed, width: 1.8),
      ),
    );
  }
}

class _DoctorLanguagesCheckboxDropdown extends StatefulWidget {
  final Set<String> selectedLanguages;
  final ValueChanged<String> onLanguageToggled;
  final bool hasError;

  const _DoctorLanguagesCheckboxDropdown({
    required this.selectedLanguages,
    required this.onLanguageToggled,
    this.hasError = false,
  });

  @override
  State<_DoctorLanguagesCheckboxDropdown> createState() =>
      _DoctorLanguagesCheckboxDropdownState();
}

class _DoctorLanguagesCheckboxDropdownState
    extends State<_DoctorLanguagesCheckboxDropdown> {
  bool _isOpen = false;

  @override
  Widget build(BuildContext context) {
    final selectedList = kGsHealthLanguages
        .where((lang) => widget.selectedLanguages.contains(lang))
        .toList();
    final hasSelection = selectedList.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: const Key('reg_languages_dropdown_trigger'),
          onTap: () => setState(() => _isOpen = !_isOpen),
          borderRadius: BorderRadius.circular(14),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: widget.hasError
                    ? AppTheme.gsRed
                    : (_isOpen ? AppTheme.gsNavy : const Color(0xFFCBD5E1)),
                width: (widget.hasError || _isOpen) ? 1.5 : 1.1,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.translate_rounded,
                  size: 18,
                  color: widget.hasError ? AppTheme.gsRed : AppTheme.gsNavy,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    hasSelection
                        ? selectedList.join(', ')
                        : 'Select languages you consult in',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13.5,
                      fontWeight:
                          hasSelection ? FontWeight.w600 : FontWeight.w500,
                      color: hasSelection
                          ? const Color(0xFF0F172A)
                          : const Color(0xFF64748B),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  _isOpen
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  color: const Color(0xFF475569),
                  size: 22,
                ),
              ],
            ),
          ),
        ),
        if (_isOpen) ...[
          const SizedBox(height: 8),
          Container(
            key: const Key('reg_languages_dropdown_panel'),
            width: double.infinity,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE2E8F0)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (int i = 0; i < kGsHealthLanguages.length; i++) ...[
                  if (i > 0)
                    const Divider(
                      height: 1,
                      thickness: 1,
                      indent: 14,
                      endIndent: 14,
                      color: Color(0xFFF1F5F9),
                    ),
                  Builder(
                    builder: (_) {
                      final lang = kGsHealthLanguages[i];
                      final isSelected =
                          widget.selectedLanguages.contains(lang);
                      return CheckboxListTile(
                        key: Key('reg_lang_checkbox_$lang'),
                        value: isSelected,
                        dense: true,
                        visualDensity: const VisualDensity(
                          horizontal: -2,
                          vertical: -3,
                        ),
                        controlAffinity: ListTileControlAffinity.leading,
                        activeColor: AppTheme.gsNavy,
                        checkColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 0,
                        ),
                        title: Text(
                          lang,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13.5,
                            fontWeight:
                                isSelected ? FontWeight.w700 : FontWeight.w500,
                            color: const Color(0xFF1E293B),
                          ),
                        ),
                        onChanged: (_) => widget.onLanguageToggled(lang),
                      );
                    },
                  ),
                ],
                const Divider(
                  height: 1,
                  thickness: 1,
                  color: Color(0xFFE2E8F0),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: const Key('reg_languages_dropdown_done'),
                    onPressed: () => setState(() => _isOpen = false),
                    child: Text(
                      'Done',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.gsNavy,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
