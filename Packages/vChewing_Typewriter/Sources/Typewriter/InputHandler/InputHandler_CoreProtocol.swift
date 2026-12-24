// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - InputHandlerProtocol

/// 該檔案乃輸入調度模組的核心部分，主要承接型別初期化內容、協定內容、以及
/// 被封裝的「與 Homa 組字引擎和 Tekkon 注拼引擎對接的」各種工具函式。
/// 注意：不要把 composer 注拼槽與 compositor 組字器這兩個概念搞混。
@MainActor
public protocol InputHandlerProtocol: AnyObject {
  associatedtype Session: SessionCoreProtocol & CtlCandidateDelegate
    where Session.Handler == Self
  typealias State = IMEState
  typealias Composer = Tekkon.Composer
  typealias Assembler = Homa.Assembler
  typealias KeyValuePaired = Homa.CandidatePair
  typealias Phonabet = Tekkon.Phonabet

  // MARK: - Type Properties

  static var keySeparator: String { get }

  // MARK: - Properties

  /// 委任物件 (SessionCtl)，以便呼叫其中的函式。
  var session: Session? { get set }

  var prefs: PrefMgrProtocol { get set }
  var errorCallback: ((String) -> ())? { get set }
  var notificationCallback: ((String) -> ())? { get set }
  var pomSaveCallback: (() -> ())? { get set }
  var filterabilityChecker: ((_ state: IMEStateData) -> Bool)? { get set }
  var markingTooltipGenerator: ((_ state: State) -> (tooltip: String, colorState: TooltipColorState))? { get set }
  var isJISKeyboard: (() -> Bool)? { get set }
  var narrator: (any SpeechNarratorProtocol)? { get set }

  var currentLM: LMAssembly.LMInstantiator { get set }

  /// 用來記錄「叫出選字窗前」的游標位置的變數。
  var backupCursor: Int? { get set }

  /// 當前的打字模式。
  var currentTypingMethod: TypingMethod { get set }

  var strCodePointBuffer: String { get set } // 內碼輸入專用組碼區
  var calligrapher: String { get set } // 磁帶專用組筆區
  var mixedAlphanumericalBuffer: String { get set } // 混輸暫存 ASCII 緩衝區
  /// 已在選字時寫入學習紀錄的節點。送出時不再更新這些字詞的時間。
  var manuallySelectedPhraseKeys: [FIUUID: Homa.CandidatePair] { get set }
  var composer: Tekkon.Composer { get set } // 注拼槽
  var assembler: Homa.Assembler { get set } // 組字器
}

// MARK: - KeyDropContext

/// KeyDropContext：負責封裝在使用者手動覆寫節點時，於執行刪除鍵（dropKey）前所需
/// 的上下文資訊與重覆寫行為。
///
/// 說明：當使用者在候選節點上做手動覆寫（例如在選字窗內選字），之後若使用刪除
/// 鍵以刪除該節點內的一個子鍵（子讀音），有可能造成剩餘的子鍵被 Homa 重新
/// 分詞或依 LM 權重改選，導致原本手動覆寫不再保有。此結構會在 `dropKey` 被呼叫
/// 時嘗試捕捉目前節點資訊，提供兩種回補策略：
/// 1) `reapplyCombined`：嘗試將刪除後的新鍵陣列（整合後）以整節覆寫套用回組字引擎，
///    使其依然為使用者手動選定的候選。 此方式優先採用，若成功則可保證結果的
///    原子性與一致性。
/// 2) `reapplyPerKey`：當整節覆寫失敗時，退而求其次對刪除後的每個子鍵（remainingKeys）
///    逐一套用單鍵覆寫（single-key override）以重建使用者意圖，避免整節重新分詞
///    造成優先候選不同。
///
/// 注意：這個結構為 `InputHandlerProtocol` 的輔助型別，對 Homa 與 LM 的互動有
/// 明確依賴；在產生 context 時若無法取得需要的上下文（如被覆寫節點、節點長度
/// 與讀音對齊等），則會回傳 `nil` 表示不進行回補處理。
private struct KeyDropContext {
  /// 節點起始位置（相對於組字鍵陣列的索引）。
  let nodeStart: Int
  /// 節點內部的鍵序陣列（通常為注音或拼音鍵序）。
  let keys: [String]
  /// 節點對應的字串資料值陣列（分割成 char 的原始字元陣列）。
  let values: [String]
  /// 在節點內被移除（刪除）的子鍵索引。
  let removedIndex: Int

  /// 刪除指定子鍵後，節點剩下的鍵序陣列（不含被刪除的鍵）。
  var remainingKeys: [String] {
    keys.enumerated().compactMap { $0.offset == removedIndex ? nil : $0.element }
  }

  /// 刪除指定子鍵後，剩下的字串資料值（結合為一個字串）。
  var remainingValue: String {
    values.enumerated().compactMap { $0.offset == removedIndex ? nil : $0.element }.joined()
  }

  /// 生成手動覆寫 DropKey 的上下文。
  /// - Parameters:
  ///   - direction: DropKey 的方向（前方/後方）。
  ///   - inputHandler: 呼叫者（通常為 InputHandler 的實作）。
  /// - Returns: 當可在目前游標位置判定為「手動覆寫」且該節點可安全回補的情況下，
  ///   回傳 `KeyDropContext`；否則回傳 nil。
  static func getManualOverrideKeyDropContext<T: InputHandlerProtocol>(
    for direction: T.Assembler.TypingDirection,
    from inputHandler: T
  )
    -> Self? {
    guard inputHandler.assembler.keys.count > 1 else { return nil }
    guard !inputHandler.assembler.isCursorAtAssemblerEdge(direction: direction) else { return nil }
    let currentAssembly = inputHandler.assembler.assembledSentence
    let cursorAfterTask = switch direction {
    case .front: inputHandler.assembler.cursor + 1
    case .rear: inputHandler.assembler.cursor - 1
    }
    guard currentAssembly.isCursorCuttingRegion(
      cursor: cursorAfterTask
    ) else { return nil }
    let affectedRegionID = currentAssembly.cursorRegionMap[cursorAfterTask]
    guard let affectedRegionID else { return nil }
    let affectedRegion = currentAssembly[affectedRegionID]
    guard affectedRegion.isExplicit else { return nil }
    guard !affectedRegion.isReadingMismatched else { return nil }
    let nodeRange = currentAssembly.contextRange(ofGivenCursor: cursorAfterTask)
    let nodeStart = nodeRange.lowerBound
    let nodeLength = nodeRange.count
    guard nodeLength > 0 else { return nil }
    let values = affectedRegion.asCandidatePair.value.map { String($0) }
    guard values.count == nodeLength else { return nil }
    let removedIndex = switch direction {
    case .front: inputHandler.assembler.cursor - nodeStart
    case .rear: inputHandler.assembler.cursor - 1 - nodeStart
    }
    guard (0 ..< nodeLength).contains(removedIndex) else { return nil }
    return .init(
      nodeStart: nodeStart,
      keys: affectedRegion.keyArray,
      values: values,
      removedIndex: removedIndex
    )
  }

  /// 試圖以「整節」覆寫的方式回補刪除後的節點（若節點已被分割或不存在則失敗）。
  /// - Parameters:
  ///   - target: InputHandler 實例目標。
  /// - Returns: 覆寫成功與否的布林值。
  func reapplyCombined<T: InputHandlerProtocol>(to target: T) -> Bool {
    let startPosition = min(max(nodeStart, 0), target.assembler.length)
    return target.assembler.overrideCandidate(
      .init(keyArray: remainingKeys, value: remainingValue),
      at: startPosition,
      overrideType: .withSpecified,
      isExplicitlyOverridden: true, // <- 此處標記為顯式覆寫存有疑義。
      enforceRetokenization: true
    )
  }

  /// 逐鍵覆寫：當整節回補失敗時，對每個剩餘子鍵試圖進行單鍵覆寫，以恢復原先的節點
  /// 中所選定的字面值。該方法不會變動游標或 marker。
  /// - Parameters:
  ///   - target: InputHandler 實例目標。
  func reapplyPerKey<T: InputHandlerProtocol>(to target: T) {
    for (index, key) in keys.enumerated() where index != removedIndex {
      let value = values[index]
      let newPosition = nodeStart + (index > removedIndex ? index - 1 : index)
      _ = target.assembler.overrideCandidate(
        .init(keyArray: [key], value: value),
        at: min(max(newPosition, 0), target.assembler.length),
        overrideType: .withSpecified,
        isExplicitlyOverridden: true, // <- 此處標記為顯式覆寫存有疑義。
        enforceRetokenization: true
      )
    }
  }
}

// MARK: - KeyboardParser 與 Tekkon 注拼槽排列種類的對應表

extension KeyboardParser {
  /// 轉換為 Tekkon 注拼槽所使用的注音排列種類。
  /// - Remark: 集中維護單一對應表，供 `ensureKeyboardParser()` 與注音提示框
  ///   （`SpellingHintProvider`／`decorateWithSpellingHint(_:)`）共用，避免多處各自維護一份 switch
  ///   而在日後增添排列時彼此失準。
  var tekkonMandarinParser: Tekkon.MandarinParser {
    switch self {
    case .ofStandard: .ofDachen
    case .ofDachen26: .ofDachen26
    case .ofETen: .ofETen
    case .ofHsu: .ofHsu
    case .ofETen26: .ofETen26
    case .ofIBM: .ofIBM
    case .ofMiTAC: .ofMiTAC
    case .ofFakeSeigyou: .ofFakeSeigyou
    case .ofSeigyou: .ofSeigyou
    case .ofStarlight: .ofStarlight
    case .ofAlvinLiu: .ofAlvinLiu
    case .ofHanyuPinyin: .ofHanyuPinyin
    case .ofSecondaryPinyin: .ofSecondaryPinyin
    case .ofYalePinyin: .ofYalePinyin
    case .ofHualuoPinyin: .ofHualuoPinyin
    case .ofUniversalPinyin: .ofUniversalPinyin
    case .ofWadeGilesPinyin: .ofWadeGilesPinyin
    }
  }
}

extension InputHandlerProtocol {
  // MARK: - Functions dealing with Homa.

  public var isCompositorEmpty: Bool { assembler.isEmpty }

  public var isComposerUsingPinyin: Bool { composer.isPinyinMode }

  public var moveCursorAfterSelectingCandidate: Bool {
    /// prefs.cursorPlacementAfterSelectingCandidate 的參數說明：
    /// 此設定用來指定候選字在選字窗內被確認後，游標應該位於何處。
    /// 請注意，「呼出選字窗之前的游標位置」指的是選字窗出現前所記錄的游標位置。
    /// 如果選擇向前推進一格，實際推進的距離會因您偏好的選字游標操作樣式而有所不同。
    /// 有效值只有 0, 1, 2 這三個值。
    /// 0: 什麼也不做；1: 向前推進一格；2: 復原呼出選字窗之前的游標位置。
    prefs.cursorPlacementAfterSelectingCandidate == 1
  }

  public var restoreCursorAfterSelectingCandidate: Bool {
    prefs.cursorPlacementAfterSelectingCandidate == 2
  }

  // MARK: - Extracted methods and functions (Homa).

  public var keySeparator: String { assembler.separator }

  public func clear() {
    clearComposerAndCalligrapher()
    assembler.clear()
    currentLM.purgeInputTokenHashMap()
    currentTypingMethod = .vChewingFactory
    backupCursor = nil
    manuallySelectedPhraseKeys.removeAll()
  }

  public func removeBackupCursor() {
    backupCursor = nil
  }

  public func dodgeInvalidEdgeCursorForCandidateState() {
    guard !prefs.useSCPCTypingMode else { return }
    guard prefs.dodgeInvalidEdgeCandidateCursorPosition else { return }
    guard isInvalidEdgeCursorSituation() else { return }
    backupCursor = assembler.cursor
    switch prefs.useRearCursorMode {
    case false where !assembler.isCursorAtAssemblerEdge(direction: .front):
      try? assembler.moveCursorStepwise(to: .front)
    case true where !assembler.isCursorAtAssemblerEdge(direction: .rear):
      try? assembler.moveCursorStepwise(to: .rear)
    default: break
    }
  }

  public func restoreBackupCursor() {
    guard let theBackupCursor = backupCursor else { return }
    assembler.cursor = Swift.max(Swift.min(theBackupCursor, assembler.length), 0)
    backupCursor = nil
  }

  /// 在組字器內，以給定之候選字（詞音配對）、來試圖在給定游標位置所在之處指定選字處理過程。
  /// 然後再將對應的節錨內的節點標記為「已經手動選字過」。我們稱之為「固化節點」。
  /// - Parameters:
  ///   - value: 給定之候選字（詞音配對）。
  ///   - respectCursorPushing: 若該選項為 true，則會在選字之後始終將游標推送至選字後的節錨的前方。
  ///   - preConsolidate: 在固化節點之前，先鞏固上下文。該選項可能會破壞在內文組字區內就地輪替候選字詞時的體驗。
  ///   - skipObservation: 不要讓漸退記憶模組對此做出觀察。
  public func consolidateNode(
    candidate: CandidateInState,
    respectCursorPushing: Bool = true,
    preConsolidate: Bool = false,
    skipObservation: Bool = false,
    explicitlyChosen: Bool = false
  ) {
    let theCandidate: Homa.CandidatePair = .init(candidate)

    // 英文前綴補全：候選與節點皆為英文 key 但不同 → 以整詞替換節點。
    if applyEnglishCompletionIfNeeded(candidate: theCandidate) {
      if moveCursorAfterSelectingCandidate, respectCursorPushing {
        try? assembler.jumpCursorBySegment(to: .front)
      }
      return
    }

    // 注音／英文混合輸入：跨解讀互換候選（候選 keyArray 與節點 key 分屬
    // 英文／注音兩種解讀）無法以一般覆寫流程套用，須先就地重斷詞。
    if applyCrossInterpretationSwapIfNeeded(
      candidate: theCandidate, explicitlyChosen: explicitlyChosen
    ) {
      if explicitlyChosen {
        noteManualPhraseSelection(
          keyArray: theCandidate.keyArray, value: theCandidate.value, at: actualNodeCursorPosition
        )
      }
      if moveCursorAfterSelectingCandidate, respectCursorPushing {
        try? assembler.jumpCursorBySegment(to: .front)
      }
      return
    }

    let preservedSentenceBeforeConsolidation = assembler.assembledSentence
    let preservedCursorPosition = actualNodeCursorPosition
    let start = homaCandidateCursorType == .placedFront
      ? assembler.cursor - theCandidate.segLength : assembler.cursor
    let fragments = splitFragments(
      of: preservedSentenceBeforeConsolidation, around: start ..< start + theCandidate.segLength
    )
    // 隱藏層只在選取時加入對應的節點。預覽結束時會還原整個組字器。
    if !fetchRawQueriedCandidatesFromAssembler().contains(where: { $0.pair == theCandidate }),
       let hidden = currentLM.hiddenExternalUnigramsFor(keyArray: theCandidate.keyArray)
       .first(where: { $0.current == theCandidate.value }) {
      assembler.supplyCandidate(hidden, startingAt: start)
    }

    /// 必須先鞏固當前組字器游標上下文、以消滅意料之外的影響，但在內文組字區內就地輪替候選字詞時除外。
    if preConsolidate { consolidateCursorContext(with: theCandidate) }

    // 先嘗試用 POM 建議覆寫（如果有完全匹配的記憶）。
    let pomSuggestion = retrievePOMSuggestions(apply: false)
      .first(where: {
        $0.0 == theCandidate.keyArray.joined(separator: assembler.separator)
          && $0.1.current == theCandidate.value
      })
    var overrideTaskResult = false
    defer {
      if explicitlyChosen, overrideTaskResult,
         let hit = assembler.assembledSentence.findGram(at: preservedCursorPosition),
         hit.gram.isExplicit, hit.gram.asCandidatePair == theCandidate {
        noteManualPhraseSelection(
          keyArray: theCandidate.keyArray, value: theCandidate.value, at: hit.range.lowerBound,
          fragments: fragments
        )
      }
    }
    if pomSuggestion != nil {
      // 強制 retokenization 並用 withSpecified 覆寫
      overrideTaskResult = assembler.overrideCandidate(
        .init(keyArray: theCandidate.keyArray, value: theCandidate.value),
        at: actualNodeCursorPosition,
        overrideType: .withSpecified,
        isExplicitlyOverridden: explicitlyChosen,
        enforceRetokenization: true,
        startingAt: start
      )
      if overrideTaskResult { restoreSplitFragments(fragments) }
    }
    // 若無 POM 建議或覆寫失敗，走原有覆寫流程
    if !overrideTaskResult {
      var pomObservation: Homa.PerceptionIntel?
      var pomObservationPrimary: Homa.PerceptionIntel?
      var pomObservation2ndary: Homa.PerceptionIntel?
      var attempt = 0
      while attempt < 4, !overrideTaskResult {
        attempt += 1
        let enforce = attempt % 2 == 0 // 偶數次強制 retokenization
        overrideTaskResult = assembler.overrideCandidate(
          theCandidate, at: actualNodeCursorPosition,
          overrideType: .withSpecified,
          isExplicitlyOverridden: explicitlyChosen,
          enforceRetokenization: enforce,
          startingAt: start
        ) { perceptionIntel in
          if attempt % 2 == 1 {
            pomObservationPrimary = perceptionIntel
          } else {
            pomObservation2ndary = perceptionIntel
          }
        }
        // 若首輪覆寫失敗且尚未鞏固上下文（preConsolidate==false），
        // 可能是因為多段詞節點不含單段詞 keyArray（例：「多期」多段詞
        // 無法直接匹配「奇」的單段詞 keyArray）。此時先鞏固上下文以拆分多段詞，
        // 後續重試才能成功匹配 keyArray 並觸發 POM 記憶。
        if !overrideTaskResult, attempt == 1, !preConsolidate {
          consolidateCursorContext(with: theCandidate)
        }
        if !overrideTaskResult, attempt == 2 {
          let contextualTargets = [
            pomObservationPrimary
              .map { (ngramKey: $0.contextualizedGramKey, candidate: $0.candidate) },
            pomObservation2ndary
              .map { (ngramKey: $0.contextualizedGramKey, candidate: $0.candidate) },
          ].compactMap { $0 }
          if !contextualTargets.isEmpty {
            currentLM.bleachSpecifiedPOMSuggestions(targets: contextualTargets)
          }
          let candidateTargets = [
            pomObservationPrimary?.candidate,
            pomObservation2ndary?.candidate,
          ].compactMap { $0 }
          if !candidateTargets.isEmpty {
            currentLM.bleachSpecifiedPOMSuggestions(targets: Array(Set(candidateTargets)))
          }
          pomObservationPrimary = nil
          pomObservation2ndary = nil
        }
      }
      if !overrideTaskResult { return }
      restoreSplitFragments(fragments)
      pomObservation = pomObservation2ndary ?? pomObservationPrimary
      if let adjustedObservation = Homa.makePerceptionIntel(
        previouslyAssembled: preservedSentenceBeforeConsolidation,
        currentAssembled: assembler.assembledSentence,
        cursor: preservedCursorPosition
      ) {
        pomObservation = adjustedObservation
      }
      guard let pomObservation else { return }
      pomProcessing: if pomObservation.scoreFromLM > -12,
                        prefs.fetchSuggestionsFromPerceptionOverrideModel {
        if skipObservation { break pomProcessing }
        vCLog("POM: Start Observation.")
        prefs.failureFlagForPOMObservation = true
        currentLM.memorizePerception(
          (pomObservation.contextualizedGramKey, pomObservation.candidate),
          timestamp: Date().timeIntervalSince1970,
          saveCallback: pomSaveCallback
        )
        prefs.failureFlagForPOMObservation = false
      }
    }

    if moveCursorAfterSelectingCandidate, respectCursorPushing {
      try? assembler.jumpCursorBySegment(to: .front)
    }
  }

  public func previewCurrentCandidateAtCompositionBuffer() {
    guard let session = session, session.state.type == .ofCandidates,
          let highlightedPair = session.state.currentCandidate
    else {
      return
    }
    // 完整快照組字器（含 Node 的硬拷貝）並整體還原，而非只還原節點覆寫鏡照、組句結果、
    // 游標與 marker 這幾項。C 的 `applyEnglishCompletionIfNeeded`（與 B 的
    // `applyCrossInterpretationSwapIfNeeded`）會透過 dropKey／insertKey 直接改動
    // `assembler.keys`（原始鍵陣列），若只做淺層還原，`keys` 會在預覽結束後
    // 繼續殘留變動、與已還原的組句結果互相矛盾。`Homa.Assembler(from:)` 即為此需求
    // 而生的深拷貝建構子（見其文件註解），故整顆置換回去最為安全。
    // 在副本上預覽，保留原本的節點識別碼供遞交時辨識手選紀錄。
    let assemblerBackup = assembler
    assembler = Homa.Assembler(from: assemblerBackup)
    defer { assembler = assemblerBackup }
    var theState = session.state
    consolidateNode(
      candidate: highlightedPair,
      respectCursorPushing: false,
      preConsolidate: prefs.consolidateContextOnCandidateSelection,
      skipObservation: true
    )
    theState.data.displayTextSegments = compositionBufferDisplayTextSegments()
    theState.data.rawDisplayTextSegments = rawDisplayTextSegmentsIfNeeded
    theState.data.cursor = convertCursorForDisplay(assembler.cursor)
    let markerBackup = assembler.marker
    if assembler.isCursorAtAssemblerEdge(direction: .front) {
      try? assembler.jumpCursorBySegment(to: .rear, isMarker: true)
    } else if assembler.isCursorAtAssemblerEdge(direction: .rear) {
      try? assembler.jumpCursorBySegment(to: .front, isMarker: true)
    } else {
      try? assembler.jumpCursorBySegment(to: prefs.useRearCursorMode ? .front : .rear, isMarker: true)
    }
    theState.data.marker = assembler.marker
    assembler.marker = markerBackup
    session.state = theState // 直接就地取代，不經過 switchState 處理，免得選字窗被重新載入。
    session.updateCompositionBufferDisplay()
  }

  /// 給注拼槽指定注音排列或拼音輸入種類之後，將注拼槽內容清空。
  public func ensureKeyboardParser() {
    composer.ensureParser(arrange: currentKeyboardParserType.tekkonMandarinParser)
    composer.clear()
    composer.phonabetCombinationCorrectionEnabled = prefs.autoCorrectReadingCombination
      && !prefs.mixedAlphanumericalEnabled
  }

  public func clearComposerAndCalligrapher() {
    calligrapher.removeAll()
    composer.clear()
    mixedAlphanumericalBuffer.removeAll()
    strCodePointBuffer.removeAll()
  }

  func syncComposerWithMixedAlphanumericalBuffer() {
    var rebuiltComposer = composer
    rebuiltComposer.clear()
    guard !mixedAlphanumericalBuffer.isEmpty else {
      composer = rebuiltComposer
      return
    }
    let isFullyParserCovered = mixedAlphanumericalBuffer.allSatisfy {
      rebuiltComposer.inputValidityCheck(charStr: $0.description)
    }
    guard isFullyParserCovered else {
      composer = rebuiltComposer
      return
    }
    rebuiltComposer.receiveSequence(mixedAlphanumericalBuffer, isRomaji: false)
    if !rebuiltComposer.isPronounceable {
      rebuiltComposer.clear()
    }
    composer = rebuiltComposer
  }

  /// 將英文段落以單鍵節點插入組字器（注音／英文混合輸入模式）。
  ///
  /// key 為段落的全小寫形式、value 為大小寫如實的原文（由執行期 gram 提供、
  /// 權重領先於詞頻表變體）。段落與其他注音節點同存於組字區，直至使用者遞交。
  /// - Parameters:
  ///   - segment: 英文段落（大小寫如實）。
  ///   - appendSpaceNode: 是否在英文節點之後追加一個空白節點（Space 確認時使用，
  ///     以保留英文詞距）。
  /// - Returns: 插入成功與否。失敗時（詞頻功能未啟用、段落不符合英文 key
  ///   正規形式、或組字器拒收）呼叫端應回退既有的直接遞交路徑。
  @discardableResult
  func insertEnglishSegmentIntoAssembler(_ segment: String, appendSpaceNode: Bool = false) -> Bool {
    guard prefs.mixedAlphanumericalEnabled else { return false }
    guard currentLM.registerRuntimeEnglishWordGrams(for: segment) else { return false }
    guard (try? assembler.insertKey(segment.lowercased())) != nil else { return false }
    if appendSpaceNode {
      // 空白節點插入失敗（理論上不會發生）不影響英文節點本身。
      try? assembler.insertKey(" ")
    }
    retrievePOMSuggestions(apply: true)
    return true
  }

  /// 檢查「結尾恰好落在游標位置」的節點是否為英文節點（單鍵、全小寫字母 key），
  /// 是的話回傳其 value（大小寫如實的原文）。供 BackSpace 的「英文節點重開緩衝」使用。
  func englishSegmentEndingAtCursor() -> String? {
    let cursor = assembler.cursor
    guard cursor > 0 else { return nil }
    var position = 0
    for gramInPath in assembler.assembledSentence {
      let nextPosition = position + gramInPath.keyArray.count
      defer { position = nextPosition }
      guard nextPosition >= cursor else { continue }
      guard nextPosition == cursor else { return nil }
      guard gramInPath.keyArray.count == 1, let key = gramInPath.keyArray.first else { return nil }
      guard key.range(of: "^[a-z]+$", options: .regularExpression) != nil else { return nil }
      return gramInPath.value
    }
    return nil
  }

  /// 就地增刪詞之後，需要就地更新游標上下文單元圖資料。
  public func updateUnigramData() -> Bool {
    (try? assembler.assignNodes(updateExisting: true)) != nil
  }

  /// 警告：該參數僅代指組音區/組筆區域與組字區在目前狀態下被視為「空」。
  public var isConsideredEmptyForNow: Bool {
    switch currentTypingMethod {
    case .haninKeyboardSymbol:
      true
    case .codePoint, .romanNumerals:
      strCodePointBuffer.isEmpty
    case .vChewingFactory:
      assembler.isEmpty
        && isComposerOrCalligrapherEmpty
    }
  }

  /// 要拿給 Homa 使用的特殊游標位址，用於各種與節點判定有關的操作。
  /// - Remark: 該參數僅用於節點判定與 POM 查詢，不得直接替代候選字詞清單 API 所需的原始 cursor 資料。
  public var actualNodeCursorPosition: Int {
    // 防止指向虛位；`assembler.length` 表示最前端的虛位（cursor 可達）。
    // `actualNodeCursorPosition` 應回傳對應 `assembler.keys.indices` 的真實索引。
    let validIndices = assembler.keys.indices
    let atFrontEdge = assembler.isCursorAtAssemblerEdge(direction: .front)
    let atRearEdge = assembler.isCursorAtAssemblerEdge(direction: .rear)
    let delta = ((atFrontEdge || !prefs.useRearCursorMode) && !atRearEdge ? 1 : 0)
    let pos = Swift.min(
      assembler.cursor - delta,
      validIndices.last ?? validIndices.upperBound
    )
    return Swift.max(pos, 0)
  }

  public var homaCandidateCursorType: Homa.Assembler.CandidateCursor {
    switch prefs.useRearCursorMode {
    case false where assembler.isCursorAtAssemblerEdge(direction: .rear): .placedRear
    case true where assembler.isCursorAtAssemblerEdge(direction: .front): .placedFront
    case false: .placedFront
    case true: .placedRear
    }
  }

  public func activePOMCandidateValues() -> [String] {
    retrievePOMSuggestions(apply: false).map { $0.1.current }
  }

  // MARK: - Extracted methods and functions (Tekkon).

  var isComposerOrCalligrapherEmpty: Bool {
    if !strCodePointBuffer.isEmpty { return false }
    if !mixedAlphanumericalBuffer.isEmpty { return false }
    return prefs.cassetteEnabled ? calligrapher.isEmpty : composer.isEmpty
  }

  /// 獲取與當前注音排列或拼音輸入種類有關的標點索引鍵，以英數下畫線「_」結尾。
  var currentKeyboardParser: String { currentKeyboardParserType.name + "_" }
  var currentKeyboardParserType: KeyboardParser {
    .init(rawValue: prefs.keyboardParser) ?? .ofStandard
  }

  /// 返回前一個游標位置的可解析的漢字筆畫。
  /// 返回的內容分別是：「完整讀音」「去掉聲調的讀音」「是否有聲調」。
  var previousParsableCalligraph: String? {
    if assembler.cursor == 0 { return nil }
    let cursorPrevious = max(assembler.cursor - 1, 0)
    return assembler.actualKeys[cursorPrevious]
  }

  /// 返回前一個游標位置的可解析的漢字讀音。
  /// 返回的內容分別是：「完整讀音」「去掉聲調的讀音」「是否有聲調」。
  var previousParsableReading: (String, String, Bool)? {
    if assembler.cursor == 0 { return nil }
    let cursorPrevious = max(assembler.cursor - 1, 0)
    let rawData = assembler.actualKeys[cursorPrevious]
    let components = rawData.map(\.description)
    var hasIntonation = false
    for neta in components {
      let char = neta.unicodeScalars.first
      guard let char else { return nil }
      if !Tekkon.allowedPhonabets.contains(char) || neta == " " { return nil }
      if Tekkon.allowedIntonations.contains(char) { hasIntonation = true }
    }
    if hasIntonation, components.count == 1 { return nil } // 剔除純聲調之情形
    let rawDataSansIntonation = hasIntonation ? components.dropLast(1).joined() : rawData
    return (rawData, rawDataSansIntonation, hasIntonation)
  }

  var readingForDisplay: String {
    if !prefs.cassetteEnabled {
      let currentReading = composer.getInlineCompositionForDisplay(
        isHanyuPinyin: prefs.showHanyuPinyinInCompositionBuffer
      )
      return currentReading.isEmpty ? mixedAlphanumericalBuffer : currentReading
    }
    if !prefs.showTranslatedStrokesInCompositionBuffer { return calligrapher }
    return calligrapher.map(\.description).map {
      currentLM.convertCassetteKeyToDisplay(char: $0)
    }.joined()
  }

  func isInvalidEdgeCursorSituation(givenCursor: Int? = nil) -> Bool {
    let cursorToCheck = givenCursor ?? assembler.cursor
    // prefs.useRearCursorMode 為 0 (false) 時（macOS 注音選字），最後方的游標位置不合邏輯。
    // prefs.useRearCursorMode 為 1 (true) 時（微軟新注音選字），最前方的游標位置不合邏輯。
    // 註：cursor == 0 的時候為最後方。方法遵循 `assembler.isCursorAtAssemblerEdge(` 的實作。
    switch prefs.useRearCursorMode {
    case false where cursorToCheck == 0: return true
    case true where cursorToCheck == assembler.length: return true
    default: return false
    }
  }

  /// 獲取當前標記得範圍。這個函式只能是函式、而非只讀變數。
  /// - Returns: 當前標記範圍。
  func currentMarkedRange() -> Range<Int> {
    assembler.currentMarkedRange()
  }

  /// 偵測是否出現游標切斷組字區內字符的情況
  func isCursorCuttingChar(isMarker: Bool = false) -> Bool {
    assembler.isCursorCuttingChar(isMarker: isMarker)
  }

  /// 用以組建關聯詞語陣列的函式，生成的內容不包含重複的結果。
  /// - Parameter pairs: 給定的詞音配對陣列。
  /// - Returns: 抓取到的關聯詞語陣列。
  /// 不會是 nil，但那些負責接收結果的函式會對空白陣列結果做出正確的處理。
  func generateArrayOfAssociates(withPairs pairs: [Homa.CandidatePair]) -> [(
    keyArray: [String],
    value: String
  )] {
    currentLM.lookupHub.associatedCandidates(forPairs: pairs)
  }

  /// 用以組建關聯詞語陣列的函式，生成的內容不包含重複的結果。
  /// - Parameter pair: 給定的詞音配對。
  /// - Returns: 抓取到的關聯詞語陣列。
  /// 不會是 nil，但那些負責接收結果的函式會對空白陣列結果做出正確的處理。
  func generateArrayOfAssociates(withPair pair: Homa.CandidatePair) -> [(
    keyArray: [String],
    value: String
  )] {
    currentLM.lookupHub.associatedCandidates(forPair: pair)
  }

  /// 用來計算離當前游標最近的一個節點邊界的距離的函式。
  /// - Parameter direction: 文字輸入方向意義上的方向。
  /// - Returns: 邊界距離。
  func getStepsToNearbyNodeBorder(direction: Homa.Assembler.TypingDirection) -> Int {
    let (currentCursor, currentMarker) = (assembler.cursor, assembler.marker)
    try? assembler.jumpCursorBySegment(to: direction)
    let newCursor = assembler.cursor
    let result = abs(newCursor - currentCursor)
    // 還原游標位置。
    assembler.cursor = currentCursor
    assembler.marker = currentMarker
    return result
  }

  /// 獲取候選字詞（包含讀音）陣列資料內容。
  func generateArrayOfCandidates(fixOrder: Bool = true) -> [CandidateInState] {
    /// 警告：不要對游標前置風格使用 nodesCrossing，否則會導致游標行為與 macOS 內建注音輸入法不一致。
    /// 微軟新注音輸入法的游標後置風格也是不允許 nodeCrossing 的。
    let rawCandidates = fetchRawQueriedCandidatesFromAssembler(includeUnlearnedHidden: false)
    var arrCandidates = rawCandidates.map(\.pair)

    if arrCandidates.isEmpty { return hiddenExternalCandidates(forSpansOf: []) }
    // 決定是否根據漸退記憶模組的建議來調整候選字詞的順序。
    let skipPOMHandling: Bool = fixOrder
      || !prefs.fetchSuggestionsFromPerceptionOverrideModel
      || prefs.useSCPCTypingMode
      || currentTypingMethod != .vChewingFactory
    switch skipPOMHandling {
    case false:
      let arrSuggestedUnigrams: [(String, Homa.Gram)] = retrievePOMSuggestions(
        apply: false,
        rawCandidates: rawCandidates
      )
      let arrSuggestedCandidates: [Homa.CandidatePair] = arrSuggestedUnigrams.map {
        Homa.CandidatePair(
          keyArray: $0.1.keyArray,
          value: $0.1.current
        )
      }

      let rawCandidateSignatures: Set<Homa.CandidatePair> = Set(
        arrCandidates.map(makeCanonicalPair(from:))
      )
      let filteredSuggestedCandidates = arrSuggestedCandidates.filter {
        rawCandidateSignatures.contains(makeCanonicalPair(from: $0))
      }
      arrCandidates = filteredSuggestedCandidates + arrCandidates
      arrCandidates = deduplicateCandidatesPreservingOrder(arrCandidates)
      arrCandidates = arrCandidates.stableSort { $0.keyArray.count > $1.keyArray.count }
    case true: break
    }

    // 固定順序、逐字選字與非注音候選沿用原順序。倚天單字序列仍在此後套用。
    if !fixOrder, currentTypingMethod == .vChewingFactory,
       !prefs.useSCPCTypingMode, !prefs.cassetteEnabled,
       candidateZhuyinReadings.contains(assembler.keys[actualNodeCursorPosition].first) {
      arrCandidates = rankCandidatesByComposition(arrCandidates)
    }

    if currentTypingMethod == .vChewingFactory,
       let eTenCandidates = segregateCandidatesForETenDOS(from: arrCandidates) {
      eTenSequenceEnforcement: if prefs.enforceETenDOSCandidateSequence || prefs.useSCPCTypingMode {
        let seq4ETen = currentLM.lookupHub.supplementalValues(
          for: eTenCandidates.reading,
          strategy: .configuredLookup
        )
        guard !seq4ETen.isEmpty else { break eTenSequenceEnforcement }
        let arrSeq4ETen: [Homa.CandidatePair] = seq4ETen.map {
          .init(key: eTenCandidates.reading, value: $0)
        }
        arrCandidates = eTenCandidates.longerSegments + deduplicateCandidatesPreservingOrder(
          arrSeq4ETen + eTenCandidates.singleSegments
        )
      } else {
        let supplementalCandidates = supplementalETenSingleKanjiCandidates(
          reading: eTenCandidates.reading,
          existingSingleSegments: eTenCandidates.singleSegments
        )
        // 關閉強制排序時，保留既有候選順序，只把倚天獨有的單漢字候選補到尾端。
        if !supplementalCandidates.isEmpty {
          arrCandidates.append(contentsOf: supplementalCandidates)
        }
      }
    }

    var finalCandidates: [CandidateInState] = arrCandidates.map { ($0.keyArray, $0.value) }
    // 注音／英文混合輸入：追加游標所在節點的跨解讀互換候選。
    finalCandidates.append(contentsOf: crossInterpretationSwapCandidates())
    // 英文節點：追加前綴補全候選（call → called、calls…），與既有候選去重。
    var seenCandidates = Set(finalCandidates.map { $0.keyArray.joined(separator: "-") + "\t" + $0.value })
    for completion in englishCompletionCandidates() {
      let signature = completion.keyArray.joined(separator: "-") + "\t" + completion.value
      guard seenCandidates.insert(signature).inserted else { continue }
      finalCandidates.append(completion)
    }
    // 隱藏層未學過的候選放在清單末端，同讀音、同詞只列一次。
    let hiddenExternal = hiddenExternalCandidates(forSpansOf: finalCandidates)
    if !hiddenExternal.isEmpty {
      var seenPairs = Set(
        finalCandidates.map { "\($0.keyArray.joined(separator: "-"))\t\($0.value)" }
      )
      for candidate in hiddenExternal {
        let signature = "\(candidate.keyArray.joined(separator: "-"))\t\(candidate.value)"
        guard !seenPairs.contains(signature) else { continue }
        seenPairs.insert(signature)
        finalCandidates.append(candidate)
      }
    }
    return finalCandidates
  }

  /// 先比詞長，再比候選與組字區從該詞起點開始的共同前綴，均以 UTF-16 碼元計算。
  /// 同順位保留語言模組的學習結果及漸退記憶順序，不改動組字器或輪替候選清單。
  private func rankCandidatesByComposition(_ candidates: [Homa.CandidatePair]) -> [Homa.CandidatePair] {
    let text = assembler.assembledSentence.map(\.value).joined()
    let cursor = assembler.cursor
    let placedFront = homaCandidateCursorType == .placedFront
    // 前置游標的候選起點隨音節數而異。每個起點只轉換一次讀音與文字座標。
    var suffixes = [Int: Substring]()
    let ranked = candidates.map { candidate in
      let start = placedFront ? max(0, cursor - candidate.segLength) : cursor
      if suffixes[start] == nil {
        suffixes[start] = text.dropFirst(convertCursorForDisplay(start))
      }
      let suffix = suffixes[start] ?? ""
      let units = candidate.value.utf16
      let common = zip(units, suffix.utf16).prefix { $0.0 == $0.1 }.count
      return (pair: candidate, rank: (units.count, common))
    }
    return ranked.stableSort { $0.rank > $1.rank }.map(\.pair)
  }

  /// 依游標方向查詢所有可選區間。即使語言模型只回傳單字，隱藏層仍可能收錄完整詞。
  func hiddenExternalCandidates(forSpansOf candidates: [CandidateInState]) -> [CandidateInState] {
    guard currentLM.config.isExternalLexiconEnabled, LMAssembly.LMInstantiator.externalLexicon != nil,
          !prefs.cassetteEnabled else { return [] }
    // 部分匹配時，現有候選可能包含尚未鍵入的完整讀音。保留這些讀音，再補齊其餘區間。
    var spans = candidates.map(\.keyArray)
    let placedFront = homaCandidateCursorType == .placedFront
    let cursor = assembler.cursor
    let limit = min(assembler.maxSegLength, placedFront ? cursor : assembler.length - cursor)
    let readings = assembler.actualKeys
    var alternatives: [[String]] = [[]]
    for index in 0 ..< limit {
      let position = placedFront ? cursor - index - 1 : cursor + index
      guard readings.indices.contains(position), candidateZhuyinReadings.contains(readings[position]) else { break }
      // 比照 Homa 的四音節複合讀音上限。超過四音或五聲的組合數時，仍查目前組字的完整讀音。
      let options = assembler.keys[position].allValues
      if index < 4, !alternatives.isEmpty, options.count <= 625 / alternatives.count {
        alternatives = alternatives.flatMap { chain in
          options.map { placedFront ? [$0] + chain : chain + [$0] }
        }
        spans += alternatives
      } else {
        alternatives.removeAll()
        let range = placedFront ? position ..< cursor : cursor ..< (position + 1)
        spans.append(Array(readings[range]))
      }
    }
    return currentLM.hiddenExternalUnigramsFor(keyArrays: spans)
      .map { (keyArray: $0.keyArray, value: $0.current) }
  }

  /// 移除重複候選字詞（以讀音 + 詞值做鍵），維持原順序。
  func deduplicateCandidatesPreservingOrder(
    _ candidates: [Homa.CandidatePair]
  )
    -> [Homa.CandidatePair] {
    var seen = Set<Homa.CandidatePair>()
    return candidates.filter { candidate in
      let signature = makeCanonicalPair(from: candidate)
      if seen.contains(signature) { return false }
      seen.insert(signature)
      return true
    }
  }

  private func segregateCandidatesForETenDOS(
    from candidates: [Homa.CandidatePair]
  )
    -> (singleSegments: [Homa.CandidatePair], longerSegments: [Homa.CandidatePair], reading: String)? {
    var (singleSegments, longerSegments): ([Homa.CandidatePair], [Homa.CandidatePair]) = ([], [])
    var singleReadings = Set<String>()
    candidates.forEach { currentPair in
      switch currentPair.keyArray.count {
      case 1:
        if let currentReading = currentPair.keyArray.first {
          singleReadings.insert(currentReading)
          singleSegments.append(currentPair)
        }
      case 2...: longerSegments.append(currentPair)
      default: break // 空 keyArray 候選不合規，直接跳過。
      }
    }
    guard singleReadings.count == 1, let reading = singleReadings.first else { return nil }
    return (singleSegments, longerSegments, reading)
  }

  private func supplementalETenSingleKanjiCandidates(
    reading: String,
    existingSingleSegments: [Homa.CandidatePair]
  )
    -> [Homa.CandidatePair] {
    let existingValues = Set(existingSingleSegments.map(\.value))
    var insertedValues = Set<String>()
    return currentLM.lookupHub.supplementalValues(
      for: reading,
      strategy: .configuredLookup
    ).compactMap { currentValue in
      guard currentValue.count == 1 else { return nil }
      guard currentValue.unicodeScalars.allSatisfy({ $0.properties.isIdeographic }) else {
        return nil
      }
      guard !existingValues.contains(currentValue), !insertedValues.contains(currentValue) else {
        return nil
      }
      insertedValues.insert(currentValue)
      return .init(key: reading, value: currentValue)
    }
  }

  /// 將 POM 建議過濾成適合覆寫的單元圖，會剔除分數低於當前原始候選的項目。
  func filterPOMAppendables(
    from suggestion: LMAssembly.OverrideSuggestion,
    rawCandidates: [Homa.CandidatePairWeighted]
  )
    -> [(String, Homa.Gram)] {
    guard !suggestion.isEmpty else { return [] }

    let separator = assembler.separator
    let rawLookup = rawCandidates.reduce(into: [Homa.CandidatePair: Double]()) { partialResult, item in
      let signature = makeCanonicalPair(from: item.pair)
      let currentScore = item.weight
      if let existingScore = partialResult[signature] {
        partialResult[signature] = max(existingScore, currentScore)
      } else {
        partialResult[signature] = currentScore
      }
    }

    return suggestion.candidates.compactMap { candidate in
      let keyString = candidate.keyArray.joined(separator: separator)
      let suggestedUnigram = Homa.Gram(
        keyArray: candidate.keyArray,
        value: candidate.value,
        score: candidate.probability
      )
      let signature = makeCanonicalPair(keyArray: candidate.keyArray, value: suggestedUnigram.current)
      if let rawScore = rawLookup[signature], suggestedUnigram.probability < rawScore {
        return nil
      }
      return (keyString, suggestedUnigram)
    }
  }

  /// 向漸退引擎詢問可能的選字建議、且套用給組字器內的當前游標位置。
  @discardableResult
  func retrievePOMSuggestions(
    apply: Bool,
    rawCandidates: [Homa.CandidatePairWeighted]? = nil
  )
    -> [(String, Homa.Gram)] {
    var arrResult = [(String, Homa.Gram)]()
    /// 如果逐字選字模式有啟用的話，直接放棄執行這個函式。
    if prefs.useSCPCTypingMode { return arrResult }
    /// 如果這個開關沒打開的話，直接放棄執行這個函式。
    if !prefs.fetchSuggestionsFromPerceptionOverrideModel { return arrResult }
    /// 獲取來自漸退記憶模組的建議結果
    let suggestion = currentLM.fetchPOMSuggestion(
      assembledResult: assembler.assembledSentence,
      cursor: actualNodeCursorPosition,
      timestamp: Date().timeIntervalSince1970
    )
    // 以組字器實際返回的候選字詞權重來過濾 POM 建議：
    // 若建議的分數比當前候選的最高權重還低，則忽略以避免覆寫。
    let rawCandidates = rawCandidates ?? fetchRawQueriedCandidatesFromAssembler()
    let appendables = filterPOMAppendables(from: suggestion, rawCandidates: rawCandidates)
    arrResult.append(contentsOf: appendables)
    if apply {
      if let newestSuggestedCandidate = appendables.last?.1 {
        let overrideBehavior: Homa.Node.OverrideType = suggestion.forceHighScoreOverride
          ? .withSpecified
          : .withTopGramScore
        let cursorForOverride = suggestion.overrideCursor ?? actualNodeCursorPosition
        // 在拆詞前先排除受保護的目標。依字面查找時還要核對實際起點。
        guard let editable = assembler.automaticRange(at: cursorForOverride) else {
          return arrResult.stableSort { $0.1.probability > $1.1.probability }
        }
        var effectiveCursorForOverride = cursorForOverride
        if let gramHit = assembler.assembledSentence.findGram(at: cursorForOverride) {
          if gramHit.gram.keyArray.count > newestSuggestedCandidate.keyArray.count {
            // POM 有時只傳回一個讀音。先查完整詞，避免為了換同音詞拆掉整個節點。
            guard newestSuggestedCandidate.keyArray.count == 1,
                  gramHit.gram.keyArray.contains(newestSuggestedCandidate.keyArray[0]) else {
              return arrResult.stableSort { $0.1.probability > $1.1.probability }
            }
            let pair = Homa.CandidatePair(keyArray: gramHit.gram.keyArray, value: newestSuggestedCandidate.current)
            if (try? assembler.overrideCandidate(
              pair, at: gramHit.range.lowerBound, type: overrideBehavior, enforceRetokenization: true,
              minimumLocation: gramHit.range.lowerBound, maximumLocation: gramHit.range.upperBound
            )) != nil {
              return arrResult.stableSort { $0.1.probability > $1.1.probability }
            }
            guard pomShortToLongAllowed(
              existingScore: gramHit.gram.score, suggestedScore: newestSuggestedCandidate.probability
            ) else {
              return arrResult.stableSort { $0.1.probability > $1.1.probability }
            }
            // 當現有節點比 POM 建議長時（例：多段詞「多期」vs 單段詞「奇」），
            // 先將多段詞拆分為獨立單段詞，後續 literal override 才能正確匹配。
            let grams = gramHit.gram
            let values = grams.value.map(String.init)
            var pos = gramHit.range.lowerBound
            for (i, key) in grams.keyArray.enumerated() where i < values.count {
              try? assembler.overrideCandidate(
                .init(keyArray: [key], value: values[i]),
                at: pos,
                type: overrideBehavior,
                enforceRetokenization: false, minimumLocation: editable.lowerBound,
                maximumLocation: editable.upperBound
              )
              // 記錄與 POM 建議 keyArray 一致的子位置，供後續 override 使用。
              if [key] == newestSuggestedCandidate.keyArray { effectiveCursorForOverride = pos }
              pos += 1
            }
          }
        }
        // POM 建議的 keyArray 僅含 head reading（可能與實際候選的完整 keyArray 不符），
        // 因此一律使用 literal override（不查 keyArray）讓 Homa 按 value 搜尋重疊節點。
        _ = try? assembler.overrideCandidateLiteral(
          newestSuggestedCandidate.current,
          at: effectiveCursorForOverride,
          overrideType: overrideBehavior,
          enforceRetokenization: true,
          minimumLocation: editable.lowerBound, maximumLocation: editable.upperBound
        )
      }
    }
    arrResult = arrResult.stableSort { $0.1.probability > $1.1.probability }
    return arrResult
  }

  // MARK: - POM short->long replacement helper

  /// 判斷是否允許 POM 建議將現有節點由短取代為長（short->long）。
  ///
  /// 條件：建議分數必須超過既有節點分數加上安全餘量（margin）。
  func pomShortToLongAllowed(existingScore: Double, suggestedScore: Double) -> Bool {
    let requiredMargin = 0.5
    return suggestedScore > existingScore + requiredMargin
  }

  func letComposerAndCalligrapherDoBackSpace() {
    _ = prefs.cassetteEnabled
      ? calligrapher = String(calligrapher.dropLast(1))
      : composer.doBackSpace()
  }

  /// 生成標點符號索引鍵頭。
  /// - Parameters:
  ///   - input: 輸入的按鍵訊號。
  ///   - duringComposition: 當前是否正在組字（`state.hasComposition`）。
  ///     僅供半形標點模式下判斷 Ctrl 是否要強制轉換為全形標點之用；
  ///     預設為 `false`，以維持既有呼叫端（例如逐字選字模式判定）的行為不變。
  /// - Returns: 生成的標點符號索引鍵頭。
  func generatePunctuationNamePrefix(
    withKeyCondition input: InputSignalProtocol,
    duringComposition: Bool = false
  )
    -> String? {
    if prefs.halfWidthPunctuationEnabled {
      let hasCtrlOrOption = input.isHoldingAny([.control, .option])
      guard hasCtrlOrOption else { return "_half_punctuation_" }
      // 規格（§3.13、§10 列 19）：組字進行中時，Ctrl（不含 Option）＋標點鍵
      // 必須強制輸出全形標點，即使使用者偏好半形標點。
      // 若組字區為空（閒置狀態），則維持既有的直接放行（nil）語意，
      // 讓 Ctrl/Option 熱鍵可正常穿透給宿主應用；同時刻意不更動 Option
      // 的行為（規格並未提及 Option 應強制全形）。
      guard duringComposition, input.isControlHeld, !input.isOptionHeld else { return nil }
      return "_ctrl_punctuation_"
    }
    // 注意：這一行為 SHIFT+ALT+主鍵盤數字鍵專用，強制無視不同地區的鍵盤在這個按鍵組合下的符號輸入差異。
    // 但如果去掉「input.isMainAreaNumKey」這個限定條件的話，可能會影響其他依賴 Shift 鍵輸入的符號。
    if input.isMainAreaNumKey,
       input.commonKeyModifierFlags == [.option, .shift] {
      return "_shift_alt_punctuation_"
    }
    switch (input.isControlHeld, input.isOptionHeld) {
    case (true, true): return "_alt_ctrl_punctuation_"
    case (true, false): return "_ctrl_punctuation_"
    case (false, true): return "_alt_punctuation_"
    case (false, false): return "_punctuation_"
    }
  }

  /// 生成用以在詞庫內檢索標點符號按鍵資料的檢索字串陣列。
  /// - Parameters:
  ///   - input: 輸入的按鍵訊號。
  ///   - duringComposition: 當前是否正在組字，會轉呼給
  ///     `generatePunctuationNamePrefix(withKeyCondition:duringComposition:)`。
  /// - Returns: 生成的標點符號索引字串。
  func punctuationQueryStrings(input: InputSignalProtocol, duringComposition: Bool = false) -> [String]? {
    /// 如果仍無匹配結果的話，先看一下：
    /// - 是否是針對當前注音排列/拼音輸入種類專門提供的標點符號。
    /// - 是否是需要摁修飾鍵才可以輸入的那種標點符號。
    guard let punctuationNamePrefix = generatePunctuationNamePrefix(
      withKeyCondition: input,
      duringComposition: duringComposition
    ) else {
      return nil
    }
    var result: [String] = []
    let inputText = input.text
    let parser = currentKeyboardParser
    let arrCustomPunctuations: [String] = [punctuationNamePrefix, parser, inputText]
    let customPunctuation: String = arrCustomPunctuations.joined()
    result.append(customPunctuation)
    /// 如果仍無匹配結果的話，看看這個輸入是否是不需要修飾鍵的那種標點鍵輸入。
    let arrPunctuations: [String] = [punctuationNamePrefix, inputText]
    let punctuation: String = arrPunctuations.joined()
    result.append(punctuation)
    return result
  }

  private func fetchRawQueriedCandidatesFromAssembler(
    includeUnlearnedHidden: Bool = true
  )
    -> [Homa.CandidatePairWeighted] {
    assembler.fetchCandidates(
      filter: homaCandidateCursorType == .placedFront ? .endAt : .beginAt,
      includeUnlearnedHidden: includeUnlearnedHidden
    )
  }
}

extension InputHandlerProtocol {
  /// Homa 已內建上下文鞏固邏輯；Typewriter 僅負責將當前游標風格轉譯給 Homa。
  func consolidateCursorContext(with theCandidate: Homa.CandidatePair) {
    try? assembler.consolidateCandidateCursorContext(
      for: theCandidate,
      cursorType: homaCandidateCursorType
    )
  }

  /// 刪除鍵（dropKey）處理：該函式會在必要時判定「當前游標旁是否存在被手動覆寫的
  /// 節點（overridden node）」。若該情形成立，則會嘗試以兩個步驟回補使用者的手動
  /// 覆寫意圖，以防止 LM 或 Homa 重新分詞後導致選字被改變。
  ///
  /// 假設游標/候選/刪除方向的範例為：`(0, A1-B1-C1, front)` 與 `(3, X1-Y1-Z1, rear)`。
  /// 在刪除其中一個鍵後，期望的結果分別為 `(0, B1-C1)` 以及 `(2, X1-Y1)`。
  /// 然而，實際上，由於不同候選項之分數可能會導致排序變化，結果可能會變成
  /// `(0, B2-C2)` 與 `(2, X2-Y2)`。
  /// 類似情形還有：`(1, A1-B1-C1, front)` 與 `(2, X1-Y1-Z1, rear)`，
  /// 預期結果為 `(1, A1-C1)` 與 `(1, X1-Z1)`，但實際上可能因候選分數差異
  /// 而變成 `(1, A2-C2)` 與 `(1, X2-Z2)`。敝 API 得負責避免上述情況發生、
  /// 以維持使用者對手動覆寫（override）之預期行為。
  ///
  /// 回補策略：
  /// 1) 先判斷該刪除是否會導致游標切斷目前覆寫的節點。若是，則產生 KeyDropContext 上下文。
  /// 2) 若產生上下文成功，則先執行 `assembler.dropKey(direction:)`，再依序嘗試：
  ///    a. `reapplyCombined`：以整節新鍵陣列做整體覆寫，若成功則早早返回 true。
  ///    b. `reapplyPerKey`：若整節覆寫失敗，則對剩下每個子鍵做單鍵覆寫，嘗試維持使用者之覆寫意圖。
  ///
  /// 其他注意事項：
  /// - 當上下文無法建立時（例如該節點非手動覆寫、節點長度與讀音不對齊、或游標並非
  ///   位於切斷節點的情況），會回退至直接呼叫 `assembler.dropKey` 的行為。
  @discardableResult
  func dropKey(direction: Assembler.TypingDirection) -> Bool {
    // 先嘗試生成手動覆寫的上下文（如果是從選字窗手動覆寫而來），
    // 若無上下文，直接讓 Homa 處理 dropKey。
    let context = KeyDropContext.getManualOverrideKeyDropContext(
      for: direction,
      from: self
    )
    guard let context else {
      guard (try? assembler.dropKey(direction: direction)) != nil else { return false }
      return true
    }
    guard (try? assembler.dropKey(direction: direction)) != nil else { return false }
    guard !context.remainingKeys.isEmpty else { return true }

    if context.reapplyCombined(to: self) {
      return true
    }
    context.reapplyPerKey(to: self)
    return true
  }

  private func makeCanonicalPair(from pair: Homa.CandidatePair) -> Homa.CandidatePair {
    makeCanonicalPair(keyArray: pair.keyArray, value: pair.value)
  }

  private func makeCanonicalPair(keyArray: [String], value: String) -> Homa.CandidatePair {
    Homa.CandidatePair(keyArray: keyArray, value: value)
  }
}

/// 只在首次開啟一般選字窗時建立合法注音讀音集合，排除英文、標點及單獨聲調。
private let candidateZhuyinReadings = Tekkon.MandarinParser.ofDachen.allPossibleReadings

// MARK: - Components for Popup Composition Buffer (PCB) Window.

/// 組字區文字上限。
/// - Remark: 該選項僅對不支援 IMKTextInput 協定的應用有用，就不交給 PrefMgr 了。
let compositorWidthLimit = 20

extension InputHandlerProtocol {
  /// 在爬取組字結果之前，先將即將從組字區溢出的內容遞交出去。
  ///
  /// 在理想狀況之下，組字區多長都無所謂。但是，螢幕浮動組字窗的尺寸是有限的。
  /// 於是，有必要限定組字區的長度。超過該長度的內容會在組句之前先遞交出去，
  /// 使其不再記入最大相似度估算的估算對象範圍。
  /// 用比較形象且生動卻有點噁心的解釋的話，蒼蠅一邊吃一邊屙。
  var commitOverflownComposition: String {
    guard !assembler.assembledSentence.isEmpty,
          assembler.length > compositorWidthLimit,
          let session = session,
          session.clientMitigationLevel >= 2
    else { return "" }
    // 回頭在這裡插上對 Steam 的 Client Identifier 的要求。
    var textToCommit = ""
    while assembler.length > compositorWidthLimit {
      var delta = assembler.length - compositorWidthLimit
      let node = assembler.assembledSentence[0]
      // 即將被推出組字區的英文節點也要記入使用計數。
      if node.keyArray.count == 1, let key = node.keyArray.first, isLearnableEnglishNodeKey(key) {
        currentLM.memorizeEnglishWordUsage(key: key, typedForm: node.value)
      }
      // 開始被推出組字區的中文字詞比照遞交記入長期選字學習；多字詞即使只推出前段也在此記一次，
      // 剩下的讀音會重新組成別的節點，不會重複計數。
      memorizeChineseGramIfLearnable(node)
      if node.isReadingMismatched {
        delta = node.keyArray.count
        textToCommit += node.asCandidatePair.value
      } else {
        delta = min(delta, node.keyArray.count)
        textToCommit += node.asCandidatePair.value.map(\.description)[0 ..< delta].joined()
      }
      let newCursor = max(assembler.cursor - delta, 0)
      assembler.cursor = 0
      if !node.isReadingMismatched { consolidateCursorContext(with: node.asCandidatePair) }
      // 唯音不支援 Bigram，所以無須考慮前後節點「是否需要鞏固」。
      for _ in 0 ..< delta { try? assembler.dropKey(direction: .front) }
      assembler.cursor = newCursor
    }
    return textToCommit
  }
}
