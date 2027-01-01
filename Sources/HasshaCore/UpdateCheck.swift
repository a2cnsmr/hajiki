import Foundation
import UtusiCore

/// 今のバージョンと、GitHub の最新の正式版を比べる（SPEC 6.4）。メニューから選んだ時だけ呼ぶ。
/// バージョンの比べ方と応答の読み方は、utusi のものを使う
public enum HasshaUpdate {
    /// 公開リポジトリなのでログインは不要（1時間に60回まで）
    static let url = URL(string: "https://api.github.com/repos/a2cnsmr/hassha/releases/latest")!

    public static func check(current: String?) async throws -> UpdateCheckResult {
        try await check(current: current) { request in
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    static func check(current: String?, fetch: (URLRequest) async throws -> (Data, status: Int)) async throws -> UpdateCheckResult {
        guard let current = current.flatMap(AppVersion.init) else { throw UpdateCheckError.unknownCurrentVersion }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("hassha/\(current)", forHTTPHeaderField: "User-Agent")
        let (data, status) = try await fetch(request)
        // 正式版が1つもない
        if status == 404 { return .noRelease }
        guard status == 200 else { throw UpdateCheckError.badResponse(status: status) }
        guard let latest = LatestRelease.parse(data) else { return .noRelease }
        return current < latest.version ? .newer(latest) : .upToDate(latest)
    }
}
