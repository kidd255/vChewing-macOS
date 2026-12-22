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

// MARK: - _LMAExternalLexiconBundleFinder

/// 供 `Bundle(for:)` 解析本模組所在位置的錨定類別。
private class _LMAExternalLexiconBundleFinder {}

// MARK: - 外部辭典（由第三方辭典轉換而來的補充詞庫）

/// 外部辭典以唯讀 SQLite 承載，資料庫檔案隨套件資源分發。
/// 檔案本身屬於其原始供應商，已於 `.gitignore` 排除、不得簽入版控；
/// 查無檔案時功能自動停用，不影響輸入法其餘功能。
extension LMAssembly.LMInstantiator {
  // MARK: Public

  /// 外部辭典的輸入模式標記，與資料庫 `meta` 表的 `mode` 欄位對應。
  public enum ExternalLexiconModeToken {
    public static let cht: String = "imeModeCHT"
    public static let chs: String = "imeModeCHS"
  }

  /// 指定輸入模式的外部辭典是否已載入。
  public static func isExternalLexiconLoaded(forMode mode: String) -> Bool {
    externalLexicons[mode] != nil
  }

  /// 取得指定輸入模式的外部辭典。
  public static func externalLexicon(forMode mode: String) -> LMAssembly.LMExternalLexicon? {
    externalLexicons[mode]
  }

  /// 自指定路徑載入外部辭典。
  ///
  /// 載入失敗時僅記錄日誌並停用該模式的外部辭典，絕不中斷程序
  /// （本模組執行於輸入法常駐程序內）。
  /// - Parameters:
  ///   - path: 資料庫檔案的完整路徑。
  ///   - expectedMode: 預期的輸入模式標記（見 `ExternalLexiconModeToken`）。
  /// - Returns: 是否載入成功。
  @discardableResult
  public static func loadExternalLexicon(path: String, expectedMode: String) -> Bool {
    guard let lexicon = LMAssembly.LMExternalLexicon(
      path: path, expectedMode: expectedMode
    ) else {
      vCLMLog("LMExternalLexicon: Failed to load \(expectedMode) from \(path).")
      return false
    }
    externalLexicons[expectedMode] = lexicon
    mtxExternalLexiconGeneration.value &+= 1
    vCLMLog(
      "LMExternalLexicon: loaded \(lexicon.meta.mainCount) main / "
        + "\(lexicon.meta.hiddenCount) hidden / \(lexicon.meta.englishCount) "
        + "english entries from \(path)"
    )
    return true
  }

  /// 將所有外部辭典自記憶體卸除（主要供單元測試使用）。
  public static func unloadExternalLexicon() {
    guard !externalLexicons.isEmpty || !attemptedExternalLexiconModes.isEmpty else { return }
    externalLexicons.removeAll()
    attemptedExternalLexiconModes.removeAll()
    mtxExternalLexiconGeneration.value &+= 1
  }

  /// 外部辭典世代計數器：每次載入或卸除時遞增，
  /// 供 `unigramsFor` 的 LRU 快取 fingerprint 使用（跨 LMI 副本失效）。
  nonisolated public static let mtxExternalLexiconGeneration: NSMutex<Int> = .init(0)

  // MARK: Internal

  /// 本副本所屬輸入模式對應的外部辭典模式標記。
  var externalLexiconModeToken: String {
    isCHS ? ExternalLexiconModeToken.chs : ExternalLexiconModeToken.cht
  }

  /// 載入本副本所屬輸入模式的套件內建外部辭典。
  ///
  /// 每個輸入模式在每個程序生命週期內僅嘗試載入一次，避免每次 syncPrefs 重試。
  func loadBundledExternalLexiconIfNeeded() {
    let mode = externalLexiconModeToken
    guard !Self.attemptedExternalLexiconModes.contains(mode) else { return }
    Self.attemptedExternalLexiconModes.insert(mode)
    guard let url = Self.externalLexiconResourceURL(forMode: mode) else {
      vCLMLog("LMExternalLexicon: Bundled resource for \(mode) not found. Feature disabled.")
      return
    }
    Self.loadExternalLexicon(path: url.path, expectedMode: mode)
  }

  /// 查找套件內建的外部辭典資源。
  static func externalLexiconResourceURL(forMode mode: String) -> URL? {
    let modeSuffix: String
    switch mode {
    case ExternalLexiconModeToken.cht: modeSuffix = "cht"
    case ExternalLexiconModeToken.chs: modeSuffix = "chs"
    default: return nil
    }
    let bundleName = "LangModelAssembly_LangModelAssembly"
    let resourceName = "vChewing_external-lexicon-" + modeSuffix
    let candidates: [URL?] = [
      // .app → Contents/Resources/（標準 macOS bundle 資源位置）。
      Bundle.main.resourceURL,
      // Framework 內嵌情境。
      Bundle(for: _LMAExternalLexiconBundleFinder.self).resourceURL,
      // SPM 建置目錄／命令列工具。
      Bundle.main.bundleURL,
      Bundle(for: _LMAExternalLexiconBundleFinder.self).bundleURL,
      // 單元測試：資源 bundle 位於 .xctest bundle 的上一層（.build/<cfg>/）。
      Bundle.main.bundleURL.deletingLastPathComponent(),
      Bundle(for: _LMAExternalLexiconBundleFinder.self).bundleURL.deletingLastPathComponent(),
    ]
    for candidate in candidates {
      guard let bundleURL = candidate?.appendingPathComponent(bundleName + ".bundle"),
            let bundle = Bundle(url: bundleURL),
            let resourceURL = bundle.url(forResource: resourceName, withExtension: "sqlite")
      else { continue }
      return resourceURL
    }
    return nil
  }

  /// 供 `unigramsFor` 匯流使用的外部辭典查詢（僅主層詞條）。
  ///
  /// 磁帶模式下讀音 key 屬於磁帶輸入方案（CIN），外部辭典查詢必須讓位；
  /// `_` 開頭的特殊 key（標點、符號）亦不屬於外部辭典的命名空間。
  func supplyExternalLexiconUnigrams(keyChain: String, keyArray: [String]) -> [Homa.Gram] {
    guard config.isExternalLexiconEnabled, !config.isCassetteEnabled else { return [] }
    guard !keyChain.isEmpty, !keyChain.hasPrefix("_") else { return [] }
    guard let lexicon = Self.externalLexicons[externalLexiconModeToken] else { return [] }
    return lexicon.unigrams(keyChain: keyChain, keyArray: keyArray, tier: .main)
  }

  // MARK: Private

  /// 已嘗試載入過的輸入模式集合（無論成敗）。
  private static var attemptedExternalLexiconModes: Set<String> = []

  /// 以輸入模式標記為索引的外部辭典。
  private static var externalLexicons: [String: LMAssembly.LMExternalLexicon] = [:]
}
