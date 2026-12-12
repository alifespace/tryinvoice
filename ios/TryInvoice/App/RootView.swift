import SwiftUI

struct RootView: View {
    let environment: AppEnvironment
    @StateObject private var viewModel: AuthViewModel
    @Environment(\.scenePhase) private var scenePhase

    init(environment: AppEnvironment) {
        self.environment = environment
        _viewModel = StateObject(
            wrappedValue: AuthViewModel(
                authService: environment.authService,
                deleteAccount: environment.deleteAccount,
                configurationError: environment.authConfigurationError,
                clearLocalCache: environment.clearLocalCache
            )
        )
    }

    var body: some View {
        NavigationStack {
            Group {
                switch viewModel.state {
                case .restoring:
                    ProgressView("正在恢复登录状态…")
                case .signedOut, .signingIn, .failed(_):
                    LoginView(viewModel: viewModel)
                case .deletingAccount:
                    ProgressView("正在删除账号…")
                case let .signedIn(email):
                    VStack(spacing: 12) {
                        Text("TryInvoice")
                            .font(.largeTitle)
                        Text("发票管理即将开始")
                            .font(.body)
                        NavigationLink("账号") {
                            AccountView(viewModel: viewModel, email: email)
                        }
                        .accessibilityIdentifier("home.account")
                        if let pipeline = environment.importPipeline,
                           let store = environment.captureStore {
                            NavigationLink("导入票据") {
                                CaptureView(pipeline: pipeline, store: store)
                            }
                            .accessibilityIdentifier("home.capture")
                        }
                        if let reviewServices = environment.reviewServices,
                           let store = environment.captureStore {
                            NavigationLink("复核") {
                                BatchListView(store: store, services: reviewServices)
                            }
                            .accessibilityIdentifier("home.review")
                        }
                        if let reviewServices = environment.reviewServices {
                            NavigationLink("模板") {
                                TemplateListView(api: reviewServices.templateAPI)
                            }
                            .accessibilityIdentifier("home.templates")
                        }
                        if let error = viewModel.displayError {
                            Text(error.userMessage)
                                .font(.callout)
                                .foregroundStyle(.red)
                        }
                    }
                    .task { await runUploadQueue() }
                    .task { await drainSharedImports() }
                    .onChange(of: scenePhase) { _, phase in
                        guard phase == .active else { return }
                        Task { await drainSharedImports() }
                    }
                case .accountDeletedCleanupPending:
                    AccountView(
                        viewModel: viewModel,
                        email: viewModel.accountEmail ?? ""
                    )
                }
            }
            .navigationTitle(viewModel.navigationTitle)
        }
        .task { await viewModel.restore() }
    }

    /// 登录后与每次回到前台时消费共享队列；消费器自身防重入。
    private func drainSharedImports() async {
        guard let consumer = environment.sharedImportConsumer else { return }
        _ = await consumer.drain()
    }

    /// 登录后才启动上传队列；视图消失时 `.task` 取消，队列随之停止。
    private func runUploadQueue() async {
        guard
            let queue = environment.uploadQueue,
            let connectivity = environment.connectivity
        else {
            return
        }
        await queue.run(connectivity: connectivity)
    }
}
