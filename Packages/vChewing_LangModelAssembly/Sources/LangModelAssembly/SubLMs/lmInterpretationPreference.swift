// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation

// MARK: - LMAssembly.InterpretationPreferenceStore

extension LMAssembly {
  /// 「中／英解讀偏好」記憶（注音／英文混合輸入模式）。
  ///
  /// 使用者在候選窗手動互換某段字母序列的解讀（英文原文 ↔ 注音重解讀）後，
  /// 本模組記住該偏好；同一字母序列的下一次輸入即直接以偏好解讀呈現。
  /// key 為字母序列的全小寫形式。記錄以先進先出方式修剪（上限 256），
  /// 並可持久化為 JSON 檔案（`dataURL` 為 nil 時僅存於記憶體）。
  final class InterpretationPreferenceStore {
    // MARK: Lifecycle

    init(dataURL: URL? = nil) {
      self.dataURL = dataURL
      load()
    }

    // MARK: Internal

    struct Entry: Codable {
      var prefersEnglish: Bool
      var timestamp: Double
    }

    struct Payload: Codable {
      var entries: [String: Entry] = [:]
      var keyOrder: [String] = []
    }

    static let capacity = 256

    let dataURL: URL?

    func memorize(lettersKey: String, prefersEnglish: Bool, timestamp: Double) {
      guard !lettersKey.isEmpty else { return }
      if payload.entries[lettersKey] == nil {
        payload.keyOrder.append(lettersKey)
        while payload.keyOrder.count > Self.capacity {
          let evictedKey = payload.keyOrder.removeFirst()
          payload.entries.removeValue(forKey: evictedKey)
        }
      }
      payload.entries[lettersKey] = .init(prefersEnglish: prefersEnglish, timestamp: timestamp)
      save()
    }

    func fetch(lettersKey: String) -> Bool? {
      payload.entries[lettersKey]?.prefersEnglish
    }

    func clear() {
      payload = .init()
      save()
    }

    // MARK: Private

    private var payload: Payload = .init()

    private func load() {
      guard let dataURL else { return }
      LMAssembly.withFileHandleQueueSync {
        guard let rawData = try? Data(contentsOf: dataURL),
              let decoded = try? JSONDecoder().decode(Payload.self, from: rawData)
        else { return }
        self.payload = decoded
      }
    }

    private func save() {
      guard let dataURL else { return }
      let payloadToSave = payload
      LMAssembly.withFileHandleQueueSync {
        guard let encoded = try? JSONEncoder().encode(payloadToSave) else { return }
        try? encoded.write(to: dataURL, options: .atomic)
      }
    }
  }
}

// MARK: - LMInstantiator 對外 facade

extension LMAssembly.LMInstantiator {
  /// 記住使用者對給定字母序列的解讀偏好（候選窗手動互換時呼叫）。
  public func memorizeInterpretationPreference(lettersKey: String, prefersEnglish: Bool) {
    interpretationPreferences.memorize(
      lettersKey: lettersKey.lowercased(),
      prefersEnglish: prefersEnglish,
      timestamp: Date().timeIntervalSince1970
    )
  }

  /// 查詢使用者對給定字母序列的解讀偏好。
  /// 查無記錄、或英文詞頻功能未啟用時回傳 nil（維持既有行為）。
  public func fetchInterpretationPreference(lettersKey: String) -> Bool? {
    guard config.isEnglishWordsEnabled else { return nil }
    return interpretationPreferences.fetch(lettersKey: lettersKey.lowercased())
  }

  /// 清除所有解讀偏好記錄（主要供單元測試與使用者資料重置使用）。
  public func clearInterpretationPreferences() {
    interpretationPreferences.clear()
  }
}
