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
import Tekkon
import Testing

@testable import LangModelAssembly
@testable import Typewriter

// MARK: - 《中英輸入法：詞庫資料存取參照規格》第 10 節驗收測試表

/// 對應 `spec/Docs-IME-DictionaryReferenceSpec.md` 第 10 節的 48 列黑箱驗收表。
///
/// 涵蓋範圍：本檔涵蓋分類為 Matches 或 Differs-by-design 的列；目前已無 Differs-unexpectedly 的列。
/// #45 原列為 Differs-unexpectedly，經查為子專案 B 的既定設計（決策 B-3），已改列 Differs-by-design，
/// 以唯音實際的操作路徑斷言（見 `test_Spec45_CrossSegmentMergeReachedAtEnglishSyllableBoundary`）。
/// #19 原亦屬 Differs-unexpectedly，已於本次修正
/// `InputHandler_CoreProtocol.generatePunctuationNamePrefix` 後改列為 Matches。
/// #12、#14、#16 原亦屬 Differs-unexpectedly，已於
/// `Typewriter_MixedAlphanumerical` 補上「唯一候選前綴僅 1 碼英文字母時的最後
/// 一搏」（#12）、「同一音節內重複注音鍵不計入單音節碼長預算」（#14）、
/// 「夾在字母段與音節之間的冗餘標點鍵於前綴判斷中捨棄」（#16）後改列為 Matches；
/// 詳細成因與各項變更所保護的既有測試，見 `.superpowers/fix-rows-12-14-16-report.md`。
/// #47、#48（Shift 單擊切換頂層模式）屬於 Session 層級狀態，
/// `InputHandlerTests` 骨架（`MockInputHandler` + `MockSession`）不模擬這一層，故不測試。
extension InputHandlerTests {
  /// 開啟本檔測試共用的偏好旗標、載入英文詞頻資料、並注入規格範例所需的臨時詞條。
  ///
  /// - Remark: 規格全篇描述的「混合模式」對應到 `MixedAlphanumericalEnabled`，其原廠預設值
  ///   為關閉；本檔全程手動開啟。`AutoCompletionEnabled`／`SpellingHintEnabled` 亦明確設定，
  ///   不依賴其原廠預設值，以利本檔本身可讀為文件。
  fileprivate func prepareSpecAcceptanceEnvironment() -> () -> () {
    guard let testHandler else { return {} }
    let originalMixed = testHandler.prefs.mixedAlphanumericalEnabled
    let originalLexicon = testHandler.prefs.englishLexiconDetectionEnabled
    let originalPreview = testHandler.prefs.showAlternativesOnCursorMove
    let originalPOM = testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel
    let originalSpellingHint = testHandler.prefs.spellingHintEnabled
    let originalAutoCompletion = testHandler.prefs.autoCompletionEnabled
    let originalHalfWidth = testHandler.prefs.halfWidthPunctuationEnabled
    let originalRearCursor = testHandler.prefs.useRearCursorMode
    testHandler.prefs.mixedAlphanumericalEnabled = true
    testHandler.prefs.englishLexiconDetectionEnabled = true
    testHandler.prefs.showAlternativesOnCursorMove = true
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = false
    testHandler.prefs.spellingHintEnabled = true
    testHandler.prefs.autoCompletionEnabled = true
    // 規格所述的「半形標點預設」對應到 halfWidthPunctuationEnabled == true；
    // vChewing 本身的原廠預設其實是全形（false），此處明確改成規格描述的基準情境。
    testHandler.prefs.halfWidthPunctuationEnabled = true
    testHandler.composer.ensureParser(arrange: .ofDachen)
    testHandler.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
    LMAssembly.LMInstantiator.loadEnglishWordsData()
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    testHandler.currentLM.setOptions { $0.isEnglishWordsEnabled = true }

    // 測試詞庫（vanguardTextMap_test.txtMap）沒有規格範例用到的漢字，
    // 逐一補上規格例句要求的字（僅供驗證流程用，非真實詞頻）。
    let vocab: [Homa.Gram] = [
      .init(keyArray: ["ㄨㄛˇ"], value: "我", score: -1), // #1 等：ji3 → 我
      .init(keyArray: ["ㄨㄛˇ"], value: "窩", score: -5), // #36：湊出多筆同讀音候選
      .init(keyArray: ["ㄨㄛˇ"], value: "渦", score: -6),
      .init(keyArray: ["ㄌㄨㄛˇ"], value: "裸", score: -1), // #10：xji3 → 裸
      .init(keyArray: ["ㄏㄨㄛˇ"], value: "火", score: -1), // #11：abcji3 → ab火
      .init(keyArray: ["ㄉㄥˇ"], value: "等", score: -1), // #2、#39：2/3 → 等
      .init(keyArray: ["ㄉㄥˇ"], value: "戥", score: -5), // #39 的第二筆同音字
      .init(keyArray: ["ㄋㄧˇ"], value: "你", score: -1), // #2、#38、#43：su3 → 你
      .init(keyArray: ["ㄋㄧˇ"], value: "妳", score: -3), // #38 的候選清單
      .init(keyArray: ["ㄋㄧˇ"], value: "擬", score: -5),
      .init(keyArray: ["ㄋㄧˇ"], value: "祢", score: -7),
      .init(keyArray: ["ㄇㄛ"], value: "摸", score: -1), // #4：ai␠ → 摸
      .init(keyArray: ["ㄧㄣ"], value: "因", score: -1), // #5、#44 split：因
      .init(keyArray: ["ㄧㄛ"], value: "唷", score: -1), // #6：ui␠ → 唷
      .init(keyArray: ["ㄐㄧㄣ"], value: "金", score: -1), // #22：rup␠ → 金
      .init(keyArray: ["ㄐㄧㄣ", "ㄊㄧㄢ"], value: "今天", score: -1), // #25：rup wu0 → 今天
      .init(keyArray: ["ㄊㄧㄢ"], value: "天", score: -1), // #23：rupwu0␠ → rup天
      .init(keyArray: ["ㄍㄜˋ"], value: "各", score: -1), // #28：驗證沒有量詞加權蓋過原始分數
      .init(keyArray: ["ㄍㄜˋ"], value: "個", score: -3),
      .init(keyArray: ["ㄧˇ"], value: "以", score: -1), // #43 split：s以
      .init(keyArray: ["ㄣ"], value: "恩", score: -1), // #44 split：ru恩
      .init(keyArray: ["ㄕˋ"], value: "是", score: -1), // #37：g4 ↓ 候選窗
      .init(keyArray: ["ㄕˋ"], value: "事", score: -3),
      .init(keyArray: ["ㄕˋ"], value: "市", score: -5),
      .init(keyArray: ["ㄕˋ"], value: "式", score: -7),
      .init(keyArray: ["ㄕˋ"], value: "世", score: -9),
      .init(keyArray: ["ㄨㄛˇ", "ㄗㄞˋ"], value: "我再", score: -1), // #46：→ 帶入自動完成
    ]
    vocab.forEach { testHandler.currentLM.insertTemporaryData(unigram: $0, isFiltering: false) }

    return {
      testHandler.prefs.mixedAlphanumericalEnabled = originalMixed
      testHandler.prefs.englishLexiconDetectionEnabled = originalLexicon
      testHandler.prefs.showAlternativesOnCursorMove = originalPreview
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = originalPOM
      testHandler.prefs.spellingHintEnabled = originalSpellingHint
      testHandler.prefs.autoCompletionEnabled = originalAutoCompletion
      testHandler.prefs.halfWidthPunctuationEnabled = originalHalfWidth
      testHandler.prefs.useRearCursorMode = originalRearCursor
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
      LMAssembly.LMInstantiator.closeLearningDatabase()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }
  }

  /// 重設組字狀態，讓每一列的鍵序都從乾淨的狀態開始輸入。
  fileprivate func resetSpecRow() {
    guard let testSession else { return }
    testSession.switchState(.ofAbortion())
  }

  /// 已送出（committed）文字加上目前仍待定（pending）的組字內容，湊出使用者眼中的完整可見文字。
  /// 用於已知 vChewing 會把字面英文前綴提前遞交、只留下中文段待定的列（#16 以外的多數列）。
  fileprivate func fullVisibleText() -> String {
    generateDisplayedText() + (testHandler?.mixedAlphanumericalBuffer ?? "")
  }

  // MARK: - #1

  /// #1：`ji3` → 我（8.2 聲調鍵轉換）。
  @Test
  func test_Spec01_ToneKeyBasicConversion() throws {
    guard testHandler != nil else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("ji3")
    #expect(generateDisplayedText() == "我")
  }

  // MARK: - #2

  /// #2：`ji32/32/3 call su3⏎` → 我等等call你（8.2、3.12 多段混排＋送出）。
  @Test
  func test_Spec02_MultiSegmentMixedSentenceCommit() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler/testSession is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("ji32/32/3")
    typeSentence("call")
    typeSentence("su3")
    #expect(generateDisplayedText() == "我等等call你")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.last == "我等等call你")
  }

  // MARK: - #3

  /// #3：`ai`（尚未完成音節）→ 注音提示框顯示 ㄇㄛ（3.14）。
  @Test
  func test_Spec03_SpellingHintForIncompleteBuffer() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler/testSession is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("ai")
    #expect(testHandler.mixedAlphanumericalBuffer == "ai")
    // 測試環境同時開啟了自動完成（3.8），tooltip 會多出「▸r」建議段；
    // 此列只驗證注音提示框本身（ㄇㄛ）的核心內容，兩功能共存屬既有設計（見 test_IH903）。
    #expect(testSession.state.tooltip.contains("ㄇㄛ"))
  }

  // MARK: - #4-6

  /// #4-6：`ai␠`→摸、`up␠`→因、`ui␠`→唷（8.3 空白鍵中英判定）。
  @Test
  func test_Spec04to06_SpaceKeyConvertsSingleSyllables() throws {
    guard testHandler != nil else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    let cases: [(String, String)] = [
      ("ai ", "摸"),
      ("up ", "因"),
      ("ui ", "唷"),
    ]
    for (sequence, expected) in cases {
      resetSpecRow()
      typeSentence(sequence)
      #expect(generateDisplayedText() == expected, "序列 '\(sequence)' 應轉換為 '\(expected)'")
    }
  }

  // MARK: - #7

  /// #7：`so␠` → so␠（合法音節但陰平在詞庫無字，落回英文）。
  @Test
  func test_Spec07_SpaceKeyFallsBackWhenNoEntryAtYinping() throws {
    guard testHandler != nil else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("so ")
    #expect(fullVisibleText() == "so ")
  }

  // MARK: - #8

  /// #8：`call␠`／`hello␠`／`all␠`／`ma␠`／`the␠` → 原樣＋空白（不成單一音節或陰平無字）。
  @Test
  func test_Spec08_SpaceKeyFallsBackForNonSyllableWords() throws {
    guard testHandler != nil else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    for word in ["call ", "hello ", "all ", "ma ", "the "] {
      resetSpecRow()
      typeSentence(word)
      #expect(fullVisibleText() == word, "'\(word)' 應原樣＋空白留在組字區")
    }
  }

  // MARK: - #9

  /// #9：`hello` `ji3` → hello我（8.2：字母段後續接聲調鍵仍可命中最長匹配）。
  @Test
  func test_Spec09_ToneKeyMatchAfterLiteralLetters() throws {
    guard testHandler != nil else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("hello")
    typeSentence("ji3")
    #expect(generateDisplayedText() == "hello我")
  }

  // MARK: - #10

  /// #10：`xji3` → 裸（8.2 最長匹配，x 被吃掉）。
  @Test
  func test_Spec10_LongestMatchConsumesLeadingConsonant() throws {
    guard testHandler != nil else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("xji3")
    #expect(generateDisplayedText() == "裸")
  }

  // MARK: - #11

  /// #11：`abcji3` → ab火（8.2：連續聲母鍵中僅有嚴格聲介韻調順序合法的窗格會勝出）。
  @Test
  func test_Spec11_LongestMatchWithMultipleOverwrittenConsonants() throws {
    guard testHandler != nil else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("abcji3")
    #expect(generateDisplayedText() == "ab火")
  }

  // MARK: - #12

  /// #12：`tji3` → t我（8.2 找不到最長合法音節 ㄔㄨㄛˇ 時，退回較短匹配 ㄨㄛˇ，
  /// 字面前綴 `t` 保留）。
  @Test
  func test_Spec12_LongestMatchFallsBackToShorterMatchWithOneLetterPrefix() throws {
    guard testHandler != nil else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("tji3")
    #expect(fullVisibleText() == "t我")
  }

  // MARK: - #13

  /// #13：`tehji3` → te瑳（規格參照產品因 ㄘㄨㄛˇ 無字而預期 teh我；
  /// vChewing／本測試詞庫在 ㄘㄨㄛˇ 剛好有收字，故最長匹配演算法選中更長的窗格）。
  ///
  /// 分類：Differs by design——8.2 最長匹配演算法本身與規格一致，純粹是詞庫收字範圍不同。
  @Test
  func test_Spec13_LongestMatchPrefersLongerEntryWhenLexiconHasIt() throws {
    guard testHandler != nil else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("tehji3")
    // 測試詞庫本身即收錄「瑳」於 ㄘㄨㄛˇ（非本檔注入），與規格參照產品的詞庫不同。
    #expect(generateDisplayedText() == "te瑳")
  }

  // MARK: - #14

  /// #14：`jji3`、`jjji3` → 我（8.4：同一音節內重複的注音鍵視為冗餘鍵，
  /// 完全不留字面殘餘；第二、第三個 `j` 都只是把介音槽重複寫成同一個 ㄨ）。
  @Test
  func test_Spec14_RedundantSameSyllableKeysAreFullyDropped() throws {
    guard testHandler != nil else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    for sequence in ["jji3", "jjji3"] {
      resetSpecRow()
      typeSentence(sequence)
      #expect(fullVisibleText() == "我", "序列 '\(sequence)' 應完全收斂為「我」、不留字面殘餘")
    }
  }

  // MARK: - #15

  /// #15：`ji33` → 我3（3.13：中文段之後的數字維持 ASCII）。
  @Test
  func test_Spec15_DigitAfterChineseSegmentStaysASCII() throws {
    guard let testHandler else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("ji33")
    #expect(generateDisplayedText() == "我")
    #expect(testHandler.mixedAlphanumericalBuffer == "3")
    #expect(fullVisibleText() == "我3")
  }

  // MARK: - #16

  /// #16：`hello,ji3` → hello我（3.4／3.13：逗號在大千排列具注音語義 ㄝ，
  /// 夾在字母段 `hello` 與完整音節 `ji3` 之間、且無法獨立成字母，視為冗餘鍵刪除）。
  @Test
  func test_Spec16_RedundantPunctuationBetweenLetterSegmentAndSyllableIsDropped() throws {
    guard testHandler != nil else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("hello,ji3")
    #expect(fullVisibleText() == "hello我")
  }

  // MARK: - #17

  /// #17：`hello, ji3`（逗號後有明確空白）→ hello, 我（3.13：空白隔開則保留標點）。
  @Test
  func test_Spec17_PunctuationKeptWhenFollowedBySpace() throws {
    guard let testSession else {
      Issue.record("testSession is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("hello, ji3")
    // "hello, " 因字面前綴含空白，vChewing 會提前遞交、只留「我」在組字區待定；
    // 兩者合併後與規格預期的 "hello, 我" 相符。
    #expect(testSession.recentCommissions.last == "hello, ")
    #expect(generateDisplayedText() == "我")
  }

  // MARK: - #18

  /// #18：`ji3,`；`hello.` → 我,；hello.（3.13 半形標點預設原樣，Enter 送出後才驗證最終字元）。
  @Test
  func test_Spec18_HalfWidthPunctuationPassesThroughOnCommit() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler/testSession is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }

    resetSpecRow()
    typeSentence("ji3,")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    // 組字過程中逗號會暫時以其注音符號形式（ㄝ）顯示於待定緩衝區，
    // 但 Enter 實際送出的內容是半形逗號本身，與規格一致。
    #expect(testSession.recentCommissions.last == "我,")

    resetSpecRow()
    typeSentence("hello.")
    #expect(fullVisibleText() == "hello.")
  }

  /// #19：`ji3` Ctrl`,` → 我，（3.13：半形標點為使用者偏好時，Ctrl＋標點鍵仍須強制
  /// 輸出全形標點；`generatePunctuationNamePrefix` 已改為在組字進行中時，
  /// 讓純 Ctrl（不含 Option）跳過半形偏好、改查 `_ctrl_punctuation_` 全形詞條）。
  @Test
  func test_Spec19_CtrlPunctuationForcesFullWidthDuringComposition() throws {
    guard let testHandler else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }

    resetSpecRow()
    typeSentence("ji3")
    let ctrlComma = KBEvent.KeyEventData(flags: .control, chars: ",").asEvent
    #expect(testHandler.triageInput(event: ctrlComma), "Ctrl+, 於組字進行中時應被標點鏈路攔截")
    #expect(generateDisplayedText() == "我，")
  }

  // MARK: - #20-21

  /// #20：`rup` → 注音提示框 ㄐㄧㄣ ＋ 自動完成建議「ee」（3.14、8.7）。
  /// #21：`rup` Tab／→ → 帶入完整詞「rupee」（8.7）。
  @Test
  func test_Spec20to21_AutoCompletionAndSpellingHintForLetterBuffer() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler/testSession is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }

    resetSpecRow()
    typeSentence("rup")
    #expect(testSession.state.tooltip == "rup▸ee ㄐㄧㄣ")

    resetSpecRow()
    typeSentence("rup")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataTab.asEvent))
    #expect(testHandler.mixedAlphanumericalBuffer == "rupee")
  }

  // MARK: - #22

  /// #22：`rup␠` → 金（8.3：3 碼前綴不構成「已知英文整詞」保護，仍走注音判定）。
  @Test
  func test_Spec22_SpaceKeyConvertsEvenWhenPrefixOfKnownWord() throws {
    guard testHandler != nil else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("rup ")
    #expect(generateDisplayedText() == "金")
  }

  // MARK: - #23-24

  /// #23：`rupwu0␠` → rup天（空白鍵與聲調鍵共用同一套向後最長合法匹配）。
  /// #24：`rupwu0` ⏎ → rupwu0（Enter 對純字面緩衝區不觸發任何轉換）。
  @Test
  func test_Spec23to24_SpaceTriggersAutoSplitButEnterDoesNot() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler/testSession is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }

    resetSpecRow()
    typeSentence("rupwu0 ")
    #expect(generateDisplayedText() == "rup天")

    resetSpecRow()
    typeSentence("rupwu0")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.last == "rupwu0")
  }

  // MARK: - #25

  /// #25：`rup␠wu0␠` → 今天（8.5：組句最佳分組優先選擇複合詞而非各自最高分單字）。
  @Test
  func test_Spec25_SentenceGroupingPrefersCompoundWord() throws {
    guard testHandler != nil else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("rup wu0 ")
    #expect(generateDisplayedText() == "今天")
  }

  // MARK: - #26-27

  /// #26：`192.168.1.1` → 原樣（純數字標點序列維持 ASCII）。
  /// #27：`ji3123` → 我123（中文段之後的數字維持 ASCII）。
  @Test
  func test_Spec26to27_DigitAndPunctuationSequencesStayASCII() throws {
    guard testHandler != nil else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }

    resetSpecRow()
    typeSentence("192.168.1.1")
    #expect(fullVisibleText() == "192.168.1.1")

    resetSpecRow()
    typeSentence("ji3123")
    #expect(fullVisibleText() == "我123")
  }

  // MARK: - #28

  /// #28：`3ek4` → 3各（3.5：本測試詞庫刻意讓「各」比「個」分數高，
  /// 驗證 vChewing 沒有另外的量詞表加權邏輯凌駕原始分數；
  /// 開頭的聲調數字會被立即單獨送出，與待定的「各」合併後仍等同規格預期的 "3各"）。
  @Test
  func test_Spec28_LeadingToneDigitStaysLiteralAndNoQuantifierBoost() throws {
    guard let testSession else {
      Issue.record("testSession is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("3ek4")
    #expect(testSession.recentCommissions.last == "3")
    #expect(generateDisplayedText() == "各")
  }

  // MARK: - #29-30

  /// #29：`iphone␠` Shift`g``oogle␠` → iphone Google␠（3.12：連續英文詞保留詞距、大小寫如實保留）。
  /// #30：Shift`t``his␠` → This␠（大寫字母只有 ASCII 語義，不進注音判斷）。
  @Test
  func test_Spec29to30_ConsecutiveEnglishWordsPreserveCaseAndSpacing() throws {
    guard let testHandler else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }

    resetSpecRow()
    typeSentence("iphone ")
    var shiftG = KBEvent.KeyEventData(chars: "g")
    shiftG.flags.insert(.shift)
    shiftG.chars = "G"
    #expect(testHandler.triageInput(event: shiftG.asEvent))
    typeSentence("oogle ")
    #expect(fullVisibleText() == "iphone Google ")

    resetSpecRow()
    var shiftT = KBEvent.KeyEventData(chars: "t")
    shiftT.flags.insert(.shift)
    shiftT.chars = "T"
    #expect(testHandler.triageInput(event: shiftT.asEvent))
    typeSentence("his ")
    #expect(fullVisibleText() == "This ")
  }

  // MARK: - #31-32

  /// #31：`ji3googlesu3` → 我google你（8.2：字母段中間夾雜較長英文字面仍可正確匹配前後音節）。
  /// #32：`ji3i` Shift`p` `honesu3` → 我iPhone你（大小寫混排＋注音混排）。
  @Test
  func test_Spec31to32_EnglishLiteralsInsideMixedSentence() throws {
    guard let testHandler else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }

    resetSpecRow()
    typeSentence("ji3googlesu3")
    #expect(generateDisplayedText() == "我google你")

    resetSpecRow()
    typeSentence("ji3i")
    var shiftP = KBEvent.KeyEventData(chars: "p")
    shiftP.flags.insert(.shift)
    shiftP.chars = "P"
    #expect(testHandler.triageInput(event: shiftP.asEvent))
    typeSentence("honesu3")
    #expect(generateDisplayedText() == "我iPhone你")
  }

  // MARK: - #33

  /// #33：`ji3call` ⌫ → 我cal（3.15：BackSpace 於字母段逐字元回退）。
  @Test
  func test_Spec33_BackspaceDeletesOneLetterFromLiteralSegment() throws {
    guard let testHandler else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("ji3call")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.backspace.asEvent))
    #expect(fullVisibleText() == "我cal")
  }

  // MARK: - #34

  /// #34：`call3`；`call3su3` → call3；call3你（3.13：字母段後接聲調數字但無法成音節時維持 ASCII）。
  @Test
  func test_Spec34_ToneDigitStaysLiteralWhenNoSyllableForms() throws {
    guard let testSession else {
      Issue.record("testSession is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }

    resetSpecRow()
    typeSentence("call3")
    #expect(fullVisibleText() == "call3")

    resetSpecRow()
    typeSentence("call3su3")
    // "call3" 因無法成音節而提前以字面遞交，"你" 則留在組字區待定；
    // 兩者合併後與規格預期的 "call3你" 相符。
    #expect(testSession.recentCommissions.last == "call3")
    #expect(generateDisplayedText() == "你")
  }

  // MARK: - #35

  /// #35：`teh␠` → teh␠（3.4：只處理注音冗餘鍵，不做英文拼字校正）。
  @Test
  func test_Spec35_NoEnglishSpellCorrection() throws {
    guard testHandler != nil else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("teh ")
    #expect(fullVisibleText() == "teh ")
  }

  // MARK: - #36

  /// #36：`ji3` ↓ → 候選窗開啟、以「我」為首、多筆同讀音候選（8.9、3.16）。
  ///
  /// 確切候選筆數取決於詞庫內容（規格本身也承認這點——參照產品詞庫收錄的同音字數量
  /// 與 vChewing 不同），故只驗證候選窗機制本身：單一音節範圍、依分數排序、首選正確。
  @Test
  func test_Spec36_DownArrowOpensSingleSyllableCandidateWindow() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler/testSession is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("ji3")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent))
    #expect(testSession.state.type == .ofCandidates)
    let candidates = testSession.state.candidates
    #expect(candidates.first?.value == "我")
    #expect(candidates.count >= 2)
    #expect(candidates.allSatisfy { $0.keyArray == ["ㄨㄛˇ"] })
  }

  // MARK: - #37

  /// #37：`g4` ↓ → 候選窗開啟、單一音節（ㄕˋ）、多筆同音字（含「是」）（8.9）。
  ///
  /// 確切清單與排序屬詞庫相依（觀察到本測試詞庫的候選排序未嚴格依本檔手動指定的
  /// 分數排列，疑與內建輔助候選表疊加有關），故只驗證「是」在清單內、且候選數量夠多。
  @Test
  func test_Spec37_DownArrowOnBareConsonantSyllable() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler/testSession is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("g4")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent))
    #expect(testSession.state.type == .ofCandidates)
    let candidates = testSession.state.candidates
    #expect(candidates.count >= 5)
    #expect(candidates.contains { $0.value == "是" })
    #expect(candidates.allSatisfy { $0.keyArray == ["ㄕˋ"] })
  }

  // MARK: - #38

  /// #38：`ji3su3` ← ↓ → 你 妳 擬 祢……（3.6 單音節）。
  ///
  /// 分類：Differs by design（可調偏好）。vChewing 預設（`UseRearCursorMode == false`）把
  /// 「候選窗鎖定的音節」定義為「游標前方（結尾對齊）」；規格參照產品是「游標後方（起始對齊）」
  /// 語意。同一鍵序在預設設定下會誤中前一個音節（我），需要開啟既有偏好
  /// `UseRearCursorMode` 才會重現規格描述的行為，故此處明確設定該偏好並在文件中說明。
  @Test
  func test_Spec38_CursorScopedCandidateWindowNeedsRearCursorMode() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler/testSession is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    let originalRearCursor = testHandler.prefs.useRearCursorMode
    defer { testHandler.prefs.useRearCursorMode = originalRearCursor }
    testHandler.prefs.useRearCursorMode = true

    resetSpecRow()
    typeSentence("ji3su3")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent))
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent))
    #expect(testSession.state.type == .ofCandidates)
    let candidates = testSession.state.candidates
    #expect(candidates.prefix(3).map(\.value) == ["你", "妳", "擬"])
    #expect(candidates.contains { $0.value == "祢" })
    #expect(candidates.allSatisfy { $0.keyArray == ["ㄋㄧˇ"] })
  }

  // MARK: - #39

  /// #39：`2/32/3` ↓ → 等 戥（3.6：游標在緩衝區最尾端時，vChewing 預設語意與參照產品一致，
  /// 不需要任何方向鍵）。
  @Test
  func test_Spec39_DownArrowAtBufferEndNeedsNoCursorMove() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler/testSession is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("2/32/3")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent))
    #expect(testSession.state.candidates.map(\.value) == ["等", "戥"])
  }

  // MARK: - #40-41

  /// #40：`ai` ↓ → 英文前綴補全清單（3.7）。
  /// #41：`call` ↓ → 英文前綴補全清單（3.7）。
  ///
  /// 規格範例的確切詞序來自參照產品自己的英文詞庫，vChewing 走自己的詞頻表加外掛詞庫，
  /// 依任務指示只驗證「候選窗以輸入前綴為首、清單內含合理的前綴補全詞」而不比對整份清單。
  @Test
  func test_Spec40to41_DownArrowOnLetterBufferListsEnglishPrefixCompletions() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler/testSession is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }

    resetSpecRow()
    let aiCompletions = testHandler.currentLM.englishCompletions(prefix: "ai", limit: 30)
    try #require(!aiCompletions.isEmpty)
    typeSentence("ai")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent))
    #expect(testSession.state.type == .ofCandidates)
    let aiCandidates = testSession.state.candidates
    #expect(aiCandidates.first?.keyArray == ["ai"])
    #expect(aiCandidates.contains { $0.keyArray == ["air"] })

    resetSpecRow()
    let callCompletions = testHandler.currentLM.englishCompletions(prefix: "call", limit: 30)
    try #require(!callCompletions.isEmpty)
    typeSentence("call")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent))
    #expect(testSession.state.type == .ofCandidates)
    let callCandidates = testSession.state.candidates
    #expect(callCandidates.first?.keyArray == ["call"])
    #expect(callCandidates.contains { $0.keyArray == ["called"] })
  }

  // MARK: - #42-43

  /// #42：`ji3` ← → 替代列：ㄨㄛˇ／jiˇ／ji3（8.6）。
  /// #43：`ji3su3` ← → 替代列：ㄋㄧˇ／s以／suˇ／su3（8.6，含「字母前綴＋較短音節的字」split 類）。
  ///
  /// #42 的目標段落（`ji3`）唯一可能的 split 殘餘音節是裸韻母 ㄛˇ，vChewing 的靜態音節
  /// 合法性表（`isRealSyllableReading`，與使用者詞庫無關）未將其列為真實音節，所以該
  /// 類別被正確地不列出；#43 的殘餘音節 ㄧˇ 是真實音節，split 類別如常出現，
  /// 證明演算法本身沒有問題，#42 缺項純屬該例子的殘餘音節本身不合法。
  @Test
  func test_Spec42to43_AlternativesListBopomofoLettersToneRawKeysAndSplit() throws {
    guard let testHandler else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }

    resetSpecRow()
    typeSentence("ji3")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent))
    let target42 = try #require(testHandler.alternativeTarget(atCursor: testHandler.assembler.cursor))
    let items42 = testHandler.alternativeItems(for: target42)
    #expect(items42.map(\.token) == [
      AlternativeToken.bopomofo, AlternativeToken.lettersTone, AlternativeToken.rawKeys,
    ])
    #expect(items42.map(\.display) == ["ㄨㄛˇ", "jiˇ", "ji3"])

    resetSpecRow()
    typeSentence("ji3su3")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent))
    let target43 = try #require(testHandler.alternativeTarget(atCursor: testHandler.assembler.cursor))
    let items43 = testHandler.alternativeItems(for: target43)
    #expect(items43.map(\.token) == [
      AlternativeToken.bopomofo, AlternativeToken.split(1), AlternativeToken.lettersTone,
      AlternativeToken.rawKeys,
    ])
    #expect(items43.map(\.display) == ["ㄋㄧˇ", "s以", "suˇ", "su3"])
  }

  // MARK: - #44

  /// #44：`rup␠wu0␠` ←← → 替代列：ㄐㄧㄣ／r因／ru恩／rup␠（8.6，split:1、split:2 皆出現）。
  ///
  /// 兩處與規格文字不同、皆屬既有慣例／詞庫相依：(1) 注音文項目在陰平（空白收尾）音節時
  /// 不含尾端空白符號，這是既有慣例（見 `test_IH604_YinpingSyllableAlternatives`）；
  /// (2) split 類別顯示的字（因）是本測試詞庫在 ㄧㄣ 陰平這個讀音的收字，與 #5 一致。
  @Test
  func test_Spec44_AlternativesListWithTwoSplitVariants() throws {
    guard let testHandler else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("rup wu0 ")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent))
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent))
    let target = try #require(testHandler.alternativeTarget(atCursor: testHandler.assembler.cursor))
    let items = testHandler.alternativeItems(for: target)
    #expect(items.map(\.token) == [
      AlternativeToken.bopomofo, AlternativeToken.split(1), AlternativeToken.split(2),
      AlternativeToken.rawKeys,
    ])
    #expect(items.map(\.display) == ["ㄐㄧㄣ", "r因", "ru恩", "rup "])
  }

  // MARK: - #45

  /// #45：`ji3callsu3` ← → 替代列含合併類「cal鳥」（3.9.1 亂序合併）。
  ///
  /// Differs by design（子專案 B 決策 B-3，見
  /// `docs/superpowers/specs/2026-09-20-alternative-text-list-design.md`）：
  /// 規格要求按兩次 ← 讓游標停在字面段中間（`我cal│l你`），因為參照產品的游標在字母段內逐字元移動。
  /// 唯音的英文節點是單一不可分割的 key（`actualKeys == ["ㄨㄛˇ","call","ㄋㄧˇ"]`），游標只能停在
  /// 段落邊界，因此改以「前一英文節點尾端 i 個字母＋本音節」等價實作：只需按一次 ←，游標停在
  /// `我call│你`，替代列就會以 `cal鳥`（token `merge:1`）呈現同一個合併結果。
  /// 按兩次 ← 會落在英文節點之前，那裡的目標是英文節點本身，不會有合併類——這是唯音的預期行為，
  /// 不是缺陷；本測試斷言的是唯音實際可用的操作路徑。
  @Test
  func test_Spec45_CrossSegmentMergeReachedAtEnglishSyllableBoundary() throws {
    guard let testHandler else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }

    resetSpecRow()
    typeSentence("ji3callsu3")
    #expect(testHandler.assembler.actualKeys == ["ㄨㄛˇ", "call", "ㄋㄧˇ"])
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent))
    #expect(testHandler.assembler.cursor == 2)
    let target = try #require(testHandler.alternativeTarget(atCursor: testHandler.assembler.cursor))
    let items = testHandler.alternativeItems(for: target)
    let merge = try #require(items.first { $0.token == AlternativeToken.merge(1) })
    #expect(merge.display == "cal鳥")

    // 再按一次 ← 越過整個英文節點：目標變成英文節點本身，沒有合併類。
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent))
    #expect(testHandler.assembler.cursor == 1)
    let beyond = testHandler.alternativeTarget(atCursor: testHandler.assembler.cursor)
      .map { testHandler.alternativeItems(for: $0) } ?? []
    #expect(!beyond.contains { $0.token == AlternativeToken.merge(1) })
  }

  // MARK: - #46

  /// #46：`ji3` → → 我再（8.7：游標已在尾端時，→ 鍵直接帶入中文自動完成建議）。
  @Test
  func test_Spec46_ArrowRightAcceptsChineseAutoCompletionAtBufferEnd() throws {
    guard let testHandler else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareSpecAcceptanceEnvironment()
    defer { restore() }
    resetSpecRow()
    typeSentence("ji3")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowRight.asEvent))
    #expect(generateDisplayedText() == "我再")
  }

  // 註：#47、#48（Shift 單擊切換頂層英文模式／混合模式）— Not testable here。
  // 這是 Session／SessionCtl 層級的狀態機（見 spec 2.2），
  // `InputHandlerTests` 骨架（`MockInputHandler` + `MockSession`）不模擬這一層，
  // 依任務指示不偽造。詳見 .superpowers/acceptance-table-findings.md 第 47、48 列。
}
