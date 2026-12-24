// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import CSQLite3Lib
import Foundation

extension AsusSmartInputDBKit {
  /// 已解密 ASUS 學習資料庫的唯讀讀取器。所有 SQL 在私有 serial queue 上執行。
  public final class AsusLearningDatabase {
    // MARK: Lifecycle

    /// 以唯讀模式開檔、列舉表名並判別種類。
    ///
    /// 沙盒 App 透過開檔面板取得的授權只涵蓋被選取的主檔，碰不到 WAL 模式資料庫旁邊的
    /// `-wal`／`-shm` 旁檔與所在資料夾；SQLite 會在首次查詢時失敗——依觸及的旁檔與
    /// SQLite 版本而異，錯誤碼可能是 `SQLITE_CANTOPEN`（14）或 Apple 版對 EPERM 回報的
    /// `SQLITE_AUTH`（23，authorization denied）。因此不比對錯誤碼，首次查詢一失敗就改以
    /// `immutable=1` 的 URI 重開一次：不碰旁檔、不上鎖，只讀主檔（ASUS 解密匯出檔的
    /// `-wal` 皆已 checkpoint 為空，主檔即完整內容）。重試仍失敗時才回報錯誤，並附上錯誤碼。
    /// - Throws: `DatabaseError.openFailed`（含非 SQLite 檔）、`.notAnAsusDatabase`、`.queryFailed`。
    public init(path: String) throws {
      var pointer = try Self.openHandle(path: path, immutable: false)
      var names: [String]
      do {
        names = try Self.listTables(db: pointer)
      } catch {
        let firstCode = sqlite3_errcode(pointer)
        sqlite3_close(pointer)
        pointer = try Self.openHandle(path: path, immutable: true)
        do {
          names = try Self.listTables(db: pointer)
        } catch DatabaseError.queryFailed(let message) {
          let retryCode = sqlite3_errcode(pointer)
          sqlite3_close(pointer)
          throw DatabaseError.queryFailed(
            message: "\(message) (SQLite \(retryCode); first attempt: \(firstCode))"
          )
        } catch {
          sqlite3_close(pointer)
          throw error
        }
      }
      let detected: DatabaseKind
      if names.contains(Self.chineseMarkerTable) {
        detected = .zhuyin
      } else if names.contains(Self.englishMarkerTable) {
        detected = .english
      } else if names.contains(Self.rollbackMarkerTable) {
        detected = .mix
      } else {
        sqlite3_close(pointer)
        throw DatabaseError.notAnAsusDatabase
      }
      self.db = pointer
      self.tableNames = names
      self.kind = detected
    }

    deinit {
      sqlite3_close(db)
    }

    // MARK: Public

    public let kind: DatabaseKind
    /// `sqlite_master` 中所有 table 名稱。
    public let tableNames: [String]

    /// D3：四張全域表加所有逐程式表（`_CH` 後綴、非固定名者）。非中文檔回傳空陣列。
    public func fetchChineseEntries() throws -> [ChineseEntry] {
      guard kind == .zhuyin else { return [] }
      var results: [ChineseEntry] = []
      for (table, source) in sourceTables(fixed: Self.chineseTables, suffix: "_CH") {
        try forEachRow(sql: "SELECT tsi, bpmf, count, user_count FROM \(Self.quote(table));") { statement in
          results.append(.init(
            phrase: Self.text(statement, 0),
            rawReading: Self.text(statement, 1),
            factoryCount: Self.int(statement, 2, default: 0),
            userCount: Self.int(statement, 3, default: 0),
            source: source
          ))
        }
      }
      return results
    }

    /// D3 `shortcut` 表；不存在或非中文檔回傳空陣列。
    public func fetchShortcuts() throws -> [ShortcutEntry] {
      guard kind == .zhuyin, tableNames.contains("shortcut") else { return [] }
      var results: [ShortcutEntry] = []
      try forEachRow(sql: "SELECT phrase, keys FROM \"shortcut\";") { statement in
        results.append(.init(phrase: Self.text(statement, 0), keys: Self.text(statement, 1)))
      }
      return results
    }

    /// D4：三張全域表加所有逐程式表（`_EN` 後綴）。非英文檔回傳空陣列。
    public func fetchEnglishEntries() throws -> [EnglishEntry] {
      guard kind == .english else { return [] }
      var results: [EnglishEntry] = []
      for (table, source) in sourceTables(fixed: Self.englishTables, suffix: "_EN") {
        try forEachRow(sql: "SELECT word, count, user_count FROM \(Self.quote(table));") { statement in
          results.append(.init(
            word: Self.text(statement, 0),
            factoryCount: Self.int(statement, 1, default: 0),
            userCount: Self.int(statement, 2, default: 0),
            source: source
          ))
        }
      }
      return results
    }

    /// D5：`Rollback_RB` 加所有逐程式表（`_RB` 後綴）。非偏好檔回傳空陣列。
    public func fetchRollbackEntries() throws -> [RollbackEntry] {
      guard kind == .mix else { return [] }
      var results: [RollbackEntry] = []
      for (table, source) in sourceTables(fixed: Self.rollbackTables, suffix: "_RB") {
        try forEachRow(sql: "SELECT engvkey, prefstring, prefixstring, count FROM \(Self.quote(table));") { statement in
          results.append(.init(
            keySequence: Self.text(statement, 0),
            interpretation: Self.text(statement, 1),
            context: Self.text(statement, 2),
            count: Self.int(statement, 3, default: 1),
            source: source
          ))
        }
      }
      return results
    }

    // MARK: Internal

    static let chineseMarkerTable = "ZhuYin_record_tsi_CH"
    static let englishMarkerTable = "word_record_EN"
    static let rollbackMarkerTable = "Rollback_RB"

    static let chineseTables: [(name: String, source: EntrySource)] = [
      ("ZhuYin_record_tsi_CH", .record),
      ("ZhuYin_hidden_record_tsi_CH", .hiddenRecord),
      ("ZhuYin_user_customized_tsi_CH", .userCustomized),
      ("ZhuYin_user_personalized_tsi_CH", .userPersonalized),
    ]

    static let englishTables: [(name: String, source: EntrySource)] = [
      ("word_record_EN", .record),
      ("proper_nouns_record_EN", .properNouns),
      ("user_customized_EN", .userCustomized),
    ]

    static let rollbackTables: [(name: String, source: EntrySource)] = [
      ("Rollback_RB", .record),
    ]

    /// 以雙引號包覆識別字，內部的雙引號以兩個雙引號逃逸。
    static func quote(_ identifier: String) -> String {
      "\"" + identifier.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // MARK: Private

    private let db: OpaquePointer
    private let queue = DispatchQueue(label: "AsusLearningDatabase.\(UUID().uuidString)")

    /// 開啟唯讀連線。`immutable` 為真時改用 `file:` URI 加 `immutable=1`，
    /// 讓 SQLite 完全不存取 `-wal`／`-shm` 旁檔、也不對檔案上鎖。
    private static func openHandle(path: String, immutable: Bool) throws -> OpaquePointer {
      var pointer: OpaquePointer?
      let filename: String
      var flags = SQLITE_OPEN_READONLY
      if immutable {
        // `absoluteString` 已做百分比編碼，`?`／`#` 等字元不會被誤判為 URI 參數。
        filename = URL(fileURLWithPath: path).absoluteString + "?immutable=1"
        flags |= SQLITE_OPEN_URI
      } else {
        filename = path
      }
      let rc = sqlite3_open_v2(filename, &pointer, flags, nil)
      guard rc == SQLITE_OK, let pointer else {
        let message = pointer.map { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 returned \(rc)"
        if let pointer { sqlite3_close(pointer) }
        throw DatabaseError.openFailed(message: message)
      }
      return pointer
    }

    private static func listTables(db: OpaquePointer) throws -> [String] {
      var statement: OpaquePointer?
      let sql = "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name;"
      let rc = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
      guard rc == SQLITE_OK, let statement else {
        let message = String(cString: sqlite3_errmsg(db))
        if rc == SQLITE_NOTADB || rc == SQLITE_CORRUPT {
          throw DatabaseError.openFailed(message: message)
        }
        throw DatabaseError.queryFailed(message: message)
      }
      defer { sqlite3_finalize(statement) }
      var names: [String] = []
      while true {
        let step = sqlite3_step(statement)
        if step == SQLITE_ROW {
          names.append(text(statement, 0))
        } else if step == SQLITE_DONE {
          break
        } else {
          let message = String(cString: sqlite3_errmsg(db))
          if step == SQLITE_NOTADB || step == SQLITE_CORRUPT {
            throw DatabaseError.openFailed(message: message)
          }
          throw DatabaseError.queryFailed(message: message)
        }
      }
      return names
    }

    /// 固定表（存在者）加上帶指定後綴、且不在固定名單內的逐程式表。
    private func sourceTables(
      fixed: [(name: String, source: EntrySource)],
      suffix: String
    )
      -> [(String, EntrySource)] {
      var list: [(String, EntrySource)] = []
      let fixedNames = Set(fixed.map(\.name))
      for entry in fixed where tableNames.contains(entry.name) {
        list.append((entry.name, entry.source))
      }
      for name in tableNames where name.hasSuffix(suffix) && !fixedNames.contains(name) {
        list.append((name, .perApp(table: name)))
      }
      return list
    }

    private func forEachRow(sql: String, _ handler: (OpaquePointer) -> ()) throws {
      try queue.sync {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
          throw DatabaseError.queryFailed(message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        while true {
          let step = sqlite3_step(statement)
          if step == SQLITE_ROW {
            handler(statement)
          } else if step == SQLITE_DONE {
            return
          } else {
            throw DatabaseError.queryFailed(message: String(cString: sqlite3_errmsg(db)))
          }
        }
      }
    }

    private static func text(_ statement: OpaquePointer, _ index: Int32) -> String {
      guard sqlite3_column_type(statement, index) != SQLITE_NULL,
            let cString = sqlite3_column_text(statement, index) else { return "" }
      return String(cString: cString)
    }

    private static func int(_ statement: OpaquePointer, _ index: Int32, default defaultValue: Int) -> Int {
      guard sqlite3_column_type(statement, index) != SQLITE_NULL else { return defaultValue }
      return Int(sqlite3_column_int64(statement, index))
    }
  }
}
