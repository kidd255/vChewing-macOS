// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)

import Homa
import Testing

@testable import LangModelAssembly

/// 外部辭典（隨套件內建的唯讀 SQLite 補充詞庫）的載入與查詢測試。
///
/// 外部辭典資料庫屬於其原始供應商、未簽入版控，因此在查無資料庫時
/// 全部測試均以 skip 處理，而非失敗：這是 CI 環境的常態。
@Suite(.serialized)
struct LMExternalLexiconTests {
  // MARK: Internal

  @Test
  func testExternalLexicon_ResourceLoadsWithSaneMeta() throws {
    let lexicon = try requireBundledLexicon()
    defer { LMAssembly.LMInstantiator.unloadExternalLexicon() }
    #expect(lexicon.meta.schemaVersion == LMAssembly.LMExternalLexicon.supportedSchemaVersion)
    #expect(lexicon.meta.mode == LMAssembly.LMInstantiator.ExternalLexiconModeToken.cht)
    #expect(lexicon.meta.mainCount > 0)
    #expect(lexicon.meta.englishCount > 0)
  }

  @Test
  func testExternalLexicon_MainTierQueryReturnsGrams() throws {
    let lexicon = try requireBundledLexicon()
    defer { LMAssembly.LMInstantiator.unloadExternalLexicon() }
    let keyArray = ["ㄨˇ", "ㄉㄚˋ", "ㄌㄤˊ"]
    let grams = lexicon.unigrams(
      keyChain: keyArray.joined(separator: "-"), keyArray: keyArray, tier: .main
    )
    #expect(grams.contains { $0.current == "武大郎" })
    // 權重須落在可與中文 unigram 相互比較的 (-10, 0) 區間內。
    #expect(grams.allSatisfy { $0.probability > -10 && $0.probability < 0 })
    // 回傳的 Gram 必須攜帶完整讀音陣列，否則無法參與 Homa 組字。
    #expect(grams.allSatisfy { $0.keyArray == keyArray })
  }

  @Test
  func testExternalLexicon_HiddenTierIsSeparate() throws {
    let lexicon = try requireBundledLexicon()
    defer { LMAssembly.LMInstantiator.unloadExternalLexicon() }
    let keyArray = ["ㄕˊ", "ㄎㄨㄥ", "ㄉㄜ˙"]
    let keyChain = keyArray.joined(separator: "-")
    let hidden = lexicon.unigrams(keyChain: keyChain, keyArray: keyArray, tier: .hidden)
    let main = lexicon.unigrams(keyChain: keyChain, keyArray: keyArray, tier: .main)
    #expect(hidden.contains { $0.current == "時空的" })
    // 隱藏層詞條不得混入主層查詢結果。
    #expect(!main.contains { $0.current == "時空的" })
  }

  @Test
  func testExternalLexicon_LongerEntriesMatchesPrefixOnly() throws {
    let lexicon = try requireBundledLexicon()
    defer { LMAssembly.LMInstantiator.unloadExternalLexicon() }
    let prefix = "ㄨˇ-ㄉㄚˋ"
    let entries = lexicon.longerEntries(readingPrefix: prefix, limit: 16)
    #expect(!entries.isEmpty)
    // 每筆結果的讀音都必須嚴格長於前綴、且以該前綴起頭。
    #expect(entries.allSatisfy { gram in
      let reading = gram.keyArray.joined(separator: "-")
      return reading.hasPrefix(prefix + "-") && gram.keyArray.count > 2
    })
    #expect(entries.count <= 16)
  }

  @Test
  func testExternalLexicon_EnglishEntryLookup() throws {
    let lexicon = try requireBundledLexicon()
    defer { LMAssembly.LMInstantiator.unloadExternalLexicon() }
    let entry = try #require(lexicon.englishEntry(exactly: "the"), "英文詞條 the 應存在。")
    #expect(entry.word == "the")
    #expect(entry.score < 0)
    #expect(lexicon.englishEntry(exactly: "···not-a-word···") == nil)
    let prefixed = lexicon.englishEntries(prefix: "th", limit: 8)
    #expect(!prefixed.isEmpty)
    #expect(prefixed.allSatisfy { $0.word.hasPrefix("th") })
    #expect(prefixed.count <= 8)
  }

  @Test
  func testExternalLexicon_RejectsModeMismatch() throws {
    let path = try requireBundledLexiconPath()
    defer { LMAssembly.LMInstantiator.unloadExternalLexicon() }
    // 以錯誤的輸入模式開啟應失敗，以免繁簡詞庫互相錯用。
    let mismatched = LMAssembly.LMExternalLexicon(
      path: path, expectedMode: LMAssembly.LMInstantiator.ExternalLexiconModeToken.chs
    )
    #expect(mismatched == nil)
  }

  @Test
  func testExternalLexicon_SuppliesNothingWhenDisabled() throws {
    _ = try requireBundledLexicon()
    defer { LMAssembly.LMInstantiator.unloadExternalLexicon() }
    let keyArray = ["ㄨˇ", "ㄉㄚˋ", "ㄌㄤˊ"]
    let keyChain = keyArray.joined(separator: "-")
    // 預設未啟用：匯流函式不得回傳任何結果。
    let instanceOff = LMAssembly.LMInstantiator()
    #expect(instanceOff.supplyExternalLexiconUnigrams(
      keyChain: keyChain, keyArray: keyArray
    ).isEmpty)
    // 磁帶模式下外部辭典必須讓位給磁帶輸入方案。
    let instanceCassette = LMAssembly.LMInstantiator().setOptions { config in
      config.isExternalLexiconEnabled = true
      config.isCassetteEnabled = true
    }
    #expect(instanceCassette.supplyExternalLexiconUnigrams(
      keyChain: keyChain, keyArray: keyArray
    ).isEmpty)
  }

  @Test
  func testExternalLexicon_FlowsIntoUnigramsForWhenEnabled() throws {
    let lexicon = try requireBundledLexicon()
    defer { LMAssembly.LMInstantiator.unloadExternalLexicon() }
    let keyArray = ["ㄨˇ", "ㄉㄚˋ", "ㄌㄤˊ"]
    let keyChain = keyArray.joined(separator: "-")
    let expected = lexicon.unigrams(keyChain: keyChain, keyArray: keyArray, tier: .main)
    try #require(!expected.isEmpty, "測試前提：該讀音在外部辭典主層應有詞條。")
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isExternalLexiconEnabled = true
    }
    let supplied = instance.supplyExternalLexiconUnigrams(
      keyChain: keyChain, keyArray: keyArray
    )
    #expect(supplied.count == expected.count)
    // 外部辭典的詞條必須確實出現在 unigramsFor 的匯流結果內。
    let merged = instance.unigramsFor(keyArray: keyArray).map(\.current)
    #expect(expected.allSatisfy { merged.contains($0.current) })
  }

  @Test
  func testExternalLexicon_SpecialKeysAreOutOfScope() throws {
    _ = try requireBundledLexicon()
    defer { LMAssembly.LMInstantiator.unloadExternalLexicon() }
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isExternalLexiconEnabled = true
    }
    // `_` 開頭的特殊 key（標點、符號）不屬於外部辭典的命名空間。
    #expect(instance.supplyExternalLexiconUnigrams(
      keyChain: "_punctuation_list", keyArray: ["_punctuation_list"]
    ).isEmpty)
    #expect(instance.supplyExternalLexiconUnigrams(keyChain: "", keyArray: []).isEmpty)
  }

  // MARK: Private

  /// 載入套件內建的 CHT 外部辭典；查無資料庫時 skip 整個測試。
  private func requireBundledLexicon() throws -> LMAssembly.LMExternalLexicon {
    LMAssembly.LMInstantiator.unloadExternalLexicon()
    let instance = LMAssembly.LMInstantiator()
    instance.loadBundledExternalLexiconIfNeeded()
    let token = LMAssembly.LMInstantiator.ExternalLexiconModeToken.cht
    guard let lexicon = LMAssembly.LMInstantiator.externalLexicon(forMode: token) else {
      throw TestSkipSignal.externalLexiconUnavailable
    }
    return lexicon
  }

  private func requireBundledLexiconPath() throws -> String {
    _ = try requireBundledLexicon()
    // 資料庫路徑由資源查找取得；此處僅需任一可用路徑以驗證模式把關。
    let token = LMAssembly.LMInstantiator.ExternalLexiconModeToken.cht
    guard let url = LMAssembly.LMInstantiator.externalLexiconResourceURL(
      forMode: token
    ) else {
      throw TestSkipSignal.externalLexiconUnavailable
    }
    return url.path
  }
}

// MARK: - TestSkipSignal

/// 外部辭典資料庫未隨原始碼分發，CI 環境查無檔案屬常態。
private enum TestSkipSignal: Error {
  case externalLexiconUnavailable
}
