import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../constants/app_text_styles.dart';
import 'app_row.dart';

/// The account picture, or the first letter of the name without one (also when
/// the picture cannot be loaded).
class UserAvatar extends StatelessWidget {
  final String name;
  final String? photoUrl;
  final double size;
  const UserAvatar({super.key, required this.name, this.photoUrl, this.size = 32});

  @override
  Widget build(BuildContext context) {
    final url = photoUrl ?? '';
    return ExcludeSemantics(
      child: CircleAvatar(
        radius: size / 2,
        backgroundColor: AppColors.activeNavBg,
        foregroundImage: url.isEmpty ? null : NetworkImage(url),
        onForegroundImageError: url.isEmpty ? null : (_, __) {},
        child: Text(initialOf(name), textScaler: TextScaler.noScaling, style: AppTextStyles.buttonText),
      ),
    );
  }
}
