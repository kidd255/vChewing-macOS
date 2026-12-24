# 中文長期選字學習（子專案 F）Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 讓手動選過的中文字詞與 ASUS 匯入的中文學習長期有效、且不論前文都生效，取代只活 6.8 天、容量 500 鍵的 POM 承載。

**Architecture:** `LearningDBKit` 新增 `chinese_phrase_usage` 表（schema v2）與「手動選字／只更新時間／查詢／匯入」API；`LMInstantiator` 在 `unigramsFor` 兩條查詢路徑把學過的字詞提升到該讀音所有候選的最高分之上；Typewriter 在送出時依節點的 `isExplicit` 記錄或更新時間；ASUS 匯入器改把中文學習寫進新表、不再寫 POM。

**Tech Stack:** Swift 6／SwiftPM、vendored SQLite（`Packages/CSQLite3Lib`）、Swift Testing、Homa 組字器。

**Spec:** `docs/superpowers/specs/2026-10-13-long-term-phrase-learning-design.md`

## Global Constraints

- 分支 `feat/user-learning-db`；**嚴禁 push**。不得 `git add -A`；不得加入 `spec/` 與 `.superpowers/`；不得開啟 `spec/*.db*`。
- Commit 訊息格式 `模組 // 子模組: 變更.`，結尾一律加 `Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>`（不論實作者是哪個模型）。
- 文件與註解只用 English 或 zh-Hant-TW（`zh-Hans.lproj` 的介面字串值除外）。
- `vChewing_LangModelAssembly` 中會載入／替換 `LMInstantiator` 靜態狀態（學習資料庫、外部詞庫、原廠辭典）的測試 suite 必須宣告 `@Suite(.serialized, .exclusiveLMGlobalState)`。
- 測試中修改的偏好與 session 狀態必須在結束時還原。
- 不得使用會 fatalError 的 `Bundle.module`。
- 精確數值：`UserLearningDatabase.currentSchemaVersion == 2`；表名 `chinese_phrase_usage`；索引 `idx_cpu_rank`；分數級距 `0.000114514`；範圍 `""`（全域）與前景程式 bundle identifier；遺忘沿用既有 `MaintenancePolicy`（閒置 20 天減半、每範圍 2,000 筆、每日至多一次）。
- 手動選字的次數規則：`新次數 = max(自身次數 + 1, 同讀音同範圍其他字詞的最高次數 + 1)`。
- 開關：跟隨 `fetchSuggestionsFromPerceptionOverrideModel`；磁帶（`isCassetteEnabled`）與逐字選字（`isSCPCEnabled`）時不學不套用；`com.apple.SecurityAgent` 內不學；Tab 輪替與 POM 自動套用不算手動選字；`.ofAbortion`（Esc）不學。
- POM 本身（壽命、容量、鍵形）不得修改。

## Review Focus

1. 一次候選窗選字會「鞏固」游標附近的其他節點；只有被選的那個節點可以算手動選字，否則「我」這類鄰字會被到處提升（Task 3：`test_IH_ChinesePhraseLearning_ConsolidatedNeighborsAreNotCounted`）。
2. 在 App B 選字讓全域翻轉後，App A 若有自己的紀錄仍須以自己的為準（Task 2：`testScope_AppRecordWinsOverLaterGlobalFlip`）。
3. 使用者過濾清單內的詞，不得因學習（包括隱藏層併入）而重新出現（Task 2：`testFilter_ExcludedPhraseNeverResurrects`、`testHiddenTier_LearnedHiddenPhraseJoinsAssemblyUnlessFiltered`）。
4. 學習生效後重新匯入，匯入器不得把「已被提升的詞」誤判為唯音預設首選（Task 4：第二次匯入 `chineseAlreadyDefault == 1`）。
5. 關掉選字記憶開關後，即使單元圖結果已在快取裡，也必須立刻停止提升（Task 2：`testSwitches_DisabledCassetteAndSCPCBlockPromotionAndRecording`）。

---

### Task 1: LearningDBKit — `chinese_phrase_usage` 表與長期選字 API

**Files:**
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/LearningRecordTypes.swift`
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase.swift`
- Create: `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase+ChinesePhrase.swift`
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase+Maintenance.swift`
- Test: `Packages/vChewing_LangModelAssembly/Tests/LearningDBKitTests/UserLearningDatabaseChinesePhraseTests.swift`（新檔）

**Interfaces:**
- Consumes: 既有 `UserLearningDatabase`（`queue`、`connection`、`uniqueScopes`、`setMetaLocked`、`log`、`maxCachedScopes`）。
- Produces:
  - `public struct ChinesePhraseUsage: Equatable, Sendable { scope: String; reading: String; value: String; userCount: Int; updateTime: Double }`
  - `public func recordChinesePhraseSelection(reading: String, value: String, scopes: [String], now: Double)`
  - `@discardableResult public func touchChinesePhraseUsage(reading: String, value: String, scopes: [String], now: Double) -> Bool`
  - `public func chinesePhraseUsages(reading: String, scope: String) -> [ChinesePhraseUsage]`（`userCount DESC, updateTime DESC`）
  - `@discardableResult public func importChinesePhraseUsages(_ records: [(reading: String, value: String, count: Int)], now: Double) -> Int`
  - `UserLearningDatabase.currentSchemaVersion == 2`

- [ ] **Step 1: Write the failing tests**

建立 `Packages/vChewing_LangModelAssembly/Tests/LearningDBKitTests/UserLearningDatabaseChinesePhraseTests.swift`：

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
  func testSchema_VersionTwoCreatesChinesePhraseTable() throws {
    let db = try UserLearningDatabase.inMemory()
    #expect(UserLearningDatabase.currentSchemaVersion == 2)
    #expect(try db.tableNames().contains("chinese_phrase_usage"))
    #expect(try db.metaValue("schema_version") == "2")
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
    #expect(try upgraded.metaValue("schema_version") == "2")
    #expect(try upgraded.tableNames().contains("chinese_phrase_usage"))
    #expect(upgraded.englishWordUsage(word: "claude", scope: "")?.userCount == 1)
    upgraded.recordChinesePhraseSelection(reading: Self.reading, value: "按鍵", scopes: [""], now: 2)
    upgraded.flush()
    #expect(try upgraded.rowCount(table: "chinese_phrase_usage") == 1)
  }

  // MARK: - 手動選字

  @Test
  func testSelection_MaxOfOwnPlusOneAndOthersPlusOne() throws {
    let db = try UserLearningDatabase.inMemory()
    db.recordChinesePhraseSelection(reading: Self.reading, value: "按鍵", scopes: [""], now: 10)
    #expect(db.chinesePhraseUsages(reading: Self.reading, scope: "").map(\.userCount) == [1])
    db.recordChinesePhraseSelection(reading: Self.reading, value: "按鍵", scopes: [""], now: 20)
    #expect(db.chinesePhraseUsages(reading: Self.reading, scope: "").first?.userCount == 2)
    // 選另一個詞：max(0 + 1, 2 + 1) = 3，立刻成為首選。
    db.recordChinesePhraseSelection(reading: Self.reading, value: "案件", scopes: [""], now: 30)
    var usages = db.chinesePhraseUsages(reading: Self.reading, scope: "")
    #expect(usages.map(\.value) == ["案件", "按鍵"])
    #expect(usages.map(\.userCount) == [3, 2])
    // 選回原詞：max(2 + 1, 3 + 1) = 4，立刻換回。
    db.recordChinesePhraseSelection(reading: Self.reading, value: "按鍵", scopes: [""], now: 40)
    usages = db.chinesePhraseUsages(reading: Self.reading, scope: "")
    #expect(usages.map(\.value) == ["按鍵", "案件"])
    #expect(usages.first?.userCount == 4)
    #expect(usages.first?.updateTime == 40)
    // 快取與 SQL 一致。
    db.flush()
    #expect(try db.rowCount(table: "chinese_phrase_usage") == 2)
  }

  @Test
  func testSelection_OverridesLargeImportedCountImmediately() throws {
    let db = try UserLearningDatabase.inMemory()
    db.importChinesePhraseUsages([(reading: Self.reading, value: "按鍵", count: 30)], now: 1)
    db.recordChinesePhraseSelection(reading: Self.reading, value: "案件", scopes: [""], now: 2)
    let usages = db.chinesePhraseUsages(reading: Self.reading, scope: "")
    #expect(usages.first?.value == "案件")
    #expect(usages.first?.userCount == 31)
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

  // MARK: - 維護與清除

  @Test
  func testMaintenance_HalvesDeletesAndPrunesChinesePhrases() throws {
    let policy = MaintenancePolicy(idleDaysBeforeHalving: 20, keepTopPerScope: 2, maintenanceInterval: 0)
    let db = try UserLearningDatabase.inMemory(policy: policy)
    db.importChinesePhraseUsages([
      (reading: "ㄅㄚ", value: "八", count: 1), // 閒置滿 20 天：1 / 2 = 0 → 刪除。
      (reading: "ㄆㄚ", value: "趴", count: 8), // 閒置滿 20 天：減半為 4。
    ], now: 0)
    db.importChinesePhraseUsages([
      (reading: "ㄇㄚ", value: "媽", count: 2), // 未滿 20 天，不減半。
      (reading: "ㄈㄚ", value: "發", count: 1),
    ], now: 19 * Self.day)
    db.decayAndPrune(now: 20 * Self.day)
    // 減半後：趴=4、媽=2、發=1；每範圍只留 2 筆 → 發被修剪。
    #expect(db.chinesePhraseUsages(reading: "ㄅㄚ", scope: "").isEmpty)
    #expect(db.chinesePhraseUsages(reading: "ㄆㄚ", scope: "").first?.userCount == 4)
    #expect(db.chinesePhraseUsages(reading: "ㄇㄚ", scope: "").first?.userCount == 2)
    #expect(db.chinesePhraseUsages(reading: "ㄈㄚ", scope: "").isEmpty)
    #expect(try db.rowCount(table: "chinese_phrase_usage") == 2)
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --package-path Packages/vChewing_LangModelAssembly --filter UserLearningDatabaseChinesePhraseTests`
Expected: 編譯失敗（`recordChinesePhraseSelection`、`chinesePhraseUsages` 等不存在）。

- [ ] **Step 3: Add `ChinesePhraseUsage` to `LearningRecordTypes.swift`**

在 `// MARK: - MaintenancePolicy` 之前插入：

```swift
// MARK: - ChinesePhraseUsage

/// `chinese_phrase_usage` 表的一列：某範圍內某讀音下某中文字詞的長期選字學習次數。
public struct ChinesePhraseUsage: Equatable, Sendable {
  // MARK: Lifecycle

  public init(scope: String, reading: String, value: String, userCount: Int, updateTime: Double) {
    self.scope = scope
    self.reading = reading
    self.value = value
    self.userCount = userCount
    self.updateTime = updateTime
  }

  // MARK: Public

  /// `""` 為全域；否則為前景程式的 bundle identifier。
  public let scope: String
  /// 以 `-` 串接的注音讀音，例如 `ㄢˋ-ㄐㄧㄢˋ`。
  public let reading: String
  /// 字詞本身（簡繁各自為一筆；寫法相同者共用）。
  public let value: String
  public let userCount: Int
  /// Unix 秒。
  public let updateTime: Double
}

```

- [ ] **Step 4: Update `UserLearningDatabase.swift`**

1. 類別註解第一行 `/// 使用者學習資料庫：英文詞使用計數與解讀偏好，皆分「全域」與「逐程式」兩種範圍。` 改為：

```swift
/// 使用者學習資料庫：英文詞使用計數、解讀偏好與中文長期選字學習，皆分「全域」與「逐程式」兩種範圍。
```

2. `public static let currentSchemaVersion = 1` 改為 `public static let currentSchemaVersion = 2`。

3. `clearAll()` 的整個函式改為：

```swift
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
```

4. `schemaSQL` 在 `ON interpretation_preference (keyseq, context, scope, count DESC, update_time DESC);` 這一行之後、結尾 `"""` 之前加上：

```swift
  CREATE TABLE IF NOT EXISTS chinese_phrase_usage (
    scope       TEXT    NOT NULL,
    reading     TEXT    NOT NULL,
    value       TEXT    NOT NULL,
    user_count  INTEGER NOT NULL,
    update_time REAL    NOT NULL,
    PRIMARY KEY (scope, reading, value)
  );
  CREATE INDEX IF NOT EXISTS idx_cpu_rank
    ON chinese_phrase_usage (scope, reading, user_count DESC, update_time DESC);
```

5. `var interpretationScopeOrder: [String] = []` 之後加上：

```swift
  /// scope → reading → records（中文長期選字學習）。
  var chinesePhraseCache: [String: [String: [ChinesePhraseUsage]]] = ["": [:]]
  var chinesePhraseScopeOrder: [String] = []
```

6. `rowCount(table:)` 的 precondition 清單改為：

```swift
      ["schema_meta", "english_word_usage", "interpretation_preference", "chinese_phrase_usage"].contains(table),
```

7. `bootstrapSchemaLocked()` 的 `switch storedVersion` 與其後兩行載入改為：

```swift
    switch storedVersion {
    case nil:
      try setMetaLocked("schema_version", "\(Self.currentSchemaVersion)")
      try setMetaLocked("last_maintenance", "0")
    case let version? where version > Self.currentSchemaVersion:
      throw LearningDBError.unsupportedSchemaVersion(version)
    case let version? where version < Self.currentSchemaVersion:
      // v1 → v2：新表已由上面的 CREATE TABLE IF NOT EXISTS 建立，既有資料不動。
      try setMetaLocked("schema_version", "\(Self.currentSchemaVersion)")
    default:
      break
    }
    try loadEnglishScopeLocked("")
    try loadInterpretationScopeLocked("")
    try loadChinesePhraseScopeLocked("")
```

- [ ] **Step 5: Create `UserLearningDatabase+ChinesePhrase.swift`**

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - chinese_phrase_usage（中文長期選字學習）

extension UserLearningDatabase {
  // MARK: Public

  /// 記錄一次手動選字：對給定範圍各自把該字詞的次數設為
  /// `max(自身次數 + 1, 同讀音其他字詞的最高次數 + 1)` 並更新時間，
  /// 保證選了立刻成為該讀音的首選、選回原詞也立刻換回。
  public func recordChinesePhraseSelection(reading: String, value: String, scopes: [String], now: Double) {
    guard !reading.isEmpty, !value.isEmpty else { return }
    let targets = Self.uniqueScopes(scopes)
    queue.sync {
      for scope in targets {
        ensureChinesePhraseScopeLoadedLocked(scope)
        var records = chinesePhraseCache[scope]?[reading] ?? []
        let existingIndex = records.firstIndex { $0.value == value }
        let ownCount = existingIndex.map { records[$0].userCount } ?? 0
        let othersMax = records.lazy.filter { $0.value != value }.map(\.userCount).max() ?? 0
        let updated = ChinesePhraseUsage(
          scope: scope,
          reading: reading,
          value: value,
          userCount: Swift.max(ownCount + 1, othersMax + 1),
          updateTime: now
        )
        if let existingIndex {
          records[existingIndex] = updated
        } else {
          records.append(updated)
        }
        chinesePhraseCache[scope, default: [:]][reading] = records
        // 在同一個 sync 區塊內提交非同步寫入，確保寫入順序與快取更新順序一致。
        queue.async { [self] in
          do {
            try writeChinesePhraseLocked(updated)
          } catch {
            Self.log("chinese phrase write failed for scope \(updated.scope): \(error)")
          }
        }
      }
    }
  }

  /// 已有紀錄的範圍只更新時間（次數不變）；沒有紀錄的範圍不新增。
  /// - Returns: 是否至少更新了一個範圍。
  @discardableResult
  public func touchChinesePhraseUsage(reading: String, value: String, scopes: [String], now: Double) -> Bool {
    guard !reading.isEmpty, !value.isEmpty else { return false }
    let targets = Self.uniqueScopes(scopes)
    return queue.sync {
      var touched = false
      for scope in targets {
        ensureChinesePhraseScopeLoadedLocked(scope)
        guard var records = chinesePhraseCache[scope]?[reading],
              let index = records.firstIndex(where: { $0.value == value })
        else { continue }
        let updated = ChinesePhraseUsage(
          scope: scope,
          reading: reading,
          value: value,
          userCount: records[index].userCount,
          updateTime: now
        )
        records[index] = updated
        chinesePhraseCache[scope, default: [:]][reading] = records
        touched = true
        queue.async { [self] in
          do {
            try writeChinesePhraseLocked(updated)
          } catch {
            Self.log("chinese phrase touch failed for scope \(updated.scope): \(error)")
          }
        }
      }
      return touched
    }
  }

  /// 某範圍內某讀音的全部紀錄，依 `userCount DESC, updateTime DESC` 排序。
  public func chinesePhraseUsages(reading: String, scope: String) -> [ChinesePhraseUsage] {
    queue.sync {
      ensureChinesePhraseScopeLoadedLocked(scope)
      return (chinesePhraseCache[scope]?[reading] ?? []).sorted {
        if $0.userCount != $1.userCount { return $0.userCount > $1.userCount }
        return $0.updateTime > $1.updateTime
      }
    }
  }

  /// 批次匯入到全域範圍：不存在則插入；存在則次數取 MAX，時間一律更新為 `now`。
  /// 同步執行並包在單一交易內；空讀音、空字詞或非正次數忽略。
  /// - Returns: 實際新增或提高次數的筆數；交易失敗時為 0（快取會重新自 SQL 載入）。
  @discardableResult
  public func importChinesePhraseUsages(
    _ records: [(reading: String, value: String, count: Int)],
    now: Double
  ) -> Int {
    queue.sync {
      ensureChinesePhraseScopeLoadedLocked("")
      var changed = 0
      do {
        try connection.exec("BEGIN;")
        for record in records {
          guard !record.reading.isEmpty, !record.value.isEmpty, record.count > 0 else { continue }
          var existing = chinesePhraseCache[""]?[record.reading] ?? []
          let index = existing.firstIndex { $0.value == record.value }
          let previousCount = index.map { existing[$0].userCount } ?? 0
          let merged = ChinesePhraseUsage(
            scope: "",
            reading: record.reading,
            value: record.value,
            userCount: Swift.max(previousCount, record.count),
            updateTime: now
          )
          try writeChinesePhraseLocked(merged)
          if let index {
            existing[index] = merged
          } else {
            existing.append(merged)
          }
          chinesePhraseCache["", default: [:]][record.reading] = existing
          if index == nil || record.count > previousCount { changed += 1 }
        }
        try connection.exec("COMMIT;")
      } catch {
        try? connection.exec("ROLLBACK;")
        Self.log("chinese phrase import failed: \(error)")
        // 交易已回滾：重新載入全域快取，讓快取與 SQL 一致。
        try? loadChinesePhraseScopeLocked("")
        return 0
      }
      return changed
    }
  }

  // MARK: Internal

  /// 自 SQL 載入某範圍到快取（覆蓋）。
  func loadChinesePhraseScopeLocked(_ scope: String) throws {
    let statement = try connection.prepare(
      "SELECT reading, value, user_count, update_time FROM chinese_phrase_usage WHERE scope = ?1;"
    )
    statement.bind(1, scope)
    var loaded: [String: [ChinesePhraseUsage]] = [:]
    while try statement.step() {
      let usage = ChinesePhraseUsage(
        scope: scope,
        reading: statement.columnText(0),
        value: statement.columnText(1),
        userCount: statement.columnInt(2),
        updateTime: statement.columnDouble(3)
      )
      loaded[usage.reading, default: []].append(usage)
    }
    chinesePhraseCache[scope] = loaded
    noteChinesePhraseScopeCachedLocked(scope)
  }

  /// 重新載入所有已快取的範圍（維護後使用）。
  func reloadChinesePhraseCachesLocked() throws {
    let scopes = [""] + chinesePhraseScopeOrder
    chinesePhraseScopeOrder = []
    for scope in scopes {
      try loadChinesePhraseScopeLocked(scope)
    }
  }

  // MARK: Private

  private func ensureChinesePhraseScopeLoadedLocked(_ scope: String) {
    guard chinesePhraseCache[scope] == nil else { return }
    do {
      try loadChinesePhraseScopeLocked(scope)
    } catch {
      Self.log("failed loading chinese phrase scope \(scope): \(error)")
      chinesePhraseCache[scope] = [:]
      noteChinesePhraseScopeCachedLocked(scope)
    }
  }

  /// 把非全域 scope 登記到先進先出淘汰序列（重複登記無效），超過上限時淘汰最舊者。
  private func noteChinesePhraseScopeCachedLocked(_ scope: String) {
    guard !scope.isEmpty, !chinesePhraseScopeOrder.contains(scope) else { return }
    chinesePhraseScopeOrder.append(scope)
    while chinesePhraseScopeOrder.count > Self.maxCachedScopes {
      let evicted = chinesePhraseScopeOrder.removeFirst()
      chinesePhraseCache.removeValue(forKey: evicted)
    }
  }

  /// 以快取算好的絕對值寫入（次數與時間皆以 `usage` 為準）。
  private func writeChinesePhraseLocked(_ usage: ChinesePhraseUsage) throws {
    let statement = try connection.prepare(
      """
      INSERT INTO chinese_phrase_usage (scope, reading, value, user_count, update_time)
      VALUES (?1, ?2, ?3, ?4, ?5)
      ON CONFLICT (scope, reading, value) DO UPDATE SET
        user_count = excluded.user_count,
        update_time = excluded.update_time;
      """
    )
    statement.bind(1, usage.scope)
    statement.bind(2, usage.reading)
    statement.bind(3, usage.value)
    statement.bind(4, usage.userCount)
    statement.bind(5, usage.updateTime)
    try statement.run()
  }
}
```

- [ ] **Step 6: Extend maintenance to the new table**

在 `UserLearningDatabase+Maintenance.swift`：

1. `maintainedTables` 改為：

```swift
  private static let maintainedTables: [(table: String, countColumn: String)] = [
    ("english_word_usage", "user_count"),
    ("interpretation_preference", "count"),
    ("chinese_phrase_usage", "user_count"),
  ]
```

2. Phase 2 的 `do` 區塊改為：

```swift
    do {
      try reloadEnglishCachesLocked()
      try reloadInterpretationCachesLocked()
      try reloadChinesePhraseCachesLocked()
    } catch {
      Self.log("decayAndPrune committed but cache reload failed: \(error); caches dropped for lazy reload.")
      englishCache.removeAll()
      englishScopeOrder.removeAll()
      interpretationCache.removeAll()
      interpretationScopeOrder.removeAll()
      chinesePhraseCache.removeAll()
      chinesePhraseScopeOrder.removeAll()
    }
```

- [ ] **Step 7: Run tests to verify they pass**

Run: `swift test --package-path Packages/vChewing_LangModelAssembly --filter UserLearningDatabase`
Expected: `UserLearningDatabaseTests` 與 `UserLearningDatabaseChinesePhraseTests` 全部通過。

- [ ] **Step 8: Commit**

```bash
git add Packages/vChewing_LangModelAssembly/Sources/LearningDBKit Packages/vChewing_LangModelAssembly/Tests/LearningDBKitTests/UserLearningDatabaseChinesePhraseTests.swift
git commit -m "LearningDBKit // ChinesePhrase: Add the chinese_phrase_usage table and long-term selection API (schema v2)." -m "Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 2: LMInstantiator — 分數提升、facade 與快取失效

**Files:**
- Create: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_ChinesePhraseLearningExtension.swift`
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator.swift`（`Config`、`syncPrefs()`、兩處快取指紋、兩處排序前呼叫）
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_LearningDBExtension.swift`
- Test: `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMChinesePhraseLearningTests.swift`（新檔）

**Interfaces:**
- Consumes（Task 1）：`ChinesePhraseUsage`、`recordChinesePhraseSelection(reading:value:scopes:now:)`、`touchChinesePhraseUsage(reading:value:scopes:now:) -> Bool`、`chinesePhraseUsages(reading:scope:)`、`importChinesePhraseUsages(_:now:) -> Int`。既有：`Self.learningDB`、`Self.learningScopes(for:)`、`Self.isEligibleEnglishWordKey(_:)`、`hiddenExternalUnigramsFor(keyArray:)`、`setOptions(handler:)`。
- Produces（Task 3、4 使用）：
  - `LMInstantiator.Config.isChinesePhraseLearningEnabled: Bool`（`syncPrefs()` 依 `fetchSuggestionsFromPerceptionOverrideModel` 設定）
  - `public struct LMInstantiator.ChinesePhraseUsageImport: Sendable { init(keyArray: [String], value: String, userCount: Int) }`
  - `public static func isLearnableChinesePhrase(keyArray: [String], value: String) -> Bool`
  - `public func memorizeChinesePhraseSelection(keyArray: [String], value: String)`
  - `public func touchChinesePhraseUsage(keyArray: [String], value: String)`
  - `@discardableResult public func importChinesePhraseUsages(_ rows: [ChinesePhraseUsageImport]) -> Int`
  - `public func withChinesePhraseLearningSuspended<T>(_ body: () throws -> T) rethrows -> T`
  - `nonisolated static let mtxChinesePhraseLearningGeneration: NSMutex<Int>`（internal）

- [ ] **Step 1: Write the failing tests**

建立 `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMChinesePhraseLearningTests.swift`：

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

/// 中文長期選字學習與 LMInstantiator 的整合測試：分數提升、範圍優先、過濾清單、
/// 隱藏層併入、開關與快取失效、匯入與暫停。
@Suite(.serialized, .exclusiveLMGlobalState)
struct LMChinesePhraseLearningTests {
  private static let anJian = ["ㄢˋ", "ㄐㄧㄢˋ"]

  /// 建立啟用長期學習的 LMI，並以暫時資料補上 案件／按鍵／暗箭。
  private func makeInstance(appScope: String) -> LMAssembly.LMInstantiator {
    let instance = LMAssembly.LMInstantiator().setOptions {
      $0.isChinesePhraseLearningEnabled = true
      $0.currentAppScope = appScope
    }
    for (value, score) in [("案件", -4.624), ("按鍵", -5.174), ("暗箭", -5.611)] {
      instance.insertTemporaryData(
        unigram: .init(keyArray: Self.anJian, value: value, score: score),
        isFiltering: false
      )
    }
    return instance
  }

  private func values(_ instance: LMAssembly.LMInstantiator, _ keyArray: [String]) -> [String] {
    instance.unigramsFor(keyArray: keyArray).map(\.current)
  }

  private func score(_ instance: LMAssembly.LMInstantiator, of value: String) -> Double? {
    instance.unigramsFor(keyArray: Self.anJian).first { $0.current == value }?.probability
  }

  @Test
  func testPromotion_SelectedPhraseLeadsAndOrderFollowsCounts() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    #expect(values(instance, Self.anJian) == ["案件", "按鍵", "暗箭"]) // 未學習：依原分數（同時寫入快取）。
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    #expect(values(instance, Self.anJian) == ["按鍵", "案件", "暗箭"])
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "暗箭")
    // 暗箭 = max(0 + 1, 1 + 1) = 2 → 首選；按鍵（1）次之；未學習的案件最後。
    #expect(values(instance, Self.anJian) == ["暗箭", "按鍵", "案件"])
    let grams = instance.unigramsFor(keyArray: Self.anJian)
    #expect(grams[0].probability > grams[1].probability)
    #expect(grams[1].probability > -4.624) // 學過者都高於原本的最高分。
  }

  /// 規格 §6.2：最高分為 0（例如使用者片語）時，提升後的分數會略大於 0，仍須排第一。
  @Test
  func testPromotion_ScoreAboveZeroTopStillRanksFirst() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isChinesePhraseLearningEnabled = true }
    instance.insertTemporaryData(unigram: .init(keyArray: Self.anJian, value: "案件", score: 0), isFiltering: false)
    instance.insertTemporaryData(unigram: .init(keyArray: Self.anJian, value: "按鍵", score: -5), isFiltering: false)
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    let grams = instance.unigramsFor(keyArray: Self.anJian)
    #expect(grams.first?.current == "按鍵")
    #expect(abs((grams.first?.probability ?? 0) - 0.000114514) < 1e-12)
  }

  /// 前綴部分比對帶回的較長讀音條目不受提升。
  @Test
  func testPromotion_OnlyExactKeyArrayEntriesAreLifted() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    instance.insertTemporaryData(
      unigram: .init(keyArray: ["ㄢˋ", "ㄐㄧㄢˋ", "ㄆㄢˊ"], value: "按鍵盤", score: -6),
      isFiltering: false
    )
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    let grams = instance.unigramsFor(keyArray: Self.anJian, partiallyMatch: true)
    #expect(grams.first?.current == "按鍵")
    let deeper = try #require(grams.first { $0.current == "按鍵盤" })
    #expect(deeper.probability == -6)
  }

  /// Review Focus：在 A 選過「按鍵」後，於 B 選「案件」讓全域翻轉；A 仍以自己的紀錄為準。
  @Test
  func testScope_AppRecordWinsOverLaterGlobalFlip() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "com.example.a")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    instance.setOptions { $0.currentAppScope = "com.example.b" }
    #expect(values(instance, Self.anJian).first == "按鍵") // B 沒有紀錄 → 用全域。
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "案件")
    #expect(values(instance, Self.anJian).first == "案件")
    instance.setOptions { $0.currentAppScope = "com.example.a" }
    #expect(values(instance, Self.anJian).first == "按鍵") // A 有自己的紀錄。
    instance.setOptions { $0.currentAppScope = "com.example.c" }
    #expect(values(instance, Self.anJian).first == "案件") // C 沒有紀錄 → 全域已翻轉。
  }

  /// Review Focus：使用者排除的詞即使學過也不得出現。
  @Test
  func testFilter_ExcludedPhraseNeverResurrects() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    instance.insertTemporaryData(unigram: .init(keyArray: Self.anJian, value: "按鍵", score: 0), isFiltering: true)
    #expect(!values(instance, Self.anJian).contains("按鍵"))
    #expect(values(instance, Self.anJian).first == "案件")
  }

  /// F-9：只存在於外部詞庫隱藏層的學過字詞併入組字；但過濾清單仍優先（Review Focus）。
  @Test
  func testHiddenTier_LearnedHiddenPhraseJoinsAssemblyUnlessFiltered() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("ChinesePhraseLearning-\(UUID().uuidString).sqlite")
    try LMAssembly.LMExternalLexicon.Writer.write(
      to: url.path,
      mode: "imeModeCHT",
      source: "synthetic fixture",
      converterVersion: "test",
      zhuyin: [
        (readingKey: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", value: "自定義", score: -4.0, tier: .main),
        (readingKey: "ㄗˋ-ㄉㄧㄥˋ-ㄧˋ", value: "自訂議", score: -7.5, tier: .hidden),
      ],
      english: []
    )
    defer {
      try? FileManager.default.removeItem(at: url)
      LMAssembly.LMInstantiator.unloadExternalLexicon()
      LMAssembly.LMInstantiator.closeLearningDatabase()
    }
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(path: url.path, expectedMode: "imeModeCHT"))
    let keyArray = ["ㄗˋ", "ㄉㄧㄥˋ", "ㄧˋ"]
    let instance = LMAssembly.LMInstantiator().setOptions {
      $0.isExternalLexiconEnabled = true
      $0.isChinesePhraseLearningEnabled = true
    }
    #expect(!values(instance, keyArray).contains("自訂議"))
    instance.memorizeChinesePhraseSelection(keyArray: keyArray, value: "自訂議")
    #expect(values(instance, keyArray).first == "自訂議")
    instance.insertTemporaryData(unigram: .init(keyArray: keyArray, value: "自訂議", score: 0), isFiltering: true)
    #expect(!values(instance, keyArray).contains("自訂議"))
  }

  /// Review Focus：關閉開關後即使結果已快取也立刻停止提升；磁帶與逐字選字模式也不提升。
  @Test
  func testSwitches_DisabledCassetteAndSCPCBlockPromotionAndRecording() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    #expect(values(instance, Self.anJian).first == "按鍵") // 提升後的結果已進快取。
    instance.setOptions { $0.isChinesePhraseLearningEnabled = false }
    #expect(values(instance, Self.anJian).first == "案件")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "暗箭") // 關閉時不記錄。
    let reading = Self.anJian.joined(separator: "-")
    #expect(LMAssembly.LMInstantiator.learningDB?.chinesePhraseUsages(reading: reading, scope: "").map(\.value) == ["按鍵"])
    instance.setOptions {
      $0.isChinesePhraseLearningEnabled = true
      $0.isSCPCEnabled = true
    }
    #expect(score(instance, of: "按鍵") == -5.174)
    instance.setOptions {
      $0.isSCPCEnabled = false
      $0.isCassetteEnabled = true
    }
    #expect(score(instance, of: "按鍵") == -5.174)
  }

  @Test
  func testFacade_IneligiblePhrasesAreIgnored() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    instance.memorizeChinesePhraseSelection(keyArray: ["_punctuation_<"], value: "，") // 標點
    instance.memorizeChinesePhraseSelection(keyArray: ["call"], value: "call") // 英文 key
    instance.memorizeChinesePhraseSelection(keyArray: ["ㄢˋ"], value: "ㄢˋ") // 注音文：字數不符
    instance.memorizeChinesePhraseSelection(keyArray: ["ㄢ"], value: "ㄢ") // 注音文：字詞等於讀音
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按") // 字數與讀音數不符
    #expect(try LMAssembly.LMInstantiator.learningDB?.rowCount(table: "chinese_phrase_usage") == 0)
  }

  @Test
  func testImport_MergesIntoGlobalAndSkipsIneligibleRows() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    #expect(values(instance, Self.anJian).first == "案件")
    let rows: [LMAssembly.LMInstantiator.ChinesePhraseUsageImport] = [
      .init(keyArray: Self.anJian, value: "按鍵", userCount: 30),
      .init(keyArray: ["call"], value: "call", userCount: 3),
      .init(keyArray: Self.anJian, value: "暗箭", userCount: 0),
    ]
    #expect(instance.importChinesePhraseUsages(rows) == 1)
    #expect(values(instance, Self.anJian).first == "按鍵") // 匯入後快取失效、立即提升。
    #expect(instance.importChinesePhraseUsages(rows) == 0) // 重複匯入不提高。
    let reading = Self.anJian.joined(separator: "-")
    #expect(LMAssembly.LMInstantiator.learningDB?.chinesePhraseUsages(reading: reading, scope: "").first?.userCount == 30)
  }

  @Test
  func testSuspend_ReturnsRawOrderAndRestoresSetting() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    let raw = instance.withChinesePhraseLearningSuspended { values(instance, Self.anJian).first }
    #expect(raw == "案件")
    #expect(instance.config.isChinesePhraseLearningEnabled)
    #expect(values(instance, Self.anJian).first == "按鍵")
    struct Boom: Error {}
    #expect(throws: Boom.self) {
      try instance.withChinesePhraseLearningSuspended { () throws -> Void in throw Boom() }
    }
    #expect(instance.config.isChinesePhraseLearningEnabled)
  }

  @Test
  func testClearLearningData_RemovesPromotion() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance(appScope: "")
    instance.memorizeChinesePhraseSelection(keyArray: Self.anJian, value: "按鍵")
    #expect(values(instance, Self.anJian).first == "按鍵")
    LMAssembly.LMInstantiator.clearLearningData()
    #expect(values(instance, Self.anJian).first == "案件")
  }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --package-path Packages/vChewing_LangModelAssembly --filter LMChinesePhraseLearningTests`
Expected: 編譯失敗（`isChinesePhraseLearningEnabled`、`memorizeChinesePhraseSelection` 等不存在）。

- [ ] **Step 3: Create `LMInstantiator_ChinesePhraseLearningExtension.swift`**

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

// MARK: - 中文長期選字學習（子專案 F）

/// 手動選過的中文字詞以 `chinese_phrase_usage` 長期記住（全域＋逐程式範圍），並在單元圖查詢時
/// 提升到該讀音所有候選的最高分之上。資料庫與英文詞學習共用（見
/// `LMInstantiator_LearningDBExtension.swift`）；未開啟時一切退化為 no-op。
extension LMAssembly.LMInstantiator {
  // MARK: Public

  /// 批次匯入用的中文長期學習列。
  public struct ChinesePhraseUsageImport: Sendable {
    public init(keyArray: [String], value: String, userCount: Int) {
      self.keyArray = keyArray
      self.value = value
      self.userCount = userCount
    }

    public let keyArray: [String]
    public let value: String
    public let userCount: Int
  }

  /// 可學習的中文字詞：讀音非空、皆非底線開頭（標點等）、非英文 key、非空白，
  /// 字數與讀音數相同，且字詞不等於讀音本身（注音文）。
  public static func isLearnableChinesePhrase(keyArray: [String], value: String) -> Bool {
    guard isLearnableChineseKeyArray(keyArray), keyArray.count == value.count else { return false }
    return value != keyArray.joined()
  }

  /// 記錄一次手動選字（全域＋目前 app 範圍）：次數設為 `max(自身＋1, 同讀音其他最高＋1)`。
  public func memorizeChinesePhraseSelection(keyArray: [String], value: String) {
    guard isChinesePhraseLearningActive, let db = Self.learningDB else { return }
    guard Self.isLearnableChinesePhrase(keyArray: keyArray, value: value) else { return }
    let now = Date().timeIntervalSince1970
    db.recordChinesePhraseSelection(
      reading: keyArray.joined(separator: "-"),
      value: value,
      scopes: Self.learningScopes(for: config.currentAppScope),
      now: now
    )
    db.performMaintenanceIfDue(now: now)
    Self.mtxChinesePhraseLearningGeneration.value &+= 1
  }

  /// 已學過的字詞在未手動選的情況下被送出時，只更新使用時間，讓常用詞不被當成閒置。
  public func touchChinesePhraseUsage(keyArray: [String], value: String) {
    guard isChinesePhraseLearningActive, let db = Self.learningDB else { return }
    guard Self.isLearnableChinesePhrase(keyArray: keyArray, value: value) else { return }
    let touched = db.touchChinesePhraseUsage(
      reading: keyArray.joined(separator: "-"),
      value: value,
      scopes: Self.learningScopes(for: config.currentAppScope),
      now: Date().timeIntervalSince1970
    )
    // 更新時間會改變同次數者的先後，故仍須讓單元圖快取失效。
    if touched { Self.mtxChinesePhraseLearningGeneration.value &+= 1 }
  }

  /// 批次匯入到全域範圍（次數取 MAX，時間為匯入當下）。不受偏好開關影響，只需資料庫已開啟。
  /// - Returns: 實際新增或提高次數的筆數。
  @discardableResult
  public func importChinesePhraseUsages(_ rows: [ChinesePhraseUsageImport]) -> Int {
    guard let db = Self.learningDB else { return 0 }
    let records: [(reading: String, value: String, count: Int)] = rows.compactMap { row in
      guard row.userCount > 0,
            Self.isLearnableChinesePhrase(keyArray: row.keyArray, value: row.value)
      else { return nil }
      return (reading: row.keyArray.joined(separator: "-"), value: row.value, count: row.userCount)
    }
    guard !records.isEmpty else { return 0 }
    let changed = db.importChinesePhraseUsages(records, now: Date().timeIntervalSince1970)
    Self.mtxChinesePhraseLearningGeneration.value &+= 1
    return changed
  }

  /// 暫時停用分數提升與記錄來執行 `body`（匯入器判斷原始預設首選時使用），結束後恢復原設定。
  public func withChinesePhraseLearningSuspended<T>(_ body: () throws -> T) rethrows -> T {
    let original = config.isChinesePhraseLearningEnabled
    setOptions { $0.isChinesePhraseLearningEnabled = false }
    defer { setOptions { $0.isChinesePhraseLearningEnabled = original } }
    return try body()
  }

  // MARK: Internal

  /// 中文長期學習世代計數器：任何記錄、更新時間、匯入、清除、開關資料庫時遞增，
  /// 供 `unigramsFor` 兩條查詢路徑的 LRU 快取指紋使用。
  nonisolated static let mtxChinesePhraseLearningGeneration: NSMutex<Int> = .init(0)

  /// 分數提升的級距（與使用者片語單字加成所用者相同）。
  static let chinesePhraseLearningScoreStep: Double = 0.000114514

  /// 開關開啟、且不在磁帶或逐字選字模式。
  var isChinesePhraseLearningActive: Bool {
    config.isChinesePhraseLearningEnabled && !config.isCassetteEnabled && !config.isSCPCEnabled
  }

  /// 讀音層面的可學習判斷：非空、每個讀音非空、非底線開頭、非空白、非英文 key。
  static func isLearnableChineseKeyArray(_ keyArray: [String]) -> Bool {
    guard !keyArray.isEmpty else { return false }
    return keyArray.allSatisfy { key in
      guard !key.isEmpty, !key.hasPrefix("_"), key != " " else { return false }
      return !isEligibleEnglishWordKey(key)
    }
  }

  /// 依學習紀錄把學過的字詞提升到本讀音所有候選的最高分之上（規格 F-6、F-8、F-9）。
  /// 呼叫端為 `unigramsFor` 的兩條查詢路徑，時機在 `consolidate(filter:)` 之後、排序之前。
  /// - Parameters:
  ///   - grams: 已去重、已套用過濾清單的查詢結果；就地修改。
  ///   - keyArray: 本次查詢的讀音陣列；只有 `keyArray` 完全相同的條目會被提升。
  ///   - filteredValues: 使用者過濾清單內的值；學過也不得復活。
  func applyChinesePhraseLearning(
    to grams: inout [Homa.Gram],
    keyArray: [String],
    filteredValues: Set<String>
  ) {
    guard isChinesePhraseLearningActive, let db = Self.learningDB else { return }
    guard Self.isLearnableChineseKeyArray(keyArray) else { return }
    let reading = keyArray.joined(separator: "-")
    var usages: [ChinesePhraseUsage] = []
    if !config.currentAppScope.isEmpty {
      usages = db.chinesePhraseUsages(reading: reading, scope: config.currentAppScope)
    }
    if usages.isEmpty {
      usages = db.chinesePhraseUsages(reading: reading, scope: "")
    }
    usages.removeAll { filteredValues.contains($0.value) }
    guard !usages.isEmpty else { return }
    // F-9：只存在於外部詞庫隱藏層的學過字詞，併入結果。
    var presentValues = Set(grams.lazy.filter { $0.keyArray == keyArray }.map(\.current))
    let missingValues = Set(usages.map(\.value)).subtracting(presentValues)
    if !missingValues.isEmpty {
      let pulled = hiddenExternalUnigramsFor(keyArray: keyArray).filter { missingValues.contains($0.current) }
      grams.append(contentsOf: pulled)
      presentValues.formUnion(pulled.map(\.current))
    }
    let ranked = usages.filter { presentValues.contains($0.value) }
    guard !ranked.isEmpty, let top = grams.lazy.map(\.probability).max() else { return }
    let liftedScores: [String: Double] = Dictionary(
      uniqueKeysWithValues: ranked.enumerated().map { rank, usage in
        (usage.value, top + Self.chinesePhraseLearningScoreStep * Double(ranked.count - rank))
      }
    )
    grams = grams.map { gram in
      guard gram.keyArray == keyArray, let lifted = liftedScores[gram.current] else { return gram }
      return Homa.Gram(keyArray: gram.keyArray, value: gram.current, score: lifted)
    }
  }
}
```

- [ ] **Step 4: Wire the extension into `LMInstantiator.swift`**

1. `Config` 裡 `public var currentAppScope: String = ""` 之後加上：

```swift

      /// 是否啟用中文長期選字學習（記錄與分數提升）。由 `syncPrefs()` 依「在敲字時自動套用
      /// 來自漸退記憶模組的建議」注入；磁帶與逐字選字模式另有守門（見
      /// `LMInstantiator_ChinesePhraseLearningExtension.swift`）。
      public var isChinesePhraseLearningEnabled = false
```

2. `syncPrefs()` 裡 `config.isExternalLexiconEnabled = prefs.externalLexiconEnabled` 之後加上：

```swift
      config.isChinesePhraseLearningEnabled = prefs.fetchSuggestionsFromPerceptionOverrideModel
```

3. 兩條查詢路徑（快速路徑約第 674 行、`unigramsForWithAlternatives` 約第 1122 行）的指紋片段完全相同，兩處都改（可用 replace-all）：

舊：
```swift
      hasher.combine(Self.mtxExternalLexiconGeneration.value)
      let fingerprint = hasher.finalize()
```
新：
```swift
      hasher.combine(Self.mtxExternalLexiconGeneration.value)
      hasher.combine(Self.mtxChinesePhraseLearningGeneration.value)
      let fingerprint = hasher.finalize()
```

4. 兩條查詢路徑的排序前片段也完全相同，兩處都改（可用 replace-all）：

舊：
```swift
      rawAllUnigrams.consolidate(filter: dataAsFilter)
      rawAllUnigrams.sort { $0.probability > $1.probability }
```
新：
```swift
      rawAllUnigrams.consolidate(filter: dataAsFilter)
      applyChinesePhraseLearning(to: &rawAllUnigrams, keyArray: flatKeyArray, filteredValues: dataAsFilter)
      rawAllUnigrams.sort { $0.probability > $1.probability }
```

- [ ] **Step 5: Bump the Chinese generation wherever the database is opened, closed or cleared**

`LMInstantiator_LearningDBExtension.swift` 中，`openLearningDatabase(at:migratingLegacyPreferencesFrom:)`、`useInMemoryLearningDatabase()`、`closeLearningDatabase()`、`clearLearningData()` 各有一行完全相同的 `    mtxRuntimeEnglishGeneration.value &+= 1`（4 個空白縮排、無 `Self.` 前綴）。四處都改（可用 replace-all）為：

```swift
    mtxRuntimeEnglishGeneration.value &+= 1
    mtxChinesePhraseLearningGeneration.value &+= 1
```

並把 `clearLearningData()` 的註解改為：

```swift
  /// 清除所有學習資料（英文詞計數、解讀偏好、中文長期選字學習）。供「清除臨時記憶語彙資料」選單動作呼叫。
```

- [ ] **Step 6: Run the new tests, then the whole package**

Run: `swift test --package-path Packages/vChewing_LangModelAssembly --filter LMChinesePhraseLearningTests`
Expected: 全部通過。

Run: `swift test --package-path Packages/vChewing_LangModelAssembly`
Expected: 全部通過（含既有 POM、英文詞、外部詞庫 suite）。

- [ ] **Step 7: Commit**

```bash
git add Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator.swift Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_ChinesePhraseLearningExtension.swift Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_LearningDBExtension.swift Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMChinesePhraseLearningTests.swift
git commit -m "LangModelAssembly // LMInstantiator: Lift learned Chinese phrases above the reading's top score." -m "Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 3: Typewriter — 送出時記錄手動選字

**Files:**
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_UserLearning.swift`
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/Session/SessionCoreProtocol.swift`
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_CoreProtocol.swift`（`commitOverflownComposition`）
- Modify: `Docs-MixedInput-EnglishLexicon-UserGuide.md`（第 5 節）、`algorithm.md`（學習相關條目）
- Test: `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_ChinesePhraseLearning.swift`（新檔）

**Interfaces:**
- Consumes（Task 2）：`LMAssembly.LMInstantiator.isLearnableChinesePhrase(keyArray:value:)`、`currentLM.memorizeChinesePhraseSelection(keyArray:value:)`、`currentLM.touchChinesePhraseUsage(keyArray:value:)`、`LMAssembly.LMInstantiator.mtxChinesePhraseLearningGeneration`（測試用）、`learningDB?.chinesePhraseUsages(reading:scope:)` 與 `importChinesePhraseUsages(_:now:)`（測試用）。既有：`isLearningSuppressedForCurrentClient`、`currentTypingMethod`、`Homa.GramInPath.isExplicit`。
- Produces：`func memorizeCommittedChineseSegments()`、`func memorizeChineseGramIfLearnable(_ gramInPath: Homa.GramInPath)`（`InputHandlerProtocol` extension，模組內部可見）。

- [ ] **Step 1: Write the failing tests**

建立 `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_ChinesePhraseLearning.swift`：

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
import Shared
import Testing

import HomaSharedTestComponents
@testable import LangModelAssembly
@testable import Typewriter

// MARK: - 中文長期選字學習（子專案 F）

extension InputHandlerTests {
  static let chinesePhraseLearningVocabulary = """
  ㄢˋ-ㄐㄧㄢˋ 案件 -4.624
  ㄢˋ-ㄐㄧㄢˋ 按鍵 -5.174
  ㄢˋ 案 -5.0
  ㄢˋ 按 -5.2
  ㄐㄧㄢˋ 件 -5.0
  ㄐㄧㄢˋ 鍵 -5.5
  ㄨㄛˇ 我 -1
  ㄋㄧˇ 你 -1
  ㄋㄧˇ 妳 -3
  """

  /// 測試環境：記憶體學習資料庫、開啟選字記憶開關、純注音大千排列，補上測試詞庫沒有的字詞。
  fileprivate func prepareChinesePhraseLearningHandler(
    _ vocabulary: String = InputHandlerTests.chinesePhraseLearningVocabulary
  ) throws -> (handler: MockInputHandler, session: MockSession, restore: () -> ()) {
    guard let testHandler, let testSession else {
      struct MissingTestFixture: Error {}
      Issue.record("testHandler and testSession at least one of them is nil.")
      throw MissingTestFixture()
    }
    let originalPOM = testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel
    let originalMixed = testHandler.prefs.mixedAlphanumericalEnabled
    let originalSCPC = testHandler.prefs.useSCPCTypingMode
    let originalRearCursor = testHandler.prefs.useRearCursorMode
    let originalETenDOS = testHandler.prefs.enforceETenDOSCandidateSequence
    let originalMitigation = testSession.clientMitigationLevel
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
    testHandler.prefs.mixedAlphanumericalEnabled = false
    testHandler.prefs.useSCPCTypingMode = false
    testHandler.prefs.useRearCursorMode = false
    testHandler.prefs.enforceETenDOSCandidateSequence = false
    testHandler.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
    testHandler.composer.ensureParser(arrange: .ofDachen)
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    clearTestPOM()
    let cleanupGrams = injectTemporaryGrams(testHandler, vocabulary)
    testSession.switchState(.ofAbortion())
    testSession.resetInputHandler(forceComposerCleanup: true)
    let restore = {
      testSession.switchState(.ofAbortion())
      testHandler.clear()
      cleanupGrams()
      self.clearTestPOM()
      LMAssembly.LMInstantiator.closeLearningDatabase()
      testSession.clientMitigationLevel = originalMitigation
      testSession.clientBundleIdentifier = ""
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = originalPOM
      testHandler.prefs.mixedAlphanumericalEnabled = originalMixed
      testHandler.prefs.useSCPCTypingMode = originalSCPC
      testHandler.prefs.useRearCursorMode = originalRearCursor
      testHandler.prefs.enforceETenDOSCandidateSequence = originalETenDOS
    }
    return (testHandler, testSession, restore)
  }

  /// 按 ↓ 開啟候選窗並選取指定字詞（等同使用者在候選窗手動選字）。
  fileprivate func selectCandidate(
    _ value: String, handler testHandler: MockInputHandler, session testSession: MockSession
  ) throws {
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent))
    let index = try #require(testSession.state.candidates.firstIndex { $0.value == value })
    testSession.candidatePairSelectionConfirmed(at: index)
  }

  fileprivate func pressEnter(_ testHandler: MockInputHandler) {
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
  }

  fileprivate func learnedValues(_ reading: String, scope: String = "") -> [String] {
    LMAssembly.LMInstantiator.learningDB?.chinesePhraseUsages(reading: reading, scope: scope).map(\.value) ?? []
  }

  /// 選過「按鍵」並送出後，清掉 8 天的選字記憶，再打一次仍是「按鍵」。
  @Test
  func test_IH_ChinesePhraseLearning_SelectionPersistsWithoutPOM() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "案件")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    #expect(testSession.state.displayedText == "按鍵")
    pressEnter(testHandler)
    #expect(testSession.recentCommissions.last == "按鍵")
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ") == ["按鍵"])
    clearTestPOM() // 之後的結果只能來自長期學習。
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "按鍵")
  }

  /// 前面有其他字時一樣生效（原本只在組字區開頭生效的匯入記憶做不到）。
  @Test
  func test_IH_ChinesePhraseLearning_AppliesAfterPrecedingText() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    typeSentence("04ru04")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    pressEnter(testHandler)
    clearTestPOM()
    typeSentence("ji3")
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "我按鍵")
  }

  /// 選回原本的詞即換回。
  @Test
  func test_IH_ChinesePhraseLearning_SelectingBackRestoresOriginal() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    typeSentence("04ru04")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    pressEnter(testHandler)
    clearTestPOM()
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "按鍵")
    try selectCandidate("案件", handler: testHandler, session: testSession)
    pressEnter(testHandler)
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ") == ["案件", "按鍵"]) // 案件 = max(0 + 1, 1 + 1) = 2。
    clearTestPOM()
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "案件")
  }

  /// 按 Esc（`.ofAbortion`）放棄時不學。
  @Test
  func test_IH_ChinesePhraseLearning_AbortDoesNotLearn() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    typeSentence("04ru04")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    testSession.switchState(.ofAbortion())
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ").isEmpty)
  }

  /// 單字也學（ㄋㄧˇ 選「妳」）。
  @Test
  func test_IH_ChinesePhraseLearning_SingleCharacterIsLearned() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    typeSentence("su3")
    #expect(testSession.state.displayedText == "你")
    try selectCandidate("妳", handler: testHandler, session: testSession)
    pressEnter(testHandler)
    clearTestPOM()
    typeSentence("su3")
    #expect(testSession.state.displayedText == "妳")
  }

  /// Review Focus：選字時被鞏固的鄰字（我）不算手動選字。
  @Test
  func test_IH_ChinesePhraseLearning_ConsolidatedNeighborsAreNotCounted() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    typeSentence("ji3")
    typeSentence("04ru04")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    pressEnter(testHandler)
    #expect(testSession.recentCommissions.last == "我按鍵")
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ") == ["按鍵"])
    #expect(learnedValues("ㄨㄛˇ").isEmpty)
  }

  /// 學過的詞未手動選而被送出時只更新時間、不加次數。
  @Test
  func test_IH_ChinesePhraseLearning_CommitRefreshesUsageTime() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    db.importChinesePhraseUsages([(reading: "ㄢˋ-ㄐㄧㄢˋ", value: "按鍵", count: 3)], now: 1_000)
    LMAssembly.LMInstantiator.mtxChinesePhraseLearningGeneration.value &+= 1
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "按鍵")
    pressEnter(testHandler)
    let usage = try #require(db.chinesePhraseUsages(reading: "ㄢˋ-ㄐㄧㄢˋ", scope: "").first)
    #expect(usage.value == "按鍵")
    #expect(usage.userCount == 3)
    #expect(usage.updateTime > 1_000)
  }

  /// F-7：與 POM 依前後文的建議衝突時，POM 優先；清掉 POM 後長期學習照舊。
  @Test
  func test_IH_ChinesePhraseLearning_POMWinsOnContextConflict() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    db.importChinesePhraseUsages([(reading: "ㄢˋ-ㄐㄧㄢˋ", value: "按鍵", count: 5)], now: Date().timeIntervalSince1970)
    LMAssembly.LMInstantiator.mtxChinesePhraseLearningGeneration.value &+= 1
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "按鍵")
    testSession.switchState(.ofAbortion())
    testHandler.currentLM.memorizePerception(
      (ngramKey: "()&(ㄨㄛˇ,我)&(ㄢˋ-ㄐㄧㄢˋ,按鍵)", candidate: "案件"),
      timestamp: Date().timeIntervalSince1970,
      saveCallback: {}
    )
    typeSentence("ji3")
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "我案件")
    testSession.switchState(.ofAbortion())
    clearTestPOM()
    typeSentence("ji3")
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "我按鍵")
  }

  /// 組字區太長被擠出時，開始被推出的手動選字詞也記入長期學習。
  @Test
  func test_IH_ChinesePhraseLearning_OverflowCommitLearnsPushedOutSelection() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    testSession.clientMitigationLevel = 2 // 啟用組字區寬度限制。
    typeSentence("04ru04")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    (0 ..< compositorWidthLimit).forEach { _ in typeSentence("su3") }
    #expect(testSession.recentCommissions.joined().hasPrefix("按"))
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ") == ["按鍵"])
  }

  /// 系統驗證對話框內不學；關閉選字記憶開關時也不學。
  @Test
  func test_IH_ChinesePhraseLearning_SecurityAgentAndDisabledSwitchDoNotLearn() throws {
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler()
    defer { restore() }
    testSession.clientBundleIdentifier = "com.apple.SecurityAgent"
    typeSentence("04ru04")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    pressEnter(testHandler)
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ").isEmpty)
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ", scope: "com.apple.SecurityAgent").isEmpty)

    testSession.clientBundleIdentifier = ""
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = false
    typeSentence("04ru04")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    pressEnter(testHandler)
    #expect(learnedValues("ㄢˋ-ㄐㄧㄢˋ").isEmpty)
  }

  /// 規格 §6.2：同讀音最高分為 0 時，提升後略大於 0，組字與候選排序仍照常。
  @Test
  func test_IH_ChinesePhraseLearning_LiftAboveZeroTopStillAssembles() throws {
    let vocabulary = """
    ㄢˋ-ㄐㄧㄢˋ 案件 0
    ㄢˋ-ㄐㄧㄢˋ 按鍵 -5.174
    ㄢˋ 案 -5.0
    ㄐㄧㄢˋ 件 -5.0
    """
    let (testHandler, testSession, restore) = try prepareChinesePhraseLearningHandler(vocabulary)
    defer { restore() }
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "案件")
    try selectCandidate("按鍵", handler: testHandler, session: testSession)
    pressEnter(testHandler)
    clearTestPOM()
    typeSentence("04ru04")
    #expect(testSession.state.displayedText == "按鍵")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent))
    #expect(testSession.state.candidates.first?.value == "按鍵")
  }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --package-path Packages/vChewing_Typewriter --filter ChinesePhraseLearning`
Expected: 多數 FAIL（尚未在送出時記錄，`learnedValues` 為空、清掉 POM 後回到「案件」）；`AbortDoesNotLearn`、`SecurityAgentAndDisabledSwitchDoNotLearn` 可能已通過（守門測試）。

- [ ] **Step 3: Add the commit-time helpers to `InputHandler_UserLearning.swift`**

在 extension 結尾（`memorizeRawLetterSegmentIfWordLike` 之後、最後的 `}` 之前）加上：

```swift

  /// 走訪組字器內全部節點，把中文字詞記入長期選字學習（遞交前呼叫；放棄時不呼叫）：
  /// 手動選過者（`isExplicit`）累加次數，其餘已學過者只更新使用時間（規格 F-2、F-4）。
  func memorizeCommittedChineseSegments() {
    for gramInPath in assembler.assembledSentence {
      memorizeChineseGramIfLearnable(gramInPath)
    }
  }

  /// 單一節點的中文長期學習；溢出遞交時由 `commitOverflownComposition` 逐節點呼叫。
  /// 開關、磁帶與逐字選字模式的守門在 `LMInstantiator` 端處理。
  func memorizeChineseGramIfLearnable(_ gramInPath: Homa.GramInPath) {
    guard !isLearningSuppressedForCurrentClient, currentTypingMethod == .vChewingFactory else { return }
    let keyArray = gramInPath.keyArray
    let value = gramInPath.value
    guard LMAssembly.LMInstantiator.isLearnableChinesePhrase(keyArray: keyArray, value: value) else { return }
    if gramInPath.isExplicit {
      currentLM.memorizeChinesePhraseSelection(keyArray: keyArray, value: value)
    } else {
      currentLM.touchChinesePhraseUsage(keyArray: keyArray, value: value)
    }
  }
```

並把檔頭註解 `// MARK: - 使用者學習資料庫：Typewriter 端的上下文推導與遞交時學習` 保持不變（本段即屬「遞交時學習」）。

- [ ] **Step 4: Hook the helpers into `switchState` and the overflow path**

`SessionCoreProtocol.swift` 的 `switchState` 中：

舊：
```swift
      if next.type == .ofCommitting {
        // 遞交前先讓組字器內的英文節點記入使用計數（放棄時不記）。
        inputHandler?.memorizeCommittedEnglishSegments()
        commit(text: next.textToCommit)
      } else if next.type == .ofEmpty, previous.hasComposition, let inputHandler {
        inputHandler.memorizeCommittedEnglishSegments()
```
新：
```swift
      if next.type == .ofCommitting {
        // 遞交前先讓組字器內的英文節點與中文字詞記入學習資料（放棄時不記）。
        inputHandler?.memorizeCommittedEnglishSegments()
        inputHandler?.memorizeCommittedChineseSegments()
        commit(text: next.textToCommit)
      } else if next.type == .ofEmpty, previous.hasComposition, let inputHandler {
        inputHandler.memorizeCommittedEnglishSegments()
        inputHandler.memorizeCommittedChineseSegments()
```

`InputHandler_CoreProtocol.swift` 的 `commitOverflownComposition` 中：

舊：
```swift
      // 即將被推出組字區的英文節點也要記入使用計數。
      if node.keyArray.count == 1, let key = node.keyArray.first, isLearnableEnglishNodeKey(key) {
        currentLM.memorizeEnglishWordUsage(key: key, typedForm: node.value)
      }
```
新：
```swift
      // 即將被推出組字區的英文節點也要記入使用計數。
      if node.keyArray.count == 1, let key = node.keyArray.first, isLearnableEnglishNodeKey(key) {
        currentLM.memorizeEnglishWordUsage(key: key, typedForm: node.value)
      }
      // 開始被推出組字區的中文字詞比照遞交記入長期選字學習；多字詞即使只推出前段也在此記一次，
      // 剩下的讀音會重新組成別的節點，不會重複計數。
      memorizeChineseGramIfLearnable(node)
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `swift test --package-path Packages/vChewing_Typewriter --filter ChinesePhraseLearning`
Expected: 全部通過。

Run: `swift test --package-path Packages/vChewing_Typewriter`
Expected: 全部通過（含既有 POM、英文詞學習、驗收表測試）。

- [ ] **Step 6: Document the behavior**

`Docs-MixedInput-EnglishLexicon-UserGuide.md` 第 5 節：

舊：
```markdown
- **清除**：選單「清除選字記憶」會一併清空上述資料庫。
- **選字學習（POM）**：在英文節點上選過的大小寫變體／自訂形，之後同語境優先呈現。
```
新：
```markdown
- **中文長期選字學習**：在候選窗手動選過的中文字詞（含套用替代文字列、帶入自動完成）會在送出時記住，
  次數設為「同讀音其他字詞的最高次數＋1」，所以選了就成為該讀音的首選、選回原本的詞也立刻換回；
  之後不論前面有沒有其他字都會生效（只看讀音完全相同處，單字只在該讀音單獨成字時生效）。常用的詞每次
  送出都會更新使用時間，20 天沒用才減半，每個範圍最多保留 2000 筆；全域與目前程式各記一份，目前程式
  優先。Tab 輪替與選字記憶自動套用的結果不算手動選字，按 Esc 放棄不記；關閉「在敲字時自動套用來自漸退
  記憶模組的建議」時不學也不套用。
- **清除**：選單「清除臨時記憶語彙資料」會一併清空上述資料庫（含中文長期選字學習）。
- **選字記憶（POM，約 8 天）**：依前後文的短期修正，與長期學習衝突時以它為準；在英文節點上選過的
  大小寫變體／自訂形，之後同語境優先呈現。
```

`algorithm.md`：在「**使用者學習資料庫**」條目（以 `` `EnglishLexiconDetectionEnabled` 控制。 `` 結尾）之後插入新條目：

```markdown
- **中文長期選字學習**（`LearningDBKit` 的 `chinese_phrase_usage(scope, reading, value, user_count,
  update_time)`、`LMInstantiator_ChinesePhraseLearningExtension.swift`、`InputHandler_UserLearning.swift`）：
  遞交時（含溢出遞交），組字格內手動選過（`GramInPath.isExplicit`）的中文字詞於全域與前景程式兩個範圍
  記為 `max(自身＋1, 同讀音其他最高＋1)`，其餘已有紀錄者只更新時間；Tab 輪替與 POM 自動套用不算，
  Esc 放棄不學。`unigramsFor` 兩條查詢路徑在 `consolidate(filter:)` 之後、排序之前，依前景程式範圍
  （無則全域）的紀錄把學過的字詞提升為 `該讀音最高分 + 0.000114514 × (n − rank)`；只處理 keyArray
  完全相同的條目、過濾清單優先、只存在於外部詞庫隱藏層的學過字詞一併併入。受「在敲字時自動套用來自
  漸退記憶模組的建議」控制，磁帶與逐字選字模式不作用；維護規則同英文詞（閒置 20 天減半、每範圍 2000
  筆）。POM 於組字後依前後文套用，衝突時優先。
```

- [ ] **Step 7: Commit**

```bash
git add Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_UserLearning.swift Packages/vChewing_Typewriter/Sources/Typewriter/Session/SessionCoreProtocol.swift Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_CoreProtocol.swift Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_ChinesePhraseLearning.swift Docs-MixedInput-EnglishLexicon-UserGuide.md algorithm.md
git commit -m "Typewriter // UserLearning: Record manual Chinese selections at commit time." -m "Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 4: ASUS 匯入器 — 中文學習改寫進長期學習

**Files:**
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_AsusDataImporter.swift`
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_AsusDataImporter_Chinese.swift`
- Modify: `Sources/vChewingIME_macOS/Resources/en.lproj/Localizable.strings`、`ja.lproj`、`zh-Hans.lproj`、`zh-Hant.lproj`
- Modify: `Docs-MixedInput-EnglishLexicon-UserGuide.md`（第 9.3～9.5 節）、`algorithm.md`（匯入條目、文件版本）
- Test: `Packages/vChewing_MainAssembly4Darwin/Tests/MainAssembly4DarwinTests/MainAssemblyTests_AsusImport.swift`

**Interfaces:**
- Consumes（Task 2）：`LMAssembly.LMInstantiator.ChinesePhraseUsageImport(keyArray:value:userCount:)`、`langModel.importChinesePhraseUsages(_:) -> Int`、`langModel.withChinesePhraseLearningSuspended(_:)`。
- Produces：`AsusImportReport.chineseToLearning: Int`（取代 `chineseToPOM`，為實際新增或提高次數的筆數）；`AsusImportBatch.pendingChineseLearning`（取代 `pendingPOM`）；i18n 鍵 `i18n:settings.importFromAsusSmartInput.report.learningNote`（取代 `report.pomNote`）。

- [ ] **Step 1: Rewrite the failing test**

`MainAssemblyTests_AsusImport.swift` 中，把整個 `test_AsusImport_ChineseRoutesToPOMPhrasesAndSkips()`（連同其上方兩行註解）替換為：

```swift
  /// D3 分流：原廠有且非預設 → 中文長期選字學習；原廠有且為預設 → 略過；原廠無 → 片語；
  /// 原廠無且單字 → 略過；讀音殘缺或字數不符 → 無效。重複匯入不重寫片語、不提高次數，
  /// 且判斷預設首選時不受上一輪學習影響。
  @Test
  func test_AsusImport_ChineseRoutesToLearningPhrasesAndSkips() throws {
    let originalPOMSwitch = testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
    LMMgr.syncLMPrefs()
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    let restorePhrases = backupUserPhrases()
    defer {
      restorePhrases()
      LMMgr.clearPerceptionOverrideModelData(.imeModeCHT)
      LMAssembly.LMInstantiator.closeLearningDatabase()
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = originalPOMSwitch
      LMMgr.syncLMPrefs()
      testSession.switchState(.ofAbortion())
      testHandler.clear()
    }
    let zhuyin = try AsusFixtureDatabases.make(named: "zhuyin", sql: AsusFixtureDatabases.zhuyinSchemaAndRows)
    defer { zhuyin.remove() }

    let report = try LMMgr.importAsusSmartInputData(urls: [zhuyin.url])

    #expect(report.filesProcessed == 1)
    #expect(report.chineseToLearning == 1) // 樹（預設為 數；user_count 取 MAX(2, 5) = 5）
    #expect(report.chineseAlreadyDefault == 1) // 數
    #expect(report.chineseToPhrases == 2) // 樹果、冬新（陰平以空白結尾）
    #expect(report.chineseSingleCharSkipped == 1) // 漲
    #expect(report.chineseInvalidReading == 2) // 樹／ㄕㄨ、樹／ㄕㄨˋㄒㄧㄣ（皆因末音節缺聲調或空白而無法切分）
    #expect(report.shortcutsImported == 1) // tks
    #expect(report.shortcutsSkipped == 2) // name1（含數字）、name3

    let langModel = Shared.InputMode.imeModeCHT.langModel
    #expect(langModel.hasUnigramsForFast(keyArray: ["ㄕㄨˋ", "ㄍㄨㄛˇ"]))
    #expect(langModel.unigramsFor(keyArray: ["ㄕㄨˋ", "ㄍㄨㄛˇ"]).map(\.current).contains("樹果"))
    #expect(langModel.hasUnigramsForFast(keyArray: ["ㄉㄨㄥ", "ㄒㄧㄣ"]))
    #expect(langModel.unigramsFor(keyArray: ["ㄉㄨㄥ", "ㄒㄧㄣ"]).map(\.current).contains("冬新"))
    #expect(langModel.unigramsFor(keyArray: ["tks"]).map(\.current).contains("感謝您的幫忙"))

    // 長期學習生效：組字查詢時「樹」被提升到預設的「數」之前。
    #expect(langModel.unigramsFor(keyArray: ["ㄕㄨˋ"]).first?.current == "樹")

    // 不再寫入 8 天的選字記憶：以測試用組字器組出 ㄕㄨˋ（大千 g j 4），向匯入器寫入的 LM 實例查詢
    // POM 建議（與 `retrievePOMSuggestions` 打字時的查詢相同），應該沒有任何建議。
    typeSentenceOrCandidates("gj4")
    let suggestion = langModel.fetchPOMSuggestion(
      assembledResult: testHandler.assembler.assembledSentence,
      cursor: testHandler.actualNodeCursorPosition,
      timestamp: Date().timeIntervalSince1970
    )
    #expect(suggestion.isEmpty)
    testSession.switchState(.ofAbortion())
    testHandler.clear()

    // 重複匯入：片語不重寫，計入 phrasesAlreadyPresent；次數取 MAX 不提高；
    // 預設首選仍判為「數」，不受已提升的「樹」影響（Review Focus）。
    let second = try LMMgr.importAsusSmartInputData(urls: [zhuyin.url])
    #expect(second.chineseToPhrases == 0)
    #expect(second.chineseToLearning == 0)
    #expect(second.chineseAlreadyDefault == 1)
    #expect(second.shortcutsImported == 0)
    #expect(second.phrasesAlreadyPresent == 3) // 樹果、冬新、感謝您的幫忙
    #expect(langModel.unigramsFor(keyArray: ["ㄕㄨˋ"]).first?.current == "樹")
    let phraseFile = LMMgr.shared.retrieveData(mode: .imeModeCHT, type: .thePhrases)
    #expect(phraseFile.components(separatedBy: "樹果 ㄕㄨˋ-ㄍㄨㄛˇ").count - 1 == 1)
    #expect(phraseFile.components(separatedBy: "冬新 ㄉㄨㄥ-ㄒㄧㄣ").count - 1 == 1)
  }
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `swift test --package-path Packages/vChewing_MainAssembly4Darwin --filter AsusImport`
Expected: 編譯失敗（`chineseToLearning` 不存在）。

- [ ] **Step 3: Update `LMMgr_AsusDataImporter.swift`**

1. `public var chineseToPOM = 0` 改為：

```swift
    /// 實際新增或提高次數、寫進中文長期選字學習的筆數（重複匯入時為 0）。
    public var chineseToLearning = 0
```

2. `summaryText` 中 `chineseToPOM.description, chineseToPhrases.description, chineseAlreadyDefault.description,` 改為 `chineseToLearning.description, chineseToPhrases.description, chineseAlreadyDefault.description,`；並把

```swift
      if chineseToPOM > 0 {
        lines.append("i18n:settings.importFromAsusSmartInput.report.pomNote".i18n)
      }
```
改為：
```swift
      if chineseToLearning > 0 {
        lines.append("i18n:settings.importFromAsusSmartInput.report.learningNote".i18n)
      }
```

3. `importAsusSmartInputData(urls:)` 的註解 `/// 每個檔案依表名判別種類並分流；單檔錯誤記入報告後繼續。全部處理完後一次寫入片語檔、` 的下一行 `/// 重載使用者片語、寫入 POM 並存檔。` 改為 `/// 重載使用者片語、寫入中文長期選字學習。`

4. `AsusImportBatch` 中 `var pendingPOM: [(ngramKey: String, candidate: String, repeats: Int)] = []` 改為：

```swift
    var pendingChineseLearning: [LMAssembly.LMInstantiator.ChinesePhraseUsageImport] = []
```

5. `finalizeImport` 的註解 `/// 寫入片語檔並重載、寫入 POM 並存檔。` 改為 `/// 寫入片語檔並重載、寫入中文長期選字學習。`；函式結尾從 `guard !batch.pendingPOM.isEmpty else { return }` 到 `langModel.savePOMData()` 的整段改為：

```swift
    guard !batch.pendingChineseLearning.isEmpty else { return }
    report.chineseToLearning = langModel.importChinesePhraseUsages(batch.pendingChineseLearning)
```

- [ ] **Step 4: Update `LMMgr_AsusDataImporter_Chinese.swift`**

整個 `extension LMMgr { ... }` 改為：

```swift
extension LMMgr {
  /// D3：合併所有中文表（同 (詞, 讀音) 取最大 user_count）後分流：
  /// - 讀音無法切分、音節數與字數不等、任一音節不在讀音表 → `chineseInvalidReading`。
  /// - 原廠詞庫有此 (讀音, 詞)：唯音預設首選即為該詞 → `chineseAlreadyDefault`；否則收集到
  ///   `pendingChineseLearning`（次數為 `max(user_count, 1)`），由 `finalizeImport` 寫進中文長期選字學習。
  ///   判斷預設首選時暫停長期學習的分數提升，避免前一次匯入或使用者的選字影響本次判斷。
  /// - 原廠詞庫無此詞：單字單讀音 → `chineseSingleCharSkipped`；否則成為使用者片語 → `chineseToPhrases`。
  static func processChineseEntries(
    in database: AsusSmartInputDBKit.AsusLearningDatabase,
    langModel: LMAssembly.LMInstantiator,
    report: inout AsusImportReport,
    batch: inout AsusImportBatch
  ) throws {
    struct EntryKey: Hashable {
      let phrase: String
      let rawReading: String
    }
    var maxCountByEntry: [EntryKey: Int] = [:]
    for entry in try database.fetchChineseEntries() {
      let key = EntryKey(phrase: entry.phrase, rawReading: entry.rawReading)
      maxCountByEntry[key] = Swift.max(maxCountByEntry[key] ?? 0, entry.userCount)
    }
    let ordered = maxCountByEntry.sorted {
      ($0.key.rawReading, $0.key.phrase) < ($1.key.rawReading, $1.key.phrase)
    }
    langModel.withChinesePhraseLearningSuspended {
      for (key, userCount) in ordered {
        guard let syllables = AsusSmartInputDBKit.AsusReading.splitSyllables(key.rawReading),
              syllables.count == key.phrase.count,
              syllables.allSatisfy({ langModel.hasUnigramsForFast(keyArray: [$0]) })
        else {
          report.chineseInvalidReading += 1
          continue
        }
        let existsInFactory = langModel.hasKeyValuePairFor(
          keyArray: syllables, value: key.phrase, factoryDictionaryOnly: true
        )
        if existsInFactory {
          guard let defaultValue = langModel.unigramsFor(keyArray: syllables).first?.current else {
            report.chineseInvalidReading += 1
            continue
          }
          if defaultValue == key.phrase {
            report.chineseAlreadyDefault += 1
            continue
          }
          batch.pendingChineseLearning.append(
            .init(keyArray: syllables, value: key.phrase, userCount: Swift.max(userCount, 1))
          )
          continue
        }
        if key.phrase.count == 1, syllables.count == 1 {
          report.chineseSingleCharSkipped += 1
          continue
        }
        switch batch.collectPhrase(.init(keyArray: syllables, value: key.phrase, inputMode: .imeModeCHT)) {
        case .added: report.chineseToPhrases += 1
        case .alreadyPresent: report.phrasesAlreadyPresent += 1
        case .invalid: report.chineseInvalidReading += 1
        }
      }
    }
  }
}
```

- [ ] **Step 5: Update the four `Localizable.strings` files**

每個檔案各改三個鍵（其餘不動）。`report.pomNote` 整行刪除、換成 `report.learningNote`。

`Sources/vChewingIME_macOS/Resources/en.lproj/Localizable.strings`：
```
"i18n:settings.importFromAsusSmartInput.report.chinese:%@%@%@%@%@" = "Chinese: %1$@ to long-term learning, %2$@ to user phrases, %3$@ already default, %4$@ invalid readings, %5$@ single characters skipped.";
"i18n:settings.importFromAsusSmartInput.report.learningDBUnavailable" = "The learning database is not open; Chinese long-term learning, English words and preferences were skipped.";
"i18n:settings.importFromAsusSmartInput.report.learningNote" = "Long-term learning entries are halved after 20 days without use; “Clear Memorized Phrases” in the menu removes them.";
```

`ja.lproj/Localizable.strings`：
```
"i18n:settings.importFromAsusSmartInput.report.chinese:%@%@%@%@%@" = "中国語: 長期学習へ %1$@ 件、ユーザー文節へ %2$@ 件、既定と同じ %3$@ 件、読音が無効 %4$@ 件、単漢字のためスキップ %5$@ 件。";
"i18n:settings.importFromAsusSmartInput.report.learningDBUnavailable" = "学習データベースが開いていないため、中国語の長期学習、英単語と解読設定はスキップされました。";
"i18n:settings.importFromAsusSmartInput.report.learningNote" = "長期学習の項目は 20 日間使われないと回数が半減します。メニューの「臨時記憶資料を削除」で消去できます。";
```

`zh-Hans.lproj/Localizable.strings`：
```
"i18n:settings.importFromAsusSmartInput.report.chinese:%@%@%@%@%@" = "中文：进长期学习 %1$@、进片语 %2$@、已为预设 %3$@、读音无效 %4$@、单字略过 %5$@。";
"i18n:settings.importFromAsusSmartInput.report.learningDBUnavailable" = "学习资料库未开启，中文长期学习、英文词与解读偏好已略过。";
"i18n:settings.importFromAsusSmartInput.report.learningNote" = "长期学习的词 20 天未使用会减半；可用菜单「清除临时记忆语汇资料」清除。";
```

`zh-Hant.lproj/Localizable.strings`：
```
"i18n:settings.importFromAsusSmartInput.report.chinese:%@%@%@%@%@" = "中文：進長期學習 %1$@、進片語 %2$@、已為預設 %3$@、讀音無效 %4$@、單字略過 %5$@。";
"i18n:settings.importFromAsusSmartInput.report.learningDBUnavailable" = "學習資料庫未開啟，中文長期學習、英文詞與解讀偏好已略過。";
"i18n:settings.importFromAsusSmartInput.report.learningNote" = "長期學習的詞 20 天沒用會減半；可用選單「清除臨時記憶語彙資料」清除。";
```

確認四個檔案都已不含 `report.pomNote`：`grep -rn "report.pomNote" Sources Packages` 應無結果。

- [ ] **Step 6: Run the tests to verify they pass**

Run: `swift test --package-path Packages/vChewing_MainAssembly4Darwin --filter AsusImport`
Expected: 全部通過。

Run: `swift test --package-path Packages/vChewing_MainAssembly4Darwin`
Expected: 全部通過。

- [ ] **Step 7: Update the documents**

`Docs-MixedInput-EnglishLexicon-UserGuide.md` 第 9.3 節：

舊（表格第一列）：
```markdown
| 中文詞記錄（`record`、`hidden`、`customized`、`personalized`、逐程式表） | 選字記憶（POM）或使用者片語 | 原廠詞庫有此詞且唯音預設首選不是它 → POM；預設已是它 → 略過；原廠無此詞 → 使用者片語（單字除外） |
```
新：
```markdown
| 中文詞記錄（`record`、`hidden`、`customized`、`personalized`、逐程式表） | 中文長期選字學習（學習資料庫 `chinese_phrase_usage`，全域）或使用者片語 | 原廠詞庫有此詞且唯音預設首選不是它 → 長期學習（次數為 ASUS 的使用次數，單字亦同）；預設已是它 → 略過；原廠無此詞 → 使用者片語（單字除外） |
```

舊：
```markdown
- 重複匯入：學習資料庫與片語檔不會重複；POM 的選字記憶會加深（這是選字記憶的既有語義）。
```
新：
```markdown
- 重複匯入：學習資料庫與片語檔不會重複，次數取較大者。
```

舊：
```markdown
- 進入選字記憶（POM）的中文詞遵循選字記憶既有的壽命：約一週內逐漸淡出（開啟「急速遺忘」時不到半天），且只在該詞位於組字區開頭（或標點之後、前面沒有其他字詞）時生效；使用者片語與學習資料庫的部分則為永久。
- 選字記憶的建議需偏好設定中的選字記憶功能開啟（預設開啟）才會呈現。
```
新：
```markdown
- 進入長期學習的中文詞不論前面有沒有其他字詞都會生效；常用的詞每次送出都會更新使用時間，20 天沒用才減半（見第 5 節）。2026-10-13 以前的版本把這類詞寫進約一週即失效的選字記憶（POM），更新後請重新匯入一次。
- 長期學習需偏好設定「在敲字時自動套用來自漸退記憶模組的建議」開啟（預設開啟）才會套用。
```

第 9.4 節的 `中文（進 POM／進片語／已為預設／讀音無效／單字略過）` 改為 `中文（進長期學習／進片語／已為預設／讀音無效／單字略過；「進長期學習」為實際新增或提高次數的筆數，重複匯入時為 0）`。

第 9.5 節：以下列 Python 指令把從 `### 9.5 檢視匯入後的選字記憶` 到下一個 `---` 行之前的整段換掉（`---` 行本身保留）：

```bash
python3 - <<'PYEOF'
import pathlib, re
path = pathlib.Path("Docs-MixedInput-EnglishLexicon-UserGuide.md")
text = path.read_text(encoding="utf-8")
new_section = """### 9.5 檢視匯入後的長期學習

中文詞匯入後存在學習資料庫的 `chinese_phrase_usage` 表（檔案位置見第 5 節；位於 App 沙盒容器內，終端機沒有「完整取得磁碟權限」時讀不到）。最直接的驗證是打字：例如在 ASUS 裡常用「按鍵」，匯入後打 `04ru04` 應直接出現「按鍵」，前面有其他字也一樣。

8 天的選字記憶（POM）仍可用 `vChewing.app/Contents/MacOS/vChewing --dump-pom` 輸出 JSON 檢視（欄位 `k`／`p`／`ovr`／`cnt`／`ts`），但匯入已不再寫入它。

"""
pattern = re.compile(r"### 9\.5 檢視匯入後的選字記憶\n.*?(?=^---$)", re.S | re.M)
updated, count = pattern.subn(new_section, text, count=1)
assert count == 1, "section 9.5 not found"
path.write_text(updated, encoding="utf-8")
PYEOF
```

`algorithm.md`：

舊：
```markdown
  ASUS 智慧輸入法使用者資料庫（以表名判別中文／英文／偏好三種檔），中文詞依「原廠有且非預設 → POM、
  原廠無 → 使用者片語」分流，英文詞與解讀偏好以 MAX 合併進使用者學習資料庫；逐程式表併入全域；
```
新：
```markdown
  ASUS 智慧輸入法使用者資料庫（以表名判別中文／英文／偏好三種檔），中文詞依「原廠有且非預設 → 中文長期
  選字學習（次數 MAX 合併；判斷預設時暫停學習提升）、原廠無 → 使用者片語」分流，英文詞與解讀偏好以 MAX
  合併進使用者學習資料庫；逐程式表併入全域；
```

並把文件版本兩行改為：
```markdown
- 文件版本：1.5
- 最後更新：2026-10-13T18:00:00+08:00
```

- [ ] **Step 8: Commit**

```bash
git add Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_AsusDataImporter.swift Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_AsusDataImporter_Chinese.swift Packages/vChewing_MainAssembly4Darwin/Tests/MainAssembly4DarwinTests/MainAssemblyTests_AsusImport.swift Sources/vChewingIME_macOS/Resources/en.lproj/Localizable.strings Sources/vChewingIME_macOS/Resources/ja.lproj/Localizable.strings Sources/vChewingIME_macOS/Resources/zh-Hans.lproj/Localizable.strings Sources/vChewingIME_macOS/Resources/zh-Hant.lproj/Localizable.strings Docs-MixedInput-EnglishLexicon-UserGuide.md algorithm.md
git commit -m "MainAssembly // AsusImport: Route ASUS Chinese learning into long-term learning instead of the POM." -m "Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 5: 全套驗證與實機煙霧測試

**Files:** 無程式變更（若驗證發現問題，修正後依所屬模組另行 commit）。

**Interfaces:**
- Consumes：Task 1～4 全部成果。
- Produces：可交給使用者驗收的已安裝建置。

- [ ] **Step 1: Run all affected package suites**

Run（依序）：
```bash
swift test --package-path Packages/vChewing_LangModelAssembly
swift test --package-path Packages/vChewing_Typewriter
swift test --package-path Packages/vChewing_MainAssembly4Darwin
```
Expected: 三個套件全部通過，無失敗。

- [ ] **Step 2: Build the debug app bundle**

Run: `swift package --allow-writing-to-package-directory bundle-apps -- --debug`
Expected: 出現 `✓ vChewing.app assembled.`，且輸出無 `error:`。

- [ ] **Step 3: Install and smoke-test the IME**

```bash
ls ~/Library/Logs/DiagnosticReports/ | grep -ci vchewing
rm -rf ~/Library/Input\ Methods/vChewing.app
ditto Build/Products/Debug/vChewing.app ~/Library/Input\ Methods/vChewing.app
killall vChewing
open ~/Library/Input\ Methods/vChewing.app
pgrep -lx vChewing
```
Expected: 安裝後 `pgrep` 找得到 `vChewing`；數分鐘後再查一次仍存活，且 `DiagnosticReports` 內 vChewing 崩潰報告數沒有增加。

- [ ] **Step 4: Hand over to the user**

回報內容：測試結果、安裝狀態，並請使用者到「設定 → 辭典」重新匯入 ASUS 檔案，之後打 `04ru04`（以及前面先打其他字的情況）驗收。不 push。
