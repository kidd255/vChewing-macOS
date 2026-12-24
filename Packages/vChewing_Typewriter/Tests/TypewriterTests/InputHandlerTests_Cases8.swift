// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import LangModelAssembly
import Shared
import Testing

@testable import Typewriter

// MARK: - 外部詞庫的隱藏層候選

extension InputHandlerTests {
  /// 在測試用 LM 上掛一份合成外部詞庫，回傳還原用 closure。
  func prepareExternalLexicon(
    zhuyin: [(readingKey: String, value: String, score: Double, tier: LMAssembly.LMExternalLexicon.Tier)]
  ) throws -> () -> () {
    guard let testHandler else {
      struct MissingTestFixture: Error {}
      Issue.record("testHandler is nil.")
      throw MissingTestFixture()
    }
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("IHExternalLexicon-\(UUID().uuidString).sqlite")
    try LMAssembly.LMExternalLexicon.Writer.write(
      to: url.path,
      mode: "imeModeCHT",
      source: "typewriter test",
      converterVersion: "test",
      zhuyin: zhuyin,
      english: []
    )
    let loaded = LMAssembly.LMInstantiator.loadExternalLexicon(
      path: url.path, expectedMode: "imeModeCHT"
    )
    #expect(loaded)
    let original = testHandler.currentLM.config.isExternalLexiconEnabled
    testHandler.currentLM.setOptions { config in config.isExternalLexiconEnabled = true }
    return {
      testHandler.currentLM.setOptions { config in
        config.isExternalLexiconEnabled = original
      }
      LMAssembly.LMInstantiator.unloadExternalLexicon()
      try? FileManager.default.removeItem(at: url)
    }
  }

  /// IH801：隱藏層候選出現在所有既有候選之後，且不影響既有順序。
  @Test
  func test_IH801_HiddenTierAppendedAfterExistingCandidates() throws {
    guard let testHandler, let testSession else {
      struct MissingTestFixture: Error {}
      Issue.record("testHandler and testSession at least one of them is nil.")
      throw MissingTestFixture()
    }
    // 注意：「ㄕㄨˋ」在 ETen DOS 候選強制排序（預設開啟）之下，其單字候選已涵蓋大量同音字
    // （術、數、樹…甚至罕見字如「鶐」），故此處挑選一個確定不在既有候選清單內的合成詞，
    // 才能確實驗證「隱藏層只能被追加在末端」而非巧合地驗證到既有候選。
    let restore = try prepareExternalLexicon(zhuyin: [
      (readingKey: "ㄕㄨˋ", value: "隱藏候選", score: -8.0, tier: .hidden),
    ])
    defer { restore() }
    typeSentence("gj4")
    let candidates = testHandler.generateArrayOfCandidates().map(\.value)
    let hiddenIndex = try #require(candidates.firstIndex(of: "隱藏候選"))
    #expect(hiddenIndex == candidates.count - 1)
    #expect(candidates.count > 1)
    testSession.switchState(.ofAbortion())
    testHandler.clear()
  }

  /// IH802：隱藏層與既有候選同（鍵鏈, 值）時只出現一次；偏好關閉時完全不出現。
  @Test
  func test_IH802_HiddenTierDeduplicatesAndRespectsPreference() throws {
    guard let testHandler, let testSession else {
      struct MissingTestFixture: Error {}
      Issue.record("testHandler and testSession at least one of them is nil.")
      throw MissingTestFixture()
    }
    let baseline: String = {
      typeSentence("gj4")
      let first = testHandler.generateArrayOfCandidates().first?.value ?? ""
      testSession.switchState(.ofAbortion())
      testHandler.clear()
      return first
    }()
    let restore = try prepareExternalLexicon(zhuyin: [
      (readingKey: "ㄕㄨˋ", value: baseline, score: -8.0, tier: .hidden),
    ])
    defer { restore() }
    typeSentence("gj4")
    let candidates = testHandler.generateArrayOfCandidates().map(\.value)
    #expect(candidates.filter { $0 == baseline }.count == 1)
    testSession.switchState(.ofAbortion())
    testHandler.clear()

    // 注意：triageInput() 每個按鍵都會呼叫 currentLM.syncPrefs()，會把 config.isExternalLexiconEnabled
    // 從 prefs.externalLexiconEnabled 覆寫回去；直接改 config 在下一次 typeSentence() 時就會被蓋掉，
    // 故此處改動 prefs，讓 syncPrefs() 在後續每個按鍵都同步出「關閉」的狀態。
    testHandler.prefs.externalLexiconEnabled = false
    typeSentence("gj4")
    #expect(testHandler.hiddenExternalCandidates(
      forSpansOf: testHandler.generateArrayOfCandidates()
    ).isEmpty)
    testSession.switchState(.ofAbortion())
    testHandler.clear()
  }

  /// IH803：只存在於外部主層的詞，打出讀音就要能組出來（規格 EL15）。
  @Test
  func test_IH803_MainTierReachableWhileTyping() throws {
    guard let testHandler, let testSession else {
      struct MissingTestFixture: Error {}
      Issue.record("testHandler and testSession at least one of them is nil.")
      throw MissingTestFixture()
    }
    // ㄕㄨˋ-ㄍㄨㄛˇ 在原廠詞庫內沒有這個值，只有外部主層提供。
    let restore = try prepareExternalLexicon(zhuyin: [
      (readingKey: "ㄕㄨˋ-ㄍㄨㄛˇ", value: "樹粿", score: -1.0, tier: .main),
    ])
    defer { restore() }
    typeSentence("gj4eji3")
    #expect(testHandler.assembler.assembledSentence.values.contains("樹粿"))
    testSession.switchState(.ofAbortion())
    testHandler.clear()
  }
}
