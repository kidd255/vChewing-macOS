// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Tekkon
import Testing

@testable import Typewriter

// MARK: - 注音提示框建議器（純函式）

/// 對應規格 §3.14：「取尾端能構成合法音節的最長字母序列，忽略無法納入的鍵」。
struct SpellingHintProviderTests {
  /// 規格範例：rup → ㄐㄧㄣ（大千排列：r=ㄐ 聲、u=ㄧ 介、p=ㄣ 韻，各自落入不同格位）。
  @Test
  func test_SpecExample_Rup() {
    #expect(SpellingHintProvider.spellingHint(forBuffer: "rup", parser: .ofDachen) == "ㄐㄧㄣ")
  }

  /// 規格範例：ai → ㄇㄛ（大千排列：a=ㄇ 聲、i=ㄛ 韻）。
  @Test
  func test_SpecExample_Ai() {
    #expect(SpellingHintProvider.spellingHint(forBuffer: "ai", parser: .ofDachen) == "ㄇㄛ")
  }

  /// 規格範例：call → ㄇㄠ（大千排列：c=ㄏ 聲，被 a=ㄇ 聲覆寫；l=ㄠ 韻，第二個 l 覆寫同格位仍為 ㄠ）。
  @Test
  func test_SpecExample_Call() {
    #expect(SpellingHintProvider.spellingHint(forBuffer: "call", parser: .ofDachen) == "ㄇㄠ")
  }

  /// 緩衝區為空 → 回傳空字串。
  @Test
  func test_EmptyBuffer() {
    #expect(SpellingHintProvider.spellingHint(forBuffer: "", parser: .ofDachen) == "")
  }

  /// 全大寫字母在大千排列的映射表中查無對應鍵位，逐鍵皆被略過 → 組字結果為空字串。
  @Test
  func test_BufferProducingNoComposition() {
    #expect(SpellingHintProvider.spellingHint(forBuffer: "AI", parser: .ofDachen) == "")
  }

  /// 非預設排列（倚天傳統）：同樣的 "rup" 在不同排列下應拼出不同的注音讀音，
  /// 證明本函式確實依照傳入的排列運作、而非寫死大千排列。
  /// 倚天傳統：r=ㄜ（韻）、u=ㄩ（介）、p=ㄆ（聲）→ 組合為 ㄆㄩㄜ。
  @Test
  func test_NonDefaultLayout_ETen() {
    #expect(SpellingHintProvider.spellingHint(forBuffer: "rup", parser: .ofETen) == "ㄆㄩㄜ")
  }
}
