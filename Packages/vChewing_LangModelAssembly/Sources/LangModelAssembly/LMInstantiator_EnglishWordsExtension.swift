// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Homa
import SwiftExtension

// MARK: - _LMABundleFinder

/// 供 `Bundle(for:)` 解析本模組所在位置的錨定類別。
private class _LMABundleFinder {}

// MARK: - 英文詞頻資料（注音／英文混合輸入模式所需）

/// 英文詞頻資料以 LMCoreEX 承載，資料為套件內建資源（EnglishWordFrequencies.txt）。
/// key 的正規形式為全小寫 ASCII 字母串；權重為以 10 為底的對數概率，
/// 落在原廠辭典的 (-10, 0) 權重區間內、可與中文 unigram 相互比較。
extension LMAssembly.LMInstantiator {
  // MARK: Public

  /// 英文詞頻資料是否已載入。
  public static var isEnglishWordsDataLoaded: Bool { lmEnglishWords.isLoaded }

  /// 載入套件內建的英文詞頻資料。
  ///
  /// 資源查找失敗時僅記錄日誌並停用功能，絕不中斷程序（本模組執行於輸入法
  /// 常駐程序內）。每個程序生命週期內僅嘗試載入一次，避免每次 syncPrefs 重試。
  public static func loadEnglishWordsData() {
    guard !hasAttemptedEnglishWordsDataLoading else { return }
    hasAttemptedEnglishWordsDataLoading = true
    guard let url = englishWordsResourceURL() else {
      vCLMLog("lmEnglishWords: Bundled resource not found. Feature disabled.")
      return
    }
    // 一律同步載入（無視 asyncLoadingUserData）：本套件啟用了
    // defaultIsolation(MainActor)，LMCoreEX 的解析工作不得移往背景佇列
    // （Swift 隔離斷言會直接終止輸入法程序）。資料量約 2.5 萬行，
    // 首次啟用時的一次性解析成本可忽略。
    Self.lmEnglishWords.open(url.path)
    vCLMLog("lmEnglishWords: \(Self.lmEnglishWords.count) entries of data loaded.")
  }

  /// 將英文詞頻資料自記憶體卸除（主要供單元測試使用）。
  /// 呼叫此函式的測試 suite 必須掛上 `.exclusiveLMGlobalState`
  /// （見 Tests/LangModelAssemblyTests/_LMGlobalStateExclusiveTrait.swift）。
  public static func disconnectEnglishWordsData() {
    lmEnglishWords.clear()
    runtimeEnglishWordKeyRegistry.removeAll()
    clearAlternativeLiterals()
    hasAttemptedEnglishWordsDataLoading = false
  }

  /// 在英文詞頻模組的暫存區註冊執行期英文 gram（大小寫如實的原文與常見變體）。
  /// 供 Typewriter 層在「英文段落入格」前呼叫，以滿足 Homa 組字器的在庫檢查、
  /// 並讓候選窗取得大小寫變體。暫存區以先進先出方式修剪（上限 64 個 key）。
  /// - Returns: 是否註冊成功（詞頻功能未啟用、磁帶模式、或 key 不符合
  ///   英文 key 正規形式時失敗，呼叫端應回退既有處理路徑）。
  @discardableResult
  public func registerRuntimeEnglishWordGrams(for asTypedWord: String) -> Bool {
    guard config.isEnglishWordsEnabled, !config.isCassetteEnabled else { return false }
    let key = asTypedWord.lowercased()
    guard Self.isEligibleEnglishWordKey(key) else { return false }
    // 執行期的大小寫原文以極小幅度領先學習快取的原形，確保「這次怎麼打就怎麼顯示」。
    // 這裡只用靜態基礎分數；學習加成統一在 `supplyEnglishWordUnigrams` 內一次性施加，
    // 避免每次重新註冊（例如每次按空格）都疊加一次加成而造成分數無限上升。
    let grams = Self.englishVariantGrams(
      key: key,
      typedForm: asTypedWord,
      baseScore: scoreOfEnglishWord(key) ?? -6.0,
      leadingBonus: 0.000_1
    )
    Self.lmEnglishWords.temporaryMap[key] = grams
    if !Self.runtimeEnglishWordKeyRegistry.contains(key) {
      Self.runtimeEnglishWordKeyRegistry.append(key)
      while Self.runtimeEnglishWordKeyRegistry.count > 64 {
        let evictedKey = Self.runtimeEnglishWordKeyRegistry.removeFirst()
        Self.lmEnglishWords.temporaryMap.removeValue(forKey: evictedKey)
      }
    }
    // 執行期資料變更會使所有 LMI 副本的 LRU 快取失效（透過世代計數器）。
    Self.mtxRuntimeEnglishGeneration.value &+= 1
    return true
  }

  /// 檢查給定的單詞（大小寫不敏感）是否為詞頻資料內的已知英文詞。
  /// `config.isEnglishWordsEnabled` 關閉時一律回報 false。
  public func isKnownEnglishWord(_ word: String) -> Bool {
    scoreOfEnglishWord(word) != nil
  }

  /// 檢查給定讀音是否為「真實的國語音節」：ㄅ半資料對該讀音的候選
  /// 必須包含讀音自身以外的值（漢字）。注音文的單符條目（如 ㄍ→ㄍ）
  /// 只有自身值，不算真實音節。供混合輸入的推測性切分把關使用。
  public func isRealSyllableReading(_ reading: String) -> Bool {
    Self.lmPlainBopomofo.valuesFor(key: reading, isCHS: isCHS).contains { $0 != reading }
  }

  /// 查詢給定英文單詞（大小寫不敏感）在套件內建詞頻表內的靜態基礎分數（log10 概率）。
  /// 查無此詞、或 `config.isEnglishWordsEnabled` 關閉時回傳 nil。
  /// 注意：此處刻意排除執行期暫存（`temporaryMap`）的 gram，僅反映靜態詞頻表本身，
  /// 避免呼叫端把已包含學習加成的執行期分數誤當作基礎分數、造成加成疊加（詳見學習模組）。
  ///
  /// 內建詞頻表查無此詞時，再退而查詢外部詞庫的英文詞表（精確比對）：外部詞庫的詞
  /// 一樣需要有分數可用，供 `isKnownEnglishWord`、`registerRuntimeEnglishWordGrams` 的
  /// `baseScore` 等呼叫端取用，否則這些只存在於外部詞庫的詞會被當成「查無此詞」
  /// 一律套用預設的 -6.0，而非它們自己在詞庫裡的實際分數。
  public func scoreOfEnglishWord(_ word: String) -> Double? {
    guard config.isEnglishWordsEnabled else { return nil }
    let key = word.lowercased()
    guard Self.isEligibleEnglishWordKey(key) else { return nil }
    if let staticScore = Self.lmEnglishWords
      .unigramsFor(key: key, keyArray: [key], includeTemporaryData: false)
      .map(\.probability)
      .max() {
      return staticScore
    }
    guard isExternalLexiconUsable, let lexicon = Self.externalLexicon else { return nil }
    return lexicon.englishEntry(exactly: key)?.score
  }

  // MARK: Internal

  /// 生成英文詞的大小寫變體 gram：原形、全小寫、首字大寫、全大寫（去重）。
  /// 首位（原形）得到 `baseScore + leadingBonus`，其餘依序遞減 0.0001。
  static func englishVariantGrams(
    key: String,
    typedForm: String,
    baseScore: Double,
    leadingBonus: Double
  )
    -> [Homa.Gram] {
    var variants: [String] = [typedForm]
    let capitalized = key.prefix(1).uppercased() + key.dropFirst()
    [key, capitalized, key.uppercased()].forEach { variant in
      guard !variants.contains(variant) else { return }
      variants.append(variant)
    }
    return variants.enumerated().map { theIndex, variant in
      Homa.Gram(
        keyArray: [key],
        value: variant,
        score: baseScore + (theIndex == 0 ? leadingBonus : -0.000_1 * Double(theIndex))
      )
    }
  }

  /// 是否已嘗試載入英文詞頻資料（無論成敗，每個程序生命週期僅嘗試一次）。
  static var hasAttemptedEnglishWordsDataLoading = false

  /// 執行期英文 gram 的 key 登記簿（先進先出修剪用）。
  static var runtimeEnglishWordKeyRegistry: [String] = []

  /// 解析英文詞頻資源檔的所在位置。
  ///
  /// 不使用 SwiftPM 自動生成的 `Bundle.module`：該 accessor 只查
  /// `Bundle.main.bundleURL`（.app 根目錄），無法在簽章的 macOS App 內
  /// （資源位於 `Contents/Resources/`）找到資源、且失敗時會直接 fatalError。
  /// 此處比照 `MainAssembly4Darwin` 的 `Bundle.currentSPM` 模式逐一嘗試
  /// 候選位置，涵蓋 .app 執行、SPM 建置目錄與單元測試等情境。
  static func englishWordsResourceURL() -> URL? {
    let bundleName = "LangModelAssembly_LangModelAssembly"
    let candidates: [URL?] = [
      // .app → Contents/Resources/（標準 macOS bundle 資源位置）。
      Bundle.main.resourceURL,
      // Framework 內嵌情境。
      Bundle(for: _LMABundleFinder.self).resourceURL,
      // SPM 建置目錄／命令列工具。
      Bundle.main.bundleURL,
      Bundle(for: _LMABundleFinder.self).bundleURL,
      // 單元測試：資源 bundle 位於 .xctest bundle 的上一層（.build/<cfg>/）。
      Bundle.main.bundleURL.deletingLastPathComponent(),
      Bundle(for: _LMABundleFinder.self).bundleURL.deletingLastPathComponent(),
    ]
    for candidate in candidates {
      guard let bundleURL = candidate?.appendingPathComponent(bundleName + ".bundle"),
            let bundle = Bundle(url: bundleURL),
            let resourceURL = bundle.url(forResource: "EnglishWordFrequencies", withExtension: "txt")
      else { continue }
      return resourceURL
    }
    return nil
  }

  /// 解析 App 內建外部詞庫的位置。候選路徑與 `englishWordsResourceURL()` 相同，
  /// 同樣刻意不使用 `Bundle.module`（理由見上方註解）。
  public static func externalLexiconBundledURL(fileName: String) -> URL? {
    let bundleName = "LangModelAssembly_LangModelAssembly"
    let resourceName = (fileName as NSString).deletingPathExtension
    let resourceExtension = (fileName as NSString).pathExtension
    let candidates: [URL?] = [
      Bundle.main.resourceURL,
      Bundle(for: _LMABundleFinder.self).resourceURL,
      Bundle.main.bundleURL,
      Bundle(for: _LMABundleFinder.self).bundleURL,
      Bundle.main.bundleURL.deletingLastPathComponent(),
      Bundle(for: _LMABundleFinder.self).bundleURL.deletingLastPathComponent(),
    ]
    for candidate in candidates {
      guard let bundleURL = candidate?.appendingPathComponent(bundleName + ".bundle"),
            let bundle = Bundle(url: bundleURL),
            let resourceURL = bundle.url(
              forResource: resourceName, withExtension: resourceExtension
            )
      else { continue }
      return resourceURL
    }
    return nil
  }

  /// 執行期英文資料世代計數器：每次註冊執行期 gram 時遞增，
  /// 供 `unigramsFor` 的 LRU 快取 fingerprint 使用（跨 LMI 副本失效）。
  nonisolated static let mtxRuntimeEnglishGeneration: NSMutex<Int> = .init(0)

  /// 英文 key 的正規形式檢查：非空、全小寫 ASCII 字母。
  /// 這保證英文 key 與注音讀音、`_` 開頭的特殊 key 的命名空間天然互斥。
  static func isEligibleEnglishWordKey(_ key: String) -> Bool {
    !key.isEmpty && key.unicodeScalars.allSatisfy { (97 ... 122).contains($0.value) }
  }

  /// 供 `unigramsFor` 匯流使用的英文詞頻查詢
  /// （詞頻表、執行期暫存、學習快取、外部詞庫的英文詞表精確匹配）。
  /// 磁帶模式下字母 key 屬於磁帶輸入方案（CIN），英文詞頻查詢必須讓位。
  ///
  /// 學習加成統一在此處對「所有」候選 gram（詞頻表、執行期暫存、學習快取、外部詞庫）
  /// 一次性套用，而非個別烘焙進各自的基礎分數：一來避免 `scoreOfEnglishWord` 把執行期
  /// 已加成的分數誤當作基礎分數而重複疊加（每次重新註冊就多加一次），二來
  /// `consolidate(filter:)` 對同名 gram 僅保留「先出現」的一筆、且之後不再按分數排序，
  /// 若各 gram 各自帶有不同的加成基準，會導致使用者實際打的大小寫形態（如全小寫）被
  /// 先出現的未加成版本卡住、反而被之後出現、分數更高的其他大小寫變體比下去。統一在
  /// 最後施加同一份加成，可確保個別 gram 之間的相對分數差（大小寫變體之間的
  /// leading/trailing bonus）維持不變；外部詞庫那筆併入後同樣套用這份加成，與這裡
  /// 原本的理由一致——它也是同一批候選裡的一個 gram，沒有理由自成一套加成規則。
  func supplyEnglishWordUnigrams(keyArray: [String]) -> [Homa.Gram] {
    guard config.isEnglishWordsEnabled, !config.isCassetteEnabled else { return [] }
    guard keyArray.count == 1, let key = keyArray.first,
          Self.isEligibleEnglishWordKey(key) else { return [] }
    var result = Self.lmEnglishWords.unigramsFor(key: key, keyArray: keyArray)
    result.append(contentsOf: learnedEnglishWordGrams(for: key))
    if isExternalLexiconUsable, let lexicon = Self.externalLexicon,
       let entry = lexicon.englishEntry(exactly: key),
       !result.map(\.current).contains(entry.word) {
      result.append(
        Homa.Gram(keyArray: keyArray, value: entry.word, score: entry.score)
      )
    }
    let bonus = learnedEnglishWordBonus(for: key)
    guard bonus > 0 else { return result }
    return result.map {
      Homa.Gram(keyArray: $0.keyArray, value: $0.current, score: $0.probability + bonus)
    }
  }

  /// 供 `hasUnigramsForFast` 使用的英文詞頻在庫快查
  /// （詞頻表、執行期暫存、學習快取、外部詞庫的英文詞表）。
  ///
  /// 必須涵蓋外部詞庫：`supplyEnglishWordUnigrams` 已會把外部詞庫的精確匹配詞併入
  /// `unigramsFor` 的結果，若這裡不查，`hasUnigramsForFast` 對這些詞會回報 false，
  /// 違反 `LMInstantiator.swift` 上方所述的語義保證（false 必須蘊含 `unigramsFor`
  /// 為空）。外部詞庫的查詢是單一索引點查，成本可忽略。
  func hasEnglishWordUnigramsFor(keyArray: [String]) -> Bool {
    guard config.isEnglishWordsEnabled, !config.isCassetteEnabled else { return false }
    guard keyArray.count == 1, let key = keyArray.first,
          Self.isEligibleEnglishWordKey(key) else { return false }
    if Self.lmEnglishWords.hasUnigramsFor(key: key) || hasLearnedEnglishWord(key) { return true }
    guard isExternalLexiconUsable, let lexicon = Self.externalLexicon else { return false }
    return lexicon.englishEntry(exactly: key) != nil
  }
}
