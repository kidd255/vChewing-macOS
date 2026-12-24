// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - interpretation_preference

extension UserLearningDatabase {
  // MARK: Public

  /// 對給定範圍各記一次採用：不存在則插入（計數 1），存在則計數加一並更新時間。
  /// 計數飽和於 `maxLearnedCount`，持久化的超大計數（例如 `Int.max`）加一時也不會溢位。
  public func bumpInterpretation(
    keyseq: String,
    context: String,
    interpretation: String,
    scopes: [String],
    now: Double
  ) {
    guard !keyseq.isEmpty, !interpretation.isEmpty else { return }
    let targets = Self.uniqueScopes(scopes)
    queue.sync {
      for scope in targets {
        ensureInterpretationScopeLoadedLocked(scope)
        var records = interpretationCache[scope]?[keyseq] ?? []
        let existingIndex = records.firstIndex {
          $0.context == context && $0.interpretation == interpretation
        }
        let previousCount = existingIndex.map { records[$0].count } ?? 0
        let updated = InterpretationRecord(
          scope: scope,
          keyseq: keyseq,
          context: context,
          interpretation: interpretation,
          count: Self.saturatingIncrement(previousCount),
          updateTime: now
        )
        if let existingIndex {
          records[existingIndex] = updated
        } else {
          records.append(updated)
        }
        interpretationCache[scope, default: [:]][keyseq] = records
        // 在同一個 sync 區塊內提交非同步寫入，確保寫入順序與快取更新順序一致。
        queue.async { [self] in
          do {
            try upsertInterpretationLocked(updated)
          } catch {
            Self.log("interpretation upsert failed for scope \(updated.scope): \(error)")
          }
        }
      }
    }
  }

  /// 嚴格上下文查詢：只回傳 `context` 完全相同的紀錄，依 `count DESC, updateTime DESC` 排序。
  public func interpretations(keyseq: String, context: String, scope: String) -> [InterpretationRecord] {
    queue.sync {
      ensureInterpretationScopeLoadedLocked(scope)
      let records = interpretationCache[scope]?[keyseq] ?? []
      return records
        .filter { $0.context == context }
        .sorted {
          if $0.count != $1.count { return $0.count > $1.count }
          return $0.updateTime > $1.updateTime
        }
    }
  }

  /// 批次匯入用：不存在則插入；存在則 `count = MAX(既有, 新值)`，時間更新。同步執行；空 keyseq、空解讀或非正計數忽略；
  /// 新值先夾到 `maxLearnedCount`。
  public func mergeInterpretation(
    keyseq: String,
    context: String,
    interpretation: String,
    count: Int,
    scopes: [String],
    now: Double
  ) {
    guard !keyseq.isEmpty, !interpretation.isEmpty, count > 0 else { return }
    let targets = Self.uniqueScopes(scopes)
    queue.sync {
      for scope in targets {
        ensureInterpretationScopeLoadedLocked(scope)
        var records = interpretationCache[scope]?[keyseq] ?? []
        let existingIndex = records.firstIndex {
          $0.context == context && $0.interpretation == interpretation
        }
        let previousCount = existingIndex.map { records[$0].count } ?? 0
        let merged = InterpretationRecord(
          scope: scope,
          keyseq: keyseq,
          context: context,
          interpretation: interpretation,
          count: Swift.max(previousCount, Swift.min(count, Self.maxLearnedCount)),
          updateTime: now
        )
        if let existingIndex {
          records[existingIndex] = merged
        } else {
          records.append(merged)
        }
        interpretationCache[scope, default: [:]][keyseq] = records
        do {
          try mergeInterpretationLocked(merged)
        } catch {
          Self.log("interpretation merge failed for scope \(scope): \(error)")
        }
      }
    }
  }

  // MARK: Internal

  func loadInterpretationScopeLocked(_ scope: String) throws {
    let statement = try connection.prepare(
      """
      SELECT keyseq, context, interpretation, count, update_time
      FROM interpretation_preference WHERE scope = ?1;
      """
    )
    statement.bind(1, scope)
    var loaded: [String: [InterpretationRecord]] = [:]
    while try statement.step() {
      let record = InterpretationRecord(
        scope: scope,
        keyseq: statement.columnText(0),
        context: statement.columnText(1),
        interpretation: statement.columnText(2),
        count: statement.columnInt(3),
        updateTime: statement.columnDouble(4)
      )
      loaded[record.keyseq, default: []].append(record)
    }
    interpretationCache[scope] = loaded
    noteInterpretationScopeCachedLocked(scope)
  }

  func reloadInterpretationCachesLocked() throws {
    let scopes = [""] + interpretationScopeOrder
    interpretationScopeOrder = []
    for scope in scopes {
      try loadInterpretationScopeLocked(scope)
    }
  }

  // MARK: Private

  private func ensureInterpretationScopeLoadedLocked(_ scope: String) {
    guard interpretationCache[scope] == nil else { return }
    do {
      try loadInterpretationScopeLocked(scope)
    } catch {
      Self.log("failed loading interpretation scope \(scope): \(error)")
      interpretationCache[scope] = [:]
      noteInterpretationScopeCachedLocked(scope)
    }
  }

  /// 把非全域 scope 登記到先進先出淘汰序列（重複登記無效），超過上限時淘汰最舊者。
  private func noteInterpretationScopeCachedLocked(_ scope: String) {
    guard !scope.isEmpty, !interpretationScopeOrder.contains(scope) else { return }
    interpretationScopeOrder.append(scope)
    while interpretationScopeOrder.count > Self.maxCachedScopes {
      let evicted = interpretationScopeOrder.removeFirst()
      interpretationCache.removeValue(forKey: evicted)
    }
  }

  /// 在 SQL 端加一並夾到上限：SQLite 的整數加法溢位時會改算成 REAL，`MIN` 仍會得到 `maxLearnedCount`。
  private func upsertInterpretationLocked(_ record: InterpretationRecord) throws {
    let statement = try connection.prepare(
      """
      INSERT INTO interpretation_preference (scope, keyseq, context, interpretation, count, update_time)
      VALUES (?1, ?2, ?3, ?4, 1, ?5)
      ON CONFLICT (scope, keyseq, context, interpretation) DO UPDATE SET
        count = MIN(interpretation_preference.count + 1, ?6),
        update_time = excluded.update_time;
      """
    )
    statement.bind(1, record.scope)
    statement.bind(2, record.keyseq)
    statement.bind(3, record.context)
    statement.bind(4, record.interpretation)
    statement.bind(5, record.updateTime)
    statement.bind(6, Self.maxLearnedCount)
    try statement.run()
  }

  private func mergeInterpretationLocked(_ record: InterpretationRecord) throws {
    let statement = try connection.prepare(
      """
      INSERT INTO interpretation_preference (scope, keyseq, context, interpretation, count, update_time)
      VALUES (?1, ?2, ?3, ?4, ?5, ?6)
      ON CONFLICT (scope, keyseq, context, interpretation) DO UPDATE SET
        count = MAX(interpretation_preference.count, excluded.count),
        update_time = excluded.update_time;
      """
    )
    statement.bind(1, record.scope)
    statement.bind(2, record.keyseq)
    statement.bind(3, record.context)
    statement.bind(4, record.interpretation)
    statement.bind(5, record.count)
    statement.bind(6, record.updateTime)
    try statement.run()
  }
}
