// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Homa

// MARK: - 自動完成與英文前綴補全的查詢

extension LMAssembly.LMInstantiator {
  // MARK: Public

  /// 英文前綴補全的一筆結果。
  public struct EnglishCompletion: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
      /// 使用者學習資料庫（A）記過的詞。
      case learned
      /// 使用者片語中的英文 key。
      case userPhrase
      /// 內建英文詞頻表。
      case lexicon
      /// 外部詞庫（E）的英文詞表。
      case externalLexicon
    }

    public init(word: String, typedForm: String, score: Double, learnedCount: Int, source: Source) {
      self.word = word
      self.typedForm = typedForm
      self.score = score
      self.learnedCount = learnedCount
      self.source = source
    }

    /// 全小寫的英文 key。
    public let word: String
    /// 顯示形態（學習過的原形、使用者片語的值、或與 `word` 相同）。
    public let typedForm: String
    /// 詞頻分數（log10 概率；使用者片語為其權重）。
    public let score: Double
    /// A 的使用計數；無則 0。
    public let learnedCount: Int
    public let source: Source
  }

  /// 以 `prefix` 開頭的英文詞（不含前綴本身），依「學習計數 → 來源 → 分數 → 字典序」排序。
  /// 前綴會先小寫化；不符合英文 key 正規形式、功能關閉或磁帶模式時回傳空陣列。
  public func englishCompletions(prefix: String, limit: Int) -> [EnglishCompletion] {
    guard config.isEnglishWordsEnabled, !config.isCassetteEnabled, limit > 0 else { return [] }
    let normalized = prefix.lowercased()
    guard Self.isEligibleEnglishWordKey(normalized) else { return [] }
    var results: [EnglishCompletion] = []
    var seen: Set<String> = []

    // 1. 學習資料庫：目前 app 範圍與全域，同 word 取較大計數、原形以 app 範圍優先。
    if let db = Self.learningDB {
      var learned: [String: (typedForm: String, count: Int)] = [:]
      // learningScopes 回 ["", app]：先全域再 app，讓 app 的原形覆蓋全域。
      for scope in Self.learningScopes(for: config.currentAppScope) {
        for (word, usage) in db.allEnglishWordUsage(scope: scope) where word.hasPrefix(normalized) {
          let previous = learned[word]
          learned[word] = (usage.typedForm, Swift.max(previous?.count ?? 0, usage.userCount))
        }
      }
      for (word, entry) in learned {
        results.append(.init(
          word: word,
          typedForm: entry.typedForm,
          score: scoreOfEnglishWord(word) ?? -6.0,
          learnedCount: entry.count,
          source: .learned
        ))
        seen.insert(word)
      }
    }

    // 2. 使用者片語中的英文 key。
    if !config.bypassUserPhrasesData {
      for key in lmUserPhrases.keys(matchingPrefix: normalized) where Self.isEligibleEnglishWordKey(key) {
        guard !seen.contains(key) else { continue }
        guard let gram = lmUserPhrases.unigramsFor(key: key, keyArray: [key]).first else { continue }
        results.append(.init(
          word: key, typedForm: gram.current, score: gram.probability, learnedCount: 0, source: .userPhrase
        ))
        seen.insert(key)
      }
    }

    // 3. 內建詞頻表。
    for key in Self.lmEnglishWords.keys(matchingPrefix: normalized) where !seen.contains(key) {
      let score = Self.lmEnglishWords
        .unigramsFor(key: key, keyArray: [key], includeTemporaryData: false)
        .map(\.probability)
        .max() ?? -6.0
      results.append(.init(word: key, typedForm: key, score: score, learnedCount: 0, source: .lexicon))
      seen.insert(key)
    }

    // 4. 外部詞庫的英文詞表。
    // `limit * 4`：SQL 端已依分數排序取前 N 筆，但這裡還會再被上方的 `seen`
    // （與內建表重複者）與下面的排序／截斷處理掉一部分，取 4 倍當作去重耗損的餘裕，
    // 避免外部詞庫明明有足夠候選、卻因為前面幾筆恰好被判重複而在合併結果裡少於預期。
    if isExternalLexiconUsable, let lexicon = Self.externalLexicon {
      for entry in lexicon.englishEntries(prefix: normalized, limit: limit * 4)
        where !seen.contains(entry.word) {
        results.append(
          .init(
            word: entry.word,
            typedForm: entry.word,
            score: entry.score,
            learnedCount: 0,
            source: .externalLexicon
          )
        )
        seen.insert(entry.word)
      }
    }

    results.removeAll { $0.word == normalized }
    results.sort { lhs, rhs in
      if lhs.learnedCount != rhs.learnedCount { return lhs.learnedCount > rhs.learnedCount }
      let lhsRank = Self.sourceRank(lhs.source)
      let rhsRank = Self.sourceRank(rhs.source)
      if lhsRank != rhsRank { return lhsRank < rhsRank }
      if lhs.score != rhs.score { return lhs.score > rhs.score }
      return lhs.word < rhs.word
    }
    return Array(results.prefix(limit))
  }

  /// 讀音鏈以 `readings`（加分隔符）開頭且更長的詞：使用者片語先、其後原廠依分數、
  /// 最後外部詞庫主層（若可用）。以 (讀音鏈, 值) 去重；磁帶模式或空讀音回傳空陣列。
  public func chineseCompletions(readings: [String], limit: Int) -> [Homa.Gram] {
    guard !config.isCassetteEnabled, limit > 0, !readings.isEmpty,
          readings.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("_") }) else { return [] }
    let chain = readings.joined(separator: "-")
    var results: [Homa.Gram] = []
    var seen: Set<String> = []
    func append(_ gram: Homa.Gram) {
      guard gram.keyArray.count > readings.count,
            Array(gram.keyArray.prefix(readings.count)) == readings else { return }
      let signature = gram.keyArray.joined(separator: "-") + "\t" + gram.current
      guard seen.insert(signature).inserted else { return }
      results.append(gram)
    }
    if !config.bypassUserPhrasesData {
      lmUserPhrases.unigramsFor(keyPrefix: chain + "-")
        .sorted { $0.probability > $1.probability }
        .forEach(append)
    }
    factoryCoreUnigramsFor(key: chain, keyArray: readings, strategy: .strictSuperset)
      .sorted { $0.probability > $1.probability }
      .forEach(append)
    // 外部詞庫主層的嚴格更長詞查詢：規格 §4 講的用途正是這裡。SQL 端已依分數排序，
    // `limit * 4` 同樣是給上面 `append` 的 (讀音鏈, 值) 去重與下面截斷保留餘裕
    // （理由與 `englishCompletions` 那份同名倍數註解一致）。
    if isExternalLexiconUsable, let lexicon = Self.externalLexicon {
      lexicon.longerEntries(readingPrefix: chain, limit: limit * 4).forEach(append)
    }
    return Array(results.prefix(limit))
  }

  // MARK: Private

  private static func sourceRank(_ source: EnglishCompletion.Source) -> Int {
    switch source {
    case .learned: return 0
    case .userPhrase: return 1
    case .lexicon: return 2
    case .externalLexicon: return 3
    }
  }
}
