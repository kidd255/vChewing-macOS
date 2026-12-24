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
import SwiftExtension

// MARK: - 中文長期選字學習（子專案 F）

/// 手動選過的中文字詞以 `chinese_phrase_usage` 長期記住（全域＋逐程式範圍），並在單元圖查詢時
/// 提升到該讀音所有候選的最高分之上。資料庫與英文詞學習共用（見
/// `LMInstantiator_LearningDBExtension.swift`）；未開啟時一切退化為 no-op。
extension LMAssembly.LMInstantiator {
  // MARK: Public

  /// 批次匯入用的中文長期學習列。
  public struct ChinesePhraseUsageImport: Sendable {
    public init(keyArray: [String], value: String, userCount: Int) {
      self.keyArray = keyArray
      self.value = value
      self.userCount = userCount
    }

    public let keyArray: [String]
    public let value: String
    public let userCount: Int
  }

  /// 可學習的中文字詞：讀音非空、皆非底線開頭（標點等）、非英文 key、非空白，
  /// 字數與讀音數相同，且字詞不等於讀音本身（注音文）。
  public static func isLearnableChinesePhrase(keyArray: [String], value: String) -> Bool {
    guard isLearnableChineseKeyArray(keyArray), keyArray.count == value.count else { return false }
    return value != keyArray.joined()
  }

  /// 記錄一次手動選字。全域與目前 app 各自把選定讀音與字詞的次數加一。
  public func memorizeChinesePhraseSelection(keyArray: [String], value: String) {
    guard isChinesePhraseLearningActive, let db = Self.learningDB else { return }
    guard Self.isLearnableChinesePhrase(keyArray: keyArray, value: value) else { return }
    let now = Date().timeIntervalSince1970
    db.recordChinesePhraseSelection(
      reading: keyArray.joined(separator: "-"),
      value: value,
      scopes: Self.learningScopes(for: config.currentAppScope),
      now: now
    )
    db.performMaintenanceIfDue(now: now)
    Self.mtxChinesePhraseLearningGeneration.value &+= 1
  }

  /// 已學過的字詞在未手動選的情況下被送出時，只更新使用時間，讓常用詞不被當成閒置。
  public func touchChinesePhraseUsage(keyArray: [String], value: String) {
    guard isChinesePhraseLearningActive, let db = Self.learningDB else { return }
    guard Self.isLearnableChinesePhrase(keyArray: keyArray, value: value) else { return }
    let touched = db.touchChinesePhraseUsage(
      reading: keyArray.joined(separator: "-"),
      value: value,
      scopes: Self.learningScopes(for: config.currentAppScope),
      now: Date().timeIntervalSince1970
    )
    // 更新時間會改變同次數者的先後，故仍須讓單元圖快取失效。
    if touched { Self.mtxChinesePhraseLearningGeneration.value &+= 1 }
  }

  /// 遺忘某 (讀音, 字詞) 的長期選字學習：刪除所有範圍的紀錄（候選窗右鍵選單的減重與排除使用）。
  /// 這是使用者明確要求降低或排除，故不受偏好開關影響，只需資料庫已開啟。
  public func forgetChinesePhrase(keyArray: [String], value: String) {
    guard let db = Self.learningDB, Self.isLearnableChineseKeyArray(keyArray), !value.isEmpty else { return }
    db.deleteChinesePhraseUsage(reading: keyArray.joined(separator: "-"), value: value)
    Self.mtxChinesePhraseLearningGeneration.value &+= 1
  }

  /// 批次匯入到全域範圍（次數取 MAX，時間為匯入當下）。不受偏好開關影響，只需資料庫已開啟。
  /// - Returns: 實際新增或提高次數的筆數。
  @discardableResult
  public func importChinesePhraseUsages(_ rows: [ChinesePhraseUsageImport]) -> Int {
    guard let db = Self.learningDB else { return 0 }
    let records: [(reading: String, value: String, count: Int)] = rows.compactMap { row in
      guard row.userCount > 0,
            Self.isLearnableChinesePhrase(keyArray: row.keyArray, value: row.value)
      else { return nil }
      return (reading: row.keyArray.joined(separator: "-"), value: row.value, count: row.userCount)
    }
    guard !records.isEmpty else { return 0 }
    let changed = db.importChinesePhraseUsages(records, now: Date().timeIntervalSince1970)
    Self.mtxChinesePhraseLearningGeneration.value &+= 1
    return changed
  }

  /// 暫時停用分數提升與記錄來執行 `body`（匯入器判斷原始預設首選時使用），結束後恢復原設定。
  public func withChinesePhraseLearningSuspended<T>(_ body: () throws -> T) rethrows -> T {
    let original = config.isChinesePhraseLearningEnabled
    setOptions { $0.isChinesePhraseLearningEnabled = false }
    defer { setOptions { $0.isChinesePhraseLearningEnabled = original } }
    return try body()
  }

  // MARK: Internal

  /// 中文長期學習世代計數器：任何記錄、更新時間、匯入、清除、開關資料庫時遞增，
  /// 供 `unigramsFor` 兩條查詢路徑的 LRU 快取指紋使用。
  nonisolated static let mtxChinesePhraseLearningGeneration: NSMutex<Int> = .init(0)

  /// 分數提升的級距（與使用者片語單字加成所用者相同）。
  static let chinesePhraseLearningScoreStep: Double = 0.000114514

  /// 開關開啟、且不在磁帶或逐字選字模式。
  var isChinesePhraseLearningActive: Bool {
    config.isChinesePhraseLearningEnabled && !config.isCassetteEnabled && !config.isSCPCEnabled
  }

  /// 讀音層面的可學習判斷：非空、每個讀音非空、非底線開頭、非空白、非英文 key。
  static func isLearnableChineseKeyArray(_ keyArray: [String]) -> Bool {
    guard !keyArray.isEmpty else { return false }
    return keyArray.allSatisfy { key in
      guard !key.isEmpty, !key.hasPrefix("_"), key != " " else { return false }
      return !isEligibleEnglishWordKey(key)
    }
  }

  /// 依學習紀錄把學過的字詞提升到本次查詢所有候選的最高分之上（規格 F-6、F-8、F-9）。
  /// 呼叫端為 `unigramsFor` 的兩條查詢路徑，時機在 `consolidate(filter:)` 之後、排序之前。
  /// - Parameters:
  ///   - grams: 已去重、已套用過濾清單的查詢結果；就地修改。
  ///   - keyArrays: 要套用的讀音陣列。快速路徑只傳本次查詢的讀音；多讀音路徑傳「結果中實際出現、
  ///     且屬於展開讀音」的各個讀音。只有 keyArray 與其中之一完全相同的條目會被提升。
  ///   - filteredValues: 使用者過濾清單內的值；學過也不得復活。
  func applyChinesePhraseLearning(
    to grams: inout [Homa.Gram],
    keyArrays: [[String]],
    filteredValues: Set<String>
  ) {
    guard isChinesePhraseLearningActive, let db = Self.learningDB else { return }
    // 每個讀音各自取紀錄：目前 app 範圍有紀錄就用之，否則用全域。
    var readingsInOrder: [[String]] = []
    var learned: [(keyArray: [String], usage: ChinesePhraseUsage)] = []
    for keyArray in keyArrays where Self.isLearnableChineseKeyArray(keyArray) {
      guard !readingsInOrder.contains(keyArray) else { continue }
      readingsInOrder.append(keyArray)
      let reading = keyArray.joined(separator: "-")
      var usages: [ChinesePhraseUsage] = []
      if !config.currentAppScope.isEmpty {
        usages = db.chinesePhraseUsages(reading: reading, scope: config.currentAppScope)
      }
      if usages.isEmpty {
        usages = db.chinesePhraseUsages(reading: reading, scope: "")
      }
      for usage in usages where !filteredValues.contains(usage.value) {
        learned.append((keyArray: keyArray, usage: usage))
      }
    }
    guard !learned.isEmpty else { return }
    /// (讀音, 字詞) 的比對鍵；以 Swift 字串相等比對，故 Unicode 正規等價的寫法視為同一筆。
    func pairKey(_ keyArray: [String], _ value: String) -> String {
      keyArray.joined(separator: "-") + "\t" + value
    }
    var presentPairs = Set(grams.map { pairKey($0.keyArray, $0.current) })
    // F-9：只存在於外部詞庫隱藏層的學過字詞，併入結果。
    for keyArray in readingsInOrder {
      let missingValues = Set(
        learned.lazy
          .filter { $0.keyArray == keyArray && !presentPairs.contains(pairKey(keyArray, $0.usage.value)) }
          .map(\.usage.value)
      )
      guard !missingValues.isEmpty else { continue }
      let pulled = hiddenExternalUnigramsFor(keyArray: keyArray).filter { missingValues.contains($0.current) }
      grams.append(contentsOf: pulled)
      pulled.forEach { presentPairs.insert(pairKey($0.keyArray, $0.current)) }
    }
    // 跨讀音合併排序（次數多→最近用），同一 (讀音, 字詞) 只取一次，
    // 避免資料庫裡 Unicode 正規等價的重複列造成重複提升或崩潰。
    var rankedPairs = Set<String>()
    let ranked = learned.enumerated()
      .sorted { lhs, rhs in
        if lhs.element.usage.userCount != rhs.element.usage.userCount {
          return lhs.element.usage.userCount > rhs.element.usage.userCount
        }
        if lhs.element.usage.updateTime != rhs.element.usage.updateTime {
          return lhs.element.usage.updateTime > rhs.element.usage.updateTime
        }
        return lhs.offset < rhs.offset
      }
      .map(\.element)
      .filter { entry in
        let key = pairKey(entry.keyArray, entry.usage.value)
        return presentPairs.contains(key) && rankedPairs.insert(key).inserted
      }
    guard !ranked.isEmpty, let top = grams.lazy.map(\.probability).max() else { return }
    var liftedScores: [String: (score: Double, count: Int)] = [:]
    for (rank, entry) in ranked.enumerated() {
      let score = top + Self.chinesePhraseLearningScoreStep * Double(ranked.count - rank)
      liftedScores[pairKey(entry.keyArray, entry.usage.value)] = (score, entry.usage.userCount)
    }
    grams = grams.map { gram in
      guard let lifted = liftedScores[pairKey(gram.keyArray, gram.current)] else { return gram }
      return Homa.Gram(
        keyArray: gram.keyArray, current: gram.current, probability: lifted.score,
        selection: .init(count: lifted.count, segmentScore: top)
      )
    }
  }
}
