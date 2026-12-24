# 外部詞庫（子專案 E）設計規格

| 項目 | 內容 |
| --- | --- |
| 來源需求 | `spec/Docs-IME-DictionaryReferenceSpec.md` §6（D1／D2 對應建議）、§7（資料與程式碼分離）、§1.2（資料歸屬）、§3.16（隱藏層觀念） |
| 基礎 | 分支 `feat/user-learning-db` 上已完成的子專案 A（學習資料庫）、D（ASUS 學習資料匯入）、B（替代文字列）、C（自動完成與英文前綴補全） |
| 日期 | 2026-09-20 |

---

## 1. 目標與範圍

讓唯音能載入一份**自有格式的 SQLite 外部詞庫**，以補齊原廠詞庫沒有的詞彙，並附一支一次性轉換器把 ASUS 智慧輸入法的兩個基礎詞庫轉成該格式。

範圍內：詞庫檔格式、唯讀載入器、與語言模型匯流的掛接、雙層（主層／隱藏層）語義、英文詞表併入、偏好與設定顯示、轉換器、測試與文件。

範圍外：中文 Base 的輔助表（`valid_zhuyin_spelling`、`tsi_measureword_src_CH`、`profanity`、`shortcut`）一律不轉；英文 Base 的 26 張 `translation_*_EN` 依 §6「不移植」；`most_common_twentyK_EN`、`proper_nouns_EN`、`phrase_sentences_EN` 本輪不轉。線上詞庫更新與版本比對不實作。

## 2. 決策紀錄

| # | 決策 | 理由 |
| --- | --- | --- |
| E-1 | 詞庫以自有 SQLite 格式儲存，不沿用上游 VanguardTrie 的 trie 形 SQL schema | 上游只有產生器、沒有 Swift 讀取器；其 schema 為原廠 trie 設計。自訂扁平 schema 與我們的查詢模式（精確鍵鏈、前綴）一一對應，好寫好測 |
| E-2 | 雙層：主層與原廠對等參與組句；隱藏層不參與組句，只在候選清單末端出現 | 完全比照參考產品 D1 的主層／隱藏層結構（§3.16、§6） |
| E-3 | 英文詞表併入，作為子專案 C 既有三層來源之後的第四層 | 既有 2.5 萬詞的排序完全不受影響，外部詞庫只補它沒有的詞 |
| E-4 | 轉換器為一次性工具，不做成常駐功能 | 使用者明示；詞庫產生後即固定 |
| E-5 | **轉出的詞庫檔 commit 進版控並隨 App 打包** | 使用者在被告知後明確選擇此路。**此決定與本倉庫 `spec/Docs-IME-DictionaryReferenceSpec.md` §1.2「D1、D2 的內容為原廠商著作物……不得散布、不得併入倉庫」相牴觸**，亦與 §7「資料留在使用者本機」的設計意圖相反。記錄於此以備日後檢視；push 或分發建置前應重新評估 |
| E-6 | 載入順序為「使用者資料夾優先，找不到才用 App 內建」 | 讓詞庫可在不重建 App 的前提下替換 |
| E-7 | 偏好 `ExternalLexiconEnabled` 預設**開啟** | 詞庫既然隨 App 打包，預設關閉等於白帶；開關留作與原廠詞庫對照之用 |
| E-8 | 詞庫檔以 `journal_mode=DELETE` 產生 | 避免產生 `-wal`／`-shm` 旁檔。沙盒下開檔面板只授權主檔，WAL 旁檔讀不到會導致開檔失敗（見 commit c5c67050） |

## 3. 詞庫檔格式

檔名 `vChewing_external-lexicon-<mode>.sqlite`，`<mode>` 取 `cht` 或 `chs`。本輪只產生 `cht`。

```sql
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

CREATE INDEX idx_zhuyin_reading_tier ON zhuyin_entries(reading_key, tier);

CREATE TABLE english_entries (
  word TEXT PRIMARY KEY,
  score REAL NOT NULL
) WITHOUT ROWID;
```

- `reading_key`：以連字號串接的注音鍵鏈，與唯音內部慣例一致（例：`ㄕㄨˋ-ㄍㄨㄛˇ`）。
- `tier`：`0` 為主層、`1` 為隱藏層。
- `score`：唯音的對數分數，見 §5。
- `meta` 必備鍵：`schema_version`（本規格為 `1`）、`mode`（`imeModeCHT`／`imeModeCHS`）、`source`（自由文字，記錄來源與授權狀態）、`generated_at`（ISO 8601）、`main_count`、`hidden_count`、`english_count`、`converter_version`。

## 4. 載入器

新檔 `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/SubLMs/LMExternalLexicon.swift`，以既有的 `CSQLite3Lib` 唯讀開檔。

```swift
public final class LMExternalLexicon {
  public enum Tier: Int, Sendable { case main = 0, hidden = 1 }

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

  /// 開檔失敗、schema 版本不符、缺少必備表或 meta 不完整時回傳 nil。
  public init?(path: String, expectedMode: String)

  public var meta: Meta { get }

  /// 精確鍵鏈查詢。
  public func unigrams(keyChain: String, keyArray: [String], tier: Tier) -> [Homa.Gram]

  /// 嚴格更長詞查詢，供子專案 C 的 `chineseCompletions` 使用；只查主層。
  public func longerEntries(readingPrefix: String, limit: Int) -> [Homa.Gram]

  /// 英文前綴查詢。
  public func englishEntries(prefix: String, limit: Int) -> [(word: String, score: Double)]
}
```

`LMInstantiator` 以 `static var lmExternalLexicon: LMExternalLexicon?` 持有，與 `factoryTrie` 同為程序層級共用狀態；所有會載入或替換它的測試 suite 必須掛上 `.exclusiveLMGlobalState`。

開檔沿用 commit c5c67050／a2a52434 的作法：先唯讀開檔，首次查詢失敗就以 `file:` URI 加 `immutable=1` 重開一次。

## 5. 匯流掛接與雙層語義

### 5.1 主層

在 `LMInstantiator.unigramsFor(keyArray:)` 追加原廠核心辭典結果之後，插入主層結果。去重規則：若同一組（`keyArray`, `value`）已存在於當時的 `rawAllUnigrams`（含原廠與使用者片語），外部詞庫那筆捨棄。

主層因此正常參與 Homa 的 DAG 組句競爭。

### 5.2 隱藏層

隱藏層**不得**出現在 `unigramsFor` 的回傳值，組句永遠看不到它。

`LMInstantiator` 另外提供：

```swift
public func hiddenExternalUnigramsFor(keyArray: [String]) -> [Homa.Gram]
```

`InputHandler.generateArrayOfCandidates(fixOrder:)`（`InputHandler_CoreProtocol.swift`）在追加子專案 C 的英文補全候選之後，再追加隱藏層候選，彼此依分數由高至低排序，並以（鍵鏈, 值）對清單內既有項目去重。既有候選的順序一律不變動。

### 5.3 分數正規化

轉換器計算，載入器不再調整：

```
tierTotal = 該層「實際收錄」的所有 count 的總和（不含被規則濾除或去重時落敗的列）
score     = max(-9.4, log10(max(count, 1) / tierTotal))
```

分母刻意只計實際收錄的列：分數表達的是「在我們產出的這份詞庫裡」的相對詞頻，把被丟棄的列也算進分母只會讓所有存活條目一律偏低而無實益。

下限 -9.4 是為了避開唯音既有的哨兵值（不合規讀音的降權值 -9.5、替代文字字面 gram 的 -114）。主層與隱藏層各自以自己的總和計算。

## 6. 英文詞庫

既有的 `Self.lmEnglishWords`（`EnglishWordFrequencies.txt`，約 2.5 萬詞）維持不動。

- `LMInstantiator_AutoCompletionExtension.swift` 的 `EnglishCompletion.Source` 新增 `externalLexicon`，排序權重排在既有 `lexicon` 之後。`englishCompletions(prefix:limit:)` 在既有三層之後查外部詞庫，並沿用既有的 `seen` 去重（同一個詞已被前面任一層收錄就跳過）。
- 混打時的英文候選（`supplyEnglishWordUnigrams`）同樣追加外部詞庫的結果，並對既有結果去重。

## 7. 檔案位置、偏好與生命週期

### 7.1 位置

1. 使用者資料夾：`<使用者資料夾>/vChewing_external-lexicon-<mode>.sqlite`。存在即優先採用。
2. App 內建：置於 `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/Resources/` 並 commit，與 `EnglishWordFrequencies.txt` 同處一個目錄，由該套件既有的 `.process("Resources")` 自動打包（不另開子目錄，以免 SwiftPM 的資源處理改變路徑結構）。執行期沿用 `LMInstantiator_EnglishWordsExtension.swift` 內既有的 bundle 解析輔助（依序查 `Bundle.main.resourceURL`、`Bundle.main.bundleURL` 等候選路徑）；**不得使用 `Bundle.module`**，理由與該處註解相同。

兩者皆不存在時，外部詞庫功能靜默停用，行為與實作前完全相同。

### 7.2 偏好

`UserDef.kExternalLexiconEnabled`（raw value `ExternalLexiconEnabled`，預設 `.bool(true)`），`PrefMgrProtocol.externalLexiconEnabled`，`PrefMgr` 以 `@AppProperty` 提供。Cocoa 與 SwiftUI 的**辭典**設定分頁各加一列開關；四個 `Localizable.strings` 各加 `shortTitle` 與 `description` 兩個 i18n 鍵。

切換偏好即時載入或卸載，不需重啟輸入法。

### 7.3 設定顯示

辭典分頁在開關下方顯示目前載入的詞庫資訊：來源、產生時間、主層／隱藏層／英文筆數。資料由 `LMMgr.externalLexiconMeta(mode:)` 自 `meta` 表讀出；未載入時顯示「未載入」。

## 8. 轉換器

新增 executable target `AsusBaseLexiconConverter`，置於 `Packages/vChewing_OtherIMEDataReader`，相依 `CSQLite3Lib`、`Tekkon` 與既有的 `AsusSmartInputDBKit`。

```
swift run AsusBaseLexiconConverter \
  --zhtw <ZHTW_Dictionary_Base_decrypted.db> \
  --english <English_Dictionary_Base_decrypted.db> \
  --output <vChewing_external-lexicon-cht.sqlite> \
  [--mode imeModeCHT] [--source "<自由文字>"]
```

處理規則：

- 中文主層讀所有 `ZhuYin_tsi_%` 分片表（38 張，約 101,199 筆），隱藏層讀所有 `ZhuYin_hidden_tsi_%`（38 張，約 49,552 筆）。兩者欄位皆為 `tsi TEXT, bpmf TEXT, count INTEGER, user_count INTEGER`。
- `bpmf` 為未分隔的連續注音，以既有的 `AsusSmartInputDBKit.AsusReading.splitSyllables(_:)` 切分。
- 每筆須同時滿足三個條件才收錄，否則計入略過統計：切分成功；音節數等於詞的字數；每個音節以 `Tekkon.Composer` 判定 `isPronounceable` 為真。
- 英文讀 `All_word_phrase_EN`（約 29,494 筆，欄位 `word TEXT, count INTEGER, user_count INTEGER`）。只收全為 ASCII 字母的詞。
- 分數依 §5.3 計算；`user_count` 一律忽略（那是原機器上使用者的學習計數，屬 D3／D4 範疇，已由子專案 D 處理）。
- 同一（鍵鏈, 值）在同層重複出現時取 `count` 較大者。
- 輸出結束後印出各層收錄與略過的筆數。

轉換器只在本機執行一次，不整合進 App，也不進入發行流程。

## 9. 錯誤處理

下列情形一律記一次日誌後視同「沒有外部詞庫」，不崩潰、不阻擋啟動、不影響既有行為：檔案不存在、開檔失敗、缺少必備表、`meta` 缺鍵、`schema_version` 不等於 1、`mode` 與當前輸入模式不符、查詢期間 SQLite 回傳錯誤。

轉換器遇到來源檔開不了或缺少預期表時，印出訊息並以非零狀態結束，不產生半成品輸出檔。

## 10. 驗收測試

| # | 情境 | 期望 |
| --- | --- | --- |
| EL01 | 主層有、原廠沒有的鍵鏈 | `unigramsFor` 含該筆，且組句結果採用它 |
| EL02 | 隱藏層條目 | 不出現在 `unigramsFor` 的回傳值 |
| EL03 | 隱藏層條目 | 出現在候選清單，且位於所有既有候選之後 |
| EL04 | 隱藏層與既有候選同（鍵鏈, 值） | 候選清單只出現一次 |
| EL05 | 主層與原廠同（鍵鏈, 值） | `unigramsFor` 只出現一次，且保留原廠那筆 |
| EL06 | 外部英文詞不在內建詞頻表 | 出現在 `englishCompletions`，`source == .externalLexicon`，排在內建詞條之後 |
| EL07 | 外部英文詞已在內建詞頻表 | 不重複出現 |
| EL08 | 詞庫檔不存在 | 所有查詢行為與未實作時相同 |
| EL09 | 詞庫檔毀損或 `schema_version` 為 2 | 靜默停用，不崩潰 |
| EL10 | `mode` 為 `imeModeCHS` 但當前為 CHT | 靜默停用 |
| EL11 | 使用者資料夾與 App 內建同時存在 | 採用使用者資料夾那份（以 `meta.source` 區辨） |
| EL12 | 偏好關閉 | 所有查詢行為與未實作時相同；重新開啟後即時恢復 |
| EL13 | 轉換器：合成的分片來源 | 主層／隱藏層筆數正確、鍵鏈以連字號串接、分數落在 (-9.4, 0) |
| EL14 | 轉換器：音節數與字數不符、含不可發音音節 | 該筆略過並計入統計 |
| EL15 | 打字端對端：只存在於外部主層的讀音 | 組字區得到該詞 |

`LangModelAssemblyTests`（`Packages/vChewing_LangModelAssembly`）內、會載入／卸除／替換
本文件所述程序層級共用狀態（外部詞庫、原廠辭典、英文詞頻資料等）的測試 suite，皆須
掛上 `.exclusiveLMGlobalState`。此要求僅約束該 target：`.exclusiveLMGlobalState` 的鎖
是該 target 測試檔內的一個 private static（見
`Tests/LangModelAssemblyTests/_LMGlobalStateExclusiveTrait.swift`），對其它 package
（例如 `vChewing_Typewriter`、`vChewing_MainAssembly4Darwin`）的測試 suite 不可見；
而且 SwiftPM 本就會把各 package 的測試放在各自獨立的行程裡執行，其它 package 的測試
即使操作到同一份語言模型狀態，也不會與 `LangModelAssemblyTests` 內的測試在同一行程
內平行排程、彼此干擾，因此沒有、也無法要求它們掛上這個 trait。

## 11. 文件

- `Docs-MixedInput-EnglishLexicon-UserGuide.md` 新增第 12 節：外部詞庫是什麼、偏好開關在哪、如何以使用者資料夾替換、如何跑轉換器、以及 E-5 的著作權注意事項。
- `algorithm.md` 在「自動完成與英文前綴補全」條目之後新增一條，說明雙層語義與分數正規化。
