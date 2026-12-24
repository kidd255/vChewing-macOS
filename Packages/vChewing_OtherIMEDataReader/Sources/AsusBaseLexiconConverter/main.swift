// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import AsusBaseLexiconKit
import Foundation

/// 一次性命令列工具。詳見 docs/superpowers/specs/2026-09-20-external-lexicon-design.md §8。
func parseArgument(_ name: String) -> String? {
  let arguments = CommandLine.arguments
  guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else {
    return nil
  }
  return arguments[index + 1]
}

guard let outputPath = parseArgument("--output") else {
  print("""
  usage: AsusBaseLexiconConverter --output <path> [--zhtw <path>] [--english <path>] \
  [--mode imeModeCHT] [--source "<text>"]
  """)
  exit(2)
}

do {
  let report = try AsusBaseLexicon.convert(
    zhtwPath: parseArgument("--zhtw"),
    englishPath: parseArgument("--english"),
    outputPath: outputPath,
    mode: parseArgument("--mode") ?? "imeModeCHT",
    source: parseArgument("--source") ?? "unspecified"
  )
  print("main:    accepted \(report.mainAccepted), skipped \(report.mainSkipped)")
  print("hidden:  accepted \(report.hiddenAccepted), skipped \(report.hiddenSkipped)")
  print("english: accepted \(report.englishAccepted), skipped \(report.englishSkipped)")
  print("output:  \(outputPath)")
} catch {
  print("conversion failed: \(error)")
  exit(1)
}
