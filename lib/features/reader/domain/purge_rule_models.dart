import 'dart:convert';
import 'package:flutter/foundation.dart';

/// 阅读器正文净化规则持久化模型（支持全局 / 单书作用域与 LWW 软删除墓碑）
@immutable
class PurgeRule {
  const PurgeRule({
    required this.id,
    required this.name,
    required this.pattern,
    this.replacement = '',
    this.isRegex = false,
    this.isEnabled = true,
    this.scopeBookId,
    required this.updatedAt,
    this.isDeleted = false,
  });

  static const Object _unset = Object();

  final String id;
  final String name;
  final String pattern;
  final String replacement;
  final bool isRegex;
  final bool isEnabled;
  final String? scopeBookId;
  final int updatedAt;
  final bool isDeleted;

  /// 是否为作用于全部书籍的全局规则
  bool get isGlobal => scopeBookId == null || scopeBookId!.trim().isEmpty;

  /// 判断当前规则是否适用于指定书籍
  bool matchesBook(String? bookId) {
    final scope = scopeBookId?.trim();
    if (scope == null || scope.isEmpty) return true;
    return bookId != null && bookId == scope;
  }

  PurgeRule copyWith({
    String? id,
    String? name,
    String? pattern,
    String? replacement,
    bool? isRegex,
    bool? isEnabled,
    Object? scopeBookId = _unset,
    int? updatedAt,
    bool? isDeleted,
  }) {
    final resolvedScope = identical(scopeBookId, _unset)
        ? this.scopeBookId
        : (scopeBookId as String?)?.trim();
    return PurgeRule(
      id: id ?? this.id,
      name: name ?? this.name,
      pattern: pattern ?? this.pattern,
      replacement: replacement ?? this.replacement,
      isRegex: isRegex ?? this.isRegex,
      isEnabled: isEnabled ?? this.isEnabled,
      scopeBookId:
          resolvedScope == null || resolvedScope.isEmpty ? null : resolvedScope,
      updatedAt: updatedAt ?? this.updatedAt,
      isDeleted: isDeleted ?? this.isDeleted,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'pattern': pattern,
        'replacement': replacement,
        'isRegex': isRegex,
        'isEnabled': isEnabled,
        'scopeBookId': isGlobal ? null : scopeBookId!.trim(),
        'updatedAt': updatedAt,
        'isDeleted': isDeleted,
      };

  static PurgeRule? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final id = (map['id'] as String?)?.trim() ?? '';
    if (id.isEmpty) return null;
    final name = (map['name'] as String?)?.trim() ?? '';
    final pattern = (map['pattern'] as String?) ?? '';
    final isDeleted = (map['isDeleted'] as bool?) ?? false;
    if (!isDeleted && pattern.isEmpty) return null;

    final rawScope = (map['scopeBookId'] as String?)?.trim();
    final updatedAt = (map['updatedAt'] as num?)?.toInt() ?? 0;

    return PurgeRule(
      id: id,
      name: name.isEmpty ? '未命名规则' : name,
      pattern: pattern,
      replacement: (map['replacement'] as String?) ?? '',
      isRegex: (map['isRegex'] as bool?) ?? false,
      isEnabled: (map['isEnabled'] as bool?) ?? false,
      scopeBookId: rawScope == null || rawScope.isEmpty ? null : rawScope,
      updatedAt: updatedAt,
      isDeleted: isDeleted,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is PurgeRule &&
        other.id == id &&
        other.name == name &&
        other.pattern == pattern &&
        other.replacement == replacement &&
        other.isRegex == isRegex &&
        other.isEnabled == isEnabled &&
        other.scopeBookId == scopeBookId &&
        other.updatedAt == updatedAt &&
        other.isDeleted == isDeleted;
  }

  @override
  int get hashCode => Object.hash(
        id,
        name,
        pattern,
        replacement,
        isRegex,
        isEnabled,
        scopeBookId,
        updatedAt,
        isDeleted,
      );
}

/// 内置实用正文净化模板（默认关闭，用户可按需一键启用）
class PurgeRulePresets {
  const PurgeRulePresets._();

  static const String presetVoteTailId = 'b8a10001-0000-4000-8000-000000000001';
  static const String presetAdUrlId = 'b8a10001-0000-4000-8000-000000000002';
  static const String presetWatermarkId = 'b8a10001-0000-4000-8000-000000000003';

  static List<PurgeRule> defaults({int updatedAt = 0}) => [
        PurgeRule(
          id: presetVoteTailId,
          name: '去除章节求票/催更尾缀',
          pattern:
              r'(?:求(?:推荐票|月票|收藏|订阅|打赏)|投推荐票|点此报错|加入书签|本章未完[，,。]?(?:请点击下一页继续阅读)?)[！!。~…]*',
          replacement: '',
          isRegex: true,
          isEnabled: false,
          updatedAt: updatedAt,
        ),
        PurgeRule(
          id: presetAdUrlId,
          name: '去除 http(s) 广告网址行',
          pattern:
              r'^[^\n]{0,30}(?:[Hh][Tt][Tt][Pp][Ss]?://|[Ww]{3}\.)[A-Za-z0-9\-._~/?#=&%+]+[^\n]{0,20}$',
          replacement: '',
          isRegex: true,
          isEnabled: false,
          updatedAt: updatedAt,
        ),
        PurgeRule(
          id: presetWatermarkId,
          name: '去除阅读站点水印提示',
          pattern:
              r'(?:天才一秒记住本站地址[：:]?|请记住本书首发域名[：:]?|笔趣阁手机版阅读网址[：:]?|最新章节全文免费阅读[！!。]?|看最新完整章节请上[^\n]{1,20})',
          replacement: '',
          isRegex: true,
          isEnabled: false,
          updatedAt: updatedAt,
        ),
      ];
}

/// 按规则 ID 与 updatedAt 执行条级无损 LWW 合并（含软删墓碑传播，保持幂等）
List<PurgeRule> mergePurgeRulesLww(
  List<PurgeRule> local,
  List<PurgeRule> remote,
) {
  final mergedById = <String, PurgeRule>{};
  for (final rule in local) {
    final prev = mergedById[rule.id];
    if (prev == null || rule.updatedAt > prev.updatedAt) {
      mergedById[rule.id] = rule;
    }
  }
  for (final rule in remote) {
    final prev = mergedById[rule.id];
    if (prev == null || rule.updatedAt > prev.updatedAt) {
      mergedById[rule.id] = rule;
    }
  }
  return mergedById.values.toList(growable: false);
}

/// 将净化规则列表序列化为持久化 JSON 字符串
String encodePurgeRulesJson(List<PurgeRule> rules) {
  return jsonEncode([for (final r in rules) r.toJson()]);
}

/// 尝试反序列化 JSON 字符串为净化规则列表；若格式非合法 JSON 数组则返回 null
List<PurgeRule>? tryDecodePurgeRulesJson(String? raw) {
  final trimmed = raw?.trim() ?? '';
  if (trimmed.isEmpty) return null;
  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is! List) return null;
    final out = <PurgeRule>[];
    final seen = <String>{};
    for (final item in decoded) {
      final parsed = PurgeRule.fromJson(item);
      if (parsed != null && seen.add(parsed.id)) {
        out.add(parsed);
      }
    }
    return out;
  } catch (_) {
    return null;
  }
}

/// 安全反序列化净化规则列表（无效内容平滑返回空列表）
List<PurgeRule> decodePurgeRulesJson(String? raw) {
  return tryDecodePurgeRulesJson(raw) ?? const [];
}
