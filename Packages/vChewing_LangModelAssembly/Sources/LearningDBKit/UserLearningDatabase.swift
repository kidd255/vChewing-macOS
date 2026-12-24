// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - UserLearningDatabase

/// 使用者學習資料庫：英文詞使用計數、解讀偏好與中文長期選字學習，皆分「全域」與「逐程式」兩種範圍。
///
/// 執行緒模型：所有 SQL 在私有 serial queue 上執行。讀取走記憶體快取（`queue.sync`），
/// 寫入先同步更新快取、再以 `queue.async` 寫入 SQLite（best-effort）。
/// `flush()` 為佇列屏障，供測試與關閉前使用。
public final class UserLearningDatabase: @unchecked Sendable {
  // MARK: Lifecycle

  /// 開啟（或建立）指定路徑的資料庫並確保表結構存在。
  /// - Throws: `LearningDBError.openFailed`、`.corruptDatabase`、`.unsupportedSchemaVersion`。
  public init(path: String, policy: MaintenancePolicy = .default) throws {
    self.policy = policy
    self.connection = try SQLiteConnection(path: path)
    self.queue = DispatchQueue(label: "org.atelierInmu.vChewing.LearningDB.\(UUID().uuidString)")
    try queue.sync {
      try bootstrapSchemaLocked()
    }
  }

  // MARK: Public

  public static let currentSchemaVersion = 3

  /// 日誌回呼；由上層（LangModelAssembly）注入 `vCLMLog`。
  nonisolated(unsafe) public static var logHandler: (@Sendable (String) -> ())?

  public let policy: MaintenancePolicy

  /// 建立記憶體資料庫（單元測試用）。
  public static func inMemory(policy: MaintenancePolicy = .default) throws -> UserLearningDatabase {
    try UserLearningDatabase(path: ":memory:", policy: policy)
  }

  /// 等待寫入佇列清空。
  public func flush() {
    queue.sync {}
  }

  /// 清空三張資料表與所有快取；`schema_meta` 保留。
  public func clearAll() {
    queue.sync {
      do {
        try connection.exec(
          "DELETE FROM english_word_usage; DELETE FROM interpretation_preference; DELETE FROM chinese_phrase_usage;"
        )
        try setMetaLocked("last_maintenance", "0")
      } catch {
        Self.log("clearAll failed: \(error)")
      }
      englishCache = ["": [:]]
      englishScopeOrder = []
      interpretationCache = ["": [:]]
      interpretationScopeOrder = []
      chinesePhraseCache = ["": [:]]
      chinesePhraseScopeOrder = []
    }
  }

  // MARK: Internal

  /// 所有學習次數（中文長期選字、英文詞使用、解讀偏好）的共同上限。
  /// 記錄使用時次數飽和於此值（見 `saturatingIncrement(_:)`）、匯入時先夾到此值，
  /// 避免損毀或被竄改資料裡的超大次數（例如 `Int.max`）在加一時溢位而讓輸入法崩潰。
  static let maxLearnedCount = 1_000_000

  static let maxCachedScopes = 8

  static let schemaSQL = """
  CREATE TABLE IF NOT EXISTS schema_meta (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
  );
  CREATE TABLE IF NOT EXISTS english_word_usage (
    scope       TEXT    NOT NULL,
    word        TEXT    NOT NULL,
    typed_form  TEXT    NOT NULL,
    user_count  INTEGER NOT NULL,
    update_time REAL    NOT NULL,
    PRIMARY KEY (scope, word)
  );
  CREATE INDEX IF NOT EXISTS idx_ewu_rank
    ON english_word_usage (scope, user_count DESC, update_time DESC);
  CREATE TABLE IF NOT EXISTS interpretation_preference (
    scope          TEXT    NOT NULL,
    keyseq         TEXT    NOT NULL,
    context        TEXT    NOT NULL,
    interpretation TEXT    NOT NULL,
    count          INTEGER NOT NULL,
    update_time    REAL    NOT NULL,
    PRIMARY KEY (scope, keyseq, context, interpretation)
  );
  CREATE INDEX IF NOT EXISTS idx_ip_lookup
    ON interpretation_preference (keyseq, context, scope, count DESC, update_time DESC);
  """

  private static let chinesePhraseSchemaSQL = """
  CREATE TABLE IF NOT EXISTS chinese_phrase_usage (
    scope       TEXT    NOT NULL,
    source      INTEGER NOT NULL DEFAULT 0,
    reading     TEXT    NOT NULL,
    value       TEXT    NOT NULL,
    user_count  INTEGER NOT NULL,
    update_time REAL    NOT NULL,
    PRIMARY KEY (scope, reading, value, source)
  );
  """

  let queue: DispatchQueue
  let connection: SQLiteConnection

  /// scope → word → usage。全域 scope `""` 於開檔時整表載入。
  var englishCache: [String: [String: EnglishWordUsage]] = ["": [:]]
  /// 已載入的逐程式 scope（不含 `""`），先進先出淘汰。
  var englishScopeOrder: [String] = []
  /// scope → keyseq → records。
  var interpretationCache: [String: [String: [InterpretationRecord]]] = ["": [:]]
  var interpretationScopeOrder: [String] = []
  /// scope → reading → records（中文長期選字學習）。
  var chinesePhraseCache: [String: [String: [ChinesePhraseUsage]]] = ["": [:]]
  var chinesePhraseScopeOrder: [String] = []

  static func log(_ message: String) {
    logHandler?("LearningDB: \(message)")
  }

  /// 飽和加一：未達 `maxLearnedCount` 時加一，已達或超過時固定回傳 `maxLearnedCount`（不會溢位）。
  static func saturatingIncrement(_ value: Int) -> Int {
    value >= maxLearnedCount ? maxLearnedCount : value + 1
  }

  /// 去重並保序。
  static func uniqueScopes(_ scopes: [String]) -> [String] {
    var seen = Set<String>()
    return scopes.filter { seen.insert($0).inserted }
  }

  // MARK: - schema_meta（可在 queue 外呼叫的版本會自行 sync）

  func metaValue(_ key: String) throws -> String? {
    try queue.sync { try metaValueLocked(key) }
  }

  func setMeta(_ key: String, _ value: String) throws {
    try queue.sync { try setMetaLocked(key, value) }
  }

  func metaValueLocked(_ key: String) throws -> String? {
    let statement = try connection.prepare("SELECT value FROM schema_meta WHERE key = ?1;")
    statement.bind(1, key)
    guard try statement.step() else { return nil }
    return statement.columnText(0)
  }

  func setMetaLocked(_ key: String, _ value: String) throws {
    let statement = try connection.prepare(
      "INSERT INTO schema_meta (key, value) VALUES (?1, ?2) ON CONFLICT (key) DO UPDATE SET value = excluded.value;"
    )
    statement.bind(1, key)
    statement.bind(2, value)
    try statement.run()
  }

  // MARK: - 測試輔助

  func tableNames() throws -> [String] {
    try queue.sync {
      let statement = try connection.prepare(
        "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name;"
      )
      var names: [String] = []
      while try statement.step() {
        names.append(statement.columnText(0))
      }
      return names
    }
  }

  /// 表名只接受本型別內部的固定名稱。
  func rowCount(table: String) throws -> Int {
    precondition(
      ["schema_meta", "english_word_usage", "interpretation_preference", "chinese_phrase_usage"].contains(table),
      "Unknown table name."
    )
    return try queue.sync {
      let statement = try connection.prepare("SELECT COUNT(*) FROM \(table);")
      guard try statement.step() else { return 0 }
      return statement.columnInt(0)
    }
  }

  // MARK: Private

  private func bootstrapSchemaLocked() throws {
    try connection.exec("PRAGMA journal_mode=WAL;")
    try connection.exec("PRAGMA synchronous=NORMAL;")
    try connection.exec("PRAGMA busy_timeout=250;")
    // 讓新增來源欄位、換主鍵、複製所有紀錄及更新版本同時生效，失敗時完整回復。
    try connection.exec("BEGIN IMMEDIATE;")
    do {
      try connection.exec(Self.schemaSQL)
      let storedVersion = try metaValueLocked("schema_version").flatMap(Int.init)
      if let storedVersion, storedVersion > Self.currentSchemaVersion {
        throw LearningDBError.unsupportedSchemaVersion(storedVersion)
      }
      try connection.exec(Self.chinesePhraseSchemaSQL)
      if (storedVersion ?? 0) < 3, try !hasChinesePhraseSourceLocked() {
        // v2 沒有區分詞庫。先保留未分類的紀錄，等候實際候選的來源。
        try connection.exec("""
        ALTER TABLE chinese_phrase_usage RENAME TO chinese_phrase_usage_v2;
        \(Self.chinesePhraseSchemaSQL)
        INSERT INTO chinese_phrase_usage (scope, reading, value, user_count, update_time, source)
          SELECT scope, reading, value, user_count, update_time, \(ChinesePhraseSource.legacy.rawValue)
          FROM chinese_phrase_usage_v2;
        DROP TABLE chinese_phrase_usage_v2;
        """)
      }
      try connection.exec("""
      CREATE INDEX IF NOT EXISTS idx_cpu_rank
        ON chinese_phrase_usage (scope, source, reading, user_count DESC, update_time DESC);
      """)
      if storedVersion == nil { try setMetaLocked("last_maintenance", "0") }
      if storedVersion != Self.currentSchemaVersion {
        try setMetaLocked("schema_version", "\(Self.currentSchemaVersion)")
      }
      try connection.exec("COMMIT;")
    } catch {
      try? connection.exec("ROLLBACK;")
      throw error
    }
    try loadEnglishScopeLocked("")
    try loadInterpretationScopeLocked("")
    try loadChinesePhraseScopeLocked("")
  }

  private func hasChinesePhraseSourceLocked() throws -> Bool {
    let query = try connection.prepare("SELECT 1 FROM pragma_table_info('chinese_phrase_usage') WHERE name = 'source';")
    return try query.step()
  }
}
