// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Homa
import Tekkon

// MARK: - 注音／英文混合輸入：候選窗跨解讀互換

/// 混合輸入模式下，同一段按鍵序列可能有「注音組字」與「英文單詞」兩種解讀。
/// 本檔案提供：
/// 1. 候選清單追加「另一種解讀」的候選（英文節點列注音重解讀、
///    陰平單讀音節點列英文原文）；
/// 2. 選擇跨解讀候選時的就地重斷詞（drop 舊 key、插入新 key、釘選所選值）。
extension InputHandlerProtocol {
  // MARK: Internal

  /// 生成游標所在節點的跨解讀互換候選。
  /// 僅在混合輸入模式與英文詞頻功能開啟時有效；其餘情況回傳空陣列。
  func crossInterpretationSwapCandidates() -> [CandidateInState] {
    guard prefs.mixedAlphanumericalEnabled,
          currentTypingMethod == .vChewingFactory,
          currentLM.config.isEnglishWordsEnabled,
          let gramContext = gramAtActualNodeCursorPosition(),
          gramContext.gram.keyArray.count == 1,
          let nodeKey = gramContext.gram.keyArray.first
    else { return [] }
    switch isEnglishSingleNodeKey(nodeKey) {
    case true: return phoneticSwapCandidates(for: nodeKey)
    case false: return englishSwapCandidates(forReading: nodeKey)
    }
  }

  /// 若給定候選與游標所在節點分屬不同解讀（英文 key vs 注音讀音 key），
  /// 就地重斷詞後釘選所選值。回傳是否已處理（true 時呼叫端毋須再走一般覆寫流程）。
  @discardableResult
  func applyCrossInterpretationSwapIfNeeded(
    candidate: Homa.CandidatePair,
    explicitlyChosen: Bool
  )
    -> Bool {
    guard prefs.mixedAlphanumericalEnabled,
          currentTypingMethod == .vChewingFactory,
          candidate.keyArray.count == 1,
          let candidateKey = candidate.keyArray.first,
          let gramContext = gramAtActualNodeCursorPosition(),
          gramContext.gram.keyArray.count == 1,
          let nodeKey = gramContext.gram.keyArray.first,
          nodeKey != candidateKey,
          isEnglishSingleNodeKey(nodeKey) != isEnglishSingleNodeKey(candidateKey)
    else { return false }

    // 新解讀的資料在庫檢查（英文候選須先註冊執行期 gram）。
    if isEnglishSingleNodeKey(candidateKey) {
      guard currentLM.registerRuntimeEnglishWordGrams(for: candidate.value) else { return false }
    } else {
      guard currentLM.hasUnigramsForFast(keyArray: candidate.keyArray) else { return false }
    }

    // 就地重斷詞：移除舊 key、插入新 key。
    let preservedCursor = assembler.cursor
    assembler.cursor = gramContext.keyOffset + 1
    guard (try? assembler.dropKey(direction: .rear)) != nil else {
      assembler.cursor = Swift.min(preservedCursor, assembler.length)
      return false
    }
    guard (try? assembler.insertKey(candidateKey)) != nil else {
      // 插入失敗時回補舊 key，避免內容遺失。
      _ = try? assembler.insertKey(nodeKey)
      assembler.cursor = Swift.min(preservedCursor, assembler.length)
      return false
    }
    // 釘選所選值。
    _ = assembler.overrideCandidate(
      .init(keyArray: candidate.keyArray, value: candidate.value),
      at: gramContext.keyOffset,
      overrideType: .withSpecified,
      isExplicitlyOverridden: explicitlyChosen,
      enforceRetokenization: false
    )
    assembler.cursor = Swift.min(preservedCursor, assembler.length)

    // 記住這次互換的解讀偏好：同一字母序列的下一次輸入直接以偏好解讀呈現。
    let lettersKey = isEnglishSingleNodeKey(candidateKey) ? candidateKey : nodeKey
    currentLM.memorizeInterpretationPreference(
      keyseq: lettersKey,
      context: precedingContextText(beforeKeyOffset: gramContext.keyOffset),
      prefersEnglish: isEnglishSingleNodeKey(candidateKey)
    )
    return true
  }

  /// 英文節點 key 的正規形式檢查：非空、全小寫 ASCII 字母。
  func isEnglishSingleNodeKey(_ key: String) -> Bool {
    !key.isEmpty && key.unicodeScalars.allSatisfy { (97 ... 122).contains($0.value) }
  }

  /// 英文節點的「注音重解讀」候選：把字母序列以注拼槽試算成單一音節
  /// （毋須聲調鍵，查詢時等同陰平），列出該讀音的中文候選。
  func phoneticSwapCandidates(for englishKey: String) -> [CandidateInState] {
    var trialComposer = composer
    trialComposer.clear()
    trialComposer.phonabetCombinationCorrectionEnabled = false
    trialComposer.receiveSequence(englishKey, isRomaji: false)
    guard trialComposer.isPronounceable, !trialComposer.hasIntonation() else { return [] }
    // 要求逐鍵前進（無破壞性覆寫），確保讀音與字母序列一一對應。
    let occupiedSlotCount = [
      trialComposer.consonant.value,
      trialComposer.semivowel.value,
      trialComposer.vowel.value,
    ].filter { !$0.isEmpty }.count
    guard englishKey.count == occupiedSlotCount else { return [] }
    guard let readingKey = trialComposer.phonabetKeyForQuery(pronounceableOnly: true) else {
      return []
    }
    return currentLM.unigramsFor(keyArray: [readingKey]).map {
      (keyArray: [readingKey], value: $0.current)
    }
  }

  /// 以 trial composer 在執行期反查靜態注音排列的鍵位：
  /// 對每個注音符號，找出唯一能填入該符號的 QWERTY 按鍵。
  /// 動態排列（許氏、倚天26 等）的鍵位語義依上下文而變，不支援反查。
  func reverseMapReadingToKeys(_ reading: String) -> String? {
    guard !composer.isPinyinMode, !composer.parser.isDynamic else { return nil }
    var result = ""
    for phonabet in reading {
      guard let matchedKey = reverseMapPhonabetToKey(phonabet) else { return nil }
      result.append(matchedKey)
    }
    return result
  }

  /// 取得游標所在節點的 gram 及其在 key 座標上的起點。
  func gramAtActualNodeCursorPosition() -> (gram: Homa.GramInPath, keyOffset: Int)? {
    let sentence = assembler.assembledSentence
    guard !sentence.isEmpty else { return nil }
    guard let regionIndex = sentence.cursorRegionMap[actualNodeCursorPosition],
          sentence.indices.contains(regionIndex) else { return nil }
    let keyOffset = sentence[0 ..< regionIndex].map(\.keyArray.count).reduce(0, +)
    return (sentence[regionIndex], keyOffset)
  }

  // MARK: Private

  /// 陰平單讀音節點的「英文原文」候選：以執行期反查鍵位表把讀音還原為
  /// 字母序列，若該序列是已知英文詞（詞頻表或執行期註冊）則列出。
  private func englishSwapCandidates(forReading reading: String) -> [CandidateInState] {
    // 帶聲調記號（非陰平）的讀音，其實際鍵入含聲調鍵，不可能是英文詞。
    guard reading.rangeOfCharacter(from: .init(charactersIn: "ˊˇˋ˙")) == nil else { return [] }
    guard let letters = reverseMapReadingToKeys(reading),
          isEnglishSingleNodeKey(letters),
          letters.count >= 2,
          currentLM.hasUnigramsForFast(keyArray: [letters])
    else { return [] }
    return currentLM.unigramsFor(keyArray: [letters]).map {
      (keyArray: [letters], value: $0.current)
    }
  }

  private func reverseMapPhonabetToKey(_ phonabet: Character) -> Character? {
    for scalarValue in UInt32(33) ... UInt32(126) {
      guard let scalar = Unicode.Scalar(scalarValue) else { continue }
      let keyChar = Character(scalar)
      var trialComposer = composer
      trialComposer.clear()
      trialComposer.phonabetCombinationCorrectionEnabled = false
      trialComposer.receiveKey(fromString: String(keyChar))
      let occupiedSlots = [
        trialComposer.consonant.value,
        trialComposer.semivowel.value,
        trialComposer.vowel.value,
        trialComposer.intonation.value,
      ].filter { !$0.isEmpty }
      if occupiedSlots == [String(phonabet)] { return keyChar }
    }
    return nil
  }
}
