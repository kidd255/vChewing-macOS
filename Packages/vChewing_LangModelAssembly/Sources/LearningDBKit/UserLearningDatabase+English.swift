// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - english_word_usage

extension UserLearningDatabase {
  // MARK: Public

  /// 對給定範圍各記一次使用：不存在則插入（計數 1），存在則計數加一並更新原形與時間。
  /// 計數飽和於 `maxLearnedCount`，持久化的超大計數（例如 `Int.max`）加一時也不會溢位。
  public func bumpEnglishWord(_ word: String, typedForm: String, scopes: [String], now: Double) {
    guard !word.isEmpty else { return }
    let targets = Self.uniqueScopes(scopes)
    queue.sync {
      for scope in targets {
        ensureEnglishScopeLoadedLocked(scope)
        let previous = englishCache[scope]?[word]
        let updated = EnglishWordUsage(
          scope: scope,
          word: word,
          typedForm: typedForm,
          userCount: Self.saturatingIncrement(previous?.userCount ?? 0),
          updateTime: now
        )
        englishCache[scope, default: [:]][word] = updated
        // 在同一個 sync 區塊內提交非同步寫入，確保寫入順序與快取更新順序一致。
        queue.async { [self] in
          do {
            try upsertEnglishLocked(updated)
          } catch {
            Self.log("english upsert failed for scope \(updated.scope): \(error)")
          }
        }
      }
    }
  }

  /// 查詢單一範圍內的單一詞。查無回傳 nil。
  public func englishWordUsage(word: String, scope: String) -> EnglishWordUsage? {
    queue.sync {
      ensureEnglishScopeLoadedLocked(scope)
      return englishCache[scope]?[word]
    }
  }

  /// 取得某範圍的整份快取（word → usage）。
  public func allEnglishWordUsage(scope: String) -> [String: EnglishWordUsage] {
    queue.sync {
      ensureEnglishScopeLoadedLocked(scope)
      return englishCache[scope] ?? [:]
    }
  }

  /// 批次匯入用：不存在則插入；存在則 `user_count = MAX(既有, 新值)`，原形與時間一律更新。
  /// 同步執行（含 SQL），完成後即可見；空字串或非正計數忽略；新值先夾到 `maxLearnedCount`。
  public func mergeEnglishWordUsage(_ word: String, typedForm: String, userCount: Int, scopes: [String], now: Double) {
    guard !word.isEmpty, userCount > 0 else { return }
    let targets = Self.uniqueScopes(scopes)
    queue.sync {
      for scope in targets {
        ensureEnglishScopeLoadedLocked(scope)
        let previous = englishCache[scope]?[word]
        let merged = EnglishWordUsage(
          scope: scope,
          word: word,
          typedForm: typedForm,
          userCount: Swift.max(previous?.userCount ?? 0, Swift.min(userCount, Self.maxLearnedCount)),
          updateTime: now
        )
        englishCache[scope, default: [:]][word] = merged
        do {
          try mergeEnglishLocked(merged)
        } catch {
          Self.log("english merge failed for scope \(scope): \(error)")
        }
      }
    }
  }

  // MARK: Internal

  /// 自 SQL 載入某範圍到快取（覆蓋）。
  func loadEnglishScopeLocked(_ scope: String) throws {
    let statement = try connection.prepare(
      "SELECT word, typed_form, user_count, update_time FROM english_word_usage WHERE scope = ?1;"
    )
    statement.bind(1, scope)
    var loaded: [String: EnglishWordUsage] = [:]
    while try statement.step() {
      let usage = EnglishWordUsage(
        scope: scope,
        word: statement.columnText(0),
        typedForm: statement.columnText(1),
        userCount: statement.columnInt(2),
        updateTime: statement.columnDouble(3)
      )
      loaded[usage.word] = usage
    }
    englishCache[scope] = loaded
    noteEnglishScopeCachedLocked(scope)
  }

  /// 重新載入所有已快取的範圍（維護後使用）。
  func reloadEnglishCachesLocked() throws {
    let scopes = [""] + englishScopeOrder
    englishScopeOrder = []
    for scope in scopes {
      try loadEnglishScopeLocked(scope)
    }
  }

  // MARK: Private

  private func ensureEnglishScopeLoadedLocked(_ scope: String) {
    guard englishCache[scope] == nil else { return }
    do {
      try loadEnglishScopeLocked(scope)
    } catch {
      Self.log("failed loading english scope \(scope): \(error)")
      englishCache[scope] = [:]
      noteEnglishScopeCachedLocked(scope)
    }
  }

  /// 把非全域 scope 登記到先進先出淘汰序列（重複登記無效），超過上限時淘汰最舊者。
  private func noteEnglishScopeCachedLocked(_ scope: String) {
    guard !scope.isEmpty, !englishScopeOrder.contains(scope) else { return }
    englishScopeOrder.append(scope)
    while englishScopeOrder.count > Self.maxCachedScopes {
      let evicted = englishScopeOrder.removeFirst()
      englishCache.removeValue(forKey: evicted)
    }
  }

  /// 在 SQL 端加一並夾到上限：SQLite 的整數加法溢位時會改算成 REAL，`MIN` 仍會得到 `maxLearnedCount`。
  private func upsertEnglishLocked(_ usage: EnglishWordUsage) throws {
    let statement = try connection.prepare(
      """
      INSERT INTO english_word_usage (scope, word, typed_form, user_count, update_time)
      VALUES (?1, ?2, ?3, 1, ?4)
      ON CONFLICT (scope, word) DO UPDATE SET
        typed_form = excluded.typed_form,
        user_count = MIN(english_word_usage.user_count + 1, ?5),
        update_time = excluded.update_time;
      """
    )
    statement.bind(1, usage.scope)
    statement.bind(2, usage.word)
    statement.bind(3, usage.typedForm)
    statement.bind(4, usage.updateTime)
    statement.bind(5, Self.maxLearnedCount)
    try statement.run()
  }

  private func mergeEnglishLocked(_ usage: EnglishWordUsage) throws {
    let statement = try connection.prepare(
      """
      INSERT INTO english_word_usage (scope, word, typed_form, user_count, update_time)
      VALUES (?1, ?2, ?3, ?4, ?5)
      ON CONFLICT (scope, word) DO UPDATE SET
        typed_form = excluded.typed_form,
        user_count = MAX(english_word_usage.user_count, excluded.user_count),
        update_time = excluded.update_time;
      """
    )
    statement.bind(1, usage.scope)
    statement.bind(2, usage.word)
    statement.bind(3, usage.typedForm)
    statement.bind(4, usage.userCount)
    statement.bind(5, usage.updateTime)
    try statement.run()
  }
}
