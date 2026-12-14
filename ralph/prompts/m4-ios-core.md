# TryInvoice M4 连续执行入口

M1-M3 已完成；M3.3 真实 GitHub Actions 回执见 `docs/acceptance/M3.3-github-actions-validation.md`。
启动 M4 控制平面，使用同一条 Ralph 管线按依赖推进：

1. `M4.1-test-backend-environment`
2. `M4.1-fix-deployment-bootstrap`
3. `M4.1-fix-supabase-jwks-auth`
4. `M4.2-ios-project-scaffold-and-ci`
5. `M4.3-ios-auth-network-and-account`
6. `M4.4-ios-offline-store-and-upload-queue`
7. `M4.5-ios-capture-import-and-ocr`
8. `M4.6-ios-review-and-templates`
9. `M4.7-ios-export-and-share`

Planner 首轮须确认 M3 的 `LOOP_COMPLETE`、提交基线和当前工作区文档变更，创建建议不超过 5KB 的
`.ralph/agent/m4-progress.json`，只保存 Task/Subtask 状态、唯一 active 指针、最近检查点、失败/重规划
计数、人工门禁状态与冷归档引用；创建 `.ralph/agent/archive/m4/` 保存详细证据。首次激活每个 Task
时才按需读取对应 Task 文档、`docs/environments/test-environment.md` 与相关设计章节，编译建议不超过
5KB 的 `.ralph/agent/m4-current-spec.md`。下游 Hat 只读取当前 Spec、热指针、白名单源码与证据引用。

恢复入口必须先读取 `docs/acceptance/M4.1-render-supabase-validation.md`、
`docs/acceptance/M4.2-github-actions-validation.md` 与最新 `m4-progress.json` 对账，保留已完成的迁移、
seed、Render Live 和 GitHub Actions 回执，不得重复消费真实资源。先完成两个 M4.1 修复 Task：建立
可复现的容器初始化入口，再实现 Supabase ES256/JWKS 鉴权并补齐真实测试账号冒烟；随后由 Critic/
Finalizer 收尾 M4.1/M4.2，满足依赖后继续 M4.3。M4.2 已有真实云端回执，不得再次触发同一 CI。

已获连续自动授权的外部操作：M4.3-M4.7 在通过本地七项门禁、Critic 复核与 Finalizer 写入 `started:false` 检查点后，允许由 Planner 自动执行向专用 `ci/*` 分支的非强推并触发公开免费 `ios-ci.yml`（单 Task 最多自动 5 次尝试；失败或结果未知先按 SHA/run ID 对账再修复，禁止强推或删远端分支）。

以下事项均未获得授权：再次重置 Supabase 密码，创建 Auth 用户或 Storage bucket，执行远端迁移，创建或修改 Render 服务，产生真实 OpenAI 费用，修改 GitHub Secrets，使用真机权限或对外分享。任何 Hat 不得自行实施这些操作。

当且仅当遇到上述未授权人工门禁（如真机权限/分享）或达到单 Task 5 次 CI 自动上限且整轮无其他独立工作时，Planner 在热账本写明冻结候选、完整待执行步骤、attempt 前置与清理方式后发布 `loop.cancel` 安全停机；GitHub Actions CI 已放开连续授权，不得因等待 `-03` 等 CI 授权而停机。取得人工回执后，用同一 run 配置加 `--continue` 恢复；Planner 对账后只在确已通过 Critic 的恢复场景发布 `review.accepted` 唤醒 Finalizer，禁止跳过未完成验收。

Swift 工程的真实编译、模拟器测试与 `.xcresult` 必须来自已授权 GitHub Actions；未运行不得填 pass。
端侧 OCR 只使用 Vision；金额、去重、配对、均分、小费、分组、命名、Excel 与 ZIP 仍由确定性程序
负责，禁止用 LLM 代替。测试样本必须合成或彻底脱敏，凭证与业务原文不得进入事件或归档。

每个可验收 Subtask 均须经过 Builder 七项门禁、Critic 独立复验和 Finalizer 冷归档。只有
两个 M4.1 修复 Task与 M4.1-M4.7 全部 accepted，Planner 才可发布 `LOOP_COMPLETE`。
