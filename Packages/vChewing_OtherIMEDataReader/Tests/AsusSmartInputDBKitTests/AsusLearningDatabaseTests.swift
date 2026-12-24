// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Testing

@testable import AsusSmartInputDBKit

@Suite(.serialized)
struct AsusLearningDatabaseTests {
  typealias Kit = AsusSmartInputDBKit

  @Test
  func testOpen_DetectsKindByTableNames() throws {
    let zhuyin = try AsusFixtureBuilder.make(named: "zhuyin", sql: AsusFixtureBuilder.zhuyinSchemaAndRows)
    let english = try AsusFixtureBuilder.make(named: "english", sql: AsusFixtureBuilder.englishSchemaAndRows)
    let mix = try AsusFixtureBuilder.make(named: "mix", sql: AsusFixtureBuilder.mixSchemaAndRows)
    defer { zhuyin.remove(); english.remove(); mix.remove() }
    #expect(try Kit.AsusLearningDatabase(path: zhuyin.url.path).kind == .zhuyin)
    #expect(try Kit.AsusLearningDatabase(path: english.url.path).kind == .english)
    #expect(try Kit.AsusLearningDatabase(path: mix.url.path).kind == .mix)
  }

  @Test
  func testOpen_RejectsUnrelatedAndGarbageFiles() throws {
    let unrelated = try AsusFixtureBuilder.make(named: "unrelated", sql: AsusFixtureBuilder.unrelatedSchema)
    let garbage = try AsusFixtureBuilder.makeGarbage(named: "garbage")
    defer { unrelated.remove(); garbage.remove() }
    do {
      _ = try Kit.AsusLearningDatabase(path: unrelated.url.path)
      Issue.record("無 ASUS 表的資料庫理應被拒絕。")
    } catch let error as Kit.DatabaseError {
      #expect(error == .notAnAsusDatabase)
    }
    do {
      _ = try Kit.AsusLearningDatabase(path: garbage.url.path)
      Issue.record("非 SQLite 檔理應被拒絕。")
    } catch Kit.DatabaseError.openFailed(let message) {
      #expect(!message.isEmpty)
    } catch {
      Issue.record("預期 openFailed，實得 \(error)。")
    }
  }

  /// 沙盒下開檔面板只授權被選取的主檔，`-wal`／`-shm` 旁檔與所在資料夾都碰不到；
  /// 以「旁檔不可讀、資料夾不可寫」模擬，讀取器仍須能開檔並讀出資料。
  @Test
  func testOpen_WALDatabaseWhoseSidecarsAreInaccessible() throws {
    // root 不受檔案權限限制，無法模擬此情境；直接略過。
    guard getuid() != 0 else { return }
    let fixture = try AsusFixtureBuilder.makeWAL(
      named: "english-wal", sql: AsusFixtureBuilder.englishSchemaAndRows
    )
    let fileManager = FileManager.default
    let directory = try #require(fixture.directory)
    let sidecars = ["-wal", "-shm"].map { fixture.url.path + $0 }
    defer {
      try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
      sidecars.forEach { try? fileManager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: $0) }
      fixture.remove()
    }
    for sidecar in sidecars {
      try fileManager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: sidecar)
    }
    try fileManager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
    let database = try Kit.AsusLearningDatabase(path: fixture.url.path)
    #expect(database.kind == .english)
    let words = try database.fetchEnglishEntries().map(\.word)
    #expect(words.contains("skill"))
  }

  /// ASUS 的解密匯出檔是 UTF-16LE 編碼；自帶的 SQLite 若關閉 UTF-16 支援，
  /// 讀取 `sqlite_master` 時表名會在第一個 NUL 位元組處被截斷，
  /// 導致 `malformed database schema (w)` 之類的錯誤。
  @Test
  func testOpen_UTF16EncodedDatabase() throws {
    let fixture = try AsusFixtureBuilder.makeUTF16(
      named: "english-utf16", sql: AsusFixtureBuilder.englishSchemaAndRows
    )
    defer { fixture.remove() }
    #expect(try AsusFixtureBuilder.textEncoding(of: fixture.url) == .utf16LittleEndian)
    let database = try Kit.AsusLearningDatabase(path: fixture.url.path)
    #expect(database.kind == .english)
    #expect(try database.fetchEnglishEntries().map(\.word).contains("skill"))
  }

  @Test
  func testChinese_ReadsAllTablesIncludingPerApp() throws {
    let fixture = try AsusFixtureBuilder.make(named: "zhuyin", sql: AsusFixtureBuilder.zhuyinSchemaAndRows)
    defer { fixture.remove() }
    let db = try Kit.AsusLearningDatabase(path: fixture.url.path)
    let entries = try db.fetchChineseEntries()
    #expect(entries.count == 5)
    #expect(entries.contains(.init(phrase: "我再", rawReading: "ㄨㄛˇㄗㄞˋ", factoryCount: 292, userCount: 2, source: .record)))
    #expect(entries.contains(.init(phrase: "美股", rawReading: "ㄇㄟˇㄍㄨˇ", factoryCount: 191, userCount: 1, source: .hiddenRecord)))
    #expect(entries.contains(.init(phrase: "午餐定食", rawReading: "ㄨˇㄘㄢ ㄉㄧㄥˋㄕˊ", factoryCount: 0, userCount: 1, source: .userCustomized)))
    #expect(entries.contains(.init(phrase: "定食", rawReading: "ㄉㄧㄥˋㄕˊ", factoryCount: 20, userCount: 4, source: .perApp(table: "chrome.exe_CH"))))
    // 英文檔上不得回傳中文列。
    let english = try AsusFixtureBuilder.make(named: "english", sql: AsusFixtureBuilder.englishSchemaAndRows)
    defer { english.remove() }
    #expect(try Kit.AsusLearningDatabase(path: english.url.path).fetchChineseEntries().isEmpty)
  }

  @Test
  func testShortcuts_ReadsPhraseAndKeys() throws {
    let fixture = try AsusFixtureBuilder.make(named: "zhuyin", sql: AsusFixtureBuilder.zhuyinSchemaAndRows)
    defer { fixture.remove() }
    let shortcuts = try Kit.AsusLearningDatabase(path: fixture.url.path).fetchShortcuts()
    #expect(shortcuts == [.init(phrase: "感謝您的幫忙", keys: "tks"), .init(phrase: "王小明", keys: "name1")])
  }

  @Test
  func testEnglish_ReadsAllTablesIncludingPerApp() throws {
    let fixture = try AsusFixtureBuilder.make(named: "english", sql: AsusFixtureBuilder.englishSchemaAndRows)
    defer { fixture.remove() }
    let entries = try Kit.AsusLearningDatabase(path: fixture.url.path).fetchEnglishEntries()
    #expect(entries.count == 5)
    #expect(entries.contains(.init(word: "skill", factoryCount: 319, userCount: 6, source: .record)))
    #expect(entries.contains(.init(word: "linux", factoryCount: 208, userCount: 5, source: .properNouns)))
    #expect(entries.contains(.init(word: "user@example.com", factoryCount: 0, userCount: 2, source: .userCustomized)))
    #expect(entries.contains(.init(word: "skill", factoryCount: 319, userCount: 9, source: .perApp(table: "LINE.exe_EN"))))
  }

  @Test
  func testRollback_ReadsNullsAndPerApp() throws {
    let fixture = try AsusFixtureBuilder.make(named: "mix", sql: AsusFixtureBuilder.mixSchemaAndRows)
    defer { fixture.remove() }
    let entries = try Kit.AsusLearningDatabase(path: fixture.url.path).fetchRollbackEntries()
    #expect(entries.count == 4)
    #expect(entries.contains(.init(keySequence: "ai", interpretation: "ai", context: "我", count: 2, source: .record)))
    // NULL count → 1；NULL prefixstring → ""。
    #expect(entries.contains(.init(keySequence: "ai", interpretation: "ㄇㄛ", context: "你", count: 1, source: .record)))
    #expect(entries.contains(.init(keySequence: "su3", interpretation: "su3", context: "", count: 1, source: .record)))
    #expect(entries.contains(.init(keySequence: "ai", interpretation: "ai", context: "我", count: 5, source: .perApp(table: "LINE.exe_RB"))))
  }
}
