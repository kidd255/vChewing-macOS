# 匯入 ASUS 智慧輸入法學習資料（子專案 D）實作計畫

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 讓使用者從設定面板或命令列選取已解密的 ASUS 智慧輸入法使用者資料庫（D3 中文、D4 英文、D5 偏好），依 spec 的落點分流寫入 POM、使用者片語與子專案 A 的學習資料庫，並回報各類筆數。

**Architecture:** 新 SwiftPM target `AsusSmartInputDBKit`（在 `vChewing_OtherIMEDataReader` 套件內，只依賴 vendored SQLite）負責唯讀取出純資料結構與注音串切分；`LearningDBKit` 增加 MAX 合併的同步匯入 API，`LMInstantiator` 開對應的 public facade；`LMMgr` 新檔 `LMMgr_AsusDataImporter.swift` 做分流、寫入與報告；設定「辭典」分頁兩版與 `MainSputnik` 命令列為入口。

**Tech Stack:** Swift 6.2 SwiftPM、SQLite 3.44.2（`Packages/CSQLite3Lib`，純 C）、Swift Testing、既有的 `UserPhraseInsertable`／`LXPerceptor`／`UserLearningDatabase`。

**Spec:** `docs/superpowers/specs/2026-09-19-asus-learning-data-import-design.md`

## Global Constraints

- 文件、註解、測試說明只能用 English 或 zh-Hant-TW；程式內術語用台灣用語。
- Commit 訊息格式：`模組 // 子模組: 變更.`，結尾附 `Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>`（不論實作者是哪個模型）。
- **嚴禁 `git push`**。所有 commit 只留在本機分支 `feat/user-learning-db`。
- `vChewing_OtherIMEDataReader` 套件為 LGPL-3.0-or-later，新檔案沿用該套件既有的授權標頭；其餘套件沿用 MIT-NTL 標頭。
- `AsusSmartInputDBKit` 只讀（`SQLITE_OPEN_READONLY`）、不設 MainActor 預設隔離、不引入平台專屬 API；倉庫不含任何金鑰或解密實作。
- 所有 SQL 值一律 bind；表名只來自 `sqlite_master` 列舉結果並以雙引號包覆（內部的 `"` 以 `""` 逃逸）。
- 判別規則：含 `ZhuYin_record_tsi_CH` → D3；含 `word_record_EN` → D4；含 `Rollback_RB` → D5；三者皆無 → `notAnAsusDatabase`。
- 注音串切分：以 ˊˇˋ˙ 結尾一個音節並保留該符號；空白結尾一個音節且丟棄（陰平）；尾端殘缺或空字串 → nil。
- D3 分流：讀音陣列須通過 `splitSyllables`、音節數等於字數、每音節 `hasUnigramsForFast` 為真；原廠有 (讀音, 詞) 且預設首選 ≠ 詞 → POM（鍵 `"()&()&(讀音串,預設值)"`、候選＝詞、重複 `max(userCount, 1)` 次）；預設首選 == 詞 → 略過；原廠無此詞且非單字單讀音 → 使用者片語（CHT＋跨轉 CHS，不設權重）；原廠無此詞且單字單讀音 → 略過。
- shortcut／`user_customized_EN`：key 小寫後符合 `^[a-z]+$` 且片語不含空白 → 英文 key 使用者片語；否則略過。
- D4 `word` 須符合 `^[a-z]+$`；D5 `prefstring` 只含 ASCII 字母數字空白 → `"english"` 否則 `"phonetic"`。
- 所有逐程式表併入全域、同鍵取最大計數；時間戳一律匯入當下；D4／D5 以 MAX 合併（冪等）；使用者片語以 `isDuplicated` 與本次批次去重。
- 新增的使用者可見字串一律以 `i18n:` 鍵撰寫（翻譯在 VanguardLexicon 模板倉庫補上，未補前顯示原始鍵）。
- 不新增偏好設定開關；不寫死使用者資料路徑。
- 報告結構在 spec §8 之外多兩個欄位：`phrasesAlreadyPresent`（片語已存在而未重寫）與 `englishFeatureDisabled`（英文詞彙偵測關閉導致 D4／D5 略過）。

## 檔案結構

| 動作 | 路徑 | 職責 |
| --- | --- | --- |
| 修改 | `Packages/vChewing_OtherIMEDataReader/Package.swift` | 新產品 `AsusSmartInputDBKit`、target、test target |
| 新增 | `Packages/vChewing_OtherIMEDataReader/Sources/AsusSmartInputDBKit/AsusSmartInputDBKit.swift` | 命名空間、資料結構、錯誤型別 |
| 新增 | `Packages/vChewing_OtherIMEDataReader/Sources/AsusSmartInputDBKit/AsusReading.swift` | 注音串切分 |
| 新增 | `Packages/vChewing_OtherIMEDataReader/Sources/AsusSmartInputDBKit/AsusLearningDatabase.swift` | 開檔、判別、四種查詢、逐程式表列舉 |
| 新增 | `Packages/vChewing_OtherIMEDataReader/Tests/AsusSmartInputDBKitTests/AsusFixtureBuilder.swift` | 以 C API 建合成 SQLite |
| 新增 | `Packages/vChewing_OtherIMEDataReader/Tests/AsusSmartInputDBKitTests/AsusReadingTests.swift` | 切分測試 |
| 新增 | `Packages/vChewing_OtherIMEDataReader/Tests/AsusSmartInputDBKitTests/AsusLearningDatabaseTests.swift` | 讀取器測試 |
| 修改 | `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase+English.swift` | `mergeEnglishWordUsage` |
| 修改 | `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase+Interpretation.swift` | `mergeInterpretation` |
| 修改 | `Packages/vChewing_LangModelAssembly/Tests/LearningDBKitTests/UserLearningDatabaseTests.swift` | 合併測試 |
| 修改 | `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_LearningDBExtension.swift` | `isLearningDatabaseOpen`、兩個匯入 facade |
| 修改 | `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMLearningDBTests.swift` | facade 測試 |
| 修改 | `Packages/vChewing_MainAssembly4Darwin/Package.swift` | 主 target 加 `AsusSmartInputDBKit`；測試 target 加 `CSQLite3Lib` |
| 修改 | `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_KimoDataParser.swift` | `batchImportUserPhrasePairs` 改 internal |
| 新增 | `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_AsusDataImporter.swift` | 報告結構、協調器、分流 |
| 新增 | `Packages/vChewing_MainAssembly4Darwin/Tests/MainAssembly4DarwinTests/ComponentsForTests/AsusFixtureDatabases.swift` | 測試用合成資料庫 |
| 新增 | `Packages/vChewing_MainAssembly4Darwin/Tests/MainAssembly4DarwinTests/MainAssemblyTests_AsusImport.swift` | 協調器測試 |
| 修改 | `.../Settings/SettingsCocoa/VwrSettingsPaneCocoaDictionary.swift` | Cocoa 匯入區塊 |
| 修改 | `.../Settings/SettingsUI/VwrSettingsPaneDictionary.swift` | SwiftUI 匯入區塊 |
| 修改 | `.../MainAssembly4Darwin/MainSputnik.swift` | `--import-asus` |
| 修改 | `Docs-MixedInput-EnglishLexicon-UserGuide.md`、`algorithm.md` | 文件 |

---

### Task 1: `AsusSmartInputDBKit` target 與注音串切分

**Files:**
- Modify: `Packages/vChewing_OtherIMEDataReader/Package.swift`
- Create: `Packages/vChewing_OtherIMEDataReader/Sources/AsusSmartInputDBKit/AsusSmartInputDBKit.swift`
- Create: `Packages/vChewing_OtherIMEDataReader/Sources/AsusSmartInputDBKit/AsusReading.swift`
- Test: `Packages/vChewing_OtherIMEDataReader/Tests/AsusSmartInputDBKitTests/AsusReadingTests.swift`

**Interfaces:**
- Produces: `public enum AsusSmartInputDBKit` 含 `DatabaseKind`、`EntrySource`、`ChineseEntry`、`ShortcutEntry`、`EnglishEntry`、`RollbackEntry`、`DatabaseError`；`AsusSmartInputDBKit.AsusReading.splitSyllables(_ rawReading: String) -> [String]?`。

- [ ] **Step 1: 修改 Package.swift**

把 `Packages/vChewing_OtherIMEDataReader/Package.swift` 改為：

```swift
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "OtherIMEDataReader",
  products: [
    // Products define the executables and libraries a package produces, making them visible to other packages.
    .library(
      name: "OtherIMEDataReader",
      targets: ["OtherIMEDataReader"]
    ),
    .library(
      name: "AsusSmartInputDBKit",
      targets: ["AsusSmartInputDBKit"]
    ),
  ],
  dependencies: [
    .package(path: "../CSQLite3Lib"),
  ],
  targets: [
    // Targets are the basic building blocks of a package, defining a module or a test suite.
    // Targets can depend on other targets in this package and products from dependencies.
    .target(
      name: "KeyKeyUserDBKit",
      dependencies: [
        .product(name: "CSQLite3Lib", package: "CSQLite3Lib"),
      ]
    ),
    .target(
      name: "AsusSmartInputDBKit",
      dependencies: [
        .product(name: "CSQLite3Lib", package: "CSQLite3Lib"),
      ]
    ),
    .target(
      name: "OtherIMEDataReader",
      dependencies: [
        "KeyKeyUserDBKit",
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
    .testTarget(
      name: "AsusSmartInputDBKitTests",
      dependencies: [
        "AsusSmartInputDBKit",
        .product(name: "CSQLite3Lib", package: "CSQLite3Lib"),
      ]
    ),
  ]
)
```

- [ ] **Step 2: 寫失敗的測試**

建立 `Packages/vChewing_OtherIMEDataReader/Tests/AsusSmartInputDBKitTests/AsusReadingTests.swift`：

```swift
// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Testing

@testable import AsusSmartInputDBKit

/// ASUS 智慧輸入法連寫注音串的切分測試。音節以聲調符號結尾；空白代表陰平且不寫入唯音讀音。
@Suite
struct AsusReadingTests {
  @Test
  func testSplit_MultiSyllableWithLevelToneInMiddle() {
    let result = AsusSmartInputDBKit.AsusReading.splitSyllables("ㄨˇㄘㄢ ㄉㄧㄥˋㄕˊ")
    #expect(result == ["ㄨˇ", "ㄘㄢ", "ㄉㄧㄥˋ", "ㄕˊ"])
  }

  @Test
  func testSplit_TrailingLevelTone() {
    #expect(AsusSmartInputDBKit.AsusReading.splitSyllables("ㄧㄝˋㄑㄧㄢ ") == ["ㄧㄝˋ", "ㄑㄧㄢ"])
  }

  @Test
  func testSplit_NeutralTone() {
    #expect(AsusSmartInputDBKit.AsusReading.splitSyllables("ㄨㄢˊㄉㄜ˙") == ["ㄨㄢˊ", "ㄉㄜ˙"])
  }

  @Test
  func testSplit_SingleSyllable() {
    #expect(AsusSmartInputDBKit.AsusReading.splitSyllables("ㄨㄛˇ") == ["ㄨㄛˇ"])
    #expect(AsusSmartInputDBKit.AsusReading.splitSyllables("ㄍㄨㄟ ") == ["ㄍㄨㄟ"])
  }

  @Test
  func testSplit_IncompleteTailIsRejected() {
    #expect(AsusSmartInputDBKit.AsusReading.splitSyllables("ㄒㄧㄢˋㄊㄨ") == nil)
  }

  @Test
  func testSplit_EmptyAndDanglingToneAreRejected() {
    #expect(AsusSmartInputDBKit.AsusReading.splitSyllables("") == nil)
    #expect(AsusSmartInputDBKit.AsusReading.splitSyllables(" ") == nil)
    #expect(AsusSmartInputDBKit.AsusReading.splitSyllables("ˇㄨㄛ") == nil)
  }
}
```

- [ ] **Step 3: 執行測試確認失敗（編譯錯誤）**

Run:
```bash
swift test --package-path Packages/vChewing_OtherIMEDataReader --filter AsusReadingTests 2>&1 | tail -15
```
Expected: 編譯錯誤，`AsusSmartInputDBKit` 模組或 `AsusReading` 不存在。

- [ ] **Step 4: 建立 AsusSmartInputDBKit.swift**

```swift
// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

/// AsusSmartInputDBKit - ASUS 智慧輸入法使用者學習資料庫的唯讀讀取器。
///
/// 只接受已解密的 SQLite 檔（`*_Dictionary_Customized_decrypted.db`）；本套件不含任何金鑰或解密實作。
/// 三種檔案以表名判別：`ZhuYin_record_tsi_CH`（中文，D3）、`word_record_EN`（英文，D4）、
/// `Rollback_RB`（中英解讀偏好，D5）。逐程式表以 `_CH`／`_EN`／`_RB` 後綴列舉。
public enum AsusSmartInputDBKit {
  /// 資料庫種類。
  public enum DatabaseKind: Sendable, Equatable {
    case zhuyin
    case english
    case mix
  }

  /// 資料列的來源表。
  public enum EntrySource: Hashable, Sendable {
    case record
    case hiddenRecord
    case userCustomized
    case userPersonalized
    case properNouns
    case perApp(table: String)
  }

  /// D3 中文表的一列。
  public struct ChineseEntry: Hashable, Sendable {
    public init(phrase: String, rawReading: String, factoryCount: Int, userCount: Int, source: EntrySource) {
      self.phrase = phrase
      self.rawReading = rawReading
      self.factoryCount = factoryCount
      self.userCount = userCount
      self.source = source
    }

    /// `tsi` 欄。
    public let phrase: String
    /// `bpmf` 欄原文（連寫注音，空白為陰平）。
    public let rawReading: String
    /// `count` 欄（ASUS 原廠詞頻，僅供報告）。
    public let factoryCount: Int
    /// `user_count` 欄。
    public let userCount: Int
    public let source: EntrySource
  }

  /// D3 `shortcut` 表的一列。
  public struct ShortcutEntry: Hashable, Sendable {
    public init(phrase: String, keys: String) {
      self.phrase = phrase
      self.keys = keys
    }

    public let phrase: String
    public let keys: String
  }

  /// D4 英文表的一列。
  public struct EnglishEntry: Hashable, Sendable {
    public init(word: String, factoryCount: Int, userCount: Int, source: EntrySource) {
      self.word = word
      self.factoryCount = factoryCount
      self.userCount = userCount
      self.source = source
    }

    public let word: String
    public let factoryCount: Int
    public let userCount: Int
    public let source: EntrySource
  }

  /// D5 `Rollback_RB` 表的一列。
  public struct RollbackEntry: Hashable, Sendable {
    public init(keySequence: String, interpretation: String, context: String, count: Int, source: EntrySource) {
      self.keySequence = keySequence
      self.interpretation = interpretation
      self.context = context
      self.count = count
      self.source = source
    }

    /// `engvkey` 欄：該段落的原始鍵序。
    public let keySequence: String
    /// `prefstring` 欄：使用者選定的解讀（字面）。
    public let interpretation: String
    /// `prefixstring` 欄：前文；NULL 視為空字串。
    public let context: String
    /// `count` 欄；NULL 視為 1。
    public let count: Int
    public let source: EntrySource
  }

  public enum DatabaseError: Error, Equatable {
    case openFailed(message: String)
    case notAnAsusDatabase
    case queryFailed(message: String)
  }
}
```

- [ ] **Step 5: 建立 AsusReading.swift**

```swift
// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

extension AsusSmartInputDBKit {
  /// ASUS 連寫注音串的切分。
  public enum AsusReading {
    /// 非陰平的聲調符號：出現時結束目前音節並附在音節尾。
    static let toneMarks: Set<Character> = ["ˊ", "ˇ", "ˋ", "˙"]

    /// 把連寫注音串切成唯音格式的讀音陣列。
    ///
    /// 規則：`ˊˇˋ˙` 結束一個音節並保留在音節尾；空白結束一個音節但不寫入（陰平在唯音無符號）。
    /// 空字串、聲調前無符號、尾端殘缺（最後一段沒有聲調結尾）皆回傳 nil。
    public static func splitSyllables(_ rawReading: String) -> [String]? {
      guard !rawReading.isEmpty else { return nil }
      var syllables: [String] = []
      var current = ""
      for character in rawReading {
        if character == " " {
          guard !current.isEmpty else { return nil }
          syllables.append(current)
          current.removeAll(keepingCapacity: true)
        } else if toneMarks.contains(character) {
          guard !current.isEmpty else { return nil }
          current.append(character)
          syllables.append(current)
          current.removeAll(keepingCapacity: true)
        } else {
          current.append(character)
        }
      }
      guard current.isEmpty else { return nil }
      return syllables.isEmpty ? nil : syllables
    }
  }
}
```

- [ ] **Step 6: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_OtherIMEDataReader --filter AsusReadingTests 2>&1 | tail -15
```
Expected: 6 個測試 PASS。

- [ ] **Step 7: Commit**

```bash
git add Packages/vChewing_OtherIMEDataReader
git commit -m "OtherIMEDataReader // AsusSmartInputDBKit: Add target skeleton and bopomofo syllable splitter.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 2: `AsusLearningDatabase` 讀取器

**Files:**
- Create: `Packages/vChewing_OtherIMEDataReader/Sources/AsusSmartInputDBKit/AsusLearningDatabase.swift`
- Create: `Packages/vChewing_OtherIMEDataReader/Tests/AsusSmartInputDBKitTests/AsusFixtureBuilder.swift`
- Test: `Packages/vChewing_OtherIMEDataReader/Tests/AsusSmartInputDBKitTests/AsusLearningDatabaseTests.swift`

**Interfaces:**
- Consumes: Task 1 的型別。
- Produces: `AsusSmartInputDBKit.AsusLearningDatabase`：`init(path: String) throws`、`let kind: DatabaseKind`、`let tableNames: [String]`、`fetchChineseEntries() throws -> [ChineseEntry]`、`fetchShortcuts() throws -> [ShortcutEntry]`、`fetchEnglishEntries() throws -> [EnglishEntry]`、`fetchRollbackEntries() throws -> [RollbackEntry]`。

- [ ] **Step 1: 建立測試用資料庫產生器**

`Packages/vChewing_OtherIMEDataReader/Tests/AsusSmartInputDBKitTests/AsusFixtureBuilder.swift`：

```swift
// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import CSQLite3Lib
import Foundation

/// 以 SQLite C API 在暫存目錄建立合成的 ASUS 資料庫檔。
enum AsusFixtureBuilder {
  struct Handle {
    let url: URL
    func remove() {
      try? FileManager.default.removeItem(at: url)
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
```

- [ ] **Step 2: 寫失敗的測試**

`Packages/vChewing_OtherIMEDataReader/Tests/AsusSmartInputDBKitTests/AsusLearningDatabaseTests.swift`：

```swift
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
```

- [ ] **Step 3: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_OtherIMEDataReader --filter AsusLearningDatabaseTests 2>&1 | tail -15
```
Expected: 編譯錯誤，`AsusLearningDatabase` 不存在。

- [ ] **Step 4: 建立 AsusLearningDatabase.swift**

```swift
// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import CSQLite3Lib
import Foundation

extension AsusSmartInputDBKit {
  /// 已解密 ASUS 學習資料庫的唯讀讀取器。所有 SQL 在私有 serial queue 上執行。
  public final class AsusLearningDatabase {
    // MARK: Lifecycle

    /// 以唯讀模式開檔、列舉表名並判別種類。
    /// - Throws: `DatabaseError.openFailed`（含非 SQLite 檔）、`.notAnAsusDatabase`、`.queryFailed`。
    public init(path: String) throws {
      var pointer: OpaquePointer?
      let rc = sqlite3_open_v2(path, &pointer, SQLITE_OPEN_READONLY, nil)
      guard rc == SQLITE_OK, let pointer else {
        let message = pointer.map { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 returned \(rc)"
        if let pointer { sqlite3_close(pointer) }
        throw DatabaseError.openFailed(message: message)
      }
      let names: [String]
      do {
        names = try Self.listTables(db: pointer)
      } catch {
        sqlite3_close(pointer)
        throw error
      }
      let detected: DatabaseKind
      if names.contains(Self.chineseMarkerTable) {
        detected = .zhuyin
      } else if names.contains(Self.englishMarkerTable) {
        detected = .english
      } else if names.contains(Self.rollbackMarkerTable) {
        detected = .mix
      } else {
        sqlite3_close(pointer)
        throw DatabaseError.notAnAsusDatabase
      }
      self.db = pointer
      self.tableNames = names
      self.kind = detected
    }

    deinit {
      sqlite3_close(db)
    }

    // MARK: Public

    public let kind: DatabaseKind
    /// `sqlite_master` 中所有 table 名稱。
    public let tableNames: [String]

    /// D3：四張全域表加所有逐程式表（`_CH` 後綴、非固定名者）。非中文檔回傳空陣列。
    public func fetchChineseEntries() throws -> [ChineseEntry] {
      guard kind == .zhuyin else { return [] }
      var results: [ChineseEntry] = []
      for (table, source) in sourceTables(fixed: Self.chineseTables, suffix: "_CH") {
        try forEachRow(sql: "SELECT tsi, bpmf, count, user_count FROM \(Self.quote(table));") { statement in
          results.append(.init(
            phrase: Self.text(statement, 0),
            rawReading: Self.text(statement, 1),
            factoryCount: Self.int(statement, 2, default: 0),
            userCount: Self.int(statement, 3, default: 0),
            source: source
          ))
        }
      }
      return results
    }

    /// D3 `shortcut` 表；不存在或非中文檔回傳空陣列。
    public func fetchShortcuts() throws -> [ShortcutEntry] {
      guard kind == .zhuyin, tableNames.contains("shortcut") else { return [] }
      var results: [ShortcutEntry] = []
      try forEachRow(sql: "SELECT phrase, keys FROM \"shortcut\";") { statement in
        results.append(.init(phrase: Self.text(statement, 0), keys: Self.text(statement, 1)))
      }
      return results
    }

    /// D4：三張全域表加所有逐程式表（`_EN` 後綴）。非英文檔回傳空陣列。
    public func fetchEnglishEntries() throws -> [EnglishEntry] {
      guard kind == .english else { return [] }
      var results: [EnglishEntry] = []
      for (table, source) in sourceTables(fixed: Self.englishTables, suffix: "_EN") {
        try forEachRow(sql: "SELECT word, count, user_count FROM \(Self.quote(table));") { statement in
          results.append(.init(
            word: Self.text(statement, 0),
            factoryCount: Self.int(statement, 1, default: 0),
            userCount: Self.int(statement, 2, default: 0),
            source: source
          ))
        }
      }
      return results
    }

    /// D5：`Rollback_RB` 加所有逐程式表（`_RB` 後綴）。非偏好檔回傳空陣列。
    public func fetchRollbackEntries() throws -> [RollbackEntry] {
      guard kind == .mix else { return [] }
      var results: [RollbackEntry] = []
      for (table, source) in sourceTables(fixed: Self.rollbackTables, suffix: "_RB") {
        try forEachRow(sql: "SELECT engvkey, prefstring, prefixstring, count FROM \(Self.quote(table));") { statement in
          results.append(.init(
            keySequence: Self.text(statement, 0),
            interpretation: Self.text(statement, 1),
            context: Self.text(statement, 2),
            count: Self.int(statement, 3, default: 1),
            source: source
          ))
        }
      }
      return results
    }

    // MARK: Internal

    static let chineseMarkerTable = "ZhuYin_record_tsi_CH"
    static let englishMarkerTable = "word_record_EN"
    static let rollbackMarkerTable = "Rollback_RB"

    static let chineseTables: [(name: String, source: EntrySource)] = [
      ("ZhuYin_record_tsi_CH", .record),
      ("ZhuYin_hidden_record_tsi_CH", .hiddenRecord),
      ("ZhuYin_user_customized_tsi_CH", .userCustomized),
      ("ZhuYin_user_personalized_tsi_CH", .userPersonalized),
    ]

    static let englishTables: [(name: String, source: EntrySource)] = [
      ("word_record_EN", .record),
      ("proper_nouns_record_EN", .properNouns),
      ("user_customized_EN", .userCustomized),
    ]

    static let rollbackTables: [(name: String, source: EntrySource)] = [
      ("Rollback_RB", .record),
    ]

    /// 以雙引號包覆識別字，內部的雙引號以兩個雙引號逃逸。
    static func quote(_ identifier: String) -> String {
      "\"" + identifier.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // MARK: Private

    private let db: OpaquePointer
    private let queue = DispatchQueue(label: "AsusLearningDatabase.\(UUID().uuidString)")

    private static func listTables(db: OpaquePointer) throws -> [String] {
      var statement: OpaquePointer?
      let sql = "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name;"
      let rc = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
      guard rc == SQLITE_OK, let statement else {
        let message = String(cString: sqlite3_errmsg(db))
        if rc == SQLITE_NOTADB || rc == SQLITE_CORRUPT {
          throw DatabaseError.openFailed(message: message)
        }
        throw DatabaseError.queryFailed(message: message)
      }
      defer { sqlite3_finalize(statement) }
      var names: [String] = []
      while true {
        let step = sqlite3_step(statement)
        if step == SQLITE_ROW {
          names.append(text(statement, 0))
        } else if step == SQLITE_DONE {
          break
        } else {
          let message = String(cString: sqlite3_errmsg(db))
          if step == SQLITE_NOTADB || step == SQLITE_CORRUPT {
            throw DatabaseError.openFailed(message: message)
          }
          throw DatabaseError.queryFailed(message: message)
        }
      }
      return names
    }

    /// 固定表（存在者）加上帶指定後綴、且不在固定名單內的逐程式表。
    private func sourceTables(
      fixed: [(name: String, source: EntrySource)],
      suffix: String
    )
      -> [(String, EntrySource)] {
      var list: [(String, EntrySource)] = []
      let fixedNames = Set(fixed.map(\.name))
      for entry in fixed where tableNames.contains(entry.name) {
        list.append((entry.name, entry.source))
      }
      for name in tableNames where name.hasSuffix(suffix) && !fixedNames.contains(name) {
        list.append((name, .perApp(table: name)))
      }
      return list
    }

    private func forEachRow(sql: String, _ handler: (OpaquePointer) -> ()) throws {
      try queue.sync {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
          throw DatabaseError.queryFailed(message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        while true {
          let step = sqlite3_step(statement)
          if step == SQLITE_ROW {
            handler(statement)
          } else if step == SQLITE_DONE {
            return
          } else {
            throw DatabaseError.queryFailed(message: String(cString: sqlite3_errmsg(db)))
          }
        }
      }
    }

    private static func text(_ statement: OpaquePointer, _ index: Int32) -> String {
      guard sqlite3_column_type(statement, index) != SQLITE_NULL,
            let cString = sqlite3_column_text(statement, index) else { return "" }
      return String(cString: cString)
    }

    private static func int(_ statement: OpaquePointer, _ index: Int32, default defaultValue: Int) -> Int {
      guard sqlite3_column_type(statement, index) != SQLITE_NULL else { return defaultValue }
      return Int(sqlite3_column_int64(statement, index))
    }
  }
}
```

- [ ] **Step 5: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_OtherIMEDataReader 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: `AsusSmartInputDBKitTests` 12 tests passed；無 warning／error 行。

- [ ] **Step 6: Commit**

```bash
git add Packages/vChewing_OtherIMEDataReader
git commit -m "OtherIMEDataReader // AsusSmartInputDBKit: Add read-only reader for decrypted ASUS learning databases.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 3: `LearningDBKit` 的 MAX 合併 API

**Files:**
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase+English.swift`
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LearningDBKit/UserLearningDatabase+Interpretation.swift`
- Test: `Packages/vChewing_LangModelAssembly/Tests/LearningDBKitTests/UserLearningDatabaseTests.swift`

**Interfaces:**
- Consumes: 既有 `queue`、`connection`、`englishCache`、`interpretationCache`、`ensureEnglishScopeLoadedLocked`／`ensureInterpretationScopeLoadedLocked`（private，同檔可用）、`Self.uniqueScopes`、`Self.log`。
- Produces:
  - `public func mergeEnglishWordUsage(_ word: String, typedForm: String, userCount: Int, scopes: [String], now: Double)`
  - `public func mergeInterpretation(keyseq: String, context: String, interpretation: String, count: Int, scopes: [String], now: Double)`

- [ ] **Step 1: 寫失敗的測試**

在 `UserLearningDatabaseTests.swift` 的 struct 內追加：

```swift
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
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter UserLearningDatabaseTests 2>&1 | tail -20
```
Expected: 編譯錯誤，`mergeEnglishWordUsage` 不存在。

- [ ] **Step 3: 在 `UserLearningDatabase+English.swift` 的 `// MARK: Public` 區塊加入**

```swift
  /// 批次匯入用：不存在則插入；存在則 `user_count = MAX(既有, 新值)`，原形與時間一律更新。
  /// 同步執行（含 SQL），完成後即可見；空字串或非正計數忽略。
  public func mergeEnglishWordUsage(_ word: String, typedForm: String, userCount: Int, scopes: [String], now: Double) {
    guard !word.isEmpty, userCount > 0 else { return }
    let targets = Self.uniqueScopes(scopes)
    queue.sync {
      for scope in targets {
        ensureEnglishScopeLoadedLocked(scope)
        let previous = englishCache[scope]?[word]
        let merged = EnglishWordUsage(
          scope: scope,
          word: word,
          typedForm: typedForm,
          userCount: Swift.max(previous?.userCount ?? 0, userCount),
          updateTime: now
        )
        englishCache[scope, default: [:]][word] = merged
        do {
          try mergeEnglishLocked(merged)
        } catch {
          Self.log("english merge failed for scope \(scope): \(error)")
        }
      }
    }
  }
```

並在 `// MARK: Private` 區塊加入：

```swift
  private func mergeEnglishLocked(_ usage: EnglishWordUsage) throws {
    let statement = try connection.prepare(
      """
      INSERT INTO english_word_usage (scope, word, typed_form, user_count, update_time)
      VALUES (?1, ?2, ?3, ?4, ?5)
      ON CONFLICT (scope, word) DO UPDATE SET
        typed_form = excluded.typed_form,
        user_count = MAX(english_word_usage.user_count, excluded.user_count),
        update_time = excluded.update_time;
      """
    )
    statement.bind(1, usage.scope)
    statement.bind(2, usage.word)
    statement.bind(3, usage.typedForm)
    statement.bind(4, usage.userCount)
    statement.bind(5, usage.updateTime)
    try statement.run()
  }
```

- [ ] **Step 4: 在 `UserLearningDatabase+Interpretation.swift` 的 `// MARK: Public` 區塊加入**

```swift
  /// 批次匯入用：不存在則插入；存在則 `count = MAX(既有, 新值)`，時間更新。同步執行；空 keyseq、空解讀或非正計數忽略。
  public func mergeInterpretation(
    keyseq: String,
    context: String,
    interpretation: String,
    count: Int,
    scopes: [String],
    now: Double
  ) {
    guard !keyseq.isEmpty, !interpretation.isEmpty, count > 0 else { return }
    let targets = Self.uniqueScopes(scopes)
    queue.sync {
      for scope in targets {
        ensureInterpretationScopeLoadedLocked(scope)
        var records = interpretationCache[scope]?[keyseq] ?? []
        let existingIndex = records.firstIndex {
          $0.context == context && $0.interpretation == interpretation
        }
        let previousCount = existingIndex.map { records[$0].count } ?? 0
        let merged = InterpretationRecord(
          scope: scope,
          keyseq: keyseq,
          context: context,
          interpretation: interpretation,
          count: Swift.max(previousCount, count),
          updateTime: now
        )
        if let existingIndex {
          records[existingIndex] = merged
        } else {
          records.append(merged)
        }
        interpretationCache[scope, default: [:]][keyseq] = records
        do {
          try mergeInterpretationLocked(merged)
        } catch {
          Self.log("interpretation merge failed for scope \(scope): \(error)")
        }
      }
    }
  }
```

並在 `// MARK: Private` 區塊加入：

```swift
  private func mergeInterpretationLocked(_ record: InterpretationRecord) throws {
    let statement = try connection.prepare(
      """
      INSERT INTO interpretation_preference (scope, keyseq, context, interpretation, count, update_time)
      VALUES (?1, ?2, ?3, ?4, ?5, ?6)
      ON CONFLICT (scope, keyseq, context, interpretation) DO UPDATE SET
        count = MAX(interpretation_preference.count, excluded.count),
        update_time = excluded.update_time;
      """
    )
    statement.bind(1, record.scope)
    statement.bind(2, record.keyseq)
    statement.bind(3, record.context)
    statement.bind(4, record.interpretation)
    statement.bind(5, record.count)
    statement.bind(6, record.updateTime)
    try statement.run()
  }
```

- [ ] **Step 5: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 三行 `Test run with`（16、20、122），無 warning／error 行。

- [ ] **Step 6: Commit**

```bash
git add Packages/vChewing_LangModelAssembly
git commit -m "LMAssembly // LearningDBKit: Add MAX-merging import APIs for words and preferences.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 4: `LMInstantiator` 匯入 facade

**Files:**
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_LearningDBExtension.swift`
- Test: `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMLearningDBTests.swift`

**Interfaces:**
- Consumes: Task 3 的 `mergeEnglishWordUsage`、`mergeInterpretation`；既有 `Self.learningDB`、`Self.isEligibleEnglishWordKey`、`Self.mtxRuntimeEnglishGeneration`、`Self.interpretationTokenEnglish`／`Phonetic`。
- Produces（皆 public）：
  - `static var isLearningDatabaseOpen: Bool`
  - `struct LearnedEnglishWordImport: Sendable { word, typedForm: String; userCount: Int }`
  - `struct InterpretationPreferenceImport: Sendable { keyseq, context: String; prefersEnglish: Bool; count: Int }`
  - `func importLearnedEnglishWords(_ rows: [LearnedEnglishWordImport]) -> Int`
  - `func importInterpretationPreferences(_ rows: [InterpretationPreferenceImport]) -> Int`

- [ ] **Step 1: 寫失敗的測試**

在 `LMLearningDBTests.swift` 追加：

```swift
  // MARK: - 批次匯入 facade

  @Test
  func testImport_EnglishWordsMergeGloballyAndBumpGeneration() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    #expect(LMAssembly.LMInstantiator.isLearningDatabaseOpen)
    let instance = LMAssembly.LMInstantiator().setOptions {
      $0.isEnglishWordsEnabled = true
      $0.currentAppScope = "com.example.app"
    }
    let generationBefore = LMAssembly.LMInstantiator.mtxRuntimeEnglishGeneration.value
    let imported = instance.importLearnedEnglishWords([
      .init(word: "skill", typedForm: "skill", userCount: 9),
      .init(word: "Linux", typedForm: "Linux", userCount: 5), // 大寫 → 不合規，略過。
      .init(word: "run build", typedForm: "run build", userCount: 1),
      .init(word: "zero", typedForm: "zero", userCount: 0),
    ])
    #expect(imported == 1)
    #expect(LMAssembly.LMInstantiator.mtxRuntimeEnglishGeneration.value != generationBefore)
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    // 只寫全域，不寫目前 app 範圍。
    #expect(db.englishWordUsage(word: "skill", scope: "")?.userCount == 9)
    #expect(db.englishWordUsage(word: "skill", scope: "com.example.app") == nil)
    // 冪等。
    #expect(instance.importLearnedEnglishWords([.init(word: "skill", typedForm: "skill", userCount: 9)]) == 1)
    #expect(db.englishWordUsage(word: "skill", scope: "")?.userCount == 9)
  }

  @Test
  func testImport_PreferencesUseTokensAndMerge() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    let imported = instance.importInterpretationPreferences([
      .init(keyseq: "AI", context: "我", prefersEnglish: true, count: 5),
      .init(keyseq: "ai", context: "你", prefersEnglish: false, count: 1),
      .init(keyseq: "", context: "", prefersEnglish: true, count: 1),
    ])
    #expect(imported == 2)
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "我") == true)
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "你") == false)
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    #expect(db.interpretations(keyseq: "ai", context: "我", scope: "").first?.count == 5)
  }

  @Test
  func testImport_DisabledFlagOrClosedDatabaseReturnsZero() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    let disabled = LMAssembly.LMInstantiator()
    #expect(disabled.importLearnedEnglishWords([.init(word: "skill", typedForm: "skill", userCount: 1)]) == 0)
    #expect(disabled.importInterpretationPreferences([.init(keyseq: "ai", context: "", prefersEnglish: true, count: 1)]) == 0)
    LMAssembly.LMInstantiator.closeLearningDatabase()
    #expect(!LMAssembly.LMInstantiator.isLearningDatabaseOpen)
    let enabled = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    #expect(enabled.importLearnedEnglishWords([.init(word: "skill", typedForm: "skill", userCount: 1)]) == 0)
  }
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter LMLearningDBTests 2>&1 | tail -20
```
Expected: 編譯錯誤，`importLearnedEnglishWords` 不存在。

- [ ] **Step 3: 在 `LMInstantiator_LearningDBExtension.swift` 加入**

在 `// MARK: Public` 區塊（`clearLearningData()` 之後）加入：

```swift
  /// 學習資料庫是否已開啟（開檔失敗或尚未開檔時為 false）。
  public static var isLearningDatabaseOpen: Bool { learningDB != nil }

  /// 批次匯入用的英文詞使用計數列。
  public struct LearnedEnglishWordImport: Sendable {
    public init(word: String, typedForm: String, userCount: Int) {
      self.word = word
      self.typedForm = typedForm
      self.userCount = userCount
    }

    public let word: String
    public let typedForm: String
    public let userCount: Int
  }

  /// 批次匯入用的解讀偏好列。
  public struct InterpretationPreferenceImport: Sendable {
    public init(keyseq: String, context: String, prefersEnglish: Bool, count: Int) {
      self.keyseq = keyseq
      self.context = context
      self.prefersEnglish = prefersEnglish
      self.count = count
    }

    public let keyseq: String
    public let context: String
    public let prefersEnglish: Bool
    public let count: Int
  }

  /// 批次匯入英文詞使用計數到全域範圍（`user_count` 取 MAX）。
  /// - Returns: 實際寫入筆數；功能關閉、磁帶模式或資料庫未開啟時為 0。
  @discardableResult
  public func importLearnedEnglishWords(_ rows: [LearnedEnglishWordImport]) -> Int {
    guard config.isEnglishWordsEnabled, !config.isCassetteEnabled, let db = Self.learningDB else { return 0 }
    let now = Date().timeIntervalSince1970
    var imported = 0
    for row in rows {
      guard Self.isEligibleEnglishWordKey(row.word), row.userCount > 0 else { continue }
      db.mergeEnglishWordUsage(row.word, typedForm: row.typedForm, userCount: row.userCount, scopes: [""], now: now)
      imported += 1
    }
    if imported > 0 {
      Self.mtxRuntimeEnglishGeneration.value &+= 1
    }
    return imported
  }

  /// 批次匯入解讀偏好到全域範圍（`count` 取 MAX）。
  /// - Returns: 實際寫入筆數；功能關閉或資料庫未開啟時為 0。
  @discardableResult
  public func importInterpretationPreferences(_ rows: [InterpretationPreferenceImport]) -> Int {
    guard config.isEnglishWordsEnabled, let db = Self.learningDB else { return 0 }
    let now = Date().timeIntervalSince1970
    var imported = 0
    for row in rows {
      let keyseq = row.keyseq.lowercased()
      guard !keyseq.isEmpty, row.count > 0 else { continue }
      db.mergeInterpretation(
        keyseq: keyseq,
        context: row.context,
        interpretation: row.prefersEnglish ? Self.interpretationTokenEnglish : Self.interpretationTokenPhonetic,
        count: row.count,
        scopes: [""],
        now: now
      )
      imported += 1
    }
    return imported
  }
```

- [ ] **Step 4: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 16、20、125 全部通過，無 warning／error 行。

- [ ] **Step 5: Commit**

```bash
git add Packages/vChewing_LangModelAssembly
git commit -m "LMAssembly // LearningDB: Add batch import facades for learned words and preferences.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 5: `LMMgr` 匯入協調器、報告、D4／D5 與 shortcut 分流

**Files:**
- Modify: `Packages/vChewing_MainAssembly4Darwin/Package.swift`
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_KimoDataParser.swift`（`batchImportUserPhrasePairs` 改 internal）
- Create: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_AsusDataImporter.swift`
- Create: `Packages/vChewing_MainAssembly4Darwin/Tests/MainAssembly4DarwinTests/ComponentsForTests/AsusFixtureDatabases.swift`
- Test: `Packages/vChewing_MainAssembly4Darwin/Tests/MainAssembly4DarwinTests/MainAssemblyTests_AsusImport.swift`

**Interfaces:**
- Consumes: Task 2 的 `AsusSmartInputDBKit.AsusLearningDatabase` 與型別；Task 4 的 `isLearningDatabaseOpen`、`importLearnedEnglishWords`、`importInterpretationPreferences`；既有 `LMMgr.shared.performSyncTaskBypassingCassetteMode`、`OtherIMEDataImportError`、`UserPhraseInsertable`（`isValid`、`isDuplicated`、`crossConverted`、`description`）、`LMMgr.chkUserLMFilesExist(_:)`、`LMMgr.loadUserPhrasesData(type:async:)`、`Broadcaster.shared.postEventForReloadingPhraseEditor()`、`LMInstantiator.memorizePerception(_:timestamp:saveCallback:)`、`LMInstantiator.savePOMData(toURL:)`。
- Produces（`extension LMMgr`，皆 internal 除註明 public）：
  - `public struct AsusImportReport: Equatable`（欄位見下）與 `public var summaryText: String`
  - `public static func importAsusSmartInputData(urls: [URL]) throws -> AsusImportReport`
  - `enum PhraseCollectResult { case added, alreadyPresent, invalid }`
  - `struct AsusImportBatch { var phrasesCHT, phrasesCHS: [UserPhraseInsertable]; var pendingPOM: [(ngramKey: String, candidate: String, repeats: Int)]; mutating func collectPhrase(_:) -> PhraseCollectResult }`
  - `static func processShortcuts(in:report:batch:) throws`、`static func processEnglish(in:langModel:report:batch:) throws`、`static func processRollback(in:langModel:report:) throws`、`static func finalizeImport(batch:report:langModel:) throws`
  - `static func isEligibleEnglishKey(_:) -> Bool`、`static func isEnglishInterpretation(_:) -> Bool`
  - Task 6 會在 `.zhuyin` 分支加入 `processChineseEntries` 的呼叫。

- [ ] **Step 1: 修改 MainAssembly 的 Package.swift**

在 `dependencies` 陣列加入（任一位置）：

```swift
    .package(path: "../CSQLite3Lib"), // 單元測試建立合成 ASUS 資料庫所需。
```

在主 target `MainAssembly4Darwin` 的 `dependencies` 內、`.product(name: "OtherIMEDataReader", package: "vChewing_OtherIMEDataReader"),` 之後加入：

```swift
        .product(name: "AsusSmartInputDBKit", package: "vChewing_OtherIMEDataReader"),
```

在 `MainAssembly4DarwinTests` 的 `dependencies` 內加入：

```swift
        .product(name: "CSQLite3Lib", package: "CSQLite3Lib"),
```

- [ ] **Step 2: 建立測試用合成資料庫產生器**

`Packages/vChewing_MainAssembly4Darwin/Tests/MainAssembly4DarwinTests/ComponentsForTests/AsusFixtureDatabases.swift`：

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
}
```

- [ ] **Step 3: 寫失敗的測試**

`Packages/vChewing_MainAssembly4Darwin/Tests/MainAssembly4DarwinTests/MainAssemblyTests_AsusImport.swift`：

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
import Testing

@testable import MainAssembly4Darwin

// MARK: - ASUS 智慧輸入法學習資料匯入器

extension MainAssemblyTests {
  /// 備份兩個模式的使用者片語檔，回傳還原用 closure。
  func backupUserPhrases() -> () -> () {
    let cht = LMMgr.shared.retrieveData(mode: .imeModeCHT, type: .thePhrases)
    let chs = LMMgr.shared.retrieveData(mode: .imeModeCHS, type: .thePhrases)
    return {
      LMMgr.saveData(mode: .imeModeCHT, type: .thePhrases, data: cht)
      LMMgr.saveData(mode: .imeModeCHS, type: .thePhrases, data: chs)
    }
  }

  /// D4 與 D5 進入子專案 A 的學習資料庫（MAX 合併、全域範圍），不合規者略過；重複匯入冪等。
  @Test
  func test_AsusImport_EnglishAndPreferencesMergeIntoLearningDatabase() throws {
    testHandler.prefs.mixedAlphanumericalEnabled = true
    testHandler.prefs.englishLexiconDetectionEnabled = true
    LMMgr.syncLMPrefs()
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    let restorePhrases = backupUserPhrases()
    defer {
      restorePhrases()
      LMAssembly.LMInstantiator.closeLearningDatabase()
      testHandler.prefs.mixedAlphanumericalEnabled = false
      LMMgr.syncLMPrefs()
    }
    let english = try AsusFixtureDatabases.make(named: "english", sql: AsusFixtureDatabases.englishSchemaAndRows)
    let mix = try AsusFixtureDatabases.make(named: "mix", sql: AsusFixtureDatabases.mixSchemaAndRows)
    defer {
      english.remove()
      mix.remove()
    }

    let report = try LMMgr.importAsusSmartInputData(urls: [english.url, mix.url])

    #expect(report.filesProcessed == 2)
    #expect(report.filesRejected == 0)
    #expect(!report.learningDatabaseUnavailable)
    #expect(!report.englishFeatureDisabled)
    // skill（MAX 6, 9 → 9）、linux 合併；"run build" 略過。
    #expect(report.englishMerged == 2)
    #expect(report.englishSkipped == 1)
    // user_customized_EN 的 email 不符合英文 key 規則。
    #expect(report.englishCustomizedImported == 0)
    #expect(report.englishCustomizedSkipped == 1)
    // (ai,我)=MAX(2,5)=5 english、(ai,你) phonetic、(su3,"") english；空 keyseq 略過。
    #expect(report.preferencesMerged == 3)
    #expect(report.preferencesSkipped == 1)

    let langModel = Shared.InputMode.imeModeCHT.langModel
    #expect(langModel.hasUnigramsForFast(keyArray: ["skill"]))
    #expect(langModel.hasUnigramsForFast(keyArray: ["linux"]))
    #expect(langModel.fetchInterpretationPreference(keyseq: "ai", context: "我") == true)
    #expect(langModel.fetchInterpretationPreference(keyseq: "ai", context: "你") == false)
    #expect(langModel.fetchInterpretationPreference(keyseq: "su3", context: "") == true)

    // 冪等：再匯入一次，分數（由 user_count 推得的加成）不變。
    let scoreBefore = langModel.unigramsFor(keyArray: ["skill"]).first?.probability
    let second = try LMMgr.importAsusSmartInputData(urls: [english.url, mix.url])
    #expect(second.englishMerged == 2)
    #expect(langModel.unigramsFor(keyArray: ["skill"]).first?.probability == scoreBefore)
  }

  /// 英文詞彙偵測關閉時，D4／D5 全數計入略過並在報告標示。
  @Test
  func test_AsusImport_EnglishFeatureDisabledSkipsLearningRows() throws {
    testHandler.prefs.mixedAlphanumericalEnabled = false
    LMMgr.syncLMPrefs()
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let english = try AsusFixtureDatabases.make(named: "english", sql: AsusFixtureDatabases.englishSchemaAndRows)
    defer { english.remove() }

    let report = try LMMgr.importAsusSmartInputData(urls: [english.url])

    #expect(report.englishFeatureDisabled)
    #expect(report.englishMerged == 0)
    #expect(report.englishSkipped == 3) // skill、linux 因功能關閉略過；"run build" 不合規。
  }

  /// 非 ASUS 結構與非 SQLite 檔案被拒絕但不中止；空清單拋錯。
  @Test
  func test_AsusImport_RejectsUnrelatedAndGarbageFiles() throws {
    let unrelated = try AsusFixtureDatabases.make(named: "unrelated", sql: AsusFixtureDatabases.unrelatedSchema)
    let garbage = try AsusFixtureDatabases.makeGarbage(named: "garbage")
    defer {
      unrelated.remove()
      garbage.remove()
    }

    let report = try LMMgr.importAsusSmartInputData(urls: [unrelated.url, garbage.url])
    #expect(report.filesProcessed == 0)
    #expect(report.filesRejected == 2)
    #expect(report.rejectedFileMessages.count == 2)
    #expect(report.summaryText.contains(unrelated.url.lastPathComponent))

    #expect(throws: LMMgr.OtherIMEDataImportError.self) {
      try LMMgr.importAsusSmartInputData(urls: [])
    }
  }
}
```

- [ ] **Step 4: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin --filter test_AsusImport 2>&1 | tail -20
```
Expected: 編譯錯誤，`importAsusSmartInputData` 不存在。（此套件首次建置需解析遠端 lexicon plugin，若因網路失敗請回報，不要改 manifest。）

- [ ] **Step 5: `LMMgr_KimoDataParser.swift`：把 `private static func batchImportUserPhrasePairs(` 改為 `static func batchImportUserPhrasePairs(`**

其餘不變。

- [ ] **Step 6: 建立 `LMMgr_AsusDataImporter.swift`**

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import AsusSmartInputDBKit
import Foundation

// MARK: - 匯入 ASUS 智慧輸入法學習資料（D3 中文、D4 英文、D5 中英解讀偏好）

extension LMMgr {
  // MARK: Public

  /// 匯入結果。各欄位對應規格第 6 節的分流。
  public struct AsusImportReport: Equatable {
    public init() {}

    public var filesProcessed = 0
    public var filesRejected = 0
    public var chineseToPOM = 0
    public var chineseToPhrases = 0
    public var chineseAlreadyDefault = 0
    public var chineseInvalidReading = 0
    public var chineseSingleCharSkipped = 0
    public var shortcutsImported = 0
    public var shortcutsSkipped = 0
    public var englishMerged = 0
    public var englishSkipped = 0
    public var englishCustomizedImported = 0
    public var englishCustomizedSkipped = 0
    public var preferencesMerged = 0
    public var preferencesSkipped = 0
    /// 片語（中文、shortcut、英文自訂）已存在於片語檔或本批次而未重寫的筆數。
    public var phrasesAlreadyPresent = 0
    /// 子專案 A 的學習資料庫未開啟：D4／D5 全數略過。
    public var learningDatabaseUnavailable = false
    /// 英文詞彙偵測功能關閉：D4／D5 全數略過。
    public var englishFeatureDisabled = false
    public var rejectedFileMessages: [String] = []

    /// 以 i18n 鍵組成的多行摘要（翻譯需在 VanguardLexicon 模板倉庫補上）。
    public var summaryText: String {
      var lines: [String] = []
      lines.append(String(
        format: "i18n:settings.importFromAsusSmartInput.report.files:%@%@".i18n,
        filesProcessed.description, filesRejected.description
      ))
      lines.append(String(
        format: "i18n:settings.importFromAsusSmartInput.report.chinese:%@%@%@%@%@".i18n,
        chineseToPOM.description, chineseToPhrases.description, chineseAlreadyDefault.description,
        chineseInvalidReading.description, chineseSingleCharSkipped.description
      ))
      lines.append(String(
        format: "i18n:settings.importFromAsusSmartInput.report.shortcuts:%@%@".i18n,
        shortcutsImported.description, shortcutsSkipped.description
      ))
      lines.append(String(
        format: "i18n:settings.importFromAsusSmartInput.report.english:%@%@%@%@".i18n,
        englishMerged.description, englishSkipped.description,
        englishCustomizedImported.description, englishCustomizedSkipped.description
      ))
      lines.append(String(
        format: "i18n:settings.importFromAsusSmartInput.report.preferences:%@%@".i18n,
        preferencesMerged.description, preferencesSkipped.description
      ))
      if phrasesAlreadyPresent > 0 {
        lines.append(String(
          format: "i18n:settings.importFromAsusSmartInput.report.phrasesAlreadyPresent:%@".i18n,
          phrasesAlreadyPresent.description
        ))
      }
      if learningDatabaseUnavailable {
        lines.append("i18n:settings.importFromAsusSmartInput.report.learningDBUnavailable".i18n)
      }
      if englishFeatureDisabled {
        lines.append("i18n:settings.importFromAsusSmartInput.report.englishFeatureDisabled".i18n)
      }
      if chineseToPOM > 0 {
        lines.append("i18n:settings.importFromAsusSmartInput.report.pomNote".i18n)
      }
      lines.append(contentsOf: rejectedFileMessages)
      return lines.joined(separator: "\n")
    }
  }

  /// 匯入一或多個已解密的 ASUS 智慧輸入法使用者資料庫。
  ///
  /// 每個檔案依表名判別種類並分流；單檔錯誤記入報告後繼續。全部處理完後一次寫入片語檔、
  /// 重載使用者片語、寫入 POM 並存檔。
  /// - Throws: `urls` 為空 → `OtherIMEDataImportError.dataExtractionFailureMsg`；
  ///   片語檔寫入失敗 → `OtherIMEDataImportError.lexiconWritingFailure`。
  public static func importAsusSmartInputData(urls: [URL]) throws -> AsusImportReport {
    guard !urls.isEmpty else {
      throw OtherIMEDataImportError.dataExtractionFailureMsg("No database files were given.")
    }
    var report = AsusImportReport()
    var batch = AsusImportBatch()
    let langModel = Shared.InputMode.imeModeCHT.langModel
    report.learningDatabaseUnavailable = !LMAssembly.LMInstantiator.isLearningDatabaseOpen
    report.englishFeatureDisabled = !langModel.config.isEnglishWordsEnabled
    try shared.performSyncTaskBypassingCassetteMode {
      for url in urls {
        // 使用者透過檔案選取面板給的 URL 是 security-scoped 的；命令列路徑則回傳 false，無副作用。
        let securityScopedAccessStarted = url.startAccessingSecurityScopedResource()
        defer {
          if securityScopedAccessStarted {
            url.stopAccessingSecurityScopedResource()
          }
        }
        do {
          guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw AsusSmartInputDBKit.DatabaseError.openFailed(message: "File not readable: \(url.path)")
          }
          let database = try AsusSmartInputDBKit.AsusLearningDatabase(path: url.path)
          switch database.kind {
          case .zhuyin:
            try processShortcuts(in: database, report: &report, batch: &batch)
          case .english:
            try processEnglish(in: database, langModel: langModel, report: &report, batch: &batch)
          case .mix:
            try processRollback(in: database, langModel: langModel, report: &report)
          }
          report.filesProcessed += 1
        } catch {
          report.filesRejected += 1
          report.rejectedFileMessages.append("\(url.lastPathComponent): \(describeImportError(error))")
        }
      }
      try finalizeImport(batch: batch, report: &report, langModel: langModel)
    }
    return report
  }

  // MARK: Internal

  enum PhraseCollectResult {
    case added
    case alreadyPresent
    case invalid
  }

  /// 一次匯入期間累積的待寫入內容。
  struct AsusImportBatch {
    var phrasesCHT: [UserPhraseInsertable] = []
    var phrasesCHS: [UserPhraseInsertable] = []
    var pendingPOM: [(ngramKey: String, candidate: String, repeats: Int)] = []

    private var seenDescriptions: Set<String> = []

    /// 收集一筆 CHT 片語及其跨轉 CHS 片語；片語檔已有或本批次已有者不重複。
    mutating func collectPhrase(_ phraseCHT: UserPhraseInsertable) -> PhraseCollectResult {
      guard phraseCHT.isValid else { return .invalid }
      guard !phraseCHT.isDuplicated, seenDescriptions.insert(phraseCHT.description).inserted else {
        return .alreadyPresent
      }
      phrasesCHT.append(phraseCHT)
      let phraseCHS = phraseCHT.crossConverted
      if phraseCHS.isValid, !phraseCHS.isDuplicated {
        phrasesCHS.append(phraseCHS)
      }
      return .added
    }
  }

  /// 英文 key 正規形式：非空、全小寫 ASCII 字母。
  static func isEligibleEnglishKey(_ key: String) -> Bool {
    !key.isEmpty && key.unicodeScalars.allSatisfy { (97 ... 122).contains($0.value) }
  }

  /// D5 的 `prefstring` 只含 ASCII 字母、數字、空白 → 視為英文解讀；否則為注音解讀。
  static func isEnglishInterpretation(_ text: String) -> Bool {
    !text.isEmpty && text.unicodeScalars.allSatisfy { scalar in
      scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == " ")
    }
  }

  /// D3 `shortcut`：key 小寫後符合英文 key 規則且片語不含空白者成為英文 key 使用者片語。
  static func processShortcuts(
    in database: AsusSmartInputDBKit.AsusLearningDatabase,
    report: inout AsusImportReport,
    batch: inout AsusImportBatch
  ) throws {
    for shortcut in try database.fetchShortcuts() {
      let key = shortcut.keys.lowercased()
      guard isEligibleEnglishKey(key), !shortcut.phrase.isEmpty,
            !shortcut.phrase.contains(where: \.isWhitespace) else {
        report.shortcutsSkipped += 1
        continue
      }
      switch batch.collectPhrase(.init(keyArray: [key], value: shortcut.phrase, inputMode: .imeModeCHT)) {
      case .added: report.shortcutsImported += 1
      case .alreadyPresent: report.phrasesAlreadyPresent += 1
      case .invalid: report.shortcutsSkipped += 1
      }
    }
  }

  /// D4：全域與逐程式表以 word 合併取最大 `user_count` 進學習資料庫；`user_customized_EN` 成為英文 key 片語。
  static func processEnglish(
    in database: AsusSmartInputDBKit.AsusLearningDatabase,
    langModel: LMAssembly.LMInstantiator,
    report: inout AsusImportReport,
    batch: inout AsusImportBatch
  ) throws {
    var maxCountByWord: [String: Int] = [:]
    var customizedWords: [String] = []
    for entry in try database.fetchEnglishEntries() {
      if entry.source == .userCustomized {
        customizedWords.append(entry.word)
        continue
      }
      maxCountByWord[entry.word] = Swift.max(maxCountByWord[entry.word] ?? 0, entry.userCount)
    }
    var rows: [LMAssembly.LMInstantiator.LearnedEnglishWordImport] = []
    for (word, count) in maxCountByWord.sorted(by: { $0.key < $1.key }) {
      guard isEligibleEnglishKey(word) else {
        report.englishSkipped += 1
        continue
      }
      rows.append(.init(word: word, typedForm: word, userCount: Swift.max(count, 1)))
    }
    if report.learningDatabaseUnavailable || report.englishFeatureDisabled {
      report.englishSkipped += rows.count
    } else {
      let imported = langModel.importLearnedEnglishWords(rows)
      report.englishMerged += imported
      report.englishSkipped += rows.count - imported
    }
    for word in customizedWords {
      let key = word.lowercased()
      guard isEligibleEnglishKey(key), !word.contains(where: \.isWhitespace) else {
        report.englishCustomizedSkipped += 1
        continue
      }
      switch batch.collectPhrase(.init(keyArray: [key], value: word, inputMode: .imeModeCHT)) {
      case .added: report.englishCustomizedImported += 1
      case .alreadyPresent: report.phrasesAlreadyPresent += 1
      case .invalid: report.englishCustomizedSkipped += 1
      }
    }
  }

  /// D5：以（keyseq 小寫, context）合併取最大 count，解讀依 `prefstring` 判為 english／phonetic。
  static func processRollback(
    in database: AsusSmartInputDBKit.AsusLearningDatabase,
    langModel: LMAssembly.LMInstantiator,
    report: inout AsusImportReport
  ) throws {
    struct PreferenceKey: Hashable {
      let keyseq: String
      let context: String
    }
    var best: [PreferenceKey: (interpretation: String, count: Int)] = [:]
    var emptyKeySequences = 0
    for entry in try database.fetchRollbackEntries() {
      let keyseq = entry.keySequence.lowercased()
      guard !keyseq.isEmpty else {
        emptyKeySequences += 1
        continue
      }
      let key = PreferenceKey(keyseq: keyseq, context: entry.context)
      let count = Swift.max(entry.count, 1)
      if let existing = best[key], existing.count >= count { continue }
      best[key] = (entry.interpretation, count)
    }
    let rows = best
      .sorted { ($0.key.keyseq, $0.key.context) < ($1.key.keyseq, $1.key.context) }
      .map { key, value in
        LMAssembly.LMInstantiator.InterpretationPreferenceImport(
          keyseq: key.keyseq,
          context: key.context,
          prefersEnglish: isEnglishInterpretation(value.interpretation),
          count: value.count
        )
      }
    report.preferencesSkipped += emptyKeySequences
    if report.learningDatabaseUnavailable || report.englishFeatureDisabled {
      report.preferencesSkipped += rows.count
    } else {
      let imported = langModel.importInterpretationPreferences(rows)
      report.preferencesMerged += imported
      report.preferencesSkipped += rows.count - imported
    }
  }

  /// 寫入片語檔並重載、寫入 POM 並存檔。
  static func finalizeImport(
    batch: AsusImportBatch,
    report: inout AsusImportReport,
    langModel: LMAssembly.LMInstantiator
  ) throws {
    if !batch.phrasesCHT.isEmpty || !batch.phrasesCHS.isEmpty {
      Shared.InputMode.validCases.forEach { _ = chkUserLMFilesExist($0) }
      guard batchImportUserPhrasePairs(allPhrasesCHT: batch.phrasesCHT, allPhrasesCHS: batch.phrasesCHS) else {
        throw OtherIMEDataImportError.lexiconWritingFailure
      }
      loadUserPhrasesData(async: false)
      Broadcaster.shared.postEventForReloadingPhraseEditor()
    }
    guard !batch.pendingPOM.isEmpty else { return }
    let now = Date().timeIntervalSince1970
    for item in batch.pendingPOM {
      for _ in 0 ..< item.repeats {
        // 逐筆不存檔，最後一次寫入即可。
        langModel.memorizePerception((ngramKey: item.ngramKey, candidate: item.candidate), timestamp: now, saveCallback: {})
      }
    }
    langModel.savePOMData()
  }

  // MARK: Private

  private static func describeImportError(_ error: Error) -> String {
    switch error as? AsusSmartInputDBKit.DatabaseError {
    case .notAnAsusDatabase?:
      return "i18n:settings.importFromAsusSmartInput.error.notAsus".i18n
    case let .openFailed(message)?:
      return "i18n:settings.importFromAsusSmartInput.error.openFailed".i18n + " " + message
    case let .queryFailed(message)?:
      return "i18n:settings.importFromAsusSmartInput.error.queryFailed".i18n + " " + message
    case nil:
      return error.localizedDescription
    }
  }
}
```

- [ ] **Step 7: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin --filter test_AsusImport 2>&1 | tail -20
```
Expected: 3 個測試 PASS。若 `test_AsusImport_EnglishAndPreferencesMergeIntoLearningDatabase` 對 `hasUnigramsForFast(["skill"])` 失敗，先確認 `LMMgr.syncLMPrefs()` 後 `Shared.InputMode.imeModeCHT.langModel.config.isEnglishWordsEnabled` 為 true（兩個偏好都須開啟）。

再跑整個套件：
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 70 tests passed，無 warning／error 行。

- [ ] **Step 8: Commit**

```bash
git add Packages/vChewing_MainAssembly4Darwin
git commit -m "MainAssembly // AsusImport: Add import coordinator with English, preference and shortcut routing.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 6: D3 中文分流（POM／使用者片語／略過）

**Files:**
- Create: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_AsusDataImporter_Chinese.swift`
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_AsusDataImporter.swift`（`.zhuyin` 分支）
- Modify: `Packages/vChewing_MainAssembly4Darwin/Tests/MainAssembly4DarwinTests/ComponentsForTests/AsusFixtureDatabases.swift`（加 `zhuyinSchemaAndRows`）
- Test: `Packages/vChewing_MainAssembly4Darwin/Tests/MainAssembly4DarwinTests/MainAssemblyTests_AsusImport.swift`

**Interfaces:**
- Consumes: Task 5 的 `AsusImportBatch`（`collectPhrase`、`pendingPOM`）、`AsusImportReport`；Task 1 的 `AsusReading.splitSyllables`；既有 `LMInstantiator.hasUnigramsForFast(keyArray:)`、`hasKeyValuePairFor(keyArray:value:factoryDictionaryOnly:)`、`unigramsFor(keyArray:)`。
- Produces: `static func processChineseEntries(in:langModel:report:batch:) throws`。

- [ ] **Step 1: 在 `AsusFixtureDatabases.swift` 加入中文合成資料**

測試詞庫（`LMATestsData.textMapTestCoreLMData`）對讀音 `ㄕㄨˋ` 的首選是「數」（−5.134），「樹」次之（−5.144）；`ㄕㄨˋ-ㄍㄨㄛˇ` 不存在。

```swift
  static let zhuyinSchemaAndRows = """
  CREATE TABLE 'ZhuYin_record_tsi_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'ZhuYin_hidden_record_tsi_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'ZhuYin_user_customized_tsi_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'ZhuYin_user_personalized_tsi_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'chrome.exe_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  CREATE TABLE 'shortcut' (phrase TEXT NOT NULL, keys TEXT NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
  INSERT INTO 'ZhuYin_record_tsi_CH' (tsi, bpmf, count, user_count) VALUES ('樹', 'ㄕㄨˋ', 100, 2), ('數', 'ㄕㄨˋ', 100, 1);
  INSERT INTO 'ZhuYin_user_customized_tsi_CH' (tsi, bpmf, count, user_count) VALUES ('樹果', 'ㄕㄨˋㄍㄨㄛˇ', 0, 1), ('漲', 'ㄕㄨˋ', 0, 1), ('樹', 'ㄕㄨ', 0, 1), ('樹', 'ㄕㄨˋㄒㄧㄣ', 0, 1);
  INSERT INTO 'chrome.exe_CH' (tsi, bpmf, count, user_count) VALUES ('樹', 'ㄕㄨˋ', 100, 5);
  INSERT INTO 'shortcut' (phrase, keys, user_count) VALUES ('感謝您的幫忙', 'tks', 0), ('王小明', 'name1', 0), ('Xiaoming Wang', 'name3', 0);
  """
```

- [ ] **Step 2: 寫失敗的測試**

在 `MainAssemblyTests_AsusImport.swift` 的 extension 內追加：

```swift
  /// D3 分流：原廠有且非預設 → POM；原廠有且為預設 → 略過；原廠無 → 片語；原廠無且單字 → 略過；
  /// 讀音殘缺或字數不符 → 無效。重複匯入不重寫片語。
  @Test
  func test_AsusImport_ChineseRoutesToPOMPhrasesAndSkips() throws {
    let restorePhrases = backupUserPhrases()
    defer {
      restorePhrases()
      LMMgr.clearPerceptionOverrideModelData(.imeModeCHT)
      testSession.switchState(.ofAbortion())
      testHandler.clear()
    }
    let zhuyin = try AsusFixtureDatabases.make(named: "zhuyin", sql: AsusFixtureDatabases.zhuyinSchemaAndRows)
    defer { zhuyin.remove() }

    let report = try LMMgr.importAsusSmartInputData(urls: [zhuyin.url])

    #expect(report.filesProcessed == 1)
    #expect(report.chineseToPOM == 1) // 樹（預設為 數；user_count 取 MAX(2, 5) = 5）
    #expect(report.chineseAlreadyDefault == 1) // 數
    #expect(report.chineseToPhrases == 1) // 樹果
    #expect(report.chineseSingleCharSkipped == 1) // 漲
    #expect(report.chineseInvalidReading == 2) // 樹／ㄕㄨ（殘缺）、樹／ㄕㄨˋㄒㄧㄣ（字數不符）
    #expect(report.shortcutsImported == 1) // tks
    #expect(report.shortcutsSkipped == 2) // name1（含數字）、name3

    let langModel = Shared.InputMode.imeModeCHT.langModel
    #expect(langModel.hasUnigramsForFast(keyArray: ["ㄕㄨˋ", "ㄍㄨㄛˇ"]))
    #expect(langModel.unigramsFor(keyArray: ["ㄕㄨˋ", "ㄍㄨㄛˇ"]).map(\.current).contains("樹果"))
    #expect(langModel.unigramsFor(keyArray: ["tks"]).map(\.current).contains("感謝您的幫忙"))

    // POM 生效：打 ㄕㄨˋ（大千 g j 4）應顯示「樹」而非預設的「數」。
    typeSentenceOrCandidates("gj4")
    #expect(testSession.state.displayedText == "樹")
    testSession.switchState(.ofAbortion())
    testHandler.clear()

    // 重複匯入：片語不重寫，計入 phrasesAlreadyPresent。
    let second = try LMMgr.importAsusSmartInputData(urls: [zhuyin.url])
    #expect(second.chineseToPhrases == 0)
    #expect(second.shortcutsImported == 0)
    #expect(second.phrasesAlreadyPresent == 2)
    let phraseFile = LMMgr.shared.retrieveData(mode: .imeModeCHT, type: .thePhrases)
    #expect(phraseFile.components(separatedBy: "樹果 ㄕㄨˋ-ㄍㄨㄛˇ").count - 1 == 1)
  }
```

- [ ] **Step 3: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin --filter test_AsusImport_Chinese 2>&1 | tail -25
```
Expected: 編譯成功但斷言失敗（`chineseToPOM == 0`、片語查無等）。

- [ ] **Step 4: 建立 `LMMgr_AsusDataImporter_Chinese.swift`**

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import AsusSmartInputDBKit
import Foundation

// MARK: - D3 中文學習資料的分流

extension LMMgr {
  /// D3：合併所有中文表（同 (詞, 讀音) 取最大 user_count）後分流：
  /// - 讀音無法切分、音節數與字數不等、任一音節不在讀音表 → `chineseInvalidReading`。
  /// - 原廠詞庫有此 (讀音, 詞)：預設首選即為該詞 → `chineseAlreadyDefault`；否則寫入 POM
  ///   （鍵 `"()&()&(讀音串,預設值)"`、候選＝該詞、重複 user_count 次）→ `chineseToPOM`。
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
        let ngramKey = "()&()&(\(syllables.joined(separator: "-")),\(defaultValue))"
        batch.pendingPOM.append((ngramKey: ngramKey, candidate: key.phrase, repeats: Swift.max(userCount, 1)))
        report.chineseToPOM += 1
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
```

- [ ] **Step 5: 在 `LMMgr_AsusDataImporter.swift` 的 `.zhuyin` 分支加入中文處理**

把
```swift
          case .zhuyin:
            try processShortcuts(in: database, report: &report, batch: &batch)
```
改為
```swift
          case .zhuyin:
            try processChineseEntries(in: database, langModel: langModel, report: &report, batch: &batch)
            try processShortcuts(in: database, report: &report, batch: &batch)
```

- [ ] **Step 6: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin --filter test_AsusImport 2>&1 | tail -25
```
Expected: 4 個測試 PASS。若 POM 斷言（`displayedText == "樹"`）失敗，先用 `langModel.unigramsFor(keyArray: ["ㄕㄨˋ"]).first?.current` 確認測試詞庫的預設首選確為「數」，並確認 `PrefMgr.shared.fetchSuggestionsFromPerceptionOverrideModel` 為 true。

再跑整個套件：
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 71 tests passed，無 warning／error 行。

- [ ] **Step 7: Commit**

```bash
git add Packages/vChewing_MainAssembly4Darwin
git commit -m "MainAssembly // AsusImport: Route Chinese learning entries to POM or user phrases.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 7: 設定面板入口（Cocoa／SwiftUI）與命令列

**Files:**
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/Settings/SettingsCocoa/VwrSettingsPaneCocoaDictionary.swift`
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/Settings/SettingsUI/VwrSettingsPaneDictionary.swift`
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/MainSputnik.swift`

**Interfaces:**
- Consumes: Task 5 的 `LMMgr.importAsusSmartInputData(urls:)` 與 `AsusImportReport.summaryText`。
- Produces: 使用者可見入口；無新 API。

- [ ] **Step 1: Cocoa 面板**

在 `VwrSettingsPaneCocoaDictionary.swift` 的 `NSTabView.TabPage(title: "Ｄ")` 內、奇摩區塊的 `}?.boxed()` 之後、`NSView()` 之前加入：

```swift
            NSStackView.buildSection(width: innerContentWidth) {
              NSStackView.build(.vertical) {
                NSStackView.build(.horizontal) {
                  "i18n:settings.importFromAsusSmartInput.label".makeNSLabel(fixWidth: innerContentWidth)
                  NSView()
                  NSButton(
                    verbatim: "…",
                    target: self,
                    action: #selector(importAsusSmartInputDataAction(_:))
                  )
                }
                "i18n:settings.importFromAsusSmartInput.description"
                  .makeNSLabel(descriptive: true, fixWidth: contentWidth)
              }
            }?.boxed()
```

在同一個 class 的 `@IBAction func importKeyKeyUserDictionaryDataAction(_:)` 之後加入：

```swift
    @IBAction
    func importAsusSmartInputDataAction(_: NSButton) {
      guard #available(macOS 10.13, *) else {
        SettingsPanesCocoa.warnAboutComDlg32Inavailability()
        return
      }
      let dlgOpenFile = NSOpenPanel()
      dlgOpenFile.title = "i18n:settings.importFromAsusSmartInput.label".i18n + ":"
      dlgOpenFile.showsResizeIndicator = true
      dlgOpenFile.showsHiddenFiles = true
      dlgOpenFile.canChooseFiles = true
      dlgOpenFile.allowsMultipleSelection = true
      dlgOpenFile.canChooseDirectories = false
      let allowedExtensions: [String] = ["db"]
      if #unavailable(macOS 11) {
        dlgOpenFile.allowedFileTypes = allowedExtensions
      } else {
        dlgOpenFile.allowedContentTypes = allowedExtensions.compactMap {
          .init(filenameExtension: $0)
        }
      }
      let window = CtlSettingsCocoa.shared?.window
      dlgOpenFile.beginSheetModal(at: window) { [weak self] result in
        guard result == NSApplication.ModalResponse.OK, !dlgOpenFile.urls.isEmpty else { return }
        self?.task4ImportingAsusSmartInputData(dlgOpenFile.urls)
      }
    }
```

在 `// MARK: Private` 的 `task4ImportingKeyKeyUserDict` 之後加入：

```swift
    private func task4ImportingAsusSmartInputData(_ urls: [URL]) {
      do {
        let report = try LMMgr.importAsusSmartInputData(urls: urls)
        CtlSettingsCocoa.shared?.window.callAlert(
          title: "i18n:settings.importFromAsusSmartInput.report.header".i18n,
          text: report.summaryText
        )
      } catch {
        let error = NSAlert(error: error)
        error.beginSheetModal(at: CtlSettingsCocoa.shared?.window)
      }
    }
```

- [ ] **Step 2: SwiftUI 面板**

在 `VwrSettingsPaneDictionary.swift`：

1. 在 `@State private var keykeyImportButtonDisabled = false` 之後加入：

```swift
  @State
  private var isShowingAsusFileImporter = false
```

2. 在奇摩的 `Section { ... }` 之後（`}.formStyled()` 之前）加入：

```swift
      Section {
        VStack(alignment: .leading) {
          LabeledContent("i18n:settings.importFromAsusSmartInput.label") {
            Button("…") {
              isShowingAsusFileImporter = true
            }
            .fileImporter(
              isPresented: $isShowingAsusFileImporter,
              allowedContentTypes: ["db"].compactMap {
                .init(filenameExtension: $0)
              },
              allowsMultipleSelection: true
            ) { result in
              switch result {
              case let .success(urls):
                task4ImportingAsusSmartInputData(urls)
              case .failure:
                break
              }
            }
          }
          .frame(maxWidth: .infinity)
          Text(LocalizedStringKey("i18n:settings.importFromAsusSmartInput.description"))
            .settingsDescription()
        }
      }
```

3. 在 `task4ImportingKeyKeyUserDict` 之後加入：

```swift
  private func task4ImportingAsusSmartInputData(_ urls: [URL]) {
    guard !urls.isEmpty else { return }
    do {
      let report = try LMMgr.importAsusSmartInputData(urls: urls)
      importAlertTitle = "i18n:settings.importFromAsusSmartInput.report.header".i18n
      importAlertMessage = report.summaryText
      isShowingImportAlert = true
    } catch {
      importAlertTitle = error.localizedDescription
      importAlertMessage = nil
      isShowingImportAlert = true
    }
  }
```

- [ ] **Step 3: 命令列**

在 `MainSputnik.swift` 的 `handleVarArgs()` 內、`let cmdParameters = CommandLine.arguments.dropFirst(1)` 之後、`switch cmdParameters.count {` 之前加入：

```swift
    // `--import-asus <path> [<path>…]`：可變數量的路徑，故先於固定參數數量的分派處理。
    if cmdParameters.first?.lowercased() == "--import-asus", cmdParameters.count >= 2 {
      let urls = cmdParameters.dropFirst().map { URL(fileURLWithPath: $0) }
      LMAssembly.LMInstantiator.asyncLoadingUserData = false
      LMMgr.connectCoreDB()
      LMMgr.initUserLangModels()
      LMMgr.syncLMPrefs()
      do {
        let report = try LMMgr.importAsusSmartInputData(urls: urls)
        print("[ASUS Import]\n\(report.summaryText)")
        return report.filesRejected > 0 ? 1 : 0
      } catch {
        print(error.localizedDescription)
        return 1
      }
    }
```

- [ ] **Step 4: 建置與既有測試**

Run:
```bash
swift build --package-path Packages/vChewing_MainAssembly4Darwin 2>&1 | grep -E "warning:|error:|Build complete"
```
Expected: `Build complete!`，無 warning／error 行。

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin --filter "SettingsUI|test_AsusImport" 2>&1 | tail -10
```
Expected: 全部 PASS（設定面板既有測試不受影響）。

- [ ] **Step 5: Commit**

```bash
git add Packages/vChewing_MainAssembly4Darwin
git commit -m "MainAssembly // AsusImport: Add settings-pane and command-line entry points.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

新 i18n 鍵清單（供 VanguardLexicon 模板倉庫補翻譯）：
`settings.importFromAsusSmartInput.label`、`.description`、`.report.header`、`.report.files:%@%@`、`.report.chinese:%@%@%@%@%@`、`.report.shortcuts:%@%@`、`.report.english:%@%@%@%@`、`.report.preferences:%@%@`、`.report.phrasesAlreadyPresent:%@`、`.report.learningDBUnavailable`、`.report.englishFeatureDisabled`、`.report.pomNote`、`.error.notAsus`、`.error.openFailed`、`.error.queryFailed`。

---

### Task 8: 文件

**Files:**
- Modify: `Docs-MixedInput-EnglishLexicon-UserGuide.md`
- Modify: `algorithm.md`

- [ ] **Step 1: 使用者指南新增第 9 節（附加在檔案末尾）**

```markdown

---

## 9. 匯入 ASUS 智慧輸入法學習資料

### 9.1 前置

只接受**已解密**的使用者資料庫檔（`ZHTW_Dictionary_Customized_decrypted.db`、`English_Dictionary_Customized_decrypted.db`、`MIX_Dictionary_Customized_decrypted.db`）。唯音不含任何解密實作；加密的原始檔會被判為非資料庫而拒絕。

### 9.2 操作

- **設定 → 辭典分頁 → 「匯入 ASUS 智慧輸入法學習資料」→ …**：可一次選取多個 `.db`，唯音依表名自動判別種類。完成後顯示報告。
- 命令列：`vChewing.app/Contents/MacOS/vChewing --import-asus <path> [<path>…]`（受 macOS 對 App 容器的存取限制影響，建議優先使用設定面板）。

### 9.3 對應規則

| ASUS 資料 | 唯音落點 | 規則 |
| --- | --- | --- |
| 中文詞記錄（`record`、`hidden`、`customized`、`personalized`、逐程式表） | 選字記憶（POM）或使用者片語 | 原廠詞庫有此詞且唯音預設首選不是它 → POM；預設已是它 → 略過；原廠無此詞 → 使用者片語（單字除外） |
| `shortcut` 快捷文字 | 英文 key 使用者片語 | key 只含字母且片語不含空白者（如 `tks` → 感謝您的幫忙）；其餘略過 |
| 英文詞記錄（`word_record`、`proper_nouns`、逐程式表） | 學習資料庫 `english_word_usage`（全域） | 只含小寫字母的詞；計數取較大者，重複匯入不累加 |
| `user_customized_EN` | 英文 key 使用者片語 | 同 shortcut 的 key 規則 |
| 中英解讀偏好（`Rollback_RB`、逐程式表） | 學習資料庫 `interpretation_preference`（全域） | 解讀字串只含英數空白 → 英文，否則注音；計數取較大者 |

- 逐程式表的 Windows 程式名稱無法對應 macOS 的 bundle identifier，一律併入全域範圍。
- 匯入時間戳為匯入當下。
- 重複匯入：學習資料庫與片語檔不會重複；POM 的選字記憶會加深（這是選字記憶的既有語義）。
- 需要「英文詞彙偵測」開啟，英文詞與解讀偏好才會寫入；關閉時報告會註明並略過。

### 9.4 報告欄位

檔案（處理／拒絕）、中文（進 POM／進片語／已為預設／讀音無效／單字略過）、快捷文字（匯入／略過）、英文（合併／略過／自訂匯入／自訂略過）、解讀偏好（合併／略過）、片語已存在筆數，以及被拒絕檔案的原因。
```

- [ ] **Step 2: `algorithm.md`：在「使用者學習資料庫」條目之後加入**

```markdown
- **其他輸入法學習資料匯入**（`AsusSmartInputDBKit`＋`LMMgr_AsusDataImporter*.swift`）：讀取已解密的
  ASUS 智慧輸入法使用者資料庫（以表名判別中文／英文／偏好三種檔），中文詞依「原廠有且非預設 → POM、
  原廠無 → 使用者片語」分流，英文詞與解讀偏好以 MAX 合併進使用者學習資料庫；逐程式表併入全域；
  比照奇摩匯入器走設定面板與命令列入口。倉庫只含讀取器與對應邏輯，不含任何資料或解密實作。
```

- [ ] **Step 3: Commit**

```bash
git add Docs-MixedInput-EnglishLexicon-UserGuide.md algorithm.md
git commit -m "Docs // AsusImport: Document the ASUS Smart Input learning data importer.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 9: 全量驗證與實機匯入

**Files:** 無新增；只執行與檢查。

- [ ] **Step 1: 四個套件的完整測試**

Run:
```bash
swift test --package-path Packages/vChewing_OtherIMEDataReader 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 12 tests passed。

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 16、20、125 全部通過。

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 114 tests passed（本子專案未動 Typewriter，確認無回歸）。

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 71 tests passed。

- [ ] **Step 2: 建置 App 並安裝**

Run:
```bash
swift package --allow-writing-to-package-directory bundle-apps -- --debug 2>&1 | tail -3
```
Expected: `✅ Done.`

Run:
```bash
rm -rf ~/Library/Input\ Methods/vChewing.app && ditto Build/Products/Debug/vChewing.app ~/Library/Input\ Methods/vChewing.app && (killall vChewing 2>/dev/null || true) && echo installed
```
Expected: `installed`。

- [ ] **Step 3: 實機匯入（由使用者在鍵盤前操作）**

切到唯音，開啟「偏好設定 → 辭典」，按「匯入 ASUS 智慧輸入法學習資料」旁的「…」，一次選取 `spec/ZHTW_Dictionary_Customized_decrypted.db`、`spec/English_Dictionary_Customized_decrypted.db`、`spec/MIX_Dictionary_Customized_decrypted.db`。核對報告（規格 §12）：檔案 3／0；英文合併 83、略過 6、自訂略過 1；快捷文字 6／7；中文進片語 ≥ 42（`user_customized` 全數）、進 POM 與已為預設之和 = 43（`record` 39 + `hidden` 4）減去讀音無效者；解讀偏好 0／0。

然後在任一文字框打 `tks␠`，候選應含「感謝您的幫忙」；打 `skill␠` 應直接以英文入格。

- [ ] **Step 4: 最終 git 狀態**

Run:
```bash
git status --short && git log --oneline -10
```
Expected: 工作樹乾淨（`spec/` 內只剩未追蹤的 `.md`），commit 全在本機。**不執行 `git push`。**
