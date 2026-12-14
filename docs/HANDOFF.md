# TryInvoice 项目交接说明

> 更新时间：2026-11-22（Asia/Singapore）  
> 用途：供后续 Agent 在不丢失控制面状态、不重复消费真实资源的前提下继续推进项目。

## 1. 首要结论

- 项目当前位于 **M4**；M1–M3 已完成。
- M4.1、两项 M4.1 修复任务及 M4.2 已验收。
- 当前工作停在 **M4.3-G1：冻结 M4.3 S1/S2/S3 候选提交与复核推送参数**。
- M4.3-S1、S2、S3 均已完成本地准备，但 M4.3 仍为 `waiting_manual`，尚未取得真实 Swift 编译、模拟器 XCTest 与 `.xcresult` 回执。
- 本轮授权的 GitHub Actions Attempt 为 `M4-IOS-CI-20261122-02`。截至本文件生成时，目标 CI 分支没有 run，唯一一次授权尚未消费。
- Ralph 当前没有存活进程；`.ralph/loop.lock` 是失效锁。不得只因锁文件存在就判断 Ralph 仍在运行。

## 2. Git 与工作区快照

- 当前分支：`m4-real-gates-20261122`
- 当前 HEAD：`a984ae4`（`docs: authorize current M4.3 CI candidate`）
- M4.3 候选仍在工作区，尚未形成冻结提交。
- 工作区包含 M4.3 S1/S2/S3 的 iOS、CI workflow 和后端验证测试改动；不要清理、还原、暂存全部文件或重写历史。
- 禁止使用 `git add -A`、`git reset --hard`、强推或自动删除远端分支。
- 当前工作区详情必须以 `git status --short` 和 `.ralph/agent/archive/m4/M4.3-S3.md` 的冻结清单重新核对，不要仅依赖本文件中的快照。

最近的重要文档提交：

| Commit | 内容 |
| --- | --- |
| `a984ae4` | 授权当前 M4.3 S1/S2/S3 CI 候选 |
| `27931eb` | 记录 GitHub Actions Secrets 已就绪 |
| `9cb25ad` | 记录 M4.3 CI Attempt 与先审后发门禁 |
| `ffeb44e` | 明确 Ralph 规范优先级与 M4.3 接缝门禁 |
| `7f49914` | 记录 M4 测试环境真实门禁证据 |
| `57c4a90` | M4 测试环境启动与 JWKS 鉴权修复 |
| `3d66e01` | M4 测试后端与 iOS 工程骨架准备 |

## 3. M4 当前进度

| Task | 状态 | 说明 |
| --- | --- | --- |
| `M4.1-test-backend-environment` | `accepted` | Render、Supabase 测试环境真实证据已归档 |
| `M4.1-fix-deployment-bootstrap` | `accepted` | 容器确定性初始化与常驻启动已验收 |
| `M4.1-fix-supabase-jwks-auth` | `accepted` | Supabase ES256/JWKS 鉴权已验收 |
| `M4.2-ios-project-scaffold-and-ci` | `accepted` | 已有成功 Actions run `44928015203` |
| `M4.3-ios-auth-network-and-account` | `waiting_manual` | S1/S2/S3 本地 `prepared`；等待唯一一次真实 CI |
| `M4.4-ios-offline-store-and-upload-queue` | `pending` | 依赖 M4.3 accepted |
| `M4.5-ios-capture-import-and-ocr` | `pending` | 依赖 M4.4 |
| `M4.6-ios-review-and-templates` | `pending` | 依赖 M4.5 |
| `M4.7-ios-export-and-share` | `pending` | 依赖 M4.6 |

权威热账本：`.ralph/agent/m4-progress.json`。  
详细冷归档：`.ralph/agent/archive/m4/`。

## 4. M4.3 本地候选与门禁结果

M4.3-S3 的 Finalizer 归档记录如下：

- 后端测试：1,271 项通过。
- 覆盖率：97.14%。
- 最大圈复杂度：10。
- 本地七项门禁已通过。
- Swift 文件仅完成本地语法解析；本机没有完整 Xcode，因此这不等于真实编译通过。
- 候选原始工作区为 29 个路径，`+2816/-14`；按项目权威口径计算的手写业务与测试代码为 **2,398 行**。
- S3 新增测试为 417 行，满足新增测试 `< 450` 的规则。

### `DEC-M4.3-04` 是什么

`DEC` 是 **Decision（决策记录）** 的缩写。`DEC-M4.3-04` 表示 M4.3 的第 4 条显式决策，不是 Task、Subtask 或错误编号。

该决策的核心是：M4.3 为保持登录、会话、网络层、真实接缝测试和 CI 泄露防护的内聚性，采用规范允许的、不超过 20% 的技术性体积溢出，将 2,000 行建议值放宽至 2,400 行；最终按权威口径实测为 2,398 行，处于已登记的上限内。详细演进与最终口径见：

- `.ralph/agent/archive/m4/M4.3-S3-spec-v3.md`
- `.ralph/agent/archive/m4/M4.3-S3-v3-builder-01.md`
- `.ralph/agent/archive/m4/M4.3-S3-v3-critic-06.md`
- `.ralph/agent/archive/m4/M4.3-S3.md`

不要用原始 diff 总行数替代项目定义的“手写业务与测试代码”口径，也不要把自动生成文件、生成工具、配置或文档重新计入 Task 预算。

## 5. 当前 Ralph 控制面状态

- Run 配置：`ralph/runs/m4-ios-core.yml`
- Hat 配置：`ralph/hats/code-assist-m4.yml`
- 当前 Spec：`.ralph/agent/m4-current-spec.md`
- 当前 active：`M4.3-G1`
- 最新循环到达 iteration 148。
- 最新有效事件为 Planner 发布 `spec.ready`，要求 Builder 只做本地冻结提交和推送命令候选。
- Builder 尚未完成 G1，Critic 和 Finalizer 也尚未为本次冻结提交写入 checkpoint。
- `.ralph/loop.lock` 记录 PID `97583`，但该进程已经不存在，因此这是失效锁。
- 最新诊断日志只记录循环启动及两次上下文注入，没有留下明确异常堆栈；不要臆测退出根因。

Ralph 当前 4-Hat 配置：

| Hat | 后端 | 模型 | 强度 |
| --- | --- | --- | --- |
| Planner | `claude.mjs` | `sonnet` | `high` |
| Builder | `opencode.mjs` | `openai/gpt-6-luna` | `high` |
| Critic | `opencode.mjs` | `openai/gpt-6.2-sol` | `medium` |
| Finalizer | `opencode.mjs` | `openai/gpt-6.2-sol` | `medium` |

## 6. 已授权的唯一真实 CI 操作

项目所有者已经明确授权：

- 冻结当前 M4.3 S1/S2/S3 候选并提交。
- 推送到专用分支 `ci/m4-3-s1-s2-v5-20261122-02`。
- 消费 Attempt `M4-IOS-CI-20261122-02` 的唯一一次 GitHub Actions。
- 失败或结果未知时只做对账，不盲目重推、重新 dispatch 或 rerun。

截至交接时的远端只读核对：

- 目标分支对应的 `ios-ci.yml` Actions run 列表为空。
- 五个 Actions Secret 名称已经存在；只允许核对名称，严禁读取、输出或落盘值：
  - `TRYINVOICE_TEST_API_BASE_URL`
  - `TRYINVOICE_TEST_SUPABASE_URL`
  - `TRYINVOICE_TEST_SUPABASE_ANON_KEY`
  - `TRYINVOICE_TEST_EMAIL`
  - `TRYINVOICE_TEST_PASSWORD`

授权和生命周期细节见 `docs/acceptance/M4.3-github-actions-authorization.md`。

## 7. 后续 Agent 应按此顺序继续

1. 先阅读根目录 `AGENTS.md`、最新 `ralph-orca` skill、`.ralph/agent/m4-progress.json`、当前 Spec 与 M4.3-S3 最终归档。
2. 运行只读检查，确认没有存活 Ralph 进程，并再次确认 `.ralph/loop.lock` 的 PID 已失效。
3. 重新执行对应 Ralph 命令的 `--dry-run`。`ralph-orca` 要求每次向用户提供启动或续跑指令前都必须实际通过 dry-run。
4. 仅在确认是失效锁后移除该锁；不要删除其他 `.ralph` 状态。
5. 将续跑命令交给用户执行。除非用户再次明确要求 Agent 代执行，否则 Agent 不应自行启动 Ralph。
6. Ralph 恢复后应完成 `M4.3-G1`：
   - 按白名单逐项冻结 S1/S2/S3；
   - 生成唯一候选提交；
   - Critic 复核 repo、分支、完整 SHA、push 命令、制品与失败对账方案；
   - Finalizer 在热账本写入 Attempt、完整 SHA、目标分支、`started:false` 和清理边界；
   - Planner 才可执行唯一一次非强推。
7. push 后按完整 SHA、分支和 run ID 观察唯一 Actions；下载并核验 `ios-ci-diagnostics`、`build.xcresult`、`test.xcresult`。
8. 若 Actions 成功，Critic 必须确认真实 Swift 编译、模拟器 XCTest、四项 `LiveSeamTests` 未跳过、Secret 扫描成功以及两个 `.xcresult` 存在；随后 Finalizer 才能将 M4.3 标为 `accepted`。
9. 若失败或状态未知，保留远端分支和 run，先对账取证并 `task.replan`；本次授权不允许盲目重跑。
10. M4.3 accepted 后，使用同一 M4 Ralph 管线继续推进 M4.4–M4.7，不另起按 Task 拆分的常规 run。

## 8. 恢复命令说明

预期续跑命令是：

```bash
ralph run -c ralph/runs/m4-ios-core.yml -H ralph/hats/code-assist-m4.yml --continue --exclusive --idle-timeout 0
```

但后续 Agent **不得直接复制给用户后结束**。在再次提供该命令前，必须先：

- 核对当前进程和锁；
- 检查账本是否已被其他会话推进；
- 执行同配置的 `--dry-run`；
- 同步展示 `ralph-orca` 要求的 4-Hat 配置与 M4 各 Task 代码量预估。

## 9. 安全与基础设施注意事项

- `backend/.env.smoke` 是本地忽略文件，权限应保持 `0600`；不得读取或输出其中的值，除非用户针对具体必要操作重新授权。
- 任何 API Key、Token、数据库密码、测试账号密码、原始票据、完整 OCR 文本或预签名 URL 都不得进入仓库、日志、事件、归档或 CI Artifact。
- GitHub Secrets 已配置，不要重复设置或尝试读取值。
- Supabase/Render 当前测试环境已有真实门禁证据，不要重复执行迁移、seed、服务创建或密码重置。
- 此前数据库密码曾进入受控交互上下文；在 M4.3 的稀缺 CI 门禁完成并形成安全检查点后，应安排轮换数据库密码并同步 Render `DATABASE_URL`，但不得在当前 CI Attempt 中夹带该变更。
- 本机只有 Xcode Command Line Tools；真实 iOS 构建和模拟器测试必须使用 GitHub Actions macOS runner。
- 当前阶段不需要 Apple Developer 付费账号或数据线；TestFlight/App Store/真机签名阶段再处理。
- 架构偏好是 Cloudflare 优先、Supabase 次之、Docker 服务兜底；OpenAI 只能作为 Tier 2 兜底并经 Cloudflare Worker 网关调用，客户端不得直连。

## 10. 权威资料索引

- 项目规范：`AGENTS.md`
- 高层设计：`docs/hld.md`
- 详细设计：`docs/lld.md`
- 里程碑：`docs/milestones.md`
- M4.3 Task：`docs/tasks/M4.3-ios-auth-network-and-account.md`
- M4.3 CI 授权：`docs/acceptance/M4.3-github-actions-authorization.md`
- M4 热账本：`.ralph/agent/m4-progress.json`
- 当前 Spec：`.ralph/agent/m4-current-spec.md`
- 当前滚动摘要：`.ralph/agent/m4-rolling-scratchpad.md`
- M4.3-S3 最终本地证据：`.ralph/agent/archive/m4/M4.3-S3.md`
- M4 Run：`ralph/runs/m4-ios-core.yml`
- M4 Hats：`ralph/hats/code-assist-m4.yml`

## 11. 对后续 Agent 的行为边界

- 先核实现状，再行动；不要把本文件当作比实时账本更新的状态源。
- Antigravity/Codex 只负责文档、编排、只读诊断和根因定位，不直接修改主项目业务源码。
- 已冻结或已验收 Task 不得追加需求；返工应建立同里程碑 fix Task，新增功能按依赖进入新 Task 或新 Milestone。
- 用户负责启动 Ralph；未经明确要求，不要代替用户运行长程 Ralph 管线。
- 真实外部写入必须遵守“先审后发、写前 checkpoint、结果未知先对账”的规则。
- Metrics 是非侵入式观测平面，不得成为启动、验收、恢复或收尾依赖。
