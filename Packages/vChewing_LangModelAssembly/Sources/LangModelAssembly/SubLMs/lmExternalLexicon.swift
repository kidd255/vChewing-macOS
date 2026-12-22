// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import CSQLite3Lib
import Foundation
import Homa

// MARK: - LMAssembly.LMExternalLexicon

extension LMAssembly {
  /// 外部辭典語言模組：以唯讀 SQLite 承載由第三方辭典轉換而來的詞條。
  ///
  /// 資料庫結構（schema_version 1）：
  /// - `meta(key, value)`：資料庫描述資料。
  /// - `zhuyin_entries(reading_key, value, score, tier)`：注音詞條。
  ///   `reading_key` 為連字號分隔的注音讀音串（與 Homa 的 key 格式一致），
  ///   `score` 為以 10 為底的對數概率、落在原廠辭典的權重區間內。
  /// - `english_entries(word, score)`：英文詞條。
  ///
  /// 本模組只讀不寫。資料庫檔案本身屬於其原始供應商，不得簽入版控。
  public final class LMExternalLexicon {
    // MARK: Lifecycle

    /// 以唯讀模式開啟指定路徑的外部辭典。
    ///
    /// 下述任一情形會導致初期化失敗（回傳 nil）、而不致中斷程序：
    /// 檔案不存在或無法開啟、schema 版本不符、辭典模式與預期的輸入模式不符。
    /// - Parameters:
    ///   - path: 資料庫檔案的完整路徑。
    ///   - expectedMode: 預期的輸入模式字串（見 `ExternalLexiconModeToken`）。
    public init?(path: String, expectedMode: String) {
      var ptrDBLocal: OpaquePointer?
      let openResult = sqlite3_open_v2(path, &ptrDBLocal, SQLITE_OPEN_READONLY, nil)
      guard openResult == SQLITE_OK, let ptrDBLocal else {
        if let ptrDBLocal { sqlite3_close_v2(ptrDBLocal) }
        vCLMLog("LMExternalLexicon: Failed to open database. Code: \(openResult)")
        return nil
      }
      self.ptrDB = ptrDBLocal
      guard let metaParsed = Self.readMeta(from: ptrDBLocal) else {
        sqlite3_close_v2(ptrDBLocal)
        self.ptrDB = nil
        vCLMLog("LMExternalLexicon: Malformed or missing meta table.")
        return nil
      }
      guard metaParsed.schemaVersion == Self.supportedSchemaVersion else {
        sqlite3_close_v2(ptrDBLocal)
        self.ptrDB = nil
        vCLMLog(
          "LMExternalLexicon: Unsupported schema version \(metaParsed.schemaVersion)."
        )
        return nil
      }
      guard metaParsed.mode == expectedMode else {
        sqlite3_close_v2(ptrDBLocal)
        self.ptrDB = nil
        vCLMLog(
          "LMExternalLexicon: Mode mismatch (want \(expectedMode), got \(metaParsed.mode))."
        )
        return nil
      }
      self.meta = metaParsed
    }

    deinit {
      if let ptrDB { sqlite3_close_v2(ptrDB) }
    }

    // MARK: Public

    /// 詞條分層。主層為一般候選；隱藏層僅供推測性切分等進階用途取用。
    public enum Tier: Int {
      case main = 0
      case hidden = 1
    }

    /// 資料庫描述資料。
    public struct Meta {
      public let schemaVersion: Int
      public let mode: String
      public let source: String
      public let generatedAt: String
      public let converterVersion: String
      public let mainCount: Int
      public let englishCount: Int
      public let hiddenCount: Int
    }

    /// 本實作支援的 schema 版本。
    public static let supportedSchemaVersion: Int = 1

    public let meta: Meta

    /// 檢索指定讀音在指定分層的注音詞條。
    /// - Parameters:
    ///   - keyChain: 連字號分隔的讀音串（例：`ㄨˇ-ㄉㄚˋ-ㄌㄤˊ`）。
    ///   - keyArray: 與 keyChain 對應的讀音陣列，用於構築 Gram。
    ///   - tier: 要檢索的分層。
    public func unigrams(keyChain: String, keyArray: [String], tier: Tier) -> [Homa.Gram] {
      guard let ptrDB, !keyChain.isEmpty else { return [] }
      let sql = "SELECT value, score FROM zhuyin_entries WHERE reading_key = ?1 AND tier = ?2;"
      var result: [Homa.Gram] = []
      Self.withStatement(ptrDB, sql) { stmt in
        Self.bindText(stmt, 1, keyChain)
        sqlite3_bind_int(stmt, 2, Int32(tier.rawValue))
        while sqlite3_step(stmt) == SQLITE_ROW {
          guard let value = Self.columnText(stmt, 0), !value.isEmpty else { continue }
          result.append(
            Homa.Gram(keyArray: keyArray, value: value, score: sqlite3_column_double(stmt, 1))
          )
        }
      }
      return result
    }

    /// 檢索讀音串以指定前綴起頭、且更長的注音詞條（跨越分層）。
    /// 供混合輸入的推測性切分判斷「是否存在更長的合法詞」之用。
    /// - Parameters:
    ///   - readingPrefix: 連字號分隔的讀音前綴。
    ///   - limit: 回傳筆數上限。
    public func longerEntries(readingPrefix: String, limit: Int) -> [Homa.Gram] {
      guard let ptrDB, !readingPrefix.isEmpty, limit > 0 else { return [] }
      // 以範圍比較取代 LIKE，讓 idx_zhuyin_reading_tier 索引得以生效。
      // 連字號 `-`(0x2D) 的下一個 ASCII 字元為 `.`(0x2E)，故此區間
      // 恰好涵蓋所有以 `readingPrefix-` 起頭的讀音串。
      let lowerBound = readingPrefix + "-"
      let upperBound = readingPrefix + "."
      let sql = """
      SELECT reading_key, value, score FROM zhuyin_entries
      WHERE reading_key >= ?1 AND reading_key < ?2
      ORDER BY score DESC LIMIT ?3;
      """
      var result: [Homa.Gram] = []
      Self.withStatement(ptrDB, sql) { stmt in
        Self.bindText(stmt, 1, lowerBound)
        Self.bindText(stmt, 2, upperBound)
        sqlite3_bind_int(stmt, 3, Int32(limit))
        while sqlite3_step(stmt) == SQLITE_ROW {
          guard let readingKey = Self.columnText(stmt, 0),
                let value = Self.columnText(stmt, 1), !value.isEmpty else { continue }
          result.append(
            Homa.Gram(
              keyArray: readingKey.components(separatedBy: "-"),
              value: value,
              score: sqlite3_column_double(stmt, 2)
            )
          )
        }
      }
      return result
    }

    /// 精確檢索單一英文詞條。
    public func englishEntry(exactly word: String) -> (word: String, score: Double)? {
      guard let ptrDB, !word.isEmpty else { return nil }
      let sql = "SELECT word, score FROM english_entries WHERE word = ?1 LIMIT 1;"
      var result: (word: String, score: Double)?
      Self.withStatement(ptrDB, sql) { stmt in
        Self.bindText(stmt, 1, word)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return }
        guard let fetched = Self.columnText(stmt, 0) else { return }
        result = (word: fetched, score: sqlite3_column_double(stmt, 1))
      }
      return result
    }

    /// 以前綴檢索英文詞條，依權重由高至低排序。
    public func englishEntries(prefix: String, limit: Int) -> [(word: String, score: Double)] {
      guard let ptrDB, !prefix.isEmpty, limit > 0 else { return [] }
      // U+10FFFF 的 UTF-8 編碼高於任何常規字元，可作為前綴範圍的上界。
      let upperBound = prefix + "\u{10FFFF}"
      let sql = """
      SELECT word, score FROM english_entries
      WHERE word >= ?1 AND word < ?2
      ORDER BY score DESC LIMIT ?3;
      """
      var result: [(word: String, score: Double)] = []
      Self.withStatement(ptrDB, sql) { stmt in
        Self.bindText(stmt, 1, prefix)
        Self.bindText(stmt, 2, upperBound)
        sqlite3_bind_int(stmt, 3, Int32(limit))
        while sqlite3_step(stmt) == SQLITE_ROW {
          guard let word = Self.columnText(stmt, 0), !word.isEmpty else { continue }
          result.append((word: word, score: sqlite3_column_double(stmt, 1)))
        }
      }
      return result
    }

    // MARK: Private

    /// SQLite 連線控制代碼。
    /// 標記為 nonisolated(unsafe)：所有查詢皆於 MainActor 上進行，
    /// 而 deinit 為 nonisolated、且執行時已無其他參照存在，故無資料競爭。
    nonisolated(unsafe) private var ptrDB: OpaquePointer?

    /// 以 RAII 方式準備、執行、並回收 SQL 敘述。
    private static func withStatement(
      _ ptrDB: OpaquePointer,
      _ sql: String,
      _ handler: (OpaquePointer) -> ()
    ) {
      var stmt: OpaquePointer?
      guard sqlite3_prepare_v2(ptrDB, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
        vCLMLog("LMExternalLexicon: Failed to prepare statement.")
        return
      }
      defer { sqlite3_finalize(stmt) }
      handler(stmt)
    }

    /// 綁定文字參數。SQLITE_TRANSIENT（-1）要求 SQLite 自行複製字串，
    /// 以免 Swift 字串的暫存緩衝區在敘述執行前被回收。
    private static func bindText(_ stmt: OpaquePointer, _ index: Int32, _ value: String) {
      let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
      sqlite3_bind_text(stmt, index, value, -1, transient)
    }

    private static func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String? {
      guard let raw = sqlite3_column_text(stmt, index) else { return nil }
      return String(cString: raw)
    }

    private static func readMeta(from ptrDB: OpaquePointer) -> Meta? {
      var pairs: [String: String] = [:]
      withStatement(ptrDB, "SELECT key, value FROM meta;") { stmt in
        while sqlite3_step(stmt) == SQLITE_ROW {
          guard let key = columnText(stmt, 0), let value = columnText(stmt, 1) else { continue }
          pairs[key] = value
        }
      }
      guard let schemaVersionRaw = pairs["schema_version"],
            let schemaVersion = Int(schemaVersionRaw),
            let mode = pairs["mode"] else { return nil }
      return Meta(
        schemaVersion: schemaVersion,
        mode: mode,
        source: pairs["source"] ?? "",
        generatedAt: pairs["generated_at"] ?? "",
        converterVersion: pairs["converter_version"] ?? "",
        mainCount: Int(pairs["main_count"] ?? "") ?? 0,
        englishCount: Int(pairs["english_count"] ?? "") ?? 0,
        hiddenCount: Int(pairs["hidden_count"] ?? "") ?? 0
      )
    }
  }
}
