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

// MARK: - 注音提示框：Darwin 端偏好

extension MainAssemblyTests {
  /// 新偏好有 metadata、可渲染、預設開啟、i18n 鍵可正常解析、可透過 PrefMgr 往返讀寫。
  /// - Remark: 依守則不得在此呼叫 `UserDef.resetAll()`（該函式會重置全部偏好，影響本套件其餘測試）；
  ///   本測試套件的 `init()` 已於每個測試開始前執行過一次，此處僅需以 defer 還原自己動到的值。
  @Test
  func test_SpellingHint_PreferenceAndDefault() throws {
    #expect(UserDef.kSpellingHintEnabled.rawValue == "SpellingHintEnabled")
    let metaData = try #require(UserDef.kSpellingHintEnabled.metaData)
    #expect(metaData.shortTitle == "i18n:UserDef.kSpellingHintEnabled.shortTitle")
    #expect(!("i18n:UserDef.kSpellingHintEnabled.shortTitle".i18n.isEmpty))
    #expect(!("i18n:UserDef.kSpellingHintEnabled.description".i18n.isEmpty))
    #expect(UserDef.kSpellingHintEnabled.renderCocoa(fixWidth: 400, prefUITab: .tabBehavior) != nil)

    // 預設值：全新環境下應為開啟。
    #expect(PrefMgr.shared.spellingHintEnabled == true)

    // 往返讀寫，並確認 InputSession 讀到的是同一份偏好。
    let original = PrefMgr.shared.spellingHintEnabled
    defer { PrefMgr.shared.spellingHintEnabled = original }
    PrefMgr.shared.spellingHintEnabled = false
    #expect(!PrefMgr.shared.spellingHintEnabled)
    #expect(testSession.prefs.spellingHintEnabled == false)
    PrefMgr.shared.spellingHintEnabled = true
    #expect(PrefMgr.shared.spellingHintEnabled)
    #expect(testSession.prefs.spellingHintEnabled == true)
  }
}
