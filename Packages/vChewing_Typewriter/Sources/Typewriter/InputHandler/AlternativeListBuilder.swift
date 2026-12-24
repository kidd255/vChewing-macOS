// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

// MARK: - AlternativeToken

/// 替代文字列的解讀 token：描述「如何重新解讀一串原始鍵」，寫入使用者學習資料庫
/// `interpretation_preference.interpretation`。字面由當下鍵序重算，不存字面本身。
public enum AlternativeToken {
  /// 字母序列讀成注音（子專案 A 既有）。
  public static let phonetic = "phonetic"
  /// 字母序列為英文詞（子專案 A 既有）。
  public static let english = "english"
  /// 注音文字面（符號串＋調號，陰平無調號）。
  public static let bopomofo = "bopomofo"
  /// 字母＋調號符號。
  public static let lettersTone = "letters-tone"
  /// 原始鍵字面（字母＋聲調鍵；陰平為半形空白）。
  public static let rawKeys = "raw-keys"

  public static func split(_ prefixLength: Int) -> String { splitPrefix + String(prefixLength) }
  public static func merge(_ tailLength: Int) -> String { mergePrefix + String(tailLength) }

  /// `split:<i>` 的 i；非拆分 token 為 nil。
  public static func splitLength(of token: String) -> Int? {
    guard token.hasPrefix(splitPrefix) else { return nil }
    return Int(token.dropFirst(splitPrefix.count))
  }

  /// `merge:<i>` 的 i；非合併 token 為 nil。
  public static func mergeLength(of token: String) -> Int? {
    guard token.hasPrefix(mergePrefix) else { return nil }
    return Int(token.dropFirst(mergePrefix.count))
  }

  private static let splitPrefix = "split:"
  private static let mergePrefix = "merge:"
}

// MARK: - AlternativeItem

/// 替代文字列的一筆項目。
public struct AlternativeItem: Equatable {
  public init(display: String, token: String) {
    self.display = display
    self.token = token
  }

  /// 清單顯示值，亦為套用後該段落的顯示文字。
  public var display: String
  public var token: String
}

// MARK: - AlternativeListBuilder

/// 純函式：依原始鍵序枚舉四類解讀（參考規格 3.9.1）與跨段合併類。
/// 注拼槽試算、詞庫查詢與鍵位對照皆以閉包注入，方便單元測試。
public struct AlternativeListBuilder {
  // MARK: Lifecycle

  public init(
    readingForKeys: @escaping (String) -> String?,
    hasEntry: @escaping (String) -> Bool,
    topValue: @escaping (String) -> String?,
    toneMark: @escaping (Character) -> String?
  ) {
    self.readingForKeys = readingForKeys
    self.hasEntry = hasEntry
    self.topValue = topValue
    self.toneMark = toneMark
  }

  // MARK: Public

  /// 字母鍵序（不含聲調鍵）→ 不含調號的注音符號串；不可發音或發生破壞性覆寫時 nil。
  public let readingForKeys: (String) -> String?
  /// 讀音（含調號）在詞庫是否有字。
  public let hasEntry: (String) -> Bool
  /// 讀音（含調號）的預設首選字。
  public let topValue: (String) -> String?
  /// 聲調鍵 → 調號符號（ˊˇˋ˙）；陰平（半形空白）→ nil。
  public let toneMark: (Character) -> String?

  /// 中文音節的四類解讀。
  /// - Parameters:
  ///   - keys: 原始鍵序 k₁…kₙ（不含聲調鍵，小寫）。
  ///   - toneKey: 聲調鍵字元（數字或半形空白）。
  ///   - reading: 該音節目前的讀音 key（含調號，陰平無調號）。
  ///   - currentDisplay: 該音節目前的顯示值（會從清單移除）。
  public func chineseAlternatives(
    keys: String,
    toneKey: Character,
    reading: String,
    currentDisplay: String
  )
    -> [AlternativeItem] {
    guard !keys.isEmpty else { return [] }
    var items: [AlternativeItem] = []
    // 1. 注音文。
    items.append(.init(display: reading, token: AlternativeToken.bopomofo))
    // 2. 字母前綴＋較短音節的字。
    let mark = toneMark(toneKey) ?? ""
    let characters = Array(keys)
    for prefixLength in 1 ..< characters.count {
      let prefix = String(characters[..<prefixLength])
      let tail = String(characters[prefixLength...])
      guard let symbols = readingForKeys(tail) else { continue }
      let shorterReading = symbols + mark
      guard hasEntry(shorterReading), let top = topValue(shorterReading) else { continue }
      items.append(.init(display: prefix + top, token: AlternativeToken.split(prefixLength)))
    }
    // 3. 字母＋調號符號（陰平無符號，併入第 4 類）。
    if let markOnly = toneMark(toneKey) {
      items.append(.init(display: keys + markOnly, token: AlternativeToken.lettersTone))
    }
    // 4. 原始鍵。
    items.append(.init(display: keys + String(toneKey), token: AlternativeToken.rawKeys))
    return Self.dedupe(items, excluding: currentDisplay)
  }

  /// 跨段合併類：前一英文節點尾端 i 個字母的符號併入本音節（Tekkon 槽位制天然容許亂序）。
  /// - Parameters:
  ///   - letters: 前一英文節點的 key（全小寫字母）。
  ///   - keys: 本音節原始鍵序（不含聲調鍵）。
  ///   - toneKey: 本音節聲調鍵字元。
  ///   - maxTail: 最多嘗試併入的尾端字母數。
  public func mergeAlternatives(
    letters: String,
    keys: String,
    toneKey: Character,
    maxTail: Int = 3
  )
    -> [AlternativeItem] {
    guard !letters.isEmpty, !keys.isEmpty else { return [] }
    let mark = toneMark(toneKey) ?? ""
    var items: [AlternativeItem] = []
    for tailLength in 1 ... Swift.min(letters.count, maxTail) {
      let tail = String(letters.suffix(tailLength))
      let prefix = String(letters.dropLast(tailLength))
      guard let symbols = readingForKeys(tail + keys) else { continue }
      let mergedReading = symbols + mark
      guard hasEntry(mergedReading), let top = topValue(mergedReading) else { continue }
      items.append(.init(display: prefix + top, token: AlternativeToken.merge(tailLength)))
    }
    return Self.dedupe(items, excluding: nil)
  }

  /// 以顯示值去重（保留先出現者），並移除等於 `excluding` 的項目。
  public static func dedupe(_ items: [AlternativeItem], excluding: String?) -> [AlternativeItem] {
    var seen = Set<String>()
    return items.filter { item in
      guard item.display != excluding else { return false }
      return seen.insert(item.display).inserted
    }
  }
}
