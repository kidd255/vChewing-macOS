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

import HomaSharedTestComponents
@testable import LangModelAssembly
@testable import Typewriter

// MARK: - 注音／英數混合輸入：Shift＋符號鍵輸出半形上檔字元

/// 參考規格 §2.2「Shift＋其他鍵不切換模式，只產生大寫或上檔字元」：
/// 混合輸入模式下，Shift＋主鍵盤符號鍵一律輸出鍵帽上檔的半形 ASCII 字元
/// （例如 Shift＋逗號鍵＝`<`），不查 CJK 標點表、也不受「半形標點」偏好影響；
/// 全形標點改由 Ctrl＋標點鍵輸出（§3.13）。純注音模式維持原本行為。
extension InputHandlerTests {
  /// 美式鍵盤上 Shift＋主鍵盤符號鍵的（上檔字元, 基底字元）對照。
  fileprivate static let shiftedSymbolKeys: [(shifted: String, base: String)] = [
    ("<", ","), (">", "."), ("?", "/"), (":", ";"), ("\"", "'"),
    ("{", "["), ("}", "]"), ("|", "\\"), ("_", "-"), ("+", "="),
    ("!", "1"), ("@", "2"), ("#", "3"), ("$", "4"), ("%", "5"),
    ("^", "6"), ("&", "7"), ("*", "8"), ("(", "9"), (")", "0"),
  ]

  /// 開啟混合輸入與大千排列，並補上測試詞庫沒有的「我」。回傳的閉包負責還原。
  fileprivate func prepareShiftPunctuationEnvironment(halfWidthPunctuation: Bool) -> () -> () {
    guard let testHandler else { return {} }
    let originalMixed = testHandler.prefs.mixedAlphanumericalEnabled
    let originalHalfWidth = testHandler.prefs.halfWidthPunctuationEnabled
    let originalPOM = testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel
    testHandler.prefs.mixedAlphanumericalEnabled = true
    testHandler.prefs.halfWidthPunctuationEnabled = halfWidthPunctuation
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = false
    testHandler.composer.ensureParser(arrange: .ofDachen)
    testHandler.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
    testHandler.currentLM.insertTemporaryData(
      unigram: .init(keyArray: ["ㄨㄛˇ"], value: "我", score: -1),
      isFiltering: false
    )
    return {
      testHandler.prefs.mixedAlphanumericalEnabled = originalMixed
      testHandler.prefs.halfWidthPunctuationEnabled = originalHalfWidth
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = originalPOM
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
      testHandler.clear()
    }
  }

  fileprivate func shiftedKeyEvent(_ shifted: String, base: String) -> KBEvent {
    KBEvent.KeyEventData(
      flags: .shift,
      chars: shifted,
      charsSansModifiers: base,
      keyCode: mapKeyCodesANSIForTests[base]
    ).asEvent
  }

  /// 組字區為空時：每個 Shift＋符號鍵都以半形上檔字元送出，與「半形標點」偏好無關。
  @Test
  func test_IH_MixedShiftSymbolKeysEmitShiftedASCIIFromEmptyBuffer() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler/testSession is nil.")
      return
    }
    for halfWidth in [false, true] {
      let restore = prepareShiftPunctuationEnvironment(halfWidthPunctuation: halfWidth)
      defer { restore() }
      for (shifted, base) in Self.shiftedSymbolKeys {
        testSession.switchState(.ofAbortion())
        #expect(testHandler.triageInput(event: shiftedKeyEvent(shifted, base: base)))
        #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
        #expect(
          testSession.recentCommissions.last == shifted,
          "halfWidth=\(halfWidth) Shift+\(base) should commit \(shifted)"
        )
      }
    }
  }

  /// 紅框案例：`ji3` 後按 Shift＋逗號鍵 → 我<（不是「我，」）。
  @Test
  func test_IH_MixedShiftCommaAfterSyllableEmitsLessThan() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler/testSession is nil.")
      return
    }
    for halfWidth in [false, true] {
      let restore = prepareShiftPunctuationEnvironment(halfWidthPunctuation: halfWidth)
      defer { restore() }
      testSession.switchState(.ofAbortion())
      typeSentence("ji3")
      #expect(testHandler.triageInput(event: shiftedKeyEvent("<", base: ",")))
      #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
      #expect(testSession.recentCommissions.last == "我<", "halfWidth=\(halfWidth)")
    }
  }

  /// Shift＋`` ` ``（符號選單鍵）＝ `~`，不開符號選單、也不查全形標點。
  @Test
  func test_IH_MixedShiftBacktickEmitsTilde() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler/testSession is nil.")
      return
    }
    let restore = prepareShiftPunctuationEnvironment(halfWidthPunctuation: false)
    defer { restore() }
    testSession.switchState(.ofAbortion())
    typeSentence("ji3")
    let shiftBacktick = KBEvent.KeyEventData(
      flags: .shift,
      chars: "~",
      charsSansModifiers: "`",
      keyCode: KeyCode.kSymbolMenuPhysicalKeyIntl.rawValue
    ).asEvent
    #expect(testHandler.triageInput(event: shiftBacktick))
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.last == "我~")
  }

  /// 全形標點改由 Ctrl＋標點鍵輸出：「半形標點」關閉時也一樣（開啟時見 #19）。
  @Test
  func test_IH_MixedCtrlCommaEmitsFullWidthCommaWithFullWidthPreference() throws {
    guard let testHandler else {
      Issue.record("testHandler is nil.")
      return
    }
    let restore = prepareShiftPunctuationEnvironment(halfWidthPunctuation: false)
    defer { restore() }
    testSession?.switchState(.ofAbortion())
    typeSentence("ji3")
    let ctrlComma = KBEvent.KeyEventData(flags: .control, chars: ",").asEvent
    #expect(testHandler.triageInput(event: ctrlComma))
    #expect(generateDisplayedText() == "我，")
  }

  /// 純注音模式（混合輸入關閉）維持原本行為：Shift＋逗號鍵查標點表，不輸出 `<`。
  @Test
  func test_IH_PlainBopomofoShiftCommaStillUsesPunctuationTable() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler/testSession is nil.")
      return
    }
    let restore = prepareShiftPunctuationEnvironment(halfWidthPunctuation: false)
    defer { restore() }
    testHandler.prefs.mixedAlphanumericalEnabled = false
    testSession.switchState(.ofAbortion())
    #expect(testHandler.triageInput(event: shiftedKeyEvent("<", base: ",")))
    let displayed = testSession.state.displayedText
    #expect(!displayed.isEmpty)
    #expect(displayed != "<")
  }
}
