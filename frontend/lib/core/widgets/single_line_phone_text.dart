import 'package:flutter/material.dart';

/// Displays a phone number (optionally preceded by an inline label) strictly on
/// a single line without wrapping, hiding digits with an ellipsis, or causing
/// horizontal RenderFlex overflow on small screens or high system font scales.
class SingleLinePhoneText extends StatelessWidget {
  final String phone;
  final TextStyle? style;
  final String? label;
  final TextStyle? labelStyle;
  final AlignmentGeometry alignment;
  final Key? textKey;

  const SingleLinePhoneText(
    this.phone, {
    super.key,
    this.style,
    this.label,
    this.labelStyle,
    this.alignment = Alignment.centerLeft,
    this.textKey,
  });

  /// Returns true when [value] represents an actual phone/contact number
  /// (and not an address, pincode, date, or descriptive placeholder).
  static bool looksLikePhoneNumber(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return false;
    if (!RegExp(r'^[\+\d][\d\s\-().]+$').hasMatch(trimmed)) return false;
    if (RegExp(r'^\d{1,4}-\d{1,2}-\d{1,4}$').hasMatch(trimmed)) return false;
    final digitCount = RegExp(r'\d').allMatches(trimmed).length;
    return digitCount >= 7;
  }

  @override
  Widget build(BuildContext context) {
    final displayPhone = phone.trim();
    final hasLabel = label != null && label!.isNotEmpty;

    final Widget content;
    if (hasLabel && labelStyle != null) {
      content = Text.rich(
        TextSpan(
          children: [
            TextSpan(text: label!, style: labelStyle),
            TextSpan(text: displayPhone, style: style),
          ],
        ),
        key: textKey,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.visible,
      );
    } else {
      content = Text(
        hasLabel ? '$label$displayPhone' : displayPhone,
        key: textKey,
        style: style,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.visible,
      );
    }

    return Align(
      alignment: alignment,
      widthFactor: 1.0,
      heightFactor: 1.0,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: alignment,
        child: content,
      ),
    );
  }
}
