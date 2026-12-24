// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

extension Homa.Assembler {
  /// 本次組句前已固定的讀音。若舊詞剛延伸，整個新詞都不可被自動建議拆開。
  public var protectedKeyCount: Int {
    guard revisableKeyCount != nil else { return 0 }
    if let appendBoundary, appendBoundary < length,
       let hit = assembledSentence.findGram(at: appendBoundary) {
      return hit.range.lowerBound < appendBoundary ? hit.range.upperBound : appendBoundary
    }
    return protectedPrefix(through: length, windowEnd: length).keyCount
  }

  /// 組句函式，會以 DAG (Directed Acyclic Graph) 動態規劃演算法更新當前組字器的 assembledSentence。
  ///
  /// 此演算法使用動態規劃在有向無環圖中尋找具有最優評分的路徑，從而確定最合適的詞彙組合。
  /// DAG 演算法相對於 Dijkstra 演算法更簡潔，記憶體使用量更少。
  ///
  /// - Returns: 組句結果（已選字詞陣列）。
  @discardableResult
  public func assemble() -> [Homa.GramInPath] {
    assemble(unchangedThrough: length)
  }

  /// 編輯中段時，從編輯點附近重新斷詞，絕不沿用橫跨編輯點的舊節點。
  @discardableResult
  internal func assemble(
    unchangedThrough limit: Int, windowEnd: Int? = nil, appending: Bool = false
  ) -> [Homa.GramInPath] {
    let prefix = protectedPrefix(through: limit, windowEnd: windowEnd ?? length)
    appendBoundary = appending && revisableKeyCount != nil ? prefix.keyCount : nil
    if appending, revisableKeyCount != nil, appendExactMatch(after: prefix) {
      return assembledSentence
    }
    Homa.PathFinder(
      config: config,
      prefix: prefix,
      useSelectionHistory: revisableKeyCount != nil,
      assembledSentence: &assembledSentence
    )
    return assembledSentence
  }

  /// 完整匹配只接受每個位置皆為實際輸入的讀音，前綴查詢回傳的補全不算命中。
  private func matches(_ gram: Homa.Gram, at start: Int) -> Bool {
    guard start >= 0, start + gram.segLength <= keys.count else { return false }
    for (offset, reading) in gram.keyArray.enumerated() {
      switch keys[start + offset] {
      case let .singleKey(key): if key != reading { return false }
      case let .multipleKeys(options): if !options.contains(reading) { return false }
      }
    }
    return true
  }

  /// 只在尾端新增讀音時採用。使用者改選、編輯中段和重新載入詞庫都必須重新評估。
  private func appendExactMatch(after prefix: (wordCount: Int, keyCount: Int)) -> Bool {
    func exactWord(from start: Int, extending word: Homa.GramInPath? = nil) -> Homa.Gram? {
      guard start < length, let node = segments[start][length - start] else { return nil }
      return node.selectExactMatch { gram in
        guard gram.isUnigram, gram.segLength == length - start, matches(gram, at: start) else { return false }
        guard let word else { return true }
        return gram.current.hasPrefix(word.value) && gram.keyArray.starts(with: word.keyArray)
      }
    }

    // 自動成詞可以原樣延伸，例如「差異」變成「差異性」。不可吞掉手選或改寫原詞。
    if prefix.wordCount > 0 {
      let last = assembledSentence[prefix.wordCount - 1]
      let start = prefix.keyCount - last.segLength
      if !last.isExplicit, last.segLength > 1, !last.isReadingMismatched,
         segments[start][last.segLength]?.isOverridden == false,
         let longer = exactWord(from: start, extending: last) {
        assembledSentence = Array(assembledSentence.prefix(prefix.wordCount - 1))
          + [.init(gram: longer, isExplicit: false)]
        return true
      }
    }
    guard let word = exactWord(from: prefix.keyCount) else { return false }
    assembledSentence = Array(assembledSentence.prefix(prefix.wordCount))
      + [.init(gram: word, isExplicit: false)]
    return true
  }

  /// 僅沿用上次組句的完整節點。界線落在詞中時保留整個詞，並保留原本的手選標記。
  /// 近期若有手選或標點，從該節點之後才開始重新斷詞。
  private func protectedPrefix(through limit: Int, windowEnd: Int) -> (wordCount: Int, keyCount: Int) {
    guard let revisableKeyCount, limit > 0 else { return (0, 0) }
    func isPunctuation(_ value: String) -> Bool {
      !value.isEmpty && value.allSatisfy(\.isPunctuation)
    }
    var boundary = windowEnd - max(1, revisableKeyCount)
    // 新插入的標點尚未出現在上次組句結果中。
    if segments.indices.contains(limit), let value = segments[limit][1]?.value, isPunctuation(value) {
      boundary = limit
    }
    var position = 0
    var prefix = (wordCount: 0, keyCount: 0)
    for (index, gram) in assembledSentence.enumerated() {
      let end = position + gram.segLength
      guard end <= limit else { break }
      let fixedWord = gram.segLength > 1 && matches(gram.gram, at: position)
      // 強制的文脈覆寫也要保留。普通的單音節建議仍允許後面的讀音組成長詞。
      let node = segments[position][gram.segLength]
      let forced = node?.currentOverrideType == .withSpecified && (node?.overridingScore ?? 0) > 0
      if position < boundary || gram.isExplicit || isPunctuation(gram.value) || fixedWord || forced {
        prefix = (index + 1, end)
      }
      position = end
    }
    return prefix
  }
}

// MARK: - Homa.PathFinder

extension Homa {
  final class PathFinder {
    // MARK: Lifecycle

    /// 組句工具，會以 DAG 動態規劃演算法更新當前組字器的 assembledSentence。
    ///
    /// 該演算法使用動態規劃在有向無環圖中尋找具有最高分數的路徑，即最可能的字詞組合。
    /// DAG 演算法相對簡潔，記憶體使用量較少。
    @discardableResult
    init(
      config: Homa.Config,
      prefix: (wordCount: Int, keyCount: Int),
      useSelectionHistory: Bool,
      assembledSentence: inout [Homa.GramInPath]
    ) {
      var newAssembledSentence = [Homa.GramInPath]()
      defer { assembledSentence = newAssembledSentence }
      guard !config.segments.isEmpty else { return }

      // 動態規劃和回溯採用後段的相對位置，只有查詢節點時才換回完整座標。
      let keyCount = config.keys.count - prefix.keyCount
      let preserved = config.assembledSentence.prefix(prefix.wordCount)

      // 主分相同時依序比較多音節手選次數、詞數（少者優先）、多音節詞庫分數。
      typealias Rank = (score: Double, selections: Double, negWords: Int, lexical: Double)
      var dp = [Rank](repeating: (-.infinity, 0, 0, 0), count: keyCount + 1)
      // 回溯陣列：parent[i] 記錄到達位置 i 的最佳前驅節點和使用者刻意覆蓋之狀態
      var parent = [GramState?](repeating: nil, count: keyCount + 1)

      // 前文對每條後續路徑貢獻相同的分數。保留最後一詞，供雙元圖查詢。
      dp[0] = (0, 0, 0, 0)
      if let last = preserved.last {
        parent[0] = (last.gram, last.isExplicit)
      }

      // DAG 動態規劃主循環
      for i in 0 ..< keyCount {
        guard dp[i].score.isFinite else { continue }

        // 遍歷從位置 i 開始的所有可能節點
        for (length, nextNode) in config.segments[prefix.keyCount + i] {
          guard let nextGram = nextNode.currentGram else { continue }

          let nextPos = i + length
          guard nextPos <= keyCount else { continue }

          // 計算新的權重分數，考慮前一個字詞的影響
          let previousCurrent = parent[i]?.gram?.current ?? ""
          let score = nextNode.getScore(previous: previousCurrent)
          var rank = dp[i]
          if useSelectionHistory {
            // 不讓同音候選的微量排序加分左右斷詞，也不覆蓋手選、雙元圖或 POM 的權重。
            let base = nextGram.selection?.segmentScore ?? nextGram.probability
            rank.score += nextNode.isOverridden ? score : base
            rank.negWords -= 1
            if length > 1 {
              rank.selections += Double(nextGram.selection?.count ?? 0)
              rank.lexical += base
            }
          } else {
            rank.score += score
          }

          // 如果找到更好的路徑，更新 dp 和 parent
          if rank > dp[nextPos] {
            dp[nextPos] = rank
            parent[nextPos] = (nextGram, nextNode.isExplicitlyOverridden)
          }
        }
      }

      // 回溯構建最佳路徑
      var resultReversed: [Homa.GramInPath] = []
      var currentPos = keyCount

      // 從終點開始回溯
      while currentPos > 0 {
        guard let parentInfo = parent[currentPos], let gram = parentInfo.gram else { return }

        resultReversed.append(
          .init(gram: gram, isExplicit: parentInfo.isExplicit)
        )
        currentPos -= gram.keyArray.count
      }

      newAssembledSentence.reserveCapacity(prefix.wordCount + resultReversed.count)
      newAssembledSentence.append(contentsOf: preserved)
      newAssembledSentence.append(contentsOf: resultReversed.reversed())
    }

    // MARK: Private

    private typealias GramState = (gram: Homa.Gram?, isExplicit: Bool)
  }
}
