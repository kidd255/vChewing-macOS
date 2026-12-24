// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Homa
import Shared

// MARK: - 自動完成（黑底小框）：前置條件、建議計算與顯示

/// 注音／英數混合輸入模式下，游標位於組字區尾端時，依尾端內容建議一筆剩餘後綴：
/// 字母緩衝區補成英文詞、英文節點補成更長的詞、中文節點補成更長的詞。
/// 以 tooltip 的 `.prompt` 配色呈現；Tab／→ 帶入（見同檔的 Task 4 區段）。
extension InputHandlerProtocol {
  // MARK: Internal

  /// 前置條件（spec §4.1）：偏好開啟、混輸模式、原廠輸入法、非逐字選字、非磁帶、非拼音、
  /// 無內碼緩衝、游標在尾端；且（緩衝區空且注拼槽空）或（緩衝區為純字母）。
  var isAutoCompletionAvailable: Bool {
    guard prefs.autoCompletionEnabled, prefs.mixedAlphanumericalEnabled else { return false }
    guard currentTypingMethod == .vChewingFactory else { return false }
    guard !prefs.useSCPCTypingMode, !prefs.cassetteEnabled, !composer.isPinyinMode else { return false }
    guard strCodePointBuffer.isEmpty, assembler.cursor == assembler.length else { return false }
    if mixedAlphanumericalBuffer.isEmpty { return composer.isEmpty }
    return AutoCompletionProvider.isPureLetters(mixedAlphanumericalBuffer)
  }

  /// 依尾端內容計算建議（spec §4.2）；無建議或前置條件不成立時為 nil。
  func autoCompletionSuggestion() -> AutoCompletionSuggestion? {
    guard isAutoCompletionAvailable else { return nil }
    if !mixedAlphanumericalBuffer.isEmpty {
      let buffer = mixedAlphanumericalBuffer
      guard let completion = currentLM.englishCompletions(prefix: buffer.lowercased(), limit: 1).first
      else { return nil }
      return AutoCompletionProvider.letterSuggestion(
        prefix: buffer, word: completion.word, typedForm: completion.typedForm
      )
    }
    guard let lastNode = assembler.assembledSentence.last else { return nil }
    if lastNode.keyArray.count == 1, let key = lastNode.keyArray.first, isEnglishSingleNodeKey(key) {
      guard let completion = currentLM.englishCompletions(prefix: key, limit: 1).first else { return nil }
      return AutoCompletionProvider.englishNodeSuggestion(
        nodeKey: key, word: completion.word, typedForm: completion.typedForm
      )
    }
    guard let firstKey = lastNode.keyArray.first, !firstKey.hasPrefix("_"),
          !isEnglishSingleNodeKey(firstKey) else { return nil }
    // 先以整個節點的讀音鏈查更長的詞；查無且節點多於一個音節時，退到最後一個音節。
    if let suggestion = chineseAutoCompletion(readings: lastNode.keyArray) { return suggestion }
    if lastNode.keyArray.count > 1, let lastKey = lastNode.keyArray.last {
      return chineseAutoCompletion(readings: [lastKey])
    }
    return nil
  }

  /// 有建議時把它放進狀態：tooltip 改為深底小框、內容只有剩餘後綴（字母緩衝區情境連同緩衝區）。
  func decorateWithAutoCompletion(_ state: inout State) {
    guard let suggestion = autoCompletionSuggestion() else { return }
    state.data.autoCompletion = suggestion
    state.tooltip = suggestion.kind == .letters
      ? suggestion.prefix + "▸" + suggestion.suffix
      : "▸" + suggestion.suffix
    state.tooltipDuration = 0
    state.data.tooltipColorState = .prompt
  }

  // MARK: Private

  /// 取更長詞中第一筆值字數與讀音數相符者。
  private func chineseAutoCompletion(readings: [String]) -> AutoCompletionSuggestion? {
    for gram in currentLM.chineseCompletions(readings: readings, limit: 5) {
      if let suggestion = AutoCompletionProvider.chineseSuggestion(
        readings: readings, keyArray: gram.keyArray, value: gram.current
      ) {
        return suggestion
      }
    }
    return nil
  }
}

// MARK: - 帶入（Tab／→）

extension InputHandlerProtocol {
  // MARK: Internal

  /// 自動完成開啟時，`.ofInputting` 的 Tab 一律交給自動完成處理（spec §4.5、決策 C-2）。
  /// 排除條件須與 `isAutoCompletionAvailable` 一致（尤其是拼音模式），否則拼音模式下
  /// Tab 會被攔截卻永遠查不到建議，變成只會發出 `AC-NONE` 的死鍵、無法退回既有候選輪替。
  var isAutoCompletionTabActive: Bool {
    guard let session, session.state.type == .ofInputting else { return false }
    return prefs.autoCompletionEnabled && prefs.mixedAlphanumericalEnabled
      && currentTypingMethod == .vChewingFactory
      && !prefs.useSCPCTypingMode && !prefs.cassetteEnabled && !composer.isPinyinMode
  }

  /// Tab：有建議 → 帶入；無建議 → 錯誤音 `AC-NONE`。
  func handleAutoCompletionTab() -> Bool {
    guard let session else { return false }
    guard session.state.data.autoCompletion != nil else {
      errorCallback?("AC-NONE")
      return true
    }
    acceptAutoCompletion()
    return true
  }

  /// 以目前狀態內的建議帶入（不重算）。成功後切回輸入狀態（游標仍在尾端，可能接續出現下一筆建議）。
  @discardableResult
  func acceptAutoCompletion() -> Bool {
    guard let session, session.state.type == .ofInputting,
          let suggestion = session.state.data.autoCompletion else { return false }
    guard isAutoCompletionAvailable else {
      errorCallback?("AC-APPLY")
      return false
    }
    var overflowText = ""
    let succeeded: Bool
    switch suggestion.kind {
    case .letters:
      guard mixedAlphanumericalBuffer == suggestion.prefix else {
        errorCallback?("AC-APPLY")
        return false
      }
      mixedAlphanumericalBuffer += suggestion.suffix
      syncComposerWithMixedAlphanumericalBuffer()
      succeeded = true
    case .englishNode:
      succeeded = replaceTrailingEnglishNode(with: suggestion)
    case .chinese:
      succeeded = extendTrailingChineseNode(with: suggestion)
      if succeeded { overflowText = commitOverflownComposition }
    }
    guard succeeded else {
      errorCallback?("AC-APPLY")
      return false
    }
    var inputting = generateStateOfInputting()
    inputting.textToCommit = overflowText
    session.switchState(inputting)
    return true
  }

  // MARK: Private

  /// 英文節點換成整詞：沿用 B 的登記 → drop → 重新查詢 → insert → 釘選流程。
  private func replaceTrailingEnglishNode(with suggestion: AutoCompletionSuggestion) -> Bool {
    let keys = assembler.actualKeys
    guard suggestion.sourceKeyCount == 1, let word = suggestion.replacementKeys.first,
          let lastKey = keys.last, lastKey == suggestion.prefix else { return false }
    let keyOffset = keys.count - 1
    let originalCursor = assembler.cursor
    let plan = AlternativeApplicationPlan(
      replacements: [.init(key: word, value: suggestion.replacementValue, kind: .english)],
      learnedKeyseq: "", // C 不寫入學習紀錄；performAlternativeApplication 不讀此欄位。
      keyOffset: keyOffset,
      keyCount: 1
    )
    switch performAlternativeApplication(plan, at: keyOffset, replacing: 1) {
    case .succeeded:
      assembler.cursor = assembler.length
      return true
    case .failedBeforeMutation:
      return false
    case .failedAfterMutation:
      rollbackAlternativeApplication(originalKeys: [lastKey], at: keyOffset, restoringCursor: originalCursor)
      return false
    }
  }

  /// 中文節點補成更長的詞：移除被取代的 key，插入整詞讀音鏈並釘選整詞。
  private func extendTrailingChineseNode(with suggestion: AutoCompletionSuggestion) -> Bool {
    let keys = assembler.actualKeys
    let count = suggestion.sourceKeyCount
    guard count > 0, keys.count >= count,
          Array(keys.suffix(count)) == Array(suggestion.replacementKeys.prefix(count)) else { return false }
    let start = keys.count - count
    let originalKeys = Array(keys.suffix(count))
    let originalCursor = assembler.cursor
    assembler.cursor = assembler.length
    var dropped = 0
    for _ in 0 ..< count {
      guard (try? assembler.dropKey(direction: .rear)) != nil else { break }
      dropped += 1
    }
    // 逐鍵插入（而非批次 insertKeys），使中途失敗時游標剛好停在已插入的鍵數上，讓
    // rollbackAlternativeApplication 的 `while assembler.cursor > keyOffset` 迴圈能精準
    // 撤除已插入的鍵，而不是撤除 0 筆之後又把原鍵疊在殘留的新鍵之上（重複鍵）。
    // 沿用 B 的 performAlternativeApplication（InputHandler_Alternatives.swift）同款單鍵寫法。
    var insertedCount = 0
    if dropped == count {
      for key in suggestion.replacementKeys {
        guard (try? assembler.insertKey(key)) != nil else { break }
        insertedCount += 1
      }
    }
    let inserted = insertedCount == suggestion.replacementKeys.count
    let pinned = inserted && assembler.overrideCandidate(
      .init(keyArray: suggestion.replacementKeys, value: suggestion.replacementValue),
      at: start,
      overrideType: .withSpecified,
      isExplicitlyOverridden: true,
      enforceRetokenization: false
    )
    guard pinned else {
      rollbackAlternativeApplication(originalKeys: originalKeys, at: start, restoringCursor: originalCursor)
      return false
    }
    noteManualPhraseSelection(keyArray: suggestion.replacementKeys, value: suggestion.replacementValue, at: start)
    assembler.cursor = assembler.length
    return true
  }
}

// MARK: - ↓ 英文前綴補全清單與英文換詞

extension InputHandlerProtocol {
  // MARK: Internal

  /// 游標所在節點為英文節點時，追加至多 30 筆前綴補全候選（`([word], typedForm)`）。
  /// 與 `AutoCompletionEnabled` 偏好無關（ruling：清單功能不依賴自動完成偏好），
  /// 但排除的模式與 `promoteLetterBufferForCandidateList` 一致：逐字選字 SCPC、磁帶。
  func englishCompletionCandidates() -> [CandidateInState] {
    guard prefs.mixedAlphanumericalEnabled, currentTypingMethod == .vChewingFactory,
          !prefs.useSCPCTypingMode, !prefs.cassetteEnabled,
          currentLM.config.isEnglishWordsEnabled else { return [] }
    guard let gramContext = gramAtActualNodeCursorPosition(),
          gramContext.gram.keyArray.count == 1,
          let key = gramContext.gram.keyArray.first, isEnglishSingleNodeKey(key) else { return [] }
    return currentLM.englishCompletions(prefix: key, limit: 30).map { ([$0.word], $0.typedForm) }
  }

  /// 候選 key 與節點 key 皆為英文 key 且不同時（前綴補全項），以整詞替換節點。
  /// 回傳 true 表示已處理（成功或已回補並發出錯誤音），呼叫端不再走一般覆寫流程。
  func applyEnglishCompletionIfNeeded(candidate: Homa.CandidatePair) -> Bool {
    guard prefs.mixedAlphanumericalEnabled, currentTypingMethod == .vChewingFactory,
          candidate.keyArray.count == 1, let candidateKey = candidate.keyArray.first,
          isEnglishSingleNodeKey(candidateKey),
          let gramContext = gramAtActualNodeCursorPosition(),
          gramContext.gram.keyArray.count == 1,
          let nodeKey = gramContext.gram.keyArray.first, isEnglishSingleNodeKey(nodeKey),
          nodeKey != candidateKey else { return false }
    let originalCursor = assembler.cursor
    let plan = AlternativeApplicationPlan(
      replacements: [.init(key: candidateKey, value: candidate.value, kind: .english)],
      learnedKeyseq: "", // C 不寫入學習紀錄；performAlternativeApplication 不讀此欄位。
      keyOffset: gramContext.keyOffset,
      keyCount: 1
    )
    switch performAlternativeApplication(plan, at: gramContext.keyOffset, replacing: 1) {
    case .succeeded:
      assembler.cursor = Swift.min(originalCursor, assembler.length)
      return true
    case .failedBeforeMutation:
      errorCallback?("AC-APPLY")
      return true
    case .failedAfterMutation:
      rollbackAlternativeApplication(
        originalKeys: [nodeKey], at: gramContext.keyOffset, restoringCursor: originalCursor
      )
      errorCallback?("AC-APPLY")
      return true
    }
  }

  /// 字母緩衝區按 ↓：純字母時先以英文節點入格（不加空白節點），讓一般候選窗列出前綴補全。
  /// 回傳 true 表示已入格並切回輸入狀態；false 表示不適用（呼叫端照舊處理）。
  func promoteLetterBufferForCandidateList(input: InputSignalProtocol) -> Bool {
    guard let session, session.state.type == .ofInputting else { return false }
    guard input.isCursorClockLeft, !input.isHoldingAny([.option, .shift, .command, .control]) else { return false }
    guard prefs.mixedAlphanumericalEnabled, currentTypingMethod == .vChewingFactory,
          !prefs.useSCPCTypingMode, !prefs.cassetteEnabled else { return false }
    let buffer = mixedAlphanumericalBuffer
    guard AutoCompletionProvider.isPureLetters(buffer) else { return false }
    guard insertEnglishSegmentIntoAssembler(buffer) else { return false }
    composer.clear()
    mixedAlphanumericalBuffer.removeAll()
    session.switchState(generateStateOfInputting())
    return true
  }
}
