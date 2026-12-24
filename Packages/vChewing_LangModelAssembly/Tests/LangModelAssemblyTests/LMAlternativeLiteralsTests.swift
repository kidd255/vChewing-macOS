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
import Testing

@testable import LangModelAssembly

// MARK: - 替代文字列的字面暫存

@Suite(.serialized, .exclusiveLMGlobalState)
struct LMAlternativeLiteralsTests {
  init() {
    LMAssembly.LMInstantiator.connectToTestFactoryDictionary(textMapData: LMATestsData.textMapTestCoreLMData)
    LMAssembly.LMInstantiator.clearAlternativeLiterals()
  }

  @Test
  func testRegisterLiteral_AppearsLastWithLowScoreAndIsIdempotent() throws {
    defer { LMAssembly.LMInstantiator.clearAlternativeLiterals() }
    let instance = LMAssembly.LMInstantiator(isCHS: false)
    let before = instance.unigramsFor(keyArray: ["ㄕㄨˋ"])
    #expect(!before.isEmpty)
    #expect(!before.map(\.current).contains("gjˋ"))
    #expect(instance.registerAlternativeLiteral(reading: "ㄕㄨˋ", value: "gjˋ"))
    #expect(instance.registerAlternativeLiteral(reading: "ㄕㄨˋ", value: "gjˋ")) // 重複登記不重複。
    #expect(instance.registerAlternativeLiteral(reading: "ㄕㄨˋ", value: "ㄕㄨˋ"))
    let after = instance.unigramsFor(keyArray: ["ㄕㄨˋ"])
    #expect(after.count == before.count + 2)
    #expect(after.last?.current == "ㄕㄨˋ" || after.last?.current == "gjˋ")
    #expect(after.filter { $0.current == "gjˋ" }.count == 1)
    #expect(after.first { $0.current == "gjˋ" }?.probability == LMAssembly.LMInstantiator.alternativeLiteralScore)
    // 一般候選仍在最前面。
    #expect(after.first?.current == before.first?.current)
    // 空字串與磁帶模式拒絕。
    #expect(!instance.registerAlternativeLiteral(reading: "", value: "x"))
    #expect(!instance.registerAlternativeLiteral(reading: "ㄕㄨˋ", value: ""))
    let cassette = LMAssembly.LMInstantiator(isCHS: false).setOptions { $0.isCassetteEnabled = true }
    #expect(!cassette.registerAlternativeLiteral(reading: "ㄕㄨˋ", value: "y"))
  }

  @Test
  func testRegisterLiteral_EvictsOldestReadingBeyondCapacity() throws {
    defer { LMAssembly.LMInstantiator.clearAlternativeLiterals() }
    let instance = LMAssembly.LMInstantiator(isCHS: false)
    #expect(instance.registerAlternativeLiteral(reading: "ㄕㄨˋ", value: "gjˋ"))
    for index in 0 ..< LMAssembly.LMInstantiator.alternativeLiteralCapacity {
      #expect(instance.registerAlternativeLiteral(reading: "_alt\(index)", value: "v\(index)"))
    }
    // 最早的讀音（ㄕㄨˋ）已被驅逐；最新的仍在。
    #expect(!instance.unigramsFor(keyArray: ["ㄕㄨˋ"]).map(\.current).contains("gjˋ"))
    #expect(instance.supplyAlternativeLiteralUnigrams(keyArray: ["_alt63"]).map(\.current) == ["v63"])
    #expect(instance.supplyAlternativeLiteralUnigrams(keyArray: ["_alt0"]).map(\.current) == ["v0"])
    LMAssembly.LMInstantiator.clearAlternativeLiterals()
    #expect(instance.supplyAlternativeLiteralUnigrams(keyArray: ["_alt63"]).isEmpty)
  }
}
