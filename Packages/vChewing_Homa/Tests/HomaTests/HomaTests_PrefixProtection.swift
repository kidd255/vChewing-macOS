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

  @Test("[Homa] A formed word still yields to a clearly better path")
  func splitFormedWordOnClearWin() throws {
    // 「議事」領先超過門檻，仍應自動修正。
    let assembler = try typeWordSplitSample(extraData: "yi4-shi4 議事 -2.5")
    #expect(assembler.assembledSentence.values == ["差", "議事"])
  }

  @Test("[Homa] A formed word can still grow into a longer word")
  func growFormedWord() throws {
    // 長詞只比「差異＋是」高一點點，但沒有拆開「差異」，故不設門檻。
    let assembler = try typeWordSplitSample(extraData: "cha1-yi4-shi4 差異式 -9.0")
    #expect(assembler.assembledSentence.values == ["差異式"])
  }

  @Test("[Homa] Unrestricted assemblers keep the plain scoring")
  func unrestrictedAssemblerSplitsByScore() throws {
    let assembler = try typeWordSplitSample(revisableKeyCount: nil)
    #expect(assembler.assembledSentence.values == ["差", "意識"])
  }
}
