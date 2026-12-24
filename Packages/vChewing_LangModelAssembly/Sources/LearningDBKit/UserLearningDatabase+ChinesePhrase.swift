// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - chinese_phrase_usage（中文長期選字學習）

extension UserLearningDatabase {
  // MARK: Public

  /// 每次手動選字只把選定的「來源、讀音、字詞」在各範圍內的次數加一，並更新時間。
  /// 次數飽和於 `maxLearnedCount`。同次數時，較新的紀錄排前。
  public func recordChinesePhraseSelection(
    reading: String, value: String, scopes: [String], now: Double,
    source: ChinesePhraseSource = .standard
  ) {
    guard !reading.isEmpty, !value.isEmpty else { return }
    let targets = Self.uniqueScopes(scopes)
    queue.sync {
      for scope in targets {
        ensureChinesePhraseScopeLoadedLocked(scope)
        var records = chinesePhraseCache[scope]?[reading] ?? []
        let existingIndex = Self.usageIndex(in: records, value: value, source: source)
        let old = existingIndex.map { records[$0] }
        let updated = ChinesePhraseUsage(
          scope: scope,
          reading: reading,
          value: value,
          userCount: Self.saturatingIncrement(old?.userCount ?? 0),
          updateTime: now,
          source: source == .legacy ? old?.source ?? .legacy : source
        )
        if let existingIndex {
          records[existingIndex] = updated
        } else {
          records.append(updated)
        }
        chinesePhraseCache[scope, default: [:]][reading] = records
        // 在同一個 sync 區塊內提交非同步寫入，確保寫入順序與快取更新順序一致。
        queue.async { [self] in
          do {
            try writeChinesePhraseLocked(updated, replacing: old)
          } catch {
            Self.log("chinese phrase write failed for scope \(updated.scope): \(error)")
          }
        }
      }
    }
  }

  /// 已有紀錄的範圍只更新時間（次數不變）；沒有紀錄的範圍不新增。
  /// - Returns: 是否至少更新了一個範圍。
  @discardableResult
  public func touchChinesePhraseUsage(
    reading: String, value: String, scopes: [String], now: Double,
    source: ChinesePhraseSource? = nil
  ) -> Bool {
    guard !reading.isEmpty, !value.isEmpty else { return false }
    let targets = Self.uniqueScopes(scopes)
    return queue.sync {
      var touched = false
      for scope in targets {
        ensureChinesePhraseScopeLoadedLocked(scope)
        guard var records = chinesePhraseCache[scope]?[reading] else { continue }
        let indices: [Int]
        if let source {
          guard let index = Self.usageIndex(in: records, value: value, source: source) else { continue }
          indices = [index]
        } else {
          indices = records.indices.filter { records[$0].value == value }
        }
        for index in indices {
          let old = records[index]
          let updated = ChinesePhraseUsage(
            scope: scope, reading: old.reading, value: old.value, userCount: old.userCount,
            updateTime: now, source: old.source == .legacy ? source ?? .legacy : old.source
          )
          records[index] = updated
          touched = true
          queue.async { [self] in
            do {
              try writeChinesePhraseLocked(updated, replacing: old)
            } catch {
              Self.log("chinese phrase touch failed for scope \(updated.scope): \(error)")
            }
          }
        }
        chinesePhraseCache[scope, default: [:]][reading] = records
      }
      return touched
    }
  }

  /// 某範圍內某讀音的全部紀錄，依 `userCount DESC, updateTime DESC` 排序。
  public func chinesePhraseUsages(reading: String, scope: String) -> [ChinesePhraseUsage] {
    queue.sync {
      ensureChinesePhraseScopeLoadedLocked(scope)
      return (chinesePhraseCache[scope]?[reading] ?? []).sorted {
        if $0.userCount != $1.userCount { return $0.userCount > $1.userCount }
        if $0.updateTime != $1.updateTime { return $0.updateTime > $1.updateTime }
        return $0.source.rawValue < $1.source.rawValue
      }
    }
  }

  /// 多讀音查詢只進入佇列一次。依輸入的讀音順序串接，來源優先順序由語言模型處理。
  public func chinesePhraseUsages(readings: [String], scope: String) -> [ChinesePhraseUsage] {
    guard !readings.isEmpty else { return [] }
    return queue.sync {
      ensureChinesePhraseScopeLoadedLocked(scope)
      guard let cached = chinesePhraseCache[scope], !cached.isEmpty else { return [] }
      return readings.flatMap { cached[$0] ?? [] }
    }
  }

  /// 批次匯入到全域範圍：不存在則插入；存在則次數取 MAX，時間一律更新為 `now`。
  /// 同步執行並包在單一交易內；空讀音、空字詞或非正次數忽略；次數先夾到 `maxLearnedCount`。
  /// - Returns: 實際新增或提高次數的筆數；交易失敗時為 0（快取會重新自 SQL 載入）。
  @discardableResult
  public func importChinesePhraseUsages(
    _ records: [(reading: String, value: String, count: Int)],
    now: Double,
    source: ChinesePhraseSource = .standard
  ) -> Int {
    queue.sync {
      ensureChinesePhraseScopeLoadedLocked("")
      var changed = 0
      do {
        try connection.exec("BEGIN;")
        for record in records {
          guard !record.reading.isEmpty, !record.value.isEmpty, record.count > 0 else { continue }
          let count = Swift.min(record.count, Self.maxLearnedCount)
          var existing = chinesePhraseCache[""]?[record.reading] ?? []
          let index = Self.usageIndex(in: existing, value: record.value, source: source)
          let old = index.map { existing[$0] }
          let previousCount = old?.userCount ?? 0
          let merged = ChinesePhraseUsage(
            scope: "",
            reading: record.reading,
            value: record.value,
            userCount: Swift.max(previousCount, count),
            updateTime: now,
            source: source == .legacy ? old?.source ?? .legacy : source
          )
          try writeChinesePhraseLocked(merged, replacing: old)
          if let index {
            existing[index] = merged
          } else {
            existing.append(merged)
          }
          chinesePhraseCache["", default: [:]][record.reading] = existing
          if index == nil || count > previousCount { changed += 1 }
        }
        try connection.exec("COMMIT;")
      } catch {
        try? connection.exec("ROLLBACK;")
        Self.log("chinese phrase import failed: \(error)")
        // 交易已復原：重新載入全域快取，讓快取與 SQL 一致；重新載入也失敗時丟掉快取，下次讀取再延遲載入。
        do {
          try loadChinesePhraseScopeLocked("")
        } catch {
          Self.log("chinese phrase import rolled back; cache reload failed: \(error); dropped for lazy reload.")
          chinesePhraseCache.removeValue(forKey: "")
        }
        return 0
      }
      return changed
    }
  }

  /// 刪除某 (讀音, 字詞) 在所有範圍的紀錄（候選窗右鍵選單的減重與排除使用）。
  ///
  /// 快取以 Swift 字串相等比對（Unicode 正規等價的寫法視為同一筆），SQL 主鍵卻依位元組區分，
  /// 所以 SQL 端對「給定字詞」、「快取中比對到的各個寫法」與「資料表內同讀音且正規等價的各個寫法」
  /// 逐一刪除，連尚未載入快取之範圍裡的位元組相異重複列也一併清掉。SQL 在佇列上同步執行。
  /// - Returns: 是否自快取移除了至少一筆紀錄；空讀音或空字詞時為 false。
  @discardableResult
  public func deleteChinesePhraseUsage(reading: String, value: String) -> Bool {
    guard !reading.isEmpty, !value.isEmpty else { return false }
    return queue.sync {
      var exactValues = [value]
      var removed = false
      for scope in Array(chinesePhraseCache.keys) {
        guard let records = chinesePhraseCache[scope]?[reading] else { continue }
        let matched = records.filter { $0.value == value }
        guard !matched.isEmpty else { continue }
        let kept = records.filter { $0.value != value }
        chinesePhraseCache[scope]?[reading] = kept.isEmpty ? nil : kept
        exactValues.append(contentsOf: matched.map(\.value))
        removed = true
      }
      do {
        exactValues.append(contentsOf: try storedChinesePhraseValuesLocked(reading: reading).filter { $0 == value })
      } catch {
        Self.log("chinese phrase delete could not list stored values for reading \(reading): \(error)")
      }
      for exactValue in Self.byteDistinctValues(exactValues) {
        do {
          let statement = try connection.prepare(
            "DELETE FROM chinese_phrase_usage WHERE reading = ?1 AND value = ?2;"
          )
          statement.bind(1, reading)
          statement.bind(2, exactValue)
          try statement.run()
        } catch {
          Self.log("chinese phrase delete failed for reading \(reading): \(error)")
        }
      }
      return removed
    }
  }

  // MARK: Internal

  /// 衰減至零的資料列仍可留在 SQLite，只有正數紀錄參與排序與最近使用時間的更新。
  func loadChinesePhraseScopeLocked(_ scope: String) throws {
    let statement = try connection.prepare(
      """
      SELECT reading, value, user_count, update_time, source
      FROM chinese_phrase_usage WHERE scope = ?1 AND user_count > 0;
      """
    )
    statement.bind(1, scope)
    var loaded: [String: [ChinesePhraseUsage]] = [:]
    while try statement.step() {
      let usage = ChinesePhraseUsage(
        scope: scope,
        reading: statement.columnText(0),
        value: statement.columnText(1),
        userCount: statement.columnInt(2),
        updateTime: statement.columnDouble(3),
        source: ChinesePhraseSource(rawValue: statement.columnInt(4)) ?? .legacy
      )
      loaded[usage.reading, default: []].append(usage)
    }
    chinesePhraseCache[scope] = loaded
    noteChinesePhraseScopeCachedLocked(scope)
  }

  /// 重新載入所有已快取的範圍（維護後使用）。
  func reloadChinesePhraseCachesLocked() throws {
    let scopes = [""] + chinesePhraseScopeOrder
    chinesePhraseScopeOrder = []
    for scope in scopes {
      try loadChinesePhraseScopeLocked(scope)
    }
  }

  // MARK: Private

  /// 沒有來源的舊列在第一次確認來源後歸入該詞庫。若匯入檔缺少來源，
  /// 依一般、自訂、隱藏的查找順序沿用既有來源，避免重新匯入時產生第二筆。
  private static func usageIndex(
    in records: [ChinesePhraseUsage], value: String, source: ChinesePhraseSource
  ) -> Int? {
    var fallback: Int?
    for (index, row) in records.enumerated() where row.value == value {
      if row.source == source { return index }
      if row.source == .legacy || source == .legacy {
        if let fallback, records[fallback].source.rawValue <= row.source.rawValue { continue }
        fallback = index
      }
    }
    return fallback
  }

  private func ensureChinesePhraseScopeLoadedLocked(_ scope: String) {
    guard chinesePhraseCache[scope] == nil else { return }
    do {
      try loadChinesePhraseScopeLocked(scope)
    } catch {
      Self.log("failed loading chinese phrase scope \(scope): \(error)")
      chinesePhraseCache[scope] = [:]
      noteChinesePhraseScopeCachedLocked(scope)
    }
  }

  /// 把非全域 scope 登記到先進先出淘汰序列（重複登記無效），超過上限時淘汰最舊者。
  private func noteChinesePhraseScopeCachedLocked(_ scope: String) {
    guard !scope.isEmpty, !chinesePhraseScopeOrder.contains(scope) else { return }
    chinesePhraseScopeOrder.append(scope)
    while chinesePhraseScopeOrder.count > Self.maxCachedScopes {
      let evicted = chinesePhraseScopeOrder.removeFirst()
      chinesePhraseCache.removeValue(forKey: evicted)
    }
  }

  /// 依 UTF-8 位元組去重並保序（Swift 的 `String ==` 與 `Set<String>` 都把 Unicode 正規等價的寫法視為相同）。
  private static func byteDistinctValues(_ values: [String]) -> [String] {
    var seen = Set<[UInt8]>()
    return values.filter { seen.insert(Array($0.utf8)).inserted }
  }

  /// 資料表內某讀音（所有範圍）的各個字詞寫法；`DISTINCT` 依位元組區分。
  private func storedChinesePhraseValuesLocked(reading: String) throws -> [String] {
    let statement = try connection.prepare(
      "SELECT DISTINCT value FROM chinese_phrase_usage WHERE reading = ?1;"
    )
    statement.bind(1, reading)
    var values: [String] = []
    while try statement.step() {
      values.append(statement.columnText(0))
    }
    return values
  }

  /// 以快取算好的絕對值寫入（次數與時間皆以 `usage` 為準）。
  private func writeChinesePhraseLocked(_ usage: ChinesePhraseUsage, replacing old: ChinesePhraseUsage?) throws {
    let statement: SQLiteStatement
    if let old, old.source == .legacy, usage.source != .legacy {
      // 換來源時在同一條 SQL 更新主鍵與計數，也能覆蓋目標來源已衰減至零的舊列。
      // WHERE 須使用原本的 UTF-8 寫法，不能假設與這次選字逐位元組相同。
      statement = try connection.prepare("""
      UPDATE OR REPLACE chinese_phrase_usage
      SET reading = ?2, value = ?3, user_count = ?4, update_time = ?5, source = ?6
      WHERE scope = ?1 AND reading = ?7 AND value = ?8 AND source = ?9;
      """)
      statement.bind(7, old.reading)
      statement.bind(8, old.value)
      statement.bind(9, old.source.rawValue)
    } else {
      statement = try connection.prepare("""
      INSERT INTO chinese_phrase_usage (scope, reading, value, user_count, update_time, source)
      VALUES (?1, ?2, ?3, ?4, ?5, ?6)
      ON CONFLICT (scope, reading, value, source) DO UPDATE SET
        user_count = excluded.user_count,
        update_time = excluded.update_time;
      """)
    }
    statement.bind(1, usage.scope)
    statement.bind(2, usage.reading)
    statement.bind(3, usage.value)
    statement.bind(4, usage.userCount)
    statement.bind(5, usage.updateTime)
    statement.bind(6, usage.source.rawValue)
    try statement.run()
  }
}
