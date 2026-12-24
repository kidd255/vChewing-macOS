# 替代文字列（↑）實作計畫

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在注音／英數混合輸入模式下提供「替代文字列」：← → 移入段落時以 tooltip 預覽其他解讀、↑ 進入橫向候選窗選取、套用後就地替換並以結構化 token 記入使用者學習資料庫，之後同鍵序同前文直接套用。

**Architecture:** 雙層。被動層在 `.ofInputting` 狀態上加 tooltip 與目標段落粗底線；聚焦層為新狀態 `.ofAlternatives`，由既有田所候選窗橫向呈現。清單由純函式 `AlternativeListBuilder` 依原始鍵序枚舉；套用沿用跨解讀互換的 dropKey／insertKey／override 機制，字面解讀以執行期 gram 暫存；學習寫入 A 的 `interpretation_preference`，`interpretation` 欄改存 token。

**Tech Stack:** Swift 6.2 SPM；`vChewing_Shared`（狀態、偏好）、`vChewing_LangModelAssembly`（token API、字面暫存）、`vChewing_Typewriter`（清單、狀態機、套用、比對器）、`vChewing_MainAssembly4Darwin`（候選窗 delegate、標記文字、設定面板）；Swift Testing。

**Spec:** `docs/superpowers/specs/2026-09-20-alternative-text-list-design.md`

## Global Constraints

- 文件、註解、測試說明只能用 English 或 zh-Hant-TW（台灣用語）；程式碼內術語同。
- Commit 訊息格式 `模組 // 子模組: 變更.`，結尾 `Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>`（無論實作者是哪個模型都用這一行）。嚴禁 `git push`。嚴禁 `git add spec/` 或 `git add -A`。
- 只在 `mixedAlphanumericalEnabled`、原廠輸入法（`.vChewingFactory`）、非逐字選字、非磁帶、靜態注音排列（非拼音、`!composer.parser.isDynamic`）、組音區與混輸緩衝區皆空時提供替代文字列（spec §4.4）。
- 清單順序固定：注音文 → 拆分類（i 遞增）→ 字母＋調號 → 原始鍵 → 合併類（i 遞增）；以顯示值去重並移除等於目前顯示值者（spec §5.3、§5.5）。
- 解讀 token 字串：`phonetic`、`english`、`bopomofo`、`letters-tone`、`raw-keys`、`split:<i>`、`merge:<i>`（spec §7.1）。keyseq 為原始鍵序含聲調鍵字面（陰平為半形空白），小寫；合併類為英文 key＋音節鍵序。
- 所有釘選皆 `overrideType: .withSpecified, isExplicitlyOverridden: true, enforceRetokenization: false`（spec 決策 B-5）。
- 字面暫存 gram 分數 `-114`，讀音登記簿先進先出上限 64（spec §6.1）。
- 新偏好 `UserDef.kShowAlternativesOnCursorMove`（Bool，預設 `true`）；新 i18n 鍵 `Alternatives.tooltipPrefix`、`Alternatives.windowTitle`、`UserDef.kShowAlternativesOnCursorMove.shortTitle`、`.description`，翻譯不在本倉庫補。
- 目標段落標示：`.ofInputting` 與 `.ofAlternatives` 依 `IMEStateData.alternativeTarget?.segmentIndex` 使用 `AttrStrULStyle.thick`（不改動既有 `highlightAtSegment` 的語義；spec §4.1／§8 據此修正）。
- ↑（直排為 →，即 `isCursorClockRight`）在 `.ofInputting` 有非空替代清單時開啟替代文字列；無目標或清單為空時維持既有行為（開啟一般選字窗）。spec §4.3「清單為空 → 錯誤音」據此修正為「回退既有行為」。
- 學習寫入沿用 A 的守門（英文詞頻功能開啟、非磁帶、資料庫已開啟、非 `com.apple.SecurityAgent`）；字面類在英文詞頻功能關閉時仍可套用但不記錄。
- PrefMgr 相關測試必須在測試前後還原設定；測試不得寫死使用者資料路徑。
- 每個任務結束時，受影響套件的測試須全綠且無 `warning:` 行；MainAssembly 首次建置需解析遠端 lexicon plugin，可能耗時數分鐘。

## 檔案結構

| 檔案 | 責任 |
| --- | --- |
| `Packages/vChewing_Shared/Sources/Shared/Shared.swift` | `StateType.ofAlternatives` |
| `Packages/vChewing_Shared/Sources/Shared/Protocols/IMEStateProtocolAndData.swift` | `AlternativeTarget`、`IMEStateData.alternativeTarget/alternativeTokens`、旗標、工廠 |
| `Packages/vChewing_Shared/Sources/Shared/UserDef/UserDef.swift`、`Protocols/PrefMgrProtocol.swift`、`PrefMgr_Core.swift` | 新偏好 |
| `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_LearningDBExtension.swift` | token API 與 Bool 包裝 |
| `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_AlternativeLiteralsExtension.swift`（新） | 字面暫存 |
| `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/AlternativeListBuilder.swift`（新） | token 常數、`AlternativeItem`、純函式清單生成 |
| `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_Alternatives.swift`（新） | 目標決定、狀態生成、被動預覽、按鍵處理、套用、學習、比對器 |
| `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_HandleStates.swift`、`InputHandler_TriageInput.swift`、`InputHandler_CrossInterpretationSwap.swift` | 掛接點；把兩個 private 輔助函式改為 internal |
| `Packages/vChewing_Typewriter/Sources/Typewriter/Typewriter/Typewriter_MixedAlphanumerical.swift` | 打字時比對器掛接 |
| `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/IMEState.swift`、`IMEStateParsed4Darwin.swift`、`SessionController/InputSession_Delegates.swift`、`SessionController/InputSession_HandleStates.swift`、`Settings/...Behavior.swift` | Darwin 工廠、粗底線、候選窗 delegate、顯示分支、設定面板 |
| 測試 | `TypewriterTests/AlternativeListBuilderTests.swift`（新）、`TypewriterTests/InputHandlerTests_Cases6.swift`（新）、`LangModelAssemblyTests/LMLearningDBTests.swift`、`LangModelAssemblyTests/LMAlternativeLiteralsTests.swift`（新）、`MainAssembly4DarwinTests/MainAssemblyTests_Alternatives.swift`（新） |

既有事實（實作者需要但 brief 看不到的）：

- `.ofInputting` 的分診順序：`handleComposition` → `callCandidateState`（↑↓ 以 `isCursorClockLeft/Right` 觸發開啟選字窗）→ … → `triageByKeyCode`（`handleClockKey` 只在前者未攔截時才會到達）。因此 ↑ 的新行為掛在 `callCandidateState` 內。
- `assembler` 是 `HomaAssemblerCompat` 包裝：`overrideCandidate(_:at:overrideType:isExplicitlyOverridden:enforceRetokenization:) -> Bool`、`insertKey(_:) throws`、`dropKey(direction:) throws`、`actualKeys: [String]`、`assembledSentence: [Homa.GramInPath]`、`cursor`、`length`。
- 英文節點是單一 key（全小寫字母），`isEnglishSingleNodeKey(_:)` 判定；`insertEnglishSegmentIntoAssembler(_:)` 會登記執行期 gram、插入小寫 key 並套 POM。
- `reverseMapReadingToKeys(_:)` 把讀音（含調號）還原為大千等靜態排列的鍵位字串（調號還原為數字鍵；陰平無調號不含空白）；動態排列與拼音回傳 nil。
- 測試詞庫（`LMATestsData.textMapTestCoreLMData`）的單音節讀音只有：ㄕㄨˋ ㄕㄨㄟˇ ㄓ ㄓㄨㄥ ㄉㄢˋ ㄉㄜ˙ ㄉㄧㄝˊ ㄉㄨㄥ ㄈㄥ ㄈㄤ ㄍㄠ ㄍㄨㄥ ㄍㄨㄛˇ ㄏㄢˋ ㄏㄜˊ ㄏㄜˋ ㄏㄜ˙ ㄏㄨ ㄏㄨˊ ㄏㄨㄛ ㄏㄨㄛˊ ㄏㄨㄛˋ ㄏㄨㄛ˙ ㄧˋ ㄧㄡ ㄐㄧ ㄐㄧˋ ㄎㄥ ㄎㄜ ㄌㄧㄡˊ ㄌㄩˇ ㄇㄧˋ ㄋㄥˊ ㄋㄧㄢˊ ㄑㄧˋ ㄊㄝ ㄨㄟ ㄨㄟˊ ㄩㄢˊ ㄒㄧㄣ。整合測試一律用這些讀音（大千：ㄐㄧˋ＝`ru4`、ㄧˋ＝`u4`、ㄕㄨˋ＝`gj4`、ㄉㄨㄥ＝`2j/`＋空白、ㄑㄧˋ＝`fu4`），並以「與 `unigramsFor` 首選一致」的結構化斷言取代寫死漢字。
- `hasUnigramsForFast([讀音])` 對所有合法注音讀音回 true（`lmPlainBopomofo` 含全部讀音），所以「較短音節有字」要用 `isRealSyllableReading(_:)` 一併判定。

---

### Task 1: Shared 狀態、偏好與各處 exhaustive switch

**Files:**
- Modify: `Packages/vChewing_Shared/Sources/Shared/Shared.swift:56-62`
- Modify: `Packages/vChewing_Shared/Sources/Shared/Protocols/IMEStateProtocolAndData.swift`
- Modify: `Packages/vChewing_Shared/Sources/Shared/UserDef/UserDef.swift:54,467,736`
- Modify: `Packages/vChewing_Shared/Sources/Shared/Protocols/PrefMgrProtocol.swift:90`
- Modify: `Packages/vChewing_Shared/Sources/Shared/PrefMgr_Core.swift:334-337`
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/IMEState.swift:88-101`
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/SessionController/InputSession_HandleStates.swift:20-27`
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/Session/SessionCoreProtocol.swift:117-119`
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_TriageInput.swift:153-157`
- Modify: `docs/superpowers/specs/2026-09-20-alternative-text-list-design.md`（§4.1、§4.2、§4.3、§8 依 Global Constraints 修正兩句）
- Test: `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases6.swift`（新）

**Interfaces:**
- Produces:
  - `Shared.StateType.ofAlternatives`
  - `public struct AlternativeTarget: Equatable, Hashable, Sendable { keyOffset: Int; keyCount: Int; segmentIndex: Int }`
  - `IMEStateData.alternativeTarget: AlternativeTarget?`、`IMEStateData.alternativeTokens: [String]`
  - `IMEStateProtocol.ofAlternatives(candidates:displayTextSegments:cursor:target:)`（Shared 基線＋Darwin 覆寫）
  - `IMEStateProtocol.hasComposition`／`isCandidateContainer` 涵蓋 `.ofAlternatives`
  - `UserDef.kShowAlternativesOnCursorMove`、`PrefMgrProtocol.showAlternativesOnCursorMove`

- [ ] **Step 1: 寫失敗的測試**

建立 `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases6.swift`：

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

// MARK: - 替代文字列（↑）

extension InputHandlerTests {
  static let dataArrowUp = KBEvent.KeyEventData(
    chars: KBEvent.SpecialKey.upArrow.unicodeScalar.description,
    keyCode: KeyCode.kUpArrow.rawValue
  )
  static let dataEscape = KBEvent.KeyEventData(
    chars: "\u{1B}",
    keyCode: KeyCode.kEscape.rawValue
  )

  /// 開啟混輸與英文詞頻功能、使用記憶體學習資料庫；回傳還原 closure。
  func prepareAlternativesEnvironment() -> () -> () {
    guard let testHandler else { return {} }
    let originalMixed = testHandler.prefs.mixedAlphanumericalEnabled
    let originalLexicon = testHandler.prefs.englishLexiconDetectionEnabled
    let originalPreview = testHandler.prefs.showAlternativesOnCursorMove
    let originalPOM = testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel
    testHandler.prefs.mixedAlphanumericalEnabled = true
    testHandler.prefs.englishLexiconDetectionEnabled = true
    testHandler.prefs.showAlternativesOnCursorMove = true
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = false
    testHandler.composer.ensureParser(arrange: .ofDachen)
    testHandler.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
    LMAssembly.LMInstantiator.loadEnglishWordsData()
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    testHandler.currentLM.setOptions { $0.isEnglishWordsEnabled = true }
    return {
      testHandler.prefs.mixedAlphanumericalEnabled = originalMixed
      testHandler.prefs.englishLexiconDetectionEnabled = originalLexicon
      testHandler.prefs.showAlternativesOnCursorMove = originalPreview
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = originalPOM
      LMAssembly.LMInstantiator.closeLearningDatabase()
      LMAssembly.LMInstantiator.clearAlternativeLiterals()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }
  }

  // MARK: A) 狀態與偏好基礎

  @Test
  func test_IH601_AlternativesStateFlagsAndPreferenceDefault() throws {
    guard let testHandler else {
      Issue.record("Test handler is nil.")
      return
    }
    let target = AlternativeTarget(keyOffset: 0, keyCount: 1, segmentIndex: 0)
    var state = IMEState.ofAlternatives(
      candidates: [(["ㄕㄨˋ"], "ㄕㄨˋ"), (["ㄕㄨˋ"], "gj4")],
      displayTextSegments: ["數"],
      cursor: 0,
      target: target
    )
    state.data.alternativeTokens = ["bopomofo", "raw-keys"]
    #expect(state.type == .ofAlternatives)
    #expect(state.isCandidateContainer)
    #expect(state.hasComposition)
    #expect(state.data.alternativeTarget == target)
    #expect(state.data.alternativeTokens.count == 2)
    #expect(state.candidates.count == 2)
    // 空清單不算候選容器。
    let empty = IMEState.ofAlternatives(
      candidates: [], displayTextSegments: ["數"], cursor: 0, target: target
    )
    #expect(!empty.isCandidateContainer)
    // 偏好預設值為 true。
    UserDef.resetAll()
    #expect(testHandler.prefs.showAlternativesOnCursorMove == true)
    #expect(UserDef.kShowAlternativesOnCursorMove.metaData?.shortTitle.contains("kShowAlternativesOnCursorMove") == true)
  }
}
```

注意：`prepareAlternativesEnvironment()` 用到的 `clearAlternativeLiterals()` 在 Task 2 才存在；本任務先把該行連同其上一行的註解**暫時省略**（Task 2 再補回），否則無法編譯。`metaData` 若在 `UserDef` 中名稱不同（例如 `metaData` 為 computed property 回傳 `UserDef.MetaData?`），以 `grep -n "metaData" Packages/vChewing_Shared/Sources/Shared/UserDef/UserDef.swift` 確認後改用正確名稱。

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter --filter test_IH601 2>&1 | tail -15
```
Expected: 編譯錯誤 —— `AlternativeTarget`、`ofAlternatives`、`showAlternativesOnCursorMove` 不存在。

- [ ] **Step 3: `Shared.swift` 新增狀態**

在 `case ofMarking = "Marking"` 之後加入：

```swift
  /// **替代文字狀態 .ofAlternatives**: 注音／英數混合輸入模式下，使用者以 ↑ 開啟
  /// 「游標後方段落的其他解讀」清單（注音文、字母前綴＋較短音節的字、字母＋調號、原始鍵、
  /// 跨段合併）並選取套用。以田所候選窗橫向呈現。
  case ofAlternatives = "Alternatives"
```

- [ ] **Step 4: `IMEStateProtocolAndData.swift`**

1. 在 `public protocol IMEStateProtocol {` 之前加入：

```swift
// MARK: - AlternativeTarget

/// 替代文字列的目標段落（key 座標）。`keyCount` 為 1；跨段合併類（前一英文節點＋本音節）為 2，
/// 此時 `keyOffset` 指英文節點起點。`segmentIndex` 對應 `displayTextSegments`，供粗底線標示。
public struct AlternativeTarget: Equatable, Hashable, Sendable {
  public init(keyOffset: Int, keyCount: Int, segmentIndex: Int) {
    self.keyOffset = keyOffset
    self.keyCount = keyCount
    self.segmentIndex = segmentIndex
  }

  public var keyOffset: Int
  public var keyCount: Int
  public var segmentIndex: Int
}
```

2. 在 `ofCandidates(...)` 工廠之後加入：

```swift
  public static func ofAlternatives(
    candidates: [CandidateInState],
    displayTextSegments: [String],
    cursor: Int,
    target: AlternativeTarget
  )
    -> Self {
    var result = Self(.init(), type: .ofAlternatives)
    result.data.displayTextSegments = displayTextSegments
    result.data.cursor = cursor
    result.data.marker = cursor
    result.data.candidates = candidates
    result.data.alternativeTarget = target
    return result
  }
```

3. `hasComposition` 改為：

```swift
  public var hasComposition: Bool {
    switch type {
    case .ofAlternatives, .ofCandidates, .ofInputting, .ofMarking: return true
    default: return false
    }
  }
```

4. `isCandidateContainer` 改為：

```swift
  public var isCandidateContainer: Bool {
    switch type {
    case .ofSymbolTable: return !node.members.isEmpty
    case .ofAlternatives, .ofAssociates, .ofCandidates, .ofInputting: return !candidates.isEmpty
    default: return false
    }
  }
```

5. `IMEStateData` 在 `public var rawDisplayTextSegments: [String]?` 之後加入：

```swift
  /// 替代文字列的目標段落；`.ofInputting`（被動預覽）與 `.ofAlternatives` 皆可帶。
  public var alternativeTarget: AlternativeTarget?
  /// 與 `candidates` 一一對應的解讀 token（僅 `.ofAlternatives` 使用）。
  public var alternativeTokens: [String] = []
```

- [ ] **Step 5: 偏好**

`UserDef.swift`：

1. 在 `case kEnglishLexiconDetectionEnabled = "EnglishLexiconDetectionEnabled"` 之後加入：
```swift
  case kShowAlternativesOnCursorMove = "ShowAlternativesOnCursorMove"
```
2. 在預設值 switch 的 `case .kEnglishLexiconDetectionEnabled: return .bool(true)` 之後加入：
```swift
    case .kShowAlternativesOnCursorMove: return .bool(true)
```
3. 在 metadata switch 的 `.kEnglishLexiconDetectionEnabled` 分支之後加入：
```swift
    case .kShowAlternativesOnCursorMove: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kShowAlternativesOnCursorMove.shortTitle",
        description: "i18n:UserDef.kShowAlternativesOnCursorMove.description"
      )
```

`PrefMgrProtocol.swift` 在 `var englishLexiconDetectionEnabled: Bool { get set }` 之後加入：
```swift
  var showAlternativesOnCursorMove: Bool { get set }
```

`PrefMgr_Core.swift` 在 `englishLexiconDetectionEnabled` 屬性之後加入：
```swift
  @AppProperty(userDef: .kShowAlternativesOnCursorMove)
  public var showAlternativesOnCursorMove: Bool
```

- [ ] **Step 6: Darwin 覆寫與各處 switch**

`Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/IMEState.swift` 在 `ofCandidates` 覆寫之後加入：

```swift
  public static func ofAlternatives(
    candidates: [CandidateInState],
    displayTextSegments: [String],
    cursor: Int,
    target: AlternativeTarget
  )
    -> IMEState {
    var newDisplayTextSegments = displayTextSegments
    IMEStateParsed4Darwin.hardenVerticalPunctuationsIfNeeded(&newDisplayTextSegments)
    var result = IMEState(displayTextSegments: newDisplayTextSegments, cursor: cursor)
    result.type = .ofAlternatives
    result.data.candidates = candidates
    result.data.alternativeTarget = target
    return result
  }
```

`InputSession_HandleStates.swift` 的 `updateCompositionBufferDisplay`：
```swift
    case .ofAlternatives, .ofAssociates, .ofCandidates, .ofSymbolTable: true
```

`SessionCoreProtocol.swift` 的 `switchState`：
```swift
    case .ofAlternatives, .ofAssociates, .ofCandidates, .ofSymbolTable:
      showTooltip(nil)
```

`InputHandler_TriageInput.swift` 的 `triageByState`：把
```swift
    case .ofAssociates, .ofCandidates, .ofSymbolTable:
```
改為
```swift
    case .ofAlternatives, .ofAssociates, .ofCandidates, .ofSymbolTable:
```
（Task 4 會再把 `.ofAlternatives` 拆成獨立分支。）

- [ ] **Step 7: 修正 spec 兩處措辭**

`docs/superpowers/specs/2026-09-20-alternative-text-list-design.md`：
1. §4.1 工廠說明中的「與 `highlightAtSegment = target.segmentIndex`」刪除；§4.2 第 3 點的「`highlightAtSegment = target.segmentIndex`；」刪除；§8 第二項改為「`IMEStateParsed4Darwin`：組裝標記文字時，`alternativeTarget?.segmentIndex` 指定的段落使用 `AttrStrULStyle.thick`，其餘 `.single`；`.ofInputting` 與 `.ofAlternatives` 皆適用。」
2. §4.3「清單為空 → `errorCallback("ALT-EMPTY")`」改為「無目標或清單為空 → 維持既有行為（`callCandidateState` 開啟一般選字窗）」。

- [ ] **Step 8: 執行測試確認通過並建置 MainAssembly**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: `Test run with 115 tests` 通過（114＋IH601），無 warning／error。

Run:
```bash
swift build --package-path Packages/vChewing_MainAssembly4Darwin 2>&1 | grep -E "warning:|error:|Build complete"
```
Expected: `Build complete!`，無 warning／error。

- [ ] **Step 9: Commit**

```bash
git add Packages/vChewing_Shared Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/IMEState.swift Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/SessionController/InputSession_HandleStates.swift Packages/vChewing_Typewriter docs/superpowers/specs/2026-09-20-alternative-text-list-design.md
git commit -m "Shared, Typewriter, MainAssembly // Alternatives: Add the alternatives state, target data and preview preference.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 2: LMAssembly — 解讀 token API 與字面暫存

**Files:**
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_LearningDBExtension.swift:176-206`
- Create: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_AlternativeLiteralsExtension.swift`
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator.swift:213-220,749`
- Modify: `Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator_EnglishWordsExtension.swift:49-53`
- Test: `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMLearningDBTests.swift`
- Test: `Packages/vChewing_LangModelAssembly/Tests/LangModelAssemblyTests/LMAlternativeLiteralsTests.swift`（新）

**Interfaces:**
- Consumes: A 的 `UserLearningDatabase.bumpInterpretation`／`interpretations(keyseq:context:scope:)`、`Self.learningDB`、`Self.learningScopes(for:)`、`Self.interpretationTokenEnglish`／`Phonetic`、`LMCoreEX.temporaryMap`、`mtxRuntimeEnglishGeneration`。
- Produces（皆 `LMAssembly.LMInstantiator`）：
  - `public func memorizeInterpretationToken(keyseq: String, context: String, token: String)`
  - `public func fetchInterpretationToken(keyseq: String, context: String) -> String?`
  - 既有 `memorizeInterpretationPreference(keyseq:context:prefersEnglish:)` 與 `fetchInterpretationPreference(keyseq:context:) -> Bool?` 改為包裝（後者對非 english／phonetic token 回 nil）
  - `@discardableResult public func registerAlternativeLiteral(reading: String, value: String) -> Bool`
  - `public static func clearAlternativeLiterals()`
  - `static let alternativeLiteralScore: Double = -114`、`static let alternativeLiteralCapacity = 64`
  - `func supplyAlternativeLiteralUnigrams(keyArray: [String]) -> [Homa.Gram]`（internal，於 `unigramsFor` 匯流）

- [ ] **Step 1: 寫失敗的測試**

在 `LMLearningDBTests.swift` 的 struct 內追加：

```swift
  // MARK: - 解讀 token（替代文字列）

  @Test
  func testInterpretationToken_RoundTripAndScopePriority() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions {
      $0.isEnglishWordsEnabled = true
      $0.currentAppScope = "com.example.app"
    }
    instance.memorizeInterpretationToken(keyseq: "JI3", context: "我", token: "letters-tone")
    #expect(instance.fetchInterpretationToken(keyseq: "ji3", context: "我") == "letters-tone")
    // 嚴格上下文。
    #expect(instance.fetchInterpretationToken(keyseq: "ji3", context: "你") == nil)
    // 同範圍計數高者勝：再記兩次 raw-keys。
    instance.memorizeInterpretationToken(keyseq: "ji3", context: "我", token: "raw-keys")
    instance.memorizeInterpretationToken(keyseq: "ji3", context: "我", token: "raw-keys")
    #expect(instance.fetchInterpretationToken(keyseq: "ji3", context: "我") == "raw-keys")
    // 全域另有紀錄時，目前 app 範圍優先。
    let global = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    global.memorizeInterpretationToken(keyseq: "su3", context: "", token: "bopomofo")
    #expect(instance.fetchInterpretationToken(keyseq: "su3", context: "") == "bopomofo")
    instance.memorizeInterpretationToken(keyseq: "su3", context: "", token: "split:1")
    #expect(instance.fetchInterpretationToken(keyseq: "su3", context: "") == "split:1")
    #expect(global.fetchInterpretationToken(keyseq: "su3", context: "") == "bopomofo")
    // 空 keyseq、空 token 忽略；功能關閉時 nil。
    instance.memorizeInterpretationToken(keyseq: "", context: "", token: "bopomofo")
    instance.memorizeInterpretationToken(keyseq: "x", context: "", token: "")
    #expect(instance.fetchInterpretationToken(keyseq: "x", context: "") == nil)
    let disabled = LMAssembly.LMInstantiator()
    #expect(disabled.fetchInterpretationToken(keyseq: "ji3", context: "我") == nil)
  }

  @Test
  func testInterpretationPreference_BoolWrapperMapsTokens() throws {
    LMAssembly.LMInstantiator.useInMemoryLearningDatabase()
    defer { LMAssembly.LMInstantiator.closeLearningDatabase() }
    let instance = LMAssembly.LMInstantiator().setOptions { $0.isEnglishWordsEnabled = true }
    instance.memorizeInterpretationPreference(keyseq: "ai", context: "我", prefersEnglish: true)
    #expect(instance.fetchInterpretationToken(keyseq: "ai", context: "我") == "english")
    #expect(instance.fetchInterpretationPreference(keyseq: "ai", context: "我") == true)
    instance.memorizeInterpretationPreference(keyseq: "wu", context: "", prefersEnglish: false)
    #expect(instance.fetchInterpretationPreference(keyseq: "wu", context: "") == false)
    // 非 A 的 token 對 Bool 版一律 nil（不影響空白鍵的中英判定）。
    instance.memorizeInterpretationToken(keyseq: "ji3", context: "", token: "letters-tone")
    #expect(instance.fetchInterpretationPreference(keyseq: "ji3", context: "") == nil)
    #expect(instance.fetchInterpretationPreference(keyseq: "zzz", context: "") == nil)
  }
```

建立 `LMAlternativeLiteralsTests.swift`：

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

// MARK: - 替代文字列的字面暫存

@Suite(.serialized)
struct LMAlternativeLiteralsTests {
  init() {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(textMapData: LMATestsData.textMapTestCoreLMData)
    LMAssembly.LMInstantiator.clearAlternativeLiterals()
  }

  @Test
  func testRegisterLiteral_AppearsLastWithLowScoreAndIsIdempotent() throws {
    defer { LMAssembly.LMInstantiator.clearAlternativeLiterals() }
    let instance = LMAssembly.LMInstantiator(isCHS: false)
    let before = instance.unigramsFor(keyArray: ["ㄕㄨˋ"])
    #expect(!before.isEmpty)
    #expect(!before.map(\.current).contains("gjˋ"))
    #expect(instance.registerAlternativeLiteral(reading: "ㄕㄨˋ", value: "gjˋ"))
    #expect(instance.registerAlternativeLiteral(reading: "ㄕㄨˋ", value: "gjˋ")) // 重複登記不重複。
    #expect(instance.registerAlternativeLiteral(reading: "ㄕㄨˋ", value: "ㄕㄨˋ"))
    let after = instance.unigramsFor(keyArray: ["ㄕㄨˋ"])
    #expect(after.count == before.count + 2)
    #expect(after.last?.current == "ㄕㄨˋ" || after.last?.current == "gjˋ")
    #expect(after.filter { $0.current == "gjˋ" }.count == 1)
    #expect(after.first { $0.current == "gjˋ" }?.probability == LMAssembly.LMInstantiator.alternativeLiteralScore)
    // 一般候選仍在最前面。
    #expect(after.first?.current == before.first?.current)
    // 空字串與磁帶模式拒絕。
    #expect(!instance.registerAlternativeLiteral(reading: "", value: "x"))
    #expect(!instance.registerAlternativeLiteral(reading: "ㄕㄨˋ", value: ""))
    let cassette = LMAssembly.LMInstantiator(isCHS: false).setOptions { $0.isCassetteEnabled = true }
    #expect(!cassette.registerAlternativeLiteral(reading: "ㄕㄨˋ", value: "y"))
  }

  @Test
  func testRegisterLiteral_EvictsOldestReadingBeyondCapacity() throws {
    defer { LMAssembly.LMInstantiator.clearAlternativeLiterals() }
    let instance = LMAssembly.LMInstantiator(isCHS: false)
    #expect(instance.registerAlternativeLiteral(reading: "ㄕㄨˋ", value: "gjˋ"))
    for index in 0 ..< LMAssembly.LMInstantiator.alternativeLiteralCapacity {
      #expect(instance.registerAlternativeLiteral(reading: "_alt\(index)", value: "v\(index)"))
    }
    // 最早的讀音（ㄕㄨˋ）已被驅逐；最新的仍在。
    #expect(!instance.unigramsFor(keyArray: ["ㄕㄨˋ"]).map(\.current).contains("gjˋ"))
    #expect(instance.supplyAlternativeLiteralUnigrams(keyArray: ["_alt63"]).map(\.current) == ["v63"])
    #expect(instance.supplyAlternativeLiteralUnigrams(keyArray: ["_alt0"]).map(\.current) == ["v0"])
    LMAssembly.LMInstantiator.clearAlternativeLiterals()
    #expect(instance.supplyAlternativeLiteralUnigrams(keyArray: ["_alt63"]).isEmpty)
  }
}
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly --filter "LMLearningDBTests|LMAlternativeLiteralsTests" 2>&1 | tail -15
```
Expected: 編譯錯誤，`memorizeInterpretationToken`、`registerAlternativeLiteral` 不存在。若 `import LMAssemblyMaterials4Tests` 的模組名稱不符，比照 `LMInstantiatorTests.swift` 取得 `LMATestsData` 的 import 寫法。

- [ ] **Step 3: token API（`LMInstantiator_LearningDBExtension.swift`）**

把既有的 `memorizeInterpretationPreference(keyseq:context:prefersEnglish:)` 與 `fetchInterpretationPreference(keyseq:context:)` 兩個函式整段替換為：

```swift
  /// 記住使用者對「鍵序＋上下文」的解讀 token（替代文字列套用時呼叫；A 的 english／phonetic 為其中兩種）。
  /// 寫入全域與目前 app 範圍各一筆，計數 +1。
  public func memorizeInterpretationToken(keyseq: String, context: String, token: String) {
    guard config.isEnglishWordsEnabled, !config.isCassetteEnabled, let db = Self.learningDB else { return }
    let normalizedKeyseq = keyseq.lowercased()
    guard !normalizedKeyseq.isEmpty, !token.isEmpty else { return }
    let now = Date().timeIntervalSince1970
    db.bumpInterpretation(
      keyseq: normalizedKeyseq,
      context: context,
      interpretation: token,
      scopes: Self.learningScopes(for: config.currentAppScope),
      now: now
    )
    db.performMaintenanceIfDue(now: now)
  }

  /// 查詢「鍵序＋上下文」計數最高的解讀 token。嚴格上下文：只比對完全相同的 `context`。
  /// 先取目前 app 範圍，無則全域，無則 nil；功能關閉時一律 nil。
  public func fetchInterpretationToken(keyseq: String, context: String) -> String? {
    guard config.isEnglishWordsEnabled, let db = Self.learningDB else { return nil }
    let normalizedKeyseq = keyseq.lowercased()
    guard !normalizedKeyseq.isEmpty else { return nil }
    for scope in Self.learningScopes(for: config.currentAppScope).reversed() {
      guard let best = db.interpretations(keyseq: normalizedKeyseq, context: context, scope: scope).first
      else { continue }
      return best.interpretation
    }
    return nil
  }

  /// 記住「英文／注音」二元解讀偏好（候選窗手動互換時呼叫）。等同以 english／phonetic token 呼叫
  /// `memorizeInterpretationToken`。
  public func memorizeInterpretationPreference(keyseq: String, context: String, prefersEnglish: Bool) {
    memorizeInterpretationToken(
      keyseq: keyseq,
      context: context,
      token: prefersEnglish ? Self.interpretationTokenEnglish : Self.interpretationTokenPhonetic
    )
  }

  /// 查詢二元解讀偏好：english → true、phonetic → false；其他 token（替代文字列的字面、拆分、合併）
  /// 與查無紀錄皆為 nil，讓空白鍵的中英判定沿用啟發式。
  public func fetchInterpretationPreference(keyseq: String, context: String) -> Bool? {
    switch fetchInterpretationToken(keyseq: keyseq, context: context) {
    case Self.interpretationTokenEnglish?: return true
    case Self.interpretationTokenPhonetic?: return false
    default: return nil
    }
  }
```

修正檔案內原有的「圔」錯字（若有）為「圍」。

- [ ] **Step 4: 字面暫存（新檔 `LMInstantiator_AlternativeLiteralsExtension.swift`）**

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

// MARK: - 替代文字列的字面解讀暫存（注音文、字母＋調號、原始鍵）

/// 字面解讀以執行期 gram 暫存：keyArray 為該音節的讀音 key、value 為字面字串。
/// 分數極低（-114），只有被明確釘選時才會呈現，不參與自動組句；候選窗可列出並切回。
extension LMAssembly.LMInstantiator {
  // MARK: Public

  /// 登記一筆字面解讀。同讀音可累積多個字面；讀音登記簿先進先出、上限 `alternativeLiteralCapacity`。
  /// - Returns: 磁帶模式、空讀音或空字面時 false。
  @discardableResult
  public func registerAlternativeLiteral(reading: String, value: String) -> Bool {
    guard !config.isCassetteEnabled, !reading.isEmpty, !value.isEmpty else { return false }
    var grams = Self.lmAlternativeLiterals.temporaryMap[reading] ?? []
    if !grams.contains(where: { $0.current == value }) {
      grams.append(Homa.Gram(keyArray: [reading], value: value, score: Self.alternativeLiteralScore))
      Self.lmAlternativeLiterals.temporaryMap[reading] = grams
    }
    if !Self.alternativeLiteralRegistry.contains(reading) {
      Self.alternativeLiteralRegistry.append(reading)
      while Self.alternativeLiteralRegistry.count > Self.alternativeLiteralCapacity {
        let evicted = Self.alternativeLiteralRegistry.removeFirst()
        Self.lmAlternativeLiterals.temporaryMap.removeValue(forKey: evicted)
      }
    }
    // 沿用英文執行期資料的世代計數器，使所有 LMI 副本的 LRU 快取失效。
    Self.mtxRuntimeEnglishGeneration.value &+= 1
    return true
  }

  /// 清空全部字面暫存（單元測試、原廠辭典重載時使用）。
  public static func clearAlternativeLiterals() {
    lmAlternativeLiterals.temporaryMap.removeAll(keepingCapacity: false)
    alternativeLiteralRegistry.removeAll()
    mtxRuntimeEnglishGeneration.value &+= 1
  }

  public static let alternativeLiteralScore: Double = -114
  public static let alternativeLiteralCapacity = 64

  // MARK: Internal

  static var lmAlternativeLiterals = LMCoreEX(
    reverse: false,
    consolidate: false,
    defaultScore: { _ in LMAssembly.LMInstantiator.alternativeLiteralScore },
    forceDefaultScore: false
  )

  /// 讀音登記簿（先進先出修剪用）。
  static var alternativeLiteralRegistry: [String] = []

  /// 供 `unigramsFor` 匯流：該讀音的字面 gram（追加在一般候選之後）。
  func supplyAlternativeLiteralUnigrams(keyArray: [String]) -> [Homa.Gram] {
    guard !config.isCassetteEnabled, keyArray.count == 1, let key = keyArray.first else { return [] }
    return Self.lmAlternativeLiterals.temporaryMap[key] ?? []
  }
}
```

若 `LMCoreEX` 的 `temporaryMap` 對本模組不可見（編譯錯誤 inaccessible），比照 `LMInstantiator_EnglishWordsExtension.swift` 第 74 行的用法確認存取層級後回報，不要自行改 `lmCoreEX.swift` 的存取層級以外的內容。

- [ ] **Step 5: 匯流與重設**

`LMInstantiator.swift`：在 `rawAllUnigrams += supplyEnglishWordUnigrams(keyArray: flatKeyArray)` 之後加入：

```swift
      // 替代文字列的字面解讀（分數極低，只在被釘選時呈現）。
      rawAllUnigrams += supplyAlternativeLiteralUnigrams(keyArray: flatKeyArray)
```

`resetSharedResources` 在 `closeLearningDatabase()` 之後加入：
```swift
      clearAlternativeLiterals()
```

`LMInstantiator_EnglishWordsExtension.swift` 的 `disconnectEnglishWordsData()` 內、`runtimeEnglishWordKeyRegistry.removeAll()` 之後加入：
```swift
    clearAlternativeLiterals()
```

- [ ] **Step 6: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: `16`、`20`、`129`（125＋4）全部通過，無 warning／error。若 `unigramsFor` 對字面 gram 的排序不是「最後」（例如 consolidate 改變順序），以測試輸出回報，不要改 `unigramsFor` 的排序邏輯。

- [ ] **Step 7: Commit**

```bash
git add Packages/vChewing_LangModelAssembly
git commit -m "LMAssembly // LearningDB, Alternatives: Add interpretation token API and literal alternative grams.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 3: `AlternativeListBuilder` 純函式清單生成

**Files:**
- Create: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/AlternativeListBuilder.swift`
- Test: `Packages/vChewing_Typewriter/Tests/TypewriterTests/AlternativeListBuilderTests.swift`（新）

**Interfaces:**
- Produces：
  - `public enum AlternativeToken`：常數 `phonetic`、`english`、`bopomofo`、`lettersTone`、`rawKeys`；`static func split(_ prefixLength: Int) -> String`、`merge(_ tailLength: Int) -> String`、`splitLength(of:) -> Int?`、`mergeLength(of:) -> Int?`
  - `public struct AlternativeItem: Equatable { var display: String; var token: String }`
  - `public struct AlternativeListBuilder` 以四個閉包注入：`readingForKeys: (String) -> String?`（字母鍵序 → 不含調號的注音符號串；不可發音或破壞性覆寫時 nil）、`hasEntry: (String) -> Bool`、`topValue: (String) -> String?`、`toneMark: (Character) -> String?`（聲調鍵 → ˊˇˋ˙；陰平空白 → nil）；方法 `chineseAlternatives(keys:toneKey:reading:currentDisplay:) -> [AlternativeItem]`、`mergeAlternatives(letters:keys:toneKey:maxTail:) -> [AlternativeItem]`、`static func dedupe(_:excluding:) -> [AlternativeItem]`

- [ ] **Step 1: 寫失敗的測試**

建立 `AlternativeListBuilderTests.swift`（以大千鍵位的迷你對照表模擬 Tekkon 與詞庫，直接驗證參考規格 §10 的 #42～#45）：

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Testing

@testable import Typewriter

// MARK: - 替代文字列清單生成（純函式）

struct AlternativeListBuilderTests {
  /// 大千排列的迷你鍵位表（只含測試需要的鍵）。
  static let dachen: [Character: String] = [
    "j": "ㄨ", "i": "ㄛ", "s": "ㄋ", "u": "ㄧ", "r": "ㄐ", "p": "ㄣ", "l": "ㄠ",
    "c": "ㄏ", "a": "ㄇ", "w": "ㄊ", "q": "ㄆ", "e": "ㄍ", "g": "ㄕ",
  ]
  static let toneMarks: [Character: String] = ["6": "ˊ", "3": "ˇ", "4": "ˋ", "7": "˙"]
  /// 迷你詞庫：讀音 → 首選字。
  static let lexicon: [String: String] = [
    "ㄨㄛˇ": "我", "ㄛˇ": "嚄", "ㄋㄧˇ": "你", "ㄧˇ": "以", "ㄐㄧㄣ": "今", "ㄧㄣ": "陰", "ㄣ": "恩",
    "ㄋㄧㄠˇ": "鳥", "ㄏㄨㄛˇ": "火", "ㄊㄧ": "梯", "ㄆㄧ": "批",
  ]
  static let phonabetOrder: [Character: Int] = {
    var result: [Character: Int] = [:]
    for (index, ch) in "ㄅㄆㄇㄈㄉㄊㄋㄌㄍㄎㄏㄐㄑㄒㄓㄔㄕㄖㄗㄘㄙ".enumerated() { result[ch] = index }
    for ch in "ㄧㄨㄩ" { result[ch] = 100 }
    for ch in "ㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦ" { result[ch] = 200 }
    return result
  }()

  /// 模擬 Tekkon 槽位制：聲母、介音、韻母各一槽，同槽重複即破壞性覆寫（回 nil），輸出依聲介韻排序。
  static func readingForKeys(_ keys: String) -> String? {
    var consonant: Character?
    var semivowel: Character?
    var vowel: Character?
    for key in keys {
      guard let symbol = dachen[key]?.first, let rank = phonabetOrder[symbol] else { return nil }
      switch rank {
      case 0 ..< 100:
        guard consonant == nil else { return nil }
        consonant = symbol
      case 100:
        guard semivowel == nil else { return nil }
        semivowel = symbol
      default:
        guard vowel == nil else { return nil }
        vowel = symbol
      }
    }
    let result = [consonant, semivowel, vowel].compactMap { $0 }.map(String.init).joined()
    return result.isEmpty ? nil : result
  }

  static func makeBuilder() -> AlternativeListBuilder {
    .init(
      readingForKeys: readingForKeys,
      hasEntry: { lexicon[$0] != nil },
      topValue: { lexicon[$0] },
      toneMark: { toneMarks[$0] }
    )
  }

  @Test
  func test_Spec42_ji3_ListsFourInterpretations() {
    let items = Self.makeBuilder().chineseAlternatives(
      keys: "ji", toneKey: "3", reading: "ㄨㄛˇ", currentDisplay: "我"
    )
    #expect(items.map(\.display) == ["ㄨㄛˇ", "j嚄", "jiˇ", "ji3"])
    #expect(items.map(\.token) == ["bopomofo", "split:1", "letters-tone", "raw-keys"])
  }

  @Test
  func test_Spec43_su3_ListsFourInterpretations() {
    let items = Self.makeBuilder().chineseAlternatives(
      keys: "su", toneKey: "3", reading: "ㄋㄧˇ", currentDisplay: "你"
    )
    #expect(items.map(\.display) == ["ㄋㄧˇ", "s以", "suˇ", "su3"])
  }

  @Test
  func test_Spec44_rupSpace_MergesToneClassIntoRawKeys() {
    let items = Self.makeBuilder().chineseAlternatives(
      keys: "rup", toneKey: " ", reading: "ㄐㄧㄣ", currentDisplay: "今"
    )
    // 陰平：無「字母＋調號」類；原始鍵以空白結尾。
    #expect(items.map(\.display) == ["ㄐㄧㄣ", "r陰", "ru恩", "rup "])
    #expect(items.map(\.token) == ["bopomofo", "split:1", "split:2", "raw-keys"])
  }

  @Test
  func test_Spec45_MergeTailLettersIntoSyllable() {
    // 我cal│l你：英文節點 call 的尾字母 l（ㄠ）併入 su3（ㄋㄧˇ）→ ㄋㄧㄠˇ 鳥。
    let items = Self.makeBuilder().mergeAlternatives(letters: "call", keys: "su", toneKey: "3")
    #expect(items.map(\.display) == ["cal鳥"])
    #expect(items.map(\.token) == ["merge:1"])
    // 尾端兩個以上字母無法合併時不列。
    let none = Self.makeBuilder().mergeAlternatives(letters: "wq", keys: "u", toneKey: " ")
    // w=ㄊ、q=ㄆ：q+u → ㄆㄧ 批（merge:1）；wq+u → 兩個聲母，破壞性覆寫 → 不列。
    #expect(none.map(\.display) == ["w批"])
  }

  @Test
  func test_DedupeAndCurrentDisplayRemoval() {
    // 目前顯示值若已是注音文（如已套用過 bopomofo），清單不再列出它。
    let items = Self.makeBuilder().chineseAlternatives(
      keys: "ji", toneKey: "3", reading: "ㄨㄛˇ", currentDisplay: "ㄨㄛˇ"
    )
    #expect(!items.map(\.display).contains("ㄨㄛˇ"))
    #expect(items.first?.display == "j嚄")
    // 較短音節無字時不列拆分類。
    let noSplit = Self.makeBuilder().chineseAlternatives(
      keys: "cji", toneKey: "3", reading: "ㄏㄨㄛˇ", currentDisplay: "火"
    )
    // c+ji3 → ㄨㄛˇ 我 有字；cj+i3 → ㄛˇ 嚄 有字。
    #expect(noSplit.map(\.display) == ["ㄏㄨㄛˇ", "c我", "cj嚄", "cjiˇ", "cji3"])
    #expect(AlternativeToken.splitLength(of: "split:2") == 2)
    #expect(AlternativeToken.mergeLength(of: "merge:1") == 1)
    #expect(AlternativeToken.splitLength(of: "merge:1") == nil)
    #expect(AlternativeToken.mergeLength(of: "bopomofo") == nil)
  }
}
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter --filter AlternativeListBuilderTests 2>&1 | tail -15
```
Expected: 編譯錯誤，`AlternativeListBuilder` 不存在。

- [ ] **Step 3: 建立 `AlternativeListBuilder.swift`**

```swift
// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

// MARK: - AlternativeToken

/// 替代文字列的解讀 token：描述「如何重新解讀一串原始鍵」，寫入使用者學習資料庫
/// `interpretation_preference.interpretation`。字面由當下鍵序重算，不存字面本身。
public enum AlternativeToken {
  /// 字母序列讀成注音（子專案 A 既有）。
  public static let phonetic = "phonetic"
  /// 字母序列為英文詞（子專案 A 既有）。
  public static let english = "english"
  /// 注音文字面（符號串＋調號，陰平無調號）。
  public static let bopomofo = "bopomofo"
  /// 字母＋調號符號。
  public static let lettersTone = "letters-tone"
  /// 原始鍵字面（字母＋聲調鍵；陰平為半形空白）。
  public static let rawKeys = "raw-keys"

  public static func split(_ prefixLength: Int) -> String { splitPrefix + String(prefixLength) }
  public static func merge(_ tailLength: Int) -> String { mergePrefix + String(tailLength) }

  /// `split:<i>` 的 i；非拆分 token 為 nil。
  public static func splitLength(of token: String) -> Int? {
    guard token.hasPrefix(splitPrefix) else { return nil }
    return Int(token.dropFirst(splitPrefix.count))
  }

  /// `merge:<i>` 的 i；非合併 token 為 nil。
  public static func mergeLength(of token: String) -> Int? {
    guard token.hasPrefix(mergePrefix) else { return nil }
    return Int(token.dropFirst(mergePrefix.count))
  }

  private static let splitPrefix = "split:"
  private static let mergePrefix = "merge:"
}

// MARK: - AlternativeItem

/// 替代文字列的一筆項目。
public struct AlternativeItem: Equatable {
  public init(display: String, token: String) {
    self.display = display
    self.token = token
  }

  /// 清單顯示值，亦為套用後該段落的顯示文字。
  public var display: String
  public var token: String
}

// MARK: - AlternativeListBuilder

/// 純函式：依原始鍵序枚舉四類解讀（參考規格 3.9.1）與跨段合併類。
/// 注拼槽試算、詞庫查詢與鍵位對照皆以閉包注入，方便單元測試。
public struct AlternativeListBuilder {
  // MARK: Lifecycle

  public init(
    readingForKeys: @escaping (String) -> String?,
    hasEntry: @escaping (String) -> Bool,
    topValue: @escaping (String) -> String?,
    toneMark: @escaping (Character) -> String?
  ) {
    self.readingForKeys = readingForKeys
    self.hasEntry = hasEntry
    self.topValue = topValue
    self.toneMark = toneMark
  }

  // MARK: Public

  /// 字母鍵序（不含聲調鍵）→ 不含調號的注音符號串；不可發音或發生破壞性覆寫時 nil。
  public let readingForKeys: (String) -> String?
  /// 讀音（含調號）在詞庫是否有字。
  public let hasEntry: (String) -> Bool
  /// 讀音（含調號）的預設首選字。
  public let topValue: (String) -> String?
  /// 聲調鍵 → 調號符號（ˊˇˋ˙）；陰平（半形空白）→ nil。
  public let toneMark: (Character) -> String?

  /// 中文音節的四類解讀。
  /// - Parameters:
  ///   - keys: 原始鍵序 k₁…kₙ（不含聲調鍵，小寫）。
  ///   - toneKey: 聲調鍵字元（數字或半形空白）。
  ///   - reading: 該音節目前的讀音 key（含調號，陰平無調號）。
  ///   - currentDisplay: 該音節目前的顯示值（會從清單移除）。
  public func chineseAlternatives(
    keys: String,
    toneKey: Character,
    reading: String,
    currentDisplay: String
  )
    -> [AlternativeItem] {
    guard !keys.isEmpty else { return [] }
    var items: [AlternativeItem] = []
    // 1. 注音文。
    items.append(.init(display: reading, token: AlternativeToken.bopomofo))
    // 2. 字母前綴＋較短音節的字。
    let mark = toneMark(toneKey) ?? ""
    let characters = Array(keys)
    for prefixLength in 1 ..< characters.count {
      let prefix = String(characters[..<prefixLength])
      let tail = String(characters[prefixLength...])
      guard let symbols = readingForKeys(tail) else { continue }
      let shorterReading = symbols + mark
      guard hasEntry(shorterReading), let top = topValue(shorterReading) else { continue }
      items.append(.init(display: prefix + top, token: AlternativeToken.split(prefixLength)))
    }
    // 3. 字母＋調號符號（陰平無符號，併入第 4 類）。
    if let markOnly = toneMark(toneKey) {
      items.append(.init(display: keys + markOnly, token: AlternativeToken.lettersTone))
    }
    // 4. 原始鍵。
    items.append(.init(display: keys + String(toneKey), token: AlternativeToken.rawKeys))
    return Self.dedupe(items, excluding: currentDisplay)
  }

  /// 跨段合併類：前一英文節點尾端 i 個字母的符號併入本音節（Tekkon 槽位制天然容許亂序）。
  /// - Parameters:
  ///   - letters: 前一英文節點的 key（全小寫字母）。
  ///   - keys: 本音節原始鍵序（不含聲調鍵）。
  ///   - toneKey: 本音節聲調鍵字元。
  ///   - maxTail: 最多嘗試併入的尾端字母數。
  public func mergeAlternatives(
    letters: String,
    keys: String,
    toneKey: Character,
    maxTail: Int = 3
  )
    -> [AlternativeItem] {
    guard !letters.isEmpty, !keys.isEmpty else { return [] }
    let mark = toneMark(toneKey) ?? ""
    var items: [AlternativeItem] = []
    for tailLength in 1 ... Swift.min(letters.count, maxTail) {
      let tail = String(letters.suffix(tailLength))
      let prefix = String(letters.dropLast(tailLength))
      guard let symbols = readingForKeys(tail + keys) else { continue }
      let mergedReading = symbols + mark
      guard hasEntry(mergedReading), let top = topValue(mergedReading) else { continue }
      items.append(.init(display: prefix + top, token: AlternativeToken.merge(tailLength)))
    }
    return Self.dedupe(items, excluding: nil)
  }

  /// 以顯示值去重（保留先出現者），並移除等於 `excluding` 的項目。
  public static func dedupe(_ items: [AlternativeItem], excluding: String?) -> [AlternativeItem] {
    var seen = Set<String>()
    return items.filter { item in
      guard item.display != excluding else { return false }
      return seen.insert(item.display).inserted
    }
  }
}
```

- [ ] **Step 4: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter --filter AlternativeListBuilderTests 2>&1 | tail -8
```
Expected: 5 個測試 PASS。若 `test_Spec45` 的第二個斷言（`w批`）失敗，先檢查迷你 `readingForKeys` 對 `wqu` 是否正確回 nil（兩個聲母），再回報；不要改 builder 的迴圈順序。

- [ ] **Step 5: Commit**

```bash
git add Packages/vChewing_Typewriter
git commit -m "Typewriter // Alternatives: Add the pure alternative list builder and token constants.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 4: 目標決定、狀態生成、被動預覽、↑ 開啟與 `.ofAlternatives` 按鍵處理

**Files:**
- Create: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_Alternatives.swift`
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_CrossInterpretationSwap.swift:116,155`（`phoneticSwapCandidates(for:)` 與 `reverseMapReadingToKeys(_:)` 由 `private` 改為 internal）
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_HandleStates.swift:106-111,1194-1218`（`generateStateOfInputting` 末段、`callCandidateState`）
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_TriageInput.swift:153-157`
- Test: `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases6.swift`

**Interfaces:**
- Consumes: Task 1 的 `AlternativeTarget`、`State.ofAlternatives(...)`、`IMEStateData.alternativeTarget/alternativeTokens`、`prefs.showAlternativesOnCursorMove`；Task 3 的 `AlternativeListBuilder`、`AlternativeItem`、`AlternativeToken`；既有 `isEnglishSingleNodeKey`、`reverseMapReadingToKeys`、`phoneticSwapCandidates`、`compositionBufferDisplayTextSegments`、`convertCursorForDisplay`、`rawDisplayTextSegmentsIfNeeded`、`generateStateOfCandidates`、`triageInput(event:)`、`currentLM.isRealSyllableReading`、`currentLM.unigramsFor`、`currentLM.hasUnigramsForFast`、`currentLM.config.isEnglishWordsEnabled`。
- Produces（`extension InputHandlerProtocol`，internal）：
  - `var isAlternativeListAvailable: Bool`
  - `func alternativeTarget(atCursor: Int) -> AlternativeTarget?`
  - `func alternativeItems(for: AlternativeTarget) -> [AlternativeItem]`
  - `func generateStateOfAlternatives() -> State?`
  - `func decorateWithAlternativesPreview(_ state: inout State)`
  - `func handleAlternativesState(input: InputSignalProtocol) -> Bool`
  - `func makeAlternativeListBuilder() -> AlternativeListBuilder`
  - `func rawKeySequence(forReading: String) -> (keys: String, toneKey: Character)?`
  - `func englishNodeKey(endingAt keyOffset: Int) -> String?`
  - `func displaySegmentIndex(containingKeyOffset: Int) -> Int`
  - `func displayValue(ofKeyAt keyOffset: Int) -> String`
  - Task 5 會在同檔加入 `applyAlternative(at:)`；本任務先提供一個 stub：`@discardableResult func applyAlternative(at index: Int) -> Bool { false }`。

- [ ] **Step 1: 寫失敗的測試**

在 `InputHandlerTests_Cases6.swift` 的 extension 內追加（`prepareAlternativesEnvironment()` 已在 Task 1；Task 2 完成後請把其中 `LMAssembly.LMInstantiator.clearAlternativeLiterals()` 那行補回）：

```swift
  // MARK: B) 被動預覽與 ↑ 開啟

  /// #42 對應：`gj4`（ㄕㄨˋ）← 之後，tooltip 列出注音文／字母＋調號／原始鍵；↑ 進入 .ofAlternatives。
  @Test
  func test_IH602_PreviewAppearsAfterCursorMovesBeforeSyllable() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    typeSentence("gj4")
    #expect(testSession.state.type == .ofInputting)
    #expect(testSession.state.tooltip.isEmpty) // 游標在尾端：無目標。
    _ = testHandler.triageInput(event: Self.dataArrowLeft.asEvent)
    #expect(testSession.state.type == .ofInputting)
    let tooltip = testSession.state.tooltip
    #expect(tooltip.contains("ㄕㄨˋ"))
    #expect(tooltip.contains("gjˋ"))
    #expect(tooltip.contains("gj4"))
    #expect(tooltip.contains("↑"))
    #expect(testSession.state.data.alternativeTarget == .init(keyOffset: 0, keyCount: 1, segmentIndex: 0))
    // 清單本體。
    let target = try #require(testHandler.alternativeTarget(atCursor: 0))
    let items = testHandler.alternativeItems(for: target)
    #expect(items.first?.display == "ㄕㄨˋ")
    #expect(items.first?.token == AlternativeToken.bopomofo)
    #expect(items.last?.display == "gj4")
    #expect(items.last?.token == AlternativeToken.rawKeys)
    #expect(items.contains(.init(display: "gjˋ", token: AlternativeToken.lettersTone)))
    // 拆分類：g＋ㄨˋ 的首選（測試詞庫若無 ㄨˋ 則不列）。
    let splitItems = items.filter { AlternativeToken.splitLength(of: $0.token) != nil }
    if let expected = testHandler.currentLM.unigramsFor(keyArray: ["ㄨˋ"]).first?.current,
       testHandler.currentLM.isRealSyllableReading("ㄨˋ") {
      #expect(splitItems.map(\.display) == ["g" + expected])
    } else {
      #expect(splitItems.isEmpty)
    }
    #expect(!items.map(\.display).contains(generateDisplayedText()))
    // ↑ → 聚焦層。
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofAlternatives)
    #expect(testSession.state.candidates.map(\.value) == items.map(\.display))
    #expect(testSession.state.data.alternativeTokens == items.map(\.token))
    #expect(testSession.state.highlightedCandidateIndex == 0)
    #expect(testSession.state.displayedText == generateDisplayedText())
  }

  /// 聚焦層按鍵：← → 移動高亮；Esc／↑ 回輸入狀態；↓ 改開一般選字窗；可列印字元回輸入狀態並照常處理。
  @Test
  func test_IH603_AlternativesStateKeyHandling() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    typeSentence("gj4")
    _ = testHandler.triageInput(event: Self.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofAlternatives)
    let count = testSession.state.candidates.count
    #expect(count >= 3)
    _ = testHandler.triageInput(event: Self.dataArrowRight.asEvent)
    #expect(testSession.state.highlightedCandidateIndex == 1)
    _ = testHandler.triageInput(event: Self.dataArrowLeft.asEvent)
    #expect(testSession.state.highlightedCandidateIndex == 0)
    var errorCodes: [String] = []
    testHandler.errorCallback = { errorCodes.append($0) }
    _ = testHandler.triageInput(event: Self.dataArrowLeft.asEvent) // 已在最前：錯誤音。
    #expect(errorCodes.contains("ALT-EDGE"))
    // Esc 回輸入狀態、組字區不變、游標不變。
    _ = testHandler.triageInput(event: Self.dataEscape.asEvent)
    #expect(testSession.state.type == .ofInputting)
    #expect(generateDisplayedText().count == 1)
    #expect(testHandler.assembler.cursor == 0)
    // ↑ 開、↑ 關。
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofAlternatives)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofInputting)
    // ↓ 改開一般選字窗（候選含測試詞庫的 ㄕㄨˋ 候選）。
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowDown.asEvent)
    #expect(testSession.state.type == .ofCandidates)
    #expect(testSession.state.candidates.contains { $0.keyArray == ["ㄕㄨˋ"] })
    testSession.switchState(.ofAbortion())
    // 可列印字元（非選字鍵；數字鍵是選字鍵）：回輸入狀態後照常輸入（`ru4` → 在游標處插入 ㄐㄧˋ）。
    typeSentence("gj4")
    _ = testHandler.triageInput(event: Self.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofAlternatives)
    typeSentence("ru4")
    #expect(testSession.state.type == .ofInputting)
    #expect(testHandler.assembler.actualKeys == ["ㄐㄧˋ", "ㄕㄨˋ"])
  }

  /// #44 對應：陰平（空白結尾）音節 `2j/␠`（ㄉㄨㄥ）：無「字母＋調號」類，原始鍵以空白結尾。
  @Test
  func test_IH604_YinpingSyllableAlternatives() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    typeSentence("2j/ ")
    #expect(testHandler.assembler.actualKeys == ["ㄉㄨㄥ"])
    _ = testHandler.triageInput(event: Self.dataArrowLeft.asEvent)
    let target = try #require(testHandler.alternativeTarget(atCursor: 0))
    let items = testHandler.alternativeItems(for: target)
    #expect(items.first == .init(display: "ㄉㄨㄥ", token: AlternativeToken.bopomofo))
    #expect(items.last == .init(display: "2j/ ", token: AlternativeToken.rawKeys))
    #expect(!items.contains { $0.token == AlternativeToken.lettersTone })
    #expect(testSession.state.tooltip.contains("ㄉㄨㄥ"))
  }

  /// #45 對應：英文節點＋音節的交界（`our│意`），列出「尾字母併入音節」的合併類（r＋u4 → ㄐㄧˋ）。
  @Test
  func test_IH605_MergeAlternativesAtEnglishSyllableBoundary() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    // 直接構造組字區：英文節點 our ＋ 音節 ㄧˋ，避開 auto-split 的取捨。
    #expect(testHandler.insertEnglishSegmentIntoAssembler("our"))
    try testHandler.assembler.insertKey("ㄧˋ")
    testHandler.assembler.cursor = 1
    testSession.switchState(testHandler.generateStateOfInputting())
    let target = try #require(testHandler.alternativeTarget(atCursor: 1))
    #expect(target == .init(keyOffset: 0, keyCount: 2, segmentIndex: 1))
    let items = testHandler.alternativeItems(for: target)
    let merged = items.filter { AlternativeToken.mergeLength(of: $0.token) != nil }
    let expectedTop = try #require(testHandler.currentLM.unigramsFor(keyArray: ["ㄐㄧˋ"]).first?.current)
    #expect(merged.contains(.init(display: "ou" + expectedTop, token: AlternativeToken.merge(1))))
    // 音節自身的四類仍在合併類之前。
    #expect(items.first?.token == AlternativeToken.bopomofo)
    #expect(items.firstIndex { $0.token == AlternativeToken.rawKeys }! < items.firstIndex { $0.token == AlternativeToken.merge(1) }!)
    // 英文節點本身（游標在 0）：列注音解讀（our 無法組成單一音節 → 空清單 → 無預覽）。
    #expect(testHandler.alternativeTarget(atCursor: 0) != nil)
    #expect(testHandler.alternativeItems(for: testHandler.alternativeTarget(atCursor: 0)!).isEmpty)
    testHandler.assembler.cursor = 0
    testSession.switchState(testHandler.generateStateOfInputting())
    #expect(testSession.state.tooltip.isEmpty)
    #expect(testSession.state.data.alternativeTarget == nil)
  }

  /// 停用情境：偏好關閉時無預覽但 ↑ 仍可開；混輸關閉、逐字選字、拼音排列、緩衝區非空時皆無。
  @Test
  func test_IH606_DisabledScenarios() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    typeSentence("gj4")
    _ = testHandler.triageInput(event: Self.dataArrowLeft.asEvent)
    #expect(!testSession.state.tooltip.isEmpty)
    // 偏好關閉：無預覽，↑ 仍開啟。
    testHandler.prefs.showAlternativesOnCursorMove = false
    testSession.switchState(testHandler.generateStateOfInputting())
    #expect(testSession.state.tooltip.isEmpty)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofAlternatives)
    _ = testHandler.triageInput(event: Self.dataEscape.asEvent)
    testHandler.prefs.showAlternativesOnCursorMove = true
    // 混輸關閉：無目標；↑ 回退為既有行為（開啟一般選字窗）。
    testHandler.prefs.mixedAlphanumericalEnabled = false
    testSession.switchState(testHandler.generateStateOfInputting())
    #expect(testHandler.alternativeTarget(atCursor: 0) == nil)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofCandidates)
    testSession.switchState(.ofAbortion())
    testHandler.prefs.mixedAlphanumericalEnabled = true
    // 逐字選字模式。
    let originalSCPC = testHandler.prefs.useSCPCTypingMode
    testHandler.prefs.useSCPCTypingMode = true
    #expect(!testHandler.isAlternativeListAvailable)
    testHandler.prefs.useSCPCTypingMode = originalSCPC
    // 拼音排列。
    testHandler.composer.ensureParser(arrange: .ofHanyuPinyin)
    #expect(!testHandler.isAlternativeListAvailable)
    testHandler.composer.ensureParser(arrange: .ofDachen)
    // 混輸緩衝區非空。
    typeSentence("gj4")
    typeSentence("ab")
    #expect(!testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(!testHandler.isAlternativeListAvailable)
    #expect(testSession.state.tooltip == testHandler.mixedAlphanumericalBuffer)
  }
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter --filter "test_IH60[2-6]" 2>&1 | tail -15
```
Expected: 編譯錯誤，`alternativeTarget(atCursor:)`、`isAlternativeListAvailable` 不存在。

- [ ] **Step 3: 把兩個輔助函式改為 internal**

`InputHandler_CrossInterpretationSwap.swift`：
- `private func phoneticSwapCandidates(for englishKey: String) -> [CandidateInState]` → 移除 `private`。
- `private func reverseMapReadingToKeys(_ reading: String) -> String?` → 移除 `private`。
兩者從 `// MARK: Private` 區塊移到 `// MARK: Internal` 區塊（`isEnglishSingleNodeKey` 之後），註解不變。

- [ ] **Step 4: 建立 `InputHandler_Alternatives.swift`**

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
import Tekkon

// MARK: - 替代文字列（↑）：目標決定、清單、狀態生成、被動預覽與按鍵處理

/// 注音／英數混合輸入模式下，游標後方的段落（中文音節或英文節點）可能有其他解讀：
/// 注音文、字母前綴＋較短音節的字、字母＋調號、原始鍵、跨段合併（前一英文節點尾字母併入本音節）。
/// 被動層在 `.ofInputting` 以 tooltip 預覽並以粗底線標示目標；聚焦層為 `.ofAlternatives`，
/// 以候選窗橫向呈現。套用與學習見同檔的 Task 5 區段。
extension InputHandlerProtocol {
  // MARK: Internal

  /// 前置條件：混輸模式、原廠輸入法、非逐字選字、非磁帶、靜態注音排列、組音區與混輸緩衝區皆空。
  var isAlternativeListAvailable: Bool {
    guard prefs.mixedAlphanumericalEnabled, currentTypingMethod == .vChewingFactory else { return false }
    guard !prefs.useSCPCTypingMode, !prefs.cassetteEnabled else { return false }
    guard !composer.isPinyinMode, !composer.parser.isDynamic else { return false }
    return isComposerOrCalligrapherEmpty && mixedAlphanumericalBuffer.isEmpty
  }

  /// 游標後方的目標段落。後方 key 為英文節點 → 該節點；為可反查的中文讀音 → 該音節，
  /// 且若前方 key 為英文節點則目標涵蓋兩者（合併類）。游標在尾端或反查失敗 → nil。
  func alternativeTarget(atCursor cursor: Int) -> AlternativeTarget? {
    guard isAlternativeListAvailable else { return nil }
    let keys = assembler.actualKeys
    guard cursor >= 0, keys.indices.contains(cursor) else { return nil }
    let key = keys[cursor]
    let segmentIndex = displaySegmentIndex(containingKeyOffset: cursor)
    if isEnglishSingleNodeKey(key) {
      return .init(keyOffset: cursor, keyCount: 1, segmentIndex: segmentIndex)
    }
    guard rawKeySequence(forReading: key) != nil else { return nil }
    if englishNodeKey(endingAt: cursor) != nil {
      return .init(keyOffset: cursor - 1, keyCount: 2, segmentIndex: segmentIndex)
    }
    return .init(keyOffset: cursor, keyCount: 1, segmentIndex: segmentIndex)
  }

  /// 依目標段落枚舉替代文字（含合併類）。英文詞頻功能關閉時不列拆分類與合併類（它們需要英文節點）。
  func alternativeItems(for target: AlternativeTarget) -> [AlternativeItem] {
    let keys = assembler.actualKeys
    let syllableOffset = target.keyOffset + target.keyCount - 1
    guard keys.indices.contains(syllableOffset) else { return [] }
    let targetKey = keys[syllableOffset]
    if isEnglishSingleNodeKey(targetKey) {
      return phoneticSwapCandidates(for: targetKey).map {
        AlternativeItem(display: $0.value, token: AlternativeToken.phonetic)
      }
    }
    guard let raw = rawKeySequence(forReading: targetKey) else { return [] }
    let builder = makeAlternativeListBuilder()
    var items = builder.chineseAlternatives(
      keys: raw.keys,
      toneKey: raw.toneKey,
      reading: targetKey,
      currentDisplay: displayValue(ofKeyAt: syllableOffset)
    )
    if target.keyCount == 2, let letters = englishNodeKey(endingAt: syllableOffset) {
      items.append(contentsOf: builder.mergeAlternatives(letters: letters, keys: raw.keys, toneKey: raw.toneKey))
    }
    if !currentLM.config.isEnglishWordsEnabled {
      items.removeAll {
        AlternativeToken.splitLength(of: $0.token) != nil || AlternativeToken.mergeLength(of: $0.token) != nil
      }
    }
    return items
  }

  /// 以游標所在目標生成 `.ofAlternatives` 狀態；無目標或清單為空時 nil。
  func generateStateOfAlternatives() -> State? {
    guard let target = alternativeTarget(atCursor: assembler.cursor) else { return nil }
    let items = alternativeItems(for: target)
    guard !items.isEmpty else { return nil }
    let syllableKey = assembler.actualKeys[target.keyOffset + target.keyCount - 1]
    var result = State.ofAlternatives(
      candidates: items.map { ([syllableKey], $0.display) },
      displayTextSegments: compositionBufferDisplayTextSegments(),
      cursor: convertCursorForDisplay(assembler.cursor),
      target: target
    )
    result.data.alternativeTokens = items.map(\.token)
    result.data.rawDisplayTextSegments = rawDisplayTextSegmentsIfNeeded
    result.data.highlightedCandidateIndex = 0
    return result
  }

  /// 被動預覽：游標後方段落有其他解讀時，把清單放進 tooltip（恆顯）並記錄目標供粗底線標示。
  func decorateWithAlternativesPreview(_ state: inout State) {
    guard prefs.showAlternativesOnCursorMove else { return }
    guard let target = alternativeTarget(atCursor: assembler.cursor) else { return }
    let items = alternativeItems(for: target)
    guard !items.isEmpty else { return }
    let shown = items.prefix(6).map(\.display)
    var text = "i18n:Alternatives.tooltipPrefix".i18n + shown.joined(separator: " ／ ")
    if items.count > 6 { text += " ／ …" }
    text += "　↑"
    state.tooltip = text
    state.tooltipDuration = 0
    state.data.alternativeTarget = target
  }

  /// `.ofAlternatives` 狀態的按鍵處理。
  /// - ← →（直排為 ↑ ↓）：移動高亮；Esc 與 ↑（直排 →）：回輸入狀態；↓（直排 ←）：改開一般選字窗；
  ///   Enter／選字鍵：套用；其他按鍵：回輸入狀態後交回一般分診。
  func handleAlternativesState(input: InputSignalProtocol) -> Bool {
    guard let session, session.state.type == .ofAlternatives else { return false }
    let count = session.state.candidates.count
    guard count > 0 else {
      session.switchState(generateStateOfInputting())
      return true
    }
    if input.isHoldingAny([.option, .command, .control]) {
      errorCallback?("ALT-MOD")
      return true
    }
    func currentIndex() -> Int {
      if let controller = session.candidateController() { return controller.highlightedIndex }
      return session.state.highlightedCandidateIndex ?? 0
    }
    func moveHighlight(by delta: Int) {
      let next = Swift.max(0, Swift.min(count - 1, currentIndex() + delta))
      guard next != currentIndex() else {
        errorCallback?("ALT-EDGE")
        return
      }
      if var controller = session.candidateController() { controller.highlightedIndex = next }
      session.state.highlightedCandidateIndex = next
    }
    if input.isEsc || input.isCursorClockRight {
      session.switchState(generateStateOfInputting())
      return true
    }
    if input.isCursorClockLeft {
      let candidateState = generateStateOfCandidates()
      if candidateState.candidates.isEmpty {
        errorCallback?("3572F238")
      } else {
        session.switchState(candidateState)
      }
      return true
    }
    if input.isCursorBackward, !input.isShiftHeld {
      moveHighlight(by: -1)
      return true
    }
    if input.isCursorForward, !input.isShiftHeld {
      moveHighlight(by: 1)
      return true
    }
    if input.isEnter {
      session.candidatePairSelectionConfirmed(at: currentIndex())
      return true
    }
    if input.isTab || input.isPageUp || input.isPageDown {
      errorCallback?("ALT-KEY")
      return true
    }
    if input.text.count == 1, let char = input.text.first,
       let index = Array(session.selectionKeys).firstIndex(of: char), index < count {
      session.candidatePairSelectionConfirmed(at: index)
      return true
    }
    // 其餘按鍵（BackSpace、Delete、Home、End、Shift+方向鍵、可列印字元）：回輸入狀態後照常處理。
    session.switchState(generateStateOfInputting())
    return triageInput(event: input)
  }

  /// 以目前注拼槽為範本建立清單生成器：試算讀音、詞庫查詢、聲調鍵對照皆注入閉包。
  func makeAlternativeListBuilder() -> AlternativeListBuilder {
    let template = composer
    let langModel = currentLM
    return .init(
      readingForKeys: { keys in
        var trial = template
        trial.clear()
        trial.phonabetCombinationCorrectionEnabled = false
        for char in keys { trial.receiveKey(fromString: String(char)) }
        guard trial.isPronounceable, !trial.hasIntonation() else { return nil }
        let occupied = [trial.consonant.value, trial.semivowel.value, trial.vowel.value]
          .filter { !$0.isEmpty }.count
        guard occupied == keys.count else { return nil }
        let composition = trial.getComposition()
        return composition.isEmpty ? nil : composition
      },
      hasEntry: { reading in
        langModel.hasUnigramsForFast(keyArray: [reading]) && langModel.isRealSyllableReading(reading)
      },
      topValue: { reading in
        langModel.unigramsFor(keyArray: [reading]).first?.current
      },
      toneMark: { toneKey in
        var trial = template
        trial.clear()
        trial.receiveKey(fromString: String(toneKey))
        let mark = trial.intonation.value
        return mark.trimmingCharacters(in: .whitespaces).isEmpty ? nil : mark
      }
    )
  }

  /// 讀音 key → 原始鍵序（不含聲調鍵）與聲調鍵字元（陰平為半形空白）。動態排列或反查失敗為 nil。
  func rawKeySequence(forReading reading: String) -> (keys: String, toneKey: Character)? {
    guard let mapped = reverseMapReadingToKeys(reading), !mapped.isEmpty else { return nil }
    if let last = reading.last, "ˊˇˋ˙".contains(last) {
      guard mapped.count >= 2, let toneKey = mapped.last else { return nil }
      return (String(mapped.dropLast()), toneKey)
    }
    return (mapped, " ")
  }

  /// 結尾恰在 `keyOffset` 的英文節點 key（單鍵、全小寫字母）；無則 nil。
  func englishNodeKey(endingAt keyOffset: Int) -> String? {
    guard keyOffset > 0 else { return nil }
    var position = 0
    for gramInPath in assembler.assembledSentence {
      let nextPosition = position + gramInPath.keyArray.count
      defer { position = nextPosition }
      guard nextPosition >= keyOffset else { continue }
      guard nextPosition == keyOffset, gramInPath.keyArray.count == 1,
            let key = gramInPath.keyArray.first, isEnglishSingleNodeKey(key) else { return nil }
      return key
    }
    return nil
  }

  /// 含有 `keyOffset` 這個 key 的節點在 `displayTextSegments` 中的索引。
  func displaySegmentIndex(containingKeyOffset keyOffset: Int) -> Int {
    var position = 0
    for (index, gramInPath) in assembler.assembledSentence.enumerated() {
      position += gramInPath.keyArray.count
      if keyOffset < position { return index }
    }
    return Swift.max(0, assembler.assembledSentence.count - 1)
  }

  /// `keyOffset` 這個 key 目前的顯示值：多音節節點取對應的單字，否則取節點值。
  func displayValue(ofKeyAt keyOffset: Int) -> String {
    var position = 0
    for gramInPath in assembler.assembledSentence {
      let nextPosition = position + gramInPath.keyArray.count
      if keyOffset < nextPosition {
        let chars = Array(gramInPath.value)
        let index = keyOffset - position
        if gramInPath.keyArray.count > 1, chars.count == gramInPath.keyArray.count, chars.indices.contains(index) {
          return String(chars[index])
        }
        return gramInPath.value
      }
      position = nextPosition
    }
    return ""
  }

  /// 套用第 `index` 項（Task 5 實作；本任務先以 stub 佔位讓 Session 端可以編譯）。
  @discardableResult
  func applyAlternative(at index: Int) -> Bool {
    _ = index
    return false
  }
}
```

- [ ] **Step 5: 掛接點**

`InputHandler_HandleStates.swift` 的 `generateStateOfInputting`，在混輸 tooltip 區塊之後、`return result` 之前加入：

```swift
    /// 替代文字列的被動預覽（依偏好）：游標後方段落有其他解讀時，以 Tooltip 列出並記錄目標。
    if result.tooltip.isEmpty { decorateWithAlternativesPreview(&result) }
```

同檔 `callCandidateState(input:)`，在 `guard notEmpty, noBannedModifiers, triggered else { return false }` 之後加入：

```swift
    // 替代文字列：↑（直排為 →，即 isCursorClockRight）優先開啟替代文字列；
    // 無目標或清單為空時照舊開啟選字窗。
    if input.isCursorClockRight, let alternatives = generateStateOfAlternatives() {
      session.switchState(alternatives)
      return true
    }
```

`InputHandler_TriageInput.swift` 的 `triageByState`：把 Task 1 併入的 `.ofAlternatives` 從候選群組拆出，改為：

```swift
    case .ofAlternatives:
      return handleAlternativesState(input: input)
    case .ofAssociates, .ofCandidates, .ofSymbolTable:
```

- [ ] **Step 6: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 全部通過（114＋IH601～IH606＋5 個 builder 測試＝125），無 warning／error。若 `test_IH602` 的 tooltip 為空，先檢查 `MockSession.switchState` 是否把 `state.tooltip` 保留（`SessionCoreProtocol.switchState` 只是呼叫 `showTooltip`，不會清掉 `state.tooltip`），再回報。

- [ ] **Step 7: Commit**

```bash
git add Packages/vChewing_Typewriter
git commit -m "Typewriter // Alternatives: Add target detection, preview tooltip, and the alternatives state.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 5: 套用（就地替換、釘選）與學習寫入

**Files:**
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_Alternatives.swift`（取代 Task 4 的 `applyAlternative(at:)` stub，新增套用區段）
- Modify: `Packages/vChewing_Typewriter/Tests/TypewriterTests/TestComponents/MockedInputHandlerAndStates.swift:181-215`（`candidatePairSelectionConfirmed` 加 `.ofAlternatives` 分支）
- Test: `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases6.swift`

**Interfaces:**
- Consumes: Task 2 的 `currentLM.registerAlternativeLiteral(reading:value:)`、`currentLM.memorizeInterpretationToken(keyseq:context:token:)`；Task 4 的 `rawKeySequence`、`makeAlternativeListBuilder`、`englishNodeKey(endingAt:)`；既有 `currentLM.registerRuntimeEnglishWordGrams(for:)`、`assembler.dropKey/insertKey/overrideCandidate`、`moveCursorAfterSelectingCandidate`、`precedingContextText(beforeKeyOffset:)`、`isLearningSuppressedForCurrentClient`。
- Produces（internal）：
  - `struct AlternativeReplacement { key: String; value: String; kind: Kind }`，`enum Kind { chinese, english, literal }`
  - `struct AlternativeApplicationPlan { replacements: [AlternativeReplacement]; learnedKeyseq: String }`
  - `func planAlternativeApplication(_ item: AlternativeItem, target: AlternativeTarget) -> AlternativeApplicationPlan?`
  - `@discardableResult func applyAlternative(at index: Int) -> Bool`
  - `@discardableResult func applyAlternative(_ item: AlternativeItem, target: AlternativeTarget, learn: Bool, respectCursorPreference: Bool) -> Bool`
  - `func phoneticReading(forLetters: String) -> String?`

- [ ] **Step 1: 寫失敗的測試**

在 `InputHandlerTests_Cases6.swift` 追加：

```swift
  // MARK: C) 套用與學習

  /// 在 `.ofAlternatives` 內選到指定 token 的項目並以 Enter 套用。
  func applyAlternative(token: String) throws {
    guard let testHandler, let testSession else { return }
    #expect(testSession.state.type == .ofAlternatives)
    let index = try #require(testSession.state.data.alternativeTokens.firstIndex(of: token))
    testSession.state.highlightedCandidateIndex = index
    _ = testHandler.triageInput(event: Self.dataEnterReturn.asEvent)
  }

  /// 字面類：`gj4` 套用「字母＋調號」→ 顯示 `gjˋ`、key 不變、節點鎖定、寫入 token；游標偏好受尊重。
  @Test
  func test_IH607_ApplyLettersToneLiteralAndLearn() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    typeSentence("gj4")
    _ = testHandler.triageInput(event: Self.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.lettersTone)
    #expect(testSession.state.type == .ofInputting)
    #expect(generateDisplayedText() == "gjˋ")
    #expect(testHandler.assembler.actualKeys == ["ㄕㄨˋ"])
    #expect(testHandler.assembler.cursor == 1) // 預設 cursorPlacementAfterSelectingCandidate == 1：游標移到新段落之後。
    #expect(testHandler.currentLM.fetchInterpretationToken(keyseq: "gj4", context: "") == AlternativeToken.lettersTone)
    // 鎖定：繼續輸入不改變已套用的字面。
    typeSentence("2j/ ")
    #expect(generateDisplayedText().hasPrefix("gjˋ"))
    #expect(testHandler.assembler.actualKeys == ["ㄕㄨˋ", "ㄉㄨㄥ"])
    // 候選窗可看到字面並切回一般候選。
    testHandler.assembler.cursor = 0
    testSession.switchState(testHandler.generateStateOfInputting())
    _ = testHandler.triageInput(event: Self.dataArrowDown.asEvent)
    #expect(testSession.state.type == .ofCandidates)
    #expect(testSession.state.candidates.contains { $0.value == "gjˋ" })
    testSession.switchState(.ofAbortion())
    // 游標偏好：`cursorPlacementAfterSelectingCandidate` 0＝不動（回到套用前位置）、1＝前進、2＝復原。
    let originalPlacement = testHandler.prefs.cursorPlacementAfterSelectingCandidate
    defer { testHandler.prefs.cursorPlacementAfterSelectingCandidate = originalPlacement }
    testHandler.prefs.cursorPlacementAfterSelectingCandidate = 0
    typeSentence("gj4")
    _ = testHandler.triageInput(event: Self.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.rawKeys)
    #expect(generateDisplayedText() == "gj4")
    #expect(testHandler.assembler.cursor == 0)
  }

  /// 拆分類：`ru4`（ㄐㄧˋ）套用 `split:1` → 英文節點 r ＋ 音節 ㄧˋ 的首選。
  @Test
  func test_IH608_ApplySplitIntoLetterPrefixAndShorterSyllable() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    let expectedTop = try #require(testHandler.currentLM.unigramsFor(keyArray: ["ㄧˋ"]).first?.current)
    typeSentence("ru4")
    #expect(testHandler.assembler.actualKeys == ["ㄐㄧˋ"])
    _ = testHandler.triageInput(event: Self.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.candidates.contains { $0.value == "r" + expectedTop })
    try applyAlternative(token: AlternativeToken.split(1))
    #expect(testSession.state.type == .ofInputting)
    #expect(testHandler.assembler.actualKeys == ["r", "ㄧˋ"])
    #expect(generateDisplayedText() == "r" + expectedTop)
    #expect(testHandler.assembler.cursor == 2)
    #expect(testHandler.currentLM.fetchInterpretationToken(keyseq: "ru4", context: "") == AlternativeToken.split(1))
  }

  /// 合併類：`our│ㄧˋ` 套用 `merge:1` → 英文節點 ou ＋ 音節 ㄐㄧˋ；keyseq 為 `ouru4`。
  @Test
  func test_IH609_ApplyMergeOfTailLetterIntoSyllable() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    let expectedTop = try #require(testHandler.currentLM.unigramsFor(keyArray: ["ㄐㄧˋ"]).first?.current)
    #expect(testHandler.insertEnglishSegmentIntoAssembler("our"))
    try testHandler.assembler.insertKey("ㄧˋ")
    testHandler.assembler.cursor = 1
    testSession.switchState(testHandler.generateStateOfInputting())
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofAlternatives)
    try applyAlternative(token: AlternativeToken.merge(1))
    #expect(testSession.state.type == .ofInputting)
    #expect(testHandler.assembler.actualKeys == ["ou", "ㄐㄧˋ"])
    #expect(generateDisplayedText() == "ou" + expectedTop)
    #expect(testHandler.currentLM.fetchInterpretationToken(keyseq: "ouru4", context: "") == AlternativeToken.merge(1))
  }

  /// 英文節點的注音解讀（`ru` → ㄐㄧ），以及 SecurityAgent 內不寫學習。
  @Test
  func test_IH610_ApplyPhoneticOnEnglishNodeAndSecurityAgentSuppression() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    let expectedTop = try #require(testHandler.currentLM.unigramsFor(keyArray: ["ㄐㄧ"]).first?.current)
    #expect(testHandler.insertEnglishSegmentIntoAssembler("ru"))
    testHandler.assembler.cursor = 0
    testSession.switchState(testHandler.generateStateOfInputting())
    #expect(testSession.state.tooltip.contains(expectedTop))
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    #expect(testSession.state.type == .ofAlternatives)
    #expect(testSession.state.data.alternativeTokens.allSatisfy { $0 == AlternativeToken.phonetic })
    try applyAlternative(token: AlternativeToken.phonetic)
    #expect(testHandler.assembler.actualKeys == ["ㄐㄧ"])
    #expect(generateDisplayedText() == expectedTop)
    #expect(testHandler.currentLM.fetchInterpretationToken(keyseq: "ru", context: "") == AlternativeToken.phonetic)
    #expect(testHandler.currentLM.fetchInterpretationPreference(keyseq: "ru", context: "") == false)
    testSession.switchState(.ofAbortion())
    // SecurityAgent：套用成功但不寫入。
    let originalClient = testSession.clientBundleIdentifier
    defer { testSession.clientBundleIdentifier = originalClient }
    testSession.clientBundleIdentifier = "com.apple.SecurityAgent"
    typeSentence("gj4")
    _ = testHandler.triageInput(event: Self.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.bopomofo)
    #expect(generateDisplayedText() == "ㄕㄨˋ")
    #expect(testHandler.currentLM.fetchInterpretationToken(keyseq: "gj4", context: "") == nil)
  }
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter --filter "test_IH60[7-9]|test_IH610" 2>&1 | tail -20
```
Expected: 編譯成功但斷言失敗（stub 回傳 false，套用後狀態仍為 `.ofAlternatives` 或顯示未變）。

- [ ] **Step 3: MockSession 的分派**

`MockedInputHandlerAndStates.swift` 的 `candidatePairSelectionConfirmed(at:)`，在 `case .ofCandidates where …` 之前加入：

```swift
    case .ofAlternatives where (0 ..< state.candidates.count).contains(index):
      _ = inputHandler.applyAlternative(at: index)
      switchState(inputHandler.generateStateOfInputting())
```

- [ ] **Step 4: 套用區段（`InputHandler_Alternatives.swift`）**

刪除 Task 4 的 stub，於檔案末尾加入：

```swift
// MARK: - AlternativeReplacement / AlternativeApplicationPlan

/// 套用時要放進組字器的一個 key／值。`kind` 決定入格前的登記：英文 key 登記執行期英文 gram、
/// 字面登記字面暫存、一般中文讀音不需登記。
struct AlternativeReplacement: Equatable {
  enum Kind: Equatable {
    case chinese
    case english
    case literal
  }

  let key: String
  let value: String
  let kind: Kind
}

/// 一次套用的完整計畫：先驗證、再一次執行，失敗才回補。
struct AlternativeApplicationPlan: Equatable {
  let replacements: [AlternativeReplacement]
  /// 寫入學習資料庫的 keyseq（原始鍵序含聲調鍵；合併類含英文 key；英文節點為其字母）。
  let learnedKeyseq: String
}

// MARK: - 套用與學習

extension InputHandlerProtocol {
  // MARK: Internal

  /// 套用替代文字列的第 `index` 項（Enter／選字鍵／滑鼠點選）。成功後由呼叫端切回輸入狀態。
  @discardableResult
  func applyAlternative(at index: Int) -> Bool {
    guard let session, session.state.type == .ofAlternatives,
          let target = session.state.data.alternativeTarget,
          session.state.candidates.indices.contains(index),
          session.state.data.alternativeTokens.indices.contains(index) else { return false }
    let item = AlternativeItem(
      display: session.state.candidates[index].value,
      token: session.state.data.alternativeTokens[index]
    )
    return applyAlternative(item, target: target, learn: true, respectCursorPreference: true)
  }

  /// 就地替換目標段落並釘選；成功時（`learn` 為 true 且非 SecurityAgent）寫入解讀 token。
  /// - Parameters:
  ///   - respectCursorPreference: true 時依 `moveCursorAfterSelectingCandidate` 決定游標；
  ///     false（打字時自動套用）一律把游標放在新段落之後。
  @discardableResult
  func applyAlternative(
    _ item: AlternativeItem,
    target: AlternativeTarget,
    learn: Bool,
    respectCursorPreference: Bool
  )
    -> Bool {
    guard let plan = planAlternativeApplication(item, target: target) else { return false }
    let keys = assembler.actualKeys
    let range = target.keyOffset ..< (target.keyOffset + target.keyCount)
    guard range.lowerBound >= 0, range.upperBound <= keys.count else { return false }
    let originalKeys = Array(keys[range])
    let originalCursor = assembler.cursor
    let context = precedingContextText(beforeKeyOffset: target.keyOffset)
    guard performAlternativeApplication(plan, at: target.keyOffset, replacing: target.keyCount) else {
      rollbackAlternativeApplication(originalKeys: originalKeys, at: target.keyOffset, restoringCursor: originalCursor)
      errorCallback?("ALT-APPLY")
      return false
    }
    let segmentEnd = target.keyOffset + plan.replacements.count
    let keepCursor = respectCursorPreference && !moveCursorAfterSelectingCandidate
    assembler.cursor = Swift.min(keepCursor ? originalCursor : segmentEnd, assembler.length)
    if learn, !isLearningSuppressedForCurrentClient {
      currentLM.memorizeInterpretationToken(keyseq: plan.learnedKeyseq, context: context, token: item.token)
    }
    return true
  }

  /// 把一筆替代文字換算為具體的 key／值替換計畫；資料不足（反查失敗、詞庫變動）時 nil。
  func planAlternativeApplication(
    _ item: AlternativeItem,
    target: AlternativeTarget
  )
    -> AlternativeApplicationPlan? {
    let keys = assembler.actualKeys
    let syllableOffset = target.keyOffset + target.keyCount - 1
    guard keys.indices.contains(target.keyOffset), keys.indices.contains(syllableOffset) else { return nil }
    let syllableKey = keys[syllableOffset]
    switch item.token {
    case AlternativeToken.bopomofo, AlternativeToken.lettersTone, AlternativeToken.rawKeys:
      guard target.keyCount == 1, let raw = rawKeySequence(forReading: syllableKey) else { return nil }
      return .init(
        replacements: [.init(key: syllableKey, value: item.display, kind: .literal)],
        learnedKeyseq: raw.keys + String(raw.toneKey)
      )
    case AlternativeToken.phonetic:
      guard target.keyCount == 1, isEnglishSingleNodeKey(syllableKey),
            let reading = phoneticReading(forLetters: syllableKey) else { return nil }
      return .init(
        replacements: [.init(key: reading, value: item.display, kind: .chinese)],
        learnedKeyseq: syllableKey
      )
    default:
      break
    }
    if let prefixLength = AlternativeToken.splitLength(of: item.token) {
      guard target.keyCount == 1, let raw = rawKeySequence(forReading: syllableKey),
            prefixLength >= 1, prefixLength < raw.keys.count else { return nil }
      let builder = makeAlternativeListBuilder()
      let prefix = String(raw.keys.prefix(prefixLength))
      guard let symbols = builder.readingForKeys(String(raw.keys.dropFirst(prefixLength))) else { return nil }
      let shorterReading = symbols + (builder.toneMark(raw.toneKey) ?? "")
      let chosen = String(item.display.dropFirst(prefixLength))
      guard !chosen.isEmpty else { return nil }
      return .init(
        replacements: [
          .init(key: prefix, value: prefix, kind: .english),
          .init(key: shorterReading, value: chosen, kind: .chinese),
        ],
        learnedKeyseq: raw.keys + String(raw.toneKey)
      )
    }
    if let tailLength = AlternativeToken.mergeLength(of: item.token) {
      guard target.keyCount == 2, let raw = rawKeySequence(forReading: syllableKey) else { return nil }
      let letters = keys[target.keyOffset]
      guard isEnglishSingleNodeKey(letters), tailLength >= 1, tailLength <= letters.count else { return nil }
      let builder = makeAlternativeListBuilder()
      let prefix = String(letters.dropLast(tailLength))
      guard let symbols = builder.readingForKeys(String(letters.suffix(tailLength)) + raw.keys) else { return nil }
      let mergedReading = symbols + (builder.toneMark(raw.toneKey) ?? "")
      let chosen = String(item.display.dropFirst(prefix.count))
      guard !chosen.isEmpty else { return nil }
      var replacements: [AlternativeReplacement] = []
      if !prefix.isEmpty { replacements.append(.init(key: prefix, value: prefix, kind: .english)) }
      replacements.append(.init(key: mergedReading, value: chosen, kind: .chinese))
      return .init(
        replacements: replacements,
        learnedKeyseq: letters + raw.keys + String(raw.toneKey)
      )
    }
    return nil
  }

  /// 英文節點的字母序列若恰好組成單一合法音節（要求逐鍵前進），回傳其查詢用讀音（無聲調，等同陰平）。
  func phoneticReading(forLetters letters: String) -> String? {
    var trial = composer
    trial.clear()
    trial.phonabetCombinationCorrectionEnabled = false
    trial.receiveSequence(letters, isRomaji: false)
    guard trial.isPronounceable, !trial.hasIntonation() else { return nil }
    let occupied = [trial.consonant.value, trial.semivowel.value, trial.vowel.value]
      .filter { !$0.isEmpty }.count
    guard occupied == letters.count else { return nil }
    return trial.phonabetKeyForQuery(pronounceableOnly: true)
  }

  // MARK: Private

  /// 執行計畫：移除目標的 `count` 個 key，依序登記、插入並釘選每個替換項。任一步失敗即回傳 false。
  private func performAlternativeApplication(
    _ plan: AlternativeApplicationPlan,
    at keyOffset: Int,
    replacing count: Int
  )
    -> Bool {
    // 字面與英文 gram 先登記，讓重新插入的節點在建立時就能取得這些 gram。
    for replacement in plan.replacements {
      switch replacement.kind {
      case .chinese: break
      case .english:
        guard currentLM.registerRuntimeEnglishWordGrams(for: replacement.value) else { return false }
      case .literal:
        guard currentLM.registerAlternativeLiteral(reading: replacement.key, value: replacement.value) else { return false }
      }
    }
    assembler.cursor = keyOffset + count
    for _ in 0 ..< count {
      guard (try? assembler.dropKey(direction: .rear)) != nil else { return false }
    }
    // dropKey(.rear) 之後游標落在 keyOffset；逐一插入並釘選。
    for (index, replacement) in plan.replacements.enumerated() {
      guard (try? assembler.insertKey(replacement.key)) != nil else { return false }
      guard assembler.overrideCandidate(
        .init(keyArray: [replacement.key], value: replacement.value),
        at: keyOffset + index,
        overrideType: .withSpecified,
        isExplicitlyOverridden: true,
        enforceRetokenization: false
      ) else { return false }
    }
    return true
  }

  /// 盡力回補：移除已插入的新 key，依序插回原 key，還原游標。
  private func rollbackAlternativeApplication(
    originalKeys: [String],
    at keyOffset: Int,
    restoringCursor cursor: Int
  ) {
    while assembler.cursor > keyOffset, (try? assembler.dropKey(direction: .rear)) != nil {}
    assembler.cursor = Swift.min(keyOffset, assembler.length)
    for key in originalKeys { _ = try? assembler.insertKey(key) }
    assembler.cursor = Swift.min(cursor, assembler.length)
  }
}
```

- [ ] **Step 5: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 129 tests（125＋IH607～IH610）全部通過，無 warning／error。若 `test_IH607` 在「候選窗可看到字面」失敗，先確認 `unigramsFor(["ㄕㄨˋ"])` 是否含 `gjˋ`（Task 2 的匯流），再回報；若 `overrideCandidate` 對字面回傳 false，回報 Homa 的錯誤（不要改 Homa）。

- [ ] **Step 6: Commit**

```bash
git add Packages/vChewing_Typewriter
git commit -m "Typewriter // Alternatives: Apply alternatives in place with pinned values and learn tokens.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 6: 打字時比對器（參考規格 8.6 `applyRollbackPreference`）

**Files:**
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/InputHandler_Alternatives.swift`（新增比對器）
- Modify: `Packages/vChewing_Typewriter/Sources/Typewriter/Typewriter/Typewriter_MixedAlphanumerical.swift:150-156,432-445,515-528,797-853`
- Test: `Packages/vChewing_Typewriter/Tests/TypewriterTests/InputHandlerTests_Cases6.swift`

**Interfaces:**
- Consumes: Task 2 的 `currentLM.fetchInterpretationToken(keyseq:context:)`；Task 4／5 的 `isAlternativeListAvailable`、`englishNodeKey(endingAt:)`、`displaySegmentIndex(containingKeyOffset:)`、`alternativeItems(for:)`、`applyAlternative(_:target:learn:respectCursorPreference:)`。
- Produces（internal）：`@discardableResult func applyRememberedAlternativeIfAny(rawKeys: String) -> Bool`；`applyAutoSplitCandidate` 多一個參數 `rawSuffix: String`。

- [ ] **Step 1: 寫失敗的測試**

在 `InputHandlerTests_Cases6.swift` 追加：

```swift
  // MARK: D) 打字時套用已記住的解讀

  /// 同鍵序＋同前文再出現時直接以記住的字面呈現；不同前文不套用；自動套用不重複計數。
  @Test
  func test_IH611_RememberedLiteralAppliesOnTyping() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    typeSentence("gj4")
    _ = testHandler.triageInput(event: Self.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.lettersTone)
    testSession.switchState(.ofAbortion())
    // 同前文（句首）：直接呈現 gjˋ。
    typeSentence("gj4")
    #expect(testSession.state.type == .ofInputting)
    #expect(generateDisplayedText() == "gjˋ")
    #expect(testHandler.assembler.actualKeys == ["ㄕㄨˋ"])
    #expect(testHandler.assembler.cursor == 1)
    // 自動套用不重複計數。
    let db = try #require(LMAssembly.LMInstantiator.learningDB)
    #expect(db.interpretations(keyseq: "gj4", context: "", scope: "").first?.count == 1)
    testSession.switchState(.ofAbortion())
    // 不同前文（前面有 ㄉㄨㄥ）：不套用。
    typeSentence("2j/ ")
    typeSentence("gj4")
    #expect(testHandler.assembler.actualKeys == ["ㄉㄨㄥ", "ㄕㄨˋ"])
    #expect(!generateDisplayedText().hasSuffix("gjˋ"))
    testSession.switchState(.ofAbortion())
    // 陰平（空白鍵）路徑：記住 raw-keys 後重打 `2j/␠` 直接呈現 `2j/ `。
    typeSentence("2j/ ")
    _ = testHandler.triageInput(event: Self.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.rawKeys)
    #expect(generateDisplayedText() == "2j/ ")
    testSession.switchState(.ofAbortion())
    typeSentence("2j/ ")
    #expect(generateDisplayedText() == "2j/ ")
    #expect(testHandler.assembler.actualKeys == ["ㄉㄨㄥ"])
  }

  /// 拆分與合併的記憶也會在打字時套用（auto-split 路徑）。
  @Test
  func test_IH612_RememberedSplitAndMergeApplyOnTyping() throws {
    guard let testHandler, let testSession else {
      Issue.record("Test handler or session is nil.")
      return
    }
    let restore = prepareAlternativesEnvironment()
    defer { restore() }
    // 拆分：記住 ru4 → split:1。
    typeSentence("ru4")
    _ = testHandler.triageInput(event: Self.dataArrowLeft.asEvent)
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.split(1))
    testSession.switchState(.ofAbortion())
    typeSentence("ru4")
    #expect(testHandler.assembler.actualKeys == ["r", "ㄧˋ"])
    testSession.switchState(.ofAbortion())
    // 合併：記住 our＋u4 → merge:1（keyseq ouru4），重打 ouru4 得到 ou＋ㄐㄧˋ。
    #expect(testHandler.insertEnglishSegmentIntoAssembler("our"))
    try testHandler.assembler.insertKey("ㄧˋ")
    testHandler.assembler.cursor = 1
    testSession.switchState(testHandler.generateStateOfInputting())
    _ = testHandler.triageInput(event: Self.dataArrowUp.asEvent)
    try applyAlternative(token: AlternativeToken.merge(1))
    #expect(testHandler.currentLM.fetchInterpretationToken(keyseq: "ouru4", context: "") == AlternativeToken.merge(1))
    testSession.switchState(.ofAbortion())
    typeSentence("ouru4")
    #expect(testHandler.assembler.actualKeys == ["ou", "ㄐㄧˋ"])
  }
```

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter --filter "test_IH61[12]" 2>&1 | tail -20
```
Expected: 編譯成功但斷言失敗（重打後顯示的是一般候選而非記住的字面／拆分）。

- [ ] **Step 3: 比對器（`InputHandler_Alternatives.swift` 末尾追加）**

```swift
// MARK: - 打字時套用已記住的解讀（參考規格 8.6）

extension InputHandlerProtocol {
  /// 音節剛入格（游標在其後方）時，以（原始鍵序, 前文）查詢記住的解讀 token，命中即直接套用。
  /// 合併類優先：前一節點為英文節點時，先以「英文 key＋音節鍵序」查詢。
  /// english／phonetic 由既有的空白鍵判定處理，這裡不動。回傳是否有套用。
  /// - Parameter rawKeys: 本音節的原始鍵序含聲調鍵字面（陰平為尾端半形空白）。
  @discardableResult
  func applyRememberedAlternativeIfAny(rawKeys: String) -> Bool {
    guard isAlternativeListAvailable else { return false }
    let keys = assembler.actualKeys
    let syllableOffset = assembler.cursor - 1
    guard keys.indices.contains(syllableOffset) else { return false }
    let normalizedRawKeys = rawKeys.lowercased()
    guard !normalizedRawKeys.isEmpty else { return false }
    if let letters = englishNodeKey(endingAt: syllableOffset),
       let token = currentLM.fetchInterpretationToken(
         keyseq: letters + normalizedRawKeys,
         context: precedingContextText(beforeKeyOffset: syllableOffset - 1)
       ),
       AlternativeToken.mergeLength(of: token) != nil {
      let target = AlternativeTarget(
        keyOffset: syllableOffset - 1,
        keyCount: 2,
        segmentIndex: displaySegmentIndex(containingKeyOffset: syllableOffset)
      )
      guard let item = alternativeItems(for: target).first(where: { $0.token == token }) else { return false }
      return applyAlternative(item, target: target, learn: false, respectCursorPreference: false)
    }
    guard let token = currentLM.fetchInterpretationToken(
      keyseq: normalizedRawKeys,
      context: precedingContextText(beforeKeyOffset: syllableOffset)
    ) else { return false }
    guard token != AlternativeToken.english, token != AlternativeToken.phonetic else { return false }
    let target = AlternativeTarget(
      keyOffset: syllableOffset,
      keyCount: 1,
      segmentIndex: displaySegmentIndex(containingKeyOffset: syllableOffset)
    )
    guard let item = alternativeItems(for: target).first(where: { $0.token == token }) else { return false }
    return applyAlternative(item, target: target, learn: false, respectCursorPreference: false)
  }
}
```

- [ ] **Step 4: 三個掛接點（`Typewriter_MixedAlphanumerical.swift`）**

1. 聲調鍵單音節路徑（`if fullInput.count <= maxSingleSyllableKeyCount, hasNoDestructiveOverwrite {` 區塊內），在
```swift
              handler.composer.clear()
              handler.mixedAlphanumericalBuffer.removeAll()
```
之後、`var inputting = handler.generateStateOfInputting()` 之前加入：
```swift
              // 曾在替代文字列記住此鍵序＋前文的解讀 → 直接套用（參考規格 8.6）。
              handler.applyRememberedAlternativeIfAny(rawKeys: fullInput)
```

2. 空白鍵（陰平）路徑：把
```swift
        let handled = typewriter.handle(input)
        if handled == true { return true }
```
改為
```swift
        let handled = typewriter.handle(input)
        if handled == true {
          // 陰平音節剛入格：套用記住的解讀（鍵序以半形空白結尾）。
          if handler.applyRememberedAlternativeIfAny(rawKeys: originalMixedBuffer + " ") {
            session.switchState(handler.generateStateOfInputting())
          }
          return true
        }
```

3. auto-split 路徑：`applyAutoSplitCandidate` 簽名改為
```swift
  private func applyAutoSplitCandidate(
    _ selectedCandidate: AutoSplitCandidate,
    rawSuffix: String,
    inputInvalid: Bool,
    session: Session
  )
    -> Bool {
```
`tryAutoSplitASCIIAndPhoneticSuffix` 的呼叫改為
```swift
    return applyAutoSplitCandidate(
      selectedCandidate,
      rawSuffix: String(fullInput.suffix(selectedCandidate.suffixLength)),
      inputInvalid: inputInvalid,
      session: session
    )
```
並在 `applyAutoSplitCandidate` 的兩個分支中，各自的
```swift
      handler.composer.clear()
      handler.mixedAlphanumericalBuffer.removeAll()
```
之後加入
```swift
      handler.applyRememberedAlternativeIfAny(rawKeys: rawSuffix)
```
（英文節點入格分支與回退分支各一次；回退分支已先遞交中文，此時組字器只剩本音節，比對器仍以句首前文查詢。）

- [ ] **Step 5: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 131 tests（129＋IH611、IH612）全部通過，無 warning／error。若 `test_IH612` 的 `ouru4` 得到 `["our", "ㄧˋ"]`，表示 auto-split 選了 our＋ㄧˋ 但合併比對未觸發：檢查 auto-split 分支是否兩處都加了比對器、以及 `englishNodeKey(endingAt:)` 對剛插入的英文節點是否回傳 key；不要改 auto-split 的取捨邏輯。

- [ ] **Step 6: Commit**

```bash
git add Packages/vChewing_Typewriter
git commit -m "Typewriter // Alternatives: Apply remembered interpretation tokens while typing.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 7: MainAssembly — 候選窗 delegate、粗底線、設定面板

**Files:**
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/SessionController/InputSession_Delegates.swift:99-110,178-190,286-290`
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/IMEStateParsed4Darwin.swift:92-100,215-224`
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/Settings/SettingsCocoa/VwrSettingsPaneCocoaBehavior.swift:101-104`
- Modify: `Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/Settings/SettingsUI/VwrSettingsPaneBehavior.swift:29-32`
- Test: `Packages/vChewing_MainAssembly4Darwin/Tests/MainAssembly4DarwinTests/MainAssemblyTests_Alternatives.swift`（新）

**Interfaces:**
- Consumes: Task 1 的 `StateType.ofAlternatives`、`IMEStateData.alternativeTarget`、`UserDef.kShowAlternativesOnCursorMove`；Task 5 的 `inputHandler.applyAlternative(at:)`；既有 `IMEStateParsed4Darwin.AttrStrULStyle`、`UserDef.renderCocoa(fixWidth:prefUITab:)`／`renderUI()`。
- Produces: 無新 API；`InputSession` 在 `.ofAlternatives` 狀態的 delegate 行為（橫向、單行、無右鍵選單、標題「替代文字」、點選套用）。

- [ ] **Step 1: 寫失敗的測試**

建立 `MainAssemblyTests_Alternatives.swift`：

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

// MARK: - 替代文字列（↑）：Darwin 端

extension MainAssemblyTests {
  private static let underlineKey = NSAttributedString.Key(rawValue: "NSUnderline")

  /// 目標段落以粗底線標示（`.ofAlternatives` 與帶 `alternativeTarget` 的 `.ofInputting`），其餘單線。
  @Test
  func test_Alternatives_TargetSegmentUsesThickUnderline() throws {
    let target = AlternativeTarget(keyOffset: 1, keyCount: 1, segmentIndex: 1)
    let state = IMEState.ofAlternatives(
      candidates: [(["ㄕㄨˋ"], "ㄕㄨˋ")],
      displayTextSegments: ["我", "數"],
      cursor: 1,
      target: target
    )
    let attributed = IMEStateParsed4Darwin(state).attributedString
    #expect(attributed.string == "我數")
    #expect(attributed.attribute(Self.underlineKey, at: 0, effectiveRange: nil) as? Int
      == IMEStateParsed4Darwin.AttrStrULStyle.single.rawValue)
    #expect(attributed.attribute(Self.underlineKey, at: 1, effectiveRange: nil) as? Int
      == IMEStateParsed4Darwin.AttrStrULStyle.thick.rawValue)
    var inputting = IMEState.ofInputting(displayTextSegments: ["我", "數"], cursor: 2)
    #expect(IMEStateParsed4Darwin(inputting).attributedString.attribute(Self.underlineKey, at: 1, effectiveRange: nil) as? Int
      == IMEStateParsed4Darwin.AttrStrULStyle.single.rawValue)
    inputting.data.alternativeTarget = target
    #expect(IMEStateParsed4Darwin(inputting).attributedString.attribute(Self.underlineKey, at: 1, effectiveRange: nil) as? Int
      == IMEStateParsed4Darwin.AttrStrULStyle.thick.rawValue)
  }

  /// `.ofAlternatives` 時候選窗橫向、單行、無右鍵選單，標題為替代文字；`.ofCandidates` 不受影響。
  @Test
  func test_Alternatives_DelegateForcesHorizontalSingleLineWindow() throws {
    let originalState = testSession.state
    let originalHorizontal = testSession.prefs.useHorizontalCandidateList
    defer {
      testSession.prefs.useHorizontalCandidateList = originalHorizontal
      testSession.state = originalState
    }
    testSession.prefs.useHorizontalCandidateList = false // 使用者偏好縱向選字窗。
    let target = AlternativeTarget(keyOffset: 0, keyCount: 1, segmentIndex: 0)
    testSession.state = IMEState.ofAlternatives(
      candidates: [(["ㄕㄨˋ"], "gjˋ"), (["ㄕㄨˋ"], "gj4")],
      displayTextSegments: ["數"],
      cursor: 0,
      target: target
    )
    #expect(testSession.isCandidateState)
    #expect(!testSession.isVerticalCandidateWindow)
    #expect(testSession.isCandidateWindowSingleLine)
    #expect(!testSession.isCandidateContextMenuEnabled)
    #expect(testSession.candidateToolTip(shortened: false).contains("Alternatives"))
    #expect(testSession.candidateToolTip(shortened: true) == "↕")
    #expect(testSession.candidatePairs(conv: false).map(\.value) == ["gjˋ", "gj4"])
    // 一般選字窗仍依偏好縱向。
    testSession.state = IMEState.ofCandidates(
      candidates: [(["ㄕㄨˋ"], "數")], displayTextSegments: ["數"], cursor: 0
    )
    #expect(testSession.isVerticalCandidateWindow)
  }

  /// 設定面板：新偏好有 metadata、可渲染、可透過 PrefMgr 讀寫。
  @Test
  func test_Alternatives_PreferenceRendersAndRoundTrips() throws {
    let original = PrefMgr.shared.showAlternativesOnCursorMove
    defer { PrefMgr.shared.showAlternativesOnCursorMove = original }
    #expect(UserDef.kShowAlternativesOnCursorMove.metaData != nil)
    #expect(UserDef.kShowAlternativesOnCursorMove.renderCocoa(fixWidth: 400, prefUITab: .tabBehavior) != nil)
    PrefMgr.shared.showAlternativesOnCursorMove = true
    #expect(testSession.prefs.showAlternativesOnCursorMove == true)
    PrefMgr.shared.showAlternativesOnCursorMove = false
    #expect(testSession.prefs.showAlternativesOnCursorMove == false)
  }
}
```

若 `testSession.state` 不可直接指派（編譯錯誤 setter inaccessible），改用 `testSession.switchState(...)` 並在 defer 以 `testSession.switchState(.ofAbortion())` 收尾；若 `renderCocoa` 的回傳型別不是 Optional，把該行改為 `_ = UserDef.kShowAlternativesOnCursorMove.renderCocoa(...)`。

- [ ] **Step 2: 執行測試確認失敗**

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin --filter test_Alternatives 2>&1 | tail -20
```
Expected: 三個測試中至少粗底線與 delegate 兩個斷言失敗（目前 `.ofAlternatives` 沒有粗底線、`isVerticalCandidateWindow` 為 true、tooltip 為空）。

- [ ] **Step 3: `InputSession_Delegates.swift`**

1. `isVerticalCandidateWindow` 改為：
```swift
  public var isVerticalCandidateWindow: Bool {
    // 替代文字列一律橫向（直排輸入時仍為縱向）。
    if state.type == .ofAlternatives { return isVerticalTyping }
    return isVerticalTyping
      || !prefs.useHorizontalCandidateList
      || isServiceMenuState
  }
```
2. `isCandidateWindowSingleLine` 的條件列表末尾加入 `|| state.type == .ofAlternatives`。
3. `candidateToolTip(shortened:)` 開頭加入：
```swift
    if state.type == .ofAlternatives {
      return shortened ? "↕" : "i18n:Alternatives.windowTitle".i18n
    }
```
4. `candidatePairSelectionConfirmed(at:)` 在 `case .ofCandidates where …` 之前加入：
```swift
    case .ofAlternatives where (0 ..< state.candidates.count).contains(index):
      _ = inputHandler.applyAlternative(at: index)
      switchState(inputHandler.generateStateOfInputting())
```

- [ ] **Step 4: 粗底線（`IMEStateParsed4Darwin.swift`）**

`extension IMEStateData` 內的 `getAttributedStringNormal(_:)` 改為：
```swift
  public func getAttributedStringNormal(
    _ converter: ((String) -> String)?
  )
    -> NSAttributedString {
    // 替代文字列的目標段落以粗底線標示（被動預覽與聚焦層皆適用）。
    let thickIndex = alternativeTarget?.segmentIndex
    return IMEStateParsed4Darwin.AttrStrULStyle.pack(
      displayTextSegments.enumerated().map { index, segment in
        (converter?(segment) ?? segment, index == thickIndex ? .thick : .single)
      }
    )
  }
```
`IMEStateParsed4Darwin` struct 內同名的 `getAttributedStringNormal(_:)`（約第 92 行）改為轉呼叫：
```swift
  public func getAttributedStringNormal(
    _ converter: ((String) -> String)?
  )
    -> NSAttributedString {
    state.data.getAttributedStringNormal(converter)
  }
```

- [ ] **Step 5: 設定面板**

`VwrSettingsPaneCocoaBehavior.swift`，在 `UserDef.kEnglishLexiconDetectionEnabled.renderCocoa(...)` 呼叫之後加入：
```swift
              UserDef.kShowAlternativesOnCursorMove.renderCocoa(
                fixWidth: innerContentWidth,
                prefUITab: .tabBehavior
              )
```
`VwrSettingsPaneBehavior.swift`，在 `UserDef.kEnglishLexiconDetectionEnabled.renderUI()` 之後加入：
```swift
        UserDef.kShowAlternativesOnCursorMove.renderUI()
```

- [ ] **Step 6: 執行測試確認通過**

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin --filter "test_Alternatives|SettingsUI" 2>&1 | tail -12
```
Expected: 全部 PASS。

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 74 tests（71＋3）通過，無 warning／error。

- [ ] **Step 7: Commit**

```bash
git add Packages/vChewing_MainAssembly4Darwin
git commit -m "MainAssembly // Alternatives: Render the alternatives window horizontally and mark the target segment.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 8: 文件

**Files:**
- Modify: `Docs-MixedInput-EnglishLexicon-UserGuide.md`（在第 9 節之後新增第 10 節）
- Modify: `algorithm.md`（「使用者學習資料庫」與「其他輸入法學習資料匯入」條目之後加入一條）

- [ ] **Step 1: 使用者指南新增第 10 節（附加在檔案末尾）**

```markdown

---

## 10. 替代文字列（↑）

### 10.1 這是什麼

混合輸入時，同一串按鍵常有不只一種解讀。替代文字列把游標後方那個段落（一個中文音節或一個英文詞）的「其他解讀」列出來，讓你一鍵改掉、並記住這次選擇。

### 10.2 操作

- **預覽**：← → 把游標移到某個段落之前時，組字區上方的提示列會顯示「替代文字：…」，該段落以粗底線標示。這一層不改變任何按鍵行為，繼續打字或移動游標即消失。可在「行為設定」關閉「游標移入段落時顯示替代文字」；關閉後仍可用 ↑ 開啟。
- **選取**：按 ↑ 進入替代文字列（橫向候選窗）：← → 移動、Enter 或選字鍵套用、Esc 或再按 ↑ 關閉、↓ 改開一般候選窗。直排輸入時 ↑↓ 與 ←→ 互換。
- **套用後**：該段落就地換成所選解讀並鎖定（後續組句不會改回）；可能一段變兩段（字母前綴＋中文）。游標依「選字後移動游標」偏好處理。

### 10.3 清單內容（以大千排列 `ji3`＝我 為例）

| 類別 | 例 | 說明 |
| --- | --- | --- |
| 注音文 | ㄨㄛˇ | 該音節的注音符號原樣（陰平無調號） |
| 字母前綴＋較短音節的字 | j嚄 | 把前面幾個鍵當字母、剩下的鍵組成較短音節（須詞庫有字） |
| 字母＋調號 | jiˇ | 鍵位字母加上調號符號（陰平不列） |
| 原始鍵 | ji3 | 鍵位字母加上聲調鍵本身（陰平為空白） |
| 跨段合併 | cal鳥 | 游標停在「英文詞＋中文音節」交界（`call│你`）時，把英文詞尾端字母併入該音節 |

英文詞段落（如 `ai`）的替代文字為其注音解讀（摸），與候選窗的中英互換一致。

### 10.4 學習

套用一次即記住「原始鍵序＋前一個字詞」對應的解讀；之後同鍵序在同一前文之後出現時，音節一入格就直接以該解讀呈現（例：在句首把 `ji3` 換成 `jiˇ` 之後，再在句首打 `ji3` 直接得到 `jiˇ`；在「你」後面打則仍是「我」）。與英文詞的解讀偏好共用同一份學習資料庫（全域與目前程式各一份，20 天閒置減半），「清除選字記憶」會一併清空。

### 10.5 限制

- 只在「注音／英數混合輸入」開啟、且使用靜態注音排列（大千、倚天、IBM 等）時提供；拼音與許氏、倚天26 等動態排列無法反查鍵位，不提供。
- 英文詞在組字區內是一個整體，游標不能停在單詞中間；因此「字母段中間」的跨段合併以「英文詞＋音節交界」的合併類呈現。
- 目標段落的標示是粗底線（macOS 標記文字不支援自訂顏色與波浪線）。
- 學習需要「英文詞彙偵測」開啟（與英文詞的解讀偏好共用守門）；關閉時仍可套用字面解讀，只是不記住。
- 系統驗證對話框（`com.apple.SecurityAgent`）內不記錄。
```

- [ ] **Step 2: `algorithm.md`**

在「其他輸入法學習資料匯入」條目之後加入：

```markdown
- **替代文字列（↑）**（`AlternativeListBuilder.swift`＋`InputHandler_Alternatives.swift`）：混合輸入下，
  游標後方的音節以靜態排列鍵位反查原始鍵序，純函式枚舉「注音文／字母前綴＋較短音節的字／字母＋調號／
  原始鍵／前一英文節點尾字母併入」五類解讀；被動層以 tooltip 預覽並粗底線標示目標，↑ 進入
  `.ofAlternatives` 狀態由候選窗橫向呈現。套用沿用 dropKey／insertKey／`withSpecified` 釘選，字面解讀
  以執行期字面 gram（分數 −114）暫存。所選解讀以結構化 token（`bopomofo`、`letters-tone`、`raw-keys`、
  `split:<i>`、`merge:<i>`；A 的 `english`／`phonetic` 為特例）連同前文寫入使用者學習資料庫，
  聲調鍵確認音節時查（原始鍵序, 前文）命中即直接套用。
```

- [ ] **Step 3: Commit**

```bash
git add Docs-MixedInput-EnglishLexicon-UserGuide.md algorithm.md
git commit -m "Docs // Alternatives: Document the alternative text list.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>"
```

---

### Task 9: 全量驗證與實機檢查

**Files:** 無新增；只執行與檢查。

- [ ] **Step 1: 四個套件的完整測試**

Run:
```bash
swift test --package-path Packages/vChewing_LangModelAssembly 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 16、20、129 全部通過。

Run:
```bash
swift test --package-path Packages/vChewing_Typewriter 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 131 tests passed（114＋IH601～IH612＋5 個 builder 測試）。

Run:
```bash
swift test --package-path Packages/vChewing_MainAssembly4Darwin 2>&1 | grep -E "Test run with|warning:|error:"
```
Expected: 74 tests passed。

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
Expected: `installed`。切回唯音時系統會自動啟動新版；確認 `~/Library/Logs/DiagnosticReports/` 沒有新增 `vChewing-*.ips`。

- [ ] **Step 3: 實機檢查（由使用者在鍵盤前操作）**

「行為設定」確認「注音／英數混合輸入」與「英文詞彙偵測」開啟、新開關（標題暫為 `i18n:UserDef.kShowAlternativesOnCursorMove.shortTitle`）開啟。在任一文字框：

1. 打 `ji3`，按 ← ：提示列出現「替代文字：ㄨㄛˇ ／ j嚄 ／ jiˇ ／ ji3　↑」（拆分項依原廠詞庫可能不同），「我」為粗底線。
2. 按 ↑：橫向候選窗標題「替代文字」；→ 到 `jiˇ`、Enter：組字區變 `jiˇ`；繼續打 `su3` 不影響 `jiˇ`。
3. Esc 清空後再打 `ji3`：直接出現 `jiˇ`（學習生效）；打 `su3` 後再打 `ji3`：出現「我」（前文不同）。
4. 打 `ji3callsu3`，← 移到 `call│你`：清單含 `cal鳥`（參考規格 #45）。
5. 關閉新開關：← 不再預覽，↑ 仍可開啟；關閉混合輸入：↑ 恢復為開啟一般候選窗。

- [ ] **Step 4: 最終 git 狀態**

Run:
```bash
git status --short && git log --oneline -10
```
Expected: 工作樹乾淨（`spec/` 內只剩未追蹤的 `.md`），commit 全在本機。**不執行 `git push`。**
