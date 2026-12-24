// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Homa

// MARK: - Homa.Gram Compatibility Shims

/// Compatibility extensions bridging the legacy Megrez.Unigram field names
/// (`value`, `score`) to Homa.Gram field names (`current`, `probability`).
/// This keeps LangModelAssembly internal code changes minimal during the
/// Megrez → Homa engine migration.
extension Homa.Gram {
  /// Convenience initialiser matching the old Megrez.Unigram signature.
  @inlinable
  nonisolated public init(keyArray: [String] = [], value: String = "", score: Double = 0, id: FIUUID = .init()) {
    self.init(keyArray: keyArray, current: value, previous: nil, probability: score, backoff: 0, id: id)
  }

  /// 轉換字詞或分數時保留詞庫來源、詞頻與選字資訊。
  nonisolated func replacing(
    current: String? = nil, probability: Double? = nil, selection: Selection? = nil,
    origin: Origin? = nil, lexicalCount: Double? = nil
  ) -> Self {
    .init(
      keyArray: keyArray, current: current ?? self.current, previous: previous,
      probability: probability ?? self.probability, selection: selection ?? self.selection,
      origin: origin ?? self.origin, lexicalCount: lexicalCount ?? self.lexicalCount,
      backoff: backoff, id: id
    )
  }
}

// MARK: - Array<Homa.Gram> Compatibility

extension Array where Element == Homa.Gram {
  /// 同一詞與讀音保留先出現的一筆，讓其他讀音仍可套用各自的學習紀錄。
  nonisolated public mutating func consolidate(filter theFilter: Set<String> = .init()) {
    var seen: [Homa.CandidatePair: Int] = [:]
    var result: [Element] = []
    result.reserveCapacity(count)
    for gram in self where !theFilter.contains(gram.current) {
      let pair = Homa.CandidatePair(keyArray: gram.keyArray, value: gram.current)
      if let index = seen[pair] {
        // 保留先出現的權重。與一般詞重疊的自訂詞歸一般來源，詞頻可另取自外接詞庫。
        let first = result[index]
        let isStandard = first.origin == .custom && (gram.origin ?? .standard) == .standard
        if isStandard || (first.lexicalCount == nil && gram.lexicalCount != nil) {
          result[index] = first.replacing(
            origin: isStandard ? .standard : first.origin,
            lexicalCount: first.lexicalCount ?? gram.lexicalCount
          )
        }
      } else {
        seen[pair] = result.count
        result.append(gram)
      }
    }
    self = result
  }
}

// MARK: - Homa.CandidatePair Compatibility Shims

/// Compatibility extensions bridging `Megrez.KeyValuePaired` patterns
/// (e.g. `joinedKey`, `toNGramKey`) to `Homa.CandidatePair`.
extension Homa.CandidatePair {
  /// Join keyArray into a single string with the given separator.
  @inlinable
  nonisolated public func joinedKey(by separator: String = "-") -> String {
    keyArray.joined(separator: separator)
  }

  /// Produce the ngram key representation used by perception override.
  @inlinable
  nonisolated public var toNGramKey: String {
    let isValid = !keyArray.joined().isEmpty && !value.isEmpty
    return !isValid ? "()" : "(\(joinedKey()),\(value))"
  }
}

// MARK: - Homa.Assembler Separator Shim

extension Homa.Assembler {
  /// The reading separator, hardcoded to "-". Matches the old `Megrez.Compositor.separator`.
  @inlinable
  nonisolated public var separator: String { Self.theSeparator }

  /// The reading separator, hardcoded to "-". Matches the old `Megrez.Compositor.separator`.
  @inlinable
  nonisolated public static var theSeparator: String { "-" }
}
