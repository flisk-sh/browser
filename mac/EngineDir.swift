import Foundation

/// The Bun engine folder, found from the real executable path (argv[0] can be a bare name or a relative path).
/// A build still in mac/build/ runs engine/ of its checkout, so edits apply without a rebuild. A copy installed
/// elsewhere (for example /Applications) runs the one ship-engine.sh put in Resources.
func engineDir() -> URL {
    let bin = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
    let repo = bin.appendingPathComponent("../../../../../engine").standardized
    if FileManager.default.fileExists(atPath: repo.appendingPathComponent("engine.ts").path) { return repo }
    return bin.appendingPathComponent("../Resources/engine").standardized
}
