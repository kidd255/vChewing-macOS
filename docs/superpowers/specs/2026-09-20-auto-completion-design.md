# 自動完成與英文前綴補全設計規格

| 項目 | 內容 |
| --- | --- |
| 日期 | 2026-09-20 |
| 分支 | `feat/user-learning-db`（基於子專案 A「使用者學習資料庫」、D「ASUS 學習資料匯入」、B「替代文字列」） |
| 來源需求 | `spec/Docs-IME-DictionaryReferenceSpec.md` §3.7、§3.8、§3.14（自動完成框）、§3.15（Tab／→／↓）、§8.7、§9（`AutoCompleteEnabled`）、§10 測試 #40、#41、#46 |
| 相關規格 | `2026-09-19-user-learning-database-design.md`（英文使用計數）、`2026-09-20-alternative-text-list-design.md`（tooltip 與候選窗的共用方式） |

## 1. 目標

在注音／英數混合輸入模式下：

1. **自動完成（黑底小框）**：游標在組字區尾端時，依尾端內容建議一筆「剩餘後綴」——字母段補成英文詞（`rup` → `ee`）、英文節點補成更長的詞（`call` → `ed`）、中文節點補成更長的詞（`我` → `再`）——以深底小框顯示，Tab 或 → 帶入。
2. **英文前綴補全清單**：字母段按 ↓ 得到英文詞的前綴補全清單（`call` → call、called、calls、calling…），選取後就地替換。

不在範圍：注音提示框（spec §3.14 `SpellingHintEnabled`）、冗餘鍵刪除（§3.4）、拼音模式。

## 2. 決策紀錄

| 編號 | 決策 | 理由 |
| --- | --- | --- |
| C-1 | 三塊全做：中文自動完成、英文字母自動完成、↓ 英文前綴清單。 | 使用者要求完整依 spec。 |
| C-2 | 自動完成開啟時，`.ofInputting` 的 Tab 一律「帶入自動完成」（無建議 → 錯誤音），不再輪替候選；→ 只在游標位於尾端且有建議時帶入。 | 使用者選擇完全依 spec §3.15／§9；→ 在尾端本來就是錯誤音，無衝突。 |
| C-3 | 新偏好 `AutoCompletionEnabled` 預設**關閉**。 | 開啟會改變 Tab 的既有行為；由需要的使用者自行開啟。 |
| C-4 | 自動完成只在游標位於組字區尾端時運作。 | 與 B 的替代文字預覽（游標不在尾端）天然互斥；也避免 → 在中間搶走游標移動。 |
| C-5 | 顯示沿用 tooltip 的 `.prompt` 配色（深底淺字）作為 spec 的「黑底小框」；字母段情境連同緩衝區內容一起顯示（`rup▸ee`），其餘只顯示後綴（`▸再`）。 | 混輸緩衝區本來就靠 tooltip 顯示；不新增視窗元件。 |
| C-6 | ↓ 在字母緩衝區：先把緩衝區以英文節點入格，再開一般候選窗（既有大小寫變體／互換候選＋前綴補全）。 | 唯音的候選窗需要組字區內的節點；spec #40 表示 `ai` ↓ 應得到英文清單。 |
| C-7 | 建議器為純函式（`AutoCompletionProvider`），三個查詢以閉包注入。 | 與 B 的 `AlternativeListBuilder` 同一設計，可直接單元測試。 |
| C-8 | 不新增學習寫入。 | spec §4 的寫入時機是送出，既有送出路徑已涵蓋。 |

## 3. 名詞

- **尾端內容**：游標位於 `assembler.length` 時，決定建議的來源：（1）非空的混輸緩衝區；（2）緩衝區空且最後一個節點是英文節點；（3）緩衝區空且最後一個節點是中文節點。
- **建議**（`AutoCompletionSuggestion`）：`kind`（`.letters`／`.englishNode`／`.chinese`）、`prefix: String`（計算當時的緩衝區或節點 key，供帶入時核對）、`suffix`（顯示用剩餘後綴）、`replacementKeys: [String]`、`replacementValue: String`、`sourceKeyCount: Int`（情境 2、3 被取代的 key 數；情境 1 為 0）。
- **英文補全**（`EnglishCompletion`）：`word`（小寫 key）、`typedForm`（顯示形態）、`score`（詞頻分數）、`learnedCount`（A 的使用計數，無則 0）。

## 4. 觸發、顯示與帶入

### 4.1 前置條件（`isAutoCompletionAvailable`）

全部成立才運作：`prefs.autoCompletionEnabled`、`prefs.mixedAlphanumericalEnabled`、`currentTypingMethod == .vChewingFactory`、非逐字選字、非磁帶、`!composer.isPinyinMode`、`assembler.cursor == assembler.length`、`strCodePointBuffer` 為空；且（緩衝區為空且注拼槽為空）或（緩衝區非空且全為 ASCII 字母）。

### 4.2 建議計算（`autoCompletionSuggestion() -> AutoCompletionSuggestion?`）

1. 緩衝區非空且 `^[A-Za-z]+$`：`englishCompletions(prefix: 緩衝區.lowercased(), limit: 1)`；取第一筆，`suffix = typedForm.dropFirst(緩衝區.count)`（以 `word` 對齊前綴長度）；若 `word == 前綴` 則無建議。`kind = .letters`。
2. 緩衝區空、最後節點為英文節點（單 key、全小寫字母）：同上以節點 key 為前綴；`replacementKeys = [word]`、`replacementValue = typedForm`、`sourceKeyCount = 1`。`kind = .englishNode`。
3. 緩衝區空、最後節點為中文（key 可作讀音、非 `_` 開頭、非英文 key）：`chineseCompletions(readings: 節點 keyArray, limit: 1)`；查無且 keyArray 多於一個時，改以最後一個 key 再查；取第一筆 gram：`replacementKeys = gram.keyArray`、`replacementValue = gram.current`、`suffix = value 去掉前 sourceKeyCount 個字`、`sourceKeyCount = 被取代的 key 數`（整節點或最後一個 key）。值字數 ≠ 讀音數的 gram 跳過。`kind = .chinese`。
4. 其他 → nil。

### 4.3 顯示

`generateStateOfInputting` 在 B 的預覽裝飾之後呼叫 `decorateWithAutoCompletion(&state)`：有建議時
- `state.data.autoCompletion = suggestion`；
- `state.tooltip`：`.letters` → `緩衝區 + "▸" + suffix`；其他 → `"▸" + suffix`；
- `state.tooltipColorState = .prompt`；`state.tooltipDuration = 0`。

無建議時不改動（緩衝區 tooltip 維持既有純文字、`.normal`）。B 的預覽只在游標不在尾端時出現，兩者互斥。

### 4.4 帶入（`acceptAutoCompletion() -> Bool`）

以目前狀態內的 `autoCompletion` 為準（不重算）：

| kind | 操作 |
| --- | --- |
| `.letters` | `mixedAlphanumericalBuffer += suffix`；`syncComposerWithMixedAlphanumericalBuffer()`；留在緩衝區。 |
| `.englishNode` | 沿用 B 的 plan／perform／rollback：登記 `registerRuntimeEnglishWordGrams(for: replacementValue)` → `cursor = length` → `dropKey(.rear)` → `updateUnigramData()` → `insertKey(word)` → `overrideCandidate(.withSpecified, isExplicitlyOverridden: true)` 釘選 `replacementValue`。 |
| `.chinese` | `cursor = length` → `dropKey(.rear)` × `sourceKeyCount` → `insertKeys(replacementKeys)` → 對整詞讀音鏈釘選 `replacementValue`（`at: length - replacementKeys.count`）；接著 `commitOverflownComposition` 既有流程。 |

成功後 `session.switchState(generateStateOfInputting())`（游標仍在尾端，可能接續出現下一個建議）。失敗 → 回補、`errorCallback("AC-APPLY")`。

### 4.5 按鍵

- **Tab**（`.ofInputting`，`prefs.autoCompletionEnabled`、混輸開啟、原廠輸入法）：有建議 → `acceptAutoCompletion()`；無建議 → `errorCallback("AC-NONE")`。偏好關閉時維持既有 `revolveCandidate`。Shift+Tab 與 Ctrl+Command+[] 等既有輪替熱鍵不變。Tab 的接管條件另含 §4.1 的逐字選字、磁帶、拼音排除；這些模式下 Tab 維持既有輪替。
- **→**（`handleForward`，無修飾鍵）：游標在尾端且狀態帶 `autoCompletion` → 帶入；否則既有行為。直排時對應 ↓（`isCursorForward`）。
- **↓**（`callCandidateState` 之前）：混輸緩衝區非空且全為字母 → `insertEnglishSegmentIntoAssembler(緩衝區, appendSpaceNode: false)` 成功後清空緩衝區與注拼槽，再走既有 `generateStateOfCandidates()`；失敗（英文詞頻功能關閉）→ 既有錯誤音。
- ↑（B）、Esc、BackSpace、Enter 不變。

## 5. 資料來源與排序（`LMInstantiator` 擴充，`LMInstantiator_AutoCompletionExtension.swift`）

### 5.1 `englishCompletions(prefix:limit:) -> [EnglishCompletion]`

- 前綴須符合英文 key 正規形式（先 `lowercased()`；含非字母 → `[]`）。
- 來源與優先序：
  1. A 的學習資料庫：`allEnglishWordUsage(scope:)` 於目前 app 範圍與全域，取 word 以前綴開頭者；`learnedCount = userCount`（同 word 取兩範圍較大者）、`typedForm` 取 app 範圍優先。
  2. 使用者片語中的英文 key：`lmUserPhrases.keys(matchingPrefix:)` 且 key 全字母；`typedForm` 取該 key 第一個 unigram 的值、`score` 取其分數。
  3. 內建詞頻表：`lmEnglishWords.keys(matchingPrefix:)`；`typedForm = word`、`score` 取分數。
- 排序：`learnedCount` 降冪 → 有無使用者片語（有者先）→ `score` 降冪 → `word` 字典序；以 `word` 去重（保留先出現者）；排除 `word == prefix`；截至 `limit`。
- 功能守門：`config.isEnglishWordsEnabled` 為假時回 `[]`。

### 5.2 `chineseCompletions(readings:limit:) -> [Homa.Gram]`

- 讀音鏈 `chain = readings.joined("-")`；來源：
  1. 使用者片語：`lmUserPhrases.unigramsFor(keyPrefix: chain + "-")`（強制分隔符邊界）。
  2. 原廠：`factoryCoreUnigramsFor(key: chain, keyArray: readings, strategy: .strictSuperset)`，只保留 `keyArray.count > readings.count` 且前 `readings.count` 個 key 相等者。
- 排序：使用者片語先、其後依分數降冪；以 `(keyArray, value)` 去重；截至 `limit`。
- 磁帶模式回 `[]`。

## 6. 英文前綴補全清單（↓）

- `generateArrayOfCandidates` 對英文節點（單 key、全小寫字母）在 B 的互換候選之後追加 `englishCompletions(prefix: key, limit: 30)` 映射的候選 `([word], typedForm)`；與既有候選以 `(keyArray, value)` 去重。
- `consolidateNode` 在跨解讀互換判斷之前新增「英文→英文換詞」：候選 key 與節點 key 皆為英文 key 且不同 → 走 §4.4 `.englishNode` 的替換流程（`registerRuntimeEnglishWordGrams` → drop → `updateUnigramData` → insert → 釘選），游標依 `moveCursorAfterSelectingCandidate`；不寫學習（送出時計數）。
- 字母緩衝區按 ↓ 的入格見 §4.5。

## 7. 學習

不新增寫入路徑（決策 C-8）。既有：英文節點送出時 `memorizeCommittedEnglishSegments` 記入 A 的使用計數；中文釘選節點送出時與一般選字相同。

## 8. 設定與 i18n

- `UserDef.kAutoCompletionEnabled`（raw value `AutoCompletionEnabled`，Bool，預設 `false`）；`PrefMgrProtocol.autoCompletionEnabled`；`PrefMgr` 以 `@AppProperty` 提供。
- 行為設定分頁（Cocoa 與 SwiftUI）在「游標移入段落時顯示替代文字」之後加入。
- i18n：`UserDef.kAutoCompletionEnabled.shortTitle`／`.description`，補在 `Sources/vChewingIME_macOS/Resources/{en,ja,zh-Hans,zh-Hant}.lproj/Localizable.strings`。tooltip 的「▸」為符號，不需翻譯。

## 9. 錯誤處理與邊界

- 停用情境（§4.1 任一不成立）→ 無建議；偏好關閉時 Tab 維持輪替。
- 緩衝區含非字母（`call3`、`iPh0`）→ 無建議；含大寫 → 以小寫查詢，後綴取補全詞形態的對應段。
- 中文 gram 值字數 ≠ 讀音數 → 跳過該筆。
- 溢出：`.chinese` 帶入後呼叫既有 `commitOverflownComposition`，`textToCommit` 隨新狀態送出。
- ↓ 入格失敗 → 既有錯誤音（`9B6F908D`）。
- 建議與帶入之間狀態已變（例如帶入時緩衝區已被改）：帶入以狀態內的 `autoCompletion` 為準，`.letters` 只在緩衝區仍等於建議計算時的前綴時執行（`AutoCompletionSuggestion.prefix` 欄位記錄），否則 `AC-APPLY`。

## 10. 測試

`Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases7.swift`（真實英文詞頻表、測試詞庫；偏好前後還原）：

| 編號 | 情境 | 期望 |
| --- | --- | --- |
| IH701 | 開啟自動完成，緩衝區 `rup` | `autoCompletion.kind == .letters`，`suffix == word.dropFirst(3)`，tooltip == `"rup▸" + suffix`，`tooltipColorState == .prompt`；Tab 後緩衝區 == word、未入格；→ 亦可帶入 |
| IH702 | 偏好關閉 | 無 `autoCompletion`、tooltip 為緩衝區純文字；Tab 走既有輪替 |
| IH703 | 英文節點 `cal`（直接插入） | 建議 `l`（`call`）；Tab 後 `actualKeys == ["call"]`、值 == typedForm |
| IH704 | 中文 `gj4`（數） | 建議為 `ㄕㄨˋ-ㄒㄧㄣ` 首選的第二字；Tab 後 `actualKeys == ["ㄕㄨˋ","ㄒㄧㄣ"]`、顯示 == 整詞；游標移到中間 → 無 `autoCompletion`（B 的預覽出現） |
| IH705 | ↓ 在緩衝區 `cal` | 進 `.ofCandidates`，`actualKeys == ["cal"]`，候選含 `call`；選取 → `actualKeys == ["call"]` |
| IH706 | 英文節點 ↓ | 候選含前綴補全且既有互換候選仍在 |
| IH707 | Tab 無建議 → `AC-NONE`；SCPC／磁帶／拼音／非尾端／`call3` → 無建議 | 錯誤碼與 nil |

`LangModelAssemblyTests`：`englishCompletions` 排序（學習計數 > 使用者片語 > 詞頻；去重；排除前綴自身；大寫前綴）、功能關閉回空；`chineseCompletions`（使用者片語優先、分隔符邊界、限制筆數）。

`MainAssemblyTests`：偏好渲染與讀寫；i18n 鍵齊全。

## 11. 文件

- `Docs-MixedInput-EnglishLexicon-UserGuide.md` 新增「自動完成與英文前綴補全」節（操作、Tab 行為改變、限制）。
- `algorithm.md` 在混合輸入小節加入自動完成條目。

## 12. 未決與後續

- 注音提示框（`SpellingHintEnabled`）與冗餘鍵刪除不在本子專案。
- 若日後要讓自動完成在游標中間運作，需先定義它與 B 預覽在 tooltip 上的優先序。
