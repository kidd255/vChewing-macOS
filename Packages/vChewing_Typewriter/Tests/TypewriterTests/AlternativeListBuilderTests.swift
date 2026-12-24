// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Testing

@testable import Typewriter

// MARK: - 替代文字列清單生成（純函式）

struct AlternativeListBuilderTests {
  /// 大千排列的迷你鍵位表（只含測試需要的鍵）。
  static let dachen: [Character: String] = [
    "j": "ㄨ", "i": "ㄛ", "s": "ㄋ", "u": "ㄧ", "r": "ㄐ", "p": "ㄣ", "l": "ㄠ",
    "c": "ㄏ", "a": "ㄇ", "w": "ㄊ", "q": "ㄆ", "e": "ㄍ", "g": "ㄕ",
  ]
  static let toneMarks: [Character: String] = ["6": "ˊ", "3": "ˇ", "4": "ˋ", "7": "˙"]
  /// 迷你詞庫：讀音 → 首選字。
  static let lexicon: [String: String] = [
    "ㄨㄛˇ": "我", "ㄛˇ": "嚄", "ㄋㄧˇ": "你", "ㄧˇ": "以", "ㄐㄧㄣ": "今", "ㄧㄣ": "陰", "ㄣ": "恩",
    "ㄋㄧㄠˇ": "鳥", "ㄏㄨㄛˇ": "火", "ㄊㄧ": "梯", "ㄆㄧ": "批",
  ]
  static let phonabetOrder: [Character: Int] = {
    var result: [Character: Int] = [:]
    for (index, ch) in "ㄅㄆㄇㄈㄉㄊㄋㄌㄍㄎㄏㄐㄑㄒㄓㄔㄕㄖㄗㄘㄙ".enumerated() { result[ch] = index }
    for ch in "ㄧㄨㄩ" { result[ch] = 100 }
    for ch in "ㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦ" { result[ch] = 200 }
    return result
  }()

  /// 模擬 Tekkon 槽位制：聲母、介音、韻母各一槽，同槽重複即破壞性覆寫（回 nil），輸出依聲介韻排序。
  static func readingForKeys(_ keys: String) -> String? {
    var consonant: Character?
    var semivowel: Character?
    var vowel: Character?
    for key in keys {
      guard let symbol = dachen[key]?.first, let rank = phonabetOrder[symbol] else { return nil }
      switch rank {
      case 0 ..< 100:
        guard consonant == nil else { return nil }
        consonant = symbol
      case 100:
        guard semivowel == nil else { return nil }
        semivowel = symbol
      default:
        guard vowel == nil else { return nil }
        vowel = symbol
      }
    }
    let result = [consonant, semivowel, vowel].compactMap { $0 }.map(String.init).joined()
    return result.isEmpty ? nil : result
  }

  static func makeBuilder() -> AlternativeListBuilder {
    .init(
      readingForKeys: readingForKeys,
      hasEntry: { lexicon[$0] != nil },
      topValue: { lexicon[$0] },
      toneMark: { toneMarks[$0] }
    )
  }

  @Test
  func test_Spec42_ji3_ListsFourInterpretations() {
    let items = Self.makeBuilder().chineseAlternatives(
      keys: "ji", toneKey: "3", reading: "ㄨㄛˇ", currentDisplay: "我"
    )
    #expect(items.map(\.display) == ["ㄨㄛˇ", "j嚄", "jiˇ", "ji3"])
    #expect(items.map(\.token) == ["bopomofo", "split:1", "letters-tone", "raw-keys"])
  }

  @Test
  func test_Spec43_su3_ListsFourInterpretations() {
    let items = Self.makeBuilder().chineseAlternatives(
      keys: "su", toneKey: "3", reading: "ㄋㄧˇ", currentDisplay: "你"
    )
    #expect(items.map(\.display) == ["ㄋㄧˇ", "s以", "suˇ", "su3"])
  }

  @Test
  func test_Spec44_rupSpace_MergesToneClassIntoRawKeys() {
    let items = Self.makeBuilder().chineseAlternatives(
      keys: "rup", toneKey: " ", reading: "ㄐㄧㄣ", currentDisplay: "今"
    )
    // 陰平：無「字母＋調號」類；原始鍵以空白結尾。
    #expect(items.map(\.display) == ["ㄐㄧㄣ", "r陰", "ru恩", "rup "])
    #expect(items.map(\.token) == ["bopomofo", "split:1", "split:2", "raw-keys"])
  }

  @Test
  func test_Spec45_MergeTailLettersIntoSyllable() {
    // 我cal│l你：英文節點 call 的尾字母 l（ㄠ）併入 su3（ㄋㄧˇ）→ ㄋㄧㄠˇ 鳥。
    let items = Self.makeBuilder().mergeAlternatives(letters: "call", keys: "su", toneKey: "3")
    #expect(items.map(\.display) == ["cal鳥"])
    #expect(items.map(\.token) == ["merge:1"])
    // 尾端兩個以上字母無法合併時不列。
    let none = Self.makeBuilder().mergeAlternatives(letters: "wq", keys: "u", toneKey: " ")
    // w=ㄊ、q=ㄆ：q+u → ㄆㄧ 批（merge:1）；wq+u → 兩個聲母，破壞性覆寫 → 不列。
    #expect(none.map(\.display) == ["w批"])
  }

  @Test
  func test_DedupeAndCurrentDisplayRemoval() {
    // 目前顯示值若已是注音文（如已套用過 bopomofo），清單不再列出它。
    let items = Self.makeBuilder().chineseAlternatives(
      keys: "ji", toneKey: "3", reading: "ㄨㄛˇ", currentDisplay: "ㄨㄛˇ"
    )
    #expect(!items.map(\.display).contains("ㄨㄛˇ"))
    #expect(items.first?.display == "j嚄")
    // 較短音節無字時不列拆分類。
    let noSplit = Self.makeBuilder().chineseAlternatives(
      keys: "cji", toneKey: "3", reading: "ㄏㄨㄛˇ", currentDisplay: "火"
    )
    // c+ji3 → ㄨㄛˇ 我 有字；cj+i3 → ㄛˇ 嚄 有字。
    #expect(noSplit.map(\.display) == ["ㄏㄨㄛˇ", "c我", "cj嚄", "cjiˇ", "cji3"])
    #expect(AlternativeToken.splitLength(of: "split:2") == 2)
    #expect(AlternativeToken.mergeLength(of: "merge:1") == 1)
    #expect(AlternativeToken.splitLength(of: "merge:1") == nil)
    #expect(AlternativeToken.mergeLength(of: "bopomofo") == nil)
  }
}
