# Slink2 OAuth 对接

> 本文是 Slink2 Web 与浏览器扩展对接 OAuth provider 的长期维护文档。
> 记录 Authx OIDC 与 GitHub OAuth 的现状、环境配置、统一接入约定和上线检查。
>
> 状态：Authx Web / 扩展登录已实现；GitHub provider 与统一扩展 broker 是后续改造目标，
> 尚未实现。Authx 作为集中身份中心是长期候选架构，安全与运维评估尚未完成。
> 实现状态或架构决策变化时同步更新本文。

## 1. 设计目标

- Slink2 不保存用户密码。OAuth provider 负责用户认证，Slink2 负责本地用户、
  Web session 与扩展 API key。
- 支持 Authx OIDC 与 GitHub OAuth；每个部署环境通过运行时配置决定当前启用的
  provider。**当前约定是每个环境只启用一个 provider**；未来若要在同一环境开放多个
  provider，需明确更新登录页、路由 allowlist 和扩展授权协议。
- provider 凭据、issuer / authorize URL、token endpoint 等属于服务端配置，不由扩展
   依据自身构建环境猜测或携带 client secret。
- 使用 `(strategy, uid)` 保存 provider 身份；不同 provider 的 uid 不互相替代。
- API 的最终凭据由 Slink2 签发，不把 Authx 或 GitHub access token 当作业务 API 凭据。

## 2. 环境模型

一个扩展环境 profile 对应一个 Slink2 服务实例。扩展选择 profile 后，所有授权和业务
请求都发往该 profile 的 Slink2 `origin`；由服务端返回或处理该环境启用的 provider。
扩展不再自行拼接 Authx / GitHub authorize URL，也不在 bundle 内配置 provider secret。
这样 OAuth provider 与 API origin 不会选错环境。

| 环境 | Slink2 origin | 当前 / 首期启用 provider | OAuth 服务端配置 |
|---|---|---|---|
| 本地开发 | `http://localhost:4004` | Authx | Authx `http://localhost:4000` |
| 本地生产 | `https://slink2.s` | Authx | Authx `https://authx.s` |
| 正式生产（Fly.io） | `https://slink2.fly.dev` | GitHub | GitHub OAuth App |

本地生产的 `slink2.s` 需要本机信任其 HTTPS 证书。正式生产初期只启用 GitHub；将来
若要在正式生产启用 Authx，需在服务端注册并配置 Authx 客户端，再调整该部署的
provider 选择。扩展仍只需选择“正式生产”环境。

运行时配置建议使用明确的 provider 名称，例如 `SLINK_AUTH_PROVIDER=authx` 或
`SLINK_AUTH_PROVIDER=github`。本地开发与本地生产设为 `authx`，正式生产设为
`github`。生产配置缺失、值不支持或缺少当前 provider 必需的凭据时应 fail fast，
不能静默回退到另一个 provider。

两种策略都需要在应用代码中声明，供 AshAuthentication 编译和生成对应动作；运行时
provider 选择负责：

1. 登录页只展示当前启用的 provider；
2. 禁用 provider 的登录发起与 callback 路由都拒绝请求；
3. 扩展授权入口只使用当前服务实例的 provider；
4. OAuth 相关配置只读取当前启用 provider 所需的密钥。

只隐藏按钮不足以关闭 provider，必须同时限制直接访问的登录与 callback 路由。

## 3. 共同的本地身份与 session 规则

- `users.email` 是 Slink2 的业务邮箱；`user_identities` 保存 provider 名称与 provider
  用户 ID。现有表结构可存储 Authx 和 GitHub 身份，切换 provider 预计无需 schema
  migration。
- 同一 provider 的稳定 uid 再次登录应回到同一个 Slink2 用户；不要使用 GitHub login
  名称、显示名或头像作为身份主键。
- GitHub 与既有 Authx 用户只有在 GitHub 返回的 **primary verified email** 与本地邮箱
  一致时才自动关联。没有 primary verified email 时拒绝新登录；不得按用户名猜测或
  自动合并。
- 邮箱无法匹配的旧账号需要人工恢复 / 关联流程，不能让其静默创建一个看似相同的新账号。
- provider 切换影响新登录，不自动撤销已有 Slink2 session；旧 session 按本地 token
  生命周期自然过期。若因安全事件需立即下线，应另行执行 session token 撤销。
- 登录用 provider token 不作为 Slink API key。确认不需要调用 provider API 后，应尽量
  缩短其保留时间，并评估清理旧 Authx token 的操作；不要仅为切 provider 删除用户或
  `user_identities` 关系。

## 4. Authx（OIDC）

### 4.1 Web 登录：当前实现

Authx 是 OIDC Provider。Web 使用 Authorization Code + S256 PKCE：

```text
GET /auth/user/authx
  → AshAuthentication 生成 state / nonce / code_verifier
  → Authx authorize（openid email）
  → /auth/user/authx/callback
  → 服务端兑换 code、验证 ID Token
  → 按 (strategy=authx, sub) 关联或创建 Slink2 用户
  → 写入 Slink2 session token
```

`/sign-in` 是登录入口 / 失败落点；return_to 只接受站内路径。

### 4.2 当前配置

当前配置入口位于 `config/runtime.exs`，主要变量为：

| 变量 | 用途 |
|---|---|
| `SLINK_OIDC_CLIENT_ID` | Authx OIDC client ID |
| `SLINK_OIDC_BASE_URL` | Authx issuer，例如本地开发 `http://localhost:4000` |
| `SLINK_OIDC_REDIRECT_URI` | Ash OIDC redirect URI base；当前 callback 为 `/auth/user/authx/callback` |
| `SLINK_OIDC_AUTHORIZATION_URL` | 登录后展示的 Authx 应用授权 / 管理链接 |

生产部署只在 provider 选择为 Authx 时要求 Authx 相关配置；正式生产首期选择 GitHub，
不应因 Authx 未配置而无法启动。

本地开发 Authx client 当前配置在 `_local/authx/config/dev.exs`，client 使用公开客户端
方式，scope 为 `openid email`。Authx 适配器使用 Assent Finch adapter，见
`config/config.exs`。

### 4.3 扩展登录：当前实现与目标

当前扩展直接打开 Authx authorize endpoint，生成 state / nonce / PKCE verifier；Authx
回调到 Chrome `chromiumapp.org` URI，然后扩展把 authorization code 交给 Slink2
`/api/extension/authx`。Slink2 后端兑换并校验 OIDC 响应，再签发 Slink API key。
此流程在当前 Authx 环境下可用，但要求扩展构建配置 Authx issuer 和 client ID。

为了与 GitHub 接入一致，目标是改成 **统一的服务端 broker 流程**：扩展只选择 Slink2
环境并访问该环境的授权入口；provider authorize URL、client ID、secret 和 provider
callback 都由 Slink2 服务端管理。授权成功后服务端以短时、一次性的 grant 将结果交回
扩展，扩展再兑换 Slink API key。grant 需绑定 state / 扩展 callback、短时失效、一次
消费，不能携带 provider access token。该改造尚未实现；在完成前当前扩展仍按 Authx
专用流程运行。

## 5. GitHub OAuth

### 5.1 Web 登录方案

项目已安装的 AshAuthentication / Assent 提供 GitHub OAuth2 strategy，可在 `User`
资源中声明 GitHub provider 和对应注册动作，沿用现有 `user_identities`、Slink session
与登录成功 / 失败处理。GitHub OAuth **不是 OIDC**：不会使用 OIDC issuer、nonce 或
ID Token；主要依据是 GitHub user API 返回的稳定用户 ID。

建议授权 scope 仅限读取 profile 和 email（Assent GitHub 默认
`read:user,user:email`）。用户邮箱可能是私有的；必须通过 email API 读取 primary 邮箱
及其 verified 状态，并只将验证通过的 primary email 用于 Slink2 注册或账号关联。

GitHub OAuth App 需要配置 Slink2 服务端 callback。生产 callback 应使用正式的 HTTPS
域名；如果 OAuth App 的 callback 配置限制不能覆盖多个环境，应分别为确实要启用
GitHub 的环境登记 OAuth App / callback。当前约定本地生产仍用 Authx，GitHub 首期只在
正式生产启用。

### 5.2 服务端密钥

GitHub client ID、client secret 与 callback URL 只保存在 Slink2 服务端运行时配置中，
例如 `SLINK_GITHUB_CLIENT_ID`、`SLINK_GITHUB_CLIENT_SECRET`、
`SLINK_GITHUB_REDIRECT_URI`。具体变量名需在实现时与 `config/runtime.exs` 及
`Slink.Secrets` 一起确定。扩展不得包含 client secret。

### 5.3 扩展 broker

GitHub 授权必须通过后端完成 code exchange，因为 GitHub client secret 不能放入扩展。
后端在 GitHub callback 完成用户身份校验后签发一次性 grant，再重定向到扩展固定
callback；扩展验证 state 并以 grant 向同一 Slink2 origin 兑换 Slink API key。provider
access token 不返回给扩展。

Authx 扩展登录也应逐步迁移到相同的 broker 契约，使扩展只需配置每个 Slink2 环境的
`origin`，不必再分别管理 `authxIssuer`、OIDC client ID 或 provider 的 OAuth 端口。
这意味着现有 `/api/extension/authx` 与扩展直连 Authx 的流程需要迁移；应为迁移期定义
兼容 / 下线策略，避免旧 endpoint 在 provider 已禁用后仍可使用。

## 6. 环境变量与部署检查

| 部署环境 | provider 选择 | 必需的 provider 配置 |
|---|---|---|
| 本地开发 | Authx | Authx client ID、issuer、redirect URI |
| 本地生产 | Authx | Authx client ID、issuer、redirect URI |
| 正式生产（首期） | GitHub | GitHub client ID、client secret、callback URI |

所有环境仍需配置 Slink2 自身的 `SECRET_KEY_BASE`、`TOKEN_SIGNING_SECRET`、
`DATABASE_URL` 等运行配置。切换 provider 时：

1. 先登记并验证 provider callback 与授权 scope；
2. 在目标实例设置 provider 选择和对应密钥，确认启动校验通过；
3. 验证登录页只显示当前 provider，禁用 provider 的 authorize / callback 直接请求被拒绝；
4. 验证首次注册、重复登录、旧 Authx 账号 verified-email 关联和异常邮箱处理；
5. 验证退出、return_to、扩展一次性 grant / 重放拒绝及 API key 签发；
6. 确认现有 Slink session 按约定继续有效，不误将它们当作 provider session 撤销。

## 7. 长期架构选项：Authx 作为集中身份中心

除了每个业务应用分别对接 GitHub 等 provider，另一个长期理想模型是让 Authx 成为统一
身份中心：用户在 Authx 注册，或由 Authx 接入 GitHub 等上游 provider 登录；Slink、Eim
等业务应用只把 Authx 当作 OIDC provider。业务应用保留自己的用户资料、授权和业务数据，
但不各自实现 GitHub OAuth、provider 凭据管理和账号关联。

```text
当前 / 过渡模型：
用户 → Slink OAuth 集成 → GitHub 或 Authx → Slink 本地身份

集中身份模型：
用户 → Slink / Eim → Authx → 本地账号或 GitHub 等上游身份
                    Authx OIDC claims → 各业务应用自己的本地身份与授权
```

### 7.1 两种模型比较

| 方面 | 业务应用直接对接 provider | Authx 集中身份中心 |
|---|---|---|
| 业务应用复杂度 | 每个应用各自维护 provider 配置、callback、账号关联与测试；provider 增多时重复工作 | Slink、Eim 等只对接 Authx OIDC；provider 接入集中在 Authx |
| 身份策略 | 各应用可能产生不同的邮箱验证、关联、退出和安全策略 | 注册、上游身份关联、验证策略更集中，便于统一审计与控制 |
| 凭据与 token | provider secret 分布在多个业务服务；各应用可能保存 provider token | GitHub 等上游凭据集中在 Authx；业务应用原则上只消费 OIDC 身份 claims |
| 可用性与影响面 | 单个 provider 或业务应用故障相对局部 | Authx 成为所有业务应用登录的关键依赖；故障或被攻破会同时影响多个应用 |
| 运维和资源 | 各服务承担各自的授权请求和安全维护 | 认证流量、监控、密钥轮换、备份、容量和事故响应集中到 Authx，需保证其资源与可用性 |
| 当前适用性 | 适合 Authx 尚未完成安全验证时，先让正式生产使用已选定的 provider | 适合作为目标架构，但应在 Authx 通过安全和运维验收后再承载正式用户 |

### 7.2 建议的演进路径

**建议把 Authx 集中身份中心作为目标架构，但不要因为架构更集中就提前把未经严格验证的
Authx 作为正式生产登录的单点。** 集中化减少重复集成，不会自动提升认证安全；Authx
本身的漏洞、错误配置或资源故障会扩大到 Slink、Eim 等所有依赖方。

1. **近期隔离风险**：正式生产首期按环境模型直接启用 GitHub；本地开发和本地生产继续用
   Authx。保持 Slink2 对身份的持久化使用 `(provider, uid)`，旧 Authx 用户只有经过验证
   的邮箱匹配才自动关联。
2. **建立 Authx 验收门槛**：在独立 staging / 低风险环境先部署 Authx，避免一开始就让
   测试暴露生产用户数据或生产密钥。完成独立安全审查、威胁建模和针对 OIDC/OAuth
   关键流程的测试；核实授权码一次性、state / nonce / PKCE、redirect URI 精确校验、
   token 签名与密钥轮换、会话与 cookie、安全的身份关联、限流、审计和恢复流程。
3. **验证运维能力**：评估认证流量下的 CPU / memory / 数据库连接和第三方 provider
   延迟；为 Authx 明确容量、可用性目标、备份 / 恢复、告警、值班和故障回滚方案。认证
   服务的日志必须可用于调查，但不得记录 authorization code、access / refresh token、
   client secret、完整 ID Token 或不必要的原始邮箱 / 用户 claims。监控登录成功 / 失败、
   callback 校验拒绝、provider 超时、账号关联与管理操作等事件，并配置异常告警。
4. **小范围试运行**：安全与资源门槛通过后，先让内部账号或可控用户使用 Authx；持续观察
   安全事件、错误率、延迟和资源占用，并验证回滚到原 provider 的操作。
5. **再迁移正式入口**：确认通过验收后，将正式生产 provider 切换为 Authx；GitHub 等
   上游 provider 由 Authx 配置和管理。切换只影响新登录时，应按既定策略保留现存 Slink
   session；需要强制下线时另行撤销本地 session tokens。

安全审查和日志监控是互补措施，**日志不能替代代码审计、配置审计、渗透测试或漏洞响应
能力**。如果 Authx 无法满足安全、可用性或容量门槛，应继续由业务应用直接对接已批准的
provider，而不是把 Authx 作为所有业务应用的必经路径。

### 7.3 集中身份模型的身份边界

- Authx 负责中心账号、上游 provider 身份关联、认证和 OIDC claims；业务应用继续负责
  自己的用户记录、业务授权、管理员角色与数据隔离。
- Slink / Eim 应按 OIDC `(issuer, sub)` 识别 Authx 用户。不能仅以 email 作为稳定身份
  主键，也不应默认不同 OIDC client 得到的 `sub` 一定相同；如需跨 client 稳定用户
  标识，必须由 Authx 明确 subject 类型 / pairwise 规则及迁移兼容策略。
- GitHub access token 应留在 Authx，除非业务应用有明确的 GitHub API 授权需求；不要为了
  登录把上游 provider token 透传给 Slink 或 Eim。
- 业务应用切换到 Authx 时仍需定义旧 GitHub / Authx 身份与 Authx 新 `iss/sub` 的账号
  关联规则。只允许通过可验证的现有身份或邮箱所有权证明完成，不能仅按用户名或显示名
  合并。

## 8. 代码位置与持续维护

| 文件 / 目录 | OAuth 相关职责 |
|---|---|
| `lib/slink/accounts/user.ex` | provider strategies 与注册动作 |
| `lib/slink/accounts/user_identity.ex` | `(strategy, uid)` 持久化 |
| `lib/slink/secrets.ex` | AshAuthentication secrets |
| `config/runtime.exs` | 部署环境与 provider 凭据 |
| `lib/slink_web/router.ex` | 登录、callback 与禁用 provider 的路由限制 |
| `lib/slink_web/controllers/auth_controller.ex` | Web 登录成功 / 失败、退出 |
| `lib/slink_web/controllers/extension_auth_controller.ex` | 扩展授权与 Slink API key |
| `lib/slink/accounts/extension_oidc.ex` | 当前扩展 Authx OIDC code exchange |
| `extension/src/shared/environments.ts` | 当前扩展服务环境和 Authx 配置 |
| `extension/src/entrypoints/background.ts` | 当前扩展授权及凭据流程 |
| `docs/extension-collector.md` | 扩展功能与 API 方案 |

OAuth provider、部署环境、callback、scope、邮箱信任规则或扩展授权协议发生变化时，
更新本文和相关 provider / extension tests。当前 GitHub 支持与统一 broker 仍是待实施
方案；在代码完成前，不要把本文的目标态描述成线上已启用能力。
