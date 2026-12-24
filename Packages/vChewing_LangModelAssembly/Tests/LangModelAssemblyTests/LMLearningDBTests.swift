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

/// 使用者學習資料庫與 LMInstantiator 的整合測試：英文詞使用計數如何進入 unigram 供給鏈、
/// 解讀偏好的嚴格上下文與逐程式優先、損毀搬遷與舊檔遷移。
@Suite(.serialized, .exclusiveLMGlobalState)
struct LMLearningDBTests {
  // MARK: - 英文詞學習

  @Test
  func testLearning_MemorizedWordSuppliesUnigramsWithTypedFormFirst() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }

    #expect(!instance.hasUnigramsForFast(keyArray: ["zzqa"]))
    instance.memorizeEnglishWordUsage(key: "zzqa", typedForm: "Zzqa")

    #expect(instance.hasUnigramsForFast(keyArray: ["zzqa"]))
    let grams = instance.unigramsFor(keyArray: ["zzqa"])
    #expect(grams.first?.current == "Zzqa")
    #expect(grams.map(\.current).contains("zzqa"))
    #expect(grams.map(\.current).contains("ZZQA"))
    let usage = LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "zzqa", scope: "")
    #expect(usage?.userCount == 1)
  }

  @Test
  func testLearning_ScoreGrowsWithCountAndIsCapped() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    func topScore() -> Double { instance.unigramsFor(keyArray: ["zzqb"]).first?.probability ?? -99 }

    instance.memorizeEnglishWordUsage(key: "zzqb", typedForm: "zzqb")
    let afterOne = topScore()
    // 無詞頻分數：base -6.0；count 1 → bonus 0.25。
    #expect(abs(afterOne - (-6.0 + 0.25)) < 0.001)
    (0 ..< 2).forEach { _ in instance.memorizeEnglishWordUsage(key: "zzqb", typedForm: "zzqb") }
    let afterThree = topScore()
    #expect(afterThree > afterOne)
    (0 ..< 200).forEach { _ in instance.memorizeEnglishWordUsage(key: "zzqb", typedForm: "zzqb") }
    // 加成上限 1.0。
    #expect(abs(topScore() - (-6.0 + 1.0)) < 0.001)
  }

  @Test
  func testLearning_AppScopeTakesPriorityOverGlobal() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions {
      $0.isEnglishWordsEnabled = true
      $0.currentAppScope = "com.example.a"
    }
    // 在 app 範圍記 3 次（同時寫入全域）。
    (0 ..< 3).forEach { _ in instance.memorizeEnglishWordUsage(key: "zzqc", typedForm: "ZZQC") }
    // 回到全域再記 1 次（全域 count 4、原形 zzqc；app 範圍 count 3、原形 ZZQC）。
    instance.setOptions { $0.currentAppScope = "" }
    instance.memorizeEnglishWordUsage(key: "zzqc", typedForm: "zzqc")
    #expect(instance.unigramsFor(keyArray: ["zzqc"]).first?.current == "zzqc")

    instance.setOptions { $0.currentAppScope = "com.example.a" }
    #expect(instance.unigramsFor(keyArray: ["zzqc"]).first?.current == "ZZQC")
    #expect(LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "zzqc", scope: "")?.userCount == 4)
    #expect(
      LMAssembly.LMInstantiator.learningDB?
        .englishWordUsage(word: "zzqc", scope: "com.example.a")?.userCount == 3
    )
  }

  @Test
  func testLearning_DisabledFlagBlocksSupplyAndWrite() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let disabled = LMAssembly.LMInstantiator()
    disabled.memorizeEnglishWordUsage(key: "zzqd", typedForm: "zzqd")
    #expect(LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "zzqd", scope: "") == nil)

    let enabled = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    enabled.memorizeEnglishWordUsage(key: "zzqd", typedForm: "zzqd")
    #expect(enabled.hasUnigramsForFast(keyArray: ["zzqd"]))
    #expect(!disabled.hasUnigramsForFast(keyArray: ["zzqd"]))
    #expect(disabled.unigramsFor(keyArray: ["zzqd"]).isEmpty)
  }

  @Test
  func testLearning_CassetteModeBlocksSupply() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    instance.memorizeEnglishWordUsage(key: "zzqe", typedForm: "zzqe")
    instance.setOptions { $0.isCassetteEnabled = true }
    #expect(!instance.hasUnigramsForFast(keyArray: ["zzqe"]))
  }

  @Test
  func testLearning_InvalidKeysAreIgnored() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    instance.memorizeEnglishWordUsage(key: "Zzqf", typedForm: "Zzqf") // 非全小寫。
    instance.memorizeEnglishWordUsage(key: "zzq1", typedForm: "zzq1") // 含數字。
    instance.memorizeEnglishWordUsage(key: "", typedForm: "")
    LMAssembly.LMInstantiator.learningDB?.flush()
    #expect(try LMAssembly.LMInstantiator.learningDB?.rowCount(table: "english_word_usage") == 0)
  }

  @Test
  func testLearning_ClearLearningDataEmptiesEverything() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    instance.memorizeEnglishWordUsage(key: "zzqg", typedForm: "zzqg")
    #expect(instance.hasUnigramsForFast(keyArray: ["zzqg"]))
    LMAssembly.LMInstantiator.clearLearningData()
    #expect(!instance.hasUnigramsForFast(keyArray: ["zzqg"]))
  }

  // MARK: - 開檔與損毀處理

  @Test
  func testLearning_CorruptFileIsRelocatedAndRecreated() throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-LMLearningDBTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
      LMAssembly.LMInstantiator.closeLearningDatabase()
      try? FileManager.default.removeItem(at: folder)
    }
    let dbURL = folder.appendingPathComponent("vChewing_user-learning.sqlite")
    try Data("definitely not a sqlite file, padding padding padding".utf8).write(to: dbURL)

    LMAssembly.LMInstantiator.openLearningDatabase(at: dbURL)

    #expect(LMAssembly.LMInstantiator.learningDB != nil)
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    #expect(names.contains { $0.hasPrefix("[LEARNDB-CRASH]") && $0.hasSuffix("vChewing_user-learning.sqlite") })
    #expect(names.contains("vChewing_user-learning.sqlite"))
    // 新庫可用。
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    instance.memorizeEnglishWordUsage(key: "zzqh", typedForm: "zzqh")
    #expect(instance.hasUnigramsForFast(keyArray: ["zzqh"]))
  }

  @Test
  func testLearning_OpenFailureLeavesDatabaseNilAndIsNoOp() throws {
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    // 以「檔案」當作目錄父層，開檔必然失敗。
    let bogusParent = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-LMLearningDBTests-file-\(UUID().uuidString)")
    try Data("x".utf8).write(to: bogusParent)
    defer { try? FileManager.default.removeItem(at: bogusParent) }
    let dbURL = bogusParent.appendingPathComponent("inner").appendingPathComponent("db.sqlite")

    LMAssembly.LMInstantiator.openLearningDatabase(at: dbURL)

    #expect(LMAssembly.LMInstantiator.learningDB == nil)
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    instance.memorizeEnglishWordUsage(key: "zzqi", typedForm: "zzqi") // 不得崩潰。
    #expect(!instance.hasUnigramsForFast(keyArray: ["zzqi"]))
  }

  // MARK: - 學習加成套用時機（F1／F2 修復回歸測試）

  /// 執行期大小寫原文（"Zzqx"）與學習快取原形（"ZZQX"）套用的是同一份學習加成，
  /// 兩者之間只應存在變體序列本身的微小差距（< 0.001），且原文必須是全部候選中分數最高者。
  @Test
  func testLearning_RuntimeAsTypedFormStillLeadsLearnedForm() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    (0 ..< 3).forEach { _ in instance.memorizeEnglishWordUsage(key: "zzqx", typedForm: "ZZQX") }
    instance.registerRuntimeEnglishWordGrams(for: "Zzqx")

    let grams = instance.unigramsFor(keyArray: ["zzqx"])
    let asTyped = try #require(grams.first { $0.current == "Zzqx" })
    let learnedForm = try #require(grams.first { $0.current == "ZZQX" })
    #expect(grams.first?.current == "Zzqx")
    // 原文必須是全部候選中分數最高者。
    #expect(grams.allSatisfy { $0.probability <= asTyped.probability })
    // 兩者套用相同加成：原文只以變體序列的微小差距領先（< 0.001）。
    #expect(asTyped.probability > learnedForm.probability)
    #expect(asTyped.probability - learnedForm.probability < 0.001)
  }

  @Test
  func testLearning_ReRegistrationDoesNotCompoundBonus() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    (0 ..< 5).forEach { _ in instance.memorizeEnglishWordUsage(key: "zzqy", typedForm: "zzqy") }

    instance.registerRuntimeEnglishWordGrams(for: "zzqy")
    let firstTop = instance.unigramsFor(keyArray: ["zzqy"]).first?.probability ?? -99

    (0 ..< 4).forEach { _ in instance.registerRuntimeEnglishWordGrams(for: "zzqy") }
    let laterTop = instance.unigramsFor(keyArray: ["zzqy"]).first?.probability ?? -99

    #expect(abs(firstTop - laterTop) < 1e-9)
    let expected = -6.0 + min(1.0, 0.25 * log2(6.0)) + 0.0001
    #expect(abs(firstTop - expected) < 1e-9)
  }

  @Test
  func testLearning_KnownWordLowercaseStaysTopAfterLearning() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    try loadEnglishWordsDataSynchronously()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }

    (0 ..< 3).forEach { _ in instance.memorizeEnglishWordUsage(key: "call", typedForm: "call") }
    instance.registerRuntimeEnglishWordGrams(for: "call")

    let grams = instance.unigramsFor(keyArray: ["call"])
    let callGram = try #require(grams.first { $0.current == "call" })
    let maxProbability = try #require(grams.map(\.probability).max())
    #expect(abs(callGram.probability - maxProbability) < 1e-9)
    #expect(grams.first?.current == "call")
  }

  // MARK: - 解讀偏好 v2

  @Test
  func testPreference_StrictContextMatch() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }

    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "我") == nil)
    instance.memorizeInterpretationPreference(keyseq: "AI", context: "我", prefersEnglish: true)
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "我") == true)
    // 上下文不同者不得命中。
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "你") == nil)
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "") == nil)
  }

  @Test
  func testPreference_TieBreaksByRecencyAndCountWins() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    instance.memorizeInterpretationPreference(keyseq: "ai", context: "", prefersEnglish: true)
    instance.memorizeInterpretationPreference(keyseq: "ai", context: "", prefersEnglish: false)
    // 1:1 平手 → 較新的 phonetic。
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "") == false)
    instance.memorizeInterpretationPreference(keyseq: "ai", context: "", prefersEnglish: true)
    // english 2 > phonetic 1。
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "") == true)
  }

  @Test
  func testPreference_AppScopeTakesPriorityOverGlobal() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    // 全域偏好 english（記 3 次，無 app 範圍）。
    (0 ..< 3).forEach { _ in
      instance.memorizeInterpretationPreference(keyseq: "ai", context: "", prefersEnglish: true)
    }
    // 在 app 範圍偏好 phonetic（同時也寫全域：全域 english 3 / phonetic 1）。
    instance.setOptions { $0.currentAppScope = "com.example.a" }
    instance.memorizeInterpretationPreference(keyseq: "ai", context: "", prefersEnglish: false)
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "") == false) // app 優先。
    instance.setOptions { $0.currentAppScope = "" }
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "") == true) // 全域以 count 取勝。
    instance.setOptions { $0.currentAppScope = "com.example.b" }
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "") == true) // 無 app 紀錄 → 全域。
  }

  @Test
  func testPreference_DisabledFlagReturnsNilAndDoesNotWrite() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let disabled = LMAssembly.LMInstantiator()
    disabled.memorizeInterpretationPreference(keyseq: "ai", context: "", prefersEnglish: true)
    LMAssembly.LMInstantiator.learningDB?.flush()
    #expect(try LMAssembly.LMInstantiator.learningDB?.rowCount(table: "interpretation_preference") == 0)

    let enabled = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    enabled.memorizeInterpretationPreference(keyseq: "ai", context: "", prefersEnglish: true)
    #expect(enabled.fetchInterpretationPreference(keyseq: "ai", context: "") == true)
    #expect(disabled.fetchInterpretationPreference(keyseq: "ai", context: "") == nil)
  }

  // MARK: - 解讀 token（替代文字列）

  @Test
  func testInterpretationToken_RoundTripAndScopePriority() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions {
      $0.isEnglishWordsEnabled = true
      $0.currentAppScope = "com.example.app"
    }
    instance.memorizeInterpretationToken(keyseq: "JI3", context: "我", token: "letters-tone")
    #expect(instance.fetchInterpretationToken(keyseq: "ji3", context: "我") == "letters-tone")
    // 嚴格上下文。
    #expect(instance.fetchInterpretationToken(keyseq: "ji3", context: "你") == nil)
    // 同範圍計數高者勝：再記兩次 raw-keys。
    instance.memorizeInterpretationToken(keyseq: "ji3", context: "我", token: "raw-keys")
    instance.memorizeInterpretationToken(keyseq: "ji3", context: "我", token: "raw-keys")
    #expect(instance.fetchInterpretationToken(keyseq: "ji3", context: "我") == "raw-keys")
    // 全域另有紀錄時，目前 app 範圍優先：先讓全域對 su3 記三次 bopomofo（全域計數 3），
    // 再由 app 範圍實例記一次 split:1（全域與 app 各得 1 筆計數 1）。
    let global = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    global.memorizeInterpretationToken(keyseq: "su3", context: "", token: "bopomofo")
    global.memorizeInterpretationToken(keyseq: "su3", context: "", token: "bopomofo")
    global.memorizeInterpretationToken(keyseq: "su3", context: "", token: "bopomofo")
    #expect(instance.fetchInterpretationToken(keyseq: "su3", context: "") == "bopomofo") // app 範圍尚無紀錄 → 退回全域。
    instance.memorizeInterpretationToken(keyseq: "su3", context: "", token: "split:1")
    // app 範圍只有 split:1 → 優先；全域的 bopomofo 計數 3 仍勝過 split:1 計數 1。
    #expect(instance.fetchInterpretationToken(keyseq: "su3", context: "") == "split:1")
    #expect(global.fetchInterpretationToken(keyseq: "su3", context: "") == "bopomofo")
    // 空 keyseq、空 token 忽略；功能關閉時 nil。
    instance.memorizeInterpretationToken(keyseq: "", context: "", token: "bopomofo")
    instance.memorizeInterpretationToken(keyseq: "x", context: "", token: "")
    #expect(instance.fetchInterpretationToken(keyseq: "x", context: "") == nil)
    let disabled = LMAssembly.LMInstantiator()
    #expect(disabled.fetchInterpretationToken(keyseq: "ji3", context: "我") == nil)
  }

  @Test
  func testInterpretationPreference_BoolWrapperMapsTokens() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    instance.memorizeInterpretationPreference(keyseq: "ai", context: "我", prefersEnglish: true)
    #expect(instance.fetchInterpretationToken(keyseq: "ai", context: "我") == "english")
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "我") == true)
    instance.memorizeInterpretationPreference(keyseq: "wu", context: "", prefersEnglish: false)
    #expect(instance.fetchInterpretationPreference(keyseq: "wu", context: "") == false)
    // 非 A 的 token 對 Bool 版一律 nil（不影響空白鍵的中英判定）。
    instance.memorizeInterpretationToken(keyseq: "ji3", context: "", token: "letters-tone")
    #expect(instance.fetchInterpretationPreference(keyseq: "ji3", context: "") == nil)
    #expect(instance.fetchInterpretationPreference(keyseq: "zzz", context: "") == nil)
  }

  // MARK: - 舊版 JSON 偏好檔遷移

  @Test
  func testMigration_LegacyJSONIsImportedWithEmptyContextThenRenamed() throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-LMLearningDBTests-migrate-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
      LMAssembly.LMInstantiator.closeLearningDatabase()
      try? FileManager.default.removeItem(at: folder)
    }
    let legacyURL = folder.appendingPathComponent("vChewing_interpretation-preference-data.json")
    let legacyJSON = """
    {"entries":{"ai":{"prefersEnglish":true,"timestamp":1700000000.0},
                "wu":{"prefersEnglish":false,"timestamp":1700000001.0}},
     "keyOrder":["ai","wu"]}
    """
    try Data(legacyJSON.utf8).write(to: legacyURL)
    let dbURL = folder.appendingPathComponent("vChewing_user-learning.sqlite")

    LMAssembly.LMInstantiator.openLearningDatabase(at: dbURL, migratingLegacyPreferencesFrom: legacyURL)

    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "") == true)
    #expect(instance.fetchInterpretationPreference(keyseq: "wu", context: "") == false)
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "我") == nil)
    #expect(!FileManager.default.fileExists(atPath: legacyURL.path))
    #expect(FileManager.default.fileExists(atPath: legacyURL.path + ".migrated"))
  }

  @Test
  func testMigration_UndecodableLegacyFileIsRenamedOnly() throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-LMLearningDBTests-migrate-bad-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
      LMAssembly.LMInstantiator.closeLearningDatabase()
      try? FileManager.default.removeItem(at: folder)
    }
    let legacyURL = folder.appendingPathComponent("vChewing_interpretation-preference-data.json")
    try Data("{ not json".utf8).write(to: legacyURL)
    let dbURL = folder.appendingPathComponent("vChewing_user-learning.sqlite")

    LMAssembly.LMInstantiator.openLearningDatabase(at: dbURL, migratingLegacyPreferencesFrom: legacyURL)

    #expect(LMAssembly.LMInstantiator.learningDB != nil)
    #expect(!FileManager.default.fileExists(atPath: legacyURL.path))
    #expect(FileManager.default.fileExists(atPath: legacyURL.path + ".migrated"))
    LMAssembly.LMInstantiator.learningDB?.flush()
    #expect(try LMAssembly.LMInstantiator.learningDB?.rowCount(table: "interpretation_preference") == 0)
  }

  // MARK: - 批次匯入 facade

  @Test
  func testImport_EnglishWordsMergeGloballyAndBumpGeneration() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    #expect(LMAssembly.LMInstantiator.isLearningDatabaseOpen)
    let instance = LMAssembly.LMInstantiator().setOptions {
      $0.isEnglishWordsEnabled = true
      $0.currentAppScope = "com.example.app"
    }
    let generationBefore = LMAssembly.LMInstantiator.mtxRuntimeEnglishGeneration.value
    let imported = instance.importLearnedEnglishWords([
      .init(word: "skill", typedForm: "skill", userCount: 9),
      .init(word: "Linux", typedForm: "Linux", userCount: 5), // 大寫 → 不合規，略過。
      .init(word: "run build", typedForm: "run build", userCount: 1),
      .init(word: "zero", typedForm: "zero", userCount: 0),
    ])
    #expect(imported == 1)
    #expect(LMAssembly.LMInstantiator.mtxRuntimeEnglishGeneration.value != generationBefore)
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    // 只寫全域，不寫目前 app 範圍。
    #expect(db.englishWordUsage(word: "skill", scope: "")?.userCount == 9)
    #expect(db.englishWordUsage(word: "skill", scope: "com.example.app") == nil)
    // 冪等。
    #expect(instance.importLearnedEnglishWords([.init(word: "skill", typedForm: "skill", userCount: 9)]) == 1)
    #expect(db.englishWordUsage(word: "skill", scope: "")?.userCount == 9)
  }

  @Test
  func testImport_PreferencesUseTokensAndMerge() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    let imported = instance.importInterpretationPreferences([
      .init(keyseq: "AI", context: "我", prefersEnglish: true, count: 5),
      .init(keyseq: "ai", context: "你", prefersEnglish: false, count: 1),
      .init(keyseq: "", context: "", prefersEnglish: true, count: 1),
    ])
    #expect(imported == 2)
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "我") == true)
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "你") == false)
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    #expect(db.interpretations(keyseq: "ai", context: "我", scope: "").first?.count == 5)
  }

  @Test
  func testImport_DisabledFlagOrClosedDatabaseReturnsZero() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    let disabled = LMAssembly.LMInstantiator()
    #expect(disabled.importLearnedEnglishWords([.init(word: "skill", typedForm: "skill", userCount: 1)]) == 0)
    #expect(disabled.importInterpretationPreferences([.init(keyseq: "ai", context: "", prefersEnglish: true, count: 1)]) == 0)
    LMAssembly.LMInstantiator.closeLearningDatabase()
    #expect(!LMAssembly.LMInstantiator.isLearningDatabaseOpen)
    let enabled = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    #expect(enabled.importLearnedEnglishWords([.init(word: "skill", typedForm: "skill", userCount: 1)]) == 0)
  }

  // MARK: Private

  /// 同步載入英文詞頻資料，供測試使用（比照 `LMEnglishWordsTests` 的作法）。
  private func loadEnglishWordsDataSynchronously() throws {
    let originalAsyncLoading = LMAssembly.LMInstantiator.asyncLoadingUserData
    LMAssembly.LMInstantiator.asyncLoadingUserData = false
    defer { LMAssembly.LMInstantiator.asyncLoadingUserData = originalAsyncLoading }
    LMAssembly.LMInstantiator.loadEnglishWordsData()
    guard LMAssembly.LMInstantiator.isEnglishWordsDataLoaded else {
      Issue.record("英文詞頻資料載入失敗。")
      return
    }
  }
}
