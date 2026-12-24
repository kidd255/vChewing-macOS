// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - 使用者學習資料庫：Typewriter 端的上下文推導與遞交時學習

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

  /// 以節點識別碼記下手選的候選，讓同音同字的不同位置各自計次。
  /// 在詞前插入或刪除讀音時，存留的節點會隨幅節移動，識別碼不變。
  func noteManualPhraseSelection(keyArray: [String], value: String, at keyOffset: Int) {
    guard LMAssembly.LMInstantiator.isLearnableChinesePhrase(keyArray: keyArray, value: value),
          assembler.segments.indices.contains(keyOffset),
          let node = assembler.segments[keyOffset][keyArray.count],
          node.isExplicitlyOverridden, let pair = node.currentPair,
          pair.keyArray == keyArray, pair.value == value else { return }
    manuallySelectedPhraseKeys[node.id] = pair
  }

  /// 走訪組字器內全部節點，把中文字詞記入長期選字學習（遞交前呼叫；放棄時不呼叫）：
  /// 手動選字者累加次數，其餘已學過者只更新使用時間（規格 F-2、F-4）。手動選字指候選窗選字、
  /// 手動套用替代文字列與帶入自動完成，經 `manuallySelectedPhraseKeys` 記錄；Tab 輪替與打字時
  /// 自動重新套用記住的解讀不算。
  func memorizeCommittedChineseSegments() {
    var keyOffset = 0
    for gramInPath in assembler.assembledSentence {
      memorizeChineseGramIfLearnable(gramInPath, at: keyOffset)
      keyOffset += gramInPath.segLength
    }
  }

  /// 溢出遞交每次處理最前面的節點，故預設起點為零。
  /// Tab 輪替也會標記 `isExplicit`，需再確認該節點遞交的字詞正是先前手選的候選。
  /// 開關、磁帶與逐字選字模式的守門在 `LMInstantiator` 端處理。
  func memorizeChineseGramIfLearnable(_ gramInPath: Homa.GramInPath, at keyOffset: Int = 0) {
    guard !isLearningSuppressedForCurrentClient, currentTypingMethod == .vChewingFactory else { return }
    let keyArray = gramInPath.keyArray
    let value = gramInPath.value
    guard LMAssembly.LMInstantiator.isLearnableChinesePhrase(keyArray: keyArray, value: value) else { return }
    if gramInPath.isExplicit, assembler.segments.indices.contains(keyOffset),
       let node = assembler.segments[keyOffset][gramInPath.segLength],
       manuallySelectedPhraseKeys.removeValue(forKey: node.id) == gramInPath.asCandidatePair {
      currentLM.memorizeChinesePhraseSelection(keyArray: keyArray, value: value)
    } else {
      currentLM.touchChinesePhraseUsage(keyArray: keyArray, value: value)
    }
  }
}
