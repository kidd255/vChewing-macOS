// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Shared
import Testing

@testable import LangModelAssembly
@testable import MainAssembly4Darwin

// MARK: - 候選窗右鍵選單與中文長期選字學習

extension MainAssemblyTests {
  /// 規格 F-15：候選窗右鍵選單的「減重」清掉該 (讀音, 字詞) 在所有範圍的長期學習紀錄；
  /// 「加重」視同一次手動選字（全域＋目前 App）。
  @Test
  func test_CandidateContextMenu_NerfForgetsAndBoostRecordsLongTermLearning() throws {
    let originalPOMSwitch = testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true // 長期學習跟隨此開關。
    LMMgr.syncLMPrefs()
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    let restorePhrases = backupUserPhrases()
    defer {
      testSession.switchState(.ofAbortion())
      testHandler.clear()
      restorePhrases()
      LMAssembly.LMInstantiator.closeLearningDatabase()
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = originalPOMSwitch
      LMMgr.syncLMPrefs()
    }
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    let appScope = testSession.clientBundleIdentifier
    #expect(!appScope.isEmpty)
    let reading = "ㄎㄜ-ㄐㄧˋ"
    // 預先學過「科際」（全域＋目前 App），讓它排在原本的首選「科技」之前。
    db.recordChinesePhraseSelection(
      reading: reading, value: "科際", scopes: ["", appScope], now: Date().timeIntervalSince1970
    )
    LMAssembly.LMInstantiator.mtxChinesePhraseLearningGeneration.value &+= 1
    prepareBasicComposition(sequence: "dk ru4")
    #expect(testSession.state.displayedText == "科際")

    // 減重：清掉「科際」在全域與目前 App 的紀錄。
    testSession.switchState(testHandler.generateStateOfCandidates())
    let nerfIndex = try #require(testSession.state.candidates.firstIndex { $0.value == "科際" })
    testSession.candidatePairManipulated(at: nerfIndex, action: .toNerf)
    #expect(db.chinesePhraseUsages(reading: reading, scope: "").isEmpty)
    #expect(db.chinesePhraseUsages(reading: reading, scope: appScope).isEmpty)

    // 加重：記為一次手動選字（全域＋目前 App）。
    #expect(testSession.state.type == .ofCandidates)
    let boostIndex = try #require(testSession.state.candidates.firstIndex { $0.value == "科技" })
    testSession.candidatePairManipulated(at: boostIndex, action: .toBoost)
    #expect(db.chinesePhraseUsages(reading: reading, scope: "").map(\.value) == ["科技"])
    #expect(db.chinesePhraseUsages(reading: reading, scope: appScope).map(\.value) == ["科技"])
  }

  /// 準備候選窗右鍵選單的長期學習測試環境：POM 開關開啟、記憶體學習資料庫、備份使用者詞語檔；
  /// 回傳還原函式（還原客體 bundle id、輸入模式偏好、POM 開關與學習資料庫）。
  private func prepareLongTermLearningEnvironment() -> () -> () {
    let originalPOMSwitch = testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel
    let originalInputMode = PrefMgr.shared.mostRecentInputMode
    let originalBundleID = testSession.clientBundleIdentifier
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true // 長期學習跟隨此開關。
    LMMgr.syncLMPrefs()
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    let restorePhrases = backupUserPhrases()
    return { [self] in
      testSession.switchState(.ofAbortion())
      testHandler.clear()
      restorePhrases()
      testSession.clientBundleIdentifier = originalBundleID
      PrefMgr.shared.mostRecentInputMode = originalInputMode
      LMAssembly.LMInstantiator.closeLearningDatabase()
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = originalPOMSwitch
      LMMgr.syncLMPrefs()
    }
  }

  /// F-15：系統驗證對話框（`com.apple.SecurityAgent`）內不記錄任何學習資料，候選窗右鍵「加重」也不例外；
  /// 對照組：回到一般 App 後同樣的加重照常記為一次手動選字。
  @Test
  func test_CandidateContextMenu_BoostInsideAuthenticationDialogRecordsNothing() throws {
    let restoreEnvironment = prepareLongTermLearningEnvironment()
    defer { restoreEnvironment() }
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    let appScope = testSession.clientBundleIdentifier
    #expect(!appScope.isEmpty)
    let securityAgent = "com.apple.SecurityAgent"
    let reading = "ㄎㄜ-ㄐㄧˋ"
    prepareBasicComposition(sequence: "dk ru4")
    testSession.switchState(testHandler.generateStateOfCandidates())
    var boostIndex = try #require(testSession.state.candidates.firstIndex { $0.value == "科技" })

    testSession.clientBundleIdentifier = securityAgent
    testSession.candidatePairManipulated(at: boostIndex, action: .toBoost)
    #expect(db.chinesePhraseUsages(reading: reading, scope: "").isEmpty)
    #expect(db.chinesePhraseUsages(reading: reading, scope: appScope).isEmpty)

    // 對照組：同樣的加重在一般 App 內照常記錄（全域＋目前 App）。
    testSession.clientBundleIdentifier = appScope
    #expect(testSession.state.type == .ofCandidates)
    boostIndex = try #require(testSession.state.candidates.firstIndex { $0.value == "科技" })
    testSession.candidatePairManipulated(at: boostIndex, action: .toBoost)
    #expect(db.chinesePhraseUsages(reading: reading, scope: "").map(\.value) == ["科技"])
    #expect(db.chinesePhraseUsages(reading: reading, scope: appScope).map(\.value) == ["科技"])
  }

  /// F-15：簡繁模式共用同一個學習資料庫，所以候選窗右鍵「減重」在繁體模式減重「樹」時，
  /// 簡體模式學過的「树」也一併清掉（所有範圍）；同讀音的其他字詞不受影響。
  /// 比照既有減重對使用者詞語與 POM 兩種寫法（`valueReversed`）都處理。
  @Test
  func test_CandidateContextMenu_NerfForgetsBothScripts() throws {
    let restoreEnvironment = prepareLongTermLearningEnvironment()
    defer { restoreEnvironment() }
    // `ChineseConverter.crossConvert` 依目前輸入模式決定轉換方向；單元測試預設沒有輸入模式，需明確指定繁體。
    PrefMgr.shared.mostRecentInputMode = Shared.InputMode.imeModeCHT.rawValue
    #expect(ChineseConverter.crossConvert("樹") == "树") // 這組字詞確實會互相轉換。
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    let appScope = testSession.clientBundleIdentifier
    #expect(!appScope.isEmpty)
    let reading = "ㄕㄨˋ"
    let now = Date().timeIntervalSince1970
    db.recordChinesePhraseSelection(reading: reading, value: "樹", scopes: ["", appScope], now: now)
    db.recordChinesePhraseSelection(
      reading: reading, value: "树", scopes: ["", appScope, "com.example.other"], now: now
    )
    db.recordChinesePhraseSelection(reading: reading, value: "數", scopes: [""], now: now)
    LMAssembly.LMInstantiator.mtxChinesePhraseLearningGeneration.value &+= 1
    prepareBasicComposition(sequence: "gj4")
    testSession.switchState(testHandler.generateStateOfCandidates())
    let nerfIndex = try #require(testSession.state.candidates.firstIndex { $0.value == "樹" })
    testSession.candidatePairManipulated(at: nerfIndex, action: .toNerf)
    // 繁、簡兩種寫法在全域與各 App 範圍的紀錄都被清掉；同讀音的「數」留著。
    #expect(db.chinesePhraseUsages(reading: reading, scope: "").map(\.value) == ["數"])
    #expect(db.chinesePhraseUsages(reading: reading, scope: appScope).isEmpty)
    #expect(db.chinesePhraseUsages(reading: reading, scope: "com.example.other").isEmpty)
  }
}
