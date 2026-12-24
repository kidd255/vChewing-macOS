// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import AppKit
import Foundation
import Shared
import Testing

@testable import LangModelAssembly
@testable import MainAssembly4Darwin

// MARK: - 外部詞庫的偏好與載入

extension MainAssemblyTests {
  @Test
  func test_ExternalLexicon_PreferenceAndLoading() throws {
    // 偏好本身：預設開啟、metadata 齊全、可正常往返。
    #expect(UserDef.kExternalLexiconEnabled.rawValue == "ExternalLexiconEnabled")
    let metaData = try #require(UserDef.kExternalLexiconEnabled.metaData)
    #expect(metaData.shortTitle == "i18n:UserDef.kExternalLexiconEnabled.shortTitle")
    #expect(!("i18n:UserDef.kExternalLexiconEnabled.shortTitle".i18n.isEmpty))
    #expect(!("i18n:UserDef.kExternalLexiconEnabled.description".i18n.isEmpty))
    let original = PrefMgr.shared.externalLexiconEnabled
    defer { PrefMgr.shared.externalLexiconEnabled = original }
    PrefMgr.shared.externalLexiconEnabled = false
    #expect(!PrefMgr.shared.externalLexiconEnabled)
    PrefMgr.shared.externalLexiconEnabled = true
    #expect(PrefMgr.shared.externalLexiconEnabled)

    // 載入與卸載：以合成詞庫驗證 meta 門面與模式不符時的拒絕。
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("MAExternalLexicon-\(UUID().uuidString).sqlite")
    defer {
      try? FileManager.default.removeItem(at: url)
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    // 詞庫檔的 `meta.mode` 一律是轉換器實際寫入的短 token（`ExternalLexiconModeToken`），
    // 不是 `Shared.InputMode.rawValue`（那是 bundle identifier 形式的長字串）——
    // 兩者一度被混用，導致隨 App 打包的正式詞庫在 `LMExternalLexicon.init?` 永遠被拒絕。
    try LMAssembly.LMExternalLexicon.Writer.write(
      to: url.path,
      mode: LMAssembly.LMInstantiator.ExternalLexiconModeToken.cht,
      source: "unit test",
      converterVersion: "test",
      zhuyin: [(readingKey: "ㄘㄜˋ", value: "測", score: -4.0, tier: .main)],
      english: []
    )
    #expect(LMAssembly.LMInstantiator.loadExternalLexicon(
      path: url.path, expectedMode: LMAssembly.LMInstantiator.ExternalLexiconModeToken.cht
    ))
    #expect(LMAssembly.LMInstantiator.externalLexicon?.meta.source == "unit test")
    #expect(!LMAssembly.LMInstantiator.loadExternalLexicon(
      path: url.path, expectedMode: LMAssembly.LMInstantiator.ExternalLexiconModeToken.chs
    ))
    LMAssembly.LMInstantiator.unloadExternalLexicon()
    #expect(LMAssembly.LMInstantiator.externalLexicon == nil)
  }

  /// 使用者資料夾內的同名檔案優先於 App 內建那一份；移除後退回內建。
  @Test
  func test_ExternalLexicon_UserFolderOverridesBundledCopy() throws {
    let fileName = try #require(LMMgr.externalLexiconFileName(mode: .imeModeCHT))
    let userCopy = URL(fileURLWithPath: LMMgr.dataFolderPath(isDefaultFolder: false))
      .appendingPathComponent(fileName)
    let hadUserCopy = FileManager.default.fileExists(atPath: userCopy.path)
    let backup = hadUserCopy ? try Data(contentsOf: userCopy) : nil
    defer {
      if let backup {
        try? backup.write(to: userCopy)
      } else {
        try? FileManager.default.removeItem(at: userCopy)
      }
    }

    try LMAssembly.LMExternalLexicon.Writer.write(
      to: userCopy.path,
      mode: LMAssembly.LMInstantiator.ExternalLexiconModeToken.cht,
      source: "user folder copy",
      converterVersion: "test",
      zhuyin: [],
      english: []
    )
    #expect(LMMgr.externalLexiconURL(mode: .imeModeCHT)?.path == userCopy.path)

    try FileManager.default.removeItem(at: userCopy)
    // 內建那一份在單元測試環境未必存在；存在時路徑必不等於使用者資料夾那一份。
    if let fallback = LMMgr.externalLexiconURL(mode: .imeModeCHT) {
      #expect(fallback.path != userCopy.path)
    }
  }

  /// 辭典設定分頁（Cocoa 版）的摘要標籤必須在開關切換的當下就刷新，
  /// 而非等到分頁重新開啟、`body` 重新求值時才更新（修正 Task 2 review round 1 的發現一）。
  @Test
  func test_ExternalLexicon_CocoaSummaryLabelRefreshesOnToggle() throws {
    let originalMode = PrefMgr.shared.mostRecentInputMode
    let originalEnabled = PrefMgr.shared.externalLexiconEnabled
    defer {
      PrefMgr.shared.mostRecentInputMode = originalMode
      PrefMgr.shared.externalLexiconEnabled = originalEnabled
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    PrefMgr.shared.mostRecentInputMode = Shared.InputMode.imeModeCHT.rawValue
    PrefMgr.shared.externalLexiconEnabled = false
    LMAssembly.LMInstantiator.unloadExternalLexicon()

    let fileName = try #require(LMMgr.externalLexiconFileName(mode: .imeModeCHT))
    let userCopy = URL(fileURLWithPath: LMMgr.dataFolderPath(isDefaultFolder: false))
      .appendingPathComponent(fileName)
    let hadUserCopy = FileManager.default.fileExists(atPath: userCopy.path)
    let backup = hadUserCopy ? try Data(contentsOf: userCopy) : nil
    defer {
      if let backup {
        try? backup.write(to: userCopy)
      } else {
        try? FileManager.default.removeItem(at: userCopy)
      }
    }
    try LMAssembly.LMExternalLexicon.Writer.write(
      to: userCopy.path,
      mode: LMAssembly.LMInstantiator.ExternalLexiconModeToken.cht,
      source: "cocoa refresh test",
      converterVersion: "test",
      zhuyin: [],
      english: []
    )

    let pane = SettingsPanesCocoa.Dictionary()
    _ = pane.view // 觸發 loadView()，讓 lblExternalLexiconSummary 依「未載入」文案完成初始化。
    #expect(
      pane.lblExternalLexiconSummary.attributedStringValue.string
        == "i18n:settings.externalLexicon.notLoaded".i18n
    )

    PrefMgr.shared.externalLexiconEnabled = true
    pane.lmmgrReloadExternalLexicon(NSButton())

    #expect(LMAssembly.LMInstantiator.externalLexicon?.meta.source == "cocoa refresh test")
    #expect(
      pane.lblExternalLexiconSummary.attributedStringValue.string.contains("cocoa refresh test")
    )
  }

  /// 切換輸入模式必須依新模式重新載入（或卸載）外部詞庫，不能仰賴「之後某次偏好同步
  /// 剛好也發生」才生效：`InputSession.inputMode` 的 `didSet` 過去只呼叫
  /// `synchronizer4LMPrefs?()`，並未連帶呼叫 `LMMgr.reloadExternalLexicon()`。
  /// 這裡刻意讓 CHS 那份使用者資料夾檔案不存在，藉此驗證「切到 CHS 時找不到對應詞庫、
  /// 因而卸載」這條路徑真的被模式切換觸發，而不是碰巧殘留了上一個模式的詞庫。
  @Test
  func test_ExternalLexicon_ReloadsOnInputModeSwitch() throws {
    let originalMode = PrefMgr.shared.mostRecentInputMode
    let originalEnabled = PrefMgr.shared.externalLexiconEnabled
    defer {
      PrefMgr.shared.mostRecentInputMode = originalMode
      PrefMgr.shared.externalLexiconEnabled = originalEnabled
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    PrefMgr.shared.externalLexiconEnabled = true

    let chtFileName = try #require(LMMgr.externalLexiconFileName(mode: .imeModeCHT))
    let chtCopy = URL(fileURLWithPath: LMMgr.dataFolderPath(isDefaultFolder: false))
      .appendingPathComponent(chtFileName)
    let hadCHTCopy = FileManager.default.fileExists(atPath: chtCopy.path)
    let chtBackup = hadCHTCopy ? try Data(contentsOf: chtCopy) : nil

    let chsFileName = try #require(LMMgr.externalLexiconFileName(mode: .imeModeCHS))
    let chsCopy = URL(fileURLWithPath: LMMgr.dataFolderPath(isDefaultFolder: false))
      .appendingPathComponent(chsFileName)
    let hadCHSCopy = FileManager.default.fileExists(atPath: chsCopy.path)
    let chsBackup = hadCHSCopy ? try Data(contentsOf: chsCopy) : nil

    defer {
      if let chtBackup {
        try? chtBackup.write(to: chtCopy)
      } else {
        try? FileManager.default.removeItem(at: chtCopy)
      }
      if let chsBackup {
        try? chsBackup.write(to: chsCopy)
      } else {
        try? FileManager.default.removeItem(at: chsCopy)
      }
    }

    let keyArray = ["ㄘㄜˋ"]
    try LMAssembly.LMExternalLexicon.Writer.write(
      to: chtCopy.path,
      mode: LMAssembly.LMInstantiator.ExternalLexiconModeToken.cht,
      source: "mode switch test (cht)",
      converterVersion: "test",
      zhuyin: [(readingKey: keyArray.joined(separator: "-"), value: "模式切換詞", score: -1.0, tier: .main)],
      english: []
    )
    try? FileManager.default.removeItem(at: chsCopy)
    // 前提檢查：環境中真的沒有其它管道（例如 App 內建那份）能供應 CHS 詞庫，
    // 否則下方「切到 CHS 應該卸載」的斷言驗證的就不是這條路徑了。
    guard LMMgr.externalLexiconURL(mode: .imeModeCHS) == nil else {
      Issue.record("測試前提失效：環境中已存在可用的 CHS 外部詞庫，此測試需要調整。")
      return
    }

    // 先歸零、再切到 CHT：確保接下來觀察到的載入是這次切換觸發的，而非先前殘留。
    LMAssembly.LMInstantiator.unloadExternalLexicon()
    testSession.inputMode = .imeModeNULL
    testSession.inputMode = .imeModeCHT
    #expect(
      LMAssembly.LMInstantiator.externalLexicon?.meta.mode
        == LMAssembly.LMInstantiator.ExternalLexiconModeToken.cht
    )
    #expect(LMAssembly.LMInstantiator.externalLexicon?.meta.source == "mode switch test (cht)")
    // 只看 `meta` 欄位不足以證明詞庫真的可用：`meta.mode` 與 `expectedMode` 用同一套
    // （錯誤）字串寫入與比對時，兩者恰好還是能配對成功，卻仍然可能被 `isExternalLexiconUsable`
    // 的模式檢查（比對 `ExternalLexiconModeToken` 而非呼叫端湊巧傳入的字串）擋下。
    // 直接建一個對應目前模式的 CHT instance，斷言 `isExternalLexiconUsable` 為真、
    // 且真的查得到 fixture 裡的詞，才是這個回歸真正該測的東西。
    let chtInstance = LMAssembly.LMInstantiator(isCHS: false).setOptions { config in
      config.isExternalLexiconEnabled = true
    }
    #expect(chtInstance.isExternalLexiconUsable)
    #expect(chtInstance.unigramsFor(keyArray: keyArray).map(\.current).contains("模式切換詞"))

    // 切到 CHS：找不到 CHS 詞庫，`reloadExternalLexicon()` 應該卸載掉剛剛那份 CHT 詞庫，
    // 而不是留著讓 CHS instance 繼續吃到繁體資料。
    testSession.inputMode = .imeModeCHS
    #expect(LMAssembly.LMInstantiator.externalLexicon == nil)
  }

  /// 直接驗證 `LMMgr.reloadExternalLexicon()` 這條生產路徑本身，而不是像其它測試那樣
  /// 直接呼叫 `LMInstantiator.loadExternalLexicon(expectedMode:)` 並手動指定一個字串。
  /// 詞庫檔以轉換器實際寫入的短 token（`ExternalLexiconModeToken.cht`）產生，
  /// 讓 `LMMgr` 用它自己換算模式字串的邏輯去載入，然後斷言載入後的詞庫真的「可用」
  /// ——`isExternalLexiconUsable` 為真，且查詢真的查得到 fixture 裡的詞——而不只是
  /// `externalLexicon` 非 nil 或 `meta` 欄位吻合。這正是先前遺漏的那類回歸：
  /// `LMMgr` 曾經傳入 `Shared.InputMode.rawValue`（長字串）去比對／載入詞庫檔，
  /// 但詞庫檔與轉換器一律寫入短字串 token，兩者對不上，導致隨 App 打包的正式詞庫
  /// 在正式環境永遠載入失敗——而所有測試都繞過 `LMMgr.reloadExternalLexicon()`，
  /// 各自手動用同一個（錯誤）字串寫入與載入，因而測不出這個落差。
  @Test
  func test_ExternalLexicon_LMMgrReloadPathLoadsAUsableLexicon() throws {
    let originalMode = PrefMgr.shared.mostRecentInputMode
    let originalEnabled = PrefMgr.shared.externalLexiconEnabled
    defer {
      PrefMgr.shared.mostRecentInputMode = originalMode
      PrefMgr.shared.externalLexiconEnabled = originalEnabled
      LMAssembly.LMInstantiator.unloadExternalLexicon()
    }
    PrefMgr.shared.mostRecentInputMode = Shared.InputMode.imeModeCHT.rawValue
    PrefMgr.shared.externalLexiconEnabled = true

    let fileName = try #require(LMMgr.externalLexiconFileName(mode: .imeModeCHT))
    let userCopy = URL(fileURLWithPath: LMMgr.dataFolderPath(isDefaultFolder: false))
      .appendingPathComponent(fileName)
    let hadUserCopy = FileManager.default.fileExists(atPath: userCopy.path)
    let backup = hadUserCopy ? try Data(contentsOf: userCopy) : nil
    defer {
      if let backup {
        try? backup.write(to: userCopy)
      } else {
        try? FileManager.default.removeItem(at: userCopy)
      }
    }

    let keyArray = ["ㄘㄜˋ"]
    try LMAssembly.LMExternalLexicon.Writer.write(
      to: userCopy.path,
      mode: LMAssembly.LMInstantiator.ExternalLexiconModeToken.cht,
      source: "lmmgr reload path test",
      converterVersion: "test",
      zhuyin: [(readingKey: keyArray.joined(separator: "-"), value: "詞庫可用詞", score: -1.0, tier: .main)],
      english: []
    )

    LMAssembly.LMInstantiator.unloadExternalLexicon()
    // 刻意呼叫 `LMMgr` 自己的入口，而非 `LMInstantiator.loadExternalLexicon`。
    LMMgr.reloadExternalLexicon()

    #expect(LMAssembly.LMInstantiator.externalLexicon?.meta.source == "lmmgr reload path test")
    let chtInstance = LMAssembly.LMInstantiator(isCHS: false).setOptions { config in
      config.isExternalLexiconEnabled = true
    }
    #expect(chtInstance.isExternalLexiconUsable)
    #expect(chtInstance.unigramsFor(keyArray: keyArray).map(\.current).contains("詞庫可用詞"))
  }
}
