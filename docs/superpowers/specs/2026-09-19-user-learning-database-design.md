# 設計：使用者學習資料庫（英文詞使用計數＋解讀偏好，全域與逐程式範圍）

| 項目 | 內容 |
| --- | --- |
| 文件性質 | 子專案 A 的設計規格（brainstorming 定案版） |
| 撰寫日期 | 2026-09-19 |
| 上游需求 | `spec/Docs-IME-DictionaryReferenceSpec.md` 第 3.9、4、4.1、4.2、4.3、6（規格 2、規格 3）、8.6、8.8 節 |
| 相關文件 | `Docs-MixedInput-EnglishLexicon-UserGuide.md`、`algorithm.md`「注音／英文混合輸入」小節 |
| 後續子專案 | B 替代文字列（↑ Rollback UI）、C 自動完成與英文前綴補全、D 匯入器、E 外部詞庫轉換器 |

---

## 1. 背景與目標

`main` 已合併「注音／英文混合輸入」的第一輪實作：英文段落以單鍵節點入格、候選窗中英互換、
解讀偏好記憶（256 筆 LRU JSON）。對照參考規格第 6 節的移植表，仍有兩個缺口：

1. **規格 3**：英文詞的使用者計數沒有持久化。目前只有 `registerRuntimeEnglishWordGrams` 的
   64 筆執行期暫存（`lmEnglishWords.temporaryMap`），重啟即忘。後果是：打過一次的非詞庫英文詞
   （如 `iphone`）下次仍會被 Space 撕裂成注音後綴、候選窗也沒有大小寫變體。
2. **規格 2**：解讀偏好只記「字母序列 → 偏好英文與否」，缺上下文、計數、逐程式範圍與衰減。
   另有既有缺陷：CHS／CHT 兩個 `LMInstantiator` 各持一份 `InterpretationPreferenceStore`，
   卻寫同一個 JSON 檔，互相覆蓋。

本子專案以單一 SQLite 使用者學習資料庫補齊上述兩項，並提供「全域＋逐程式（前景程式
bundle identifier）」雙重範圍。

## 2. 範圍

### 2.1 在範圍內

- 新增 `LearningDBKit`（SQLite 包裝層）與 `vChewing_user-learning.sqlite` 資料庫。
- 英文詞使用計數：遞交時記錄、供給 unigram（讓詞「在庫」）、依計數加權、逐程式優先。
- 解讀偏好 v2：`(範圍, 鍵序, 上下文, 解讀) → 計數`，嚴格上下文比對、逐程式優先。
- 衰減與修剪（20 天減半、每範圍保留 2000 筆）。
- 舊 JSON 偏好檔一次性遷移。
- 「清除選字記憶（POM）」選單動作一併清除本資料庫。
- `SessionCoreProtocol` 增加 `clientBundleIdentifier` 供 Typewriter 層取得逐程式範圍。

### 2.2 不在範圍內

- 多字英文片語學習（參考產品 D4 出現的 `claude code` 類項目）。
- 中文 `(詞, 讀音)` 使用計數：POM（`LXPerceptor`）已涵蓋且更強，參考規格第 6 節亦建議不移植。
- 匯入參考產品的 D3～D5 資料（子專案 D）。
- 替代文字列 UI（子專案 B）、自動完成（子專案 C）。
- 新增偏好設定開關（見 3 節決策）。

## 3. 決策紀錄

| 編號 | 決策 | 選項與理由 |
| --- | --- | --- |
| D-1 | 持久化採 **SQLite**（倉庫內 vendored `CSQLite3Lib` 3.44.2） | 與參考規格的表結構一比一，後續匯入器（D）近乎直接複製。JSON 方案與 POM 承載方案皆被否決。 |
| D-2 | 解讀偏好查詢採 **嚴格上下文**（參考規格 8.6） | 只有 `(鍵序, 上下文)` 完全相同才套用偏好。召回率較低，但與參考產品行為一致。 |
| D-3 | **不新增開關** | 學習與查詢皆受既有 `EnglishLexiconDetectionEnabled`（`config.isEnglishWordsEnabled`）控制。「清除選字記憶」一併清除。 |
| D-4 | Enter 直接送出的原始字母緩衝 **也學**（參考規格 8.8） | 凡以 ASCII 原文送出且整段符合 `^[A-Za-z]{2,}$` 者記入計數；字母移入組字格者不在此處學，改由節點路徑在遞交時學。 |
| D-5 | `CSQLite3Lib` 重新進入 `LangModelAssembly` 套件 | `.github/copilot-instructions.md` 記載該依賴曾因原廠詞庫改用 TextMap 而移除。本次僅用於使用者學習資料，不碰原廠詞庫載入路徑；PR 說明需註記。 |

## 4. 架構：套件與依賴

```
Packages/vChewing_LangModelAssembly/
├── Sources/
│   ├── TrieKit/                       （既有）
│   ├── LearningDBKit/                 （新增：SQLite 包裝層，只依賴 CSQLite3Lib）
│   │   ├── UserLearningDatabase.swift       開檔、建表、遷移、維護、清除
│   │   ├── UserLearningDatabase+English.swift  english_word_usage 讀寫與快取
│   │   ├── UserLearningDatabase+Interpretation.swift  interpretation_preference 讀寫
│   │   ├── LearningRecordTypes.swift        EnglishWordUsage、InterpretationRecord、MaintenancePolicy
│   │   └── SQLiteStatement.swift            prepared statement／bind／step 的薄封裝與錯誤型別
│   └── LangModelAssembly/             （既有；新增對 LearningDBKit 的依賴）
│       ├── LMInstantiator_EnglishWordsExtension.swift  （修改：供給學習快取）
│       ├── LMInstantiator_LearningDBExtension.swift    （新增：static 共用入口、偏好 facade）
│       └── SubLMs/lmInterpretationPreference.swift     （移除；遷移邏輯搬入 LearningDBExtension）
└── Tests/
    ├── LearningDBKitTests/            （新增）
    └── LangModelAssemblyTests/        （既有；改寫偏好測試、追加英文詞學習測試）
```

- `LearningDBKit` **不**設定 `defaultIsolation(MainActor)`；型別為 `nonisolated`，內部以 serial
  `DispatchQueue` 保護 sqlite handle 與記憶體快取（比照 `KeyKeyUserDBKit.UserDatabase`）。
- `LangModelAssembly` target 的 `dependencies` 加入 `"LearningDBKit"`；`Package.swift` 的
  `dependencies` 加入 `.package(path: "../CSQLite3Lib")`。
- `CSQLite3Lib` 為純 C amalgamation，無系統函式庫依賴；Linux／Windows 的 Typewriter CI 仍可建置。

## 5. 資料庫結構

檔案：`vChewing_user-learning.sqlite`（連同 `-wal`、`-shm`），位於**預設使用者資料目錄**
（`LMMgr.dataFolderPath(isDefaultFolder: true)` 的上一層，與 POM `.dat` 同層；不隨使用者
片語目錄改變）。單元測試由 LMMgr 既有 sandbox 提供路徑，或直接使用記憶體資料庫。

開檔 PRAGMA：`journal_mode=WAL`、`synchronous=NORMAL`、`busy_timeout=250`。

```sql
CREATE TABLE IF NOT EXISTS schema_meta (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
-- 初始列：('schema_version', '1')、('last_maintenance', '<unix 秒>')

CREATE TABLE IF NOT EXISTS english_word_usage (
  scope       TEXT    NOT NULL,   -- '' = 全域；否則為前景程式 bundle identifier
  word        TEXT    NOT NULL,   -- 全小寫 ASCII 字母串（英文 key 正規形式）
  typed_form  TEXT    NOT NULL,   -- 最近一次遞交時的大小寫原形
  user_count  INTEGER NOT NULL,
  update_time REAL    NOT NULL,   -- Unix 秒
  PRIMARY KEY (scope, word)
);
CREATE INDEX IF NOT EXISTS idx_ewu_rank ON english_word_usage (scope, user_count DESC, update_time DESC);

CREATE TABLE IF NOT EXISTS interpretation_preference (
  scope          TEXT    NOT NULL,
  keyseq         TEXT    NOT NULL,  -- 段落的原始鍵序；目前為全小寫字母串，B 之後可含聲調鍵
  context        TEXT    NOT NULL,  -- 游標前最近一個非純空白節點的顯示文字；句首為 ''
  interpretation TEXT    NOT NULL,  -- 解讀 token：'english' | 'phonetic'；B 之後可擴充
  count          INTEGER NOT NULL,
  update_time    REAL    NOT NULL,
  PRIMARY KEY (scope, keyseq, context, interpretation)
);
CREATE INDEX IF NOT EXISTS idx_ip_lookup ON interpretation_preference (keyseq, context, scope, count DESC, update_time DESC);
```

與參考規格的對照：

| 本設計 | 參考規格 |
| --- | --- |
| `english_word_usage`，`scope = ''` | D4 `word_record_EN` |
| `english_word_usage`，`scope = <bundle id>` | D4 `<程式>.exe_EN` |
| `interpretation_preference`，`scope = ''` | D5 `Rollback_RB`（`engvkey`→`keyseq`、`prefstring`→`interpretation`、`prefixstring`→`context`） |
| `interpretation_preference`，`scope = <bundle id>` | D5 `<程式>.exe_RB` |
| （不存）原廠 `count` 欄 | 權重改由執行期查 `EnglishWordFrequencies.txt` |

## 6. LearningDBKit 對外 API 與執行緒模型

```swift
public struct EnglishWordUsage: Equatable, Sendable {
  public let scope: String
  public let word: String
  public let typedForm: String
  public let userCount: Int
  public let updateTime: Double
}

public struct InterpretationRecord: Equatable, Sendable {
  public let scope: String
  public let keyseq: String
  public let context: String
  public let interpretation: String
  public let count: Int
  public let updateTime: Double
}

public struct MaintenancePolicy: Sendable {
  public var idleDaysBeforeHalving: Double = 20
  public var keepTopPerScope: Int = 2_000
  public var maintenanceInterval: TimeInterval = 86_400
  public static let `default` = MaintenancePolicy()
}

public final class UserLearningDatabase: @unchecked Sendable {
  public init(path: String, policy: MaintenancePolicy = .default) throws
  public static func inMemory(policy: MaintenancePolicy = .default) throws -> UserLearningDatabase

  // 英文詞使用計數
  public func bumpEnglishWord(_ word: String, typedForm: String, scopes: [String], now: Double)
  public func englishWordUsage(word: String, scope: String) -> EnglishWordUsage?
  public func allEnglishWordUsage(scope: String) -> [String: EnglishWordUsage]

  // 解讀偏好
  public func bumpInterpretation(keyseq: String, context: String, interpretation: String,
                                 scopes: [String], now: Double)
  public func interpretations(keyseq: String, context: String, scope: String) -> [InterpretationRecord]
  // 依 count DESC, update_time DESC 排序

  // 維護
  public func performMaintenanceIfDue(now: Double)   // 依 last_maintenance 判斷
  public func decayAndPrune(now: Double)             // 無條件執行（測試與 clear 後使用）
  public func clearAll()
  public func flush()                                // 等待寫入佇列清空；測試用屏障
}
```

執行緒模型：

- 所有 SQL 在 `UserLearningDatabase` 私有的 serial queue 上執行。
- **讀取**（`englishWordUsage`、`allEnglishWordUsage`、`interpretations`）走記憶體快取：
  `englishCache: [scope: [word: EnglishWordUsage]]` 與
  `interpretationCache: [scope: [keyseq: [InterpretationRecord]]]`，以 `queue.sync` 讀取。
  全域 scope 於開檔時整表載入；其他 scope 首次被查詢時載入，最多常駐 8 個 scope（先進先出淘汰）。
- **寫入**（`bump*`）先同步更新快取，再以 `queue.async` 執行 UPSERT；學習為 best-effort。
- `flush()` 為 `queue.sync {}` 屏障。
- 所有 SQL 使用 prepared statement 與 `sqlite3_bind_*`；表名固定，不拼接字串。

UPSERT 語句形式（兩表同型）：

```sql
INSERT INTO english_word_usage (scope, word, typed_form, user_count, update_time)
VALUES (?1, ?2, ?3, 1, ?4)
ON CONFLICT (scope, word) DO UPDATE SET
  typed_form = excluded.typed_form,
  user_count = user_count + 1,
  update_time = excluded.update_time;
```

## 7. LMInstantiator 整合

新檔 `LMInstantiator_LearningDBExtension.swift`：

```swift
extension LMAssembly.LMInstantiator {
  /// 全程序共用的學習資料庫（CHS／CHT 兩個 LMI 同用）。nil 表示未開啟或開檔失敗。
  nonisolated static let mtxLearningDB: NSMutex<UserLearningDatabase?>

  /// LMMgr 啟動時呼叫；失敗記 log 並保持 nil。`legacyURL` 為舊版 JSON 偏好檔（見 7.3）。
  public static func openLearningDatabase(at url: URL, migratingLegacyPreferencesFrom legacyURL: URL?)
  public static func useInMemoryLearningDatabase()           // 單元測試用
  public static func closeLearningDatabase()

  // 英文詞學習（範圍取自 config.currentAppScope，見 7.4）
  public func memorizeEnglishWordUsage(key: String, typedForm: String)
  // 解讀偏好（範圍同上）
  public func memorizeInterpretationPreference(keyseq: String, context: String, prefersEnglish: Bool)
  public func fetchInterpretationPreference(keyseq: String, context: String) -> Bool?
  public func clearLearningData()                            // 供「清除選字記憶」呼叫
}
```

### 7.1 英文詞供給

`supplyEnglishWordUnigrams(keyArray:)` 與 `hasEnglishWordUnigramsFor(keyArray:)` 的查詢順序改為：

1. 詞頻表 `lmEnglishWords`（含執行期 `temporaryMap`）。
2. 學習資料庫快取：先查 `config.currentAppScope`（見 7.4），
   無則查全域 `''`。

學習快取命中時生成的 gram 與 `registerRuntimeEnglishWordGrams` 同形：

- 變體順序：`typed_form`、全小寫、首字大寫、全大寫（去重）。
- 分數：`base + bonus`，其中 `base = scoreOfEnglishWord(key) ?? -6.0`，
  `bonus = min(1.0, 0.25 × log2(1 + user_count))`；變體依序遞減 `0.0001`。
- 若詞頻表已有該 key，學習快取的 gram 與詞頻表 gram 併列，由既有去重規則（同讀音同值保留最高分）處理。

快取內容變更（`memorizeEnglishWordUsage`、`clearLearningData`、開檔）時遞增既有的
`mtxRuntimeEnglishGeneration`，使各 LMI 的 unigram LRU 快取失效。

### 7.2 解讀偏好

- `memorizeInterpretationPreference` 對 `['', config.currentAppScope]`（後者為空時只寫全域）各寫一筆，
  `interpretation = prefersEnglish ? "english" : "phonetic"`。
- `fetchInterpretationPreference`：`config.isEnglishWordsEnabled == false` 回傳 nil；
  否則先取 `config.currentAppScope` 下 `(keyseq, context)` 的最高 count 紀錄，無則取全域，無則 nil；
  回傳 `interpretation == "english"`。
- 既有的 `InterpretationPreferenceStore` 與其 JSON 檔案邏輯移除；`LMInstantiator.init` 的
  `interpretationPreferenceURL` 參數移除，LMMgr 改把該 URL 傳給 `openLearningDatabase(at:migratingLegacyPreferencesFrom:)`。

### 7.3 舊 JSON 檔遷移

`openLearningDatabase(at:migratingLegacyPreferencesFrom:)` 開檔成功後，若 `legacyURL` 指向的
`vChewing_interpretation-preference-data.json` 存在：
逐筆匯入為 `scope = ''`、`context = ''`、`count = 1`、`update_time = 匯入當下的時間（視為一次新的使用，避免被緊接的維護當成閒置紀錄修剪）`；
成功後將舊檔改名為 `vChewing_interpretation-preference-data.json.migrated`。解碼失敗則只改名、記 log。

### 7.4 逐程式範圍的傳遞

`LMInstantiator.Config` 新增 `currentAppScope: String = ""`。`syncPrefs()` 不碰它；由
Typewriter 層在每次事件處理前以 `currentLM.setOptions { $0.currentAppScope = session.clientBundleIdentifier }`
同步（見 8.1）。`Config` 參與 unigram LRU 快取的 fingerprint，因此切換 app 會自然使快取失效。

### 7.5 清除

`LMMgr.clearPerceptionOverrideModelData(_:)` 的呼叫點（選單「清除選字記憶」）加上
`LMAssembly.LMInstantiator.clearLearningData()`；`clearAll()` 後重寫 `schema_meta`。

## 8. Typewriter 端接線

### 8.1 協定

`SessionCoreProtocol` 新增：

```swift
/// 前景程式的 bundle identifier；無法取得時為空字串。供逐程式範圍的學習資料使用。
var clientBundleIdentifier: String { get }
```

並在 protocol extension 提供預設實作回傳 `""`。`InputSession` 已有同名 stored property，
自動滿足需求；`MockSession` 新增 stored property `clientBundleIdentifier`（預設 `""`），供測試指定範圍。

`InputHandlerProtocol.triageInput` 進入時同步 `currentLM.config.currentAppScope`。

### 8.2 遞交時學習（組字格內的英文節點）

`SessionCoreProtocol.switchState` 在下列分支、於 `commit(text:)` 與 `inputHandler?.clear()`
之前呼叫 `inputHandler?.memorizeCommittedEnglishSegments()`：

- `next.type == .ofCommitting`；
- `next.type == .ofEmpty` 且 `previous.hasComposition`。

`.ofAbortion`（Esc 放棄）不學。

`memorizeCommittedEnglishSegments()`：走訪 `assembler.assembledSentence`，對
`keyArray.count == 1`、key 符合 `^[a-z]+$`、且（長度 ≥ 2 或該 key 在詞頻表內）的節點，
呼叫 `currentLM.memorizeEnglishWordUsage(key:, typedForm: gram.value)`。

`commitOverflownComposition` 在 `dropKey` 之前對即將溢出的節點做同樣判斷與記錄。

### 8.3 遞交時學習（原始字母緩衝，D-4）

新增：

```swift
/// 若整段符合 ^[A-Za-z]{2,}$，記入英文詞使用計數（key 為全小寫、typed_form 為原文）。
func memorizeRawLetterSegmentIfWordLike(_ text: String)
```

於所有「以 ASCII 原文送出緩衝」的位置、在 `mixedAlphanumericalBuffer.removeAll()` 之前呼叫
（傳入不含尾端空白的緩衝原文）：

| 位置 | 情境 |
| --- | --- |
| `InputHandler_HandleStates.handleEnter` 混合模式分支 | Enter 送出 |
| `Typewriter_MixedAlphanumerical`：符號鍵沖出 | `` ` `` 鍵前先送出 |
| 同上：Shift+Space | 送出緩衝＋空白 |
| 同上：CJK 標點沖出 | 標點前先送出 |
| 同上：兩處 `onLexiconMatchFailure` 回退 | 詞庫查無、以 ASCII＋空白送出（傳 `originalMixedBuffer`） |
| 同上：Space 最終回退路徑 | 英文功能關閉或不符 key 正規形式 |
| 同上：`commitLiteralASCIIImmediately` | Option 直送前先送出待決內容 |

「字母移入組字格」的位置（auto-split 成功、BPMF 全匹配接手、`insertEnglishSegmentIntoAssembler`）
**不**在此處學，避免重複計數。

### 8.4 上下文與偏好呼叫端

新增：

```swift
/// 目標節點（key 起點為 keyOffset）之前、最近一個非純空白節點的顯示文字；無則為空字串。
func precedingContextText(beforeKeyOffset keyOffset: Int) -> String
```

- `applyCrossInterpretationSwapIfNeeded`：`memorizeInterpretationPreference(keyseq: lettersKey,
  context: precedingContextText(beforeKeyOffset: gramContext.keyOffset), prefersEnglish:)`。
- `Typewriter_MixedAlphanumerical` 的 `rememberedInterpretation`：
  `fetchInterpretationPreference(keyseq: buffer.lowercased(), context: precedingContextText(beforeKeyOffset: assembler.cursor))`。

## 9. 維護：衰減與修剪

`performMaintenanceIfDue(now:)` 於開檔時與每次 `bump*` 後檢查；距 `last_maintenance` 超過
`maintenanceInterval`（24 小時）即執行 `decayAndPrune(now:)`：

```sql
-- 兩表皆執行（interpretation_preference 以 count 欄取代 user_count）
UPDATE english_word_usage SET user_count = user_count / 2, update_time = ?now
 WHERE user_count > 0 AND (?now - update_time) >= ?idleSeconds;
DELETE FROM english_word_usage WHERE user_count <= 0;
-- 每個 scope 只保留前 N 筆
DELETE FROM english_word_usage
 WHERE rowid NOT IN (
   SELECT rowid FROM english_word_usage AS t
    WHERE t.scope = english_word_usage.scope
    ORDER BY user_count DESC, update_time DESC LIMIT ?keepTop);
```

執行後重載快取並更新 `last_maintenance`。常數集中於 `MaintenancePolicy`，暫不開放偏好設定。

## 10. 錯誤處理

| 情境 | 處置 |
| --- | --- |
| 開檔失敗（權限、路徑不存在且無法建立） | 記 `vCLMLog`，`mtxLearningDB` 保持 nil；所有 `memorize*` 為 no-op、`fetch*` 回傳 nil；行為退回目前純執行期模式。不崩潰、不彈窗。 |
| 開檔或首次查詢回報 `SQLITE_CORRUPT`／`SQLITE_NOTADB` | 比照 `LMMgr.relocateWreckedPOMData`：將主檔與 `-wal`、`-shm` 改名為 `[LEARNDB-CRASH][yyyyMMdd-HHmm]<原名>`，重建空庫後繼續。 |
| 寫入失敗（`SQLITE_BUSY` 逾時、磁碟滿） | 記 log 後忽略該筆；快取已更新，下次同鍵寫入會帶入正確計數。 |
| `schema_version` 大於程式支援版本 | 視為開檔失敗處理（保持 nil），避免破壞新版資料。 |

## 11. 測試計畫

### 11.1 `LearningDBKitTests`（新 test target，全部使用 `inMemory()`）

- 建表與 `schema_meta` 初始列；重複開啟同一路徑不重建。
- `bumpEnglishWord`：首次插入 count=1；再次遞增並更新 `typed_form`；多 scope 各自計數。
- `allEnglishWordUsage(scope:)` 與 `englishWordUsage(word:scope:)` 與 SQL 一致（`flush()` 後直接 SQL 比對）。
- `bumpInterpretation` 與 `interpretations`：排序為 count DESC、update_time DESC；不同 context 互不干擾。
- `decayAndPrune`：閒置剛好 20 天者減半、19.9 天者不變；減至 0 者刪除；第 2001 筆被修剪、第 2000 筆保留；各 scope 獨立修剪。
- `performMaintenanceIfDue`：24 小時內不重複執行。
- `clearAll` 後兩表為空、`schema_meta` 重建。
- 對一個非 SQLite 內容的檔案 `init(path:)` 拋出錯誤（損毀偵測）。

### 11.2 `LangModelAssemblyTests`

- `LMEnglishWordsTests` 追加：`memorizeEnglishWordUsage` 後 `hasUnigramsForFast(["word"])` 為 true、
  `unigramsFor` 首筆 value 為 `typed_form`；分數隨計數單調遞增且不超過 `base + 1.0`；
  `currentAppScope` 有紀錄時優先於全域；`isEnglishWordsEnabled == false` 時不供給、`memorize*` 不寫入；
  磁帶模式不供給。
- `LMInterpretationPreferenceTests` 改寫：同 `(keyseq, context)` 命中、不同 context 不命中；
  app scope 優先於全域；`clearLearningData` 後為 nil；舊 JSON 遷移後可查到 `context = ''` 的紀錄且舊檔已改名。
- 測試前後以 `useInMemoryLearningDatabase()`／`closeLearningDatabase()` 隔離，並還原 PrefMgr 設定。

### 11.3 `TypewriterTests`（`InputHandlerTests_Cases5.swift` 新增 IH504–IH506 與 IH510–IH515）

- IH510：`callsu3` Enter 後，清空執行期暫存並重建 handler，`hasUnigramsForFast(["call"])` 仍為 true。
- IH514：`iphone␠` Enter 後清空執行期暫存，再次 `iphone␠` 得到 `iphone ` 節點而非 `iphon＋ㄍ`。
- IH511：`rup` Enter（原始緩衝直送）後 `rup` 已記入計數；`ab1` Enter（含數字）不記入。
- IH512：`ji3callsu3` Esc 後 `call` 未記入。
- IH504：在 context「我」下把 `ai` 換成英文後，`ji3ai␠` 出英文、`su3ai␠` 出「摸」。
- IH505／IH513：MockSession 指定 `clientBundleIdentifier = "test.app"` 時，`triageInput` 同步後 `currentLM.config.currentAppScope == "test.app"`，且計數寫入 `''` 與 `test.app` 兩個 scope。
- 既有 IH44x～IH45x 測試不得回歸。

## 12. 文件、倉庫衛生與提交規範

- `algorithm.md`「注音／英文混合輸入」小節新增「使用者學習資料庫」段落（資料表、範圍、上下文語義、衰減）。
- `Docs-MixedInput-EnglishLexicon-UserGuide.md` 第 5 節「學習機制」改寫（SQLite 檔名與位置、嚴格上下文、逐程式、清除方式）；第 6 節已知限制移除「執行期 64 筆」。
- `.gitignore` 新增 `spec/*.db`、`spec/*.db-wal`、`spec/*.db-shm`：`spec/` 內的 D1、D2 為原廠著作物，絕不進版控。
- Commit 訊息遵循 `模組 // 子模組: 變更.`，例如 `LMAssembly // LearningDBKit: Add SQLite user-learning database.`。
- 所有工作只在本機分支進行，**不 push 到 remote**。

## 13. 驗收案例（對照參考規格第 10 節）

| 參考規格 # | 按鍵 | 預期 | 本設計涵蓋點 |
| --- | --- | --- | --- |
| 2 | `ji32/32/3 call su3` ⏎ | 我等等call你；`call` 計數 +1（全域與前景程式） | 8.2 |
| 8 | `call␠`、`hello␠` ⏎ | 原樣＋空白；兩詞計數 +1 | 8.2 |
| 24 | `rupwu0` ⏎ | rupwu0；不記入（含數字） | 8.3 |
| 29 | `iphone␠` Shift`g` `oogle␠` ⏎ | iphone Google␠；`iphone`、`google` 計數 +1、`typed_form` 分別為 `iphone`、`Google` | 8.2 |
| — | 重啟輸入法後 `iphone␠` | 不再被撕裂為 `iphon＋ㄍ` | 7.1 |
| — | 候選窗把 `ai` 換英文（前文「我」）後 `ji3ai␠` | 我ai | 7.2、8.4 |
| — | 同上但 `su3ai␠` | 你摸（上下文不同，不套用） | D-2 |
