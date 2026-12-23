class SponsoredAdModel {
  final String id;
  final String title;
  final String subtitle;
  final String description;
  final String badgeLabel;
  final String ctaLabel;
  final String imageUrl;
  final String targetUrl;
  final String targetAudience; // 'patient' | 'doctor' | 'clinic' | 'all'
  final int displayOrder;
  final bool isActive;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const SponsoredAdModel({
    required this.id,
    required this.title,
    this.subtitle = '',
    this.description = '',
    this.badgeLabel = 'SPONSORED',
    this.ctaLabel = 'Open',
    this.imageUrl = '',
    this.targetUrl = '',
    this.targetAudience = 'patient',
    this.displayOrder = 0,
    this.isActive = true,
    this.createdAt,
    this.updatedAt,
  });

  bool get hasImage => imageUrl.trim().isNotEmpty;
  bool get hasTargetUrl => targetUrl.trim().isNotEmpty;
  bool get isInternalRoute =>
      targetUrl.trim().startsWith('/') && !targetUrl.trim().startsWith('//');

  static bool isSafeTargetUrl(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return true;
    if (trimmed.startsWith('/') && !trimmed.startsWith('//')) {
      return !trimmed.contains(RegExp(r'\s'));
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasAuthority) return false;
    final scheme = uri.scheme.toLowerCase();
    return scheme == 'https' || scheme == 'http';
  }

  factory SponsoredAdModel.fromJson(Map<String, dynamic> json) {
    return SponsoredAdModel(
      id: (json['id'] ?? '').toString().trim(),
      title: (json['title'] ?? '').toString().trim(),
      subtitle: (json['subtitle'] ?? '').toString().trim(),
      description: (json['description'] ?? '').toString().trim(),
      badgeLabel: ((json['badgeLabel'] ?? json['badge_label'] ?? 'SPONSORED')
                  .toString()
                  .trim()
                  .isNotEmpty)
          ? (json['badgeLabel'] ?? json['badge_label'] ?? 'SPONSORED')
              .toString()
              .trim()
          : 'SPONSORED',
      ctaLabel: ((json['ctaLabel'] ?? json['cta_label'] ?? 'Open')
                  .toString()
                  .trim()
                  .isNotEmpty)
          ? (json['ctaLabel'] ?? json['cta_label'] ?? 'Open').toString().trim()
          : 'Open',
      imageUrl: (json['imageUrl'] ?? json['image_url'] ?? '').toString().trim(),
      targetUrl:
          (json['targetUrl'] ?? json['target_url'] ?? '').toString().trim(),
      targetAudience:
          (json['targetAudience'] ?? json['target_audience'] ?? 'patient')
              .toString()
              .trim()
              .toLowerCase(),
      displayOrder: int.tryParse(
              (json['displayOrder'] ?? json['display_order'] ?? '0')
                  .toString()) ??
          0,
      isActive: json['isActive'] != false && json['is_active'] != false,
      createdAt: DateTime.tryParse(
          (json['createdAt'] ?? json['created_at'] ?? '').toString()),
      updatedAt: DateTime.tryParse(
          (json['updatedAt'] ?? json['updated_at'] ?? '').toString()),
    );
  }

  Map<String, dynamic> toJson() => {
        if (id.isNotEmpty) 'id': id,
        'title': title.trim(),
        'subtitle': subtitle.trim(),
        'description': description.trim(),
        'badgeLabel': badgeLabel.trim().isNotEmpty
            ? badgeLabel.trim()
            : 'SPONSORED',
        'ctaLabel': ctaLabel.trim().isNotEmpty ? ctaLabel.trim() : 'Open',
        'imageUrl': imageUrl.trim(),
        'targetUrl': targetUrl.trim(),
        'targetAudience': targetAudience.trim().toLowerCase(),
        'displayOrder': displayOrder,
        'isActive': isActive,
      };

  SponsoredAdModel copyWith({
    String? id,
    String? title,
    String? subtitle,
    String? description,
    String? badgeLabel,
    String? ctaLabel,
    String? imageUrl,
    String? targetUrl,
    String? targetAudience,
    int? displayOrder,
    bool? isActive,
  }) {
    return SponsoredAdModel(
      id: id ?? this.id,
      title: title ?? this.title,
      subtitle: subtitle ?? this.subtitle,
      description: description ?? this.description,
      badgeLabel: badgeLabel ?? this.badgeLabel,
      ctaLabel: ctaLabel ?? this.ctaLabel,
      imageUrl: imageUrl ?? this.imageUrl,
      targetUrl: targetUrl ?? this.targetUrl,
      targetAudience: targetAudience ?? this.targetAudience,
      displayOrder: displayOrder ?? this.displayOrder,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }
}
