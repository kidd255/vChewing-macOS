# 唯音「注音／英文混合輸入」個人強化功能：使用說明

| 項目 | 內容 |
| --- | --- |
| 文件性質 | 個人實作功能的使用說明（獨立於唯音官方文件） |
| 對應分支 | `feat/mixed-alphanumerical-english`（fork：`kidd255/vChewing-macOS`） |
| 撰寫日期 | 2026-07-07 |
| 相關文件 | `Docs-ASUS-SmartInput-MixedInput-PRD.md`（需求分析原始文件） |

---

## 1. 功能總覽

在唯音既有的「注音／英數混合輸入」基礎上，新增了五個能力：

1. **內建英文詞頻表**：隨輸入法內建約 2.5 萬常用英文詞（含詞頻權重），作為中英判斷與候選排序的依據。
2. **英文段落入格**：偵測為英文的段落不再立刻送出，而是以「英文節點」留在組字區，與注音節點混排，按 Enter 才一次送出全句（例：`我等等call你`）。
3. **候選窗中英互換**：在英文節點上呼出候選窗可換大小寫變體或「改回注音解讀」；在陰平單讀音的中文節點上可換回「英文原文」。
4. **解讀偏好記憶**：手動互換過的字母序列會被記住（如把 `ai` 從「摸」換成英文一次，之後打 `ai ` 直接出英文）。
5. **英文詞條可編輯**：與中文詞條共用同一套詞庫編輯機制（標記加詞、候選窗快捷鍵、語彙編輯分頁）。

---

## 2. 啟用方式

到「偏好設定 →**行為設定**」分頁：

1. 開啟「**注音／英數混合輸入**」（既有開關）；
2. 其下方的新開關（英文詞彙偵測）**預設已開啟**——注意：這個開關的標題目前會顯示原始鍵字串 `i18n:UserDef.kEnglishLexiconDetectionEnabled.shortTitle`，因為翻譯需在 `vChewing-VanguardLexicon` 模板倉庫補上（待辦）。想暫時停用新功能（退回舊版混輸行為）就把它關掉。

---

## 3. 日常輸入

### 3.1 中英連打（免空白鍵）

直接連續打，不用按 Shift 也不用空白：

```
w/o8 2/6 2/6 callsu3   →   組字區顯示「我等等call你」→ Enter 送出
```

英文段落（`call`）由切分引擎自動辨識並入格，前後注音照常組字。

### 3.2 空白鍵確認英文詞

打完英文字母後按 **Space**，該詞以「詞節點＋空白節點」入格（輸出文字保有詞距）：

```
iphone␣ → 組字區「iphone 」（未送出）
hello␣world␣ → 組字區「hello world 」
```

### 3.3 歧義序列的預設行為（重要）

字母序列**恰好能組成合法注音**時（如 `ai`＝ㄇㄛ、`wu`＝ㄊㄧ），Space 確認**一律預設注音解讀**（首次會出中文）。這是刻意設計：保障「所有注音讀音皆可輸入」。要輸出英文時：

1. 呼出候選窗選英文原文（見 3.4）——**只需要做一次**；
2. 之後同一序列會直接以英文呈現（解讀偏好記憶，見第 5 節）。

### 3.4 候選窗中英互換

游標停在目標節點上（注意：Space 確認後游標在尾端空白節點之後，需**先按一次 ←**），按 ↓ 呼出候選窗：

- **英文節點上**：列出大小寫變體（`iphone`／`Iphone`／`IPHONE`）、自訂詞條形（如 `iPhone`）、以及「注音重解讀」候選（若字母序列可解為注音）；
- **陰平單讀音中文節點上**：若其鍵序反查為已知英文詞，會多列「英文原文」候選。

選擇跨解讀候選後節點就地替換，並記住偏好。

### 3.5 其他操作

- **BackSpace 於英文節點**：逐字母回退（節點重開為緩衝），不會整詞消失；
- **大小寫**：照打即保留（`This`、`macOS`）；大寫字母明確代表 ASCII 意圖；
- **Enter**：送出整個組字區（中英混排一次出）。

---

## 4. 編輯英文詞條（三種方式）

英文詞條與中文詞條**共用同一份使用者詞庫檔**，格式：`顯示值 key 權重`，key 為**全小寫字母串**。

### 4.1 標記加詞（最快）

組字區內：`Shift+←`（或 `Shift+→`）標記英文節點 → `Enter` 寫入詞庫。

- 標記範圍含頭尾空白節點時會自動修剪；
- 長英文詞（超過選字長度上限的字元數）以「詞」為單位計，照樣可加。

### 4.2 候選窗快捷鍵

候選窗開啟、高亮目標候選時：

| 快捷鍵 | 作用 |
| --- | --- |
| `⌥⌘=` | 加權（下次排更前，寫入使用者片語） |
| `⌥⌘-` | 降權 |
| `⌥⌘⌫` | 濾除（不再出現，寫入濾除表） |

英文候選（含大小寫變體）全部適用。

### 4.3 語彙編輯分頁（批次管理）

選單列唯音圖示 → 偏好設定 →「**語彙編輯**」分頁：

1. 上方選繁／簡模式與資料類型（使用者片語／濾除表／置換表／關聯詞語）；
2. 下方表單新增：詞語＝`iPhone`、讀音＝`iphone`、權重＝`-3.0`（負數，越接近 0 越優先；內建詞頻多在 -4～-6）；
3. 或直接編輯中間的整份文字。

### 4.4 直接改檔案（進階）

```
~/Library/Containers/org.atelierInmu.inputmethod.vChewing/Data/Library/Application Support/vChewing/userdata-cht.txt
```

末尾加一行如 `iPhone iphone -3.0`。改完若沒生效，把輸入法切走再切回（強制重載）。

---

## 5. 學習機制

- **解讀偏好記憶**：候選窗互換中／英解讀一次即記住（上限 256 筆，JSON 檔與 POM 資料同目錄：`vChewing_interpretation-preference-data.json`，繁簡共用）；
- **選字學習（POM）**：在英文節點上選過的大小寫變體／自訂形，之後同語境優先呈現；
- **執行期詞**：打過的非詞庫英文字串暫存於記憶體（上限 64 個，重啟即忘）；要永久保留請用第 4 節任一方式加入詞庫。

---

## 6. 已知限制

1. **內建詞頻表不可編輯**（App 內唯讀資源；自訂請走使用者詞庫）；詞頻語料為 2008 年 Google 語料，缺新詞（如 `iphone`）——加一筆使用者詞條即可補。
2. **僅支援注音**靜態排列的反查（許氏、倚天26 等動態排列不提供「中文節點→英文原文」的互換候選）；拼音模式沿用舊行為。
3. **英文功能開啟時**，「英文字母＋空白（陰平）」的切分要求後綴是真實國語音節——注音文單符（如單獨的ㄍ）想接在英文後面時需改用聲調鍵確認。
4. **i18n 待補**：新設定開關的標題、語彙編輯「?」按鈕的英文詞條格式範例，翻譯都需在 `vChewing-VanguardLexicon` 模板倉庫補上。
5. 濾除表等其它資料類型的英文 key 行為未逐一驗證（使用者片語與濾除表已有測試覆蓋）。

---

## 7. 疑難排解

| 症狀 | 處置 |
| --- | --- |
| 打字沒反應／系統變慢 | 檢查 `~/Library/Logs/DiagnosticReports/` 有無新的 `vChewing-*.ips`；有的話是崩潰循環，回報堆疊 |
| 詞條加了沒生效 | 輸入法切走再切回（重載詞庫）；確認 key 是全小寫字母 |
| 候選窗沒有英文相關候選 | 確認游標真的停在目標節點上（Space 後先按 ←）；確認行為設定裡兩個開關都開著 |
| 想完全退回舊行為 | 關閉英文詞彙偵測開關（kill-switch），或連混合輸入一起關 |

---

## 8. 技術附錄

### 8.1 本功能的 commit 序列（fork 分支；已 rebase 至上游 4.5.4）

```
5531ea16 LMAssembly // EnglishWords: Add bundled English word-frequency sub-LM.
40d22263 Typewriter // MixedAlphanumerical: Lexicon-assisted CN/EN detection on Space.
68ac9387 Typewriter, LMAssembly // MixedAlphanumerical: English segments enter the grid.
3c6e8f8d Typewriter // CandidateWindow: Cross-interpretation CN/EN swap candidates.
d77dea16 Typewriter, LMAssembly // MixedAlphanumerical: CN/EN interpretation preference memory.
337e288d Shared, MainAssembly, Typewriter // EnglishLexicon: Pref wiring + phonetic-default policy.
24b828ec LMAssembly, BundleApps // EnglishWords: Fix IME crash loop from missing resource bundle.
067aa6b4 LMAssembly // EnglishWords: Fix MainActor isolation traps on background queues.
72378070 LMAssembly // EnglishWords: Test user-phrase entries with English keys.
5f2bc7a9 Typewriter // MixedAlphanumerical: Don't tear known whole-word English on Space.
69102b75 Shared, Typewriter, MainAssembly // EnglishLexicon: Editing paths for English user phrases.
```

### 8.2 關鍵檔案

- 詞頻資料：`Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/Resources/EnglishWordFrequencies.txt`
- 英文 sub-LM 與偏好記憶：`LMInstantiator_EnglishWordsExtension.swift`、`SubLMs/lmInterpretationPreference.swift`
- 偵測與入格：`Packages/vChewing_Typewriter/.../Typewriter_MixedAlphanumerical.swift`
- 候選互換：`Packages/vChewing_Typewriter/.../InputHandler_CrossInterpretationSwap.swift`
- 架構說明：`algorithm.md` 的「注音／英文混合輸入」小節

### 8.3 建置與安裝（本機開發）

```sh
swift package --allow-writing-to-package-directory bundle-apps -- --debug
rm -rf ~/Library/Input\ Methods/vChewing.app
ditto Build/Products/Debug/vChewing.app ~/Library/Input\ Methods/vChewing.app
killall vChewing   # 切回唯音時系統會自動啟動新版
```

安裝後建議確認 `~/Library/Logs/DiagnosticReports/` 沒有新增崩潰報告。
