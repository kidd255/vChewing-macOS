// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)

import Homa
import Testing

@testable import LangModelAssembly

/// 英文詞頻資料（隨套件內建資源）的載入與查詢測試。
/// 這是「注音／英文混合輸入」功能的語言模型基礎：
/// 英文節點以單一 key（小寫字母串）存於 Homa 組字區，
/// 由本模組提供 value 與詞頻權重。
@Suite(.serialized, .exclusiveLMGlobalState)
struct LMEnglishWordsTests {
  // MARK: Internal

  @Test
  func testEnglishWords_ResourceLoads() throws {
    try loadEnglishWordsDataSynchronously()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    #expect(LMAssembly.LMInstantiator.isEnglishWordsDataLoaded)
  }

  @Test
  func testEnglishWords_DisabledByDefault() throws {
    try loadEnglishWordsDataSynchronously()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    let instance = LMAssembly.LMInstantiator()
    // 未啟用 config.isEnglishWordsEnabled 時，英文 key 不得回傳任何結果。
    #expect(!instance.hasUnigramsForFast(keyArray: ["call"]))
    #expect(!instance.unigramsFor(keyArray: ["call"]).map(\.current).contains("call"))
  }

  @Test
  func testEnglishWords_QueryWhenEnabled() throws {
    try loadEnglishWordsDataSynchronously()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
    }
    #expect(instance.hasUnigramsForFast(keyArray: ["call"]))
    let grams = instance.unigramsFor(keyArray: ["call"])
    let matched = grams.first { $0.current == "call" }
    let matchedGram = try #require(matched, "查詢 call 應回傳英文單元圖。")
    // 權重必須落在原廠辭典的 (-10, 0) 區間內，方可與中文 unigram 相互比較。
    #expect(matchedGram.probability > -10.0)
    #expect(matchedGram.probability < 0.0)
    #expect(matchedGram.keyArray == ["call"])
  }

  @Test
  func testEnglishWords_WordhoodAPI() throws {
    try loadEnglishWordsDataSynchronously()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
    }
    #expect(instance.isKnownEnglishWord("call"))
    #expect(instance.isKnownEnglishWord("Call")) // 大小寫不敏感。
    #expect(!instance.isKnownEnglishWord("zzqkv"))
    #expect(!instance.isKnownEnglishWord(""))
    // 詞頻排序合理性：高頻詞的分數應高於低頻詞。
    let scoreThe = try #require(instance.scoreOfEnglishWord("the"))
    let scoreHello = try #require(instance.scoreOfEnglishWord("hello"))
    #expect(scoreThe > scoreHello)
    #expect(instance.scoreOfEnglishWord("zzqkv") == nil)
  }

  @Test
  func testEnglishWords_WordhoodAPIRespectsConfigFlag() throws {
    try loadEnglishWordsDataSynchronously()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    let instance = LMAssembly.LMInstantiator()
    // 旗標關閉時，wordhood API 一律回報「不是英文詞」。
    #expect(!instance.isKnownEnglishWord("call"))
    #expect(instance.scoreOfEnglishWord("call") == nil)
  }

  @Test
  func testEnglishWords_CassetteModeGatesLookup() throws {
    try loadEnglishWordsDataSynchronously()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
      config.isCassetteEnabled = true
    }
    // 磁帶模式下，字母 key 屬於磁帶輸入方案（CIN），英文詞頻查詢必須讓位。
    #expect(!instance.hasUnigramsForFast(keyArray: ["call"]))
    #expect(!instance.unigramsFor(keyArray: ["call"]).map(\.current).contains("call"))
  }

  @Test
  func testEnglishWords_NonLowercaseKeysDoNotMatch() throws {
    try loadEnglishWordsDataSynchronously()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
    }
    // 英文 key 的正規形式為全小寫；混合大小寫由 Typewriter 層先行正規化。
    #expect(!instance.hasUnigramsForFast(keyArray: ["Call"]))
    // 多 key 組合（模擬與注音讀音互混的跨界查詢）不得誤中英文資料。
    #expect(!instance.hasUnigramsForFast(keyArray: ["call", "ㄋㄧˇ"]))
  }

  @Test
  func testEnglishWords_RuntimeGramRegistration() throws {
    try loadEnglishWordsDataSynchronously()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
    }
    // 大小寫如實的原文必須權重領先、且詞頻表外的字串也可註冊。
    #expect(instance.registerRuntimeEnglishWordGrams(for: "Claude"))
    let grams = instance.unigramsFor(keyArray: ["claude"])
    #expect(grams.first?.current == "Claude")
    #expect(grams.map(\.current).contains("CLAUDE"))
    #expect(instance.hasUnigramsForFast(keyArray: ["claude"]))
    // 不符合英文 key 正規形式者必須拒絕。
    #expect(!instance.registerRuntimeEnglishWordGrams(for: "abc123"))
    #expect(!instance.registerRuntimeEnglishWordGrams(for: ""))
    // 旗標關閉時必須拒絕。
    let disabledInstance = LMAssembly.LMInstantiator()
    #expect(!disabledInstance.registerRuntimeEnglishWordGrams(for: "hello"))
  }

  @Test
  func testEnglishWords_RuntimeGramRegistryEviction() throws {
    try loadEnglishWordsDataSynchronously()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
    }
    // 超出登記簿上限（64）時，最舊的執行期 gram 必須被修剪。
    (0 ..< 70).forEach { theIndex in
      let word = "zz" + String(repeating: "q", count: theIndex + 1)
      #expect(instance.registerRuntimeEnglishWordGrams(for: word))
    }
    #expect(LMAssembly.LMInstantiator.runtimeEnglishWordKeyRegistry.count == 64)
    #expect(!instance.hasUnigramsForFast(keyArray: ["zzq"])) // 已被修剪。
    let newestWord = "zz" + String(repeating: "q", count: 70)
    #expect(instance.hasUnigramsForFast(keyArray: [newestWord]))
  }

  @Test
  func testEnglishWords_LoadIsSafeUnderAsyncUserDataFlag() throws {
    // 生產環境 asyncLoadingUserData == true。載入流程不得將 MainActor
    // 隔離的解析工作丟到背景佇列（Swift 隔離斷言會直接終止輸入法程序）。
    let originalAsyncLoading = LMAssembly.LMInstantiator.asyncLoadingUserData
    LMAssembly.LMInstantiator.asyncLoadingUserData = true
    defer {
      LMAssembly.LMInstantiator.asyncLoadingUserData = originalAsyncLoading
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
    }
    LMAssembly.LMInstantiator.loadEnglishWordsData()
    #expect(LMAssembly.LMInstantiator.isEnglishWordsDataLoaded)
  }

  @Test
  func testEnglishWords_UserPhrasesWithEnglishKeysMergeIntoCandidates() throws {
    try loadEnglishWordsDataSynchronously()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
    }
    // 使用者片語（值 讀音 權重）：英文 key 必須原樣存活並參與查詢。
    instance.lmUserPhrases.replaceData(textData: "iPhone iphone -3.0\n")
    let values = instance.unigramsFor(keyArray: ["iphone"]).map(\.current)
    #expect(values.contains("iPhone"), "查得：\(values)")
    #expect(instance.hasUnigramsForFast(keyArray: ["iphone"]))
  }

  // MARK: Private

  /// 同步載入英文詞頻資料，供測試使用。
  private func loadEnglishWordsDataSynchronously() throws {
    let originalAsyncLoading = LMAssembly.LMInstantiator.asyncLoadingUserData
    LMAssembly.LMInstantiator.asyncLoadingUserData = false
    defer { LMAssembly.LMInstantiator.asyncLoadingUserData = originalAsyncLoading }
    LMAssembly.LMInstantiator.loadEnglishWordsData()
    guard LMAssembly.LMInstantiator.isEnglishWordsDataLoaded else {
      Issue.record("英文詞頻資料載入失敗。")
      return
    }
  }
}
