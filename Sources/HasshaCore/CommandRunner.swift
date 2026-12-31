import Foundation

/// コマンドの実行（SPEC 4.3）。
/// 時間の制限は設けず、hassha が終了しても止めない。出力は捨てる
public struct CommandRunner: Sendable {
    public enum Failure: Error, Equatable, Sendable {
        /// シェルを起動できなかった
        case couldNotStart
        case exitCode(Int32)
        case signal(Int32)
    }

    public let shell: URL
    let environment: [String: String]
    let folder: URL

    public init(environment: [String: String] = ProcessInfo.processInfo.environment,
                folder: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.init(shell: Self.loginShell(environment["SHELL"]), environment: environment, folder: folder)
    }

    init(shell: URL, environment: [String: String], folder: URL) {
        var environment = environment
        // Finder などから開いたアプリには LANG がなく、日本語を正しく扱えないコマンドがある
        if ["LANG", "LC_ALL", "LC_CTYPE"].allSatisfy({ environment[$0]?.isEmpty ?? true }) { environment["LANG"] = Self.defaultLanguage }
        self.shell = shell
        self.environment = environment
        self.folder = folder
    }

    /// `finished` は、コマンドが終わった時に別のスレッドで1回だけ呼ぶ。成功した時は nil
    public func run(_ entry: CommandEntry, finished: @escaping @Sendable (Failure?) -> Void) {
        let process = Process()
        process.executableURL = shell
        process.arguments = ["-l", "-c", entry.commandLine]
        process.environment = environment
        process.currentDirectoryURL = folder
        // 入力を待つコマンドが止まらないようにする
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = {
            switch ($0.terminationReason, $0.terminationStatus) {
            case (.uncaughtSignal, let signal): finished(.signal(signal))
            case (_, 0): finished(nil)
            case (_, let code): finished(.exitCode(code))
            }
        }
        do { try process.run() } catch { finished(.couldNotStart) }
    }

    /// `-l -c` を一緒に使えると分かっているシェルだけを使い、ほかは zsh にする（tcsh などは受け付けない）
    static func loginShell(_ path: String?) -> URL {
        let supported: Set<String> = ["zsh", "bash", "sh", "fish", "ksh", "dash"]
        if let path, path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: path) {
            let url = URL(fileURLWithPath: path)
            if supported.contains(url.lastPathComponent) { return url }
        }
        return URL(fileURLWithPath: "/bin/zsh")
    }

    private static var defaultLanguage: String {
        let locale = Locale.current
        if let language = locale.language.languageCode?.identifier, let region = locale.region?.identifier {
            let name = "\(language)_\(region).UTF-8"
            if FileManager.default.fileExists(atPath: "/usr/share/locale/\(name)") { return name }
        }
        return "en_US.UTF-8"
    }
}
