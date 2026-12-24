// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Testing

@testable import LearningDBKit

/// 中文長期選字學習（`chinese_phrase_usage`）的單元測試。使用記憶體資料庫或暫存檔，互不干擾。
@Suite(.serialized)
struct UserLearningDatabaseChinesePhraseTests {
  private static let day: Double = 86_400
  private static let reading = "ㄢˋ-ㄐㄧㄢˋ"

  private static func removeDatabaseFiles(at url: URL) {
    for suffix in ["", "-wal", "-shm"] {
      try? FileManager.default.removeItem(atPath: url.path + suffix)
    }
  }

  // MARK: - Schema

  @Test
  func testSchema_VersionThreeCreatesChinesePhraseTable() throws {
    let db = try UserLearningDatabase.inMemory()
    #expect(UserLearningDatabase.currentSchemaVersion == 3)
    #expect(try db.tableNames().contains("chinese_phrase_usage"))
    #expect(try db.metaValue("schema_version") == "3")
  }

  @Test
  func testSchema_VersionOneFileIsUpgradedKeepingData() throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-LearningDBTests-v1-\(UUID().uuidString).sqlite")
    defer { Self.removeDatabaseFiles(at: url) }
    do {
      // 做出一份「v1」資料庫：留一筆英文詞、刪掉新表、把版本改回 1。
      let db = try UserLearningDatabase(path: url.path)
      db.bumpEnglishWord("claude", typedForm: "claude", scopes: [""], now: 1)
      db.flush()
      try db.queue.sync { try db.connection.exec("DROP TABLE chinese_phrase_usage;") }
      try db.setMeta("schema_version", "1")
      db.flush()
    }
    let upgraded = try UserLearningDatabase(path: url.path)
    #expect(try upgraded.metaValue("schema_version") == "3")
    #expect(try upgraded.tableNames().contains("chinese_phrase_usage"))
    #expect(upgraded.englishWordUsage(word: "claude", scope: "")?.userCount == 1)
    upgraded.recordChinesePhraseSelection(reading: Self.reading, value: "按鍵", scopes: [""], now: 2)
    upgraded.flush()
    #expect(try upgraded.rowCount(table: "chinese_phrase_usage") == 1)
  }

  @Test
  func testSchema_UpgradesVersionTwoWithoutLosingCountsOrTimes() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sqlite")
    defer { Self.removeDatabaseFiles(at: url) }
    do {
      let old = try SQLiteConnection(path: url.path)
      try old.exec("""
      CREATE TABLE schema_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
      INSERT INTO schema_meta VALUES ('schema_version', '2'), ('last_maintenance', '700');
      CREATE TABLE chinese_phrase_usage (
        scope TEXT NOT NULL, reading TEXT NOT NULL, value TEXT NOT NULL,
        user_count INTEGER NOT NULL, update_time REAL NOT NULL, PRIMARY KEY(scope, reading, value)
      );
      CREATE INDEX idx_cpu_rank ON chinese_phrase_usage (scope, reading, user_count DESC, update_time DESC);
      INSERT INTO chinese_phrase_usage VALUES
        ('', 'ㄢˋ-ㄐㄧㄢˋ', '按鍵', 9, 600), ('test.editor', 'ㄢˋ-ㄐㄧㄢˋ', '按鍵', 2, 800);
      """)
    }
    let upgraded = try UserLearningDatabase(path: url.path)
    #expect(try upgraded.metaValue("schema_version") == "3")
    #expect(try upgraded.metaValue("last_maintenance") == "700")
    let global = try #require(upgraded.chinesePhraseUsages(reading: Self.reading, scope: "").first)
    #expect(global.source == .legacy)
    #expect(global.userCount == 9)
    #expect(global.updateTime == 600)
    let local = try #require(upgraded.chinesePhraseUsages(reading: Self.reading, scope: "test.editor").first)
    #expect(local.userCount == 2)
    #expect(local.updateTime == 800)
    // 遷移當下沒有來源，下一次確認詞庫來源時沿用舊次數。未手選的詞只改時間。
    upgraded.recordChinesePhraseSelection(reading: Self.reading, value: "按鍵", scopes: [""], now: 900, source: .hidden)
    #expect(upgraded.touchChinesePhraseUsage(
      reading: Self.reading, value: "按鍵", scopes: ["test.editor"], now: 901, source: .custom
    ))
    upgraded.flush()
    let verified = try UserLearningDatabase(path: url.path)
    let all = verified.chinesePhraseUsages(reading: Self.reading, scope: "")
    let app = verified.chinesePhraseUsages(reading: Self.reading, scope: "test.editor")
    #expect(all.map(\.source) == [.hidden])
    #expect(all.map(\.userCount) == [10])
    #expect(app.map(\.source) == [.custom])
    #expect(app.map(\.userCount) == [2])
    #expect(app.first?.updateTime == 901)
  }

  // MARK: - 手動選字

  @Test
  func testSelection_PerSourceCountsAndTimesSurviveReopen() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sqlite")
    defer { Self.removeDatabaseFiles(at: url) }
    do {
      let db = try UserLearningDatabase(path: url.path)
      let scopes = ["", "test.editor"]
      for route: ChinesePhraseSource in [.standard, .custom, .hidden, .custom] {
        db.recordChinesePhraseSelection(reading: Self.reading, value: "按鍵", scopes: scopes, now: 20, source: route)
      }
      db.touchChinesePhraseUsage(reading: Self.reading, value: "按鍵", scopes: scopes, now: 30, source: .hidden)
      db.importChinesePhraseUsages([(Self.reading, "按鍵", 7)], now: 40, source: .standard)
      db.flush()
    }
    let reopened = try UserLearningDatabase(path: url.path)
    let global = reopened.chinesePhraseUsages(reading: Self.reading, scope: "")
    #expect(global.map(\.source) == [.standard, .custom, .hidden])
    #expect(global.map(\.userCount) == [7, 2, 1])
    #expect(global.map(\.updateTime) == [40, 20, 30])
    let app = reopened.chinesePhraseUsages(reading: Self.reading, scope: "test.editor")
    #expect(app.map(\.source) == [.custom, .hidden, .standard])
    #expect(app.map(\.userCount) == [2, 1, 1])
    #expect(app.map(\.updateTime) == [20, 30, 20])
    #expect(reopened.deleteChinesePhraseUsage(reading: Self.reading, value: "按鍵"))
    #expect(try reopened.rowCount(table: "chinese_phrase_usage") == 0)
  }

  @Test
  func testSelection_CountsEachHomophoneIndependently() throws {
    let db = try UserLearningDatabase.inMemory()
    db.recordChinesePhraseSelection(reading: Self.reading, value: "按鍵", scopes: [""], now: 10)
    #expect(db.chinesePhraseUsages(reading: Self.reading, scope: "").map(\.userCount) == [1])
    db.recordChinesePhraseSelection(reading: Self.reading, value: "按鍵", scopes: [""], now: 20)
    #expect(db.chinesePhraseUsages(reading: Self.reading, scope: "").first?.userCount == 2)
    // 首次選「案件」只記一次，兩次的「按鍵」仍排在前面。
    db.recordChinesePhraseSelection(reading: Self.reading, value: "案件", scopes: [""], now: 30)
    var usages = db.chinesePhraseUsages(reading: Self.reading, scope: "")
    #expect(usages.map(\.value) == ["按鍵", "案件"])
    #expect(usages.map(\.userCount) == [2, 1])
    // 再選一次才追平，由更新時間決定先後。
    db.recordChinesePhraseSelection(reading: Self.reading, value: "案件", scopes: [""], now: 40)
    usages = db.chinesePhraseUsages(reading: Self.reading, scope: "")
    #expect(usages.map(\.value) == ["案件", "按鍵"])
    #expect(usages.map(\.userCount) == [2, 2])
    #expect(usages.first?.updateTime == 40)
    // 快取與 SQL 一致。
    db.flush()
    #expect(try db.rowCount(table: "chinese_phrase_usage") == 2)
  }

  @Test
  func testSelection_DoesNotInheritImportedPeerCount() throws {
    let db = try UserLearningDatabase.inMemory()
    db.importChinesePhraseUsages([(reading: Self.reading, value: "按鍵", count: 30)], now: 1)
    db.recordChinesePhraseSelection(reading: Self.reading, value: "案件", scopes: [""], now: 2)
    let usages = db.chinesePhraseUsages(reading: Self.reading, scope: "")
    #expect(usages.map(\.value) == ["按鍵", "案件"])
    #expect(usages.map(\.userCount) == [30, 1])
  }

  @Test
  func testSelection_ScopesAreIndependentAndDeduplicated() throws {
    let db = try UserLearningDatabase.inMemory()
    db.recordChinesePhraseSelection(
      reading: Self.reading, value: "按鍵", scopes: ["", "com.example.a", ""], now: 1
    )
    db.recordChinesePhraseSelection(reading: Self.reading, value: "案件", scopes: ["com.example.a"], now: 2)
    #expect(db.chinesePhraseUsages(reading: Self.reading, scope: "").map(\.value) == ["按鍵"])
    #expect(
      db.chinesePhraseUsages(reading: Self.reading, scope: "com.example.a").map(\.value) == ["案件", "按鍵"]
    )
    #expect(db.chinesePhraseUsages(reading: Self.reading, scope: "com.example.b").isEmpty)
    db.flush()
    #expect(try db.rowCount(table: "chinese_phrase_usage") == 3)
  }

  /// 規格 F-17：持久化的超大次數（例如損毀或惡意的 `Int.max`）不得讓選字在加一時溢位崩潰：
  /// 匯入時先夾到上限，選字時次數飽和於上限；同次數時以較新的使用時間排前。
  @Test
  func testSelection_HugeCountsSaturateAtCapWithoutTrapping() throws {
    let cap = UserLearningDatabase.maxLearnedCount
    #expect(cap == 1_000_000)
    let db = try UserLearningDatabase.inMemory()
    db.importChinesePhraseUsages([(reading: Self.reading, value: "按鍵", count: Int.max)], now: 1)
    #expect(db.chinesePhraseUsages(reading: Self.reading, scope: "").first?.userCount == cap)
    db.recordChinesePhraseSelection(reading: Self.reading, value: "按鍵", scopes: [""], now: 2)
    #expect(db.chinesePhraseUsages(reading: Self.reading, scope: "").first?.userCount == cap)
    db.recordChinesePhraseSelection(reading: Self.reading, value: "案件", scopes: [""], now: 3)
    let usages = db.chinesePhraseUsages(reading: Self.reading, scope: "")
    #expect(usages.map(\.value) == ["按鍵", "案件"])
    #expect(usages.map(\.userCount) == [cap, 1])
    #expect(usages.first?.updateTime == 2)
    db.flush()
    #expect(try db.rowCount(table: "chinese_phrase_usage") == 2)
  }

  @Test
  func testSelection_EmptyInputsAreIgnored() throws {
    let db = try UserLearningDatabase.inMemory()
    db.recordChinesePhraseSelection(reading: "", value: "按鍵", scopes: [""], now: 1)
    db.recordChinesePhraseSelection(reading: Self.reading, value: "", scopes: [""], now: 1)
    db.flush()
    #expect(try db.rowCount(table: "chinese_phrase_usage") == 0)
  }

  // MARK: - 只更新時間

  @Test
  func testTouch_UpdatesTimeOnlyWhereRecorded() throws {
    let db = try UserLearningDatabase.inMemory()
    db.recordChinesePhraseSelection(reading: Self.reading, value: "按鍵", scopes: [""], now: 100)
    let touched = db.touchChinesePhraseUsage(
      reading: Self.reading, value: "按鍵", scopes: ["", "com.example.a"], now: 500
    )
    #expect(touched)
    let global = try #require(db.chinesePhraseUsages(reading: Self.reading, scope: "").first)
    #expect(global.userCount == 1)
    #expect(global.updateTime == 500)
    #expect(db.chinesePhraseUsages(reading: Self.reading, scope: "com.example.a").isEmpty)
    #expect(!db.touchChinesePhraseUsage(reading: Self.reading, value: "案件", scopes: [""], now: 600))
    db.flush()
    #expect(try db.rowCount(table: "chinese_phrase_usage") == 1)
  }

  @Test
  func testQuery_TiesAreBrokenByRecency() throws {
    let db = try UserLearningDatabase.inMemory()
    db.importChinesePhraseUsages([
      (reading: Self.reading, value: "案件", count: 3),
      (reading: Self.reading, value: "按鍵", count: 3),
    ], now: 100)
    db.touchChinesePhraseUsage(reading: Self.reading, value: "按鍵", scopes: [""], now: 200)
    #expect(db.chinesePhraseUsages(reading: Self.reading, scope: "").map(\.value) == ["按鍵", "案件"])
  }

  // MARK: - 匯入

  @Test
  func testBatchQuery_KeepsReadingOrderAndSourceForSameText() throws {
    let db = try UserLearningDatabase.inMemory()
    let app = "test.editor"
    let keys = ["ㄅㄨˊ-ㄕˋ", "ㄅㄨˋ-ㄕˋ"]
    db.recordChinesePhraseSelection(reading: keys[0], value: "不是", scopes: [app], now: 1, source: .hidden)
    db.recordChinesePhraseSelection(reading: keys[1], value: "不是", scopes: [app], now: 2, source: .standard)
    let usages = db.chinesePhraseUsages(readings: [keys[1], "ㄅㄨ", keys[0]], scope: app)
    #expect(usages.map(\.source) == [.standard, .hidden])
    #expect(usages.map(\.reading) == [keys[1], keys[0]])
    #expect(db.chinesePhraseUsages(readings: keys, scope: "").isEmpty)
  }

  @Test
  func testImport_KeepsMaxIsIdempotentAndCountsOnlyNewOrRaised() throws {
    let db = try UserLearningDatabase.inMemory()
    let first = db.importChinesePhraseUsages([
      (reading: Self.reading, value: "按鍵", count: 5),
      (reading: "ㄋㄧˇ", value: "妳", count: 2),
      (reading: "", value: "空", count: 1),
      (reading: "ㄋㄧˇ", value: "你", count: 0),
    ], now: 100)
    #expect(first == 2)
    let second = db.importChinesePhraseUsages([
      (reading: Self.reading, value: "按鍵", count: 3),
      (reading: "ㄋㄧˇ", value: "妳", count: 4),
    ], now: 200)
    #expect(second == 1) // 只有「妳」提高了。
    let anJian = try #require(db.chinesePhraseUsages(reading: Self.reading, scope: "").first)
    #expect(anJian.userCount == 5)
    #expect(anJian.updateTime == 200)
    #expect(db.chinesePhraseUsages(reading: "ㄋㄧˇ", scope: "").first?.userCount == 4)
    #expect(try db.rowCount(table: "chinese_phrase_usage") == 2)
  }

  // MARK: - 刪除（候選窗右鍵選單的減重與排除）

  /// 刪除某 (讀音, 字詞) 在所有範圍的紀錄（快取與 SQL），同讀音的其他字詞與其他讀音不受影響。
  @Test
  func testDelete_RemovesPhraseFromEveryScopeOnly() throws {
    let db = try UserLearningDatabase.inMemory()
    db.recordChinesePhraseSelection(reading: Self.reading, value: "按鍵", scopes: ["", "com.example.a"], now: 1)
    db.recordChinesePhraseSelection(reading: Self.reading, value: "案件", scopes: ["", "com.example.b"], now: 2)
    db.recordChinesePhraseSelection(reading: Self.reading, value: "按鍵", scopes: ["com.example.b"], now: 3)
    db.recordChinesePhraseSelection(reading: "ㄋㄧˇ", value: "妳", scopes: [""], now: 4)
    db.flush()
    #expect(try db.rowCount(table: "chinese_phrase_usage") == 6)
    #expect(db.deleteChinesePhraseUsage(reading: Self.reading, value: "按鍵"))
    #expect(db.chinesePhraseUsages(reading: Self.reading, scope: "").map(\.value) == ["案件"])
    #expect(db.chinesePhraseUsages(reading: Self.reading, scope: "com.example.a").isEmpty)
    #expect(db.chinesePhraseUsages(reading: Self.reading, scope: "com.example.b").map(\.value) == ["案件"])
    #expect(db.chinesePhraseUsages(reading: "ㄋㄧˇ", scope: "").map(\.value) == ["妳"])
    #expect(try db.rowCount(table: "chinese_phrase_usage") == 3)
    // 已無紀錄、空讀音或空字詞：不動資料，回傳 false。
    #expect(!db.deleteChinesePhraseUsage(reading: Self.reading, value: "按鍵"))
    #expect(!db.deleteChinesePhraseUsage(reading: "", value: "案件"))
    #expect(!db.deleteChinesePhraseUsage(reading: Self.reading, value: ""))
    #expect(try db.rowCount(table: "chinese_phrase_usage") == 3)
  }

  /// SQL 主鍵依位元組區分，資料庫可能存有 Unicode 正規等價的重複列（相容漢字 U+FA0C 與 U+5140「兀」）。
  /// 刪除時這些寫法一併刪除，包括只存在於尚未載入快取之範圍的寫法。
  @Test
  func testDelete_RemovesCanonicallyEquivalentDuplicatesInEveryScope() throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-LearningDBTests-cpu-delete-\(UUID().uuidString).sqlite")
    defer { Self.removeDatabaseFiles(at: url) }
    do {
      let db = try UserLearningDatabase(path: url.path)
      // ㄨˋ：第二次匯入以快取比對到第一筆，卻以新寫法另寫一列，故全域留下兩種寫法；App a 另有一列相容漢字。
      db.importChinesePhraseUsages([(reading: "ㄨˋ", value: "\u{FA0C}", count: 2)], now: 1)
      db.importChinesePhraseUsages([(reading: "ㄨˋ", value: "\u{5140}", count: 1)], now: 1)
      db.importChinesePhraseUsages([(reading: "ㄨˋ", value: "務", count: 1)], now: 1)
      db.recordChinesePhraseSelection(reading: "ㄨˋ", value: "\u{FA0C}", scopes: ["com.example.a"], now: 2)
      // ㄨ：相容漢字只存在於 App b，重開後該範圍不在快取內。
      db.importChinesePhraseUsages([(reading: "ㄨ", value: "\u{5140}", count: 1)], now: 1)
      db.recordChinesePhraseSelection(reading: "ㄨ", value: "\u{FA0C}", scopes: ["com.example.b"], now: 2)
      db.flush()
      #expect(try db.rowCount(table: "chinese_phrase_usage") == 6)
    }
    do {
      let reopened = try UserLearningDatabase(path: url.path)
      #expect(reopened.chinesePhraseUsages(reading: "ㄨˋ", scope: "").count == 3) // 兩種寫法都載回快取。
      #expect(reopened.deleteChinesePhraseUsage(reading: "ㄨˋ", value: "\u{5140}"))
      #expect(reopened.chinesePhraseUsages(reading: "ㄨˋ", scope: "").map(\.value) == ["務"])
      #expect(reopened.chinesePhraseUsages(reading: "ㄨˋ", scope: "com.example.a").isEmpty)
      #expect(reopened.deleteChinesePhraseUsage(reading: "ㄨ", value: "\u{5140}"))
      #expect(try reopened.rowCount(table: "chinese_phrase_usage") == 1)
    }
    // 再開一次確認 SQL 端也已刪除（含從未載入快取的 App b）。
    let verified = try UserLearningDatabase(path: url.path)
    #expect(verified.chinesePhraseUsages(reading: "ㄨ", scope: "com.example.b").isEmpty)
    #expect(verified.chinesePhraseUsages(reading: "ㄨˋ", scope: "").map(\.value) == ["務"])
  }

  // MARK: - 維護與清除

  @Test
  func testSupplementalWordsKeepOriginButShareTheCustomQuota() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sqlite")
    defer { Self.removeDatabaseFiles(at: url) }
    do {
      let db = try UserLearningDatabase(path: url.path)
      db.importChinesePhraseUsages([(Self.reading, "暗鍵", 3)], now: 1, source: .supplemental)
      db.importChinesePhraseUsages([(Self.reading, "按鍵", 2)], now: 1, source: .custom)
      db.importChinesePhraseUsages([(Self.reading, "案件", 1)], now: 1)
    }
    let reopened = try UserLearningDatabase(path: url.path, policy: .init(keepTopPerScope: 1))
    let all = reopened.chinesePhraseUsages(reading: Self.reading, scope: "")
    #expect(all.map(\.source) == [.supplemental, .custom, .standard])
    reopened.maintainChinesePhrasesOnClose(now: 2)
    let retained = reopened.chinesePhraseUsages(reading: Self.reading, scope: "")
    #expect(retained.map(\.value) == ["暗鍵", "案件"])
    #expect(retained.map(\.source) == [.supplemental, .standard])
  }

  @Test
  func testClosingPrunesEachSourceSeparatelyEvenAfterRecentMaintenance() throws {
    let db = try UserLearningDatabase.inMemory(policy: .init(keepTopPerScope: 1))
    let now = 20 * Self.day
    db.bumpEnglishWord("apple", typedForm: "Apple", scopes: [""], now: 0)
    db.importChinesePhraseUsages([
      ("ㄒㄧㄥˊ", "行", 6), ("ㄏㄤˊ", "行", 1), ("ㄒㄧㄥˊ", "形", 4),
    ], now: 0, source: .standard)
    db.importChinesePhraseUsages([("ㄒㄧㄥˊ", "型", 4), ("ㄒㄧㄥˊ", "行", 1)], now: 0, source: .custom)
    db.importChinesePhraseUsages([("ㄒㄧㄥˊ", "形", 8)], now: 0, source: .hidden)
    db.decayAndPrune(now: now - 10)
    let earlier = try db.metaValue("last_maintenance")
    let before = db.chinesePhraseUsages(reading: "ㄒㄧㄥˊ", scope: "")
    #expect(before.map(\.value) == ["形", "行", "型"])
    #expect(db.chinesePhraseUsages(reading: "ㄏㄤˊ", scope: "").first?.userCount == 1)
    db.maintainChinesePhrasesOnClose(now: now)
    let after = db.chinesePhraseUsages(reading: "ㄒㄧㄥˊ", scope: "")
    #expect(after.map(\.source) == [.hidden, .standard, .custom])
    #expect(after.map(\.userCount) == [4, 3, 2])
    #expect(db.englishWordUsage(word: "apple", scope: "")?.userCount == 1)
    #expect(try db.metaValue("last_maintenance") == earlier)
  }

  @Test
  func testMaintenance_HalvesOnceAtTwentyDaysAndHidesZeroCounts() throws {
    let db = try UserLearningDatabase.inMemory()
    let now = 60 * Self.day
    db.importChinesePhraseUsages([(reading: "ㄆㄚ", value: "趴", count: 5)], now: 0)
    db.importChinesePhraseUsages([
      (reading: "ㄅㄚ", value: "八", count: 1),
      (reading: "ㄈㄚ", value: "發", count: 5),
    ], now: now - 20 * Self.day)
    db.importChinesePhraseUsages([(reading: "ㄇㄚ", value: "媽", count: 5)], now: now - 19 * Self.day)
    db.decayAndPrune(now: now)
    db.decayAndPrune(now: now)
    #expect(db.chinesePhraseUsages(reading: "ㄆㄚ", scope: "").first?.userCount == 2)
    #expect(db.chinesePhraseUsages(reading: "ㄆㄚ", scope: "").first?.updateTime == now)
    #expect(db.chinesePhraseUsages(reading: "ㄈㄚ", scope: "").first?.userCount == 2)
    #expect(db.chinesePhraseUsages(reading: "ㄇㄚ", scope: "").first?.userCount == 5)
    #expect(db.chinesePhraseUsages(reading: "ㄅㄚ", scope: "").isEmpty)
    #expect(!db.touchChinesePhraseUsage(reading: "ㄅㄚ", value: "八", scopes: [""], now: now + 1))
    #expect(try db.rowCount(table: "chinese_phrase_usage") == 4)
    db.recordChinesePhraseSelection(reading: "ㄅㄚ", value: "八", scopes: [""], now: now + 2)
    #expect(db.chinesePhraseUsages(reading: "ㄅㄚ", scope: "").first?.userCount == 1)
  }

  @Test
  func testMaintenance_KeepsAllReadingsOfWordsRankedInTopRowsForEachScope() throws {
    #expect(MaintenancePolicy.default.keepTopPerScope == 2_000)
    let db = try UserLearningDatabase.inMemory(policy: .init(keepTopPerScope: 2))
    db.importChinesePhraseUsages([
      (reading: "ㄒㄧㄥˊ", value: "行", count: 5),
      (reading: "ㄏㄤˊ", value: "行", count: 4),
      (reading: "ㄒㄧㄥˊ", value: "型", count: 3),
      (reading: "ㄒㄧㄥˋ", value: "行", count: 1),
    ], now: 10)
    let app = "com.example.a"
    db.recordChinesePhraseSelection(reading: "ㄒㄧㄥˊ", value: "行", scopes: [app], now: 10)
    db.recordChinesePhraseSelection(reading: "ㄒㄧㄥˊ", value: "型", scopes: [app], now: 20)
    db.recordChinesePhraseSelection(reading: "ㄒㄧㄥˊ", value: "形", scopes: [app], now: 30)
    db.decayAndPrune(now: 40)
    // 全域前兩列都是「行」，保留三種讀音。「型」僅在 app 範圍內入選。
    #expect(db.chinesePhraseUsages(reading: "ㄒㄧㄥˊ", scope: "").map(\.value) == ["行"])
    #expect(db.chinesePhraseUsages(reading: "ㄏㄤˊ", scope: "").first?.userCount == 4)
    #expect(db.chinesePhraseUsages(reading: "ㄒㄧㄥˋ", scope: "").first?.userCount == 1)
    #expect(db.chinesePhraseUsages(reading: "ㄒㄧㄥˊ", scope: app).map(\.value) == ["形", "型"])
    #expect(try db.rowCount(table: "chinese_phrase_usage") == 5)
  }

  @Test
  func testClearAll_EmptiesChinesePhrases() throws {
    let db = try UserLearningDatabase.inMemory()
    db.recordChinesePhraseSelection(
      reading: Self.reading, value: "按鍵", scopes: ["", "com.example.a"], now: 1
    )
    db.clearAll()
    #expect(db.chinesePhraseUsages(reading: Self.reading, scope: "").isEmpty)
    #expect(db.chinesePhraseUsages(reading: Self.reading, scope: "com.example.a").isEmpty)
    #expect(try db.rowCount(table: "chinese_phrase_usage") == 0)
  }

  @Test
  func testPersistence_ReopenRestoresGlobalAndAppScopes() throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-LearningDBTests-cpu-\(UUID().uuidString).sqlite")
    defer { Self.removeDatabaseFiles(at: url) }
    do {
      let db = try UserLearningDatabase(path: url.path)
      db.recordChinesePhraseSelection(
        reading: Self.reading, value: "按鍵", scopes: ["", "com.example.a"], now: 7
      )
      db.flush()
    }
    let reopened = try UserLearningDatabase(path: url.path)
    #expect(reopened.chinesePhraseUsages(reading: Self.reading, scope: "").first?.value == "按鍵")
    #expect(reopened.chinesePhraseUsages(reading: Self.reading, scope: "com.example.a").first?.updateTime == 7)
  }
}
