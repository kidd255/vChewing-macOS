// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Homa
import LangModelAssembly
import Testing

@Suite(.serialized, .exclusiveLMGlobalState)
struct LMExternalCountTests {
  @Test
  func recoverFrequencyPerTier() throws {
    typealias Lexicon = LMAssembly.LMExternalLexicon
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("counts-\(UUID().uuidString).sqlite")
    defer { try? FileManager.default.removeItem(at: path) }
    try Lexicon.Writer.write(
      to: path.path, mode: "imeModeCHT", source: "test", converterVersion: "AsusBaseLexiconConverter/1",
      zhuyin: [
        ("a-b", "甲乙", log10(0.9), .main), ("c-d", "丙丁", log10(0.1), .main),
        ("a-b", "甲一", log10(0.75), .hidden), ("c-d", "丙一", log10(0.25), .hidden),
      ], english: []
    )
    let db = try #require(Lexicon(path: path.path, expectedMode: "imeModeCHT"))
    let primary = try #require(db.unigrams(keyChain: "a-b", keyArray: ["a", "b"], tier: .main).first)
    let hidden = try #require(db.unigrams(keyChain: "a-b", keyArray: ["a", "b"], tier: .hidden).first)
    #expect(primary.origin == .standard)
    #expect(primary.lexicalCount == 9)
    #expect(primary.probability == log10(0.9))
    #expect(hidden.origin == .hidden)
    #expect(hidden.lexicalCount == 3)
    #expect(db.longerEntries(readingPrefix: "a", limit: 1).first?.lexicalCount == 9)
  }
}
