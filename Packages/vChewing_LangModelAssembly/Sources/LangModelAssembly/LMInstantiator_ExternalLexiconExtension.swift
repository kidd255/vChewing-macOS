// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Homa

extension LMAssembly.LMInstantiator {
  /// `LMExternalLexicon.Meta.mode` 所使用的模式字串常數：轉換器（`AsusBaseLexiconConverter`）
  /// 與 `LMExternalLexicon.Writer` 的測試 fixture 一律寫入這兩個短字面量字串，
  /// **不是** `Shared.InputMode` 的 rawValue（後者是 `org.atelierInmu.inputmethod.…` 這種
  /// bundle identifier 形式的長字串）。本檔案刻意不 `import Shared`：詞庫檔案格式本身只
  /// 認得這兩個字面量字串，沒有必要為了比對模式而讓 `LMExternalLexicon` 這層反過來依賴
  /// App 端的 `Shared.InputMode` 列舉。集中成常數，避免各處散落字面量、也避免呼叫端誤用
  /// `Shared.InputMode.rawValue` 比對（曾經導致正式環境內建詞庫永遠載入失敗的那個回歸）。
  /// 公開給 `MainAssembly4Darwin` 的 `LMMgr` 使用，讓它把 `Shared.InputMode` 換算成這裡的
  /// token 之後再傳給 `loadExternalLexicon(expectedMode:)`／比對 `meta.mode`。
  public enum ExternalLexiconModeToken {
    public static let chs = "imeModeCHS"
    public static let cht = "imeModeCHT"
  }

  /// 外部詞庫為程序層級共用狀態，與原廠辭典同一層級；
  /// 會載入或替換它的測試 suite 必須掛上 `.exclusiveLMGlobalState`。
  public internal(set) static var externalLexicon: LMAssembly.LMExternalLexicon?

  /// 載入外部詞庫。開檔失敗、schema 版本不符或輸入模式不符時回傳 false 並保持未載入。
  ///
  /// 無論成敗，都會遞增 `mtxExternalLexiconGeneration`：即使開檔失敗，先前可能已有一份
  /// 舊詞庫在用（例如使用者資料夾切換後重新載入卻失敗），此時 `externalLexicon` 會被
  /// 設回 `nil`，這本身也是一次會影響查詢結果的狀態變更，必須讓 `unigramsFor` 的
  /// LRU cache 知道要作廢舊條目。
  @discardableResult
  public static func loadExternalLexicon(path: String, expectedMode: String) -> Bool {
    defer { Self.mtxExternalLexiconGeneration.value &+= 1 }
    guard let lexicon = LMAssembly.LMExternalLexicon(path: path, expectedMode: expectedMode) else {
      vCLMLog("LMExternalLexicon: unusable at \(path)")
      externalLexicon = nil
      return false
    }
    externalLexicon = lexicon
    vCLMLog(
      "LMExternalLexicon: loaded \(lexicon.meta.mainCount) main / "
        + "\(lexicon.meta.hiddenCount) hidden / \(lexicon.meta.englishCount) english entries "
        + "from \(path)"
    )
    return true
  }

  /// 卸除外部詞庫。同樣遞增 `mtxExternalLexiconGeneration`，讓已快取的舊詞庫查詢結果失效。
  public static func unloadExternalLexicon() {
    externalLexicon = nil
    Self.mtxExternalLexiconGeneration.value &+= 1
  }

  /// 目前是否應該使用外部詞庫。偏好由 `LMMgr` 注入至 `config`。
  ///
  /// 除了偏好開關與是否已載入之外，還必須比對已載入詞庫的 `meta.mode` 與這個
  /// instance 的 `isCHS` 是否一致：`externalLexicon` 是程序層級共用的單一 static，
  /// 同時服務 CHS 與 CHT 兩個 instance，若不比對模式，切換輸入模式後、詞庫尚未
  /// 依照新模式重新載入之前的那一小段時間裡，就會把繁體詞庫的結果餵給簡體
  /// instance（反之亦然）。這個檢查不依賴呼叫順序：無論 `LMMgr.reloadExternalLexicon()`
  /// 有沒有及時被呼叫，只要目前載入的詞庫模式對不上，就一律視為不可用。
  var isExternalLexiconUsable: Bool {
    guard config.isExternalLexiconEnabled, let lexicon = Self.externalLexicon else { return false }
    let expectedMode = isCHS ? ExternalLexiconModeToken.chs : ExternalLexiconModeToken.cht
    return lexicon.meta.mode == expectedMode
  }

  /// 主層條目。呼叫端只需在附加時機上把它放在既有結果之後，
  /// 讓 `Array<Homa.Gram>.consolidate(filter:)` 保留每個詞與讀音的首筆紀錄，
  /// 不需要自備去重邏輯。注音鍵鏈在字根輸入模式（Cassette）下沒有意義，故排除之，
  /// 比照 `supplyEnglishWordUnigrams`（`LMInstantiator_EnglishWordsExtension.swift`）的作法。
  func mainExternalUnigramsFor(keyChain: String, keyArray: [String]) -> [Homa.Gram] {
    guard isExternalLexiconUsable, !config.isCassetteEnabled,
          let lexicon = Self.externalLexicon else { return [] }
    return lexicon.unigrams(keyChain: keyChain, keyArray: keyArray, tier: .main)
  }

  /// 精確查詢隱藏層。選字窗可列出所有命中，組句只採有學習紀錄的詞或缺詞區間的代表。
  public func hiddenExternalUnigramsFor(keyArray: [String]) -> [Homa.Gram] {
    hiddenExternalUnigramsFor(keyArrays: [keyArray])
  }

  /// 各個跨度和替代讀音共用同一個預備陳述式。使用者濾除的是特定的詞與讀音組合。
  public func hiddenExternalUnigramsFor(keyArrays: [[String]]) -> [Homa.Gram] {
    guard isExternalLexiconUsable, !config.isCassetteEnabled, !keyArrays.isEmpty,
          let lexicon = Self.externalLexicon else { return [] }
    var seen = Set<String>()
    let readings = keyArrays.compactMap { keys -> (String, [String])? in
      guard !keys.isEmpty, keys.allSatisfy({ key in
        guard let initial = key.unicodeScalars.first else { return false }
        return (0x3105 ... 0x312F).contains(initial.value)
      }) else { return nil }
      let reading = keys.joined(separator: "-")
      return seen.insert(reading).inserted ? (reading, keys) : nil
    }
    guard !readings.isEmpty else { return [] }
    var grams = lexicon.unigrams(readings: readings, tier: .hidden)
    guard !grams.isEmpty else { return [] }
    if !config.bypassUserPhrasesData {
      grams.removeAll { isPairFiltered(pair: .init(keyArray: $0.keyArray, value: $0.current)) }
    }
    grams.sort { $0.probability > $1.probability }
    grams.consolidate()
    return grams
  }
}
