// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - EnglishWordUsage

/// `english_word_usage` 表的一列：某範圍內某英文詞的使用計數。
public struct EnglishWordUsage: Equatable, Sendable {
  // MARK: Lifecycle

  public init(scope: String, word: String, typedForm: String, userCount: Int, updateTime: Double) {
    self.scope = scope
    self.word = word
    self.typedForm = typedForm
    self.userCount = userCount
    self.updateTime = updateTime
  }

  // MARK: Public

  /// `""` 為全域；否則為前景程式的 bundle identifier。
  public let scope: String
  /// 全小寫 ASCII 字母串（英文 key 的正規形式）。
  public let word: String
  /// 最近一次遞交時的大小寫原形。
  public let typedForm: String
  public let userCount: Int
  /// Unix 秒。
  public let updateTime: Double
}

// MARK: - InterpretationRecord

/// `interpretation_preference` 表的一列：某範圍內「鍵序＋上下文」對某解讀的採用計數。
public struct InterpretationRecord: Equatable, Sendable {
  // MARK: Lifecycle

  public init(
    scope: String, keyseq: String, context: String, interpretation: String,
    count: Int, updateTime: Double
  ) {
    self.scope = scope
    self.keyseq = keyseq
    self.context = context
    self.interpretation = interpretation
    self.count = count
    self.updateTime = updateTime
  }

  // MARK: Public

  public let scope: String
  /// 段落的原始鍵序（目前為全小寫字母串）。
  public let keyseq: String
  /// 游標前最近一個非純空白節點的顯示文字；句首為 `""`。
  public let context: String
  /// 解讀 token，例如 `"english"`、`"phonetic"`。
  public let interpretation: String
  public let count: Int
  public let updateTime: Double
}

// MARK: - ChinesePhraseUsage

/// 同詞同音仍須依詞庫分開計數。原始值會寫入 SQLite。
public enum ChinesePhraseSource: Int, Codable, Hashable, Sendable {
  case standard = 0
  case custom = 1
  case hidden = 2
  /// v2 或匯入檔沒有候選的來源資訊。
  case legacy = 3
  /// 邊界選字補入的新詞。與自訂詞共用保留額度，讀取時不依賴使用者詞檔。
  case supplemental = 4
}

/// `chinese_phrase_usage` 表的一列：某範圍內某讀音下某中文字詞的長期選字學習次數。
public struct ChinesePhraseUsage: Equatable, Sendable {
  // MARK: Lifecycle

  public init(
    scope: String, reading: String, value: String, userCount: Int, updateTime: Double,
    source: ChinesePhraseSource = .standard
  ) {
    self.scope = scope
    self.reading = reading
    self.value = value
    self.userCount = userCount
    self.updateTime = updateTime
    self.source = source
  }

  // MARK: Public

  /// `""` 為全域；否則為前景程式的 bundle identifier。
  public let scope: String
  /// 以 `-` 串接的注音讀音，例如 `ㄢˋ-ㄐㄧㄢˋ`。
  public let reading: String
  /// 字詞本身（簡繁各自為一筆；寫法相同者共用）。
  public let value: String
  public let source: ChinesePhraseSource
  public let userCount: Int
  /// Unix 秒。
  public let updateTime: Double
}

// MARK: - MaintenancePolicy

/// 衰減與修剪常數。
public struct MaintenancePolicy: Sendable {
  // MARK: Lifecycle

  public init(
    idleDaysBeforeHalving: Double = 20,
    keepTopPerScope: Int = 2_000,
    maintenanceInterval: TimeInterval = 86_400
  ) {
    self.idleDaysBeforeHalving = idleDaysBeforeHalving
    self.keepTopPerScope = keepTopPerScope
    self.maintenanceInterval = maintenanceInterval
  }

  // MARK: Public

  public static let `default` = MaintenancePolicy()

  /// 閒置達此天數者計數減半。
  public var idleDaysBeforeHalving: Double
  /// 每個範圍依計數與時間取前 N 筆，中文各來源獨立取前 N 筆並保留入選字詞的其他讀音。
  public var keepTopPerScope: Int
  /// 兩次維護之間的最短間隔（秒）。
  public var maintenanceInterval: TimeInterval

  var idleSecondsBeforeHalving: Double { idleDaysBeforeHalving * 86_400 }
}

// MARK: - LearningDBError

public enum LearningDBError: Error, Equatable {
  case openFailed(message: String)
  case corruptDatabase(message: String)
  case prepareFailed(sql: String, message: String)
  case stepFailed(sql: String, message: String)
  case unsupportedSchemaVersion(Int)
}
