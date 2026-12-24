// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import AsusSmartInputDBKit
import CSQLite3Lib
import Foundation
import LangModelAssembly
import Tekkon

/// 一次性轉換器：把 ASUS 智慧輸入法的基礎詞庫轉成唯音的外部詞庫格式。
///
/// 本檔只含結構知識（表名與欄位），不含任何詞條內容。產出的詞庫檔內容為原廠商著作物，
/// 其散布與否由使用者自行判斷（見設計規格 E-5）。
public enum AsusBaseLexicon {
  public struct ConversionReport: Equatable {
    public var mainAccepted = 0
    public var mainSkipped = 0
    public var hiddenAccepted = 0
    public var hiddenSkipped = 0
    public var englishAccepted = 0
    public var englishSkipped = 0
  }

  public enum ConversionError: Error, Equatable {
    case cannotOpenSource(path: String)
    case noUsableTables(path: String)
  }

  /// 轉換。`zhtwPath` 與 `englishPath` 皆可為 nil（只轉其中一邊）。
  public static func convert(
    zhtwPath: String?,
    englishPath: String?,
    outputPath: String,
    mode: String,
    source: String
  ) throws
    -> ConversionReport {
    var report = ConversionReport()
    var zhuyinRows: [(
      readingKey: String, value: String, score: Double,
      tier: LMAssembly.LMExternalLexicon.Tier
    )] = []
    var englishRows: [(word: String, score: Double)] = []

    if let zhtwPath {
      let db = try openReadOnly(path: zhtwPath)
      defer { sqlite3_close(db) }
      let mainTables = tableNames(db: db, likePattern: "ZhuYin\\_tsi\\_%")
      let hiddenTables = tableNames(db: db, likePattern: "ZhuYin\\_hidden\\_tsi\\_%")
      guard !mainTables.isEmpty || !hiddenTables.isEmpty else {
        throw ConversionError.noUsableTables(path: zhtwPath)
      }
      let mainRaw = collectChinese(db: db, tables: mainTables, report: &report, isHidden: false)
      let hiddenRaw = collectChinese(db: db, tables: hiddenTables, report: &report, isHidden: true)
      zhuyinRows += normalizeChinese(mainRaw, tier: .main)
      zhuyinRows += normalizeChinese(hiddenRaw, tier: .hidden)
    }

    if let englishPath {
      let db = try openReadOnly(path: englishPath)
      defer { sqlite3_close(db) }
      let tables = tableNames(db: db, likePattern: "All\\_word\\_phrase\\_EN")
      guard !tables.isEmpty else { throw ConversionError.noUsableTables(path: englishPath) }
      let raw = collectEnglish(db: db, tables: tables, report: &report)
      englishRows = normalizeEnglish(raw)
    }

    try LMAssembly.LMExternalLexicon.Writer.write(
      to: outputPath,
      mode: mode,
      source: source,
      converterVersion: converterVersion,
      zhuyin: zhuyinRows,
      english: englishRows
    )
    return report
  }

  static let converterVersion = "AsusBaseLexiconConverter/1"

  /// 分數：以該層的總計數正規化後取對數，下限 -9.4（避開既有哨兵值）。
  static func normalizedScore(count: Int, total: Int) -> Double {
    guard total > 0 else { return -9.4 }
    let ratio = Double(max(count, 1)) / Double(total)
    return Swift.max(-9.4, log10(ratio))
  }

  // MARK: Private

  private static func openReadOnly(path: String) throws -> OpaquePointer {
    guard FileManager.default.isReadableFile(atPath: path) else {
      throw ConversionError.cannotOpenSource(path: path)
    }
    var pointer: OpaquePointer?
    let uri = URL(fileURLWithPath: path).absoluteString + "?immutable=1"
    guard sqlite3_open_v2(
      uri, &pointer, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil
    ) == SQLITE_OK, let pointer else {
      if let pointer { sqlite3_close(pointer) }
      throw ConversionError.cannotOpenSource(path: path)
    }
    return pointer
  }

  private static func tableNames(db: OpaquePointer, likePattern: String) -> [String] {
    var names: [String] = []
    var statement: OpaquePointer?
    let sql = "SELECT name FROM sqlite_master WHERE type='table' AND name LIKE ? ESCAPE '\\' ORDER BY name;"
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
      return []
    }
    defer { sqlite3_finalize(statement) }
    sqlite3_bind_text(statement, 1, likePattern, -1, transient)
    while sqlite3_step(statement) == SQLITE_ROW {
      guard let raw = sqlite3_column_text(statement, 0) else { continue }
      names.append(String(cString: raw))
    }
    return names
  }

  private static let transient = unsafeBitCast(-1 as Int, to: sqlite3_destructor_type.self)

  /// 印出一句警告到 standard error，指名是哪個資料表整片消失了。
  ///
  /// 這不算「列被規則駁回」（不計入 `mainSkipped`／`hiddenSkipped`／`englishSkipped`），
  /// 而是分片本身連查詢都起不了頭（例如欄位跟預期的 schema 對不上）。這種情況若靜悄悄地被
  /// `continue` 跳過，整片分片的詞條就會從我們產出、後續要簽入版控並隨附發行的詞庫檔裡
  /// 無聲無息地消失，沒有人會發現。
  private static func warnAboutUnreadableShard(table: String, kind: String) {
    let message = "AsusBaseLexicon: cannot query \(kind) table \"\(table)\"; this shard was skipped entirely.\n"
    FileHandle.standardError.write(Data(message.utf8))
  }

  /// 以雙引號包覆識別字，內部的雙引號以兩個雙引號逃逸。
  /// `AsusSmartInputDBKit` 內的同名函式是 internal，跨模組取用不到，故在此自備一份。
  private static func quote(_ identifier: String) -> String {
    "\"" + identifier.replacingOccurrences(of: "\"", with: "\"\"") + "\""
  }

  /// 收集中文原始列；`user_count` 一律忽略（那是原機器上的學習計數，屬 D3 範疇）。
  private static func collectChinese(
    db: OpaquePointer,
    tables: [String],
    report: inout ConversionReport,
    isHidden: Bool
  )
    -> [(readingKey: String, value: String, count: Int)] {
    var accepted: [String: (readingKey: String, value: String, count: Int)] = [:]
    var skipped = 0
    for table in tables {
      var statement: OpaquePointer?
      let sql = "SELECT tsi, bpmf, count FROM " + quote(table) + ";"
      guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
        warnAboutUnreadableShard(table: table, kind: "Chinese")
        continue
      }
      defer { sqlite3_finalize(statement) }
      while sqlite3_step(statement) == SQLITE_ROW {
        guard let rawPhrase = sqlite3_column_text(statement, 0),
              let rawReading = sqlite3_column_text(statement, 1) else {
          skipped += 1
          continue
        }
        let phrase = String(cString: rawPhrase)
        let reading = String(cString: rawReading)
        let count = Int(sqlite3_column_int64(statement, 2))
        guard let syllables = AsusSmartInputDBKit.AsusReading.splitSyllables(reading),
              syllables.count == phrase.count,
              syllables.allSatisfy(isPronounceableSyllable)
        else {
          skipped += 1
          continue
        }
        let readingKey = syllables.joined(separator: "-")
        let signature = readingKey + "\t" + phrase
        if let existing = accepted[signature], existing.count >= count { continue }
        accepted[signature] = (readingKey: readingKey, value: phrase, count: count)
      }
    }
    if isHidden {
      report.hiddenAccepted = accepted.count
      report.hiddenSkipped = skipped
    } else {
      report.mainAccepted = accepted.count
      report.mainSkipped = skipped
    }
    return Array(accepted.values)
  }

  /// `receiveKey(fromPhonabet:)` 一次只吃一個 Unicode scalar（見
  /// `Tekkon_SyllableComposer.swift:320`），故逐字元餵入後再判定。
  /// 不可用 `Tekkon.Composer(syllable, arrange:)`：該建構子走的是鍵盤按鍵語義而非注音符號。
  private static func isPronounceableSyllable(_ syllable: String) -> Bool {
    var composer = Tekkon.Composer(arrange: .ofDachen)
    syllable.unicodeScalars.forEach { _ = composer.receiveKey(fromPhonabet: $0) }
    return composer.isPronounceable
  }

  /// 正規化中文列的分數。
  ///
  /// 分母（`total`）刻意只加總「通過篩選、去重後倖存」的列數，而非來源資料表的原始總列數。
  /// 分數要表達的是「這個詞在我們產出的詞庫裡的相對頻率」；若改以篩選前的原始總數為分母，
  /// 每一筆倖存下來的分數都會被系統性地壓低，且壓低幅度取決於被捨棄的雜訊多寡——這與分數
  /// 本身要表達的意思無關，也會讓分數隨著篩選規則的嚴格程度飄移。
  private static func normalizeChinese(
    _ rows: [(readingKey: String, value: String, count: Int)],
    tier: LMAssembly.LMExternalLexicon.Tier
  )
    -> [(
      readingKey: String, value: String, score: Double,
      tier: LMAssembly.LMExternalLexicon.Tier
    )] {
    let total = rows.reduce(0) { $0 + Swift.max($1.count, 1) }
    return rows.map {
      (
        readingKey: $0.readingKey,
        value: $0.value,
        score: normalizedScore(count: $0.count, total: total),
        tier: tier
      )
    }
  }

  /// 只收全為 ASCII 字母的詞。
  private static func collectEnglish(
    db: OpaquePointer,
    tables: [String],
    report: inout ConversionReport
  )
    -> [(word: String, count: Int)] {
    var accepted: [String: Int] = [:]
    var skipped = 0
    for table in tables {
      var statement: OpaquePointer?
      let sql = "SELECT word, count FROM " + quote(table) + ";"
      guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
        warnAboutUnreadableShard(table: table, kind: "English")
        continue
      }
      defer { sqlite3_finalize(statement) }
      while sqlite3_step(statement) == SQLITE_ROW {
        guard let rawWord = sqlite3_column_text(statement, 0) else {
          skipped += 1
          continue
        }
        let word = String(cString: rawWord)
        let count = Int(sqlite3_column_int64(statement, 1))
        guard !word.isEmpty, word.allSatisfy({ $0.isASCII && $0.isLetter }) else {
          skipped += 1
          continue
        }
        accepted[word] = Swift.max(accepted[word] ?? 0, count)
      }
    }
    report.englishAccepted = accepted.count
    report.englishSkipped = skipped
    return accepted.map { (word: $0.key, count: $0.value) }
  }

  /// 正規化英文列的分數；分母的取捨理由同 `normalizeChinese`：只加總篩選、去重後倖存的列數，
  /// 不含被規則駁回的原始列。
  private static func normalizeEnglish(
    _ rows: [(word: String, count: Int)]
  )
    -> [(word: String, score: Double)] {
    let total = rows.reduce(0) { $0 + Swift.max($1.count, 1) }
    return rows.map {
      (word: $0.word, score: normalizedScore(count: $0.count, total: total))
    }
  }
}
