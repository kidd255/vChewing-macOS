// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

extension Homa.Assembler {
  /// 最後一段固定區間的終點，供尾端輸入查詢。
  public var protectedKeyCount: Int { revisableKeyCount == nil ? 0 : fixedRanges.last?.upperBound ?? 0 }

  /// 編輯中段時，文脈建議只可修改兩側固定詞之間的讀音。手動改選可解除目標區間。
  public func automaticRange(at location: Int) -> Range<Int>? {
    guard length > 0 else { return nil }
    let index = min(max(0, location), length - 1)
    var lowerBound = 0
    if revisableKeyCount != nil {
      for range in fixedRanges {
        if range.contains(index) { return nil }
        if range.lowerBound > index { return lowerBound ..< range.lowerBound }
        lowerBound = range.upperBound
      }
    }
    return lowerBound ..< length
  }

  @discardableResult
  public func assemble() -> [Homa.GramInPath] {
    assemble(unchangedThrough: length)
  }

  @discardableResult
  internal func assemble(
    unchangedThrough limit: Int, windowEnd: Int? = nil, refreshing: Bool = false,
    replacing: Range<Int>? = nil
  ) -> [Homa.GramInPath] {
    let old = assembledSentence
    let ageLimit = min(limit, (windowEnd ?? length) - max(1, revisableKeyCount ?? length))
    var first = 0
    var retained = [Homa.GramInPath]()
    var fixed = [Int: Boundary]()
    fixedRanges.removeAll(keepingCapacity: true)
    if revisableKeyCount != nil {
      // 插入或刪除只改變編輯點之後的座標。僅解除與操作相交的詞，保留兩側完整節點。
      let shift = length - old.totalKeyCount
      var position = 0
      for var word in old {
        let range = position ..< position + word.segLength
        position = range.upperBound
        if range.upperBound <= limit, range.lowerBound < ageLimit {
          retained.append(word)
          first = range.upperBound
          continue
        }
        guard replacing?.overlaps(range) != true else { continue }
        let start: Int
        if range.upperBound <= limit {
          start = range.lowerBound
        } else if range.lowerBound >= limit + max(0, -shift) {
          start = range.lowerBound + shift
        } else {
          continue
        }
        guard segments.indices.contains(start), let node = segments[start][word.segLength] else { continue }
        if refreshing {
          // 詞庫重載可能改變排序。按字音重新找到仍在庫的手選詞，已濾除的詞則解除固定。
          guard word.isExplicit, let index = node.grams.firstIndex(where: {
            $0.isUnigram && $0.keyArray == word.keyArray && $0.current == word.value
          }) else { continue }
          node.overrideStatus = .init(
            currentOverrideType: .withSpecified, isExplicitlyOverridden: true, currentUnigramIndex: index
          )
          word = .init(gram: node.grams[index], isExplicit: true)
        }
        guard node.currentGram == word.gram else { continue }
        let forced = node.currentOverrideType == .withSpecified && node.overridingScore > 0
        let hard = word.isExplicit || forced || Self.isPunctuation(word.value)
        guard hard || (word.segLength > 1 && matches(word.gram, at: start)) else { continue }
        let boundary = Boundary(
          range: start ..< start + word.segLength, word: word,
          allowsExtension: !hard && !node.isOverridden && !word.isReadingMismatched
        )
        for i in boundary.range { fixed[i] = boundary }
      }
    }
    if revisableKeyCount != nil {
      // 覆寫時舊詞的邊界已解除。立即固定剛選定的節點，下一次自動建議才能看到它。
      if let range = replacing, let node = segments[range.lowerBound][range.count],
         node.currentOverrideType == .withSpecified, node.overridingScore > 0, let gram = node.currentGram {
        let item = Boundary(
          range: range, word: .init(gram: gram, isExplicit: node.isExplicitlyOverridden), allowsExtension: false
        )
        for index in range { fixed[index] = item }
      }
      // 新輸入的標點尚不在上次組句中。即使一次插入多個音節也不可跨過標點。
      for i in first ..< length where fixed[i] == nil {
        guard let node = segments[i][1], let gram = node.currentGram, Self.isPunctuation(gram.current) else { continue }
        fixed[i] = Boundary(
          range: i ..< i + 1, word: .init(gram: gram, isExplicit: node.isExplicitlyOverridden),
          allowsExtension: false
        )
      }
    }

    let path = bestPath(from: first, previous: retained.last?.value, fixed: fixed)
    if first > 0 { fixedRanges.append(0 ..< first) }
    if revisableKeyCount != nil {
      var position = first
      for word in path {
        let range = position ..< position + word.segLength
        // 延伸詞繼承舊詞邊界，避免 POM 以完整新詞為名改寫原文。
        if word.isExplicit || range.contains(where: { fixed[$0] != nil }) { fixedRanges.append(range) }
        position = range.upperBound
      }
    }
    retained.append(contentsOf: path)
    assembledSentence = retained
    return assembledSentence
  }

  private struct Boundary {
    let range: Range<Int>
    let word: Homa.GramInPath
    let allowsExtension: Bool
  }

  private static func isPunctuation(_ value: String) -> Bool {
    !value.isEmpty && value.allSatisfy(\.isPunctuation)
  }

  private func matches(_ gram: Homa.Gram, at start: Int) -> Bool {
    for (offset, reading) in gram.keyArray.enumerated() {
      switch keys[start + offset] {
      case let .singleKey(key): if key != reading { return false }
      case let .multipleKeys(options): if !options.contains(reading) { return false }
      }
    }
    return true
  }

  /// 固定區間內只沿用原詞。覆蓋一個或多個自動詞的候選必須逐段保留文字與讀音。
  private func exactWord(_ node: Homa.Node, in range: Range<Int>, covering words: [Boundary]) -> Homa.Gram? {
    node.selectExactMatch { gram in
      guard gram.isUnigram, gram.segLength == range.count, matches(gram, at: range.lowerBound) else { return false }
      if words.isEmpty { return true }
      guard !gram.isReadingMismatched else { return false }
      return words.allSatisfy { item in
        let offset = item.range.lowerBound - range.lowerBound
        return gram.keyArray.dropFirst(offset).starts(with: item.word.keyArray)
          && gram.current.dropFirst(offset).starts(with: item.word.value)
      }
    }
  }

  /// 回傳整段涵蓋的舊詞。切到半個詞、或試圖跨過強制邊界時，這一格無效。
  private func boundaries(in range: Range<Int>, fixed: [Int: Boundary]) -> [Boundary]? {
    guard !fixed.isEmpty else { return [] }
    var covered = [Boundary]()
    for offset in range {
      guard let item = fixed[offset] else { continue }
      guard item.range.lowerBound >= range.lowerBound, item.range.upperBound <= range.upperBound,
            range == item.range || item.allowsExtension else { return nil }
      if item.range.lowerBound == offset { covered.append(item) }
    }
    return covered
  }

  /// 每一對起訖點由 segments 提供一格。只在未切入固定詞的位置轉移，
  /// 重疊詞以整條路徑比較，避免貪婪地讓較早命中的短詞阻擋完整長詞。
  private func bestPath(
    from first: Int, previous: String?, fixed: [Int: Boundary]
  ) -> [Homa.GramInPath] {
    guard first < length else { return [] }
    let smart = revisableKeyCount != nil
    let size = length - first
    // 先比完整區間。只有注音不符、邊界不允許、或沒有整詞時才需要比較各種切法。
    if smart, let node = segments[first][size],
       let covered = boundaries(in: first ..< length, fixed: fixed) {
      if let item = covered.first, item.range.count == size { return [item.word] }
      if let gram = exactWord(node, in: first ..< length, covering: covered) {
        return [.init(gram: gram, isExplicit: false)]
      }
    }
    typealias Rank = (score: Double, selections: Double, negWords: Int, frequency: Double)
    var dp = [Rank](repeating: (-.infinity, 0, 0, 0), count: size + 1)
    var parent = [Homa.GramInPath?](repeating: nil, count: size + 1)
    // 依終點索引直接命中的起點。同區間的切法略過，起點交錯的詞仍可參與比較。
    var exactStarts = [Int: Set<Int>]()
    dp[0] = (0, 0, 0, 0)
    for i in 0 ..< size where dp[i].score.isFinite {
      let start = first + i
      if let item = fixed[start], item.range.lowerBound != start { continue }
      spanLoop: for span in segments[start].keys.sorted(by: >) {
        let end = start + span
        guard span > 0, end <= length, let node = segments[start][span] else { continue }
        let range = start ..< end
        guard let covered = boundaries(in: range, fixed: fixed) else { continue }
        let preserved = covered.first.flatMap { $0.range == range ? $0.word : nil }
        let exact = preserved?.gram ?? (smart ? exactWord(node, in: range, covering: covered) : nil)
        if !covered.isEmpty, exact == nil { continue }
        guard let gram = exact ?? node.currentGram, gram.segLength == span else { continue }
        if smart, let starts = exactStarts[end] {
          var predecessor = i
          while predecessor > 0, i + span - predecessor < maxSegLength, let step = parent[predecessor] {
            predecessor -= step.segLength
            if starts.contains(predecessor) { continue spanLoop }
          }
        }
        if smart, span > 1, exact != nil { exactStarts[end, default: []].insert(i) }
        let prior = parent[i]?.value ?? previous ?? ""
        var rank = dp[i]
        if smart {
          let units = gram.current.utf16.count
          let count = gram.selection?.count ?? 0
          if node.currentOverrideType == .withSpecified || !gram.isUnigram {
            rank.score += node.getScore(previous: prior)
          } else if exact != nil || (node.isOverridden && matches(gram, at: start)) {
            rank.score += Homa.groupingScore(units: units)
            if gram.origin == .hidden && count == 0 { rank.score -= 1 }
          } else {
            // 半注音仍可參與一般尋路，但不可取得完整詞的長度加分。
            rank.score += gram.selection?.segmentScore ?? gram.probability
          }
          rank.negWords -= 1
          if span > 1 { rank.selections += Double(count) }
          if units > 1 { rank.frequency += gram.lexicalCount ?? gram.selection?.segmentScore ?? gram.probability }
        } else {
          rank.score += node.getScore(previous: prior)
        }
        if rank > dp[i + span] {
          dp[i + span] = rank
          parent[i + span] = preserved ?? .init(gram: gram, isExplicit: node.isExplicitlyOverridden)
        }
      }
    }

    var result = [Homa.GramInPath]()
    var position = size
    while position > 0 {
      guard let word = parent[position] else { return [] }
      result.append(word)
      position -= word.segLength
    }
    return result.reversed()
  }
}

extension Homa {
  /// 報告 §6.3。詞庫直接命中時 k 為零，合成候選可傳入已知的 k。
  /// 原廠冪函式依第二參數 2.0 推定為平方。
  static func groupingScore(units: Int, k: Int = 0) -> Double {
    if k < 1 { return units <= 1 ? 0 : Double(units) * Double(units) }
    if k == units { return Double(k) }
    let remaining = Double(units) - Double(k) + 1
    return remaining * remaining + Double(k - 1)
  }
}
