// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import LangModelAssembly
import Shared

extension LMMgr {
  /// 外部詞庫的檔名（依輸入模式）。
  static func externalLexiconFileName(mode: Shared.InputMode) -> String? {
    switch mode {
    case .imeModeCHT: return "vChewing_external-lexicon-cht.sqlite"
    case .imeModeCHS: return "vChewing_external-lexicon-chs.sqlite"
    case .imeModeNULL: return nil
    }
  }

  /// 解析外部詞庫的位置：使用者資料夾優先，找不到才用 App 內建那份。
  /// 兩者皆不存在時回傳 nil。
  public static func externalLexiconURL(mode: Shared.InputMode) -> URL? {
    guard let fileName = externalLexiconFileName(mode: mode) else { return nil }
    let userCopy = URL(fileURLWithPath: dataFolderPath(isDefaultFolder: false))
      .appendingPathComponent(fileName)
    if FileManager.default.isReadableFile(atPath: userCopy.path) { return userCopy }
    guard let bundled = LMAssembly.LMInstantiator
      .externalLexiconBundledURL(fileName: fileName) else { return nil }
    return FileManager.default.isReadableFile(atPath: bundled.path) ? bundled : nil
  }

  /// 把 `Shared.InputMode` 換算成詞庫檔 `meta.mode` 欄位實際使用的短字串 token。
  ///
  /// `Shared.InputMode.rawValue` 是 bundle identifier 形式的長字串
  /// （`org.atelierInmu.inputmethod.vChewing.IMECHT`），但轉換器
  /// （`AsusBaseLexiconConverter`）與 `LMExternalLexicon.Writer` 一律把 `meta.mode`
  /// 寫成 `LMAssembly.LMInstantiator.ExternalLexiconModeToken` 定義的短字面量
  /// （`imeModeCHT` / `imeModeCHS`）。這裡曾經誤用前者去比對／載入後者，導致
  /// 已隨 App 打包的正式詞庫在 `LMExternalLexicon.init?` 的模式檢查裡永遠被拒絕，
  /// 使整個外部詞庫功能在正式環境形同沒有實作。
  private static func externalLexiconModeToken(for mode: Shared.InputMode) -> String? {
    switch mode {
    case .imeModeCHT: return LMAssembly.LMInstantiator.ExternalLexiconModeToken.cht
    case .imeModeCHS: return LMAssembly.LMInstantiator.ExternalLexiconModeToken.chs
    case .imeModeNULL: return nil
    }
  }

  /// 依偏好與檔案狀態載入或卸載外部詞庫。偏好切換時呼叫即可，不需重啟。
  public static func reloadExternalLexicon() {
    // 偏好注入統一交給 `syncPrefs()`（經由 `syncLMPrefs()`），避免與該處的
    // `config.isExternalLexiconEnabled = prefs.externalLexiconEnabled` 各自維護、日後失準。
    Self.syncLMPrefs()
    guard PrefMgr.shared.externalLexiconEnabled else {
      LMAssembly.LMInstantiator.unloadExternalLexicon()
      return
    }
    // 外部詞庫是程序層級共用狀態，只載入目前輸入模式對應的那一份。
    let mode = IMEApp.currentInputMode
    guard let url = externalLexiconURL(mode: mode),
          let expectedMode = externalLexiconModeToken(for: mode) else {
      LMAssembly.LMInstantiator.unloadExternalLexicon()
      return
    }
    LMAssembly.LMInstantiator.loadExternalLexicon(path: url.path, expectedMode: expectedMode)
  }

  /// 供設定分頁顯示用。
  public static func externalLexiconMeta(
    mode: Shared.InputMode
  )
    -> LMAssembly.LMExternalLexicon.Meta? {
    guard let lexicon = LMAssembly.LMInstantiator.externalLexicon,
          let expectedMode = externalLexiconModeToken(for: mode),
          lexicon.meta.mode == expectedMode else { return nil }
    return lexicon.meta
  }

  /// 設定分頁顯示用的一行摘要。未載入時回傳「未載入」字樣。
  public static func externalLexiconSummary() -> String {
    guard let meta = externalLexiconMeta(mode: IMEApp.currentInputMode) else {
      return "i18n:settings.externalLexicon.notLoaded".i18n
    }
    return String(
      format: "i18n:settings.externalLexicon.summary:%@%@%@%@%@".i18n,
      meta.source,
      meta.generatedAt,
      meta.mainCount.description,
      meta.hiddenCount.description,
      meta.englishCount.description
    )
  }
}
