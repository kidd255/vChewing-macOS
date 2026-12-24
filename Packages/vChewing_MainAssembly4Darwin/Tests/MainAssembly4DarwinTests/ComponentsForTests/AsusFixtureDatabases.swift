// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import CSQLite3Lib
import Foundation

/// 以 SQLite C API 在暫存目錄建立合成的 ASUS 學習資料庫檔，供匯入器測試使用。
enum AsusFixtureDatabases {
  struct Handle {
    let url: URL
    func remove() {
      try? FileManager.default.removeItem(at: url)
    }
  }

  static func make(named name: String, sql: String) throws -> Handle {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-AsusFixture-\(name)-\(UUID().uuidString).db")
    var db: OpaquePointer?
    guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else {
      throw NSError(domain: "AsusFixtureDatabases", code: 1)
    }
    defer { sqlite3_close(db) }
    var errorMessage: UnsafeMutablePointer<CChar>?
    guard sqlite3_exec(db, sql, nil, nil, &errorMessage) == SQLITE_OK else {
      let message = errorMessage.map { String(cString: $0) } ?? "unknown"
      sqlite3_free(errorMessage)
      throw NSError(domain: "AsusFixtureDatabases", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
    }
    return Handle(url: url)
  }

  static func makeGarbage(named name: String) throws -> Handle {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-AsusFixture-\(name)-\(UUID().uuidString).db")
    try Data("this is definitely not a sqlite database file, padding padding padding padding".utf8).write(to: url)
    return Handle(url: url)
  }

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
  INSERT INTO 'Rollback_RB' (engvkey, prefstring, prefixstring, count) VALUES ('ai', 'ai', '我', 2), ('ai', 'ㄇㄛ', '你', NULL), ('su3', 'su3', NULL, 1), ('', 'x', NULL, 1);
  INSERT INTO 'LINE.exe_RB' (engvkey, prefstring, prefixstring, count) VALUES ('ai', 'ai', '我', 5);
  """

  static let unrelatedSchema = """
  CREATE TABLE 'notes' (id INTEGER PRIMARY KEY, body TEXT);
  """

  static let zhuyinSchemaAndRows = """
  CREATE TABLE 'ZhuYin_record_tsi_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'ZhuYin_hidden_record_tsi_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'ZhuYin_user_customized_tsi_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'ZhuYin_user_personalized_tsi_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'chrome.exe_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'shortcut' (phrase TEXT NOT NULL, keys TEXT NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  INSERT INTO 'ZhuYin_record_tsi_CH' (tsi, bpmf, count, user_count) VALUES ('樹', 'ㄕㄨˋ', 100, 2), ('數', 'ㄕㄨˋ', 100, 1);
  INSERT INTO 'ZhuYin_user_customized_tsi_CH' (tsi, bpmf, count, user_count) VALUES ('樹果', 'ㄕㄨˋㄍㄨㄛˇ', 0, 1), ('漲', 'ㄕㄨˋ', 0, 1), ('樹', 'ㄕㄨ', 0, 1), ('樹', 'ㄕㄨˋㄒㄧㄣ', 0, 1), ('冬新', 'ㄉㄨㄥ ㄒㄧㄣ ', 0, 1);
  INSERT INTO 'chrome.exe_CH' (tsi, bpmf, count, user_count) VALUES ('樹', 'ㄕㄨˋ', 100, 5);
  INSERT INTO 'shortcut' (phrase, keys, user_count) VALUES ('感謝您的幫忙', 'tks', 0), ('王小明', 'name1', 0), ('Xiaoming Wang', 'name3', 0);
  """

  /// 預設詞（數）的使用次數高於同音的非預設詞（樹）。
  static let zhuyinDefaultLeadsSchemaAndRows = """
  CREATE TABLE 'ZhuYin_record_tsi_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  INSERT INTO 'ZhuYin_record_tsi_CH' (tsi, bpmf, count, user_count) VALUES ('數', 'ㄕㄨˋ', 100, 9), ('樹', 'ㄕㄨˋ', 100, 3);
  """

  /// ㄕㄨˋ 只有預設詞（數）一列，沒有同音的非預設詞。
  static let zhuyinDefaultOnlySchemaAndRows = """
  CREATE TABLE 'ZhuYin_record_tsi_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  INSERT INTO 'ZhuYin_record_tsi_CH' (tsi, bpmf, count, user_count) VALUES ('數', 'ㄕㄨˋ', 100, 9);
  """

  /// ㄕㄨˋ 只有同音的非預設詞（樹）一列，沒有預設詞；與 `zhuyinDefaultOnlySchemaAndRows` 一起匯入時，
  /// 預設詞與同音詞分屬不同檔案。
  static let zhuyinHomophoneOnlySchemaAndRows = """
  CREATE TABLE 'ZhuYin_record_tsi_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  INSERT INTO 'ZhuYin_record_tsi_CH' (tsi, bpmf, count, user_count) VALUES ('樹', 'ㄕㄨˋ', 100, 3);
  """
}
