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

// MARK: - 自動完成：Darwin 端

extension MainAssemblyTests {
  /// 新偏好有 metadata、可渲染、預設關閉、可透過 PrefMgr 讀寫；狀態資料可攜帶建議。
  @Test
  func test_AutoCompletion_PreferenceAndStateData() throws {
    let original = PrefMgr.shared.autoCompletionEnabled
    defer { PrefMgr.shared.autoCompletionEnabled = original }
    #expect(UserDef.kAutoCompletionEnabled.metaData != nil)
    #expect(UserDef.kAutoCompletionEnabled.renderCocoa(fixWidth: 400, prefUITab: .tabBehavior) != nil)
    #expect(UserDef.kAutoCompletionEnabled.metaData?.shortTitle?.contains("kAutoCompletionEnabled") == true)
    PrefMgr.shared.autoCompletionEnabled = true
    #expect(testSession.prefs.autoCompletionEnabled == true)
    var state = IMEState.ofInputting(displayTextSegments: ["我"], cursor: 1)
    let suggestion = AutoCompletionSuggestion(
      kind: .chinese, prefix: "ㄨㄛˇ", suffix: "再",
      replacementKeys: ["ㄨㄛˇ", "ㄗㄞˋ"], replacementValue: "我再", sourceKeyCount: 1
    )
    state.data.autoCompletion = suggestion
    state.data.tooltipColorState = .prompt
    #expect(state.data.autoCompletion == suggestion)
    #expect(state.data.autoCompletion?.kind == .chinese)
    #expect(IMEState.ofInputting(displayTextSegments: ["我"], cursor: 1).data.autoCompletion == nil)
  }
}
