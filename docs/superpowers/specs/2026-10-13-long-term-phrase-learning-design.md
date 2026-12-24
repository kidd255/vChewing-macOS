# 設計：中文長期選字學習（仿 ASUS 使用者詞記錄）

| 項目 | 內容 |
| --- | --- |
| 文件性質 | 子專案 F 的設計規格（brainstorming 定案版） |
| 撰寫日期 | 2026-10-13 |
| 分支 | `feat/user-learning-db`（基於 HEAD `348903f8`） |
| 上游需求 | `spec/Docs-IME-DictionaryReferenceSpec.md` §3.5、§3.6、§4、§4.1、§4.2、§4.3、§8.8、§8.9 |
| 相關規格 | `2026-09-19-user-learning-database-design.md`（A：學習資料庫）、`2026-09-19-asus-learning-data-import-design.md`（D：匯入器）、`2026-09-20-external-lexicon-design.md`（E：外部詞庫） |

---

## 1. 背景：匯入的中文學習為何失效

子專案 D 把 ASUS 智慧輸入法的中文學習資料（D3，`user_count` 長期累積、閒置 20 天才減半）
寫進唯音的漸退記憶模組（POM，`LXPerceptor`）。POM 是短期記憶，三個性質讓匯入資料幾乎無效：

1. **硬截止**：權重函式在 8 天視窗外直接淘汰；不帶前後文的鍵（`()&()&(讀音,預設值)`，即匯入的鍵形）
   視窗再乘 0.85，只剩 6.8 天。匯入時間戳一律為匯入當下（2026-09-20），故約 9/27 全數失效。
   以測試模擬：1 天、6 天前匯入的「按鍵」仍生效，7 天、23 天前匯入者打 `04ru04` 得「案件」。
2. **容量 500 鍵（LRU）**：匯入器依讀音排序寫入，超過 500 鍵時先寫入者被淘汰；留下的是讀音排序
   在後者，而非使用次數高者。
3. **只在無前文時生效**：不帶前後文的鍵在查詢時只匹配「前面沒有其他字詞」的情境（組字區開頭或
   標點之後），故「我按鍵」這類句中位置從未生效。

另外，唯音的手動選字學習本身正常（選一次「按鍵」後再打即為「按鍵」），但同樣在 8 天後遺忘；
參考產品則是長期累積。參考規格 §6 建議「沿用 POM 並以偏好旗標可調」，使用者選擇改走本設計
（仿參考產品的長期計數模型）。

## 2. 目標與範圍

### 2.1 目標

- ASUS 匯入的中文學習長期有效，且不論前文為何都生效。
- 在唯音手動選過的字詞長期記住（超過 8 天仍為首選），選回原詞即換回。

### 2.2 在範圍內

- `LearningDBKit` 新增中文字詞使用次數表（schema v2）與讀寫、維護、匯入 API。
- `LMInstantiator` 在單元圖查詢中依學習紀錄提升候選分數（全域＋逐程式範圍）。
- Typewriter 層在送出時記錄手動選字與已學字詞的使用。
- D 的匯入器改把中文學習寫進新表，不再寫 POM；報告欄位與四語介面字串更新。
- 使用者指南、`algorithm.md` 更新；單元與端到端測試。

### 2.3 不在範圍內

- Tab 輪替（`revolveCandidate`）不算手動選字（與 POM 既有行為一致）。
- 不改 POM 本身（壽命、容量、鍵形皆不動）。
- 不憑空供給任何詞庫與使用者片語都沒有的字詞（外部詞庫隱藏層例外，見 F-9）。
- Windows 程式名稱對應 macOS bundle identifier：匯入的逐程式表仍併入全域（沿用 D）。
- 瀏覽或逐筆刪除學習紀錄的介面（以「選回原詞」與清除選單處理）。2026-10-14 修訂：逐筆移除另可透過
  候選窗右鍵選單——「減重」與「排除」會忘記該字詞在所有範圍、繁簡兩種寫法的紀錄（見 F-15）；瀏覽介面仍不在範圍內。

## 3. 決策紀錄

| 編號 | 決策 | 理由 |
| --- | --- | --- |
| F-1 | 以長期計數模型（仿參考產品 D3）承載中文學習，取代 POM 承載匯入資料 | 使用者選擇 B 方案；POM 的 8 天截止與 500 鍵容量不適合長期資料 |
| F-2 | **只有手動選字會累加次數**：候選窗選字、套用替代文字列、帶入自動完成（皆為組字器節點的 `isExplicit`）；Tab 輪替與 POM 自動套用不算（2026-10-14 修訂：手動選字指組字器節點為 explicit，**且**其 (讀音, 字詞) 已由候選窗選字、手動套用替代文字列（`learn == true`）或接受自動完成記入處理器的 `manuallySelectedPhraseKeys`；Homa 的 Tab／Shift+Space 輪替也會把節點標為 explicit，所以需要這個集合，不能單看 `isExplicit`；打字時自動重新套用記住的替代文字列不算） | 使用者選擇「手動選過才算」 |
| F-3 | 手動選字的次數規則：`新次數 = max(自身次數 + 1, 同讀音同範圍其他字詞的最高次數 + 1)` | 選了立刻成為首選、選回原詞立刻換回，即使匯入的次數很大（例如 30）也成立 |
| F-4 | 送出時「未手動選、但已有紀錄」的字詞只更新 `update_time`，不加次數 | 經常使用的已學字詞不會被當成閒置而減半 |
| F-5 | 單字與多字詞都學 | 使用者選擇；單字只影響該讀音單獨成字的情境 |
| F-6 | 以「調整詞庫分數」實作：在 `unigramsFor` 內把學過的字詞提升到該讀音最高分之上 | 使用者選擇；組字與候選窗順序一致，行為可預測 |
| F-7 | 與 POM 衝突時 POM 優先 | POM 依前後文、只在使用者最近於相同前後文手動改過時出現 |
| F-8 | 手動選擇優先於使用者片語；過濾清單優先於學習 | 使用者明確選過的才是首選；被排除的詞不得復活 |
| F-9 | 學過的字詞若只存在於外部詞庫隱藏層，查詢時一併拉進組字 | 隱藏層原本只出現在候選窗後段；不拉進來的話選了也沒效果 |
| F-10 | 不新增開關：跟隨「在敲字時自動套用來自漸退記憶模組的建議」（`FetchSuggestionsFromPerceptionOverrideModel`）；選單「清除臨時記憶語彙資料」一併清除 | 比照 A 的 D-3；選字記憶關閉時使用者預期沒有任何選字學習 |
| F-11 | 範圍：同時寫全域與目前 App；查詢時目前 App 有紀錄就用之，否則用全域 | 比照 A 的英文詞與參考規格 §4.1、§4.3（逐程式優先） |
| F-12 | 遺忘：閒置 20 天減半、減到 0 刪除、每範圍保留 2,000 筆、每日至多整理一次 | 參考規格 §4.2；沿用 A 的 `MaintenancePolicy` |
| F-13 | 匯入：原廠詞庫有此詞且非唯音預設首選 → 新表（全域、次數取 MAX、時間＝匯入當下），不再寫 POM；判斷「是否為預設」時不計學習資料。某讀音有同音詞因此匯入時，ASUS 資料中該讀音的預設詞也以其次數一併匯入（2026-10-14 審查修訂） | 重複匯入不累加；避免前一次匯入影響本次判斷；保留 ASUS 的相對排序，避免用得較少的同音詞永久蓋過用得較多的預設詞 |
| F-14 | 磁帶模式、逐字選字模式不學也不套用；系統驗證對話框（`com.apple.SecurityAgent`）內不學 | 磁帶的鍵與分數體系不同；逐字選字有專屬排序；密碼框比照 A |
| F-15 | 候選窗右鍵選單：「加重」視同一次手動選字（全域＋目前 App；系統驗證對話框內不記錄）；「減重」與「排除」忘記該 (讀音, 字詞) 在所有範圍、繁簡兩種寫法的紀錄，不受偏好開關影響（2026-10-14 新增） | 加重是明確的選字意圖，但密碼框的不學規則（F-14）一視同仁；繁簡模式共用同一個學習資料庫，只忘記目前模式的寫法會讓另一種模式的提升殘留，故比照既有減重對使用者片語與 POM 兩種寫法（`valueReversed`）都處理的作法；使用者明確要求降低或排除，不應被開關擋下 |
| F-16 | 長期學習不受偏好「以固定順序來陳列選字窗內的候選字」（`UseFixedCandidateOrderOnSelection`）影響：學過的字詞仍排在前面；該設定仍只管 POM 對候選順序的調整（2026-10-14 新增） | 長期學習是分數提升而非 POM 的重排；固定順序的本意是不讓漸退記憶影響陳列，不該連使用者長期選定的結果一起壓掉 |
| F-17 | 所有學習次數（中文長期選字、英文詞使用、解讀偏好）共用上限 1,000,000：記錄時飽和遞增（英文詞與解讀偏好的 SQL 加一同樣以 `MIN(次數 + 1, 上限)` 限制在上限內），匯入的次數先夾到上限；持久化的超大次數（例如被竄改的 `Int.max`）加一時不會溢位崩潰（2026-10-14 新增） | 損毀或被竄改的 ASUS 檔或資料庫列不得讓輸入法在下一次使用該詞時崩潰；正常使用遠達不到此值，夾到上限不影響排序 |

## 4. 資料庫結構（schema v2）

`UserLearningDatabase.currentSchemaVersion` 由 1 升為 2。開檔時 `CREATE TABLE IF NOT EXISTS`
新表即完成遷移；既有兩張表與其資料不動。

```sql
CREATE TABLE IF NOT EXISTS chinese_phrase_usage (
  scope       TEXT    NOT NULL,   -- '' = 全域；否則為前景程式 bundle identifier
  reading     TEXT    NOT NULL,   -- 以 '-' 串接的注音讀音，例如 'ㄢˋ-ㄐㄧㄢˋ'
  value       TEXT    NOT NULL,   -- 字詞（簡繁各自為一筆；寫法相同者共用）
  user_count  INTEGER NOT NULL,
  update_time REAL    NOT NULL,   -- Unix 秒
  PRIMARY KEY (scope, reading, value)
);
CREATE INDEX IF NOT EXISTS idx_cpu_rank
  ON chinese_phrase_usage (scope, reading, user_count DESC, update_time DESC);
```

| 本設計 | 參考規格 |
| --- | --- |
| `chinese_phrase_usage`，`scope = ''` | D3 全域使用者詞記錄表 |
| `chinese_phrase_usage`，`scope = <bundle id>` | D3 `<程式>.exe_CH` 逐程式表 |
| （不存）原廠 `count` | 執行期由詞庫分數提供 |

## 5. LearningDBKit API

```swift
public struct ChinesePhraseUsage: Equatable, Sendable {
  public let scope: String
  public let reading: String
  public let value: String
  public let userCount: Int
  public let updateTime: Double
}

extension UserLearningDatabase {
  /// F-3：對每個範圍套用「max(自身＋1, 同讀音其他最高＋1)」並更新時間。
  public func recordChinesePhraseSelection(reading: String, value: String, scopes: [String], now: Double)
  /// F-4：僅對已有紀錄的範圍更新時間；沒有紀錄的範圍不新增。
  public func touchChinesePhraseUsage(reading: String, value: String, scopes: [String], now: Double)
  /// 依 user_count DESC、update_time DESC 排序；走記憶體快取。
  public func chinesePhraseUsages(reading: String, scope: String) -> [ChinesePhraseUsage]
  /// F-13：寫入全域範圍，次數與既有紀錄取 MAX，時間為 now；回傳實際新增或提高的筆數。
  public func importChinesePhraseUsages(_ records: [(reading: String, value: String, count: Int)], now: Double) -> Int
}
```

- 快取與執行緒模型比照英文詞：全域範圍開檔時整表載入，其他範圍首次查詢時載入、最多常駐 8 個
  範圍；寫入先更新快取再以序列佇列非同步 UPSERT。
- `decayAndPrune(now:)`、`clearAll()` 涵蓋新表。

## 6. LMInstantiator 整合

### 6.1 開關

`LMInstantiator.Config` 新增 `isChinesePhraseLearningEnabled: Bool = false`，由 `syncPrefs()`
依 `fetchSuggestionsFromPerceptionOverrideModel` 設定；`isCassetteEnabled` 或 `isSCPCEnabled`
為真時視同關閉。`Config` 已參與單元圖快取指紋。

### 6.2 分數提升

在 `unigramsFor` 的快速路徑與 `unigramsForWithAlternatives` 兩處，於 `consolidate(filter:)`
之後、排序之前套用（只處理讀音不以 `_` 開頭、且非英文 key 的查詢）：

1. 取學習紀錄：`config.currentAppScope` 範圍有紀錄就用之，否則用全域 `''`。
2. F-9：紀錄中的字詞若不在結果內，查外部詞庫隱藏層（`hiddenExternalUnigramsFor`），找到且不在
   過濾清單內者併入結果。
3. 令 `top` 為結果中的最高分、`n` 為命中的學習紀錄筆數。學過的字詞依紀錄順序（次數多→最近用，
   `rank` 從 0 起算）指派 `top + 0.000114514 × (n − rank)`（常數與使用者片語單字加成所用者相同）；
   `top` 為 0（例如使用者片語）時結果會略大於 0，須以測試確認 Homa 組字與候選排序照常運作。
   只改 `keyArray` 與本次查詢完全相同的條目（前綴部分比對的使用者片語不動）。
4. 其餘條目不動，最後照常依分數排序並寫入快取。

### 6.3 快取失效與 facade

- 新增 `mtxChinesePhraseLearningGeneration`，任何寫入、清除、開檔、匯入時遞增；兩條查詢路徑的
  快取指紋都納入它。
- facade（範圍取自 `config.currentAppScope`，空字串時只寫全域）：
  `memorizeChinesePhraseSelection(reading:value:)`、`touchChinesePhraseUsage(reading:value:)`；
  static `importChinesePhraseUsages(_:)`。
- 提供「不計學習資料」的查詢方式，供匯入器判斷原始預設首選（F-13）。

## 7. Typewriter 端接線

新增 `memorizeCommittedChineseSegments()`，呼叫點與 A 的 `memorizeCommittedEnglishSegments()`
相同：`SessionCoreProtocol.switchState` 進入 `.ofCommitting`、或由有組字內容進入 `.ofEmpty` 時，
以及 `commitOverflownComposition` 丟棄節點之前。`.ofAbortion`（Esc）不學。

走訪 `assembler.assembledSentence`：

- 跳過：讀音以 `_` 開頭（標點等）、英文 key（`^[a-z]+$`）、讀音不是合法注音、字詞與讀音相同
  （注音文）的節點。
- `gram.isExplicit` 為真 → `memorizeChinesePhraseSelection`；否則 → `touchChinesePhraseUsage`。
  2026-10-14 修訂：手動選字須同時符合「節點為 explicit」**且**「其 (讀音, 字詞) 在處理器的
  `manuallySelectedPhraseKeys` 內」；該集合由候選窗選字（`consolidateNode(explicitlyChosen:)`）、手動套用替代
  文字列（`learn == true`）與接受自動完成記入，`clear()` 時清空。Homa 的 Tab／Shift+Space 輪替也會把節點標為
  explicit，所以不能單看 `isExplicit`；打字時自動重新套用記住的替代文字列不算。
- F-10／F-14 的條件不成立時整段不執行。

## 8. 匯入器（子專案 D）

- `processChineseEntries`：原廠有此詞且非預設首選（以不計學習資料的查詢判斷）→ 收集
  `(讀音, 詞, user_count)`；單字一併收集。某讀音有詞因此被收集時，ASUS 資料中該讀音的預設詞也以
  `max(user_count, 1)` 一併收集（仍計入「已為預設」），保留 ASUS 的相對排序；讀音只有預設詞、沒有同音詞被
  收集時不匯入。原廠無此詞的分流（使用者片語、單字略過）不變。
  2026-10-14 修訂：配對跨檔案進行。`processChineseEntries` 只把各檔案的條目併入批次（同 (詞, 原始讀音) 跨所有
  檔案取最大 `user_count`），全部檔案處理完後才由 `routeChineseEntries` 一次分流，所以同讀音的預設詞與同音詞
  分屬不同檔案、一起匯入時也能配對，排序不會顛倒；報告的逐條計數以跨檔案合併後的相異條目為單位。
- `finalizeImport`：以 `importChinesePhraseUsages` 一次寫入；移除 POM 寫入與 `pendingPOM`。
- 報告：`chineseToPOM` 更名為 `chineseToLearning`；`i18n:settings.importFromAsusSmartInput.report.chinese`
  的四語字串由「進選字記憶」改為「進長期學習」等對應文字。
- 先前寫進 POM 的匯入資料已全數過期，不另清理；使用者需重新匯入一次。

## 9. 文件

- 使用者指南：第 5 節新增「長期選字學習」（如何生效、選回即換回、清除方式、與 8 天記憶的分工）；
  第 9.3 節對應表改寫，移除「約一週內淡出」一列。
- `algorithm.md`：在學習相關小節補上長期學習與分數提升規則。

## 10. 測試

- **LearningDBKit**：新表讀寫；F-3 規則（含匯入大次數後選回原詞）；F-4 只更新時間；全域＋App
  兩範圍寫入；減半與 2,000 筆修剪；匯入取 MAX；schema v1 → v2 遷移保留舊資料。
  2026-10-14 補充：三張表的次數上限（F-17）——匯入 `Int.max` 只存上限、持久化 `Int.max` 的列加一不崩潰且快取與
  SQL 都停在上限。
- **LangModelAssembly**（會動到 `LMInstantiator` 靜態狀態的 suite 須宣告
  `@Suite(.serialized, .exclusiveLMGlobalState)`）：學過者排最前且彼此依次數排序；App 範圍優先；
  過濾清單優先；隱藏層拉進組字；學習變動後快取失效；開關關閉、磁帶、逐字選字時不生效。
- **Typewriter 端到端**：`04ru04` ↓ 選「按鍵」⏎ 後再打得「按鍵」；`ji3` 之後同樣得「我按鍵」；
  選回「案件」即換回；Esc 不學；ㄋㄧˇ 選「妳」被記住；與 POM 依前後文的建議衝突時 POM 優先。
- **MainAssembly**：匯入寫進新表而非 POM；報告數字正確；重複匯入不累加。2026-10-14 補充：右鍵「加重」在系統驗證
  對話框內不留紀錄（F-15）；右鍵「減重」同時忘記繁、簡兩種寫法（F-15）；匯入器——只有預設詞的讀音不匯入、
  預設詞與同音詞分屬兩個檔案時仍配對且排序不顛倒（與檔案順序無關）、同一條目出現在多個檔案只計一次。
- **實機**：建置、安裝、啟動煙霧測試；使用者重新匯入後以 `04ru04` 驗收。

## 11. 驗收條件

1. 重新匯入 ASUS 資料後，打 `04ru04` 得「按鍵」，前面有其他字詞時亦同，且超過 8 天仍成立。
2. 在唯音手動選過的字詞送出後成為該讀音首選；選回原詞即換回。
3. 關閉「在敲字時自動套用來自漸退記憶模組的建議」後不再學習也不套用；清除選單可清空紀錄。
4. 既有測試全數通過。

## 12. 未決與後續

- Tab 輪替是否也算手動選字：維持不算，日後若有需求再議。
- 學習紀錄的瀏覽與逐筆刪除介面（2026-10-14：逐筆移除已可透過候選窗右鍵選單，見 F-15）。
- 參考規格 §6 的「POM 保存期限偏好」未實作（本設計改以長期學習處理長效需求）。
