// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Homa
import Shared
import Testing
@testable import Typewriter

extension InputHandlerTests {
  @Test
  func testCandidateRankingByPrefixAtEitherCursor() throws {
    let handler = try #require(testHandler)
    handler.prefs.enforceETenDOSCandidateSequence = false
    handler.prefs.fetchSuggestionsFromPerceptionOverrideModel = false
    let readings = ["ㄌㄧㄢˊ", "ㄌㄨㄛˋ"]
    let original = ["連絡", "連洛", "聯洛", "聯絡"]
    // 前面先放一個讀音數和字數不同的節點，驗證比對起點採用文字座標。
    let entries = [
      ["abc"]: ["ABC"], [readings[0]]: ["連", "聯"], [readings[1]]: ["洛", "絡"], readings: original,
    ]
    handler.assembler = .init(gramQuerier: { keys in
      let keyArray = keys.map(\.first)
      return (entries[keyArray] ?? []).enumerated().map { index, value in
        Homa.Gram(keyArray: keyArray, current: value, probability: -5 - Double(index))
      }
    })
    let assembler = handler.assembler
    for key in ["abc"] + readings { try assembler.insertKey(key) }
    try assembler.overrideCandidate(
      .init(keyArray: readings, value: "聯絡"), at: 1, type: .withSpecified, isExplicitlyOverridden: true
    )
    let before = assembler.assembledSentence
    #expect(before.map(\.value) == ["ABC", "聯絡"])
    for rear in [false, true] {
      handler.prefs.useRearCursorMode = rear
      assembler.cursor = rear ? 1 : 3
      let fixed = handler.generateArrayOfCandidates(fixOrder: true).map(\.value)
      #expect(Array(fixed.prefix(4)) == original)
      let ranked = handler.generateArrayOfCandidates(fixOrder: false).map(\.value)
      #expect(Array(ranked.prefix(5)) == ["聯絡", "聯洛", "連絡", "連洛", rear ? "聯" : "絡"])
      #expect(assembler.assembledSentence == before)
      #expect(assembler.cursor == (rear ? 1 : 3))
    }
  }

  @Test
  func testCandidateRankingUsesUTF16OnlyForPhoneticInput() throws {
    let handler = try #require(testHandler)
    handler.prefs.enforceETenDOSCandidateSequence = false
    handler.prefs.fetchSuggestionsFromPerceptionOverrideModel = false
    handler.assembler = .init(gramQuerier: { keys in
      let keyArray = keys.map(\.first)
      return [
        Homa.Gram(keyArray: keyArray, current: "一", probability: -1),
        Homa.Gram(keyArray: keyArray, current: "𠀀", probability: -2),
      ]
    })
    for key in ["ㄧ", "_punctuation_test", "abc", "ˇ"] {
      handler.assembler.clear()
      try handler.assembler.insertKey(key)
      let ranked = handler.generateArrayOfCandidates(fixOrder: false).map(\.value)
      #expect(Array(ranked.prefix(2)) == (key == "ㄧ" ? ["𠀀", "一"] : ["一", "𠀀"]))
    }
  }
}
