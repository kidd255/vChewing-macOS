// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import CSQLite3Lib
import Foundation

/// 以 SQLite C API 在暫存目錄建立合成的 ASUS 資料庫檔。
enum AsusFixtureBuilder {
  struct Handle {
    let url: URL
    /// 若資料庫建在專屬暫存目錄（WAL 變體），連同目錄一起移除。
    var directory: URL? = nil
    func remove() {
      try? FileManager.default.removeItem(at: directory ?? url)
    }
  }

  static func make(named name: String, sql: String) throws -> Handle {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("AsusFixture-\(name)-\(UUID().uuidString).db")
    var db: OpaquePointer?
    guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else {
      throw NSError(domain: "AsusFixtureBuilder", code: 1)
    }
    defer { sqlite3_close(db) }
    var errorMessage: UnsafeMutablePointer<CChar>?
    guard sqlite3_exec(db, sql, nil, nil, &errorMessage) == SQLITE_OK else {
      let message = errorMessage.map { String(cString: $0) } ?? "unknown"
      sqlite3_free(errorMessage)
      throw NSError(domain: "AsusFixtureBuilder", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
    }
    return Handle(url: url)
  }

  /// 寫入任意內容的非 SQLite 檔。
  static func makeGarbage(named name: String) throws -> Handle {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("AsusFixture-\(name)-\(UUID().uuidString).db")
    try Data("this is definitely not a sqlite database file, padding padding padding padding".utf8).write(to: url)
    return Handle(url: url)
  }

  /// SQLite 檔案標頭（第 56～59 位元組）記載的文字編碼。
  enum TextEncoding: UInt32 {
    case utf8 = 1
    case utf16LittleEndian = 2
    case utf16BigEndian = 3
  }

  /// 直接讀取檔案標頭判定編碼，不經由 SQLite，以免受編譯旗標影響。
  static func textEncoding(of url: URL) throws -> TextEncoding? {
    let header = try FileHandle(forReadingFrom: url).read(upToCount: 60) ?? Data()
    guard header.count >= 60 else { return nil }
    let raw = header[56 ..< 60].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    return TextEncoding(rawValue: raw)
  }

  /// 建立 UTF-16LE 編碼的合成資料庫，模擬 ASUS 智慧輸入法的匯出檔。
  /// `PRAGMA encoding` 必須在建立任何資料表之前執行，否則不會生效。
  static func makeUTF16(named name: String, sql: String) throws -> Handle {
    try make(named: name, sql: "PRAGMA encoding='UTF-16le';\n" + sql)
  }

  /// 在專屬暫存目錄以 WAL 日誌模式建立合成資料庫，並確保 `-wal`／`-shm` 旁檔留存，
  /// 模擬 ASUS 解密匯出檔的狀態（主檔已 checkpoint 完整、旁檔仍在）。
  static func makeWAL(named name: String, sql: String) throws -> Handle {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("AsusFixtureWAL-\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent("\(name).db")
    var db: OpaquePointer?
    guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else {
      throw NSError(domain: "AsusFixtureBuilder", code: 1)
    }
    var errorMessage: UnsafeMutablePointer<CChar>?
    let script = "PRAGMA journal_mode=WAL;\n" + sql + "\nPRAGMA wal_checkpoint(TRUNCATE);"
    guard sqlite3_exec(db, script, nil, nil, &errorMessage) == SQLITE_OK else {
      let message = errorMessage.map { String(cString: $0) } ?? "unknown"
      sqlite3_free(errorMessage)
      sqlite3_close(db)
      throw NSError(domain: "AsusFixtureBuilder", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
    }
    sqlite3_close(db)
    // 最後一條連線關閉時 SQLite 可能會刪掉旁檔；補回空的 -wal 與零值 -shm，維持「旁檔存在」的情境。
    for (suffix, size) in [("-wal", 0), ("-shm", 32_768)] {
      let sidecarPath = url.path + suffix
      if !FileManager.default.fileExists(atPath: sidecarPath) {
        try Data(count: size).write(to: URL(fileURLWithPath: sidecarPath))
      }
    }
    return Handle(url: url, directory: directory)
  }

  static let zhuyinSchemaAndRows = """
  CREATE TABLE 'ZhuYin_record_tsi_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'ZhuYin_hidden_record_tsi_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'ZhuYin_user_customized_tsi_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'ZhuYin_user_personalized_tsi_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'chrome.exe_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'shortcut' (phrase TEXT NOT NULL, keys TEXT NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  INSERT INTO 'ZhuYin_record_tsi_CH' (tsi, bpmf, count, user_count) VALUES ('定食', 'ㄉㄧㄥˋㄕˊ', 20, 1), ('我再', 'ㄨㄛˇㄗㄞˋ', 292, 2);
  INSERT INTO 'ZhuYin_hidden_record_tsi_CH' (tsi, bpmf, count, user_count) VALUES ('美股', 'ㄇㄟˇㄍㄨˇ', 191, 1);
  INSERT INTO 'ZhuYin_user_customized_tsi_CH' (tsi, bpmf, count, user_count) VALUES ('午餐定食', 'ㄨˇㄘㄢ ㄉㄧㄥˋㄕˊ', 0, 1);
  INSERT INTO 'chrome.exe_CH' (tsi, bpmf, count, user_count) VALUES ('定食', 'ㄉㄧㄥˋㄕˊ', 20, 4);
  INSERT INTO 'shortcut' (phrase, keys, user_count) VALUES ('感謝您的幫忙', 'tks', 0), ('王小明', 'name1', 0);
  """

  static let englishSchemaAndRows = """
  CREATE TABLE 'word_record_EN' (word TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'proper_nouns_record_EN' (word TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'user_customized_EN' (word TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'LINE.exe_EN' (word TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  INSERT INTO 'word_record_EN' (word, count, user_count) VALUES ('skill', 319, 6), ('run build', 12, 1);
  INSERT INTO 'proper_nouns_record_EN' (word, count, user_count) VALUES ('linux', 208, 5);
  INSERT INTO 'user_customized_EN' (word, count, user_count) VALUES ('user@example.com', 0, 2);
  INSERT INTO 'LINE.exe_EN' (word, count, user_count) VALUES ('skill', 319, 9);
  """

  static let mixSchemaAndRows = """
  CREATE TABLE 'DailyUsage_BIStorage' (duration INTEGER DEFAULT 0, date DATE NOT NULL UNIQUE DEFAULT CURRENT_DATE);
  CREATE TABLE 'Rollback_RB' (engvkey TEXT NOT NULL, prefstring TEXT NOT NULL, prefixstring TEXT, count INTEGER, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'LINE.exe_RB' (engvkey TEXT NOT NULL, prefstring TEXT NOT NULL, prefixstring TEXT, count INTEGER, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  INSERT INTO 'Rollback_RB' (engvkey, prefstring, prefixstring, count) VALUES ('ai', 'ai', '我', 2), ('ai', 'ㄇㄛ', '你', NULL), ('su3', 'su3', NULL, 1);
  INSERT INTO 'LINE.exe_RB' (engvkey, prefstring, prefixstring, count) VALUES ('ai', 'ai', '我', 5);
  """

  static let unrelatedSchema = """
  CREATE TABLE 'notes' (id INTEGER PRIMARY KEY, body TEXT);
  """
}
