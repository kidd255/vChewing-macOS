// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import CSQLite3Lib
import Foundation
import LangModelAssembly
import Testing

@testable import AsusBaseLexiconKit

// MARK: - ASUS 基礎詞庫轉換器

@Suite(.serialized)
struct AsusBaseLexiconTests {
  /// 以 SQLite C API 建立仿 ASUS 基礎詞庫的分片來源檔。
  static func makeSource(named name: String, sql: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("AsusBase-\(name)-\(UUID().uuidString).db")
    var db: OpaquePointer?
    guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else {
      throw NSError(domain: "AsusBaseLexiconTests", code: 1)
    }
    defer { sqlite3_close(db) }
    var errorMessage: UnsafeMutablePointer<CChar>?
    guard sqlite3_exec(db, sql, nil, nil, &errorMessage) == SQLITE_OK else {
      let message = errorMessage.map { String(cString: $0) } ?? "unknown"
      sqlite3_free(errorMessage)
      throw NSError(domain: "AsusBaseLexiconTests", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
    }
    return url
  }

  static let zhtwSQL = """
  CREATE TABLE 'ZhuYin_tsi_sh' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL);
  CREATE TABLE 'ZhuYin_hidden_tsi_sh' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL);
  CREATE TABLE 'valid_zhuyin_spelling' (spelling TEXT NOT NULL);
  INSERT INTO 'ZhuYin_tsi_sh' (tsi, bpmf, count, user_count) VALUES ('樹果', 'ㄕㄨˋㄍㄨㄛˇ', 400, 7), ('數', 'ㄕㄨˋ', 100, 3);
  INSERT INTO 'ZhuYin_tsi_sh' (tsi, bpmf, count, user_count) VALUES ('壞資料', 'ㄕㄨˋ', 50, 0);
  INSERT INTO 'ZhuYin_hidden_tsi_sh' (tsi, bpmf, count, user_count) VALUES ('鶐', 'ㄕㄨˋ', 9, 0);
  INSERT INTO 'valid_zhuyin_spelling' (spelling) VALUES ('ㄕㄨˋ');
  """

  static let englishSQL = """
  CREATE TABLE 'All_word_phrase_EN' (word TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL);
  CREATE TABLE 'translation_a_EN' (word TEXT NOT NULL, phonetic TEXT, translation TEXT);
  INSERT INTO 'All_word_phrase_EN' (word, count, user_count) VALUES ('calquerific', 300, 5), ('not a word', 10, 0), ('Zeta9', 20, 0);
  """

  @Test
  func testConvert_LayersScoresAndKeyChains() throws {
    let zhtw = try Self.makeSource(named: "zhtw", sql: Self.zhtwSQL)
    let english = try Self.makeSource(named: "en", sql: Self.englishSQL)
    let output = FileManager.default.temporaryDirectory
      .appendingPathComponent("converted-\(UUID().uuidString).sqlite")
    defer { [zhtw, english, output].forEach { try? FileManager.default.removeItem(at: $0) } }

    let report = try AsusBaseLexicon.convert(
      zhtwPath: zhtw.path,
      englishPath: english.path,
      outputPath: output.path,
      mode: "imeModeCHT",
      source: "unit test"
    )
    #expect(report.mainAccepted == 2)   // 樹果、數
    #expect(report.mainSkipped == 1)    // 壞資料：音節數與字數不符
    #expect(report.hiddenAccepted == 1)
    #expect(report.englishAccepted == 1) // calquerific；含空白與數字者略過
    #expect(report.englishSkipped == 2)

    let lexicon = try #require(
      LMAssembly.LMExternalLexicon(path: output.path, expectedMode: "imeModeCHT")
    )
    #expect(lexicon.meta.mainCount == 2)
    #expect(lexicon.meta.hiddenCount == 1)
    #expect(lexicon.meta.englishCount == 1)
    let main = lexicon.unigrams(
      keyChain: "ㄕㄨˋ-ㄍㄨㄛˇ", keyArray: ["ㄕㄨˋ", "ㄍㄨㄛˇ"], tier: .main
    )
    #expect(main.map(\.current) == ["樹果"])
    let score = try #require(main.first?.probability)
    #expect(score > -9.4 && score < 0)
    #expect(lexicon.unigrams(keyChain: "ㄕㄨˋ", keyArray: ["ㄕㄨˋ"], tier: .hidden)
      .map(\.current) == ["鶐"])
  }

  @Test
  func testConvert_RejectsMissingSourceWithoutWritingOutput() throws {
    let output = FileManager.default.temporaryDirectory
      .appendingPathComponent("converted-\(UUID().uuidString).sqlite")
    defer { try? FileManager.default.removeItem(at: output) }
    #expect(throws: (any Error).self) {
      try AsusBaseLexicon.convert(
        zhtwPath: "/nonexistent/zhtw.db",
        englishPath: nil,
        outputPath: output.path,
        mode: "imeModeCHT",
        source: "unit test"
      )
    }
    #expect(!FileManager.default.fileExists(atPath: output.path))
  }

  @Test
  func testConvert_LeavesNoWALSidecars() throws {
    let zhtw = try Self.makeSource(named: "zhtw2", sql: Self.zhtwSQL)
    let output = FileManager.default.temporaryDirectory
      .appendingPathComponent("converted-\(UUID().uuidString).sqlite")
    defer { [zhtw, output].forEach { try? FileManager.default.removeItem(at: $0) } }
    _ = try AsusBaseLexicon.convert(
      zhtwPath: zhtw.path, englishPath: nil, outputPath: output.path,
      mode: "imeModeCHT", source: "unit test"
    )
    for suffix in ["-wal", "-shm"] {
      #expect(!FileManager.default.fileExists(atPath: output.path + suffix))
    }
  }

  /// 分數的分母應只加總「通過篩選、去重後倖存」的列數，不含被駁回的原始列。
  /// 若分母誤用篩選前的原始總數（100+300+9999=10399），算出的分數會明顯偏離這裡驗證的值。
  @Test
  func testConvert_ScoreDenominatorExcludesSkippedRows() throws {
    let sql = """
    CREATE TABLE 'ZhuYin_tsi_denom' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL);
    INSERT INTO 'ZhuYin_tsi_denom' (tsi, bpmf, count, user_count) VALUES
      ('樹果', 'ㄕㄨˋㄍㄨㄛˇ', 100, 0),
      ('數', 'ㄕㄨˋ', 300, 0),
      ('壞資料', 'ㄕㄨˋ', 9999, 0);
    """
    let zhtw = try Self.makeSource(named: "denom", sql: sql)
    let output = FileManager.default.temporaryDirectory
      .appendingPathComponent("converted-\(UUID().uuidString).sqlite")
    defer { [zhtw, output].forEach { try? FileManager.default.removeItem(at: $0) } }

    let report = try AsusBaseLexicon.convert(
      zhtwPath: zhtw.path, englishPath: nil, outputPath: output.path,
      mode: "imeModeCHT", source: "unit test"
    )
    #expect(report.mainAccepted == 2)
    #expect(report.mainSkipped == 1) // 壞資料：音節數與字數不符，不應計入分母

    let lexicon = try #require(
      LMAssembly.LMExternalLexicon(path: output.path, expectedMode: "imeModeCHT")
    )
    let score = try #require(
      lexicon.unigrams(keyChain: "ㄕㄨˋ-ㄍㄨㄛˇ", keyArray: ["ㄕㄨˋ", "ㄍㄨㄛˇ"], tier: .main)
        .first?.probability
    )
    // 分母僅為倖存兩列之和（100 + 300 = 400），而非含被駁回列的原始總數。
    let expected = log10(100.0 / 400.0)
    #expect(abs(score - expected) < 1e-9)
  }

  /// 去重時應保留較高的 `count`；正、反兩層（中文、英文）都要覆蓋到。
  /// 若比較條件被反轉（保留較低者），這裡驗證的分數會對應到錯誤的較低計數，因而失敗。
  @Test
  func testConvert_DeduplicatesKeepingHigherCountOnBothSides() throws {
    let zhtwSQL = """
    CREATE TABLE 'ZhuYin_tsi_dup' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL);
    INSERT INTO 'ZhuYin_tsi_dup' (tsi, bpmf, count, user_count) VALUES
      ('數', 'ㄕㄨˋ', 50, 0),
      ('數', 'ㄕㄨˋ', 300, 0),
      ('樹果', 'ㄕㄨˋㄍㄨㄛˇ', 100, 0);
    """
    let englishSQL = """
    CREATE TABLE 'All_word_phrase_EN' (word TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL);
    INSERT INTO 'All_word_phrase_EN' (word, count, user_count) VALUES
      ('cat', 20, 0), ('cat', 400, 0), ('dog', 100, 0);
    """
    let zhtw = try Self.makeSource(named: "dup-zh", sql: zhtwSQL)
    let english = try Self.makeSource(named: "dup-en", sql: englishSQL)
    let output = FileManager.default.temporaryDirectory
      .appendingPathComponent("converted-\(UUID().uuidString).sqlite")
    defer { [zhtw, english, output].forEach { try? FileManager.default.removeItem(at: $0) } }

    let report = try AsusBaseLexicon.convert(
      zhtwPath: zhtw.path, englishPath: english.path, outputPath: output.path,
      mode: "imeModeCHT", source: "unit test"
    )
    #expect(report.mainAccepted == 2) // 數（去重後只留一筆）、樹果
    #expect(report.englishAccepted == 2) // cat（去重後只留一筆）、dog

    let lexicon = try #require(
      LMAssembly.LMExternalLexicon(path: output.path, expectedMode: "imeModeCHT")
    )
    let chineseScore = try #require(
      lexicon.unigrams(keyChain: "ㄕㄨˋ", keyArray: ["ㄕㄨˋ"], tier: .main).first?.probability
    )
    // 分母為 300（保留的較高計數）+ 100 = 400；若誤留 50，分母會是 150。
    #expect(abs(chineseScore - log10(300.0 / 400.0)) < 1e-9)

    let englishScore = try #require(lexicon.englishEntry(exactly: "cat")?.score)
    // 分母為 400（保留的較高計數）+ 100 = 500；若誤留 20，分母會是 120。
    #expect(abs(englishScore - log10(400.0 / 500.0)) < 1e-9)
  }

  /// `hiddenSkipped` 是六個報告欄位之一，先前的測試從未驗證過它；這裡用一筆音節數與字數
  /// 不符的隱藏層列，直接命中同一條駁回規則（只是落在隱藏層而非主層）。
  @Test
  func testConvert_ReportsHiddenSkippedRows() throws {
    let sql = """
    CREATE TABLE 'ZhuYin_hidden_tsi_x' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL);
    INSERT INTO 'ZhuYin_hidden_tsi_x' (tsi, bpmf, count, user_count) VALUES
      ('鶐', 'ㄕㄨˋ', 9, 0),
      ('壞資料', 'ㄕㄨˋ', 5, 0);
    """
    let zhtw = try Self.makeSource(named: "hidden-skip", sql: sql)
    let output = FileManager.default.temporaryDirectory
      .appendingPathComponent("converted-\(UUID().uuidString).sqlite")
    defer { [zhtw, output].forEach { try? FileManager.default.removeItem(at: $0) } }

    let report = try AsusBaseLexicon.convert(
      zhtwPath: zhtw.path, englishPath: nil, outputPath: output.path,
      mode: "imeModeCHT", source: "unit test"
    )
    #expect(report.hiddenAccepted == 1) // 鶐
    #expect(report.hiddenSkipped == 1) // 壞資料：音節數與字數不符
  }

  /// 來源檔存在，但沒有任何一張表符合三種辨識樣式時，應丟出 `noUsableTables`，且不寫出檔案。
  @Test
  func testConvert_ThrowsNoUsableTablesForUnrecognizedSchema() throws {
    let sql = """
    CREATE TABLE 'unrelated_table' (foo TEXT NOT NULL);
    INSERT INTO 'unrelated_table' (foo) VALUES ('x');
    """
    let zhtw = try Self.makeSource(named: "unrelated", sql: sql)
    let output = FileManager.default.temporaryDirectory
      .appendingPathComponent("converted-\(UUID().uuidString).sqlite")
    defer { [zhtw, output].forEach { try? FileManager.default.removeItem(at: $0) } }

    do {
      _ = try AsusBaseLexicon.convert(
        zhtwPath: zhtw.path, englishPath: nil, outputPath: output.path,
        mode: "imeModeCHT", source: "unit test"
      )
      Issue.record("Expected AsusBaseLexicon.ConversionError.noUsableTables to be thrown.")
    } catch let error as AsusBaseLexicon.ConversionError {
      #expect(error == .noUsableTables(path: zhtw.path))
    } catch {
      Issue.record("Unexpected error type: \(error)")
    }
    #expect(!FileManager.default.fileExists(atPath: output.path))
  }

  /// `Writer.write` 只在最後呼叫一次；中文那半即便完全成功，英文那半若失敗，也不該留下
  /// 只含中文內容的半成品檔案。這裡明確覆蓋「中文成功、英文失敗」的次序，確保未來若有人
  /// 把寫檔改成「每個來源各寫一次」，這個測試會先炸掉。
  @Test
  func testConvert_EnglishFailureAfterValidChineseLeavesNoPartialOutput() throws {
    let zhtw = try Self.makeSource(named: "partial-zh", sql: Self.zhtwSQL)
    let output = FileManager.default.temporaryDirectory
      .appendingPathComponent("converted-\(UUID().uuidString).sqlite")
    defer { [zhtw, output].forEach { try? FileManager.default.removeItem(at: $0) } }

    #expect(throws: (any Error).self) {
      try AsusBaseLexicon.convert(
        zhtwPath: zhtw.path,
        englishPath: "/nonexistent/english.db",
        outputPath: output.path,
        mode: "imeModeCHT",
        source: "unit test"
      )
    }
    #expect(!FileManager.default.fileExists(atPath: output.path))
  }

  /// 分片本身連查詢都起不了頭（欄位跟預期 schema 對不上）時，不該讓整個轉換當掉，也不該
  /// 被算進 `mainSkipped`（那是「列被規則駁回」的計數，分片消失是另一回事，改以 stderr 警告
  /// 呈現，見 `warnAboutUnreadableShard`）。這裡讓正常分片 `ZhuYin_tsi_ok` 與壞掉的分片
  /// `ZhuYin_tsi_broken` 同時存在，確認前者不受後者影響。
  @Test
  func testConvert_MalformedShardIsSkippedWithoutMiscounting() throws {
    let sql = """
    CREATE TABLE 'ZhuYin_tsi_broken' (nope TEXT NOT NULL);
    CREATE TABLE 'ZhuYin_tsi_ok' (tsi TEXT NOT NULL, bpmf TEXT NOT NULL, count INTEGER NOT NULL, user_count INTEGER NOT NULL);
    INSERT INTO 'ZhuYin_tsi_broken' (nope) VALUES ('x');
    INSERT INTO 'ZhuYin_tsi_ok' (tsi, bpmf, count, user_count) VALUES ('數', 'ㄕㄨˋ', 10, 0);
    """
    let zhtw = try Self.makeSource(named: "broken-shard", sql: sql)
    let output = FileManager.default.temporaryDirectory
      .appendingPathComponent("converted-\(UUID().uuidString).sqlite")
    defer { [zhtw, output].forEach { try? FileManager.default.removeItem(at: $0) } }

    let report = try AsusBaseLexicon.convert(
      zhtwPath: zhtw.path, englishPath: nil, outputPath: output.path,
      mode: "imeModeCHT", source: "unit test"
    )
    #expect(report.mainAccepted == 1) // 數：來自完好的分片
    #expect(report.mainSkipped == 0) // 壞掉的分片不計入「列被駁回」的計數
  }
}
