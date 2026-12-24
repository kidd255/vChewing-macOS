# 自動完成與英文前綴補全實作計畫

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在注音／英數混合輸入模式下，游標位於組字區尾端時以深底小框建議一筆剩餘後綴（字母段→英文詞、英文節點→更長詞、中文節點→更長詞），Tab／→ 帶入；字母段按 ↓ 得到英文前綴補全清單並可就地替換。

**Architecture:** `LMInstantiator` 新增兩個查詢（英文前綴補全：學習計數＋使用者片語＋詞頻表；中文更長詞：使用者片語前綴＋原廠嚴格超集）。Typewriter 新增純函式 `AutoCompletionProvider`（把查詢結果換算成 `AutoCompletionSuggestion`）與 `InputHandler_AutoCompletion.swift`（前置條件、建議計算、tooltip `.prompt` 顯示、Tab／→ 帶入、↓ 先入格再開候選窗、英文→英文換詞），帶入重用 B 的 plan／perform／rollback 機制。

**Tech Stack:** Swift 6.2 SPM；`vChewing_Shared`（狀態資料、偏好）、`vChewing_LangModelAssembly`（查詢）、`vChewing_Typewriter`（建議器與 FSM）、`vChewing_MainAssembly4Darwin`（設定面板）、`Sources/vChewingIME_macOS/Resources/*.lproj`（i18n）；Swift Testing。

**Spec:** `docs/superpowers/specs/2026-09-20-auto-completion-design.md`

## Global Constraints

- 文件、註解、測試說明只能用 English 或 zh-Hant-TW（台灣用語）。`.strings` 的 zh-Hans／ja 值是在地化資料，是唯一允許其他文字的地方。
- Commit 訊息格式 `模組 // 子模組: 變更.`，結尾 `Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>`（無論實作者是哪個模型都用這一行）。嚴禁 `git push`。嚴禁 `git add spec/` 或 `git add -A`。
- 前置條件（spec §4.1）：`prefs.autoCompletionEnabled`、`prefs.mixedAlphanumericalEnabled`、`.vChewingFactory`、非逐字選字、非磁帶、`!composer.isPinyinMode`、`strCodePointBuffer` 為空、`assembler.cursor == assembler.length`；且（緩衝區空且注拼槽空）或（緩衝區非空且全為 ASCII 字母）。
- 只建議一筆；顯示只含剩餘後綴（字母段情境連同緩衝區：`prefix + "▸" + suffix`；其餘 `"▸" + suffix`）；tooltip 用 `.prompt`、`tooltipDuration = 0`（spec §4.3）。
- 自動完成開啟時 `.ofInputting` 的 Tab 一律帶入（無建議 → `AC-NONE`），偏好關閉時維持 `revolveCandidate`；→ 只在游標尾端且狀態帶建議時帶入（spec §4.5、決策 C-2）。
- 帶入以狀態內的 `autoCompletion` 為準；`.letters` 只在緩衝區仍等於 `prefix` 時執行；失敗回補並 `AC-APPLY`（spec §4.4、§9）。
- 英文補全排序：`learnedCount` 降冪 → 來源（學習／使用者片語 先於 詞頻表）→ `score` 降冪 → `word` 字典序；以 `word` 去重；排除 `word == prefix`（spec §5.1）。中文更長詞：使用者片語先、其後依分數；讀音鏈以「目前讀音鏈＋分隔符」開頭；值字數 ≠ 讀音數者跳過（spec §5.2、§9）。
- 新偏好 `UserDef.kAutoCompletionEnabled`（raw value `AutoCompletionEnabled`，Bool，預設 `false`）；i18n 鍵 `UserDef.kAutoCompletionEnabled.shortTitle`／`.description` 補在 `Sources/vChewingIME_macOS/Resources/{en,ja,zh-Hans,zh-Hant}.lproj/Localizable.strings`（spec §8）。
- 不新增學習寫入（決策 C-8）。
- PrefMgr 相關測試前後還原設定；測試不寫死使用者資料路徑。
- 每個任務結束時受影響套件測試全綠、無 `warning:` 行；MainAssembly 首次建置需解析遠端 lexicon plugin，可能耗時數分鐘。

## 檔案結構

| 檔案 | 責任 |
| --- | --- |
| `Packages/vChewing_Shared/Sources/Shared/Protocols/IMEStateProtocolAndData.swift` | `AutoCompletionSuggestion`、`IMEStateData.autoCompletion` |
| `Packages/vChewing_Shared/Sources/Shared/UserDef/UserDef.swift`、`Protocols/PrefMgrProtocol.swift`、`PrefMgr_Core.swift` | 偏好 |
| `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/Settings/...Behavior.swift`、`Sources/vChewingIME_macOS/Resources/*.lproj/Localizable.strings` | 設定面板、i18n |
| `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_AutoCompletionExtension.swift`（新） | `EnglishCompletion`、`englishCompletions`、`chineseCompletions` |
| `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/AutoCompletionProvider.swift`（新） | 純函式：查詢結果 → `AutoCompletionSuggestion` |
| `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_AutoCompletion.swift`（新） | 前置條件、建議計算、顯示、帶入、↓ 入格、英文換詞 |
| `InputHandler_HandleStates.swift`、`InputHandler_TriageInput.swift`、`InputHandler_CoreProtocol.swift`、`InputHandler_CrossInterpretationSwap.swift`、`InputHandler_Alternatives.swift` | 掛接點；兩個 private 輔助改 internal |
| 測試 | `TypewriterTests/AutoCompletionProviderTests.swift`（新）、`TypewriterTests/InputHandlerTests_Cases7.swift`（新）、`LangModelAssemblyTests/LMAutoCompletionTests.swift`（新）、`MainAssembly4DarwinTests/MainAssemblyTests_AutoCompletion.swift`（新） |

既有事實（實作者需要但 brief 看不到的）：

- `LMInstantiator.lmUserPhrases` 是實例層的 `LMCoreEX`；`LMCoreEX` 已有 `keys(matchingPrefix:)`（二分搜尋＋暫存線性掃描）、`unigramsFor(keyPrefix:)`、`unigramsFor(key:keyArray:…includeTemporaryData:)`。`Self.lmEnglishWords` 為靜態 `LMCoreEX`。
- 原廠嚴格超集查詢：`factoryCoreUnigramsFor(key:keyArray:strategy: .strictSuperset)`（public），回傳讀音鏈以給定鍵陣列開頭且更長的所有 gram（`keyArray` 為完整讀音鏈）。
- A 的學習資料庫：`Self.learningDB?.allEnglishWordUsage(scope:) -> [String: EnglishWordUsage]`（欄位 `word`、`typedForm`、`userCount`）；`Self.learningScopes(for: config.currentAppScope)` 回 `[""]` 或 `["", app]`。
- B 的套用機制在 `InputHandler_Alternatives.swift`：`AlternativeReplacement(key:value:kind:)`（`kind` 為 `.chinese`／`.english`／`.literal`）、`AlternativeApplicationPlan(replacements:learnedKeyseq:keyOffset:keyCount:)`、`performAlternativeApplication(_:at:replacing:) -> AlternativeApplicationOutcome`（登記 → drop → `updateUnigramData()` → insert → 釘選；目前 `private`）、`rollbackAlternativeApplication(originalKeys:at:restoringCursor:)`（目前 `private`）。
- `gramAtActualNodeCursorPosition() -> (gram: Homa.GramInPath, keyOffset: Int)?` 在 `InputHandler_CrossInterpretationSwap.swift`（目前 `private`）。
- `assembler` 是 `Homa.Assembler`（含 compat 擴充）：`insertKey(_:) throws`、`insertKeys(_ givenKeys: [String]) throws`、`dropKey(direction:) throws`、`overrideCandidate(_:at:overrideType:isExplicitlyOverridden:enforceRetokenization:) -> Bool`、`actualKeys`、`assembledSentence`、`cursor`、`length`。
- 混輸緩衝區：`mixedAlphanumericalBuffer`（String）、`syncComposerWithMixedAlphanumericalBuffer()`、`insertEnglishSegmentIntoAssembler(_:appendSpaceNode:) -> Bool`、`commitOverflownComposition: String`（呼叫即執行溢出送出並回傳待送文字）。
- 分診順序（`.ofInputting`）：`handleComposition`（混輸 typewriter 對 Tab／方向鍵回 nil）→ `callCandidateState`（↑↓、Tab 只在 `specifyShiftTabKeyBehavior` 時）→ … → `triageByKeyCode`（`.kTab` → `revolveCandidate`；`.kRightArrow` → `handleForward`）。`handleForward` 開頭的 `!isComposerOrCalligrapherEmpty` 守門會在緩衝區非空時直接錯誤音，自動完成的 → 掛接必須放在它之前。
- 測試詞庫（`LMATestsData.textMapTestCoreLMData`）含雙音節 `ㄕㄨˋ-ㄒㄧㄣ`（兩個詞條），單音節 `ㄕㄨˋ`＝大千 `gj4`；英文詞頻表為真實 25006 行資料，測試以 `loadEnglishWordsData()` 載入，斷言採「與查詢結果一致」的結構化寫法而非寫死單字。
- 測試輔助：`InputHandlerTests.prepareAlternativesEnvironment() -> () -> ()`（Cases6，開啟混輸／英文詞頻／記憶體學習資料庫並回傳還原 closure）、`typeSentence(_:)`、`generateDisplayedText()`；鍵事件 `KBEvent.KeyEventData.dataTab／dataArrowRight／dataArrowDown／dataArrowLeft／dataEnterReturn`，`Self.dataArrowUp`／`Self.dataEscape` 在 `InputHandlerTests` 上。
- `LMInstantiator.insertTemporaryData(unigram:isFiltering:)` 可在測試中注入使用者片語（進 `lmUserPhrases.temporaryMap`）。

---

### Task 1: Shared 狀態資料、偏好、設定面板與 i18n

**Files:**
- Modify: `Packages/vChewing_Shared/Sources/Shared/Protocols/IMEStateProtocolAndData.swift:15-30,318-321`
- Modify: `Packages/vChewing_Shared/Sources/Shared/UserDef/UserDef.swift:55,469,743-747`
- Modify: `Packages/vChewing_Shared/Sources/Shared/Protocols/PrefMgrProtocol.swift:91`
- Modify: `Packages/vChewing_Shared/Sources/Shared/PrefMgr_Core.swift:339-340`
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/Settings/SettingsCocoa/VwrSettingsPaneCocoaBehavior.swift:105-108`
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/Settings/SettingsUI/VwrSettingsPaneBehavior.swift:32`
- Modify: `Sources/vChewingIME_macOS/Resources/{en,ja,zh-Hans,zh-Hant}.lproj/Localizable.strings`
- Test: `Packages/vChewing_MainAssembly4Darwin/Tests/MainAssembly4DarwinTests/MainAssemblyTests_AutoCompletion.swift`（新）

**Interfaces:**
- Produces:
  - `public struct AutoCompletionSuggestion: Equatable, Hashable, Sendable { enum Kind: String { letters, englishNode, chinese }; kind; prefix: String; suffix: String; replacementKeys: [String]; replacementValue: String; sourceKeyCount: Int }`
  - `IMEStateData.autoCompletion: AutoCompletionSuggestion?`
  - `UserDef.kAutoCompletionEnabled`、`PrefMgrProtocol.autoCompletionEnabled`、`PrefMgr.autoCompletionEnabled`

- [ ] **Step 1: 寫失敗的測試**

建立 `MainAssemblyTests_AutoCompletion.swift`：

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import AppKit
import Shared
import Testing

@testable import MainAssembly4Darwin

// MARK: - 自動完成：Darwin 端

extension MainAssemblyTests {
  /// 新偏好有 metadata、可渲染、預設關閉、可透過 PrefMgr 讀寫；狀態資料可攜帶建議。
  @Test
  func test_AutoCompletion_PreferenceAndStateData() throws {
    let original = PrefMgr.shared.autoCompletionEnabled
    defer { PrefMgr.shared.autoCompletionEnabled = original }
    #expect(UserDef.kAutoCompletionEnabled.metaData != nil)
    #expect(UserDef.kAutoCompletionEnabled.renderCocoa(fixWidth: 400, prefUITab: .tabBehavior) != nil)
    #expect(UserDef.kAutoCompletionEnabled.metaData?.shortTitle?.contains("kAutoCompletionEnabled") == true)
    PrefMgr.shared.autoCompletionEnabled = true
    #expect(testSession.prefs.autoCompletionEnabled == true)
    var state = IMEState.ofInputting(displayTextSegments: ["我"], cursor: 1)
    let suggestion = AutoCompletionSuggestion(
      kind: .chinese, prefix: "ㄨㄛˇ", suffix: "再",
      replacementKeys: ["ㄨㄛˇ", "ㄗㄞˋ"], replacementValue: "我再", sourceKeyCount: 1
    )
    state.data.autoCompletion = suggestion
    state.data.tooltipColorState = .prompt
    #expect(state.data.autoCompletion == suggestion)
    #expect(state.data.autoCompletion?.kind == .chinese)
    #expect(IMEState.ofInputting(displayTextSegments: ["我"], cursor: 1).data.autoCompletion == nil)
  }
}
```

預設值 `false` 由 `UserDef` 的預設值 switch 保證（審查時核對），測試不呼叫 `UserDef.resetAll()` 以免重設整個 MainAssembly 測試套件的偏好。

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin --filter test_AutoCompletion 2>&1 | tail -12
```
Expected: 編譯錯誤 —— `AutoCompletionSuggestion`、`autoCompletionEnabled`、`kAutoCompletionEnabled` 不存在。

- [ ] **Step 3: `IMEStateProtocolAndData.swift`**

1. 在 `// MARK: - AlternativeTarget` 區塊之前加入：

```swift
// MARK: - AutoCompletionSuggestion

/// 自動完成的建議：`kind` 決定帶入方式；`prefix` 為計算當時的緩衝區或節點 key（帶入時核對）；
/// `suffix` 為顯示用的剩餘後綴；`replacementKeys`／`replacementValue` 為帶入後的 key 與值
/// （字母緩衝區情境不使用）；`sourceKeyCount` 為被取代的 key 數（字母緩衝區為 0）。
public struct AutoCompletionSuggestion: Equatable, Hashable, Sendable {
  public enum Kind: String, Sendable {
    /// 混輸緩衝區內的字母（尚未入格）。
    case letters
    /// 已入格的英文節點。
    case englishNode
    /// 已入格的中文節點。
    case chinese
  }

  public init(
    kind: Kind,
    prefix: String,
    suffix: String,
    replacementKeys: [String],
    replacementValue: String,
    sourceKeyCount: Int
  ) {
    self.kind = kind
    self.prefix = prefix
    self.suffix = suffix
    self.replacementKeys = replacementKeys
    self.replacementValue = replacementValue
    self.sourceKeyCount = sourceKeyCount
  }

  public var kind: Kind
  public var prefix: String
  public var suffix: String
  public var replacementKeys: [String]
  public var replacementValue: String
  public var sourceKeyCount: Int
}
```

2. `IMEStateData` 在 `public var alternativeTokens: [String] = []` 之後加入：

```swift
  /// 自動完成的建議（只在 `.ofInputting` 且游標位於尾端時出現）。
  public var autoCompletion: AutoCompletionSuggestion?
```

- [ ] **Step 4: 偏好**

`UserDef.swift`：
1. `case kShowAlternativesOnCursorMove = "ShowAlternativesOnCursorMove"` 之後加入
```swift
  case kAutoCompletionEnabled = "AutoCompletionEnabled"
```
2. 預設值 switch 的 `case .kShowAlternativesOnCursorMove: return .bool(true)` 之後加入
```swift
    case .kAutoCompletionEnabled: return .bool(false)
```
3. metadata switch 的 `.kShowAlternativesOnCursorMove` 分支之後加入
```swift
    case .kAutoCompletionEnabled: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kAutoCompletionEnabled.shortTitle",
        description: "i18n:UserDef.kAutoCompletionEnabled.description"
      )
```

`PrefMgrProtocol.swift` 在 `var showAlternativesOnCursorMove: Bool { get set }` 之後加入
```swift
  var autoCompletionEnabled: Bool { get set }
```

`PrefMgr_Core.swift` 在 `showAlternativesOnCursorMove` 屬性之後加入
```swift
  @AppProperty(userDef: .kAutoCompletionEnabled)
  public var autoCompletionEnabled: Bool
```

- [ ] **Step 5: 設定面板與 i18n**

`VwrSettingsPaneCocoaBehavior.swift` 在 `UserDef.kShowAlternativesOnCursorMove.renderCocoa(...)` 呼叫之後加入：
```swift
              UserDef.kAutoCompletionEnabled.renderCocoa(
                fixWidth: innerContentWidth,
                prefUITab: .tabBehavior
              )
```
`VwrSettingsPaneBehavior.swift` 在 `UserDef.kShowAlternativesOnCursorMove.renderUI()` 之後加入：
```swift
        UserDef.kAutoCompletionEnabled.renderUI()
```

四個 `Localizable.strings`（緊接在各檔的 `i18n:UserDef.kShowAlternativesOnCursorMove.shortTitle` 之後；保持該檔的排序慣例）：

- en：
```
"i18n:UserDef.kAutoCompletionEnabled.shortTitle" = "Auto-completion (Tab / → accepts the suggested suffix)";
"i18n:UserDef.kAutoCompletionEnabled.description" = "In mixed Chinese/English input, when the cursor is at the end of the composition buffer, a dark box suggests one remaining suffix: letters complete into an English word (rup → ee), an English segment into a longer word (call → ed), a Chinese segment into a longer word (我 → 再). Tab or → accepts it. While this is on, Tab in the composition buffer no longer rotates candidates.";
```
- zh-Hant：
```
"i18n:UserDef.kAutoCompletionEnabled.shortTitle" = "自動完成（Tab／→ 帶入建議的後綴）";
"i18n:UserDef.kAutoCompletionEnabled.description" = "注音／英數混合輸入時，游標位於組字區尾端會以深底小框建議一筆剩餘後綴：字母補成英文詞（rup → ee）、英文段落補成更長的詞（call → ed）、中文段落補成更長的詞（我 → 再）。按 Tab 或 → 帶入。開啟後，組字區內的 Tab 不再輪替候選。";
```
- zh-Hans：以 zh-Hant 為準轉為簡體（保留 Tab／→／範例字）。
- ja：
```
"i18n:UserDef.kAutoCompletionEnabled.shortTitle" = "自動補完（Tab／→ で候補の接尾を確定）";
"i18n:UserDef.kAutoCompletionEnabled.description" = "注音／英数混合入力で、カーソルが組字バッファの末尾にあるとき、暗い小窓に残りの接尾を一件提案します：英字は英単語に（rup → ee）、英語セグメントはより長い単語に（call → ed）、中文セグメントはより長い語に（我 → 再）。Tab または → で確定します。有効にすると、組字バッファ内の Tab は候補の切り替えをしなくなります。";
```
編輯後執行 `plutil -lint Sources/vChewingIME_macOS/Resources/*.lproj/Localizable.strings`，四個檔案都要 OK。

- [ ] **Step 6: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin --filter test_AutoCompletion 2>&1 | tail -8
```
Expected: 1 個測試 PASS。

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 75 tests（74＋1）通過，無 warning／error。

Run:
```bash
swift build --package-path Packages/vChewing_Typewriter 2>&1 | grep -E "warning:|error:|Build complete"
```
Expected: `Build complete!`（Shared 變更不影響 Typewriter 編譯）。

- [ ] **Step 7: Commit**

```bash
git add Packages/vChewing_Shared Packages/vChewing_MainAssembly4Darwin Sources/vChewingIME_macOS/Resources
git commit -m "Shared, MainAssembly, Resources // AutoCompletion: Add suggestion state data, the preference and its strings.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 2: LMAssembly — 英文前綴補全與中文更長詞查詢

**Files:**
- Create: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_AutoCompletionExtension.swift`
- Test: `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMAutoCompletionTests.swift`（新）

**Interfaces:**
- Consumes: `Self.learningDB`、`Self.learningScopes(for:)`、`lmUserPhrases.keys(matchingPrefix:)`／`unigramsFor(key:keyArray:)`／`unigramsFor(keyPrefix:)`、`Self.lmEnglishWords.keys(matchingPrefix:)`／`unigramsFor(key:keyArray:includeTemporaryData:)`、`Self.isEligibleEnglishWordKey(_:)`、`factoryCoreUnigramsFor(key:keyArray:strategy:)`、`config.isEnglishWordsEnabled`／`isCassetteEnabled`／`bypassUserPhrasesData`／`currentAppScope`。
- Produces（皆 `LMAssembly.LMInstantiator`，public）：
  - `public struct EnglishCompletion: Equatable, Sendable { enum Source { learned, userPhrase, lexicon }; word: String; typedForm: String; score: Double; learnedCount: Int; source: Source }`
  - `public func englishCompletions(prefix: String, limit: Int) -> [EnglishCompletion]`
  - `public func chineseCompletions(readings: [String], limit: Int) -> [Homa.Gram]`

- [ ] **Step 1: 寫失敗的測試**

建立 `LMAutoCompletionTests.swift`：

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
import LMAssemblyMaterials4Tests
import Testing

@testable import LangModelAssembly

// MARK: - 自動完成查詢

@Suite(.serialized)
struct LMAutoCompletionTests {
  init() {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(textMapData: LMATestsData.textMapTestCoreLMData)
    LMAssembly.LMInstantiator.loadEnglishWordsData()
  }

  private func makeInstance() -> LMAssembly.LMInstantiator {
    LMAssembly.LMInstantiator(isCHS: false).setOptions {
      $0.isEnglishWordsEnabled = true
      $0.currentAppScope = "com.example.app"
    }
  }

  @Test
  func testEnglishCompletions_OrderingDedupAndExclusion() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = makeInstance()
    // 詞頻表：cal 開頭的詞很多，且不含前綴本身。
    let lexiconOnly = instance.englishCompletions(prefix: "cal", limit: 30)
    #expect(!lexiconOnly.isEmpty)
    #expect(lexiconOnly.allSatisfy { $0.word.hasPrefix("cal") && $0.word != "cal" })
    #expect(lexiconOnly.allSatisfy { $0.source == .lexicon && $0.learnedCount == 0 })
    // 詞頻表內部依分數降冪。
    let scores = lexiconOnly.map(\.score)
    #expect(scores == scores.sorted(by: >))
    #expect(Set(lexiconOnly.map(\.word)).count == lexiconOnly.count)
    #expect(instance.englishCompletions(prefix: "cal", limit: 3).count == 3)
    // 學習過的詞優先於一切，且保留原形；同 word 只出現一次。
    instance.memorizeEnglishWordUsage(key: "calzone", typedForm: "Calzone")
    instance.memorizeEnglishWordUsage(key: "calzone", typedForm: "Calzone")
    instance.memorizeEnglishWordUsage(key: "calm", typedForm: "calm")
    let learned = instance.englishCompletions(prefix: "cal", limit: 30)
    #expect(learned.first?.word == "calzone")
    #expect(learned.first?.typedForm == "Calzone")
    #expect(learned.first?.learnedCount == 2)
    #expect(learned.first?.source == .learned)
    #expect(learned[1].word == "calm")
    #expect(learned.filter { $0.word == "calm" }.count == 1)
    // 使用者片語的英文 key 在詞頻表之前、學習詞之後。
    instance.insertTemporaryData(
      unigram: Homa.Gram(keyArray: ["calx"], value: "CalX", score: -3.0), isFiltering: false
    )
    let withUserPhrase = instance.englishCompletions(prefix: "cal", limit: 30)
    let calxIndex = try #require(withUserPhrase.firstIndex { $0.word == "calx" })
    #expect(withUserPhrase[calxIndex].source == .userPhrase)
    #expect(withUserPhrase[calxIndex].typedForm == "CalX")
    #expect(calxIndex == 2) // 兩個學習詞之後、詞頻表之前。
    // 大寫前綴等同小寫；非字母前綴、空前綴、limit 0 → 空。
    #expect(instance.englishCompletions(prefix: "CAL", limit: 5).map(\.word)
      == instance.englishCompletions(prefix: "cal", limit: 5).map(\.word))
    #expect(instance.englishCompletions(prefix: "cal3", limit: 5).isEmpty)
    #expect(instance.englishCompletions(prefix: "", limit: 5).isEmpty)
    #expect(instance.englishCompletions(prefix: "cal", limit: 0).isEmpty)
    // 前綴等於某個詞時，該詞不列（call 本身不在 call 的補全裡）。
    #expect(!instance.englishCompletions(prefix: "call", limit: 30).map(\.word).contains("call"))
    // 功能關閉 → 空。
    let disabled = LMAssembly.LMInstantiator(isCHS: false)
    #expect(disabled.englishCompletions(prefix: "cal", limit: 5).isEmpty)
  }

  @Test
  func testChineseCompletions_UserPhrasesFirstAndBoundary() throws {
    let instance = makeInstance()
    // 測試詞庫：ㄕㄨˋ-ㄒㄧㄣ 是 ㄕㄨˋ 的更長詞。
    let factory = instance.chineseCompletions(readings: ["ㄕㄨˋ"], limit: 10)
    #expect(!factory.isEmpty)
    #expect(factory.allSatisfy { $0.keyArray.count > 1 && $0.keyArray.first == "ㄕㄨˋ" })
    #expect(factory.contains { $0.keyArray == ["ㄕㄨˋ", "ㄒㄧㄣ"] })
    let factoryScores = factory.map(\.probability)
    #expect(factoryScores == factoryScores.sorted(by: >))
    // 使用者片語優先，且必須以「讀音鏈＋分隔符」開頭。
    instance.insertTemporaryData(
      unigram: Homa.Gram(keyArray: ["ㄕㄨˋ", "ㄍㄨㄛˇ"], value: "樹果", score: -9.0), isFiltering: false
    )
    let merged = instance.chineseCompletions(readings: ["ㄕㄨˋ"], limit: 10)
    #expect(merged.first?.current == "樹果")
    #expect(merged.first?.keyArray == ["ㄕㄨˋ", "ㄍㄨㄛˇ"])
    #expect(merged.count == factory.count + 1)
    // 完整讀音鏈本身不算更長詞；limit 生效；空讀音 → 空。
    #expect(!merged.contains { $0.keyArray == ["ㄕㄨˋ"] })
    #expect(instance.chineseCompletions(readings: ["ㄕㄨˋ"], limit: 1).count == 1)
    #expect(instance.chineseCompletions(readings: [], limit: 5).isEmpty)
    #expect(instance.chineseCompletions(readings: ["ㄕㄨˋ", "ㄒㄧㄣ"], limit: 5).isEmpty)
    // 磁帶模式 → 空。
    let cassette = LMAssembly.LMInstantiator(isCHS: false).setOptions { $0.isCassetteEnabled = true }
    #expect(cassette.chineseCompletions(readings: ["ㄕㄨˋ"], limit: 5).isEmpty)
  }
}
```

若 `memorizeEnglishWordUsage` 在此測試環境不寫入（需 `isEnglishWordsEnabled` 與非磁帶，`makeInstance` 已設定），先確認 `LMAssembly.LMInstantiator.learningDB` 非 nil 再回報。

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter LMAutoCompletionTests 2>&1 | tail -12
```
Expected: 編譯錯誤，`englishCompletions` 不存在。

- [ ] **Step 3: 建立 `LMInstantiator_AutoCompletionExtension.swift`**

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

// MARK: - 自動完成與英文前綴補全的查詢

extension LMAssembly.LMInstantiator {
  // MARK: Public

  /// 英文前綴補全的一筆結果。
  public struct EnglishCompletion: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
      /// 使用者學習資料庫（A）記過的詞。
      case learned
      /// 使用者片語中的英文 key。
      case userPhrase
      /// 內建英文詞頻表。
      case lexicon
    }

    public init(word: String, typedForm: String, score: Double, learnedCount: Int, source: Source) {
      self.word = word
      self.typedForm = typedForm
      self.score = score
      self.learnedCount = learnedCount
      self.source = source
    }

    /// 全小寫的英文 key。
    public let word: String
    /// 顯示形態（學習過的原形、使用者片語的值、或與 `word` 相同）。
    public let typedForm: String
    /// 詞頻分數（log10 概率；使用者片語為其權重）。
    public let score: Double
    /// A 的使用計數；無則 0。
    public let learnedCount: Int
    public let source: Source
  }

  /// 以 `prefix` 開頭的英文詞（不含前綴本身），依「學習計數 → 來源 → 分數 → 字典序」排序。
  /// 前綴會先小寫化；不符合英文 key 正規形式、功能關閉或磁帶模式時回傳空陣列。
  public func englishCompletions(prefix: String, limit: Int) -> [EnglishCompletion] {
    guard config.isEnglishWordsEnabled, !config.isCassetteEnabled, limit > 0 else { return [] }
    let normalized = prefix.lowercased()
    guard Self.isEligibleEnglishWordKey(normalized) else { return [] }
    var results: [EnglishCompletion] = []
    var seen: Set<String> = []

    // 1. 學習資料庫：目前 app 範圍與全域，同 word 取較大計數、原形以 app 範圍優先。
    if let db = Self.learningDB {
      var learned: [String: (typedForm: String, count: Int)] = [:]
      // learningScopes 回 ["", app]：先全域再 app，讓 app 的原形覆蓋全域。
      for scope in Self.learningScopes(for: config.currentAppScope) {
        for (word, usage) in db.allEnglishWordUsage(scope: scope) where word.hasPrefix(normalized) {
          let previous = learned[word]
          learned[word] = (usage.typedForm, Swift.max(previous?.count ?? 0, usage.userCount))
        }
      }
      for (word, entry) in learned {
        results.append(.init(
          word: word,
          typedForm: entry.typedForm,
          score: scoreOfEnglishWord(word) ?? -6.0,
          learnedCount: entry.count,
          source: .learned
        ))
        seen.insert(word)
      }
    }

    // 2. 使用者片語中的英文 key。
    if !config.bypassUserPhrasesData {
      for key in lmUserPhrases.keys(matchingPrefix: normalized) where Self.isEligibleEnglishWordKey(key) {
        guard !seen.contains(key) else { continue }
        guard let gram = lmUserPhrases.unigramsFor(key: key, keyArray: [key]).first else { continue }
        results.append(.init(
          word: key, typedForm: gram.current, score: gram.probability, learnedCount: 0, source: .userPhrase
        ))
        seen.insert(key)
      }
    }

    // 3. 內建詞頻表。
    for key in Self.lmEnglishWords.keys(matchingPrefix: normalized) where !seen.contains(key) {
      let score = Self.lmEnglishWords
        .unigramsFor(key: key, keyArray: [key], includeTemporaryData: false)
        .map(\.probability)
        .max() ?? -6.0
      results.append(.init(word: key, typedForm: key, score: score, learnedCount: 0, source: .lexicon))
      seen.insert(key)
    }

    results.removeAll { $0.word == normalized }
    results.sort { lhs, rhs in
      if lhs.learnedCount != rhs.learnedCount { return lhs.learnedCount > rhs.learnedCount }
      let lhsRank = Self.sourceRank(lhs.source)
      let rhsRank = Self.sourceRank(rhs.source)
      if lhsRank != rhsRank { return lhsRank < rhsRank }
      if lhs.score != rhs.score { return lhs.score > rhs.score }
      return lhs.word < rhs.word
    }
    return Array(results.prefix(limit))
  }

  /// 讀音鏈以 `readings`（加分隔符）開頭且更長的詞：使用者片語先、其後原廠依分數。
  /// 以 (讀音鏈, 值) 去重；磁帶模式或空讀音回傳空陣列。
  public func chineseCompletions(readings: [String], limit: Int) -> [Homa.Gram] {
    guard !config.isCassetteEnabled, limit > 0, !readings.isEmpty,
          readings.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("_") }) else { return [] }
    let chain = readings.joined(separator: "-")
    var results: [Homa.Gram] = []
    var seen: Set<String> = []
    func append(_ gram: Homa.Gram) {
      guard gram.keyArray.count > readings.count,
            Array(gram.keyArray.prefix(readings.count)) == readings else { return }
      let signature = gram.keyArray.joined(separator: "-") + "\t" + gram.current
      guard seen.insert(signature).inserted else { return }
      results.append(gram)
    }
    if !config.bypassUserPhrasesData {
      lmUserPhrases.unigramsFor(keyPrefix: chain + "-")
        .sorted { $0.probability > $1.probability }
        .forEach(append)
    }
    factoryCoreUnigramsFor(key: chain, keyArray: readings, strategy: .strictSuperset)
      .sorted { $0.probability > $1.probability }
      .forEach(append)
    return Array(results.prefix(limit))
  }

  // MARK: Private

  private static func sourceRank(_ source: EnglishCompletion.Source) -> Int {
    switch source {
    case .learned: return 0
    case .userPhrase: return 1
    case .lexicon: return 2
    }
  }
}
```

- [ ] **Step 4: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 16、20、131（129＋2）全部通過，無 warning／error。若 `testEnglishCompletions` 的 `calxIndex == 2` 失敗，回報實際排序（可能是學習詞數量或詞頻表含 `calx`），不要改排序規則。

- [ ] **Step 5: Commit**

```bash
git add Packages/vChewing_LangModelAssembly
git commit -m "LMAssembly // AutoCompletion: Add English prefix completion and Chinese longer-word queries.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 3: 純函式建議器、建議計算與深底小框顯示

**Files:**
- Create: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/AutoCompletionProvider.swift`
- Create: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_AutoCompletion.swift`
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_HandleStates.swift:112`（B 的預覽掛接之後）
- Test: `Packages/vChewing_Typewriter/Tests/TypewriterTests/AutoCompletionProviderTests.swift`（新）
- Test: `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases7.swift`（新）

**Interfaces:**
- Consumes: Task 1 的 `AutoCompletionSuggestion`、`IMEStateData.autoCompletion`、`prefs.autoCompletionEnabled`；Task 2 的 `currentLM.englishCompletions(prefix:limit:)`、`currentLM.chineseCompletions(readings:limit:)`；既有 `isEnglishSingleNodeKey(_:)`、`mixedAlphanumericalBuffer`、`composer`、`assembler`。
- Produces：
  - `public enum AutoCompletionProvider`：`static func isPureLetters(_ text: String) -> Bool`、`static func letterSuggestion(prefix:word:typedForm:) -> AutoCompletionSuggestion?`、`static func englishNodeSuggestion(nodeKey:word:typedForm:) -> AutoCompletionSuggestion?`、`static func chineseSuggestion(readings:keyArray:value:) -> AutoCompletionSuggestion?`
  - `InputHandlerProtocol`（internal）：`var isAutoCompletionAvailable: Bool`、`func autoCompletionSuggestion() -> AutoCompletionSuggestion?`、`func decorateWithAutoCompletion(_ state: inout State)`
  - Task 4 會在 `InputHandler_AutoCompletion.swift` 加入帶入；Task 5 加入 ↓ 與換詞。

- [ ] **Step 1: 寫失敗的測試（純函式）**

建立 `AutoCompletionProviderTests.swift`：

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Shared
import Testing

@testable import Typewriter

// MARK: - 自動完成建議器（純函式）

struct AutoCompletionProviderTests {
  @Test
  func test_LetterSuggestion() {
    let plain = AutoCompletionProvider.letterSuggestion(prefix: "rup", word: "rupee", typedForm: "rupee")
    #expect(plain == .init(
      kind: .letters, prefix: "rup", suffix: "ee", replacementKeys: [], replacementValue: "rupee", sourceKeyCount: 0
    ))
    // 前綴含大寫：以小寫比對，後綴取原形的對應段，帶入值＝前綴＋後綴。
    let cased = AutoCompletionProvider.letterSuggestion(prefix: "iPh", word: "iphone", typedForm: "iPhone")
    #expect(cased?.suffix == "one")
    #expect(cased?.replacementValue == "iPhone")
    // 原形長度與 key 不同（異常資料）→ 退回用 key 本身。
    let odd = AutoCompletionProvider.letterSuggestion(prefix: "ru", word: "rupee", typedForm: "Rupee!")
    #expect(odd?.suffix == "pee")
    // 前綴等於詞、詞不以前綴開頭 → nil。
    #expect(AutoCompletionProvider.letterSuggestion(prefix: "call", word: "call", typedForm: "call") == nil)
    #expect(AutoCompletionProvider.letterSuggestion(prefix: "cal", word: "rupee", typedForm: "rupee") == nil)
    #expect(AutoCompletionProvider.letterSuggestion(prefix: "", word: "rupee", typedForm: "rupee") == nil)
  }

  @Test
  func test_EnglishNodeSuggestion() {
    let suggestion = AutoCompletionProvider.englishNodeSuggestion(nodeKey: "call", word: "called", typedForm: "Called")
    #expect(suggestion == .init(
      kind: .englishNode, prefix: "call", suffix: "ed", replacementKeys: ["called"],
      replacementValue: "Called", sourceKeyCount: 1
    ))
    #expect(AutoCompletionProvider.englishNodeSuggestion(nodeKey: "call", word: "call", typedForm: "call") == nil)
  }

  @Test
  func test_ChineseSuggestion() {
    let suggestion = AutoCompletionProvider.chineseSuggestion(
      readings: ["ㄨㄛˇ"], keyArray: ["ㄨㄛˇ", "ㄗㄞˋ"], value: "我再"
    )
    #expect(suggestion == .init(
      kind: .chinese, prefix: "ㄨㄛˇ", suffix: "再", replacementKeys: ["ㄨㄛˇ", "ㄗㄞˋ"],
      replacementValue: "我再", sourceKeyCount: 1
    ))
    // 多音節前綴。
    let longer = AutoCompletionProvider.chineseSuggestion(
      readings: ["ㄨㄛˇ", "ㄗㄞˋ"], keyArray: ["ㄨㄛˇ", "ㄗㄞˋ", "ㄐㄧㄢˋ"], value: "我再見"
    )
    #expect(longer?.suffix == "見")
    #expect(longer?.sourceKeyCount == 2)
    // 值字數 ≠ 讀音數、非超集、等長 → nil。
    #expect(AutoCompletionProvider.chineseSuggestion(readings: ["ㄨㄛˇ"], keyArray: ["ㄨㄛˇ", "ㄗㄞˋ"], value: "我") == nil)
    #expect(AutoCompletionProvider.chineseSuggestion(readings: ["ㄨㄛˇ"], keyArray: ["ㄋㄧˇ", "ㄗㄞˋ"], value: "你再") == nil)
    #expect(AutoCompletionProvider.chineseSuggestion(readings: ["ㄨㄛˇ"], keyArray: ["ㄨㄛˇ"], value: "我") == nil)
  }

  @Test
  func test_IsPureLetters() {
    #expect(AutoCompletionProvider.isPureLetters("rup"))
    #expect(AutoCompletionProvider.isPureLetters("iPh"))
    #expect(!AutoCompletionProvider.isPureLetters("call3"))
    #expect(!AutoCompletionProvider.isPureLetters(""))
    #expect(!AutoCompletionProvider.isPureLetters("ru p"))
  }
}
```

- [ ] **Step 2: 寫失敗的測試（handler 整合）**

建立 `InputHandlerTests_Cases7.swift`：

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
import Tekkon
import Testing

@testable import LangModelAssembly
@testable import Typewriter

// MARK: - 自動完成與英文前綴補全

extension InputHandlerTests {
  /// 在 B 的環境（混輸、英文詞頻、記憶體學習資料庫）之上開啟自動完成；回傳還原 closure。
  func prepareAutoCompletionEnvironment() -> () -> () {
    guard let testHandler else { return {} }
    let restoreBase = prepareAlternativesEnvironment()
    let originalAutoCompletion = testHandler.prefs.autoCompletionEnabled
    testHandler.prefs.autoCompletionEnabled = true
    return {
      testHandler.prefs.autoCompletionEnabled = originalAutoCompletion
      restoreBase()
    }
  }

  // MARK: A) 建議與顯示

  /// 字母緩衝區：建議為詞頻表首選的剩餘後綴，tooltip 為「rup▸<後綴>」且深底色；非純字母無建議；偏好關閉無建議。
  @Test
  func test_IH701_LetterBufferSuggestionAndTooltip() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    let expected = try #require(testHandler.currentLM.englishCompletions(prefix: "rup", limit: 1).first)
    typeSentence("rup")
    #expect(testHandler.mixedAlphanumericalBuffer == "rup")
    let suggestion = try #require(testSession.state.data.autoCompletion)
    #expect(suggestion.kind == .letters)
    #expect(suggestion.prefix == "rup")
    #expect(suggestion.suffix == String(expected.typedForm.dropFirst(3)))
    #expect(testSession.state.tooltip == "rup▸" + suggestion.suffix)
    #expect(testSession.state.data.tooltipColorState == .prompt)
    #expect(testSession.state.tooltipDuration == 0)
    testSession.switchState(.ofAbortion())
    // 含數字 → 無建議，tooltip 為緩衝區原文。
    typeSentence("call3")
    #expect(testHandler.mixedAlphanumericalBuffer == "call3")
    #expect(testSession.state.data.autoCompletion == nil)
    #expect(testSession.state.tooltip == "call3")
    testSession.switchState(.ofAbortion())
    // 偏好關閉 → 無建議、tooltip 純緩衝區、顏色一般。
    testHandler.prefs.autoCompletionEnabled = false
    typeSentence("rup")
    #expect(testSession.state.data.autoCompletion == nil)
    #expect(testSession.state.tooltip == "rup")
    #expect(testSession.state.data.tooltipColorState == .normal)
  }

  /// 英文節點：建議補成更長的詞；中文節點：建議為更長詞的剩餘字；游標不在尾端 → 無建議（改由 B 的預覽）。
  @Test
  func test_IH702_NodeSuggestions() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    // 英文節點 cal。
    let englishExpected = try #require(testHandler.currentLM.englishCompletions(prefix: "cal", limit: 1).first)
    #expect(testHandler.insertEnglishSegmentIntoAssembler("cal"))
    testSession.switchState(testHandler.generateStateOfInputting())
    let english = try #require(testSession.state.data.autoCompletion)
    #expect(english.kind == .englishNode)
    #expect(english.prefix == "cal")
    #expect(english.replacementKeys == [englishExpected.word])
    #expect(english.suffix == String(englishExpected.typedForm.dropFirst(3)))
    #expect(testSession.state.tooltip == "▸" + english.suffix)
    #expect(testSession.state.data.tooltipColorState == .prompt)
    testSession.switchState(.ofAbortion())
    // 中文節點 ㄕㄨˋ（gj4）→ 測試詞庫有 ㄕㄨˋ-ㄒㄧㄣ。
    typeSentence("gj4")
    let chinese = try #require(testSession.state.data.autoCompletion)
    #expect(chinese.kind == .chinese)
    #expect(chinese.prefix == "ㄕㄨˋ")
    #expect(chinese.sourceKeyCount == 1)
    #expect(chinese.replacementKeys.first == "ㄕㄨˋ")
    #expect(chinese.replacementKeys.count == chinese.replacementValue.count)
    #expect(chinese.suffix == String(chinese.replacementValue.dropFirst(1)))
    let expectedGram = try #require(
      testHandler.currentLM.chineseCompletions(readings: ["ㄕㄨˋ"], limit: 5)
        .first { $0.current.count == $0.keyArray.count }
    )
    #expect(chinese.replacementKeys == expectedGram.keyArray)
    #expect(chinese.replacementValue == expectedGram.current)
    #expect(testSession.state.tooltip == "▸" + chinese.suffix)
    // 游標移到中間 → 無自動完成（B 的替代文字預覽出現）。
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    #expect(testSession.state.data.autoCompletion == nil)
    #expect(testSession.state.tooltip.contains("ㄕㄨˋ"))
    #expect(testSession.state.data.alternativeTarget != nil)
    // 回到尾端 → 建議恢復。
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowRight.asEvent)
    #expect(testSession.state.data.autoCompletion?.kind == .chinese)
  }

  /// 停用情境：逐字選字、磁帶、拼音、內碼緩衝、混輸關閉 → 前置條件不成立。
  @Test
  func test_IH703_AvailabilityGuards() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    typeSentence("gj4")
    #expect(testHandler.isAutoCompletionAvailable)
    let originalSCPC = testHandler.prefs.useSCPCTypingMode
    testHandler.prefs.useSCPCTypingMode = true
    #expect(!testHandler.isAutoCompletionAvailable)
    testHandler.prefs.useSCPCTypingMode = originalSCPC
    let originalCassette = testHandler.prefs.cassetteEnabled
    testHandler.prefs.cassetteEnabled = true
    #expect(!testHandler.isAutoCompletionAvailable)
    testHandler.prefs.cassetteEnabled = originalCassette
    testHandler.composer.ensureParser(arrange: .ofHanyuPinyin)
    #expect(!testHandler.isAutoCompletionAvailable)
    testHandler.composer.ensureParser(arrange: .ofDachen)
    testHandler.prefs.mixedAlphanumericalEnabled = false
    #expect(!testHandler.isAutoCompletionAvailable)
    testHandler.prefs.mixedAlphanumericalEnabled = true
    #expect(testHandler.isAutoCompletionAvailable)
    testSession.switchState(.ofAbortion())
    #expect(testSession.state.data.autoCompletion == nil)
  }
}
```

- [ ] **Step 3: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter --filter "AutoCompletionProviderTests|test_IH70[1-3]" 2>&1 | tail -15
```
Expected: 編譯錯誤，`AutoCompletionProvider`、`isAutoCompletionAvailable` 不存在。

- [ ] **Step 4: 建立 `AutoCompletionProvider.swift`**

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Shared

// MARK: - AutoCompletionProvider

/// 純函式：把查詢結果換算成 `AutoCompletionSuggestion`（參考規格 8.7 只回傳剩餘後綴）。
public enum AutoCompletionProvider {
  /// 全為 ASCII 字母（大小寫皆可）且非空。
  public static func isPureLetters(_ text: String) -> Bool {
    !text.isEmpty && text.unicodeScalars.allSatisfy {
      (65 ... 90).contains($0.value) || (97 ... 122).contains($0.value)
    }
  }

  /// 字母緩衝區：`word` 須以小寫化的前綴開頭且不等於它；後綴取顯示形態（與 key 等長時）對應的尾段，
  /// 帶入值為「原前綴＋後綴」（保留使用者打的大小寫）。
  public static func letterSuggestion(prefix: String, word: String, typedForm: String) -> AutoCompletionSuggestion? {
    guard let suffix = completionSuffix(prefix: prefix, word: word, typedForm: typedForm) else { return nil }
    return .init(
      kind: .letters,
      prefix: prefix,
      suffix: suffix,
      replacementKeys: [],
      replacementValue: prefix + suffix,
      sourceKeyCount: 0
    )
  }

  /// 英文節點：以節點 key（小寫字母）為前綴；帶入時整個節點換成 `word`／顯示形態。
  public static func englishNodeSuggestion(nodeKey: String, word: String, typedForm: String) -> AutoCompletionSuggestion? {
    guard let suffix = completionSuffix(prefix: nodeKey, word: word, typedForm: typedForm) else { return nil }
    let form = typedForm.count == word.count ? typedForm : word
    return .init(
      kind: .englishNode,
      prefix: nodeKey,
      suffix: suffix,
      replacementKeys: [word],
      replacementValue: form,
      sourceKeyCount: 1
    )
  }

  /// 中文：`keyArray` 須以 `readings` 開頭且更長，值字數須等於讀音數；後綴為值去掉前 `readings.count` 個字。
  public static func chineseSuggestion(readings: [String], keyArray: [String], value: String) -> AutoCompletionSuggestion? {
    guard !readings.isEmpty, keyArray.count > readings.count,
          Array(keyArray.prefix(readings.count)) == readings,
          value.count == keyArray.count else { return nil }
    let suffix = String(value.dropFirst(readings.count))
    guard !suffix.isEmpty else { return nil }
    return .init(
      kind: .chinese,
      prefix: readings.joined(separator: "-"),
      suffix: suffix,
      replacementKeys: keyArray,
      replacementValue: value,
      sourceKeyCount: readings.count
    )
  }

  // MARK: Private

  private static func completionSuffix(prefix: String, word: String, typedForm: String) -> String? {
    guard !prefix.isEmpty else { return nil }
    let lowered = prefix.lowercased()
    guard word.hasPrefix(lowered), word != lowered else { return nil }
    let form = typedForm.count == word.count ? typedForm : word
    let suffix = String(form.dropFirst(prefix.count))
    return suffix.isEmpty ? nil : suffix
  }
}
```

- [ ] **Step 5: 建立 `InputHandler_AutoCompletion.swift`**

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Homa
import Shared

// MARK: - 自動完成（黑底小框）：前置條件、建議計算與顯示

/// 注音／英數混合輸入模式下，游標位於組字區尾端時，依尾端內容建議一筆剩餘後綴：
/// 字母緩衝區補成英文詞、英文節點補成更長的詞、中文節點補成更長的詞。
/// 以 tooltip 的 `.prompt` 配色呈現；Tab／→ 帶入（見同檔的 Task 4 區段）。
extension InputHandlerProtocol {
  // MARK: Internal

  /// 前置條件（spec §4.1）：偏好開啟、混輸模式、原廠輸入法、非逐字選字、非磁帶、非拼音、
  /// 無內碼緩衝、游標在尾端；且（緩衝區空且注拼槽空）或（緩衝區為純字母）。
  var isAutoCompletionAvailable: Bool {
    guard prefs.autoCompletionEnabled, prefs.mixedAlphanumericalEnabled else { return false }
    guard currentTypingMethod == .vChewingFactory else { return false }
    guard !prefs.useSCPCTypingMode, !prefs.cassetteEnabled, !composer.isPinyinMode else { return false }
    guard strCodePointBuffer.isEmpty, assembler.cursor == assembler.length else { return false }
    if mixedAlphanumericalBuffer.isEmpty { return composer.isEmpty }
    return AutoCompletionProvider.isPureLetters(mixedAlphanumericalBuffer)
  }

  /// 依尾端內容計算建議（spec §4.2）；無建議或前置條件不成立時為 nil。
  func autoCompletionSuggestion() -> AutoCompletionSuggestion? {
    guard isAutoCompletionAvailable else { return nil }
    if !mixedAlphanumericalBuffer.isEmpty {
      let buffer = mixedAlphanumericalBuffer
      guard let completion = currentLM.englishCompletions(prefix: buffer.lowercased(), limit: 1).first
      else { return nil }
      return AutoCompletionProvider.letterSuggestion(
        prefix: buffer, word: completion.word, typedForm: completion.typedForm
      )
    }
    guard let lastNode = assembler.assembledSentence.last else { return nil }
    if lastNode.keyArray.count == 1, let key = lastNode.keyArray.first, isEnglishSingleNodeKey(key) {
      guard let completion = currentLM.englishCompletions(prefix: key, limit: 1).first else { return nil }
      return AutoCompletionProvider.englishNodeSuggestion(
        nodeKey: key, word: completion.word, typedForm: completion.typedForm
      )
    }
    guard let firstKey = lastNode.keyArray.first, !firstKey.hasPrefix("_"),
          !isEnglishSingleNodeKey(firstKey) else { return nil }
    // 先以整個節點的讀音鏈查更長的詞；查無且節點多於一個音節時，退到最後一個音節。
    if let suggestion = chineseAutoCompletion(readings: lastNode.keyArray) { return suggestion }
    if lastNode.keyArray.count > 1, let lastKey = lastNode.keyArray.last {
      return chineseAutoCompletion(readings: [lastKey])
    }
    return nil
  }

  /// 有建議時把它放進狀態：tooltip 改為深底小框、內容只有剩餘後綴（字母緩衝區情境連同緩衝區）。
  func decorateWithAutoCompletion(_ state: inout State) {
    guard let suggestion = autoCompletionSuggestion() else { return }
    state.data.autoCompletion = suggestion
    state.tooltip = suggestion.kind == .letters
      ? suggestion.prefix + "▸" + suggestion.suffix
      : "▸" + suggestion.suffix
    state.tooltipDuration = 0
    state.data.tooltipColorState = .prompt
  }

  // MARK: Private

  /// 取更長詞中第一筆值字數與讀音數相符者。
  private func chineseAutoCompletion(readings: [String]) -> AutoCompletionSuggestion? {
    for gram in currentLM.chineseCompletions(readings: readings, limit: 5) {
      if let suggestion = AutoCompletionProvider.chineseSuggestion(
        readings: readings, keyArray: gram.keyArray, value: gram.current
      ) {
        return suggestion
      }
    }
    return nil
  }
}
```

- [ ] **Step 6: 掛接點**

`InputHandler_HandleStates.swift` 的 `generateStateOfInputting`，在 B 的
```swift
    if result.tooltip.isEmpty { decorateWithAlternativesPreview(&result) }
```
之後加入：
```swift
    /// 自動完成（游標在尾端時）：有建議則以深底小框顯示剩餘後綴；字母緩衝區情境會連同緩衝區一起顯示。
    decorateWithAutoCompletion(&result)
```

- [ ] **Step 7: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 141 tests（134＋4 provider＋IH701～IH703）全部通過，無 warning／error。若 `test_IH702` 的英文節點段落取不到建議，先確認 `englishCompletions(prefix: "cal", limit: 1)` 非空（詞頻表含 call／california 等），再回報。

- [ ] **Step 8: Commit**

```bash
git add Packages/vChewing_Typewriter
git commit -m "Typewriter // AutoCompletion: Compute one-suffix suggestions and show them in the prompt tooltip.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 4: 帶入（Tab／→）

**Files:**
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_AutoCompletion.swift`（新增帶入區段）
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_Alternatives.swift:464-530`（`performAlternativeApplication`、`rollbackAlternativeApplication` 由 `private` 改為 internal）
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_TriageInput.swift:32-35`（Tab）
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_HandleStates.swift`（`handleForward` 開頭）
- Test: `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases7.swift`

**Interfaces:**
- Consumes: Task 3 的 `isAutoCompletionAvailable`、`autoCompletionSuggestion()`；B 的 `AlternativeReplacement`、`AlternativeApplicationPlan(replacements:learnedKeyseq:keyOffset:keyCount:)`、`performAlternativeApplication(_:at:replacing:)`、`rollbackAlternativeApplication(originalKeys:at:restoringCursor:)`；既有 `syncComposerWithMixedAlphanumericalBuffer()`、`commitOverflownComposition`、`revolveCandidate(reverseOrder:softRevolve:)`。
- Produces（internal）：`var isAutoCompletionTabActive: Bool`、`@discardableResult func acceptAutoCompletion() -> Bool`、`func handleAutoCompletionTab() -> Bool`。

- [ ] **Step 1: 寫失敗的測試**

在 `InputHandlerTests_Cases7.swift` 追加：

```swift
  // MARK: B) 帶入

  /// 字母緩衝區：Tab 帶入後緩衝區＝整詞、仍未入格；→ 亦可帶入；帶入後若無下一筆建議，再按 Tab 為 AC-NONE。
  @Test
  func test_IH704_AcceptLetterSuggestionWithTabAndArrow() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    let expected = try #require(testHandler.currentLM.englishCompletions(prefix: "rup", limit: 1).first)
    typeSentence("rup")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataTab.asEvent)
    #expect(testHandler.mixedAlphanumericalBuffer == "rup" + String(expected.typedForm.dropFirst(3)))
    #expect(testHandler.assembler.isEmpty) // 仍在緩衝區，未入格。
    #expect(testSession.state.type == .ofInputting)
    testSession.switchState(.ofAbortion())
    // → 同樣可帶入（緩衝區非空時 → 原本是錯誤音）。
    typeSentence("rup")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowRight.asEvent)
    #expect(testHandler.mixedAlphanumericalBuffer == "rup" + String(expected.typedForm.dropFirst(3)))
    // 一路 Tab 到沒有建議為止，最後一次為 AC-NONE。
    var errorCodes: [String] = []
    testHandler.errorCallback = { errorCodes.append($0) }
    for _ in 0 ..< 12 where testSession.state.data.autoCompletion != nil {
      _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataTab.asEvent)
    }
    #expect(testSession.state.data.autoCompletion == nil)
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataTab.asEvent)
    #expect(errorCodes.last == "AC-NONE")
  }

  /// 英文節點與中文節點：Tab 換成整詞／補上剩餘讀音並釘選；游標留在尾端。
  @Test
  func test_IH705_AcceptNodeSuggestions() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    // 英文節點。
    let englishExpected = try #require(testHandler.currentLM.englishCompletions(prefix: "cal", limit: 1).first)
    #expect(testHandler.insertEnglishSegmentIntoAssembler("cal"))
    testSession.switchState(testHandler.generateStateOfInputting())
    #expect(testSession.state.data.autoCompletion?.kind == .englishNode)
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataTab.asEvent)
    #expect(testHandler.assembler.actualKeys == [englishExpected.word])
    #expect(generateDisplayedText() == englishExpected.typedForm)
    #expect(testHandler.assembler.cursor == 1)
    testSession.switchState(.ofAbortion())
    // 中文節點 gj4 → ㄕㄨˋ-ㄒㄧㄣ 的首選。
    typeSentence("gj4")
    let chinese = try #require(testSession.state.data.autoCompletion)
    #expect(chinese.kind == .chinese)
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowRight.asEvent)
    #expect(testHandler.assembler.actualKeys == chinese.replacementKeys)
    #expect(generateDisplayedText() == chinese.replacementValue)
    #expect(testHandler.assembler.cursor == testHandler.assembler.length)
    #expect(testSession.state.type == .ofInputting)
    // 釘選：繼續輸入不改變已帶入的詞。
    typeSentence("2j/ ")
    #expect(generateDisplayedText().hasPrefix(chinese.replacementValue))
    #expect(testHandler.assembler.actualKeys.count == chinese.replacementKeys.count + 1)
  }

  /// 偏好關閉時 Tab 維持候選輪替；開啟但無建議 → AC-NONE；游標不在尾端時 → 維持移動游標。
  @Test
  func test_IH706_TabAndArrowFallbacks() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    var errorCodes: [String] = []
    testHandler.errorCallback = { errorCodes.append($0) }
    // 偏好關閉：gj4 後 Tab 輪替候選（數 ↔ 樹 等），不產生 AC-NONE。
    testHandler.prefs.autoCompletionEnabled = false
    typeSentence("gj4")
    let before = generateDisplayedText()
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataTab.asEvent)
    #expect(generateDisplayedText() != before)
    #expect(!errorCodes.contains("AC-NONE"))
    testSession.switchState(.ofAbortion())
    // 開啟但無建議（call3 的緩衝區含數字）→ AC-NONE。
    testHandler.prefs.autoCompletionEnabled = true
    typeSentence("call3")
    #expect(testSession.state.data.autoCompletion == nil)
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataTab.asEvent)
    #expect(errorCodes.last == "AC-NONE")
    #expect(testHandler.mixedAlphanumericalBuffer == "call3")
    testSession.switchState(.ofAbortion())
    // 游標在中間：→ 只移動游標。
    typeSentence("gj4")
    typeSentence("2j/ ")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowLeft.asEvent)
    #expect(testHandler.assembler.cursor == 1)
    #expect(testSession.state.data.autoCompletion == nil)
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowRight.asEvent)
    #expect(testHandler.assembler.cursor == 2)
    #expect(testHandler.assembler.actualKeys == ["ㄕㄨˋ", "ㄉㄨㄥ"])
  }
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter --filter "test_IH70[4-6]" 2>&1 | tail -15
```
Expected: 編譯成功但斷言失敗（Tab 仍走輪替、→ 在緩衝區非空時為錯誤音 `B3BA5257`）。

- [ ] **Step 3: 把 B 的兩個私有輔助改為 internal**

`InputHandler_Alternatives.swift`：`private func performAlternativeApplication(` → `func performAlternativeApplication(`；`private func rollbackAlternativeApplication(` → `func rollbackAlternativeApplication(`。把它們從 `// MARK: Private` 移到其上方的 internal 區段（保留原有註解）。

- [ ] **Step 4: 帶入區段（`InputHandler_AutoCompletion.swift` 末尾追加）**

```swift
// MARK: - 帶入（Tab／→）

extension InputHandlerProtocol {
  // MARK: Internal

  /// 自動完成開啟時，`.ofInputting` 的 Tab 一律交給自動完成處理（spec §4.5、決策 C-2）。
  var isAutoCompletionTabActive: Bool {
    guard let session, session.state.type == .ofInputting else { return false }
    return prefs.autoCompletionEnabled && prefs.mixedAlphanumericalEnabled
      && currentTypingMethod == .vChewingFactory
      && !prefs.useSCPCTypingMode && !prefs.cassetteEnabled
  }

  /// Tab：有建議 → 帶入；無建議 → 錯誤音 `AC-NONE`。
  func handleAutoCompletionTab() -> Bool {
    guard let session else { return false }
    guard session.state.data.autoCompletion != nil else {
      errorCallback?("AC-NONE")
      return true
    }
    acceptAutoCompletion()
    return true
  }

  /// 以目前狀態內的建議帶入（不重算）。成功後切回輸入狀態（游標仍在尾端，可能接續出現下一筆建議）。
  @discardableResult
  func acceptAutoCompletion() -> Bool {
    guard let session, session.state.type == .ofInputting,
          let suggestion = session.state.data.autoCompletion else { return false }
    guard isAutoCompletionAvailable else {
      errorCallback?("AC-APPLY")
      return false
    }
    var overflowText = ""
    let succeeded: Bool
    switch suggestion.kind {
    case .letters:
      guard mixedAlphanumericalBuffer == suggestion.prefix else {
        errorCallback?("AC-APPLY")
        return false
      }
      mixedAlphanumericalBuffer += suggestion.suffix
      syncComposerWithMixedAlphanumericalBuffer()
      succeeded = true
    case .englishNode:
      succeeded = replaceTrailingEnglishNode(with: suggestion)
    case .chinese:
      succeeded = extendTrailingChineseNode(with: suggestion)
      if succeeded { overflowText = commitOverflownComposition }
    }
    guard succeeded else {
      errorCallback?("AC-APPLY")
      return false
    }
    var inputting = generateStateOfInputting()
    inputting.textToCommit = overflowText
    session.switchState(inputting)
    return true
  }

  // MARK: Private

  /// 英文節點換成整詞：沿用 B 的登記 → drop → 重新查詢 → insert → 釘選流程。
  private func replaceTrailingEnglishNode(with suggestion: AutoCompletionSuggestion) -> Bool {
    let keys = assembler.actualKeys
    guard suggestion.sourceKeyCount == 1, let word = suggestion.replacementKeys.first,
          let lastKey = keys.last, lastKey == suggestion.prefix else { return false }
    let keyOffset = keys.count - 1
    let originalCursor = assembler.cursor
    let plan = AlternativeApplicationPlan(
      replacements: [.init(key: word, value: suggestion.replacementValue, kind: .english)],
      learnedKeyseq: "",
      keyOffset: keyOffset,
      keyCount: 1
    )
    switch performAlternativeApplication(plan, at: keyOffset, replacing: 1) {
    case .succeeded:
      assembler.cursor = assembler.length
      return true
    case .failedBeforeMutation:
      return false
    case .failedAfterMutation:
      rollbackAlternativeApplication(originalKeys: [lastKey], at: keyOffset, restoringCursor: originalCursor)
      return false
    }
  }

  /// 中文節點補成更長的詞：移除被取代的 key，插入整詞讀音鏈並釘選整詞。
  private func extendTrailingChineseNode(with suggestion: AutoCompletionSuggestion) -> Bool {
    let keys = assembler.actualKeys
    let count = suggestion.sourceKeyCount
    guard count > 0, keys.count >= count,
          Array(keys.suffix(count)) == Array(suggestion.replacementKeys.prefix(count)) else { return false }
    let start = keys.count - count
    let originalKeys = Array(keys.suffix(count))
    let originalCursor = assembler.cursor
    assembler.cursor = assembler.length
    var dropped = 0
    for _ in 0 ..< count {
      guard (try? assembler.dropKey(direction: .rear)) != nil else { break }
      dropped += 1
    }
    let inserted = dropped == count && (try? assembler.insertKeys(suggestion.replacementKeys)) != nil
    let pinned = inserted && assembler.overrideCandidate(
      .init(keyArray: suggestion.replacementKeys, value: suggestion.replacementValue),
      at: start,
      overrideType: .withSpecified,
      isExplicitlyOverridden: true,
      enforceRetokenization: false
    )
    guard pinned else {
      rollbackAlternativeApplication(originalKeys: originalKeys, at: start, restoringCursor: originalCursor)
      return false
    }
    assembler.cursor = assembler.length
    return true
  }
}
```

- [ ] **Step 5: 掛接點**

`InputHandler_TriageInput.swift` 的 `triageByKeyCode`，把
```swift
      case .kContextMenu, .kTab: return revolveCandidate(
          reverseOrder: input.isShiftHeld,
          softRevolve: prefs.preferredRevolverForceLevel == 2
        )
```
改為
```swift
      case .kContextMenu, .kTab:
        // 自動完成開啟時，組字狀態的 Tab（無 Shift）一律帶入自動完成；無建議則錯誤音。
        if keyCodeType == .kTab, !input.isShiftHeld, isAutoCompletionTabActive {
          return handleAutoCompletionTab()
        }
        return revolveCandidate(
          reverseOrder: input.isShiftHeld,
          softRevolve: prefs.preferredRevolverForceLevel == 2
        )
```

`InputHandler_HandleStates.swift` 的 `handleForward`，在 `guard state.type == .ofInputting else { return false }` 之後、`if !isComposerOrCalligrapherEmpty {` 之前加入：
```swift
    // 自動完成：游標在尾端且狀態帶建議時，→ 帶入（spec 3.15）；必須先於下方的組音區非空守門。
    if input.commonKeyModifierFlags.isEmpty, state.data.autoCompletion != nil,
       assembler.cursor == assembler.length, isAutoCompletionAvailable {
      return acceptAutoCompletion()
    }
```

- [ ] **Step 6: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 144 tests（141＋IH704～IH706）全部通過，無 warning／error。若 `test_IH705` 中文段落的 `overrideCandidate` 回傳 false，回報 `chinese.replacementKeys` 與 `assembler.actualKeys`，不要改 Homa。

- [ ] **Step 7: Commit**

```bash
git add Packages/vChewing_Typewriter
git commit -m "Typewriter // AutoCompletion: Accept suggestions with Tab and the forward arrow.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 5: ↓ 英文前綴補全清單與英文換詞

**Files:**
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_AutoCompletion.swift`（新增 ↓ 與換詞區段）
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_CrossInterpretationSwap.swift:141`（`gramAtActualNodeCursorPosition` 由 `private` 改為 internal）
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_CoreProtocol.swift:252,725`（`consolidateNode` 換詞分支、`generateArrayOfCandidates` 追加補全候選）
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_HandleStates.swift`（`callCandidateState` 開頭）
- Test: `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases7.swift`

**Interfaces:**
- Consumes: Task 2 的 `currentLM.englishCompletions(prefix:limit:)`；Task 4 改為 internal 的 `performAlternativeApplication`／`rollbackAlternativeApplication`；`gramAtActualNodeCursorPosition()`、`isEnglishSingleNodeKey(_:)`、`insertEnglishSegmentIntoAssembler(_:appendSpaceNode:)`、`generateStateOfCandidates()`。
- Produces（internal）：`func englishCompletionCandidates() -> [CandidateInState]`、`func applyEnglishCompletionIfNeeded(candidate: Homa.CandidatePair) -> Bool`、`func promoteLetterBufferForCandidateList(input: InputSignalProtocol) -> Bool`（回傳是否已入格）。

- [ ] **Step 1: 寫失敗的測試**

在 `InputHandlerTests_Cases7.swift` 追加：

```swift
  // MARK: C) ↓ 英文前綴補全清單

  /// 字母緩衝區按 ↓：先以英文節點入格，候選窗含前綴補全；選補全項後節點換成該詞。與自動完成偏好無關。
  @Test
  func test_IH707_DownArrowOnLetterBufferListsCompletions() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    testHandler.prefs.autoCompletionEnabled = false // 清單功能不依賴自動完成偏好。
    let completions = testHandler.currentLM.englishCompletions(prefix: "cal", limit: 30)
    let target = try #require(completions.first { $0.word == "call" } ?? completions.first)
    typeSentence("cal")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent)
    #expect(testSession.state.type == .ofCandidates)
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(testHandler.assembler.actualKeys == ["cal"])
    let candidates = testSession.state.candidates
    // 既有的大小寫變體在前，補全項在後。
    #expect(candidates.first?.keyArray == ["cal"])
    let index = try #require(candidates.firstIndex { $0.keyArray == [target.word] && $0.value == target.typedForm })
    #expect(index > 0)
    testSession.candidatePairSelectionConfirmed(at: index)
    #expect(testSession.state.type == .ofInputting)
    #expect(testHandler.assembler.actualKeys == [target.word])
    #expect(generateDisplayedText() == target.typedForm)
    testSession.switchState(.ofAbortion())
    // 非純字母的緩衝區按 ↓ 維持既有錯誤音，不入格。
    var errorCodes: [String] = []
    testHandler.errorCallback = { errorCodes.append($0) }
    typeSentence("call3")
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent)
    #expect(testSession.state.type == .ofInputting)
    #expect(testHandler.mixedAlphanumericalBuffer == "call3")
    #expect(!errorCodes.isEmpty)
  }

  /// 已入格英文節點按 ↓：候選含補全項且既有候選不受影響；B 的互換候選（若有）仍在補全項之前。
  @Test
  func test_IH708_DownArrowOnEnglishNodeAppendsCompletions() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAutoCompletionEnvironment()
    defer { restore() }
    let completions = testHandler.currentLM.englishCompletions(prefix: "ru", limit: 30)
    #expect(!completions.isEmpty)
    #expect(testHandler.insertEnglishSegmentIntoAssembler("ru"))
    testSession.switchState(testHandler.generateStateOfInputting())
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataArrowDown.asEvent)
    #expect(testSession.state.type == .ofCandidates)
    let candidates = testSession.state.candidates
    #expect(candidates.first?.keyArray == ["ru"])
    // ru 可解為 ㄐㄧ：B 的注音互換候選存在，且排在補全項之前。
    let swapIndex = try #require(candidates.firstIndex { $0.keyArray == ["ㄐㄧ"] })
    let firstCompletionIndex = try #require(candidates.firstIndex { $0.keyArray == [completions[0].word] })
    #expect(swapIndex < firstCompletionIndex)
    #expect(completions.prefix(5).allSatisfy { completion in
      candidates.contains { $0.keyArray == [completion.word] && $0.value == completion.typedForm }
    })
  }
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter --filter "test_IH70[78]" 2>&1 | tail -15
```
Expected: 斷言失敗（↓ 在緩衝區為錯誤音、候選不含補全項）。

- [ ] **Step 3: `gramAtActualNodeCursorPosition` 改為 internal**

`InputHandler_CrossInterpretationSwap.swift`：`private func gramAtActualNodeCursorPosition()` → `func gramAtActualNodeCursorPosition()`，移到 `// MARK: Internal` 區段（註解不變）。

- [ ] **Step 4: ↓ 與換詞區段（`InputHandler_AutoCompletion.swift` 末尾追加）**

```swift
// MARK: - ↓ 英文前綴補全清單與英文換詞

extension InputHandlerProtocol {
  // MARK: Internal

  /// 游標所在節點為英文節點時，追加至多 30 筆前綴補全候選（`([word], typedForm)`）。
  func englishCompletionCandidates() -> [CandidateInState] {
    guard prefs.mixedAlphanumericalEnabled, currentTypingMethod == .vChewingFactory,
          currentLM.config.isEnglishWordsEnabled else { return [] }
    guard let gramContext = gramAtActualNodeCursorPosition(),
          gramContext.gram.keyArray.count == 1,
          let key = gramContext.gram.keyArray.first, isEnglishSingleNodeKey(key) else { return [] }
    return currentLM.englishCompletions(prefix: key, limit: 30).map { ([$0.word], $0.typedForm) }
  }

  /// 候選 key 與節點 key 皆為英文 key 且不同時（前綴補全項），以整詞替換節點。
  /// 回傳 true 表示已處理（成功或已回補並發出錯誤音），呼叫端不再走一般覆寫流程。
  func applyEnglishCompletionIfNeeded(candidate: Homa.CandidatePair) -> Bool {
    guard prefs.mixedAlphanumericalEnabled, currentTypingMethod == .vChewingFactory,
          candidate.keyArray.count == 1, let candidateKey = candidate.keyArray.first,
          isEnglishSingleNodeKey(candidateKey),
          let gramContext = gramAtActualNodeCursorPosition(),
          gramContext.gram.keyArray.count == 1,
          let nodeKey = gramContext.gram.keyArray.first, isEnglishSingleNodeKey(nodeKey),
          nodeKey != candidateKey else { return false }
    let originalCursor = assembler.cursor
    let plan = AlternativeApplicationPlan(
      replacements: [.init(key: candidateKey, value: candidate.value, kind: .english)],
      learnedKeyseq: "",
      keyOffset: gramContext.keyOffset,
      keyCount: 1
    )
    switch performAlternativeApplication(plan, at: gramContext.keyOffset, replacing: 1) {
    case .succeeded:
      assembler.cursor = Swift.min(originalCursor, assembler.length)
      return true
    case .failedBeforeMutation:
      errorCallback?("AC-APPLY")
      return true
    case .failedAfterMutation:
      rollbackAlternativeApplication(
        originalKeys: [nodeKey], at: gramContext.keyOffset, restoringCursor: originalCursor
      )
      errorCallback?("AC-APPLY")
      return true
    }
  }

  /// 字母緩衝區按 ↓：純字母時先以英文節點入格（不加空白節點），讓一般候選窗列出前綴補全。
  /// 回傳 true 表示已入格並切回輸入狀態；false 表示不適用（呼叫端照舊處理）。
  func promoteLetterBufferForCandidateList(input: InputSignalProtocol) -> Bool {
    guard let session, session.state.type == .ofInputting else { return false }
    guard input.isCursorClockLeft, !input.isHoldingAny([.option, .shift, .command, .control]) else { return false }
    guard prefs.mixedAlphanumericalEnabled, currentTypingMethod == .vChewingFactory,
          !prefs.useSCPCTypingMode, !prefs.cassetteEnabled else { return false }
    let buffer = mixedAlphanumericalBuffer
    guard AutoCompletionProvider.isPureLetters(buffer) else { return false }
    guard insertEnglishSegmentIntoAssembler(buffer) else { return false }
    composer.clear()
    mixedAlphanumericalBuffer.removeAll()
    session.switchState(generateStateOfInputting())
    return true
  }
}
```

- [ ] **Step 5: 掛接點**

1. `InputHandler_CoreProtocol.swift` 的 `generateArrayOfCandidates`，把
```swift
    finalCandidates.append(contentsOf: crossInterpretationSwapCandidates())
    return finalCandidates
```
改為
```swift
    finalCandidates.append(contentsOf: crossInterpretationSwapCandidates())
    // 英文節點：追加前綴補全候選（call → called、calls…），與既有候選去重。
    var seenCandidates = Set(finalCandidates.map { $0.keyArray.joined(separator: "-") + "\t" + $0.value })
    for completion in englishCompletionCandidates() {
      let signature = completion.keyArray.joined(separator: "-") + "\t" + completion.value
      guard seenCandidates.insert(signature).inserted else { continue }
      finalCandidates.append(completion)
    }
    return finalCandidates
```

2. 同檔 `consolidateNode`，在 `if applyCrossInterpretationSwapIfNeeded(` 之前加入：
```swift
    // 英文前綴補全：候選與節點皆為英文 key 但不同 → 以整詞替換節點。
    if applyEnglishCompletionIfNeeded(candidate: theCandidate) {
      if moveCursorAfterSelectingCandidate, respectCursorPushing {
        try? assembler.jumpCursorBySegment(to: .front)
      }
      return
    }
```

3. `InputHandler_HandleStates.swift` 的 `callCandidateState`，在 `guard let session = session else { return false }` 之後加入：
```swift
    // 字母緩衝區按 ↓：先入格為英文節點，再照舊開啟候選窗（英文前綴補全清單）。
    // 入格失敗（英文詞頻功能關閉）或緩衝區含非字母時不動，交由下方既有守門處理。
    _ = promoteLetterBufferForCandidateList(input: input)
```
`state` 是讀取 `session.state` 的計算屬性，入格後的 `notEmpty` 判斷會看到新狀態。

- [ ] **Step 6: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 146 tests（144＋IH707、IH708）全部通過，無 warning／error。若 `test_IH708` 找不到 `["ㄐㄧ"]` 的互換候選，先確認 `phoneticSwapCandidates(for: "ru")` 非空（測試詞庫有 ㄐㄧ），再回報。

- [ ] **Step 7: Commit**

```bash
git add Packages/vChewing_Typewriter
git commit -m "Typewriter // AutoCompletion: List English prefix completions on the down arrow and swap words in place.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 6: 文件

**Files:**
- Modify: `Docs-MixedInput-EnglishLexicon-UserGuide.md`（在第 10 節之後新增第 11 節）
- Modify: `algorithm.md`（「替代文字列（↑）」條目之後加入一條）

- [ ] **Step 1: 使用者指南新增第 11 節（附加在檔案末尾）**

```markdown

---

## 11. 自動完成與英文前綴補全

### 11.1 自動完成（深底小框）

到「行為設定」開啟「自動完成（Tab／→ 帶入建議的後綴）」（預設關閉）。開啟後，游標位於組字區尾端時，唯音會在提示列以深底色小框建議一筆剩餘後綴：

| 情境 | 例 | 小框內容 |
| --- | --- | --- |
| 正在打的字母 | `rup` | `rup▸ee`（rupee） |
| 已入格的英文詞 | `call` | `▸ed`（called） |
| 已入格的中文 | `我` | `▸再`（我再） |

- **帶入**：按 Tab 或 →。字母段接上後綴後仍留在緩衝區（之後的空白鍵照常判定中英）；英文詞就地換成整詞；中文補上剩餘讀音並鎖定整詞。帶入後若還有更長的建議會接續出現。
- **Tab 的行為改變**：自動完成開啟時，組字區內的 Tab 一律用來帶入建議，沒有建議會發出提示音，不再輪替候選；需要輪替候選請關閉自動完成，或改用 Ctrl+Command+[ ]。
- **來源**：英文依「你用過的詞（學習資料庫）> 使用者片語 > 內建詞頻表」；中文依「使用者片語 > 原廠詞庫」的更長詞。
- 游標不在尾端時不建議（此時顯示的是替代文字預覽）。

### 11.2 英文前綴補全清單（↓）

不論自動完成是否開啟，字母段按 ↓ 都會得到英文詞的前綴補全清單：

- 正在打的字母（如 `cal`）按 ↓：先以英文節點入格，再開候選窗；清單前段是既有的大小寫變體與中英互換候選，後段是前綴補全（call、called、calls…，最多 30 筆）。選到補全項時，該節點就地換成整詞。
- 已入格的英文詞按 ↓：同樣在既有候選之後追加補全項。
- 緩衝區含數字或符號（如 `call3`）時按 ↓ 維持原本行為（提示音）。

### 11.3 限制

- 只在「注音／英數混合輸入」開啟且非拼音、非磁帶、非逐字選字模式時提供。
- 補全清單需要「以內建英文詞頻表偵測英文詞」開啟（入格英文節點需要它）。
- 自動完成不會另外寫入學習資料；送出時的既有學習（英文詞使用計數、選字記憶）照常運作。
```

- [ ] **Step 2: `algorithm.md`**

在「替代文字列（↑）」條目之後加入：

```markdown
- **自動完成與英文前綴補全**（`AutoCompletionProvider.swift`＋`InputHandler_AutoCompletion.swift`＋
  `LMInstantiator_AutoCompletionExtension.swift`）：游標在組字區尾端時，依尾端內容（字母緩衝區／英文節點／
  中文節點）查一筆更長的詞——英文以 `keys(matchingPrefix:)` 走學習資料庫、使用者片語、詞頻表；中文以使用者
  片語前綴與原廠 trie 的嚴格超集查詢——純函式換算成剩餘後綴，tooltip 以 `.prompt` 配色呈現；Tab／→ 帶入
  （字母接上緩衝區、英文節點換整詞、中文 `insertKeys` 後釘選整詞）。字母段按 ↓ 先入格為英文節點，候選窗在既有
  候選後追加前綴補全，選取即以 B 的 plan／perform 機制換詞。偏好 `AutoCompletionEnabled` 預設關閉。
```

- [ ] **Step 3: Commit**

```bash
git add Docs-MixedInput-EnglishLexicon-UserGuide.md algorithm.md
git commit -m "Docs // AutoCompletion: Document auto-completion and English prefix completion.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 7: 全量驗證與實機檢查

**Files:** 無新增；只執行與檢查。

- [ ] **Step 1: 四個套件的完整測試**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 16、20、131 全部通過。

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 146 tests passed。

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 75 tests passed。

Run:
```bash
swift test --package-path Packages/vChewing_OtherIMEDataReader 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 12 tests passed（未動，確認無回歸）。

- [ ] **Step 2: 建置 App 並安裝**

Run:
```bash
swift package --allow-writing-to-package-directory bundle-apps -- --debug 2>&1 | tail -3
```
Expected: `✅ Done.`

Run:
```bash
ditto Build/Products/Debug/vChewing.app "$HOME/Library/Input Methods/vChewing.app" && (killall vChewing 2>/dev/null || true) && echo installed
```
Expected: `installed`；確認 `~/Library/Logs/DiagnosticReports/` 沒有新增 `vChewing-*.ips`。

- [ ] **Step 3: 實機檢查（由使用者在鍵盤前操作）**

「行為設定」開啟「自動完成」。任一文字框：

1. 打 `rup`：提示列深底色顯示 `rup▸ee`（或詞頻表首選的後綴）；按 Tab 緩衝區變成整詞；再按空白入格。
2. 打 `ji3`：小框顯示 `▸<字>`（如 `再`／`們`）；按 → 帶入整詞；繼續打字不改變。
3. 打 `cal` 按 ↓：候選窗前段是 cal／Cal／CAL，後段是 call、called…；選 called 後組字區為 `called`。
4. 關閉自動完成：`ji3` 後 Tab 恢復輪替候選；↓ 的補全清單仍可用。

- [ ] **Step 4: 最終 git 狀態**

Run:
```bash
git status --short && git log --oneline -10
```
Expected: 工作樹乾淨（`spec/` 內只剩未追蹤的 `.md`），commit 全在本機。**不執行 `git push`。**
