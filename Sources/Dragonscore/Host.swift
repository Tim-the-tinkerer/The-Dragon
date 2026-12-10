import SwiftUI

public struct DragonscoreSection: View {
    public init() {}

    public var body: some View {
        ContentView()
    }
}

public enum DragonscoreHost {
    public static var versionLine: String { "\(AppInfo.version) (\(AppInfo.build))" }

    public static func command(_ args: [String]) -> Int32 {
        if let code = CLI.command(args) { return code }
        fputs("Dragonscore: that starts the window. Use --help for jobs.\n\(CLI.usage)\n", stderr)
        return 2
    }

    public static func selfTest() -> String? { SelfTest.run() }

    public static func open(_ url: URL) { act { $0.load(url) } }
    public static func openPanel() { act { $0.openPanel() } }
    public static func fold() { act { $0.fold() } }
    public static func restore() { act { $0.restore() } }
    public static func foldAgain() { act { $0.foldAgain() } }
    public static func exportFolded() { act { $0.exportFolded() } }
    public static func savePlain() { act { $0.savePlain() } }
    public static func useTune() { act { $0.useTune() } }
    public static func togglePlay() { act { $0.togglePlay() } }
    public static func stop() { act { $0.stop() } }

    public static var canFold: Bool { flag { $0.canFold } }
    public static var canRestore: Bool { flag { $0.canRestore } }
    public static var canExportFolded: Bool { flag { $0.canExportFolded } }
    public static var canSavePlain: Bool { flag { $0.canSavePlain } }
    public static var canFoldAgain: Bool { flag { $0.canFoldAgain } }
    public static var busy: Bool { flag { $0.busy } }
    public static var playMenuTitle: String { flag { $0.isPlaying ? "Stop" : "Play" } }

    /// Menu and key actions arrive on the main thread. The model is isolated there.
    private static func act(_ body: @MainActor (AppModel) -> Void) {
        MainActor.assumeIsolated { body(AppModel.shared) }
    }

    private static func flag<T>(_ body: @MainActor (AppModel) -> T) -> T {
        MainActor.assumeIsolated { body(AppModel.shared) }
    }
}
