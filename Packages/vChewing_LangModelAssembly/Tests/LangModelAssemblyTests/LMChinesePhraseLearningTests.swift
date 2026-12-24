// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Homa
import Testing

@testable import LangModelAssembly
@testable import LearningDBKit

/// 中文長期選字學習與 LMInstantiator 的整合測試：分數提升、範圍優先、過濾清單、
/// 隱藏層併入、開關與快取失效、匯入與暫停。
@Suite(.serialized, .exclusiveLMGlobalState)
struct LMChinesePhraseLearningTests {
  private static let anJian = ["ㄢˋ", "ㄐㄧㄢˋ"]

  /// 建立啟用長期學習的 LMI，並以暫時資料補上 案件／按鍵／暗箭。
  private func makeInstance(appScope: String) -> LMAssembly.LMInstantiator {
    let instance = LMAssembly.LMInstantiator().setOptions {
      $0.isChinesePhraseLearningEnabled = true
      $0.currentAppScope = appScope
    }
    for (value, score) in [("案件", -4.624), ("按鍵", -5.174), ("暗箭", -5.611)] {
      instance.insertTemporaryData(
        unigram: .init(keyArray: Self.anJian, value: value, score: score),
        isFiltering: false
      )
    }
    return instance
  }

  private func values(_ instance: LMAssembly.LMInstantiator, _ keyArray: [String]) -> [String] {
    instance.unigramsFor(keyArray: keyArray).map(\.current)
  }

  private func score(_ instance: LMAssembly.LMInstantiator, of value: String) -> Double? {
    instance.unigramsFor(keyArray: Self.anJian).first { $0.current == value }?.probability
  }

  @Test
  func testPromotion_SelectedPhraseLeadsAndOrderFollowsCounts() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    #expect(values(instance, Self.anJian) == ["案件", "按鍵", "暗箭"]) // 未學習：依原分數（同時寫入快取）。
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    #expect(values(instance, Self.anJian) == ["按鍵", "案件", "暗箭"])
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "暗箭")
    // 按鍵兩次仍排在暗箭一次之前。兩者都比未學過的案件優先。
    #expect(values(instance, Self.anJian) == ["按鍵", "暗箭", "案件"])
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "暗箭")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "暗箭")
    #expect(values(instance, Self.anJian) == ["暗箭", "按鍵", "案件"])
    let grams = instance.unigramsFor(keyArray: Self.anJian)
    #expect(grams.map { $0.selection?.count } == [3, 2, nil])
    #expect(grams[0].probability > grams[1].probability)
    #expect(grams[1].probability > -4.624) // 學過者都高於原本的最高分。
  }

  /// 規格 §6.2：最高分為 0（例如使用者片語）時，提升後的分數會略大於 0，仍須排第一。
  @Test
  func testPromotion_ScoreAboveZeroTopStillRanksFirst() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isChinesePhraseLearningEnabled = true }
    instance.insertTemporaryData(unigram: .init(keyArray: Self.anJian, value: "案件", score: 0), isFiltering: false)
    instance.insertTemporaryData(unigram: .init(keyArray: Self.anJian, value: "按鍵", score: -5), isFiltering: false)
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    let grams = instance.unigramsFor(keyArray: Self.anJian)
    #expect(grams.first?.current == "按鍵")
    #expect(abs((grams.first?.probability ?? 0) - 0.000114514) < 1e-12)
  }

  /// 前綴部分比對帶回的較長讀音條目不受提升。
  @Test
  func testPromotion_OnlyExactKeyArrayEntriesAreLifted() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    instance.insertTemporaryData(
      unigram: .init(keyArray: ["ㄢˋ", "ㄐㄧㄢˋ", "ㄆㄢˊ"], value: "按鍵盤", score: -6),
      isFiltering: false
    )
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    let grams = instance.unigramsFor(keyArray: Self.anJian, partiallyMatch: true)
    #expect(grams.first?.current == "按鍵")
    let deeper = try #require(grams.first { $0.current == "按鍵盤" })
    #expect(deeper.probability == -6)
  }

  /// Review Focus：在 A 選過「按鍵」後，於 B 選「案件」讓全域翻轉；A 仍以自己的紀錄為準。
  @Test
  func testScope_AppRecordWinsOverLaterGlobalFlip() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "com.example.a")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    instance.setOptions { $0.currentAppScope = "com.example.b" }
    #expect(values(instance, Self.anJian).first == "按鍵") // B 沒有紀錄 → 用全域。
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "案件")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "案件")
    #expect(values(instance, Self.anJian).first == "案件")
    instance.setOptions { $0.currentAppScope = "com.example.a" }
    #expect(values(instance, Self.anJian).first == "按鍵") // A 有自己的紀錄。
    instance.setOptions { $0.currentAppScope = "com.example.c" }
    #expect(values(instance, Self.anJian).first == "案件") // C 沒有紀錄 → 全域已翻轉。
  }

  /// Review Focus：使用者排除的詞即使學過也不得出現。
  @Test
  func testFilter_ExcludedPhraseNeverResurrects() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    instance.insertTemporaryData(unigram: .init(keyArray: Self.anJian, value: "按鍵", score: 0), isFiltering: true)
    #expect(!values(instance, Self.anJian).contains("按鍵"))
    #expect(values(instance, Self.anJian).first == "案件")
  }

  /// F-9：只存在於外部詞庫隱藏層的學過字詞併入組字；但過濾清單仍優先（Review Focus）。
  @Test
  func testHiddenTier_LearnedHiddenPhraseJoinsAssemblyUnlessFiltered() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("ChinesePhraseLearning-\(UUID().uuidString).sqlite")
    try LMAssembly.LMExternalLexicon.Writer.write(
      to: url.path,
      mode: "imeModeCHT",
      source: "synthetic fixture",
      converterVersion: "test",
      zhuyin: [
        (readingKey: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", value: "自定義", score: -4.0, tier: .main),
        (readingKey: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", value: "自訂議", score: -7.5, tier: .hidden),
      ],
      english: []
    )
    defer {
      try? FileManager.default.removeItem(at: url)
      LMAssembly.LMInstantiator.unloadExternalLexicon()
      LMAssembly.LMInstantiator.closeLearningDatabase()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(path: url.path, expectedMode: "imeModeCHT"))
    let keyArray = ["ㄗˋ", "ㄉㄧㄥˋ", "ㄧˋ"]
    let instance = LMAssembly.LMInstantiator().setOptions {
      $0.isExternalLexiconEnabled = true
      $0.isChinesePhraseLearningEnabled = true
    }
    #expect(!values(instance, keyArray).contains("自訂議"))
    instance.memorizeChinesePhraseSelection(keyArray: keyArray, value: "自訂議")
    #expect(values(instance, keyArray).first == "自訂議")
    instance.insertTemporaryData(unigram: .init(keyArray: keyArray, value: "自訂議", score: 0), isFiltering: true)
    #expect(!values(instance, keyArray).contains("自訂議"))
  }

  /// Review Focus：關閉開關後即使結果已快取也立刻停止提升；磁帶與逐字選字模式也不提升。
  @Test
  func testSwitches_DisabledCassetteAndSCPCBlockPromotionAndRecording() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    #expect(values(instance, Self.anJian).first == "按鍵") // 提升後的結果已進快取。
    instance.setOptions { $0.isChinesePhraseLearningEnabled = false }
    #expect(values(instance, Self.anJian).first == "案件")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "暗箭") // 關閉時不記錄。
    let reading = Self.anJian.joined(separator: "-")
    #expect(LMAssembly.LMInstantiator.learningDB?.chinesePhraseUsages(reading: reading, scope: "").map(\.value) == ["按鍵"])
    instance.setOptions {
      $0.isChinesePhraseLearningEnabled = true
      $0.isSCPCEnabled = true
    }
    #expect(score(instance, of: "按鍵") == -5.174)
    instance.setOptions {
      $0.isSCPCEnabled = false
      $0.isCassetteEnabled = true
    }
    #expect(score(instance, of: "按鍵") == -5.174)
  }

  @Test
  func testFacade_IneligiblePhrasesAreIgnored() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    instance.memorizeChinesePhraseSelection(keyArray: ["_punctuation_<"], value: "，") // 標點
    instance.memorizeChinesePhraseSelection(keyArray: ["call"], value: "call") // 英文 key
    instance.memorizeChinesePhraseSelection(keyArray: ["ㄢˋ"], value: "ㄢˋ") // 注音文：字數不符
    instance.memorizeChinesePhraseSelection(keyArray: ["ㄢ"], value: "ㄢ") // 注音文：字詞等於讀音
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按") // 字數與讀音數不符
    #expect(try LMAssembly.LMInstantiator.learningDB?.rowCount(table: "chinese_phrase_usage") == 0)
  }

  @Test
  func testImport_MergesIntoGlobalAndSkipsIneligibleRows() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    #expect(values(instance, Self.anJian).first == "案件")
    let rows: [LMAssembly.LMInstantiator.ChinesePhraseUsageImport] = [
      .init(keyArray: Self.anJian, value: "按鍵", userCount: 30),
      .init(keyArray: ["call"], value: "call", userCount: 3),
      .init(keyArray: Self.anJian, value: "暗箭", userCount: 0),
    ]
    #expect(instance.importChinesePhraseUsages(rows) == 1)
    #expect(values(instance, Self.anJian).first == "按鍵") // 匯入後快取失效、立即提升。
    #expect(instance.importChinesePhraseUsages(rows) == 0) // 重複匯入不提高。
    let reading = Self.anJian.joined(separator: "-")
    #expect(LMAssembly.LMInstantiator.learningDB?.chinesePhraseUsages(reading: reading, scope: "").first?.userCount == 30)
  }

  @Test
  func testSuspend_ReturnsRawOrderAndRestoresSetting() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    let raw = instance.withChinesePhraseLearningSuspended { values(instance, Self.anJian).first }
    #expect(raw == "案件")
    #expect(instance.config.isChinesePhraseLearningEnabled)
    #expect(values(instance, Self.anJian).first == "按鍵")
    struct Boom: Error {}
    #expect(throws: Boom.self) {
      try instance.withChinesePhraseLearningSuspended { () throws -> Void in throw Boom() }
    }
    #expect(instance.config.isChinesePhraseLearningEnabled)
  }

  @Test
  func testClearLearningData_RemovesPromotion() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    #expect(values(instance, Self.anJian).first == "按鍵")
    LMAssembly.LMInstantiator.clearLearningData()
    #expect(values(instance, Self.anJian).first == "案件")
  }

  /// 候選窗右鍵減重／排除（規格 F-15）：forgetChinesePhrase 刪除該 (讀音, 字詞) 在所有範圍的紀錄並立刻
  /// 取消提升（快取失效）；使用者明確要求降低或排除，故開關關閉時也照樣刪除。
  @Test
  func testForget_RemovesLiftInAllScopesEvenWithSwitchOff() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    let reading = Self.anJian.joined(separator: "-")
    let instance = makeInstance(appScope: "com.example.a")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    #expect(values(instance, Self.anJian).first == "按鍵") // 提升後的結果已進快取。
    instance.forgetChinesePhrase(keyArray: Self.anJian, value: "按鍵")
    #expect(values(instance, Self.anJian).first == "案件")
    #expect(db.chinesePhraseUsages(reading: reading, scope: "").isEmpty)
    #expect(db.chinesePhraseUsages(reading: reading, scope: "com.example.a").isEmpty)
    // 開關關閉時也刪除；同讀音的其他學習紀錄不受影響。
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "暗箭")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    instance.setOptions { $0.isChinesePhraseLearningEnabled = false }
    instance.forgetChinesePhrase(keyArray: Self.anJian, value: "按鍵")
    #expect(db.chinesePhraseUsages(reading: reading, scope: "").map(\.value) == ["暗箭"])
    #expect(db.chinesePhraseUsages(reading: reading, scope: "com.example.a").map(\.value) == ["暗箭"])
    instance.setOptions { $0.isChinesePhraseLearningEnabled = true }
    #expect(values(instance, Self.anJian) == ["暗箭", "案件", "按鍵"]) // 只剩暗箭被提升；按鍵回到原分數。
  }

  /// 資料庫裡有 Unicode 正規等價的重複字詞（相容漢字 U+FA0C 與 U+5140「兀」）時不得崩潰。
  @Test
  func testPromotion_CanonicallyEquivalentDuplicateRowsDoNotTrap() throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("ChinesePhraseLearning-canon-\(UUID().uuidString).sqlite")
    defer {
      LMAssembly.LMInstantiator.closeLearningDatabase()
      for suffix in ["", "-wal", "-shm"] {
        try? FileManager.default.removeItem(atPath: url.path + suffix)
      }
    }
    LMAssembly.LMInstantiator.openLearningDatabase(at: url)
    let now = Date().timeIntervalSince1970
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    db.importChinesePhraseUsages([(reading: "ㄨˋ", value: "\u{FA0C}", count: 2)], now: now)
    db.importChinesePhraseUsages([(reading: "ㄨˋ", value: "\u{5140}", count: 1)], now: now)
    // 重開讓兩列（SQL 主鍵依位元組區分）都載回快取。
    LMAssembly.LMInstantiator.closeLearningDatabase()
    LMAssembly.LMInstantiator.openLearningDatabase(at: url)
    #expect(LMAssembly.LMInstantiator.learningDB?.chinesePhraseUsages(reading: "ㄨˋ", scope: "").count == 2)
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isChinesePhraseLearningEnabled = true }
    instance.insertTemporaryData(unigram: .init(keyArray: ["ㄨˋ"], value: "務", score: -1), isFiltering: false)
    instance.insertTemporaryData(unigram: .init(keyArray: ["ㄨˋ"], value: "\u{5140}", score: -5), isFiltering: false)
    #expect(instance.unigramsFor(keyArray: ["ㄨˋ"]).first?.current == "\u{5140}")
  }

  /// 多讀音（例如拼音不分聲調）查詢也套用長期學習，比對結果中實際的讀音。
  @Test
  func testPromotion_AlternativesPathLiftsLearnedReadingAmongExpandedKeys() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    let toneless: [Homa.PossibleKey] = [.multipleKeys(["ㄢ", "ㄢˋ"]), .multipleKeys(["ㄐㄧㄢ", "ㄐㄧㄢˋ"])]
    let grams = instance.unigramsFor(keyArray: toneless, partiallyMatch: false)
    #expect(grams.first?.current == "按鍵")
    #expect(grams.first?.keyArray == Self.anJian)
  }

  @Test
  func testSupplementalCustomPhraseRequiresExplicitSelectionAndRespectsUserDataGuards() throws {
    typealias LM = LMAssembly.LMInstantiator
    LM.useInMemoryLearningDatabase()
    defer { LM.closeLearningDatabase() }
    let db = try #require(LM.learningDB)
    let keys = ["ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"]
    let reading = keys.joined(separator: "-")
    let lm = LM().setOptions {
      $0.isChinesePhraseLearningEnabled = true
      $0.currentAppScope = "editor"
    }
    #expect(values(lm, keys).isEmpty)
    lm.touchChinesePhraseUsage(keyArray: keys, value: "甲乙丙", origin: .custom)
    #expect(values(lm, keys).isEmpty)
    lm.memorizeChinesePhraseSelection(keyArray: keys, value: "甲乙丙", origin: .custom)
    #expect(lm.hasUnigramsForFast(keyArray: keys))
    #expect(lm.unigramsFor(keyArray: keys).first?.origin == .custom)
    lm.memorizeChinesePhraseSelection(keyArray: keys, value: "甲乙丙", origin: .custom)
    #expect(lm.unigramsFor(keyArray: keys).first?.selection?.count == 2)
    #expect(db.chinesePhraseUsages(reading: reading, scope: "").map(\.source) == [.supplemental])
    #expect(db.chinesePhraseUsages(reading: reading, scope: "editor").isEmpty)
    lm.setOptions { $0.bypassUserPhrasesData = true }
    #expect(values(lm, keys).isEmpty)
    lm.memorizeChinesePhraseSelection(keyArray: keys, value: "甲乙丙", origin: .custom)
    lm.setOptions { $0.bypassUserPhrasesData = false }
    #expect(lm.unigramsFor(keyArray: keys).first?.selection?.count == 2)
    lm.insertTemporaryData(unigram: .init(keyArray: keys, value: "甲乙丙", score: 0), isFiltering: true)
    #expect(values(lm, keys).isEmpty)
    lm.memorizeChinesePhraseSelection(keyArray: keys, value: "甲乙丙", origin: .custom)
    #expect(db.chinesePhraseUsages(reading: reading, scope: "").map(\.userCount) == [2])
  }

  @Test
  func testDuplicateRetainsOriginalScoreAndExternalLexicalCount() throws {
    typealias LM = LMAssembly.LMInstantiator
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("merge-\(UUID().uuidString).sqlite")
    defer {
      LM.unloadExternalLexicon()
      try? FileManager.default.removeItem(at: url)
    }
    try LMAssembly.LMExternalLexicon.Writer.write(
      to: url.path, mode: "imeModeCHT", source: "test", converterVersion: "AsusBaseLexiconConverter/1",
      zhuyin: [
        ("ㄢˋ-ㄐㄧㄢˋ", "案件", log10(0.9), .main), ("ㄢˋ-ㄐㄧㄢˋ", "按鍵", log10(0.1), .main),
      ], english: []
    )
    try #require(LM.loadExternalLexicon(path: url.path, expectedMode: "imeModeCHT"))
    let lm = makeInstance(appScope: "")
    let grams = lm.unigramsFor(keyArray: Self.anJian)
    #expect(grams.map(\.current) == ["案件", "按鍵", "暗箭"])
    #expect(grams.first?.probability == -4.624)
    #expect(grams.first?.lexicalCount == 9)
  }

  @Test
  func testImportedRowsAdoptTheirSourceWithoutRevivingDisabledOrDeletedWords() throws {
    typealias LM = LMAssembly.LMInstantiator
    let fixture = try LMExternalLexiconTests.makeFixture(zhuyin: [
      ("ㄢˋ-ㄐㄧㄢˋ", "案件", -2, .main),
      ("ㄢˋ-ㄐㄧㄢˋ", "岸見", -6, .hidden),
    ], english: [])
    LM.useInMemoryLearningDatabase()
    defer {
      LM.unloadExternalLexicon()
      LM.closeLearningDatabase()
      fixture.cleanup()
    }
    try #require(LM.loadExternalLexicon(path: fixture.path, expectedMode: "imeModeCHT"))
    let lm = LM().setOptions {
      $0.isChinesePhraseLearningEnabled = true
      $0.currentAppScope = "editor"
    }
    lm.replaceData(textData: "暗箭 ㄢˋ-ㄐㄧㄢˋ -3\n", for: .thePhrases, save: false)
    let db = try #require(LM.learningDB)
    let reading = Self.anJian.joined(separator: "-")
    #expect(lm.importChinesePhraseUsages([
      .init(keyArray: Self.anJian, value: "暗箭", userCount: 2),
      .init(keyArray: Self.anJian, value: "岸見", userCount: 3),
    ]) == 2)
    #expect(lm.unigramsFor(keyArray: Self.anJian).first?.origin == .hidden)
    lm.touchChinesePhraseUsage(keyArray: Self.anJian, value: "岸見")
    lm.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "暗箭", origin: .custom)
    let usages = db.chinesePhraseUsages(reading: reading, scope: "")
    #expect(Set(usages.map(\.source)) == [.custom, .hidden])
    #expect(usages.allSatisfy { $0.userCount == 3 })
    #expect(db.chinesePhraseUsages(reading: reading, scope: "editor").isEmpty)
    #expect(values(lm, Self.anJian).first == "暗箭")
    lm.replaceData(textData: "", for: .thePhrases, save: false)
    #expect(values(lm, Self.anJian) == ["岸見", "案件"])
    lm.setOptions { $0.isExternalLexiconEnabled = false }
    #expect(values(lm, Self.anJian).isEmpty)
    // 過期的候選選取事件不應把停用或刪除的詞轉存為補入的新詞。
    lm.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "岸見", origin: .hidden)
    lm.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "暗箭", origin: .custom)
    #expect(values(lm, Self.anJian).isEmpty)
  }

  @Test
  func testSourceRepresentativesRespectAppPrecedenceThenCountAndRecency() throws {
    typealias LM = LMAssembly.LMInstantiator
    let fixture = try LMExternalLexiconTests.makeFixture(zhuyin: [
      ("ㄢˋ-ㄐㄧㄢˋ", "案件", -2, .main),
      ("ㄢˋ-ㄐㄧㄢˋ", "按鍵", -4, .main),
      ("ㄢˋ-ㄐㄧㄢˋ", "岸見", -6, .hidden),
    ], english: [])
    LM.useInMemoryLearningDatabase()
    defer {
      LM.unloadExternalLexicon()
      LM.closeLearningDatabase()
      fixture.cleanup()
    }
    try #require(LM.loadExternalLexicon(path: fixture.path, expectedMode: "imeModeCHT"))
    let lm = LM().setOptions {
      $0.isChinesePhraseLearningEnabled = true
      $0.currentAppScope = "app"
    }
    lm.replaceData(textData: "暗箭 ㄢˋ-ㄐㄧㄢˋ -3\n", for: .thePhrases, save: false)
    let db = try #require(LM.learningDB)
    let reading = Self.anJian.joined(separator: "-")
    let now = Date().timeIntervalSince1970
    // 一般來源先選程式專屬的「案件」，不可讓全域二十次的「按鍵」跨過它。
    db.recordChinesePhraseSelection(reading: reading, value: "案件", scopes: ["app"], now: now)
    db.importChinesePhraseUsages([(reading, "按鍵", 20)], now: now)
    db.importChinesePhraseUsages([(reading, "暗箭", 2)], now: now, source: .custom)
    db.importChinesePhraseUsages([(reading, "岸見", 2)], now: now, source: .hidden)
    // 自訂和隱藏的次數與時間完全相同，保留先命中的自訂代表。
    let winner = try #require(lm.unigramsFor(keyArray: Self.anJian).first)
    #expect(winner.current == "暗箭")
    #expect(winner.origin == .custom)
    #expect(winner.selection?.count == 2)
    #expect(values(lm, Self.anJian).contains("按鍵"))
    lm.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "岸見")
    let hidden = try #require(lm.unigramsFor(keyArray: Self.anJian).first)
    #expect(hidden.origin == .hidden)
    #expect(hidden.selection?.count == 3)
    #expect(db.chinesePhraseUsages(reading: reading, scope: "app").map(\.value) == ["案件"])
    lm.setOptions { $0.currentAppScope = "other" }
    #expect(values(lm, Self.anJian).first == "按鍵")
  }

  @Test
  func testHiddenOnlyReadingCanBeLearnedAndFiltered() throws {
    typealias LM = LMAssembly.LMInstantiator
    let fixture = try LMExternalLexiconTests.makeFixture(zhuyin: [
      ("ㄢˋ-ㄐㄧㄢˋ", "暗鍵", -7, .hidden),
      ("ㄢˋ-ㄐㄧㄢˋ", "岸見", -8, .hidden),
    ], english: [])
    LM.useInMemoryLearningDatabase()
    defer {
      LM.unloadExternalLexicon()
      LM.closeLearningDatabase()
      fixture.cleanup()
    }
    try #require(LM.loadExternalLexicon(path: fixture.path, expectedMode: "imeModeCHT"))
    let lm = LM().setOptions { $0.isChinesePhraseLearningEnabled = true }
    let alternatives: [Homa.PossibleKey] = [.multipleKeys(["ㄢ", "ㄢˋ"]), .singleKey("ㄐㄧㄢˋ")]
    #expect(lm.hasUnigramsForFast(keyArray: Self.anJian))
    #expect(lm.unigramsFor(keyArray: Self.anJian).first?.origin == .hidden)
    #expect(values(lm, Self.anJian) == ["暗鍵"])
    lm.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "岸見")
    #expect(lm.unigramsFor(keyArray: alternatives, partiallyMatch: false).first?.current == "岸見")
    #expect(lm.unigramsFor(keyArray: Self.anJian).first?.selection?.count == 1)
    lm.insertTemporaryData(unigram: .init(keyArray: Self.anJian, value: "岸見"), isFiltering: true)
    #expect(lm.unigramsFor(keyArray: alternatives, partiallyMatch: false).map(\.current) == ["暗鍵"])
    lm.setOptions { $0.isExternalLexiconEnabled = false }
    #expect(values(lm, Self.anJian).isEmpty)
  }

  @Test
  func testAlternativeReadingsRetainSameWordAndItsOwnUsage() throws {
    typealias LM = LMAssembly.LMInstantiator
    LM.useInMemoryLearningDatabase()
    defer { LM.closeLearningDatabase() }
    let lm = LM().setOptions { $0.isChinesePhraseLearningEnabled = true }
    let first = ["ㄅㄨˊ", "ㄕˋ"]
    let second = ["ㄅㄨˋ", "ㄕˋ"]
    for keys in [first, second] {
      lm.insertTemporaryData(unigram: .init(keyArray: keys, value: "不是", score: -3), isFiltering: false)
    }
    lm.memorizeChinesePhraseSelection(keyArray: second, value: "不是")
    let alternatives: [Homa.PossibleKey] = [.multipleKeys([first[0], second[0]]), .singleKey("ㄕˋ")]
    let grams = lm.unigramsFor(keyArray: alternatives, partiallyMatch: false).filter { $0.current == "不是" }
    #expect(grams.map(\.keyArray) == [second, first])
    #expect(grams.map { $0.selection?.count } == [1, nil])
    lm.insertTemporaryData(unigram: .init(keyArray: second, value: "不是"), isFiltering: true)
    let remaining = lm.unigramsFor(keyArray: alternatives, partiallyMatch: false)
    #expect(remaining.filter { $0.current == "不是" }.map(\.keyArray) == [first])
  }
}
