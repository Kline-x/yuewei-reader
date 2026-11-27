import 'package:flutter/material.dart';

/// 阅读器正文划线批注 4 款护眼色板枚举（键名严格对齐 Annotations.colorKey）
enum AnnotationColor {
  amber('amber', '琥珀金'),
  jade('jade', '青翠绿'),
  crimson('crimson', '绯红'),
  indigo('indigo', '靛青');

  const AnnotationColor(this.key, this.label);

  final String key;
  final String label;

  /// 根据持久化键值安全解析色板（未知键名平滑兜底至琥珀金）
  static AnnotationColor fromKey(String? raw) {
    final normalized = raw?.trim().toLowerCase() ?? '';
    return AnnotationColor.values.firstWhere(
      (e) => e.key == normalized,
      orElse: () => AnnotationColor.amber,
    );
  }

  /// 获取用于下划线、波浪线、色条与圆点指示器的主色调（兼顾亮/暗纸面对比度）
  Color solidColor({required bool isDark}) {
    switch (this) {
      case AnnotationColor.amber:
        return isDark ? const Color(0xFFF2B84B) : const Color(0xFFD98A16);
      case AnnotationColor.jade:
        return isDark ? const Color(0xFF45C496) : const Color(0xFF238664);
      case AnnotationColor.crimson:
        return isDark ? const Color(0xFFF07167) : const Color(0xFFC94440);
      case AnnotationColor.indigo:
        return isDark ? const Color(0xFF7CA4F2) : const Color(0xFF3E6BC4);
    }
  }

  /// 获取用于高光背景填充的柔和半透明底色（绝不遮蔽正文字符锐度）
  Color highlightFillColor({required bool isDark}) {
    return solidColor(isDark: isDark).withValues(alpha: isDark ? 0.28 : 0.23);
  }
}

/// 阅读器正文划线批注 3 种样式枚举（键名严格对齐 Annotations.styleKey）
enum AnnotationStyle {
  highlight('highlight', '高光'),
  underline('underline', '直线'),
  wavy('wavy', '波浪');

  const AnnotationStyle(this.key, this.label);

  final String key;
  final String label;

  /// 根据持久化键值安全解析样式（未知键名平滑兜底至高光）
  static AnnotationStyle fromKey(String? raw) {
    final normalized = raw?.trim().toLowerCase() ?? '';
    return AnnotationStyle.values.firstWhere(
      (e) => e.key == normalized,
      orElse: () => AnnotationStyle.highlight,
    );
  }
}

/// 生成组合展示标签（如「琥珀金 · 高光」）
String formatAnnotationStyleBadge(String? colorKey, String? styleKey) {
  final color = AnnotationColor.fromKey(colorKey);
  final style = AnnotationStyle.fromKey(styleKey);
  return '${color.label} · ${style.label}';
}
