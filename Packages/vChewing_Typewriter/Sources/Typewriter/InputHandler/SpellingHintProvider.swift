// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Tekkon

// MARK: - SpellingHintProvider

/// 純函式：算出「字母緩衝區的內容，如果現在補上聲調的話會拼出的注音讀音」
/// （參考規格 §3.14：取尾端能構成合法音節的最長字母序列，忽略無法納入的鍵）。
///
/// 做法是把緩衝區內容逐字元敲入一個全新的注拼槽，一律採用鍵盤鍵值語意
/// （`receiveKey(fromString:)`，而非直接指定注音符號的 `receiveKey(fromPhonabet:)`）。
/// 注拼槽本身既有的行為（同格位新鍵覆寫舊鍵、無法辨識的鍵直接被忽略）恰好就是規格所稱的
/// 「取最長合法音節、忽略無法納入的鍵」，故此處不需要另外實作額外的裁剪或忽略邏輯。
public enum SpellingHintProvider {
  /// - Parameters:
  ///   - buffer: 字母緩衝區的原始內容（大小寫如實，未經處理）。
  ///   - parser: 使用者目前所使用的注音排列（供一個全新注拼槽使用，不影響呼叫端既有的注拼槽）。
  /// - Returns: 目前的注音組成（不含聲調用空格，因為呼叫的是 `getComposition()` 而非 `.value`）；
  ///   緩衝區為空、或者敲入之後注拼槽仍拼不出任何內容時，回傳空字串。
  public static func spellingHint(forBuffer buffer: String, parser: Tekkon.MandarinParser) -> String {
    guard !buffer.isEmpty else { return "" }
    var composer = Tekkon.Composer(arrange: parser)
    for char in buffer {
      // 刻意忽略回傳值：敲不進去的鍵直接被注拼槽丟棄，繼續處理下一個字元，
      // 而不是像 `receiveSequence(_:isRomaji:)` 那樣一遇到失敗就整串中止。
      _ = composer.receiveKey(fromString: String(char))
    }
    return composer.getComposition()
  }
}
