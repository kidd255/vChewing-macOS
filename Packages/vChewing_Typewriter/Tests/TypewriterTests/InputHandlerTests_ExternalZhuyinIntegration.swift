// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Homa
import Shared
import Testing

@testable import LangModelAssembly
@testable import Typewriter

private let bundledZhuyinLexicon = LMAssembly.LMInstantiator.externalLexiconBundledURL(
  fileName: "vChewing_external-lexicon-cht.sqlite"
)

extension InputHandlerTests {
  /// 重播大千鍵盤按鍵，涵蓋短句與超過六音節的長句。外接詞庫唯讀，學習限於記憶體。
  @Test(.enabled("未隨附 vChewing_external-lexicon-cht.sqlite") {
    await MainActor.run { bundledZhuyinLexicon != nil }
  })
  func testExternalZhuyinKeepsChayiShiAfterBackspace() throws {
    typealias LM = LMAssembly.LMInstantiator
    let url = try #require(bundledZhuyinLexicon)
    let handler = try #require(testHandler)
    let session = try #require(testSession)
    LM.useInMemoryLearningDatabase()
    defer {
      session.switchState(.ofAbortion())
      LM.unloadExternalLexicon()
      LM.closeLearningDatabase()
    }
    try #require(LM.isLearningDatabaseOpen)
    try #require(LM.loadExternalLexicon(path: url.path, expectedMode: LM.ExternalLexiconModeToken.cht))
    handler.prefs.externalLexiconEnabled = true
    handler.prefs.mixedAlphanumericalEnabled = false
    handler.prefs.useSCPCTypingMode = false
    handler.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
    handler.composer.ensureParser(arrange: .ofDachen)
    handler.currentLM.syncPrefs()
    for (reading, word) in [("ㄔㄚ-ㄧˋ", "差異"), ("ㄧˋ-ㄕˋ", "意識")] {
      let keys = reading.split(separator: "-").map(String.init)
      let entries = handler.currentLM.mainExternalUnigramsFor(keyChain: reading, keyArray: keys)
      try #require(entries.contains { $0.current == word })
    }

    for (keys, prefix) in [("", ""), ("ji3ap75 ru0 2k7", "我們之間的")] {
      session.resetInputHandler(forceComposerCleanup: true)
      typeSentence(keys + "t8 u4")
      try #require(session.state.displayedText == prefix + "差異")
      let before = handler.assembler.assembledSentence.values
      typeSentence("g4")
      #expect(session.state.displayedText == prefix + "差異是")
      #expect(handler.triageInput(event: KBEvent.KeyEventData.backspace.asEvent))
      #expect(session.state.displayedText == prefix + "差異")
      #expect(handler.assembler.assembledSentence.values == before)
      typeSentence("g4")
      #expect(session.state.displayedText == prefix + "差異是")
      #expect(handler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
      #expect(session.recentCommissions.last == prefix + "差異是")
    }
  }
}
