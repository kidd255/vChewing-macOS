# 設計：匯入 ASUS 智慧輸入法學習資料（子專案 D）

| 項目 | 內容 |
| --- | --- |
| 文件性質 | 子專案 D 的設計規格（brainstorming 定案版） |
| 撰寫日期 | 2026-09-19 |
| 上游需求 | `spec/Docs-IME-DictionaryReferenceSpec.md` 第 1（D3～D5）、3.9、3.10、4、4.1、6、7 節 |
| 前置 | 子專案 A（`docs/superpowers/specs/2026-09-19-user-learning-database-design.md`，分支 `feat/user-learning-db`） |
| 既有前例 | 奇摩輸入法匯入器：`LMMgr_KimoDataParser.swift`、`vChewing_OtherIMEDataReader/KimoDataReader.swift`、`KeyKeyUserDBKit` |

---

## 1. 背景與目標

參考規格第 6 節把 D3～D5 標為「使用者自己的資料，可直接匯入」，第 7 節要求「程式碼在倉庫、
資料在使用者機器」。子專案 A 已提供 D4、D5 在唯音的落點（`english_word_usage`、
`interpretation_preference`）；D3 的落點依第 6 節為 POM（`LXPerceptor`）加使用者片語。

本子專案提供一個匯入器：使用者選取已解密的 ASUS 智慧輸入法使用者資料庫檔（D3、D4、D5，
可一次多選），唯音依表名判別種類，把內容分流寫入 POM、使用者片語與 A 的學習資料庫，並回報
各類筆數與略過原因。

## 2. 範圍

### 2.1 在範圍內

- 新 target `AsusSmartInputDBKit`（SQLite 讀取器與注音串切分）。
- `LearningDBKit` 的 MAX 合併批次匯入 API；`LMInstantiator` 對應的 public facade。
- `LMMgr.importAsusSmartInputData(urls:)` 匯入協調器與 `AsusImportReport`。
- 設定「辭典」分頁的匯入區塊（Cocoa 與 SwiftUI 兩版）；命令列 `--import-asus`。
- 單元測試、文件。

### 2.2 不在範圍內

- 快捷文字本的觸發 UI（`` ` ``＋空白）：shortcut 資料以英文 key 使用者片語承載，觸發方式沿用混合輸入。
- `DailyUsage_BIStorage`、`DailyFeature_BIStorage`（遙測）。
- 加密格式的解讀：只接受已解密的 `.db`；倉庫不含金鑰或解密實作。
- Windows exe 名稱到 macOS bundle identifier 的對應：逐程式表一律併入全域。
- CHS 模式的 POM：D3 資料為 zh-Hant，只寫入 CHT 的 POM；使用者片語照奇摩匯入器寫 CHT 與跨轉 CHS。
- D3 的中文 (詞, 讀音) 使用者計數表（參考規格第 6 節：POM 已涵蓋）。

## 3. 決策紀錄

| 編號 | 決策 | 理由 |
| --- | --- | --- |
| D-1 | D3～D5 全部依參考規格第 6 節的落點匯入，不因資料量小或雜訊而省略 | 使用者明確要求 |
| D-2 | D3 分流：原廠詞庫有 (讀音, 詞) 且唯音預設首選不是該詞 → POM；預設已是該詞 → 略過；原廠無此詞 → 使用者片語 | POM 只能覆寫既有 gram；使用者片語權重 0 會壓過原廠排序，不可用於原廠已有的詞 |
| D-3 | 逐程式表併入全域，同 (鍵) 取最大計數 | exe 名稱無法對應 bundle ID |
| D-4 | 時間戳一律為匯入當下 | 與 A 的遷移裁定一致；避免被緊接的維護當成閒置紀錄修剪 |
| D-5 | D4、D5 以 MAX 合併，重複匯入冪等；POM 覆寫計數累加為 POM 既有語義，不另處理 | 冪等優先；POM 無讀取單鍵計數的公開 API |
| D-6 | shortcut 對應為英文 key 使用者片語：key 小寫後符合 `^[a-z]+$` 且片語不含空白者匯入，其餘略過 | 唯音英文 key 正規形式與片語檔格式的限制 |
| D-7 | 讀取器放在 `vChewing_OtherIMEDataReader`（LGPL）新 target | 該套件已依賴 `CSQLite3Lib`、已有奇摩讀取器前例 |
| D-8 | UI 入口比照奇摩匯入器（設定「辭典」分頁按鈕＋命令列）；新字串以 `i18n:` 鍵撰寫 | 既有慣例；翻譯需在 VanguardLexicon 模板倉庫補上（既有待辦） |

## 4. 資料來源與判別

| 種類 | 判別表 | 讀取的表 |
| --- | --- | --- |
| D3 中文 | `ZhuYin_record_tsi_CH` | `ZhuYin_record_tsi_CH`、`ZhuYin_hidden_record_tsi_CH`、`ZhuYin_user_customized_tsi_CH`、`ZhuYin_user_personalized_tsi_CH`、所有以 `_CH` 結尾的其他表（逐程式）、`shortcut` |
| D4 英文 | `word_record_EN` | `word_record_EN`、`proper_nouns_record_EN`、`user_customized_EN`、所有以 `_EN` 結尾的其他表（逐程式） |
| D5 偏好 | `Rollback_RB` | `Rollback_RB`、所有以 `_RB` 結尾的其他表（逐程式） |

三者皆無 → 該檔以 `notAnAsusDatabase` 錯誤中止，其他檔繼續。加密原始檔會在開檔時被 SQLite 回報
`SQLITE_NOTADB`，以 `sqliteDatabaseReadingError` 呈現。

表結構（來自實機檔案）：

```sql
-- D3
CREATE TABLE 'ZhuYin_record_tsi_CH' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
-- hidden_record / user_customized / user_personalized / <exe>_CH 同型
CREATE TABLE 'shortcut' (phrase TEXT NOT NULL, keys TEXT NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
-- D4
CREATE TABLE 'word_record_EN' (word TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
-- proper_nouns_record_EN / user_customized_EN / <exe>_EN 同型
-- D5
CREATE TABLE 'Rollback_RB' (engvkey TEXT NOT NULL, prefstring TEXT NOT NULL, prefixstring TEXT, count INTEGER, update_time TimeStamp NOT NULL DEFAULT CURRENT_TIMESTAMP);
-- <exe>_RB 同型
```

`bpmf` 欄為連寫注音，音節以聲調符號結尾，陰平以空白表示：`ㄨˇㄘㄢ ㄉㄧㄥˋㄕˊ` ＝ ㄨˇ、ㄘㄢ、ㄉㄧㄥˋ、ㄕˊ。

## 5. 讀取器：`AsusSmartInputDBKit`

位置：`Packages/vChewing_OtherIMEDataReader/Sources/AsusSmartInputDBKit/`，target 依賴 `CSQLite3Lib`，
不設 MainActor 預設隔離，只讀。

```swift
public enum AsusSmartInputDBKit {
  public enum DatabaseKind: Sendable { case zhuyin, english, mix }

  public enum EntrySource: Hashable, Sendable {
    case record, hiddenRecord, userCustomized, userPersonalized, properNouns
    case perApp(table: String)
  }

  public struct ChineseEntry: Hashable, Sendable {
    public let phrase: String          // tsi
    public let rawReading: String      // bpmf 原文
    public let factoryCount: Int       // count（原廠詞頻，僅供報告）
    public let userCount: Int
    public let source: EntrySource
  }

  public struct ShortcutEntry: Hashable, Sendable { public let phrase: String; public let keys: String }

  public struct EnglishEntry: Hashable, Sendable {
    public let word: String; public let factoryCount: Int; public let userCount: Int; public let source: EntrySource
  }

  public struct RollbackEntry: Hashable, Sendable {
    public let keySequence: String     // engvkey
    public let interpretation: String  // prefstring
    public let context: String         // prefixstring，NULL → ""
    public let count: Int              // NULL → 1
    public let source: EntrySource
  }

  public enum DatabaseError: Error, Equatable {
    case openFailed(message: String)
    case notAnAsusDatabase
    case queryFailed(message: String)
  }

  public final class AsusLearningDatabase {
    public init(path: String) throws            // 開檔、列舉表名、判別 kind
    public let kind: DatabaseKind
    public func fetchChineseEntries() throws -> [ChineseEntry]     // kind != .zhuyin → []
    public func fetchShortcuts() throws -> [ShortcutEntry]
    public func fetchEnglishEntries() throws -> [EnglishEntry]     // kind != .english → []
    public func fetchRollbackEntries() throws -> [RollbackEntry]   // kind != .mix → []
  }

  public enum AsusReading {
    /// 把連寫注音切成唯音格式的讀音陣列；空白視為陰平並丟棄。
    /// 尾端殘缺（最後一段沒有聲調結尾）→ nil；空字串 → nil。
    public static func splitSyllables(_ rawReading: String) -> [String]?
  }
}
```

逐程式表的列舉：`SELECT name FROM sqlite_master WHERE type = 'table'`，取後綴 `_CH`／`_EN`／`_RB`
且不在上表「讀取的表」名單內者。表名只用於查詢時以雙引號包覆的識別字，值一律 bind。

## 6. 對應規則

### 6.1 D3 中文（record、hidden、customized、personalized、逐程式）

1. 先以 `(phrase, rawReading)` 合併所有來源，`userCount` 取最大。
2. `AsusReading.splitSyllables(rawReading)` → 讀音陣列；為 nil、音節數與 `phrase` 字數不等、或任一音節在
   CHT 語言模型中 `hasUnigramsForFast([音節]) == false` → 略過，計入 `chineseInvalidReading`。
3. 以 CHT 語言模型判斷 `hasKeyValuePairFor(keyArray: 讀音陣列, value: phrase, factoryDictionaryOnly: true)`：
   - **有**：取 `unigramsFor(keyArray: 讀音陣列).first?.current` 為預設首選。
     - 預設首選 == phrase → 略過，計入 `chineseAlreadyDefault`。
     - 否則 → `memorizePerception((ngramKey: "()&()&(\(讀音陣列.joined(separator: "-")),\(預設首選))", candidate: phrase), timestamp: 匯入時間)`，
       重複 `max(userCount, 1)` 次；計入 `chineseToPOM`。
   - **無**：
     - 單字單讀音 → 略過，計入 `chineseSingleCharSkipped`（比照奇摩匯入器）。
     - 否則 → `UserPhraseInsertable(keyArray:, value: phrase, inputMode: .imeModeCHT)` 與其
       `crossConverted`（CHS）；`isValid && !isDuplicated` 者收集，最後一次寫入片語檔；計入 `chineseToPhrases`。
4. POM 寫入完成後呼叫 `LMMgr.savePerceptionOverrideModelData()`。

### 6.2 D3 shortcut

`keys.lowercased()` 符合 `^[a-z]+$` 且 `phrase` 不含任何空白字元 → `UserPhraseInsertable(keyArray: [keys.lowercased()], value: phrase, inputMode: .imeModeCHT)`
（英文 key 不做跨轉；CHS 寫入相同內容）；計入 `shortcutsImported`。其餘計入 `shortcutsSkipped`。

### 6.3 D4 英文（record、properNouns、逐程式）

以 `word` 合併取最大 `userCount`。`word` 符合 `^[a-z]+$` → `importLearnedEnglishWords` 一筆
`(word, typedForm: word, userCount)`，寫入全域範圍、`user_count` 取 MAX、時間戳為匯入時間；
計入 `englishMerged`。不符合（含空白、符號、大寫）→ 計入 `englishSkipped`。

`user_customized_EN` → 同 6.2 規則的英文 key 使用者片語（`phrase = word`、`keys = word`）；
計入 `englishCustomizedImported`／`englishCustomizedSkipped`。

### 6.4 D5 偏好（Rollback_RB、逐程式）

以 `(keySequence.lowercased(), context)` 合併取最大 `count`。`keySequence.lowercased()` 非空 →
`interpretation` token：`prefstring` 只含 ASCII 字母、數字、空白 → `"english"`；否則 → `"phonetic"`。
呼叫 `importInterpretationPreferences` 一筆 `(keyseq, context, token, count: max(count, 1))`，
全域範圍、`count` 取 MAX、時間戳為匯入時間；計入 `preferencesMerged`。keyseq 為空 → `preferencesSkipped`。

### 6.5 冪等性

D4、D5 以 MAX 合併，重複匯入結果不變。使用者片語以 `isDuplicated` 去重，重複匯入不重複寫入。
POM 的覆寫計數每次匯入累加（POM 既有語義），報告文字註明「重複匯入會加深 POM 記憶」。

## 7. 寫入層 API

### 7.1 `LearningDBKit`（`UserLearningDatabase`）

```swift
/// 同步 UPSERT：不存在則插入；存在則 user_count = MAX(既有, 新值)，typed_form 與 update_time 更新。
public func mergeEnglishWordUsage(_ word: String, typedForm: String, userCount: Int, scopes: [String], now: Double)
/// 同步 UPSERT：不存在則插入；存在則 count = MAX(既有, 新值)，update_time 更新。
public func mergeInterpretation(keyseq: String, context: String, interpretation: String, count: Int, scopes: [String], now: Double)
```

兩者在 `queue.sync` 內同時更新快取與 SQL（匯入是批次、需要完成即可見），SQL 形式：

```sql
INSERT INTO english_word_usage (scope, word, typed_form, user_count, update_time)
VALUES (?1, ?2, ?3, ?4, ?5)
ON CONFLICT (scope, word) DO UPDATE SET
  typed_form = excluded.typed_form,
  user_count = MAX(english_word_usage.user_count, excluded.user_count),
  update_time = excluded.update_time;
```

### 7.2 `LMInstantiator`（`LMInstantiator_LearningDBExtension.swift`）

```swift
public struct LearnedEnglishWordImport: Sendable { public let word: String; public let typedForm: String; public let userCount: Int }
public struct InterpretationPreferenceImport: Sendable { public let keyseq: String; public let context: String; public let prefersEnglish: Bool; public let count: Int }

/// 回傳實際寫入筆數；`isEnglishWordsEnabled == false` 或資料庫未開啟 → 0。全域範圍。寫入後遞增 mtxRuntimeEnglishGeneration。
public func importLearnedEnglishWords(_ rows: [LearnedEnglishWordImport]) -> Int
public func importInterpretationPreferences(_ rows: [InterpretationPreferenceImport]) -> Int
```

### 7.3 既有 API 的調整

- `LMMgr.batchImportUserPhrasePairs(allPhrasesCHT:allPhrasesCHS:)` 由 `private` 改為 `internal`，供 ASUS 匯入器共用。
- POM：沿用 `LMInstantiator.memorizePerception(_:timestamp:saveCallback:)`。

## 8. 匯入協調器與報告

新檔 `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/LangModelManager/LMMgr_AsusDataImporter.swift`：

```swift
extension LMMgr {
  public struct AsusImportReport: Equatable {
    public var filesProcessed = 0, filesRejected = 0
    public var chineseToPOM = 0, chineseToPhrases = 0, chineseAlreadyDefault = 0
    public var chineseInvalidReading = 0, chineseSingleCharSkipped = 0
    public var shortcutsImported = 0, shortcutsSkipped = 0
    public var englishMerged = 0, englishSkipped = 0
    public var englishCustomizedImported = 0, englishCustomizedSkipped = 0
    public var preferencesMerged = 0, preferencesSkipped = 0
    public var learningDatabaseUnavailable = false   // A 的資料庫未開啟時為 true，D4／D5 全數計入 skipped
    public var rejectedFileMessages: [String] = []
    public var summaryText: String { ... }            // i18n 鍵組成的多行摘要
  }

  /// 依序處理每個 URL（security-scoped 存取比照奇摩匯入器）；單檔錯誤記入報告後繼續。
  /// 全部處理完後一次寫入片語檔、儲存 POM、通知片語編輯器重載。
  public static func importAsusSmartInputData(urls: [URL]) throws -> AsusImportReport
}
```

錯誤：`urls` 為空 → 拋 `OtherIMEDataImportError.dataExtractionFailureMsg`；片語檔寫入失敗 → 拋
`lexiconWritingFailure`；其餘皆進報告。整個匯入在 `performSyncTaskBypassingCassetteMode` 內執行，
以確保片語驗證使用注音語言模型。

## 9. 入口

- **設定 → 辭典分頁**（`VwrSettingsPaneDictionary.swift` 與 `VwrSettingsPaneCocoaDictionary.swift`）：
  在奇摩區塊之後新增區塊，標籤 `i18n:settings.importFromAsusSmartInput.label`、說明
  `i18n:settings.importFromAsusSmartInput.description`、選檔按鈕。Cocoa 版用 `NSOpenPanel`
  （`allowsMultipleSelection = true`、只允許 `db`）；SwiftUI 版用 `fileImporter(allowsMultipleSelection: true)`。
  完成後以警示框顯示 `report.summaryText`；錯誤以 `NSAlert(error:)`／SwiftUI alert 呈現。
- **命令列**（`MainSputnik.swift`）：`--import-asus <path> [<path>…]`，印出 `summaryText`，
  有 `filesRejected` 時回傳 1。
- i18n 鍵（程式碼實際使用的鍵值）：
  ```
  settings.importFromAsusSmartInput.label
  settings.importFromAsusSmartInput.description
  settings.importFromAsusSmartInput.report.header
  settings.importFromAsusSmartInput.report.files:%@%@
  settings.importFromAsusSmartInput.report.chinese:%@%@%@%@%@
  settings.importFromAsusSmartInput.report.shortcuts:%@%@
  settings.importFromAsusSmartInput.report.english:%@%@%@%@
  settings.importFromAsusSmartInput.report.preferences:%@%@
  settings.importFromAsusSmartInput.report.phrasesAlreadyPresent:%@
  settings.importFromAsusSmartInput.report.learningDBUnavailable
  settings.importFromAsusSmartInput.report.englishFeatureDisabled
  settings.importFromAsusSmartInput.report.pomNote
  settings.importFromAsusSmartInput.error.notAsus
  settings.importFromAsusSmartInput.error.openFailed
  settings.importFromAsusSmartInput.error.queryFailed
  ```
  翻譯於 VanguardLexicon 模板倉庫補上；翻譯時應使用位置化格式指定符（如 `%1$@`、`%2$@`……）以標示參數順序，方便譯者於不同語言中調整參數次序。

## 10. 測試

- `AsusSmartInputDBKitTests`（新 test target）：以 `sqlite3` C API 建立暫存檔，寫入第 4 節的表結構與
  樣本（含 `chrome.exe_CH`、`shortcut`、空白陰平讀音、NULL `prefixstring`），驗證 `kind` 判別、四個
  fetch、逐程式表列舉、非 ASUS 檔拋 `notAnAsusDatabase`、非 SQLite 檔拋 `openFailed`。
  `splitSyllables`：`ㄨˇㄘㄢ ㄉㄧㄥˋㄕˊ`、`ㄧㄝˋㄑㄧㄢ `（陰平結尾）、`ㄨㄢˊㄉㄜ˙`（輕聲）、`ㄒㄧㄢˋㄊㄨ`（殘缺 → nil）、`""` → nil。
- `LearningDBKitTests`：`merge*` 的 MAX 語義、冪等、快取與 SQL 一致。
- `LMLearningDBTests`：兩個 facade 在開關關閉／資料庫未開啟時回傳 0；成功時筆數正確且世代遞增。
- `MainAssemblyTests`：以測試詞庫與 sandbox 建立三個合成 `.db`，跑 `importAsusSmartInputData`：
  非預設選擇進 POM（以 `fetchPOMSuggestion` 驗證）、原廠無詞進片語檔、預設選擇略過、單字無詞略過、
  shortcut 分流數、D4 MAX 合併與略過數、D5 token 判別、報告各欄位；重複匯入片語檔不變、D4／D5 不變。
- 手動驗收：以 `spec/` 的三個檔實機匯入，核對報告數字（D4：83 合併、6 略過、customized 1 略過；
  shortcut：6 匯入、7 略過；D5：0）與資料庫、片語檔內容。

## 11. 文件

- 使用者指南新增「匯入 ASUS 智慧輸入法學習資料」節：前置（已解密檔）、操作、對應規則、逐程式限制、
  重複匯入說明、報告欄位解讀。
- `algorithm.md` 混合輸入小節加一條「其他輸入法學習資料匯入」。
- 參考規格第 6 節對照表在使用者指南中補上實際落點。

## 12. 驗收案例（以使用者實機資料）

| 資料 | 預期 |
| --- | --- |
| D4 `word_record_EN` 89 筆 | 83 筆合併進 `english_word_usage`（全域）、6 筆含空白略過；重複匯入計數不變 |
| D4 `user_customized_EN` 1 筆（含 `@`） | 略過並列入報告 |
| D3 `shortcut` 13 筆 | 6 筆（`email`、`phone`、`id`、`birth`、`addr`、`tks`）成為英文 key 片語；7 筆略過 |
| D3 `user_customized` 42 筆（原廠無詞） | 全數成為使用者片語（CHT 與 CHS） |
| D3 `record` 39 筆＋`hidden` 4 筆 | 依唯音預設首選分為 POM 與「已為預設」；報告列出兩數 |
| D5 `Rollback_RB` 0 筆 | 報告 0，無錯誤 |
| 三檔一次多選 | 報告 `filesProcessed = 3`，`filesRejected = 0` |
| 選到加密原始檔 | 該檔 `filesRejected += 1`、訊息含 SQLite 錯誤，其餘檔正常 |
