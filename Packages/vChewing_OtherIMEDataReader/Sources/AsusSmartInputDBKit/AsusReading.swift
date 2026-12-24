// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

extension AsusSmartInputDBKit {
  /// ASUS 連寫注音串的切分。
  public enum AsusReading {
    /// 非陰平的聲調符號：出現時結束目前音節並附在音節尾。
    static let toneMarks: Set<Character> = ["ˊ", "ˇ", "ˋ", "˙"]

    /// 把連寫注音串切成唯音格式的讀音陣列。
    ///
    /// 規則：`ˊˇˋ˙` 結束一個音節並保留在音節尾；空白結束一個音節但不寫入（陰平在唯音無符號）。
    /// 空字串、聲調前無符號、尾端殘缺（最後一段沒有聲調結尾）皆回傳 nil。
    public static func splitSyllables(_ rawReading: String) -> [String]? {
      guard !rawReading.isEmpty else { return nil }
      var syllables: [String] = []
      var current = ""
      for character in rawReading {
        if character == " " {
          guard !current.isEmpty else { return nil }
          syllables.append(current)
          current.removeAll(keepingCapacity: true)
        } else if toneMarks.contains(character) {
          guard !current.isEmpty else { return nil }
          current.append(character)
          syllables.append(current)
          current.removeAll(keepingCapacity: true)
        } else {
          current.append(character)
        }
      }
      guard current.isEmpty else { return nil }
      return syllables.isEmpty ? nil : syllables
    }
  }
}
