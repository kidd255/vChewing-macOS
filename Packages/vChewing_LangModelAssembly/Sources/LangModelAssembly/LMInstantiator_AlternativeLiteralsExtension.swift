// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Homa

// MARK: - 替代文字列的字面解讀暫存（注音文、字母＋調號、原始鍵）

/// 字面解讀以執行期 gram 暫存：keyArray 為該音節的讀音 key、value 為字面字串。
/// 分數極低（-114），只有被明確釘選時才會呈現，不參與自動組句；候選窗可列出並切回。
extension LMAssembly.LMInstantiator {
  // MARK: Public

  /// 登記一筆字面解讀。同讀音可累積多個字面；讀音登記簿先進先出、上限 `alternativeLiteralCapacity`。
  /// - Returns: 磁帶模式、空讀音或空字面時 false。
  @discardableResult
  public func registerAlternativeLiteral(reading: String, value: String) -> Bool {
    guard !config.isCassetteEnabled, !reading.isEmpty, !value.isEmpty else { return false }
    var grams = Self.lmAlternativeLiterals.temporaryMap[reading] ?? []
    if !grams.contains(where: { $0.current == value }) {
      grams.append(Homa.Gram(keyArray: [reading], value: value, score: Self.alternativeLiteralScore))
      Self.lmAlternativeLiterals.temporaryMap[reading] = grams
    }
    if !Self.alternativeLiteralRegistry.contains(reading) {
      Self.alternativeLiteralRegistry.append(reading)
      while Self.alternativeLiteralRegistry.count > Self.alternativeLiteralCapacity {
        let evicted = Self.alternativeLiteralRegistry.removeFirst()
        Self.lmAlternativeLiterals.temporaryMap.removeValue(forKey: evicted)
      }
    }
    // 沿用英文執行期資料的世代計數器，使所有 LMI 副本的 LRU 快取失效。
    Self.mtxRuntimeEnglishGeneration.value &+= 1
    return true
  }

  /// 清空全部字面暫存（單元測試、原廠辭典重載時使用）。
  public static func clearAlternativeLiterals() {
    lmAlternativeLiterals.temporaryMap.removeAll(keepingCapacity: false)
    alternativeLiteralRegistry.removeAll()
    mtxRuntimeEnglishGeneration.value &+= 1
  }

  public static let alternativeLiteralScore: Double = -114
  public static let alternativeLiteralCapacity = 64

  // MARK: Internal

  static var lmAlternativeLiterals = LMAssembly.LMCoreEX(
    reverse: false,
    consolidate: false,
    defaultScore: { _ in LMAssembly.LMInstantiator.alternativeLiteralScore },
    forceDefaultScore: false
  )

  /// 讀音登記簿（先進先出修剪用）。
  static var alternativeLiteralRegistry: [String] = []

  /// 供 `unigramsFor` 匯流：該讀音的字面 gram（追加在一般候選之後）。
  func supplyAlternativeLiteralUnigrams(keyArray: [String]) -> [Homa.Gram] {
    guard !config.isCassetteEnabled, keyArray.count == 1, let key = keyArray.first else { return [] }
    return Self.lmAlternativeLiterals.temporaryMap[key] ?? []
  }
}
