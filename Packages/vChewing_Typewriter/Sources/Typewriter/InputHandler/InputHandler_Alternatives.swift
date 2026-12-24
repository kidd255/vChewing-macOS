// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Homa
import Shared
import Tekkon

// MARK: - 替代文字列（↑）：目標決定、清單、狀態生成、被動預覽與按鍵處理

/// 注音／英數混合輸入模式下，游標後方的段落（中文音節或英文節點）可能有其他解讀：
/// 注音文、字母前綴＋較短音節的字、字母＋調號、原始鍵、跨段合併（前一英文節點尾字母併入本音節）。
/// 被動層在 `.ofInputting` 以 tooltip 預覽並以粗底線標示目標；聚焦層為 `.ofAlternatives`，
/// 以候選窗橫向呈現。套用與學習見同檔的 Task 5 區段。
extension InputHandlerProtocol {
  // MARK: Internal

  /// 前置條件：混輸模式、原廠輸入法、非逐字選字、非磁帶、靜態注音排列、組音區與混輸緩衝區皆空。
  var isAlternativeListAvailable: Bool {
    guard prefs.mixedAlphanumericalEnabled, currentTypingMethod == .vChewingFactory else { return false }
    guard !prefs.useSCPCTypingMode, !prefs.cassetteEnabled else { return false }
    guard !composer.isPinyinMode, !composer.parser.isDynamic else { return false }
    return isComposerOrCalligrapherEmpty && mixedAlphanumericalBuffer.isEmpty
  }

  /// 游標後方的目標段落。後方 key 為英文節點 → 該節點；為可反查的中文讀音 → 該音節，
  /// 且若前方 key 為英文節點則目標涵蓋兩者（合併類）。游標在尾端或反查失敗 → nil。
  func alternativeTarget(atCursor cursor: Int) -> AlternativeTarget? {
    guard isAlternativeListAvailable else { return nil }
    let keys = assembler.actualKeys
    guard cursor >= 0, keys.indices.contains(cursor) else { return nil }
    let key = keys[cursor]
    let segmentIndex = displaySegmentIndex(containingKeyOffset: cursor)
    if isEnglishSingleNodeKey(key) {
      return .init(keyOffset: cursor, keyCount: 1, segmentIndex: segmentIndex)
    }
    guard rawKeySequence(forReading: key) != nil else { return nil }
    if englishNodeKey(endingAt: cursor) != nil {
      return .init(keyOffset: cursor - 1, keyCount: 2, segmentIndex: segmentIndex)
    }
    return .init(keyOffset: cursor, keyCount: 1, segmentIndex: segmentIndex)
  }

  /// 依目標段落枚舉替代文字（含合併類）。英文詞頻功能關閉時不列拆分類與合併類（它們需要英文節點）。
  func alternativeItems(for target: AlternativeTarget) -> [AlternativeItem] {
    let keys = assembler.actualKeys
    let syllableOffset = target.keyOffset + target.keyCount - 1
    guard keys.indices.contains(syllableOffset) else { return [] }
    let targetKey = keys[syllableOffset]
    if isEnglishSingleNodeKey(targetKey) {
      return phoneticSwapCandidates(for: targetKey).map {
        AlternativeItem(display: $0.value, token: AlternativeToken.phonetic)
      }
    }
    guard let raw = rawKeySequence(forReading: targetKey) else { return [] }
    let builder = makeAlternativeListBuilder()
    var items = builder.chineseAlternatives(
      keys: raw.keys,
      toneKey: raw.toneKey,
      reading: targetKey,
      currentDisplay: displayValue(ofKeyAt: syllableOffset)
    )
    if target.keyCount == 2, let letters = englishNodeKey(endingAt: syllableOffset) {
      items.append(contentsOf: builder.mergeAlternatives(letters: letters, keys: raw.keys, toneKey: raw.toneKey))
    }
    items = AlternativeListBuilder.dedupe(items, excluding: displayValue(ofKeyAt: syllableOffset))
    if !currentLM.config.isEnglishWordsEnabled {
      items.removeAll {
        AlternativeToken.splitLength(of: $0.token) != nil || AlternativeToken.mergeLength(of: $0.token) != nil
      }
    }
    return items
  }

  /// 以游標所在目標生成 `.ofAlternatives` 狀態；無目標或清單為空時 nil。
  func generateStateOfAlternatives() -> State? {
    guard let target = alternativeTarget(atCursor: assembler.cursor) else { return nil }
    let items = alternativeItems(for: target)
    guard !items.isEmpty else { return nil }
    let syllableKey = assembler.actualKeys[target.keyOffset + target.keyCount - 1]
    var result = State.ofAlternatives(
      candidates: items.map { ([syllableKey], $0.display) },
      displayTextSegments: compositionBufferDisplayTextSegments(),
      cursor: convertCursorForDisplay(assembler.cursor),
      target: target
    )
    result.data.alternativeTokens = items.map(\.token)
    result.data.rawDisplayTextSegments = rawDisplayTextSegmentsIfNeeded
    result.data.highlightedCandidateIndex = 0
    return result
  }

  /// 被動預覽：游標後方段落有其他解讀時，把清單放進 tooltip（恆顯）並記錄目標供粗底線標示。
  func decorateWithAlternativesPreview(_ state: inout State) {
    guard prefs.showAlternativesOnCursorMove else { return }
    guard let target = alternativeTarget(atCursor: assembler.cursor) else { return }
    let items = alternativeItems(for: target)
    guard !items.isEmpty else { return }
    let shown = items.prefix(6).map(\.display)
    var text = "i18n:Alternatives.tooltipPrefix".i18n + shown.joined(separator: " ／ ")
    if items.count > 6 { text += " ／ …" }
    text += "　↑"
    state.tooltip = text
    state.tooltipDuration = 0
    state.data.alternativeTarget = target
  }

  /// `.ofAlternatives` 狀態的按鍵處理。
  /// - ← →（直排為 ↑ ↓）：移動高亮；Esc 與 ↑（直排 →）：回輸入狀態；↓（直排 ←）：改開一般選字窗；
  ///   Enter／選字鍵：套用；其他按鍵：回輸入狀態後交回一般分診。
  func handleAlternativesState(input: InputSignalProtocol) -> Bool {
    guard let session, session.state.type == .ofAlternatives else { return false }
    let count = session.state.candidates.count
    guard count > 0 else {
      session.switchState(generateStateOfInputting())
      return true
    }
    if input.isHoldingAny([.option, .command, .control]) {
      errorCallback?("ALT-MOD")
      return true
    }
    func currentIndex() -> Int {
      if let controller = session.candidateController() { return controller.highlightedIndex }
      return session.state.highlightedCandidateIndex ?? 0
    }
    func moveHighlight(by delta: Int) {
      let next = Swift.max(0, Swift.min(count - 1, currentIndex() + delta))
      guard next != currentIndex() else {
        errorCallback?("ALT-EDGE")
        return
      }
      if let controller = session.candidateController() { controller.highlightedIndex = next }
      session.state.highlightedCandidateIndex = next
    }
    if input.isEsc || input.isCursorClockRight {
      session.switchState(generateStateOfInputting())
      return true
    }
    if input.isCursorClockLeft {
      let candidateState = generateStateOfCandidates()
      if candidateState.candidates.isEmpty {
        errorCallback?("3572F238")
      } else {
        session.switchState(candidateState)
      }
      return true
    }
    if input.isCursorBackward, !input.isShiftHeld {
      moveHighlight(by: -1)
      return true
    }
    if input.isCursorForward, !input.isShiftHeld {
      moveHighlight(by: 1)
      return true
    }
    if input.isEnter {
      session.candidatePairSelectionConfirmed(at: currentIndex())
      return true
    }
    if input.isTab || input.isPageUp || input.isPageDown {
      errorCallback?("ALT-KEY")
      return true
    }
    if input.text.count == 1, let char = input.text.first {
      let matched = String(char).lowercased()
      if let labelIndex = Array(session.selectionKeys.lowercased()).firstIndex(where: { String($0) == matched }) {
        let resolvedIndex = session.candidateController()?
          .candidateIndexAtKeyLabelIndex(labelIndex) ?? labelIndex
        if (0 ..< count).contains(resolvedIndex) {
          session.candidatePairSelectionConfirmed(at: resolvedIndex)
        } else {
          errorCallback?("ALT-KEY")
        }
        return true
      }
    }
    // 其餘按鍵（BackSpace、Delete、Home、End、Shift+方向鍵、可列印字元）：回輸入狀態後照常處理。
    session.switchState(generateStateOfInputting())
    return triageInput(event: input)
  }

  /// 以目前注拼槽為範本建立清單生成器：試算讀音、詞庫查詢、聲調鍵對照皆注入閉包。
  func makeAlternativeListBuilder() -> AlternativeListBuilder {
    let template = composer
    let langModel = currentLM
    return .init(
      readingForKeys: { keys in
        var trial = template
        trial.clear()
        trial.phonabetCombinationCorrectionEnabled = false
        for char in keys { trial.receiveKey(fromString: String(char)) }
        guard trial.isPronounceable, !trial.hasIntonation() else { return nil }
        let occupied = [trial.consonant.value, trial.semivowel.value, trial.vowel.value]
          .filter { !$0.isEmpty }.count
        guard occupied == keys.count else { return nil }
        let composition = trial.getComposition()
        return composition.isEmpty ? nil : composition
      },
      hasEntry: { reading in
        langModel.hasUnigramsForFast(keyArray: [reading]) && langModel.isRealSyllableReading(reading)
      },
      topValue: { reading in
        langModel.unigramsFor(keyArray: [reading]).first?.current
      },
      toneMark: { toneKey in
        var trial = template
        trial.clear()
        trial.receiveKey(fromString: String(toneKey))
        let mark = trial.intonation.value
        return mark.trimmingCharacters(in: .whitespaces).isEmpty ? nil : mark
      }
    )
  }

  /// 讀音 key → 原始鍵序（不含聲調鍵）與聲調鍵字元（陰平為半形空白）。動態排列或反查失敗為 nil。
  func rawKeySequence(forReading reading: String) -> (keys: String, toneKey: Character)? {
    guard let mapped = reverseMapReadingToKeys(reading), !mapped.isEmpty else { return nil }
    if let last = reading.last, "ˊˇˋ˙".contains(last) {
      guard mapped.count >= 2, let toneKey = mapped.last else { return nil }
      return (String(mapped.dropLast()), toneKey)
    }
    return (mapped, " ")
  }

  /// 結尾恰在 `keyOffset` 的英文節點 key（單鍵、全小寫字母）；無則 nil。
  func englishNodeKey(endingAt keyOffset: Int) -> String? {
    guard keyOffset > 0 else { return nil }
    var position = 0
    for gramInPath in assembler.assembledSentence {
      let nextPosition = position + gramInPath.keyArray.count
      defer { position = nextPosition }
      guard nextPosition >= keyOffset else { continue }
      guard nextPosition == keyOffset, gramInPath.keyArray.count == 1,
            let key = gramInPath.keyArray.first, isEnglishSingleNodeKey(key) else { return nil }
      return key
    }
    return nil
  }

  /// 含有 `keyOffset` 這個 key 的節點在 `displayTextSegments` 中的索引。
  func displaySegmentIndex(containingKeyOffset keyOffset: Int) -> Int {
    var position = 0
    for (index, gramInPath) in assembler.assembledSentence.enumerated() {
      position += gramInPath.keyArray.count
      if keyOffset < position { return index }
    }
    return Swift.max(0, assembler.assembledSentence.count - 1)
  }

  /// `keyOffset` 這個 key 目前的顯示值：多音節節點取對應的單字，否則取節點值。
  func displayValue(ofKeyAt keyOffset: Int) -> String {
    var position = 0
    for gramInPath in assembler.assembledSentence {
      let nextPosition = position + gramInPath.keyArray.count
      if keyOffset < nextPosition {
        let chars = Array(gramInPath.value)
        let index = keyOffset - position
        if gramInPath.keyArray.count > 1, chars.count == gramInPath.keyArray.count, chars.indices.contains(index) {
          return String(chars[index])
        }
        return gramInPath.value
      }
      position = nextPosition
    }
    return ""
  }
}

// MARK: - AlternativeReplacement / AlternativeApplicationPlan

/// 套用時要放進組字器的一個 key／值。`kind` 決定入格前的登記：英文 key 登記執行期英文 gram、
/// 字面登記字面暫存、一般中文讀音不需登記。
struct AlternativeReplacement: Equatable {
  enum Kind: Equatable {
    case chinese
    case english
    case literal
  }

  let key: String
  let value: String
  let kind: Kind
}

/// 一次套用的完整計畫：先驗證、再一次執行，失敗才回補。
struct AlternativeApplicationPlan: Equatable {
  let replacements: [AlternativeReplacement]
  /// 寫入學習資料庫的 keyseq（原始鍵序含聲調鍵；合併類含英文 key；英文節點為其字母）。
  let learnedKeyseq: String
  /// 實際被取代的 key 範圍；合併類為英文節點＋音節（2），其餘為音節本身（1）。
  let keyOffset: Int
  let keyCount: Int
}

/// `performAlternativeApplication` 的結果：登記失敗時組字器未變動，不需要回補。
enum AlternativeApplicationOutcome {
  case succeeded
  case failedBeforeMutation
  case failedAfterMutation
}

// MARK: - 套用與學習

extension InputHandlerProtocol {
  // MARK: Public

  /// 套用替代文字列的第 `index` 項（Enter／選字鍵／滑鼠點選）。成功後由呼叫端切回輸入狀態。
  /// - Remark: 供 Session 層（例如 `InputSession` 的候選窗 delegate）於使用者按下 Enter、
  ///   按下選字鍵、或以滑鼠點選候選項時呼叫，因此對外公開。
  @discardableResult
  public func applyAlternative(at index: Int) -> Bool {
    guard let session, session.state.type == .ofAlternatives,
          let target = session.state.data.alternativeTarget,
          session.state.candidates.indices.contains(index),
          session.state.data.alternativeTokens.indices.contains(index) else {
      errorCallback?("ALT-APPLY")
      return false
    }
    let item = AlternativeItem(
      display: session.state.candidates[index].value,
      token: session.state.data.alternativeTokens[index]
    )
    return applyAlternative(item, target: target, learn: true, respectCursorPreference: true)
  }

  // MARK: Internal

  /// 就地替換目標段落並釘選；成功時（`learn` 為 true 且非 SecurityAgent）寫入解讀 token。
  /// `learn` 為 true（使用者手動套用）時，釘選的各段也記為手動選字，供遞交時的中文長期學習判斷；
  /// 打字時自動重新套用記住的解讀（`learn` 為 false）不算手動選字（規格 F-2）。
  /// - Parameters:
  ///   - respectCursorPreference: true 時依 `moveCursorAfterSelectingCandidate` 決定游標；
  ///     false（打字時自動套用）一律把游標放在新段落之後。
  @discardableResult
  func applyAlternative(
    _ item: AlternativeItem,
    target: AlternativeTarget,
    learn: Bool,
    respectCursorPreference: Bool
  )
    -> Bool {
    guard let plan = planAlternativeApplication(item, target: target) else {
      errorCallback?("ALT-APPLY")
      return false
    }
    let keys = assembler.actualKeys
    let range = plan.keyOffset ..< (plan.keyOffset + plan.keyCount)
    guard range.lowerBound >= 0, range.upperBound <= keys.count else {
      errorCallback?("ALT-APPLY")
      return false
    }
    let originalKeys = Array(keys[range])
    let originalCursor = assembler.cursor
    let context = precedingContextText(beforeKeyOffset: plan.keyOffset)
    switch performAlternativeApplication(plan, at: plan.keyOffset, replacing: plan.keyCount) {
    case .succeeded:
      break
    case .failedBeforeMutation:
      // 登記階段就失敗：組字器尚未被動過，不需要（也不應該）回補，否則會把原有 key 複製一份。
      errorCallback?("ALT-APPLY")
      return false
    case .failedAfterMutation:
      rollbackAlternativeApplication(originalKeys: originalKeys, at: plan.keyOffset, restoringCursor: originalCursor)
      errorCallback?("ALT-APPLY")
      return false
    }
    if learn {
      for (index, replacement) in plan.replacements.enumerated() {
        noteManualPhraseSelection(keyArray: [replacement.key], value: replacement.value, at: plan.keyOffset + index)
      }
    }
    let segmentEnd = plan.keyOffset + plan.replacements.count
    let keepCursor = respectCursorPreference && !moveCursorAfterSelectingCandidate
    assembler.cursor = Swift.min(keepCursor ? originalCursor : segmentEnd, assembler.length)
    if learn, !isLearningSuppressedForCurrentClient {
      currentLM.memorizeInterpretationToken(keyseq: plan.learnedKeyseq, context: context, token: item.token)
    }
    return true
  }

  /// 把一筆替代文字換算為具體的 key／值替換計畫；資料不足（反查失敗、詞庫變動）時 nil。
  func planAlternativeApplication(
    _ item: AlternativeItem,
    target: AlternativeTarget
  )
    -> AlternativeApplicationPlan? {
    let keys = assembler.actualKeys
    let syllableOffset = target.keyOffset + target.keyCount - 1
    guard keys.indices.contains(target.keyOffset), keys.indices.contains(syllableOffset) else { return nil }
    let syllableKey = keys[syllableOffset]
    switch item.token {
    case AlternativeToken.bopomofo, AlternativeToken.lettersTone, AlternativeToken.rawKeys:
      guard let raw = rawKeySequence(forReading: syllableKey) else { return nil }
      return .init(
        replacements: [.init(key: syllableKey, value: item.display, kind: .literal)],
        learnedKeyseq: raw.keys + String(raw.toneKey),
        keyOffset: syllableOffset,
        keyCount: 1
      )
    case AlternativeToken.phonetic:
      guard isEnglishSingleNodeKey(syllableKey),
            let reading = phoneticReading(forLetters: syllableKey) else { return nil }
      return .init(
        replacements: [.init(key: reading, value: item.display, kind: .chinese)],
        learnedKeyseq: syllableKey,
        keyOffset: syllableOffset,
        keyCount: 1
      )
    default:
      break
    }
    if let prefixLength = AlternativeToken.splitLength(of: item.token) {
      guard let raw = rawKeySequence(forReading: syllableKey),
            prefixLength >= 1, prefixLength < raw.keys.count else { return nil }
      let builder = makeAlternativeListBuilder()
      let prefix = String(raw.keys.prefix(prefixLength))
      guard let symbols = builder.readingForKeys(String(raw.keys.dropFirst(prefixLength))) else { return nil }
      let shorterReading = symbols + (builder.toneMark(raw.toneKey) ?? "")
      let chosen = String(item.display.dropFirst(prefixLength))
      guard !chosen.isEmpty else { return nil }
      return .init(
        replacements: [
          .init(key: prefix, value: prefix, kind: .english),
          .init(key: shorterReading, value: chosen, kind: .chinese),
        ],
        learnedKeyseq: raw.keys + String(raw.toneKey),
        keyOffset: syllableOffset,
        keyCount: 1
      )
    }
    if let tailLength = AlternativeToken.mergeLength(of: item.token) {
      guard target.keyCount == 2, let raw = rawKeySequence(forReading: syllableKey) else { return nil }
      let letters = keys[target.keyOffset]
      guard isEnglishSingleNodeKey(letters), tailLength >= 1, tailLength <= letters.count else { return nil }
      let builder = makeAlternativeListBuilder()
      let prefix = String(letters.dropLast(tailLength))
      guard let symbols = builder.readingForKeys(String(letters.suffix(tailLength)) + raw.keys) else { return nil }
      let mergedReading = symbols + (builder.toneMark(raw.toneKey) ?? "")
      let chosen = String(item.display.dropFirst(prefix.count))
      guard !chosen.isEmpty else { return nil }
      var replacements: [AlternativeReplacement] = []
      if !prefix.isEmpty { replacements.append(.init(key: prefix, value: prefix, kind: .english)) }
      replacements.append(.init(key: mergedReading, value: chosen, kind: .chinese))
      return .init(
        replacements: replacements,
        learnedKeyseq: letters + raw.keys + String(raw.toneKey),
        keyOffset: target.keyOffset,
        keyCount: 2
      )
    }
    return nil
  }

  /// 英文節點的字母序列若恰好組成單一合法音節（要求逐鍵前進），回傳其查詢用讀音（無聲調，等同陰平）。
  func phoneticReading(forLetters letters: String) -> String? {
    var trial = composer
    trial.clear()
    trial.phonabetCombinationCorrectionEnabled = false
    trial.receiveSequence(letters, isRomaji: false)
    guard trial.isPronounceable, !trial.hasIntonation() else { return nil }
    let occupied = [trial.consonant.value, trial.semivowel.value, trial.vowel.value]
      .filter { !$0.isEmpty }.count
    guard occupied == letters.count else { return nil }
    return trial.phonabetKeyForQuery(pronounceableOnly: true)
  }

  /// 執行計畫：移除目標的 `count` 個 key，依序登記、插入並釘選每個替換項。
  /// 分兩個階段：登記階段（尚未動到組字器）失敗時回 `.failedBeforeMutation`，
  /// 呼叫端不應回補；一旦開始動組字器（dropKey 之後）才失敗，回 `.failedAfterMutation`，
  /// 呼叫端才需要回補。
  func performAlternativeApplication(
    _ plan: AlternativeApplicationPlan,
    at keyOffset: Int,
    replacing count: Int
  )
    -> AlternativeApplicationOutcome {
    // 階段一：字面與英文 gram 先登記，讓重新插入的節點在建立時就能取得這些 gram。
    // 此時組字器尚未被動過，失敗時呼叫端不可回補（否則會把原有 key 複製一份）。
    for replacement in plan.replacements {
      switch replacement.kind {
      case .chinese: break
      case .english:
        guard currentLM.registerRuntimeEnglishWordGrams(for: replacement.value) else { return .failedBeforeMutation }
      case .literal:
        guard currentLM.registerAlternativeLiteral(reading: replacement.key, value: replacement.value)
        else { return .failedBeforeMutation }
      }
    }
    // 階段二：自此開始動組字器，任何失敗都得靠呼叫端回補。
    assembler.cursor = keyOffset + count
    for _ in 0 ..< count {
      guard (try? assembler.dropKey(direction: .rear)) != nil else { return .failedAfterMutation }
    }
    // dropKey(.rear) 之後游標落在 keyOffset；先逐一插入新 key。
    for replacement in plan.replacements {
      guard (try? assembler.insertKey(replacement.key)) != nil else { return .failedAfterMutation }
    }
    // 組字器自身持有一份與 currentLM 世代計數器脫鉤的節點查詢快取（`Homa.Assembler` 內部的
    // `gramQueryCache`），剛才登記的字面／英文 gram 不會讓它自動失效；`updateUnigramData()`
    // 是唯一能讓這份快取失效的公開手段（其底層即 `assignNodes(updateExisting: true)`），
    // 會重新查詢並同步「整個緩衝區」內既有節點的元圖陣列，讓新登記的內容能被下方的
    // `overrideCandidate` 找到。字面 gram 的分數極低（−114），排序必定殿後，所以其他節點
    // 重新同步後的目前選中值不會變動，既有釘選得以留存；此處接受「重建整個幅節圖」的成本，
    // 因為這只會在使用者主動套用替代文字列時執行一次，並非高頻路徑。
    guard updateUnigramData() else { return .failedAfterMutation }
    for (index, replacement) in plan.replacements.enumerated() {
      guard assembler.overrideCandidate(
        .init(keyArray: [replacement.key], value: replacement.value),
        at: keyOffset + index,
        overrideType: .withSpecified,
        isExplicitlyOverridden: true,
        enforceRetokenization: false
      ) else { return .failedAfterMutation }
    }
    return .succeeded
  }

  /// 盡力回補：移除已插入的新 key，依序插回原 key，還原游標。
  func rollbackAlternativeApplication(
    originalKeys: [String],
    at keyOffset: Int,
    restoringCursor cursor: Int
  ) {
    while assembler.cursor > keyOffset, (try? assembler.dropKey(direction: .rear)) != nil {}
    assembler.cursor = Swift.min(keyOffset, assembler.length)
    for key in originalKeys { _ = try? assembler.insertKey(key) }
    assembler.cursor = Swift.min(cursor, assembler.length)
  }
}

// MARK: - 打字時套用已記住的解讀（參考規格 8.6）

extension InputHandlerProtocol {
  /// 音節剛入格（游標在其後方）時，以（原始鍵序, 前文）查詢記住的解讀 token，命中即直接套用。
  /// 合併類優先：前一節點為英文節點時，先以「英文 key＋音節鍵序」查詢。
  /// english／phonetic 由既有的空白鍵判定處理，這裡不動。回傳是否有套用。
  /// - Parameter rawKeys: 本音節的原始鍵序含聲調鍵字面（陰平為尾端半形空白）。
  @discardableResult
  func applyRememberedAlternativeIfAny(rawKeys: String) -> Bool {
    guard isAlternativeListAvailable else { return false }
    let keys = assembler.actualKeys
    let syllableOffset = assembler.cursor - 1
    guard keys.indices.contains(syllableOffset) else { return false }
    let normalizedRawKeys = rawKeys.lowercased()
    guard !normalizedRawKeys.isEmpty else { return false }
    if let letters = englishNodeKey(endingAt: syllableOffset),
       let token = currentLM.fetchInterpretationToken(
         keyseq: letters + normalizedRawKeys,
         context: precedingContextText(beforeKeyOffset: syllableOffset - 1)
       ),
       AlternativeToken.mergeLength(of: token) != nil {
      let target = AlternativeTarget(
        keyOffset: syllableOffset - 1,
        keyCount: 2,
        segmentIndex: displaySegmentIndex(containingKeyOffset: syllableOffset)
      )
      if let item = alternativeItems(for: target).first(where: { $0.token == token }),
         applyAlternative(item, target: target, learn: false, respectCursorPreference: false) {
        return true
      }
      // 合併項無法重建（詞庫變動等）：不直接失敗，改走下方的單音節查詢。
    }
    guard let token = currentLM.fetchInterpretationToken(
      keyseq: normalizedRawKeys,
      context: precedingContextText(beforeKeyOffset: syllableOffset)
    ) else { return false }
    guard token != AlternativeToken.english, token != AlternativeToken.phonetic else { return false }
    let target = AlternativeTarget(
      keyOffset: syllableOffset,
      keyCount: 1,
      segmentIndex: displaySegmentIndex(containingKeyOffset: syllableOffset)
    )
    guard let item = alternativeItems(for: target).first(where: { $0.token == token }) else { return false }
    return applyAlternative(item, target: target, learn: false, respectCursorPreference: false)
  }
}
