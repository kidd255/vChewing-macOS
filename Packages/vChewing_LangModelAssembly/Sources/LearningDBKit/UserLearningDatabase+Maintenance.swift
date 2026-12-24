// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - Maintenance（衰減與修剪）

extension UserLearningDatabase {
  // MARK: Public

  /// 距上次維護超過 `policy.maintenanceInterval` 時，在佇列上非同步執行 `decayAndPrune`。
  public func performMaintenanceIfDue(now: Double) {
    queue.async { [self] in
      let last = (try? metaValueLocked("last_maintenance")).flatMap { $0 }.flatMap(Double.init) ?? 0
      guard now - last >= policy.maintenanceInterval else { return }
      decayAndPruneLocked(now: now)
    }
  }

  /// 無條件執行衰減與修剪（同步）。
  public func decayAndPrune(now: Double) {
    queue.sync {
      decayAndPruneLocked(now: now)
    }
  }

  // MARK: Private

  /// 表名與計數欄名皆為固定常數，不接受外部輸入。
  private static let maintainedTables: [(table: String, countColumn: String)] = [
    ("english_word_usage", "user_count"),
    ("interpretation_preference", "count"),
    ("chinese_phrase_usage", "user_count"),
  ]

  private func decayAndPruneLocked(now: Double) {
    // Phase 1: Execute the maintenance transaction.
    do {
      try connection.exec("BEGIN;")
      for (table, countColumn) in Self.maintainedTables {
        // 1. 閒置達門檻者減半並更新時間。
        let halve = try connection.prepare(
          """
          UPDATE \(table) SET \(countColumn) = \(countColumn) / 2, update_time = ?1
          WHERE \(countColumn) > 0 AND (?1 - update_time) >= ?2;
          """
        )
        halve.bind(1, now)
        halve.bind(2, policy.idleSecondsBeforeHalving)
        try halve.run()
        if table == "chinese_phrase_usage" {
          // 每個範圍先取前 N 列，再保留這些詞的所有讀音。零次的列不參與候選排序。
          let prune = try connection.prepare(
            """
            WITH ranked AS (
              SELECT rowid, scope, value, ROW_NUMBER() OVER (
                PARTITION BY scope ORDER BY user_count DESC, update_time DESC, rowid
              ) AS rank_in_scope
              FROM chinese_phrase_usage
            ), words AS (
              SELECT rowid, MIN(rank_in_scope) OVER (PARTITION BY scope, value) AS best_rank
              FROM ranked
            )
            DELETE FROM chinese_phrase_usage WHERE rowid IN (SELECT rowid FROM words WHERE best_rank > ?1);
            """
          )
          prune.bind(1, policy.keepTopPerScope)
          try prune.run()
          continue
        }
        // 2. 減至 0 者刪除。
        let delete = try connection.prepare("DELETE FROM \(table) WHERE \(countColumn) <= 0;")
        try delete.run()
        // 3. 每個範圍只保留前 N 筆。
        let prune = try connection.prepare(
          """
          DELETE FROM \(table) WHERE rowid IN (
            SELECT rowid FROM (
              SELECT rowid,
                     ROW_NUMBER() OVER (
                       PARTITION BY scope ORDER BY \(countColumn) DESC, update_time DESC
                     ) AS rank_in_scope
              FROM \(table)
            ) WHERE rank_in_scope > ?1
          );
          """
        )
        prune.bind(1, policy.keepTopPerScope)
        try prune.run()
      }
      try setMetaLocked("last_maintenance", "\(now)")
      try connection.exec("COMMIT;")
    } catch {
      try? connection.exec("ROLLBACK;")
      Self.log("decayAndPrune transaction failed: \(error)")
      return
    }

    // Phase 2: Reload caches after successful commit. Cache reload failure must not be
    // treated as a transaction failure since the maintenance already persisted to disk.
    // If reload fails, we drop all caches so subsequent reads reload lazily from SQL.
    do {
      try reloadEnglishCachesLocked()
      try reloadInterpretationCachesLocked()
      try reloadChinesePhraseCachesLocked()
    } catch {
      Self.log("decayAndPrune committed but cache reload failed: \(error); caches dropped for lazy reload.")
      englishCache.removeAll()
      englishScopeOrder.removeAll()
      interpretationCache.removeAll()
      interpretationScopeOrder.removeAll()
      chinesePhraseCache.removeAll()
      chinesePhraseScopeOrder.removeAll()
    }
  }
}
