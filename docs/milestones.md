# 智能报销助手 — 里程碑与任务拆解规划

> 本规划遵循全局规范：项目按 **里程碑（`M1`~`M5`）→ 任务（`Mx.y`）→ 子任务（`Mx.y-Sz`，执行阶段由 Ralph Planner 拆解）** 三级组织；每个 Task 预估代码改动量控制在 **≤ 2,000 行** 以内。

---

## 里程碑总览

| 里程碑 | 目标与可验收交付物 | 包含任务 |
| :--- | :--- | :--- |
| **M1：基础底座、契约与数据模型** | 完成仓库初始化、Supabase 数据库 Schema（含 `user_id` + RLS）、FastAPI 骨架与 OpenAPI 3.1 契约，预置 CMI 默认规则模板 | `M1.1`（保留已验收骨架）、`M1.4`、`M1.2`、`M1.3` |
| **M2：确定性规则引擎与单据识别管线** | 实现分层要素提取、确定性规则引擎、增量批处理管线及交易复核 API | `M2.1`、`M2.2`、`M2.3`、`M2.4`、`M2.5` |
| **M3：标准化导出引擎、完整后端闭环与 iOS 云端 CI 底座** | 实现 `openpyxl` 三级分组 Excel 生成器、规范重命名与 ZIP 打包导出、异步任务队列与集成测试，并建立无需本机完整 Xcode 的 GitHub Actions macOS 构建环境 | `M3.1`、`M3.2`、`M3.3` |
| **M4：测试环境与 iOS 客户端核心应用（采集→复核→导出）** | 建立低成本测试后端，并完成 SwiftUI iOS App：登录、离线存储、拍照/导入、后台直传、批次与交易复核、模板管理、ZIP 分享导出 | `M4.1`、`M4.2`、`M4.3`、`M4.4`、`M4.5`、`M4.6`、`M4.7` |
| **M5：Share Extension、稳定性打磨与 App Store 上架** | 完成系统分享扩展（微信/PDF 一键导入）、真实票据端到端验收、隐私清单与账号删除合规、TestFlight 上架 | `M5.1`、`M5.2` |

*(注：未来 Web 端可在 M5 完成后作为 `M6` 里程碑直接基于 `M1` 定义的 OpenAPI 契约启动，无需改动后端核心逻辑。)*

---

## M1：基础底座、契约与数据模型

> **执行调整记录（2026-11-21）**：原 `M1.1` 在 Ralph 执行中发现“后端骨架 + 数据库迁移/RLS”累计改动量紧贴 1,500 行上限，不利于独立验收和后续维护。依据 Task 不可变原则，原 `docs/tasks/M1.1-backend-scaffold-and-db.md` 保持不变并保留审计记录；已经由 Critic/Finalizer 验收的 `M1.1-S1` 后端骨架作为稳定基线，尚未验收的数据库迁移/RLS 范围由新 Task `M1.4-db-migration-and-rls` 承接。调整后的 Ralph 顺序为 `M1.4 → M1.2 → M1.3`；只有三者均独立验收，且 `M1.1-S1` 的既有证据完整保留，M1 才算完成。

### `M1.1-backend-scaffold-and-db`：后端工程初始化与多租户数据库迁移
- **目标**：搭建基于 `uv` + Python 3.14+ + FastAPI 的后端项目骨架，并在 Supabase PostgreSQL 中建立支持未来多用户的数据库 Schema 与 RLS 策略。
- **前置依赖**：无。
- **范围与约束**：
  - 初始化 Monorepo 目录结构（`backend/`、`ios/`、`contracts/`、`docs/`）及项目根目录 `AGENTS.md`。
  - 编写数据库迁移脚本，创建 `user_profiles`、`rule_templates`、`reimbursement_batches`、`raw_documents`、`transactions`、`transaction_documents`、`jobs` 7 张表。
  - 所有业务表强制包含 `user_id` 列与 RLS 策略；严禁硬编码密钥，全部通过 `.env` 注入。
- **验收标准**：
  - `uv run pytest` 可运行基础健康检查测试。
  - 迁移脚本可在本地/Supabase PostgreSQL 幂等执行，RLS 隔离单测通过（不同 `user_id` 无法互访数据）。

### `M1.4-db-migration-and-rls`：数据库迁移与多租户 RLS 独立验收
- **目标**：以已验收的 `M1.1-S1` 后端骨架为基线，独立完成并验收 PostgreSQL/Supabase 数据库迁移、幂等运行器与多租户 RLS 隔离。
- **前置依赖**：`M1.1-S1` 后端骨架已由 Critic/Finalizer 验收并完成代码量基线记录。
- **范围与约束**：
  - 承接原 `M1.1` 中尚未验收的数据库范围，不修改或重复实现已验收的健康检查、配置与质量工具链。
  - 创建 `user_profiles`、`rule_templates`、`reimbursement_batches`、`raw_documents`、`transactions`、`transaction_documents`、`jobs` 7 张表及约定索引。
  - 为业务表启用 RLS，按 `auth.uid()` 与 `user_id` 实现租户隔离；系统默认规则模板只允许普通用户读取，不允许修改。
  - 提供按文件独立事务执行、失败不回滚既往成功迁移、可重复运行的迁移运行器；测试仅使用安全的临时 PostgreSQL 或测试环境，不写入生产 Supabase。
- **验收标准**：
  - 迁移首次执行、重复执行、单文件直接重放与“后一迁移失败不回滚前一迁移”均有真实 PostgreSQL 测试证明。
  - 7 张表、列、索引和 RLS 策略与 `docs/lld.md` 一致；不同 `user_id` 无法读取或修改对方数据。
  - 后端测试、lint、类型检查、安全审计、覆盖率、复杂度与重复代码 7 项门禁全部通过；本 Task 代码量以 `M1.1-S1` 已记录基线为起点独立核算并满足项目红线。

### `M1.2-rule-template-dsl-and-cmi-seed`：规则模板 DSL 与 CMI 默认模板内置
- **目标**：实现规则模板 JSON Schema（Pydantic v2 模型）及校验器，并将 `CMI 报销规则` 作为系统内置默认模板写入数据库与版本控制。
- **前置依赖**：`M1.1-backend-scaffold-and-db`。
- **范围与约束**：
  - 定义 `RuleTemplateDSL`（包含 `expense_types`、`categories`、`region_hierarchy`、`compliance_rules`、`naming_and_export`）。
  - 编写 Seed 脚本写入 `cmi_default_v1`（`is_system_default = true`, `user_id = NULL`）。
  - 实现模板 CRUD 接口（`GET /templates`、`POST /templates`、`POST /templates/{id}/clone`、`PATCH /templates/{id}`），禁止修改系统默认模板。
- **验收标准**：
  - CMI 默认模板完整涵盖 `EAT`/`DRINK`/`TRANS`/`Others`/`UNKNOWN`、美洲范围内与大陆/HK/新加坡/其他范围外、小费剔除、多人均分、双向闭环与命名格式。
  - 模板克隆与校验单测全部通过。

### `M1.3-auth-storage-and-openapi-contract`：JWT 鉴权、对象存储预签名与 OpenAPI 契约导出
- **目标**：打通 Supabase Auth JWT 鉴权中间件、对象存储（R2/Supabase Storage）预签名上传/下载接口，并配置 OpenAPI 3.1 契约自动导出。
- **前置依赖**：`M1.1-backend-scaffold-and-db`。
- **范围与约束**：
  - 实现 `get_current_user` 依赖注入（解析 JWT `sub` 作为 `user_id`），支持 V1 本地开发/单用户配置。
  - 实现 `POST /batches`、`GET /batches`、`DELETE /batches/{id}`、`POST /batches/{id}/documents/presign`（含 `sha256_hash` 幂等秒传检测）与 `confirm`。
  - 增加 `DELETE /account` 接口框架（级联清理 DB 与存储）。
  - 编写脚本将 `openapi.json` 导出至 `contracts/openapi.json` 供 iOS 与未来 Web 端使用。
- **验收标准**：
  - 无效 JWT 请求返回 `401`；有效 JWT 可完成批次创建与预签名 URL 签发。
  - `contracts/openapi.json` 成功生成且通过 OpenAPI 3.1 校验。

---

## M2：确定性规则引擎与单据识别管线

> **执行调整记录（2026-11-21）**：原 `M2.3` 把纯规则、批处理持久化和交易复核 API 放在同一个 Task 中。Ralph 已独立验收 `M2.3-S1`、`M2.3-S2`，累计改动 709 行；未验收的 `M2.3-S3` 候选改动已达 676 行且最大圈复杂度为 17，再实施原计划 `S4` 后预计至少达到 1,716 行。该规划在当时的 1,500 行红线下已经超限，而且把纯规则、持久化编排和人工复核 API 三种职责混在同一 Task，导致无返工余量。依据 Task 执行冻结与超量拆分原则，原 `docs/tasks/M2.3-deterministic-rule-engine-part2.md` 保持不变作为审计记录；`M2.3` 的验收边界冻结为已通过的纯规则能力，未验收的批处理范围转交 `M2.4`，交易查询与人工修订范围转交 `M2.5`。后来全局上限调整为 2,000 行不追溯合并已经冻结的拆分；现存 S3 代码只能作为 `M2.4` 的未验收候选，必须重新经过 Planner 拆分及全部门禁，不得直接记为完成。

### `M2.1-document-extractor`：分层单据要素提取器（端侧 OCR 文本 / PDF / OpenAI-Codex API 兜底）
- **目标**：构建分层且可插拔的单据要素提取层：优先消费 iPhone `Vision` 端侧 OCR 文本与 `PyMuPDF` PDF 文本，复杂/低置信度场景通过 OpenAI / Codex API 兜底提取客观交易字段。
- **前置依赖**：`M1.3-auth-storage-and-openapi-contract`。
- **范围与约束**：
  - 定义 `DocumentExtractorProtocol` 接口及 `ExtractedDocument` Pydantic 输出结构（商户、日期时间、币种、原单金额、小费、人数/份数、卡号后四位、单号、是否含 Paid、机场代码、文档角色等）。
  - **Tier 1（零成本优先）**：PDF 使用 `PyMuPDF` 确定性提取；图片优先基于 `client_ocr_json` 执行确定性正则/版面解析。
  - **Tier 2（云端兜底）**：当 `client_ocr_json` 缺失、置信度低或结构化规则无法解析时，调用 OpenAI / Codex 兼容 API（文本或视觉接口）补全结构化字段。
  - 严禁在日志中打印完整银行卡号、证件号或税号。
- **验收标准**：
  - 使用 Mock VLM 响应与真实 PDF 样本（如 Uber/Grab PDF）单测通过，能准确区分 `invoice`、`payment_receipt`、`trip_application`、`irrelevant`。

### `M2.2-deterministic-rule-engine-part1`：确定性规则引擎（去重、配对与八达通/交通判定）
- **目标**：实现核心确定性处理逻辑的前半段：无关文件过滤、同凭证重拍去重、Invoice 与付款 Receipt 双向闭环配对及特殊交通判定。
- **前置依赖**：`M1.2-rule-template-dsl-and-cmi-seed`、`M2.1-document-extractor`。
- **范围与约束**：
  - 实现重拍去重算法（基于商户、日期时间、金额、流水号相似度 + `quality_score` 择优）。
  - 实现 Invoice + Receipt 配对算法（金额只计入一次，关联两张凭证，标为 `paired`；缺付款标 `missing_payment`；缺 Invoice 且非免除交通标 `missing_invoice`）。
  - 实现香港八达通与信用卡直刷公共交通的规则判定。
- **验收标准**：
  - 针对重拍图片、Invoice+Receipt 双图、八达通餐饮 vs 地铁、缺发票等边界用例的纯逻辑单测 100% 通过。

### `M2.3-deterministic-rule-engine-part2`：确定性规则引擎（均分、小费、地域分组与机场缺漏检查）
- **目标**：完成规则引擎后半段的纯逻辑能力：多人餐费均分、网约车小费剔除、三级地域分组、±1 天时区容差及往返机场 `TRANS` 缺漏检测。
- **前置依赖**：`M2.2-deterministic-rule-engine-part1`。
- **范围与约束**：
  - 按 `RuleTemplateDSL` 执行小费剔除（记录原额、小费、净车费与 `TIP_EXCLUDED` 标记）与多人餐费均分（`claim_amount` 取均分后金额）。
  - 实现 `category` → `region_scope` → `region_detail`（按币种）映射。
  - 结合 `trip_application` 提取的起止时间（±1 天容差）与目的地机场，检查 `TRANS_To<IATA>` / `TRANS_From<IATA>` 成对完整性，生成 `missing_alerts`。
- **验收标准**：
  - 小费、均分、地域映射、机场方向与缺漏告警等纯逻辑单测通过。
  - `M2.3-S1`、`M2.3-S2` 的 Critic/Finalizer 证据完整保留；不得把未验收的 S3 候选计入完成范围。

### `M2.4-batch-processing-pipeline`：增量批处理编排与持久化
- **目标**：把 M2.1 提取器与 M2.2/M2.3 纯规则串成可重复执行的批处理管线，并暴露 `POST /batches/{id}/process`。
- **前置依赖**：`M2.1-document-extractor`、`M2.2-deterministic-rule-engine-part1`、`M2.3-deterministic-rule-engine-part2` 已验收范围。
- **范围与约束**：
  - 仅提取 `ocr_status=pending` 的新增凭证，再基于批次内已完成凭证全量重算去重、配对、交易和机场缺漏告警。
  - 持久化交易、凭证关联、批次汇总与作业状态；重复调用保持幂等，失败时不得留下半写业务数据或泄露异常原文。
  - 已标记 `is_user_verified=true` 的交易及人工字段不得被覆盖或删除。
  - 现存未验收 S3 代码仅作为候选输入；Planner 必须按当前代码重新规划，优先拆开“提取/规则编排”与“持久化同步”，并将计划改动控制在 1,200 行以内，为返工保留至少 300 行余量。
  - 不包含交易查询/修订 API、导出、后台队列、数据库迁移或真实云端调用。
- **验收标准**：
  - 首次处理、无新增凭证重跑、增量补充凭证、人工确认保护、陈旧未确认交易清理、失败回滚与租户隔离的关键路径测试通过。
  - `POST /batches/{id}/process` 契约与 OpenAPI 一致；测试、lint、类型检查、安全审计、覆盖率、复杂度与重复代码 7 项门禁全部通过，最大圈复杂度不超过 10。
  - 本 Task 独立核算且总改动量不超过 2,000 行；未验收候选代码只有通过 Critic/Finalizer 后才可计入完成。

### `M2.5-transaction-review-api`：交易查询、人工修订与契约收口
- **目标**：提供处理结果的查询与人工复核写回能力，完成 M2 的后端 API 闭环。
- **前置依赖**：`M2.4-batch-processing-pipeline`。
- **范围与约束**：
  - 实现 `GET /batches/{id}/transactions`，返回三级分组交易、关联凭证、支付状态、规则标记及批次缺漏告警。
  - 实现 `PATCH /transactions/{tx_id}`，支持设计文档约定的分类、均分人数、小费、配对关系与备注修订；成功写回后设置 `is_user_verified=true`。
  - 所有读写强制鉴权与租户隔离；人工修订后再次执行 M2.4 处理不得覆盖已确认字段。
  - 更新并校验 `contracts/openapi.json`；只补关键 API/集成测试，不重复 M2.2/M2.3 的纯逻辑测试。
  - 不包含导出、后台任务队列、iOS UI 或新增规则能力；专业预估约 1,000 行，但这只是规划参考，不是门禁。Task 总改动量硬上限为 2,000 行，Planner 应根据实测复杂度保留合理返工余量。
- **验收标准**：
  - 未认证请求返回 `401`，跨租户资源不可见；查询分组和告警结构符合 LLD。
  - 人工修订可持久化并标记已确认，随后重跑处理仍保留修订结果；OpenAPI 导出与应用路由一致。
  - 7 项门禁全部通过，本 Task 独立核算且总改动量不超过 2,000 行。

---

## M3：标准化导出引擎、完整后端闭环与 iOS 云端 CI 底座

### `M3.1-excel-and-zip-exporter`：三级分组 Excel 生成器与规范命名 ZIP 打包
- **目标**：实现确定性导出引擎，生成符合 CMI 规范的 `.xlsx` 汇总表、标准化命名凭证副本及 `.processed_manifest.json`，打包为 ZIP 上传至对象存储。
- **前置依赖**：`M2.5-transaction-review-api`。
- **范围与约束**：
  - 使用 `openpyxl` 生成 Excel：包含全部 12 个标准列、三级分组结构、按币种 `SUM` 小计/合计公式、异常行高亮底色与批注、疑似漏交清单区块。
  - 按模板规则重命名凭证副本（含 `_invoice`/`_receipt` 后缀与 `TRANS_To/From<IATA>` 格式，金额使用 `<元-分>`）。
  - 打包为 ZIP 上传至对象存储 `exports/`，实现 `POST /batches/{id}/export` 与 `GET /jobs/{job_id}`。
- **验收标准**：
  - 导出的 `.xlsx` 在 Excel/Numbers 中公式计算无 `#REF!`/`#VALUE!` 错误，分组与文件命名 100% 符合 `报销/AGENTS.md` 规范。

### `M3.2-backend-e2e-and-deployment-config`：后端异步任务稳定性与云端部署配置
- **目标**：完善后台异步任务执行（防并发重复触发、失败重试与状态更新）及后端容器化/部署配置。
- **前置依赖**：`M3.1-excel-and-zip-exporter`。
- **范围与约束**：
  - 添加 `Dockerfile`、环境变量模板（`.env.example`）与健康检查端点。
  - 编写完整后端 API 集成测试：创建批次 → 上传多张模拟单据（含重拍、双凭证、小费、缺机场）→ 处理 → 人工微调 → 导出 ZIP → 校验 ZIP 内容。
- **验收标准**：
  - 后端全套单测与集成测试通过，无敏感信息泄露至日志。

### `M3.3-ios-cloud-ci-foundation`：iOS 云端构建与模拟器测试基础设施
- **目标**：在本机仅安装 Xcode Command Line Tools、无法安装完整 Xcode 的约束下，建立私有 GitHub 仓库与 GitHub Actions macOS/Xcode CI 底座，为 M4–M5 的 SwiftUI 工程提供确定性工程生成、云端编译、模拟器测试和验收制品。
- **前置依赖**：`M3.2-backend-e2e-and-deployment-config`。
- **范围与约束**：
  - 配置私有 GitHub 远端与 `.github/workflows/ios-ci.yml`；若尚未获得创建远端仓库的用户授权，只提交可审查配置并将远端创建记录为人工门禁，严禁擅自创建公开仓库。
  - 采用成熟的 XcodeGen 管理可复现 Xcode 工程；CI 使用明确固定的 GitHub macOS runner、Xcode 版本和镜像实际提供的 iOS Simulator，禁止依赖漂移的 `latest` 隐式版本。
  - 在 M4.1 工程尚未出现时运行 Xcode/Simulator/XcodeGen 工具链探针；检测到 `ios/project.yml` 与共享 Scheme 后，自动执行工程生成、`xcodebuild build-for-testing` 和 `xcodebuild test-without-building`。
  - 上传 `.xcresult`、构建日志和失败截图作为 CI Artifact；不得上传 DerivedData、签名文件、API Key、测试账号密码、原始票据或其他敏感数据。
  - 本 Task 只建立无签名的 Simulator CI，不配置 App Store 证书、Provisioning Profile、TestFlight 或生产发布；真实相机、相册、Share Extension 和系统分享验收保留至 M4/M5 的真机测试。
- **验收标准**：
  - GitHub Actions macOS job 实际通过工具链探针并输出 Xcode、Swift、SDK 与可用 Simulator 版本；Workflow 语法检查通过。
  - 当 iOS 工程存在时，CI 能从 `ios/project.yml` 全新生成工程并在固定 Simulator 上完成构建与测试，不依赖本机完整 Xcode。
  - 失败运行可下载 `.xcresult`、日志与截图定位问题，仓库及 Artifact 中不含任何凭证或用户敏感资料。

---

## M4：测试环境与 iOS 客户端核心应用（采集→复核→导出）

### `M4.1-test-backend-environment`：低成本测试后端与远端冒烟环境
- **目标**：基于现有 Dockerfile 在 Render Free 建立非生产测试后端，接入既有 Supabase 测试数据库和对象存储，为 iOS 联调提供 HTTPS 基地址。
- **前置依赖**：`M3.2-backend-e2e-and-deployment-config`。
- **范围与约束**：只提交可审查的部署声明、脱敏环境变量清单和合成数据冒烟脚本；真实 Render 服务创建、GitHub 授权和 Secrets 注入须先登记 attempt ID 并经项目所有者授权。禁止生产数据和真实票据。
- **验收标准**：远端健康检查、鉴权拒绝、测试账号鉴权以及合成数据最小 API 链路通过；仓库和日志不含凭证。

### `M4.1-fix-deployment-bootstrap`：测试容器确定性启动与自动初始化
- **目标**：修复 Render Docker Command 不解释复合 shell 命令导致迁移后进程退出的问题，建立自动执行迁移、seed 并常驻启动 Uvicorn 的单一容器入口。
- **前置依赖**：`M4.1-test-backend-environment` 的真实迁移、seed 与部署诊断证据。
- **范围与约束**：只修复 Docker 启动、初始化顺序、失败退出与信号传递；不修改认证、业务 API、表结构或 iOS 客户端。预估约 330 行（功能/配置 180、测试 150）。
- **验收标准**：冷启动和重复启动均可自动完成幂等初始化并进入 Live；任一初始化步骤失败时 API 不启动，日志不泄露凭证。

### `M4.1-fix-supabase-jwks-auth`：Supabase ES256/JWKS 鉴权兼容
- **目标**：支持 Supabase 新版 ECC P-256 / ES256 Token 与 JWKS 密钥轮换，完成真实测试账号鉴权门禁。
- **前置依赖**：`M4.1-fix-deployment-bootstrap`。
- **范围与约束**：使用成熟 JWKS 能力验证签名、算法、issuer、audience、过期时间和 subject；实现有界缓存、超时、轮换刷新与脱敏错误边界。预估约 650 行（功能 350、测试 300）。
- **验收标准**：有效 Token 能访问受保护 API，异常 Token 均被拒绝，跨租户隔离保持有效；真实鉴权和合成数据最小 API 冒烟通过。

### `M4.2-ios-project-scaffold-and-ci`：SwiftUI 工程骨架与真实云端编译
- **目标**：使用 XcodeGen 创建 iOS 17+ SwiftUI 工程、共享 Scheme、基础导航与测试 Target，并让现有 GitHub Actions 执行真实构建和模拟器测试。
- **前置依赖**：`M3.3-ios-cloud-ci-foundation`。
- **范围与约束**：只建立工程、App 壳层、配置注入边界和测试骨架，不提前实现登录、存储或业务页面；禁止签名和 App Store 配置。
- **验收标准**：从 `ios/project.yml` 全新生成工程，并在固定的 iPhone 16 / iOS 18.5 Simulator 上通过 `build-for-testing` 与 `test-without-building`。

### `M4.3-ios-auth-network-and-account`：Supabase 登录、契约网络层与账号管理

> **执行复核记录（2026-11-22）**：对基线 `7f49914cc0452320ce1caf56f4808f1eb02d511a` 上的 S1/S2 冻结候选重新按当前权威口径核算：手写业务代码改动 898 行、测试代码 982 行，计入 Task 预算共 1,880 行；自动生成 API 类型 118 行、确定性生成工具 235 行、工程配置 13 行和文档 19 行不计入 Task 预算。该候选未超过 2,000 行，无需登记溢出例外或拆分 Task；原始 diff 仍须在验收报告中如实记录为新增 2,253 行、删除 12 行。S1/S2 当前仅证明单组件离线准备完成，不等同于 M4.3 可交付。最终验收必须在同一冻结提交上完成组合接缝：Supabase 测试账号建立会话并恢复、会话向 APIClient 提供 Bearer Token、受保护的最小 API 返回成功、Token 失效进入可恢复登录状态，并由 GitHub Actions 提供真实 Swift 编译、模拟器 XCTest 与 `.xcresult`。真实操作前由 Planner 登记 attempt ID、提交 SHA、目标分支和 Secrets 前置；GitHub Actions 持有编译测试生命周期并生成制品，异常或结果未知时按 SHA/run ID 对账，禁止盲目重跑。
>
> 本次外部操作授权与入口检查见 `docs/acceptance/M4.3-github-actions-authorization.md`。Attempt `M4-IOS-CI-20261122-02` 已获一次推送与一次 Actions 触发授权，但当前入口为 `not_ready`：既有 workflow 未注入测试账号，仓库尚无对应 Actions Secret 名称，Planner 必须先在原 Task 范围内补齐最小真实接缝测试并重新经过本地复核，禁止立即消费 CI 机会。
>
> **后续状态**：S3 本地候选及五个 Actions Secret 已准备完成；由于 S3 是原授权后的新增候选，入口现为 `secrets_ready_candidate_reauth_required`。项目所有者须明确授权当前 S1/S2/S3 冻结清单后，Planner 才能登记完整 SHA 并消费唯一一次 push/Actions。
>
> **当前授权状态**：项目所有者已明确授权当前 S1/S2/S3 冻结候选使用 Attempt `M4-IOS-CI-20261122-02` 执行唯一一次专用分支非强推和 Actions；五个 Secret 名称齐全，目标分支与既有 run 均无冲突。入口为 `authorized_ready_for_ralph_checkpoint`，仍须由 Ralph完成提交 SHA/哈希冻结、Critic 参数复核和热账本 write-ahead checkpoint 后才可推送。

- **目标**：实现单账号邮箱/密码登录、会话恢复与刷新、OpenAPI 强类型网络层、Bearer JWT 注入及账号删除入口。
- **前置依赖**：`M4.1-test-backend-environment`、`M4.1-fix-deployment-bootstrap`、`M4.1-fix-supabase-jwks-auth`、`M4.2-ios-project-scaffold-and-ci`。
- **范围与约束**：优先复用官方 Supabase Swift 与 Swift OpenAPI 工具链；不提供公开注册、团队或多账号切换；测试密码只存 GitHub/平台 Secrets。
- **验收标准**：模拟器可登录测试账号、重启恢复会话、访问受保护 API，并在未认证或 Token 失效时进入可恢复登录状态。

### `M4.4-ios-offline-store-and-upload-queue`：SwiftData 离线批次与幂等上传队列
- **目标**：建立 `SwiftData` 本地模型、只读 RawVault 沙盒、离线批次管理和基于 SHA-256 的后台直传队列。
- **前置依赖**：`M4.3-ios-auth-network-and-account`。
- **范围与约束**：本 Task 只处理本地持久化、批次同步、预签名上传/确认和重试状态机；不包含相机、相册、OCR 或复核 UI。
- **验收标准**：离线创建批次与导入合成文件后重启不丢失，恢复网络后完成幂等上传且不会覆盖原始文件。

### `M4.5-ios-capture-import-and-ocr`：文档扫描、相册/PDF 导入与端侧 OCR
- **目标**：实现 VisionKit 连拍扫描、相册多选、PDF 导入与 Vision 端侧离线 OCR，并接入 M4.4 的本地文件和上传队列。
- **前置依赖**：`M4.4-ios-offline-store-and-upload-queue`。
- **范围与约束**：OCR 使用 `VNRecognizeTextRequest` `.accurate` 模式；原始文件不可变；模拟器使用合成夹具，真实相机验收保留人工门禁。
- **验收标准**：导入 5 张合成小票和 1 个 PDF 后均保存、生成 OCR 结构并进入上传队列；真机连拍另行登记验收。

### `M4.6-ios-review-and-templates`：交易复核、异常提示与模板管理
- **目标**：实现三级分组交易列表、异常告警、凭证查看、人工修订以及默认模板复制和编辑。
- **前置依赖**：`M2.5-transaction-review-api`、`M4.5-ios-capture-import-and-ocr`。
- **范围与约束**：客户端只展示和提交服务端契约，不复制确定性业务规则；图片使用预签名下载，不持久化敏感 URL。
- **验收标准**：修改分类、均分人数、小费或备注后，界面状态与服务端返回一致；默认模板保持只读，自定义副本可编辑。

### `M4.7-ios-export-and-share`：导出轮询、下载预览与系统分享
- **目标**：完成导出闭环：触发导出、轮询任务、下载 ZIP、预览 Excel/文件并通过系统 Share Sheet 分享或保存。
- **前置依赖**：`M3.1-excel-and-zip-exporter`、`M4.6-ios-review-and-templates`。
- **范围与约束**：下载使用短期预签名 URL 和本地临时目录；退出或过期后清理缓存；真实微信分享与真机路径保留人工门禁。
- **验收标准**：模拟器完成合成数据导出、下载、预览与 Files 分享；真机完成“采集 → 复核 → 导出 ZIP”人工验收。

---

## M5：Share Extension、稳定性打磨与 App Store 上架

### `M5.1-ios-share-extension`：系统 Share Extension（从外部 App 一键导入账单）
- **目标**：新增 iOS Share Extension，支持用户在 Uber、Grab、微信、邮件或 Files 中将 PDF 账单或截图直接分享进本 App 指定批次。
- **前置依赖**：`M4.5-ios-capture-import-and-ocr`。
- **范围与约束**：
  - 配置 App Group 共享容器，Share Extension 接收图片/PDF 后写入共享队列，主 App 唤醒后自动入库并上传。
- **验收标准**：
  - 在 Files 或邮件 App 中点击 PDF 账单的“分享 → 报销助手”，可选择目标批次并完成入库。

### `M5.2-app-store-readiness-and-e2e`：App Store 审核合规、隐私清单与真实样本验收
- **目标**：完成 App Store 上架前的所有合规检查与真实历史报销数据回归验收。
- **前置依赖**：`M3.2-backend-e2e-and-deployment-config`、`M4.7-ios-export-and-share`、`M5.1-ios-share-extension`。
- **范围与约束**：
  - 补全 `PrivacyInfo.xcprivacy`、相机/相册权限文案（Info.plist）、账号删除流程自测。
  - 使用脱敏后的真实出差/餐费凭证集运行全链路回归测试，对比手工/旧脚本输出核验金额与文件命名一致性。
  - 整理 TestFlight 打包配置与 App Store 提审元数据清单。
- **验收标准**：
  - Archive 构建与 TestFlight 上传成功；真实样本对账金额零误差、App Store 审核合规项自查 100% 通过。
