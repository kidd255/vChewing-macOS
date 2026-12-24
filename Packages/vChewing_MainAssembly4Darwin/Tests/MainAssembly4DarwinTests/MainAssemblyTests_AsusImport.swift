// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Testing

@testable import LangModelAssembly
@testable import MainAssembly4Darwin

// MARK: - ASUS 智慧輸入法學習資料匯入器

extension MainAssemblyTests {
  /// 備份兩個模式的使用者片語檔，回傳還原用 closure。
  func backupUserPhrases() -> () -> () {
    let cht = LMMgr.shared.retrieveData(mode: .imeModeCHT, type: .thePhrases)
    let chs = LMMgr.shared.retrieveData(mode: .imeModeCHS, type: .thePhrases)
    return {
      LMMgr.saveData(mode: .imeModeCHT, type: .thePhrases, data: cht)
      LMMgr.saveData(mode: .imeModeCHS, type: .thePhrases, data: chs)
    }
  }

  /// D4 與 D5 進入子專案 A 的學習資料庫（MAX 合併、全域範圍），不合規者略過；重複匯入冪等。
  @Test
  func test_AsusImport_EnglishAndPreferencesMergeIntoLearningDatabase() throws {
    let originalMixedAlphanumericalEnabled = testHandler.prefs.mixedAlphanumericalEnabled
    let originalEnglishLexiconDetectionEnabled = testHandler.prefs.englishLexiconDetectionEnabled
    testHandler.prefs.mixedAlphanumericalEnabled = true
    testHandler.prefs.englishLexiconDetectionEnabled = true
    LMMgr.syncLMPrefs()
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    let restorePhrases = backupUserPhrases()
    defer {
      restorePhrases()
      LMAssembly.LMInstantiator.closeLearningDatabase()
      testHandler.prefs.mixedAlphanumericalEnabled = originalMixedAlphanumericalEnabled
      testHandler.prefs.englishLexiconDetectionEnabled = originalEnglishLexiconDetectionEnabled
      LMMgr.syncLMPrefs()
    }
    let english = try AsusFixtureDatabases.make(named: "english", sql: AsusFixtureDatabases.englishSchemaAndRows)
    let mix = try AsusFixtureDatabases.make(named: "mix", sql: AsusFixtureDatabases.mixSchemaAndRows)
    defer {
      english.remove()
      mix.remove()
    }

    let report = try LMMgr.importAsusSmartInputData(urls: [english.url, mix.url])

    #expect(report.filesProcessed == 2)
    #expect(report.filesRejected == 0)
    #expect(!report.learningDatabaseUnavailable)
    #expect(!report.englishFeatureDisabled)
    // skill（MAX 6, 9 → 9）、linux 合併；"run build" 略過。
    #expect(report.englishMerged == 2)
    #expect(report.englishSkipped == 1)
    // user_customized_EN 的 email 不符合英文 key 規則。
    #expect(report.englishCustomizedImported == 0)
    #expect(report.englishCustomizedSkipped == 1)
    // (ai,我)=MAX(2,5)=5 english、(ai,你) phonetic、(su3,"") english；空 keyseq 略過。
    #expect(report.preferencesMerged == 3)
    #expect(report.preferencesSkipped == 1)

    let langModel = Shared.InputMode.imeModeCHT.langModel
    #expect(langModel.hasUnigramsForFast(keyArray: ["skill"]))
    #expect(langModel.hasUnigramsForFast(keyArray: ["linux"]))
    #expect(langModel.fetchInterpretationPreference(keyseq: "ai", context: "我") == true)
    #expect(langModel.fetchInterpretationPreference(keyseq: "ai", context: "你") == false)
    #expect(langModel.fetchInterpretationPreference(keyseq: "su3", context: "") == true)

    // 冪等：再匯入一次，分數（由 user_count 推得的加成）不變。
    let scoreBefore = langModel.unigramsFor(keyArray: ["skill"]).first?.probability
    let second = try LMMgr.importAsusSmartInputData(urls: [english.url, mix.url])
    #expect(second.englishMerged == 2)
    #expect(langModel.unigramsFor(keyArray: ["skill"]).first?.probability == scoreBefore)
  }

  /// 英文詞彙偵測關閉時，D4／D5 全數計入略過並在報告標示。
  @Test
  func test_AsusImport_EnglishFeatureDisabledSkipsLearningRows() throws {
    let originalMixedAlphanumericalEnabled = testHandler.prefs.mixedAlphanumericalEnabled
    testHandler.prefs.mixedAlphanumericalEnabled = false
    LMMgr.syncLMPrefs()
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer {
      LMAssembly.LMInstantiator.closeLearningDatabase()
      testHandler.prefs.mixedAlphanumericalEnabled = originalMixedAlphanumericalEnabled
      LMMgr.syncLMPrefs()
    }
    let english = try AsusFixtureDatabases.make(named: "english", sql: AsusFixtureDatabases.englishSchemaAndRows)
    defer { english.remove() }

    let report = try LMMgr.importAsusSmartInputData(urls: [english.url])

    #expect(report.englishFeatureDisabled)
    #expect(report.englishMerged == 0)
    #expect(report.englishSkipped == 3) // skill、linux 因功能關閉略過；"run build" 不合規。
  }

  /// 非 ASUS 結構與非 SQLite 檔案被拒絕但不中止；空清單拋錯。
  @Test
  func test_AsusImport_RejectsUnrelatedAndGarbageFiles() throws {
    let unrelated = try AsusFixtureDatabases.make(named: "unrelated", sql: AsusFixtureDatabases.unrelatedSchema)
    let garbage = try AsusFixtureDatabases.makeGarbage(named: "garbage")
    defer {
      unrelated.remove()
      garbage.remove()
    }

    let report = try LMMgr.importAsusSmartInputData(urls: [unrelated.url, garbage.url])
    #expect(report.filesProcessed == 0)
    #expect(report.filesRejected == 2)
    #expect(report.rejectedFileMessages.count == 2)
    #expect(report.summaryText.contains(unrelated.url.lastPathComponent))

    #expect(throws: LMMgr.OtherIMEDataImportError.self) {
      try LMMgr.importAsusSmartInputData(urls: [])
    }
  }

  /// D3 分流：原廠有且非預設 → 中文長期選字學習；原廠有且為預設 → 計入「已為預設」，但同讀音有詞進
  /// 長期學習時也一併匯入（保留 ASUS 的相對排序）；原廠無 → 片語；原廠無且單字 → 略過；
  /// 讀音殘缺或字數不符 → 無效。重複匯入不重寫片語、不提高次數，且判斷預設首選時不受上一輪學習影響。
  @Test
  func test_AsusImport_ChineseRoutesToLearningPhrasesAndSkips() throws {
    let originalPOMSwitch = testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
    LMMgr.syncLMPrefs()
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    let restorePhrases = backupUserPhrases()
    defer {
      restorePhrases()
      LMMgr.clearPerceptionOverrideModelData(.imeModeCHT)
      LMAssembly.LMInstantiator.closeLearningDatabase()
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = originalPOMSwitch
      LMMgr.syncLMPrefs()
      testSession.switchState(.ofAbortion())
      testHandler.clear()
    }
    let zhuyin = try AsusFixtureDatabases.make(named: "zhuyin", sql: AsusFixtureDatabases.zhuyinSchemaAndRows)
    defer { zhuyin.remove() }

    let report = try LMMgr.importAsusSmartInputData(urls: [zhuyin.url])

    #expect(report.filesProcessed == 1)
    #expect(report.chineseToLearning == 2) // 樹（user_count 取 MAX(2, 5) = 5）與同讀音的預設詞 數（1）
    #expect(report.chineseAlreadyDefault == 1) // 數
    #expect(report.chineseToPhrases == 2) // 樹果、冬新（陰平以空白結尾）
    #expect(report.chineseSingleCharSkipped == 1) // 漲
    #expect(report.chineseInvalidReading == 2) // 樹／ㄕㄨ、樹／ㄕㄨˋㄒㄧㄣ（皆因末音節缺聲調或空白而無法切分）
    #expect(report.shortcutsImported == 1) // tks
    #expect(report.shortcutsSkipped == 2) // name1（含數字）、name3

    let langModel = Shared.InputMode.imeModeCHT.langModel
    #expect(langModel.hasUnigramsForFast(keyArray: ["ㄕㄨˋ", "ㄍㄨㄛˇ"]))
    #expect(langModel.unigramsFor(keyArray: ["ㄕㄨˋ", "ㄍㄨㄛˇ"]).map(\.current).contains("樹果"))
    #expect(langModel.hasUnigramsForFast(keyArray: ["ㄉㄨㄥ", "ㄒㄧㄣ"]))
    #expect(langModel.unigramsFor(keyArray: ["ㄉㄨㄥ", "ㄒㄧㄣ"]).map(\.current).contains("冬新"))
    #expect(langModel.unigramsFor(keyArray: ["tks"]).map(\.current).contains("感謝您的幫忙"))

    // 長期學習生效：組字查詢時「樹」被提升到預設的「數」之前。
    #expect(langModel.unigramsFor(keyArray: ["ㄕㄨˋ"]).first?.current == "樹")

    // 不再寫入 8 天的選字記憶：以測試用組字器組出 ㄕㄨˋ（大千 g j 4），向匯入器寫入的 LM 實例查詢
    // POM 建議（與 `retrievePOMSuggestions` 打字時的查詢相同），應該沒有任何建議。
    typeSentenceOrCandidates("gj4")
    let suggestion = langModel.fetchPOMSuggestion(
      assembledResult: testHandler.assembler.assembledSentence,
      cursor: testHandler.actualNodeCursorPosition,
      timestamp: Date().timeIntervalSince1970
    )
    #expect(suggestion.isEmpty)
    testSession.switchState(.ofAbortion())
    testHandler.clear()

    // 重複匯入：片語不重寫，計入 phrasesAlreadyPresent；次數取 MAX 不提高；
    // 預設首選仍判為「數」：判斷預設時不計學習資料，故不受已提升的「樹」影響。
    let second = try LMMgr.importAsusSmartInputData(urls: [zhuyin.url])
    #expect(second.chineseToPhrases == 0)
    #expect(second.chineseToLearning == 0)
    #expect(second.chineseAlreadyDefault == 1)
    #expect(second.shortcutsImported == 0)
    #expect(second.phrasesAlreadyPresent == 3) // 樹果、冬新、感謝您的幫忙
    #expect(langModel.unigramsFor(keyArray: ["ㄕㄨˋ"]).first?.current == "樹")
    let phraseFile = LMMgr.shared.retrieveData(mode: .imeModeCHT, type: .thePhrases)
    #expect(phraseFile.components(separatedBy: "樹果 ㄕㄨˋ-ㄍㄨㄛˇ").count - 1 == 1)
    #expect(phraseFile.components(separatedBy: "冬新 ㄉㄨㄥ-ㄒㄧㄣ").count - 1 == 1)
  }

  /// 規格 F-13：同讀音的非預設詞進長期學習時，ASUS 資料中的預設詞也以其次數一併匯入，
  /// 保留 ASUS 的相對排序；預設詞（數 9）用得比同音詞（樹 3）多時，匯入後仍是首選。
  @Test
  func test_AsusImport_DefaultEntryKeepsAsusRankingOverImportedHomophone() throws {
    let originalPOMSwitch = testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
    LMMgr.syncLMPrefs()
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    let restorePhrases = backupUserPhrases()
    defer {
      restorePhrases()
      LMAssembly.LMInstantiator.closeLearningDatabase()
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = originalPOMSwitch
      LMMgr.syncLMPrefs()
    }
    let zhuyin = try AsusFixtureDatabases.make(
      named: "zhuyin-default-leads", sql: AsusFixtureDatabases.zhuyinDefaultLeadsSchemaAndRows
    )
    defer { zhuyin.remove() }

    let report = try LMMgr.importAsusSmartInputData(urls: [zhuyin.url])

    #expect(report.chineseToLearning == 2) // 樹（3）與同讀音的預設詞 數（9）
    #expect(report.chineseAlreadyDefault == 1) // 數
    let langModel = Shared.InputMode.imeModeCHT.langModel
    #expect(langModel.unigramsFor(keyArray: ["ㄕㄨˋ"]).first?.current == "數")
  }

  /// 準備匯入器長期學習測試環境：POM 開關開啟、記憶體學習資料庫、備份使用者片語檔；回傳還原函式。
  private func prepareChineseImportEnvironment() -> () -> () {
    let originalPOMSwitch = testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
    LMMgr.syncLMPrefs()
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    let restorePhrases = backupUserPhrases()
    return { [self] in
      restorePhrases()
      LMAssembly.LMInstantiator.closeLearningDatabase()
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = originalPOMSwitch
      LMMgr.syncLMPrefs()
    }
  }

  /// F-13：某讀音只有預設詞（數）、沒有同音詞被匯入時，預設詞本來就是首選，不得匯入長期學習；
  /// 若有人把規則放寬成「一律匯入預設詞」，這個測試會失敗。
  @Test
  func test_AsusImport_DefaultOnlyReadingIsNotImportedIntoLongTermLearning() throws {
    let restoreEnvironment = prepareChineseImportEnvironment()
    defer { restoreEnvironment() }
    let zhuyin = try AsusFixtureDatabases.make(
      named: "zhuyin-default-only", sql: AsusFixtureDatabases.zhuyinDefaultOnlySchemaAndRows
    )
    defer { zhuyin.remove() }

    let report = try LMMgr.importAsusSmartInputData(urls: [zhuyin.url])

    #expect(report.filesProcessed == 1)
    #expect(report.chineseToLearning == 0)
    #expect(report.chineseAlreadyDefault == 1) // 數
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    #expect(db.chinesePhraseUsages(reading: "ㄕㄨˋ", scope: "").isEmpty)
    let langModel = Shared.InputMode.imeModeCHT.langModel
    #expect(langModel.unigramsFor(keyArray: ["ㄕㄨˋ"]).first?.current == "數")
  }

  /// F-13：同讀音的預設詞與同音詞分屬不同檔案、在同一次匯入中一起處理時仍要配對：
  /// 預設詞（數 9）連同同音詞（樹 3）一併匯入，匯入後仍是首選，排序不顛倒；檔案順序不影響結果。
  @Test
  func test_AsusImport_DefaultEntryPairsWithHomophoneFromAnotherFile() throws {
    let restoreEnvironment = prepareChineseImportEnvironment()
    defer { restoreEnvironment() }
    let defaultOnly = try AsusFixtureDatabases.make(
      named: "zhuyin-default-only", sql: AsusFixtureDatabases.zhuyinDefaultOnlySchemaAndRows
    )
    let homophoneOnly = try AsusFixtureDatabases.make(
      named: "zhuyin-homophone-only", sql: AsusFixtureDatabases.zhuyinHomophoneOnlySchemaAndRows
    )
    defer {
      defaultOnly.remove()
      homophoneOnly.remove()
    }
    let langModel = Shared.InputMode.imeModeCHT.langModel

    for urls in [[defaultOnly.url, homophoneOnly.url], [homophoneOnly.url, defaultOnly.url]] {
      LMAssembly.LMInstantiator.closeLearningDatabase()
      LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
      let report = try LMMgr.importAsusSmartInputData(urls: urls)

      #expect(report.filesProcessed == 2)
      #expect(report.chineseToLearning == 2) // 樹（3）與另一個檔案裡同讀音的預設詞 數（9）
      #expect(report.chineseAlreadyDefault == 1) // 數
      let db = try #require(LMAssembly.LMInstantiator.learningDB)
      #expect(db.chinesePhraseUsages(reading: "ㄕㄨˋ", scope: "").map(\.value) == ["數", "樹"])
      #expect(langModel.unigramsFor(keyArray: ["ㄕㄨˋ"]).first?.current == "數")
    }
  }

  /// 同一個 (詞, 讀音) 出現在多個檔案時，報告以跨檔案合併後的相異條目計數，只計一次。
  @Test
  func test_AsusImport_SameEntryInSeveralFilesIsCountedOnce() throws {
    let restoreEnvironment = prepareChineseImportEnvironment()
    defer { restoreEnvironment() }
    let first = try AsusFixtureDatabases.make(
      named: "zhuyin-default-only-a", sql: AsusFixtureDatabases.zhuyinDefaultOnlySchemaAndRows
    )
    let second = try AsusFixtureDatabases.make(
      named: "zhuyin-default-only-b", sql: AsusFixtureDatabases.zhuyinDefaultOnlySchemaAndRows
    )
    defer {
      first.remove()
      second.remove()
    }

    let report = try LMMgr.importAsusSmartInputData(urls: [first.url, second.url])

    #expect(report.filesProcessed == 2)
    #expect(report.chineseAlreadyDefault == 1) // 數 只計一次，而不是每個檔案各計一次。
    #expect(report.chineseToLearning == 0)
  }
}
