import Foundation
import XCTest
@testable import ToolboxCore

final class DriveTests: XCTestCase {
    private let host = "192.168.0.2:43210"
    private let pin = "10293847"

    private func parse(_ request: String, code: String? = nil, headers: [String] = []) throws -> DriveRequest {
        var lines = ["\(request) HTTP/1.1", "Host: \(host)"]
        if let code { lines.append("X-Drive-Pin: \(code)") }
        let raw = Data((lines + headers).joined(separator: "\r\n").utf8)
        return try DriveRequest.parse(raw, authority: host, pin: pin)
    }

    private var metadata: [String] {
        ["Origin: http://\(host)", "Content-Type: application/octet-stream", "Content-Length: 2000"]
    }

    func testOnlyPortalIsPublic() throws {
        XCTAssertEqual(try parse("GET /"), .portal)
        XCTAssertThrowsError(try parse("GET /files"))
        XCTAssertThrowsError(try parse("GET /files", code: "00000000"))
        XCTAssertThrowsError(try parse("GET /files?pin=\(pin)"))
        XCTAssertEqual(try parse("GET /files", code: pin), .list)
        let id = UUID()
        XCTAssertThrowsError(try parse("GET /files/\(id)"))
        XCTAssertEqual(try parse("GET /files/\(id)", code: pin), .download(id))
        XCTAssertThrowsError(try parse("GET /files/../../private", code: pin))
        XCTAssertThrowsError(try parse("GET /files", code: pin, headers: ["Origin: http://example.org"]))
        XCTAssertThrowsError(try parse("GET /files", code: pin, headers: ["Host: example.org"]))
        XCTAssertThrowsError(try parse("GET /files", code: pin, headers: ["Transfer-Encoding: chunked"]))
    }

    func testUploadDoesNotAcceptPathsOrAmbiguousFraming() throws {
        let valid = metadata + ["X-File-Name: %E5%9B%BE%20A.jpg"]
        let request = "PUT /inbox"
        XCTAssertEqual(try parse(request, code: pin, headers: valid), .upload(name: "图 A.jpg", size: 2000))
        XCTAssertThrowsError(try parse(request, headers: valid))
        XCTAssertThrowsError(try parse(request, code: pin, headers: Array(valid.dropFirst())))
        XCTAssertThrowsError(try parse(request, code: pin, headers: valid + ["content-length: 999"]))
        for name in ["%00", "%2E%2E", "a%2Fb", "a%5Cb", ".hidden", "x%0Ay", "a%3Ab", "foo."] {
            XCTAssertThrowsError(try parse(request, code: pin, headers: metadata + ["X-File-Name: \(name)"]))
        }
        for badSize in ["-1", "0x200", "200,300", "\(DriveRequest.fileLimit + 1)"] {
            var broken = valid
            broken[2] = "Content-Length: \(badSize)"
            XCTAssertThrowsError(try parse(request, code: pin, headers: broken))
        }
    }

    func testSubnetFilter() {
        let subnet = DriveSubnet(address: Data([192, 168, 1, 20]), mask: Data([255, 255, 255, 128]))
        XCTAssertTrue(subnet.contains(Data([192, 168, 1, 126])))
        XCTAssertFalse(subnet.contains(Data([192, 168, 1, 128])))
        XCTAssertFalse(subnet.contains(Data([192, 168, 2, 20])))
        XCTAssertFalse(subnet.contains(Data([192, 168, 1, 20])))
    }

    func testUploadAcceptsOnlyExactlyCompletedBytes() throws {
        let data = Data(repeating: 0xAB, count: 2 * 128 * 1024) + Data([0, 1, 254, 255])
        let file = try DriveFile(name: "资料.bin", size: data.count)
        let upload = try DriveUpload(file: file)
        XCTAssertNil(try upload.append(Data()))
        XCTAssertNil(try upload.append(data.prefix(128 * 1024)))
        XCTAssertNil(try upload.append(data[(128 * 1024)..<(2 * 128 * 1024)]))
        let received = try XCTUnwrap(try upload.append(data.suffix(4)))
        XCTAssertEqual(received.id, file.id)
        XCTAssertEqual(try Data(contentsOf: received.url), data)
        XCTAssertThrowsError(try upload.append(Data()))

        let empty = try DriveUpload(file: DriveFile(name: "空.txt", size: 0))
        let complete = try XCTUnwrap(try empty.append(Data()))
        XCTAssertTrue(try Data(contentsOf: complete.url).isEmpty)
    }

    func testAbortedOrOversizedUploadLeavesNoPrivateCopy() throws {
        for overrun in [true, false] {
            let path: URL
            do {
                let file = try DriveFile(name: "发送中.bin", size: 3)
                path = file.url
                let upload = try DriveUpload(file: file)
                XCTAssertNil(try upload.append(Data([42, 13])))
                if overrun { XCTAssertThrowsError(try upload.append(Data([1, 2]))) }
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
        }
    }

    func testPrivateCopiesNeverReplaceEachOtherAndAreRemoved() throws {
        var paths: [URL] = []
        do {
            let first = try DriveFile(name: "资料.txt", size: 2)
            let second = try DriveFile(name: "资料.txt", size: 2)
            XCTAssertNotEqual(first.url, second.url)
            paths = [first.url, second.url]
            let stream = try first.makeWriter()
            try stream.write(contentsOf: Data([42, 13]))
            try stream.close()
            try second.makeWriter().close()
            XCTAssertThrowsError(try first.makeWriter())
            XCTAssertEqual(try Data(contentsOf: first.url), Data([42, 13]))
            XCTAssertTrue(try Data(contentsOf: second.url).isEmpty)
        }
        XCTAssertFalse(paths.contains { FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertThrowsError(try DriveFile(name: "../资料.txt", size: 0))
        XCTAssertThrowsError(try DriveFile(name: "资料.txt", size: DriveRequest.fileLimit + 1))
    }
}
