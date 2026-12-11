import Foundation
import XCTest
@testable import TryInvoice

final class ExportAPITests: XCTestCase {
    func testTriggerExportPostsAndDecodesContract() async throws {
        ExportURLProtocol.install { _ in .status(200, Self.exportJSON) }
        let batchId = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let result = try await makeClient().triggerExport(batchId: batchId)
        XCTAssertEqual(ExportURLProtocol.lastRequest?.url?.path,
                       "/api/v1/batches/11111111-1111-1111-1111-111111111111/export")
        XCTAssertEqual(ExportURLProtocol.lastRequest?.httpMethod, "POST")
        XCTAssertEqual(result, ExportOut(
            downloadUrl: "https://example.test/export?sig=synthetic",
            expiresIn: 300, jobId: "job-1", status: "succeeded",
            transactions: 3, vouchers: 2
        ))
    }

    func testTriggerExportMapsConflictMissingAndUnauthorized() async throws {
        let batchId = UUID()
        for (code, expected) in [(409, ExportError.conflict), (404, .notFound)] {
            ExportURLProtocol.install { _ in .status(code) }
            let error = await failure { try await makeClient().triggerExport(batchId: batchId) }
            XCTAssertEqual(error as? ExportError, expected)
        }
        ExportURLProtocol.install { _ in .status(401) }
        let unauthorized = await failure {
            try await makeClient().triggerExport(batchId: batchId)
        }
        XCTAssertEqual(unauthorized as? AppError, AppError.unauthorized)
    }

    func testGetExportJobDecodesNullableFieldsAndMapsMissing() async throws {
        ExportURLProtocol.install { _ in .status(200, Self.jobJSON) }
        let jobId = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let job = try await makeClient().getExportJob(jobId: jobId)
        XCTAssertEqual(ExportURLProtocol.lastRequest?.url?.path,
                       "/api/v1/jobs/22222222-2222-2222-2222-222222222222")
        XCTAssertEqual(job, JobOut(batchId: "batch-1", downloadUrl: nil, errorMessage: nil,
                                   expiresIn: nil, jobId: "job-1", jobType: "export",
                                   progress: 40, status: "running"))
        ExportURLProtocol.install { _ in .status(404) }
        let missing = await failure { try await makeClient().getExportJob(jobId: jobId) }
        XCTAssertEqual(missing as? ExportError, ExportError.notFound)
    }

    func testDownloadExportSkipsAuthorizationAndCaching() async throws {
        ExportURLProtocol.install { _ in .status(200, "PK-synthetic") }
        let data = try await makeClient().downloadExport(
            from: URL(string: "https://example.test/export?sig=synthetic")!
        )
        XCTAssertEqual(data, Data("PK-synthetic".utf8))
        let request = try XCTUnwrap(ExportURLProtocol.lastRequest)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-cache, no-store")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Pragma"), "no-cache")
    }

    func testDownloadExportMapsExpiryMissingServerAndTransport() async throws {
        let url = URL(string: "https://example.test/export")!
        let cases: [(Int, ExportError)] = [
            (403, .urlExpired), (410, .urlExpired), (404, .notFound), (400, .downloadFailed),
        ]
        for (code, expected) in cases {
            ExportURLProtocol.install { _ in .status(code) }
            let error = await failure { try await makeClient().downloadExport(from: url) }
            XCTAssertEqual(error as? ExportError, expected)
        }
        ExportURLProtocol.install { _ in .status(503) }
        let server = await failure { try await makeClient().downloadExport(from: url) }
        XCTAssertEqual(server as? AppError, AppError.server)
        ExportURLProtocol.install { _ in
            ExportReply(status: nil, body: Data(), error: URLError(.notConnectedToInternet))
        }
        let transport = await failure { try await makeClient().downloadExport(from: url) }
        XCTAssertEqual(transport as? AppError, AppError.network)
    }

    private func makeClient() -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ExportURLProtocol.self]
        return APIClient(baseURL: URL(string: "https://example.test")!,
                         tokenProvider: ExportTokenProvider(),
                         session: URLSession(configuration: configuration))
    }

    private func failure<T>(_ operation: () async throws -> T) async -> Error? {
        do { _ = try await operation() } catch { return error }
        return nil
    }

    private static let exportJSON =
        #"{"job_id":"job-1","status":"succeeded","transactions":3,"vouchers":2,"download_url":"https://example.test/export?sig=synthetic","expires_in":300}"#

    private static let jobJSON =
        #"{"job_id":"job-1","batch_id":"batch-1","job_type":"export","status":"running","progress":40,"error_message":null,"download_url":null,"expires_in":null}"#
}

private struct ExportTokenProvider: AccessTokenProvider {
    func accessToken() async throws -> String { "synthetic-token" }
    func refreshedAccessToken() async throws -> String { "synthetic-token" }
}

private struct ExportReply {
    let status: Int?
    let body: Data
    let error: Error?

    static func status(_ code: Int, _ body: String = "") -> Self {
        Self(status: code, body: Data(body.utf8), error: nil)
    }
}

private final class ExportURLProtocol: URLProtocol {
    static var reply: (URLRequest) -> ExportReply = { _ in .status(500) }
    static var lastRequest: URLRequest?

    static func install(_ next: @escaping (URLRequest) -> ExportReply) {
        reply = next
        lastRequest = nil
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = request
        let result = Self.reply(request)
        if let error = result.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: result.status ?? 500,
            httpVersion: "HTTP/1.1", headerFields: nil
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: result.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
