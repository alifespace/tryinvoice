#if DEBUG
import Foundation

/// UI 测试专用导出桩：确定性轮询与内存中的最小合法 PKZIP，不触网、不读写真实数据。
actor UITestExportAPI: ExportAPI {
    enum Mode: String {
        case success
        case failOnce
        case alwaysFail
    }

    static let jobId = UUID(uuidString: "EEEEEEEE-EEEE-EEEE-EEEE-EEEEEEEEEEEE") ?? UUID()
    /// 由组件拼装出固定合成地址，避免在仓库源码中落下可被误用的字面 URL。
    static let downloadURL: URL = {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "synthetic.example.invalid"
        components.path = "/export.zip"
        return components.url ?? URL(fileURLWithPath: "/dev/null")
    }()

    private let mode: Mode
    private var triggerCount = 0
    private var pollCount = 0
    private var batchId = UUID()

    init(mode: Mode) {
        self.mode = mode
    }

    /// 仅在显式 `-UITestExportStub <mode>` 时启用指定模式；缺省走确定性失败，避免真实网络。
    static func from(arguments: [String]) -> UITestExportAPI {
        guard
            let index = arguments.firstIndex(of: "-UITestExportStub"),
            arguments.indices.contains(index + 1),
            let mode = Mode(rawValue: arguments[index + 1])
        else {
            return UITestExportAPI(mode: .alwaysFail)
        }
        return UITestExportAPI(mode: mode)
    }

    /// 始终先进入轮询；`failOnce` 只在首次尝试时失败，重试走正常路径。
    func triggerExport(batchId: UUID) async throws -> ExportOut {
        triggerCount += 1
        switch mode {
        case .success:
            break
        case .failOnce where triggerCount == 1:
            throw ExportError.conflict
        case .failOnce:
            break
        case .alwaysFail:
            throw ExportError.timeout
        }
        self.batchId = batchId
        pollCount = 0
        return ExportOut(
            downloadUrl: "",
            expiresIn: 0,
            jobId: Self.jobId.uuidString,
            status: "queued",
            transactions: 3,
            vouchers: 2
        )
    }

    /// 首次返回进行中、第二次返回成功；全部为固定合成值。
    func getExportJob(jobId: UUID) async throws -> JobOut {
        pollCount += 1
        let running = pollCount < 2
        return JobOut(
            batchId: batchId.uuidString,
            downloadUrl: running ? nil : Self.downloadURL.absoluteString,
            errorMessage: nil,
            expiresIn: running ? nil : 300,
            jobId: Self.jobId.uuidString,
            jobType: "export",
            progress: running ? 50 : 100,
            status: running ? "running" : "succeeded"
        )
    }

    func downloadExport(from url: URL) async throws -> Data {
        guard url == Self.downloadURL else {
            throw ExportError.downloadFailed
        }
        return Self.syntheticZip
    }

    private static let syntheticZip: Data = {
        let base64 = "UEsDBBQAAAAAAAAAIQA0eVnjEQAAABEAAAALAAAAc3VtbWFyeS50eHRzeW50aGV0aWMgZXhwb3J0ClBLAQIUAxQAAAAAAAAAIQA0eVnjEQAAABEAAAALAAAAAAAAAAAAAACAAQAAAABzdW1tYXJ5LnR4dFBLBQYAAAAAAQABADkAAAA6AAAAAAA="
        return Data(base64Encoded: base64) ?? Data()
    }()
}
#endif
