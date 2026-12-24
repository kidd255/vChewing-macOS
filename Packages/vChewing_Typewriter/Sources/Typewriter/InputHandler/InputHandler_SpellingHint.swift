// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Tekkon

// MARK: - 注音提示框（字母緩衝區的「現在補上聲調會怎麼唸」提示）

/// 注音／英數混合輸入模式下，字母緩衝區非空時，於 tooltip 尾端追加一段唯讀顯示用的
/// 注音讀音提示（規格 §3.14）。純顯示用途：不改變任何按鍵行為，也不寫入任何模型。
/// 僅適用於字母緩衝區的情境；注拼槽本身已有內容（組字區已顯示注音）的情形不在此範圍內，
/// 因為那種情形下輸入法已經在組字區內顯示讀音了。
extension InputHandlerProtocol {
  // MARK: Internal

  /// 前置條件：偏好開啟、混輸模式開啟、字母緩衝區非空。
  /// - Remark: 與「生成正在輸入狀態」當中負責寫入原始字母緩衝區內容的既有 tooltip 條件一致，
  ///   只是多了本功能專屬的偏好開關。
  var isSpellingHintAvailable: Bool {
    prefs.spellingHintEnabled && prefs.mixedAlphanumericalEnabled && !mixedAlphanumericalBuffer.isEmpty
  }

  /// 字母緩衝區非空時，以使用者目前的注音排列算出提示讀音，並追加到 tooltip 尾端。
  /// - Parameter state: 待裝飾的「正在輸入」狀態；呼叫端負責在 `sansReading` 情形下略過本函式。
  func decorateWithSpellingHint(_ state: inout State) {
    guard isSpellingHintAvailable else { return }
    let hint = SpellingHintProvider.spellingHint(
      forBuffer: mixedAlphanumericalBuffer,
      parser: currentKeyboardParserType.tekkonMandarinParser
    )
    guard !hint.isEmpty else { return }
    state.tooltip = state.tooltip.isEmpty ? hint : state.tooltip + " " + hint
  }
}
