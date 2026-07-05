// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)

import Foundation
import Testing

@testable import LangModelAssembly

/// 「中／英解讀偏好」記憶的測試：使用者在候選窗手動互換解讀後，
/// 同一字母序列的下一次輸入應直接以偏好解讀呈現（PRD UC-5）。
@Suite(.serialized)
struct LMInterpretationPreferenceTests {
  @Test
  func testInterpretationPreference_MemorizeFetchClear() {
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
    }
    #expect(instance.fetchInterpretationPreference(lettersKey: "ai") == nil)
    instance.memorizeInterpretationPreference(lettersKey: "ai", prefersEnglish: true)
    #expect(instance.fetchInterpretationPreference(lettersKey: "ai") == true)
    instance.memorizeInterpretationPreference(lettersKey: "ai", prefersEnglish: false)
    #expect(instance.fetchInterpretationPreference(lettersKey: "ai") == false)
    instance.clearInterpretationPreferences()
    #expect(instance.fetchInterpretationPreference(lettersKey: "ai") == nil)
  }

  @Test
  func testInterpretationPreference_FetchRespectsConfigFlag() {
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
    }
    instance.memorizeInterpretationPreference(lettersKey: "ai", prefersEnglish: true)
    instance.setOptions { config in
      config.isEnglishWordsEnabled = false
    }
    // 英文詞頻功能關閉時，偏好查詢必須回傳 nil（維持既有行為）。
    #expect(instance.fetchInterpretationPreference(lettersKey: "ai") == nil)
    instance.clearInterpretationPreferences()
  }

  @Test
  func testInterpretationPreference_LRUCapEvictsOldest() {
    let instance = LMAssembly.LMInstantiator().setOptions { config in
      config.isEnglishWordsEnabled = true
    }
    defer { instance.clearInterpretationPreferences() }
    (0 ..< 300).forEach { theIndex in
      let key = "zz" + String(repeating: "q", count: theIndex + 1)
      instance.memorizeInterpretationPreference(lettersKey: key, prefersEnglish: true)
    }
    // 上限 256：最舊的記錄應被修剪。
    #expect(instance.fetchInterpretationPreference(lettersKey: "zzq") == nil)
    let newestKey = "zz" + String(repeating: "q", count: 300)
    #expect(instance.fetchInterpretationPreference(lettersKey: newestKey) == true)
  }

  @Test
  func testInterpretationPreference_PersistenceRoundtrip() throws {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewingTest-InterpretationPrefs-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let storeA = LMAssembly.InterpretationPreferenceStore(dataURL: tempURL)
    storeA.memorize(lettersKey: "ai", prefersEnglish: true, timestamp: 114.514)
    storeA.memorize(lettersKey: "vu", prefersEnglish: false, timestamp: 114.515)

    let storeB = LMAssembly.InterpretationPreferenceStore(dataURL: tempURL)
    #expect(storeB.fetch(lettersKey: "ai") == true)
    #expect(storeB.fetch(lettersKey: "vu") == false)
    #expect(storeB.fetch(lettersKey: "absent") == nil)
  }
}
