# 外部詞庫（子專案 E）實作計畫

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 讓唯音能載入一份自有格式的雙層 SQLite 外部詞庫以補齊原廠詞庫缺少的詞彙，並附一支一次性轉換器把 ASUS 智慧輸入法的兩個基礎詞庫轉成該格式。

**Architecture:** 新增唯讀子模型 `LMExternalLexicon`（含共用的 schema 與寫入器）掛在 `LMInstantiator` 的靜態狀態上。主層結果併入 `unigramsFor` 參與 Homa 組句；隱藏層不進 `unigramsFor`，只由 `InputHandler.generateArrayOfCandidates` 在所有既有候選之後追加。英文詞表作為子專案 C 既有三層來源之後的第四層。轉換器是獨立 executable，沿用既有的 `AsusSmartInputDBKit` 讀來源、用 `LMExternalLexicon.Writer` 寫輸出。

**Tech Stack:** Swift 6.2、SwiftPM、Swift Testing、CSQLite3Lib（倉庫自帶的 SQLite amalgamation）、Tekkon（音節驗證）、Homa（組字引擎）。

**Spec:** `docs/superpowers/specs/2026-09-20-external-lexicon-design.md`

## Global Constraints

- 文件、註解、測試說明只能用 English 或 zh-Hant-TW；zh-Hans 僅允許出現在 `zh-Hans.lproj` 的在地化字串值內。
- Commit 訊息格式 `模組 // 子模組: 變更.`，結尾固定 `Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>`，與實作者是哪個模型無關。
- 嚴禁 `git push`。嚴禁 `git add spec/` 或 `git add -A`；每次只 stage 該任務列出的檔案。
- `spec/*.db*` 是使用者私有資料，除了 Task 7 明確指定的轉換步驟以外不得開啟。
- 詞庫檔一律以 `journal_mode=DELETE` 產生，不得留下 `-wal`／`-shm` 旁檔（規格 E-8）。
- 分數下限為 `-9.4`，以避開既有哨兵值（不合規讀音降權 `-9.5`、替代文字字面 gram `-114`）。
- 會載入或替換 `LMInstantiator` 程序層級靜態狀態的測試 suite 一律宣告為 `@Suite(.serialized, .exclusiveLMGlobalState)`。
- 既有偏好 `kUseExternalFactoryDict`（「盡量使用外置原廠辭典檔案」）是**取代**原廠 `.txtMap` 的機制，與本計畫的**附加式**外部詞庫無關，不得混用或修改。
- 測試基準（本計畫開始前）：LangModelAssembly 套件 16 / 20 / 131、Typewriter 148、MainAssembly4Darwin 76、OtherIMEDataReader 14。

---

## File Structure

| 檔案 | 職責 |
| --- | --- |
| `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/SubLMs/LMExternalLexicon.swift`（新） | schema 常數、`Writer`、唯讀載入器與三組查詢介面 |
| `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_ExternalLexiconExtension.swift`（新） | `LMInstantiator` 上的靜態持有、載入／卸載、主層與隱藏層查詢門面 |
| `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator.swift`（改） | 在 `unigramsFor` 併入主層結果 |
| `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_AutoCompletionExtension.swift`（改） | 英文補全新增第四層來源 |
| `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_EnglishWordsExtension.swift`（改） | 混打英文候選追加外部詞庫 |
| `Packages/vChewing_Shared/Sources/Shared/UserDef/UserDef.swift`、`PrefMgr_Core.swift`、`Protocols/PrefMgrProtocol.swift`（改） | 偏好 `ExternalLexiconEnabled` |
| `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_ExternalLexicon.swift`（新） | 路徑解析（使用者資料夾優先）、載入生命週期、meta 門面 |
| `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/Settings/SettingsCocoa/VwrSettingsPaneCocoaDictionary.swift`、`SettingsUI/VwrSettingsPaneDictionary.swift`（改） | 辭典分頁的開關與詞庫資訊 |
| `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_CoreProtocol.swift`（改） | 候選清單末端追加隱藏層 |
| `Packages/vChewing_OtherIMEDataReader/Sources/AsusBaseLexiconConverter/`（新） | 一次性轉換器 executable |
| `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/Resources/vChewing_external-lexicon-cht.sqlite`（新，Task 7 產生） | 打包的詞庫檔 |

---

### Task 1: 詞庫格式、寫入器與唯讀載入器

**Files:**
- Create: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/SubLMs/LMExternalLexicon.swift`
- Test: `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMExternalLexiconTests.swift`（新）
- Modify: `Packages/vChewing_LangModelAssembly/Package.swift`（`LangModelAssemblyTests` 的 dependencies 加入 `.product(name: "CSQLite3Lib", package: "CSQLite3Lib")`，供測試直接改寫 fixture 的 `meta`）

**Interfaces:**
- Consumes: `CSQLite3Lib`、`Homa.Gram`。`Homa.Gram` 以 `Homa.Gram(keyArray:value:score:)` 形式建構（與 `LMInstantiator.swift:844` 同款）。
- Produces（皆 `LMAssembly.LMExternalLexicon`，public）：
  - `public enum Tier: Int, Sendable { case main = 0, hidden = 1 }`
  - `public struct Meta: Equatable, Sendable`，欄位 `schemaVersion: Int`、`mode: String`、`source: String`、`generatedAt: String`、`mainCount: Int`、`hiddenCount: Int`、`englishCount: Int`、`converterVersion: String`
  - `public init?(path: String, expectedMode: String)`
  - `public var meta: Meta { get }`
  - `public func unigrams(keyChain: String, keyArray: [String], tier: Tier) -> [Homa.Gram]`
  - `public func longerEntries(readingPrefix: String, limit: Int) -> [Homa.Gram]`
  - `public func englishEntries(prefix: String, limit: Int) -> [(word: String, score: Double)]`
  - `public enum Writer`，含 `public static func write(to path: String, mode: String, source: String, converterVersion: String, zhuyin: [(readingKey: String, value: String, score: Double, tier: Tier)], english: [(word: String, score: Double)]) throws`
  - `public static let supportedSchemaVersion = 1`

- [ ] **Step 1: 寫失敗的測試**

建立 `LMExternalLexiconTests.swift`：

```swift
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
import Testing

@testable import LangModelAssembly

// MARK: - 外部詞庫的格式、寫入與唯讀載入

@Suite(.serialized)
struct LMExternalLexiconTests {
  typealias Lexicon = LMAssembly.LMExternalLexicon

  /// 在暫存目錄寫一份小詞庫，回傳路徑與清理用 closure。
  static func makeFixture(
    mode: String = "imeModeCHT",
    zhuyin: [(readingKey: String, value: String, score: Double, tier: Lexicon.Tier)] = [
      (readingKey: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", value: "自定義", score: -4.0, tier: .main),
      (readingKey: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", value: "自訂議", score: -7.5, tier: .hidden),
      (readingKey: "ㄗˋ", value: "自", score: -3.0, tier: .main),
    ],
    english: [(word: String, score: Double)] = [
      (word: "lexiconish", score: -5.0),
      (word: "lexiconista", score: -6.0),
    ]
  ) throws -> (path: String, cleanup: () -> ()) {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("ExternalLexicon-\(UUID().uuidString).sqlite")
    try Lexicon.Writer.write(
      to: url.path,
      mode: mode,
      source: "synthetic fixture",
      converterVersion: "test",
      zhuyin: zhuyin,
      english: english
    )
    return (url.path, { try? FileManager.default.removeItem(at: url) })
  }

  @Test
  func testWriteThenRead_MetaRoundTrip() throws {
    let fixture = try Self.makeFixture()
    defer { fixture.cleanup() }
    let lexicon = try #require(Lexicon(path: fixture.path, expectedMode: "imeModeCHT"))
    #expect(lexicon.meta.schemaVersion == Lexicon.supportedSchemaVersion)
    #expect(lexicon.meta.mode == "imeModeCHT")
    #expect(lexicon.meta.source == "synthetic fixture")
    #expect(lexicon.meta.mainCount == 2)
    #expect(lexicon.meta.hiddenCount == 1)
    #expect(lexicon.meta.englishCount == 2)
    #expect(!lexicon.meta.generatedAt.isEmpty)
  }

  @Test
  func testWriter_LeavesNoWALSidecars() throws {
    let fixture = try Self.makeFixture()
    defer { fixture.cleanup() }
    for suffix in ["-wal", "-shm"] {
      #expect(!FileManager.default.fileExists(atPath: fixture.path + suffix))
    }
  }

  @Test
  func testUnigrams_SeparatesTiers() throws {
    let fixture = try Self.makeFixture()
    defer { fixture.cleanup() }
    let lexicon = try #require(Lexicon(path: fixture.path, expectedMode: "imeModeCHT"))
    let keyArray = ["ㄗˋ", "ㄉㄧㄥˋ", "ㄧˋ"]
    let main = lexicon.unigrams(keyChain: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", keyArray: keyArray, tier: .main)
    let hidden = lexicon.unigrams(keyChain: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", keyArray: keyArray, tier: .hidden)
    #expect(main.map(\.current) == ["自定義"])
    #expect(hidden.map(\.current) == ["自訂議"])
    #expect(main.first?.keyArray == keyArray)
    #expect((main.first?.probability ?? 0) == -4.0)
  }

  @Test
  func testLongerEntries_OnlyStrictlyLongerMainTier() throws {
    let fixture = try Self.makeFixture()
    defer { fixture.cleanup() }
    let lexicon = try #require(Lexicon(path: fixture.path, expectedMode: "imeModeCHT"))
    let results = lexicon.longerEntries(readingPrefix: "ㄗˋ", limit: 10)
    #expect(results.map(\.current) == ["自定義"]) // 「自」本身長度相同故排除；隱藏層不列入。
    #expect(results.first?.keyArray == ["ㄗˋ", "ㄉㄧㄥˋ", "ㄧˋ"])
  }

  @Test
  func testEnglishEntries_PrefixAndLimit() throws {
    let fixture = try Self.makeFixture()
    defer { fixture.cleanup() }
    let lexicon = try #require(Lexicon(path: fixture.path, expectedMode: "imeModeCHT"))
    #expect(lexicon.englishEntries(prefix: "lexicon", limit: 10).map(\.word).sorted()
      == ["lexiconista", "lexiconish"])
    #expect(lexicon.englishEntries(prefix: "lexicon", limit: 1).count == 1)
    #expect(lexicon.englishEntries(prefix: "zzz", limit: 10).isEmpty)
  }

  @Test
  func testInit_RejectsWrongModeMissingFileAndGarbage() throws {
    let fixture = try Self.makeFixture(mode: "imeModeCHS")
    defer { fixture.cleanup() }
    #expect(Lexicon(path: fixture.path, expectedMode: "imeModeCHT") == nil)
    #expect(Lexicon(path: fixture.path + ".nonexistent", expectedMode: "imeModeCHT") == nil)
    let garbage = FileManager.default.temporaryDirectory
      .appendingPathComponent("ExternalLexicon-garbage-\(UUID().uuidString).sqlite")
    try Data("not a database at all, padding padding padding".utf8).write(to: garbage)
    defer { try? FileManager.default.removeItem(at: garbage) }
    #expect(Lexicon(path: garbage.path, expectedMode: "imeModeCHT") == nil)

    // schema_version 不是 1 就必須拒絕，避免日後改格式時讀到舊檔。
    let futureVersion = try Self.makeFixture()
    defer { futureVersion.cleanup() }
    var handle: OpaquePointer?
    #expect(sqlite3_open(futureVersion.path, &handle) == SQLITE_OK)
    if let handle {
      #expect(sqlite3_exec(
        handle, "UPDATE meta SET value = '2' WHERE key = 'schema_version';", nil, nil, nil
      ) == SQLITE_OK)
      sqlite3_close(handle)
    }
    #expect(Lexicon(path: futureVersion.path, expectedMode: "imeModeCHT") == nil)
  }
}
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter LMExternalLexiconTests 2>&1 | tail -15
```
Expected: 編譯錯誤，`LMAssembly.LMExternalLexicon` 不存在。

- [ ] **Step 3: 實作載入器與寫入器**

建立 `SubLMs/LMExternalLexicon.swift`：

```swift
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
  /// 隱藏層只在候選清單末端出現。檔案一律以 `journal_mode=DELETE` 產生，
  /// 因此不會有 `-wal`／`-shm` 旁檔（沙盒下開檔面板只授權主檔，旁檔讀不到會導致開檔失敗）。
  public final class LMExternalLexicon {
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
      queue.sync {
        var result: [Homa.Gram] = []
        Self.forEachRow(
          db: db,
          sql: "SELECT value, score FROM zhuyin_entries WHERE reading_key = ? AND tier = ?;",
          bind: { statement in
            sqlite3_bind_text(statement, 1, keyChain, -1, Self.transient)
            sqlite3_bind_int(statement, 2, Int32(tier.rawValue))
          }
        ) { statement in
          guard let rawValue = sqlite3_column_text(statement, 0) else { return }
          result.append(
            Homa.Gram(
              keyArray: keyArray,
              value: String(cString: rawValue),
              score: sqlite3_column_double(statement, 1)
            )
          )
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
            Homa.Gram(
              keyArray: String(cString: rawKey).components(separatedBy: "-"),
              value: String(cString: rawValue),
              score: sqlite3_column_double(statement, 2)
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

    // MARK: Private

    /// SQLite 需要知道綁定的字串是否為暫時值；Swift 字串在呼叫結束後即失效，故一律用 TRANSIENT。
    private static let transient = unsafeBitCast(
      -1 as Int, to: sqlite3_destructor_type.self
    )

    private let db: OpaquePointer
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
  public enum Writer {
    public enum WriteError: Error, Equatable {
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
      for row in english {
        try exec(db: db, sql: """
        INSERT OR REPLACE INTO english_entries (word, score)
        VALUES ('\(escape(row.word))', \(row.score));
        """)
      }
      let metaRows: [(String, String)] = [
        ("schema_version", String(supportedSchemaVersion)),
        ("mode", mode),
        ("source", source),
        ("generated_at", ISO8601DateFormatter().string(from: Date())),
        ("main_count", String(zhuyin.count { $0.tier == .main })),
        ("hidden_count", String(zhuyin.count { $0.tier == .hidden })),
        ("english_count", String(english.count)),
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
```

- [ ] **Step 4: 執行測試確認通過**

Run:
```bash
swift test --no-parallel --package-path Packages/vChewing_LangModelAssembly 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 16 / 20 / 137（131＋6）全部通過，無 warning／error。

- [ ] **Step 5: Commit**

```bash
git add Packages/vChewing_LangModelAssembly/Package.swift \
        Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/SubLMs/LMExternalLexicon.swift \
        Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMExternalLexiconTests.swift
git commit -m "LMAssembly // ExternalLexicon: Add the two-tier SQLite lexicon format, writer and reader.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 2: 偏好、路徑解析與載入生命週期

**Files:**
- Create: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_ExternalLexiconExtension.swift`
- Create: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_ExternalLexicon.swift`
- Modify: `Packages/vChewing_Shared/Sources/Shared/UserDef/UserDef.swift`（三處：case、預設值、metadata）
- Modify: `Packages/vChewing_Shared/Sources/Shared/Protocols/PrefMgrProtocol.swift`
- Modify: `Packages/vChewing_Shared/Sources/Shared/PrefMgr_Core.swift`
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_Core.swift:134`（`initUserLangModels`）
- Modify: `Sources/vChewingIME_macOS/Resources/{en,ja,zh-Hans,zh-Hant}.lproj/Localizable.strings`
- Test: `Packages/vChewing_MainAssembly4Darwin/Tests/MainAssembly4DarwinTests/MainAssemblyTests_ExternalLexicon.swift`（新）

**Interfaces:**
- Consumes: Task 1 的 `LMAssembly.LMExternalLexicon`、`Meta`、`Writer`。
- Produces：
  - `LMAssembly.LMInstantiator`（public）：`static var externalLexicon: LMExternalLexicon?`、`static func loadExternalLexicon(path: String, expectedMode: String) -> Bool`、`static func unloadExternalLexicon()`
  - `UserDef.kExternalLexiconEnabled`（raw value `ExternalLexiconEnabled`，預設 `.bool(true)`）、`PrefMgrProtocol.externalLexiconEnabled`
  - `LMMgr`（public）：`static func externalLexiconURL(mode: Shared.InputMode) -> URL?`、`static func reloadExternalLexicon()`、`static func externalLexiconMeta(mode: Shared.InputMode) -> LMAssembly.LMExternalLexicon.Meta?`

- [ ] **Step 1: 寫失敗的測試**

建立 `MainAssemblyTests_ExternalLexicon.swift`：

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import LangModelAssembly
import Shared
import Testing

@testable import MainAssembly4Darwin

// MARK: - 外部詞庫的偏好與載入

extension MainAssemblyTests {
  @Test
  func test_ExternalLexicon_PreferenceAndLoading() throws {
    // 偏好本身：預設開啟、metadata 齊全、可正常往返。
    #expect(UserDef.kExternalLexiconEnabled.rawValue == "ExternalLexiconEnabled")
    let metaData = try #require(UserDef.kExternalLexiconEnabled.metaData)
    #expect(metaData.shortTitle == "i18n:UserDef.kExternalLexiconEnabled.shortTitle")
    #expect(!("i18n:UserDef.kExternalLexiconEnabled.shortTitle".i18n.isEmpty))
    #expect(!("i18n:UserDef.kExternalLexiconEnabled.description".i18n.isEmpty))
    let original = PrefMgr.shared.externalLexiconEnabled
    defer { PrefMgr.shared.externalLexiconEnabled = original }
    PrefMgr.shared.externalLexiconEnabled = false
    #expect(!PrefMgr.shared.externalLexiconEnabled)
    PrefMgr.shared.externalLexiconEnabled = true
    #expect(PrefMgr.shared.externalLexiconEnabled)

    // 載入與卸載：以合成詞庫驗證 meta 門面與模式不符時的拒絕。
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("MAExternalLexicon-\(UUID().uuidString).sqlite")
    defer {
      try? FileManager.default.removeItem(at: url)
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    try LMAssembly.LMExternalLexicon.Writer.write(
      to: url.path,
      mode: Shared.InputMode.imeModeCHT.rawValue,
      source: "unit test",
      converterVersion: "test",
      zhuyin: [(readingKey: "ㄘㄜˋ", value: "測", score: -4.0, tier: .main)],
      english: []
    )
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: url.path, expectedMode: Shared.InputMode.imeModeCHT.rawValue
    ))
    #expect(LMAssembly.LMInstantiator.externalLexicon?.meta.source == "unit test")
    #expect(!LMAssembly.LMInstantiator.loadExternalLexicon(
      path: url.path, expectedMode: Shared.InputMode.imeModeCHS.rawValue
    ))
    LMAssembly.LMInstantiator.unloadExternalLexicon()
    #expect(LMAssembly.LMInstantiator.externalLexicon == nil)
  }

  /// 使用者資料夾內的同名檔案優先於 App 內建那一份；移除後退回內建。
  @Test
  func test_ExternalLexicon_UserFolderOverridesBundledCopy() throws {
    let fileName = try #require(LMMgr.externalLexiconFileName(mode: .imeModeCHT))
    let userCopy = URL(fileURLWithPath: LMMgr.dataFolderPath(isDefaultFolder: false))
      .appendingPathComponent(fileName)
    let hadUserCopy = FileManager.default.fileExists(atPath: userCopy.path)
    let backup = hadUserCopy ? try Data(contentsOf: userCopy) : nil
    defer {
      if let backup {
        try? backup.write(to: userCopy)
      } else {
        try? FileManager.default.removeItem(at: userCopy)
      }
    }

    try LMAssembly.LMExternalLexicon.Writer.write(
      to: userCopy.path,
      mode: Shared.InputMode.imeModeCHT.rawValue,
      source: "user folder copy",
      converterVersion: "test",
      zhuyin: [],
      english: []
    )
    #expect(LMMgr.externalLexiconURL(mode: .imeModeCHT)?.path == userCopy.path)

    try FileManager.default.removeItem(at: userCopy)
    // 內建那一份在單元測試環境未必存在；存在時路徑必不等於使用者資料夾那一份。
    if let fallback = LMMgr.externalLexiconURL(mode: .imeModeCHT) {
      #expect(fallback.path != userCopy.path)
    }
  }
}
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin --filter test_ExternalLexicon_PreferenceAndLoading 2>&1 | tail -15
```
Expected: 編譯錯誤，`kExternalLexiconEnabled` 與 `loadExternalLexicon` 不存在。

- [ ] **Step 3: 新增偏好**

`UserDef.swift` 在 `case kUseExternalFactoryDict = "UseExternalFactoryDict"` 之後加入：

```swift
  case kExternalLexiconEnabled = "ExternalLexiconEnabled"
```

在預設值 switch 內 `case .kUseExternalFactoryDict: return .bool(false)` 之後加入：

```swift
    case .kExternalLexiconEnabled: return .bool(true)
```

在 metadata switch 內 `case .kUseExternalFactoryDict: return .init(` 那一組之後加入：

```swift
    case .kExternalLexiconEnabled: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kExternalLexiconEnabled.shortTitle",
        description: "i18n:UserDef.kExternalLexiconEnabled.description"
      )
```

`PrefMgrProtocol.swift` 在 `var useExternalFactoryDict: Bool { get set }` 之後加入：

```swift
  var externalLexiconEnabled: Bool { get set }
```

`PrefMgr_Core.swift` 在 `useExternalFactoryDict` 的 `@AppProperty` 之後加入：

```swift
  @AppProperty(userDef: .kExternalLexiconEnabled)
  public var externalLexiconEnabled: Bool
```

- [ ] **Step 4: 新增四個語系的字串**

四個 `Localizable.strings` 各加兩行，依各檔既有的 `i18n:UserDef.k*` 字母順序插入（`kExternalLexiconEnabled` 排在 `kFetchSuggestionsFromPerceptionOverrideModel` 之前），`.description` 在前、`.shortTitle` 在後。

`en.lproj`：
```
"i18n:UserDef.kExternalLexiconEnabled.description" = "The external lexicon supplements the factory dictionary with additional vocabulary. Its main tier joins sentence assembly; its hidden tier only appears at the end of the candidate window. Disable this to compare against the factory dictionary alone.";
"i18n:UserDef.kExternalLexiconEnabled.shortTitle" = "Use the bundled external lexicon";
```

`zh-Hant.lproj`：
```
"i18n:UserDef.kExternalLexiconEnabled.description" = "外部詞庫用來補齊原廠辭典沒有的詞彙。主層參與組句，隱藏層只出現在選字窗末端。關閉後可與單用原廠辭典的結果互相對照。";
"i18n:UserDef.kExternalLexiconEnabled.shortTitle" = "使用隨附的外部詞庫";
```

`zh-Hans.lproj`（由 zh-Hant 謹慎轉換）：
```
"i18n:UserDef.kExternalLexiconEnabled.description" = "外部词库用来补齐原厂辞典没有的词汇。主层参与组句，隐藏层只出现在选字窗末端。关闭后可与单用原厂辞典的结果互相对照。";
"i18n:UserDef.kExternalLexiconEnabled.shortTitle" = "使用随附的外部词库";
```

`ja.lproj`：
```
"i18n:UserDef.kExternalLexiconEnabled.description" = "外部辞書は工場出荷時の辞書にない語彙を補います。メイン層は文の組み立てに参加し、隠し層は候補ウィンドウの末尾にのみ現れます。オフにすると工場出荷時の辞書のみの結果と比較できます。";
"i18n:UserDef.kExternalLexiconEnabled.shortTitle" = "同梱の外部辞書を使う";
```

- [ ] **Step 5: 實作 LMInstantiator 的持有與載入**

建立 `LMInstantiator_ExternalLexiconExtension.swift`：

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Homa

extension LMAssembly.LMInstantiator {
  /// 外部詞庫為程序層級共用狀態，與原廠辭典同一層級；
  /// 會載入或替換它的測試 suite 必須掛上 `.exclusiveLMGlobalState`。
  public internal(set) static var externalLexicon: LMAssembly.LMExternalLexicon?

  /// 載入外部詞庫。開檔失敗、schema 版本不符或輸入模式不符時回傳 false 並保持未載入。
  @discardableResult
  public static func loadExternalLexicon(path: String, expectedMode: String) -> Bool {
    guard let lexicon = LMAssembly.LMExternalLexicon(path: path, expectedMode: expectedMode) else {
      vCLMLog("LMExternalLexicon: unusable at \(path)")
      externalLexicon = nil
      return false
    }
    externalLexicon = lexicon
    vCLMLog(
      "LMExternalLexicon: loaded \(lexicon.meta.mainCount) main / "
        + "\(lexicon.meta.hiddenCount) hidden / \(lexicon.meta.englishCount) english entries "
        + "from \(path)"
    )
    return true
  }

  public static func unloadExternalLexicon() {
    externalLexicon = nil
  }

  /// 目前是否應該使用外部詞庫。偏好由 `LMMgr` 注入至 `config`。
  var isExternalLexiconUsable: Bool {
    config.isExternalLexiconEnabled && Self.externalLexicon != nil
  }
}
```

在 `LMInstantiator.swift` 的 `Config` 結構內，於 `public var isEnglishWordsEnabled` 之後加入：

```swift
    /// 是否使用外部詞庫（由 `PrefMgr` 注入）。
    public var isExternalLexiconEnabled: Bool = true
```

- [ ] **Step 6: 實作 LMMgr 的路徑解析與生命週期**

建立 `LMMgr_ExternalLexicon.swift`：

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import LangModelAssembly
import Shared

extension LMMgr {
  /// 外部詞庫的檔名（依輸入模式）。
  static func externalLexiconFileName(mode: Shared.InputMode) -> String? {
    switch mode {
    case .imeModeCHT: return "vChewing_external-lexicon-cht.sqlite"
    case .imeModeCHS: return "vChewing_external-lexicon-chs.sqlite"
    case .imeModeNULL: return nil
    }
  }

  /// 解析外部詞庫的位置：使用者資料夾優先，找不到才用 App 內建那份。
  /// 兩者皆不存在時回傳 nil。
  public static func externalLexiconURL(mode: Shared.InputMode) -> URL? {
    guard let fileName = externalLexiconFileName(mode: mode) else { return nil }
    let userCopy = URL(fileURLWithPath: dataFolderPath(isDefaultFolder: false))
      .appendingPathComponent(fileName)
    if FileManager.default.isReadableFile(atPath: userCopy.path) { return userCopy }
    guard let bundled = LMAssembly.LMInstantiator
      .externalLexiconBundledURL(fileName: fileName) else { return nil }
    return FileManager.default.isReadableFile(atPath: bundled.path) ? bundled : nil
  }

  /// 依偏好與檔案狀態載入或卸載外部詞庫。偏好切換時呼叫即可，不需重啟。
  public static func reloadExternalLexicon() {
    Shared.InputMode.validCases.forEach { mode in
      mode.langModel.setOptions { config in
        config.isExternalLexiconEnabled = PrefMgr.shared.externalLexiconEnabled
      }
    }
    guard PrefMgr.shared.externalLexiconEnabled else {
      LMAssembly.LMInstantiator.unloadExternalLexicon()
      return
    }
    // 外部詞庫是程序層級共用狀態，只載入目前輸入模式對應的那一份。
    let mode = IMEApp.currentInputMode
    guard let url = externalLexiconURL(mode: mode) else {
      LMAssembly.LMInstantiator.unloadExternalLexicon()
      return
    }
    LMAssembly.LMInstantiator.loadExternalLexicon(path: url.path, expectedMode: mode.rawValue)
  }

  /// 供設定分頁顯示用。
  public static func externalLexiconMeta(
    mode: Shared.InputMode
  )
    -> LMAssembly.LMExternalLexicon.Meta? {
    guard let lexicon = LMAssembly.LMInstantiator.externalLexicon,
          lexicon.meta.mode == mode.rawValue else { return nil }
    return lexicon.meta
  }
}
```

在 `LMInstantiator_EnglishWordsExtension.swift` 內既有的 `englishWordsResourceURL()` 之後，加入同款的內建詞庫定位函式：

```swift
  /// 解析 App 內建外部詞庫的位置。候選路徑與 `englishWordsResourceURL()` 相同，
  /// 同樣刻意不使用 `Bundle.module`（理由見上方註解）。
  public static func externalLexiconBundledURL(fileName: String) -> URL? {
    let bundleName = "LangModelAssembly_LangModelAssembly"
    let resourceName = (fileName as NSString).deletingPathExtension
    let resourceExtension = (fileName as NSString).pathExtension
    let candidates: [URL?] = [
      Bundle.main.resourceURL,
      Bundle(for: _LMABundleFinder.self).resourceURL,
      Bundle.main.bundleURL,
      Bundle(for: _LMABundleFinder.self).bundleURL,
      Bundle.main.bundleURL.deletingLastPathComponent(),
      Bundle(for: _LMABundleFinder.self).bundleURL.deletingLastPathComponent(),
    ]
    for candidate in candidates {
      guard let bundleURL = candidate?.appendingPathComponent(bundleName + ".bundle"),
            let bundle = Bundle(url: bundleURL),
            let resourceURL = bundle.url(
              forResource: resourceName, withExtension: resourceExtension
            )
      else { continue }
      return resourceURL
    }
    return nil
  }
```

`config` 是 `public private(set)`，外部一律經由 `setOptions(handler:)` 修改。偏好值的注入點沿用既有的 `LMInstantiator.syncPrefs()`：在 `config.isPhraseReplacementEnabled = prefs.phraseReplacementEnabled` 那一行所在的區塊內加入一行：

```swift
      config.isExternalLexiconEnabled = prefs.externalLexiconEnabled
```

並在 `LMMgr_Core.swift` 的 `initUserLangModels()` 內，該 `forEach` 結束、`if PrefMgr.shared.associatedPhrasesEnabled` 之前加入：

```swift
      Self.reloadExternalLexicon()
```

- [ ] **Step 7: 辭典設定分頁加入開關與詞庫資訊**

Cocoa 版：`renderCocoa(fixWidth:prefUITab:extraOps:)` 的 closure 是 `(inout UserDefRenderableCocoa) -> ()`，用來綁 target／action，不是變更處理器。因此先在 `VwrSettingsPaneCocoaDictionary.swift` 既有的 `@IBAction func lmmgrConnectCoreDB(_: NSControl)`（約第 243 行）之後加入同款 action：

```swift
    @IBAction
    func lmmgrReloadExternalLexicon(_: NSControl) {
      LMMgr.reloadExternalLexicon()
    }
```

再於 `UserDef.kUseExternalFactoryDict.renderCocoa(...)` 那一組之後加入：

```swift
              UserDef.kExternalLexiconEnabled
                .renderCocoa(
                  fixWidth: innerContentWidth,
                  prefUITab: .tabDictionary
                ) { renderable in
                  renderable.currentControl?.target = self
                  renderable.currentControl?.action
                    = #selector(self.lmmgrReloadExternalLexicon(_:))
                }
```

SwiftUI 版：`renderUI(onChange:)` 的 closure 不帶參數。在 `VwrSettingsPaneDictionary.swift` 的 `UserDef.kUseExternalFactoryDict.renderUI { LMMgr.connectCoreDB() }` 那一組之後加入：

```swift
        UserDef.kExternalLexiconEnabled.renderUI {
          LMMgr.reloadExternalLexicon()
        }
        Text(LMMgr.externalLexiconSummary())
          .font(.caption)
          .foregroundStyle(.secondary)
```

- [ ] **Step 7b: 詞庫資訊摘要（規格 §7.3）**

在 `LMMgr_ExternalLexicon.swift` 加入供兩個分頁共用的摘要字串：

```swift
extension LMMgr {
  /// 設定分頁顯示用的一行摘要。未載入時回傳「未載入」字樣。
  public static func externalLexiconSummary() -> String {
    guard let meta = externalLexiconMeta(mode: IMEApp.currentInputMode) else {
      return "i18n:settings.externalLexicon.notLoaded".i18n
    }
    return String(
      format: "i18n:settings.externalLexicon.summary:%@%@%@%@%@".i18n,
      meta.source,
      meta.generatedAt,
      meta.mainCount.description,
      meta.hiddenCount.description,
      meta.englishCount.description
    )
  }
}
```

Cocoa 版：在上一節加入的 `renderCocoa(...)` 那一組之後加入一行說明標籤，沿用該檔既有的 `makeNSLabel(descriptive:fixWidth:)` 寫法：

```swift
              LMMgr.externalLexiconSummary()
                .makeNSLabel(descriptive: true, fixWidth: innerContentWidth)
```

四個 `Localizable.strings` 各再加兩個鍵（同樣依字母序插入 `i18n:settings.` 區塊）：

`en.lproj`：
```
"i18n:settings.externalLexicon.notLoaded" = "External lexicon: not loaded.";
"i18n:settings.externalLexicon.summary:%@%@%@%@%@" = "External lexicon: %1$@, generated %2$@; %3$@ main / %4$@ hidden / %5$@ English entries.";
```

`zh-Hant.lproj`：
```
"i18n:settings.externalLexicon.notLoaded" = "外部詞庫：未載入。";
"i18n:settings.externalLexicon.summary:%@%@%@%@%@" = "外部詞庫：%1$@，產生於 %2$@；主層 %3$@ 筆、隱藏層 %4$@ 筆、英文 %5$@ 筆。";
```

`zh-Hans.lproj`：
```
"i18n:settings.externalLexicon.notLoaded" = "外部词库：未载入。";
"i18n:settings.externalLexicon.summary:%@%@%@%@%@" = "外部词库：%1$@，产生于 %2$@；主层 %3$@ 笔、隐藏层 %4$@ 笔、英文 %5$@ 笔。";
```

`ja.lproj`：
```
"i18n:settings.externalLexicon.notLoaded" = "外部辞書：未読み込み。";
"i18n:settings.externalLexicon.summary:%@%@%@%@%@" = "外部辞書：%1$@、生成日時 %2$@、メイン %3$@ 件／隠し %4$@ 件／英語 %5$@ 件。";
```

- [ ] **Step 8: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin 2>&1 | grep -E "Test run with|warning:|error:"
plutil -lint Sources/vChewingIME_macOS/Resources/*.lproj/Localizable.strings
```
Expected: MainAssembly 78 tests（76＋2）全部通過、無 warning／error；四個 `.strings` 皆 OK。

- [ ] **Step 9: Commit**

```bash
git add Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_ExternalLexiconExtension.swift \
        Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator.swift \
        Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_EnglishWordsExtension.swift \
        Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_ExternalLexicon.swift \
        Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_Core.swift \
        Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/Settings \
        Packages/vChewing_Shared/Sources/Shared \
        Sources/vChewingIME_macOS/Resources \
        Packages/vChewing_MainAssembly4Darwin/Tests/MainAssembly4DarwinTests/MainAssemblyTests_ExternalLexicon.swift
git commit -m "Shared, LMAssembly, MainAssembly, Resources // ExternalLexicon: Add the preference, path resolution and load lifecycle.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 3: 主層併入組句查詢

**Files:**
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator.swift:738`（`rawAllUnigrams += factoryCoreUnigramsResult` 之後）
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_ExternalLexiconExtension.swift`
- Test: `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMExternalLexiconTests.swift`

**Interfaces:**
- Consumes: Task 1 的 `unigrams(keyChain:keyArray:tier:)`；Task 2 的 `externalLexicon`、`isExternalLexiconUsable`。
- Produces：`LMAssembly.LMInstantiator`（public）`func hiddenExternalUnigramsFor(keyArray: [String]) -> [Homa.Gram]`；`unigramsFor(keyArray:)` 的結果在偏好開啟且詞庫載入時含主層條目。

- [ ] **Step 1: 寫失敗的測試**

在 `LMExternalLexiconTests.swift` 追加。注意此 suite 自此會動到程序層級靜態狀態，需把宣告改為 `@Suite(.serialized, .exclusiveLMGlobalState)`：

```swift
  /// 主層併入組句查詢、隱藏層不併入、與原廠同鍵同值者去重。
  @Test
  func testMerge_MainTierJoinsUnigramsAndHiddenDoesNot() throws {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(
      textMapData: LMATestsData.textMapTestCoreLMData
    )
    let fixture = try Self.makeFixture(zhuyin: [
      (readingKey: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", value: "自定義", score: -4.0, tier: .main),
      (readingKey: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", value: "自訂議", score: -7.5, tier: .hidden),
    ])
    defer {
      fixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: fixture.path, expectedMode: "imeModeCHT"
    ))
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isExternalLexiconEnabled = true
    }
    let keyArray = ["ㄗˋ", "ㄉㄧㄥˋ", "ㄧˋ"]
    let values = instance.unigramsFor(keyArray: keyArray).map(\.current)
    #expect(values.contains("自定義"))
    #expect(!values.contains("自訂議"))
    #expect(instance.hiddenExternalUnigramsFor(keyArray: keyArray).map(\.current) == ["自訂議"])
  }

  /// 偏好關閉時完全不查外部詞庫。
  @Test
  func testMerge_PreferenceOffBypassesLexicon() throws {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(
      textMapData: LMATestsData.textMapTestCoreLMData
    )
    let fixture = try Self.makeFixture()
    defer {
      fixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: fixture.path, expectedMode: "imeModeCHT"
    ))
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isExternalLexiconEnabled = false
    }
    let keyArray = ["ㄗˋ", "ㄉㄧㄥˋ", "ㄧˋ"]
    #expect(!instance.unigramsFor(keyArray: keyArray).map(\.current).contains("自定義"))
    #expect(instance.hiddenExternalUnigramsFor(keyArray: keyArray).isEmpty)
  }

  /// 外部詞庫與既有結果同（鍵鏈, 值）時只保留既有那筆。
  @Test
  func testMerge_DeduplicatesAgainstExistingResults() throws {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(
      textMapData: LMATestsData.textMapTestCoreLMData
    )
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isExternalLexiconEnabled = true
    }
    let keyArray = ["ㄕㄨˋ"]
    let baseline = instance.unigramsFor(keyArray: keyArray)
    let duplicated = try #require(baseline.first)
    let fixture = try Self.makeFixture(zhuyin: [
      (readingKey: "ㄕㄨˋ", value: duplicated.current, score: -1.0, tier: .main),
    ], english: [])
    defer {
      fixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: fixture.path, expectedMode: "imeModeCHT"
    ))
    let merged = instance.unigramsFor(keyArray: keyArray)
    #expect(merged.filter { $0.current == duplicated.current }.count == 1)
  }
```

該檔頂端需補上 `import LMAssemblyMaterials4Tests`。

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --no-parallel --package-path Packages/vChewing_LangModelAssembly --filter LMExternalLexiconTests 2>&1 | tail -15
```
Expected: 編譯錯誤，`hiddenExternalUnigramsFor` 不存在。

- [ ] **Step 3: 實作查詢門面**

在 `LMInstantiator_ExternalLexiconExtension.swift` 追加：

```swift
extension LMAssembly.LMInstantiator {
  /// 主層條目。呼叫端負責與既有結果去重。
  func mainExternalUnigramsFor(keyChain: String, keyArray: [String]) -> [Homa.Gram] {
    guard isExternalLexiconUsable, let lexicon = Self.externalLexicon else { return [] }
    return lexicon.unigrams(keyChain: keyChain, keyArray: keyArray, tier: .main)
  }

  /// 隱藏層條目。不參與組句，只供候選清單在末端追加之用。
  public func hiddenExternalUnigramsFor(keyArray: [String]) -> [Homa.Gram] {
    guard isExternalLexiconUsable, let lexicon = Self.externalLexicon else { return [] }
    let keyChain = keyArray.joined(separator: "-")
    return lexicon
      .unigrams(keyChain: keyChain, keyArray: keyArray, tier: .hidden)
      .sorted { $0.probability > $1.probability }
  }
}
```

- [ ] **Step 4: 掛接到 unigramsFor**

在 `LMInstantiator.swift` 的 `rawAllUnigrams += factoryCoreUnigramsResult`（第 738 行）之後加入：

```swift
        // 外部詞庫主層：與原廠對等參與組句，但同（鍵鏈, 值）者以既有結果為準。
        let externalMain = mainExternalUnigramsFor(keyChain: keyChain, keyArray: flatKeyArray)
        if !externalMain.isEmpty {
          var seenPairs = Set(rawAllUnigrams.map { "\($0.keyArray.joined(separator: "-"))\t\($0.current)" })
          for gram in externalMain {
            let signature = "\(gram.keyArray.joined(separator: "-"))\t\(gram.current)"
            guard !seenPairs.contains(signature) else { continue }
            seenPairs.insert(signature)
            rawAllUnigrams.append(gram)
          }
        }
```

- [ ] **Step 5: 執行測試確認通過**

Run:
```bash
swift test --no-parallel --package-path Packages/vChewing_LangModelAssembly 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 16 / 20 / 140（137＋3）全部通過，無 warning／error。

- [ ] **Step 6: Commit**

```bash
git add Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator.swift \
        Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_ExternalLexiconExtension.swift \
        Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMExternalLexiconTests.swift
git commit -m "LMAssembly // ExternalLexicon: Merge the main tier into sentence assembly with deduplication.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 4: 候選清單末端追加隱藏層

**Files:**
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_CoreProtocol.swift`（`generateArrayOfCandidates` 內，子專案 C 追加英文補全候選之後）
- Test: `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases8.swift`（新）

**Interfaces:**
- Consumes: Task 3 的 `currentLM.hiddenExternalUnigramsFor(keyArray:)`。
- Produces：`InputHandlerProtocol`（internal）`func hiddenExternalCandidates() -> [CandidateInState]`。

- [ ] **Step 1: 寫失敗的測試**

建立 `InputHandlerTests_Cases8.swift`：

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import LangModelAssembly
import Shared
import Testing

@testable import Typewriter

// MARK: - 外部詞庫的隱藏層候選

extension InputHandlerTests {
  /// 在測試用 LM 上掛一份合成外部詞庫，回傳還原用 closure。
  func prepareExternalLexicon(
    zhuyin: [(readingKey: String, value: String, score: Double, tier: LMAssembly.LMExternalLexicon.Tier)]
  ) throws -> () -> () {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("IHExternalLexicon-\(UUID().uuidString).sqlite")
    try LMAssembly.LMExternalLexicon.Writer.write(
      to: url.path,
      mode: "imeModeCHT",
      source: "typewriter test",
      converterVersion: "test",
      zhuyin: zhuyin,
      english: []
    )
    let loaded = LMAssembly.LMInstantiator.loadExternalLexicon(
      path: url.path, expectedMode: "imeModeCHT"
    )
    #expect(loaded)
    let original = testHandler.currentLM.config.isExternalLexiconEnabled
    testHandler.currentLM.setOptions { config in config.isExternalLexiconEnabled = true }
    return {
      testHandler.currentLM.setOptions { config in
        config.isExternalLexiconEnabled = original
      }
      LMAssembly.LMInstantiator.unloadExternalLexicon()
      try? FileManager.default.removeItem(at: url)
    }
  }

  /// IH801：隱藏層候選出現在所有既有候選之後，且不影響既有順序。
  @Test
  func test_IH801_HiddenTierAppendedAfterExistingCandidates() throws {
    let restore = try prepareExternalLexicon(zhuyin: [
      (readingKey: "ㄕㄨˋ", value: "鶐", score: -8.0, tier: .hidden),
    ])
    defer { restore() }
    typeSentence("gj4")
    let candidates = testHandler.generateArrayOfCandidates().map(\.value)
    let hiddenIndex = try #require(candidates.firstIndex(of: "鶐"))
    #expect(hiddenIndex == candidates.count - 1)
    #expect(candidates.count > 1)
    testSession.switchState(.ofAbortion())
    testHandler.clear()
  }

  /// IH802：隱藏層與既有候選同（鍵鏈, 值）時只出現一次；偏好關閉時完全不出現。
  @Test
  func test_IH802_HiddenTierDeduplicatesAndRespectsPreference() throws {
    let baseline = { () -> String in
      self.typeSentence("gj4")
      let first = self.testHandler.generateArrayOfCandidates().first?.value ?? ""
      self.testSession.switchState(.ofAbortion())
      self.testHandler.clear()
      return first
    }()
    let restore = try prepareExternalLexicon(zhuyin: [
      (readingKey: "ㄕㄨˋ", value: baseline, score: -8.0, tier: .hidden),
    ])
    defer { restore() }
    typeSentence("gj4")
    let candidates = testHandler.generateArrayOfCandidates().map(\.value)
    #expect(candidates.filter { $0 == baseline }.count == 1)
    testSession.switchState(.ofAbortion())
    testHandler.clear()

    testHandler.currentLM.setOptions { config in config.isExternalLexiconEnabled = false }
    typeSentence("gj4")
    #expect(testHandler.hiddenExternalCandidates(
      forSpansOf: testHandler.generateArrayOfCandidates()
    ).isEmpty)
    testSession.switchState(.ofAbortion())
    testHandler.clear()
  }

  /// IH803：只存在於外部主層的詞，打出讀音就要能組出來（規格 EL15）。
  @Test
  func test_IH803_MainTierReachableWhileTyping() throws {
    // ㄕㄨˋ-ㄍㄨㄛˇ 在原廠詞庫內沒有這個值，只有外部主層提供。
    let restore = try prepareExternalLexicon(zhuyin: [
      (readingKey: "ㄕㄨˋ-ㄍㄨㄛˇ", value: "樹粿", score: -1.0, tier: .main),
    ])
    defer { restore() }
    typeSentence("gj4eji3")
    #expect(testHandler.assembler.assembledSentence.values.contains("樹粿"))
    testSession.switchState(.ofAbortion())
    testHandler.clear()
  }
}
```

按鍵序列依大千排列推得：ㄕ=`g`、ㄨ=`j`、ˋ=`4`；ㄍ=`e`、ㄨ=`j`、ㄛ=`i`、ˇ=`3`，故 `gj4eji3` 即 `ㄕㄨˋㄍㄨㄛˇ`。

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter --filter "test_IH80" 2>&1 | tail -15
```
Expected: 編譯錯誤，`hiddenExternalCandidates` 不存在。

- [ ] **Step 3: 實作候選產生與掛接**

在 `InputHandler_CoreProtocol.swift` 的 `generateArrayOfCandidates(fixOrder:)` 內，於子專案 C 追加英文補全候選那一段之後加入：

```swift
    // 外部詞庫隱藏層：不參與組句，只在所有既有候選之後追加，並對清單內既有項目去重。
    let hiddenExternal = hiddenExternalCandidates(forSpansOf: finalCandidates)
    if !hiddenExternal.isEmpty {
      var seenPairs = Set(
        finalCandidates.map { "\($0.keyArray.joined(separator: "-"))\t\($0.value)" }
      )
      for candidate in hiddenExternal {
        let signature = "\(candidate.keyArray.joined(separator: "-"))\t\(candidate.value)"
        guard !seenPairs.contains(signature) else { continue }
        seenPairs.insert(signature)
        finalCandidates.append(candidate)
      }
    }
```

在同一個 extension 內加入：

```swift
  /// 既有候選所涵蓋的每一個讀音跨距，各自查外部詞庫的隱藏層，合併後依分數由高至低排序。
  ///
  /// 候選窗同時呈現多種詞長（`fetchRawQueriedCandidatesFromAssembler()` 的結果即如此），
  /// 因此以既有候選的 `keyArray` 為準逐一查詢，不另外推算游標段落。
  func hiddenExternalCandidates(forSpansOf candidates: [CandidateInState]) -> [CandidateInState] {
    guard !candidates.isEmpty else { return [] }
    var visitedSpans = Set<String>()
    var grams: [Homa.Gram] = []
    for candidate in candidates {
      let span = candidate.keyArray.joined(separator: "-")
      guard !visitedSpans.contains(span) else { continue }
      visitedSpans.insert(span)
      grams += currentLM.hiddenExternalUnigramsFor(keyArray: candidate.keyArray)
    }
    return grams
      .sorted { $0.probability > $1.probability }
      .map { (keyArray: $0.keyArray, value: $0.current) }
  }
```

`CandidateInState` 是 `(keyArray: [String], value: String)`（`Shared/Protocols/IMEStateProtocolAndData.swift:13`）。

- [ ] **Step 4: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 151 tests（148＋3）全部通過，無 warning／error。

- [ ] **Step 5: Commit**

```bash
git add Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_CoreProtocol.swift \
        Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases8.swift
git commit -m "Typewriter // ExternalLexicon: Append the hidden tier at the end of the candidate list.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 5: 英文詞庫併入

**Files:**
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_AutoCompletionExtension.swift`
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_EnglishWordsExtension.swift:200-211`（`supplyEnglishWordUnigrams`）
- Test: `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMExternalLexiconTests.swift`

**Interfaces:**
- Consumes: Task 1 的 `englishEntries(prefix:limit:)`；Task 2 的 `isExternalLexiconUsable`。
- Produces：`EnglishCompletion.Source` 新增 `case externalLexicon`；`sourceRank` 回傳 3。

- [ ] **Step 1: 寫失敗的測試**

在 `LMExternalLexiconTests.swift` 追加：

```swift
  /// 外部英文詞排在內建詞頻表之後；已在內建表內者不重複。
  @Test
  func testEnglish_ExternalTierRanksAfterBuiltInAndDeduplicates() throws {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(
      textMapData: LMATestsData.textMapTestCoreLMData
    )
    LMAssembly.LMInstantiator.loadEnglishWordsData()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
      config.isExternalLexiconEnabled = true
    }
    let builtIn = try #require(instance.englishCompletions(prefix: "cal", limit: 30).first?.word)
    let fixture = try Self.makeFixture(zhuyin: [], english: [
      (word: "calquerific", score: -3.0),
      (word: builtIn, score: -1.0),
    ])
    defer {
      fixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: fixture.path, expectedMode: "imeModeCHT"
    ))
    let results = instance.englishCompletions(prefix: "cal", limit: 30)
    let external = try #require(results.first { $0.word == "calquerific" })
    #expect(external.source == .externalLexicon)
    #expect(results.filter { $0.word == builtIn }.count == 1)
    let externalIndex = try #require(results.firstIndex { $0.word == "calquerific" })
    let builtInIndex = try #require(results.firstIndex { $0.word == builtIn })
    #expect(builtInIndex < externalIndex)
  }

  /// 混打英文候選同樣吃得到外部詞庫，且偏好關閉時不吃。
  @Test
  func testEnglish_MixedInputCandidatesIncludeExternalWords() throws {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(
      textMapData: LMATestsData.textMapTestCoreLMData
    )
    LMAssembly.LMInstantiator.loadEnglishWordsData()
    defer { LMAssembly.LMInstantiator.disconnectEnglishWordsData() }
    let fixture = try Self.makeFixture(zhuyin: [], english: [
      (word: "calquerific", score: -3.0),
    ])
    defer {
      fixture.cleanup()
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: fixture.path, expectedMode: "imeModeCHT"
    ))
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
      config.isExternalLexiconEnabled = true
    }
    #expect(instance.supplyEnglishWordUnigrams(keyArray: ["calquerific"])
      .map(\.current).contains("calquerific"))
    instance.setOptions { config in config.isExternalLexiconEnabled = false }
    #expect(!instance.supplyEnglishWordUnigrams(keyArray: ["calquerific"])
      .map(\.current).contains("calquerific"))
  }
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --no-parallel --package-path Packages/vChewing_LangModelAssembly --filter LMExternalLexiconTests 2>&1 | tail -15
```
Expected: 編譯錯誤，`EnglishCompletion.Source` 沒有 `externalLexicon`。

- [ ] **Step 3: 新增第四層來源**

`LMInstantiator_AutoCompletionExtension.swift` 的 `enum Source` 內，於 `case lexicon` 之後加入：

```swift
      /// 外部詞庫（E）的英文詞表。
      case externalLexicon
```

`sourceRank` 內加入：

```swift
    case .externalLexicon: return 3
```

在 `englishCompletions(prefix:limit:)` 內「3. 內建詞頻表」那個迴圈之後加入：

```swift
    // 4. 外部詞庫的英文詞表。
    if isExternalLexiconUsable, let lexicon = Self.externalLexicon {
      for entry in lexicon.englishEntries(prefix: normalized, limit: limit * 4)
        where !seen.contains(entry.word) {
        results.append(
          .init(
            word: entry.word,
            typedForm: entry.word,
            score: entry.score,
            learnedCount: 0,
            source: .externalLexicon
          )
        )
        seen.insert(entry.word)
      }
    }
```

- [ ] **Step 4: 混打英文候選併入**

`LMInstantiator_EnglishWordsExtension.swift` 的 `supplyEnglishWordUnigrams(keyArray:)` 內，於 `result.append(contentsOf: learnedEnglishWordGrams(for: key))` 之後加入：

```swift
    if isExternalLexiconUsable, let lexicon = Self.externalLexicon {
      let existing = Set(result.map(\.current))
      for entry in lexicon.englishEntries(prefix: key, limit: 1) where entry.word == key {
        guard !existing.contains(entry.word) else { continue }
        result.append(
          Homa.Gram(keyArray: keyArray, value: entry.word, score: entry.score)
        )
      }
    }
```

- [ ] **Step 5: 執行測試確認通過**

Run:
```bash
swift test --no-parallel --package-path Packages/vChewing_LangModelAssembly 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 16 / 20 / 142（140＋2）全部通過，無 warning／error。

- [ ] **Step 6: Commit**

```bash
git add Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_AutoCompletionExtension.swift \
        Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_EnglishWordsExtension.swift \
        Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMExternalLexiconTests.swift
git commit -m "LMAssembly // ExternalLexicon: Add the external English tier to completions and mixed input.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 6: 一次性轉換器

**Files:**
- Create: `Packages/vChewing_OtherIMEDataReader/Sources/AsusBaseLexiconKit/AsusBaseLexicon.swift`（轉換邏輯，可被測試相依）
- Create: `Packages/vChewing_OtherIMEDataReader/Sources/AsusBaseLexiconConverter/main.swift`（只有命令列進入點）
- Modify: `Packages/vChewing_OtherIMEDataReader/Package.swift`
- Test: `Packages/vChewing_OtherIMEDataReader/Tests/AsusSmartInputDBKitTests/AsusBaseLexiconTests.swift`（新）

**Interfaces:**
- Consumes: 既有的 `AsusSmartInputDBKit.AsusReading.splitSyllables(_:)`；`Tekkon.Composer`；Task 1 的 `LMAssembly.LMExternalLexicon.Writer` 與 `Tier`。
- Produces：`public enum AsusBaseLexicon`，含
  - `public struct ConversionReport: Equatable { public var mainAccepted: Int; public var mainSkipped: Int; public var hiddenAccepted: Int; public var hiddenSkipped: Int; public var englishAccepted: Int; public var englishSkipped: Int }`
  - `public static func convert(zhtwPath: String?, englishPath: String?, outputPath: String, mode: String, source: String) throws -> ConversionReport`

- [ ] **Step 1: 調整 Package.swift**

`Packages/vChewing_OtherIMEDataReader/Package.swift`：`dependencies` 加入兩行，`targets` 加入一個 executable target，`testTarget` 的 dependencies 加入該 target。

```swift
  dependencies: [
    .package(path: "../CSQLite3Lib"),
    .package(path: "../vChewing_LangModelAssembly"),
    .package(path: "../vChewing_Tekkon"),
  ],
```

轉換邏輯放在一般 target、命令列進入點放在 executable target，測試相依前者（測試 target 不相依 executable target）：

```swift
    .target(
      name: "AsusBaseLexiconKit",
      dependencies: [
        "AsusSmartInputDBKit",
        .product(name: "CSQLite3Lib", package: "CSQLite3Lib"),
        .product(name: "LangModelAssembly", package: "vChewing_LangModelAssembly"),
        .product(name: "Tekkon", package: "vChewing_Tekkon"),
      ]
    ),
    .executableTarget(
      name: "AsusBaseLexiconConverter",
      dependencies: ["AsusBaseLexiconKit"]
    ),
```

`AsusSmartInputDBKitTests` 的 dependencies 加入 `"AsusBaseLexiconKit"`。

確認無循環相依：`vChewing_LangModelAssembly` 的 `Package.swift` 不得出現 `OtherIMEDataReader`。

- [ ] **Step 2: 寫失敗的測試**

建立 `AsusBaseLexiconTests.swift`：

```swift
// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import CSQLite3Lib
import Foundation
import LangModelAssembly
import Testing

@testable import AsusBaseLexiconKit

// MARK: - ASUS 基礎詞庫轉換器

@Suite(.serialized)
struct AsusBaseLexiconTests {
  /// 以 SQLite C API 建立仿 ASUS 基礎詞庫的分片來源檔。
  static func makeSource(named name: String, sql: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("AsusBase-\(name)-\(UUID().uuidString).db")
    var db: OpaquePointer?
    guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else {
      throw NSError(domain: "AsusBaseLexiconTests", code: 1)
    }
    defer { sqlite3_close(db) }
    var errorMessage: UnsafeMutablePointer<CChar>?
    guard sqlite3_exec(db, sql, nil, nil, &errorMessage) == SQLITE_OK else {
      let message = errorMessage.map { String(cString: $0) } ?? "unknown"
      sqlite3_free(errorMessage)
      throw NSError(domain: "AsusBaseLexiconTests", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
    }
    return url
  }

  static let zhtwSQL = """
  CREATE TABLE 'ZhuYin_tsi_sh' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL);
  CREATE TABLE 'ZhuYin_hidden_tsi_sh' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL);
  CREATE TABLE 'valid_zhuyin_spelling' (spelling TEXT NOT NULL);
  INSERT INTO 'ZhuYin_tsi_sh' (tsi, bpmf, count, user_count) VALUES ('樹果', 'ㄕㄨˋㄍㄨㄛˇ', 400, 7), ('數', 'ㄕㄨˋ', 100, 3);
  INSERT INTO 'ZhuYin_tsi_sh' (tsi, bpmf, count, user_count) VALUES ('壞資料', 'ㄕㄨˋ', 50, 0);
  INSERT INTO 'ZhuYin_hidden_tsi_sh' (tsi, bpmf, count, user_count) VALUES ('鶐', 'ㄕㄨˋ', 9, 0);
  INSERT INTO 'valid_zhuyin_spelling' (spelling) VALUES ('ㄕㄨˋ');
  """

  static let englishSQL = """
  CREATE TABLE 'All_word_phrase_EN' (word TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL);
  CREATE TABLE 'translation_a_EN' (word TEXT NOT NULL, phonetic TEXT, translation TEXT);
  INSERT INTO 'All_word_phrase_EN' (word, count, user_count) VALUES ('calquerific', 300, 5), ('not a word', 10, 0), ('Zeta9', 20, 0);
  """

  @Test
  func testConvert_LayersScoresAndKeyChains() throws {
    let zhtw = try Self.makeSource(named: "zhtw", sql: Self.zhtwSQL)
    let english = try Self.makeSource(named: "en", sql: Self.englishSQL)
    let output = FileManager.default.temporaryDirectory
      .appendingPathComponent("converted-\(UUID().uuidString).sqlite")
    defer { [zhtw, english, output].forEach { try? FileManager.default.removeItem(at: $0) } }

    let report = try AsusBaseLexicon.convert(
      zhtwPath: zhtw.path,
      englishPath: english.path,
      outputPath: output.path,
      mode: "imeModeCHT",
      source: "unit test"
    )
    #expect(report.mainAccepted == 2)   // 樹果、數
    #expect(report.mainSkipped == 1)    // 壞資料：音節數與字數不符
    #expect(report.hiddenAccepted == 1)
    #expect(report.englishAccepted == 1) // calquerific；含空白與數字者略過
    #expect(report.englishSkipped == 2)

    let lexicon = try #require(
      LMAssembly.LMExternalLexicon(path: output.path, expectedMode: "imeModeCHT")
    )
    #expect(lexicon.meta.mainCount == 2)
    #expect(lexicon.meta.hiddenCount == 1)
    #expect(lexicon.meta.englishCount == 1)
    let main = lexicon.unigrams(
      keyChain: "ㄕㄨˋ-ㄍㄨㄛˇ", keyArray: ["ㄕㄨˋ", "ㄍㄨㄛˇ"], tier: .main
    )
    #expect(main.map(\.current) == ["樹果"])
    let score = try #require(main.first?.probability)
    #expect(score > -9.4 && score < 0)
    #expect(lexicon.unigrams(keyChain: "ㄕㄨˋ", keyArray: ["ㄕㄨˋ"], tier: .hidden)
      .map(\.current) == ["鶐"])
  }

  @Test
  func testConvert_RejectsMissingSourceWithoutWritingOutput() throws {
    let output = FileManager.default.temporaryDirectory
      .appendingPathComponent("converted-\(UUID().uuidString).sqlite")
    defer { try? FileManager.default.removeItem(at: output) }
    #expect(throws: (any Error).self) {
      try AsusBaseLexicon.convert(
        zhtwPath: "/nonexistent/zhtw.db",
        englishPath: nil,
        outputPath: output.path,
        mode: "imeModeCHT",
        source: "unit test"
      )
    }
    #expect(!FileManager.default.fileExists(atPath: output.path))
  }

  @Test
  func testConvert_LeavesNoWALSidecars() throws {
    let zhtw = try Self.makeSource(named: "zhtw2", sql: Self.zhtwSQL)
    let output = FileManager.default.temporaryDirectory
      .appendingPathComponent("converted-\(UUID().uuidString).sqlite")
    defer { [zhtw, output].forEach { try? FileManager.default.removeItem(at: $0) } }
    _ = try AsusBaseLexicon.convert(
      zhtwPath: zhtw.path, englishPath: nil, outputPath: output.path,
      mode: "imeModeCHT", source: "unit test"
    )
    for suffix in ["-wal", "-shm"] {
      #expect(!FileManager.default.fileExists(atPath: output.path + suffix))
    }
  }
}
```

- [ ] **Step 3: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_OtherIMEDataReader --filter AsusBaseLexiconTests 2>&1 | tail -15
```
Expected: 編譯錯誤，`AsusBaseLexicon` 不存在。

- [ ] **Step 4: 實作轉換邏輯**

建立 `Sources/AsusBaseLexiconKit/AsusBaseLexicon.swift`：

```swift
// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import AsusSmartInputDBKit
import CSQLite3Lib
import Foundation
import LangModelAssembly
import Tekkon

/// 一次性轉換器：把 ASUS 智慧輸入法的基礎詞庫轉成唯音的外部詞庫格式。
///
/// 本檔只含結構知識（表名與欄位），不含任何詞條內容。產出的詞庫檔內容為原廠商著作物，
/// 其散布與否由使用者自行判斷（見設計規格 E-5）。
public enum AsusBaseLexicon {
  public struct ConversionReport: Equatable {
    public var mainAccepted = 0
    public var mainSkipped = 0
    public var hiddenAccepted = 0
    public var hiddenSkipped = 0
    public var englishAccepted = 0
    public var englishSkipped = 0
  }

  public enum ConversionError: Error, Equatable {
    case cannotOpenSource(path: String)
    case noUsableTables(path: String)
  }

  /// 轉換。`zhtwPath` 與 `englishPath` 皆可為 nil（只轉其中一邊）。
  public static func convert(
    zhtwPath: String?,
    englishPath: String?,
    outputPath: String,
    mode: String,
    source: String
  ) throws
    -> ConversionReport {
    var report = ConversionReport()
    var zhuyinRows: [(
      readingKey: String, value: String, score: Double,
      tier: LMAssembly.LMExternalLexicon.Tier
    )] = []
    var englishRows: [(word: String, score: Double)] = []

    if let zhtwPath {
      let db = try openReadOnly(path: zhtwPath)
      defer { sqlite3_close(db) }
      let mainTables = tableNames(db: db, likePattern: "ZhuYin\\_tsi\\_%")
      let hiddenTables = tableNames(db: db, likePattern: "ZhuYin\\_hidden\\_tsi\\_%")
      guard !mainTables.isEmpty || !hiddenTables.isEmpty else {
        throw ConversionError.noUsableTables(path: zhtwPath)
      }
      let mainRaw = collectChinese(db: db, tables: mainTables, report: &report, isHidden: false)
      let hiddenRaw = collectChinese(db: db, tables: hiddenTables, report: &report, isHidden: true)
      zhuyinRows += normalizeChinese(mainRaw, tier: .main)
      zhuyinRows += normalizeChinese(hiddenRaw, tier: .hidden)
    }

    if let englishPath {
      let db = try openReadOnly(path: englishPath)
      defer { sqlite3_close(db) }
      let tables = tableNames(db: db, likePattern: "All\\_word\\_phrase\\_EN")
      guard !tables.isEmpty else { throw ConversionError.noUsableTables(path: englishPath) }
      let raw = collectEnglish(db: db, tables: tables, report: &report)
      englishRows = normalizeEnglish(raw)
    }

    try LMAssembly.LMExternalLexicon.Writer.write(
      to: outputPath,
      mode: mode,
      source: source,
      converterVersion: converterVersion,
      zhuyin: zhuyinRows,
      english: englishRows
    )
    return report
  }

  static let converterVersion = "AsusBaseLexiconConverter/1"

  /// 分數：以該層的總計數正規化後取對數，下限 -9.4（避開既有哨兵值）。
  static func normalizedScore(count: Int, total: Int) -> Double {
    guard total > 0 else { return -9.4 }
    let ratio = Double(max(count, 1)) / Double(total)
    return Swift.max(-9.4, log10(ratio))
  }

  // MARK: Private

  private static func openReadOnly(path: String) throws -> OpaquePointer {
    guard FileManager.default.isReadableFile(atPath: path) else {
      throw ConversionError.cannotOpenSource(path: path)
    }
    var pointer: OpaquePointer?
    let uri = URL(fileURLWithPath: path).absoluteString + "?immutable=1"
    guard sqlite3_open_v2(
      uri, &pointer, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil
    ) == SQLITE_OK, let pointer else {
      if let pointer { sqlite3_close(pointer) }
      throw ConversionError.cannotOpenSource(path: path)
    }
    return pointer
  }

  private static func tableNames(db: OpaquePointer, likePattern: String) -> [String] {
    var names: [String] = []
    var statement: OpaquePointer?
    let sql = "SELECT name FROM sqlite_master WHERE type='table' AND name LIKE ? ESCAPE '\\' ORDER BY name;"
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
      return []
    }
    defer { sqlite3_finalize(statement) }
    sqlite3_bind_text(statement, 1, likePattern, -1, transient)
    while sqlite3_step(statement) == SQLITE_ROW {
      guard let raw = sqlite3_column_text(statement, 0) else { continue }
      names.append(String(cString: raw))
    }
    return names
  }

  private static let transient = unsafeBitCast(-1 as Int, to: sqlite3_destructor_type.self)

  /// 以雙引號包覆識別字，內部的雙引號以兩個雙引號逃逸。
  /// `AsusSmartInputDBKit` 內的同名函式是 internal，跨模組取用不到，故在此自備一份。
  private static func quote(_ identifier: String) -> String {
    "\"" + identifier.replacingOccurrences(of: "\"", with: "\"\"") + "\""
  }

  /// 收集中文原始列；`user_count` 一律忽略（那是原機器上的學習計數，屬 D3 範疇）。
  private static func collectChinese(
    db: OpaquePointer,
    tables: [String],
    report: inout ConversionReport,
    isHidden: Bool
  )
    -> [(readingKey: String, value: String, count: Int)] {
    var accepted: [String: (readingKey: String, value: String, count: Int)] = [:]
    var skipped = 0
    for table in tables {
      var statement: OpaquePointer?
      let sql = "SELECT tsi, bpmf, count FROM " + quote(table) + ";"
      guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
        continue
      }
      defer { sqlite3_finalize(statement) }
      while sqlite3_step(statement) == SQLITE_ROW {
        guard let rawPhrase = sqlite3_column_text(statement, 0),
              let rawReading = sqlite3_column_text(statement, 1) else {
          skipped += 1
          continue
        }
        let phrase = String(cString: rawPhrase)
        let reading = String(cString: rawReading)
        let count = Int(sqlite3_column_int64(statement, 2))
        guard let syllables = AsusSmartInputDBKit.AsusReading.splitSyllables(reading),
              syllables.count == phrase.count,
              syllables.allSatisfy(isPronounceableSyllable)
        else {
          skipped += 1
          continue
        }
        let readingKey = syllables.joined(separator: "-")
        let signature = readingKey + "\t" + phrase
        if let existing = accepted[signature], existing.count >= count { continue }
        accepted[signature] = (readingKey: readingKey, value: phrase, count: count)
      }
    }
    if isHidden {
      report.hiddenAccepted = accepted.count
      report.hiddenSkipped = skipped
    } else {
      report.mainAccepted = accepted.count
      report.mainSkipped = skipped
    }
    return Array(accepted.values)
  }

  /// `receiveKey(fromPhonabet:)` 一次只吃一個 Unicode scalar（見
  /// `Tekkon_SyllableComposer.swift:320`），故逐字元餵入後再判定。
  /// 不可用 `Tekkon.Composer(syllable, arrange:)`：該建構子走的是鍵盤按鍵語義而非注音符號。
  private static func isPronounceableSyllable(_ syllable: String) -> Bool {
    var composer = Tekkon.Composer(arrange: .ofDachen)
    syllable.unicodeScalars.forEach { _ = composer.receiveKey(fromPhonabet: $0) }
    return composer.isPronounceable
  }

  private static func normalizeChinese(
    _ rows: [(readingKey: String, value: String, count: Int)],
    tier: LMAssembly.LMExternalLexicon.Tier
  )
    -> [(
      readingKey: String, value: String, score: Double,
      tier: LMAssembly.LMExternalLexicon.Tier
    )] {
    let total = rows.reduce(0) { $0 + Swift.max($1.count, 1) }
    return rows.map {
      (
        readingKey: $0.readingKey,
        value: $0.value,
        score: normalizedScore(count: $0.count, total: total),
        tier: tier
      )
    }
  }

  /// 只收全為 ASCII 字母的詞。
  private static func collectEnglish(
    db: OpaquePointer,
    tables: [String],
    report: inout ConversionReport
  )
    -> [(word: String, count: Int)] {
    var accepted: [String: Int] = [:]
    var skipped = 0
    for table in tables {
      var statement: OpaquePointer?
      let sql = "SELECT word, count FROM " + quote(table) + ";"
      guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
        continue
      }
      defer { sqlite3_finalize(statement) }
      while sqlite3_step(statement) == SQLITE_ROW {
        guard let rawWord = sqlite3_column_text(statement, 0) else {
          skipped += 1
          continue
        }
        let word = String(cString: rawWord)
        let count = Int(sqlite3_column_int64(statement, 1))
        guard !word.isEmpty, word.allSatisfy({ $0.isASCII && $0.isLetter }) else {
          skipped += 1
          continue
        }
        accepted[word] = Swift.max(accepted[word] ?? 0, count)
      }
    }
    report.englishAccepted = accepted.count
    report.englishSkipped = skipped
    return accepted.map { (word: $0.key, count: $0.value) }
  }

  private static func normalizeEnglish(
    _ rows: [(word: String, count: Int)]
  )
    -> [(word: String, score: Double)] {
    let total = rows.reduce(0) { $0 + Swift.max($1.count, 1) }
    return rows.map {
      (word: $0.word, score: normalizedScore(count: $0.count, total: total))
    }
  }
}
```

建立 `Sources/AsusBaseLexiconConverter/main.swift`：

```swift
// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import AsusBaseLexiconKit
import Foundation

/// 一次性命令列工具。詳見 docs/superpowers/specs/2026-09-20-external-lexicon-design.md §8。
func parseArgument(_ name: String) -> String? {
  let arguments = CommandLine.arguments
  guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else {
    return nil
  }
  return arguments[index + 1]
}

guard let outputPath = parseArgument("--output") else {
  print("""
  usage: AsusBaseLexiconConverter --output <path> [--zhtw <path>] [--english <path>] \
  [--mode imeModeCHT] [--source "<text>"]
  """)
  exit(2)
}

do {
  let report = try AsusBaseLexicon.convert(
    zhtwPath: parseArgument("--zhtw"),
    englishPath: parseArgument("--english"),
    outputPath: outputPath,
    mode: parseArgument("--mode") ?? "imeModeCHT",
    source: parseArgument("--source") ?? "unspecified"
  )
  print("main:    accepted \(report.mainAccepted), skipped \(report.mainSkipped)")
  print("hidden:  accepted \(report.hiddenAccepted), skipped \(report.hiddenSkipped)")
  print("english: accepted \(report.englishAccepted), skipped \(report.englishSkipped)")
  print("output:  \(outputPath)")
} catch {
  print("conversion failed: \(error)")
  exit(1)
}
```

- [ ] **Step 5: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_OtherIMEDataReader 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 17 tests（14＋3）全部通過，無 warning／error。

- [ ] **Step 6: Commit**

```bash
git add Packages/vChewing_OtherIMEDataReader/Package.swift \
        Packages/vChewing_OtherIMEDataReader/Sources/AsusBaseLexiconKit \
        Packages/vChewing_OtherIMEDataReader/Sources/AsusBaseLexiconConverter \
        Packages/vChewing_OtherIMEDataReader/Tests/AsusSmartInputDBKitTests/AsusBaseLexiconTests.swift
git commit -m "OtherIMEDataReader // AsusBaseLexicon: Add the one-off base dictionary converter.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 7: 產生詞庫並撰寫文件

**Files:**
- Create: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/Resources/vChewing_external-lexicon-cht.sqlite`（由轉換器產生）
- Modify: `Docs-MixedInput-EnglishLexicon-UserGuide.md`（新增第 12 節）
- Modify: `algorithm.md`

**Interfaces:** 無新介面。

- [ ] **Step 1: 產生詞庫**

Run（此步驟是本計畫唯一允許讀取 `spec/*.db` 的地方）：
```bash
swift run --package-path Packages/vChewing_OtherIMEDataReader AsusBaseLexiconConverter \
  --zhtw spec/ZHTW_Dictionary_Base_decrypted.db \
  --english spec/English_Dictionary_Base_decrypted.db \
  --output Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/Resources/vChewing_external-lexicon-cht.sqlite \
  --mode imeModeCHT \
  --source "Converted from ASUS Smart Input base dictionaries on this machine. Content belongs to its original vendor."
```
Expected: 主層約 10 萬筆、隱藏層約 5 萬筆、英文約 3 萬筆；不產生 `-wal`／`-shm`。

- [ ] **Step 2: 確認產物**

Run:
```bash
ls -la Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/Resources/
sqlite3 -readonly Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/Resources/vChewing_external-lexicon-cht.sqlite \
  "SELECT key, value FROM meta ORDER BY key;"
```
Expected: 只多出一個 `.sqlite`，沒有旁檔；`meta` 八個鍵齊全且 `schema_version` 為 1。

- [ ] **Step 3: 使用者指南新增第 12 節**

在 `Docs-MixedInput-EnglishLexicon-UserGuide.md` 末尾追加：

```markdown

---

## 12. 外部詞庫

### 12.1 這是什麼

外部詞庫是一份隨 App 打包的 SQLite 詞庫，用來補齊原廠辭典沒有的詞彙。它分兩層：主層與原廠辭典對等，會參與組句，所以原廠沒有的詞真的打得出來；隱藏層不參與組句，只出現在選字窗的最末端，供偶爾需要時挑選。英文詞表則作為混打與英文前綴補全的補充來源，排在內建詞頻表之後。

這與辭典分頁另一個選項「盡量使用外置原廠辭典檔案」是兩回事：後者是用外部檔案**取代**原廠辭典，前者是在原廠辭典之外**附加**一層。

### 12.2 開關

設定 → 辭典 → 「使用隨附的外部詞庫」，預設開啟。關閉後所有查詢行為與沒有這份詞庫時完全相同，可用來與單用原廠辭典的結果互相對照。開關即時生效，不必重啟輸入法。

開關下方會顯示目前載入的詞庫來源、產生時間與各層筆數。

### 12.3 替換詞庫而不重建 App

把同名檔案放進使用者資料夾即可，載入器會優先採用它：

```
<使用者資料夾>/vChewing_external-lexicon-cht.sqlite
```

移除該檔後會自動退回 App 內建的那一份。

### 12.4 自行產生詞庫

倉庫附了一支一次性轉換器，可把 ASUS 智慧輸入法的兩個基礎詞庫轉成上述格式：

```
swift run --package-path Packages/vChewing_OtherIMEDataReader AsusBaseLexiconConverter \
  --zhtw <ZHTW_Dictionary_Base_decrypted.db> \
  --english <English_Dictionary_Base_decrypted.db> \
  --output <輸出路徑> --mode imeModeCHT --source "<來源說明>"
```

轉換規則：中文取主層與隱藏層的所有分片表，讀音以連字號串接，音節數與字數不符或含不可發音音節者略過；英文只收全為 ASCII 字母的詞；詞頻以該層總計數正規化後取對數。翻譯表、量詞表、不雅詞表與快捷表都不轉。

### 12.5 著作權注意事項

由 ASUS 基礎詞庫轉出的詞條內容是原廠商的著作物，換成任何檔案格式都不改變這一點。本倉庫的 `spec/Docs-IME-DictionaryReferenceSpec.md` §1.2 載明該內容「不得散布、不得併入倉庫」。本分支選擇將轉出的詞庫納入版控並隨 App 打包，是知情後的取捨，理由與風險記錄在 `docs/superpowers/specs/2026-09-20-external-lexicon-design.md` 的決策 E-5。若要公開發行，請先以開放授權語料重新產生詞庫。
```

- [ ] **Step 4: algorithm.md 新增條目**

在「自動完成與英文前綴補全」條目之後加入：

```markdown
- **外部詞庫**（`LMExternalLexicon.swift`＋`LMInstantiator_ExternalLexiconExtension.swift`＋
  `LMMgr_ExternalLexicon.swift`）：自有格式的唯讀 SQLite 詞庫，分主層與隱藏層。主層併入
  `unigramsFor` 與原廠對等參與 DAG 組句，同（鍵鏈, 值）者以既有結果為準；隱藏層不進
  `unigramsFor`，只由 `generateArrayOfCandidates` 在所有既有候選之後追加。英文詞表作為英文
  補全的第四層來源，排在內建詞頻表之後。詞頻於轉換時以該層總計數正規化後取對數，下限 −9.4
  以避開既有哨兵值。載入順序為使用者資料夾優先、App 內建次之，偏好 `ExternalLexiconEnabled`
  預設開啟。
```

- [ ] **Step 5: Commit**

```bash
git add Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/Resources/vChewing_external-lexicon-cht.sqlite \
        Docs-MixedInput-EnglishLexicon-UserGuide.md algorithm.md
git commit -m "LMAssembly, Docs // ExternalLexicon: Add the generated lexicon and document the feature.

The lexicon content is converted from ASUS Smart Input's base dictionaries
and belongs to its original vendor. Committing it is a deliberate, informed
departure from spec/Docs-IME-DictionaryReferenceSpec.md section 1.2, recorded
as decision E-5 in the design spec. Regenerate from openly licensed corpora
before publishing any build.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 8: 全套驗證

**Files:** 無變更。

**Interfaces:** 無。

- [ ] **Step 1: 四套測試**

Run:
```bash
swift test --no-parallel --package-path Packages/vChewing_LangModelAssembly 2>&1 | grep -E "Test run with|warning:|error:"
swift test --package-path Packages/vChewing_OtherIMEDataReader 2>&1 | grep -E "Test run with|warning:|error:"
swift test --package-path Packages/vChewing_Typewriter 2>&1 | grep -E "Test run with|warning:|error:"
swift test --package-path Packages/vChewing_MainAssembly4Darwin 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 16 / 20 / 142、17、151、78，全數通過且無 warning／error。

- [ ] **Step 2: 建置**

Run:
```bash
swift package --allow-writing-to-package-directory bundle-apps -- --debug 2>&1 | tail -3
```
Expected: `✅ Done.`，無 warning。

- [ ] **Step 3: 確認詞庫確實被打包**

Run:
```bash
find Build/Products/Debug/vChewing.app -name "vChewing_external-lexicon-*.sqlite" -exec ls -la {} \;
```
Expected: 在 `LangModelAssembly_LangModelAssembly.bundle` 內找到該檔。

- [ ] **Step 4: 安裝並重啟**

Run:
```bash
ditto Build/Products/Debug/vChewing.app "$HOME/Library/Input Methods/vChewing.app" && killall vChewing 2>/dev/null; echo installed
```

- [ ] **Step 5: 手動驗收清單（交付給使用者）**

- 設定 → 辭典：「使用隨附的外部詞庫」預設為開啟，下方顯示來源、產生時間與三層筆數。
- 打一個原廠辭典沒有、但外部主層有的詞，應能直接組出來。
- 按 ↓ 開候選窗，隱藏層的字應出現在清單最末端。
- 關閉該偏好後，上述兩項行為應立刻回到原樣。
- 混打下輸入外部英文詞的前幾個字母，應能在補全或候選中看到它。
