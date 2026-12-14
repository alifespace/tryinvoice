# TryInvoice M5 连续执行入口

M1–M4 软件侧均已验收完成（M4.7 CI-14 174/174 通过，见 `docs/acceptance/M4.7-github-actions-validation.md`；M4 真机物理门禁留待 M5 TestFlight 一并验收）。
启动 M5 控制平面，使用同一条 Ralph 管线按依赖推进：

1. `M5.1-ios-share-extension`
2. `M5.2-app-store-readiness-and-e2e`

Planner 首轮须确认当前基线与工作区状态，创建建议不超过 5KB 的 `.ralph/agent/m5-progress.json`，只保存 Task/Subtask 状态、唯一 active 指针、最近检查点、失败/重规划计数、人工门禁状态与冷归档引用；创建 `.ralph/agent/archive/m5/` 保存详细证据。首次激活每个 Task 时才按需读取对应 Task 文档与相关设计章节，编译建议不超过 5KB 的 `.ralph/agent/m5-current-spec.md`。下游 Hat 只读取当前 Spec、热指针、白名单源码与证据引用。

已获连续自动授权的外部操作：M5.1–M5.2 在通过本地七项门禁、Critic 复核与 Finalizer 写入 `started:false` 检查点后，允许由 Planner 自动执行向专用 `ci/*` 分支的非强推并触发公开免费 `ios-ci.yml`（单 Task 最多自动 5 次尝试；失败或结果未知先按 SHA/run ID 对账再修复，禁止强推或删远端分支）。

以下事项未获得授权：配置或修改 GitHub Secrets、执行 TestFlight 签名打包上传、使用真机权限或对外分享、产生真实 OpenAI 费用、修改 Supabase/Render 生产/测试基础设施。当且仅当 M5.1–M5.2 的所有本地代码、脱敏样本回归与 `ios-ci.yml` 模拟器门禁全部完成，只剩 TestFlight 签名上传与真机全链路（含 M4.5/M4.7/M5.1/M5.2）人工门禁时，Planner 在热账本写明冻结候选、待配置 Secrets 清单、待执行步骤与清理方式后发布 `loop.cancel` 安全停机。取得 TestFlight 与真机验收回执后，使用同一 run 配置加 `--continue` 恢复收尾并发布 `LOOP_COMPLETE`。
