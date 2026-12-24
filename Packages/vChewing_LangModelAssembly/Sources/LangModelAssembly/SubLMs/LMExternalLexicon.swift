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

extension LMAssembly {
  /// 外部詞庫（子專案 E）的唯讀載入器。
  ///
  /// 詞庫為自有格式的 SQLite 檔，分主層與隱藏層：主層併入 `unigramsFor` 參與組句，
  /// 隱藏層可提供缺詞區間或已學習的候選。檔案一律以 `journal_mode=DELETE` 產生，
  /// 因此不會有 `-wal`／`-shm` 旁檔（沙盒下開檔面板只授權主檔，旁檔讀不到會導致開檔失敗）。
  public nonisolated final class LMExternalLexicon {
    // MARK: Lifecycle

    /// 開檔並驗證。任一環節不符即回傳 nil，呼叫端應視同「沒有外部詞庫」。
    public init?(path: String, expectedMode: String) {
      guard let opened = Self.openValidated(path: path) else { return nil }
      guard opened.meta.schemaVersion == Self.supportedSchemaVersion,
            opened.meta.mode == expectedMode
      else {
        sqlite3_close(opened.db)
        return nil
      }
      self.db = opened.db
      self.meta = opened.meta
      self.tierTotals = opened.meta.converterVersion == "AsusBaseLexiconConverter/1"
        ? Self.frequencyScales(db: opened.db) : [:]
    }

    deinit {
      sqlite3_close(db)
    }

    // MARK: Public

    public enum Tier: Int, Sendable {
      case main = 0
      case hidden = 1
    }

    public struct Meta: Equatable, Sendable {
      public let schemaVersion: Int
      public let mode: String
      public let source: String
      public let generatedAt: String
      public let mainCount: Int
      public let hiddenCount: Int
      public let englishCount: Int
      public let converterVersion: String
    }

    public static let supportedSchemaVersion = 1

    public let meta: Meta

    /// 精確鍵鏈查詢。
    public func unigrams(keyChain: String, keyArray: [String], tier: Tier) -> [Homa.Gram] {
      unigrams(readings: [(keyChain, keyArray)], tier: tier)
    }

    /// 複合讀音在同一個佇列工作內共用預備陳述式，保留實際命中的讀音供選字學習。
    func unigrams(readings: [(String, [String])], tier: Tier) -> [Homa.Gram] {
      queue.sync {
        let sql = "SELECT value, score FROM zhuyin_entries WHERE reading_key = ? AND tier = ?;"
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &prepared, nil) == SQLITE_OK, let statement = prepared else { return [] }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int(statement, 2, Int32(tier.rawValue))
        var result: [Homa.Gram] = []
        for (keyChain, keyArray) in readings {
          sqlite3_reset(statement)
          guard sqlite3_bind_text(statement, 1, keyChain, -1, Self.transient) == SQLITE_OK else { continue }
          while sqlite3_step(statement) == SQLITE_ROW {
            guard let rawValue = sqlite3_column_text(statement, 0) else { continue }
            result.append(makeGram(
              keys: keyArray, value: String(cString: rawValue), score: sqlite3_column_double(statement, 1), tier: tier
            ))
          }
        }
        return result
      }
    }

    /// 嚴格更長詞查詢（只查主層），供自動完成使用。
    /// `readingPrefix` 為既有鍵鏈；比對 `reading_key` 以 `<prefix>-` 開頭者，故必然更長。
    public func longerEntries(readingPrefix: String, limit: Int) -> [Homa.Gram] {
      guard !readingPrefix.isEmpty, limit > 0 else { return [] }
      let lowerBound = readingPrefix + "-"
      return queue.sync {
        var result: [Homa.Gram] = []
        Self.forEachRow(
          db: db,
          sql: """
          SELECT reading_key, value, score FROM zhuyin_entries
          WHERE tier = 0 AND reading_key > ? AND reading_key < ?
          ORDER BY score DESC LIMIT ?;
          """,
          bind: { statement in
            sqlite3_bind_text(statement, 1, lowerBound, -1, Self.transient)
            sqlite3_bind_text(statement, 2, lowerBound + "\u{10FFFF}", -1, Self.transient)
            sqlite3_bind_int(statement, 3, Int32(limit))
          }
        ) { statement in
          guard let rawKey = sqlite3_column_text(statement, 0),
                let rawValue = sqlite3_column_text(statement, 1) else { return }
          result.append(
            makeGram(
              keys: String(cString: rawKey).components(separatedBy: "-"),
              value: String(cString: rawValue),
              score: sqlite3_column_double(statement, 2), tier: .main
            )
          )
        }
        return result
      }
    }

    /// 英文前綴查詢。
    public func englishEntries(prefix: String, limit: Int) -> [(word: String, score: Double)] {
      guard !prefix.isEmpty, limit > 0 else { return [] }
      return queue.sync {
        var result: [(word: String, score: Double)] = []
        Self.forEachRow(
          db: db,
          sql: """
          SELECT word, score FROM english_entries
          WHERE word >= ? AND word < ? ORDER BY score DESC LIMIT ?;
          """,
          bind: { statement in
            sqlite3_bind_text(statement, 1, prefix, -1, Self.transient)
            sqlite3_bind_text(statement, 2, prefix + "\u{10FFFF}", -1, Self.transient)
            sqlite3_bind_int(statement, 3, Int32(limit))
          }
        ) { statement in
          guard let rawWord = sqlite3_column_text(statement, 0) else { return }
          result.append((word: String(cString: rawWord), score: sqlite3_column_double(statement, 1)))
        }
        return result
      }
    }

    /// 英文精確詞查詢：與 `word` 完全相等的那一筆（若存在）。
    ///
    /// 不可用 `englishEntries(prefix:limit:)` 搭配 `limit: 1` 代替：該查詢是前綴範圍掃描，
    /// `ORDER BY score DESC LIMIT 1` 取的是整個前綴範圍內分數最高的詞，未必等於 `word`
    /// 本身（例如 `word` 為 "cat" 時，範圍內分數更高的 "catalog" 會先被取出、
    /// 再被呼叫端的 `== word` 篩選掉，導致明明在庫的 "cat" 卻查不到）。
    public func englishEntry(exactly word: String) -> (word: String, score: Double)? {
      guard !word.isEmpty else { return nil }
      return queue.sync {
        var result: (word: String, score: Double)?
        Self.forEachRow(
          db: db,
          sql: "SELECT word, score FROM english_entries WHERE word = ? LIMIT 1;",
          bind: { statement in
            sqlite3_bind_text(statement, 1, word, -1, Self.transient)
          }
        ) { statement in
          guard let rawWord = sqlite3_column_text(statement, 0) else { return }
          result = (word: String(cString: rawWord), score: sqlite3_column_double(statement, 1))
        }
        return result
      }
    }

    // MARK: Private

    /// SQLite 需要知道綁定的字串是否為暫時值；Swift 字串在呼叫結束後即失效，故一律用 TRANSIENT。
    private static let transient = unsafeBitCast(
      -1 as Int, to: sqlite3_destructor_type.self
    )

    private let db: OpaquePointer
    private let tierTotals: [Tier: Double]

    // 第 1 版轉換器各層分別儲存 log10(count / total)，未保留 total。
    // 含一次詞的層可從最小值還原。遇到截底或無法對應整數的列，保留原分數供後備排序。
    private static func frequencyScales(db: OpaquePointer) -> [Tier: Double] {
      var result = [Tier: Double]()
      forEachRow(
        db: db, sql: "SELECT tier, MIN(score) FROM zhuyin_entries GROUP BY tier;", bind: { _ in }
      ) { statement in
        guard let tier = Tier(rawValue: Int(sqlite3_column_int(statement, 0))) else { return }
        let minimum = sqlite3_column_double(statement, 1)
        guard minimum > -9.4, minimum <= 0 else { return }
        let total = pow(10.0, -minimum)
        guard abs(total.rounded() - total) < 0.00001 else { return }
        result[tier] = total.rounded()
      }
      return result
    }

    private func makeGram(keys: [String], value: String, score: Double, tier: Tier) -> Homa.Gram {
      let count = tierTotals[tier].flatMap { total -> Double? in
        let estimate = total * pow(10.0, score)
        guard estimate.rounded() >= 1, estimate.rounded() <= total,
              abs(estimate.rounded() - estimate) < 0.00001 else { return nil }
        return estimate.rounded()
      }
      return Homa.Gram(
        keyArray: keys, current: value, probability: score, origin: tier == .hidden ? .hidden : .standard,
        lexicalCount: count
      )
    }
    private let queue = DispatchQueue(label: "LMExternalLexicon.\(UUID().uuidString)")

    /// 先以一般唯讀模式開檔；讀 meta 失敗就改以 `immutable=1` 重來一次。
    /// 後者不碰 `-wal`／`-shm` 旁檔，能在沙盒只授權主檔時仍然讀到內容。
    private static func openValidated(path: String) -> (db: OpaquePointer, meta: Meta)? {
      for immutable in [false, true] {
        guard let handle = openHandle(path: path, immutable: immutable) else { continue }
        if let meta = readMeta(db: handle) { return (handle, meta) }
        sqlite3_close(handle)
      }
      return nil
    }

    private static func openHandle(path: String, immutable: Bool) -> OpaquePointer? {
      var pointer: OpaquePointer?
      var flags = SQLITE_OPEN_READONLY
      let filename: String
      if immutable {
        filename = URL(fileURLWithPath: path).absoluteString + "?immutable=1"
        flags |= SQLITE_OPEN_URI
      } else {
        filename = path
      }
      guard sqlite3_open_v2(filename, &pointer, flags, nil) == SQLITE_OK, let pointer else {
        if let pointer { sqlite3_close(pointer) }
        return nil
      }
      return pointer
    }

    private static func readMeta(db: OpaquePointer) -> Meta? {
      var pairs: [String: String] = [:]
      forEachRow(db: db, sql: "SELECT key, value FROM meta;", bind: { _ in }) { statement in
        guard let rawKey = sqlite3_column_text(statement, 0),
              let rawValue = sqlite3_column_text(statement, 1) else { return }
        pairs[String(cString: rawKey)] = String(cString: rawValue)
      }
      guard let versionText = pairs["schema_version"], let version = Int(versionText),
            let mode = pairs["mode"], let source = pairs["source"],
            let generatedAt = pairs["generated_at"],
            let mainText = pairs["main_count"], let mainCount = Int(mainText),
            let hiddenText = pairs["hidden_count"], let hiddenCount = Int(hiddenText),
            let englishText = pairs["english_count"], let englishCount = Int(englishText),
            let converterVersion = pairs["converter_version"]
      else { return nil }
      return Meta(
        schemaVersion: version,
        mode: mode,
        source: source,
        generatedAt: generatedAt,
        mainCount: mainCount,
        hiddenCount: hiddenCount,
        englishCount: englishCount,
        converterVersion: converterVersion
      )
    }

    /// 準備、綁定、逐列走訪並收尾。任何一步失敗就安靜結束，由呼叫端以空結果處理。
    private static func forEachRow(
      db: OpaquePointer,
      sql: String,
      bind: (OpaquePointer) -> (),
      handleRow: (OpaquePointer) -> ()
    ) {
      var statement: OpaquePointer?
      guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
            let statement else { return }
      defer { sqlite3_finalize(statement) }
      bind(statement)
      while sqlite3_step(statement) == SQLITE_ROW {
        handleRow(statement)
      }
    }
  }
}

// MARK: - LMAssembly.LMExternalLexicon.Writer

extension LMAssembly.LMExternalLexicon {
  /// 詞庫檔的寫入器。與讀取器共用同一份 schema 定義，避免格式漂移。
  /// 轉換器與單元測試都透過它產生檔案。
  ///
  /// 明確標為 `nonisolated`：巢狀型別宣告在獨立的 `extension` 區塊裡，並不會自動繼承外層
  /// `LMExternalLexicon` 類別的 `nonisolated` 標註，若不標明會落回本 target 的
  /// `.defaultIsolation(MainActor.self)`。日後的 `AsusBaseLexiconConverter` 執行檔會在非
  /// MainActor 情境同步呼叫 `write`，故此處必須確保為 nonisolated。
  public nonisolated enum Writer {
    public nonisolated enum WriteError: Error, Equatable {
      case cannotCreate(message: String)
      case executionFailed(message: String)
    }

    /// 建立（或覆寫）一份詞庫檔。
    public static func write(
      to path: String,
      mode: String,
      source: String,
      converterVersion: String,
      zhuyin: [(readingKey: String, value: String, score: Double, tier: Tier)],
      english: [(word: String, score: Double)]
    ) throws {
      try? FileManager.default.removeItem(atPath: path)
      var pointer: OpaquePointer?
      guard sqlite3_open_v2(
        path, &pointer, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil
      ) == SQLITE_OK, let db = pointer else {
        let message = pointer.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
        if let pointer { sqlite3_close(pointer) }
        throw WriteError.cannotCreate(message: message)
      }
      defer { sqlite3_close(db) }

      try exec(db: db, sql: schemaSQL)

      try exec(db: db, sql: "BEGIN TRANSACTION;")
      for row in zhuyin {
        try exec(db: db, sql: """
        INSERT INTO zhuyin_entries (reading_key, value, score, tier)
        VALUES ('\(escape(row.readingKey))', '\(escape(row.value))', \(row.score), \(row.tier.rawValue));
        """)
      }
      // `english_entries.word` 是 PRIMARY KEY，重複的字會被 `INSERT OR REPLACE` 疊寫成一列；
      // 為了讓結果與輸入順序無關（決定性行為），先在記憶體內依字彙去重、保留較高分數，
      // 再寫入資料庫，`english_count` 亦以去重後的實際列數為準，而非原始輸入陣列長度。
      var dedupedEnglish: [String: Double] = [:]
      for row in english {
        dedupedEnglish[row.word] = Swift.max(dedupedEnglish[row.word] ?? -.infinity, row.score)
      }
      for (word, score) in dedupedEnglish {
        try exec(db: db, sql: """
        INSERT OR REPLACE INTO english_entries (word, score)
        VALUES ('\(escape(word))', \(score));
        """)
      }
      let metaRows: [(String, String)] = [
        ("schema_version", String(supportedSchemaVersion)),
        ("mode", mode),
        ("source", source),
        ("generated_at", ISO8601DateFormatter().string(from: Date())),
        ("main_count", String(zhuyin.count { $0.tier == .main })),
        ("hidden_count", String(zhuyin.count { $0.tier == .hidden })),
        ("english_count", String(dedupedEnglish.count)),
        ("converter_version", converterVersion),
      ]
      for (key, value) in metaRows {
        try exec(db: db, sql: """
        INSERT OR REPLACE INTO meta (key, value) VALUES ('\(escape(key))', '\(escape(value))');
        """)
      }
      try exec(db: db, sql: "COMMIT;")
      try exec(db: db, sql: "CREATE INDEX idx_zhuyin_reading_tier ON zhuyin_entries(reading_key, tier);")
      try exec(db: db, sql: "VACUUM;")
    }

    /// 與讀取器共用的 schema。`journal_mode=DELETE` 確保不留 WAL 旁檔。
    static let schemaSQL = """
    PRAGMA journal_mode=DELETE;

    CREATE TABLE meta (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    ) WITHOUT ROWID;

    CREATE TABLE zhuyin_entries (
      reading_key TEXT NOT NULL,
      value TEXT NOT NULL,
      score REAL NOT NULL,
      tier INTEGER NOT NULL
    );

    CREATE TABLE english_entries (
      word TEXT PRIMARY KEY,
      score REAL NOT NULL
    ) WITHOUT ROWID;
    """

    static func escape(_ text: String) -> String {
      text.replacingOccurrences(of: "'", with: "''")
    }

    private static func exec(db: OpaquePointer, sql: String) throws {
      var errorMessage: UnsafeMutablePointer<CChar>?
      guard sqlite3_exec(db, sql, nil, nil, &errorMessage) == SQLITE_OK else {
        let message = errorMessage.map { String(cString: $0) } ?? "unknown"
        sqlite3_free(errorMessage)
        throw WriteError.executionFailed(message: message)
      }
    }
  }
}
