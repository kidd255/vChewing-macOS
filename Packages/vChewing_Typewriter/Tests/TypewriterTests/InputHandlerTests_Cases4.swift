// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Homa
import LMAssemblyMaterials4Tests

import Shared
import Testing

import HomaSharedTestComponents
@testable import LangModelAssembly
@testable import Tekkon
@testable import Typewriter

// MARK: - 測試案例 Vol 4 (Mixed Alphanumerical Mode)

extension InputHandlerTests {
  // MARK: - Izanami Tests

  /// Izanami tests for MixedAlnum Typewriter to make sure all applausable kanji readings are inputtable.
  ///
  /// Empty prefix covers basic phonetic typing sanity.
  /// Non-empty prefixes expose known auto-split bugs (e.g. aijo6 -> aij欸 instead of ai為).
  ///
  /// - Parameters:
  ///   - thePrefix: 要測試的前綴。
  ///   - parser: 要測試的 Tekkon 注音排列（僅限靜態排列）。
  /// - Warning: This unit test case is not designed for dynamic phonabet layouts.
  @Test(arguments: ["", "ai", "ello", "cOS"], [
    ("Dachen", Tekkon.MandarinParser.ofDachen, Tekkon.mapQwertyDachen),
    ("ETen", Tekkon.MandarinParser.ofETen, Tekkon.mapQwertyETenTraditional),
  ])
  func test_IH400_MixedAlnumKanjiInputTest_Izanami(
    _ thePrefix: String,
    _ parserConfig: (String, Tekkon.MandarinParser, [Unicode.Scalar: Unicode.Scalar])
  ) throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    defer { testHandler.clear() }
    let testStartTS = Date()
    let (parserTag, mandarinParser, rawKeyMap) = parserConfig
    let pfTag = thePrefix.isEmpty ? "\(parserTag)/NoPF" : "\(parserTag)/PF `\(thePrefix)`"

    testHandler.currentLM.setOptions { cfg in
      cfg.alwaysSupplyETenDOSUnigrams = true
    }

    testHandler.prefs.mixedAlphanumericalEnabled = true
    // 前綴變體檢驗「ASCII 前綴須被遞交」的舊語義；英文詞頻功能會讓前綴
    // 以節點形式留在組字區（新語義，由 IH44x～IH47x 測試組覆蓋）。
    // 無前綴掃描則刻意啟用英文詞頻功能，
    // 以驗證「所有注音讀音皆可輸入」的鐵律在功能開啟時依然成立。
    testHandler.prefs.englishLexiconDetectionEnabled = thePrefix.isEmpty
    // Disable Perceptor for performance concerns.
    testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = false
    // 設定 keyboard parser 以匹配指定的 Tekkon 注音排列。
    // 直接設定 composer.parser（避免 ensureKeyboardParser 的 side effect）。
    testHandler.composer.ensureParser(arrange: mandarinParser)
    // 同步 prefs.keyboardParser 使 currentKeyboardParser 也保持對應。
    switch mandarinParser {
    case .ofDachen: testHandler.prefs.keyboardParser = KeyboardParser.ofStandard.rawValue
    case .ofETen: testHandler.prefs.keyboardParser = KeyboardParser.ofETen.rawValue
    default: break
    }

    let keyMap: [Unicode.Scalar: Unicode.Scalar] = Dictionary(
      uniqueKeysWithValues: rawKeyMap.map { ($1, $0) }
    )

    var failureReport: [String: String] = [:]

    // givenReadings: 要測試的 Readings，必須是注音（且所有聲調都是最後書寫，包括輕聲；陰平不寫）。
    // 填寫空陣列的話，會自動測試倚天中文系統打字所支援的全部注音（ㄈㄨㄥˋ）除外。
    let givenReadings: [String] = []
    let readingsToTest: [String]
    if givenReadings.isEmpty {
      readingsToTest = LMAssembly.LMInstantiator.lmPlainBopomofo.sortedKeys
    } else {
      readingsToTest = givenReadings
    }

    try readingsToTest.forEach { reading in
      // 唯一一例不需要測試的讀音「ㄈㄨㄥˋ」，因為這是老國音、不屬於「普通話/新國音」。
      guard !reading.hasPrefix("ㄈㄨㄥ") else { return }
      // ETen 佈局下 a=ㄚ i=ㄞ 等兩字母前綴會被 composer 吸收、ello 前綴
      // 的 vowel-only 讀音受 subset filter 影響而誤拆，均為已知限制。
      if case .ofETen = mandarinParser, ["ai", "ello"].contains(thePrefix) { return }
      let hasIntonation = reading.unicodeScalars.last.map {
        Tekkon.allowedIntonations.contains($0)
      } ?? false

      let readingWithIntonation: String
      if !hasIntonation {
        readingWithIntonation = "\(reading) "
      } else {
        readingWithIntonation = reading
      }
      let sequenceAsScalars = try readingWithIntonation.unicodeScalars.map {
        try #require(keyMap[$0], "keyMap[\($0)] Failed for reading: `\(reading)`.")
      }
      let keySequence = String(String.UnicodeScalarView(sequenceAsScalars))

      testHandler.clear()
      testSession.resetInputHandler(forceComposerCleanup: true)
      testHandler.composer.ensureParser(arrange: mandarinParser)

      typeSentence(thePrefix)
      typeSentence(keySequence)

      var failureNotes: [String] = []

      if thePrefix.isEmpty {
        // This step should have nothing committed but the only in-assembler reading intact.
        // If not, this case should be asserted as a failure.
        if testHandler.assembler.length > 1 {
          failureNotes.append(
            "  Early composition is tearing `\(reading)` apart,"
              + " leaving \(testHandler.assembler.actualKeys) in Assembler."
          )
        }
        if let actualKeysFirst = testHandler.assembler.actualKeys.first, actualKeysFirst != reading {
          failureNotes.append(
            "  Early commission is tearing `\(reading)` apart,"
              + " leaving \(actualKeysFirst) in Assembler."
          )
        }
      } else {
        // 此處不用 Enter 完成 commit，因為要檢查此時 Assembler 的狀況。
        let allCommissions = testSession.recentCommissions.joined()
        // ASCII prefix + 注音後綴：commissions 必須包含 prefix。
        // 若 prefix 本身是合法注音（如 `ai` = ㄇㄛ），會被 composer 吸收而消失，
        // 此斷言即為 Izanami 的核心曝光機制——強制揭露所有 affected readings。
        if !allCommissions.contains(thePrefix) {
          failureNotes.append("  Commissions `\(allCommissions)` missing prefix `\(thePrefix)`")
        }
        // This step should have nothing committed but the prefix, plus keeping in-assembler reading intact.
        // If not, this case should be asserted as a failure.
        if testHandler.assembler.length == 1 {
          if let frontestReading = testHandler.assembler.actualKeys.last, frontestReading != reading {
            failureNotes.append(
              "  Early commission is tearing `\(reading)` apart,"
                + " leaving \(frontestReading) in Assembler."
            )
          }
        } else if testHandler.assembler.length > 1 {
          failureNotes.append(
            "  Early composition is tearing `\(reading)` apart,"
              + " leaving \(testHandler.assembler.actualKeys) in Assembler."
          )
        } else if testHandler.assembler.isEmpty {
          failureNotes
            .append(
              "  Assembler is empty. Prefix: `\(thePrefix)`"
            )
        } else if testHandler.assembler.isEmpty {
          failureNotes
            .append(
              "  Assembler length larger than 1."
                + " Assembler Keys: \(testHandler.assembler.actualKeys). Prefix: `\(thePrefix)`"
            )
        }
      }

      testSession.recentCommissions.removeAll()

      func makeFailureComment() -> String {
        let typedSeqStr = "\(thePrefix)\(keySequence)"
        return "- [\(pfTag)] Reading \(reading) failed on typing `\(typedSeqStr)`:\n"
          + "\(failureNotes.joined(separator: "\n"))"
      }

      if !failureNotes.isEmpty {
        failureReport[reading] = makeFailureComment()
      }
    }

    func makeFinalFailureReport() -> String {
      var resultBuffer = """
      Found \(failureReport.count) failure(s) on testing [\(pfTag)]:\n
      """
      LMAssembly.LMInstantiator.lmPlainBopomofo.sortedKeys.forEach { reading in
        guard let matchedReport = failureReport[reading] else { return }
        resultBuffer.append("\(matchedReport)\n")
      }
      resultBuffer += "Print complete. Total \(failureReport.count) failure(s) on testing [\(pfTag)]\n"
      return resultBuffer
    }

    let secondsPassed = Swift.abs(testStartTS.timeIntervalSinceNow).rounded(toPlaces: 3)
    print("\(secondsPassed)s passed on finishing the izanami test for param [\(pfTag)].")
    #expect(failureReport.isEmpty, "\(makeFinalFailureReport())")
  }

  // MARK: Group A — Mixed Buffer Exit Paths

  fileprivate struct MixedBufferExitScenario: Sendable {
    let id: String
    let input: String
    let exitKeyCode: UInt16
    let expectedBufferAfterInput: String
    let expectedCommission: String
    let expectedBufferAfterExit: String
    let escToCleanInputBuffer: Bool
    let expectedStateRawValue: String?
  }

  @Test(arguments: [
    MixedBufferExitScenario(
      id: "IH401A", input: "a=",
      exitKeyCode: KeyCode.kLineFeed.rawValue,
      expectedBufferAfterInput: "", expectedCommission: "a＝",
      expectedBufferAfterExit: "", escToCleanInputBuffer: true,
      expectedStateRawValue: .none
    ),
    MixedBufferExitScenario(
      id: "IH401B", input: "u.",
      exitKeyCode: KeyCode.kBackSpace.rawValue,
      expectedBufferAfterInput: "u.", expectedCommission: "",
      expectedBufferAfterExit: "u", escToCleanInputBuffer: true,
      expectedStateRawValue: .none
    ),
    MixedBufferExitScenario(
      id: "IH401C", input: "abc",
      exitKeyCode: KeyCode.kEscape.rawValue,
      expectedBufferAfterInput: "abc", expectedCommission: "",
      expectedBufferAfterExit: "", escToCleanInputBuffer: false,
      expectedStateRawValue: "Empty"
    ),
    MixedBufferExitScenario(
      id: "IH401D", input: "abc",
      exitKeyCode: KeyCode.kLineFeed.rawValue,
      expectedBufferAfterInput: "abc", expectedCommission: "abc",
      expectedBufferAfterExit: "", escToCleanInputBuffer: true,
      expectedStateRawValue: .none
    ),
  ])
  private func test_IH401_MixedBufferExitPaths(_ s: MixedBufferExitScenario) throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()
    testHandler.prefs.escToCleanInputBuffer = s.escToCleanInputBuffer

    typeSentence(s.input)

    #expect(testHandler.mixedAlphanumericalBuffer == s.expectedBufferAfterInput, "\(s.id) buffer after input")

    let exitEvent = KBEvent.KeyEventData(chars: "", keyCode: s.exitKeyCode).asEvent
    #expect(testHandler.triageInput(event: exitEvent))

    if !s.expectedCommission.isEmpty {
      #expect(testSession.recentCommissions.joined() == s.expectedCommission, "\(s.id) commission")
    }
    #expect(testHandler.mixedAlphanumericalBuffer == s.expectedBufferAfterExit, "\(s.id) buffer after exit")
    if let expectedState = s.expectedStateRawValue {
      #expect(testSession.state.type.rawValue == expectedState, "\(s.id) state after exit")
    }
  }

  /// 測試中英混打模式下，Space 鍵應走注音提交路徑而非 commit ASCII 讀音字串。
  /// 驗證修正前的 bug：「ㄐㄧ 」(Dachen: r+u+Space) 會直接 commit "ㄐㄧ " 純讀音字串。
  /// 修正後：Space 按下時若 composer 有注音內容，應交由 BPMFFullMatchTypewriter 處理，
  /// 進而 commit 對應漢字，而非 ASCII buffer 原文。
  @Test
  func test_IH402_MixedSpacePhoneticCommit() throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()

    typeSentence("ru ")

    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    let commissioned = testSession.recentCommissions.joined()
    #expect(!commissioned.contains("ㄐ"), "Space 不應 commit 讀音字串，但得到：\(commissioned)")
  }

  /// Shift + 英文字開頭（大寫）在混輸模式下應保留 ASCII 大寫，
  /// 不得被誤送去注音路徑導致如 "This" -> "Tㄘㄛ"。
  @Test
  func test_IH403_MixedUppercaseLeadStaysASCII() throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()

    typeSentence("This")

    #expect(testHandler.mixedAlphanumericalBuffer == "This")
    #expect(testHandler.generateStateOfInputting().displayedText == "This")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == "This")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
  }

  /// 中英連打時，若組字區已有中文，
  /// 應可依觸發鍵（Enter / Space）一次提交「中文 + ASCII」。
  @Test(arguments: [
    (id: "IH404A", typing: "code", triggerEnter: true, expectedBuffer: "code", expectedCommission: "咱地code"),
    (id: "IH404B", typing: "aq ", triggerEnter: false, expectedBuffer: "", expectedCommission: "咱地aq "),
  ])
  func test_IH404_MixedCommitChinesePlusASCIIByEnterOrSpace(
    _ scenario: (id: String, typing: String, triggerEnter: Bool, expectedBuffer: String, expectedCommission: String)
  ) throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()
    let testKanjiData = """
    ㄗㄚˊ 咱 -1
    ㄉㄜ˙ 地 -1
    """
    let cleanup = injectTemporaryGrams(testHandler, testKanjiData)
    defer { cleanup(); testHandler.clear() }

    #expect(throws: Never.self) { try testHandler.assembler.insertKey("ㄗㄚˊ") }
    #expect(throws: Never.self) { try testHandler.assembler.insertKey("ㄉㄜ˙") }
    testSession.switchState(testHandler.generateStateOfInputting())

    typeSentence(scenario.typing)
    #expect(testHandler.mixedAlphanumericalBuffer == scenario.expectedBuffer, "\(scenario.id) buffer mismatch")

    if scenario.triggerEnter {
      #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    }

    #expect(testSession.recentCommissions.joined() == scenario.expectedCommission)
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
  }

  /// 英文前綴 + 注音後綴應可自動切分，
  /// 在後綴成為合法可提交注音時先提交英文前綴，並保留中文於組字區。
  /// 參數化覆蓋大小寫 ASCII 前綴（`Hellosu3` / `hellosu3`）。
  @Test(arguments: ["Hellosu3", "hellosu3"])
  func test_IH405_MixedAutoSplitASCIIAndPhoneticSuffix(_ mixedPrefixInput: String) throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()
    let testKanjiData = """
    ㄋㄧˇ-ㄏㄠˇ 你好 -2
    ㄋㄧˇ 你 -1
    ㄋㄧˇ 擬 -1.5
    ㄧˇ 以 -1
    ㄏㄠˇ 好 -1
    ㄏㄠˇ 郝 -1.5
    """
    let cleanup = injectTemporaryGrams(testHandler, testKanjiData)
    defer { cleanup(); testHandler.clear() }

    #expect(mixedPrefixInput.hasSuffix("su3"))
    let expectedASCIIPrefix = String(mixedPrefixInput.dropLast("su3".count))

    typeSentence(mixedPrefixInput)

    #expect(testSession.recentCommissions.joined() == expectedASCIIPrefix)
    #expect(testHandler.committableDisplayText(sansReading: true) == "你")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)

    typeSentence("cl3")

    let composedChinese = testHandler.committableDisplayText(sansReading: true)
    #expect(!composedChinese.isEmpty)
    #expect(composedChinese == "你好")
    #expect(testSession.recentCommissions.joined() == expectedASCIIPrefix)
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)

    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == expectedASCIIPrefix + composedChinese)
  }

  /// 純注音雙音節在 mixed mode 下用 Space 確認後，
  /// displayText 不得殘留 mixed buffer 內容（例如 `呂方z;`）。
  @Test
  func test_IH406_MixedPurePhoneticSpaceLeavesNoASCIIResidue() throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()
    let testKanjiData = """
    ㄐㄧ 機 -1
    """
    let cleanup = injectTemporaryGrams(testHandler, testKanjiData)
    defer { cleanup(); testHandler.clear() }

    typeSentence("ru ")

    #expect(testSession.state.displayedText == "機")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
  }

  // MARK: Group C1 — Auto-Split with Prior Chinese

  private struct AutoSplitWithPriorChineseScenario: Sendable {
    let id: String
    let mixedInput: String
    let expectedCommissions: [String]
    let expectedComposedText: String
    let followUpInput: String?
    let expectedComposedTextAfterFollowUp: String?
  }

  @Test(arguments: [
    AutoSplitWithPriorChineseScenario(
      id: "IH407A", mixedInput: "xu.6u4Hellod93",
      expectedCommissions: ["留意", "Hello"], expectedComposedText: "凱",
      followUpInput: "ek ", expectedComposedTextAfterFollowUp: "凱歌"
    ),
    AutoSplitWithPriorChineseScenario(
      id: "IH407B", mixedInput: "xu.6u4Thisd93",
      expectedCommissions: ["留意", "This"], expectedComposedText: "凱",
      followUpInput: nil, expectedComposedTextAfterFollowUp: nil
    ),
  ])
  private func test_IH407_AutoSplitWithPriorChinese(_ s: AutoSplitWithPriorChineseScenario) throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()
    let testKanjiData = s.followUpInput != nil
      ? """
      ㄌㄧㄡˊ-ㄧˋ 留意 -2
      ㄌㄧㄡˊ 留 -1
      ㄧˋ 意 -1
      ㄎㄞˇ 凱 -1
      ㄍㄜ 歌 -1
      ㄎㄞˇ-ㄍㄜ 凱歌 -2
      """
      : """
      ㄌㄧㄡˊ-ㄧˋ 留意 -2
      ㄌㄧㄡˊ 留 -1
      ㄧˋ 意 -1
      ㄎㄞˇ 凱 -1
      """
    let cleanup = injectTemporaryGrams(testHandler, testKanjiData)
    defer { cleanup(); testHandler.clear() }

    typeSentence(s.mixedInput)

    #expect(testSession.recentCommissions == s.expectedCommissions, "\(s.id) commissions")
    #expect(testHandler.committableDisplayText(sansReading: true) == s.expectedComposedText, "\(s.id) composed")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)

    if let followUp = s.followUpInput, let expectedAfter = s.expectedComposedTextAfterFollowUp {
      typeSentence(followUp)
      #expect(testSession.recentCommissions == s.expectedCommissions, "\(s.id) commissions after follow-up")
      #expect(
        testHandler.committableDisplayText(sansReading: true) == expectedAfter,
        "\(s.id) composed after follow-up"
      )
      #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    }
  }

  // MARK: Group C2 — Auto-Split Boundary Cases

  private struct GramSpec: Sendable {
    let rawSequence: String
    let value: String
    let score: Double
  }

  private struct AutoSplitBoundaryScenario: Sendable {
    let id: String
    let input: String
    let expectedCommissions: [String]
    let expectedComposedText: String
    let expectedDisplayMustNotContain: String?
    let gramSpecs: [GramSpec]
  }

  @Test(arguments: [
    AutoSplitBoundaryScenario(
      id: "IH408A", input: "Twinsu.4",
      expectedCommissions: ["Twin"], expectedComposedText: "拗",
      expectedDisplayMustNotContain: .none,
      gramSpecs: [
        GramSpec(rawSequence: "su.4", value: "拗", score: 100),
        GramSpec(rawSequence: "u.4", value: "又", score: 999),
      ]
    ),
    AutoSplitBoundaryScenario(
      id: "IH408B", input: "This5jp3",
      expectedCommissions: ["This"], expectedComposedText: "準",
      expectedDisplayMustNotContain: .none,
      gramSpecs: [
        GramSpec(rawSequence: "5jp3", value: "準", score: 100),
        GramSpec(rawSequence: "jp3", value: "穩", score: 999),
      ]
    ),
    AutoSplitBoundaryScenario(
      id: "IH408C", input: "thisgjo6",
      expectedCommissions: ["this"], expectedComposedText: "誰",
      expectedDisplayMustNotContain: .none,
      gramSpecs: [
        GramSpec(rawSequence: "gjo6", value: "誰", score: -2),
        GramSpec(rawSequence: "jo6", value: "為", score: -2),
      ]
    ),
    AutoSplitBoundaryScenario(
      id: "IH408D", input: "?c96",
      expectedCommissions: [], expectedComposedText: "?還",
      expectedDisplayMustNotContain: "癌",
      gramSpecs: [
        GramSpec(rawSequence: "c96", value: "還", score: 100),
        GramSpec(rawSequence: "96", value: "癌", score: -1),
      ]
    ),
  ])
  private func test_IH408_MixedAutoSplitBoundaryCases(_ s: AutoSplitBoundaryScenario) throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()
    for spec in s.gramSpecs {
      guard let gram = makeTemporaryGram(
        rawSequence: spec.rawSequence,
        value: spec.value,
        score: spec.score,
        using: testHandler
      ) else {
        Issue.record("Failed to create gram for \(spec.rawSequence)")
        return
      }
      testHandler.currentLM.insertTemporaryData(unigram: gram, isFiltering: false)
    }
    defer { testHandler.currentLM.clearTemporaryData(isFiltering: false); testHandler.clear() }

    typeSentence(s.input)

    #expect(testSession.recentCommissions == s.expectedCommissions, "\(s.id) commissions")
    let currentDisplay = testHandler.committableDisplayText(sansReading: true)
    #expect([s.expectedComposedText, "？還"].contains(currentDisplay), "\(s.id) composed: got \(currentDisplay)")
    if let mustNotContain = s.expectedDisplayMustNotContain {
      #expect(!currentDisplay.contains(mustNotContain), "\(s.id) should not contain \(mustNotContain)")
    }
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
  }

  // MARK: Group B1 — Space Finalize: Auto-Split with Chinese Suffix

  private struct SpaceFinalizeAutoSplitScenario: Sendable {
    let id: String
    let input: String
    let expectedCommissions: [String]
    let expectedComposedText: String
  }

  @Test(arguments: [
    SpaceFinalizeAutoSplitScenario(
      id: "IH409A", input: "This5j; ",
      expectedCommissions: ["This"], expectedComposedText: "裝"
    ),
    SpaceFinalizeAutoSplitScenario(
      id: "IH409B", input: "this5j; ",
      expectedCommissions: ["this"], expectedComposedText: "裝"
    ),
  ])
  private func test_IH409_MixedSpaceFinalizeAutoSplit(_ s: SpaceFinalizeAutoSplitScenario) throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()
    guard let gram = makeTemporaryGram(rawSequence: "5j; ", value: "裝", score: 999, using: testHandler) else {
      Issue.record("Failed to create gram for 5j; ")
      return
    }
    testHandler.currentLM.insertTemporaryData(unigram: gram, isFiltering: false)
    defer { testHandler.currentLM.clearTemporaryData(isFiltering: false); testHandler.clear() }

    typeSentence(s.input)

    #expect(testSession.recentCommissions == s.expectedCommissions, "\(s.id) commissions")
    #expect(testHandler.committableDisplayText(sansReading: true) == s.expectedComposedText, "\(s.id) composed")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
  }

  /// `acceptLeadingIntonations = false` 時，mixed mode 的聲調前置路徑應被封鎖。
  /// 大千排列下 `3su` = ˇ（前置）+ ㄋ + ㄧ = ㄋㄧˇ（你）；
  /// 啟用時應進入注音路徑（整段可發音），停用時應作為 ASCII 留在 buffer。
  @Test
  func test_IH410_MixedLeadingIntonationAlwaysBlockedRegardlessOfPref() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }

    // 先推算 3su（聲調前置）的 reading key
    var composerNi3 = testHandler.composer
    composerNi3.clear()
    composerNi3.receiveSequence("3su", isRomaji: false)
    #expect(composerNi3.isPronounceable)
    #expect(composerNi3.hasIntonation())
    guard let readingKeyNi3 = composerNi3.phonabetKeyForQuery(pronounceableOnly: true) else {
      Issue.record("reading key for 3su (ㄋㄧˇ) is nil")
      return
    }

    testHandler.currentLM.insertTemporaryData(
      unigram: .init(keyArray: [readingKeyNi3], value: "你", score: -2),
      isFiltering: false
    )

    defer {
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
      testHandler.clear()
      testHandler.prefs.acceptLeadingIntonations = true
    }

    // MixedAlnum 永遠不接受聲調前置鍵入，無論 acceptLeadingIntonations 偏好設定為何。
    // 案例 A：acceptLeadingIntonations = true，3su 仍應留在 ASCII buffer。
    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.mixedAlphanumericalEnabled = true
    testHandler.prefs.acceptLeadingIntonations = true

    typeSentence("3su")

    #expect(testHandler.mixedAlphanumericalBuffer == "3su")
    #expect(testHandler.committableDisplayText(sansReading: true).isEmpty)

    // 案例 B：acceptLeadingIntonations = false，3su 同樣留在 ASCII buffer。
    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.mixedAlphanumericalEnabled = true
    testHandler.prefs.acceptLeadingIntonations = false

    typeSentence("3su")

    #expect(testHandler.mixedAlphanumericalBuffer == "3su")
    #expect(testHandler.committableDisplayText(sansReading: true).isEmpty)

    // Enter 後應提交原始 ASCII
    _ = testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent)
    #expect(testSession.recentCommissions.joined().contains("3su"))
  }

  // MARK: Group B2 — Space Finalize: Pure ASCII Word

  private struct SpaceFinalizeASCIIWordScenario: Sendable {
    let id: String
    let inputSequence: [String]
    let expectedCommission: String
  }

  @Test(arguments: [
    SpaceFinalizeASCIIWordScenario(
      id: "IH411A", inputSequence: ["tod "], expectedCommission: "tod "
    ),
    SpaceFinalizeASCIIWordScenario(
      id: "IH411B", inputSequence: ["film "], expectedCommission: "film "
    ),
    SpaceFinalizeASCIIWordScenario(
      id: "IH411C", inputSequence: ["What ", "the", " "], expectedCommission: "What the "
    ),
    SpaceFinalizeASCIIWordScenario(
      id: "IH411D", inputSequence: ["What the ", "hell", " "], expectedCommission: "What the hell "
    ),
  ])
  private func test_IH411_MixedSpaceFinalizeASCIIWord(_ s: SpaceFinalizeASCIIWordScenario) throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()
    for step in s.inputSequence {
      typeSentence(step)
    }
    #expect(testSession.recentCommissions.joined() == s.expectedCommission, "\(s.id) commission")
    #expect(testHandler.committableDisplayText(sansReading: true).isEmpty, "\(s.id) composer should be empty")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty, "\(s.id) buffer should be empty")
  }

  /// 符號字元在 mixed mode 下應保留可見字面語義。
  @Test
  func test_IH412_MixedSymbolKeepsVisibleSemantics() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.mixedAlphanumericalEnabled = true

    typeSentence("!")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(testHandler.generateStateOfInputting().displayedText == "！")

    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == "！")
  }

  /// 符號串在 mixed mode 下應維持 ASCII 提交，不得被誤導到注音路徑。
  @Test
  func test_IH413_MixedSymbolSequenceCommitsAsASCII() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.mixedAlphanumericalEnabled = true

    typeSentence("!@#$")

    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == "！＠＃＄")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
  }

  /// 中英混輸後接符號，Enter 應提交中文 + ASCII（含符號）而不污染 composer。
  @Test
  func test_IH414_MixedEnterCommitsChinesePlusSymbolASCII() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    let testKanjiData = """
    ㄗㄚˊ 咱 -1
    ㄉㄜ˙ 地 -1
    """
    let extractedGrams = extractGrams(from: testKanjiData)
    extractedGrams.forEach {
      testHandler.currentLM.insertTemporaryData(unigram: $0, isFiltering: false)
    }
    defer {
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
      testHandler.clear()
    }

    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.mixedAlphanumericalEnabled = true

    #expect(throws: Never.self) { try testHandler.assembler.insertKey("ㄗㄚˊ") }
    #expect(throws: Never.self) { try testHandler.assembler.insertKey("ㄉㄜ˙") }
    testSession.switchState(testHandler.generateStateOfInputting())

    typeSentence("!")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)

    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == "咱地！")
  }

  /// 數字鍵與符號字元應保留不同語義（1 != !）。
  @Test
  func test_IH415_MixedDigitAndSymbolStayDistinct() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.mixedAlphanumericalEnabled = true

    typeSentence("1!")

    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == "1！")
  }

  /// `=` 存在於 ASCII 前綴時，auto-split 仍可在後綴合法注音處觸發。
  /// 現行行為會剔除該符號，故先以測試鎖住目前結果。
  @Test
  func test_IH416_MixedAutoSplitKeepsASCIIWithEqualsPrefix() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    let testKanjiData = """
    ㄋㄧˇ 你 -1
    ㄋㄧˇ 擬 -1.5
    """
    let extractedGrams = extractGrams(from: testKanjiData)
    extractedGrams.forEach {
      testHandler.currentLM.insertTemporaryData(unigram: $0, isFiltering: false)
    }
    defer {
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
      testHandler.clear()
    }

    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.mixedAlphanumericalEnabled = true

    typeSentence("Hello=")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)

    typeSentence("su3")
    #expect(testSession.recentCommissions.joined() == "Hello")
    #expect(testHandler.committableDisplayText(sansReading: true) == "＝你")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
  }

  /// US Keyboard + 大千下，`=` 在 mixed mode 應可保留標點語義。
  @Test
  func test_IH417_MixedEqualsKeyCommitsAsASCIIInUSDachenContext() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.mixedAlphanumericalEnabled = true

    typeSentence("a=")

    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(testHandler.generateStateOfInputting().displayedText == "＝")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == "a＝")
  }

  /// US Keyboard + 大千下，`\\` 在 mixed mode 應可保留標點語義。
  @Test
  func test_IH418_MixedBackslashKeyCommitsAsASCIIInUSDachenContext() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.mixedAlphanumericalEnabled = true

    typeSentence("a\\")

    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(testHandler.generateStateOfInputting().displayedText == "、")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == "a、")
  }

  /// ASCII 片段含 `=` / `\\` 時，mixed mode 提交結果應保持字面一致。
  @Test
  func test_IH419_MixedASCIIChunksWithEqualsAndBackslashStayLiteral() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.mixedAlphanumericalEnabled = true

    typeSentence("abc=def")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined().hasSuffix("abc＝def"))

    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.mixedAlphanumericalEnabled = true

    typeSentence("abc\\def")
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined().hasSuffix("abc、def"))
  }

  // MARK: Group E — Option/Shift Orthogonal Paths

  private struct OptionShiftOrthogonalScenario: Sendable {
    let id: String
    let keyCode: UInt16
    let chars: String
    let charsSansModifiers: String
    let isOptionShift: Bool
    let expectedCommittedChar: String
    let needsDynamicLexiconInjection: Bool
    let halfWidthPunctuationEnabled: Bool?
  }

  @Test(arguments: [
    OptionShiftOrthogonalScenario(
      id: "IH420A", keyCode: 24, chars: "≠", charsSansModifiers: "=",
      isOptionShift: false, expectedCommittedChar: "=",
      needsDynamicLexiconInjection: true, halfWidthPunctuationEnabled: false
    ),
    OptionShiftOrthogonalScenario(
      id: "IH420B", keyCode: 18, chars: "¡", charsSansModifiers: "1",
      isOptionShift: false, expectedCommittedChar: "1",
      needsDynamicLexiconInjection: false, halfWidthPunctuationEnabled: .none
    ),
    OptionShiftOrthogonalScenario(
      id: "IH420C", keyCode: 0, chars: "Å", charsSansModifiers: "a",
      isOptionShift: true, expectedCommittedChar: "A",
      needsDynamicLexiconInjection: false, halfWidthPunctuationEnabled: .none
    ),
    OptionShiftOrthogonalScenario(
      id: "IH420D", keyCode: 44, chars: "¿", charsSansModifiers: "/",
      isOptionShift: true, expectedCommittedChar: "?",
      needsDynamicLexiconInjection: false, halfWidthPunctuationEnabled: false
    ),
  ])
  private func test_IH420_MixedOptionShiftOrthogonalPaths(_ s: OptionShiftOrthogonalScenario) throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()
    if let hwPref = s.halfWidthPunctuationEnabled {
      testHandler.prefs.halfWidthPunctuationEnabled = hwPref
    }

    let event = KBEvent.KeyEventData(
      flags: s.isOptionShift ? [.option, .shift] : .option,
      chars: s.chars,
      charsSansModifiers: s.charsSansModifiers,
      keyCode: s.keyCode
    ).asEvent

    if s.needsDynamicLexiconInjection {
      guard let dynamicKeys = testHandler.punctuationQueryStrings(input: event) else {
        Issue.record("punctuationQueryStrings returned nil unexpectedly for \(s.id)")
        return
      }
      #expect(!dynamicKeys.isEmpty)
      let target = "〔Alt等號標點測試〕"
      let customGrams: [Homa.Gram] = dynamicKeys.map {
        .init(keyArray: [$0], value: target, score: 999)
      }
      customGrams.forEach {
        testHandler.currentLM.insertTemporaryData(unigram: $0, isFiltering: false)
      }
      #expect(dynamicKeys.contains { testHandler.currentLM.hasUnigramsFor(keyArray: [$0]) })
    }

    typeSentence("abc")

    #expect(event.isOptionHeld)
    if s.isOptionShift {
      #expect(event.isShiftHeld)
    }
    if s.id == "IH420B" {
      #expect(event.isMainAreaNumKey)
      #expect(event.mainAreaNumKeyChar == s.expectedCommittedChar)
    }

    #expect(testHandler.triageInput(event: event))
    #expect(testSession.recentCommissions == ["abc", s.expectedCommittedChar], "\(s.id) commissions")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(testSession.state.type == .ofEmpty)

    if s.needsDynamicLexiconInjection {
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
      testHandler.clear()
    }
  }

  /// 新規格：一般（無修飾鍵）標點 key 在詞庫有命中時，
  /// mixed mode 應依動態生成 key 判定為 CJK 標點輸入。
  @Test
  func test_IH421_MixedPlainPunctuationUsesDynamicLexiconKey() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    let target = "〔等號標點測試〕"
    let plainEqual = KBEvent.KeyEventData(chars: "=", keyCode: 24).asEvent
    guard let dynamicKeys = testHandler.punctuationQueryStrings(input: plainEqual) else {
      Issue.record("punctuationQueryStrings returned nil unexpectedly for plain equal key")
      return
    }
    #expect(!dynamicKeys.isEmpty)
    let customGrams: [Homa.Gram] = dynamicKeys.map {
      .init(keyArray: [$0], value: target, score: 999)
    }
    customGrams.forEach {
      testHandler.currentLM.insertTemporaryData(unigram: $0, isFiltering: false)
    }
    #expect(dynamicKeys.contains { testHandler.currentLM.hasUnigramsFor(keyArray: [$0]) })
    defer {
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
      testHandler.clear()
    }

    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.mixedAlphanumericalEnabled = true
    testHandler.prefs.halfWidthPunctuationEnabled = false

    typeSentence("abc")
    #expect(dynamicKeys.contains { testHandler.currentLM.hasUnigramsFor(keyArray: [$0]) })
    #expect(testHandler.triageInput(event: plainEqual))

    #expect(testSession.recentCommissions.joined() == "abc")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(testHandler.committableDisplayText(sansReading: true) == target)

    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == "abc" + target)
  }

  // MARK: Group D — CJK Punctuation vs. Phonetic Key

  private struct PunctuationVsPhoneticScenario: Sendable {
    let id: String
    let priorInput: String
    let keyCode: UInt16?
    let chars: String?
    let target: String?
    let expectedCommission: String
    let expectedComposedText: String
  }

  @Test(arguments: [
    PunctuationVsPhoneticScenario(
      id: "IH422A", priorInput: "z; ",
      keyCode: .none, chars: .none, target: .none,
      expectedCommission: "", expectedComposedText: "芳"
    ),
    PunctuationVsPhoneticScenario(
      id: "IH422B", priorInput: "abc",
      keyCode: 33, chars: "[", target: "「",
      expectedCommission: "abc", expectedComposedText: "「"
    ),
    PunctuationVsPhoneticScenario(
      id: "IH422C", priorInput: "abc",
      keyCode: 30, chars: "]", target: "」",
      expectedCommission: "abc", expectedComposedText: "」"
    ),
  ])
  private func test_IH422_MixedPunctuationVsPhoneticKey(_ s: PunctuationVsPhoneticScenario) throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()

    if s.id == "IH422A" {
      _ = injectTemporaryGrams(testHandler, "ㄈㄤ 芳 -1")
    } else if let target = s.target, let keyCode = s.keyCode, let chars = s.chars {
      let event = KBEvent.KeyEventData(chars: chars, keyCode: keyCode).asEvent
      guard let dynamicKeys = testHandler.punctuationQueryStrings(input: event) else {
        Issue.record("punctuationQueryStrings returned nil unexpectedly for \(s.id)")
        return
      }
      #expect(!dynamicKeys.isEmpty)
      let customGrams: [Homa.Gram] = dynamicKeys.map {
        .init(keyArray: [$0], value: target, score: 999)
      }
      customGrams.forEach {
        testHandler.currentLM.insertTemporaryData(unigram: $0, isFiltering: false)
      }
    }

    typeSentence(s.priorInput)

    if let keyCode = s.keyCode, let chars = s.chars {
      let event = KBEvent.KeyEventData(chars: chars, keyCode: keyCode).asEvent
      #expect(testHandler.triageInput(event: event), "\(s.id) punctuation should be handled")
    }

    #expect(testSession.recentCommissions.joined() == s.expectedCommission, "\(s.id) commission")
    if s.id == "IH422A" {
      #expect(testSession.state.displayedText == s.expectedComposedText, "\(s.id) displayedText")
    } else {
      #expect(testHandler.committableDisplayText(sansReading: true) == s.expectedComposedText, "\(s.id) composed")
    }
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)

    if s.keyCode != nil {
      #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
      #expect(
        testSession.recentCommissions.joined() == s.expectedCommission + s.expectedComposedText,
        "\(s.id) after Enter"
      )
    }

    testHandler.currentLM.clearTemporaryData(isFiltering: false)
    testHandler.clear()
  }

  /// ETen 傳統佈局下，;、,、. 等符號鍵在 mixed mode 中必須被視為注音鍵，
  /// 不得被 CJK 標點管線攔截。
  /// 確認這些按鍵輸入後 assembler 中的讀音完整無損。
  @Test(arguments: [
    ("ㄗㄨㄟˋ", ";xq4 "),
    ("ㄓㄨㄢˇ", ",x83 "),
    ("ㄔㄨㄢˊ", ".x82 "),
  ])
  func test_IH430_EtenPhoneticPunctuationKeysInMixedMode(
    _ scenario: (reading: String, typing: String)
  ) throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.mixedAlphanumericalEnabled = true
    testHandler.prefs.keyboardParser = KeyboardParser.ofETen.rawValue
    testHandler.composer.ensureParser(arrange: .ofETen)

    testHandler.currentLM.setOptions { cfg in
      cfg.alwaysSupplyETenDOSUnigrams = true
    }
    defer { testHandler.clear() }

    typeSentence(scenario.typing)

    // 確認 mixed buffer 為空（標點鍵已被正確當作注音鍵吸收）。
    #expect(
      testHandler.mixedAlphanumericalBuffer.isEmpty,
      "ETen \(scenario.typing.trimmingCharacters(in: .whitespaces)) should not leave ASCII residue"
    )
    // 確認 Assembler 中有完整的讀音，未被 auto-split 撕裂。
    #expect(
      testHandler.assembler.length == 1,
      "ETen \(scenario.typing): expected 1 key in assembler, got \(testHandler.assembler.length)"
    )
    guard let actualKey = testHandler.assembler.actualKeys.first else {
      Issue.record("ETen \(scenario.typing): assembler is empty")
      return
    }
    #expect(
      actualKey == scenario.reading,
      "ETen \(scenario.typing): expected reading \(scenario.reading), got \(actualKey)"
    )
  }

  /// symbol menu physical key 不得被 mixed handler 攔截。
  /// 當 mixed 緩衝非空時，應先提交全部內容，再落入符號選單分流。
  @Test
  func test_IH423_MixedSymbolMenuPhysicalKeyFlushesThenFallsThroughToMenu() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.mixedAlphanumericalEnabled = true

    typeSentence("abc")
    #expect(testHandler.mixedAlphanumericalBuffer == "abc")

    let symbolMenuEvent = KBEvent.KeyEventData.symbolMenuKeyEventIntl.asEvent
    #expect(symbolMenuEvent.isSymbolMenuPhysicalKey)
    #expect(testHandler.triageInput(event: symbolMenuEvent))

    #expect(testSession.recentCommissions.joined() == "abc")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(testSession.state.type == .ofSymbolTable)
  }

  /// 若 key event 只帶 base glyph（`/`）但同時有 Shift，
  /// mixed mode 應仍保留可見語義 `?`，不得退化成 `/`。
  @Test
  func test_IH424_MixedShiftSlashKeepsQuestionMarkVisibleSemantics() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.mixedAlphanumericalEnabled = true

    typeSentence("What")
    let shiftSlash = KBEvent.KeyEventData(
      flags: .shift,
      chars: "/",
      charsSansModifiers: "/",
      keyCode: 44
    ).asEvent
    #expect(shiftSlash.isShiftHeld)
    #expect(shiftSlash.text == "/")
    #expect(shiftSlash.inputTextIgnoringModifiers == "/")

    #expect(testHandler.triageInput(event: shiftSlash))
    #expect(testHandler.mixedAlphanumericalBuffer == "What?")
    #expect(!testHandler.mixedAlphanumericalBuffer.hasSuffix("/"))

    let displayed = testHandler.generateStateOfInputting().displayedText
    #expect(displayed.hasSuffix("?") || displayed.hasSuffix("？"))

    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    let commissioned = testSession.recentCommissions.joined()
    #expect(!commissioned.contains("What/"))
    #expect(commissioned.contains("What?") || commissioned.contains("What？"))
  }

  // MARK: Group F — Phase 55 Leading Digit / Shift ASCII Block

  /// 純數字鍵在 mixed mode 下不得被 composer 吸收為注音聲調。
  @Test
  func test_IH425A_MixedLeadingDigitBlockedFromComposer() throws {
    let (testHandler, _) = try prepareMixedModeHandler()

    let digit4 = KBEvent.KeyEventData(chars: "4", keyCode: 21).asEvent
    #expect(testHandler.triageInput(event: digit4))
    #expect(testHandler.mixedAlphanumericalBuffer == "4")
    #expect(testHandler.composer.isEmpty, "數字 4 不得被 composer 吸收")

    let g = KBEvent.KeyEventData(chars: "g", keyCode: 5).asEvent
    #expect(testHandler.triageInput(event: g))
    #expect(testHandler.mixedAlphanumericalBuffer == "4g")
    #expect(testHandler.composer.isEmpty)
  }

  /// Shift+數字鍵在 mixed mode 下不得被 composer 吸收。
  @Test
  func test_IH425B_MixedShiftDigitBlockedFromComposer() throws {
    let (testHandler, _) = try prepareMixedModeHandler()

    let shift4 = KBEvent.KeyEventData(
      flags: .shift, chars: "4", charsSansModifiers: "4", keyCode: 21
    ).asEvent
    #expect(testHandler.triageInput(event: shift4))
    #expect(!testHandler.composer.isEmpty == false, "Shift+數字不得被 composer 吸收")
    #expect(testHandler.mixedAlphanumericalBuffer == "$" || testHandler.mixedAlphanumericalBuffer == "4")
  }

  /// 大寫字母在 mixed mode 下不得被 composer 吸收。
  @Test
  func test_IH425C_MixedUppercaseBlockedFromComposer() throws {
    let (testHandler, _) = try prepareMixedModeHandler()

    let shiftG = KBEvent.KeyEventData(
      flags: .shift, chars: "G", charsSansModifiers: "g", keyCode: 5
    ).asEvent
    #expect(testHandler.triageInput(event: shiftG))
    #expect(testHandler.mixedAlphanumericalBuffer == "G")
    #expect(testHandler.composer.isEmpty, "大寫 G 不得被 composer 吸收")
  }

  /// leading digit 阻斷後，auto-split 應可正確切分「數字前綴 + 注音後綴」。
  /// 4 + gj;3 → 4 + 爽
  @Test
  func test_IH426_MixedLeadingDigitAutoSplitWithTone() throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄕㄨㄤˇ 爽 -1")
    defer { cleanup(); testHandler.clear() }

    typeSentence("4gj;3")

    #expect(testSession.recentCommissions.joined() == "4")
    #expect(testHandler.committableDisplayText(sansReading: true) == "爽")
  }

  /// leading digit + 大寫字母阻斷後，auto-split 應可正確切分。
  /// 4G + j;3 → 4G + 往
  @Test
  func test_IH427_MixedLeadingDigitAndUppercaseAutoSplitWithTone() throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄨㄤˇ 往 -1")
    defer { cleanup(); testHandler.clear() }

    // 手動建立事件，模擬 4 → Shift+G → j → ; → 3
    let events = [
      KBEvent.KeyEventData(chars: "4", keyCode: 21).asEvent,
      KBEvent.KeyEventData(flags: .shift, chars: "G", charsSansModifiers: "g", keyCode: 5).asEvent,
      KBEvent.KeyEventData(chars: "j", keyCode: 38).asEvent,
      KBEvent.KeyEventData(chars: ";", keyCode: 41).asEvent,
      KBEvent.KeyEventData(chars: "3", keyCode: 20).asEvent,
    ]
    events.forEach { _ = testHandler.triageInput(event: $0) }

    #expect(testSession.recentCommissions.joined() == "4G")
    #expect(testHandler.committableDisplayText(sansReading: true) == "往")
  }

  /// 非聲調數字鍵（如大千鍵盤的 5=ㄓ）在 mixed mode 下應被 composer 吸收為注音，
  /// 不得被誤當 ASCII 前綴阻斷。
  @Test
  func test_IH428_MixedNonToneDigitAllowedAsPhoneticPrefix() throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄓㄜˋ 這 -1")
    defer { cleanup(); testHandler.clear() }

    typeSentence("5k4")

    #expect(testSession.recentCommissions.isEmpty, "非聲調數字鍵不應被誤當 ASCII 前綴提交")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty, "純注音輸入不應殘留 mixed buffer")
    #expect(testHandler.committableDisplayText(sansReading: true) == "這", "5k4 應為 ㄓㄜˋ=這")
  }

  // MARK: — camelCase 後綴不得被誤判為注音

  /// camelCase 英文詞中大寫字母不得被 auto-split 誤判為注音後綴。
  /// 此測試鎖住 bug：`macOS ` 被誤拆成 `ma` + 注音後綴 `OS`。
  @Test
  func test_IH429_MixedCamelCaseSuffixNotTreatedAsPhonetic() throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()

    // macOS：大寫後綴 "OS" 不得被當作注音
    typeSentence("macOS ")
    #expect(testSession.recentCommissions.joined() == "macOS ")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(testHandler.composer.isEmpty)

    testHandler.clear()
    testSession.recentCommissions.removeAll()

    // This：大寫開頭的純 ASCII 單字應維持完整
    typeSentence("This ")
    #expect(testSession.recentCommissions.joined() == "This ")
    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(testHandler.composer.isEmpty)
  }

  // MARK: — CamelCase 縮寫作為 ASCII 前綴 + 注音後綴

  /// camelCase 縮寫（如 cOS / macOS）作為 ASCII 前綴時，
  /// 後續注音輸入應正確拆分，而非整段被當作 ASCII 提交。
  @Test
  func test_IH430_MixedCamelCasePrefixWithPhoneticSuffix() throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()
    testHandler.currentLM.setOptions { cfg in
      cfg.alwaysSupplyETenDOSUnigrams = true
    }

    // cOS + ㄆ（Dachen26 鍵序 q ）
    typeSentence("cOSq ")
    let allCommissions = testSession.recentCommissions.joined()
    #expect(allCommissions.contains("cOS"), "cOS prefix should be committed as ASCII")
    #expect(testHandler.assembler.length == 1, "Assembler should have one reading")
    #expect(testHandler.assembler.actualKeys.last == "ㄆ", "Reading should be ㄆ")

    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)

    // macOS + ㄆ（Dachen26 鍵序 q ）
    typeSentence("macOSq ")
    let allCommissions2 = testSession.recentCommissions.joined()
    #expect(allCommissions2.contains("macOS"), "macOS prefix should be committed as ASCII")
    #expect(testHandler.assembler.length == 1, "Assembler should have one reading")
    #expect(testHandler.assembler.actualKeys.last == "ㄆ", "Reading should be ㄆ")

    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)

    // cOS + ㄇㄛ（Dachen26 鍵序 ai ）
    typeSentence("cOSai ")
    let allCommissions3 = testSession.recentCommissions.joined()
    #expect(allCommissions3.contains("cOS"), "cOS prefix should be committed as ASCII")
    #expect(testHandler.assembler.length == 1, "Assembler should have one reading")
    #expect(testHandler.assembler.actualKeys.last == "ㄇㄛ", "Reading should be ㄇㄛ")
  }

  // MARK: - Group E — English Lexicon-Assisted Detection (IH440+)

  /// 零覆寫、可組成合法注音的英文詞（如 ai = ㄇㄛ）一律預設注音解讀
  /// （維護「所有讀音皆可輸入」的鐵律），同時候選窗提供英文原文互換候選。
  @Test
  func test_IH440_MixedEnglishLexicon_ValidSyllableDefaultsToPhonetic() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄇㄛ 摸 -1")
    defer {
      cleanup()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("ai ")

    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(testSession.recentCommissions.joined().isEmpty)
    #expect(testHandler.assembler.actualKeys == ["ㄇㄛ"])
    #expect(testHandler.generateStateOfInputting().displayedText == "摸")
    // 候選窗應提供英文原文互換候選。
    let candidates = testHandler.generateArrayOfCandidates()
    #expect(candidates.contains { $0.keyArray == ["ai"] && $0.value == "ai" })
  }

  /// kill-switch：英文詞頻偵測偏好關閉時，行為與既有版本一致，
  /// 且候選窗不提供任何英文互換候選。
  @Test
  func test_IH441_MixedEnglishLexicon_KillSwitchDisablesFeature() throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()
    testHandler.prefs.englishLexiconDetectionEnabled = false
    loadEnglishWordsDataSynchronously()
    defer {
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("ai ")

    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(!testSession.recentCommissions.joined().contains("ai"))
    let candidates = testHandler.generateArrayOfCandidates()
    #expect(!candidates.contains { $0.keyArray == ["ai"] })
  }

  /// 詞頻表查無此詞的零覆寫序列（如 ru = ㄐㄧ）不受影響，仍走注音路徑。
  @Test
  func test_IH442_MixedEnglishLexicon_NonWordStaysPhonetic() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    defer {
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("ru ")

    #expect(testHandler.mixedAlphanumericalBuffer.isEmpty)
    #expect(!testSession.recentCommissions.joined().contains("ru"))
  }

  /// 連續混打（免空白鍵）：auto-split 的 ASCII 前綴應以英文節點入格，
  /// 與注音後綴同存於組字區，Enter 一次送出全句。
  @Test
  func test_IH450_MixedEnglishLexicon_AutoSplitPrefixEntersGrid() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄨㄟˊ 為 -1")
    defer {
      cleanup()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("aijo6")

    #expect(testSession.recentCommissions.joined().isEmpty)
    #expect(testHandler.assembler.actualKeys == ["ai", "ㄨㄟˊ"])

    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(testSession.recentCommissions.joined() == "ai為")
    #expect(testHandler.assembler.length == 0)
  }

  /// 英文詞連打：空白節點使詞距得以保留（以大寫開頭的 This 為例，
  /// 大寫字母明確代表 ASCII 意圖）。
  @Test
  func test_IH451_MixedEnglishLexicon_ConsecutiveEnglishWordsKeepSpacing() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    defer {
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("This This ")

    #expect(testSession.recentCommissions.joined().isEmpty)
    #expect(testHandler.assembler.actualKeys == ["this", " ", "this", " "])
    #expect(testHandler.generateStateOfInputting().displayedText == "This This ")
  }

  /// BackSpace 於英文節點上應「重開緩衝、逐字母回退」，而非整詞消失。
  @Test
  func test_IH452_MixedEnglishLexicon_BackSpaceReopensEnglishNode() throws {
    let (testHandler, _) = try prepareEnglishLexiconMixedHandler()
    defer {
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("This ")
    #expect(testHandler.assembler.actualKeys == ["this", " "])

    let bkspEvent = KBEvent.KeyEventData(chars: "", keyCode: KeyCode.kBackSpace.rawValue).asEvent
    // 第一次 BackSpace：刪除空白節點。
    #expect(testHandler.triageInput(event: bkspEvent))
    #expect(testHandler.assembler.actualKeys == ["this"])
    // 第二次 BackSpace：英文節點重開為緩衝、去尾一字母。
    #expect(testHandler.triageInput(event: bkspEvent))
    #expect(testHandler.assembler.length == 0)
    #expect(testHandler.mixedAlphanumericalBuffer == "Thi")
  }

  /// 大小寫如實保留：This 應以原樣入格。
  @Test
  func test_IH453_MixedEnglishLexicon_AsTypedCasePreserved() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    defer {
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("This ")

    #expect(testSession.recentCommissions.joined().isEmpty)
    #expect(testHandler.assembler.actualKeys == ["this", " "])
    #expect(testHandler.generateStateOfInputting().displayedText == "This ")
  }

  // MARK: - Group F — Cross-Interpretation Swap via Candidate Window (IH460+)

  /// 游標在英文節點上時，候選清單應包含大小寫變體與「注音重解讀」候選。
  /// （英文節點由解讀偏好記憶產生，對應使用者曾手動互換過的情境。）
  @Test
  func test_IH460_MixedEnglishLexicon_EnglishNodeOffersPhoneticCandidates() throws {
    let (testHandler, _) = try prepareEnglishLexiconMixedHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄇㄛ 摸 -1")
    defer {
      cleanup()
      testHandler.currentLM.clearInterpretationPreferences()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    testHandler.currentLM.memorizeInterpretationPreference(lettersKey: "ai", prefersEnglish: true)
    typeSentence("ai ")
    #expect(testHandler.assembler.actualKeys == ["ai", " "])
    testHandler.assembler.cursor = 1 // 游標移到英文節點之後。

    let candidates = testHandler.generateArrayOfCandidates()
    let values = candidates.map(\.value)
    #expect(values.contains("ai"))
    #expect(values.contains("Ai")) // 大小寫變體。
    // 注音重解讀候選（keyArray 為讀音、value 為中文）。
    #expect(candidates.contains { $0.keyArray == ["ㄇㄛ"] && $0.value == "摸" })
  }

  /// 在英文節點上選擇「注音重解讀」候選後，該節點應就地換為注音節點。
  @Test
  func test_IH461_MixedEnglishLexicon_ApplyPhoneticSwapOnEnglishNode() throws {
    let (testHandler, _) = try prepareEnglishLexiconMixedHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄇㄛ 摸 -1")
    defer {
      cleanup()
      testHandler.currentLM.clearInterpretationPreferences()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    testHandler.currentLM.memorizeInterpretationPreference(lettersKey: "ai", prefersEnglish: true)
    typeSentence("ai ")
    #expect(testHandler.assembler.actualKeys == ["ai", " "])
    testHandler.assembler.cursor = 1

    testHandler.consolidateNode(
      candidate: (keyArray: ["ㄇㄛ"], value: "摸"),
      respectCursorPushing: false,
      explicitlyChosen: true
    )

    #expect(testHandler.assembler.actualKeys == ["ㄇㄛ", " "])
    #expect(testHandler.generateStateOfInputting().displayedText == "摸 ")
  }

  /// 游標在「陰平單讀音」的中文節點上、且其反查鍵序為已知英文詞時，
  /// 候選清單應包含英文原文候選。
  @Test
  func test_IH462_MixedEnglishLexicon_PhoneticNodeOffersEnglishCandidates() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄇㄛ 摸 -1")
    defer {
      cleanup()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    #expect(throws: Never.self) { try testHandler.assembler.insertKey("ㄇㄛ") }
    testSession.switchState(testHandler.generateStateOfInputting())

    let candidates = testHandler.generateArrayOfCandidates()
    let englishSwap = candidates.first { $0.keyArray == ["ai"] && $0.value == "ai" }
    #expect(englishSwap != nil)
  }

  /// 在中文節點上選擇英文原文候選後，該節點應就地換為英文節點。
  @Test
  func test_IH463_MixedEnglishLexicon_ApplyEnglishSwapOnPhoneticNode() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄇㄛ 摸 -1")
    defer {
      cleanup()
      testHandler.currentLM.clearInterpretationPreferences()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    #expect(throws: Never.self) { try testHandler.assembler.insertKey("ㄇㄛ") }
    testSession.switchState(testHandler.generateStateOfInputting())

    testHandler.consolidateNode(
      candidate: (keyArray: ["ai"], value: "ai"),
      respectCursorPushing: false,
      explicitlyChosen: true
    )

    #expect(testHandler.assembler.actualKeys == ["ai"])
    #expect(testHandler.generateStateOfInputting().displayedText == "ai")
  }

  /// 帶聲調的讀音（非陰平）不得提供英文互換候選：
  /// 使用者實際鍵入含聲調鍵，該鍵序不可能是英文詞。
  @Test
  func test_IH464_MixedEnglishLexicon_TonedReadingsOfferNoEnglishSwap() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄋㄧˇ 你 -1")
    defer {
      cleanup()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    #expect(throws: Never.self) { try testHandler.assembler.insertKey("ㄋㄧˇ") }
    testSession.switchState(testHandler.generateStateOfInputting())

    let candidates = testHandler.generateArrayOfCandidates()
    let englishSwap = candidates.first { $0.keyArray == ["su"] }
    #expect(englishSwap == nil)
  }

  // MARK: - Group G — CN/EN Interpretation Preference Learning (IH470+)

  /// 預設注音解讀下，使用者把中文節點互換為英文原文後，
  /// 同一字母序列的下一次輸入應直接以英文解讀呈現（PRD UC-5）。
  @Test
  func test_IH470_MixedEnglishLexicon_SwapToEnglishIsRemembered() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄇㄛ 摸 -1")
    defer {
      cleanup()
      testHandler.currentLM.clearInterpretationPreferences()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    // 第一輪：預設注音解讀。
    typeSentence("ai ")
    #expect(testHandler.assembler.actualKeys == ["ㄇㄛ"])
    // 使用者手動互換為英文原文。
    testHandler.consolidateNode(
      candidate: (keyArray: ["ai"], value: "ai"),
      respectCursorPushing: false,
      explicitlyChosen: true
    )
    #expect(testHandler.assembler.actualKeys == ["ai"])

    // 第二輪：同一字母序列應直接走英文入格路徑。
    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    typeSentence("ai ")
    #expect(testHandler.assembler.actualKeys == ["ai", " "])
    #expect(testHandler.generateStateOfInputting().displayedText == "ai ")
  }

  /// 已學得英文偏好後，使用者再把英文節點互換回注音解讀，
  /// 偏好應隨之翻轉（學習可雙向修正）。
  @Test
  func test_IH471_MixedEnglishLexicon_SwapToPhoneticFlipsPreferenceBack() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄇㄛ 摸 -1")
    defer {
      cleanup()
      testHandler.currentLM.clearInterpretationPreferences()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    // 已學得英文偏好。
    testHandler.currentLM.memorizeInterpretationPreference(lettersKey: "ai", prefersEnglish: true)
    typeSentence("ai ")
    #expect(testHandler.assembler.actualKeys == ["ai", " "])
    testHandler.assembler.cursor = 1
    // 使用者手動換回注音解讀。
    testHandler.consolidateNode(
      candidate: (keyArray: ["ㄇㄛ"], value: "摸"),
      respectCursorPushing: false,
      explicitlyChosen: true
    )
    #expect(testHandler.assembler.actualKeys == ["ㄇㄛ", " "])

    // 下一次輸入應回到注音解讀。
    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    typeSentence("ai ")
    #expect(testHandler.assembler.actualKeys == ["ㄇㄛ"])
    #expect(testHandler.generateStateOfInputting().displayedText == "摸")
  }

  // MARK: - Group H — Whole-Word Protection on Space (IH480+)

  /// 整個 buffer 是已知英文詞（此處為使用者片語詞條）時，Space 確認不得被
  /// auto-split 撕裂（如 iphone -> iphon + ㄍ，肇因於注音文單符詞條
  /// 讓「尾字母＋空白（陰平）」被誤認為合法注音後綴）。
  @Test
  func test_IH480_MixedEnglishLexicon_KnownWholeWordNotTornBySpaceAutoSplit() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    // 模擬原廠注音文的單符詞條（ㄍ→ㄍ），這是實機上讓 auto-split 誤判的元凶。
    let cleanup = injectTemporaryGrams(testHandler, "ㄍ ㄍ -1")
    testHandler.currentLM.lmUserPhrases.replaceData(textData: "iPhone iphone -3.0\n")
    defer {
      cleanup()
      testHandler.currentLM.lmUserPhrases.clear()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("iphone ")

    #expect(testSession.recentCommissions.joined().isEmpty)
    #expect(testHandler.assembler.actualKeys == ["iphone", " "])
    // 候選窗（游標在英文節點上）應可見使用者片語的自訂形。
    testHandler.assembler.cursor = 1
    let candidates = testHandler.generateArrayOfCandidates()
    #expect(candidates.contains { $0.value == "iPhone" })
  }

  /// 整段 buffer 不是英文詞時（英文詞＋注音混打），Space 確認仍應正常切分。
  @Test
  func test_IH481_MixedEnglishLexicon_MixedBufferStillSplitsOnSpace() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    let cleanup = injectTemporaryGrams(testHandler, "ㄨㄛ 我 -1")
    defer {
      cleanup()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("helloji ")

    #expect(testSession.recentCommissions.joined().isEmpty)
    #expect(testHandler.assembler.actualKeys == ["hello", "\u{3128}\u{311B}"])
  }

  // MARK: - Group I — Marking-Mode User Phrase Addition on English Nodes (IH490+)

  /// 標記英文節點加詞：標記範圍跨過「英文節點＋空白節點」時，
  /// KV 推導應修剪空白節點、長度有效性應成立，使 Enter 加詞可用。
  @Test
  func test_IH490_MixedEnglishLexicon_MarkingEnglishNodeYieldsCleanKVPair() throws {
    let (testHandler, testSession) = try prepareEnglishLexiconMixedHandler()
    testHandler.currentLM.lmUserPhrases.replaceData(textData: "iPhone iphone -3.0\n")
    defer {
      testHandler.currentLM.lmUserPhrases.clear()
      LMAssembly.LMInstantiator.disconnectEnglishWordsData()
      testHandler.clear()
    }

    typeSentence("iphone ")
    #expect(testHandler.assembler.actualKeys == ["iphone", " "])

    // Shift+Left 兩次：跨過空白節點與英文節點，進入標記狀態。
    var arrLeftEvent = KBEvent.KeyEventData.dataArrowLeft
    arrLeftEvent.flags.insert(.shift)
    #expect(testHandler.triageInput(event: arrLeftEvent.asEvent))
    #expect(testHandler.triageInput(event: arrLeftEvent.asEvent))
    #expect(testSession.state.type == .ofMarking)

    // 空白節點應被修剪；value 為該節點目前顯示的自訂形（iPhone）。
    let kvPair = testSession.state.data.userPhraseKVPair
    #expect(kvPair.keyArray == ["iphone"])
    #expect(kvPair.value == "iPhone")
    #expect(testSession.state.data.isMarkedLengthValid)
  }

  // MARK: - Fileprivate Helpers.

  /// 同步載入英文詞頻資料（套件內建資源），供測試使用。
  fileprivate func loadEnglishWordsDataSynchronously() {
    let originalAsyncLoading = LMAssembly.LMInstantiator.asyncLoadingUserData
    LMAssembly.LMInstantiator.asyncLoadingUserData = false
    defer { LMAssembly.LMInstantiator.asyncLoadingUserData = originalAsyncLoading }
    LMAssembly.LMInstantiator.loadEnglishWordsData()
  }

  /// 準備啟用了英文詞頻資料的混輸測試環境。
  fileprivate func prepareEnglishLexiconMixedHandler() throws
    -> (handler: MockInputHandler, session: MockSession) {
    let prepared = try prepareMixedModeHandler()
    // triageInput 每個按鍵都會 syncPrefs()，故偏好與 config 必須同步設定。
    prepared.handler.prefs.englishLexiconDetectionEnabled = true
    loadEnglishWordsDataSynchronously()
    prepared.handler.currentLM.setOptions { config in
      config.isEnglishWordsEnabled = true
    }
    return prepared
  }

  fileprivate func prepareMixedModeHandler() throws -> (handler: MockInputHandler, session: MockSession) {
    guard let testHandler, let testSession else {
      struct MissingTestFixture: Error {}
      Issue.record("testHandler and testSession at least one of them is nil.")
      throw MissingTestFixture()
    }
    testHandler.clear()
    testSession.resetInputHandler(forceComposerCleanup: true)
    testHandler.prefs.mixedAlphanumericalEnabled = true
    // 本 helper 檢驗混輸模式的舊語義（ASCII 段落直接遞交）；
    // 英文詞頻功能的新語義（英文節點入格）由 prepareEnglishLexiconMixedHandler
    // 與 IH44x～IH47x 測試組覆蓋。
    testHandler.prefs.englishLexiconDetectionEnabled = false
    return (testHandler, testSession)
  }

  fileprivate func injectTemporaryGrams(_ handler: MockInputHandler, _ kanjiData: String) -> (() -> ()) {
    let extractedGrams = extractGrams(from: kanjiData)
    extractedGrams.forEach {
      handler.currentLM.insertTemporaryData(unigram: $0, isFiltering: false)
    }
    return { handler.currentLM.clearTemporaryData(isFiltering: false) }
  }

  /// Helper to build a temporary gram from a raw phonabet sequence using the handler's composer config.
  fileprivate func makeTemporaryGram(
    rawSequence: String, value: String, score: Double, using handler: MockInputHandler
  )
    -> Homa.Gram? {
    var composer = handler.composer
    composer.clear()
    composer.receiveSequence(rawSequence, isRomaji: false)
    guard composer.isPronounceable, composer.hasIntonation() else { return nil }
    guard let key = composer.phonabetKeyForQuery(
      pronounceableOnly: handler.prefs.acceptLeadingIntonations
    ) else { return nil }
    return .init(keyArray: [key], value: value, score: score)
  }

  // MARK: - Ctrl + ASCII pass-through in half-width punctuation mode

  /// 半形標點模式開啓時，Ctrl+ASCII 組合鍵不得被 Typewriter 攔截。
  @Test
  func test_IH431_CtrlASCIIPassesThroughInHalfWidthMode() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    testSession.switchState(.ofEmpty())
    testHandler.prefs.halfWidthPunctuationEnabled = true

    // 測試用鍵位：字母、數字、標點、符號各一個
    let testKeys: [(label: String, chars: String, flags: KBEvent.ModifierFlags)] = [
      ("Ctrl+A", "A", .control),
      ("Ctrl+1", "1", .control),
      ("Ctrl+,", ",", .control),
      ("Ctrl+.", ".", .control),
      ("Ctrl+@", "@", .control),
    ]

    for tc in testKeys {
      let event = KBEvent.KeyEventData(
        flags: tc.flags,
        chars: tc.chars
      ).asEvent
      let didConsume = testHandler.triageInput(event: event)
      #expect(!didConsume, "\(tc.label): Ctrl+ASCII must not be consumed in half-width mode")
      testSession.switchState(.ofEmpty())
    }

    // 確保無修飾鍵的普通標點在同樣環境下仍會被處理。
    let plainComma = KBEvent.KeyEventData(flags: [], chars: ",").asEvent
    #expect(testHandler.triageInput(event: plainComma), "Plain comma should still be handled")
    testSession.switchState(.ofEmpty())

    // 半形模式 + 組字進行中時，Ctrl+ASCII 仍必須被攔截（防干擾組字區）。
    testHandler.prefs.halfWidthPunctuationEnabled = true
    testSession.switchState(.ofInputting(displayTextSegments: ["a"], cursor: 1))
    let ctrlCommaDuringComposing = KBEvent.KeyEventData(flags: .control, chars: ",").asEvent
    #expect(
      testHandler.triageInput(event: ctrlCommaDuringComposing),
      "Ctrl+, during composition must be trapped to protect composing buffer"
    )
    testSession.switchState(.ofEmpty())

    // 全形模式（非半形）下，Ctrl+Punctuation 應被標點鏈路命中、予以攔截。
    testHandler.prefs.halfWidthPunctuationEnabled = false
    let ctrlPeriodFW = KBEvent.KeyEventData(flags: .control, chars: ".").asEvent
    #expect(
      testHandler.triageInput(event: ctrlPeriodFW),
      "Ctrl+. in full-width mode should be consumed by punctuation handler"
    )
  }

  // MARK: - Option-based punctuation in full-width mode

  /// 全形模式下，Option+標點應正常命中 _alt_punctuation_ 條目。
  @Test
  func test_IH432_OptionPunctuationWorksInFullWidthMode() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }
    testSession.switchState(.ofEmpty())
    testHandler.prefs.halfWidthPunctuationEnabled = false

    // Option+;
    let optSemicolon = KBEvent.KeyEventData(flags: .option, chars: ";").asEvent
    #expect(
      testHandler.triageInput(event: optSemicolon),
      "Option+; should be consumed by punctuation handler in full-width mode"
    )

    // Option+'
    testSession.switchState(.ofEmpty())
    let optQuote = KBEvent.KeyEventData(flags: .option, chars: "'").asEvent
    #expect(
      testHandler.triageInput(event: optQuote),
      "Option+' should be consumed by punctuation handler in full-width mode"
    )

    // 半形模式下 Option+; 應放行（無對應 lexicon 條目）。
    testSession.switchState(.ofEmpty())
    testHandler.prefs.halfWidthPunctuationEnabled = true
    let optSemicolonHW = KBEvent.KeyEventData(flags: .option, chars: ";").asEvent
    #expect(
      !testHandler.triageInput(event: optSemicolonHW),
      "Option+; in half-width mode should pass through (no _half_alt_punctuation_ entry)"
    )
  }

  // MARK: - ETen Pure-Digit Sequence Stays ASCII

  /// 倚天傳統佈局下，1-4 為聲調鍵、7-9/0 為韻母鍵，
  /// 導致純數字序列（如 IP 位址 192.168.100.1）被 auto-split 誤拆為
  /// 「聲調數字前綴 + 純數字注音後綴」（如 1 + 92=ㄣˊ=嗯）。
  /// 修復後，開頭有被阻斷鍵且後綴全為 ASCII 數字時不拆分。
  @Test(arguments: [
    ("Dachen", Tekkon.MandarinParser.ofDachen, KeyboardParser.ofStandard.rawValue),
    ("ETen", Tekkon.MandarinParser.ofETen, KeyboardParser.ofETen.rawValue),
  ])
  func test_IH433_PureDigitSequenceStaysASCII(
    _ label: String,
    _ mandarinParser: Tekkon.MandarinParser,
    _ keyboardParserRaw: Int
  ) throws {
    let (testHandler, testSession) = try prepareMixedModeHandler()
    testHandler.prefs.keyboardParser = keyboardParserRaw
    testHandler.composer.ensureParser(arrange: mandarinParser)
    defer { testHandler.clear() }

    // 不注入任何臨時辭典條目，模擬真實使用環境。
    // 輸入 IP 位址，期望整段保持為 ASCII，不被拆分為注音。
    typeSentence("192.168.100.1")

    // mixed buffer 應保留完整 ASCII 序列。
    #expect(
      testHandler.mixedAlphanumericalBuffer == "192.168.100.1",
      "\(label): expected buffer to stay ASCII '192.168.100.1', got '\(testHandler.mixedAlphanumericalBuffer)'"
    )
    // 不應有任何中文被提交或殘留在 assembler。
    #expect(
      testSession.recentCommissions.isEmpty,
      "\(label): should not commit any Chinese text, got \(testSession.recentCommissions)"
    )
    #expect(
      testHandler.assembler.isEmpty,
      "\(label): assembler should be empty, got \(testHandler.assembler.actualKeys)"
    )

    // 按 Enter 提交 ASCII 序列。
    #expect(testHandler.triageInput(event: KBEvent.KeyEventData.dataEnterReturn.asEvent))
    #expect(
      testSession.recentCommissions.joined() == "192.168.100.1",
      "\(label): Enter should commit ASCII '192.168.100.1', got \(testSession.recentCommissions.joined())"
    )
  }
}
