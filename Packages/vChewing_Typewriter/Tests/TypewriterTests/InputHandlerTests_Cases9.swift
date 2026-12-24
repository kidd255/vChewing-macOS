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

@testable import Typewriter

// MARK: - 注音提示框（字母緩衝區的「現在補上聲調會怎麼唸」提示）

extension InputHandlerTests {
  /// 在 B（游標後方替代文字預覽）的環境之上，確保注音提示框偏好為開啟；回傳還原 closure。
  func prepareSpellingHintEnvironment() -> () -> () {
    guard let testHandler else { return {} }
    let restoreBase = prepareAlternativesEnvironment()
    let originalSpellingHint = testHandler.prefs.spellingHintEnabled
    testHandler.prefs.spellingHintEnabled = true
    return {
      testHandler.prefs.spellingHintEnabled = originalSpellingHint
      restoreBase()
    }
  }

  /// IH901：偏好開啟、字母緩衝區非空時，tooltip 尾端會追加一個空白與規格算出的注音讀音。
  @Test
  func test_IH901_SpellingHintAppendedWhenPreferenceOn() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareSpellingHintEnvironment()
    defer { restore() }
    typeSentence("rup")
    #expect(testHandler.mixedAlphanumericalBuffer == "rup")
    #expect(testSession.state.tooltip == "rup ㄐㄧㄣ")
  }

  /// IH902：偏好關閉時，tooltip 應與未實作本功能之前的行為完全一致（純緩衝區原文，不含任何注音讀音）。
  /// 若 hook 誤判、無視偏好開關，此處會偵測到多出的「 ㄐㄧㄣ」而失敗。
  @Test
  func test_IH902_SpellingHintRespectsPreferenceOff() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareSpellingHintEnvironment()
    defer { restore() }
    testHandler.prefs.spellingHintEnabled = false
    typeSentence("rup")
    #expect(testHandler.mixedAlphanumericalBuffer == "rup")
    #expect(testSession.state.tooltip == "rup")
  }

  /// IH903：自動完成同時啟用時，tooltip 應同時含有「前綴▸後綴」與注音提示兩段內容。
  @Test
  func test_IH903_CoexistsWithAutoCompletion() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    let originalSpellingHint = testHandler.prefs.spellingHintEnabled
    testHandler.prefs.spellingHintEnabled = true
    defer { testHandler.prefs.spellingHintEnabled = originalSpellingHint }
    typeSentence("rup")
    let suggestion = try #require(testSession.state.data.autoCompletion)
    #expect(suggestion.kind == .letters)
    #expect(testSession.state.tooltip == "rup▸" + suggestion.suffix + " ㄐㄧㄣ")
  }

  /// IH904：字母緩衝區為空時，直接呼叫 hook 不應對既有 tooltip 做任何追加。
  @Test
  func test_IH904_EmptyBufferAppendsNothing() throws {
    guard let testHandler else {
      Issue.record("Test handler is nil.")
      return
    }
    let restore = prepareSpellingHintEnvironment()
    defer { restore() }
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    var state = IMEState.ofInputting(displayTextSegments: ["測試"], cursor: 2)
    state.tooltip = ""
    testHandler.decorateWithSpellingHint(&state)
    #expect(state.tooltip.isEmpty)
  }

  /// IH905：前置條件（偏好、混輸模式、緩衝區非空）任一不成立時，`isSpellingHintAvailable` 應為 false。
  @Test
  func test_IH905_AvailabilityGuards() throws {
    guard let testHandler else {
      Issue.record("Test handler is nil.")
      return
    }
    let restore = prepareSpellingHintEnvironment()
    defer { restore() }
    typeSentence("rup")
    #expect(testHandler.isSpellingHintAvailable)
    testHandler.prefs.spellingHintEnabled = false
    #expect(!testHandler.isSpellingHintAvailable)
    testHandler.prefs.spellingHintEnabled = true
    #expect(testHandler.isSpellingHintAvailable)
    let originalMixed = testHandler.prefs.mixedAlphanumericalEnabled
    testHandler.prefs.mixedAlphanumericalEnabled = false
    #expect(!testHandler.isSpellingHintAvailable)
    testHandler.prefs.mixedAlphanumericalEnabled = originalMixed
  }
}
