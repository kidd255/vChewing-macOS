// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - 使用者學習資料庫：上下文推導、選字與遞交

extension InputHandlerProtocol {
  /// 目標節點（key 起點為 `keyOffset`）之前、最近一個非純空白（含換行）節點的顯示文字；無則為空字串。
  /// 供解讀偏好的「上下文」欄使用。英文詞後的空白節點會被略過。
  func precedingContextText(beforeKeyOffset keyOffset: Int) -> String {
    var position = 0
    var result = ""
    for gramInPath in assembler.assembledSentence {
      let nextPosition = position + gramInPath.keyArray.count
      guard nextPosition <= keyOffset else { break }
      let value = gramInPath.value
      if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        result = value
      }
      position = nextPosition
    }
    return result
  }

  /// 可學習的英文節點 key：全小寫字母串，且長度 ≥ 2 或本身是詞頻表內的單字母詞（a、i）。
  func isLearnableEnglishNodeKey(_ key: String) -> Bool {
    guard isEnglishSingleNodeKey(key) else { return false }
    return key.count >= 2 || currentLM.isKnownEnglishWord(key)
  }

  /// 前景程式為 macOS 系統驗證對話框（帳號／密碼輸入）時不記錄任何學習資料。
  /// 這是「此客體不學習」的單一判斷來源；MainAssembly 端（例如候選窗右鍵加重）也以此為準。
  public var isLearningSuppressedForCurrentClient: Bool {
    session?.clientBundleIdentifier == "com.apple.SecurityAgent"
  }

  /// 走訪組字器內全部節點，把英文節點記入使用計數（遞交前呼叫；放棄時不呼叫）。
  func memorizeCommittedEnglishSegments() {
    guard !isLearningSuppressedForCurrentClient else { return }
    guard prefs.mixedAlphanumericalEnabled, currentTypingMethod == .vChewingFactory else { return }
    for gramInPath in assembler.assembledSentence {
      guard gramInPath.keyArray.count == 1, let key = gramInPath.keyArray.first else { continue }
      guard isLearnableEnglishNodeKey(key) else { continue }
      currentLM.memorizeEnglishWordUsage(key: key, typedForm: gramInPath.value)
    }
  }

  /// 原始字母緩衝以 ASCII 原文送出時的學習：整段符合 `^[A-Za-z]{2,}$` 才記入
  /// （key 為全小寫、原形為原文）。字母移入組字格的路徑不得呼叫本函式，以免重複計數。
  func memorizeRawLetterSegmentIfWordLike(_ text: String) {
    guard !isLearningSuppressedForCurrentClient else { return }
    guard prefs.mixedAlphanumericalEnabled else { return }
    guard text.range(of: "^[A-Za-z]{2,}$", options: .regularExpression) != nil else { return }
    currentLM.memorizeEnglishWordUsage(key: text.lowercased(), typedForm: text)
  }

  /// 選取範圍把舊詞切開時，兩側各自保留舊詞中的實際文字與讀音。
  /// 字音數量不符的替代文字無從逐字對應，不能照此切割。
  func splitFragments(
    of previous: [Homa.GramInPath], around range: Range<Int>
  ) -> [(start: Int, pair: Homa.CandidatePair)] {
    guard assembler.revisableKeyCount != nil, !range.isEmpty, range.lowerBound >= 0,
          range.upperBound <= previous.totalKeyCount else { return [] }
    var result: [(Int, Homa.CandidatePair)] = []
    for left in [true, false] {
      let position = left ? range.lowerBound : range.upperBound - 1
      guard let old = previous.findGram(at: position), !old.gram.isReadingMismatched else { continue }
      let remainder = left ? old.range.lowerBound ..< range.lowerBound : range.upperBound ..< old.range.upperBound
      guard !remainder.isEmpty else { continue }
      let offset = remainder.lowerBound - old.range.lowerBound
      let keys = Array(old.gram.keyArray.dropFirst(offset).prefix(remainder.count))
      let value = String(old.gram.value.dropFirst(offset).prefix(remainder.count))
      let pair = Homa.CandidatePair(keyArray: keys, value: value)
      guard LMAssembly.LMInstantiator.isLearnableChinesePhrase(keyArray: keys, value: value),
            !currentLM.isPairFiltered(pair: pair) else { continue }
      result.append((remainder.lowerBound, pair))
    }
    return result
  }

  /// 補入只在原詞中出現的殘段。預覽會用組字器的副本，不改動語言模型或資料庫。
  func restoreSplitFragments(_ fragments: [(start: Int, pair: Homa.CandidatePair)]) {
    for (start, pair) in fragments {
      let keys = pair.keyArray
      if assembler.segments[start][keys.count]?.grams.contains(where: {
        $0.keyArray == keys && $0.current == pair.value
      }) != true {
        let hidden = currentLM.hiddenExternalUnigramsFor(keyArray: keys).first { $0.current == pair.value }
        let gram = hidden ?? Homa.Gram(keyArray: keys, current: pair.value, origin: .custom)
        assembler.supplyCandidate(gram, startingAt: start)
      }
      try? assembler.overrideCandidate(pair, at: start, type: .withSpecified, startingAt: start)
    }
  }

  /// 選定且已套用才學習。預覽、Tab 輪替及自動建議都不會走到這裡。
  func noteManualPhraseSelection(
    keyArray: [String], value: String, at keyOffset: Int,
    fragments: [(start: Int, pair: Homa.CandidatePair)] = []
  ) {
    guard !isLearningSuppressedForCurrentClient, currentTypingMethod == .vChewingFactory,
          prefs.fetchSuggestionsFromPerceptionOverrideModel, !prefs.useSCPCTypingMode, !prefs.cassetteEnabled,
          LMAssembly.LMInstantiator.isLearnableChinesePhrase(keyArray: keyArray, value: value),
          assembler.segments.indices.contains(keyOffset),
          let node = assembler.segments[keyOffset][keyArray.count],
          node.isExplicitlyOverridden, let pair = node.currentPair,
          pair.keyArray == keyArray, pair.value == value,
          let selected = assembler.assembledSentence.findGram(at: keyOffset),
          selected.range.lowerBound == keyOffset, selected.gram.asCandidatePair == pair else { return }
    currentLM.memorizeChinesePhraseSelection(keyArray: keyArray, value: value, origin: selected.gram.gram.origin)
    manuallySelectedPhraseKeys[node.id] = pair
    // 僅學習成功保留的殘段。沒有拆開的鄰詞不計次。
    for (start, fragment) in fragments {
      guard let neighbor = assembler.assembledSentence.findGram(at: start), neighbor.range.lowerBound == start,
            neighbor.gram.asCandidatePair == fragment, let other = assembler.segments[start][neighbor.range.count],
            manuallySelectedPhraseKeys[other.id] != fragment else { continue }
      let gram = neighbor.gram.gram
      currentLM.memorizeChinesePhraseSelection(keyArray: gram.keyArray, value: gram.current, origin: gram.origin)
      manuallySelectedPhraseKeys[other.id] = fragment
    }
    // 同一句可能再次輸入相同的讀音。不可讓舊的候選排序遮住剛寫入的計數。
    assembler.invalidateGramQueryCache()
  }

  /// 送出整句只更新已學字詞的使用時間。選定時已更新的節點略過，以免改變同分順序。
  func memorizeCommittedChineseSegments() {
    var keyOffset = 0
    for gramInPath in assembler.assembledSentence {
      memorizeChineseGramIfLearnable(gramInPath, at: keyOffset)
      keyOffset += gramInPath.segLength
    }
  }

  /// 溢出遞交每次處理最前面的節點，故預設起點為零。
  /// 開關、磁帶與逐字選字模式的守門在 `LMInstantiator` 端處理。
  func memorizeChineseGramIfLearnable(_ gramInPath: Homa.GramInPath, at keyOffset: Int = 0) {
    guard !isLearningSuppressedForCurrentClient, currentTypingMethod == .vChewingFactory else { return }
    let keyArray = gramInPath.keyArray
    let value = gramInPath.value
    guard LMAssembly.LMInstantiator.isLearnableChinesePhrase(keyArray: keyArray, value: value) else { return }
    if assembler.segments.indices.contains(keyOffset),
       let node = assembler.segments[keyOffset][gramInPath.segLength],
       manuallySelectedPhraseKeys.removeValue(forKey: node.id) == gramInPath.asCandidatePair { return }
    currentLM.touchChinesePhraseUsage(keyArray: keyArray, value: value, origin: gramInPath.gram.origin)
  }
}
