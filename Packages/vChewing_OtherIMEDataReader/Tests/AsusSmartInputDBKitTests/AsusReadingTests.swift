// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Testing

@testable import AsusSmartInputDBKit

/// ASUS 智慧輸入法連寫注音串的切分測試。音節以聲調符號結尾；空白代表陰平且不寫入唯音讀音。
@Suite
struct AsusReadingTests {
  @Test
  func testSplit_MultiSyllableWithLevelToneInMiddle() {
    let result = AsusSmartInputDBKit.AsusReading.splitSyllables("ㄨˇㄘㄢ ㄉㄧㄥˋㄕˊ")
    #expect(result == ["ㄨˇ", "ㄘㄢ", "ㄉㄧㄥˋ", "ㄕˊ"])
  }

  @Test
  func testSplit_TrailingLevelTone() {
    #expect(AsusSmartInputDBKit.AsusReading.splitSyllables("ㄧㄝˋㄑㄧㄢ ") == ["ㄧㄝˋ", "ㄑㄧㄢ"])
  }

  @Test
  func testSplit_NeutralTone() {
    #expect(AsusSmartInputDBKit.AsusReading.splitSyllables("ㄨㄢˊㄉㄜ˙") == ["ㄨㄢˊ", "ㄉㄜ˙"])
  }

  @Test
  func testSplit_SingleSyllable() {
    #expect(AsusSmartInputDBKit.AsusReading.splitSyllables("ㄨㄛˇ") == ["ㄨㄛˇ"])
    #expect(AsusSmartInputDBKit.AsusReading.splitSyllables("ㄍㄨㄟ ") == ["ㄍㄨㄟ"])
  }

  @Test
  func testSplit_IncompleteTailIsRejected() {
    #expect(AsusSmartInputDBKit.AsusReading.splitSyllables("ㄒㄧㄢˋㄊㄨ") == nil)
  }

  @Test
  func testSplit_EmptyAndDanglingToneAreRejected() {
    #expect(AsusSmartInputDBKit.AsusReading.splitSyllables("") == nil)
    #expect(AsusSmartInputDBKit.AsusReading.splitSyllables(" ") == nil)
    #expect(AsusSmartInputDBKit.AsusReading.splitSyllables("ˇㄨㄛ") == nil)
  }
}
