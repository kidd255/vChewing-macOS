// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Homa
import LearningDBKit
import Shared
import Tekkon
import Testing

@testable import LangModelAssembly
@testable import Typewriter

// MARK: - 替代文字列（↑）

extension InputHandlerTests {
  static let dataArrowUp = KBEvent.KeyEventData(
    chars: KBEvent.SpecialKey.upArrow.unicodeScalar.description,
    keyCode: KeyCode.kUpArrow.rawValue
  )
  static let dataEscape = KBEvent.KeyEventData(
    chars: "\u{1B}",
    keyCode: KeyCode.kEscape.rawValue
  )

  /// 開啟混輸與英文詞頻功能、使用記憶體學習資料庫；回傳還原 closure。
  /// - Remark: 這裡刻意關閉注音提示框偏好，因為此環境底下的既有測試斷言的是
  ///   「替代文字預覽」「自動完成」等既有機制原原本本產生的 tooltip 內容，
  ///   與注音提示框（一個獨立、可關閉的顯示功能）無關；需要驗證注音提示框行為的測試
  ///   請改用 `prepareSpellingHintEnvironment()`（見 InputHandlerTests_Cases9.swift）。
  func prepareAlternativesEnvironment() -> () -> () {
    guard let testHandler else { return {} }
    let originalMixed = testHandler.prefs.mixedAlphanumericalEnabled
    let originalLexicon = testHandler.prefs.englishLexiconDetectionEnabled
    let originalPreview = testHandler.prefs.showAlternativesOnCursorMove
    let originalPOM = testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel
    let originalSpellingHint = testHandler.prefs.spellingHintEnabled
    testHandler.prefs.mixedAlphanumericalEnabled = true
    testHandler.prefs.englishLexiconDetectionEnabled = true
    testHandler.prefs.showAlternativesOnCursorMove = true
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = false
    testHandler.prefs.spellingHintEnabled = false
    testHandler.composer.ensureParser(arrange: .ofDachen)
    testHandler.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
    LMAssembly.LMInstantiator.loadEnglishWordsData()
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    testHandler.currentLM.setOptions { $0.isEnglishWordsEnabled = true }
    return {
      testHandler.prefs.mixedAlphanumericalEnabled = originalMixed
      testHandler.prefs.englishLexiconDetectionEnabled = originalLexicon
      testHandler.prefs.showAlternativesOnCursorMove = originalPreview
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = originalPOM
      testHandler.prefs.spellingHintEnabled = originalSpellingHint
      LMAssembly.LMInstantiator.closeLearningDatabase()
      LMAssembly.LMInstantiator.clearAlternativeLiterals()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }
  }

  // MARK: A) 狀態與偏好基礎

  @Test
  func test_IH601_AlternativesStateFlagsAndPreferenceDefault() throws {
    guard let testHandler else {
      Issue.record("Test handler is nil.")
      return
    }
    let target = AlternativeTarget(keyOffset: 0, keyCount: 1, segmentIndex: 0)
    var state = IMEState.ofAlternatives(
      candidates: [(["ㄕㄨˋ"], "ㄕㄨˋ"), (["ㄕㄨˋ"], "gj4")],
      displayTextSegments: ["數"],
      cursor: 0,
      target: target
    )
    state.data.alternativeTokens = ["bopomofo", "raw-keys"]
    #expect(state.type == .ofAlternatives)
    #expect(state.isCandidateContainer)
    #expect(state.hasComposition)
    #expect(state.data.alternativeTarget == target)
    #expect(state.data.alternativeTokens.count == 2)
    #expect(state.candidates.count == 2)
    // 空清單不算候選容器。
    let empty = IMEState.ofAlternatives(
      candidates: [], displayTextSegments: ["數"], cursor: 0, target: target
    )
    #expect(!empty.isCandidateContainer)
    // 偏好預設值為 true。
    UserDef.resetAll()
    #expect(testHandler.prefs.showAlternativesOnCursorMove == true)
    #expect(UserDef.kShowAlternativesOnCursorMove.metaData?.shortTitle?.contains("kShowAlternativesOnCursorMove") == true)
  }

  // MARK: B) 被動預覽與 ↑ 開啟

  /// #42 對應：`gj4`（ㄕㄨˋ）← 之後，tooltip 列出注音文／字母＋調號／原始鍵；↑ 進入 .ofAlternatives。
  @Test
  func test_IH602_PreviewAppearsAfterCursorMovesBeforeSyllable() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    typeSentence("gj4")
    #expect(testSession.state.type == .ofInputting)
    #expect(testSession.state.tooltip.isEmpty) // 游標在尾端：無目標。
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    #expect(testSession.state.type == .ofInputting)
    let tooltip = testSession.state.tooltip
    #expect(tooltip.contains("ㄕㄨˋ"))
    #expect(tooltip.contains("gjˋ"))
    #expect(tooltip.contains("gj4"))
    #expect(tooltip.contains("↑"))
    #expect(testSession.state.data.alternativeTarget == .init(keyOffset: 0, keyCount: 1, segmentIndex: 0))
    // 清單本體。
    let target = try #require(testHandler.alternativeTarget(atCursor: 0))
    let items = testHandler.alternativeItems(for: target)
    #expect(items.first?.display == "ㄕㄨˋ")
    #expect(items.first?.token == AlternativeToken.bopomofo)
    #expect(items.last?.display == "gj4")
    #expect(items.last?.token == AlternativeToken.rawKeys)
    #expect(items.contains(.init(display: "gjˋ", token: AlternativeToken.lettersTone)))
    // 拆分類：g＋ㄨˋ 的首選（測試詞庫若無 ㄨˋ 則不列）。
    let splitItems = items.filter { AlternativeToken.splitLength(of: $0.token) != nil }
    if let expected = testHandler.currentLM.unigramsFor(keyArray: ["ㄨˋ"]).first?.current,
       testHandler.currentLM.isRealSyllableReading("ㄨˋ") {
      #expect(splitItems.map(\.display) == ["g" + expected])
    } else {
      #expect(splitItems.isEmpty)
    }
    #expect(!items.map(\.display).contains(generateDisplayedText()))
    // ↑ → 聚焦層。
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofAlternatives)
    #expect(testSession.state.candidates.map(\.value) == items.map(\.display))
    #expect(testSession.state.data.alternativeTokens == items.map(\.token))
    #expect(testSession.state.highlightedCandidateIndex == 0)
    #expect(testSession.state.displayedText == generateDisplayedText())
  }

  /// 聚焦層按鍵：← → 移動高亮；Esc／↑ 回輸入狀態；↓ 改開一般選字窗；可列印字元回輸入狀態並照常處理。
  @Test
  func test_IH603_AlternativesStateKeyHandling() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    typeSentence("gj4")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofAlternatives)
    let count = testSession.state.candidates.count
    #expect(count >= 3)
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowRight.asEvent)
    #expect(testSession.state.highlightedCandidateIndex == 1)
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    #expect(testSession.state.highlightedCandidateIndex == 0)
    var errorCodes: [String] = []
    testHandler.errorCallback = { errorCodes.append($0) }
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent) // 已在最前：錯誤音。
    #expect(errorCodes.contains("ALT-EDGE"))
    // Esc 回輸入狀態、組字區不變、游標不變。
    _ = testHandler.triageInput(event: Self.dataEscape.asEvent)
    #expect(testSession.state.type == .ofInputting)
    #expect(generateDisplayedText().count == 1)
    #expect(testHandler.assembler.cursor == 0)
    // ↑ 開、↑ 關。
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofAlternatives)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofInputting)
    // ↓ 改開一般選字窗（候選含測試詞庫的 ㄕㄨˋ 候選）。
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent)
    #expect(testSession.state.type == .ofCandidates)
    #expect(testSession.state.candidates.contains { $0.keyArray == ["ㄕㄨˋ"] })
    testSession.switchState(.ofAbortion())
    // 可列印字元（非選字鍵；數字鍵是選字鍵）：回輸入狀態後照常輸入（`ru4` → 在游標處插入 ㄐㄧˋ）。
    typeSentence("gj4")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofAlternatives)
    typeSentence("ru4")
    #expect(testSession.state.type == .ofInputting)
    #expect(testHandler.assembler.actualKeys == ["ㄐㄧˋ", "ㄕㄨˋ"])
  }

  /// #44 對應：陰平（空白結尾）音節 `2j/␠`（ㄉㄨㄥ）：無「字母＋調號」類，原始鍵以空白結尾。
  @Test
  func test_IH604_YinpingSyllableAlternatives() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    typeSentence("2j/ ")
    #expect(testHandler.assembler.actualKeys == ["ㄉㄨㄥ"])
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    let target = try #require(testHandler.alternativeTarget(atCursor: 0))
    let items = testHandler.alternativeItems(for: target)
    #expect(items.first == .init(display: "ㄉㄨㄥ", token: AlternativeToken.bopomofo))
    #expect(items.last == .init(display: "2j/ ", token: AlternativeToken.rawKeys))
    #expect(!items.contains { $0.token == AlternativeToken.lettersTone })
    #expect(testSession.state.tooltip.contains("ㄉㄨㄥ"))
  }

  /// #45 對應：英文節點＋音節的交界（`our│意`），列出「尾字母併入音節」的合併類（r＋u4 → ㄐㄧˋ）。
  @Test
  func test_IH605_MergeAlternativesAtEnglishSyllableBoundary() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    // 直接構造組字區：英文節點 our ＋ 音節 ㄧˋ，避開 auto-split 的取捨。
    #expect(testHandler.insertEnglishSegmentIntoAssembler("our"))
    try testHandler.assembler.insertKey("ㄧˋ")
    testHandler.assembler.cursor = 1
    testSession.switchState(testHandler.generateStateOfInputting())
    let target = try #require(testHandler.alternativeTarget(atCursor: 1))
    #expect(target == .init(keyOffset: 0, keyCount: 2, segmentIndex: 1))
    let items = testHandler.alternativeItems(for: target)
    let merged = items.filter { AlternativeToken.mergeLength(of: $0.token) != nil }
    let expectedTop = try #require(testHandler.currentLM.unigramsFor(keyArray: ["ㄐㄧˋ"]).first?.current)
    #expect(merged.contains(.init(display: "ou" + expectedTop, token: AlternativeToken.merge(1))))
    // 音節自身的四類仍在合併類之前。
    #expect(items.first?.token == AlternativeToken.bopomofo)
    #expect(items.firstIndex { $0.token == AlternativeToken.rawKeys }! < items.firstIndex { $0.token == AlternativeToken.merge(1) }!)
    // 英文節點本身（游標在 0）：列注音解讀（our 無法組成單一音節 → 空清單 → 無預覽）。
    #expect(testHandler.alternativeTarget(atCursor: 0) != nil)
    #expect(testHandler.alternativeItems(for: testHandler.alternativeTarget(atCursor: 0)!).isEmpty)
    testHandler.assembler.cursor = 0
    testSession.switchState(testHandler.generateStateOfInputting())
    #expect(testSession.state.tooltip.isEmpty)
    #expect(testSession.state.data.alternativeTarget == nil)
  }

  /// 停用情境：偏好關閉時無預覽但 ↑ 仍可開；混輸關閉、逐字選字、拼音排列、緩衝區非空時皆無。
  @Test
  func test_IH606_DisabledScenarios() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    typeSentence("gj4")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    #expect(!testSession.state.tooltip.isEmpty)
    // 偏好關閉：無預覽，↑ 仍開啟。
    testHandler.prefs.showAlternativesOnCursorMove = false
    testSession.switchState(testHandler.generateStateOfInputting())
    #expect(testSession.state.tooltip.isEmpty)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofAlternatives)
    _ = testHandler.triageInput(event: Self.dataEscape.asEvent)
    testHandler.prefs.showAlternativesOnCursorMove = true
    // 混輸關閉：無目標；↑ 回退為既有行為（開啟一般選字窗）。
    testHandler.prefs.mixedAlphanumericalEnabled = false
    testSession.switchState(testHandler.generateStateOfInputting())
    #expect(testHandler.alternativeTarget(atCursor: 0) == nil)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofCandidates)
    testSession.switchState(.ofAbortion())
    testHandler.prefs.mixedAlphanumericalEnabled = true
    // 逐字選字模式。
    let originalSCPC = testHandler.prefs.useSCPCTypingMode
    testHandler.prefs.useSCPCTypingMode = true
    #expect(!testHandler.isAlternativeListAvailable)
    testHandler.prefs.useSCPCTypingMode = originalSCPC
    // 拼音排列。
    testHandler.composer.ensureParser(arrange: .ofHanyuPinyin)
    #expect(!testHandler.isAlternativeListAvailable)
    testHandler.composer.ensureParser(arrange: .ofDachen)
    // 混輸緩衝區非空。
    typeSentence("gj4")
    typeSentence("ab")
    #expect(!testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(!testHandler.isAlternativeListAvailable)
    #expect(testSession.state.tooltip == testHandler.mixedAlphanumericalBuffer)
  }

  // MARK: C) 套用與學習

  /// 在 `.ofAlternatives` 內選到指定 token 的項目並以 Enter 套用。
  func applyAlternative(token: String) throws {
    guard let testHandler, let testSession else { return }
    #expect(testSession.state.type == .ofAlternatives)
    let index = try #require(testSession.state.data.alternativeTokens.firstIndex(of: token))
    testSession.state.highlightedCandidateIndex = index
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent)
  }

  /// 字面類：`gj4` 套用「字母＋調號」→ 顯示 `gjˋ`、key 不變、節點鎖定、寫入 token；游標偏好受尊重。
  @Test
  func test_IH607_ApplyLettersToneLiteralAndLearn() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    typeSentence("gj4")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.lettersTone)
    #expect(testSession.state.type == .ofInputting)
    #expect(generateDisplayedText() == "gjˋ")
    #expect(testHandler.assembler.actualKeys == ["ㄕㄨˋ"])
    #expect(testHandler.assembler.cursor == 1) // 預設 cursorPlacementAfterSelectingCandidate == 1：游標移到新段落之後。
    #expect(testHandler.currentLM.fetchInterpretationToken(keyseq: "gj4", context: "") == AlternativeToken.lettersTone)
    // 鎖定：繼續輸入不改變已套用的字面。
    typeSentence("2j/ ")
    #expect(generateDisplayedText().hasPrefix("gjˋ"))
    #expect(testHandler.assembler.actualKeys == ["ㄕㄨˋ", "ㄉㄨㄥ"])
    // 候選窗可看到字面並切回一般候選。
    testHandler.assembler.cursor = 0
    testSession.switchState(testHandler.generateStateOfInputting())
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent)
    #expect(testSession.state.type == .ofCandidates)
    #expect(testSession.state.candidates.contains { $0.value == "gjˋ" })
    testSession.switchState(.ofAbortion())
    // 游標偏好：`cursorPlacementAfterSelectingCandidate` 0＝不動（回到套用前位置）、1＝前進、2＝復原。
    let originalPlacement = testHandler.prefs.cursorPlacementAfterSelectingCandidate
    defer { testHandler.prefs.cursorPlacementAfterSelectingCandidate = originalPlacement }
    testHandler.prefs.cursorPlacementAfterSelectingCandidate = 0
    typeSentence("gj4")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.rawKeys)
    #expect(generateDisplayedText() == "gj4")
    #expect(testHandler.assembler.cursor == 0)
  }

  /// 拆分類：`ru4`（ㄐㄧˋ）套用 `split:1` → 英文節點 r ＋ 音節 ㄧˋ 的首選。
  @Test
  func test_IH608_ApplySplitIntoLetterPrefixAndShorterSyllable() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    let expectedTop = try #require(testHandler.currentLM.unigramsFor(keyArray: ["ㄧˋ"]).first?.current)
    typeSentence("ru4")
    #expect(testHandler.assembler.actualKeys == ["ㄐㄧˋ"])
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.candidates.contains { $0.value == "r" + expectedTop })
    try applyAlternative(token: AlternativeToken.split(1))
    #expect(testSession.state.type == .ofInputting)
    #expect(testHandler.assembler.actualKeys == ["r", "ㄧˋ"])
    #expect(generateDisplayedText() == "r" + expectedTop)
    #expect(testHandler.assembler.cursor == 2)
    #expect(testHandler.currentLM.fetchInterpretationToken(keyseq: "ru4", context: "") == AlternativeToken.split(1))
  }

  /// 合併類：`our│ㄧˋ` 套用 `merge:1` → 英文節點 ou ＋ 音節 ㄐㄧˋ；keyseq 為 `ouru4`。
  @Test
  func test_IH609_ApplyMergeOfTailLetterIntoSyllable() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    let expectedTop = try #require(testHandler.currentLM.unigramsFor(keyArray: ["ㄐㄧˋ"]).first?.current)
    #expect(testHandler.insertEnglishSegmentIntoAssembler("our"))
    try testHandler.assembler.insertKey("ㄧˋ")
    testHandler.assembler.cursor = 1
    testSession.switchState(testHandler.generateStateOfInputting())
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofAlternatives)
    try applyAlternative(token: AlternativeToken.merge(1))
    #expect(testSession.state.type == .ofInputting)
    #expect(testHandler.assembler.actualKeys == ["ou", "ㄐㄧˋ"])
    #expect(generateDisplayedText() == "ou" + expectedTop)
    #expect(testHandler.currentLM.fetchInterpretationToken(keyseq: "ouru4", context: "") == AlternativeToken.merge(1))
  }

  /// 英文節點的注音解讀（`ru` → ㄐㄧ），以及 SecurityAgent 內不寫學習。
  @Test
  func test_IH610_ApplyPhoneticOnEnglishNodeAndSecurityAgentSuppression() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    let expectedTop = try #require(testHandler.currentLM.unigramsFor(keyArray: ["ㄐㄧ"]).first?.current)
    #expect(testHandler.insertEnglishSegmentIntoAssembler("ru"))
    testHandler.assembler.cursor = 0
    testSession.switchState(testHandler.generateStateOfInputting())
    #expect(testSession.state.tooltip.contains(expectedTop))
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofAlternatives)
    #expect(testSession.state.data.alternativeTokens.allSatisfy { $0 == AlternativeToken.phonetic })
    try applyAlternative(token: AlternativeToken.phonetic)
    #expect(testHandler.assembler.actualKeys == ["ㄐㄧ"])
    #expect(generateDisplayedText() == expectedTop)
    #expect(testHandler.currentLM.fetchInterpretationToken(keyseq: "ru", context: "") == AlternativeToken.phonetic)
    #expect(testHandler.currentLM.fetchInterpretationPreference(keyseq: "ru", context: "") == false)
    testSession.switchState(.ofAbortion())
    // SecurityAgent：套用成功但不寫入。
    let originalClient = testSession.clientBundleIdentifier
    defer { testSession.clientBundleIdentifier = originalClient }
    testSession.clientBundleIdentifier = "com.apple.SecurityAgent"
    typeSentence("gj4")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.bopomofo)
    #expect(generateDisplayedText() == "ㄕㄨˋ")
    #expect(testHandler.currentLM.fetchInterpretationToken(keyseq: "gj4", context: "") == nil)
  }

  // MARK: D) 打字時套用已記住的解讀

  /// 同鍵序＋同前文再出現時直接以記住的字面呈現；不同前文不套用；自動套用不重複計數。
  @Test
  func test_IH611_RememberedLiteralAppliesOnTyping() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    typeSentence("gj4")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.lettersTone)
    testSession.switchState(.ofAbortion())
    // 同前文（句首）：直接呈現 gjˋ。
    typeSentence("gj4")
    #expect(testSession.state.type == .ofInputting)
    #expect(generateDisplayedText() == "gjˋ")
    #expect(testHandler.assembler.actualKeys == ["ㄕㄨˋ"])
    #expect(testHandler.assembler.cursor == 1)
    // 自動套用不重複計數。
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    #expect(db.interpretations(keyseq: "gj4", context: "", scope: "").first?.count == 1)
    testSession.switchState(.ofAbortion())
    // 不同前文（前面有 ㄉㄨㄥ）：不套用。
    typeSentence("2j/ ")
    typeSentence("gj4")
    #expect(testHandler.assembler.actualKeys == ["ㄉㄨㄥ", "ㄕㄨˋ"])
    #expect(!generateDisplayedText().hasSuffix("gjˋ"))
    testSession.switchState(.ofAbortion())
    // 陰平（空白鍵）路徑：記住 raw-keys 後重打 `2j/␠` 直接呈現 `2j/ `。
    typeSentence("2j/ ")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.rawKeys)
    #expect(generateDisplayedText() == "2j/ ")
    testSession.switchState(.ofAbortion())
    typeSentence("2j/ ")
    #expect(generateDisplayedText() == "2j/ ")
    #expect(testHandler.assembler.actualKeys == ["ㄉㄨㄥ"])
  }

  /// 拆分與合併的記憶也會在打字時套用（auto-split 路徑）。
  @Test
  func test_IH612_RememberedSplitAndMergeApplyOnTyping() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    // 拆分：記住 ru4 → split:1。
    typeSentence("ru4")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.split(1))
    testSession.switchState(.ofAbortion())
    typeSentence("ru4")
    #expect(testHandler.assembler.actualKeys == ["r", "ㄧˋ"])
    testSession.switchState(.ofAbortion())
    // 合併：記住 our＋u4 → merge:1（keyseq ouru4），重打 ouru4 得到 ou＋ㄐㄧˋ。
    #expect(testHandler.insertEnglishSegmentIntoAssembler("our"))
    try testHandler.assembler.insertKey("ㄧˋ")
    testHandler.assembler.cursor = 1
    testSession.switchState(testHandler.generateStateOfInputting())
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.merge(1))
    #expect(testHandler.currentLM.fetchInterpretationToken(keyseq: "ouru4", context: "") == AlternativeToken.merge(1))
    testSession.switchState(.ofAbortion())
    typeSentence("ouru4")
    #expect(testHandler.assembler.actualKeys == ["ou", "ㄐㄧˋ"])
  }

  /// 同一組字區內的第二次套用，不得解除先前的釘選（字面釘選與一般候選釘選皆然）。
  @Test
  func test_IH613_SecondApplicationKeepsEarlierPins() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    // 字面釘選 gjˋ，再對後方新音節 ㄐㄧˋ 套用字面 → 前者不變。
    typeSentence("gj4")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.lettersTone)
    #expect(generateDisplayedText() == "gjˋ")
    typeSentence("ru4")
    #expect(testHandler.assembler.actualKeys == ["ㄕㄨˋ", "ㄐㄧˋ"])
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent) // 游標回到 ㄐㄧˋ 之前。
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.lettersTone)
    #expect(generateDisplayedText() == "gjˋruˋ")
    #expect(testHandler.assembler.actualKeys == ["ㄕㄨˋ", "ㄐㄧˋ"])
    testSession.switchState(.ofAbortion())
    // 第二個情境不得受第一個情境記住的解讀影響（打字時比對器會直接套用它們），故重開記憶體資料庫。
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    // 一般候選釘選：先把 ㄕㄨˋ 換成第二個候選，再對 ㄐㄧˋ 套用字面 → 前者不變。
    typeSentence("gj4")
    typeSentence("ru4")
    testHandler.assembler.cursor = 0
    testSession.switchState(testHandler.generateStateOfInputting())
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent)
    #expect(testSession.state.type == .ofCandidates)
    let candidates = testSession.state.candidates
    try #require(candidates.count >= 2)
    let chosen = candidates[1]
    testSession.candidatePairSelectionConfirmed(at: 1)
    #expect(testHandler.assembler.assembledSentence.first?.value == chosen.value)
    testHandler.assembler.cursor = 1
    testSession.switchState(testHandler.generateStateOfInputting())
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.lettersTone)
    #expect(testHandler.assembler.assembledSentence.first?.value == chosen.value)
    #expect(generateDisplayedText() == chosen.value + "ruˋ")
  }

  /// 英文→中文交界：非合併類（注音文、字母＋調號）也必須可套用，且學到的前文是前方英文節點。
  @Test
  func test_IH614_NonMergeAlternativesApplyAtEnglishBoundary() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    #expect(testHandler.insertEnglishSegmentIntoAssembler("our"))
    try testHandler.assembler.insertKey("ㄧˋ")
    testHandler.assembler.cursor = 1
    testSession.switchState(testHandler.generateStateOfInputting())
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofAlternatives)
    #expect(testSession.state.data.alternativeTarget?.keyCount == 2)
    try applyAlternative(token: AlternativeToken.bopomofo)
    #expect(testSession.state.type == .ofInputting)
    #expect(testHandler.assembler.actualKeys == ["our", "ㄧˋ"])
    #expect(generateDisplayedText() == "ourㄧˋ")
    #expect(testHandler.currentLM.fetchInterpretationToken(keyseq: "u4", context: "our") == AlternativeToken.bopomofo)
    // 選字鍵「1」套用第一項（字母＋調號現在排第一，因注音文已是目前顯示值）。
    testHandler.assembler.cursor = 1
    testSession.switchState(testHandler.generateStateOfInputting())
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofAlternatives)
    let firstDisplay = testSession.state.candidates.first?.value
    typeSentence("1")
    #expect(testSession.state.type == .ofInputting)
    #expect(generateDisplayedText() == "our" + (firstDisplay ?? ""))
    #expect(testHandler.assembler.actualKeys.count == 2)
  }

  /// 比對器不處理 english／phonetic token（它們由既有空白鍵判定處理）。
  @Test
  func test_IH615_MatcherIgnoresEnglishAndPhoneticTokens() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    let expectedTop = try #require(testHandler.currentLM.unigramsFor(keyArray: ["ㄐㄧ"]).first?.current)
    testHandler.currentLM.memorizeInterpretationToken(keyseq: "ru", context: "", token: AlternativeToken.phonetic)
    typeSentence("ru ")
    #expect(testHandler.assembler.actualKeys == ["ㄐㄧ"])
    #expect(generateDisplayedText() == expectedTop)
    testSession.switchState(.ofAbortion())
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    testHandler.currentLM.memorizeInterpretationToken(keyseq: "ru", context: "", token: AlternativeToken.english)
    typeSentence("ru ")
    #expect(testHandler.assembler.actualKeys.first == "ru")
    #expect(generateDisplayedText().hasPrefix("ru"))
  }
}
