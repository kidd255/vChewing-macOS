// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Homa
import LearningDBKit
import Shared
import Tekkon
import Testing

@testable import LangModelAssembly
@testable import Typewriter

// MARK: - NarrationTests

extension InputHandlerTests {
  // MARK: A) 防禦性注音轉換

  @Test
  func test_IH501_NarrationDefensivePinyinToBopomofo() throws {
    guard let testHandler else {
      Issue.record("Test handler or session is nil.")
      return
    }
    testHandler.composer.ensureParser(arrange: .ofHanyuPinyin)
    let narrator = MockSpeechNarrator()
    narrator.reset()
    testHandler.narrator = narrator

    let typewriter = BPMFFullMatchTypewriter(testHandler)
    // 直接傳入拼音，驗證被轉換為注音
    typewriter.narrateTheComposer(
      narrator: narrator,
      with: "nian2",
      when: true
    )
    #expect(narrator.lastNarratedText == "ㄋㄧㄢˊ")

    narrator.reset()
    // 傳入無調拼音，驗證被轉換為注音且補上陰平記號
    typewriter.narrateTheComposer(
      narrator: narrator,
      with: "ni",
      when: true
    )
    #expect(narrator.lastNarratedText == "ㄋㄧˉ")

    narrator.reset()
    // 傳入注音，驗證不變
    typewriter.narrateTheComposer(
      narrator: narrator,
      with: "ㄋㄧㄢˊ",
      when: true
    )
    #expect(narrator.lastNarratedText == "ㄋㄧㄢˊ")
  }

  // MARK: B) 正常組字路徑改以 actualKeys

  @Test
  func test_IH502_NarrationUsesActualKeysOnComposition() throws {
    guard let testHandler else {
      Issue.record("Test handler or session is nil.")
      return
    }
    testHandler.clear()
    testHandler.composer.ensureParser(arrange: .ofHanyuPinyin)
    let narrator = MockSpeechNarrator()
    narrator.reset()
    testHandler.narrator = narrator
    testHandler.prefs.readingNarrationCoverage = 1

    // 插入臨時語料，使「ni3」能成功組字
    testHandler.currentLM.insertTemporaryData(
      unigram: Homa.Gram(keyArray: ["ㄋㄧˇ"], value: "你測", score: -1.0),
      isFiltering: false
    )
    defer {
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
    }

    // 輸入 "ni3"（ㄋㄧˇ）
    typeSentence("ni3")

    // 驗證組字器有內容
    #expect(!testHandler.assembler.isEmpty)
    // 驗證朗讀被觸發且內容為注音（與 cursor 身前一筆的 actualKeys 一致）
    #expect(narrator.narrateCallCount == 1)
    let targetIndex = testHandler.assembler.cursor - 1
    let expectedKey = testHandler.assembler.actualKeys.indices.contains(targetIndex)
      ? testHandler.assembler.actualKeys[targetIndex] : nil
    #expect(narrator.lastNarratedText == expectedKey)
    #expect(narrator.lastNarratedText?.contains("ㄋㄧ") == true)
  }

  // MARK: C) 後置聲調覆寫補朗讀

  @Test
  func test_IH503_RearIntonationOverrideTriggersNarration() throws {
    guard let testHandler else {
      Issue.record("Test handler or session is nil.")
      return
    }
    testHandler.clear()
    testHandler.composer.ensureParser(arrange: .ofHanyuPinyin)
    let narrator = MockSpeechNarrator()
    narrator.reset()
    testHandler.narrator = narrator
    testHandler.prefs.readingNarrationCoverage = 1

    // 插入臨時語料：原始讀音與覆寫目標讀音皆需存在
    testHandler.currentLM.insertTemporaryData(
      unigram: Homa.Gram(keyArray: ["ㄋㄧˇ"], value: "你測", score: -1.0),
      isFiltering: false
    )
    testHandler.currentLM.insertTemporaryData(
      unigram: Homa.Gram(keyArray: ["ㄋㄧˋ"], value: "逆測", score: -1.0),
      isFiltering: false
    )
    defer {
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
    }

    // 先輸入 "ni3"（ㄋㄧˇ -> 你測）
    typeSentence("ni3")
    #expect(!testHandler.assembler.isEmpty)
    let originalReading = testHandler.assembler.actualKeys.last
    #expect(originalReading?.contains("ㄋㄧ") == true)

    // 重置朗讀記錄
    narrator.reset()

    // 輸入聲調鍵 "4"（ˋ）觸發後置聲調覆寫
    // 此時 composer 已清空，輸入聲調鍵會嘗試覆寫游標身後的讀音
    typeSentence("4")

    // 驗證覆寫後有觸發朗讀
    #expect(narrator.narrateCallCount >= 1)
    // 驗證朗讀內容為注音（實際覆寫後的讀音）
    #expect(narrator.lastNarratedText?.contains("ㄋㄧ") == true)
  }
}

// MARK: - 測試案例 Vol 5 續篇 (User Learning Database: IH504+)
//
// 註：IH501～IH503 已由 NarrationTests 佔用，故本組（Task 7 新增）自 IH504 起編號，
// 避免與既有測試 ID 衝突。

extension InputHandlerTests {
  // MARK: - Group K — Interpretation Preference with Context and App Scope (IH504+)

  /// 嚴格上下文：在「我」之後把 ai 換成英文，只有同樣接在「我」之後時才套用；
  /// 接在「你」之後仍走預設注音解讀。
  @Test
  func test_IH504_LearningDB_InterpretationPreferenceIsContextStrict() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄨㄛˇ 我 -1\nㄋㄧˇ 你 -1\nㄇㄛ 摸 -1")
    defer {
      cleanup()
      LMAssembly.LMInstantiator.clearLearningData()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("ji3ai ")
    #expect(testHandler.assembler.actualKeys == ["ㄨㄛˇ", "ㄇㄛ"])
    // 游標在句尾（摸 之後）；互換為英文原文，上下文為「我」。
    testHandler.consolidateNode(
      candidate: (keyArray: ["ai"], value: "ai"),
      respectCursorPushing: false,
      explicitlyChosen: true
    )
    #expect(testHandler.assembler.actualKeys == ["ㄨㄛˇ", "ai"])

    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    typeSentence("ji3ai ")
    #expect(testHandler.assembler.actualKeys == ["ㄨㄛˇ", "ai", " "])

    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    typeSentence("su3ai ")
    #expect(testHandler.assembler.actualKeys == ["ㄋㄧˇ", "ㄇㄛ"])
  }

  /// `clientBundleIdentifier` 於每次事件分診時同步到 `currentLM.config.currentAppScope`。
  @Test
  func test_IH505_LearningDB_ClientBundleIdentifierSyncsAppScope() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    defer {
      testSession.clientBundleIdentifier = ""
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    testSession.clientBundleIdentifier = "com.example.app"
    typeSentence("a")
    #expect(testHandler.currentLM.config.currentAppScope == "com.example.app")
    testSession.clientBundleIdentifier = ""
    typeSentence("b")
    #expect(testHandler.currentLM.config.currentAppScope == "")
  }

  /// `precedingContextText`：取目標節點之前最近一個非純空白節點的顯示文字。
  @Test
  func test_IH506_LearningDB_PrecedingContextSkipsSpaceNodes() throws {
    let (testHandler, _) = try prepareEnglishLexiconMixedHandler()
    defer {
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("This This ")
    #expect(testHandler.assembler.actualKeys == ["this", " ", "this", " "])
    #expect(testHandler.precedingContextText(beforeKeyOffset: 0) == "")
    #expect(testHandler.precedingContextText(beforeKeyOffset: 1) == "This")
    #expect(testHandler.precedingContextText(beforeKeyOffset: 2) == "This") // 空白節點被略過。
    #expect(testHandler.precedingContextText(beforeKeyOffset: 4) == "This")
  }

  // MARK: - Group L — Commit-Time Learning (IH510+)

  /// 組字格內的英文節點在 Enter 遞交時記入計數；清掉執行期暫存後仍「在庫」（來自學習快取），
  /// 且候選首位為遞交時的大小寫原形。
  @Test
  func test_IH510_LearningDB_CommittedEnglishNodeIsLearned() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    defer {
      LMAssembly.LMInstantiator.clearLearningData()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("Zzqa ")
    #expect(testHandler.assembler.actualKeys == ["zzqa", " "])
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == "Zzqa ")

    let usage = LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "zzqa", scope: "")
    #expect(usage?.userCount == 1)
    #expect(usage?.typedForm == "Zzqa")

    // 模擬重啟：清掉執行期暫存與詞頻資料後重載，學習快取仍供給。
    LMAssembly.LMInstantiator.disconnectEnglishWordsData()
    loadEnglishWordsDataSynchronously()
    #expect(testHandler.currentLM.hasUnigramsForFast(keyArray: ["zzqa"]))
    #expect(testHandler.currentLM.unigramsFor(keyArray: ["zzqa"]).first?.current == "Zzqa")
  }

  /// Enter 直接送出的原始字母緩衝：整段為 2 個以上字母者記入計數；含數字者不記。
  @Test
  func test_IH511_LearningDB_RawLetterBufferOnEnterIsLearnedWhenWordLike() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    defer {
      LMAssembly.LMInstantiator.clearLearningData()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("rup")
    #expect(testHandler.mixedAlphanumericalBuffer == "rup")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == "rup")
    let usage = LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "rup", scope: "")
    #expect(usage?.userCount == 1)
    #expect(usage?.typedForm == "rup")

    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testSession.recentCommissions.removeAll()
    typeSentence("ab1")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == "ab1")
    #expect(LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "ab1", scope: "") == nil)
    #expect(LMAssembly.LMInstantiator.learningDB?.allEnglishWordUsage(scope: "").count == 1)
  }

  /// Esc 放棄（`escToCleanInputBuffer` 開啟）不得學習。
  @Test
  func test_IH512_LearningDB_AbortionDoesNotLearn() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄋㄧˇ 你 -1")
    let originalEscPref = testHandler.prefs.escToCleanInputBuffer
    testHandler.prefs.escToCleanInputBuffer = true
    defer {
      testHandler.prefs.escToCleanInputBuffer = originalEscPref
      cleanup()
      LMAssembly.LMInstantiator.clearLearningData()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("callsu3")
    #expect(testHandler.assembler.actualKeys == ["call", "ㄋㄧˇ"])
    let escEvent = KBEvent.KeyEventData(chars: "", keyCode: KeyCode.kEscape.rawValue).asEvent
    #expect(testHandler.triageInput(event: escEvent))
    #expect(testSession.state.type == .ofEmpty)
    #expect(testSession.recentCommissions.joined().isEmpty)
    #expect(LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "call", scope: "") == nil)
  }

  /// 逐程式範圍：遞交時同時寫入全域與前景程式兩個 scope。
  @Test
  func test_IH513_LearningDB_CommitWritesGlobalAndAppScopes() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    testSession.clientBundleIdentifier = "com.example.app"
    defer {
      testSession.clientBundleIdentifier = ""
      LMAssembly.LMInstantiator.clearLearningData()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("Zzqb ")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    #expect(db.englishWordUsage(word: "zzqb", scope: "")?.userCount == 1)
    #expect(db.englishWordUsage(word: "zzqb", scope: "com.example.app")?.userCount == 1)
    #expect(db.englishWordUsage(word: "zzqb", scope: "com.example.other") == nil)
  }

  /// 學過的整詞在模擬重啟（清掉執行期暫存）後仍在庫：Space 確認整詞入格、
  /// 顯示以本次的大小寫原形為準、候選窗可見學習到的原形。
  @Test
  func test_IH514_LearningDB_LearnedWholeWordSurvivesRuntimeReset() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    // 原廠注音文的單符詞條（ㄍ→ㄍ）是讓 iphone 被撕成 iphon＋ㄍ 的元凶。
    let cleanup = injectTemporaryGrams(testHandler, "ㄍ ㄍ -1")
    defer {
      cleanup()
      LMAssembly.LMInstantiator.clearLearningData()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    // 第一輪：以大寫開頭確保整詞入格，Enter 學習。
    typeSentence("Iphone ")
    #expect(testHandler.assembler.actualKeys == ["iphone", " "])
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))

    // 模擬重啟：清掉執行期暫存。
    LMAssembly.LMInstantiator.disconnectEnglishWordsData()
    loadEnglishWordsDataSynchronously()
    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)

    // 第二輪：全小寫也不被撕裂；顯示為本次原形。
    typeSentence("iphone ")
    #expect(testHandler.assembler.actualKeys == ["iphone", " "])
    #expect(testHandler.generateStateOfInputting().displayedText == "iphone ")
    testHandler.assembler.cursor = 1
    let candidates = testHandler.generateArrayOfCandidates()
    #expect(candidates.contains { $0.value == "Iphone" })
  }

  /// 溢出遞交（組字區超過寬度上限）也會學習被推出去的英文節點。
  @Test
  func test_IH515_LearningDB_OverflowCommitLearnsDroppedEnglishNode() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄋㄧˇ 你 -1")
    let originalMitigation = testSession.clientMitigationLevel
    testSession.clientMitigationLevel = 2 // 啟用組字區寬度限制。
    defer {
      testSession.clientMitigationLevel = originalMitigation
      cleanup()
      LMAssembly.LMInstantiator.clearLearningData()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    // 以英文節點開頭，之後塞滿中文直到溢出。
    typeSentence("Zzqc ")
    #expect(testHandler.assembler.actualKeys.first == "zzqc")
    let limit = compositorWidthLimit // Typewriter 模組的檔案層級常數（20），本 Task 改為 internal。
    (0 ... limit).forEach { _ in typeSentence("su3") }
    #expect(testHandler.assembler.actualKeys.first != "zzqc") // 已被推出去。
    #expect(testSession.recentCommissions.joined().hasPrefix("Zzqc"))
    #expect(LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "zzqc", scope: "")?.userCount == 1)
  }

  /// `resetInputHandler` 遞交原始字母緩衝（ASCII 原文）時亦須學習，
  /// 涵蓋失焦、切換模式、選單動作等不經由 Enter 鍵的遞交路徑。
  @Test
  func test_IH516_LearningDB_ResetInputHandlerLearnsRawBuffer() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    defer {
      LMAssembly.LMInstantiator.clearLearningData()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("Zzqd")
    #expect(testHandler.mixedAlphanumericalBuffer == "Zzqd")
    testSession.resetInputHandler(forceComposerCleanup: true)
    #expect(testSession.recentCommissions.joined() == "Zzqd")

    let usage = LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "zzqd", scope: "")
    #expect(usage?.userCount == 1)
    #expect(usage?.typedForm == "Zzqd")
  }

  /// macOS 系統驗證對話框（`com.apple.SecurityAgent`）內輸入的內容不記入學習資料庫。
  @Test
  func test_IH517_LearningDB_SecurityAgentClientIsNotLearned() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    testSession.clientBundleIdentifier = "com.apple.SecurityAgent"
    defer {
      testSession.clientBundleIdentifier = ""
      LMAssembly.LMInstantiator.clearLearningData()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("Zzqe ")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == "Zzqe ")

    let db = LMAssembly.LMInstantiator.learningDB
    #expect(db?.englishWordUsage(word: "zzqe", scope: "") == nil)
    #expect(db?.englishWordUsage(word: "zzqe", scope: "com.apple.SecurityAgent") == nil)
  }
}
