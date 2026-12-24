# NOTICE

## 繁體中文

本目錄下的 `vChewing_external-lexicon-cht.sqlite` 屬於第三方內容：其詞彙資料轉換自
ASUS（華碩）智慧輸入法的基礎詞庫（`spec/Docs-IME-DictionaryReferenceSpec.md` 所稱的
D1／D2），著作權歸原廠商所有，並非唯音專案自身的原創資料。

依 `spec/Docs-IME-DictionaryReferenceSpec.md` §1.2，D1、D2 的內容「為原廠商著作物……
不得散布、不得併入倉庫」。本檔案目前仍隨 App 一併建置與提交進版本控制，這是專案在
知悉此牴觸後做出的明確選擇，記錄於
`docs/superpowers/specs/2026-09-20-external-lexicon-design.md` 決策 E-5；該決策同時
註記「push 或分發建置前應重新評估」。

**請勿將此檔案另行散布或轉貼到本倉庫以外的地方。** 本目錄下的 `.sqlite` 檔另受
`.gitignore` 規則保護：日後若重新產生，需要明確以 `git add -f` 才會被追蹤，避免
未經留意就把新版本一次性提交進版控。

`EnglishWordFrequencies.txt` 不在此限——它是套件既有的英文詞頻資料，非本次外部詞庫
（子專案 E）的一部分。

## English

`vChewing_external-lexicon-cht.sqlite` in this directory is third-party content: its
lexicon data was converted from ASUS's SmartInputMethod base dictionaries (referred to
as D1/D2 in `spec/Docs-IME-DictionaryReferenceSpec.md`). Copyright belongs to that
original vendor; it is not original content produced by the vChewing project.

Per `spec/Docs-IME-DictionaryReferenceSpec.md` §1.2, the content of D1 and D2 "is the
original vendor's copyrighted work ... must not be redistributed, must not be merged
into the repository." This file is nonetheless currently built into the App and
committed to version control — a deliberate choice made after that conflict was known,
recorded as decision E-5 in
`docs/superpowers/specs/2026-09-20-external-lexicon-design.md`, which itself notes that
this should be re-evaluated before any push or distribution of a build.

**Do not redistribute or re-post this file anywhere outside this repository.** The
`.sqlite` file in this directory is also covered by a `.gitignore` rule: if it is ever
regenerated, it will need an explicit `git add -f` to be tracked again, so that a future
regeneration is never committed by accident.

`EnglishWordFrequencies.txt` is not covered by this notice — it is the package's
pre-existing English word-frequency data and is not part of the external lexicon
(sub-project E).
