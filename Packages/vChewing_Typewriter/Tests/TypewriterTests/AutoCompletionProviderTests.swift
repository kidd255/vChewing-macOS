// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Shared
import Testing

@testable import Typewriter

// MARK: - 自動完成建議器（純函式）

struct AutoCompletionProviderTests {
  @Test
  func test_LetterSuggestion() {
    let plain = AutoCompletionProvider.letterSuggestion(prefix: "rup", word: "rupee", typedForm: "rupee")
    #expect(plain == .init(
      kind: .letters, prefix: "rup", suffix: "ee", replacementKeys: [], replacementValue: "rupee", sourceKeyCount: 0
    ))
    // 前綴含大寫：以小寫比對，後綴取原形的對應段，帶入值＝前綴＋後綴。
    let cased = AutoCompletionProvider.letterSuggestion(prefix: "iPh", word: "iphone", typedForm: "iPhone")
    #expect(cased?.suffix == "one")
    #expect(cased?.replacementValue == "iPhone")
    // 原形長度與 key 不同（異常資料）→ 退回用 key 本身。
    let odd = AutoCompletionProvider.letterSuggestion(prefix: "ru", word: "rupee", typedForm: "Rupee!")
    #expect(odd?.suffix == "pee")
    // 前綴等於詞、詞不以前綴開頭 → nil。
    #expect(AutoCompletionProvider.letterSuggestion(prefix: "call", word: "call", typedForm: "call") == nil)
    #expect(AutoCompletionProvider.letterSuggestion(prefix: "cal", word: "rupee", typedForm: "rupee") == nil)
    #expect(AutoCompletionProvider.letterSuggestion(prefix: "", word: "rupee", typedForm: "rupee") == nil)
  }

  @Test
  func test_EnglishNodeSuggestion() {
    let suggestion = AutoCompletionProvider.englishNodeSuggestion(nodeKey: "call", word: "called", typedForm: "Called")
    #expect(suggestion == .init(
      kind: .englishNode, prefix: "call", suffix: "ed", replacementKeys: ["called"],
      replacementValue: "Called", sourceKeyCount: 1
    ))
    #expect(AutoCompletionProvider.englishNodeSuggestion(nodeKey: "call", word: "call", typedForm: "call") == nil)
  }

  @Test
  func test_ChineseSuggestion() {
    let suggestion = AutoCompletionProvider.chineseSuggestion(
      readings: ["ㄨㄛˇ"], keyArray: ["ㄨㄛˇ", "ㄗㄞˋ"], value: "我再"
    )
    #expect(suggestion == .init(
      kind: .chinese, prefix: "ㄨㄛˇ", suffix: "再", replacementKeys: ["ㄨㄛˇ", "ㄗㄞˋ"],
      replacementValue: "我再", sourceKeyCount: 1
    ))
    // 多音節前綴。
    let longer = AutoCompletionProvider.chineseSuggestion(
      readings: ["ㄨㄛˇ", "ㄗㄞˋ"], keyArray: ["ㄨㄛˇ", "ㄗㄞˋ", "ㄐㄧㄢˋ"], value: "我再見"
    )
    #expect(longer?.suffix == "見")
    #expect(longer?.sourceKeyCount == 2)
    // 值字數 ≠ 讀音數、非超集、等長 → nil。
    #expect(AutoCompletionProvider.chineseSuggestion(readings: ["ㄨㄛˇ"], keyArray: ["ㄨㄛˇ", "ㄗㄞˋ"], value: "我") == nil)
    #expect(AutoCompletionProvider.chineseSuggestion(readings: ["ㄨㄛˇ"], keyArray: ["ㄋㄧˇ", "ㄗㄞˋ"], value: "你再") == nil)
    #expect(AutoCompletionProvider.chineseSuggestion(readings: ["ㄨㄛˇ"], keyArray: ["ㄨㄛˇ"], value: "我") == nil)
  }

  @Test
  func test_IsPureLetters() {
    #expect(AutoCompletionProvider.isPureLetters("rup"))
    #expect(AutoCompletionProvider.isPureLetters("iPh"))
    #expect(!AutoCompletionProvider.isPureLetters("call3"))
    #expect(!AutoCompletionProvider.isPureLetters(""))
    #expect(!AutoCompletionProvider.isPureLetters("ru p"))
  }
}
