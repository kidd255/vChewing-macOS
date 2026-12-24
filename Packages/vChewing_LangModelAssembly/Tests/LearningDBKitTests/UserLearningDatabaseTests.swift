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

/// 使用者學習資料庫（SQLite）的單元測試。全部使用記憶體資料庫，互不干擾。
@Suite(.serialized)
struct UserLearningDatabaseTests {
  // MARK: - Schema

  @Test
  func testSchema_BootstrapCreatesTablesAndMeta() throws {
    let db = try UserLearningDatabase.inMemory()
    let tables = try db.tableNames()
    #expect(tables.contains("schema_meta"))
    #expect(tables.contains("english_word_usage"))
    #expect(tables.contains("interpretation_preference"))
    #expect(try db.metaValue("schema_version") == "\(UserLearningDatabase.currentSchemaVersion)")
    #expect(try db.metaValue("last_maintenance") == "0")
  }

  @Test
  func testSchema_ReopeningSameFileKeepsMeta() throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-LearningDBTests-\(UUID().uuidString).sqlite")
    defer {
      try? FileManager.default.removeItem(at: url)
      try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + "-wal"))
      try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + "-shm"))
    }
    do {
      let first = try UserLearningDatabase(path: url.path)
      try first.setMeta("last_maintenance", "12345")
      first.flush()
    }
    let second = try UserLearningDatabase(path: url.path)
    #expect(try second.metaValue("last_maintenance") == "12345")
  }

  @Test
  func testSchema_NonSQLiteFileThrowsCorruptDatabase() throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-LearningDBTests-garbage-\(UUID().uuidString).sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    try Data("this is not a sqlite database, just some text padding".utf8).write(to: url)
    do {
      _ = try UserLearningDatabase(path: url.path)
      Issue.record("開啟非 SQLite 檔案理應拋錯。")
    } catch let LearningDBError.corruptDatabase(message) {
      #expect(!message.isEmpty)
    } catch {
      Issue.record("預期 corruptDatabase，實得 \(error)。")
    }
  }

  @Test
  func testSchema_NewerSchemaVersionIsRejected() throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-LearningDBTests-newer-\(UUID().uuidString).sqlite")
    defer {
      try? FileManager.default.removeItem(at: url)
      try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + "-wal"))
      try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + "-shm"))
    }
    do {
      let db = try UserLearningDatabase(path: url.path)
      try db.setMeta("schema_version", "\(UserLearningDatabase.currentSchemaVersion + 1)")
      db.flush()
    }
    do {
      _ = try UserLearningDatabase(path: url.path)
      Issue.record("較新的 schema 版本理應被拒絕。")
    } catch let error as LearningDBError {
      #expect(error == .unsupportedSchemaVersion(UserLearningDatabase.currentSchemaVersion + 1))
    } catch {
      Issue.record("預期 LearningDBError，實得 \(error)。")
    }
  }

  @Test
  func testClearAll_EmptiesTablesAndKeepsMeta() throws {
    let db = try UserLearningDatabase.inMemory()
    db.clearAll()
    #expect(try db.rowCount(table: "english_word_usage") == 0)
    #expect(try db.rowCount(table: "interpretation_preference") == 0)
    #expect(try db.metaValue("schema_version") == "\(UserLearningDatabase.currentSchemaVersion)")
  }

  // MARK: - english_word_usage

  @Test
  func testEnglish_BumpInsertsThenIncrementsAndUpdatesTypedForm() throws {
    let db = try UserLearningDatabase.inMemory()
    db.bumpEnglishWord("claude", typedForm: "claude", scopes: [""], now: 1_000)
    let first = try #require(db.englishWordUsage(word: "claude", scope: ""))
    #expect(first.userCount == 1)
    #expect(first.typedForm == "claude")
    #expect(first.updateTime == 1_000)

    db.bumpEnglishWord("claude", typedForm: "Claude", scopes: [""], now: 2_000)
    let second = try #require(db.englishWordUsage(word: "claude", scope: ""))
    #expect(second.userCount == 2)
    #expect(second.typedForm == "Claude")
    #expect(second.updateTime == 2_000)

    // 快取與 SQL 一致。
    db.flush()
    #expect(try db.rowCount(table: "english_word_usage") == 1)
  }

  @Test
  func testEnglish_ScopesAreIndependentAndDeduplicated() throws {
    let db = try UserLearningDatabase.inMemory()
    db.bumpEnglishWord("skill", typedForm: "skill", scopes: ["", "com.example.a", ""], now: 1)
    db.bumpEnglishWord("skill", typedForm: "skill", scopes: ["com.example.a"], now: 2)
    #expect(db.englishWordUsage(word: "skill", scope: "")?.userCount == 1)
    #expect(db.englishWordUsage(word: "skill", scope: "com.example.a")?.userCount == 2)
    #expect(db.englishWordUsage(word: "skill", scope: "com.example.b") == nil)
    db.flush()
    #expect(try db.rowCount(table: "english_word_usage") == 2)
  }

  @Test
  func testEnglish_AllUsageForScopeAndLazyScopeLoading() throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-LearningDBTests-english-\(UUID().uuidString).sqlite")
    defer {
      try? FileManager.default.removeItem(at: url)
      try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + "-wal"))
      try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + "-shm"))
    }
    do {
      let writer = try UserLearningDatabase(path: url.path)
      writer.bumpEnglishWord("alpha", typedForm: "Alpha", scopes: ["", "com.example.a"], now: 1)
      writer.bumpEnglishWord("beta", typedForm: "beta", scopes: ["com.example.a"], now: 2)
      writer.flush()
    }
    // 重新開檔：全域 scope 立即可讀；逐程式 scope 首次查詢時才載入。
    let reader = try UserLearningDatabase(path: url.path)
    #expect(reader.allEnglishWordUsage(scope: "").keys.sorted() == ["alpha"])
    let appScope = reader.allEnglishWordUsage(scope: "com.example.a")
    #expect(appScope.keys.sorted() == ["alpha", "beta"])
    #expect(appScope["alpha"]?.typedForm == "Alpha")
  }

  @Test
  func testEnglish_CachedScopeCountIsBounded() throws {
    let db = try UserLearningDatabase.inMemory()
    (0 ..< (UserLearningDatabase.maxCachedScopes + 3)).forEach { index in
      db.bumpEnglishWord("w", typedForm: "w", scopes: ["com.example.\(index)"], now: Double(index))
    }
    db.flush()
    #expect(db.englishScopeOrder.count == UserLearningDatabase.maxCachedScopes)
    // 被淘汰的 scope 仍可從 SQL 重新載入。
    #expect(db.englishWordUsage(word: "w", scope: "com.example.0")?.userCount == 1)
  }

  @Test
  func testEnglish_EmptyWordIsIgnored() throws {
    let db = try UserLearningDatabase.inMemory()
    db.bumpEnglishWord("", typedForm: "", scopes: [""], now: 1)
    db.flush()
    #expect(try db.rowCount(table: "english_word_usage") == 0)
  }

  // MARK: - interpretation_preference

  @Test
  func testInterpretation_BumpAndStrictContextLookup() throws {
    let db = try UserLearningDatabase.inMemory()
    db.bumpInterpretation(keyseq: "ai", context: "我", interpretation: "english", scopes: [""], now: 1)
    db.bumpInterpretation(keyseq: "ai", context: "我", interpretation: "english", scopes: [""], now: 2)
    db.bumpInterpretation(keyseq: "ai", context: "你", interpretation: "phonetic", scopes: [""], now: 3)

    let hits = db.interpretations(keyseq: "ai", context: "我", scope: "")
    #expect(hits.count == 1)
    #expect(hits.first?.interpretation == "english")
    #expect(hits.first?.count == 2)
    #expect(hits.first?.updateTime == 2)
    // 上下文不同者不得命中。
    #expect(db.interpretations(keyseq: "ai", context: "", scope: "").isEmpty)
    #expect(db.interpretations(keyseq: "ai", context: "你", scope: "").first?.interpretation == "phonetic")
    db.flush()
    #expect(try db.rowCount(table: "interpretation_preference") == 2)
  }

  @Test
  func testInterpretation_SortByCountThenRecency() throws {
    let db = try UserLearningDatabase.inMemory()
    db.bumpInterpretation(keyseq: "ai", context: "", interpretation: "english", scopes: [""], now: 1)
    db.bumpInterpretation(keyseq: "ai", context: "", interpretation: "phonetic", scopes: [""], now: 2)
    // 同為 1 次：較新的 phonetic 排前。
    #expect(db.interpretations(keyseq: "ai", context: "", scope: "").first?.interpretation == "phonetic")
    db.bumpInterpretation(keyseq: "ai", context: "", interpretation: "english", scopes: [""], now: 3)
    // english 2 次 > phonetic 1 次。
    #expect(db.interpretations(keyseq: "ai", context: "", scope: "").first?.interpretation == "english")
  }

  @Test
  func testInterpretation_ScopesAreIndependent() throws {
    let db = try UserLearningDatabase.inMemory()
    db.bumpInterpretation(
      keyseq: "ai", context: "", interpretation: "english", scopes: ["", "com.example.a"], now: 1
    )
    #expect(db.interpretations(keyseq: "ai", context: "", scope: "").count == 1)
    #expect(db.interpretations(keyseq: "ai", context: "", scope: "com.example.a").count == 1)
    #expect(db.interpretations(keyseq: "ai", context: "", scope: "com.example.b").isEmpty)
  }

  @Test
  func testInterpretation_EmptyKeyseqIsIgnored() throws {
    let db = try UserLearningDatabase.inMemory()
    db.bumpInterpretation(keyseq: "", context: "", interpretation: "english", scopes: [""], now: 1)
    db.flush()
    #expect(try db.rowCount(table: "interpretation_preference") == 0)
  }

  // MARK: - 批次匯入（MAX 合併）

  @Test
  func testMergeEnglish_InsertsThenKeepsMaxAndIsIdempotent() throws {
    let db = try UserLearningDatabase.inMemory()
    db.bumpEnglishWord("skill", typedForm: "skill", scopes: [""], now: 1)
    db.bumpEnglishWord("skill", typedForm: "skill", scopes: [""], now: 2) // 快取與 SQL 皆為 2。
    db.mergeEnglishWordUsage("skill", typedForm: "Skill", userCount: 9, scopes: [""], now: 10)
    let merged = try #require(db.englishWordUsage(word: "skill", scope: ""))
    #expect(merged.userCount == 9)
    #expect(merged.typedForm == "Skill")
    #expect(merged.updateTime == 10)
    // 較小的匯入值不得降低既有計數。
    db.mergeEnglishWordUsage("skill", typedForm: "skill", userCount: 3, scopes: [""], now: 11)
    #expect(db.englishWordUsage(word: "skill", scope: "")?.userCount == 9)
    // 同值重複匯入不變。
    db.mergeEnglishWordUsage("skill", typedForm: "skill", userCount: 9, scopes: [""], now: 12)
    #expect(db.englishWordUsage(word: "skill", scope: "")?.userCount == 9)
    // 新詞插入；空字串與零計數忽略。
    db.mergeEnglishWordUsage("linux", typedForm: "linux", userCount: 5, scopes: [""], now: 13)
    db.mergeEnglishWordUsage("", typedForm: "", userCount: 5, scopes: [""], now: 13)
    db.mergeEnglishWordUsage("zero", typedForm: "zero", userCount: 0, scopes: [""], now: 13)
    #expect(db.englishWordUsage(word: "linux", scope: "")?.userCount == 5)
    db.flush()
    #expect(try db.rowCount(table: "english_word_usage") == 2)
  }

  @Test
  func testMergeInterpretation_KeepsMaxAndIsIdempotent() throws {
    let db = try UserLearningDatabase.inMemory()
    db.bumpInterpretation(keyseq: "ai", context: "我", interpretation: "english", scopes: [""], now: 1)
    db.mergeInterpretation(keyseq: "ai", context: "我", interpretation: "english", count: 5, scopes: [""], now: 10)
    #expect(db.interpretations(keyseq: "ai", context: "我", scope: "").first?.count == 5)
    db.mergeInterpretation(keyseq: "ai", context: "我", interpretation: "english", count: 2, scopes: [""], now: 11)
    #expect(db.interpretations(keyseq: "ai", context: "我", scope: "").first?.count == 5)
    // 不同解讀為另一列。
    db.mergeInterpretation(keyseq: "ai", context: "我", interpretation: "phonetic", count: 1, scopes: [""], now: 12)
    #expect(db.interpretations(keyseq: "ai", context: "我", scope: "").count == 2)
    db.mergeInterpretation(keyseq: "", context: "", interpretation: "english", count: 1, scopes: [""], now: 12)
    db.flush()
    #expect(try db.rowCount(table: "interpretation_preference") == 2)
  }

  // MARK: - 次數上限（匯入夾到上限與飽和加一）

  /// 直接以 SQL 讀回英文詞的次數與儲存型別；`typeof` 用來確認 SQL 端仍是整數，而不是溢位後的 REAL。
  private static func storedEnglishCount(
    _ db: UserLearningDatabase, word: String, scope: String = ""
  ) throws -> (count: Int, type: String)? {
    try db.queue.sync {
      let statement = try db.connection.prepare(
        "SELECT user_count, typeof(user_count) FROM english_word_usage WHERE scope = ?1 AND word = ?2;"
      )
      statement.bind(1, scope)
      statement.bind(2, word)
      guard try statement.step() else { return nil }
      return (statement.columnInt(0), statement.columnText(1))
    }
  }

  /// 直接以 SQL 讀回解讀偏好的次數與儲存型別。
  private static func storedInterpretationCount(
    _ db: UserLearningDatabase, keyseq: String, context: String, interpretation: String, scope: String = ""
  ) throws -> (count: Int, type: String)? {
    try db.queue.sync {
      let statement = try db.connection.prepare(
        """
        SELECT count, typeof(count) FROM interpretation_preference
        WHERE scope = ?1 AND keyseq = ?2 AND context = ?3 AND interpretation = ?4;
        """
      )
      statement.bind(1, scope)
      statement.bind(2, keyseq)
      statement.bind(3, context)
      statement.bind(4, interpretation)
      guard try statement.step() else { return nil }
      return (statement.columnInt(0), statement.columnText(1))
    }
  }

  /// 共用上限為 1,000,000；飽和加一在上限以下加一，已達或超過上限（含 `Int.max`）時固定在上限。
  @Test
  func testLearnedCount_CapAndSaturatingIncrement() {
    let cap = UserLearningDatabase.maxLearnedCount
    #expect(cap == 1_000_000)
    #expect(UserLearningDatabase.saturatingIncrement(0) == 1)
    #expect(UserLearningDatabase.saturatingIncrement(41) == 42)
    #expect(UserLearningDatabase.saturatingIncrement(cap - 1) == cap)
    #expect(UserLearningDatabase.saturatingIncrement(cap) == cap)
    #expect(UserLearningDatabase.saturatingIncrement(cap + 1) == cap)
    #expect(UserLearningDatabase.saturatingIncrement(Int.max) == cap)
  }

  /// 匯入的英文詞計數先夾到上限：新詞與既有詞都不得存下 `Int.max`（快取與 SQL 皆然）。
  @Test
  func testMergeEnglish_HugeIncomingCountIsClampedToCap() throws {
    let cap = UserLearningDatabase.maxLearnedCount
    let db = try UserLearningDatabase.inMemory()
    db.mergeEnglishWordUsage("skill", typedForm: "skill", userCount: Int.max, scopes: [""], now: 1)
    #expect(db.englishWordUsage(word: "skill", scope: "")?.userCount == cap)
    let inserted = try #require(try Self.storedEnglishCount(db, word: "skill"))
    #expect(inserted.count == cap)
    #expect(inserted.type == "integer")
    // 既有詞：與較小的既有值取 MAX 前先夾到上限。
    db.mergeEnglishWordUsage("linux", typedForm: "linux", userCount: 5, scopes: [""], now: 2)
    db.mergeEnglishWordUsage("linux", typedForm: "linux", userCount: Int.max, scopes: ["", "com.example.a"], now: 3)
    #expect(db.englishWordUsage(word: "linux", scope: "")?.userCount == cap)
    #expect(db.englishWordUsage(word: "linux", scope: "com.example.a")?.userCount == cap)
    #expect(try Self.storedEnglishCount(db, word: "linux")?.count == cap)
    #expect(try Self.storedEnglishCount(db, word: "linux", scope: "com.example.a")?.count == cap)
  }

  /// 持久化的英文詞次數若是 `Int.max`（損毀或被竄改的資料），再記一次使用不得在加一時溢位崩潰，
  /// 且快取與 SQL 都停在上限；之後再記仍在上限。
  @Test
  func testEnglish_PersistedHugeCountBumpsWithoutTrappingAndEndsAtCap() throws {
    let cap = UserLearningDatabase.maxLearnedCount
    let db = try UserLearningDatabase.inMemory()
    try db.queue.sync {
      try db.connection.exec(
        """
        INSERT INTO english_word_usage (scope, word, typed_form, user_count, update_time)
        VALUES ('', 'skill', 'skill', \(Int.max), 1), ('com.example.a', 'skill', 'skill', \(Int.max), 1);
        """
      )
      try db.loadEnglishScopeLocked("") // 全域 scope 於開檔時已載入，重新載入才讀得到剛塞的列；App scope 稍後延遲載入。
    }
    #expect(try Self.storedEnglishCount(db, word: "skill")?.count == Int.max)
    db.bumpEnglishWord("skill", typedForm: "Skill", scopes: ["", "com.example.a"], now: 2)
    #expect(db.englishWordUsage(word: "skill", scope: "")?.userCount == cap)
    #expect(db.englishWordUsage(word: "skill", scope: "com.example.a")?.userCount == cap)
    db.flush()
    for scope in ["", "com.example.a"] {
      let stored = try #require(try Self.storedEnglishCount(db, word: "skill", scope: scope))
      #expect(stored.count == cap)
      #expect(stored.type == "integer")
    }
    db.bumpEnglishWord("skill", typedForm: "skill", scopes: [""], now: 3)
    db.flush()
    #expect(db.englishWordUsage(word: "skill", scope: "")?.userCount == cap)
    #expect(try Self.storedEnglishCount(db, word: "skill")?.count == cap)
  }

  /// 匯入的解讀偏好計數先夾到上限：新列與既有列都不得存下 `Int.max`（快取與 SQL 皆然）。
  @Test
  func testMergeInterpretation_HugeIncomingCountIsClampedToCap() throws {
    let cap = UserLearningDatabase.maxLearnedCount
    let db = try UserLearningDatabase.inMemory()
    db.mergeInterpretation(
      keyseq: "ai", context: "我", interpretation: "english", count: Int.max, scopes: [""], now: 1
    )
    #expect(db.interpretations(keyseq: "ai", context: "我", scope: "").first?.count == cap)
    let inserted = try #require(
      try Self.storedInterpretationCount(db, keyseq: "ai", context: "我", interpretation: "english")
    )
    #expect(inserted.count == cap)
    #expect(inserted.type == "integer")
    // 既有列：與較小的既有值取 MAX 前先夾到上限。
    db.mergeInterpretation(
      keyseq: "ai", context: "你", interpretation: "phonetic", count: 5, scopes: [""], now: 2
    )
    db.mergeInterpretation(
      keyseq: "ai", context: "你", interpretation: "phonetic", count: Int.max,
      scopes: ["", "com.example.a"], now: 3
    )
    #expect(db.interpretations(keyseq: "ai", context: "你", scope: "").first?.count == cap)
    #expect(db.interpretations(keyseq: "ai", context: "你", scope: "com.example.a").first?.count == cap)
    #expect(
      try Self.storedInterpretationCount(db, keyseq: "ai", context: "你", interpretation: "phonetic")?.count == cap
    )
    #expect(
      try Self.storedInterpretationCount(
        db, keyseq: "ai", context: "你", interpretation: "phonetic", scope: "com.example.a"
      )?.count == cap
    )
  }

  /// 持久化的解讀偏好次數若是 `Int.max`，再記一次採用不得在加一時溢位崩潰，
  /// 且快取與 SQL 都停在上限；之後再記仍在上限。
  @Test
  func testInterpretation_PersistedHugeCountBumpsWithoutTrappingAndEndsAtCap() throws {
    let cap = UserLearningDatabase.maxLearnedCount
    let db = try UserLearningDatabase.inMemory()
    try db.queue.sync {
      try db.connection.exec(
        """
        INSERT INTO interpretation_preference (scope, keyseq, context, interpretation, count, update_time)
        VALUES ('', 'ai', '我', 'english', \(Int.max), 1), ('com.example.a', 'ai', '我', 'english', \(Int.max), 1);
        """
      )
      try db.loadInterpretationScopeLocked("") // 全域 scope 於開檔時已載入，重新載入才讀得到剛塞的列；App scope 稍後延遲載入。
    }
    let seeded = try Self.storedInterpretationCount(db, keyseq: "ai", context: "我", interpretation: "english")
    #expect(seeded?.count == Int.max)
    db.bumpInterpretation(
      keyseq: "ai", context: "我", interpretation: "english", scopes: ["", "com.example.a"], now: 2
    )
    #expect(db.interpretations(keyseq: "ai", context: "我", scope: "").first?.count == cap)
    #expect(db.interpretations(keyseq: "ai", context: "我", scope: "com.example.a").first?.count == cap)
    db.flush()
    for scope in ["", "com.example.a"] {
      let stored = try #require(
        try Self.storedInterpretationCount(db, keyseq: "ai", context: "我", interpretation: "english", scope: scope)
      )
      #expect(stored.count == cap)
      #expect(stored.type == "integer")
    }
    db.bumpInterpretation(keyseq: "ai", context: "我", interpretation: "english", scopes: [""], now: 3)
    db.flush()
    #expect(db.interpretations(keyseq: "ai", context: "我", scope: "").first?.count == cap)
    #expect(try Self.storedInterpretationCount(db, keyseq: "ai", context: "我", interpretation: "english")?.count == cap)
  }

  // MARK: - Maintenance

  private static let day: Double = 86_400

  @Test
  func testMaintenance_HalvesIdleCountsAtExactlyTwentyDays() throws {
    let db = try UserLearningDatabase.inMemory()
    let start: Double = 1_000_000
    // 4 次：閒置滿 20 天者減半為 2。
    (0 ..< 4).forEach { _ in db.bumpEnglishWord("idle", typedForm: "idle", scopes: [""], now: start) }
    // 19.9 天者不變。
    (0 ..< 4).forEach { _ in
      db.bumpEnglishWord("fresh", typedForm: "fresh", scopes: [""], now: start + 0.1 * Self.day)
    }
    db.bumpInterpretation(keyseq: "ai", context: "", interpretation: "english", scopes: [""], now: start)
    db.bumpInterpretation(keyseq: "ai", context: "", interpretation: "english", scopes: [""], now: start)
    db.flush()

    let now = start + 20 * Self.day
    db.decayAndPrune(now: now)

    let idle = try #require(db.englishWordUsage(word: "idle", scope: ""))
    #expect(idle.userCount == 2)
    #expect(idle.updateTime == now)
    #expect(db.englishWordUsage(word: "fresh", scope: "")?.userCount == 4)
    #expect(db.interpretations(keyseq: "ai", context: "", scope: "").first?.count == 1)
  }

  @Test
  func testMaintenance_DecayedToZeroIsDeleted() throws {
    let db = try UserLearningDatabase.inMemory()
    db.bumpEnglishWord("once", typedForm: "once", scopes: [""], now: 0)
    db.bumpInterpretation(keyseq: "ai", context: "", interpretation: "english", scopes: [""], now: 0)
    db.flush()
    db.decayAndPrune(now: 25 * Self.day) // 1 / 2 = 0 → 刪除。
    #expect(db.englishWordUsage(word: "once", scope: "") == nil)
    #expect(db.interpretations(keyseq: "ai", context: "", scope: "").isEmpty)
    #expect(try db.rowCount(table: "english_word_usage") == 0)
    #expect(try db.rowCount(table: "interpretation_preference") == 0)
  }

  @Test
  func testMaintenance_PrunesToTopNPerScope() throws {
    let policy = MaintenancePolicy(idleDaysBeforeHalving: 20, keepTopPerScope: 3, maintenanceInterval: 0)
    let db = try UserLearningDatabase.inMemory(policy: policy)
    // 全域：w0 (1 次), w1 (2 次), w2 (3 次), w3 (4 次) → 保留 w1、w2、w3。
    (0 ..< 4).forEach { index in
      (0 ... index).forEach { _ in
        db.bumpEnglishWord("w\(index)", typedForm: "w\(index)", scopes: [""], now: 100)
      }
    }
    // 逐程式：只有 2 筆，不受影響。
    db.bumpEnglishWord("a", typedForm: "a", scopes: ["com.example.a"], now: 100)
    db.bumpEnglishWord("b", typedForm: "b", scopes: ["com.example.a"], now: 100)
    db.flush()

    db.decayAndPrune(now: 200)

    #expect(db.englishWordUsage(word: "w0", scope: "") == nil)
    #expect(db.englishWordUsage(word: "w1", scope: "")?.userCount == 2)
    #expect(db.englishWordUsage(word: "w3", scope: "")?.userCount == 4)
    #expect(db.allEnglishWordUsage(scope: "com.example.a").count == 2)
    #expect(try db.rowCount(table: "english_word_usage") == 5)
  }

  @Test
  func testMaintenance_PerformIfDueRespectsInterval() throws {
    let db = try UserLearningDatabase.inMemory()
    db.bumpEnglishWord("idle", typedForm: "idle", scopes: [""], now: 0)
    db.flush()
    // last_maintenance 為 0；now = 30 天 → 應執行（>= 24 小時）。
    db.performMaintenanceIfDue(now: 30 * Self.day)
    db.flush()
    #expect(db.englishWordUsage(word: "idle", scope: "") == nil) // 1/2 = 0 → 刪除。
    #expect(try db.metaValue("last_maintenance") == "\(30 * Self.day)")

    db.bumpEnglishWord("again", typedForm: "again", scopes: [""], now: 30 * Self.day)
    db.flush()
    // 距上次維護僅 1 小時 → 不執行。
    db.performMaintenanceIfDue(now: 30 * Self.day + 3_600)
    db.flush()
    #expect(try db.metaValue("last_maintenance") == "\(30 * Self.day)")
    #expect(db.englishWordUsage(word: "again", scope: "")?.userCount == 1)
  }
}
