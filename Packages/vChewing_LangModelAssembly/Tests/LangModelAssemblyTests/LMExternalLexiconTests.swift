// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import CSQLite3Lib
import Foundation
import Homa
import LMAssemblyMaterials4Tests
import Testing

@testable import LangModelAssembly

// MARK: - Writer 隔離性的編譯期證明

/// 刻意宣告在檔案最上層且標為 `nonisolated`，用來證明 `Writer.write` 確實是 nonisolated。
///
/// `LMExternalLexiconTests` 這個測試型別本身套用了與 `LangModelAssembly` target 相同的
/// `.defaultIsolation(MainActor.self)`，因此就算 `Writer` 意外變回 MainActor-isolated，
/// 測試方法內對 `Writer.write` 的同步呼叫仍會因為呼叫端與 `Writer` 同處 MainActor 而編譯
/// 通過，完全測不出問題（全套件跑過也一樣，因為判斷不出兩種結果的差異）。這個自由函式
/// 明確標示 `nonisolated`，故意脫離 MainActor：若 `Writer.write` 真的需要 MainActor 隔離，
/// 這裡對它的同步呼叫就會編譯失敗（「call to main actor-isolated static method ... in a
/// synchronous nonisolated context」）。因此只要本檔案（乃至整個 target）能編譯成功，
/// 就是 `Writer` 為 nonisolated 的直接證明；`testWriter_DeduplicatesEnglishEntriesKeepingHigherScore`
/// 改用這個函式（而非 `Self.makeFixture`）來寫入 fixture，讓該測試同時涵蓋去重邏輯與此處的
/// 隔離性證明。
nonisolated func writeExternalLexiconWithoutMainActor(
  to path: String,
  zhuyin: [(readingKey: String, value: String, score: Double, tier: LMAssembly.LMExternalLexicon.Tier)],
  english: [(word: String, score: Double)]
) throws {
  try LMAssembly.LMExternalLexicon.Writer.write(
    to: path,
    mode: "imeModeCHT",
    source: "isolation probe",
    converterVersion: "test",
    zhuyin: zhuyin,
    english: english
  )
}

// MARK: - 外部詞庫的格式、寫入與唯讀載入

@Suite(.serialized, .exclusiveLMGlobalState)
struct LMExternalLexiconTests {
  typealias Lexicon = LMAssembly.LMExternalLexicon

  /// 在暫存目錄寫一份小詞庫，回傳路徑與清理用 closure。
  static func makeFixture(
    mode: String = "imeModeCHT",
    zhuyin: [(readingKey: String, value: String, score: Double, tier: Lexicon.Tier)] = [
      (readingKey: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", value: "自定義", score: -4.0, tier: .main),
      (readingKey: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", value: "自訂議", score: -7.5, tier: .hidden),
      (readingKey: "ㄗˋ", value: "自", score: -3.0, tier: .main),
    ],
    english: [(word: String, score: Double)] = [
      (word: "lexiconish", score: -5.0),
      (word: "lexiconista", score: -6.0),
    ]
  ) throws -> (path: String, cleanup: () -> ()) {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("ExternalLexicon-\(UUID().uuidString).sqlite")
    try Lexicon.Writer.write(
      to: url.path,
      mode: mode,
      source: "synthetic fixture",
      converterVersion: "test",
      zhuyin: zhuyin,
      english: english
    )
    return (url.path, { try? FileManager.default.removeItem(at: url) })
  }

  @Test
  func testWriteThenRead_MetaRoundTrip() throws {
    let fixture = try Self.makeFixture()
    defer { fixture.cleanup() }
    let lexicon = try #require(Lexicon(path: fixture.path, expectedMode: "imeModeCHT"))
    #expect(lexicon.meta.schemaVersion == Lexicon.supportedSchemaVersion)
    #expect(lexicon.meta.mode == "imeModeCHT")
    #expect(lexicon.meta.source == "synthetic fixture")
    #expect(lexicon.meta.mainCount == 2)
    #expect(lexicon.meta.hiddenCount == 1)
    #expect(lexicon.meta.englishCount == 2)
    #expect(!lexicon.meta.generatedAt.isEmpty)
  }

  @Test
  func testWriter_LeavesNoWALSidecars() throws {
    let fixture = try Self.makeFixture()
    defer { fixture.cleanup() }
    for suffix in ["-wal", "-shm"] {
      #expect(!FileManager.default.fileExists(atPath: fixture.path + suffix))
    }
  }

  @Test
  func testUnigrams_SeparatesTiers() throws {
    let fixture = try Self.makeFixture()
    defer { fixture.cleanup() }
    let lexicon = try #require(Lexicon(path: fixture.path, expectedMode: "imeModeCHT"))
    let keyArray = ["ㄗˋ", "ㄉㄧㄥˋ", "ㄧˋ"]
    let main = lexicon.unigrams(keyChain: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", keyArray: keyArray, tier: .main)
    let hidden = lexicon.unigrams(keyChain: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", keyArray: keyArray, tier: .hidden)
    #expect(main.map(\.current) == ["自定義"])
    #expect(hidden.map(\.current) == ["自訂議"])
    #expect(main.first?.keyArray == keyArray)
    #expect((main.first?.probability ?? 0) == -4.0)
  }

  @Test
  func testLongerEntries_OnlyStrictlyLongerMainTier() throws {
    let fixture = try Self.makeFixture()
    defer { fixture.cleanup() }
    let lexicon = try #require(Lexicon(path: fixture.path, expectedMode: "imeModeCHT"))
    let results = lexicon.longerEntries(readingPrefix: "ㄗˋ", limit: 10)
    #expect(results.map(\.current) == ["自定義"]) // 「自」本身長度相同故排除；隱藏層不列入。
    #expect(results.first?.keyArray == ["ㄗˋ", "ㄉㄧㄥˋ", "ㄧˋ"])
  }

  @Test
  func testEnglishEntries_PrefixAndLimit() throws {
    let fixture = try Self.makeFixture()
    defer { fixture.cleanup() }
    let lexicon = try #require(Lexicon(path: fixture.path, expectedMode: "imeModeCHT"))
    #expect(lexicon.englishEntries(prefix: "lexicon", limit: 10).map(\.word).sorted()
      == ["lexiconish", "lexiconista"])
    #expect(lexicon.englishEntries(prefix: "lexicon", limit: 1).count == 1)
    #expect(lexicon.englishEntries(prefix: "zzz", limit: 10).isEmpty)
  }

  @Test
  func testInit_RejectsWrongModeMissingFileAndGarbage() throws {
    let fixture = try Self.makeFixture(mode: "imeModeCHS")
    defer { fixture.cleanup() }
    #expect(Lexicon(path: fixture.path, expectedMode: "imeModeCHT") == nil)
    #expect(Lexicon(path: fixture.path + ".nonexistent", expectedMode: "imeModeCHT") == nil)
    let garbage = FileManager.default.temporaryDirectory
      .appendingPathComponent("ExternalLexicon-garbage-\(UUID().uuidString).sqlite")
    try Data("not a database at all, padding padding padding".utf8).write(to: garbage)
    defer { try? FileManager.default.removeItem(at: garbage) }
    #expect(Lexicon(path: garbage.path, expectedMode: "imeModeCHT") == nil)

    // schema_version 不是 1 就必須拒絕，避免日後改格式時讀到舊檔。
    let futureVersion = try Self.makeFixture()
    defer { futureVersion.cleanup() }
    var handle: OpaquePointer?
    #expect(sqlite3_open(futureVersion.path, &handle) == SQLITE_OK)
    if let handle {
      #expect(sqlite3_exec(
        handle, "UPDATE meta SET value = '2' WHERE key = 'schema_version';", nil, nil, nil
      ) == SQLITE_OK)
      sqlite3_close(handle)
    }
    #expect(Lexicon(path: futureVersion.path, expectedMode: "imeModeCHT") == nil)
  }

  /// 涵蓋兩個目的：(1) 驗證去重邏輯本身（分數較高者存活、`english_count` 反映實際列數）；
  /// (2) 藉由呼叫檔案頂部宣告的 `writeExternalLexiconWithoutMainActor`（一個明確
  /// `nonisolated` 的自由函式）而非 `Self.makeFixture`，讓本檔案的可編譯性本身成為
  /// 「`Writer` 確實是 nonisolated」的證明——若 `Writer` 意外變回 MainActor-isolated，
  /// 這裡對它的同步呼叫會在編譯期就失敗，不需要額外執行期斷言。
  @Test
  func testWriter_DeduplicatesEnglishEntriesKeepingHigherScore() throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("ExternalLexicon-dedup-\(UUID().uuidString).sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    try writeExternalLexiconWithoutMainActor(
      to: url.path,
      zhuyin: [],
      english: [
        (word: "dup", score: -9.0),
        (word: "dup", score: -2.0),
      ]
    )
    let lexicon = try #require(Lexicon(path: url.path, expectedMode: "imeModeCHT"))
    #expect(lexicon.meta.englishCount == 1)
    let matches = lexicon.englishEntries(prefix: "dup", limit: 10)
    #expect(matches.map(\.word) == ["dup"])
    #expect(matches.first?.score == -2.0)
  }

  // MARK: - 主層併入組句查詢

  /// 主層併入組句查詢、隱藏層不併入、與原廠同鍵同值者去重。
  @Test
  func testMerge_MainTierJoinsUnigramsAndHiddenDoesNot() throws {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(
      textMapData: LMATestsData.textMapTestCoreLMData
    )
    let fixture = try Self.makeFixture(zhuyin: [
      (readingKey: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", value: "自定義", score: -4.0, tier: .main),
      (readingKey: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", value: "自訂議", score: -7.5, tier: .hidden),
    ])
    defer {
      fixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: fixture.path, expectedMode: "imeModeCHT"
    ))
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isExternalLexiconEnabled = true
    }
    let keyArray = ["ㄗˋ", "ㄉㄧㄥˋ", "ㄧˋ"]
    let values = instance.unigramsFor(keyArray: keyArray).map(\.current)
    #expect(values.contains("自定義"))
    #expect(!values.contains("自訂議"))
    #expect(instance.hiddenExternalUnigramsFor(keyArray: keyArray).map(\.current) == ["自訂議"])
  }

  /// 偏好關閉時完全不查外部詞庫。
  @Test
  func testMerge_PreferenceOffBypassesLexicon() throws {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(
      textMapData: LMATestsData.textMapTestCoreLMData
    )
    let fixture = try Self.makeFixture()
    defer {
      fixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: fixture.path, expectedMode: "imeModeCHT"
    ))
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isExternalLexiconEnabled = false
    }
    let keyArray = ["ㄗˋ", "ㄉㄧㄥˋ", "ㄧˋ"]
    #expect(!instance.unigramsFor(keyArray: keyArray).map(\.current).contains("自定義"))
    #expect(instance.hiddenExternalUnigramsFor(keyArray: keyArray).isEmpty)
  }

  /// 倚天補字只有保底分數。原廠未收的常用字也要採用外接詞庫實際的分數。
  @Test
  func testFallbackCharactersKeepExternalFrequency() throws {
    typealias LM = LMAssembly.LMInstantiator
    LM.connectToTestFactoryDictionary(textMapData: LMATestsData.textMapTestCoreLMData)
    let fixture = try Self.makeFixture(zhuyin: [
      (readingKey: "ㄕˋ", value: "是", score: -2, tier: .main),
      (readingKey: "ㄕˋ", value: "昰", score: -7, tier: .main),
      (readingKey: "ㄔㄚ-ㄧˋ", value: "差異", score: -4, tier: .main),
    ], english: [])
    defer {
      LM.unloadExternalLexicon()
      fixture.cleanup()
    }
    try #require(LM.loadExternalLexicon(path: fixture.path, expectedMode: "imeModeCHT"))
    for supply in [false, true] {
      let instance = LM().setOptions {
        $0.isExternalLexiconEnabled = true
        $0.alwaysSupplyETenDOSUnigrams = supply
      }
      let candidates = instance.unigramsFor(keyArray: ["ㄕˋ"])
      #expect(candidates.first?.current == "是")
      #expect(candidates.filter { $0.current == "是" }.map(\.probability) == [-2])
      let shi = instance.unigramsFor(keyArray: [.multipleKeys(["ㄕ", "ㄕˋ"])], partiallyMatch: false)
      #expect(shi.first { $0.current == "是" }?.keyArray == ["ㄕˋ"])
      #expect(shi.first { $0.current == "是" }?.probability == -2)
      let alternatives: [Homa.PossibleKey] = [.singleKey("ㄔㄚ"), .multipleKeys(["ㄧ", "ㄧˋ"])]
      let words = instance.unigramsFor(keyArray: alternatives, partiallyMatch: false)
      #expect(words.first { $0.current == "差異" }?.keyArray == ["ㄔㄚ", "ㄧˋ"])
    }
  }

  /// 外部詞庫與既有結果（原廠核心辭典、使用者片語）同（鍵鏈, 值）時，只保留既有那筆、
  /// 且存活下來的分數必須是既有結果自己的分數，而非外部詞庫給的分數——外部詞庫那筆
  /// （含其分數）必須被整個捨棄。規格 5.1 明確把使用者片語也算進「既有結果」之列。
  @Test
  func testMerge_DeduplicatesAgainstExistingResults() throws {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(
      textMapData: LMATestsData.textMapTestCoreLMData
    )

    // 先在外部詞庫載入之前，用一個用完即丟的 instance 探出原廠核心辭典對這個鍵鏈給的
    // 基準值與分數（原廠辭典是程序層級共用資料，不受後面建立哪個 instance 影響）。
    let factoryKeyArray = ["ㄕㄨˋ"]
    let factoryProbe = LMAssembly.LMInstantiator()
    let factoryBaseline = try #require(factoryProbe.unigramsFor(keyArray: factoryKeyArray).first)

    // 使用者片語那一側：用一個外部詞庫與原廠都不太可能提供的鍵鏈／詞語組合，
    // 稍後直接把它以指定分數插入「載入詞庫之後才建立」的那個 instance。
    let userPhraseKeyArray = ["ㄌㄧㄣ"]
    let userPhraseValue = "・"
    let userPhraseScore = -0.5

    let fixture = try Self.makeFixture(zhuyin: [
      (
        readingKey: factoryKeyArray.joined(separator: "-"),
        value: factoryBaseline.current,
        score: -1.0,
        tier: .main
      ),
      (
        readingKey: userPhraseKeyArray.joined(separator: "-"),
        value: userPhraseValue,
        score: -1.0,
        tier: .main
      ),
    ], english: [])
    defer {
      fixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: fixture.path, expectedMode: "imeModeCHT"
    ))

    // 兩個斷言都對「詞庫載入之後才建立」的全新 instance 進行，避免沿用預熱過的
    // unigram LRU 快取（該快取的指紋不含外部詞庫的載入世代，同一 instance 在載入
    // 前後查同一鍵鏈會直接命中舊結果，讓外部詞庫合併路徑形同沒跑過）。
    let freshInstance = LMAssembly.LMInstantiator().setOptions { config in
      config.isExternalLexiconEnabled = true
    }
    freshInstance.insertTemporaryData(
      unigram: .init(keyArray: userPhraseKeyArray, value: userPhraseValue, score: userPhraseScore),
      isFiltering: false
    )

    let mergedFactory = freshInstance.unigramsFor(keyArray: factoryKeyArray)
    let factoryMatches = mergedFactory.filter { $0.current == factoryBaseline.current }
    #expect(factoryMatches.count == 1)
    #expect(factoryMatches.first?.probability == factoryBaseline.probability)

    let mergedUserPhrase = freshInstance.unigramsFor(keyArray: userPhraseKeyArray)
    let userPhraseMatches = mergedUserPhrase.filter { $0.current == userPhraseValue }
    #expect(userPhraseMatches.count == 1)
    #expect(userPhraseMatches.first?.probability == userPhraseScore)
  }

  // MARK: - 英文詞庫併入

  /// 外部英文詞排在內建詞頻表之後；已在內建表內者不重複。
  ///
  /// Limit 刻意不寫死：先以極寬鬆的 limit 量出「cal」字首在內建詞頻表（tier 2）內的
  /// 實際候選數，再取「該數量 + 10」當作本測試前半段使用的寬鬆 limit，避免測試與
  /// `EnglishWordFrequencies.txt` 未來的實際字數耦合（該檔案內容變動不應讓本測試跟著碎裂）。
  @Test
  func testEnglish_ExternalTierRanksAfterBuiltInAndDeduplicates() throws {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(
      textMapData: LMATestsData.textMapTestCoreLMData
    )
    LMAssembly.LMInstantiator.loadEnglishWordsData()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
      config.isExternalLexiconEnabled = true
    }
    // 外部詞庫尚未載入，此時的結果全數來自內建詞頻表；量出候選數以推導寬鬆 limit。
    let builtInCount = instance.englishCompletions(prefix: "cal", limit: 100_000)
      .filter { $0.source == .lexicon }.count
    let generousLimit = builtInCount + 10
    let builtInBaseline = try #require(
      instance.englishCompletions(prefix: "cal", limit: generousLimit).first
    )
    let builtIn = builtInBaseline.word
    let fixture = try Self.makeFixture(zhuyin: [], english: [
      (word: "calquerific", score: -3.0),
      (word: builtIn, score: -1.0),
    ])
    defer {
      fixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: fixture.path, expectedMode: "imeModeCHT"
    ))

    // 1. Limit 寬裕（超過內建表候選數）時：外部詞出現、來源標記正確、
    //    與內建表同詞去重（只留內建表那筆），且排在所有內建詞之後。
    //    「只留內建表那筆」不能只看數量與位置：若 tier 3／tier 4 兩個迴圈的順序被
    //    對調，讓外部詞庫的迴圈先把這個字塞進 `seen`，存活的那筆會被誤標成
    //    `.externalLexicon`（分數也會變成 fixture 給的 -1.0），但因為排序只看
    //    `sourceRank` 不看是否「來源正確」，這筆仍會被排到 calquerific 之前、
    //    數量仍是 1——單看數量與位置的斷言在這種迴歸下仍會通過。因此這裡額外斷言
    //    存活者的 `source` 與 `score`，兩者都必須是內建表原本的值，才算是真的驗證
    //    「內建表贏得重複」而非「某個標成任何來源的詞排在正確位置」。
    let results = instance.englishCompletions(prefix: "cal", limit: generousLimit)
    let external = try #require(results.first { $0.word == "calquerific" })
    #expect(external.source == .externalLexicon)
    let survivors = results.filter { $0.word == builtIn }
    #expect(survivors.count == 1)
    #expect(survivors.first?.source == .lexicon)
    #expect(survivors.first?.score == builtInBaseline.score)
    let externalIndex = try #require(results.firstIndex { $0.word == "calquerific" })
    let builtInIndex = try #require(results.firstIndex { $0.word == builtIn })
    #expect(builtInIndex < externalIndex)

    // 2. Limit 吃緊（採用候選清單實際使用的 30）時：內建表本身在「cal」字首下的候選數
    //    （已量得 builtInCount，遠大於 30）足以佔滿全部名額；排序先分層（tier）、
    //    同層內才比分數，內建表（tier 2）整批排在外部詞庫（tier 3）之前，
    //    外部詞因此被正確地擠出結果之外。這是刻意行為，不是 bug：外部詞庫是
    //    「補內建表沒有的詞」，不是要跟內建表已覆蓋良好的字首搶名額。
    let tightResults = instance.englishCompletions(prefix: "cal", limit: 30)
    #expect(!tightResults.map(\.word).contains("calquerific"))
  }

  /// 混打英文候選同樣吃得到外部詞庫，且偏好關閉時不吃。
  @Test
  func testEnglish_MixedInputCandidatesIncludeExternalWords() throws {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(
      textMapData: LMATestsData.textMapTestCoreLMData
    )
    LMAssembly.LMInstantiator.loadEnglishWordsData()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    let fixture = try Self.makeFixture(zhuyin: [], english: [
      (word: "calquerific", score: -3.0),
    ])
    defer {
      fixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: fixture.path, expectedMode: "imeModeCHT"
    ))
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
      config.isExternalLexiconEnabled = true
    }
    #expect(instance.supplyEnglishWordUnigrams(keyArray: ["calquerific"])
      .map(\.current).contains("calquerific"))
    instance.setOptions { config in config.isExternalLexiconEnabled = false }
    #expect(!instance.supplyEnglishWordUnigrams(keyArray: ["calquerific"])
      .map(\.current).contains("calquerific"))
  }

  /// 混打英文候選查詢外部詞庫時必須是精確比對，不能用「前綴範圍掃描 + limit 1」代替：
  /// 同前綴範圍內若有分數更高的更長詞，精確詞本身仍必須查得到，不能被那個分數更高、
  /// 但不相等的更長詞「頂替」掉。兩個詞都選用內建詞頻表不會有的生造詞，
  /// 避免內建表（tier 3）本身就先供應了這個詞、把外部詞庫（tier 4）的問題遮蔽掉。
  @Test
  func testEnglish_ExactMatchNotShadowedByLongerHigherScoringWord() throws {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(
      textMapData: LMATestsData.textMapTestCoreLMData
    )
    LMAssembly.LMInstantiator.loadEnglishWordsData()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    let fixture = try Self.makeFixture(zhuyin: [], english: [
      (word: "calquerificous", score: -1.0),
      (word: "calquerific", score: -5.0),
    ])
    defer {
      fixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: fixture.path, expectedMode: "imeModeCHT"
    ))
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
      config.isExternalLexiconEnabled = true
    }
    #expect(instance.supplyEnglishWordUnigrams(keyArray: ["calquerific"])
      .map(\.current).contains("calquerific"))
  }

  /// `englishCompletions` 偏好關閉時同樣不該吃外部詞庫，比照混打路徑
  /// （`testEnglish_MixedInputCandidatesIncludeExternalWords`）已有的等價檢查——
  /// 該測試只驗證過 `supplyEnglishWordUnigrams`，`englishCompletions` 一直沒有對應版本。
  @Test
  func testEnglish_CompletionsRespectsPreferenceOff() throws {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(
      textMapData: LMATestsData.textMapTestCoreLMData
    )
    LMAssembly.LMInstantiator.loadEnglishWordsData()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    let fixture = try Self.makeFixture(zhuyin: [], english: [
      (word: "calquerific", score: -3.0),
    ])
    defer {
      fixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: fixture.path, expectedMode: "imeModeCHT"
    ))
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
      config.isExternalLexiconEnabled = true
    }
    #expect(instance.englishCompletions(prefix: "calq", limit: 10).map(\.word)
      .contains("calquerific"))
    instance.setOptions { config in config.isExternalLexiconEnabled = false }
    #expect(!instance.englishCompletions(prefix: "calq", limit: 10).map(\.word)
      .contains("calquerific"))
  }

  /// `hasEnglishWordUnigramsFor`（供 `hasUnigramsForFast` 使用）與 `isKnownEnglishWord`／
  /// `scoreOfEnglishWord` 都必須認得只存在於外部詞庫、不在內建詞頻表內的英文詞。
  /// 若不認得，`hasUnigramsForFast` 對這個詞會回報 false，但 `unigramsFor`
  /// （經由 `supplyEnglishWordUnigrams`）卻真的把它排進候選——這違反
  /// `LMInstantiator.swift` 上方所述「false 蘊含 unigramsFor 為空」的語義保證，
  /// 也會讓 `Typewriter_MixedAlphanumerical` 誤判成「非已知英文詞」而放行 auto-split
  /// 把它從中間拆開。
  @Test
  func testEnglish_ExternalOnlyWordIsKnownToFastExistenceCheck() throws {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(
      textMapData: LMATestsData.textMapTestCoreLMData
    )
    LMAssembly.LMInstantiator.loadEnglishWordsData()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    // 前提：這個詞確實不在內建詞頻表內，否則測不到外部詞庫這條路徑。
    #expect(!LMAssembly.LMInstantiator.lmEnglishWords.hasUnigramsFor(key: "calquerific"))
    let fixture = try Self.makeFixture(zhuyin: [], english: [
      (word: "calquerific", score: -3.0),
    ])
    defer {
      fixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: fixture.path, expectedMode: "imeModeCHT"
    ))
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
      config.isExternalLexiconEnabled = true
    }
    #expect(instance.hasUnigramsForFast(keyArray: ["calquerific"]))
    #expect(instance.isKnownEnglishWord("calquerific"))
    #expect(instance.scoreOfEnglishWord("calquerific") == -3.0)
    // 語義保證本身：hasUnigramsForFast 回 true 時，unigramsFor 至少要有一筆對應結果。
    #expect(instance.unigramsFor(keyArray: ["calquerific"]).map(\.current).contains("calquerific"))
  }

  // MARK: - 模式一致性（F1）

  /// 外部詞庫是程序層級共用狀態，同時服務 CHS 與 CHT 兩個 instance；`isExternalLexiconUsable`
  /// 必須比對已載入詞庫的 `meta.mode` 與 instance 自身的 `isCHS`，不能只看偏好開關與
  /// 是否已載入。這裡載入一份 `imeModeCHT` 詞庫：CHS instance 必須完全查不到它
  /// （兩層皆然），CHT instance 查得到。
  @Test
  func testMode_InstanceOnlyServesLexiconMatchingItsOwnMode() throws {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(
      textMapData: LMATestsData.textMapTestCoreLMData
    )
    let fixture = try Self.makeFixture(zhuyin: [
      (readingKey: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", value: "自定義", score: -4.0, tier: .main),
      (readingKey: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", value: "自訂議", score: -7.5, tier: .hidden),
    ], english: [])
    defer {
      fixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: fixture.path, expectedMode: "imeModeCHT"
    ))
    let keyArray = ["ㄗˋ", "ㄉㄧㄥˋ", "ㄧˋ"]

    let chsInstance = LMAssembly.LMInstantiator(isCHS: true).setOptions { config in
      config.isExternalLexiconEnabled = true
    }
    #expect(!chsInstance.isExternalLexiconUsable)
    #expect(!chsInstance.unigramsFor(keyArray: keyArray).map(\.current).contains("自定義"))
    #expect(chsInstance.hiddenExternalUnigramsFor(keyArray: keyArray).isEmpty)

    let chtInstance = LMAssembly.LMInstantiator(isCHS: false).setOptions { config in
      config.isExternalLexiconEnabled = true
    }
    #expect(chtInstance.isExternalLexiconUsable)
    #expect(chtInstance.unigramsFor(keyArray: keyArray).map(\.current).contains("自定義"))
    #expect(chtInstance.hiddenExternalUnigramsFor(keyArray: keyArray).map(\.current) == ["自訂議"])
  }

  // MARK: - 共用狀態重設（F2）

  /// `resetSharedResources()` 是所有測試 suite（乃至正式環境的緊急重設路徑）依賴的
  /// 安全網，必須連外部詞庫一起清掉，否則下一個不知情的呼叫端會繼續吃到上一次
  /// 留下的詞庫。
  @Test
  func testResetSharedResources_UnloadsExternalLexicon() throws {
    let fixture = try Self.makeFixture()
    defer {
      fixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: fixture.path, expectedMode: "imeModeCHT"
    ))
    #expect(LMAssembly.LMInstantiator.externalLexicon != nil)
    LMAssembly.LMInstantiator.resetSharedResources()
    #expect(LMAssembly.LMInstantiator.externalLexicon == nil)
  }

  // MARK: - LRU 快取世代（F3）

  /// 快取指紋必須把外部詞庫的載入世代算進去：偏好未變、但詞庫檔案本身被替換
  /// （例如使用者資料夾裡的檔案換了、或呼叫端重新載入）時，同一個 instance 對同一個
  /// 鍵鏈的查詢結果不能繼續沿用換詞庫之前就已經寫入 LRU 快取的舊結果。
  @Test
  func testCache_InvalidatesWhenExternalLexiconIsSwapped() throws {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(
      textMapData: LMATestsData.textMapTestCoreLMData
    )
    let keyArray = ["ㄗˋ"]
    let firstFixture = try Self.makeFixture(zhuyin: [
      (readingKey: "ㄗˋ", value: "詞庫甲專用值", score: -1.0, tier: .main),
    ], english: [])
    defer { firstFixture.cleanup() }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: firstFixture.path, expectedMode: "imeModeCHT"
    ))

    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isExternalLexiconEnabled = true
    }
    let firstValues = instance.unigramsFor(keyArray: keyArray).map(\.current)
    #expect(firstValues.contains("詞庫甲專用值"))

    let secondFixture = try Self.makeFixture(zhuyin: [
      (readingKey: "ㄗˋ", value: "詞庫乙專用值", score: -1.0, tier: .main),
    ], english: [])
    defer {
      secondFixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: secondFixture.path, expectedMode: "imeModeCHT"
    ))

    // 同一個 instance、同一個鍵鏈：換了詞庫之後應該立刻看到新詞庫的結果，
    // 而不是 LRU 快取裡換詞庫之前那筆。
    let secondValues = instance.unigramsFor(keyArray: keyArray).map(\.current)
    #expect(secondValues.contains("詞庫乙專用值"))
    #expect(!secondValues.contains("詞庫甲專用值"))
  }

  // MARK: - 中文自動完成的更長詞查詢（F5）

  /// 規格 §4 講 `longerEntries` 供子專案 C 的 `chineseCompletions` 使用；只有真的被呼叫
  /// 才算數。這裡挑一個原廠與使用者片語都沒有更長延伸、只有外部主層提供的讀音，
  /// 驗證它出現在 `chineseCompletions`，且偏好關閉時不出現。
  @Test
  func testChineseCompletions_IncludesExternalMainTierLongerEntries() throws {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(
      textMapData: LMATestsData.textMapTestCoreLMData
    )
    let fixture = try Self.makeFixture(zhuyin: [
      (readingKey: "ㄗˋ-ㄉㄧㄥˋ", value: "字乙外部延伸詞", score: -1.0, tier: .main),
    ], english: [])
    defer {
      fixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: fixture.path, expectedMode: "imeModeCHT"
    ))
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isExternalLexiconEnabled = true
    }
    let readings = ["ㄗˋ"]
    let withPreferenceOn = instance.chineseCompletions(readings: readings, limit: 10)
    #expect(withPreferenceOn.map(\.current).contains("字乙外部延伸詞"))

    instance.setOptions { config in config.isExternalLexiconEnabled = false }
    let withPreferenceOff = instance.chineseCompletions(readings: readings, limit: 10)
    #expect(!withPreferenceOff.map(\.current).contains("字乙外部延伸詞"))
  }
}
