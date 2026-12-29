import ChytankaCore
import Foundation
import XCTest
@testable import chytanka

extension GeminiVoice {
  static let fola = voice("Fola"), koda = voice("Koda")
  static func voice(_ name: String) -> GeminiVoice { allCases.first { $0.name == name }! }
}

/// The request to Gemini against a stand-in inside the process. Nothing goes to the network.
final class GeminiReaderTests: XCTestCase {
  private final class Server: URLProtocol {
    nonisolated(unsafe) static var status = 200, body = Data(), headers: [String: String] = [:]
    nonisolated(unsafe) static var requests: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
      Self.requests.append(request)
      let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: Self.headers)!
      if Self.status == 302 {
        client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: "https://example.org/")!), redirectResponse: response)
      }
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
      client?.urlProtocol(self, didLoad: Self.body)
      client?.urlProtocolDidFinishLoading(self)
    }
  }

  private func read() async throws -> Data {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [Server.self]
    let audio = try await GeminiReader.audio(for: "Готово.", voice: .fola, key: "synthetic", configuration: configuration)
    XCTAssertNil(configuration.urlCache)
    return audio
  }

  override func setUp() { Server.requests = [] }

  func testKeyGoesInAHeaderToOneAddress() async throws {
    let sound = Data("RIFF".utf8) + Data(repeating: 0, count: 60)
    Server.status = 200
    Server.body = Data(#"{"status":"completed","steps":[{"type":"model_output","content":[{"type":"audio","data":"\#(sound.base64EncodedString())"}]}]}"#.utf8)
    let answer = try await read()
    XCTAssertEqual(answer, sound)
    let request = try XCTUnwrap(Server.requests.first)
    XCTAssertEqual(request.httpMethod, "POST")
    XCTAssertEqual(request.url?.absoluteString, "https://generativelanguage.googleapis.com/v1beta/interactions")
    XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "synthetic")
  }

  func testErrorsAreNamedAndNeverRepeated() async {
    Server.body = Data(#"{"error":{"message":"synthetic secret"}}"#.utf8)
    for (status, expected) in [(400, GeminiReader.Failure.authorization), (403, .authorization), (429, .limit), (500, .unavailable),
                               (302, .unavailable), (200, .output)] {
      Server.requests = []
      Server.status = status
      do { _ = try await read(); XCTFail("\(status)") } catch {
        XCTAssertEqual(error as? GeminiReader.Failure, expected, "\(status)")
        XCTAssertFalse(error.localizedDescription.contains("synthetic"))
      }
      XCTAssertEqual(Server.requests.map { $0.url?.host }, ["generativelanguage.googleapis.com"], "one request, no redirect")
    }
  }
}
