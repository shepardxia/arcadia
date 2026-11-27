import AppKit

/// Reads a page once for its link card, as Arc's metaFetcher does: the HTML's head for the og: tags
/// (EaselLinkMetadata), then the og:image. Nothing else is sent; the request is the same as opening
/// the address, without cookies.
enum EaselLinkFetcher {
    static let maxImageBytes = 5 * 1024 * 1024

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36",
                                   "Accept": "text/html,application/xhtml+xml"]
        return URLSession(configuration: c)
    }()

    static func fetch(_ url: String, done: @escaping @MainActor (EaselLinkMetadata?, Data?, Data?) -> Void) {
        Task {
            guard let u = URL(string: url), let (data, response) = try? await session.data(from: u),
                  let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
                await done(nil, nil, nil)
                return
            }
            let head = data.prefix(EaselLinkMetadata.maxBytes)
            let html = String(data: head, encoding: .utf8) ?? String(decoding: head, as: UTF8.self)
            let meta = EaselLinkMetadata.parse(html: html, url: http.url?.absoluteString ?? url)
            async let picture = image(at: meta.image)
            async let icon = image(at: meta.icon)
            await done(meta, picture, icon)
        }
    }

    private static func image(at address: String?) async -> Data? {
        guard let address, let url = URL(string: address),
              let (data, response) = try? await session.data(from: url),
              let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode),
              http.mimeType?.hasPrefix("image/") != false, data.count <= maxImageBytes,
              NSImage(data: data) != nil else { return nil }
        return data
    }
}
