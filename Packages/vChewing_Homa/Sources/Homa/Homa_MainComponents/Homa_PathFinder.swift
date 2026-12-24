// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

extension Homa.Assembler {
  /// 後續讀音要拆開已成詞的內容時，新路徑必須多出的分數（以 10 為底的對數機率）。
  ///
  /// 單元圖的分數常只差百分之幾，例如「差異＋是」（-9.088）與「差＋意識」（-9.038）。
  /// 若不設門檻，每多打一個字都可能讓前面已正確的詞跳動。0.75 是以逐字輸入模擬比較後的取值：
  /// 正確內容被改錯的次數約減少兩成，整體正確率持平；再往上調，正確率便開始下降。
  internal static let formedWordSplitPenalty: Double = 0.75

  /// 自動建議可覆寫的最早讀音位置。手動選字不受此限。
  public var protectedKeyCount: Int {
    protectedPrefix(through: length, windowEnd: length).keyCount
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
  internal func assemble(unchangedThrough limit: Int, windowEnd: Int? = nil) -> [Homa.GramInPath] {
    let prefix = protectedPrefix(through: limit, windowEnd: windowEnd ?? length)
    Homa.PathFinder(
      config: config,
      prefix: prefix,
      formedWords: formedWords(through: limit),
      assembledSentence: &assembledSentence
    )
    return assembledSentence
  }

  /// 上次組句中、編輯點之前的多字詞所佔的讀音範圍。僅在限制回改範圍時（連續輸入）使用。
  private func formedWords(through limit: Int) -> [Range<Int>] {
    guard revisableKeyCount != nil else { return [] }
    var result = [Range<Int>]()
    var position = 0
    for gram in assembledSentence {
      let end = position + gram.segLength
      guard end <= limit else { break }
      if gram.segLength > 1 { result.append(position ..< end) }
      position = end
    }
    return result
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
      if position < boundary || gram.isExplicit || isPunctuation(gram.value) {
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
      formedWords: [Range<Int>] = [],
      assembledSentence: inout [Homa.GramInPath]
    ) {
      var newAssembledSentence = [Homa.GramInPath]()
      defer { assembledSentence = newAssembledSentence }
      guard !config.segments.isEmpty else { return }

      // 動態規劃和回溯採用後段的相對位置，只有查詢節點時才換回完整座標。
      let keyCount = config.keys.count - prefix.keyCount
      let preserved = config.assembledSentence.prefix(prefix.wordCount)

      // 動態規劃陣列：dp[i] 表示到位置 i 的最佳分數
      var dp = [Double](repeating: Double(Int32.min), count: keyCount + 1)
      // 回溯陣列：parent[i] 記錄到達位置 i 的最佳前驅節點和使用者刻意覆蓋之狀態
      var parent = [GramState?](repeating: nil, count: keyCount + 1)

      // 前文對每條後續路徑貢獻相同的分數。保留最後一詞，供雙元圖查詢。
      dp[0] = 0
      if let last = preserved.last {
        parent[0] = (last.gram, last.isExplicit)
      }

      // DAG 動態規劃主循環
      for i in 0 ..< keyCount {
        guard dp[i] > Double(Int32.min) else { continue } // 只處理可達的位置

        // 遍歷從位置 i 開始的所有可能節點
        for (length, nextNode) in config.segments[prefix.keyCount + i] {
          guard let nextGram = nextNode.currentGram else { continue }

          let nextPos = i + length
          guard nextPos <= keyCount else { continue }

          // 計算新的權重分數，考慮前一個字詞的影響
          let previousCurrent = parent[i]?.gram?.current ?? ""
          var newScore = dp[i] + nextNode.getScore(previous: previousCurrent)
          // 從已成詞的內容中間起頭、又吃進其後讀音的節點，須明顯勝出才能拆開該詞。
          // 詞的延伸（起點不變、變得更長）不受影響。
          let nodeStart = prefix.keyCount + i
          let nodeEnd = nodeStart + length
          let splitsFormedWord = formedWords.contains {
            $0.lowerBound < nodeStart && nodeStart < $0.upperBound && $0.upperBound < nodeEnd
          }
          if splitsFormedWord { newScore -= Homa.Assembler.formedWordSplitPenalty }

          // 如果找到更好的路徑，更新 dp 和 parent
          if newScore > dp[nextPos] {
            dp[nextPos] = newScore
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
