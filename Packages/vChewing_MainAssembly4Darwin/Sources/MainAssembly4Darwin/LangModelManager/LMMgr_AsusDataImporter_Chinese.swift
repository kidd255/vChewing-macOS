// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import AsusSmartInputDBKit
import Foundation

// MARK: - D3 中文學習資料的分流

extension LMMgr {
  /// D3 第一步：把一個 zhuyin 資料庫的中文條目併入本批次，同 (詞, 原始讀音) 跨所有檔案取最大 `user_count`
  /// （存於 `AsusImportBatch.chineseUserCounts`）。這一步不做任何分流；分流要等所有檔案都併入之後，
  /// 由 `routeChineseEntries(langModel:report:batch:)` 一次完成，如此同讀音的預設詞與同音詞
  /// 即使分屬不同檔案也能配對。
  static func processChineseEntries(
    in database: AsusSmartInputDBKit.AsusLearningDatabase,
    batch: inout AsusImportBatch
  ) throws {
    for entry in try database.fetchChineseEntries() {
      let key = AsusImportBatch.ChineseEntryKey(phrase: entry.phrase, rawReading: entry.rawReading)
      batch.chineseUserCounts[key] = Swift.max(batch.chineseUserCounts[key] ?? 0, entry.userCount)
    }
  }

  /// D3 第二步：把本批次（所有檔案合併後）的中文條目分流，只在全部檔案處理完之後執行一次：
  /// - 讀音無法切分、音節數與字數不等、任一音節不在讀音表 → `chineseInvalidReading`。
  /// - 原廠詞庫有此 (讀音, 詞)：唯音預設首選即為該詞 → `chineseAlreadyDefault`；否則收集到
  ///   `pendingChineseLearning`（次數為 `max(user_count, 1)`），由 `finalizeImport` 寫進中文長期選字學習。
  ///   某讀音有非預設詞被收集時，ASUS 資料中該讀音的預設詞也以 `max(user_count, 1)` 一併收集，
  ///   保留 ASUS 的相對排序（否則用得較少的同音詞會永久蓋過用得較多的預設詞）；
  ///   讀音只有預設詞、沒有同音詞被收集時則不匯入，因為預設詞本來就是首選。
  ///   這個配對跨檔案進行，預設詞與同音詞分屬不同檔案也一樣。
  ///   判斷預設首選時暫停長期學習的分數提升，避免前一次匯入或使用者的選字影響本次判斷。
  /// - 原廠詞庫無此詞：單字單讀音 → `chineseSingleCharSkipped`；否則成為使用者片語 → `chineseToPhrases`。
  ///
  /// 報告中的逐條計數以跨檔案合併後的相異條目為單位：同一 (詞, 原始讀音) 出現在多個檔案只計一次。
  /// 條目依 (原始讀音, 詞) 排序處理，結果可重現，也與檔案順序無關。
  static func routeChineseEntries(
    langModel: LMAssembly.LMInstantiator,
    report: inout AsusImportReport,
    batch: inout AsusImportBatch
  ) {
    guard !batch.chineseUserCounts.isEmpty else { return }
    let ordered = batch.chineseUserCounts.sorted {
      ($0.key.rawReading, $0.key.phrase) < ($1.key.rawReading, $1.key.phrase)
    }
    langModel.withChinesePhraseLearningSuspended {
      // 以 `-` 串接的讀音為鍵：ASUS 資料中各讀音的預設詞，以及有非預設詞被收集的讀音。
      var defaultEntries: [String: LMAssembly.LMInstantiator.ChinesePhraseUsageImport] = [:]
      var readingsWithLearnedHomophones: Set<String> = []
      for (key, userCount) in ordered {
        guard let syllables = AsusSmartInputDBKit.AsusReading.splitSyllables(key.rawReading),
              syllables.count == key.phrase.count,
              syllables.allSatisfy({ langModel.hasUnigramsForFast(keyArray: [$0]) })
        else {
          report.chineseInvalidReading += 1
          continue
        }
        let existsInFactory = langModel.hasKeyValuePairFor(
          keyArray: syllables, value: key.phrase, factoryDictionaryOnly: true
        )
        if existsInFactory {
          guard let defaultValue = langModel.unigramsFor(keyArray: syllables).first?.current else {
            report.chineseInvalidReading += 1
            continue
          }
          let joinedReading = syllables.joined(separator: "-")
          let entry = LMAssembly.LMInstantiator.ChinesePhraseUsageImport(
            keyArray: syllables, value: key.phrase, userCount: Swift.max(userCount, 1)
          )
          if defaultValue == key.phrase {
            report.chineseAlreadyDefault += 1
            if (defaultEntries[joinedReading]?.userCount ?? 0) < entry.userCount {
              defaultEntries[joinedReading] = entry
            }
            continue
          }
          batch.pendingChineseLearning.append(entry)
          readingsWithLearnedHomophones.insert(joinedReading)
          continue
        }
        if key.phrase.count == 1, syllables.count == 1 {
          report.chineseSingleCharSkipped += 1
          continue
        }
        switch batch.collectPhrase(.init(keyArray: syllables, value: key.phrase, inputMode: .imeModeCHT)) {
        case .added: report.chineseToPhrases += 1
        case .alreadyPresent: report.phrasesAlreadyPresent += 1
        case .invalid: report.chineseInvalidReading += 1
        }
      }
      // 有非預設詞進長期學習的讀音，連同 ASUS 資料中的預設詞一併匯入（依讀音排序，結果可重現）。
      for reading in readingsWithLearnedHomophones.sorted() {
        guard let entry = defaultEntries[reading] else { continue }
        batch.pendingChineseLearning.append(entry)
      }
    }
  }
}
