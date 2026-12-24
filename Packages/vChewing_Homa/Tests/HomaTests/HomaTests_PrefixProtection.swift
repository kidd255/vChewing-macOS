// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Homa
import HomaSharedTestComponents
import Testing

@Suite
struct HomaTestsPrefixProtection {
  private let readings = ["ji4", "gong1", "zuo4", "ren2", "yuan2", "ming2", "dan1"]

  private func makeAssembler() -> Homa.Assembler {
    let lm = TestLM(rawData: HomaTests.strLMSampleDataPrefixProtection)
    let assembler = Homa.Assembler(gramQuerier: { lm.queryGrams($0) })
    assembler.revisableKeyCount = 6
    return assembler
  }

  @Test("[Homa] Prefix protection keeps a whole word at the window edge")
  func protectWholeWord() throws {
    let assembler = makeAssembler()
    for key in readings.dropLast() { try assembler.insertKey(key) }
    #expect(assembler.assembledSentence.first?.value == "技工")
    let unrestricted = assembler.copy
    unrestricted.revisableKeyCount = nil
    try unrestricted.insertKey("dan1")
    #expect(unrestricted.assembledSentence.values == ["既", "工作人員名單"])
    try assembler.insertKey("dan1")
    #expect(assembler.assembledSentence.first?.value == "技工")
    #expect(assembler.assemble().first?.value == "技工")
    #expect(assembler.assembledSentence.allSatisfy { !$0.isExplicit })
  }

  @Test("[Homa] Prefix protection preserves short corrections across a long composition")
  func continuousTypingAndReset() throws {
    let lm = TestLM(rawData: HomaTests.strLMSampleDataTechGuarden)
    let assembler = Homa.Assembler(gramQuerier: { lm.queryGrams($0) })
    assembler.revisableKeyCount = 6
    for _ in 0 ..< 32 {
      let previous = assembler.assembledSentence
      try assembler.insertKey("ke1")
      #expect(assembler.assembledSentence.last?.value == "顆")
      try assembler.insertKey("ji4")
      #expect(assembler.assembledSentence.last?.value == "科技")
      try assembler.insertKey("gong1")
      try assembler.insertKey("yuan2")
      #expect(assembler.assembledSentence.values == previous.values + ["科技", "公園"])
    }
    #expect(assembler.actualKeys.count == 128)
    assembler.clear()
    try assembler.insertKey("ji4")
    #expect(assembler.assembledSentence.values == ["既"])
  }

  @Test("[Homa] Prefix protection allows editing inside the previous word")
  func editPrefix() throws {
    let assembler = makeAssembler()
    for key in readings { try assembler.insertKey(key) }
    assembler.cursor = 1
    try assembler.insertKey("ren2")
    #expect(assembler.assembledSentence.values == ["既", "人", "工作人員名單"])
    #expect(assembler.actualKeys == assembler.keys.map(\.first))
    try assembler.dropKey(direction: .rear)
    #expect(assembler.assembledSentence.values == ["既", "工作人員名單"])
    #expect(assembler.actualKeys == assembler.keys.map(\.first))
  }

  @Test("[Homa] Prefix protection allows a manual correction and retains it on append")
  func correctPrefix() throws {
    let assembler = makeAssembler()
    for key in readings { try assembler.insertKey(key) }
    assembler.cursor = 0
    try assembler.overrideCandidate(
      .init(keyArray: ["ji4"], value: "濟"), at: 0, isExplicitlyOverridden: true
    )
    #expect(assembler.assembledSentence.first?.value == "濟")
    assembler.cursor = assembler.length
    try assembler.insertKey("ren2")
    #expect(assembler.assembledSentence.first?.value == "濟")
    #expect(assembler.assembledSentence.first?.isExplicit == true)
  }

  @Test("[Homa] Prefix protection respects punctuation even inside the active window")
  func punctuationBoundary() throws {
    let lm = TestLM(rawData: """
    a 甲 -5
    comma ， -5
    b 乙 -5
    a-comma-b 假，乙 -1
    a-b 甲板 -1
    """)
    let assembler = Homa.Assembler(gramQuerier: { lm.queryGrams($0) })
    assembler.revisableKeyCount = 6
    for key in ["a", "comma", "b"] { try assembler.insertKey(key) }
    #expect(assembler.assembledSentence.values == ["甲", "，", "乙"])
    assembler.cursor = 1
    try assembler.dropKey(direction: .front)
    #expect(assembler.assembledSentence.values == ["甲板"])
  }

  /// 分數取自原廠辭典：差異＋是 = -9.088、差＋意識 = -9.038，兩者僅差 0.05。
  private static let strLMSampleDataWordSplit = """
  cha1 差 -5.147
  yi4 亦 -5.127
  shi4 是 -5.009
  cha1-yi4 差異 -4.079
  yi4-shi4 意識 -3.891
  """

  private func typeWordSplitSample(
    extraData: String = "", revisableKeyCount: Int? = 6
  ) throws
    -> Homa.Assembler {
    let lm = TestLM(rawData: Self.strLMSampleDataWordSplit + "\n" + extraData)
    let assembler = Homa.Assembler(gramQuerier: { lm.queryGrams($0) })
    assembler.revisableKeyCount = revisableKeyCount
    for key in ["cha1", "yi4", "shi4"] { try assembler.insertKey(key) }
    return assembler
  }

  @Test("[Homa] A formed word is not split by a marginally better path")
  func keepFormedWordOnNearTie() throws {
    let assembler = try typeWordSplitSample()
    #expect(assembler.assembledSentence.values == ["差異", "是"])
    // 重新組句、刪掉末字再重打，結果都不能跳動。
    #expect(assembler.assemble().values == ["差異", "是"])
    try assembler.dropKey(direction: .rear)
    #expect(assembler.assembledSentence.values == ["差異"])
    try assembler.insertKey("shi4")
    #expect(assembler.assembledSentence.values == ["差異", "是"])
    #expect(assembler.assembledSentence.allSatisfy { !$0.isExplicit })
  }

  @Test("[Homa] An exact match inside a sentence is as stable as one at its start")
  func exactMatchAfterUnfixedSingle() throws {
    let lm = TestLM(rawData: """
    kan4 看 -1
    cha1 差 -1
    yi4 亦 -1
    shi4 是 -1
    cha1-yi4 差異 -12
    yi4-shi4 意識 0
    """)
    let assembler = Homa.Assembler(gramQuerier: { lm.queryGrams($0) })
    assembler.revisableKeyCount = 6
    for key in ["kan4", "cha1", "yi4"] { try assembler.insertKey(key) }
    #expect(assembler.assembledSentence.values == ["看", "差異"])
    try assembler.insertKey("shi4")
    #expect(assembler.assembledSentence.values == ["看", "差異", "是"])
  }

  @Test("[Homa] Only manual selection may split a fixed word")
  func protectFormedWordOnClearWin() throws {
    let assembler = try typeWordSplitSample(extraData: "yi4-shi4 議事 -2.5")
    #expect(assembler.assembledSentence.values == ["差異", "是"])
    #expect(assembler.protectedKeyCount == 2)
    try assembler.overrideCandidate(
      .init(keyArray: ["yi4", "shi4"], value: "議事"), at: 2, isExplicitlyOverridden: true
    )
    #expect(assembler.assembledSentence.values == ["差", "議事"])
    #expect(assembler.automaticRange(at: 1) == nil)
    #expect(assembler.automaticRange(at: 0) == 0 ..< 1)
    try assembler.insertKey("shi4")
    #expect(assembler.assembledSentence.values == ["差", "議事", "是"])
    #expect(assembler.assembledSentence[1].isExplicit)
  }

  @Test("[Homa] A formed word can still grow into a longer word")
  func growFormedWord() throws {
    // 即使分數較低，完整匹配且沿用既有文字也應直接延伸。
    let assembler = try typeWordSplitSample(extraData: "cha1-yi4-shi4 差異式 -12.0")
    #expect(assembler.assembledSentence.values == ["差異式"])
    #expect(assembler.protectedKeyCount == 3)
    let longer = try typeWordSplitSample(extraData: "xing4 性 -3\ncha1-yi4-xing4 差異性 -12")
    try longer.dropKey(direction: .rear)
    try longer.insertKey("xing4")
    #expect(longer.assembledSentence.values == ["差異性"])
  }

  @Test("[Homa] Exact phrase cannot change existing text or consume a manual selection")
  func exactMatchBoundaries() throws {
    let assembler = try typeWordSplitSample(extraData: "cha1-yi4-shi4 差意識 100")
    #expect(assembler.assembledSentence.values == ["差異", "是"])
    let manual = try typeWordSplitSample(extraData: "cha1-yi4-shi4 差異式 100")
    try manual.dropKey(direction: .rear)
    try manual.overrideCandidate(
      .init(keyArray: ["cha1", "yi4"], value: "差異"), at: 1, isExplicitlyOverridden: true
    )
    try manual.insertKey("shi4")
    #expect(manual.assembledSentence.values == ["差異", "是"])
    #expect(manual.assembledSentence.first?.isExplicit == true)
    try manual.assignNodes(updateExisting: true)
    #expect(manual.assembledSentence.values == ["差異", "是"])
    #expect(manual.assembledSentence.first?.isExplicit == true)
    let updated = TestLM(rawData: "cha1 差 -1\nyi4 意 -1\nshi4 是 -1\ncha1-yi4 差意 -1")
    manual.gramQuerier = { updated.queryGrams($0) }
    try manual.assignNodes(updateExisting: true)
    #expect(manual.assembledSentence.values == ["差意", "是"])
    #expect(manual.assembledSentence.allSatisfy { !$0.isExplicit })
  }

  @Test("[Homa] Exact matches bypass scoring but partial readings still compete")
  func matchAllReadings() throws {
    let assembler = Homa.Assembler { keys in
      if keys.count == 1 {
        return [.init(keyArray: [keys[0].first], current: "字", probability: -1)]
      }
      return [.init(keyArray: ["ㄔㄚ", "ㄧˋ"], current: "差異", probability: -12)]
    }
    assembler.revisableKeyCount = 6
    try assembler.insertKey("ㄔ")
    try assembler.insertKey("ㄧˋ")
    #expect(assembler.assembledSentence.values == ["字", "字"])
    assembler.clear()
    try assembler.insertKey("ㄔㄚ")
    try assembler.insertKey(["ㄧ", "ㄧˋ"])
    #expect(assembler.assembledSentence.values == ["差異"])
    #expect(assembler.actualKeys == ["ㄔㄚ", "ㄧˋ"])
  }

  @Test("[Homa] Exact matches respect forced single-character choices")
  func forcedSingle() throws {
    let lm = TestLM(rawData: "shi4 是 -1\nshi4 世 -3\nde5 的 -1\nshi4-de5 是的 -1")
    let assembler = Homa.Assembler(gramQuerier: { lm.queryGrams($0) })
    assembler.revisableKeyCount = 6
    try assembler.insertKey("shi4")
    try assembler.overrideCandidate(.init(keyArray: ["shi4"], value: "世"), at: 0, type: .withSpecified)
    try assembler.insertKey("de5")
    #expect(assembler.assembledSentence.values == ["世", "的"])
    #expect(assembler.assembledSentence.allSatisfy { !$0.isExplicit })
  }

  @Test("[Homa] Equally long overlapping words compare usage before lexical frequency")
  func selectionBreaksTies() throws {
    func makeSentence(count: Int, includeTriple: Bool) throws -> [String] {
      let assembler = Homa.Assembler { keys in
        let readings = keys.map(\.first)
        if readings.count == 1 {
          return [.init(keyArray: readings, current: "字", probability: -1)]
        }
        if readings == ["a", "b", "c"], includeTriple {
          return [.init(keyArray: readings, current: "甲乙丙", probability: -3)]
        }
        if readings == ["a", "b"] {
          return [.init(keyArray: readings, current: "甲乙", probability: -4, lexicalCount: 20)]
        }
        if readings == ["b", "c"] {
          return [.init(
            keyArray: readings, current: "乙丙", probability: -1.99,
            selection: .init(count: count, segmentScore: -2), lexicalCount: 1
          )]
        }
        return []
      }
      assembler.revisableKeyCount = 6
      try assembler.insertKeys(["a", "b", "c", "d"].map { Homa.PossibleKey.singleKey($0) })
      return assembler.assembledSentence.values
    }
    #expect(try makeSentence(count: 0, includeTriple: false) == ["甲乙", "字", "字"])
    #expect(try makeSentence(count: 3, includeTriple: false) == ["字", "乙丙", "字"])
    // 三碼元的主分為 9，雙碼元為 4，次數只在主分相同時比較。
    #expect(try makeSentence(count: 99, includeTriple: true) == ["甲乙丙", "字"])
  }

  @Test("[Homa] An edit before a fixed word can extend it but cannot change its characters")
  func independentBoundaryAfterInsertion() throws {
    let lm = TestLM(rawData: """
    a 甲 -1
    b 乙 -1
    c 丙 -1
    d 丁 -1
    a-b 甲板 -1
    b-c 乙丙 -10
    a-b-c 甲異病 -1
    d-b-c 丁異病 -1
    d-b-c 丁乙丙 -12
    """)
    let assembler = Homa.Assembler(gramQuerier: { lm.queryGrams($0) })
    assembler.revisableKeyCount = 6
    try assembler.insertKeys([.singleKey("b"), .singleKey("c")])
    assembler.cursor = 0
    try assembler.insertKey("a")
    #expect(assembler.assembledSentence.values == ["甲", "乙丙"])
    let gap = try #require(assembler.automaticRange(at: 0))
    #expect(gap == 0 ..< 1)
    #expect(assembler.automaticRange(at: 1) == nil)
    #expect(throws: Homa.Exception.self) {
      try assembler.overrideCandidateLiteral("甲板", at: 0, maximumLocation: gap.upperBound)
    }
    #expect(assembler.assembledSentence.values == ["甲", "乙丙"])
    try assembler.dropKey(direction: .rear)
    assembler.cursor = 0
    try assembler.insertKey("d")
    #expect(assembler.assembledSentence.values == ["丁乙丙"])
  }

  @Test("[Homa] An exact interval bypasses even a higher scoring split")
  func shortcutBeforeScoring() throws {
    let assembler = Homa.Assembler { keys in
      let readings = keys.map(\.first)
      if readings == ["x"] { return [.init(keyArray: readings, current: "前", probability: -1)] }
      if readings == ["y"] { return [.init(keyArray: readings, current: "後", probability: -1)] }
      if readings.count == 1 {
        return [.init(keyArray: readings, current: "很長的字", probability: -1)]
      }
      guard readings == ["a", "b"] else { return [] }
      return [.init(keyArray: readings, current: "原詞", probability: -12)]
    }
    assembler.revisableKeyCount = 6
    try assembler.insertKeys([.singleKey("a"), .singleKey("b")])
    #expect(assembler.assembledSentence.values == ["原詞"])
    assembler.clear()
    try assembler.insertKeys(["x", "a", "b", "y"].map { .singleKey($0) })
    #expect(assembler.assembledSentence.values == ["前", "原詞", "後"])
  }

  @Test("[Homa] A completion cannot displace an exact match for the active readings")
  func exactMatchAfterCompletion() throws {
    let assembler = Homa.Assembler { keys in
      if keys.count == 1 {
        return [.init(keyArray: [keys[0].first], current: "字", probability: -1)]
      }
      return [
        .init(keyArray: ["ㄔㄚ", "ㄧㄣ"], current: "插音", probability: -1),
        .init(keyArray: ["ㄔㄚ", "ㄧ"], current: "差一", probability: -12),
      ]
    }
    assembler.revisableKeyCount = 6
    try assembler.insertKeys([.singleKey("ㄔㄚ"), .singleKey("ㄧ")])
    #expect(assembler.assembledSentence.values == ["差一"])
    #expect(assembler.segments[0][2]?.currentGram?.current == "差一")
    #expect(assembler.segments[0][2]?.isOverridden == false)
  }

  @Test("[Homa] A failed batch keeps the previous composition and a long batch covers every key")
  func insertBatchTransaction() throws {
    let assembler = makeAssembler()
    try assembler.insertKeys([.singleKey("ji4"), .singleKey("gong1")])
    #expect(throws: Homa.Exception.self) {
      try assembler.insertKeys([.singleKey("zuo4"), .singleKey("invalid")])
    }
    #expect(assembler.assembledSentence.values == ["技工"])
    #expect(assembler.length == 2)
    #expect(assembler.cursor == 2)
    let batch = Array(repeating: "ren2", count: assembler.maxSegLength * 3)
    try assembler.insertKeys(batch.map { .singleKey($0) })
    #expect(assembler.actualKeys == ["ji4", "gong1"] + batch)
  }

  @Test("[Homa] Unrestricted assemblers keep the plain scoring")
  func unrestrictedAssemblerSplitsByScore() throws {
    let assembler = try typeWordSplitSample(revisableKeyCount: nil)
    #expect(assembler.assembledSentence.values == ["差", "意識"])
  }
}
