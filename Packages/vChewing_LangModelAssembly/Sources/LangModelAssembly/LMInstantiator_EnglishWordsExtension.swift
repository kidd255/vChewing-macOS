// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Homa
import SwiftExtension

// MARK: - 英文詞頻資料（注音／英文混合輸入模式所需）

/// 英文詞頻資料以 LMCoreEX 承載，資料為套件內建資源（EnglishWordFrequencies.txt）。
/// key 的正規形式為全小寫 ASCII 字母串；權重為以 10 為底的對數概率，
/// 落在原廠辭典的 (-10, 0) 權重區間內、可與中文 unigram 相互比較。
extension LMAssembly.LMInstantiator {
  // MARK: Public

  /// 英文詞頻資料是否已載入。
  public static var isEnglishWordsDataLoaded: Bool { lmEnglishWords.isLoaded }

  /// 載入套件內建的英文詞頻資料。
  public static func loadEnglishWordsData() {
    guard let url = Bundle.module.url(
      forResource: "EnglishWordFrequencies", withExtension: "txt"
    ) else {
      vCLMLog("lmEnglishWords: Bundled resource not found.")
      return
    }
    if !Self.asyncLoadingUserData {
      Self.lmEnglishWords.open(url.path)
      vCLMLog("lmEnglishWords: \(Self.lmEnglishWords.count) entries of data loaded.")
    } else {
      LMAssembly.fileHandleQueue.async {
        var newStore = LMAssembly.LMCoreEX(
          reverse: false,
          consolidate: false,
          defaultScore: { _ in -8.0 },
          forceDefaultScore: false
        )
        newStore.open(url.path)
        let count = newStore.count
        asyncOnMain {
          Self.lmEnglishWords = newStore
          vCLMLog("lmEnglishWords: \(count) entries of data loaded.")
        }
      }
    }
  }

  /// 將英文詞頻資料自記憶體卸除（主要供單元測試使用）。
  public static func disconnectEnglishWordsData() {
    lmEnglishWords.clear()
  }

  /// 檢查給定的單詞（大小寫不敏感）是否為詞頻資料內的已知英文詞。
  /// `config.isEnglishWordsEnabled` 關閉時一律回報 false。
  public func isKnownEnglishWord(_ word: String) -> Bool {
    scoreOfEnglishWord(word) != nil
  }

  /// 查詢給定英文單詞（大小寫不敏感）的詞頻權重（log10 概率）。
  /// 查無此詞、或 `config.isEnglishWordsEnabled` 關閉時回傳 nil。
  public func scoreOfEnglishWord(_ word: String) -> Double? {
    guard config.isEnglishWordsEnabled else { return nil }
    let key = word.lowercased()
    guard Self.isEligibleEnglishWordKey(key) else { return nil }
    return Self.lmEnglishWords
      .unigramsFor(key: key, keyArray: [key])
      .map(\.probability)
      .max()
  }

  // MARK: Internal

  /// 英文 key 的正規形式檢查：非空、全小寫 ASCII 字母。
  /// 這保證英文 key 與注音讀音、`_` 開頭的特殊 key 的命名空間天然互斥。
  static func isEligibleEnglishWordKey(_ key: String) -> Bool {
    !key.isEmpty && key.unicodeScalars.allSatisfy { (97 ... 122).contains($0.value) }
  }

  /// 供 `unigramsFor` 匯流使用的英文詞頻查詢。
  /// 磁帶模式下字母 key 屬於磁帶輸入方案（CIN），英文詞頻查詢必須讓位。
  func supplyEnglishWordUnigrams(keyArray: [String]) -> [Homa.Gram] {
    guard config.isEnglishWordsEnabled, !config.isCassetteEnabled else { return [] }
    guard keyArray.count == 1, let key = keyArray.first,
          Self.isEligibleEnglishWordKey(key) else { return [] }
    return Self.lmEnglishWords.unigramsFor(key: key, keyArray: keyArray)
  }

  /// 供 `hasUnigramsForFast` 使用的英文詞頻在庫快查。
  func hasEnglishWordUnigramsFor(keyArray: [String]) -> Bool {
    guard config.isEnglishWordsEnabled, !config.isCassetteEnabled else { return false }
    guard keyArray.count == 1, let key = keyArray.first,
          Self.isEligibleEnglishWordKey(key) else { return false }
    return Self.lmEnglishWords.hasUnigramsFor(key: key)
  }
}
