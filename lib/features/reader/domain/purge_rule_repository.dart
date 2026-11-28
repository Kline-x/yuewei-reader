import 'package:flutter/foundation.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/db_migrations.dart';
import 'purge_rule_models.dart';

/// 阅读器正文净化规则持久化偏好键（以 reader_ 开头，已天然纳入云同步）
const String kPrefPurgeRules = 'reader_purge_rules_v1';

/// 正则/匹配模式预校验结果
@immutable
class PurgePatternValidationResult {
  const PurgePatternValidationResult.valid()
      : isValid = true,
        errorMessage = null;

  const PurgePatternValidationResult.invalid(this.errorMessage)
      : isValid = false;

  final bool isValid;
  final String? errorMessage;
}

class _GroupFrame {
  bool hasUnboundedRepeat = false;
  bool hasAlternation = false;
}

/// 正文净化规则持久化仓库与安全 RegExp 预校验器
class PurgeRuleRepository {
  const PurgeRuleRepository({required this.db});

  final AppDatabase db;

  static const int maxPatternLength = 500;
  static const int _probeMaxElapsedMs = 15;

  static final List<RegExp> _overlappingQuantifierRes = [
    RegExp(r'(?:\.\*|\.\+){2,}'),
    RegExp(r'(?:\\s\*|\\s\+){2,}'),
    RegExp(r'(?:\\w\*|\\w\+){2,}'),
    RegExp(r'(?:\\d\*|\\d\+){2,}'),
    RegExp(r'\\[1-9][+*]'),
  ];

  static final List<String> _redosProbes = [
    '${'a' * 28}!',
    '${'0123456789' * 3}@',
    '${'正文测试内容' * 4}！',
    '${' ' * 24}end',
  ];

  /// 生成新规则 UUID v4
  static String generateRuleId() => generateDbUuidV4();

  /// 预校验净化模式（拦截空模式、超长模式、非法正则语法以及灾难回溯高危模式）
  static PurgePatternValidationResult validatePattern(
    String pattern, {
    required bool isRegex,
  }) {
    if (pattern.isEmpty || (isRegex && pattern.trim().isEmpty)) {
      return const PurgePatternValidationResult.invalid('匹配内容不能为空');
    }
    if (pattern.length > maxPatternLength) {
      return const PurgePatternValidationResult.invalid(
        '匹配内容过长，请控制在 $maxPatternLength 个字符以内',
      );
    }
    if (!isRegex) {
      return const PurgePatternValidationResult.valid();
    }

    if (_hasCatastrophicBacktrackingRisk(pattern)) {
      return const PurgePatternValidationResult.invalid(
        '正则表达式存在嵌套量词或灾难回溯风险，请简化表达式',
      );
    }

    final RegExp compiled;
    try {
      compiled = RegExp(pattern);
    } on FormatException catch (e) {
      return PurgePatternValidationResult.invalid('正则表达式语法有误：${e.message}');
    } catch (_) {
      return const PurgePatternValidationResult.invalid('无法编译该正则表达式');
    }

    final sw = Stopwatch()..start();
    for (final probe in _redosProbes) {
      compiled.hasMatch(probe);
      if (sw.elapsedMilliseconds > _probeMaxElapsedMs) {
        return const PurgePatternValidationResult.invalid(
          '正则表达式匹配耗时过长，可能存在回溯性能风险',
        );
      }
    }
    return const PurgePatternValidationResult.valid();
  }

  /// 安全编译正则表达式；若存在语法错误或回溯风险返回 null
  static RegExp? compileSafeRegex(String pattern) {
    final check = validatePattern(pattern, isRegex: true);
    if (!check.isValid) return null;
    try {
      return RegExp(pattern);
    } catch (_) {
      return null;
    }
  }

  static bool _hasCatastrophicBacktrackingRisk(String pattern) {
    for (final dangerous in _overlappingQuantifierRes) {
      if (dangerous.hasMatch(pattern)) return true;
    }

    final stack = <_GroupFrame>[];
    var inCharClass = false;
    var i = 0;

    while (i < pattern.length) {
      final ch = pattern[i];
      if (ch == r'\') {
        i += 2;
        continue;
      }
      if (inCharClass) {
        if (ch == ']') inCharClass = false;
        i++;
        continue;
      }
      if (ch == '[') {
        inCharClass = true;
        i++;
        continue;
      }
      if (ch == '(') {
        stack.add(_GroupFrame());
        i++;
        continue;
      }
      if (ch == '|') {
        if (stack.isNotEmpty) {
          stack.last.hasAlternation = true;
        }
        i++;
        continue;
      }
      if (ch == ')') {
        final closed = stack.isNotEmpty ? stack.removeLast() : null;
        final nextRepeat = _readUnboundedQuantifierAt(pattern, i + 1);
        if (closed != null && nextRepeat > 0) {
          if (closed.hasUnboundedRepeat || closed.hasAlternation) {
            return true;
          }
          if (stack.isNotEmpty) {
            stack.last.hasUnboundedRepeat = true;
          }
          i += 1 + nextRepeat;
          continue;
        }
        if (closed != null &&
            stack.isNotEmpty &&
            closed.hasUnboundedRepeat) {
          stack.last.hasUnboundedRepeat = true;
        }
        i++;
        continue;
      }

      final qLen = _readUnboundedQuantifierAt(pattern, i);
      if (qLen > 0) {
        if (stack.isNotEmpty) {
          stack.last.hasUnboundedRepeat = true;
        }
        i += qLen;
        continue;
      }
      i++;
    }
    return false;
  }

  /// 读取位于 index 处的无界重复量词长度（如 `*`, `+`, `{m,}`），非无界量词返回 0
  static int _readUnboundedQuantifierAt(String pattern, int index) {
    if (index >= pattern.length) return 0;
    final ch = pattern[index];
    if (ch == '*' || ch == '+') {
      final hasLazyOrPossessive =
          index + 1 < pattern.length && pattern[index + 1] == '?';
      return hasLazyOrPossessive ? 2 : 1;
    }
    if (ch == '{') {
      final close = pattern.indexOf('}', index + 1);
      if (close > index + 1) {
        final body = pattern.substring(index + 1, close);
        if (RegExp(r'^\d+,$').hasMatch(body)) {
          return close - index + 1;
        }
      }
    }
    return 0;
  }

  /// 加载全部规则（包含墓碑时内部按需要过滤；初次无配置时返回内置预设）
  Future<List<PurgeRule>> loadAllRules({
    bool includeDeleted = false,
    bool seedPresetsIfMissing = true,
  }) async {
    final raw = await db.getPreference(kPrefPurgeRules);
    final parsed = tryDecodePurgeRulesJson(raw);
    final rules = parsed ??
        (raw == null && seedPresetsIfMissing
            ? PurgeRulePresets.defaults()
            : const <PurgeRule>[]);
    if (includeDeleted) return rules;
    return [for (final r in rules) if (!r.isDeleted) r];
  }

  /// 加载指定书籍当前生效的净化规则
  Future<List<PurgeRule>> loadActiveRules({String? bookId}) async {
    final all = await loadAllRules();
    return [
      for (final r in all)
        if (r.isEnabled && !r.isDeleted && r.matchesBook(bookId)) r,
    ];
  }

  /// 保存完整规则列表（含软删墓碑）
  Future<void> saveAllRules(List<PurgeRule> rules) async {
    await db.setPreference(kPrefPurgeRules, encodePurgeRulesJson(rules));
  }

  /// 新增或更新单条规则（写入前严格校验证则安全性）
  Future<List<PurgeRule>> upsertRule(PurgeRule rule) async {
    if (!rule.isDeleted) {
      final validation = validatePattern(rule.pattern, isRegex: rule.isRegex);
      if (!validation.isValid) {
        throw FormatException(validation.errorMessage ?? '净化规则无效');
      }
    }
    final existing = await loadAllRules(includeDeleted: true);
    final next = <PurgeRule>[];
    var replaced = false;
    for (final item in existing) {
      if (item.id == rule.id) {
        next.add(rule);
        replaced = true;
      } else {
        next.add(item);
      }
    }
    if (!replaced) {
      next.add(rule);
    }
    await saveAllRules(next);
    return [for (final r in next) if (!r.isDeleted) r];
  }

  /// 快速切换单条规则启停状态
  Future<List<PurgeRule>> toggleRuleEnabled(
    String id,
    bool enabled, {
    int? updatedAt,
  }) async {
    final all = await loadAllRules(includeDeleted: true);
    final nowMs = updatedAt ?? DateTime.now().millisecondsSinceEpoch;
    final next = <PurgeRule>[];
    for (final item in all) {
      if (item.id == id) {
        if (enabled) {
          final check = validatePattern(item.pattern, isRegex: item.isRegex);
          if (!check.isValid) {
            throw FormatException(check.errorMessage ?? '净化规则无效');
          }
        }
        next.add(item.copyWith(isEnabled: enabled, updatedAt: nowMs));
      } else {
        next.add(item);
      }
    }
    await saveAllRules(next);
    return [for (final r in next) if (!r.isDeleted) r];
  }

  /// 软删除规则（标记墓碑并刷新 updatedAt 以传播至其它设备）
  Future<List<PurgeRule>> softDeleteRule(
    String id, {
    int? updatedAt,
  }) async {
    final all = await loadAllRules(includeDeleted: true);
    final nowMs = updatedAt ?? DateTime.now().millisecondsSinceEpoch;
    final next = <PurgeRule>[
      for (final item in all)
        if (item.id == id)
          item.copyWith(isDeleted: true, isEnabled: false, updatedAt: nowMs)
        else
          item,
    ];
    await saveAllRules(next);
    return [for (final r in next) if (!r.isDeleted) r];
  }
}
