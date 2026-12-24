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

// MARK: - 替代文字列（↑）：Darwin 端

extension MainAssemblyTests {
  private static let underlineKey = NSAttributedString.Key(rawValue: "NSUnderline")

  /// 目標段落以粗底線標示（`.ofAlternatives` 與帶 `alternativeTarget` 的 `.ofInputting`），其餘單線。
  @Test
  func test_Alternatives_TargetSegmentUsesThickUnderline() throws {
    let target = AlternativeTarget(keyOffset: 1, keyCount: 1, segmentIndex: 1)
    let state = IMEState.ofAlternatives(
      candidates: [(["ㄕㄨˋ"], "ㄕㄨˋ")],
      displayTextSegments: ["我", "數"],
      cursor: 1,
      target: target
    )
    let attributed = IMEStateParsed4Darwin(state).attributedString
    #expect(attributed.string == "我數")
    #expect(attributed.attribute(Self.underlineKey, at: 0, effectiveRange: nil) as? Int
      == IMEStateParsed4Darwin.AttrStrULStyle.single.rawValue)
    #expect(attributed.attribute(Self.underlineKey, at: 1, effectiveRange: nil) as? Int
      == IMEStateParsed4Darwin.AttrStrULStyle.thick.rawValue)
    var inputting = IMEState.ofInputting(displayTextSegments: ["我", "數"], cursor: 2)
    #expect(IMEStateParsed4Darwin(inputting).attributedString.attribute(Self.underlineKey, at: 1, effectiveRange: nil) as? Int
      == IMEStateParsed4Darwin.AttrStrULStyle.single.rawValue)
    inputting.data.alternativeTarget = target
    #expect(IMEStateParsed4Darwin(inputting).attributedString.attribute(Self.underlineKey, at: 1, effectiveRange: nil) as? Int
      == IMEStateParsed4Darwin.AttrStrULStyle.thick.rawValue)
  }

  /// `.ofAlternatives` 時候選窗橫向、單行、無右鍵選單，標題為替代文字；`.ofCandidates` 不受影響。
  @Test
  func test_Alternatives_DelegateForcesHorizontalSingleLineWindow() throws {
    let originalState = testSession.state
    let originalHorizontal = testSession.prefs.useHorizontalCandidateList
    defer {
      testSession.prefs.useHorizontalCandidateList = originalHorizontal
      testSession.state = originalState
    }
    testSession.prefs.useHorizontalCandidateList = false // 使用者偏好縱向選字窗。
    let target = AlternativeTarget(keyOffset: 0, keyCount: 1, segmentIndex: 0)
    testSession.state = IMEState.ofAlternatives(
      candidates: [(["ㄕㄨˋ"], "gjˋ"), (["ㄕㄨˋ"], "gj4")],
      displayTextSegments: ["數"],
      cursor: 0,
      target: target
    )
    #expect(testSession.isCandidateState)
    #expect(!testSession.isVerticalCandidateWindow)
    #expect(testSession.isCandidateWindowSingleLine)
    #expect(!testSession.isCandidateContextMenuEnabled)
    #expect(testSession.candidateToolTip(shortened: false).contains("Alternatives"))
    #expect(testSession.candidateToolTip(shortened: true) == "↕")
    #expect(testSession.candidatePairs(conv: false).map(\.value) == ["gjˋ", "gj4"])
    // 一般選字窗仍依偏好縱向。
    testSession.state = IMEState.ofCandidates(
      candidates: [(["ㄕㄨˋ"], "數")], displayTextSegments: ["數"], cursor: 0
    )
    #expect(testSession.isVerticalCandidateWindow)
  }

  /// 設定面板：新偏好有 metadata、可渲染、可透過 PrefMgr 讀寫。
  @Test
  func test_Alternatives_PreferenceRendersAndRoundTrips() throws {
    let original = PrefMgr.shared.showAlternativesOnCursorMove
    defer { PrefMgr.shared.showAlternativesOnCursorMove = original }
    #expect(UserDef.kShowAlternativesOnCursorMove.metaData != nil)
    #expect(UserDef.kShowAlternativesOnCursorMove.renderCocoa(fixWidth: 400, prefUITab: .tabBehavior) != nil)
    PrefMgr.shared.showAlternativesOnCursorMove = true
    #expect(testSession.prefs.showAlternativesOnCursorMove == true)
    PrefMgr.shared.showAlternativesOnCursorMove = false
    #expect(testSession.prefs.showAlternativesOnCursorMove == false)
  }
}
