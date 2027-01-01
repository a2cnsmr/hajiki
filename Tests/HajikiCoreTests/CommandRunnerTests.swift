import Foundation
import Testing
@testable import HajikiCore

private func run(_ commandLine: String, _ runner: CommandRunner = CommandRunner()) async -> CommandRunner.Failure? {
    await withCheckedContinuation { done in runner.run(entry("a", commandLine)) { done.resume(returning: $0) } }
}

@Test(.timeLimit(.minutes(1))) func reportsHowTheCommandEnded() async {
    #expect(await run("true") == nil)
    #expect(await run("exit 3") == .exitCode(3))
    #expect(await run("no-such-command-xyz") == .exitCode(127))
    #expect(await run("kill -KILL $$") == .signal(9))
    // 入力を待たず、出力が多くても止まらない
    #expect(await run("cat; head -c 1000000 /dev/zero; head -c 1000000 /dev/zero >&2") == nil)
}

@Test func reportsWhenTheShellCannotStart() async {
    let runner = CommandRunner(shell: URL(fileURLWithPath: "/no/such/shell"), environment: [:], folder: URL(fileURLWithPath: "/"))
    #expect(await run("true", runner) == .couldNotStart)
}

@Test func runsInALoginShellFromTheHomeFolder() async throws {
    let folder = try TemporaryFolder()
    let output = folder.url.appendingPathComponent("出 力.txt")
    // Finder から開いたアプリと同じ、最小限の環境
    let runner = CommandRunner(environment: ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "SHELL": "/bin/zsh"])
    #expect(await run("{ pwd; echo $LANG; [[ -o login ]] && echo login; } > '\(output.path)'", runner) == nil)
    let lines = try String(contentsOf: output, encoding: .utf8).split(separator: "\n").map(String.init)
    #expect(lines.count == 3)
    #expect(lines.first == NSHomeDirectory())
    #expect(lines.dropFirst().first?.hasSuffix(".UTF-8") == true)
    #expect(lines.last == "login")
}

@Test func keepsTheUsersLanguageAndShell() {
    func environment(_ values: [String: String]) -> [String: String] { CommandRunner(environment: values).environment }
    #expect(environment(["LANG": "de_DE.UTF-8"])["LANG"] == "de_DE.UTF-8")
    #expect(environment(["LC_ALL": "C"])["LANG"] == nil)
    #expect(CommandRunner.loginShell("/bin/bash").path == "/bin/bash")
    for other in [nil, "", "/bin/tcsh", "/no/such/zsh", "zsh"] { #expect(CommandRunner.loginShell(other).path == "/bin/zsh") }
}
