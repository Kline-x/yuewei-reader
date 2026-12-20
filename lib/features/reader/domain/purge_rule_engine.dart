import '../engine/chapter_media_protocol.dart' as media;
import 'purge_rule_models.dart';
import 'purge_rule_repository.dart';

class _CompiledPurgeRule {
  const _CompiledPurgeRule({
    required this.rule,
    required this.regex,
    required this.targetsFullWidthIndent,
  });

  final PurgeRule rule;
  final RegExp? regex;
  final bool targetsFullWidthIndent;
}

/// 阅读器正文实时净化规则引擎（非破坏性过滤，绝不篡改本地缓存原文或图片协议令牌）
class PurgeRuleEngine {
  const PurgeRuleEngine._();

  static final RegExp _leadingFullWidthIndentRe = RegExp(r'^(\u3000+)');

  /// 判断段落是否为图片协议占位段落（与排版引擎保持同一校验真值源）
  static bool isImageTokenParagraph(String paragraph) =>
      media.isImageTokenParagraph(paragraph);

  /// 对章节段落列表顺序执行适用规则替换；跳过图片段并安全移除替换后的空段
  static List<String> apply(
    List<String> paragraphs,
    List<PurgeRule> rules, {
    String? bookId,
  }) {
    if (paragraphs.isEmpty || rules.isEmpty) return paragraphs;
    final compiled = _compileApplicableRules(rules, bookId: bookId);
    if (compiled.isEmpty) return paragraphs;

    final result = <String>[];
    for (final rawParagraph in paragraphs) {
      if (isImageTokenParagraph(rawParagraph)) {
        result.add(rawParagraph);
        continue;
      }
      final cleaned = _applyToParagraph(rawParagraph, compiled);
      if (cleaned != null) {
        result.add(cleaned);
      }
    }
    return result;
  }

  static List<_CompiledPurgeRule> _compileApplicableRules(
    List<PurgeRule> rules, {
    String? bookId,
  }) {
    final out = <_CompiledPurgeRule>[];
    for (final rule in rules) {
      if (!rule.isEnabled || rule.isDeleted || rule.pattern.isEmpty) continue;
      if (!rule.matchesBook(bookId)) continue;

      final targetsIndent = rule.pattern.contains(r'\u3000') ||
          rule.pattern.contains('\u3000');

      if (!rule.isRegex) {
        out.add(_CompiledPurgeRule(
          rule: rule,
          regex: null,
          targetsFullWidthIndent: targetsIndent,
        ));
        continue;
      }

      final regex = PurgeRuleRepository.compileSafeRegex(rule.pattern);
      if (regex != null) {
        out.add(_CompiledPurgeRule(
          rule: rule,
          regex: regex,
          targetsFullWidthIndent: targetsIndent,
        ));
      }
    }
    return out;
  }

  static String? _applyToParagraph(
    String paragraph,
    List<_CompiledPurgeRule> compiledRules,
  ) {
    var indent = '';
    var body = paragraph;
    final indentMatch = _leadingFullWidthIndentRe.firstMatch(paragraph);
    if (indentMatch != null) {
      indent = indentMatch.group(1)!;
      body = paragraph.substring(indent.length);
    }

    for (final item in compiledRules) {
      if (item.targetsFullWidthIndent) {
        final combined = _replaceSafely(
          '$indent$body',
          item.rule,
          item.regex,
        );
        final nextIndentMatch = _leadingFullWidthIndentRe.firstMatch(combined);
        if (nextIndentMatch != null) {
          indent = nextIndentMatch.group(1)!;
          body = combined.substring(indent.length);
        } else {
          indent = '';
          body = combined;
        }
      } else {
        body = _replaceSafely(body, item.rule, item.regex);
      }
    }

    // 仅剩纯空白或仅剩全角缩进（\u3000\u3000）的空段安全移除
    if (body.replaceAll('\u3000', '').trim().isEmpty) {
      return null;
    }

    if (indent.isNotEmpty && !_leadingFullWidthIndentRe.hasMatch(body)) {
      return '$indent$body';
    }
    return '$indent$body';
  }

  static String _replaceSafely(
    String input,
    PurgeRule rule,
    RegExp? regex,
  ) {
    try {
      if (regex == null) {
        return input.replaceAll(rule.pattern, rule.replacement);
      }
      return input.replaceAll(regex, rule.replacement);
    } catch (_) {
      return input;
    }
  }
}
