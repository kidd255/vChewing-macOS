// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Homa
import LMAssemblyMaterials4Tests
import Testing

@testable import LangModelAssembly

// MARK: - 自動完成查詢

@Suite(.serialized, .exclusiveLMGlobalState)
struct LMAutoCompletionTests {
  init() {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(textMapData: LMATestsData.textMapTestCoreLMData)
    LMAssembly.LMInstantiator.loadEnglishWordsData()
  }

  private func makeInstance() -> LMAssembly.LMInstantiator {
    LMAssembly.LMInstantiator(isCHS: false).setOptions {
      $0.isEnglishWordsEnabled = true
      $0.currentAppScope = "com.example.app"
    }
  }

  @Test
  func testEnglishCompletions_OrderingDedupAndExclusion() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance()
    // 詞頻表：cal 開頭的詞很多，且不含前綴本身。
    let lexiconOnly = instance.englishCompletions(prefix: "cal", limit: 30)
    #expect(!lexiconOnly.isEmpty)
    #expect(lexiconOnly.allSatisfy { $0.word.hasPrefix("cal") && $0.word != "cal" })
    #expect(lexiconOnly.allSatisfy { $0.source == .lexicon && $0.learnedCount == 0 })
    // 詞頻表內部依分數降冪。
    let scores = lexiconOnly.map(\.score)
    #expect(scores == scores.sorted(by: >))
    #expect(Set(lexiconOnly.map(\.word)).count == lexiconOnly.count)
    #expect(instance.englishCompletions(prefix: "cal", limit: 3).count == 3)
    // 學習過的詞優先於一切，且保留原形；同 word 只出現一次。
    instance.memorizeEnglishWordUsage(key: "calzone", typedForm: "Calzone")
    instance.memorizeEnglishWordUsage(key: "calzone", typedForm: "Calzone")
    instance.memorizeEnglishWordUsage(key: "calm", typedForm: "calm")
    let learned = instance.englishCompletions(prefix: "cal", limit: 30)
    #expect(learned.first?.word == "calzone")
    #expect(learned.first?.typedForm == "Calzone")
    #expect(learned.first?.learnedCount == 2)
    #expect(learned.first?.source == .learned)
    #expect(learned[1].word == "calm")
    #expect(learned.filter { $0.word == "calm" }.count == 1)
    // 使用者片語的英文 key 在詞頻表之前、學習詞之後。
    instance.insertTemporaryData(
      unigram: Homa.Gram(keyArray: ["calx"], value: "CalX", score: -3.0), isFiltering: false
    )
    let withUserPhrase = instance.englishCompletions(prefix: "cal", limit: 30)
    let calxIndex = try #require(withUserPhrase.firstIndex { $0.word == "calx" })
    #expect(withUserPhrase[calxIndex].source == .userPhrase)
    #expect(withUserPhrase[calxIndex].typedForm == "CalX")
    #expect(calxIndex == 2) // 兩個學習詞之後、詞頻表之前。
    // 大寫前綴等同小寫；非字母前綴、空前綴、limit 0 → 空。
    #expect(instance.englishCompletions(prefix: "CAL", limit: 5).map(\.word)
      == instance.englishCompletions(prefix: "cal", limit: 5).map(\.word))
    #expect(instance.englishCompletions(prefix: "cal3", limit: 5).isEmpty)
    #expect(instance.englishCompletions(prefix: "", limit: 5).isEmpty)
    #expect(instance.englishCompletions(prefix: "cal", limit: 0).isEmpty)
    // 前綴等於某個詞時，該詞不列（call 本身不在 call 的補全裡）。
    #expect(!instance.englishCompletions(prefix: "call", limit: 30).map(\.word).contains("call"))
    // 功能關閉 → 空。
    let disabled = LMAssembly.LMInstantiator(isCHS: false)
    #expect(disabled.englishCompletions(prefix: "cal", limit: 5).isEmpty)
  }

  @Test
  func testChineseCompletions_UserPhrasesFirstAndBoundary() throws {
    let instance = makeInstance()
    // 測試詞庫：ㄕㄨˋ-ㄒㄧㄣ 是 ㄕㄨˋ 的更長詞。
    let factory = instance.chineseCompletions(readings: ["ㄕㄨˋ"], limit: 10)
    #expect(!factory.isEmpty)
    #expect(factory.allSatisfy { $0.keyArray.count > 1 && $0.keyArray.first == "ㄕㄨˋ" })
    #expect(factory.contains { $0.keyArray == ["ㄕㄨˋ", "ㄒㄧㄣ"] })
    let factoryScores = factory.map(\.probability)
    #expect(factoryScores == factoryScores.sorted(by: >))
    // 使用者片語優先，且必須以「讀音鏈＋分隔符」開頭。
    instance.insertTemporaryData(
      unigram: Homa.Gram(keyArray: ["ㄕㄨˋ", "ㄍㄨㄛˇ"], value: "樹果", score: -9.0), isFiltering: false
    )
    let merged = instance.chineseCompletions(readings: ["ㄕㄨˋ"], limit: 10)
    #expect(merged.first?.current == "樹果")
    #expect(merged.first?.keyArray == ["ㄕㄨˋ", "ㄍㄨㄛˇ"])
    #expect(merged.count == factory.count + 1)
    // 完整讀音鏈本身不算更長詞；limit 生效；空讀音 → 空。
    #expect(!merged.contains { $0.keyArray == ["ㄕㄨˋ"] })
    #expect(instance.chineseCompletions(readings: ["ㄕㄨˋ"], limit: 1).count == 1)
    #expect(instance.chineseCompletions(readings: [], limit: 5).isEmpty)
    #expect(instance.chineseCompletions(readings: ["ㄕㄨˋ", "ㄒㄧㄣ"], limit: 5).isEmpty)
    // 磁帶模式 → 空。
    let cassette = LMAssembly.LMInstantiator(isCHS: false).setOptions { $0.isCassetteEnabled = true }
    #expect(cassette.chineseCompletions(readings: ["ㄕㄨˋ"], limit: 5).isEmpty)
  }
}
