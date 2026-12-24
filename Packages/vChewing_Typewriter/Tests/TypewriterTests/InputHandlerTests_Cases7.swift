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

// MARK: - 自動完成與英文前綴補全

extension InputHandlerTests {
  /// 在 B 的環境（混輸、英文詞頻、記憶體學習資料庫）之上開啟自動完成；回傳還原 closure。
  func prepareAutoCompletionEnvironment() -> () -> () {
    guard let testHandler else { return {} }
    let restoreBase = prepareAlternativesEnvironment()
    let originalAutoCompletion = testHandler.prefs.autoCompletionEnabled
    testHandler.prefs.autoCompletionEnabled = true
    return {
      testHandler.prefs.autoCompletionEnabled = originalAutoCompletion
      restoreBase()
    }
  }

  // MARK: A) 建議與顯示

  /// 字母緩衝區：建議為詞頻表首選的剩餘後綴，tooltip 為「rup▸<後綴>」且深底色；非純字母無建議；偏好關閉無建議。
  @Test
  func test_IH701_LetterBufferSuggestionAndTooltip() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    let expected = try #require(testHandler.currentLM.englishCompletions(prefix: "rup", limit: 1).first)
    typeSentence("rup")
    #expect(testHandler.mixedAlphanumericalBuffer == "rup")
    let suggestion = try #require(testSession.state.data.autoCompletion)
    #expect(suggestion.kind == .letters)
    #expect(suggestion.prefix == "rup")
    #expect(suggestion.suffix == String(expected.typedForm.dropFirst(3)))
    #expect(testSession.state.tooltip == "rup▸" + suggestion.suffix)
    #expect(testSession.state.data.tooltipColorState == .prompt)
    #expect(testSession.state.tooltipDuration == 0)
    testSession.switchState(.ofAbortion())
    // 含數字 → 無建議，tooltip 為緩衝區原文。
    typeSentence("call3")
    #expect(testHandler.mixedAlphanumericalBuffer == "call3")
    #expect(testSession.state.data.autoCompletion == nil)
    #expect(testSession.state.tooltip == "call3")
    testSession.switchState(.ofAbortion())
    // 偏好關閉 → 無建議、tooltip 純緩衝區、顏色一般。
    testHandler.prefs.autoCompletionEnabled = false
    typeSentence("rup")
    #expect(testSession.state.data.autoCompletion == nil)
    #expect(testSession.state.tooltip == "rup")
    #expect(testSession.state.data.tooltipColorState == .normal)
  }

  /// 英文節點：建議補成更長的詞；中文節點：建議為更長詞的剩餘字；游標不在尾端 → 無建議（改由 B 的預覽）。
  @Test
  func test_IH702_NodeSuggestions() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    // 英文節點 cal。
    let englishExpected = try #require(testHandler.currentLM.englishCompletions(prefix: "cal", limit: 1).first)
    #expect(testHandler.insertEnglishSegmentIntoAssembler("cal"))
    testSession.switchState(testHandler.generateStateOfInputting())
    let english = try #require(testSession.state.data.autoCompletion)
    #expect(english.kind == .englishNode)
    #expect(english.prefix == "cal")
    #expect(english.replacementKeys == [englishExpected.word])
    #expect(english.suffix == String(englishExpected.typedForm.dropFirst(3)))
    #expect(testSession.state.tooltip == "▸" + english.suffix)
    #expect(testSession.state.data.tooltipColorState == .prompt)
    testSession.switchState(.ofAbortion())
    // 中文節點 ㄕㄨˋ（gj4）→ 測試詞庫有 ㄕㄨˋ-ㄒㄧㄣ。
    typeSentence("gj4")
    let chinese = try #require(testSession.state.data.autoCompletion)
    #expect(chinese.kind == .chinese)
    #expect(chinese.prefix == "ㄕㄨˋ")
    #expect(chinese.sourceKeyCount == 1)
    #expect(chinese.replacementKeys.first == "ㄕㄨˋ")
    #expect(chinese.replacementKeys.count == chinese.replacementValue.count)
    #expect(chinese.suffix == String(chinese.replacementValue.dropFirst(1)))
    let expectedGram = try #require(
      testHandler.currentLM.chineseCompletions(readings: ["ㄕㄨˋ"], limit: 5)
        .first { $0.current.count == $0.keyArray.count }
    )
    #expect(chinese.replacementKeys == expectedGram.keyArray)
    #expect(chinese.replacementValue == expectedGram.current)
    #expect(testSession.state.tooltip == "▸" + chinese.suffix)
    // 游標移到中間 → 無自動完成（B 的替代文字預覽出現）。
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    #expect(testSession.state.data.autoCompletion == nil)
    #expect(testSession.state.tooltip.contains("ㄕㄨˋ"))
    #expect(testSession.state.data.alternativeTarget != nil)
    // 回到尾端 → 建議恢復。
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowRight.asEvent)
    #expect(testSession.state.data.autoCompletion?.kind == .chinese)
  }

  /// 停用情境：逐字選字、磁帶、拼音、內碼緩衝、混輸關閉 → 前置條件不成立。
  @Test
  func test_IH703_AvailabilityGuards() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    typeSentence("gj4")
    #expect(testHandler.isAutoCompletionAvailable)
    let originalSCPC = testHandler.prefs.useSCPCTypingMode
    testHandler.prefs.useSCPCTypingMode = true
    #expect(!testHandler.isAutoCompletionAvailable)
    testHandler.prefs.useSCPCTypingMode = originalSCPC
    let originalCassette = testHandler.prefs.cassetteEnabled
    testHandler.prefs.cassetteEnabled = true
    #expect(!testHandler.isAutoCompletionAvailable)
    testHandler.prefs.cassetteEnabled = originalCassette
    testHandler.composer.ensureParser(arrange: .ofHanyuPinyin)
    #expect(!testHandler.isAutoCompletionAvailable)
    testHandler.composer.ensureParser(arrange: .ofDachen)
    testHandler.prefs.mixedAlphanumericalEnabled = false
    #expect(!testHandler.isAutoCompletionAvailable)
    testHandler.prefs.mixedAlphanumericalEnabled = true
    #expect(testHandler.isAutoCompletionAvailable)
    testHandler.strCodePointBuffer = "4E"
    #expect(!testHandler.isAutoCompletionAvailable)
    testHandler.strCodePointBuffer = ""
    #expect(testHandler.isAutoCompletionAvailable)
    testSession.switchState(.ofAbortion())
    #expect(testSession.state.data.autoCompletion == nil)
  }

  // MARK: B) 帶入

  /// 字母緩衝區：Tab 帶入後緩衝區＝整詞、仍未入格；→ 亦可帶入；帶入後若無下一筆建議，再按 Tab 為 AC-NONE。
  @Test
  func test_IH704_AcceptLetterSuggestionWithTabAndArrow() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    let expected = try #require(testHandler.currentLM.englishCompletions(prefix: "rup", limit: 1).first)
    typeSentence("rup")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataTab.asEvent)
    #expect(testHandler.mixedAlphanumericalBuffer == "rup" + String(expected.typedForm.dropFirst(3)))
    #expect(testHandler.assembler.isEmpty) // 仍在緩衝區，未入格。
    #expect(testSession.state.type == .ofInputting)
    testSession.switchState(.ofAbortion())
    // → 同樣可帶入（緩衝區非空時 → 原本是錯誤音）。
    typeSentence("rup")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowRight.asEvent)
    #expect(testHandler.mixedAlphanumericalBuffer == "rup" + String(expected.typedForm.dropFirst(3)))
    // 一路 Tab 到沒有建議為止，最後一次為 AC-NONE。
    var errorCodes: [String] = []
    testHandler.errorCallback = { errorCodes.append($0) }
    for _ in 0 ..< 12 where testSession.state.data.autoCompletion != nil {
      _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataTab.asEvent)
    }
    #expect(testSession.state.data.autoCompletion == nil)
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataTab.asEvent)
    #expect(errorCodes.last == "AC-NONE")
  }

  /// 英文節點與中文節點：Tab 換成整詞／補上剩餘讀音並釘選；游標留在尾端。
  @Test
  func test_IH705_AcceptNodeSuggestions() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    // 英文節點。
    let englishExpected = try #require(testHandler.currentLM.englishCompletions(prefix: "cal", limit: 1).first)
    #expect(testHandler.insertEnglishSegmentIntoAssembler("cal"))
    testSession.switchState(testHandler.generateStateOfInputting())
    #expect(testSession.state.data.autoCompletion?.kind == .englishNode)
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataTab.asEvent)
    #expect(testHandler.assembler.actualKeys == [englishExpected.word])
    #expect(generateDisplayedText() == englishExpected.typedForm)
    #expect(testHandler.assembler.cursor == 1)
    testSession.switchState(.ofAbortion())
    // 中文節點 gj4 → ㄕㄨˋ-ㄒㄧㄣ 的首選。
    typeSentence("gj4")
    let chinese = try #require(testSession.state.data.autoCompletion)
    #expect(chinese.kind == .chinese)
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowRight.asEvent)
    #expect(testHandler.assembler.actualKeys == chinese.replacementKeys)
    #expect(generateDisplayedText() == chinese.replacementValue)
    #expect(testHandler.assembler.cursor == testHandler.assembler.length)
    #expect(testSession.state.type == .ofInputting)
    // 釘選：繼續輸入不改變已帶入的詞。
    typeSentence("2j/ ")
    #expect(generateDisplayedText().hasPrefix(chinese.replacementValue))
    #expect(testHandler.assembler.actualKeys.count == chinese.replacementKeys.count + 1)
  }

  /// 偏好關閉時 Tab 維持候選輪替；開啟但無建議 → AC-NONE；游標不在尾端時 → 維持移動游標。
  @Test
  func test_IH706_TabAndArrowFallbacks() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    var errorCodes: [String] = []
    testHandler.errorCallback = { errorCodes.append($0) }
    // 偏好關閉：gj4 後 Tab 輪替候選（數 ↔ 樹 等），不產生 AC-NONE。
    testHandler.prefs.autoCompletionEnabled = false
    typeSentence("gj4")
    let before = generateDisplayedText()
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataTab.asEvent)
    #expect(generateDisplayedText() != before)
    #expect(!errorCodes.contains("AC-NONE"))
    testSession.switchState(.ofAbortion())
    // 開啟但無建議（call3 的緩衝區含數字）→ AC-NONE。
    testHandler.prefs.autoCompletionEnabled = true
    typeSentence("call3")
    #expect(testSession.state.data.autoCompletion == nil)
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataTab.asEvent)
    #expect(errorCodes.last == "AC-NONE")
    #expect(testHandler.mixedAlphanumericalBuffer == "call3")
    testSession.switchState(.ofAbortion())
    // 游標在中間：→ 只移動游標。
    typeSentence("gj4")
    typeSentence("2j/ ")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    #expect(testHandler.assembler.cursor == 1)
    #expect(testSession.state.data.autoCompletion == nil)
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowRight.asEvent)
    #expect(testHandler.assembler.cursor == 2)
    #expect(testHandler.assembler.actualKeys == ["ㄕㄨˋ", "ㄉㄨㄥ"])
  }

  // MARK: C) ↓ 英文前綴補全清單

  /// 字母緩衝區按 ↓：先以英文節點入格，候選窗含前綴補全；選補全項後節點換成該詞。與自動完成偏好無關。
  @Test
  func test_IH707_DownArrowOnLetterBufferListsCompletions() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    testHandler.prefs.autoCompletionEnabled = false // 清單功能不依賴自動完成偏好。
    let completions = testHandler.currentLM.englishCompletions(prefix: "cal", limit: 30)
    let target = try #require(completions.first { $0.word == "call" } ?? completions.first)
    typeSentence("cal")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent)
    #expect(testSession.state.type == .ofCandidates)
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(testHandler.assembler.actualKeys == ["cal"])
    let candidates = testSession.state.candidates
    // 既有的大小寫變體在前，補全項在後。
    #expect(candidates.first?.keyArray == ["cal"])
    let index = try #require(candidates.firstIndex { $0.keyArray == [target.word] && $0.value == target.typedForm })
    #expect(index > 0)
    testSession.candidatePairSelectionConfirmed(at: index)
    #expect(testSession.state.type == .ofInputting)
    #expect(testHandler.assembler.actualKeys == [target.word])
    #expect(generateDisplayedText() == target.typedForm)
    testSession.switchState(.ofAbortion())
    // 非純字母的緩衝區按 ↓ 維持既有錯誤音，不入格。
    var errorCodes: [String] = []
    testHandler.errorCallback = { errorCodes.append($0) }
    typeSentence("call3")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent)
    #expect(testSession.state.type == .ofInputting)
    #expect(testHandler.mixedAlphanumericalBuffer == "call3")
    #expect(!errorCodes.isEmpty)
  }

  /// 已入格英文節點按 ↓：候選含補全項且既有候選不受影響；B 的互換候選（若有）仍在補全項之前。
  @Test
  func test_IH708_DownArrowOnEnglishNodeAppendsCompletions() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    let completions = testHandler.currentLM.englishCompletions(prefix: "ru", limit: 30)
    #expect(!completions.isEmpty)
    #expect(testHandler.insertEnglishSegmentIntoAssembler("ru"))
    testSession.switchState(testHandler.generateStateOfInputting())
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent)
    #expect(testSession.state.type == .ofCandidates)
    let candidates = testSession.state.candidates
    #expect(candidates.first?.keyArray == ["ru"])
    // ru 可解為 ㄐㄧ：B 的注音互換候選存在，且排在補全項之前。
    let swapIndex = try #require(candidates.firstIndex { $0.keyArray == ["ㄐㄧ"] })
    let firstCompletionIndex = try #require(candidates.firstIndex { $0.keyArray == [completions[0].word] })
    #expect(swapIndex < firstCompletionIndex)
    #expect(completions.prefix(5).allSatisfy { completion in
      candidates.contains { $0.keyArray == [completion.word] && $0.value == completion.typedForm }
    })
  }

  // MARK: D) 候選高亮預覽（F1 回歸測試）

  /// 高亮移到補全候選時，`previewCurrentCandidateAtCompositionBuffer()` 必須完整還原組字器，
  /// 不得讓 `assembler.keys`（原始鍵陣列）殘留 `applyEnglishCompletionIfNeeded` 的
  /// dropKey／insertKey 變動，否則會出現「鍵陣列已變（called）、組句結果卻仍是舊值（cal）」
  /// 這種內部不一致的狀態。
  @Test
  func test_IH709_PreviewOnCompletionCandidateRestoresAssemblerKeys() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    let target = try #require(testHandler.currentLM.englishCompletions(prefix: "cal", limit: 30).first)
    typeSentence("cal")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent)
    #expect(testSession.state.type == .ofCandidates)
    #expect(testHandler.assembler.keys == [.singleKey("cal")])
    let candidates = testSession.state.candidates
    let completionIndex = try #require(candidates.firstIndex { $0.keyArray == [target.word] })
    testSession.state.highlightedCandidateIndex = completionIndex
    testHandler.previewCurrentCandidateAtCompositionBuffer()
    // 預覽當下應該正確顯示補全候選的內容。
    #expect(testSession.state.displayTextSegments.joined() == target.typedForm)
    // 但預覽結束後，組字器必須完整還原：原始鍵陣列與組句結果都要與預覽前一致。
    // 注意：這裡刻意檢查 `assembler.keys`（原始鍵），而非 `actualKeys`
    //（由 `assembledSentence` 換算而來）——後者即使在修復前也會顯示已還原的假象。
    #expect(testHandler.assembler.keys == [.singleKey("cal")])
    #expect(testHandler.assembler.assembledSentence.values == ["cal"])
    #expect(generateDisplayedText() == "cal")
    // 按 Esc 離開選字窗後，緩衝區內容仍應完好無缺。
    _ = testHandler.triageInput(event: Self.dataEscape.asEvent)
    #expect(testHandler.assembler.keys == [.singleKey("cal")])
    #expect(generateDisplayedText() == "cal")
  }

  // MARK: E) AC-APPLY 涵蓋（F8 回歸測試）

  /// 狀態過期情境：`session.state.data.autoCompletion` 仍帶著先前計算出的字母緩衝區建議
  /// （prefix＝`cal`），但緩衝區內容已經被改動、不再與該建議的 prefix 吻合（模擬「按 Tab
  /// 之前緩衝區被其他路徑動過、但狀態沒有跟著重算」的情形）。`handleAutoCompletionTab()`
  /// 直接讀 `session.state.data.autoCompletion`（不重算），交給 `acceptAutoCompletion()`
  /// 的 `.letters` 分支比對 `mixedAlphanumericalBuffer == suggestion.prefix`；不吻合時必須
  /// 發出 `AC-APPLY`、不得盲目套用，緩衝區與狀態也都不應被改動。
  @Test
  func test_IH710_StaleLetterSuggestionTabEmitsACApply() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    typeSentence("cal")
    let suggestion = try #require(testSession.state.data.autoCompletion)
    #expect(suggestion.kind == .letters)
    #expect(suggestion.prefix == "cal")
    // 讓緩衝區偏離狀態內建議的 prefix，但刻意不重新生成狀態（模擬狀態過期）。
    testHandler.mixedAlphanumericalBuffer = "ca"
    var reportedErrors: [String] = []
    testHandler.errorCallback = { reportedErrors.append($0) }
    defer { testHandler.errorCallback = nil }
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataTab.asEvent)
    #expect(reportedErrors.contains("AC-APPLY"))
    #expect(testHandler.mixedAlphanumericalBuffer == "ca")
    #expect(testSession.state.type == .ofInputting)
  }
}
