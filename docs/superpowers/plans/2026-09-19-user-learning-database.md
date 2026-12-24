# 使用者學習資料庫（SQLite）實作計畫

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 以單一 SQLite 資料庫持久化「英文詞使用計數」與「解讀偏好（鍵序＋上下文）」，並提供全域與逐程式雙重範圍，取代目前重啟即忘的執行期暫存與 256 筆 JSON 偏好檔。

**Architecture:** 在 `vChewing_LangModelAssembly` 套件內新增 `LearningDBKit` 子 target（只依賴倉庫內 vendored 的 `CSQLite3Lib`），封裝開檔、建表、UPSERT、記憶體快取、衰減修剪。`LMInstantiator` 以 static 共用單一資料庫，把學習快取併入英文 unigram 供給鏈，並以 `Config.currentAppScope` 帶入前景程式範圍。Typewriter 層在遞交時走訪組字器的英文節點與原始字母緩衝寫入計數，並在候選窗互換時以「鍵序＋前文」寫入偏好。

**Tech Stack:** Swift 6.2 SPM、SQLite 3.44.2（`Packages/CSQLite3Lib`，純 C amalgamation）、Swift Testing、Homa／Tekkon 既有 API。

**Spec:** `docs/superpowers/specs/2026-09-19-user-learning-database-design.md`

## Global Constraints

- 文件、註解、測試說明只能用 English 或 zh-Hant-TW；程式內術語用台灣用語。
- Commit 訊息格式：`模組 // 子模組: 變更.`，結尾附 `Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>`。
- **嚴禁 `git push`**。所有 commit 只留在本機分支。
- Linux／Windows CI 只建置 `vChewing_Typewriter` 與其依賴；新 target 不得引入平台專屬 API（`CSQLite3Lib` 為純 C，可跨平台）。
- `LangModelAssembly` 與 `Typewriter` target 皆為 `defaultIsolation(MainActor)`；`LearningDBKit` 不設預設隔離，內部自行以 serial queue 保護狀態。
- 所有 SQL 使用 prepared statement 與 bind；表名只來自程式內固定常數。
- 不新增偏好設定開關；學習與查詢皆受 `config.isEnglishWordsEnabled` 把關。
- 不在程式中寫死使用者資料路徑；路徑由 `LMMgr.dataFolderPath(isDefaultFolder: true)` 推導，單元測試使用記憶體資料庫或 LMMgr sandbox。
- 常數：閒置 20 天減半、每範圍保留 2000 筆、維護間隔 24 小時、逐程式快取最多 8 個 scope、分數加成 `min(1.0, 0.25 × log2(1 + user_count))`、無詞頻分數時 base 為 `-6.0`。
- 解讀 token 固定為 `"english"` 與 `"phonetic"`。
- `.gitignore` 對 `spec/*.db*` 的排除已於 commit `e02c5574` 完成，本計畫不再處理。
- spec 第 11.3 節以 IH46x 稱呼新測試；實際上 Cases4 已用到 IH49x，故本計畫的新測試放在新檔 `InputHandlerTests_Cases5.swift`，編號 IH504 起（IH500–IH503 已被既有 NarrationTests 占用；Group K：偏好與範圍 IH504–IH506；Group L：遞交時學習 IH510–IH515）。
- spec 第 7 節把 `clearLearningData()` 列為實例方法；因資料庫為 static 共用，本計畫實作為 `static func clearLearningData()`。

## 檔案結構

| 動作 | 路徑 | 職責 |
| --- | --- | --- |
| 修改 | `Packages/vChewing_LangModelAssembly/Package.swift` | 加入 `CSQLite3Lib` 依賴、`LearningDBKit` target、`LearningDBKitTests` test target |
| 新增 | `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/LearningRecordTypes.swift` | `EnglishWordUsage`、`InterpretationRecord`、`MaintenancePolicy`、`LearningDBError` |
| 新增 | `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/SQLiteStatement.swift` | `SQLiteConnection`、`SQLiteStatement` 薄封裝 |
| 新增 | `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase.swift` | 開檔、建表、`schema_meta`、佇列、快取容器、`flush`、`clearAll` |
| 新增 | `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase+English.swift` | `english_word_usage` 讀寫與快取 |
| 新增 | `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase+Interpretation.swift` | `interpretation_preference` 讀寫與快取 |
| 新增 | `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase+Maintenance.swift` | 衰減與修剪 |
| 新增 | `Packages/vChewing_LangModelAssembly/Tests/LearningDBKitTests/UserLearningDatabaseTests.swift` | Kit 單元測試 |
| 新增 | `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_LearningDBExtension.swift` | static 共用入口、英文詞學習、偏好 v2、遷移、損毀搬遷 |
| 修改 | `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_EnglishWordsExtension.swift` | 供給鏈併入學習快取、共用變體 gram 生成 |
| 修改 | `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator.swift` | `Config.currentAppScope`；移除 JSON store 與 init 參數；`resetSharedResources` 關閉資料庫 |
| 刪除 | `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/SubLMs/lmInterpretationPreference.swift` | 由 SQLite 取代 |
| 新增 | `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMLearningDBTests.swift` | LMI 整合測試 |
| 刪除 | `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMInterpretationPreferenceTests.swift` | 由 `LMLearningDBTests` 取代 |
| 修改 | `Packages/vChewing_Typewriter/Sources/Typewriter/Session/SessionCoreProtocol.swift` | `clientBundleIdentifier` 需求與預設；`switchState` 學習掛鉤 |
| 修改 | `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_TriageInput.swift` | 同步 `currentAppScope` |
| 新增 | `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_UserLearning.swift` | `precedingContextText`、`memorizeCommittedEnglishSegments`、`memorizeRawLetterSegmentIfWordLike`、`isLearnableEnglishNodeKey` |
| 修改 | `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_CrossInterpretationSwap.swift` | 偏好寫入帶上下文 |
| 修改 | `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_CoreProtocol.swift` | 溢出遞交前學習 |
| 修改 | `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_HandleStates.swift` | Enter 原始緩衝學習 |
| 修改 | `Packages/vChewing_Typewriter/Sources/Typewriter/Typewriter/Typewriter_MixedAlphanumerical.swift` | 偏好查詢帶上下文；七處原始緩衝沖出點學習 |
| 修改 | `Packages/vChewing_Typewriter/Tests/TypewriterTests/TestComponents/MockedInputHandlerAndStates.swift` | `MockSession.clientBundleIdentifier` |
| 修改 | `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases4.swift` | helper 改 internal、IH460／461／470／471 改用 v2 API |
| 新增 | `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases5.swift` | IH500+ 學習資料庫測試 |
| 修改 | `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_Utilities.swift` | `userLearningDatabaseURL()` |
| 修改 | `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_Core.swift` | 移除 JSON URL 參數；`initUserLangModels` 開檔；`clearPerceptionOverrideModelData` 一併清除 |
| 修改 | `algorithm.md`、`Docs-MixedInput-EnglishLexicon-UserGuide.md` | 文件 |

---

### Task 1: LearningDBKit 骨架：Package、記錄型別、SQLite 薄封裝、開檔與建表

**Files:**
- Modify: `Packages/vChewing_LangModelAssembly/Package.swift`
- Create: `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/LearningRecordTypes.swift`
- Create: `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/SQLiteStatement.swift`
- Create: `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase.swift`
- Test: `Packages/vChewing_LangModelAssembly/Tests/LearningDBKitTests/UserLearningDatabaseTests.swift`

**Interfaces:**
- Produces:
  - `public struct EnglishWordUsage: Equatable, Sendable { scope, word, typedForm: String; userCount: Int; updateTime: Double }`
  - `public struct InterpretationRecord: Equatable, Sendable { scope, keyseq, context, interpretation: String; count: Int; updateTime: Double }`
  - `public struct MaintenancePolicy: Sendable { idleDaysBeforeHalving: Double = 20; keepTopPerScope: Int = 2_000; maintenanceInterval: TimeInterval = 86_400; static let default }`
  - `public enum LearningDBError: Error, Equatable { openFailed(message:), corruptDatabase(message:), prepareFailed(sql:message:), stepFailed(sql:message:), unsupportedSchemaVersion(Int) }`
  - `public final class UserLearningDatabase: @unchecked Sendable` 含 `init(path:policy:) throws`、`static func inMemory(policy:) throws`、`static var logHandler: (@Sendable (String) -> ())?`、`func flush()`、`func clearAll()`、`static let currentSchemaVersion = 1`
  - internal：`SQLiteConnection`、`SQLiteStatement`、`metaValue(_:) throws -> String?`、`setMeta(_:_:) throws`、`tableNames() throws -> [String]`、`rowCount(table:) throws -> Int`
  - internal 快取容器：`englishCache: [String: [String: EnglishWordUsage]]`、`englishScopeOrder: [String]`、`interpretationCache: [String: [String: [InterpretationRecord]]]`、`interpretationScopeOrder: [String]`、`static let maxCachedScopes = 8`、`let queue: DispatchQueue`、`let connection: SQLiteConnection`、`let policy: MaintenancePolicy`

- [ ] **Step 1: 修改 Package.swift，加入產品、依賴與 targets**

在 `Packages/vChewing_LangModelAssembly/Package.swift` 的 `products` 陣列內、`LangModelAssembly` 之後加入（供 Typewriter 的測試 target 取用）：

```swift
    .library(
      name: "LearningDBKit",
      targets: ["LearningDBKit"]
    ),
```

並把 `dependencies` 與 `targets` 改為：

```swift
  dependencies: [
    .package(path: "../CSQLite3Lib"),
    .package(path: "../RMJay_LineReader"),
    .package(path: "../vChewing_Homa"),
    .package(path: "../vChewing_Shared"),
    .package(path: "../vChewing_SwiftExtension"),
    .package(path: "../vChewing_Tekkon"),
  ],
  targets: [
    .target(
      name: "TrieKit",
      dependencies: [
        .product(name: "SwiftExtension", package: "vChewing_SwiftExtension"),
      ]
    ),
    .target(
      name: "LearningDBKit",
      dependencies: [
        .product(name: "CSQLite3Lib", package: "CSQLite3Lib"),
      ]
    ),
    .target(
      name: "LMAssemblyMaterials4Tests",
      resources: [
        .process("Resources"),
      ]
    ),
    .target(
      name: "LangModelAssembly",
      dependencies: [
        "TrieKit",
        "LearningDBKit",
        .product(name: "LineReader", package: "RMJay_LineReader"),
        .product(name: "Homa", package: "vChewing_Homa"),
        .product(name: "Shared", package: "vChewing_Shared"),
        .product(name: "SwiftExtension", package: "vChewing_SwiftExtension"),
      ],
      resources: [
        .process("Resources"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
    .testTarget(
      name: "LearningDBKitTests",
      dependencies: ["LearningDBKit"]
    ),
    .testTarget(
      name: "TrieKitTests",
      dependencies: [
        "TrieKit",
        "LMAssemblyMaterials4Tests",
        .product(name: "Homa", package: "vChewing_Homa"),
        .product(name: "Tekkon", package: "vChewing_Tekkon"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
    .testTarget(
      name: "LangModelAssemblyTests",
      dependencies: [
        "LangModelAssembly",
        "LearningDBKit",
        "LMAssemblyMaterials4Tests",
        .product(name: "Homa", package: "vChewing_Homa"),
        .product(name: "HomaSharedTestComponents", package: "vChewing_Homa"),
        .product(name: "Tekkon", package: "vChewing_Tekkon"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
  ]
```

- [ ] **Step 2: 寫失敗的測試**

建立 `Packages/vChewing_LangModelAssembly/Tests/LearningDBKitTests/UserLearningDatabaseTests.swift`：

```swift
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
}
```

- [ ] **Step 3: 執行測試確認失敗（無法編譯：型別不存在）**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter UserLearningDatabaseTests 2>&1 | tail -20
```
Expected: 編譯錯誤，`UserLearningDatabase` 找不到。

- [ ] **Step 4: 建立 LearningRecordTypes.swift**

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - EnglishWordUsage

/// `english_word_usage` 表的一列：某範圍內某英文詞的使用計數。
public struct EnglishWordUsage: Equatable, Sendable {
  // MARK: Lifecycle

  public init(scope: String, word: String, typedForm: String, userCount: Int, updateTime: Double) {
    self.scope = scope
    self.word = word
    self.typedForm = typedForm
    self.userCount = userCount
    self.updateTime = updateTime
  }

  // MARK: Public

  /// `""` 為全域；否則為前景程式的 bundle identifier。
  public let scope: String
  /// 全小寫 ASCII 字母串（英文 key 的正規形式）。
  public let word: String
  /// 最近一次遞交時的大小寫原形。
  public let typedForm: String
  public let userCount: Int
  /// Unix 秒。
  public let updateTime: Double
}

// MARK: - InterpretationRecord

/// `interpretation_preference` 表的一列：某範圍內「鍵序＋上下文」對某解讀的採用計數。
public struct InterpretationRecord: Equatable, Sendable {
  // MARK: Lifecycle

  public init(
    scope: String, keyseq: String, context: String, interpretation: String,
    count: Int, updateTime: Double
  ) {
    self.scope = scope
    self.keyseq = keyseq
    self.context = context
    self.interpretation = interpretation
    self.count = count
    self.updateTime = updateTime
  }

  // MARK: Public

  public let scope: String
  /// 段落的原始鍵序（目前為全小寫字母串）。
  public let keyseq: String
  /// 游標前最近一個非純空白節點的顯示文字；句首為 `""`。
  public let context: String
  /// 解讀 token，例如 `"english"`、`"phonetic"`。
  public let interpretation: String
  public let count: Int
  public let updateTime: Double
}

// MARK: - MaintenancePolicy

/// 衰減與修剪常數。
public struct MaintenancePolicy: Sendable {
  // MARK: Lifecycle

  public init(
    idleDaysBeforeHalving: Double = 20,
    keepTopPerScope: Int = 2_000,
    maintenanceInterval: TimeInterval = 86_400
  ) {
    self.idleDaysBeforeHalving = idleDaysBeforeHalving
    self.keepTopPerScope = keepTopPerScope
    self.maintenanceInterval = maintenanceInterval
  }

  // MARK: Public

  public static let `default` = MaintenancePolicy()

  /// 閒置達此天數者計數減半。
  public var idleDaysBeforeHalving: Double
  /// 每個範圍只保留計數最高的前 N 筆。
  public var keepTopPerScope: Int
  /// 兩次維護之間的最短間隔（秒）。
  public var maintenanceInterval: TimeInterval

  var idleSecondsBeforeHalving: Double { idleDaysBeforeHalving * 86_400 }
}

// MARK: - LearningDBError

public enum LearningDBError: Error, Equatable {
  case openFailed(message: String)
  case corruptDatabase(message: String)
  case prepareFailed(sql: String, message: String)
  case stepFailed(sql: String, message: String)
  case unsupportedSchemaVersion(Int)
}
```

- [ ] **Step 5: 建立 SQLiteStatement.swift（連線與陳述式薄封裝）**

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

/// `sqlite3_bind_text` 的 SQLITE_TRANSIENT 解構子（要求 SQLite 自行複製字串）。
let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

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
```

- [ ] **Step 6: 建立 UserLearningDatabase.swift（開檔、建表、meta、佇列、快取容器）**

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - UserLearningDatabase

/// 使用者學習資料庫：英文詞使用計數與解讀偏好，皆分「全域」與「逐程式」兩種範圍。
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

  public static let currentSchemaVersion = 1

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

  /// 清空兩張資料表與所有快取；`schema_meta` 保留。
  public func clearAll() {
    queue.sync {
      do {
        try connection.exec("DELETE FROM english_word_usage; DELETE FROM interpretation_preference;")
        try setMetaLocked("last_maintenance", "0")
      } catch {
        Self.log("clearAll failed: \(error)")
      }
      englishCache = ["": [:]]
      englishScopeOrder = []
      interpretationCache = ["": [:]]
      interpretationScopeOrder = []
    }
  }

  // MARK: Internal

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

  let queue: DispatchQueue
  let connection: SQLiteConnection

  /// scope → word → usage。全域 scope `""` 於開檔時整表載入。
  var englishCache: [String: [String: EnglishWordUsage]] = ["": [:]]
  /// 已載入的逐程式 scope（不含 `""`），先進先出淘汰。
  var englishScopeOrder: [String] = []
  /// scope → keyseq → records。
  var interpretationCache: [String: [String: [InterpretationRecord]]] = ["": [:]]
  var interpretationScopeOrder: [String] = []

  static func log(_ message: String) {
    logHandler?("LearningDB: \(message)")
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
      ["schema_meta", "english_word_usage", "interpretation_preference"].contains(table),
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
    try connection.exec(Self.schemaSQL)
    let storedVersion = try metaValueLocked("schema_version").flatMap(Int.init)
    switch storedVersion {
    case nil:
      try setMetaLocked("schema_version", "\(Self.currentSchemaVersion)")
      try setMetaLocked("last_maintenance", "0")
    case let version? where version > Self.currentSchemaVersion:
      throw LearningDBError.unsupportedSchemaVersion(version)
    default:
      break
    }
    try loadEnglishScopeLocked("")
    try loadInterpretationScopeLocked("")
  }
}
```

注意：`loadEnglishScopeLocked(_:)` 與 `loadInterpretationScopeLocked(_:)` 在 Task 2、Task 3 才實作。為了讓本 Task 可編譯，先在本檔末尾加上暫時的空實作，並在 Task 2／3 移除：

```swift
// MARK: - 暫時實作（Task 2、Task 3 會以真實版本取代）

extension UserLearningDatabase {
  func loadEnglishScopeLocked(_ scope: String) throws {
    englishCache[scope] = englishCache[scope] ?? [:]
  }

  func loadInterpretationScopeLocked(_ scope: String) throws {
    interpretationCache[scope] = interpretationCache[scope] ?? [:]
  }
}
```

- [ ] **Step 7: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter UserLearningDatabaseTests 2>&1 | tail -20
```
Expected: 5 個測試 PASS。（首次會編譯 `sqlite3.c`，需數十秒。）

- [ ] **Step 8: Commit**

```bash
git add Packages/vChewing_LangModelAssembly/Package.swift \
  Packages/vChewing_LangModelAssembly/Sources/LearningDBKit \
  Packages/vChewing_LangModelAssembly/Tests/LearningDBKitTests
git commit -m "LMAssembly // LearningDBKit: Add SQLite-backed user-learning database skeleton.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 2: english_word_usage 的讀寫與快取

**Files:**
- Create: `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase+English.swift`
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase.swift`（移除暫時的 `loadEnglishScopeLocked`）
- Test: `Packages/vChewing_LangModelAssembly/Tests/LearningDBKitTests/UserLearningDatabaseTests.swift`

**Interfaces:**
- Consumes: Task 1 的 `SQLiteConnection`、`SQLiteStatement`、`englishCache`、`englishScopeOrder`、`queue`。
- Produces:
  - `public func bumpEnglishWord(_ word: String, typedForm: String, scopes: [String], now: Double)`
  - `public func englishWordUsage(word: String, scope: String) -> EnglishWordUsage?`
  - `public func allEnglishWordUsage(scope: String) -> [String: EnglishWordUsage]`
  - internal `func loadEnglishScopeLocked(_ scope: String) throws`、`func reloadEnglishCachesLocked() throws`

- [ ] **Step 1: 寫失敗的測試**

在 `UserLearningDatabaseTests.swift` 的 `struct` 內追加：

```swift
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
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter UserLearningDatabaseTests 2>&1 | tail -20
```
Expected: 編譯錯誤，`bumpEnglishWord` 不存在。

- [ ] **Step 3: 建立 UserLearningDatabase+English.swift，並移除 Task 1 的暫時 `loadEnglishScopeLocked`**

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - english_word_usage

extension UserLearningDatabase {
  // MARK: Public

  /// 對給定範圍各記一次使用：不存在則插入（計數 1），存在則計數加一並更新原形與時間。
  public func bumpEnglishWord(_ word: String, typedForm: String, scopes: [String], now: Double) {
    guard !word.isEmpty else { return }
    let targets = Self.uniqueScopes(scopes)
    var snapshots: [EnglishWordUsage] = []
    queue.sync {
      for scope in targets {
        ensureEnglishScopeLoadedLocked(scope)
        let previous = englishCache[scope]?[word]
        let updated = EnglishWordUsage(
          scope: scope,
          word: word,
          typedForm: typedForm,
          userCount: (previous?.userCount ?? 0) + 1,
          updateTime: now
        )
        englishCache[scope, default: [:]][word] = updated
        snapshots.append(updated)
      }
    }
    queue.async { [self] in
      for snapshot in snapshots {
        do {
          try upsertEnglishLocked(snapshot)
        } catch {
          Self.log("english upsert failed for \(snapshot.scope)/\(snapshot.word): \(error)")
        }
      }
    }
  }

  /// 查詢單一範圍內的單一詞。查無回傳 nil。
  public func englishWordUsage(word: String, scope: String) -> EnglishWordUsage? {
    queue.sync {
      ensureEnglishScopeLoadedLocked(scope)
      return englishCache[scope]?[word]
    }
  }

  /// 取得某範圍的整份快取（word → usage）。
  public func allEnglishWordUsage(scope: String) -> [String: EnglishWordUsage] {
    queue.sync {
      ensureEnglishScopeLoadedLocked(scope)
      return englishCache[scope] ?? [:]
    }
  }

  // MARK: Internal

  /// 自 SQL 載入某範圍到快取（覆蓋）。
  func loadEnglishScopeLocked(_ scope: String) throws {
    let statement = try connection.prepare(
      "SELECT word, typed_form, user_count, update_time FROM english_word_usage WHERE scope = ?1;"
    )
    statement.bind(1, scope)
    var loaded: [String: EnglishWordUsage] = [:]
    while try statement.step() {
      let usage = EnglishWordUsage(
        scope: scope,
        word: statement.columnText(0),
        typedForm: statement.columnText(1),
        userCount: statement.columnInt(2),
        updateTime: statement.columnDouble(3)
      )
      loaded[usage.word] = usage
    }
    englishCache[scope] = loaded
    if !scope.isEmpty, !englishScopeOrder.contains(scope) {
      englishScopeOrder.append(scope)
      while englishScopeOrder.count > Self.maxCachedScopes {
        let evicted = englishScopeOrder.removeFirst()
        englishCache.removeValue(forKey: evicted)
      }
    }
  }

  /// 重新載入所有已快取的範圍（維護後使用）。
  func reloadEnglishCachesLocked() throws {
    let scopes = [""] + englishScopeOrder
    englishScopeOrder = []
    for scope in scopes {
      try loadEnglishScopeLocked(scope)
    }
  }

  // MARK: Private

  private func ensureEnglishScopeLoadedLocked(_ scope: String) {
    guard englishCache[scope] == nil else { return }
    do {
      try loadEnglishScopeLocked(scope)
    } catch {
      Self.log("failed loading english scope \(scope): \(error)")
      englishCache[scope] = [:]
    }
  }

  private func upsertEnglishLocked(_ usage: EnglishWordUsage) throws {
    let statement = try connection.prepare(
      """
      INSERT INTO english_word_usage (scope, word, typed_form, user_count, update_time)
      VALUES (?1, ?2, ?3, 1, ?4)
      ON CONFLICT (scope, word) DO UPDATE SET
        typed_form = excluded.typed_form,
        user_count = english_word_usage.user_count + 1,
        update_time = excluded.update_time;
      """
    )
    statement.bind(1, usage.scope)
    statement.bind(2, usage.word)
    statement.bind(3, usage.typedForm)
    statement.bind(4, usage.updateTime)
    try statement.run()
  }
}
```

同時把 `UserLearningDatabase.swift` 末尾「暫時實作」extension 中的 `loadEnglishScopeLocked` 刪除（保留 `loadInterpretationScopeLocked` 直到 Task 3）。

- [ ] **Step 4: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter UserLearningDatabaseTests 2>&1 | tail -20
```
Expected: 全部 PASS（10 個）。

- [ ] **Step 5: Commit**

```bash
git add Packages/vChewing_LangModelAssembly/Sources/LearningDBKit \
  Packages/vChewing_LangModelAssembly/Tests/LearningDBKitTests
git commit -m "LMAssembly // LearningDBKit: Add english_word_usage read/write with scoped cache.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 3: interpretation_preference 的讀寫與快取

**Files:**
- Create: `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase+Interpretation.swift`
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase.swift`（移除「暫時實作」extension）
- Test: `Packages/vChewing_LangModelAssembly/Tests/LearningDBKitTests/UserLearningDatabaseTests.swift`

**Interfaces:**
- Consumes: Task 1 的連線、快取容器。
- Produces:
  - `public func bumpInterpretation(keyseq: String, context: String, interpretation: String, scopes: [String], now: Double)`
  - `public func interpretations(keyseq: String, context: String, scope: String) -> [InterpretationRecord]`（依 `count DESC, updateTime DESC`）
  - internal `func loadInterpretationScopeLocked(_ scope: String) throws`、`func reloadInterpretationCachesLocked() throws`

- [ ] **Step 1: 寫失敗的測試**

在 `UserLearningDatabaseTests.swift` 追加：

```swift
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
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter UserLearningDatabaseTests 2>&1 | tail -20
```
Expected: 編譯錯誤，`bumpInterpretation` 不存在。

- [ ] **Step 3: 建立 UserLearningDatabase+Interpretation.swift，刪除 Task 1 的整個「暫時實作」extension**

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - interpretation_preference

extension UserLearningDatabase {
  // MARK: Public

  /// 對給定範圍各記一次採用：不存在則插入（計數 1），存在則計數加一並更新時間。
  public func bumpInterpretation(
    keyseq: String,
    context: String,
    interpretation: String,
    scopes: [String],
    now: Double
  ) {
    guard !keyseq.isEmpty, !interpretation.isEmpty else { return }
    let targets = Self.uniqueScopes(scopes)
    var snapshots: [InterpretationRecord] = []
    queue.sync {
      for scope in targets {
        ensureInterpretationScopeLoadedLocked(scope)
        var records = interpretationCache[scope]?[keyseq] ?? []
        let existingIndex = records.firstIndex {
          $0.context == context && $0.interpretation == interpretation
        }
        let previousCount = existingIndex.map { records[$0].count } ?? 0
        let updated = InterpretationRecord(
          scope: scope,
          keyseq: keyseq,
          context: context,
          interpretation: interpretation,
          count: previousCount + 1,
          updateTime: now
        )
        if let existingIndex {
          records[existingIndex] = updated
        } else {
          records.append(updated)
        }
        interpretationCache[scope, default: [:]][keyseq] = records
        snapshots.append(updated)
      }
    }
    queue.async { [self] in
      for snapshot in snapshots {
        do {
          try upsertInterpretationLocked(snapshot)
        } catch {
          Self.log("interpretation upsert failed for \(snapshot.scope)/\(snapshot.keyseq): \(error)")
        }
      }
    }
  }

  /// 嚴格上下文查詢：只回傳 `context` 完全相同的紀錄，依 `count DESC, updateTime DESC` 排序。
  public func interpretations(keyseq: String, context: String, scope: String) -> [InterpretationRecord] {
    queue.sync {
      ensureInterpretationScopeLoadedLocked(scope)
      let records = interpretationCache[scope]?[keyseq] ?? []
      return records
        .filter { $0.context == context }
        .sorted {
          if $0.count != $1.count { return $0.count > $1.count }
          return $0.updateTime > $1.updateTime
        }
    }
  }

  // MARK: Internal

  func loadInterpretationScopeLocked(_ scope: String) throws {
    let statement = try connection.prepare(
      """
      SELECT keyseq, context, interpretation, count, update_time
      FROM interpretation_preference WHERE scope = ?1;
      """
    )
    statement.bind(1, scope)
    var loaded: [String: [InterpretationRecord]] = [:]
    while try statement.step() {
      let record = InterpretationRecord(
        scope: scope,
        keyseq: statement.columnText(0),
        context: statement.columnText(1),
        interpretation: statement.columnText(2),
        count: statement.columnInt(3),
        updateTime: statement.columnDouble(4)
      )
      loaded[record.keyseq, default: []].append(record)
    }
    interpretationCache[scope] = loaded
    if !scope.isEmpty, !interpretationScopeOrder.contains(scope) {
      interpretationScopeOrder.append(scope)
      while interpretationScopeOrder.count > Self.maxCachedScopes {
        let evicted = interpretationScopeOrder.removeFirst()
        interpretationCache.removeValue(forKey: evicted)
      }
    }
  }

  func reloadInterpretationCachesLocked() throws {
    let scopes = [""] + interpretationScopeOrder
    interpretationScopeOrder = []
    for scope in scopes {
      try loadInterpretationScopeLocked(scope)
    }
  }

  // MARK: Private

  private func ensureInterpretationScopeLoadedLocked(_ scope: String) {
    guard interpretationCache[scope] == nil else { return }
    do {
      try loadInterpretationScopeLocked(scope)
    } catch {
      Self.log("failed loading interpretation scope \(scope): \(error)")
      interpretationCache[scope] = [:]
    }
  }

  private func upsertInterpretationLocked(_ record: InterpretationRecord) throws {
    let statement = try connection.prepare(
      """
      INSERT INTO interpretation_preference (scope, keyseq, context, interpretation, count, update_time)
      VALUES (?1, ?2, ?3, ?4, 1, ?5)
      ON CONFLICT (scope, keyseq, context, interpretation) DO UPDATE SET
        count = interpretation_preference.count + 1,
        update_time = excluded.update_time;
      """
    )
    statement.bind(1, record.scope)
    statement.bind(2, record.keyseq)
    statement.bind(3, record.context)
    statement.bind(4, record.interpretation)
    statement.bind(5, record.updateTime)
    try statement.run()
  }
}
```

- [ ] **Step 4: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter UserLearningDatabaseTests 2>&1 | tail -20
```
Expected: 全部 PASS（14 個）。

- [ ] **Step 5: Commit**

```bash
git add Packages/vChewing_LangModelAssembly/Sources/LearningDBKit \
  Packages/vChewing_LangModelAssembly/Tests/LearningDBKitTests
git commit -m "LMAssembly // LearningDBKit: Add interpretation_preference read/write with strict context.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 4: 衰減與修剪

**Files:**
- Create: `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase+Maintenance.swift`
- Test: `Packages/vChewing_LangModelAssembly/Tests/LearningDBKitTests/UserLearningDatabaseTests.swift`

**Interfaces:**
- Consumes: Task 2、3 的 `reloadEnglishCachesLocked()`、`reloadInterpretationCachesLocked()`；Task 1 的 `metaValueLocked`、`setMetaLocked`、`policy`。
- Produces:
  - `public func performMaintenanceIfDue(now: Double)`（非同步；依 `last_maintenance` 判斷）
  - `public func decayAndPrune(now: Double)`（同步、無條件執行）

- [ ] **Step 1: 寫失敗的測試**

在 `UserLearningDatabaseTests.swift` 追加：

```swift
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
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter UserLearningDatabaseTests 2>&1 | tail -20
```
Expected: 編譯錯誤，`decayAndPrune` 不存在。

- [ ] **Step 3: 建立 UserLearningDatabase+Maintenance.swift**

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - Maintenance（衰減與修剪）

extension UserLearningDatabase {
  // MARK: Public

  /// 距上次維護超過 `policy.maintenanceInterval` 時，在佇列上非同步執行 `decayAndPrune`。
  public func performMaintenanceIfDue(now: Double) {
    queue.async { [self] in
      let last = (try? metaValueLocked("last_maintenance")).flatMap { $0 }.flatMap(Double.init) ?? 0
      guard now - last >= policy.maintenanceInterval else { return }
      decayAndPruneLocked(now: now)
    }
  }

  /// 無條件執行衰減與修剪（同步）。
  public func decayAndPrune(now: Double) {
    queue.sync {
      decayAndPruneLocked(now: now)
    }
  }

  // MARK: Private

  /// 表名與計數欄名皆為固定常數，不接受外部輸入。
  private static let maintainedTables: [(table: String, countColumn: String)] = [
    ("english_word_usage", "user_count"),
    ("interpretation_preference", "count"),
  ]

  private func decayAndPruneLocked(now: Double) {
    do {
      try connection.exec("BEGIN;")
      for (table, countColumn) in Self.maintainedTables {
        // 1. 閒置達門檻者減半並更新時間。
        let halve = try connection.prepare(
          """
          UPDATE \(table) SET \(countColumn) = \(countColumn) / 2, update_time = ?1
          WHERE \(countColumn) > 0 AND (?1 - update_time) >= ?2;
          """
        )
        halve.bind(1, now)
        halve.bind(2, policy.idleSecondsBeforeHalving)
        try halve.run()
        // 2. 減至 0 者刪除。
        try connection.exec("DELETE FROM \(table) WHERE \(countColumn) <= 0;")
        // 3. 每個範圍只保留前 N 筆。
        let prune = try connection.prepare(
          """
          DELETE FROM \(table) WHERE rowid IN (
            SELECT rowid FROM (
              SELECT rowid,
                     ROW_NUMBER() OVER (
                       PARTITION BY scope ORDER BY \(countColumn) DESC, update_time DESC
                     ) AS rank_in_scope
              FROM \(table)
            ) WHERE rank_in_scope > ?1
          );
          """
        )
        prune.bind(1, policy.keepTopPerScope)
        try prune.run()
      }
      try setMetaLocked("last_maintenance", "\(now)")
      try connection.exec("COMMIT;")
      try reloadEnglishCachesLocked()
      try reloadInterpretationCachesLocked()
    } catch {
      try? connection.exec("ROLLBACK;")
      Self.log("decayAndPrune failed: \(error)")
    }
  }
}
```

- [ ] **Step 4: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter UserLearningDatabaseTests 2>&1 | tail -20
```
Expected: 全部 PASS（18 個）。

- [ ] **Step 5: Commit**

```bash
git add Packages/vChewing_LangModelAssembly/Sources/LearningDBKit \
  Packages/vChewing_LangModelAssembly/Tests/LearningDBKitTests
git commit -m "LMAssembly // LearningDBKit: Add decay and per-scope pruning maintenance.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 5: LMInstantiator 整合：static 共用入口、`currentAppScope`、英文詞學習供給、損毀搬遷

**Files:**
- Create: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_LearningDBExtension.swift`
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator.swift`（`Config` 加 `currentAppScope`；`resetSharedResources` 關閉資料庫）
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_EnglishWordsExtension.swift`（抽出變體 gram 生成；供給鏈併入學習快取）
- Test: `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMLearningDBTests.swift`

**Interfaces:**
- Consumes: `UserLearningDatabase` 全部 public API（Task 1～4）。
- Produces（皆在 `extension LMAssembly.LMInstantiator`）：
  - `nonisolated static var learningDB: UserLearningDatabase? { get }`
  - `public static func openLearningDatabase(at url: URL)`（失敗記 log、保持 nil；損毀則搬遷後重試一次；同路徑已開啟則直接返回）
  - `public static func useInMemoryLearningDatabase()`、`public static func closeLearningDatabase()`、`public static func clearLearningData()`
  - `public func memorizeEnglishWordUsage(key: String, typedForm: String)`
  - internal `static func learningScopes(for appScope: String) -> [String]`、`func englishScoreWithLearningBonus(for key: String) -> Double`、`func learnedEnglishWordGrams(for key: String) -> [Homa.Gram]`、`func hasLearnedEnglishWord(_ key: String) -> Bool`、`static func englishVariantGrams(key: String, typedForm: String, baseScore: Double, leadingBonus: Double) -> [Homa.Gram]`、`static func relocateWreckedLearningDatabase(at url: URL)`
  - `LMInstantiator.Config.currentAppScope: String`（預設 `""`）

- [ ] **Step 1: 寫失敗的測試**

建立 `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMLearningDBTests.swift`：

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
import Testing

@testable import LangModelAssembly
@testable import LearningDBKit

/// 使用者學習資料庫與 LMInstantiator 的整合測試：英文詞使用計數如何進入 unigram 供給鏈、
/// 解讀偏好的嚴格上下文與逐程式優先、損毀搬遷與舊檔遷移。
@Suite(.serialized)
struct LMLearningDBTests {
  // MARK: - 英文詞學習

  @Test
  func testLearning_MemorizedWordSuppliesUnigramsWithTypedFormFirst() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }

    #expect(!instance.hasUnigramsForFast(keyArray: ["zzqa"]))
    instance.memorizeEnglishWordUsage(key: "zzqa", typedForm: "Zzqa")

    #expect(instance.hasUnigramsForFast(keyArray: ["zzqa"]))
    let grams = instance.unigramsFor(keyArray: ["zzqa"])
    #expect(grams.first?.current == "Zzqa")
    #expect(grams.map(\.current).contains("zzqa"))
    #expect(grams.map(\.current).contains("ZZQA"))
    let usage = LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "zzqa", scope: "")
    #expect(usage?.userCount == 1)
  }

  @Test
  func testLearning_ScoreGrowsWithCountAndIsCapped() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    func topScore() -> Double { instance.unigramsFor(keyArray: ["zzqb"]).first?.probability ?? -99 }

    instance.memorizeEnglishWordUsage(key: "zzqb", typedForm: "zzqb")
    let afterOne = topScore()
    // 無詞頻分數：base -6.0；count 1 → bonus 0.25。
    #expect(abs(afterOne - (-6.0 + 0.25)) < 0.001)
    (0 ..< 2).forEach { _ in instance.memorizeEnglishWordUsage(key: "zzqb", typedForm: "zzqb") }
    let afterThree = topScore()
    #expect(afterThree > afterOne)
    (0 ..< 200).forEach { _ in instance.memorizeEnglishWordUsage(key: "zzqb", typedForm: "zzqb") }
    // 加成上限 1.0。
    #expect(abs(topScore() - (-6.0 + 1.0)) < 0.001)
  }

  @Test
  func testLearning_AppScopeTakesPriorityOverGlobal() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions {
      $0.isEnglishWordsEnabled = true
      $0.currentAppScope = "com.example.a"
    }
    // 在 app 範圍記 3 次（同時寫入全域）。
    (0 ..< 3).forEach { _ in instance.memorizeEnglishWordUsage(key: "zzqc", typedForm: "ZZQC") }
    // 回到全域再記 1 次（全域 count 4、原形 zzqc；app 範圍 count 3、原形 ZZQC）。
    instance.setOptions { $0.currentAppScope = "" }
    instance.memorizeEnglishWordUsage(key: "zzqc", typedForm: "zzqc")
    #expect(instance.unigramsFor(keyArray: ["zzqc"]).first?.current == "zzqc")

    instance.setOptions { $0.currentAppScope = "com.example.a" }
    #expect(instance.unigramsFor(keyArray: ["zzqc"]).first?.current == "ZZQC")
    #expect(LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "zzqc", scope: "")?.userCount == 4)
    #expect(
      LMAssembly.LMInstantiator.learningDB?
        .englishWordUsage(word: "zzqc", scope: "com.example.a")?.userCount == 3
    )
  }

  @Test
  func testLearning_DisabledFlagBlocksSupplyAndWrite() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let disabled = LMAssembly.LMInstantiator()
    disabled.memorizeEnglishWordUsage(key: "zzqd", typedForm: "zzqd")
    #expect(LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "zzqd", scope: "") == nil)

    let enabled = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    enabled.memorizeEnglishWordUsage(key: "zzqd", typedForm: "zzqd")
    #expect(enabled.hasUnigramsForFast(keyArray: ["zzqd"]))
    #expect(!disabled.hasUnigramsForFast(keyArray: ["zzqd"]))
    #expect(disabled.unigramsFor(keyArray: ["zzqd"]).isEmpty)
  }

  @Test
  func testLearning_CassetteModeBlocksSupply() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    instance.memorizeEnglishWordUsage(key: "zzqe", typedForm: "zzqe")
    instance.setOptions { $0.isCassetteEnabled = true }
    #expect(!instance.hasUnigramsForFast(keyArray: ["zzqe"]))
  }

  @Test
  func testLearning_InvalidKeysAreIgnored() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    instance.memorizeEnglishWordUsage(key: "Zzqf", typedForm: "Zzqf") // 非全小寫。
    instance.memorizeEnglishWordUsage(key: "zzq1", typedForm: "zzq1") // 含數字。
    instance.memorizeEnglishWordUsage(key: "", typedForm: "")
    LMAssembly.LMInstantiator.learningDB?.flush()
    #expect(try LMAssembly.LMInstantiator.learningDB?.rowCount(table: "english_word_usage") == 0)
  }

  @Test
  func testLearning_ClearLearningDataEmptiesEverything() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    instance.memorizeEnglishWordUsage(key: "zzqg", typedForm: "zzqg")
    #expect(instance.hasUnigramsForFast(keyArray: ["zzqg"]))
    LMAssembly.LMInstantiator.clearLearningData()
    #expect(!instance.hasUnigramsForFast(keyArray: ["zzqg"]))
  }

  // MARK: - 開檔與損毀處理

  @Test
  func testLearning_CorruptFileIsRelocatedAndRecreated() throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-LMLearningDBTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
      LMAssembly.LMInstantiator.closeLearningDatabase()
      try? FileManager.default.removeItem(at: folder)
    }
    let dbURL = folder.appendingPathComponent("vChewing_user-learning.sqlite")
    try Data("definitely not a sqlite file, padding padding padding".utf8).write(to: dbURL)

    LMAssembly.LMInstantiator.openLearningDatabase(at: dbURL)

    #expect(LMAssembly.LMInstantiator.learningDB != nil)
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    #expect(names.contains { $0.hasPrefix("[LEARNDB-CRASH]") && $0.hasSuffix("vChewing_user-learning.sqlite") })
    #expect(names.contains("vChewing_user-learning.sqlite"))
    // 新庫可用。
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    instance.memorizeEnglishWordUsage(key: "zzqh", typedForm: "zzqh")
    #expect(instance.hasUnigramsForFast(keyArray: ["zzqh"]))
  }

  @Test
  func testLearning_OpenFailureLeavesDatabaseNilAndIsNoOp() throws {
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    // 以「檔案」當作目錄父層，開檔必然失敗。
    let bogusParent = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-LMLearningDBTests-file-\(UUID().uuidString)")
    try Data("x".utf8).write(to: bogusParent)
    defer { try? FileManager.default.removeItem(at: bogusParent) }
    let dbURL = bogusParent.appendingPathComponent("inner").appendingPathComponent("db.sqlite")

    LMAssembly.LMInstantiator.openLearningDatabase(at: dbURL)

    #expect(LMAssembly.LMInstantiator.learningDB == nil)
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    instance.memorizeEnglishWordUsage(key: "zzqi", typedForm: "zzqi") // 不得崩潰。
    #expect(!instance.hasUnigramsForFast(keyArray: ["zzqi"]))
  }
}
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter LMLearningDBTests 2>&1 | tail -20
```
Expected: 編譯錯誤，`useInMemoryLearningDatabase` 等不存在。

- [ ] **Step 3: `LMInstantiator.swift`：`Config` 加入 `currentAppScope`；`resetSharedResources` 關閉資料庫**

在 `public struct Config: Hashable` 內、`isEnglishWordsEnabled` 之後加入：

```swift
      /// 前景程式的 bundle identifier（逐程式學習範圍）；空字串代表只用全域範圍。
      /// 由 Typewriter 層在每次事件分診時同步，`syncPrefs()` 不會動它。
      public var currentAppScope: String = ""
```

`resetSharedResources` 改為：

```swift
    public static func resetSharedResources(restoreAsyncLoadingStrategy: Bool = true) {
      disconnectFactoryDictionary()
      closeLearningDatabase()
      lmCassette = LMCassette()
      lmPlainBopomofo = LMPlainBopomofo()
      guard restoreAsyncLoadingStrategy else { return }
      asyncLoadingUserData = !UserDefaults.pendingUnitTests
    }
```

- [ ] **Step 4: `LMInstantiator_EnglishWordsExtension.swift`：抽出變體生成、併入學習快取**

把 `registerRuntimeEnglishWordGrams` 的 gram 生成段改寫，並修改兩個供給函式。整個檔案中受影響的部分如下（其餘不動）：

```swift
  @discardableResult
  public func registerRuntimeEnglishWordGrams(for asTypedWord: String) -> Bool {
    guard config.isEnglishWordsEnabled, !config.isCassetteEnabled else { return false }
    let key = asTypedWord.lowercased()
    guard Self.isEligibleEnglishWordKey(key) else { return false }
    // 執行期的大小寫原文以極小幅度領先學習快取的原形，確保「這次怎麼打就怎麼顯示」。
    let grams = Self.englishVariantGrams(
      key: key,
      typedForm: asTypedWord,
      baseScore: englishScoreWithLearningBonus(for: key),
      leadingBonus: 0.000_1
    )
    Self.lmEnglishWords.temporaryMap[key] = grams
    if !Self.runtimeEnglishWordKeyRegistry.contains(key) {
      Self.runtimeEnglishWordKeyRegistry.append(key)
      while Self.runtimeEnglishWordKeyRegistry.count > 64 {
        let evictedKey = Self.runtimeEnglishWordKeyRegistry.removeFirst()
        Self.lmEnglishWords.temporaryMap.removeValue(forKey: evictedKey)
      }
    }
    // 執行期資料變更會使所有 LMI 副本的 LRU 快取失效（透過世代計數器）。
    Self.mtxRuntimeEnglishGeneration.value &+= 1
    return true
  }
```

在 `// MARK: Internal` 區塊加入：

```swift
  /// 生成英文詞的大小寫變體 gram：原形、全小寫、首字大寫、全大寫（去重）。
  /// 首位（原形）得到 `baseScore + leadingBonus`，其餘依序遞減 0.0001。
  static func englishVariantGrams(
    key: String,
    typedForm: String,
    baseScore: Double,
    leadingBonus: Double
  )
    -> [Homa.Gram] {
    var variants: [String] = [typedForm]
    let capitalized = key.prefix(1).uppercased() + key.dropFirst()
    [key, capitalized, key.uppercased()].forEach { variant in
      guard !variants.contains(variant) else { return }
      variants.append(variant)
    }
    return variants.enumerated().map { theIndex, variant in
      Homa.Gram(
        keyArray: [key],
        value: variant,
        score: baseScore + (theIndex == 0 ? leadingBonus : -0.000_1 * Double(theIndex))
      )
    }
  }
```

把 `supplyEnglishWordUnigrams` 與 `hasEnglishWordUnigramsFor` 改為：

```swift
  /// 供 `unigramsFor` 匯流使用的英文詞頻查詢（詞頻表、執行期暫存、學習快取）。
  /// 磁帶模式下字母 key 屬於磁帶輸入方案（CIN），英文詞頻查詢必須讓位。
  func supplyEnglishWordUnigrams(keyArray: [String]) -> [Homa.Gram] {
    guard config.isEnglishWordsEnabled, !config.isCassetteEnabled else { return [] }
    guard keyArray.count == 1, let key = keyArray.first,
          Self.isEligibleEnglishWordKey(key) else { return [] }
    var result = Self.lmEnglishWords.unigramsFor(key: key, keyArray: keyArray)
    result.append(contentsOf: learnedEnglishWordGrams(for: key))
    return result
  }

  /// 供 `hasUnigramsForFast` 使用的英文詞頻在庫快查（詞頻表、執行期暫存、學習快取）。
  func hasEnglishWordUnigramsFor(keyArray: [String]) -> Bool {
    guard config.isEnglishWordsEnabled, !config.isCassetteEnabled else { return false }
    guard keyArray.count == 1, let key = keyArray.first,
          Self.isEligibleEnglishWordKey(key) else { return false }
    return Self.lmEnglishWords.hasUnigramsFor(key: key) || hasLearnedEnglishWord(key)
  }
```

- [ ] **Step 5: 建立 `LMInstantiator_LearningDBExtension.swift`**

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
import LearningDBKit
import SwiftExtension

// MARK: - 使用者學習資料庫（英文詞使用計數、解讀偏好；全域與逐程式範圍）

/// 資料庫為全程序共用（CHS／CHT 兩個 LMI 同用一份）。開檔失敗時保持 nil，
/// 所有學習與查詢退化為 no-op，行為回到純執行期模式。
extension LMAssembly.LMInstantiator {
  // MARK: Public

  /// 開啟（或建立）指定路徑的學習資料庫。同路徑已開啟時直接返回。
  /// 損毀時把舊檔搬走並重建一次；其餘失敗記 log、保持 nil，不中斷程序。
  public static func openLearningDatabase(at url: URL) {
    UserLearningDatabase.logHandler = { vCLMLog($0) }
    if learningDB != nil, mtxLearningDBPath.value == url.path { return }
    closeLearningDatabase()
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    var opened: UserLearningDatabase?
    do {
      opened = try UserLearningDatabase(path: url.path)
    } catch let LearningDBError.corruptDatabase(message) {
      vCLMLog("LearningDB: database corrupt (\(message)); relocating and recreating.")
      relocateWreckedLearningDatabase(at: url)
      do {
        opened = try UserLearningDatabase(path: url.path)
      } catch {
        vCLMLog("LearningDB: recreation failed: \(error). Learning disabled for this session.")
      }
    } catch {
      vCLMLog("LearningDB: open failed: \(error). Learning disabled for this session.")
    }
    guard let opened else { return }
    mtxLearningDB.value = opened
    mtxLearningDBPath.value = url.path
    opened.performMaintenanceIfDue(now: Date().timeIntervalSince1970)
    mtxRuntimeEnglishGeneration.value &+= 1
  }

  /// 以全新的記憶體資料庫取代目前的資料庫（單元測試用）。
  public static func useInMemoryLearningDatabase() {
    closeLearningDatabase()
    guard let db = try? UserLearningDatabase.inMemory() else { return }
    mtxLearningDB.value = db
    mtxLearningDBPath.value = ":memory:"
    mtxRuntimeEnglishGeneration.value &+= 1
  }

  /// 關閉學習資料庫（等待寫入佇列清空）。
  public static func closeLearningDatabase() {
    mtxLearningDB.value?.flush()
    mtxLearningDB.value = nil
    mtxLearningDBPath.value = nil
    mtxRuntimeEnglishGeneration.value &+= 1
  }

  /// 清除所有學習資料（英文詞計數與解讀偏好）。供「清除選字記憶」選單動作呼叫。
  public static func clearLearningData() {
    learningDB?.clearAll()
    mtxRuntimeEnglishGeneration.value &+= 1
  }

  /// 記錄一次英文詞的使用（全域＋目前 app 範圍）。
  /// - Parameters:
  ///   - key: 英文 key 正規形式（全小寫字母串）。
  ///   - typedForm: 大小寫如實的原文。
  public func memorizeEnglishWordUsage(key: String, typedForm: String) {
    guard config.isEnglishWordsEnabled, !config.isCassetteEnabled else { return }
    guard Self.isEligibleEnglishWordKey(key), let db = Self.learningDB else { return }
    db.bumpEnglishWord(
      key,
      typedForm: typedForm,
      scopes: Self.learningScopes(for: config.currentAppScope),
      now: Date().timeIntervalSince1970
    )
    db.performMaintenanceIfDue(now: Date().timeIntervalSince1970)
    Self.mtxRuntimeEnglishGeneration.value &+= 1
  }

  // MARK: Internal

  nonisolated static var learningDB: UserLearningDatabase? { mtxLearningDB.value }

  /// 學習寫入的目標範圍：全域永遠在內；app 範圍非空時追加。
  static func learningScopes(for appScope: String) -> [String] {
    appScope.isEmpty ? [""] : ["", appScope]
  }

  /// 英文詞的基礎分數（詞頻表分數或 -6.0）加上學習計數的加成
  /// `min(1.0, 0.25 × log2(1 + user_count))`；逐程式範圍有紀錄時優先。
  func englishScoreWithLearningBonus(for key: String) -> Double {
    let base = scoreOfEnglishWord(key) ?? -6.0
    guard let usage = learnedEnglishWordUsage(for: key) else { return base }
    let bonus = min(1.0, 0.25 * log2(1.0 + Double(usage.userCount)))
    return base + bonus
  }

  /// 學習快取供給的變體 gram（原形不額外領先；執行期原文以 +0.0001 領先）。
  func learnedEnglishWordGrams(for key: String) -> [Homa.Gram] {
    guard let usage = learnedEnglishWordUsage(for: key) else { return [] }
    return Self.englishVariantGrams(
      key: key,
      typedForm: usage.typedForm,
      baseScore: englishScoreWithLearningBonus(for: key),
      leadingBonus: 0
    )
  }

  func hasLearnedEnglishWord(_ key: String) -> Bool {
    learnedEnglishWordUsage(for: key) != nil
  }

  /// 把損毀的資料庫檔（含 -wal、-shm）改名為 `[LEARNDB-CRASH][yyyyMMdd-HHmm]<原名>`。
  static func relocateWreckedLearningDatabase(at url: URL) {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyyMMdd-HHmm"
    formatter.timeZone = .current
    let tag = formatter.string(from: Date())
    let folder = url.deletingLastPathComponent()
    for suffix in ["", "-wal", "-shm"] {
      let source = URL(fileURLWithPath: url.path + suffix)
      guard FileManager.default.fileExists(atPath: source.path) else { continue }
      let target = folder.appendingPathComponent(
        "[LEARNDB-CRASH][\(tag)]\(url.lastPathComponent)\(suffix)"
      )
      try? FileManager.default.moveItem(at: source, to: target)
    }
  }

  // MARK: Private

  nonisolated private static let mtxLearningDB: NSMutex<UserLearningDatabase?> = .init(nil)
  nonisolated private static let mtxLearningDBPath: NSMutex<String?> = .init(nil)

  /// 逐程式範圍優先，再退全域。
  private func learnedEnglishWordUsage(for key: String) -> EnglishWordUsage? {
    guard let db = Self.learningDB else { return nil }
    if !config.currentAppScope.isEmpty,
       let scoped = db.englishWordUsage(word: key, scope: config.currentAppScope) {
      return scoped
    }
    return db.englishWordUsage(word: key, scope: "")
  }
}
```

- [ ] **Step 6: 執行測試確認通過，並確認既有英文測試未回歸**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter "LMLearningDBTests|LMEnglishWordsTests" 2>&1 | tail -25
```
Expected: 全部 PASS。

- [ ] **Step 7: Commit**

```bash
git add Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly \
  Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMLearningDBTests.swift
git commit -m "LMAssembly // LearningDB: Feed learned English word usage into the unigram supply chain.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 6: LMInstantiator 解讀偏好 v2 API（鍵序＋上下文＋逐程式；與舊 API 暫時並存）

**Files:**
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_LearningDBExtension.swift`
- Test: `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMLearningDBTests.swift`

**Interfaces:**
- Consumes: Task 5 的 `learningDB`、`learningScopes(for:)`；Task 3 的 `bumpInterpretation`、`interpretations`。
- Produces:
  - `static let interpretationTokenEnglish = "english"`、`static let interpretationTokenPhonetic = "phonetic"`
  - `public func memorizeInterpretationPreference(keyseq: String, context: String, prefersEnglish: Bool)`
  - `public func fetchInterpretationPreference(keyseq: String, context: String) -> Bool?`
  - 舊的 `memorizeInterpretationPreference(lettersKey:prefersEnglish:)`、`fetchInterpretationPreference(lettersKey:)`、`clearInterpretationPreferences()` 在本 Task 保留不動，Task 8 移除。

- [ ] **Step 1: 寫失敗的測試**

在 `LMLearningDBTests.swift` 追加：

```swift
  // MARK: - 解讀偏好 v2

  @Test
  func testPreference_StrictContextMatch() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }

    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "我") == nil)
    instance.memorizeInterpretationPreference(keyseq: "AI", context: "我", prefersEnglish: true)
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "我") == true)
    // 上下文不同者不得命中。
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "你") == nil)
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "") == nil)
  }

  @Test
  func testPreference_TieBreaksByRecencyAndCountWins() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    instance.memorizeInterpretationPreference(keyseq: "ai", context: "", prefersEnglish: true)
    instance.memorizeInterpretationPreference(keyseq: "ai", context: "", prefersEnglish: false)
    // 1:1 平手 → 較新的 phonetic。
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "") == false)
    instance.memorizeInterpretationPreference(keyseq: "ai", context: "", prefersEnglish: true)
    // english 2 > phonetic 1。
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "") == true)
  }

  @Test
  func testPreference_AppScopeTakesPriorityOverGlobal() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    // 全域偏好 english（記 3 次，無 app 範圍）。
    (0 ..< 3).forEach { _ in
      instance.memorizeInterpretationPreference(keyseq: "ai", context: "", prefersEnglish: true)
    }
    // 在 app 範圍偏好 phonetic（同時也寫全域：全域 english 3 / phonetic 1）。
    instance.setOptions { $0.currentAppScope = "com.example.a" }
    instance.memorizeInterpretationPreference(keyseq: "ai", context: "", prefersEnglish: false)
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "") == false) // app 優先。
    instance.setOptions { $0.currentAppScope = "" }
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "") == true) // 全域以 count 取勝。
    instance.setOptions { $0.currentAppScope = "com.example.b" }
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "") == true) // 無 app 紀錄 → 全域。
  }

  @Test
  func testPreference_DisabledFlagReturnsNilAndDoesNotWrite() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let disabled = LMAssembly.LMInstantiator()
    disabled.memorizeInterpretationPreference(keyseq: "ai", context: "", prefersEnglish: true)
    LMAssembly.LMInstantiator.learningDB?.flush()
    #expect(try LMAssembly.LMInstantiator.learningDB?.rowCount(table: "interpretation_preference") == 0)

    let enabled = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    enabled.memorizeInterpretationPreference(keyseq: "ai", context: "", prefersEnglish: true)
    #expect(enabled.fetchInterpretationPreference(keyseq: "ai", context: "") == true)
    #expect(disabled.fetchInterpretationPreference(keyseq: "ai", context: "") == nil)
  }
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter LMLearningDBTests 2>&1 | tail -20
```
Expected: 編譯錯誤，`memorizeInterpretationPreference(keyseq:context:prefersEnglish:)` 不存在。

- [ ] **Step 3: 在 `LMInstantiator_LearningDBExtension.swift` 加入 v2 API**

在 `// MARK: Public` 區塊、`memorizeEnglishWordUsage` 之後加入：

```swift
  /// 記住使用者對「鍵序＋上下文」的解讀偏好（候選窗手動互換時呼叫）。
  /// 寫入全域與目前 app 範圍各一筆。
  public func memorizeInterpretationPreference(keyseq: String, context: String, prefersEnglish: Bool) {
    guard config.isEnglishWordsEnabled, let db = Self.learningDB else { return }
    let normalizedKeyseq = keyseq.lowercased()
    guard !normalizedKeyseq.isEmpty else { return }
    db.bumpInterpretation(
      keyseq: normalizedKeyseq,
      context: context,
      interpretation: prefersEnglish ? Self.interpretationTokenEnglish : Self.interpretationTokenPhonetic,
      scopes: Self.learningScopes(for: config.currentAppScope),
      now: Date().timeIntervalSince1970
    )
  }

  /// 查詢「鍵序＋上下文」的解讀偏好。嚴格上下文：只比對完全相同的 `context`。
  /// 先取目前 app 範圍計數最高的紀錄，無則全域，無則 nil；功能關閉時一律 nil。
  public func fetchInterpretationPreference(keyseq: String, context: String) -> Bool? {
    guard config.isEnglishWordsEnabled, let db = Self.learningDB else { return nil }
    let normalizedKeyseq = keyseq.lowercased()
    guard !normalizedKeyseq.isEmpty else { return nil }
    for scope in Self.learningScopes(for: config.currentAppScope).reversed() {
      guard let best = db.interpretations(keyseq: normalizedKeyseq, context: context, scope: scope).first
      else { continue }
      return best.interpretation == Self.interpretationTokenEnglish
    }
    return nil
  }
```

在 `// MARK: Internal` 區塊加入：

```swift
  static let interpretationTokenEnglish = "english"
  static let interpretationTokenPhonetic = "phonetic"
```

- [ ] **Step 4: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter LMLearningDBTests 2>&1 | tail -20
```
Expected: 全部 PASS（13 個）。

- [ ] **Step 5: Commit**

```bash
git add Packages/vChewing_LangModelAssembly
git commit -m "LMAssembly // LearningDB: Add context-strict, app-scoped interpretation preference API.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 7: Typewriter 接線：`clientBundleIdentifier`、`currentAppScope` 同步、上下文推導、呼叫端改用 v2

**Files:**
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/Session/SessionCoreProtocol.swift`
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_TriageInput.swift`
- Create: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_UserLearning.swift`
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_CrossInterpretationSwap.swift`
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/Typewriter/Typewriter_MixedAlphanumerical.swift`
- Modify: `Packages/vChewing_Typewriter/Tests/TypewriterTests/TestComponents/MockedInputHandlerAndStates.swift`
- Modify: `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases4.swift`
- Create: `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases5.swift`
- Modify: `Packages/vChewing_Typewriter/Package.swift`（測試 target 加 `LearningDBKit` 產品依賴）

**Interfaces:**
- Consumes: Task 6 的 `memorizeInterpretationPreference(keyseq:context:prefersEnglish:)`、`fetchInterpretationPreference(keyseq:context:)`；Task 5 的 `Config.currentAppScope`、`useInMemoryLearningDatabase()`、`clearLearningData()`。
- Produces:
  - `SessionCoreProtocol.clientBundleIdentifier: String { get }`（預設 `""`）
  - `MockSession.clientBundleIdentifier: String`（stored，預設 `""`）
  - `InputHandlerProtocol.precedingContextText(beforeKeyOffset: Int) -> String`
  - Cases4 的 `prepareEnglishLexiconMixedHandler()`、`prepareMixedModeHandler()`、`injectTemporaryGrams(_:_:)`、`loadEnglishWordsDataSynchronously()` 改為 internal 並在 `prepareEnglishLexiconMixedHandler` 內呼叫 `useInMemoryLearningDatabase()`。

- [ ] **Step 1: 寫失敗的測試（新檔 Cases5 與 Cases4 修改）**

先修改 `Packages/vChewing_Typewriter/Package.swift`，在 `TypewriterTests` 的 `dependencies` 內、
`.product(name: "LMAssemblyMaterials4Tests", package: "vChewing_LangModelAssembly"),` 之後加入：

```swift
        .product(name: "LearningDBKit", package: "vChewing_LangModelAssembly"),
```

建立 `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases5.swift`：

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
import LearningDBKit
import Shared
import Testing

@testable import LangModelAssembly
@testable import Typewriter

// MARK: - 測試案例 Vol 5 (User Learning Database: IH500+)

extension InputHandlerTests {
  // MARK: - Group J — Interpretation Preference with Context and App Scope (IH500+)

  /// 嚴格上下文：在「我」之後把 ai 換成英文，只有同樣接在「我」之後時才套用；
  /// 接在「你」之後仍走預設注音解讀。
  @Test
  func test_IH500_LearningDB_InterpretationPreferenceIsContextStrict() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄨㄛˇ 我 -1\nㄋㄧˇ 你 -1\nㄇㄛ 摸 -1")
    defer {
      cleanup()
      LMAssembly.LMInstantiator.clearLearningData()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("ji3ai ")
    #expect(testHandler.assembler.actualKeys == ["ㄨㄛˇ", "ㄇㄛ"])
    // 游標在句尾（摸 之後）；互換為英文原文，上下文為「我」。
    testHandler.consolidateNode(
      candidate: (keyArray: ["ai"], value: "ai"),
      respectCursorPushing: false,
      explicitlyChosen: true
    )
    #expect(testHandler.assembler.actualKeys == ["ㄨㄛˇ", "ai"])

    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    typeSentence("ji3ai ")
    #expect(testHandler.assembler.actualKeys == ["ㄨㄛˇ", "ai", " "])

    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    typeSentence("su3ai ")
    #expect(testHandler.assembler.actualKeys == ["ㄋㄧˇ", "ㄇㄛ"])
  }

  /// `clientBundleIdentifier` 於每次事件分診時同步到 `currentLM.config.currentAppScope`。
  @Test
  func test_IH501_LearningDB_ClientBundleIdentifierSyncsAppScope() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    defer {
      testSession.clientBundleIdentifier = ""
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    testSession.clientBundleIdentifier = "com.example.app"
    typeSentence("a")
    #expect(testHandler.currentLM.config.currentAppScope == "com.example.app")
    testSession.clientBundleIdentifier = ""
    typeSentence("b")
    #expect(testHandler.currentLM.config.currentAppScope == "")
  }

  /// `precedingContextText`：取目標節點之前最近一個非純空白節點的顯示文字。
  @Test
  func test_IH502_LearningDB_PrecedingContextSkipsSpaceNodes() throws {
    let (testHandler, _) = try prepareEnglishLexiconMixedHandler()
    defer {
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("This This ")
    #expect(testHandler.assembler.actualKeys == ["this", " ", "this", " "])
    #expect(testHandler.precedingContextText(beforeKeyOffset: 0) == "")
    #expect(testHandler.precedingContextText(beforeKeyOffset: 1) == "This")
    #expect(testHandler.precedingContextText(beforeKeyOffset: 2) == "This") // 空白節點被略過。
    #expect(testHandler.precedingContextText(beforeKeyOffset: 4) == "This")
  }
}
```

修改 `InputHandlerTests_Cases4.swift`：

1. 四個 helper 的 `fileprivate func` 改為 `func`（`loadEnglishWordsDataSynchronously`、`prepareEnglishLexiconMixedHandler`、`prepareMixedModeHandler`、`injectTemporaryGrams`）。
2. `prepareEnglishLexiconMixedHandler()` 在 `loadEnglishWordsDataSynchronously()` 之後加一行：

```swift
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
```

3. IH460、IH461、IH471 內的
   `testHandler.currentLM.memorizeInterpretationPreference(lettersKey: "ai", prefersEnglish: true)`
   改為
   `testHandler.currentLM.memorizeInterpretationPreference(keyseq: "ai", context: "", prefersEnglish: true)`。
4. IH460、IH461、IH463、IH470、IH471 的 `defer` 內
   `testHandler.currentLM.clearInterpretationPreferences()`
   改為
   `LMAssembly.LMInstantiator.clearLearningData()`。

修改 `MockedInputHandlerAndStates.swift` 的 `MockSession`，在 `public var clientMitigationLevel: Int = 0` 之後加入：

```swift
  /// 模擬前景程式的 bundle identifier（逐程式學習範圍）。
  public var clientBundleIdentifier: String = ""
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter --filter "test_IH50" 2>&1 | tail -20
```
Expected: 編譯錯誤（`precedingContextText`、`clientBundleIdentifier` 不在協定內）。

- [ ] **Step 3: `SessionCoreProtocol.swift`：加入需求與預設**

在 protocol 的 `// MARK: Identity & State` 區塊、`var clientMitigationLevel: Int { get }` 之後加入：

```swift
  /// 前景程式的 bundle identifier；無法取得時為空字串。供逐程式範圍的學習資料使用。
  var clientBundleIdentifier: String { get }
```

在 `extension SessionCoreProtocol` 的 `var debugLogCondition: Bool { false }` 之後加入：

```swift
  /// 預設無前景程式資訊（只用全域學習範圍）。Darwin 的 `InputSession` 以 stored property 覆寫。
  public var clientBundleIdentifier: String { "" }
```

- [ ] **Step 4: `InputHandler_TriageInput.swift`：同步 `currentAppScope`**

在 `triageInput` 的 `currentLM.syncPrefs()` 之後加入：

```swift
    // 逐程式學習範圍：與前景程式同步（syncPrefs 不會動這個欄位）。
    let appScope = session.clientBundleIdentifier
    if currentLM.config.currentAppScope != appScope {
      currentLM.setOptions { $0.currentAppScope = appScope }
    }
```

- [ ] **Step 5: 建立 `InputHandler_UserLearning.swift`（本 Task 先放上下文推導）**

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - 使用者學習資料庫：Typewriter 端的上下文推導與遞交時學習

extension InputHandlerProtocol {
  /// 目標節點（key 起點為 `keyOffset`）之前、最近一個非純空白節點的顯示文字；無則為空字串。
  /// 供解讀偏好的「上下文」欄使用。英文詞後的空白節點會被略過。
  func precedingContextText(beforeKeyOffset keyOffset: Int) -> String {
    var position = 0
    var result = ""
    for gramInPath in assembler.assembledSentence {
      let nextPosition = position + gramInPath.keyArray.count
      guard nextPosition <= keyOffset else { break }
      let value = gramInPath.value
      if !value.trimmingCharacters(in: .whitespaces).isEmpty {
        result = value
      }
      position = nextPosition
    }
    return result
  }
}
```

- [ ] **Step 6: `InputHandler_CrossInterpretationSwap.swift`：偏好寫入帶上下文**

把 `applyCrossInterpretationSwapIfNeeded` 尾端的

```swift
    let lettersKey = isEnglishSingleNodeKey(candidateKey) ? candidateKey : nodeKey
    currentLM.memorizeInterpretationPreference(
      lettersKey: lettersKey,
      prefersEnglish: isEnglishSingleNodeKey(candidateKey)
    )
```

改為

```swift
    let lettersKey = isEnglishSingleNodeKey(candidateKey) ? candidateKey : nodeKey
    currentLM.memorizeInterpretationPreference(
      keyseq: lettersKey,
      context: precedingContextText(beforeKeyOffset: gramContext.keyOffset),
      prefersEnglish: isEnglishSingleNodeKey(candidateKey)
    )
```

- [ ] **Step 7: `Typewriter_MixedAlphanumerical.swift`：偏好查詢帶上下文**

把 `rememberedInterpretation` closure 內的

```swift
        return handler.currentLM.fetchInterpretationPreference(lettersKey: buffer)
```

改為

```swift
        return handler.currentLM.fetchInterpretationPreference(
          keyseq: buffer.lowercased(),
          context: handler.precedingContextText(beforeKeyOffset: handler.assembler.cursor)
        )
```

- [ ] **Step 8: 執行 Typewriter 混輸相關測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter --filter "test_IH4|test_IH5" 2>&1 | tail -30
```
Expected: 全部 PASS（含既有 IH44x～IH49x 與新 IH500～IH502）。

- [ ] **Step 9: Commit**

```bash
git add Packages/vChewing_Typewriter
git commit -m "Typewriter // LearningDB: Route interpretation preference through context and app scope.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 8: 移除 JSON 偏好 store、LMMgr 接線、舊檔遷移、選單清除

**Files:**
- Delete: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/SubLMs/lmInterpretationPreference.swift`
- Delete: `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMInterpretationPreferenceTests.swift`
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator.swift`（移除 `interpretationPreferenceURL` 參數與 `interpretationPreferences` 屬性）
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_LearningDBExtension.swift`（遷移）
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_Utilities.swift`
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_Core.swift`
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/SessionController/SessionCtl_Menu.swift`
- Test: `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMLearningDBTests.swift`

**Interfaces:**
- Consumes: Task 5、6 的 API。
- Produces:
  - `public static func openLearningDatabase(at url: URL, migratingLegacyPreferencesFrom legacyURL: URL?)`（Task 5 的單參數版本改為呼叫本函式並傳 nil）
  - `LMMgr.userLearningDatabaseURL() -> URL`
  - `LMInstantiator.init(isCHS: Bool = false, pomDataURL: URL? = nil)`（移除第三參數）

- [ ] **Step 1: 寫失敗的測試（遷移）**

在 `LMLearningDBTests.swift` 追加：

```swift
  // MARK: - 舊版 JSON 偏好檔遷移

  @Test
  func testMigration_LegacyJSONIsImportedWithEmptyContextThenRenamed() throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-LMLearningDBTests-migrate-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
      LMAssembly.LMInstantiator.closeLearningDatabase()
      try? FileManager.default.removeItem(at: folder)
    }
    let legacyURL = folder.appendingPathComponent("vChewing_interpretation-preference-data.json")
    let legacyJSON = """
    {"entries":{"ai":{"prefersEnglish":true,"timestamp":1700000000.0},
                "wu":{"prefersEnglish":false,"timestamp":1700000001.0}},
     "keyOrder":["ai","wu"]}
    """
    try Data(legacyJSON.utf8).write(to: legacyURL)
    let dbURL = folder.appendingPathComponent("vChewing_user-learning.sqlite")

    LMAssembly.LMInstantiator.openLearningDatabase(at: dbURL, migratingLegacyPreferencesFrom: legacyURL)

    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "") == true)
    #expect(instance.fetchInterpretationPreference(keyseq: "wu", context: "") == false)
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "我") == nil)
    #expect(!FileManager.default.fileExists(atPath: legacyURL.path))
    #expect(FileManager.default.fileExists(atPath: legacyURL.path + ".migrated"))
  }

  @Test
  func testMigration_UndecodableLegacyFileIsRenamedOnly() throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewing-LMLearningDBTests-migrate-bad-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
      LMAssembly.LMInstantiator.closeLearningDatabase()
      try? FileManager.default.removeItem(at: folder)
    }
    let legacyURL = folder.appendingPathComponent("vChewing_interpretation-preference-data.json")
    try Data("{ not json".utf8).write(to: legacyURL)
    let dbURL = folder.appendingPathComponent("vChewing_user-learning.sqlite")

    LMAssembly.LMInstantiator.openLearningDatabase(at: dbURL, migratingLegacyPreferencesFrom: legacyURL)

    #expect(LMAssembly.LMInstantiator.learningDB != nil)
    #expect(!FileManager.default.fileExists(atPath: legacyURL.path))
    #expect(FileManager.default.fileExists(atPath: legacyURL.path + ".migrated"))
    LMAssembly.LMInstantiator.learningDB?.flush()
    #expect(try LMAssembly.LMInstantiator.learningDB?.rowCount(table: "interpretation_preference") == 0)
  }
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter LMLearningDBTests 2>&1 | tail -20
```
Expected: 編譯錯誤，`openLearningDatabase(at:migratingLegacyPreferencesFrom:)` 不存在。

- [ ] **Step 3: `LMInstantiator_LearningDBExtension.swift`：遷移與雙參數開檔**

把 Task 5 的 `public static func openLearningDatabase(at url: URL)` 改名為帶第二參數的版本，並新增單參數便利版本：

```swift
  /// 開啟（或建立）指定路徑的學習資料庫。同路徑已開啟時直接返回。
  /// 損毀時把舊檔搬走並重建一次；其餘失敗記 log、保持 nil，不中斷程序。
  /// - Parameter legacyURL: 舊版 JSON 偏好檔；存在時一次性匯入（`context = ""`、全域範圍）後改名 `.migrated`。
  public static func openLearningDatabase(at url: URL, migratingLegacyPreferencesFrom legacyURL: URL?) {
    UserLearningDatabase.logHandler = { vCLMLog($0) }
    if learningDB != nil, mtxLearningDBPath.value == url.path { return }
    closeLearningDatabase()
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    var opened: UserLearningDatabase?
    do {
      opened = try UserLearningDatabase(path: url.path)
    } catch let LearningDBError.corruptDatabase(message) {
      vCLMLog("LearningDB: database corrupt (\(message)); relocating and recreating.")
      relocateWreckedLearningDatabase(at: url)
      do {
        opened = try UserLearningDatabase(path: url.path)
      } catch {
        vCLMLog("LearningDB: recreation failed: \(error). Learning disabled for this session.")
      }
    } catch {
      vCLMLog("LearningDB: open failed: \(error). Learning disabled for this session.")
    }
    guard let opened else { return }
    mtxLearningDB.value = opened
    mtxLearningDBPath.value = url.path
    if let legacyURL {
      migrateLegacyInterpretationPreferences(from: legacyURL, into: opened)
    }
    opened.performMaintenanceIfDue(now: Date().timeIntervalSince1970)
    mtxRuntimeEnglishGeneration.value &+= 1
  }

  public static func openLearningDatabase(at url: URL) {
    openLearningDatabase(at: url, migratingLegacyPreferencesFrom: nil)
  }
```

在 `// MARK: Private` 區塊加入：

```swift
  /// 舊版（JSON）偏好檔的結構：字母序列 → 是否偏好英文。
  private struct LegacyInterpretationPayload: Codable {
    struct Entry: Codable {
      var prefersEnglish: Bool
      var timestamp: Double
    }

    var entries: [String: Entry] = [:]
    var keyOrder: [String] = []
  }

  /// 匯入舊 JSON 檔為 `context = ""`、全域範圍、計數 1 的紀錄，之後改名 `.migrated`。
  /// 解碼失敗時只改名、記 log。
  private static func migrateLegacyInterpretationPreferences(from legacyURL: URL, into db: UserLearningDatabase) {
    guard FileManager.default.fileExists(atPath: legacyURL.path) else { return }
    defer {
      let backupURL = URL(fileURLWithPath: legacyURL.path + ".migrated")
      try? FileManager.default.removeItem(at: backupURL)
      try? FileManager.default.moveItem(at: legacyURL, to: backupURL)
    }
    guard let rawData = try? Data(contentsOf: legacyURL),
          let payload = try? JSONDecoder().decode(LegacyInterpretationPayload.self, from: rawData)
    else {
      vCLMLog("LearningDB: legacy preference file undecodable; renamed without import.")
      return
    }
    for (lettersKey, entry) in payload.entries {
      let normalized = lettersKey.lowercased()
      guard !normalized.isEmpty else { continue }
      db.bumpInterpretation(
        keyseq: normalized,
        context: "",
        interpretation: entry.prefersEnglish ? interpretationTokenEnglish : interpretationTokenPhonetic,
        scopes: [""],
        now: entry.timestamp
      )
    }
    db.flush()
    vCLMLog("LearningDB: migrated \(payload.entries.count) legacy interpretation preferences.")
  }
```

- [ ] **Step 4: 移除 JSON store**

1. 刪除 `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/SubLMs/lmInterpretationPreference.swift`。
2. 刪除 `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMInterpretationPreferenceTests.swift`。
3. `LMInstantiator.swift` 的 init 改為：

```swift
    public init(
      isCHS: Bool = false,
      pomDataURL: URL? = nil
    ) {
      self.isCHS = isCHS
      self.mtxLXPerceptor = .init(.init(dataURL: pomDataURL))
    }
```

4. `LMInstantiator.swift` 刪除這兩行：

```swift
    // 「中／英解讀偏好」記憶（注音／英文混合輸入模式所需）。
    let interpretationPreferences: LMAssembly.InterpretationPreferenceStore
```

- [ ] **Step 5: LMMgr 接線**

`LMMgr_Utilities.swift`：把 `interpretationPreferenceDataURL()` 的說明改寫並新增資料庫 URL：

```swift
  /// 舊版「中／英解讀偏好」JSON 檔的路徑。已由使用者學習資料庫取代；
  /// 僅在啟動時作為一次性遷移來源。
  /// - Returns: 資料路徑（URL）。
  public static func interpretationPreferenceDataURL() -> URL {
    URL(
      fileURLWithPath: dataFolderPath(isDefaultFolder: true)
    ).deletingLastPathComponent()
      .appendingPathComponent("vChewing_interpretation-preference-data.json")
  }

  /// 使用者學習資料庫（英文詞使用計數、解讀偏好）的路徑。
  /// 與漸退記憶模組同樣放在預設的使用者資料目錄下、不隨使用者片語辭典目錄改變；
  /// 簡繁模式共用同一份資料。
  /// - Returns: 資料路徑（URL）。
  public static func userLearningDatabaseURL() -> URL {
    URL(
      fileURLWithPath: dataFolderPath(isDefaultFolder: true)
    ).deletingLastPathComponent()
      .appendingPathComponent("vChewing_user-learning.sqlite")
  }
```

`LMMgr_Core.swift`：

1. `LangModelCache.init()` 改為：

```swift
    init() {
      self.chs = LMAssembly.LMInstantiator(
        isCHS: true,
        pomDataURL: LMMgr.perceptionOverrideModelDataURL(.imeModeCHS)
      )
      self.cht = LMAssembly.LMInstantiator(
        isCHS: false,
        pomDataURL: LMMgr.perceptionOverrideModelDataURL(.imeModeCHT)
      )
    }
```

2. `initUserLangModels()` 開頭（`Shared.InputMode.validCases.forEach` 之前）加入：

```swift
    // 使用者學習資料庫（英文詞計數、解讀偏好）：同路徑已開啟時為 no-op。
    LMAssembly.LMInstantiator.openLearningDatabase(
      at: userLearningDatabaseURL(),
      migratingLegacyPreferencesFrom: interpretationPreferenceDataURL()
    )
```

3. 在 `// MARK: POM` 區塊的 `clearPerceptionOverrideModelData` 之後加入：

```swift
  /// 清除使用者學習資料庫（英文詞使用計數、解讀偏好）。
  public static func clearUserLearningData() {
    LMAssembly.LMInstantiator.clearLearningData()
  }
```

`SessionCtl_Menu.swift` 的 `clearPOM` 改為：

```swift
  @objc
  public func clearPOM(_: Any? = nil) {
    LMMgr.clearPerceptionOverrideModelData(IMEApp.currentInputMode)
    LMMgr.clearPerceptionOverrideModelData(IMEApp.currentInputMode.reversed)
    // 使用者學習資料庫（英文詞計數、解讀偏好）與選字記憶一併清除。
    LMMgr.clearUserLearningData()
  }
```

- [ ] **Step 6: 執行 LMAssembly 全部測試與 Typewriter 混輸測試；建置 MainAssembly**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly 2>&1 | tail -15
```
Expected: 全部 PASS，且無「`interpretationPreferences`」相關編譯錯誤。

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter --filter "test_IH4|test_IH5" 2>&1 | tail -15
```
Expected: 全部 PASS。

Run:
```bash
swift build --package-path Packages/vChewing_MainAssembly4Darwin 2>&1 | tail -5
```
Expected: `Build complete!`。若該套件因遠端 `VanguardTextMapPlugin` 需要網路而無法解析，改在倉庫根目錄執行 `swift build 2>&1 | tail -5`，同樣預期 `Build complete!`。

- [ ] **Step 7: Commit**

```bash
git add -A Packages/vChewing_LangModelAssembly Packages/vChewing_MainAssembly4Darwin
git commit -m "LMAssembly, MainAssembly // LearningDB: Replace JSON preference store, wire LMMgr and menu clear.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 9: 遞交時學習：組字格內英文節點、溢出遞交、原始字母緩衝

**Files:**
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_UserLearning.swift`
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/Session/SessionCoreProtocol.swift`（`switchState`）
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_CoreProtocol.swift`（`commitOverflownComposition`）
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_HandleStates.swift`（`handleEnter`）
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/Typewriter/Typewriter_MixedAlphanumerical.swift`（七處沖出點）
- Test: `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases5.swift`

**Interfaces:**
- Consumes: Task 5 的 `memorizeEnglishWordUsage(key:typedForm:)`、`isKnownEnglishWord(_:)`；Task 7 的 helper。
- Produces（`extension InputHandlerProtocol`）：
  - `func isLearnableEnglishNodeKey(_ key: String) -> Bool`
  - `func memorizeCommittedEnglishSegments()`
  - `func memorizeRawLetterSegmentIfWordLike(_ text: String)`

- [ ] **Step 1: 寫失敗的測試**

在 `InputHandlerTests_Cases5.swift` 的 extension 內追加：

```swift
  // MARK: - Group K — Commit-Time Learning (IH510+)

  /// 組字格內的英文節點在 Enter 遞交時記入計數；清掉執行期暫存後仍「在庫」（來自學習快取），
  /// 且候選首位為遞交時的大小寫原形。
  @Test
  func test_IH510_LearningDB_CommittedEnglishNodeIsLearned() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    defer {
      LMAssembly.LMInstantiator.clearLearningData()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("Zzqa ")
    #expect(testHandler.assembler.actualKeys == ["zzqa", " "])
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == "Zzqa ")

    let usage = LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "zzqa", scope: "")
    #expect(usage?.userCount == 1)
    #expect(usage?.typedForm == "Zzqa")

    // 模擬重啟：清掉執行期暫存與詞頻資料後重載，學習快取仍供給。
    LMAssembly.LMInstantiator.disconnectEnglishWordsData()
    loadEnglishWordsDataSynchronously()
    #expect(testHandler.currentLM.hasUnigramsForFast(keyArray: ["zzqa"]))
    #expect(testHandler.currentLM.unigramsFor(keyArray: ["zzqa"]).first?.current == "Zzqa")
  }

  /// Enter 直接送出的原始字母緩衝：整段為 2 個以上字母者記入計數；含數字者不記。
  @Test
  func test_IH511_LearningDB_RawLetterBufferOnEnterIsLearnedWhenWordLike() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    defer {
      LMAssembly.LMInstantiator.clearLearningData()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("rup")
    #expect(testHandler.mixedAlphanumericalBuffer == "rup")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == "rup")
    let usage = LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "rup", scope: "")
    #expect(usage?.userCount == 1)
    #expect(usage?.typedForm == "rup")

    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testSession.recentCommissions.removeAll()
    typeSentence("ab1")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == "ab1")
    #expect(LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "ab1", scope: "") == nil)
    #expect(LMAssembly.LMInstantiator.learningDB?.allEnglishWordUsage(scope: "").count == 1)
  }

  /// Esc 放棄（`escToCleanInputBuffer` 開啟）不得學習。
  @Test
  func test_IH512_LearningDB_AbortionDoesNotLearn() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄋㄧˇ 你 -1")
    let originalEscPref = testHandler.prefs.escToCleanInputBuffer
    testHandler.prefs.escToCleanInputBuffer = true
    defer {
      testHandler.prefs.escToCleanInputBuffer = originalEscPref
      cleanup()
      LMAssembly.LMInstantiator.clearLearningData()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("callsu3")
    #expect(testHandler.assembler.actualKeys == ["call", "ㄋㄧˇ"])
    let escEvent = KBEvent.KeyEventData(chars: "", keyCode: KeyCode.kEscape.rawValue).asEvent
    #expect(testHandler.triageInput(event: escEvent))
    #expect(testSession.state.type == .ofEmpty)
    #expect(testSession.recentCommissions.joined().isEmpty)
    #expect(LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "call", scope: "") == nil)
  }

  /// 逐程式範圍：遞交時同時寫入全域與前景程式兩個 scope。
  @Test
  func test_IH513_LearningDB_CommitWritesGlobalAndAppScopes() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    testSession.clientBundleIdentifier = "com.example.app"
    defer {
      testSession.clientBundleIdentifier = ""
      LMAssembly.LMInstantiator.clearLearningData()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("Zzqb ")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    #expect(db.englishWordUsage(word: "zzqb", scope: "")?.userCount == 1)
    #expect(db.englishWordUsage(word: "zzqb", scope: "com.example.app")?.userCount == 1)
    #expect(db.englishWordUsage(word: "zzqb", scope: "com.example.other") == nil)
  }

  /// 學過的整詞在模擬重啟（清掉執行期暫存）後仍在庫：Space 確認整詞入格、
  /// 顯示以本次的大小寫原形為準、候選窗可見學習到的原形。
  @Test
  func test_IH514_LearningDB_LearnedWholeWordSurvivesRuntimeReset() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    // 原廠注音文的單符詞條（ㄍ→ㄍ）是讓 iphone 被撕成 iphon＋ㄍ 的元凶。
    let cleanup = injectTemporaryGrams(testHandler, "ㄍ ㄍ -1")
    defer {
      cleanup()
      LMAssembly.LMInstantiator.clearLearningData()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    // 第一輪：以大寫開頭確保整詞入格，Enter 學習。
    typeSentence("Iphone ")
    #expect(testHandler.assembler.actualKeys == ["iphone", " "])
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))

    // 模擬重啟：清掉執行期暫存。
    LMAssembly.LMInstantiator.disconnectEnglishWordsData()
    loadEnglishWordsDataSynchronously()
    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)

    // 第二輪：全小寫也不被撕裂；顯示為本次原形。
    typeSentence("iphone ")
    #expect(testHandler.assembler.actualKeys == ["iphone", " "])
    #expect(testHandler.generateStateOfInputting().displayedText == "iphone ")
    testHandler.assembler.cursor = 1
    let candidates = testHandler.generateArrayOfCandidates()
    #expect(candidates.contains { $0.value == "Iphone" })
  }

  /// 溢出遞交（組字區超過寬度上限）也會學習被推出去的英文節點。
  @Test
  func test_IH515_LearningDB_OverflowCommitLearnsDroppedEnglishNode() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄋㄧˇ 你 -1")
    let originalMitigation = testSession.clientMitigationLevel
    testSession.clientMitigationLevel = 2 // 啟用組字區寬度限制。
    defer {
      testSession.clientMitigationLevel = originalMitigation
      cleanup()
      LMAssembly.LMInstantiator.clearLearningData()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    // 以英文節點開頭，之後塞滿中文直到溢出。
    typeSentence("Zzqc ")
    #expect(testHandler.assembler.actualKeys.first == "zzqc")
    let limit = compositorWidthLimit // Typewriter 模組的檔案層級常數（20），本 Task 改為 internal。
    (0 ... limit).forEach { _ in typeSentence("su3") }
    #expect(testHandler.assembler.actualKeys.first != "zzqc") // 已被推出去。
    #expect(testSession.recentCommissions.joined().hasPrefix("Zzqc"))
    #expect(LMAssembly.LMInstantiator.learningDB?.englishWordUsage(word: "zzqc", scope: "")?.userCount == 1)
  }
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter --filter "test_IH51" 2>&1 | tail -30
```
Expected: 測試編譯通過但斷言失敗（`userCount == 1` 為 nil）。

- [ ] **Step 3: `InputHandler_UserLearning.swift`：加入三個學習函式**

在既有 extension 內、`precedingContextText` 之後加入：

```swift
  /// 可學習的英文節點 key：全小寫字母串，且長度 ≥ 2 或本身是詞頻表內的單字母詞（a、i）。
  func isLearnableEnglishNodeKey(_ key: String) -> Bool {
    guard isEnglishSingleNodeKey(key) else { return false }
    return key.count >= 2 || currentLM.isKnownEnglishWord(key)
  }

  /// 走訪組字器內全部節點，把英文節點記入使用計數（遞交前呼叫；放棄時不呼叫）。
  func memorizeCommittedEnglishSegments() {
    guard prefs.mixedAlphanumericalEnabled, currentTypingMethod == .vChewingFactory else { return }
    for gramInPath in assembler.assembledSentence {
      guard gramInPath.keyArray.count == 1, let key = gramInPath.keyArray.first else { continue }
      guard isLearnableEnglishNodeKey(key) else { continue }
      currentLM.memorizeEnglishWordUsage(key: key, typedForm: gramInPath.value)
    }
  }

  /// 原始字母緩衝以 ASCII 原文送出時的學習：整段符合 `^[A-Za-z]{2,}$` 才記入
  /// （key 為全小寫、原形為原文）。字母移入組字格的路徑不得呼叫本函式，以免重複計數。
  func memorizeRawLetterSegmentIfWordLike(_ text: String) {
    guard prefs.mixedAlphanumericalEnabled else { return }
    guard text.range(of: "^[A-Za-z]{2,}$", options: .regularExpression) != nil else { return }
    currentLM.memorizeEnglishWordUsage(key: text.lowercased(), typedForm: text)
  }
```

- [ ] **Step 4: `SessionCoreProtocol.switchState`：遞交前學習**

把 `switchState` 內的

```swift
    case .ofAbortion, .ofCommitting, .ofEmpty:
      if next.type == .ofCommitting {
        commit(text: next.textToCommit)
      } else if next.type == .ofEmpty, previous.hasComposition, let inputHandler {
        let textToCommit = inputHandler.committableDisplayText(
          sansReading: previous.type != .ofInputting
        )
        commit(text: textToCommit)
      }
```

改為

```swift
    case .ofAbortion, .ofCommitting, .ofEmpty:
      if next.type == .ofCommitting {
        // 遞交前先讓組字器內的英文節點記入使用計數（放棄時不記）。
        inputHandler?.memorizeCommittedEnglishSegments()
        commit(text: next.textToCommit)
      } else if next.type == .ofEmpty, previous.hasComposition, let inputHandler {
        inputHandler.memorizeCommittedEnglishSegments()
        let textToCommit = inputHandler.committableDisplayText(
          sansReading: previous.type != .ofInputting
        )
        commit(text: textToCommit)
      }
```

- [ ] **Step 5: `InputHandler_CoreProtocol.swift`：溢出遞交前學習，並讓寬度常數可被測試讀取**

把檔案層級的 `private let compositorWidthLimit = 20` 改為 `let compositorWidthLimit = 20`
（internal；測試以 `@testable import Typewriter` 讀取）。

在 `commitOverflownComposition` 的 `while` 迴圈內、`let node = assembler.assembledSentence[0]` 之後加入：

```swift
      // 即將被推出組字區的英文節點也要記入使用計數。
      if node.keyArray.count == 1, let key = node.keyArray.first, isLearnableEnglishNodeKey(key) {
        currentLM.memorizeEnglishWordUsage(key: key, typedForm: node.value)
      }
```

- [ ] **Step 6: `InputHandler_HandleStates.swift`：Enter 原始緩衝學習**

把 `handleEnter` 的

```swift
    if prefs.mixedAlphanumericalEnabled, !mixedAlphanumericalBuffer.isEmpty {
      composer.clear()
      let asciiText = mixedAlphanumericalBuffer
      mixedAlphanumericalBuffer.removeAll()
```

改為

```swift
    if prefs.mixedAlphanumericalEnabled, !mixedAlphanumericalBuffer.isEmpty {
      composer.clear()
      let asciiText = mixedAlphanumericalBuffer
      memorizeRawLetterSegmentIfWordLike(asciiText)
      mixedAlphanumericalBuffer.removeAll()
```

- [ ] **Step 7: `Typewriter_MixedAlphanumerical.swift`：七處 ASCII 沖出點**

每一處都在 `mixedAlphanumericalBuffer.removeAll()` 之前插入一行；傳入的字串一律是**不含尾端空白**的緩衝原文。以 `grep -n "mixedAlphanumericalBuffer.removeAll()"` 定位，對照下表逐一修改（「字母移入組字格」的其餘六處不動）：

| 位置（以周邊程式碼辨識） | 插入的程式碼 |
| --- | --- |
| `if input.isSymbolMenuPhysicalKey { ... let asciiText = handler.mixedAlphanumericalBuffer` | `handler.memorizeRawLetterSegmentIfWordLike(asciiText)` |
| `if input.isSpace, input.isShiftHeld { ... let asciiText = handler.mixedAlphanumericalBuffer + " "` | `handler.memorizeRawLetterSegmentIfWordLike(handler.mixedAlphanumericalBuffer)` |
| 第一個 `typewriter.onLexiconMatchFailure = { injectedHandler, _, injectedSession in ... let asciiText = originalMixedBuffer + " "` | `injectedHandler.memorizeRawLetterSegmentIfWordLike(originalMixedBuffer)` |
| 第二個 `typewriter.onLexiconMatchFailure = { ... let asciiText = originalMixedBuffer + " "` | `injectedHandler.memorizeRawLetterSegmentIfWordLike(originalMixedBuffer)` |
| Space 最終回退：`// 回退路徑（英文詞頻功能未啟用、或段落不符合英文 key 正規形式）` 之後的 `let asciiText = handler.mixedAlphanumericalBuffer + " "` | `handler.memorizeRawLetterSegmentIfWordLike(handler.mixedAlphanumericalBuffer)` |
| `if matchesCJKPunctuation { if !handler.mixedAlphanumericalBuffer.isEmpty { ... let asciiText = handler.mixedAlphanumericalBuffer` | `handler.memorizeRawLetterSegmentIfWordLike(asciiText)` |
| `private func commitLiteralASCIIImmediately(...) { ... let pendingText = handler.committableDisplayText(sansReading: true) + handler.mixedAlphanumericalBuffer` | `handler.memorizeRawLetterSegmentIfWordLike(handler.mixedAlphanumericalBuffer)` |

例（第一處）：

```swift
    if input.isSymbolMenuPhysicalKey {
      if !handler.isConsideredEmptyForNow {
        let chineseText = handler.committableDisplayText(sansReading: true)
        let asciiText = handler.mixedAlphanumericalBuffer
        handler.memorizeRawLetterSegmentIfWordLike(asciiText)
        handler.composer.clear()
        handler.mixedAlphanumericalBuffer.removeAll()
        session.switchState(State.ofCommitting(textToCommit: chineseText + asciiText))
      }
      return nil
    }
```

- [ ] **Step 8: 執行 Typewriter 全部測試**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter 2>&1 | tail -20
```
Expected: 全部 PASS。若 IH510／IH513／IH515 因 `Zzq*` 未整詞入格而失敗，先確認 `actualKeys` 斷言的實際值；`Zzq*` 的尾字母不可能組成真實國語音節，理應以整詞入格。

- [ ] **Step 9: Commit**

```bash
git add Packages/vChewing_Typewriter
git commit -m "Typewriter // LearningDB: Learn committed English segments and raw letter buffers.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 10: 文件更新

**Files:**
- Modify: `algorithm.md`（「注音／英文混合輸入」小節）
- Modify: `Docs-MixedInput-EnglishLexicon-UserGuide.md`（第 5、6、8.2 節）
- Modify: `.github/copilot-instructions.md`（CSQLite3 依賴的敘述）

- [ ] **Step 1: `algorithm.md`：在「解讀偏好記憶」條目之後、「英文自訂詞條的編輯」條目之前插入**

並把「解讀偏好記憶」條目改寫：

```markdown
- **解讀偏好記憶**（`LMInstantiator_LearningDBExtension.swift`）：使用者手動互換某字母序列
  的解讀後，以「（鍵序, 前文）→ 解讀」記入使用者學習資料庫；查詢採**嚴格上下文**（前文
  必須完全相同，前文定義為目標節點之前最近一個非純空白節點的顯示文字，句首為空字串），
  逐程式範圍優先、再退全域，取採用次數最高者（平手取較新者）。命中時優先於啟發式判斷。
- **使用者學習資料庫**（`LearningDBKit`，SQLite，檔名 `vChewing_user-learning.sqlite`，
  與 POM 資料同層）：兩張表 `english_word_usage(scope, word, typed_form, user_count,
  update_time)` 與 `interpretation_preference(scope, keyseq, context, interpretation,
  count, update_time)`，`scope` 為空字串（全域）或前景程式 bundle identifier。遞交時
  對組字格內每個英文節點、以及以 ASCII 原文送出且符合 `^[A-Za-z]{2,}$` 的原始字母緩衝，
  於全域與前景程式兩個範圍各記一次；學習到的詞進入英文 unigram 供給鏈（讓詞「在庫」、
  不再被 Space 撕裂），分數為詞頻表分數（無則 -6.0）加 `min(1.0, 0.25 × log2(1 +
  user_count))`。維護：閒置 20 天以上計數減半、減至 0 者刪除、每範圍保留 2000 筆，
  每 24 小時執行一次。「清除選字記憶」選單動作一併清空本資料庫。所有讀寫皆受
  `EnglishLexiconDetectionEnabled` 控制。
```

- [ ] **Step 2: 使用者指南第 5 節「學習機制」整段改寫**

```markdown
## 5. 學習機制

- **解讀偏好記憶**：候選窗互換中／英解讀一次即記住。記錄的是「字母序列＋前一個字詞」
  的組合，只有再次出現在**同一個前文**之後才會套用（例：在「我」後把 `ai` 換成英文，
  之後打「我 ai␣」直接出英文，「你 ai␣」仍出「摸」）。全域與目前程式各記一份，目前程式
  的紀錄優先。
- **英文詞使用計數**：每次送出含英文的內容（組字區內的英文節點，或直接以 Enter 送出、
  整段是兩個以上字母的原始輸入），該詞在全域與目前程式各記一次。打過的詞下次不會再被
  空白鍵撕成注音、候選窗會列出你上次的大小寫寫法，且使用越多排序越前（上限相當於加權
  1.0）。閒置 20 天以上的計數會減半，每個範圍只保留最常用的 2000 筆。
- **資料位置**：`~/Library/Containers/org.atelierInmu.inputmethod.vChewing/Data/Library/Application Support/vChewing_user-learning.sqlite`
  （連同 `-wal`、`-shm`），繁簡共用；可用 `sqlite3` 直接檢視。舊版的
  `vChewing_interpretation-preference-data.json` 會在首次啟動時匯入後改名為 `.migrated`。
- **清除**：選單「清除選字記憶」會一併清空上述資料庫。
- **選字學習（POM）**：在英文節點上選過的大小寫變體／自訂形，之後同語境優先呈現。
```

第 6 節「已知限制」新增一條：

```markdown
6. 逐程式範圍以 bundle identifier 區分；同一個網頁 App 若以不同瀏覽器開啟，會被視為不同程式。
```

第 8.2 節「關鍵檔案」新增兩行：

```markdown
- 使用者學習資料庫：`Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/`、`LMInstantiator_LearningDBExtension.swift`
- 遞交時學習與上下文推導：`Packages/vChewing_Typewriter/.../InputHandler_UserLearning.swift`
```

- [ ] **Step 3: `.github/copilot-instructions.md`：修正 CSQLite3 敘述**

把該行中的「the `CSQLite3` dependency has been removed from `LangModelAssembly`」改為：

```
the factory-lexicon `CSQLite3` code path has been removed from `LangModelAssembly`; `CSQLite3Lib` is now used only by the `LearningDBKit` target (user-learning database) inside that package
```

- [ ] **Step 4: Commit**

```bash
git add algorithm.md Docs-MixedInput-EnglishLexicon-UserGuide.md .github/copilot-instructions.md
git commit -m "Docs // LearningDB: Document the SQLite user-learning database.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 11: 全量驗證與實機啟動

**Files:** 無新增；只執行與檢查。

- [ ] **Step 1: 三個套件的完整測試**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly 2>&1 | tail -8
```
Expected: 全部 PASS。

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter 2>&1 | tail -8
```
Expected: 全部 PASS。

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin 2>&1 | tail -8
```
Expected: 全部 PASS（此套件測試較慢；若因遠端 plugin 解析需要網路而失敗，記錄原因並改以下一步的 App 建置驗證）。

- [ ] **Step 2: 建置 App 並安裝到使用者的輸入法目錄**

Run:
```bash
swift package --allow-writing-to-package-directory bundle-apps -- --debug 2>&1 | tail -5
```
Expected: 產生 `Build/Products/Debug/vChewing.app`，無錯誤。

Run:
```bash
rm -rf ~/Library/Input\ Methods/vChewing.app && ditto Build/Products/Debug/vChewing.app ~/Library/Input\ Methods/vChewing.app && killall vChewing; echo installed
```
Expected: 印出 `installed`（`killall` 在輸入法未執行時回報找不到程序，屬正常）。

- [ ] **Step 3: 實機啟動後檢查**

切換到唯音輸入法，在任一文字框輸入 `iphone␠google␠` 後按 Enter，再輸入 `ji3ai␠`、按 ← 到「摸」上、↓ 選英文原文、Enter。然後執行：

Run:
```bash
ls -la ~/Library/Containers/org.atelierInmu.inputmethod.vChewing/Data/Library/Application\ Support/ | grep -i "user-learning\|interpretation-preference"
```
Expected: 看到 `vChewing_user-learning.sqlite`（及 `-wal`／`-shm`）；若先前存在舊 JSON，則看到 `.migrated`。

Run:
```bash
sqlite3 ~/Library/Containers/org.atelierInmu.inputmethod.vChewing/Data/Library/Application\ Support/vChewing_user-learning.sqlite "SELECT scope, word, typed_form, user_count FROM english_word_usage ORDER BY update_time DESC LIMIT 10; SELECT scope, keyseq, context, interpretation, count FROM interpretation_preference ORDER BY update_time DESC LIMIT 10;"
```
Expected: `english_word_usage` 有 `iphone`、`google`（全域與前景程式各一列）；`interpretation_preference` 有 `ai`／`我`／`english`。

Run:
```bash
ls -t ~/Library/Logs/DiagnosticReports/ 2>/dev/null | grep -i "^vChewing" | head -3
```
Expected: 沒有安裝時間之後新增的 `vChewing-*.ips`。

- [ ] **Step 4: 最終 git 狀態**

Run:
```bash
git status --short && git log --oneline -12
```
Expected: 工作樹乾淨（`spec/` 內只剩未追蹤的 `.md`），commit 全在本機。**不執行 `git push`。**
