import Foundation
import Darwin

/// Personal privacy build: only the reviewed desktop session path is exposed.
/// Legacy raw-USB/IOSurface diagnostic sources are excluded by Package.swift.
@main
struct QuadMonitor {
    static func main() async {
        signal(SIGPIPE, SIG_IGN)
        setbuf(stdout, nil)
        setbuf(stderr, nil)
        do {
            guard Bundle.main.bundleIdentifier == "com.sebalmeida.quadmonitor.local" else {
                throw CocoaError(.executableNotLoadable)
            }
            let support = try FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true)
            let defaults = DesktopAppConfiguration.bundledDefaults(
                bundle: Bundle.main.bundleURL, support: support)
            let desktop = try DesktopAppConfiguration.parse(CommandLine.arguments, defaults: defaults)
            DesktopApp.run(desktop)
        } catch {
            FileHandle.standardError.write(Data("Local desktop configuration failed: \(error)\n".utf8))
            exit(2)
        }
    }
}
