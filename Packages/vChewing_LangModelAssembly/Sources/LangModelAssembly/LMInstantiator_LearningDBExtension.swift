// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Homa
import LearningDBKit
import SwiftExtension

// MARK: - 使用者學習資料庫（英文詞使用計數、解讀偏好；全域與逐程式範圍）

/// 資料庫為全程序共用（CHS／CHT 兩個 LMI 同用一份）。開檔失敗時保持 nil，
/// 所有學習與查詢退化為 no-op，行為回到純執行期模式。
extension LMAssembly.LMInstantiator {
  // MARK: Public

  /// 開啟（或建立）指定路徑的學習資料庫。同路徑已開啟時直接返回。
  /// 損毀時把舊檔搬走並重建一次；其餘失敗記 log、保持 nil，不中斷程序。
  /// - Parameter legacyURL: 舊版 JSON 偏好檔；存在時一次性匯入（`context = ""`、全域範圍）後改名 `.migrated`。
  public static func openLearningDatabase(at url: URL, migratingLegacyPreferencesFrom legacyURL: URL?) {
    UserLearningDatabase.logHandler = { vCLMLog($0) }
    if learningDB != nil, mtxLearningDBPath.value == url.path { return }
    closeLearningDatabase()
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    var opened: UserLearningDatabase?
    do {
      opened = try UserLearningDatabase(path: url.path)
    } catch let LearningDBError.corruptDatabase(message) {
      vCLMLog("LearningDB: database corrupt (\(message)); relocating and recreating.")
      relocateWreckedLearningDatabase(at: url)
      do {
        opened = try UserLearningDatabase(path: url.path)
      } catch {
        vCLMLog("LearningDB: recreation failed: \(error). Learning disabled for this session.")
      }
    } catch {
      vCLMLog("LearningDB: open failed: \(error). Learning disabled for this session.")
    }
    guard let opened else { return }
    mtxLearningDB.value = opened
    mtxLearningDBPath.value = url.path
    if let legacyURL {
      migrateLegacyInterpretationPreferences(from: legacyURL, into: opened)
    }
    opened.performMaintenanceIfDue(now: Date().timeIntervalSince1970)
    mtxRuntimeEnglishGeneration.value &+= 1
    mtxChinesePhraseLearningGeneration.value &+= 1
  }

  public static func openLearningDatabase(at url: URL) {
    openLearningDatabase(at: url, migratingLegacyPreferencesFrom: nil)
  }

  /// 以全新的記憶體資料庫取代目前的資料庫（單元測試用）。
  /// 呼叫此函式的測試 suite 必須掛上 `.exclusiveLMGlobalState`
  /// （見 Tests/LangModelAssemblyTests/_LMGlobalStateExclusiveTrait.swift）。
  public static func useInMemoryLearningDatabase() {
    closeLearningDatabase()
    let db: UserLearningDatabase
    do {
      db = try UserLearningDatabase.inMemory()
    } catch {
      vCLMLog("LearningDB: in-memory database creation failed: \(error)")
      return
    }
    mtxLearningDB.value = db
    mtxLearningDBPath.value = ":memory:"
    mtxRuntimeEnglishGeneration.value &+= 1
    mtxChinesePhraseLearningGeneration.value &+= 1
  }

  /// 關閉學習資料庫（等待寫入佇列清空）。
  public static func closeLearningDatabase() {
    mtxLearningDB.value?.maintainChinesePhrasesOnClose(now: Date().timeIntervalSince1970)
    mtxLearningDB.value?.flush()
    mtxLearningDB.value = nil
    mtxLearningDBPath.value = nil
    mtxRuntimeEnglishGeneration.value &+= 1
    mtxChinesePhraseLearningGeneration.value &+= 1
  }

  /// 清除所有學習資料（英文詞計數、解讀偏好、中文長期選字學習）。供「清除臨時記憶語彙資料」選單動作呼叫。
  public static func clearLearningData() {
    learningDB?.clearAll()
    mtxRuntimeEnglishGeneration.value &+= 1
    mtxChinesePhraseLearningGeneration.value &+= 1
  }

  /// 學習資料庫是否已開啟（開檔失敗或尚未開檔時為 false）。
  public static var isLearningDatabaseOpen: Bool { learningDB != nil }

  /// 批次匯入用的英文詞使用計數列。
  public struct LearnedEnglishWordImport: Sendable {
    public init(word: String, typedForm: String, userCount: Int) {
      self.word = word
      self.typedForm = typedForm
      self.userCount = userCount
    }

    public let word: String
    public let typedForm: String
    public let userCount: Int
  }

  /// 批次匯入用的解讀偏好列。
  public struct InterpretationPreferenceImport: Sendable {
    public init(keyseq: String, context: String, prefersEnglish: Bool, count: Int) {
      self.keyseq = keyseq
      self.context = context
      self.prefersEnglish = prefersEnglish
      self.count = count
    }

    public let keyseq: String
    public let context: String
    public let prefersEnglish: Bool
    public let count: Int
  }

  /// 批次匯入英文詞使用計數到全域範圍（`user_count` 取 MAX）。
  /// - Returns: 實際寫入筆數；功能關閉、磁帶模式或資料庫未開啟時為 0。
  @discardableResult
  public func importLearnedEnglishWords(_ rows: [LearnedEnglishWordImport]) -> Int {
    guard config.isEnglishWordsEnabled, !config.isCassetteEnabled, let db = Self.learningDB else { return 0 }
    let now = Date().timeIntervalSince1970
    var imported = 0
    for row in rows {
      guard Self.isEligibleEnglishWordKey(row.word), row.userCount > 0 else { continue }
      db.mergeEnglishWordUsage(row.word, typedForm: row.typedForm, userCount: row.userCount, scopes: [""], now: now)
      imported += 1
    }
    if imported > 0 {
      Self.mtxRuntimeEnglishGeneration.value &+= 1
    }
    return imported
  }

  /// 批次匯入解讀偏好到全域範圍（`count` 取 MAX）。
  /// - Returns: 實際寫入筆數；功能關閉或資料庫未開啟時為 0。
  @discardableResult
  public func importInterpretationPreferences(_ rows: [InterpretationPreferenceImport]) -> Int {
    guard config.isEnglishWordsEnabled, let db = Self.learningDB else { return 0 }
    let now = Date().timeIntervalSince1970
    var imported = 0
    for row in rows {
      let keyseq = row.keyseq.lowercased()
      guard !keyseq.isEmpty, row.count > 0 else { continue }
      db.mergeInterpretation(
        keyseq: keyseq,
        context: row.context,
        interpretation: row.prefersEnglish ? Self.interpretationTokenEnglish : Self.interpretationTokenPhonetic,
        count: row.count,
        scopes: [""],
        now: now
      )
      imported += 1
    }
    return imported
  }

  /// 記錄一次英文詞的使用（全域＋目前 app 範圍）。
  /// - Parameters:
  ///   - key: 英文 key 正規形式（全小寫字母串）。
  ///   - typedForm: 大小寫如實的原文。
  public func memorizeEnglishWordUsage(key: String, typedForm: String) {
    guard config.isEnglishWordsEnabled, !config.isCassetteEnabled else { return }
    guard Self.isEligibleEnglishWordKey(key), let db = Self.learningDB else { return }
    db.bumpEnglishWord(
      key,
      typedForm: typedForm,
      scopes: Self.learningScopes(for: config.currentAppScope),
      now: Date().timeIntervalSince1970
    )
    db.performMaintenanceIfDue(now: Date().timeIntervalSince1970)
    Self.mtxRuntimeEnglishGeneration.value &+= 1
  }

  /// 記住使用者對「鍵序＋上下文」的解讀 token（替代文字列套用時呼叫；A 的 english／phonetic 為其中兩種）。
  /// 寫入全域與目前 app 範圍各一筆，計數 +1。
  public func memorizeInterpretationToken(keyseq: String, context: String, token: String) {
    guard config.isEnglishWordsEnabled, !config.isCassetteEnabled, let db = Self.learningDB else { return }
    let normalizedKeyseq = keyseq.lowercased()
    guard !normalizedKeyseq.isEmpty, !token.isEmpty else { return }
    let now = Date().timeIntervalSince1970
    db.bumpInterpretation(
      keyseq: normalizedKeyseq,
      context: context,
      interpretation: token,
      scopes: Self.learningScopes(for: config.currentAppScope),
      now: now
    )
    db.performMaintenanceIfDue(now: now)
  }

  /// 查詢「鍵序＋上下文」計數最高的解讀 token。嚴格上下文：只比對完全相同的 `context`。
  /// 先取目前 app 範圍，無則全域，無則 nil；功能關閉時一律 nil。
  public func fetchInterpretationToken(keyseq: String, context: String) -> String? {
    guard config.isEnglishWordsEnabled, let db = Self.learningDB else { return nil }
    let normalizedKeyseq = keyseq.lowercased()
    guard !normalizedKeyseq.isEmpty else { return nil }
    for scope in Self.learningScopes(for: config.currentAppScope).reversed() {
      guard let best = db.interpretations(keyseq: normalizedKeyseq, context: context, scope: scope).first
      else { continue }
      return best.interpretation
    }
    return nil
  }

  /// 記住「英文／注音」二元解讀偏好（候選窗手動互換時呼叫）。等同以 english／phonetic token 呼叫
  /// `memorizeInterpretationToken`。
  public func memorizeInterpretationPreference(keyseq: String, context: String, prefersEnglish: Bool) {
    memorizeInterpretationToken(
      keyseq: keyseq,
      context: context,
      token: prefersEnglish ? Self.interpretationTokenEnglish : Self.interpretationTokenPhonetic
    )
  }

  /// 查詢二元解讀偏好：english → true、phonetic → false；其他 token（替代文字列的字面、拆分、合併）
  /// 與查無紀錄皆為 nil，讓空白鍵的中英判定沿用啟發式。
  public func fetchInterpretationPreference(keyseq: String, context: String) -> Bool? {
    switch fetchInterpretationToken(keyseq: keyseq, context: context) {
    case Self.interpretationTokenEnglish?: return true
    case Self.interpretationTokenPhonetic?: return false
    default: return nil
    }
  }

  // MARK: Internal

  static let interpretationTokenEnglish = "english"
  static let interpretationTokenPhonetic = "phonetic"

  nonisolated static var learningDB: UserLearningDatabase? { mtxLearningDB.value }

  /// 學習寫入的目標範圍：全域永遠在內；app 範圍非空時追加。
  static func learningScopes(for appScope: String) -> [String] {
    appScope.isEmpty ? [""] : ["", appScope]
  }

  /// 學習計數換算出的加成：`min(1.0, 0.25 × log2(1 + user_count))`；
  /// 逐程式範圍有紀錄時優先；無學習紀錄時回傳 0。
  /// 此加成統一由 `supplyEnglishWordUnigrams` 一次性套用在所有候選 gram 上，
  /// 不在此處疊加進任何 gram 的基礎分數，以免重複計入（詳見該處註解）。
  func learnedEnglishWordBonus(for key: String) -> Double {
    guard let usage = learnedEnglishWordUsage(for: key) else { return 0 }
    return min(1.0, 0.25 * log2(1.0 + Double(usage.userCount)))
  }

  /// 學習快取供給的變體 gram：一律以靜態基礎分數起算、不含學習加成
  /// （原形不額外領先；執行期原文以 +0.0001 領先），加成統一在供給端套用。
  func learnedEnglishWordGrams(for key: String) -> [Homa.Gram] {
    guard let usage = learnedEnglishWordUsage(for: key) else { return [] }
    return Self.englishVariantGrams(
      key: key,
      typedForm: usage.typedForm,
      baseScore: scoreOfEnglishWord(key) ?? -6.0,
      leadingBonus: 0
    )
  }

  func hasLearnedEnglishWord(_ key: String) -> Bool {
    learnedEnglishWordUsage(for: key) != nil
  }

  /// 把損毀的資料庫檔（含 -wal、-shm）改名為 `[LEARNDB-CRASH][yyyyMMdd-HHmm]<原名>`。
  static func relocateWreckedLearningDatabase(at url: URL) {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyyMMdd-HHmm"
    formatter.timeZone = .current
    let tag = formatter.string(from: Date())
    let folder = url.deletingLastPathComponent()
    for suffix in ["", "-wal", "-shm"] {
      let source = URL(fileURLWithPath: url.path + suffix)
      guard FileManager.default.fileExists(atPath: source.path) else { continue }
      let target = folder.appendingPathComponent(
        "[LEARNDB-CRASH][\(tag)]\(url.lastPathComponent)\(suffix)"
      )
      try? FileManager.default.moveItem(at: source, to: target)
    }
  }

  // MARK: Private

  nonisolated private static let mtxLearningDB: NSMutex<UserLearningDatabase?> = .init(nil)
  nonisolated private static let mtxLearningDBPath: NSMutex<String?> = .init(nil)

  /// 舊版（JSON）偏好檔的結構：字母序列 → 是否偏好英文。
  private struct LegacyInterpretationPayload: Codable {
    struct Entry: Codable {
      var prefersEnglish: Bool
      var timestamp: Double
    }

    var entries: [String: Entry] = [:]
    var keyOrder: [String] = []
  }

  /// 匯入舊 JSON 檔為 `context = ""`、全域範圍、計數 1 的紀錄，`update_time` 取匯入當下（視為一次新的使用，
  /// 避免被緊接的維護當成閒置紀錄修剪），之後改名 `.migrated`。解碼失敗時只改名、記 log。
  private static func migrateLegacyInterpretationPreferences(from legacyURL: URL, into db: UserLearningDatabase) {
    guard FileManager.default.fileExists(atPath: legacyURL.path) else { return }
    defer {
      let backupURL = URL(fileURLWithPath: legacyURL.path + ".migrated")
      try? FileManager.default.removeItem(at: backupURL)
      do {
        try FileManager.default.moveItem(at: legacyURL, to: backupURL)
      } catch {
        vCLMLog("LearningDB: failed to rename the legacy preference file: \(error)")
      }
    }
    guard let rawData = try? Data(contentsOf: legacyURL),
          let payload = try? JSONDecoder().decode(LegacyInterpretationPayload.self, from: rawData)
    else {
      vCLMLog("LearningDB: legacy preference file undecodable; renamed without import.")
      return
    }
    let importTime = Date().timeIntervalSince1970
    for (lettersKey, entry) in payload.entries {
      let normalized = lettersKey.lowercased()
      guard !normalized.isEmpty else { continue }
      db.bumpInterpretation(
        keyseq: normalized,
        context: "",
        interpretation: entry.prefersEnglish ? interpretationTokenEnglish : interpretationTokenPhonetic,
        scopes: [""],
        now: importTime
      )
    }
    db.flush()
    vCLMLog("LearningDB: migrated \(payload.entries.count) legacy interpretation preferences.")
  }

  /// 逐程式範圍優先，再退全域。
  private func learnedEnglishWordUsage(for key: String) -> EnglishWordUsage? {
    guard let db = Self.learningDB else { return nil }
    if !config.currentAppScope.isEmpty,
       let scoped = db.englishWordUsage(word: key, scope: config.currentAppScope) {
      return scoped
    }
    return db.englishWordUsage(word: key, scope: "")
  }
}
