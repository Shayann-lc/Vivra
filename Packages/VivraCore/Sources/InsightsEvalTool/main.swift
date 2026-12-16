// Writes docs/INSIGHTS_EVAL.md: the insights before and after Phase 9 from
// the same data, each scored against the bar (PLAN Phase 9, done when 2).
//
//   swift run --package-path Packages/VivraCore vivra-insights-eval [path]
//
// The path defaults to docs/INSIGHTS_EVAL.md, relative to where it's run.

import Foundation
import NarrativeEvals

let arguments = CommandLine.arguments.dropFirst()
let path = arguments.first ?? "docs/INSIGHTS_EVAL.md"
do {
    try Data(InsightsEval.markdown().utf8).write(to: URL(fileURLWithPath: path))
    FileHandle.standardOutput.write(Data("Wrote \(path)\n".utf8))
} catch {
    FileHandle.standardError.write(Data("Couldn't write \(path): \(error.localizedDescription)\n".utf8))
    exit(1)
}
