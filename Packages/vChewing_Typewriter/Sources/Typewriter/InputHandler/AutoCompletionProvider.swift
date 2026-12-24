// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Shared

// MARK: - AutoCompletionProvider

/// 純函式：把查詢結果換算成 `AutoCompletionSuggestion`（參考規格 8.7 只回傳剩餘後綴）。
public enum AutoCompletionProvider {
  /// 全為 ASCII 字母（大小寫皆可）且非空。
  public static func isPureLetters(_ text: String) -> Bool {
    !text.isEmpty && text.unicodeScalars.allSatisfy {
      (65 ... 90).contains($0.value) || (97 ... 122).contains($0.value)
    }
  }

  /// 字母緩衝區：`word` 須以小寫化的前綴開頭且不等於它；後綴取顯示形態（與 key 等長時）對應的尾段，
  /// 帶入值為「原前綴＋後綴」（保留使用者打的大小寫）。
  public static func letterSuggestion(prefix: String, word: String, typedForm: String) -> AutoCompletionSuggestion? {
    guard let suffix = completionSuffix(prefix: prefix, word: word, typedForm: typedForm) else { return nil }
    return .init(
      kind: .letters,
      prefix: prefix,
      suffix: suffix,
      replacementKeys: [],
      replacementValue: prefix + suffix,
      sourceKeyCount: 0
    )
  }

  /// 英文節點：以節點 key（小寫字母）為前綴；帶入時整個節點換成 `word`／顯示形態。
  public static func englishNodeSuggestion(nodeKey: String, word: String, typedForm: String) -> AutoCompletionSuggestion? {
    guard let suffix = completionSuffix(prefix: nodeKey, word: word, typedForm: typedForm) else { return nil }
    let form = typedForm.count == word.count ? typedForm : word
    return .init(
      kind: .englishNode,
      prefix: nodeKey,
      suffix: suffix,
      replacementKeys: [word],
      replacementValue: form,
      sourceKeyCount: 1
    )
  }

  /// 中文：`keyArray` 須以 `readings` 開頭且更長，值字數須等於讀音數；後綴為值去掉前 `readings.count` 個字。
  public static func chineseSuggestion(readings: [String], keyArray: [String], value: String) -> AutoCompletionSuggestion? {
    guard !readings.isEmpty, keyArray.count > readings.count,
          Array(keyArray.prefix(readings.count)) == readings,
          value.count == keyArray.count else { return nil }
    let suffix = String(value.dropFirst(readings.count))
    guard !suffix.isEmpty else { return nil }
    return .init(
      kind: .chinese,
      prefix: readings.joined(separator: "-"),
      suffix: suffix,
      replacementKeys: keyArray,
      replacementValue: value,
      sourceKeyCount: readings.count
    )
  }

  // MARK: Private

  private static func completionSuffix(prefix: String, word: String, typedForm: String) -> String? {
    guard !prefix.isEmpty else { return nil }
    let lowered = prefix.lowercased()
    guard word.hasPrefix(lowered), word != lowered else { return nil }
    let form = typedForm.count == word.count ? typedForm : word
    let suffix = String(form.dropFirst(prefix.count))
    return suffix.isEmpty ? nil : suffix
  }
}
