// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Homa
import HomaSharedTestComponents
import IMKSwift
import OSFrameworkImpl
import Testing

@testable import LangModelAssembly
@testable import MainAssembly4Darwin
@testable import Typewriter

// 本文的單元測試用例從 301 起算。

extension MainAssemblyTests {
  private typealias CandidateManipulatorTask = (
    action: CandidateContextMenuAction, key: NSEvent.KeyEventData, target: String
  )

  private var testCases4CandidateWinowItemManipulators: [CandidateManipulatorTask] {
    [
      (.toBoost, optionCommandEqualEvent, "年終"),
      (.toNerf, optionCommandMinusEvent, "年中"),
      (.toFilter, optionCommandDeleteEventPC, "年中"),
      (.toFilter, optionCommandBackspaceEventPC, "年中"),
      (.toFilter, optionCommandBackspaceEventMacAsDelete, "年中"),
    ]
  }

  // To test: Boost, Nerf, and Filter.
  @Test
  func test301_InputHandler_CandidateFilterShortcuts() throws {
    func prepareBasicState4ThisTest() {
      typeSentenceOrCandidates("su065j/ ") // Nian2 Zhong1.
      #expect(testSession.state.type == .ofInputting)
      #expect(testSession.state.displayedText == "年中") // Default value.
      press(dataArrowDown)
      #expect(testSession.state.type == .ofCandidates)
      #expect(testSession.state.candidates.map(\.value).prefix(2) == ["年中", "年終"])
    }

    func navigateCandidateHighlightToValue(_ target: String) {
      let candidates = testSession.state.candidates
      guard !candidates.isEmpty else { return }
      #expect(candidates.map(\.value).contains(target))
      checkCandidates: for _ in 0 ..< candidates.count {
        guard testSession.state.displayedText != target else { break checkCandidates }
        press(tabEvent)
      }
      #expect(testSession.state.displayedText == target) // Default value.
    }

    func resetUserData() {
      testHandler.currentLM
        .injectTestData(
          userPhrases: { $0.replaceData(textData: "") },
          userFilter: { $0.replaceData(textData: "") },
          userSymbols: { $0.replaceData(textData: "") },
          replacements: { $0.replaceData(textData: "") },
          associates: { $0.replaceData(textData: "") }
        )
      testHandler.currentLM.insertTemporaryData(
        unigram: .init(keyArray: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], current: "年中", probability: -4.329),
        isFiltering: false
      )
    }

    // Initial reset
    resetUserData()

    for (action, eventDef, target) in testCases4CandidateWinowItemManipulators {
      // Reset user data for each iteration to ensure clean state
      resetUserData()
      // Reset state for each iteration
      resetToAbortionAndClear()
      prepareBasicState4ThisTest()
      highlightCandidateToValue(target)
      func getSubLMDataFromMemory() -> String {
        switch action {
        case .toBoost, .toNerf: testHandler.currentLM.lmUserPhrases.strData
        case .toFilter: testHandler.currentLM.lmFiltered.strData
        }
      }
      let backupDataString = getSubLMDataFromMemory()
      press(eventDef)
      #expect(
        backupDataString != getSubLMDataFromMemory(),
        """
        If this assertion fails. First, confirm whether UTSIO (`test011_LMMgr_UnitTestSandboxIO`) fails.
        If fails, investige why LMMgr fails from writing data under its UnitTests mode.
        Maybe both Xcode and Swift Package Manager are barrierd by their Sandboxes regarding file I/O.
        Maybe the user dictionary path for the UniteTest mode of LMMgr and LMAssembly needs change.
        If UTSIO succeeded, then something else must be wrong with the interaction of LMMgr...
        ... or an internal issue in LMMgr.
        """
      )
      switch action {
      case .toBoost:
        #expect(testSession.state.candidates.map(\.value).prefix(2) == ["年終", "年中"])
      case .toNerf:
        #expect(testSession.state.candidates.map(\.value).prefix(2) == ["年終", "年中"])
      case .toFilter:
        #expect(testSession.state.candidates.map(\.value).prefix(1) == ["年終"])
        #expect(testSession.state.candidates.map(\.value).prefix(2) != ["年終", "年中"])
      }
    }
  }

  /// 候選窗操作（加權／降權／濾除）必須對英文節點的候選通用
  /// （注音／英文混合輸入模式；key 為小寫字母串）。
  @Test
  func test302_InputHandler_CandidateManipulators_EnglishNodes() throws {
    testHandler.prefs.mixedAlphanumericalEnabled = true
    testHandler.prefs.englishLexiconDetectionEnabled = true
    LMAssembly.LMInstantiator.loadEnglishWordsData()
    defer {
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.prefs.mixedAlphanumericalEnabled = false
      resetToAbortionAndClear()
    }

    func resetUserData() {
      testHandler.currentLM.injectTestData(
        userPhrases: { $0.replaceData(textData: "") },
        userFilter: { $0.replaceData(textData: "") },
        userSymbols: { $0.replaceData(textData: "") },
        replacements: { $0.replaceData(textData: "") },
        associates: { $0.replaceData(textData: "") }
      )
    }

    let tasks: [CandidateManipulatorTask] = [
      (.toBoost, optionCommandEqualEvent, "IPHONE"),
      (.toNerf, optionCommandMinusEvent, "Iphone"),
      (.toFilter, optionCommandDeleteEventPC, "Iphone"),
    ]

    for (action, eventDef, target) in tasks {
      resetUserData()
      resetToAbortionAndClear()
      // 打英文詞入格（[iphone][空白]），游標移回英文節點後呼出候選窗。
      // 空白鍵必須帶 keyCode（isSpace 依 keyCode 判定）。
      typeSentenceOrCandidates("iphone")
      press(NSEvent.KeyEventData(chars: " ", keyCode: KeyCode.kSpace.rawValue))
      #expect(testSession.state.type == .ofInputting)
      // 刪掉尾端空白節點，使組字區只剩英文節點（高亮預覽比對更精確）。
      press(backspaceEvent)
      #expect(testSession.state.type == .ofInputting)
      press(dataArrowDown)
      #expect(testSession.state.type == .ofCandidates)
      #expect(testSession.state.candidates.map(\.value).contains(target))
      highlightCandidateToValue(target)

      func getSubLMDataFromMemory() -> String {
        switch action {
        case .toBoost, .toNerf: testHandler.currentLM.lmUserPhrases.strData
        case .toFilter: testHandler.currentLM.lmFiltered.strData
        }
      }
      let backupDataString = getSubLMDataFromMemory()
      press(eventDef)
      #expect(
        backupDataString != getSubLMDataFromMemory(),
        "英文候選的 \(action) 操作未寫入資料。"
      )
      // 寫入的詞條必須是「值 key」且 key 為小寫字母串。
      let writtenData = getSubLMDataFromMemory()
      #expect(writtenData.contains("\(target) iphone"), "寫入內容：\(writtenData)")
      switch action {
      case .toBoost:
        #expect(testSession.state.candidates.map(\.value).first == target)
      case .toNerf:
        #expect(testSession.state.candidates.map(\.value).first != target)
      case .toFilter:
        #expect(!testSession.state.candidates.map(\.value).contains(target))
      }
    }
  }

  /// 片語編輯器的儲存路徑（LMMgr 作為 PhraseEditorDelegate）
  /// 必須接受英文詞條並使其即時可查（設定 → 片語編輯 分頁的等價流程）。
  @Test
  func test303_PhraseEditorDelegate_AcceptsEnglishEntries() throws {
    testHandler.prefs.mixedAlphanumericalEnabled = true
    testHandler.prefs.englishLexiconDetectionEnabled = true
    LMAssembly.LMInstantiator.loadEnglishWordsData()
    testHandler.currentLM.setOptions { config in
      config.isEnglishWordsEnabled = true
    }
    let mode = testSession.inputMode
    let backupData = LMMgr.shared.retrieveData(mode: mode, type: .thePhrases)
    defer {
      LMMgr.saveData(mode: mode, type: .thePhrases, data: backupData)
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.prefs.mixedAlphanumericalEnabled = false
    }

    // 模擬片語編輯器的操作：讀出目前內容 → 追加英文詞條 → 存回。
    var edited = LMMgr.shared.retrieveData(mode: mode, type: .thePhrases)
    if let lastChar = edited.last, lastChar != "\n" { edited.append("\n") }
    edited.append("iPadOS ipados -3.0\n")
    LMMgr.saveData(mode: mode, type: .thePhrases, data: edited)
    // saveData 觸發的重載在生產環境為非同步；此處強制同步重載以確保確定性。
    testHandler.currentLM.loadUserPhrasesData(
      path: LMMgr.userDictDataURL(mode: mode, type: .thePhrases).path,
      filterPath: nil,
      async: false
    )

    // 詞條應即時可查（LMI 查詢層）。
    let values = testHandler.currentLM.unigramsFor(keyArray: ["ipados"]).map(\.current)
    #expect(values.contains("iPadOS"), "查得：\(values)")
    #expect(testHandler.currentLM.hasUnigramsForFast(keyArray: ["ipados"]))
  }
}
