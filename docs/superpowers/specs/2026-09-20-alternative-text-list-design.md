# 替代文字列（↑）設計規格

| 項目 | 內容 |
| --- | --- |
| 日期 | 2026-09-20 |
| 分支 | `feat/user-learning-db`（基於子專案 A「使用者學習資料庫」與子專案 D「ASUS 學習資料匯入」） |
| 來源需求 | `spec/Docs-IME-DictionaryReferenceSpec.md` §3.9、§3.14、§3.15、§8.6、§10 測試 #42～#45、§11「套用替代文字後的段落是否鎖定」 |
| 相關規格 | `docs/superpowers/specs/2026-09-19-user-learning-database-design.md`（偏好表結構、範圍、維護） |

## 1. 目標

在注音／英數混合輸入模式下，為組字區內的每一個中文音節或英文節點提供「其他解讀」清單（替代文字列）：使用者以 ← → 移動游標時自動預覽、按 ↑ 進入清單選取、選定後就地替換該段落，並把這次選擇連同前文記入使用者學習資料庫；之後同一原始鍵序在同一前文之後再出現時，直接以該解讀呈現。

不在範圍：新的視窗元件（沿用 tooltip 與田所候選窗）、逐字母的游標移動（英文節點在組字器內是單一 key）、非混合輸入模式。

## 2. 決策紀錄

| 編號 | 決策 | 理由 |
| --- | --- | --- |
| B-1 | 學習語義完整依參考規格 8.6：記住「所選解讀」本身（以結構化 token 表示）並計數；打字時命中即直接套用。 | 使用者要求全部照 spec；A 的二元偏好（english／phonetic）成為 token 的兩個特例。 |
| B-2 | ← → 移入段落即自動預覽（不搶焦點），↑ 才聚焦選取；提供偏好開關（預設開）。 | 使用者選擇完全依 spec 3.9.2。 |
| B-3 | 跨段亂序合併（測試 #45）以「前一英文節點尾端 i 個字母＋本音節」等價實作。 | 唯音的英文節點是單一 key，游標無法停在 `cal│l`；Tekkon 依聲介韻調槽位存放，亂序合併天然成立。 |
| B-4 | 雙層架構：被動層＝`.ofInputting` 的 tooltip＋目標段落粗底線；聚焦層＝新狀態 `.ofAlternatives`，以田所候選窗橫向呈現。 | 重用既有 UI 與鍵盤／滑鼠處理；純候選窗會攔截 ← →，獨立視窗成本約兩倍。 |
| B-5 | 套用一律以 `isExplicitlyOverridden: true` 釘選，後續組句不改動。 | 對應參考規格 §11 建議「鎖定」。 |
| B-6 | 目標段落標示用 IMK 支援的粗底線（`AttrStrULStyle.thick`），不做紅色波浪線。 | IMK 標記文字不支援自訂底線顏色與樣式。 |
| B-7 | 字面解讀以執行期暫存 gram（reading key → 字面值）實現，不新增 key 型別。 | 與既有英文執行期 gram 一致；候選窗可再切回。 |

## 3. 名詞

- **目標段落**：游標所在 key 邊界後方的單一 key（中文音節讀音 key，或英文節點 key）。多音節節點以其中一個 key 為單位。
- **原始鍵序**（`rawKeys`）：以靜態排列鍵位反查讀音得到的 QWERTY 鍵序 k₁…kₙ，加上聲調鍵 T（ˊ→6、ˇ→3、ˋ→4、˙→7 等依排列；陰平 T＝空白）。英文節點的原始鍵序即其字母。
- **解讀 token**：描述「如何重新解讀一串原始鍵」的字串，見 §7.1。
- **字面解讀**：值為固定字串、不經詞庫查詢的解讀（注音文、字母＋調號、原始鍵）。

## 4. 狀態機與觸發

### 4.1 新狀態

- `Shared.StateType` 新增 `case ofAlternatives = "Alternatives"`。
- `IMEStateProtocol.isCandidateContainer` 對 `.ofAlternatives` 回傳 `!candidates.isEmpty`。
- `IMEStateData` 新增 `alternativeTarget: AlternativeTarget?`：
  ```swift
  public struct AlternativeTarget: Equatable {
    public var keyOffset: Int      // 目標在 key 座標上的起點
    public var keyCount: Int       // 目標涵蓋的 key 數（1，合併類為 2）
    public var segmentIndex: Int   // 對應 displayTextSegments 的索引（供底線標示）
  }
  ```
- 工廠：`IMEStateProtocol.ofAlternatives(candidates:displayTextSegments:cursor:target:)`，內容同 `ofCandidates` 另加 `alternativeTarget`。

### 4.2 被動層（`.ofInputting`）

`generateStateOfInputting()` 產生狀態後、回傳前，在 `InputHandler_Alternatives.swift` 的 `decorateWithAlternativesPreview(_:)` 中：

1. 前置條件全部成立才處理：`prefs.mixedAlphanumericalEnabled`、`prefs.showAlternativesOnCursorMove`、`currentTypingMethod == .vChewingFactory`、非 SCPC、非磁帶、`composer` 非拼音且排列非動態、組音區與混輸緩衝區皆空、`assembler.cursor < assembler.length`。
2. 呼叫 `alternativesForCursor()`（§5）；清單為空則不改動狀態。
3. 非空時：`tooltip = "i18n:Alternatives.tooltipPrefix".i18n + 前 6 項以「 ／ 」相接（第 7 項起以「…」代替） + "　↑"`；`tooltipDuration = 0`；`alternativeTarget = target`。
4. 混輸緩衝區 tooltip 優先：緩衝區非空時不進入本函式。

被動層不改變任何按鍵行為；游標移走、輸入新鍵、切換狀態時重新計算，自然消失。

### 4.3 聚焦層（`.ofAlternatives`）

- 進入：`.ofInputting` 下按 ↑（橫排時 `handleClockKey` 目前為空操作；直排時 ↑ 是游標鍵，改由 → 對應的「時鐘鍵」進入，即 `triageByKeyCode` 中 `(.kUpArrow, false)` 與 `(.kRightArrow, true)` 的 `handleClockKey` 分支）。前置條件同 §4.2 第 1 點（不含偏好開關）；無目標或清單為空 → 維持既有行為（`callCandidateState` 開啟一般選字窗）。
- 呈現：`InputSession` 的 `CtlCandidateDelegate` 在此狀態回傳 `isVerticalCandidateWindow = false`、`isCandidateWindowSingleLine = true`、`isCandidateContextMenuEnabled = false`、`candidateToolTip = "i18n:Alternatives.windowTitle".i18n`；`showReverseLookupResult = false`。
- 按鍵（`handleCandidate(input:)` 對 `.ofAlternatives` 的分支，放在 `InputHandler_Alternatives.swift`）：
  - ← →（含直排時的 ↑ ↓）：移動高亮。
  - Enter、選字鍵（依 `prefs.candidateKeys`）、滑鼠點選：`applyAlternative(at:)`（§6）。
  - Esc、↑：回 `.ofInputting`（`generateStateOfInputting()`，被動層依游標重算），不清空組字區。
  - ↓：切到一般候選窗 `generateStateOfCandidates()`。
  - BackSpace、Delete、Home、End、Shift+← →、可列印字元：先回 `.ofInputting`，再把同一個事件交回 `triageInput`。
  - Tab、PageUp／PageDown：不處理（錯誤音）。

### 4.4 互斥與停用

以下情境被動層不顯示、↑ 維持既有行為：逐字選字模式、磁帶模式、拼音排列、動態排列（許氏、倚天26 等）、`mixedAlphanumericalEnabled` 關閉。英文詞頻功能（`isEnglishWordsEnabled`）關閉時仍可使用字面類（注音文、字母＋調號、原始鍵）；拆分類與合併類需要建立英文節點（`registerRuntimeEnglishWordGrams`），因此不列出。

## 5. 清單生成

檔案：`Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_Alternatives.swift`。

### 5.1 資料結構

`alternativeTarget(atCursor:) -> AlternativeTarget?` 決定目標；`alternativeItems(for:) -> [AlternativeItem]` 枚舉清單；套用時的實際取代範圍由 `AlternativeApplicationPlan.keyOffset/keyCount` 決定（合併類為 2 個 key，其餘為音節本身）。

### 5.2 目標決定

游標 c（key 座標）：

1. 後方 key 為中文讀音（可由 `reverseMapReadingToKeys` 反查）→ 目標＝該 key，走 §5.3。
2. 後方 key 為英文節點 key（`^[a-z]+$`）→ 目標＝該 key，走 §5.4。
3. 前方 key 為英文節點且後方為中文讀音 → 先走 §5.3，再追加 §5.5 合併類，目標的 `keyCount` 為 2、`keyOffset` 為英文節點起點。
4. 其他（尾端、特殊 key、反查失敗）→ nil。

### 5.3 中文音節的四類解讀（參考規格 3.9.1）

輸入：原始鍵序 k₁…kₙ、聲調鍵 T、讀音 R、目前顯示值 V。

| 序 | 類別 | 產生方式 | token |
| --- | --- | --- | --- |
| 1 | 注音文 | 讀音 R 的符號串（陰平無調號） | `bopomofo` |
| 2 | 字母前綴＋較短音節的字 | 對 i＝1…n−1：`letters(k₁…kᵢ)` + `top(reading(kᵢ₊₁…kₙ, T))`；以 trial composer 依序餵入 kᵢ₊₁…kₙ 與 T 得讀音，須 `isPronounceable`、佔用槽數等於鍵數（無破壞性覆寫）、`hasUnigramsForFast([讀音])`；字取 `unigramsFor([讀音]).first?.current` | `split:<i>` |
| 3 | 字母＋調號符號 | `letters(k₁…kₙ)` + ˊˇˋ˙；陰平不產生 | `letters-tone` |
| 4 | 原始鍵 | `letters(k₁…kₙ)` + 聲調鍵字面（數字；陰平為半形空白） | `raw-keys` |

`letters(...)` 為鍵位字元本身（小寫）。去重（以 display 為鍵）後移除 display 等於 V 的項；順序固定 1→2（i 遞增）→3→4。

### 5.4 英文節點的解讀

- 注音解讀：沿用 `phoneticSwapCandidates(for:)`（字母序列須恰好組成單一合法音節），每個候選字一項，token `phonetic`；套用走既有 `applyCrossInterpretationSwapIfNeeded`。
- 字母＋調號、原始鍵：英文節點沒有聲調鍵，不產生第 3、4 類。

### 5.5 合併類（決策 B-3）

前一 key 為英文節點 L（字母 l₁…lₘ）、目標音節鍵序 k₁…kₙ 與 T：對 i＝1…min(m, 3)，以 trial composer 依序餵入 `lₘ₋ᵢ₊₁…lₘ` 對應的符號、再餵入 k₁…kₙ 與 T；`isPronounceable`、佔用槽數等於鍵數、`hasUnigramsForFast([讀音])` 成立則列 `letters(l₁…lₘ₋ᵢ)` + `top(讀音)`（前綴為空時只列字）。token `merge:<i>`。keyseq（§7.2）為 `l₁…lₘ` + `k₁…kₙ` + T。

### 5.6 純函式化

清單生成以 `AlternativeListBuilder` 實作，注入：鍵位反查閉包、`Tekkon.Composer` 範本、`hasUnigrams`／`topValue` 閉包。`InputHandler` 只負責取得游標上下文並呼叫。單元測試直接對 builder 驗證參考規格 §10 的 #42～#45。

## 6. 套用

`applyAlternative(_ item: AlternativeItem) -> Bool`，成功後回 `.ofInputting`：

| token | 操作 |
| --- | --- |
| `bopomofo`／`letters-tone`／`raw-keys` | `currentLM.registerAlternativeLiteral(reading: R, value: display)`（§6.1）→ `assembler.overrideCandidate(.init(keyArray: [R], value: display), at: keyOffset, overrideType: .withSpecified, isExplicitlyOverridden: true, enforceRetokenization: false)` |
| `split:<i>` | `cursor = keyOffset + 1` → `dropKey(.rear)` → `insertKey(prefixLetters)`（先 `registerRuntimeEnglishWordGrams(for: prefixLetters)`；失敗則回補並中止）→ `insertKey(shorterReading)` → 對兩個新 key 各 `overrideCandidate(.withSpecified, isExplicitlyOverridden: true)`（前綴釘字面、音節釘所選字） |
| `merge:<i>` | `cursor = keyOffset + 2` → `dropKey(.rear)` ×2 → 若剩餘前綴非空：`insertKey(prefix)` 並釘選 → `insertKey(mergedReading)` 並釘選所選字 |
| `phonetic`（英文節點→注音） | 走同一套 plan／perform 路徑：`dropKey` 英文 key → `insertKey(字母序列試算的讀音)` → 釘選所選字 |

共通：

- 套用前備份 `assembler.cursor`；失敗時以既有回補模式（重新 `insertKey` 原 key、還原游標）並 `errorCallback("ALT-APPLY")`，不寫學習。
- 套用後游標放在新段落之後；若 `prefs.moveCursorAfterSelectingCandidate` 為 false 則還原到套用前位置（與候選窗一致）。
- 溢出：不在套用時處理；下一次輸入會經既有溢出路徑自行修正。
- 成功後呼叫 §7 的 `memorizeAlternative`。

### 6.1 執行期字面暫存（`LMInstantiator_AlternativeLiteralsExtension.swift`）

- `static var lmAlternativeLiterals = LMCoreEX(...)`，只使用 `temporaryMap`。
- `registerAlternativeLiteral(reading: String, value: String) -> Bool`：登記 `Homa.Gram(keyArray: [reading], value: value, score: -114)`（極低分：只有被明確釘選時才會呈現，不參與自動組句）；同讀音累積多個字面；登記簿先進先出上限 64 個讀音；遞增 `mtxRuntimeEnglishGeneration`（沿用同一世代計數器使 LRU 快取失效）。
- `unigramsFor` 匯流：字面 gram 追加在該讀音一般候選之後，候選窗因此能列出並切回這些字面。
- `disconnectEnglishWordsData()`／`resetSharedResources` 一併清空。

## 7. 學習與打字時套用（參考規格 8.6）

### 7.1 解讀 token

| token | 意義 | 套用時的重算 |
| --- | --- | --- |
| `phonetic` | 字母序列讀成注音（A 既有） | A 既有路徑 |
| `english` | 字母序列為英文詞（A 既有） | A 既有路徑 |
| `bopomofo` | 注音文字面 | 讀音符號串 |
| `letters-tone` | 字母＋調號符號 | 鍵位字元＋調號 |
| `raw-keys` | 原始鍵字面 | 鍵位字元＋聲調鍵字面 |
| `split:<i>` | 前 i 個鍵為字母前綴，其餘為較短音節 | 依 §5.3 第 2 類重算；重算失敗（詞庫變動）則忽略偏好 |
| `merge:<i>` | 前一英文節點尾端 i 個字母併入本音節 | 依 §5.5 重算；前一節點非英文或重算失敗則忽略 |

### 7.2 寫入

`memorizeAlternative(keyseq:context:token:)` → `LMInstantiator.memorizeInterpretationToken(keyseq:context:token:)`：

- `keyseq`：目標段落原始鍵序含聲調鍵字面（`ji3`、`rup ` 含尾端空白），小寫；合併類為英文節點字母＋音節鍵序。
- `context`：`precedingContextText(beforeKeyOffset: target.keyOffset)`（前一節點顯示文字；合併類以英文節點之前的節點為前文）。
- 寫入全域與目前 app 範圍（`learningScopes(for:)`）、計數 +1、時間為當下；資料表、維護、SecurityAgent 排除皆沿用 A。
- 只在使用者於 `.ofAlternatives` 套用時寫入；候選窗選一般候選、Esc、送出皆不寫。

### 7.3 讀取 API（`LMInstantiator_LearningDBExtension.swift`）

- 新增 `fetchInterpretationToken(keyseq:context:) -> String?`：目前 app 範圍計數最高者優先，無則全域，無則 nil。
- 既有 `fetchInterpretationPreference(keyseq:context:) -> Bool?` 改為包裝：token 為 `english` → true、`phonetic` → false、其他 → nil（A 的空白鍵判斷語義不變）。
- 既有 `memorizeInterpretationPreference(prefersEnglish:)` 改為呼叫 `memorizeInterpretationToken` 寫 `english`／`phonetic`。

### 7.4 打字時比對器

位置：`Typewriter_MixedAlphanumerical.swift` 中「聲調鍵確認單一音節入格」與「auto-split 入格」兩處，在 `insertKey(readingKey)` 之前：

1. 取本次音節的原始鍵序（混輸緩衝區字母＋聲調鍵字面）與前文，查 `fetchInterpretationToken`。
2. 命中 `bopomofo`／`letters-tone`／`raw-keys`／`split:<i>`：先照常 `insertKey(readingKey)`，再對該 key 呼叫 §6 對應套用（以 token 重算 `AlternativeItem`），不寫學習（避免自我增強）。
3. 命中 `merge:<i>` 且前一節點為英文節點：同上，套用合併。
4. 命中 `english`／`phonetic` 或未命中：行為與現在相同。
5. 重算失敗（詞庫無字、反查失敗）：忽略偏好，走一般路徑。

## 8. 顯示與設定

- i18n 鍵：`Alternatives.tooltipPrefix`（「替代文字：」）、`Alternatives.windowTitle`（「替代文字」）、`UserDef.kShowAlternativesOnCursorMove.shortTitle`／`.description`。字串表位於 `Sources/vChewingIME_macOS/Resources/*.lproj/Localizable.strings`，本子專案一併補上 en／zh-Hant／zh-Hans／ja。
- `IMEStateParsed4Darwin`：組裝標記文字時，`alternativeTarget?.segmentIndex` 指定的段落使用 `AttrStrULStyle.thick`，其餘 `.single`；`.ofInputting` 與 `.ofAlternatives` 皆適用。
- 偏好：`UserDef.kShowAlternativesOnCursorMove`（Bool，預設 `true`）；`PrefMgr.showAlternativesOnCursorMove`；設定面板「行為設定」在英文詞彙偵測開關之後加一個 checkbox（Cocoa 與 SwiftUI 各一）。
- 田所候選窗在 `.ofAlternatives` 的排版由 delegate 決定（§4.3），不改候選窗套件。

## 9. 錯誤處理與邊界

- 反查失敗、動態排列、特殊 key（`_` 開頭）、標點：清單為空。
- 多音節節點：以單一 key 為目標；字面類直接 override 該 key（Homa 會把多音節節點拆為單 key 節點）；拆分類與合併類經 dropKey／insertKey 自然重斷詞。
- 字面暫存驅逐：值已釘在節點上，顯示不受影響；重開候選窗時看不到被驅逐的字面。
- `.ofAlternatives` 期間客體切換、失活：與候選窗相同，`resetInputHandler` 流程處理。
- 與 A 的互動：`resetInputHandler` 的原始緩衝學習不受影響；被動層 tooltip 與混輸緩衝區 tooltip 互斥（§4.2）。

## 10. 測試

`Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases6.swift`（MockSession、大千排列、測試詞庫；PrefMgr 相關測試前後還原）：

| 編號 | 情境 | 期望 |
| --- | --- | --- |
| IH601 | `ji3` ←（#42） | tooltip 含清單、`highlightAtSegment` 為目標；builder 輸出順序 `ㄨㄛˇ`／`j+top(ㄛˇ)`（測試詞庫有字時）／`jiˇ`／`ji3` |
| IH602 | ↑ → `.ofAlternatives`，candidates 同序；Esc 回 `.ofInputting` 且組字區不變；↓ 開一般候選窗 | 狀態轉換正確 |
| IH603 | `ji3su3` ←（#43） | 只列 `su3` 的解讀 |
| IH604 | `rup␠wu0␠` ←←（#44） | `ㄐㄧㄣ`／`r+top(ㄧㄣ)`／`ru+top(ㄣ)`／`rup ` |
| IH605 | `ji3callsu3`，游標移到 `call│你`（#45 對應） | 清單含合併類 `cal+top(ㄋㄧㄠˇ)` |
| IH606 | 套用 `letters-tone` | 顯示 `jiˇ`、節點鎖定（再打字不變）、偏好表有 `letters-tone` |
| IH607 | 套用 `split:1` | 兩個節點 `j`＋字；偏好表有 `split:1` |
| IH608 | 套用 `merge:1` | `cal`＋字；keyseq 為 `callsu3` |
| IH609 | 偏好套用 | 同前文重打 `ji3` 直接得到 `jiˇ`；不同前文不套用；`fetchInterpretationPreference` 對 token 回 nil |
| IH610 | 停用情境 | SCPC／磁帶／偏好關閉／緩衝區非空時無 tooltip；↑ 於空清單回錯誤碼 |
| IH611 | SecurityAgent | 套用不寫入 |

`MainAssemblyTests`：`.ofAlternatives` 的 `updateCompositionBufferDisplay` 分支；delegate 在該狀態回傳橫向與單行；`highlightAtSegment` 產生 thick 底線屬性；設定面板 checkbox 綁定偏好。

`LangModelAssemblyTests`：`fetchInterpretationToken` 範圍優先與計數；Bool 包裝對非 A token 回 nil；字面暫存先進先出。

## 11. 文件

- `Docs-MixedInput-EnglishLexicon-UserGuide.md` 新增「替代文字列」節（操作、四類解讀、學習、限制：粗底線非紅色波浪、英文節點不可停游標於中間）。
- `algorithm.md` 在混合輸入小節加入替代文字列與 token 說明。
- `.github/copilot-instructions.md` 若有狀態清單，補 `.ofAlternatives`。

## 12. 未決與後續

- 動態排列的鍵位反查若日後可行，清單生成不需改動（反查為注入閉包）。
- 參考規格 §11 的「未校正字串顯示屬性」不在本子專案。
- 自動完成（子專案 C）與本功能共用 tooltip 位置時的互斥規則，留待 C 的設計。
