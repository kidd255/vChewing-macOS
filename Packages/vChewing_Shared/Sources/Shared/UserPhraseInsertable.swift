// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

// MARK: - UserPhraseInsertable

nonisolated public struct UserPhraseInsertable: Hashable {
  // MARK: Lifecycle

  public init(
    keyArray: [String],
    value: String,
    inputMode: Shared.InputMode,
    isConverted: Bool = false,
    weight: Double? = nil
  ) {
    self.keyArray = keyArray
    self.value = value
    self.inputMode = inputMode
    self.isConverted = isConverted
    self.weight = weight
  }

  // MARK: Public

  public let keyArray: [String]
  public let value: String
  public let inputMode: Shared.InputMode
  public let isConverted: Bool
  public var weight: Double?

  public var joinedKey: String {
    keyArray.joined(separator: "-")
  }

  public var isValid: Bool {
    guard !keyArray.isEmpty, !value.isEmpty else { return false }
    // 空白是使用者片語檔案的欄位分隔符：值或 key 含空白會破壞檔案格式
    // （例如標記範圍誤含英文詞後的空白節點時）。
    guard !value.contains(where: \.isWhitespace) else { return false }
    return keyArray.allSatisfy { !$0.isEmpty && !$0.contains(where: \.isWhitespace) }
  }

  public var isSingleCharReadingPair: Bool {
    value.count == 1 && keyArray.count == 1 && keyArray.first?.first != "_"
  }
}
