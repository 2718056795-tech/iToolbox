#if DEBUG && targetEnvironment(simulator)
import UIKit

/// Session-local synthetic responses. Only the disposable .picker simulator
/// can opt into the separate end-to-end PhotoKit write test.
enum PreviewFixture {
    static let photos = Bundle.main.bundleIdentifier?.hasSuffix(".picker") == true
        && ProcessInfo.processInfo.arguments.contains("-itb-photo-fixture")
    static let captions = Bundle.main.bundleIdentifier?.hasSuffix(".picker") == true
        && ProcessInfo.processInfo.arguments.contains("-itb-actions-fixture")
    static let pin = Bundle.main.bundleIdentifier?.hasSuffix(".picker") == true
        && ProcessInfo.processInfo.arguments.contains("-itb-pin-fixture")
    static let quote = Bundle.main.bundleIdentifier?.hasSuffix(".picker") == true
        && ProcessInfo.processInfo.arguments.contains("-itb-quote-fixture")
    // The selected original is 840 × 840. Both previews are 420 × 420.
    // Share the exact response bytes with the simulator-only PhotoKit assertion.
    static let quoteOriginal = landscape("2.png", scale: 2)
    static let missingOriginal = Bundle.main.bundleIdentifier?.hasSuffix(".picker") == true
        && ProcessInfo.processInfo.arguments.contains("-itb-download-failure-fixture")
    static let enabled = photos || captions || pin || quote || missingOriginal
        || ProcessInfo.processInfo.arguments.contains("-itb-gallery-fixture")
    static var pageURL: String {
        if photos { return "https://x.com/i/status/42" }
        if quote { return "https://x.com/coast_main/status/43?s=20" }
        if pin { return "https://www.pinterest.com/pin/1001/" }
        if captions { return "https://example.invalid/captions.mp4" }
        if missingOriginal { return "https://example.invalid/unavailable-gallery" }
        return "https://example.invalid/gallery"
    }

    static func configure(_ config: URLSessionConfiguration) {
        guard enabled else { return }
        config.protocolClasses = [GalleryProtocol.self] + (config.protocolClasses ?? [])
    }

    private final class GalleryProtocol: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool {
            // No fixture request may reach the public network.
            PreviewFixture.photos || PreviewFixture.pin || PreviewFixture.quote ||
                (request.url?.scheme == "https" && request.url?.host == "example.invalid")
        }

        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let url = request.url else { return }
            let content: Data
            let mime: String
            switch url.path {
            case "/resource/PinResource/get", "/resource/PinResource/get/":
                guard PreviewFixture.pin, url.host == "www.pinterest.com",
                      request.value(forHTTPHeaderField: "X-Pinterest-PWS-Handler") == "www/[username].js" else {
                    client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                    return
                }
                content = Data("""
                    {"resource_response":{"status":"success","data":{"id":"1001","images":{
                        "orig":{"url":"https://i.pinimg.com/originals/itb-original.png"},
                        "474x":{"url":"https://i.pinimg.com/474x/itb-thumb.png"}
                    }}}}
                    """.utf8)
                mime = "application/json; charset=utf-8"
            case "/originals/itb-original.png", "/474x/itb-thumb.png":
                guard PreviewFixture.pin, url.host == "i.pinimg.com",
                      request.value(forHTTPHeaderField: "X-Pinterest-PWS-Handler") == nil else {
                    client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                    return
                }
                content = PreviewFixture.landscape("2.png")
                mime = "image/png"
            case "/2/status/42" where PreviewFixture.photos && url.host == "api.fxtwitter.com":
                content = Data("""
                    {"code":200,"status":{"id":"42","type":"status","possibly_sensitive":false,
                      "author":{"screen_name":"coast_main","protected":false},"media":{"all":[
                      {"type":"photo","url":"https://pbs.twimg.com/media/fixture.png"},
                      {"type":"animated_gif","url":"https://video.twimg.com/movie.mov",
                       "thumbnail_url":"https://pbs.twimg.com/media/cover.png"}
                    ]}}}
                    """.utf8)
                mime = "application/json; charset=utf-8"
            case "/2/status/43" where PreviewFixture.quote && url.host == "api.fxtwitter.com" && url.query == nil:
                content = Data("""
                    {"code":200,"status":{"id":"43","type":"status","possibly_sensitive":false,
                      "author":{"screen_name":"coast_main","protected":false},"media":{"all":[
                        {"type":"photo","url":"https://pbs.twimg.com/media/quote-original.png"}
                      ]},
                      "quote":{"id":"44","type":"status","possibly_sensitive":false,
                        "author":{"screen_name":"coast_quote","protected":false},"media":{"all":[
                          {"type":"photo","url":"https://pbs.twimg.com/media/quote-cited.png"}
                        ]}
                      }
                    }}
                    """.utf8)
                mime = "application/json; charset=utf-8"
            case "/media/fixture.png", "/media/cover.png":
                content = PreviewFixture.landscape(url.path.hasSuffix("cover.png") ? "2.png" : "1.png")
                mime = "image/png"
            case "/media/quote-original.png", "/media/quote-cited.png":
                // Both previews are available. Only the selected quote has a
                // downloadable original. Fetching the other source must fail.
                let cited = url.path == "/media/quote-cited.png"
                guard PreviewFixture.quote, url.host == "pbs.twimg.com",
                      url.query == "name=small" || (cited && url.query == "name=orig") else {
                    client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
                    return
                }
                content = url.query == "name=orig"
                    ? PreviewFixture.quoteOriginal : PreviewFixture.landscape(cited ? "2.png" : "1.png")
                mime = "image/png"
            case "/movie.mov" where PreviewFixture.photos:
                do { content = try MediaOperationSample.sampleVideo() }
                catch {
                    client?.urlProtocol(self, didFailWithError: error)
                    return
                }
                mime = "video/quicktime"
            case "/captions.mp4" where PreviewFixture.captions:
                guard let sample = Bundle.main.url(forResource: "ITBCaptions", withExtension: "mp4"),
                      let data = try? Data(contentsOf: sample) else {
                    client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist))
                    return
                }
                content = data
                mime = "video/mp4"
            case "/unavailable-gallery" where PreviewFixture.missingOriginal:
                content = Data(#"<meta property="og:image" content="https://example.invalid/unavailable-original.png">"#.utf8)
                mime = "text/html; charset=utf-8"
            case "/gallery":
                let tags = (1...3).map {
                    #"<meta property="og:image" content="\#(PreviewFixture.pageURL)/\#($0).png">"#
                }
                content = Data("<html><head>\(tags.joined())</head></html>".utf8)
                mime = "text/html; charset=utf-8"
            case "/gallery/1.png", "/gallery/2.png", "/gallery/3.png":
                content = PreviewFixture.landscape(url.lastPathComponent)
                mime = "image/png"
            default:
                client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
                return
            }
            let headers = ["Content-Type": mime, "Content-Length": String(content.count)]
            guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: content)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private static func landscape(_ filename: String, scale: CGFloat = 1) -> Data {
        let colors: [Int]
        let sun: CGPoint
        switch filename {
        case "1.png":
            colors = [0x71BDD4, 0xF8F1C0, 0x6CB4A4, 0x307F7E, 0x164956]
            sun = CGPoint(x: 300, y: 126)
        case "2.png":
            colors = [0xEF8C79, 0xFFDD91, 0xDD7C4E, 0xAB4743, 0x5D3046]
            sun = CGPoint(x: 176, y: 170)
        default:
            colors = [0x473988, 0xDEBBE9, 0x9286C8, 0x5265A2, 0x283763]
            sun = CGPoint(x: 110, y: 86)
        }
        func color(_ rgb: Int) -> CGColor {
            CGColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 420, height: 420), format: format).pngData { renderer in
            let context = renderer.cgContext
            if let sky = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                    colors: [color(colors[0]), color(colors[1])] as CFArray, locations: nil) {
                context.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: 270), options: .drawsAfterEndLocation)
            }
            context.setFillColor(color(0xFFF5CF))
            context.fillEllipse(in: CGRect(x: sun.x - 42, y: sun.y - 42, width: 84, height: 84))
            for layer in 0..<3 {
                let y = 202 + CGFloat(layer) * 58
                let rise: CGFloat = layer == 1 ? 98 : -112
                context.setFillColor(color(colors[layer + 2]))
                context.move(to: CGPoint(x: 0, y: y))
                context.addCurve(to: CGPoint(x: 420, y: y - 15), control1: CGPoint(x: sun.x, y: y + rise),
                                 control2: CGPoint(x: 360, y: y - rise))
                context.addLine(to: CGPoint(x: 420, y: 420))
                context.addLine(to: CGPoint(x: 0, y: 420))
                context.closePath()
                context.fillPath()
            }
        }
    }
}
#endif
