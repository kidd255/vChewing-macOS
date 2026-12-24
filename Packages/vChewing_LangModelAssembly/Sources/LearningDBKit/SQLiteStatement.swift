// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import CSQLite3Lib
import Foundation

/// `sqlite3_bind_text` 的 SQLITE_TRANSIENT 解構子（要求 SQLite 自行複製字串）。
nonisolated(unsafe) let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

// MARK: - SQLiteConnection

/// 單一 sqlite3 連線。呼叫端必須在同一個 serial queue 上使用本型別。
final class SQLiteConnection {
  // MARK: Lifecycle

  init(path: String) throws {
    var pointer: OpaquePointer?
    let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
    let rc = sqlite3_open_v2(path, &pointer, flags, nil)
    guard rc == SQLITE_OK, let pointer else {
      let message = pointer.map { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 returned \(rc)"
      if let pointer { sqlite3_close(pointer) }
      throw LearningDBError.openFailed(message: message)
    }
    self.handle = pointer
  }

  deinit {
    sqlite3_close(handle)
  }

  // MARK: Internal

  let handle: OpaquePointer

  var lastErrorMessage: String { String(cString: sqlite3_errmsg(handle)) }

  /// 把 sqlite 回傳碼對應為錯誤型別；損毀類回傳碼統一為 `.corruptDatabase`。
  static func mapError(_ rc: Int32, sql: String, message: String) -> LearningDBError {
    switch rc {
    case SQLITE_CORRUPT, SQLITE_NOTADB, SQLITE_FORMAT:
      return .corruptDatabase(message: message)
    default:
      return .stepFailed(sql: sql, message: message)
    }
  }

  func exec(_ sql: String) throws {
    let rc = sqlite3_exec(handle, sql, nil, nil, nil)
    guard rc == SQLITE_OK else {
      throw Self.mapError(rc, sql: sql, message: lastErrorMessage)
    }
  }

  func prepare(_ sql: String) throws -> SQLiteStatement {
    var statement: OpaquePointer?
    let rc = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
    guard rc == SQLITE_OK, let statement else {
      let message = lastErrorMessage
      if rc == SQLITE_CORRUPT || rc == SQLITE_NOTADB {
        throw LearningDBError.corruptDatabase(message: message)
      }
      throw LearningDBError.prepareFailed(sql: sql, message: message)
    }
    return SQLiteStatement(handle: statement, sql: sql, connection: self)
  }
}

// MARK: - SQLiteStatement

/// 單一 prepared statement。`step()` 回傳 true 代表取得一列。
final class SQLiteStatement {
  // MARK: Lifecycle

  init(handle: OpaquePointer, sql: String, connection: SQLiteConnection) {
    self.handle = handle
    self.sql = sql
    self.connection = connection
  }

  deinit {
    sqlite3_finalize(handle)
  }

  // MARK: Internal

  let handle: OpaquePointer
  let sql: String
  unowned let connection: SQLiteConnection

  func bind(_ index: Int32, _ value: String) {
    sqlite3_bind_text(handle, index, value, -1, sqliteTransient)
  }

  func bind(_ index: Int32, _ value: Int) {
    sqlite3_bind_int64(handle, index, Int64(value))
  }

  func bind(_ index: Int32, _ value: Double) {
    sqlite3_bind_double(handle, index, value)
  }

  /// 前進一列。有列回傳 true；`SQLITE_DONE` 回傳 false；其餘拋錯。
  func step() throws -> Bool {
    let rc = sqlite3_step(handle)
    switch rc {
    case SQLITE_ROW: return true
    case SQLITE_DONE: return false
    default:
      throw SQLiteConnection.mapError(rc, sql: sql, message: connection.lastErrorMessage)
    }
  }

  /// 執行不回傳列的陳述式（INSERT／UPDATE／DELETE）。
  func run() throws {
    while try step() {}
  }

  func reset() {
    sqlite3_reset(handle)
    sqlite3_clear_bindings(handle)
  }

  func columnText(_ index: Int32) -> String {
    guard let cString = sqlite3_column_text(handle, index) else { return "" }
    return String(cString: cString)
  }

  func columnInt(_ index: Int32) -> Int {
    Int(sqlite3_column_int64(handle, index))
  }

  func columnDouble(_ index: Int32) -> Double {
    sqlite3_column_double(handle, index)
  }
}
