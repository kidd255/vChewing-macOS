// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Homa
import Shared
import Testing

import HomaSharedTestComponents
@testable import LangModelAssembly
@testable import Typewriter

// MARK: - 中文長期選字學習（子專案 F）

extension InputHandlerTests {
  static let chinesePhraseLearningVocabulary = """
  ㄢˋ-ㄐㄧㄢˋ 案件 -4.624
  ㄢˋ-ㄐㄧㄢˋ 按鍵 -5.174
  ㄢˋ 案 -5.0
  ㄢˋ 按 -5.2
  ㄐㄧㄢˋ 件 -5.0
  ㄐㄧㄢˋ 鍵 -5.5
  ㄨㄛˇ 我 -1
  ㄋㄧˇ 你 -1
  ㄋㄧˇ 妳 -3
  """

  /// 測試環境：記憶體學習資料庫、開啟選字記憶開關、純注音大千排列，補上測試詞庫沒有的字詞。
  fileprivate func prepareChinesePhraseLearningHandler(
    _ vocabulary: String = InputHandlerTests.chinesePhraseLearningVocabulary
  ) throws -> (handler: MockInputHandler, session: MockSession, restore: () -> ()) {
    guard let testHandler, let testSession else {
      struct MissingTestFixture: Error {}
      Issue.record("testHandler and testSession at least one of them is nil.")
      throw MissingTestFixture()
    }
    let originalPOM = testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel
    let originalMixed = testHandler.prefs.mixedAlphanumericalEnabled
    let originalSCPC = testHandler.prefs.useSCPCTypingMode
    let originalRearCursor = testHandler.prefs.useRearCursorMode
    let originalETenDOS = testHandler.prefs.enforceETenDOSCandidateSequence
    let originalCursorPlacement = testHandler.prefs.cursorPlacementAfterSelectingCandidate
    let originalMitigation = testSession.clientMitigationLevel
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
    testHandler.prefs.mixedAlphanumericalEnabled = false
    testHandler.prefs.useSCPCTypingMode = false
    testHandler.prefs.useRearCursorMode = false
    testHandler.prefs.enforceETenDOSCandidateSequence = false
    // 選字後游標前進到新段落之後：溢出與重打的測試都假設在組字區尾端選字後，游標仍停在尾端。
    testHandler.prefs.cursorPlacementAfterSelectingCandidate = 1
    testHandler.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
    testHandler.composer.ensureParser(arrange: .ofDachen)
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    clearTestPOM()
    let cleanupGrams = injectTemporaryGrams(testHandler, vocabulary)
    testSession.switchState(.ofAbortion())
    testSession.resetInputHandler(forceComposerCleanup: true)
    let restore = {
      testSession.switchState(.ofAbortion())
      testHandler.clear()
      cleanupGrams()
      self.clearTestPOM()
      LMAssembly.LMInstantiator.closeLearningDatabase()
      testSession.clientMitigationLevel = originalMitigation
      testSession.clientBundleIdentifier = ""
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = originalPOM
      testHandler.prefs.mixedAlphanumericalEnabled = originalMixed
      testHandler.prefs.useSCPCTypingMode = originalSCPC
      testHandler.prefs.useRearCursorMode = originalRearCursor
      testHandler.prefs.enforceETenDOSCandidateSequence = originalETenDOS
      testHandler.prefs.cursorPlacementAfterSelectingCandidate = originalCursorPlacement
    }
    return (testHandler, testSession, restore)
  }

  /// 按 ↓ 開啟候選窗並選取指定字詞（等同使用者在候選窗手動選字）。
  fileprivate func selectCandidate(
    _ value: String, handler testHandler: MockInputHandler, session testSession: MockSession
  ) throws {
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent))
    let index = try #require(testSession.state.candidates.firstIndex { $0.value == value })
    testSession.candidatePairSelectionConfirmed(at: index)
  }

  fileprivate func pressEnter(_ testHandler: MockInputHandler) {
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
  }

  fileprivate func learnedValues(_ reading: String, scope: String = "") -> [String] {
    LMAssembly.LMInstantiator.learningDB?.chinesePhraseUsages(reading: reading, scope: scope).map(\.value) ?? []
  }

  /// 選過「按鍵」並送出後，清掉 8 天的選字記憶，再打一次仍是「按鍵」。
  @Test
  func test_IH_ChinesePhraseLearning_SelectionPersistsWithoutPOM() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "案件")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    #expect(testSession.state.displayedText == "按鍵")
    pressEnter(testHandler)
    #expect(testSession.recentCommissions.last == "按鍵")
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ") == ["按鍵"])
    clearTestPOM() // 之後的結果只能來自長期學習。
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "按鍵")
  }

  /// 選字後不必先送出整句，下一個相同讀音就能取得新排序。
  @Test
  func testSelectionRequeriesFollowingOccurrenceInSameComposition() throws {
    let (handler, session, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    typeSentence("04ru04")
    try selectCandidate("按鍵", handler: handler, session: session)
    clearTestPOM()
    typeSentence("04ru04")
    #expect(handler.assembler.assembledSentence.values == ["按鍵", "按鍵"])
    #expect(handler.assembler.assembledSentence.map(\.isExplicit) == [true, false])
    pressEnter(handler)
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    #expect(db.chinesePhraseUsages(reading: "ㄢˋ-ㄐㄧㄢˋ", scope: "").map(\.userCount) == [1])
  }

  /// 前面有其他字時一樣生效（原本只在組字區開頭生效的匯入記憶做不到）。
  @Test
  func test_IH_ChinesePhraseLearning_AppliesAfterPrecedingText() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    typeSentence("04ru04")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    pressEnter(testHandler)
    clearTestPOM()
    typeSentence("ji3")
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "我按鍵")
  }

  /// 選回原本的詞即換回。
  @Test
  func test_IH_ChinesePhraseLearning_SelectingBackRestoresOriginal() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    typeSentence("04ru04")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    pressEnter(testHandler)
    clearTestPOM()
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "按鍵")
    try selectCandidate("案件", handler: testHandler, session: testSession)
    pressEnter(testHandler)
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ") == ["案件", "按鍵"]) // 各選一次，較新者優先。
    clearTestPOM()
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "案件")
  }

  /// 由真實候選窗流程選取只在隱藏層的詞。預覽與放棄不計次，遞交後重開資料庫仍生效。
  @Test
  func testHiddenSelectionPersistsOnce() throws {
    let (handler, session, restore) = try prepareChinesePhraseLearningHandler()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let url = folder.appendingPathComponent("vChewing_user-learning.sqlite")
    defer {
      restore()
      try? FileManager.default.removeItem(at: folder)
    }
    let keys = ["ㄢˋ", "ㄐㄧㄢˋ"]
    let reading = keys.joined(separator: "-")
    let unload = try prepareExternalLexicon(zhuyin: [
      (readingKey: reading, value: "暗鍵", score: -12, tier: .hidden),
    ])
    defer { unload() }
    typealias LM = LMAssembly.LMInstantiator
    LM.openLearningDatabase(at: url)
    session.clientBundleIdentifier = "test.editor"
    typeSentence("04ru04")
    #expect(session.state.displayedText == "案件")
    handler.consolidateNode(candidate: (keys, "暗鍵"), skipObservation: true)
    session.switchState(.ofAbortion())
    #expect(learnedValues(reading).isEmpty)
    typeSentence("04ru04")
    try selectCandidate("暗鍵", handler: handler, session: session)
    #expect(session.state.displayedText == "暗鍵")
    pressEnter(handler)
    clearTestPOM()
    LM.closeLearningDatabase()
    LM.openLearningDatabase(at: url)
    let db = try #require(LM.learningDB)
    let rows = db.chinesePhraseUsages(reading: reading, scope: "")
    #expect(rows.map(\.value) == ["暗鍵"])
    #expect(rows.map(\.userCount) == [1])
    #expect(rows.first?.source == .hidden)
    #expect(db.chinesePhraseUsages(reading: reading, scope: "test.editor").isEmpty)
    typeSentence("04ru04")
    #expect(session.state.displayedText == "暗鍵")
  }

  /// 只有隱藏層收錄這一對讀音的完整詞。候選窗仍能選詞，預覽不應提前加入組字器。
  @Test
  func testHiddenOnlySpanCanBeSelectedWithoutBaseWord() throws {
    let (handler, session, restore) = try prepareChinesePhraseLearningHandler("ㄢˋ 案 -1\nㄐㄧㄢˋ 件 -1")
    defer { restore() }
    let keys = ["ㄢˋ", "ㄐㄧㄢˋ"]
    let reading = keys.joined(separator: "-")
    // 在組字途中載入詞庫。既有節點尚無這兩音合成的詞。
    typeSentence("04ru04")
    try #require(handler.assembler.assembledSentence.values == ["案", "件"])
    let unload = try prepareExternalLexicon(zhuyin: [
      (readingKey: reading, value: "暗鍵", score: -7, tier: .hidden),
    ])
    defer { unload() }
    #expect(handler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent))
    let index = try #require(session.state.candidates.firstIndex { $0.value == "暗鍵" })
    session.state.highlightedCandidateIndex = index
    handler.previewCurrentCandidateAtCompositionBuffer()
    #expect(session.state.displayTextSegments.joined() == "暗鍵")
    #expect(handler.assembler.assembledSentence.values == ["案", "件"])
    #expect(handler.assembler.fetchCandidates().allSatisfy { $0.pair.value != "暗鍵" })
    // MockSession 沒有候選窗控制器，直接執行取消選字的狀態轉換。
    session.switchState(handler.generateStateOfInputting())
    #expect(session.state.displayedText == "案件")
    #expect(learnedValues(reading).isEmpty)
    try selectCandidate("暗鍵", handler: handler, session: session)
    #expect(session.state.displayedText == "暗鍵")
    pressEnter(handler)
    #expect(session.recentCommissions.last == "暗鍵")
    #expect(learnedValues(reading) == ["暗鍵"])
    clearTestPOM()
    typeSentence("04ru04")
    #expect(handler.assembler.assembledSentence.values == ["暗鍵"])
  }

  /// 兩種游標方向都要能針對尚未採用的替代讀音提供隱藏候選。
  @Test
  func testHiddenOnlyAlternativeAtEitherCursor() throws {
    let (handler, _, restore) = try prepareChinesePhraseLearningHandler("")
    let previousAssembler = handler.assembler
    defer {
      handler.assembler = previousAssembler
      restore()
    }
    let unload = try prepareExternalLexicon(zhuyin: [
      (readingKey: "ㄢˋ-ㄐㄧㄢˋ", value: "暗鍵", score: -8, tier: .hidden),
      (readingKey: "ㄢ-ㄐㄧㄢ", value: "暗鍵", score: -9, tier: .hidden),
    ])
    defer { unload() }
    let singles = ["ㄨㄛˇ": "我", "ㄢ": "安", "ㄐㄧㄢ": "間", "ㄋㄧˇ": "你"]
    for rear in [false, true] {
      handler.prefs.useRearCursorMode = rear
      let assembler = Homa.Assembler { keys in
        guard keys.count == 1, let value = singles[keys[0].first] else { return [] }
        return [.init(keyArray: [keys[0].first], current: value, probability: -2)]
      }
      handler.assembler = assembler
      try assembler.insertKeys([
        .singleKey("ㄨㄛˇ"), .multipleKeys(["ㄢ", "ㄢˋ"]), .multipleKeys(["ㄐㄧㄢ", "ㄐㄧㄢˋ"]), .singleKey("ㄋㄧˇ"),
      ])
      assembler.cursor = rear ? 1 : 3
      let hidden = handler.generateArrayOfCandidates().filter { $0.value == "暗鍵" }
      #expect(hidden.map(\.keyArray) == [["ㄢˋ", "ㄐㄧㄢˋ"], ["ㄢ", "ㄐㄧㄢ"]])
      let candidate = try #require(hidden.first { $0.keyArray == ["ㄢˋ", "ㄐㄧㄢˋ"] })
      handler.consolidateNode(candidate: candidate, skipObservation: true, explicitlyChosen: true)
      #expect(assembler.assembledSentence.values == ["我", "暗鍵", "你"])
      #expect(assembler.actualKeys == ["ㄨㄛˇ", "ㄢˋ", "ㄐㄧㄢˋ", "ㄋㄧˇ"])
    }
  }

  /// 組句採用的未學隱藏代表和其餘隱藏詞同列於候選清單尾端，保留同讀音的單字在前。
  @Test
  func testHiddenRepresentativeAppearsOnceAfterOrdinaryCandidates() throws {
    let (handler, _, restore) = try prepareChinesePhraseLearningHandler("")
    let previousAssembler = handler.assembler
    defer {
      handler.assembler = previousAssembler
      restore()
    }
    let unload = try prepareExternalLexicon(zhuyin: [
      (readingKey: "ㄢˋ-ㄐㄧㄢˋ", value: "暗鍵", score: -3, tier: .hidden),
      (readingKey: "ㄢˋ-ㄐㄧㄢˋ", value: "按鍵", score: -4, tier: .hidden),
      (readingKey: "ㄢˋ", value: "暗", score: -8, tier: .hidden),
    ])
    defer { unload() }
    let assembler = Homa.Assembler { keys in
      let readings = keys.map(\.first)
      if readings == ["ㄐㄧㄢˋ"] {
        return [.init(keyArray: readings, current: "件", probability: -5)]
      }
      let value = readings.count == 1 ? "暗" : "暗鍵"
      return [.init(keyArray: readings, current: value, probability: -3, origin: .hidden)]
    }
    handler.assembler = assembler
    try assembler.insertKey("ㄢˋ")
    #expect(handler.generateArrayOfCandidates().map(\.value) == ["暗"])
    try assembler.insertKey("ㄐㄧㄢˋ")
    let candidates = handler.generateArrayOfCandidates(fixOrder: false).map(\.value)
    #expect(candidates.first == "件")
    #expect(Array(candidates.suffix(2)) == ["暗鍵", "按鍵"])
    #expect(candidates.filter { $0 == "暗鍵" }.count == 1)
  }

  /// 本機有隨附繁中詞庫時，以實際詞庫的詞條重播大千按鍵。CI 未附第三方資料時另有合成測試。
  @Test
  func testBundledLexiconKeepsChayiShi() throws {
    typealias LM = LMAssembly.LMInstantiator
    guard let url = LM.externalLexiconBundledURL(fileName: "vChewing_external-lexicon-cht.sqlite") else { return }
    let (handler, session, restore) = try prepareChinesePhraseLearningHandler("")
    let originalExternal = handler.prefs.externalLexiconEnabled
    defer {
      LM.unloadExternalLexicon()
      handler.prefs.externalLexiconEnabled = originalExternal
      restore()
    }
    try #require(LM.loadExternalLexicon(path: url.path, expectedMode: LM.ExternalLexiconModeToken.cht))
    handler.prefs.externalLexiconEnabled = true
    handler.currentLM.syncPrefs()
    let keys = ["ㄧˋ", "ㄕˋ"]
    #expect(handler.currentLM.mainExternalUnigramsFor(keyChain: "ㄧˋ-ㄕˋ", keyArray: keys)
      .contains { $0.current == "意識" })
    let imported = handler.currentLM.importChinesePhraseUsages([.init(keyArray: keys, value: "意識", userCount: 999)])
    try #require(imported == 1)
    let learned = try #require(handler.currentLM.unigramsFor(keyArray: keys).first)
    #expect(learned.current == "意識")
    #expect(learned.selection?.count == 999)
    for mixed in [false, true] {
      handler.prefs.mixedAlphanumericalEnabled = mixed
      session.resetInputHandler(forceComposerCleanup: true)
      typeSentence("t8 u4")
      #expect(session.state.displayedText == "差異")
      typeSentence("g4")
      #expect(session.state.displayedText == "差異是")
      var suggestion = LMAssembly.OverrideSuggestion()
      suggestion.forceHighScoreOverride = true
      suggestion.candidates = [(["ㄕˋ"], "意識", 0, nil)]
      suggestion.overrideCursor = 2
      handler.currentLM.lxPerceptor.testInjectedSuggestion = suggestion
      handler.retrievePOMSuggestions(apply: true)
      #expect(handler.assembler.assembledSentence.values == ["差異", "是"])
      pressEnter(handler)
      #expect(session.recentCommissions.last == "差異是")
    }
  }

  /// 未確認的預覽不學。選定詞後即記錄，取消後續輸入不重複計次。
  @Test
  func test_IH_ChinesePhraseLearning_OnlyConfirmedSelectionLearnsImmediately() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    typeSentence("04ru04")
    testHandler.consolidateNode(candidate: (["ㄢˋ", "ㄐㄧㄢˋ"], "按鍵"), skipObservation: true)
    testSession.switchState(.ofAbortion())
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ").isEmpty)
    typeSentence("04ru04")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ") == ["按鍵"])
    testSession.switchState(.ofAbortion())
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    #expect(db.chinesePhraseUsages(reading: "ㄢˋ-ㄐㄧㄢˋ", scope: "").map(\.userCount) == [1])
  }

  @Test
  func test_IH_ChinesePhraseLearning_SplitLearnsOnlyRepairedNeighbor() throws {
    let (handler, session, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    typeSentence("ji304ru04")
    try #require(handler.assembler.assembledSentence.values == ["我", "案件"])
    try selectCandidate("鍵", handler: handler, session: session)
    #expect(session.state.displayedText == "我案鍵")
    #expect(learnedValues("ㄐㄧㄢˋ") == ["鍵"])
    #expect(learnedValues("ㄢˋ") == ["案"])
    pressEnter(handler)
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ").isEmpty)
    #expect(learnedValues("ㄨㄛˇ").isEmpty)
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    #expect(db.chinesePhraseUsages(reading: "ㄢˋ", scope: "").map(\.userCount) == [1])
    #expect(db.chinesePhraseUsages(reading: "ㄐㄧㄢˋ", scope: "").map(\.userCount) == [1])
  }

  @Test
  func testSplitMissingNeighborKeepsOriginalAndLearnsAfterConfirmation() throws {
    let vocabulary = """
    ㄢˋ 案 -3
    ㄐㄧㄢˋ 件 -4
    ㄐㄧㄢˋ 鍵 -5
    ㄢˋ-ㄐㄧㄢˋ 暗件 -1
    """
    let (handler, session, restore) = try prepareChinesePhraseLearningHandler(vocabulary)
    defer { restore() }
    typeSentence("04ru04")
    try #require(session.state.displayedText == "暗件")
    #expect(handler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent))
    let index = try #require(session.state.candidates.firstIndex { $0.value == "鍵" })
    session.state.highlightedCandidateIndex = index
    handler.previewCurrentCandidateAtCompositionBuffer()
    #expect(session.state.displayTextSegments.joined() == "暗鍵")
    #expect(learnedValues("ㄢˋ").isEmpty)
    #expect(handler.assembler.assembledSentence.values == ["暗件"])
    session.candidatePairSelectionConfirmed(at: index)
    #expect(session.state.displayedText == "暗鍵")
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    let rows = db.chinesePhraseUsages(reading: "ㄢˋ", scope: "")
    #expect(rows.map(\.value) == ["暗"])
    #expect(rows.first?.source == .supplemental)
    pressEnter(handler)
    clearTestPOM()
    typeSentence("04")
    #expect(session.state.displayedText == "暗")
  }

  @Test
  func testRepeatedReadingsChooseOnlyDisplayedSpan() throws {
    let (handler, session, restore) = try prepareChinesePhraseLearningHandler("""
    ㄇㄚ 嗎 -1
    ㄇㄚ-ㄇㄚ 媽媽 -2
    ㄇㄚ-ㄇㄚ 麻麻 -3
    """)
    defer { restore() }
    handler.prefs.useRearCursorMode = true
    typeSentence("a8 a8 a8 ")
    try #require(handler.assembler.assembledSentence.values == ["媽媽", "嗎"])
    handler.assembler.cursor = 1
    session.switchState(handler.generateStateOfCandidates())
    let index = try #require(session.state.candidates.firstIndex { $0.value == "麻麻" })
    session.state.highlightedCandidateIndex = index
    handler.previewCurrentCandidateAtCompositionBuffer()
    #expect(session.state.displayTextSegments.joined() == "媽麻麻")
    #expect(handler.assembler.assembledSentence.values == ["媽媽", "嗎"])
    session.candidatePairSelectionConfirmed(at: index)
    #expect(handler.assembler.assembledSentence.values == ["媽", "麻麻"])
    #expect(handler.assembler.automaticRange(at: 2) == nil)
    #expect(learnedValues("ㄇㄚ-ㄇㄚ") == ["麻麻"])
  }

  /// 單字也學（ㄋㄧˇ 選「妳」）。
  @Test
  func test_IH_ChinesePhraseLearning_SingleCharacterIsLearned() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    typeSentence("su3")
    #expect(testSession.state.displayedText == "你")
    try selectCandidate("妳", handler: testHandler, session: testSession)
    pressEnter(testHandler)
    clearTestPOM()
    typeSentence("su3")
    #expect(testSession.state.displayedText == "妳")
  }

  /// Review Focus：選字時被鞏固的鄰字（我）不算手動選字。
  @Test
  func test_IH_ChinesePhraseLearning_ConsolidatedNeighborsAreNotCounted() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    typeSentence("ji3")
    typeSentence("04ru04")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    pressEnter(testHandler)
    #expect(testSession.recentCommissions.last == "我按鍵")
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ") == ["按鍵"])
    #expect(learnedValues("ㄨㄛˇ").isEmpty)
  }

  /// 學過的詞未手動選而被送出時只更新時間、不加次數。
  @Test
  func test_IH_ChinesePhraseLearning_CommitRefreshesUsageTime() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    db.importChinesePhraseUsages([(reading: "ㄢˋ-ㄐㄧㄢˋ", value: "按鍵", count: 3)], now: 1_000)
    LMAssembly.LMInstantiator.mtxChinesePhraseLearningGeneration.value &+= 1
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "按鍵")
    pressEnter(testHandler)
    let usage = try #require(db.chinesePhraseUsages(reading: "ㄢˋ-ㄐㄧㄢˋ", scope: "").first)
    #expect(usage.value == "按鍵")
    #expect(usage.userCount == 3)
    #expect(usage.updateTime > 1_000)
  }

  /// F-7：與 POM 依前後文的建議衝突時，POM 優先；清掉 POM 後長期學習照舊。
  @Test
  func test_IH_ChinesePhraseLearning_POMWinsOnContextConflict() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    db.importChinesePhraseUsages([(reading: "ㄢˋ-ㄐㄧㄢˋ", value: "按鍵", count: 5)], now: Date().timeIntervalSince1970)
    LMAssembly.LMInstantiator.mtxChinesePhraseLearningGeneration.value &+= 1
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "按鍵")
    testSession.switchState(.ofAbortion())
    testHandler.currentLM.memorizePerception(
      (ngramKey: "()&(ㄨㄛˇ,我)&(ㄢˋ-ㄐㄧㄢˋ,按鍵)", candidate: "案件"),
      timestamp: Date().timeIntervalSince1970,
      saveCallback: {}
    )
    typeSentence("ji3")
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "我案件")
    testSession.switchState(.ofAbortion())
    clearTestPOM()
    typeSentence("ji3")
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "我按鍵")
  }

  /// 連續輸入支援使用者設定的詞長，不應在第七個音節截斷精確匹配。
  @Test
  func testExactMatchUpToConfiguredLength() throws {
    let (handler, _, restore) = try prepareChinesePhraseLearningHandler("""
    ㄇㄚ 嗎 -1
    ㄇㄚ-ㄇㄚ-ㄇㄚ-ㄇㄚ-ㄇㄚ-ㄇㄚ-ㄇㄚ 媽媽媽媽媽媽媽 -12
    """)
    defer { restore() }
    handler.assembler.maxSegLength = 7
    typeSentence(String(repeating: "a8 ", count: 7))
    #expect(handler.assembler.assembledSentence.values == ["媽媽媽媽媽媽媽"])
  }

  /// 組字區太長被擠出時，已計次的手選詞不重複學習。
  @Test
  func test_IH_ChinesePhraseLearning_OverflowCommitLearnsPushedOutSelection() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    testSession.clientMitigationLevel = 2 // 啟用組字區寬度限制。
    typeSentence("04ru04")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    (0 ..< compositorWidthLimit).forEach { _ in typeSentence("su3") }
    #expect(testSession.recentCommissions.joined().hasPrefix("按"))
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ") == ["按鍵"])
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    #expect(db.chinesePhraseUsages(reading: "ㄢˋ-ㄐㄧㄢˋ", scope: "").map(\.userCount) == [1])
  }

  /// 系統驗證對話框內不學；關閉選字記憶開關時也不學。
  @Test
  func test_IH_ChinesePhraseLearning_SecurityAgentAndDisabledSwitchDoNotLearn() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    testSession.clientBundleIdentifier = "com.apple.SecurityAgent"
    typeSentence("04ru04")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    pressEnter(testHandler)
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ").isEmpty)
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ", scope: "com.apple.SecurityAgent").isEmpty)

    testSession.clientBundleIdentifier = ""
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = false
    typeSentence("04ru04")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    pressEnter(testHandler)
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ").isEmpty)
  }

  /// 規格 §6.2：同讀音最高分為 0 時，提升後略大於 0，組字與候選排序仍照常。
  @Test
  func test_IH_ChinesePhraseLearning_LiftAboveZeroTopStillAssembles() throws {
    let vocabulary = """
    ㄢˋ-ㄐㄧㄢˋ 案件 0
    ㄢˋ-ㄐㄧㄢˋ 按鍵 -5.174
    ㄢˋ 案 -5.0
    ㄐㄧㄢˋ 件 -5.0
    """
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler(vocabulary)
    defer { restore() }
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "案件")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    pressEnter(testHandler)
    clearTestPOM()
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "按鍵")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent))
    #expect(testSession.state.candidates.first?.value == "按鍵")
  }

  /// Tab 輪替只固定節點，不算候選窗手動選字。
  @Test
  func test_IH_ChinesePhraseLearning_TabRevolveIsNotCounted() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    let originalAutoCompletion = testHandler.prefs.autoCompletionEnabled
    testHandler.prefs.autoCompletionEnabled = false // Tab 為輪替候選。
    defer {
      testHandler.prefs.autoCompletionEnabled = originalAutoCompletion
      restore()
    }
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "案件")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataTab.asEvent))
    #expect(testSession.state.displayedText != "案件") // 已輪替到別的候選。
    pressEnter(testHandler)
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ").isEmpty)
  }

  /// 在替代文字列（↑）手動套用拆分類時，其中文部分算一次手動選字。
  /// 之後打同樣的鍵時自動重新套用記住的解讀（`applyRememberedAlternativeIfAny`）不算，送出時不加次數。
  @Test
  func test_IH_ChinesePhraseLearning_RememberedAlternativeReapplyIsNotCounted() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    let restoreAlternatives = prepareAlternativesEnvironment() // 混輸、英文詞頻、記憶體學習資料庫。
    let originalPOM = testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true // 長期學習跟隨此開關。
    clearTestPOM()
    defer {
      testSession.switchState(.ofAbortion())
      clearTestPOM()
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = originalPOM
      restoreAlternatives()
    }
    let expectedTop = try #require(testHandler.currentLM.unigramsFor(keyArray: ["ㄧˋ"]).first?.current)
    #expect(LMAssembly.LMInstantiator.isLearnableChinesePhrase(keyArray: ["ㄧˋ"], value: expectedTop))
    // ↑ 後手動套用 split:1（ㄐㄧˋ → 字母 r＋ㄧˋ 的首選），送出：中文部分記一次。
    typeSentence("ru4")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.split(1))
    #expect(testHandler.assembler.actualKeys == ["r", "ㄧˋ"])
    pressEnter(testHandler)
    #expect(testSession.recentCommissions.last == "r" + expectedTop)
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    #expect(db.chinesePhraseUsages(reading: "ㄧˋ", scope: "").map(\.value) == [expectedTop])
    #expect(db.chinesePhraseUsages(reading: "ㄧˋ", scope: "").first?.userCount == 1)
    // 再打一次：記住的解讀在音節入格時自動套用，送出時只更新時間、次數仍為 1。
    typeSentence("ru4")
    #expect(testHandler.assembler.actualKeys == ["r", "ㄧˋ"])
    pressEnter(testHandler)
    #expect(testSession.recentCommissions.last == "r" + expectedTop)
    #expect(db.chinesePhraseUsages(reading: "ㄧˋ", scope: "").map(\.value) == [expectedTop])
    #expect(db.chinesePhraseUsages(reading: "ㄧˋ", scope: "").first?.userCount == 1)
  }

  /// 同一句的兩個「妳」都帶有 explicit 標記，只有第二個來自選字窗。
  @Test
  func test_IH_ChinesePhraseLearning_TabAndManualSameWordCountOnce() throws {
    let (handler, session, restore) = try prepareChinesePhraseLearningHandler()
    let originalAutoCompletion = handler.prefs.autoCompletionEnabled
    handler.prefs.autoCompletionEnabled = false
    defer {
      handler.prefs.autoCompletionEnabled = originalAutoCompletion
      restore()
    }
    typeSentence("su3")
    #expect(handler.triageInput(event: KBEvent.KeyEventData.dataTab.asEvent))
    #expect(session.state.displayedText == "妳")
    typeSentence("su3")
    try selectCandidate("妳", handler: handler, session: session)
    #expect(handler.assembler.assembledSentence.map(\.isExplicit) == [true, true])
    pressEnter(handler)
    #expect(session.recentCommissions.last == "妳妳")
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    #expect(db.chinesePhraseUsages(reading: "ㄋㄧˇ", scope: "").map(\.userCount) == [1])
  }

  /// 在手選節點前插入讀音後預覽候選，保留原節點的手選紀錄。
  @Test
  func test_IH_ChinesePhraseLearning_ManualSelectionsSurviveInsertionAndPreview() throws {
    let (handler, session, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    typeSentence("su3")
    try selectCandidate("妳", handler: handler, session: session)
    #expect(handler.triageInput(event: KBEvent.KeyEventData.dataArrowHome.asEvent))
    typeSentence("su3")
    #expect(handler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent))
    let index = try #require(session.state.candidates.firstIndex { $0.value == "妳" })
    session.state.highlightedCandidateIndex = index
    handler.previewCurrentCandidateAtCompositionBuffer()
    session.candidatePairSelectionConfirmed(at: index)
    pressEnter(handler)
    #expect(session.recentCommissions.last == "妳妳")
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    #expect(db.chinesePhraseUsages(reading: "ㄋㄧˇ", scope: "").map(\.userCount) == [2])
  }
}
