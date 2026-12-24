// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import AsusSmartInputDBKit
import Foundation

// MARK: - 匯入 ASUS 智慧輸入法學習資料（D3 中文、D4 英文、D5 中英解讀偏好）

extension LMMgr {
  // MARK: Public

  /// 匯入結果。各欄位對應規格第 6 節的分流。
  public struct AsusImportReport: Equatable {
    public init() {}

    public var filesProcessed = 0
    public var filesRejected = 0
    /// 實際新增或提高次數、寫進中文長期選字學習的筆數（重複匯入時為 0）。
    public var chineseToLearning = 0
    public var chineseToPhrases = 0
    public var chineseAlreadyDefault = 0
    public var chineseInvalidReading = 0
    public var chineseSingleCharSkipped = 0
    public var shortcutsImported = 0
    public var shortcutsSkipped = 0
    public var englishMerged = 0
    public var englishSkipped = 0
    public var englishCustomizedImported = 0
    public var englishCustomizedSkipped = 0
    public var preferencesMerged = 0
    public var preferencesSkipped = 0
    /// 片語（中文、shortcut、英文自訂）已存在於片語檔或本批次而未重寫的筆數。
    public var phrasesAlreadyPresent = 0
    /// 子專案 A 的學習資料庫未開啟：D4／D5 全數略過。
    public var learningDatabaseUnavailable = false
    /// 英文詞彙偵測功能關閉：D4／D5 全數略過。
    public var englishFeatureDisabled = false
    public var rejectedFileMessages: [String] = []

    /// 以 i18n 鍵組成的多行摘要（翻譯需在 VanguardLexicon 模板倉庫補上）。
    public var summaryText: String {
      var lines: [String] = []
      lines.append(String(
        format: "i18n:settings.importFromAsusSmartInput.report.files:%@%@".i18n,
        filesProcessed.description, filesRejected.description
      ))
      lines.append(String(
        format: "i18n:settings.importFromAsusSmartInput.report.chinese:%@%@%@%@%@".i18n,
        chineseToLearning.description, chineseToPhrases.description, chineseAlreadyDefault.description,
        chineseInvalidReading.description, chineseSingleCharSkipped.description
      ))
      lines.append(String(
        format: "i18n:settings.importFromAsusSmartInput.report.shortcuts:%@%@".i18n,
        shortcutsImported.description, shortcutsSkipped.description
      ))
      lines.append(String(
        format: "i18n:settings.importFromAsusSmartInput.report.english:%@%@%@%@".i18n,
        englishMerged.description, englishSkipped.description,
        englishCustomizedImported.description, englishCustomizedSkipped.description
      ))
      lines.append(String(
        format: "i18n:settings.importFromAsusSmartInput.report.preferences:%@%@".i18n,
        preferencesMerged.description, preferencesSkipped.description
      ))
      if phrasesAlreadyPresent > 0 {
        lines.append(String(
          format: "i18n:settings.importFromAsusSmartInput.report.phrasesAlreadyPresent:%@".i18n,
          phrasesAlreadyPresent.description
        ))
      }
      if learningDatabaseUnavailable {
        lines.append("i18n:settings.importFromAsusSmartInput.report.learningDBUnavailable".i18n)
      }
      if englishFeatureDisabled {
        lines.append("i18n:settings.importFromAsusSmartInput.report.englishFeatureDisabled".i18n)
      }
      if chineseToLearning > 0 {
        lines.append("i18n:settings.importFromAsusSmartInput.report.learningNote".i18n)
      }
      lines.append(contentsOf: rejectedFileMessages)
      return lines.joined(separator: "\n")
    }
  }

  /// 匯入一或多個已解密的 ASUS 智慧輸入法使用者資料庫。
  ///
  /// 每個檔案依表名判別種類；單檔錯誤記入報告後繼續。中文條目先逐檔併入批次（同 (詞, 讀音) 取最大
  /// `user_count`），全部檔案處理完後才一次分流，讓分屬不同檔案的同讀音預設詞與同音詞也能配對；
  /// 接著一次寫入片語檔、重載使用者片語、寫入中文長期選字學習。中文的逐條計數因此以跨檔案合併後的
  /// 相異條目為單位。
  /// - Throws: `urls` 為空 → `OtherIMEDataImportError.dataExtractionFailureMsg`；
  ///   片語檔寫入失敗 → `OtherIMEDataImportError.lexiconWritingFailure`。
  public static func importAsusSmartInputData(urls: [URL]) throws -> AsusImportReport {
    guard !urls.isEmpty else {
      throw OtherIMEDataImportError.dataExtractionFailureMsg("No database files were given.")
    }
    var report = AsusImportReport()
    var batch = AsusImportBatch()
    let langModel = Shared.InputMode.imeModeCHT.langModel
    report.learningDatabaseUnavailable = !LMAssembly.LMInstantiator.isLearningDatabaseOpen
    report.englishFeatureDisabled = !langModel.config.isEnglishWordsEnabled
    try shared.performSyncTaskBypassingCassetteMode {
      for url in urls {
        // 使用者透過檔案選取面板給的 URL 是 security-scoped 的；命令列路徑則回傳 false，無副作用。
        let securityScopedAccessStarted = url.startAccessingSecurityScopedResource()
        defer {
          if securityScopedAccessStarted {
            url.stopAccessingSecurityScopedResource()
          }
        }
        do {
          guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw AsusSmartInputDBKit.DatabaseError.openFailed(message: "File not readable: \(url.path)")
          }
          let database = try AsusSmartInputDBKit.AsusLearningDatabase(path: url.path)
          switch database.kind {
          case .zhuyin:
            try processChineseEntries(in: database, batch: &batch)
            try processShortcuts(in: database, report: &report, batch: &batch)
          case .english:
            try processEnglish(in: database, langModel: langModel, report: &report, batch: &batch)
          case .mix:
            try processRollback(in: database, langModel: langModel, report: &report)
          }
          report.filesProcessed += 1
        } catch {
          report.filesRejected += 1
          report.rejectedFileMessages.append("\(url.lastPathComponent): \(describeImportError(error))")
        }
      }
      // 所有檔案的中文條目都已併入批次，現在才一次分流（跨檔案配對預設詞與同音詞）。
      routeChineseEntries(langModel: langModel, report: &report, batch: &batch)
      try finalizeImport(batch: batch, report: &report, langModel: langModel)
    }
    return report
  }

  // MARK: Internal

  enum PhraseCollectResult {
    case added
    case alreadyPresent
    case invalid
  }

  /// 一次匯入期間累積的待寫入內容。
  struct AsusImportBatch {
    /// 中文條目的合併鍵：詞與 ASUS 原始讀音（尚未切分音節）。
    struct ChineseEntryKey: Hashable {
      let phrase: String
      let rawReading: String
    }

    var phrasesCHT: [UserPhraseInsertable] = []
    var phrasesCHS: [UserPhraseInsertable] = []
    var pendingChineseLearning: [LMAssembly.LMInstantiator.ChinesePhraseUsageImport] = []
    /// 所有 zhuyin 資料庫的中文條目，同 (詞, 原始讀音) 取最大 `user_count`；
    /// 全部檔案處理完後由 `routeChineseEntries` 一次分流。
    var chineseUserCounts: [ChineseEntryKey: Int] = [:]

    private var seenDescriptions: Set<String> = []

    /// 收集一筆 CHT 片語及其跨轉 CHS 片語；片語檔已有或本批次已有者不重複。
    mutating func collectPhrase(_ phraseCHT: UserPhraseInsertable) -> PhraseCollectResult {
      guard phraseCHT.isValid else { return .invalid }
      guard !phraseCHT.isDuplicated, seenDescriptions.insert(phraseCHT.description).inserted else {
        return .alreadyPresent
      }
      phrasesCHT.append(phraseCHT)
      let phraseCHS = phraseCHT.crossConverted
      if phraseCHS.isValid, !phraseCHS.isDuplicated {
        phrasesCHS.append(phraseCHS)
      }
      return .added
    }
  }

  /// 英文 key 正規形式：非空、全小寫 ASCII 字母。
  static func isEligibleEnglishKey(_ key: String) -> Bool {
    !key.isEmpty && key.unicodeScalars.allSatisfy { (97 ... 122).contains($0.value) }
  }

  /// D5 的 `prefstring` 只含 ASCII 字母、數字、空白 → 視為英文解讀；否則為注音解讀。
  static func isEnglishInterpretation(_ text: String) -> Bool {
    !text.isEmpty && text.unicodeScalars.allSatisfy { scalar in
      scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == " ")
    }
  }

  /// D3 `shortcut`：key 小寫後符合英文 key 規則且片語不含空白者成為英文 key 使用者片語。
  static func processShortcuts(
    in database: AsusSmartInputDBKit.AsusLearningDatabase,
    report: inout AsusImportReport,
    batch: inout AsusImportBatch
  ) throws {
    for shortcut in try database.fetchShortcuts() {
      let key = shortcut.keys.lowercased()
      guard isEligibleEnglishKey(key), !shortcut.phrase.isEmpty,
            !shortcut.phrase.contains(where: \.isWhitespace) else {
        report.shortcutsSkipped += 1
        continue
      }
      switch batch.collectPhrase(.init(keyArray: [key], value: shortcut.phrase, inputMode: .imeModeCHT)) {
      case .added: report.shortcutsImported += 1
      case .alreadyPresent: report.phrasesAlreadyPresent += 1
      case .invalid: report.shortcutsSkipped += 1
      }
    }
  }

  /// D4：全域與逐程式表以 word 合併取最大 `user_count` 進學習資料庫；`user_customized_EN` 成為英文 key 片語。
  static func processEnglish(
    in database: AsusSmartInputDBKit.AsusLearningDatabase,
    langModel: LMAssembly.LMInstantiator,
    report: inout AsusImportReport,
    batch: inout AsusImportBatch
  ) throws {
    var maxCountByWord: [String: Int] = [:]
    var customizedWords: [String] = []
    for entry in try database.fetchEnglishEntries() {
      if entry.source == .userCustomized {
        customizedWords.append(entry.word)
        continue
      }
      maxCountByWord[entry.word] = Swift.max(maxCountByWord[entry.word] ?? 0, entry.userCount)
    }
    var rows: [LMAssembly.LMInstantiator.LearnedEnglishWordImport] = []
    for (word, count) in maxCountByWord.sorted(by: { $0.key < $1.key }) {
      guard isEligibleEnglishKey(word) else {
        report.englishSkipped += 1
        continue
      }
      rows.append(.init(word: word, typedForm: word, userCount: Swift.max(count, 1)))
    }
    if report.learningDatabaseUnavailable || report.englishFeatureDisabled {
      report.englishSkipped += rows.count
    } else {
      let imported = langModel.importLearnedEnglishWords(rows)
      report.englishMerged += imported
      report.englishSkipped += rows.count - imported
    }
    for word in customizedWords {
      let key = word.lowercased()
      guard isEligibleEnglishKey(key), !word.contains(where: \.isWhitespace) else {
        report.englishCustomizedSkipped += 1
        continue
      }
      switch batch.collectPhrase(.init(keyArray: [key], value: word, inputMode: .imeModeCHT)) {
      case .added: report.englishCustomizedImported += 1
      case .alreadyPresent: report.phrasesAlreadyPresent += 1
      case .invalid: report.englishCustomizedSkipped += 1
      }
    }
  }

  /// D5：以（keyseq 小寫, context）合併取最大 count，解讀依 `prefstring` 判為 english／phonetic。
  static func processRollback(
    in database: AsusSmartInputDBKit.AsusLearningDatabase,
    langModel: LMAssembly.LMInstantiator,
    report: inout AsusImportReport
  ) throws {
    struct PreferenceKey: Hashable {
      let keyseq: String
      let context: String
    }
    var best: [PreferenceKey: (interpretation: String, count: Int)] = [:]
    var emptyKeySequences = 0
    for entry in try database.fetchRollbackEntries() {
      let keyseq = entry.keySequence.lowercased()
      guard !keyseq.isEmpty else {
        emptyKeySequences += 1
        continue
      }
      let key = PreferenceKey(keyseq: keyseq, context: entry.context)
      let count = Swift.max(entry.count, 1)
      if let existing = best[key], existing.count >= count { continue }
      best[key] = (entry.interpretation, count)
    }
    let rows = best
      .sorted { ($0.key.keyseq, $0.key.context) < ($1.key.keyseq, $1.key.context) }
      .map { key, value in
        LMAssembly.LMInstantiator.InterpretationPreferenceImport(
          keyseq: key.keyseq,
          context: key.context,
          prefersEnglish: isEnglishInterpretation(value.interpretation),
          count: value.count
        )
      }
    report.preferencesSkipped += emptyKeySequences
    if report.learningDatabaseUnavailable || report.englishFeatureDisabled {
      report.preferencesSkipped += rows.count
    } else {
      let imported = langModel.importInterpretationPreferences(rows)
      report.preferencesMerged += imported
      report.preferencesSkipped += rows.count - imported
    }
  }

  /// 寫入片語檔並重載、寫入中文長期選字學習。
  ///
  /// 這裡僅重載使用者片語檔（`.thePhrases`），因為本次匯入只異動了片語檔；
  /// 若改用不帶 `type` 參數的全量重載，會連同兩種模式的 POM 一併從磁碟重新讀入，
  /// 進而遺失最多兩秒內、尚未存檔的選字記憶（in-session perceptions）。
  static func finalizeImport(
    batch: AsusImportBatch,
    report: inout AsusImportReport,
    langModel: LMAssembly.LMInstantiator
  ) throws {
    if !batch.phrasesCHT.isEmpty || !batch.phrasesCHS.isEmpty {
      Shared.InputMode.validCases.forEach { _ = chkUserLMFilesExist($0) }
      guard batchImportUserPhrasePairs(allPhrasesCHT: batch.phrasesCHT, allPhrasesCHS: batch.phrasesCHS) else {
        throw OtherIMEDataImportError.lexiconWritingFailure
      }
      loadUserPhrasesData(type: .thePhrases, async: false)
      Broadcaster.shared.postEventForReloadingPhraseEditor()
    }
    guard !batch.pendingChineseLearning.isEmpty else { return }
    report.chineseToLearning = langModel.importChinesePhraseUsages(batch.pendingChineseLearning)
  }

  // MARK: Private

  private static func describeImportError(_ error: Error) -> String {
    switch error as? AsusSmartInputDBKit.DatabaseError {
    case .notAnAsusDatabase?:
      return "i18n:settings.importFromAsusSmartInput.error.notAsus".i18n
    case let .openFailed(message)?:
      return "i18n:settings.importFromAsusSmartInput.error.openFailed".i18n + " " + message
    case let .queryFailed(message)?:
      return "i18n:settings.importFromAsusSmartInput.error.queryFailed".i18n + " " + message
    case nil:
      return error.localizedDescription
    }
  }
}
