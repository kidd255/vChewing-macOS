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

// MARK: - 中文長期選字學習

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

  /// 一般詞寫入全域與目前程式，自訂和隱藏詞各自只更新全域紀錄。
  public func memorizeChinesePhraseSelection(
    keyArray: [String], value: String, origin: Homa.Gram.Origin? = nil
  ) {
    guard isChinesePhraseLearningActive, let db = Self.learningDB,
          let source = learningSource(keyArray: keyArray, value: value, origin: origin) else { return }
    let now = Date().timeIntervalSince1970
    db.recordChinesePhraseSelection(
      reading: keyArray.joined(separator: "-"),
      value: value,
      scopes: learningScopes(for: source),
      now: now, source: source
    )
    db.performMaintenanceIfDue(now: now)
    Self.mtxChinesePhraseLearningGeneration.value &+= 1
  }

  /// 已學過的字詞在未手動選的情況下被送出時，只更新使用時間，讓常用詞不被當成閒置。
  public func touchChinesePhraseUsage(
    keyArray: [String], value: String, origin: Homa.Gram.Origin? = nil
  ) {
    guard isChinesePhraseLearningActive, let db = Self.learningDB,
          let source = learningSource(keyArray: keyArray, value: value, origin: origin) else { return }
    let touched = db.touchChinesePhraseUsage(
      reading: keyArray.joined(separator: "-"),
      value: value,
      scopes: learningScopes(for: source),
      now: Date().timeIntervalSince1970, source: source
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
    // 匯入檔沒有標記來源，待實際選取時再依當前詞庫分流。
    let changed = db.importChinesePhraseUsages(records, now: Date().timeIntervalSince1970, source: .legacy)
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
    config.isChinesePhraseLearningEnabled && !config.bypassUserPhrasesData &&
      !config.isCassetteEnabled && !config.isSCPCEnabled
  }

  private func learningScopes(for source: ChinesePhraseSource) -> [String] {
    source == .standard ? Self.learningScopes(for: config.currentAppScope) : [""]
  }

  private func learningSource(
    keyArray: [String], value: String, origin: Homa.Gram.Origin?
  ) -> ChinesePhraseSource? {
    guard Self.isLearnableChinesePhrase(keyArray: keyArray, value: value),
          !isPairFiltered(pair: .init(keyArray: keyArray, value: value)) else { return nil }
    if origin == .standard { return .standard }
    if origin == .hidden {
      return hiddenExternalUnigramsFor(keyArray: keyArray).contains { $0.current == value } ? .hidden : nil
    }
    if let gram = unigramsFor(keyArray: keyArray).first(where: { $0.keyArray == keyArray && $0.current == value }) {
      if gram.origin == .custom {
        let reading = keyArray.joined(separator: "-")
        if Self.learningDB?.chinesePhraseUsages(reading: reading, scope: "").contains(where: {
          $0.source == .supplemental && $0.value == value
        }) == true, !lmUserPhrases.unigramsFor(key: reading, keyArray: keyArray).contains(where: { $0.current == value }) {
          return .supplemental
        }
      }
      return ChinesePhraseSource(origin: gram.origin)
    }
    if hiddenExternalUnigramsFor(keyArray: keyArray).contains(where: { $0.current == value }) { return .hidden }
    // 三路都查無此詞時，僅接受明確指定的新詞。已停用詞庫或已刪除詞檔
    // 留下的紀錄不可因過期的選字事件轉成永久候選。
    guard origin == .custom, let db = Self.learningDB else { return nil }
    let rows = db.chinesePhraseUsages(reading: keyArray.joined(separator: "-"), scope: "")
    return rows.contains { $0.value == value } ? nil : .supplemental
  }

  func hasSupplementalPhrase(keyArray: [String], reading: String) -> Bool {
    guard isChinesePhraseLearningActive, Self.isLearnableChineseKeyArray(keyArray), let db = Self.learningDB
    else { return false }
    return db.chinesePhraseUsages(reading: reading, scope: "").contains {
      $0.source == .supplemental && Self.isLearnableChinesePhrase(keyArray: keyArray, value: $0.value) &&
        !isPairFiltered(pair: .init(keyArray: keyArray, value: $0.value))
    }
  }

  /// 讀音層面的可學習判斷：非空、每個讀音非空、非底線開頭、非空白、非英文 key。
  static func isLearnableChineseKeyArray(_ keyArray: [String]) -> Bool {
    guard !keyArray.isEmpty else { return false }
    return keyArray.allSatisfy { key in
      guard !key.isEmpty, !key.hasPrefix("_"), key != " " else { return false }
      return !isEligibleEnglishWordKey(key)
    }
  }

  /// 先在各來源內按實際讀音找候選，再比較每一路的首筆。一般詞內的程式紀錄
  /// 永遠排在全域紀錄之前；跨來源只比較次數與時間，完全同分時保留先前代表。
  func applyChinesePhraseLearning(to grams: inout [Homa.Gram], keyArrays: [[String]]) {
    let keys = Set(keyArrays)
    if isExternalLexiconUsable, !config.isCassetteEnabled, !config.isSCPCEnabled,
       !grams.contains(where: { keys.contains($0.keyArray) }),
       let representative = hiddenExternalUnigramsFor(keyArrays: keyArrays).first {
      grams.append(representative)
    }
    guard isChinesePhraseLearningActive, let db = Self.learningDB else { return }
    var seen = Set<String>()
    let readings = keyArrays.compactMap { keyArray -> String? in
      guard Self.isLearnableChineseKeyArray(keyArray) else { return nil }
      let reading = keyArray.joined(separator: "-")
      return seen.insert(reading).inserted ? reading : nil
    }
    guard !readings.isEmpty else { return }

    var usages = db.chinesePhraseUsages(readings: readings, scope: "")
    if !config.currentAppScope.isEmpty {
      usages += db.chinesePhraseUsages(readings: readings, scope: config.currentAppScope)
    }
    guard !usages.isEmpty else { return }
    let byPair = Dictionary(grouping: usages) { usage in
      Homa.CandidatePair(keyArray: usage.reading.split(separator: "-").map(String.init), value: usage.value)
    }

    // 只帶回確實還在隱藏詞庫、未被排除的詞。沒有標示來源的舊紀錄也必須查證。
    if isExternalLexiconUsable {
      let present = Set(grams.map { Homa.CandidatePair(keyArray: $0.keyArray, value: $0.current) })
      let missing = Set(byPair.compactMap { pair, rows -> Homa.CandidatePair? in
        guard !present.contains(pair), rows.contains(where: { $0.source == .hidden || $0.source == .legacy })
        else { return nil }
        return pair
      })
      if !missing.isEmpty {
        let missingKeys = Set(missing.map(\.keyArray))
        grams += hiddenExternalUnigramsFor(keyArrays: keyArrays.filter(missingKeys.contains)).filter {
          missing.contains(.init(keyArray: $0.keyArray, value: $0.current))
        }
      }
    }

    // 檔案中的自訂詞被刪除時，不能因先前學過而復活。只有明確補入的詞可自行成為候選。
    // 與目前候選共用區間分數，避免新詞單靠額外權重改變斷詞。
    let top = grams.lazy.map(\.probability).max() ?? 0
    var supplemental = Set<Homa.CandidatePair>()
    for row in usages where row.source == .supplemental && row.scope.isEmpty {
      let pair = Homa.CandidatePair(keyArray: row.reading.split(separator: "-").map(String.init), value: row.value)
      guard Self.isLearnableChinesePhrase(keyArray: pair.keyArray, value: pair.value),
            !isPairFiltered(pair: pair),
            !grams.contains(where: { $0.current == pair.value && $0.keyArray == pair.keyArray }) else { continue }
      supplemental.insert(pair)
      grams.append(.init(keyArray: pair.keyArray, current: pair.value, probability: top, origin: .custom))
    }
    typealias Entry = (index: Int, usage: ChinesePhraseUsage)
    var groups: [Homa.Gram.Origin: [Entry]] = [:]
    for (index, gram) in grams.enumerated() {
      let pair = Homa.CandidatePair(keyArray: gram.keyArray, value: gram.current)
      guard let rows = byPair[pair] else { continue }
      let source = ChinesePhraseSource(origin: gram.origin)
      let usageSource: ChinesePhraseSource = supplemental.contains(pair) ? .supplemental : source
      // 同一讀音和詞的舊列可能有 Unicode 正規等價的不同寫法，僅取一筆、不累加。
      let matching = rows.filter {
        ($0.source == usageSource || $0.source == .legacy) && (source == .standard || $0.scope.isEmpty)
      }
      guard let usage = matching.min(by: { lhs, rhs in
        if lhs.scope.isEmpty != rhs.scope.isEmpty { return !lhs.scope.isEmpty }
        return lhs.isPreferred(over: rhs)
      }) else { continue }
      groups[gram.origin ?? .standard, default: []].append((index, usage))
    }
    let priority: [Homa.Gram.Origin] = [.standard, .custom, .hidden]
    var queues = priority.compactMap { groups[$0] }
    for i in queues.indices {
      // 反向儲存，便於從尾端依序取出每路的代表。
      queues[i] = queues[i].sorted { lhs, rhs in
        if lhs.usage.scope.isEmpty != rhs.usage.scope.isEmpty { return !lhs.usage.scope.isEmpty }
        if lhs.usage.isPreferred(over: rhs.usage) { return true }
        if rhs.usage.isPreferred(over: lhs.usage) { return false }
        let a = grams[lhs.index], b = grams[rhs.index]
        let ac = a.lexicalCount ?? 0, bc = b.lexicalCount ?? 0
        if ac != bc { return ac > bc }
        return a.probability > b.probability
      }.reversed()
    }
    let count = queues.reduce(0) { $0 + $1.count }
    for rank in 0 ..< count {
      var best: Int?
      for i in queues.indices {
        guard let candidate = queues[i].last else { continue }
        if let best, let previous = queues[best].last, !candidate.usage.isPreferred(over: previous.usage) { continue }
        best = i
      }
      guard let best, let entry = queues[best].popLast() else { break }
      let gram = grams[entry.index]
      grams[entry.index] = gram.replacing(
        probability: top + Self.chinesePhraseLearningScoreStep * Double(count - rank),
        selection: .init(count: entry.usage.userCount, segmentScore: top),
        origin: gram.origin ?? .standard
      )
    }
  }
}

extension ChinesePhraseUsage {
  fileprivate func isPreferred(over other: Self) -> Bool {
    userCount != other.userCount ? userCount > other.userCount : updateTime > other.updateTime
  }
}

extension ChinesePhraseSource {
  fileprivate init(origin: Homa.Gram.Origin?) {
    switch origin {
    case .standard, nil: self = .standard
    case .custom: self = .custom
    case .hidden: self = .hidden
    }
  }
}
