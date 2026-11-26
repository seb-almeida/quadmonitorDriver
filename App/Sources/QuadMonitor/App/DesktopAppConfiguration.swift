import Foundation
import VerifiedDisplayCore
import VerifiedUSB
import Darwin

struct DesktopAppConfiguration: Sendable {
    enum Invalid: Error { case argument(String), missingPaths }
    let resources: URL
    let coordinator: URL
    var fps: Int
    var demo: Bool
    let startImmediately: Bool
    let dataRoot: URL
    var selectedPanels: [String] = ["right","left","top"]
    var language: AppLanguage = .system
    var performance = PerformanceOptions(workers:1,scheduling:.arrival)
    var pinDock = false

    private struct Preferences: Codable { var fps: Int; var demo: Bool; var panels: [String]; var performance: PerformanceOptions; var language: AppLanguage?; var pinDock: Bool? }
    static func validPanels(_ panels: [String]) -> Bool { !panels.isEmpty && Set(panels).count==panels.count && Set(panels).isSubset(of:["right","left","top"]) }
    func savePreferences() throws {
        try NativeFiles.ensurePrivateDirectory(dataRoot)
        try NativeFiles.ensurePrivateDirectory(controlDirectory)
        try NativeFiles.writeData(JSONEncoder().encode(Preferences(fps:fps,demo:demo,panels:selectedPanels,performance:performance,language:language,pinDock:pinDock)),
                                  to:controlDirectory.appendingPathComponent("preferences.json"))
    }
    var controlDirectory: URL { dataRoot.appendingPathComponent("control") }
    var logsDirectory: URL { dataRoot.appendingPathComponent("runs") }
    static func bundledDefaults(bundle: URL, support: URL) -> [String:String] {
        ["resources":bundle.appendingPathComponent("Contents/Resources").path,
         "coordinator":bundle.appendingPathComponent("Contents/Helpers/VerifiedSession").path,
         "data_root":support.appendingPathComponent("Quad Monitor Local").path,
         "privacy_build":"true"]
    }
    var presenceArguments: [String] {
        ["--resources",resources.path,"--control-dir",controlDirectory.path,
         "--device-presence","--panels",selectedPanels.joined(separator:",")]
    }

    static func parse(_ args: [String], defaults: [String:String]) throws -> Self {
        var root=defaults["resources"], coordinator=defaults["coordinator"], dataRoot=defaults["data_root"]
        var fps=60, demo=false, start=false
        var seen=Set<String>()
        for arg in args.dropFirst() {
            let key=String(arg.split(separator:"=",maxSplits:1)[0])
            guard seen.insert(key).inserted else { throw Invalid.argument(arg) }
            switch arg {
            case "--desktop-app":continue
            case "--start":start=true
            case "--demo":demo=true
            default:
                let pair=arg.split(separator:"=",maxSplits:1,omittingEmptySubsequences:false)
                guard pair.count==2, !pair[1].isEmpty else { throw Invalid.argument(arg) }
                switch pair[0] {
                case "--resources":
                    guard defaults["privacy_build"] != "true" else { throw Invalid.argument(arg) }
                    root=String(pair[1])
                case "--coordinator":
                    guard defaults["privacy_build"] != "true" else { throw Invalid.argument(arg) }
                    coordinator=String(pair[1])
                case "--data-root":
                    guard defaults["privacy_build"] != "true" else { throw Invalid.argument(arg) }
                    dataRoot=String(pair[1])
                case "--fps":
                    guard let n=Int(pair[1]),(1...60).contains(n) else { throw Invalid.argument(arg) }
                    fps=n
                default:throw Invalid.argument(arg)
                }
            }
        }
        guard let root,let coordinator,let dataRoot,
              root.hasPrefix("/"),coordinator.hasPrefix("/"),dataRoot.hasPrefix("/") else { throw Invalid.missingPaths }
        var config=Self(resources:URL(fileURLWithPath:root),coordinator:URL(fileURLWithPath:coordinator),
                        fps:fps,demo:demo,startImmediately:start,dataRoot:URL(fileURLWithPath:dataRoot))
        if let data=try? NativeFiles.readData(config.controlDirectory.appendingPathComponent("preferences.json"),maxBytes:65536),
           let saved=try? JSONDecoder().decode(Preferences.self,from:data),
           (1...60).contains(saved.fps), validPanels(saved.panels), saved.performance.isValid {
            if !seen.contains("--fps") { config.fps=saved.fps }
            if !seen.contains("--demo") { config.demo=saved.demo }
            config.selectedPanels=saved.panels;config.performance=saved.performance;config.language=saved.language ?? .system
            config.pinDock=saved.pinDock ?? false
        }
        return config
    }

    func workerArguments(ownerPID: Int32? = nil) -> [String] {
        var result=["--resources",resources.path,
                    "--run","--send","--continuous","--takeover-vendor","--fps",String(fps),
                    "--panels",selectedPanels.joined(separator:",")]
        result += performance.arguments
        if demo { result.append("--demo") }
        if let ownerPID { result += ["--owner-pid",String(ownerPID)] }
        result += ["--control-dir",controlDirectory.path]
        return result
    }

    /// Read-only validation: only a real, owned direct child of the run root.
    /// This is not an atomic authorization for a later NSWorkspace operation.
    static func validatedLogsDirectory(_ path: String, in root: URL) -> URL? {
        guard path.hasPrefix("/"), !path.contains("\0"), !path.split(separator:"/",omittingEmptySubsequences:false).contains(where:{ $0 == "." || $0 == ".." }) else { return nil }
        let target=URL(fileURLWithPath:path)
        guard target.deletingLastPathComponent().path == root.path,
              target.lastPathComponent != "" else { return nil }
        // Reject symlinks in either the destination or its ancestor chain.
        var current=target
        while true {
            var metadata=stat()
            guard lstat(current.path,&metadata)==0,
                  metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { return nil }
            if current.path == target.path || current.standardizedFileURL.path == root.standardizedFileURL.path {
                guard metadata.st_uid == getuid() else { return nil }
            }
            if current.path == "/" { break }
            current=current.deletingLastPathComponent()
        }
        return target
    }
}
