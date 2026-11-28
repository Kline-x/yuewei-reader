import 'dart:convert';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/features/reader/domain/chinese_variant_converter.dart';
import 'package:yuewei_reader/features/reader/domain/chinese_variant_table.dart';
import 'package:yuewei_reader/features/reader/domain/purge_rule_engine.dart';
import 'package:yuewei_reader/features/reader/domain/purge_rule_models.dart';
import 'package:yuewei_reader/features/reader/domain/purge_rule_repository.dart';
import 'package:yuewei_reader/features/sync/backup_snapshot_codec.dart';

PurgeRule _rule(
  String id,
  String name,
  String pattern, {
  String replacement = '',
  bool isRegex = false,
  bool isEnabled = true,
  String? scopeBookId,
  int updatedAt = 100,
  bool isDeleted = false,
}) =>
    PurgeRule(
      id: id,
      name: name,
      pattern: pattern,
      replacement: replacement,
      isRegex: isRegex,
      isEnabled: isEnabled,
      scopeBookId: scopeBookId,
      updatedAt: updatedAt,
      isDeleted: isDeleted,
    );

void main() {
  drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('M8 零偏移 1:1 简繁单字转换测试', () {
    test('ChineseVariantMode 枚举与 fromName 解析正常', () {
      expect(ChineseVariantMode.none.label, '原文');
      expect(ChineseVariantMode.simplified.label, '简');
      expect(ChineseVariantMode.traditional.label, '繁');
      expect(ChineseVariantMode.fromName('simplified'), ChineseVariantMode.simplified);
      expect(ChineseVariantMode.fromName('traditional'), ChineseVariantMode.traditional);
      expect(ChineseVariantMode.fromName('繁'), ChineseVariantMode.traditional);
      expect(ChineseVariantMode.fromName('unknown'), ChineseVariantMode.none);
      expect(ChineseVariantMode.fromName(null), ChineseVariantMode.none);
    });

    test('全表收录 2500+ BMP 单码元对照字且全量转换前后长度严格绝对相等', () {
      expect(kBijectiveSimplifiedChars.length, kBijectiveTraditionalChars.length);
      expect(kBijectiveSimplifiedChars.length, greaterThanOrEqualTo(2500));
      expect(kExtraS2tSimplifiedChars.length, kExtraS2tTraditionalChars.length);
      expect(kExtraT2sTraditionalChars.length, kExtraT2sSimplifiedChars.length);
      expect(ChineseVariantConverter.s2tMappingCount, greaterThanOrEqualTo(2500));
      expect(ChineseVariantConverter.t2sMappingCount, greaterThanOrEqualTo(2800));

      final sSet = <int>{};
      final tSet = <int>{};
      for (var i = 0; i < kBijectiveSimplifiedChars.length; i++) {
        final sCh = kBijectiveSimplifiedChars[i];
        final tCh = kBijectiveTraditionalChars[i];
        expect(sCh.runes.length, 1);
        expect(tCh.runes.length, 1);
        expect(sSet.add(sCh.codeUnitAt(0)), isTrue, reason: '主表简字重复: $sCh');
        expect(tSet.add(tCh.codeUnitAt(0)), isTrue, reason: '主表繁字重复: $tCh');
      }

      final allS = '$kBijectiveSimplifiedChars$kExtraS2tSimplifiedChars';
      expect(
        ChineseVariantConverter.convert(allS, ChineseVariantMode.traditional).length,
        allS.length,
      );
      final allT = '$kBijectiveTraditionalChars$kExtraT2sTraditionalChars';
      expect(
        ChineseVariantConverter.convert(allT, ChineseVariantMode.simplified).length,
        allT.length,
      );
    });

    test('常用词句双向转换、代理对零偏移以及万字性能 < 2ms', () {
      const sampleSimp = '阅微阅读器支持后山沉默着看云海，著名著作与山岳皆可自由切换。😀𠮷';
      final toTrad =
          ChineseVariantConverter.convert(sampleSimp, ChineseVariantMode.traditional);
      expect(toTrad.length, sampleSimp.length);
      expect(toTrad, contains('閱微閱讀器'));
      expect(toTrad, contains('後山沉默著看雲海'));
      expect(toTrad, endsWith('😀𠮷'));

      const sampleTrad = '閱微閱讀器支援頭髮、麵條、這裡、臺北、放鬆、餘額與山嶽及著名著作。';
      final toSimp =
          ChineseVariantConverter.convert(sampleTrad, ChineseVariantMode.simplified);
      expect(toSimp.length, sampleTrad.length);
      expect(toSimp, '阅微阅读器支援头发、面条、这里、台北、放松、余额与山岳及著名著作。');
      expect(ChineseVariantConverter.convert(sampleSimp, ChineseVariantMode.none), sampleSimp);

      // 预热懒加载映射表与 Dart VM JIT 热点后校验万字稳态转换耗时 < 2ms
      final tenThousandChars = '阅微阅读器在后山看着云起风涌，写下万字长文。' * 460;
      expect(tenThousandChars.length, greaterThanOrEqualTo(10000));
      for (var w = 0; w < 10; w++) {
        ChineseVariantConverter.convert(tenThousandChars, ChineseVariantMode.traditional);
      }
      final sw = Stopwatch()..start();
      late String fastOut;
      for (var r = 0; r < 5; r++) {
        fastOut = ChineseVariantConverter.convert(
          tenThousandChars,
          ChineseVariantMode.traditional,
        );
      }
      sw.stop();
      expect(fastOut.length, tenThousandChars.length);
      expect(sw.elapsedMicroseconds / 5, lessThan(2000));
    });

    test('严格保护 [[yw_img:...]] 前缀、文件名与尺寸不变', () {
      final paragraphs = [
        '\u3000\u3000正文第一段阅读体验。',
        '[[yw_img:封面圖_01.png|1200x800|插圖說明]]',
        '[[yw_img:chapter_體_02.webp|640x480]]',
        '正文中间[[yw_img:內嵌圖_體.jpg|320x240|風景照]]结束。',
        '[[yw_img:殘缺標記_體.png|100x100',
      ];
      final outSimp = ChineseVariantConverter.convertParagraphs(
        paragraphs,
        ChineseVariantMode.simplified,
      );
      expect(outSimp[0], '\u3000\u3000正文第一段阅读体验。');
      expect(outSimp[1], '[[yw_img:封面圖_01.png|1200x800|插图说明]]');
      expect(outSimp[2], '[[yw_img:chapter_體_02.webp|640x480]]');
      expect(outSimp[3], '正文中间[[yw_img:內嵌圖_體.jpg|320x240|风景照]]结束。');
      expect(outSimp[4], '[[yw_img:殘缺標記_體.png|100x100');

      final outNoAlt = ChineseVariantConverter.convert(
        '[[yw_img:封面圖_01.png|1200x800|插圖說明]]',
        ChineseVariantMode.simplified,
        convertImageAlt: false,
      );
      expect(outNoAlt, '[[yw_img:封面圖_01.png|1200x800|插圖說明]]');
      for (var i = 0; i < paragraphs.length; i++) {
        expect(outSimp[i].length, paragraphs[i].length);
      }
    });
  });

  group('M8 正文净化规则模型、安全校验与引擎测试', () {
    test('内置 3 条预设模板默认关闭且均通过正则安全预校验', () {
      final presets = PurgeRulePresets.defaults(updatedAt: 100);
      expect(presets, hasLength(3));
      for (final rule in presets) {
        expect(rule.isEnabled, isFalse);
        expect(rule.isRegex, isTrue);
        expect(rule.isGlobal, isTrue);
        final res = PurgeRuleRepository.validatePattern(rule.pattern, isRegex: true);
        expect(res.isValid, isTrue, reason: '${rule.name}: ${res.errorMessage}');
      }
    });

    test('安全拦截空模式、语法错误正则与灾难回溯正则，并验证 Repository CRUD', () async {
      for (final bad in [
        ('', false),
        ('   ', true),
        ('[unclosed', true),
        (r'(a+)+$', true),
        (r'([a-z]+)*', true),
        (r'(a|aa)+', true),
        (r'.*.*end', true),
      ]) {
        expect(PurgeRuleRepository.validatePattern(bad.$1, isRegex: bad.$2).isValid, isFalse);
      }

      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = PurgeRuleRepository(db: db);
      expect(await repo.loadAllRules(), hasLength(3));
      final added = _rule(
        PurgeRuleRepository.generateRuleId(),
        '临时替换',
        '广告词',
        scopeBookId: 'book_x',
        updatedAt: 1000,
      );
      await repo.upsertRule(added);
      expect((await repo.loadActiveRules(bookId: 'book_x')).length, 1);
      expect(await repo.loadActiveRules(bookId: 'book_y'), isEmpty);
      await repo.toggleRuleEnabled(added.id, false, updatedAt: 1100);
      expect(await repo.loadActiveRules(bookId: 'book_x'), isEmpty);
      await repo.softDeleteRule(added.id, updatedAt: 1200);
      expect((await repo.loadAllRules()).any((r) => r.id == added.id), isFalse);
      await expectLater(
        repo.upsertRule(_rule('bad_1', '危险正则', r'(a+)+', isRegex: true, updatedAt: 1000)),
        throwsA(isA<FormatException>()),
      );
    });

    test('PurgeRuleEngine 支持字串/正则、单书作用域、图片段跳过、空段剔除与格式保留', () {
      final rules = [
        for (final p in PurgeRulePresets.defaults(updatedAt: 10))
          p.copyWith(isEnabled: true),
        _rule('r_plain', '去作者废话', '[PS：广告]', updatedAt: 20),
        _rule('r_b1', '仅书1替换', r'^第\d+更：', isRegex: true, scopeBookId: 'book_1', updatedAt: 30),
        _rule('r_off', '未开启', '清晨', replacement: '黄昏', isEnabled: false, updatedAt: 40),
        _rule('r_del', '已删', '码头', replacement: '机场', isDeleted: true, updatedAt: 50),
        _rule('r_bad', '运行时跳过异常正则', r'(a+)+', isRegex: true, updatedAt: 60),
      ];

      const rawParagraphs = [
        '\u3000\u3000第1更：清晨的海雾漫过码头。[PS：广告]',
        '\u3000\u3000求推荐票！求月票！',
        '\u3000\u3000https://ad.example.com/download?ref=1',
        '\u3000\u3000天才一秒记住本站地址：',
        '[[yw_img:ad_pic.png|800x600|求推荐票广告图]]',
        '\u3000\u3000他走进钟楼。本章未完，请点击下一页继续阅读！',
      ];

      expect(PurgeRuleEngine.apply(rawParagraphs, rules, bookId: 'book_1'), [
        '\u3000\u3000清晨的海雾漫过码头。',
        '[[yw_img:ad_pic.png|800x600|求推荐票广告图]]',
        '\u3000\u3000他走进钟楼。',
      ]);

      final forBook2 = PurgeRuleEngine.apply(rawParagraphs, rules, bookId: 'book_2');
      expect(forBook2.first, '\u3000\u3000第1更：清晨的海雾漫过码头。');
      expect(forBook2, hasLength(3));
    });
  });

  group('M8 Sync 快照 v2 reader_purge_rules_v1 条级 LWW 合并测试', () {
    test('双端规则双向条级合并、墓碑传播且不被全局偏好时间戳误覆盖', () async {
      final dbA = AppDatabase(NativeDatabase.memory());
      final dbB = AppDatabase(NativeDatabase.memory());
      addTearDown(() async {
        await dbA.close();
        await dbB.close();
      });

      final repoA = PurgeRuleRepository(db: dbA);
      final repoB = PurgeRuleRepository(db: dbB);

      await repoA.saveAllRules([
        _rule('rule_shared', '共享规则-A最新', '旧广告A', isEnabled: true, updatedAt: 500),
        _rule('rule_only_a', '仅A新增', '求订阅', isEnabled: true, updatedAt: 400),
        _rule('rule_tomb', '将被A删除', '废话', isEnabled: false, updatedAt: 600, isDeleted: true),
      ]);
      await dbA.setPreference('reader_font_size', '18.0');

      final snapshotA = await BackupSnapshotCodec(db: dbA).exportSnapshotJson();
      expect((jsonDecode(snapshotA) as Map)['version'], 2);

      await repoB.saveAllRules([
        _rule('rule_shared', '共享规则-B较旧', '旧广告B', isEnabled: false, updatedAt: 200),
        _rule('rule_only_b', '仅B保留', '仅B水印', isEnabled: true, updatedAt: 300),
        _rule('rule_tomb', '将被A删除', '废话', isEnabled: true, updatedAt: 200),
      ]);
      await dbB.setPreference('reader_font_size', '25.0');
      await dbB.setPreference(
        AppDatabase.syncPrefsUpdatedAtKey,
        DateTime.now().add(const Duration(hours: 1)).toUtc().toIso8601String(),
        touchSyncTimestamp: false,
      );

      final codecB = BackupSnapshotCodec(db: dbB);
      await codecB.mergeSnapshotJson(snapshotA);

      expect(await dbB.getPreference('reader_font_size'), '25.0');
      final activeB = await repoB.loadAllRules();
      final byId = {for (final r in activeB) r.id: r};
      expect(byId.keys, containsAll(['rule_shared', 'rule_only_a', 'rule_only_b']));
      expect(byId.containsKey('rule_tomb'), isFalse);
      expect(byId['rule_shared']!.name, '共享规则-A最新');
      expect(byId['rule_shared']!.isEnabled, isTrue);

      final withTomb = await repoB.loadAllRules(includeDeleted: true);
      expect(withTomb.firstWhere((r) => r.id == 'rule_tomb').isDeleted, isTrue);

      final beforeRepeat = await dbB.getPreference(kPrefPurgeRules);
      await codecB.mergeSnapshotJson(snapshotA);
      expect(await dbB.getPreference(kPrefPurgeRules), beforeRepeat);
    });
  });
}
