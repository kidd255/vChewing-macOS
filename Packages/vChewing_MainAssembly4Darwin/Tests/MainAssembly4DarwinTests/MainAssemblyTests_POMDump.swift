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
import Testing

@testable import MainAssembly4Darwin

// MARK: - 選字記憶的檢視輸出

extension MainAssemblyTests {
  /// 沙盒讓容器內的 `.dat` 無法從終端機直接讀取，因此改由 App 自己輸出。
  /// 這裡驗證輸出確實含有剛記憶的條目，且以輸入模式分組。
  @Test
  func test_POMDump_ContainsMemorizedPerception() throws {
    let ngramKey = "()&()&(ㄘㄜˋ-ㄕˋ,測試)"
    let candidate = "策士"
    let model = Shared.InputMode.imeModeCHT.langModel
    model.memorizePerception(
      (ngramKey: ngramKey, candidate: candidate),
      timestamp: Date().timeIntervalSince1970
    )
    defer { model.bleachSpecifiedPOMSuggestions(targets: [candidate]) }

    let dumped = try #require(LMMgr.dumpPOMDataToJSON())
    #expect(dumped.contains(Shared.InputMode.imeModeCHT.rawValue))
    #expect(dumped.contains(ngramKey))
    #expect(dumped.contains(candidate))

    let parsed = try JSONSerialization.jsonObject(
      with: #require(dumped.data(using: .utf8))
    ) as? [String: Any]
    #expect(parsed?.keys.contains(Shared.InputMode.imeModeCHS.rawValue) == true)
  }
}
