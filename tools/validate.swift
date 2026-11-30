import Foundation
import WebKit

// Real WebKit compilation, on macOS. This is deliberately not a Python regex
// approximation. Safari's extension enable/reload is a separate manual test.
let paths = Array(CommandLine.arguments.dropFirst())
if paths.isEmpty {
    fputs("Usage: xcrun swift tools/validate.swift rules.json [...]\n", stderr)
    exit(2)
}
let root = FileManager.default.temporaryDirectory.appendingPathComponent("quiet-safari-validation-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
let store = WKContentRuleListStore(url: root)!
func validate(_ index: Int) {
    if index == paths.count {
        try? FileManager.default.removeItem(at: root)
        exit(0)
    }
    do {
        let source = try String(contentsOfFile: paths[index], encoding: .utf8)
        store.compileContentRuleList(forIdentifier: "candidate-\(index)", encodedContentRuleList: source) { result, error in
            if let error = error {
                fputs("WebKit rejected \(paths[index]): \(error)\n", stderr)
                exit(1)
            }
            guard result != nil else { fputs("No compiled rule list\n", stderr); exit(1) }
            print("WebKit accepted \(paths[index])")
            validate(index + 1)
        }
    } catch { fputs("\(error)\n", stderr); exit(1) }
}
validate(0)
RunLoop.main.run()
