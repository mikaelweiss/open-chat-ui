import Foundation

struct LayerRule {
    let module: String
    let layer: Int
    let forbiddenImports: Set<String>
    let allowOtherModules: Set<String>
}

let allL4Modules: Set<String> = [
    "OpenChatMath", "OpenChatCharts", "OpenChatMaps", "OpenChatCards",
    "OpenChatArtifacts", "OpenChatVoice", "OpenChatReminders",
    "OpenChatCalendar", "OpenChatLocation", "OpenChatHealth", "OpenChatMCP"
]

let uiAndPrivacyFrameworks: Set<String> = [
    "SwiftUI", "UIKit", "WebKit", "MapKit", "EventKit", "HealthKit",
    "Charts", "PhotosUI", "CoreLocation", "WeatherKit", "MessageUI", "QuickLook"
]

let rules: [LayerRule] = [
    LayerRule(
        module: "OpenChatModels",
        layer: 0,
        forbiddenImports: uiAndPrivacyFrameworks.union(["OpenChatTransports", "OpenChatCore", "OpenChatUI", "OpenChatProviders", "AVFoundation", "Speech"]),
        allowOtherModules: []
    ),
    LayerRule(
        module: "OpenChatTransports",
        layer: 1,
        forbiddenImports: uiAndPrivacyFrameworks.union(["OpenChatCore", "OpenChatUI", "OpenChatProviders", "AVFoundation", "Speech"]),
        allowOtherModules: ["OpenChatModels"]
    ),
    LayerRule(
        module: "OpenChatCore",
        layer: 1,
        forbiddenImports: uiAndPrivacyFrameworks.union(["OpenChatUI", "OpenChatProviders", "AVFoundation", "Speech"]),
        allowOtherModules: ["OpenChatModels", "OpenChatTransports"]
    ),
    LayerRule(
        module: "OpenChatProviders",
        layer: 2,
        forbiddenImports: ["SwiftUI", "UIKit", "WebKit", "MapKit", "EventKit", "HealthKit", "OpenChatUI"],
        allowOtherModules: ["OpenChatModels", "OpenChatTransports", "OpenChatCore"]
    ),
    LayerRule(
        module: "OpenChatWeatherKit",
        layer: 2,
        forbiddenImports: ["SwiftUI", "UIKit", "WebKit", "MapKit", "EventKit", "HealthKit", "OpenChatUI"],
        allowOtherModules: ["OpenChatModels", "OpenChatCore"]
    ),
    LayerRule(
        module: "OpenChatUI",
        layer: 3,
        forbiddenImports: Set(["HealthKit", "EventKit", "CoreLocation", "MapKit", "WebKit", "WeatherKit", "Charts"]).union(allL4Modules),
        allowOtherModules: ["OpenChatModels", "OpenChatTransports", "OpenChatCore"]
    )
] + allL4Modules.map { mod in
    let otherL4 = allL4Modules.subtracting([mod])
    var forbidden = otherL4
    if mod != "OpenChatHealth" { forbidden.insert("HealthKit") }
    if mod != "OpenChatReminders" && mod != "OpenChatCalendar" { forbidden.insert("EventKit") }
    if mod != "OpenChatLocation" && mod != "OpenChatMaps" { forbidden.insert("CoreLocation") }
    if mod != "OpenChatMaps" { forbidden.insert("MapKit") }
    if mod != "OpenChatArtifacts" && mod != "OpenChatMCP" { forbidden.insert("WebKit") }
    if mod != "OpenChatCharts" { forbidden.insert("Charts") }
    return LayerRule(
        module: mod,
        layer: 4,
        forbiddenImports: forbidden,
        allowOtherModules: ["OpenChatModels", "OpenChatTransports", "OpenChatCore", "OpenChatUI"]
    )
}

/// iOS sources, tests, apps, and tools live under `ios/`; `Package.swift` stays at the repo root.
let iosDirectory = "ios"

func isRepoRoot(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) &&
        FileManager.default.fileExists(atPath: url.appendingPathComponent("AGENTS.md").path)
}

func findRepoRoot() -> URL {
    // Walk up from the working directory first, then from this source file
    // (ios/Tools/OpenChatCheck/Sources/OpenChatCheck/main.swift) so the tool
    // works whether it is run from the repo root or from its own package.
    let starts = [
        URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    ]
    for start in starts {
        var url = start
        for _ in 0..<8 {
            if isRepoRoot(url) { return url }
            url.deleteLastPathComponent()
        }
    }
    return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
}

func swiftFiles(under directory: URL) -> [URL] {
    guard let enumerator = FileManager.default.enumerator(
        at: directory,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles]
    ) else { return [] }
    var files: [URL] = []
    for case let fileURL as URL in enumerator {
        if fileURL.pathExtension == "swift" {
            files.append(fileURL)
        }
    }
    return files
}

func parseImports(in content: String) -> [String] {
    var result: [String] = []
    for rawLine in content.components(separatedBy: .newlines) {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        let prefixes = ["import ", "@_exported import ", "@preconcurrency import ", "public import ", "internal import "]
        for prefix in prefixes {
            if line.hasPrefix(prefix) {
                let rest = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
                if let token = rest.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "/" }).first {
                    result.append(String(token))
                }
                break
            }
        }
    }
    return result
}

func checkLayers(root: URL) -> [String] {
    var errors: [String] = []
    let sourcesPath = "\(iosDirectory)/Sources"
    let sourcesDir = root.appendingPathComponent(sourcesPath)
    for rule in rules {
        let modDir = sourcesDir.appendingPathComponent(rule.module)
        guard FileManager.default.fileExists(atPath: modDir.path) else {
            errors.append("Missing module directory: \(sourcesPath)/\(rule.module)")
            continue
        }
        let files = swiftFiles(under: modDir)
        if files.isEmpty {
            errors.append("Empty module directory: \(sourcesPath)/\(rule.module)")
        }
        for file in files {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for imp in parseImports(in: text) {
                if rule.forbiddenImports.contains(imp) {
                    let rel = file.path.replacingOccurrences(of: root.path + "/", with: "")
                    errors.append("Layer violation in \(rel): \(rule.module) (L\(rule.layer)) MUST NOT import \(imp)")
                }
            }
        }
    }
    return errors
}

func checkAttributionAndHygiene(root: URL) -> [String] {
    var errors: [String] = []
    let forbiddenSubstrings = [
        "Co-Authored-By:",
        "Generated with Claude",
        "Generated by Claude",
        "noreply@anthropic.com",
        "claude.ai/code"
    ]
    let dirsToScan = ["\(iosDirectory)/Sources", "\(iosDirectory)/Tests", "\(iosDirectory)/Apps", "android", "docs"]
    for dir in dirsToScan {
        let dirURL = root.appendingPathComponent(dir)
        guard let enumerator = FileManager.default.enumerator(at: dirURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
        for case let fileURL as URL in enumerator {
            // Gradle build outputs are generated, not authored.
            if fileURL.lastPathComponent == "build" {
                enumerator.skipDescendants()
                continue
            }
            guard ["swift", "kt", "kts", "toml", "md", "yml", "yaml"].contains(fileURL.pathExtension) else { continue }
            guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            for bad in forbiddenSubstrings where text.localizedCaseInsensitiveContains(bad) {
                let rel = fileURL.path.replacingOccurrences(of: root.path + "/", with: "")
                errors.append("Forbidden attribution marker '\(bad)' found in \(rel)")
            }
        }
    }
    return errors
}

func checkDocsParity(root: URL) -> [String] {
    let requiredDocs = [
        "AGENTS.md",
        "CLAUDE.md",
        "LICENSE",
        "README.md",
        "docs/architecture.md",
        "docs/gaps.md",
        "docs/ui-parity.md",
        "docs/capabilities-parity.md",
        "docs/transport-parity.md",
        "docs/harness.md"
    ]
    var errors: [String] = []
    for doc in requiredDocs {
        if !FileManager.default.fileExists(atPath: root.appendingPathComponent(doc).path) {
            errors.append("Missing required documentation file: \(doc)")
        }
    }
    return errors
}

let args = Array(CommandLine.arguments.dropFirst())
let command = args.first ?? "ci"
let root = findRepoRoot()

var allErrors: [String] = []
switch command {
case "layers":
    allErrors += checkLayers(root: root)
case "parity":
    allErrors += checkDocsParity(root: root)
case "hygiene":
    allErrors += checkAttributionAndHygiene(root: root)
case "ci":
    allErrors += checkLayers(root: root)
    allErrors += checkDocsParity(root: root)
    allErrors += checkAttributionAndHygiene(root: root)
default:
    FileHandle.standardError.write(Data("Usage: openchat-check [layers|parity|hygiene|ci]\n".utf8))
    exit(2)
}

if allErrors.isEmpty {
    print("openchat-check \(command): OK")
    exit(0)
} else {
    for err in allErrors {
        FileHandle.standardError.write(Data("ERROR: \(err)\n".utf8))
    }
    exit(1)
}
