// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

import Foundation
import Testing

// MARK: - LMGlobalStateExclusiveTrait

/// 讓所有觸碰 `LMAssembly.LMInstantiator` 程序層級靜態狀態的測試彼此互斥。
///
/// `factoryTrie`、`lmEnglishWords`、`lmCassette`、`lmPlainBopomofo`、學習資料庫連線、
/// `asyncLoadingUserData` 等皆為刻意設計成跨 LMI 副本共用的靜態狀態（生產環境內只有
/// 一份原廠辭典）。Swift Testing 預設會平行排程不同 suite 的測試；`.serialized` 只保證
/// 同一 suite 內的測試依序執行，無法阻止 A suite 的測試插進 B suite 的 `init()` 與測試
/// 本體之間（兩者各自是一次 MainActor hop，中間存在暫停點）。這曾造成
/// `LMAutoCompletionTests` 在純 `swift test`（未加 `--no-parallel`）下間歇失敗：
/// 其 `init()` 剛載入英文詞頻表，就被另一個 suite 的 `disconnectEnglishWordsData()` 清空。
///
/// 本 trait 透過 `TestScoping` 在每個測試案例（含其 suite 的 `init()`）外圍持有一把
/// 程序層級的非同步鎖，使掛上此 trait 的所有 suite 一次只跑一個測試。未掛上此 trait 的
/// suite（POM、LMCoreEX、LMCassette 等只用區域實例的測試）不受影響、照常平行。
///
/// 使用方式：`@Suite(.serialized, .exclusiveLMGlobalState)`。
/// 只要測試會呼叫 `connectToTestFactoryDictionary` / `disconnectFactoryDictionary`、
/// `loadEnglishWordsData` / `disconnectEnglishWordsData`、`useInMemoryLearningDatabase` /
/// `closeLearningDatabase`、`loadCassetteData`、或改動 `asyncLoadingUserData`，
/// 就必須掛上此 trait。
nonisolated struct LMGlobalStateExclusiveTrait: SuiteTrait, TestTrait, TestScoping {
  // MARK: Internal

  /// 套用到 suite 時遞迴套用至其下所有測試函式，
  /// `provideScope` 才會以個別測試案例為單位被呼叫。
  var isRecursive: Bool { true }

  func provideScope(
    for test: Test,
    testCase: Test.Case?,
    performing function: @Sendable () async throws -> Void
  ) async throws {
    // suite 層級與測試函式層級（testCase == nil）不上鎖：這兩層 scope 會包住其下所有
    // 測試案例的 scope，若在此持鎖會與案例層級的上鎖形成巢狀而死結。
    // 案例層級的 scope 已涵蓋 suite 的 `init()` 與測試本體，逐一上鎖即足夠。
    guard testCase != nil else {
      try await function()
      return
    }
    await Self.gate.acquire()
    defer { Self.gate.release() }
    try await function()
  }

  // MARK: Private

  private static let gate = AsyncGate()
}

extension Trait where Self == LMGlobalStateExclusiveTrait {
  /// 此 suite 會觸碰 `LMInstantiator` 的程序層級靜態狀態，須與其他同類 suite 互斥執行。
  static var exclusiveLMGlobalState: LMGlobalStateExclusiveTrait { .init() }
}

// MARK: - AsyncGate

/// 可跨暫停點持有的非同步互斥鎖（先到先得）。
/// 內部狀態以 `NSLock` 保護；等待者以 continuation 排隊。
/// `release()` 為同步呼叫，方便在 `defer` 內使用。
nonisolated private final class AsyncGate: @unchecked Sendable {
  // MARK: Internal

  func acquire() async {
    await withCheckedContinuation { continuation in
      enqueue(continuation)
    }
  }

  func release() {
    lock.lock()
    guard !waiters.isEmpty else {
      isHeld = false
      lock.unlock()
      return
    }
    let next = waiters.removeFirst()
    lock.unlock()
    next.resume()
  }

  // MARK: Private

  private let lock = NSLock()
  private var isHeld = false
  private var waiters: [CheckedContinuation<Void, Never>] = []

  /// 同步函式：`NSLock` 不得在 async context 內直接使用，故將上鎖邏輯集中於此。
  private func enqueue(_ continuation: CheckedContinuation<Void, Never>) {
    lock.lock()
    guard isHeld else {
      isHeld = true
      lock.unlock()
      continuation.resume()
      return
    }
    waiters.append(continuation)
    lock.unlock()
  }
}
