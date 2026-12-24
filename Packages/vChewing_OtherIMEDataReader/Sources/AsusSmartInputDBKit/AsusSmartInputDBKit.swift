// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

/// AsusSmartInputDBKit - ASUS 智慧輸入法使用者學習資料庫的唯讀讀取器。
///
/// 只接受已解密的 SQLite 檔（`*_Dictionary_Customized_decrypted.db`）；本套件不含任何金鑰或解密實作。
/// 三種檔案以表名判別：`ZhuYin_record_tsi_CH`（中文，D3）、`word_record_EN`（英文，D4）、
/// `Rollback_RB`（中英解讀偏好，D5）。逐程式表以 `_CH`／`_EN`／`_RB` 後綴列舉。
public enum AsusSmartInputDBKit {
  /// 資料庫種類。
  public enum DatabaseKind: Sendable, Equatable {
    case zhuyin
    case english
    case mix
  }

  /// 資料列的來源表。
  public enum EntrySource: Hashable, Sendable {
    case record
    case hiddenRecord
    case userCustomized
    case userPersonalized
    case properNouns
    case perApp(table: String)
  }

  /// D3 中文表的一列。
  public struct ChineseEntry: Hashable, Sendable {
    public init(phrase: String, rawReading: String, factoryCount: Int, userCount: Int, source: EntrySource) {
      self.phrase = phrase
      self.rawReading = rawReading
      self.factoryCount = factoryCount
      self.userCount = userCount
      self.source = source
    }

    /// `tsi` 欄。
    public let phrase: String
    /// `bpmf` 欄原文（連寫注音，空白為陰平）。
    public let rawReading: String
    /// `count` 欄（ASUS 原廠詞頻，僅供報告）。
    public let factoryCount: Int
    /// `user_count` 欄。
    public let userCount: Int
    public let source: EntrySource
  }

  /// D3 `shortcut` 表的一列。
  public struct ShortcutEntry: Hashable, Sendable {
    public init(phrase: String, keys: String) {
      self.phrase = phrase
      self.keys = keys
    }

    public let phrase: String
    public let keys: String
  }

  /// D4 英文表的一列。
  public struct EnglishEntry: Hashable, Sendable {
    public init(word: String, factoryCount: Int, userCount: Int, source: EntrySource) {
      self.word = word
      self.factoryCount = factoryCount
      self.userCount = userCount
      self.source = source
    }

    public let word: String
    public let factoryCount: Int
    public let userCount: Int
    public let source: EntrySource
  }

  /// D5 `Rollback_RB` 表的一列。
  public struct RollbackEntry: Hashable, Sendable {
    public init(keySequence: String, interpretation: String, context: String, count: Int, source: EntrySource) {
      self.keySequence = keySequence
      self.interpretation = interpretation
      self.context = context
      self.count = count
      self.source = source
    }

    /// `engvkey` 欄：該段落的原始鍵序。
    public let keySequence: String
    /// `prefstring` 欄：使用者選定的解讀（字面）。
    public let interpretation: String
    /// `prefixstring` 欄：前文；NULL 視為空字串。
    public let context: String
    /// `count` 欄；NULL 視為 1。
    public let count: Int
    public let source: EntrySource
  }

  public enum DatabaseError: Error, Equatable {
    case openFailed(message: String)
    case notAnAsusDatabase
    case queryFailed(message: String)
  }
}
