// (c) 2022 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
@testable import Shared
import Testing

/// 英文自訂詞條的編輯路徑測試：標記加詞的 KV 推導與寫入驗證
/// 必須與中文詞條通用（注音／英文混合輸入模式）。
@Suite(.serialized)
struct EnglishUserPhraseEditingTests {
  /// 空白是使用者片語檔案的欄位分隔符：值或 key 含空白會破壞檔案格式，
  /// 必須在寫入驗證層被拒絕（縱深防禦；正常流程應已在 KV 推導層修剪）。
  @Test
  func testUserPhraseInsertable_RejectsWhitespaceInKeyOrValue() {
    let badKey = UserPhraseInsertable(
      keyArray: ["iphone", " "], value: "iPhone", inputMode: .imeModeCHT
    )
    #expect(!badKey.isValid)
    let badValue = UserPhraseInsertable(
      keyArray: ["iphone"], value: "iPhone Pro", inputMode: .imeModeCHT
    )
    #expect(!badValue.isValid)
    let good = UserPhraseInsertable(
      keyArray: ["iphone"], value: "iPhone", inputMode: .imeModeCHT
    )
    #expect(good.isValid)
    let goodCHS = UserPhraseInsertable(
      keyArray: ["ㄋㄧˇ", "ㄏㄠˇ"], value: "你好", inputMode: .imeModeCHT
    )
    #expect(goodCHS.isValid)
  }

  /// 英文詞以「詞節點＋空白節點」入格；標記範圍含頭尾空白節點時，
  /// KV 推導應修剪之（否則寫出髒詞條）。
  @Test
  func testMarkingState_KVPairTrimsEdgeSpaceNodes() {
    let state = IMEState.ofMarking(
      displayTextSegments: ["iphone", " "],
      markedReadings: ["iphone", " "],
      cursor: 7,
      marker: 0
    )
    let kvPair = state.data.userPhraseKVPair
    #expect(kvPair.keyArray == ["iphone"])
    #expect(kvPair.value == "iphone")
  }

  /// 中文標記的 KV 推導不受修剪邏輯影響。
  @Test
  func testMarkingState_KVPairChineseUnaffected() {
    let state = IMEState.ofMarking(
      displayTextSegments: ["咱", "地"],
      markedReadings: ["ㄗㄚˊ", "ㄉㄜ˙"],
      cursor: 2,
      marker: 0
    )
    let kvPair = state.data.userPhraseKVPair
    #expect(kvPair.keyArray == ["ㄗㄚˊ", "ㄉㄜ˙"])
    #expect(kvPair.value == "咱地")
  }

  /// 長英文詞（顯示字元數超過 maxCandidateLength）的標記有效性
  /// 應以「詞（節點）」為單位判定，而非顯示字元數。
  @Test
  func testMarkingState_LengthValidityTreatsEnglishNodeAsOneUnit() {
    // particularly = 12 顯示字元、1 個英文節點；預設 maxCandidateLength = 10。
    let state = IMEState.ofMarking(
      displayTextSegments: ["particularly"],
      markedReadings: ["particularly"],
      cursor: 12,
      marker: 0
    )
    #expect(state.data.isMarkedLengthValid)
  }

  /// 中文標記的長度有效性維持既有語義（顯示字元數）。
  @Test
  func testMarkingState_LengthValidityChineseUnaffected() {
    let shortState = IMEState.ofMarking(
      displayTextSegments: ["咱", "地"],
      markedReadings: ["ㄗㄚˊ", "ㄉㄜ˙"],
      cursor: 2,
      marker: 0
    )
    #expect(shortState.data.isMarkedLengthValid)
    // 超長中文標記（超過 maxCandidateLength）仍應無效。
    let longSegments = Array(repeating: "字", count: 12)
    let longReadings = Array(repeating: "ㄗˋ", count: 12)
    let longState = IMEState.ofMarking(
      displayTextSegments: longSegments,
      markedReadings: longReadings,
      cursor: 12,
      marker: 0
    )
    #expect(!longState.data.isMarkedLengthValid)
  }
}
