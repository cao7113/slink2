# 浏览器插件（slink-collector）

> 技术方案，待审核。v0.6，2026-12-10：扩展改为从 info 端点获取登录配置；
> v0.5 实现 `/api/extension/info`；v0.4 精简并更名（原 `extension-collector.md`）；
> v0.3 起由 info 端点自描述 provider 配置。
> 关联：[docs/oauth.md](oauth.md)、[链接模型](links-model.md)、[收藏功能](collect-design.md)、[页面规划](pages.md)。

本文覆盖浏览器插件及其所需的后端接口。OAuth provider 与环境配置以
[docs/oauth.md](oauth.md) 为准。扩展只选择 Slink2 环境（`origin`），issuer、
client id、authorize endpoint 一律由该服务端返回。GitHub 与统一 broker 尚属后续目标。

## 1. 目标

MVP：

- WXT + Svelte 5 + TypeScript + Bun，Chrome MV3 优先，`extension/`。
- popup：登录 / 退出、收藏总开关、环境下拉、连接状态、快捷键展示。
- 快捷键收藏当前网页：读取 `title` / `url`，调用幂等收藏接口。
- 登录采用公开客户端 + S256 PKCE：扩展发起授权，Slink2 兑换 code 并签发
  自己的 API key。扩展不接触 client secret，也不用 provider token 调业务接口。

非目标：content script / 页面浮层、离线队列、自动采集、refresh token、标签输入。

## 2. 关键决策

| 项 | 决策 |
|---|---|
| 环境 | 开发 `localhost:4004` / Authx `localhost:4000`；本地生产 `slink2.s` / `authx.s`；正式 `slink2.fly.dev`（首期 GitHub，未实现） |
| provider 配置 | 服务端 `GET /api/extension/info` 自描述；扩展不内置 issuer / client id，取不到即报错，不回退 |
| 环境选择 | 只提供预设下拉，不支持自由输入；扩展只保存 `id / label / origin` |
| 业务凭据 | Slink2 自签 API key（`user.api_key`），固定 7 天；Web 登录 client 与扩展 client 分开 |
| 收藏 | 幂等 `POST /api/json/links/collect-url`：不存在则创建并收藏，存在则收藏 |
| 平台 | 本期只验收 Chrome unpacked（开发 + 本地生产）；Firefox / 商店版延后 |

## 3. 环境与登录流程

| 应用 | 开发 | 本地生产 | 正式 |
|---|---|---|---|
| Slink2 | `http://localhost:4004` | `https://slink2.s` | `https://slink2.fly.dev` |
| Authx | `http://localhost:4000` | `https://authx.s` | —（GitHub，未实现） |

`slink2.s` 使用本地证书，开发机需信任其 CA，否则 fetch 失败。

```text
扩展
  │ 0. GET {origin}/api/extension/info → {auth: {kind, issuer, authorization_endpoint, client_id, scopes}}
  │    失败 / kind != authx_oidc → 报「服务未就绪」，不回退内置值
  │ 1. 生成 verifier / state / nonce，写入 storage.session
  │ 2. launchWebAuthFlow(authorization_endpoint + client_id + PKCE + state/nonce)
  ▼
Authx → 回调 https://<extension-id>.chromiumapp.org/?code=…
  ▼
扩展
  │ 3. 校验回调 origin / path / state / pending 参数
  │ 4. POST {origin}/api/extension/authx {code, state, nonce, code_verifier, redirect_uri}
  ▼
Slink2
  │ 5. Assent 兑换 code，校验 ID Token；按 (authx, sub) 关联 / 创建用户
  │ 6. 创建 ApiKey，返回 {token, key_id, expires_at, user}
  ▼
扩展：凭据写入 storage.local（TRUSTED_CONTEXTS）
```

info 不持久缓存，每次登录前重新获取，避免服务端重新注册 client 后仍用旧 id。
服务端识别出 client 不匹配时应返回可区分错误（`client_mismatch`），扩展据此重取
info 后重试一次。当前两侧均未实现，统一按 `invalid_code` / 登录失败处理。

## 4. 后端

### 4.1 Authx client（运行时注册）

`Slink.Accounts.Authx.ensure_client(:browser_extension)` 按 client name 查询 Authx，
不存在则注册（`token_endpoint_auth_method: "none"` + PKCE），结果缓存在
`:persistent_term`。client id 是运行时值，扩展无法在构建期得知。

- 扩展 client 名：`AUTHX_SLINK_EXTENSION_CLIENT_NAME`，默认
  `slink.extension.<env>.authx`；Web 登录使用另一个 client。
- redirect 白名单：`AUTHX_SLINK_EXTENSION_REDIRECT_URIS`，Authx 精确匹配。
- 扩展 ID 必须稳定，开发 / 本地生产构建固定 manifest `key`。
- Authx 重置或换实例会产生新 client id —— 这正是 info 端点的意义。

### 4.2 运行配置

```elixir
config :slink, :authx,
  base_url: System.get_env("AUTHX_BASE_URL", "http://localhost:4000"),
  developer_api_key: System.get_env("AUTHX_DEVELOPER_API_KEY"), # 仅服务端
  client_name: System.get_env("AUTHX_SLINK_CLIENT_NAME", "slink.#{config_env()}.authx"),
  extension: [
    client_name: System.get_env("AUTHX_SLINK_EXTENSION_CLIENT_NAME", "slink.extension.#{config_env()}.authx"),
    redirect_uris:
      System.get_env("AUTHX_SLINK_EXTENSION_REDIRECT_URIS", "https://<ext-id>.chromiumapp.org/")
      |> String.split(",", trim: true)
  ]
```

`AUTHX_BASE_URL` 同时是 info 返回的 issuer 和兑换 code 的 base_url。
`developer_api_key` 不得出现在任何客户端响应中（默认值仅用于本地）。
`redirect_uris` 为空时拒绝所有扩展授权请求。

### 4.3 `GET /api/extension/info`（已实现）

由 `ExtensionAuthController.info/2` 返回 `Slink.Accounts.Authx.extension_info/0`；
只返回**本实例**的配置，不返回环境列表；同一实例只有一个环境和一个扩展 client。

```json
{
  "schema_version": 1,
  "auth": {
    "kind": "authx_oidc",
    "issuer": "https://authx.s",
    "authorization_endpoint": "https://authx.s/oidc/authorize",
    "client_id": "…uuid…",
    "scopes": ["openid", "email"]
  }
}
```

| 字段 | 说明 |
|---|---|
| `auth.kind` | `authx_oidc` / `unconfigured`，为未来 `broker`（GitHub）预留 |
| `client_id` | `:browser_extension` 的 client，不是 Web client |
| `authorization_endpoint` | 扩展授权入口，避免写死 `/oidc/authorize` |

- 未配置登录时返回 `200` + `unconfigured`（或 `503`），扩展按「暂不可登录」处理。
- 复用 `:persistent_term` 缓存：命中不访问 Authx；冷启动触发一次查询 / 注册。
- 短缓存头（`max-age=60`）；无需认证，但不得包含 `developer_api_key`。
- 真实校验仍在服务端（code 兑换 + redirect 白名单）；扩展信任服务端返回的 issuer
  不扩大攻击面——能伪造它的一方已控制该 origin。

### 4.4 扩展授权接口

`SlinkWeb.ExtensionAuthController`，挂在 `scope "/api"` 的 `:api` pipeline 下。

| 方法 | 路径 | 说明 |
|---|---|---|
| `GET` | `/api/extension/info` | 本实例 provider 配置 |
| `POST` | `/api/extension/authx` | 兑换 code、关联用户、签发 API key |
| `GET` | `/api/extension/me` | 当前 key 对应的用户 |
| `DELETE` | `/api/extension/session` | 撤销当前 key |

`POST /api/extension/authx` 请求 `{code, state, nonce, code_verifier, redirect_uri}`，
成功 `200` 返回：

```json
{ "token": "slink_…", "key_id": "uuid", "expires_at": "…", "user": { "id": "uuid", "email": "…" } }
```

| 状态 | 场景 |
|---|---|
| `400` | 参数缺失 / 超长，redirect_uri 不在白名单 |
| `401` | code 无效或过期；Authx 邮箱未验证 |
| `500` | 创建用户或 API key 失败 |

校验：code ≤ 2048，state/nonce 16–256，verifier 43–128；`email_verified == true`；
`register_with_authx` 用 `authorize?: false`。API key 明文只出现在创建响应中，
有效期由 controller 的 `@api_key_lifetime_days 7` 固定，无 refresh。

`/me` 返回 `{id, email}`，无有效 key 时 `401`。`/session` 请求 `{key_id}`，
只允许删除本人的 key，返回 `204`。

### 4.5 收藏接口

`POST /api/json/links/collect-url`，`Authorization: Bearer slink_…`：

```json
{ "data": { "url": "https://example.com/a", "link": { "title": "Example" } } }
```

| 情况 | 行为 |
|---|---|
| `url_key` 不存在 | 创建 Link（需提交资格）并写 `UserLink` |
| 存在且 public | 复用 Link，按需写 `UserLink` |
| 已收藏 | 成功，`action = already_collected` |
| 存在但 private 且非本人 | `400`，`detail = "is not available"` |
| 不存在且无提交资格 | `403` |
| URL 非法 | `400 invalid_attribute` |

成功 `201` 返回扁平 map：`link_id / url / title / action / user_link`；
`action` ∈ `created | collected | already_collected`。已存在或已收藏也返回 2xx。
URL 归一化、`CanSubmit`、`SetTags` 均由服务端执行；创建 Link 与写 `UserLink`
在同一事务内，并发撞唯一约束后重查复用。

### 4.6 错误到 UI

| 结果 | 提示 |
|---|---|
| `201` | badge ✓（约 2 秒） |
| `401` | 清除凭据，重新登录 |
| `403` | 无提交资格 / 未携带凭据 |
| `400` + `"not available"` | 该链接暂不可收藏 |
| `400` URL 不合法 | 无法收藏此页面 |
| 网络 / 超时 | 服务不可达 |

## 5. 扩展

### 5.1 工程与 manifest

目录：`src/shared/`（`environments.ts`、`extension-info.ts`、`messages.ts`、
`credentials.ts`、`url.ts`）、`src/entrypoints/background.ts`、`popup/`；
`tests/background.test.ts`。`extension-info.ts` 负责请求并校验
`/api/extension/info`（schema 版本、`kind`、URL 仅允许 https 或 localhost http）。

```ts
manifest: {
  permissions: ['storage', 'identity', 'tabs'],
  host_permissions: [...], // 仅 Slink2 各环境 origin；launchWebAuthFlow 不需要 Authx 主机权限
  commands: { 'collect-link': { suggested_key: { default: 'Alt+Shift+S', mac: 'Command+E' } } },
}
```

- `tabs` 用于读取任意 tab 的 title / url；`identity` 用于授权；无 content script。
- 开发 / 本地生产构建固定 `manifest.key`（ID `oighpghbpdkkfkilbhkmiladpiohklae`，
  回调 `https://oighpghbpdkkfkilbhkmiladpiohklae.chromiumapp.org/`）；商店构建不带。
- 新增环境仍需更新环境表与 `host_permissions` 并重新发布。

### 5.2 环境与登录

```ts
export type Environment = { id: string; label: string; origin: string }
```

issuer / client id 一律来自 `/api/extension/info`，不再使用
`WXT_LOCAL_PRODUCTION_OIDC_CLIENT_ID` 等构建期变量。选择存 `storage.local`
（`serviceEnvironment`），凭据按 `origin` 分开存（`credentials:<origin>`）。
连接检测：`GET {origin}/api/json/open_api`。

登录步骤见第 3 节。要点：

- 请求 info 失败、`kind` 非 `authx_oidc`、schema 不识别 → 直接报错，不回退。
- verifier / state / nonce 与 `redirect_uri` 写 `storage.session`，防 MV3 回收。
- 回调校验 origin、pathname、state 及 pending 参数未变化。
- `/me` 返回 `401` 时清除凭据。

### 5.3 快捷键收藏

```text
collectEnabled == false → badge off
未登录                 → 打开 popup 引导登录
非 http(s) / url 过长   → badge !
否则                   → POST /api/json/links/collect-url → badge ✓ / !
```

同一时间只允许一个请求。`title` 为空回退到 hostname，截断 300 字符；URL 规范化
交给服务端。结果写入 popup「最近一次收藏结果」。

### 5.4 popup 与存储

popup 展示：环境与连接状态、账号、收藏开关、表单开关（P2 占位）、快捷键、
最近结果。token 只在 background 使用，popup 通过消息拿 `{status, email}`。

凭据存 `storage.local`（`TRUSTED_CONTEXTS`），pending 授权存 `storage.session`。
所有请求 `redirect: 'error'` 并设超时；不记录 token / code / verifier。
退出登录先调 `/api/extension/session`，失败则保留本地凭据并提示。

## 6. 安全

| 风险 | 措施 |
|---|---|
| 公开客户端被冒用 | PKCE S256 + redirect 精确白名单 + state/nonce |
| 授权码重放 | code 一次性、短时效 |
| 存储被页面读取 | `TRUSTED_CONTEXTS`；无 content script；token 不出 background |
| API key 泄漏 | `slink_` 前缀、7 天有效期、可撤销 |
| 越权 | 沿用 Ash policies / `CanSubmit`；不绕过 private 冲突 |
| 错误 / 被篡改的 provider 配置 | info 仅公开标识；兑换与白名单由服务端校验；取不到配置即拒绝登录 |
| 授权端点滥用 | 生产环境限流与失败审计（不记录 code） |

## 7. 测试与验收

- 后端：info 成功 / `unconfigured` / 缓存不重复访问 Authx / 不含 developer key；
  授权接口参数、白名单、兑换失败、未验证邮箱、`/me`、`/session` 越权；
  收藏幂等、403、private 冲突；`mix precommit`。
  注：info 端点测试已恢复；`authx` / `me` / `revoke` 的控制器测试与 OIDC stub
  仍待恢复。
- 扩展：mock `browser.*` / `fetch`，覆盖环境切换、PKCE 登录、info 失败不回退、
  `client_mismatch` 重试、`/me` 401、离线、收藏各错误映射；
  `bun run check`、`bun test`、`WXT_UNPACKED=1 bun run build`。
- 手工：dev / 本地生产首次登录；拔掉后端显示不可达；删除并重新注册 Authx client
  后无需重新构建扩展即可登录；重复收藏；切换环境凭据独立。

## 8. 分期与待办

| 阶段 | 内容 |
|---|---|
| P0 后端 | info 端点已实现；授权测试恢复中；其余已实现 |
| P1 扩展 | 已实现：登录前取 info，环境表只留 origin，移除构建期注入 |
| P2 | 收藏表单窗口（title / desc / visibility）；右键菜单 |
| P3 | 限流 / 审计；Firefox 与商店发布 |

延后：标签归属（公共 / 私有）、private 冲突的提交审核流程、环境自由输入。

## 9. 风险

- **info 是登录硬依赖**：必须先在服务端上线，再发扩展；兼容旧版用
  `min_extension_version`，不要恢复构建期注入。
- **扩展 ID 变更**：换 key / 商店包 / Firefox 都会改变回调，需更新 Authx 白名单。
- **client 短暂漂移**：授权过程中 client 被重新注册时，理想做法是服务端返回
  `client_mismatch`、扩展重取配置重试一次；当前尚未实现，会表现为登录失败。
- **本地 HTTPS 证书**：不受信任时 fetch 直接失败。
- **提交资格**：`CanSubmit` 实时生效，403 要解释为权限而非登录问题。
- **API key 无静默续期**：过期需重新授权，popup 应提前提示。
