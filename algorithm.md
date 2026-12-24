# 唯音（vChewing）演算法說明

本文件說明唯音（vChewing）在 macOS 上的核心演算法與模組分工，涵蓋：注音符號（ㄅㄆㄇㄈ）與鍵盤配置、輸入態械（FSM）、組句引擎（Homa，採用 DAG 動態規劃），以及語言模型匯流（LangModelAssembly）和字典資料來源（Source/Data 子模組）。

## 建置與測試

詳細建置與測試請見根目錄 AGENTS.md。
- 開發環境：macOS 14.7+、Xcode 15.3+（Swift toolchain）。
- 執行環境：本倉庫內之 Xcode 工程以 macOS 12+ 為目標；低版本 macOS (10.9 Mavericks) 支援則另有專案手動維護。
- 單元測試：各 Swift Package 於 Packages/ 下以 Swift Testing / XCTest 進行；Linux 上可直接在 Typewriter、Homa 等套件執行 `swift test`。

---

## 目錄

- [整體架構與資料流](#整體架構與資料流)
  - [關鍵模組](#關鍵模組)
  - [事件到輸出的基本流程](#事件到輸出的基本流程)
- [注音組字：Tekkon](#注音組字tekkon)
  - [鍵盤配置與按鍵映射](#鍵盤配置與按鍵映射)
  - [音節合法化與組音規則](#音節合法化與組音規則)
- [打字管理器 Typewriter 與輸入態械管理](#輸入態械typewriter)
  - [KBEvent 轉換與分診](#kbevent-轉換與分診)
  - [IMEState 狀態與轉移](#imestate-狀態與轉移)
- [組句引擎：Homa（DAG 動態規劃）](#組句引擎homadag-動態規劃)
  - [資料模型](#資料模型)
  - [尋路演算法（PathFinder）](#演算法pathfinder)
  - [範例](#範例)
- [語言模型匯流：LangModelAssembly](#語言模型匯流langmodelassembly)
  - [子語言模型與分數](#子語言模型與分數)
  - [使用者選字與優先規則](#使用者選字與優先規則)
  - [關聯詞語與符號輸出](#關聯詞語與符號輸出)
- [字典與語料：Source/Data 子模組](#字典與語料sourcedata-子模組)
  - [生成工具與產物](#生成工具與產物)
- [關鍵檔案位置](#關鍵檔案位置)
- [延伸閱讀](#延伸閱讀)
- [文件版本與更新紀錄](#文件版本與更新紀錄)

---

## 整體架構與資料流

### 關鍵模組

- Packages/vChewing_MainAssembly4Darwin：IMK 進入點與整合（SessionCtl → InputSession）。InputSession 也參與態械管理。
- Packages/vChewing_Typewriter：輸入處理邏輯、態械與鍵盤事件分診；亦提供 `SessionCoreProtocol` 作為所有輸入法會話（含測試用 MockSession 與 Darwin SessionProtocol）的共用基底協定。
- Packages/vChewing_Tekkon：注音（ㄅㄆㄇㄈ）鍵盤與音節組合。
- Packages/vChewing_Homa：句子組裝（DAG-DP 動態規劃求最大分數路徑、候選覆寫與上下文鞏固）。
- Packages/vChewing_LangModelAssembly：語言模型匯流與資料來源整合。
- Source/Data：字典與語料的編譯器與產物（git 子模組）。

### 事件到輸出的基本流程

1. NSEvent 抵達 → MainAssembly 的 SessionCtl 收下並委派 InputSession。
2. InputSession 根據 KeyUp 與 KeyDown 的文脈關係事先決定某些行為（比如對 Shift 鍵的單擊行為的感知），然後將 KeyDown 轉 KBEvent 交給 Typewriter.InputHandler 分診。
3. Tekkon 組音（依使用者配置的鍵盤與容錯規則）得出合法注音鍵序列，由 InputHandler 將合法注音鍵序列塞入 Homa 引擎。
4. LangModelAssembly 依鍵序列回傳候選語元（unigram，含分數）。
5. Homa 以候選節點建立 DAG，用動態規劃求最大總分路徑，產出組句。此過程不依賴「Vertex Topological-Sort Relax」方法。
6. MainAssembly 依 IMEState 與結果更新 UI、提交輸出至目標應用。

---

## 注音組字：Tekkon

注拼並擊處理引擎「Tekkon (齊鐵恨)」提供鍵盤布局（如標準注音、倚天、許氏等）與音節組合規則，將鍵盤事件流轉為合法的注音鍵序列。

- 該引擎的並擊是指：聲母介母韻母可以亂序輸入，但聲調鍵確認音節組合。
- 非法鍵組會被拒收或等待補齊（如聲母後必須接介音/韻母；輕聲與聲調處理）。
- 支援多種鍵盤排列與使用者偏好（如「ㄓㄔㄕ」是否允許單獨作韻）。
- 產物是「鍵序列」，之後交由語言模型查詢。

> 關鍵檔案：Packages/vChewing_Tekkon/Sources/Tekkon/

---

## 打字管理器 Typewriter 與輸入態械管理

Typewriter 是可以在 Linux 系統下建置的 Swift Package，以一個比較小的工作範圍來集中處理輸入法的核心打字邏輯。其主要元件 `InputHandler` Protocol 把 UI 與輸入流程拆成可測的狀態與事件。

`SessionCoreProtocol` 亦定義於 Typewriter（`Session/SessionCoreProtocol.swift`），為所有輸入法會話（包含測試用 MockSession 與 Darwin 生產環境的 `SessionProtocol`）提供共用的 `switchState()` 與 `resetInputHandler()` 預設實作，避免在 Shared/Typewriter/MainAssembly 之間重複相同邏輯。

> 關鍵檔案：Packages/vChewing_Typewriter/Sources/Typewriter/

### KBEvent 轉換與分診

- SessionCtl 將 NSEvent 轉 KBEvent；
- InputHandler 根據 KBEvent 與目前 IMEState 決定：
  - 交由 Tekkon 組音、或
  - 觸發候選導覽、遞交（俗稱「上屏」）、撤銷等動作。

### IMEState 狀態與轉移

`SessionCoreProtocol`（定義於 Typewriter）提供 `switchState()` 與 `resetInputHandler()` 的預設實作，各平台 Session 僅需實作五個抽象方法（`commit`、`toggleCandidateUIVisibility`、`showTooltip`、`getMitigatedState`、`updateCompositionBufferDisplay`）。

- IMEState 是可序列化的邏輯狀態枚舉/結構，驅動：
  - 組字區內容與游標的記錄鏡照。
  - 候選視窗開關與列表。
  - 特殊模式（標點、數字小鍵盤、日期巨集）。
- 請以新增顯式狀態與轉移來擴展，不建議用旗標繞過既有流程。

---

## 組句引擎：Homa（DAG 動態規劃）

組句引擎「Homa」以 Swift 原生實作，將「鍵序列對應的所有候選語元」組成節點圖，使用動態規劃在 DAG 上找出最大總分路徑。2026 年 04 月下旬起，主線輸入流程已由 Megrez 遷移至 Homa；Homa 除了承接 DAG-DP 組句，亦直接提供候選覆寫、輪替、上下文鞏固與 POM 觀測資料生成 API。

### 資料模型

檔案位置：Packages/vChewing_Homa/Sources/Homa/
- Gram：單一候選（值＋分數，必要時可帶 previous 字段）。
- Node：某一段鍵序列對應的一組 Gram，含：
  - keyArray：覆蓋的鍵數。
  - grams：候選清單。
  - currentOverrideType / overridingScore：當前覆寫狀態與強制權重。
  - isExplicitlyOverridden：是否因使用者選字而覆寫。
- Segment：從某起點可用的多種節幅（length → Node）。
- GramInPath：回傳給外層的已選語元（值＋override 標記）。
- CandidatePair / CandidatePairWeighted：候選視圖與權重封裝。
- PerceptionIntel：POM 觀測資料，供 `LXPerceptor` 寫入記憶。

### 尋路演算法（PathFinder）

核心實作：Packages/vChewing_Homa/Sources/Homa/Homa_MainComponents/Homa_PathFinder.swift

#### 連續輸入的前文保護

Typewriter 在連續注音與拼音輸入時將 `revisableKeyCount` 設為組字器的 `maxSegLength`，以便比對偏好設定允許的最長詞。逐字選字、磁帶與獨立使用的 Homa 預設沿用原來的全句評分。

- Homa 以讀音區間快取節點。每次插入、刪除或改選只解除與編輯點相交的詞，重新定位兩側仍完整的詞。超出可回改長度的前文沿用到整詞結尾。
- 尾端單字可繼續組詞，例如「顆」變成「科技」。完整讀音已組成的多音節詞自下一次輸入起不可切開。「差異」後再打「ㄕˋ」，即使「意識」的個人次數很高，也不能改成「差意識」。
- 精確匹配要逐音符合實際輸入或該位置的替代讀音。較長候選可以涵蓋一或多個自動詞，但每個舊詞都必須在原位置保留相同文字和讀音，例如「差異」可以延伸成「差異性」。手選、強制覆寫與標點的區間不可延伸。
- 手動改選可拆開原詞，保留左右殘段。上下文建議（POM）只可改動兩個固定詞之間的開放區間，同時檢查實際起點與終點。剛形成的自動詞當次可接受建議，已延伸的舊詞與剛手選的詞立即受保護。
- 在選字窗預覽時只操作組字器副本。確認時依游標方向比對候選的實際起點，避免連續相同讀音選到另一個位置。主動重載詞庫時重新檢查既有節點。

#### 計算可調整區段的路徑

先檢查可調整區間整段能否直接命中。若字音及固定邊界都相容，立即返回。否則逐一比較允許的區間，跳過切入固定詞的起點與終點。每格先取完整比對的代表詞，部分注音保留原本的詞庫評分。各格可重疊，最後依最佳前驅回溯整句。

連續輸入的完整詞按下列順序比較切法，已指定的強制覆寫沿用 Homa 的覆寫分數。

1. 主分合計較高者優先。直接詞條以 UTF-16 長度 `n` 計，單碼元為 0，其餘取 `n²`。未學過的隱藏詞另扣 1。
2. 多音節詞的個人次數合計較高者優先。單音節不貢獻次數。
3. 詞數較少者優先。
4. 多碼元詞的詞頻合計較高者優先。可還原的外接詞頻使用 `lexicalCount`，缺少原始次數時以詞庫分數作後備。

華碩的靜態分析能確認比較順序，平方為依數學函式參數作的推定。原廠合成詞的特殊欄位 `k` 沒有完整對照，唯音直接命中的詞條按 `k = 0` 處理。版本 1 的 ASUS 轉換器只存 `log10(count / total)`，讀取時分主層和隱藏層各自假設最低頻為一次，只有未碰到底分且反算符合整數的詞頻才採用。外接檔始終唯讀。

#### 如何驗證連續注音

在 `Packages/vChewing_Typewriter` 下執行 `swift test --filter 'testExternalZhuyinKeepsChayiShiAfterBackspace|testBundledLexiconKeepsChayiShi'`。兩項測試都要有隨附的 `vChewing_external-lexicon-cht.sqlite` 才會重播真實資料。測試使用記憶體學習資料庫。另有獨立的合成詞庫測試，涵蓋高頻重疊詞、左右邊界與換詞。

在 macOS 可用大千鍵盤、繁中連續注音及已啟用的外接詞庫核對輸入視窗。下表的空格代表按一次空白鍵。

| 操作 | 預期結果 |
| --- | --- |
| 輸入 `t8 u4`，再打 `g4` | 先看到「差異」，再看到「差異是」 |
| 輸入 `ji3ap75 ru0 2k7t8 u4g4`，刪除末字並重打 `g4` | 「我們之間的差異」保持原樣，末尾重新出現「是」 |
| 開啟候選窗並移動反白，取消選字 | 原組字區恢復，沒有新增個人次數 |
| 確認候選，再按 Enter 送出 | 同一次選字只計一次，重開輸入法後保留 |

### 範例

鍵序列長度為 4 時，若在位置 0 有單字節點「A」、位置 2 有雙字節點「CD」，則可能最佳路徑為「A → B → CD」，總分為各節點分數加總。Homa 會透過 dp/parent 自動回溯得到該輸出序列。更多範例請洽 Homa 與 Typewriter 的單元測試。

---

## 語言模型匯流：LangModelAssembly

LangModelAssembly 對多個子語言模型進行匯整、去重、替換與增益調整，對外提供以「鍵序列」為鍵的 Homa Gram 陣列。

關鍵檔案：Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/

### 子語言模型與分數

常見子 LM（可視專案配置有所變動）：
- lmPlainBopomofo：ㄅ半注音對應單字/詞，使用倚天中文 DOS 環境原版候選字陳列順序。
- `LMExternalLexicon` 以唯讀模式查詢各輸入模式的外接 SQLite 詞庫。一般組句去重時優先保留使用者和原廠詞條，其次採用外接主層，最後才補入倚天保底字。複合讀音會保留各詞條實際匹配的讀音。隱藏層的候選可經手選學習，過濾清單仍然有效。
- lmCassette：磁帶模組，可以讀入 CIN2 格式的輸入法表格，也與 CIN1 相容。
- lmCoreEX / SQL 擴充：SQL/資料庫驅動的核心辭典。lmCoreEX 用於純文字格式的使用者片語辭典。
- lmReplacements：詞彙替換表（正規化、傳統/簡體外掛轉換之前後）
- lmAssociates：關聯詞語（含標點相依）
- LXPerceptor：感知覆寫（根據使用者交互行為暫調排序、給出 ngram 建議結果。）
- 擴充：日期時間等服務模式巨集、數字小鍵盤模式、符號表等（LMInstantiator_*）

各 gram 會帶有可加總的「分數」（通常是對數空間值或相容值），以利 Homa 做組句結果推算。

### 使用者選字與優先規則

- 一般注音選字窗先按詞長，再按候選與組字區對應起點的共同前綴長度排序。兩者都以 UTF-16 碼元計算，長者優先，平手保留原順序。固定順序、逐字選字、磁帶與就地輪替維持原順序。外接隱藏層另附在末端。
- 使用者對某鍵序列手動選擇某候選時，Typewriter 會要求 Homa 對該鍵序列上調該候選的優先級（或標記 explicit override），影響之後同鍵序列的排序。這期間可能會對任何影響該目的的 Node 使用指定的降權評分。
- 單音節與多音節的相對優先可藉由分數基準或「POM 所帶來的微幅增益」維持體感合理性，又避免壓制更長詞彙的組句。

### 關聯詞語與符號輸出

- 在特定條件（如結尾為標點、或 UI 提示）下，lmAssociates 會給出與當前輸出語境相關的下一步候選（含標點）。
- 這類候選可由 UI 以候選窗或熱鍵導覽。
- 關聯詞語功能不使用組字區。

### 注音／英文混合輸入（MixedAlphanumerical ＋ 英文詞頻）

混合輸入模式（偏好 `MixedAlphanumericalEnabled`）允許免按 Shift 連續輸入中英夾雜內容。
其判斷與資料流：

- **偵測層**（`Typewriter_MixedAlphanumerical.swift`）：以注拼槽「破壞性覆寫計數」
  啟發式偵測英文詞（如 call）、以 auto-split 把「ASCII 前綴＋注音後綴」切開（如
  `hello你好`）。零覆寫且可組成合法注音的字母序列（如 `ai` = ㄇㄛ）**一律預設注音
  解讀**，以維護「所有注音讀音皆可輸入」的鐵律。
- **英文詞頻資料**（偏好 `EnglishLexiconDetectionEnabled`，預設開啟；隨套件內建
  約 2.5 萬詞的詞頻表，權重落在原廠辭典的 (-10, 0) 區間）：啟用時英文段落以
  **單鍵節點**入格（key＝小寫字母串、value＝大小寫如實的原文），與注音節點同存
  於組字區直至遞交；Space 確認時以「詞節點＋空白節點」保留詞距。
- **候選窗跨解讀互換**（`InputHandler_CrossInterpretationSwap.swift`）：游標在英文
  節點上時，候選清單追加「注音重解讀」候選；游標在陰平單讀音節點上、且反查鍵序
  為已知英文詞時，追加「英文原文」候選。選擇跨解讀候選時就地重斷詞並釘選。
- **解讀偏好記憶**（`LMInstantiator_LearningDBExtension.swift`）：使用者手動互換某字母序列
  的解讀後，以「（鍵序, 前文）→ 解讀」記入使用者學習資料庫；查詢採**嚴格上下文**（前文
  必須完全相同，前文定義為目標節點之前最近一個非純空白節點的顯示文字，句首為空字串），
  逐程式範圍優先、再退全域，取採用次數最高者（平手取較新者）。命中時優先於啟發式判斷。
- **使用者學習資料庫**（`LearningDBKit`，SQLite，檔名 `vChewing_user-learning.sqlite`，
  與 POM 資料同層，schema v3）包含三張表 `english_word_usage(scope, word, typed_form, user_count,
  update_time)`、`interpretation_preference(scope, keyseq, context, interpretation,
  count, update_time)` 與 `chinese_phrase_usage(scope, reading, value, source, user_count, update_time)`
  （見下方「中文長期選字學習」），`scope` 為空字串（全域）或前景程式 bundle identifier。遞交時
  對組字格內每個英文節點、以及以 ASCII 原文送出且符合 `^[A-Za-z]{2,}$` 的原始字母緩衝，
  於全域與前景程式兩個範圍各記一次；學習到的詞進入英文 unigram 供給鏈（讓詞「在庫」、
  不再被 Space 撕裂），分數為詞頻表分數（無則 -6.0）加 `min(1.0, 0.25 × log2(1 +
  user_count))`。三張表的次數共用上限 1,000,000（`maxLearnedCount`）：記錄時飽和遞增（`saturatingIncrement`；
  英文詞與解讀偏好的 SQL 加一也以 `MIN(次數 + 1, 上限)` 限制在上限內）、匯入時先夾到上限，持久化的超大次數
  （例如被竄改的 `Int.max`）加一時不會溢位。
  每 24 小時執行一次維護，閒置滿 20 天的紀錄會減半並更新時間。英文詞與解讀偏好會刪除次數減至零的紀錄，每範圍保留 2,000 筆。中文詞的處理方式見下段。
  「清除臨時記憶語彙資料」選單動作一併清空本資料庫。英文詞與解讀偏好兩張表的讀寫
  皆受 `EnglishLexiconDetectionEnabled` 控制。
- **中文長期選字學習**由 `InputHandler_UserLearning.swift`、`LMInstantiator_ChinesePhraseLearningExtension.swift` 與 `LearningDBKit` 共同處理。
  - 確認選字且套用成功後即寫入一次。手動套用替代文字列、接受自動完成也走同一條路徑。選字拆開原詞時，只對成功保留的相鄰殘段另計一次。三路都沒有該殘段時，才按原字音補入自訂詞。無關鄰詞不計次。
  - 預覽、Tab 輪替、POM 或自動套用替代解讀均不加次數。取消組字會放棄未確認的候選，已確認的選字仍會保留。整句或溢出送出時，已記過的節點跳過，其他已學過的字詞只更新使用時間。系統驗證對話框、逐字選字、磁帶模式或停用漸退記憶建議時不寫入。
  - 一般詞分別寫入目前程式和全域。自訂、隱藏詞只更新各自的全域資料。詞與讀音一起去重，不合併來源次數。v2 資料在交易內升為 v3，舊紀錄先標記為 `legacy`，實際選取或更新時才歸入來源。`supplemental` 用於區分拆詞時補入的詞，以免使用者從詞檔刪掉的詞因舊紀錄而再次出現。
  - 一般詞優先看目前程式的紀錄，再看全域和基礎詞庫。各來源依次數、更新時間、詞頻排列。依序比較一般、自訂、隱藏三路代表的次數及更新時間，完全相同時保留先出現的代表。已學候選的微量排序加分不參與斷詞主分，過濾清單仍生效。
  - 中文詞在定期維護及關閉學習資料庫時清理。閒置滿 20 天只減半一次並更新時間，零次不參與選詞。每個範圍及來源各取前 2,000 列並保留入選詞的其他讀音。拆詞補入的詞與自訂詞共用配額。
  - 候選窗右鍵選單的「加權」視同一次手動選字，但在系統驗證對話框內（`isLearningSuppressedForCurrentClient`，
  即 `com.apple.SecurityAgent`）不記錄；「降權」與「濾除」以 `forgetChinesePhrase` 刪除該 (讀音, 字詞) 在所有範圍
  的紀錄（不受開關影響），且繁、簡兩種寫法（目前輸入模式的字詞與其 `ChineseConverter.crossConvert` 結果）都刪，因為
  簡繁模式共用同一個學習資料庫。ASUS 匯入時，某讀音有非預設詞進長期學習，ASUS 資料中該讀音的預設詞也以其次數一併
  匯入，保留 ASUS 的相對排序；這個配對跨檔案進行（各檔案的中文條目先併入批次，全部處理完才由
  `routeChineseEntries` 一次分流），只有預設詞、沒有同音詞的讀音不匯入。偏好「以固定順序來陳列選字窗內的候選字」
  （`UseFixedCandidateOrderOnSelection`）會停用候選窗內的 POM 與共同前綴排序，長期學習的提升不受其影響。
- **其他輸入法學習資料匯入**（`AsusSmartInputDBKit`＋`LMMgr_AsusDataImporter*.swift`）：讀取已解密的
  ASUS 智慧輸入法使用者資料庫（以表名判別中文／英文／偏好三種檔），中文詞依「原廠有且非預設 → 中文長期
  選字學習（次數 MAX 合併；判斷預設時暫停學習提升；同讀音的預設詞隨之一併匯入，配對跨檔案進行）、原廠無 → 使用者片語」
  分流，英文詞與解讀偏好以 MAX 合併進使用者學習資料庫；逐程式表併入全域；
  比照奇摩匯入器走設定面板與命令列入口。倉庫只含讀取器與對應邏輯，不含任何資料或解密實作。
- **替代文字列（↑）**（`AlternativeListBuilder.swift`＋`InputHandler_Alternatives.swift`）：混合輸入下，
  游標後方的音節以靜態排列鍵位反查原始鍵序，純函式枚舉「注音文／字母前綴＋較短音節的字／字母＋調號／
  原始鍵／前一英文節點尾字母併入」五類解讀；被動層以 tooltip 預覽並粗底線標示目標，↑ 進入
  `.ofAlternatives` 狀態由候選窗橫向呈現。套用沿用 dropKey／insertKey／`withSpecified` 釘選，字面解讀
  以執行期字面 gram（分數 −114）暫存。所選解讀以結構化 token（`bopomofo`、`letters-tone`、`raw-keys`、
  `split:<i>`、`merge:<i>`；A 的 `english`／`phonetic` 為特例）連同前文寫入使用者學習資料庫，
  聲調鍵確認音節時查（原始鍵序, 前文）命中即直接套用。
- **自動完成與英文前綴補全**（`AutoCompletionProvider.swift`＋`InputHandler_AutoCompletion.swift`＋
  `LMInstantiator_AutoCompletionExtension.swift`）：游標在組字區尾端時，依尾端內容（字母緩衝區／英文節點／
  中文節點）查一筆更長的詞——英文以 `keys(matchingPrefix:)` 走學習資料庫、使用者片語、詞頻表；中文以使用者
  片語前綴與原廠 trie 的嚴格超集查詢——純函式換算成剩餘後綴，tooltip 以 `.prompt` 配色呈現；Tab／→ 帶入
  （字母接上緩衝區、英文節點換整詞、中文 `insertKeys` 後釘選整詞）。字母段按 ↓ 先入格為英文節點，候選窗在既有
  候選後追加前綴補全，選取即以 B 的 plan／perform 機制換詞。偏好 `AutoCompletionEnabled` 預設關閉。
  ↓ 清單、就地換詞與字母段入格不受 `AutoCompletionEnabled` 影響（與 ASUS 的英文候選一致），只受混輸、
  原廠輸入法、非逐字選字、非磁帶等既有條件限制。
- **外部詞庫**（`LMExternalLexicon.swift`＋`LMInstantiator_ExternalLexiconExtension.swift`＋
  `LMMgr_ExternalLexicon.swift`）：自有格式的唯讀 SQLite 詞庫，分主層與隱藏層。主層併入
  `unigramsFor` 與原廠對等參與 DAG 組句，同（鍵鏈, 值）者以既有結果為準；隱藏層不進
  `unigramsFor`，只由 `generateArrayOfCandidates` 在所有既有候選之後追加。英文詞表作為英文
  補全的第四層來源，排在內建詞頻表之後。詞頻於轉換時以該層總計數正規化後取對數，下限 −9.4
  以避開既有哨兵值。載入順序為使用者資料夾優先、App 內建次之，偏好 `ExternalLexiconEnabled`
  預設開啟。
- **英文自訂詞條的編輯**：與中文詞條共用同一套機制（`值 key 權重` 格式、key 為
  全小寫字母串），有三種途徑——（1）組字區內標記英文節點（Shift+←/→）後 Enter
  加詞（KV 推導會自動修剪頭尾空白節點；長度有效性對純英文標記以「詞」為單位）；
  （2）候選字窗上以既有快捷鍵對英文候選加權／降權／濾除（單漢字保護規則對英文
  詞候選豁免）；（3）「偏好設定 → 片語編輯」分頁的表單或文字編輯。推測性切分
  （空白陰平結尾的 auto-split 後綴）要求讀音為真實國語音節（ㄅ半候選含非自身值），
  以免注音文單符條目撕裂英文單字。

---

## 字典與語料：Source/Data 子模組

本專案的字典與語料由 git 子模組 Source/Data 維護與生成。此子模組包含：
- VCDataBuilder（Swift）：生成不同目標引擎格式的辭典與索引。
- VanguardTrieKit 等工具庫（用於其他專案）。
- 產物通常位於 Source/Data/Build，供 LangModelAssembly 載入（例如 SQL/Plist/Trie 或其他中介檔）。

開發者一般不建議在本倉庫中直接修改大型辭典腳本或編譯產物，除非有特定任務。

---

## 關鍵檔案位置

- MainAssembly：
  - Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/SessionController/SessionCtl.swift
  - Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/SessionController/InputSession*.swift
- Typewriter：
  - Packages/vChewing_Typewriter/Sources/Typewriter/InputHandler/*.swift
  - Packages/vChewing_Typewriter/Sources/Typewriter/Session/SessionCoreProtocol.swift
- Tekkon：
  - Packages/vChewing_Tekkon/Sources/Tekkon/
- Homa：
  - Packages/vChewing_Homa/Sources/Homa/Homa_MainComponents/Homa_Assembler.swift
  - Packages/vChewing_Homa/Sources/Homa/Homa_MainComponents/Homa_PathFinder.swift
  - Packages/vChewing_Homa/Sources/Homa/Homa_MainComponents/Homa_CandidateAPIs_FetchAndApply.swift
  - Packages/vChewing_Homa/Sources/Homa/Homa_MainComponents/Homa_ConsolidatorAPIs.swift
- LangModelAssembly：
  - Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMConsolidator.swift
  - Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/LMInstantiator*.swift
  - Packages/vChewing_LangModelAssembly/Sources/LangModelAssembly/SubLMs/*.swift
- Data submodule：
  - Source/Data/README.MD（VCDataBuilder 使用說明）
  - Source/Data/Sources/*（生成工具原始碼）

---

## 延伸閱讀

- AGENTS.md（本庫工作流程與規範總覽）
- Packages/vChewing_Homa/Sources/Homa/Homa_MainComponents/Homa_PathFinder.swift（DAG 動規實作）
- Packages/vChewing_Tekkon/（注音組音與鍵盤邏輯）
- Packages/vChewing_LangModelAssembly/（語言模型匯流）

---

## 文件版本與更新紀錄

- 文件版本：1.5
- 最後更新：2026-10-13T18:00:00+08:00
- 適用版本：晚於 vChewing 4.4.7 的版本
