import Foundation

struct ReleaseVersion: Comparable {
    let parts: [Int]
    var text: String { parts.map(String.init).joined(separator:".") }

    init?(_ value: String) {
        let numbers = (value.hasPrefix("v") ? value.dropFirst() : value[...])
            .split(separator:".",omittingEmptySubsequences:false)
        guard numbers.count == 3, numbers.allSatisfy({ part in
            !part.isEmpty && part.count <= 9 && part.allSatisfy { $0 >= "0" && $0 <= "9" }
        }) else { return nil }
        parts = numbers.compactMap { Int($0) }
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.parts.lexicographicallyPrecedes(rhs.parts) }

    static func published(_ data: Data) -> Self? {
        struct Release: Decodable {
            let tag_name: String
            let draft, prerelease: Bool
        }
        guard let entry = try? JSONDecoder().decode(Release.self,from:data),
              !entry.draft, !entry.prerelease else { return nil }
        return Self(entry.tag_name)
    }

    static let releases = URL(string:"https://github.com/diiffer/epson-3490-fasm/releases")!

    func check() async throws -> String {
        let url = URL(string:"https://api.github.com/repos/diiffer/epson-3490-fasm/releases/latest")!
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration:config,delegate:DirectOnly(),delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url:url)
        request.setValue("Scanline",forHTTPHeaderField:"User-Agent")
        request.setValue("application/vnd.github+json",forHTTPHeaderField:"Accept")
        let (bytes,response) = try await session.bytes(for:request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 404 { return "Публичный выпуск не найден." }
        guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 512*1024 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        guard let available = Self.published(data) else { throw URLError(.cannotParseResponse) }
        if available > self { return "Доступна версия \(available.text)." }
        return "Последний выпуск \(available.text). У тебя \(text)."
    }
}

private final class DirectOnly: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
