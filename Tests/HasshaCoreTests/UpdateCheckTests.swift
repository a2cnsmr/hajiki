import Foundation
import Testing
import UtusiCore
@testable import HasshaCore

private func check(_ current: String?, tag: String = "v0.2.0", status: Int = 200, extra: String = "") async throws -> UpdateCheckResult {
    try await HasshaUpdate.check(current: current) { request in
        #expect(request.url?.absoluteString == "https://api.github.com/repos/a2cnsmr/hassha/releases/latest")
        return (Data(#"{"tag_name":"\#(tag)","html_url":"https://example.com/release"\#(extra)}"#.utf8), status)
    }
}

@Test func newerReleaseIsFound() async throws {
    guard case .newer(let latest) = try await check("0.1.9") else { Issue.record("新しい版が見つからない"); return }
    #expect(latest.version.description == "0.2.0" && latest.pageURL.absoluteString == "https://example.com/release")
    guard case .newer = try await check("0.9.0", tag: "v0.10.0") else { Issue.record("数字として比べていない"); return }
}

@Test(arguments: ["0.2.0", "0.3.0"]) func sameOrOlderReleaseIsIgnored(current: String) async throws {
    guard case .upToDate = try await check(current) else { Issue.record("最新と判定されない"); return }
}

@Test func missingReleaseIsNotAnError() async throws {
    guard case .noRelease = try await check("0.1.0", status: 404) else { Issue.record("正式版がない時"); return }
    guard case .noRelease = try await check("0.1.0", extra: #","prerelease":true"#) else { Issue.record("試用版だけの時"); return }
}

@Test func failuresAreReported() async {
    await #expect(throws: (any Error).self) { try await check("0.1.0", status: 500) }
    await #expect(throws: (any Error).self) { try await check(nil) }
}
