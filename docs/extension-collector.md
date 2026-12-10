# 浏览器收藏插件（slink-collector）技术方案

> 文档类型：技术方案（待审核）
> 状态：v0.2，2026-11-25 初稿，同日根据评审意见更新
> 变更：v0.2 确认端口 4004、base URL 只做下拉、幂等收藏、API key 固定 7 天、Chrome 优先；标签归属延后
> 上游：`docs/_overview.md`「Chrome extension」（人工维护，本文不替代它）
> 关联：`docs/oauth.md`、`docs/links-model.md`、`docs/pages.md`（用户侧插件引导页）、`_local/eim/docs/OIDC客户端迁移方案.md`

OAuth provider 与环境的权威配置见 [docs/oauth.md](oauth.md)。本文的 Authx 直连流程描述
当前实现；统一目标是扩展只选择 Slink2 服务环境，由该服务端选择当前启用的 OAuth
provider，并通过一次性 grant 将登录结果交回扩展。GitHub 登录与统一 broker 尚未实现。

本文只覆盖浏览器插件及其所需的后端增量，不改变已有的 Web 登录、链接模型和
管理后台设计。

---

## 1. 目标与范围

### 1.1 MVP 目标

- 基于 WXT + Svelte 5 + TypeScript + Bun，在 `extension/` 下构建
  `slink-collector`（Chrome MV3 优先）。
- popup 提供：
  - Authx 登录 / 退出
  - 网址收藏总开关
  - 后端 API 基准地址下拉选择（本地开发 / 本地生产，不支持自由输入）
  - 服务连接状态、账号状态、快捷键展示
- 全局快捷键收藏当前网页：自动读取 `title` / `url`，调用幂等收藏接口；
  链接不存在则创建并收藏，已存在则直接收藏。
- 登录链路复用 eim：插件直连 Authx（公开客户端 + S256 PKCE），由 Slink2
  后端兑换授权码并签发 Slink2 API key；插件不接触 client secret，也不直接
  使用 Authx access token 调用业务 API。

### 1.2 后续阶段（本文设计但不实现）

- 快捷键触发时弹出表单，允许修改标题、备注、选择可见性；标签输入待定
  （见第 11 节 TODO）。
- 右键菜单收藏、链接去重与「收藏已有链接」语义。
- Firefox 与商店发布。

### 1.3 非目标

- 不在页面内注入 content script（MVP 不读页面正文、不划词、不做浮层）。
- 不实现离线队列、自动采集、浏览历史同步。
- 不新增 Authx 能力（refresh token、多 resource）；沿用「后端签发自己的
  API key」模型。

---

## 2. 已确认决策

| 编号 | 决策 |
|---|---|
| E1 | 本地开发：Slink2 API `http://localhost:4004`，当前启用 Authx `http://localhost:4000` |
| E2 | 本地生产：Slink2 API `https://slink2.s`，当前启用 Authx `https://authx.s` |
| E3 | 正式生产：Slink2 API `https://slink2.fly.dev`，首期启用 GitHub OAuth |
| E4 | 扩展按服务环境选择 Slink2 `origin`；provider 与 OAuth endpoint 由该服务端配置决定 |
| E5 | 业务凭据使用 Slink2 自己签发的 API key（`user.api_key` strategy），不使用 provider access token |
| E6 | 插件通过 `ash_json_api` 的 Bearer API key 调用业务接口 |
| E7 | 扩展技术栈与 eim 一致：WXT + Svelte 5 + TS + Bun |
| E8 | 插件所有网络请求在 background（service worker）完成，token 不进入网页上下文 |
| E9 | API 基准地址只提供预设下拉，不支持自由输入 |
| E10 | 收藏接口做成幂等：不存在则创建，存在则收藏；创建成功后同时写入 `UserLink` |
| E11 | 标签（公共/私有归属）待定，本期不做标签输入 |
| E12 | API key 有效期固定 7 天，以 controller 模块属性表达，不做环境变量配置 |
| E13 | 本期只验收 Chrome（unpacked：开发 + 本地生产）；Firefox 与商店版放后续 |

---

## 3. 环境与端口

| 应用 | 本地开发 | 本地生产 | 正式环境 |
|---|---|---|---|
| Slink2 API | `http://localhost:4004` | `https://slink2.s` | `https://slink2.fly.dev` |
| 当前 OAuth provider | Authx | Authx | GitHub |
| OAuth 服务端 | `http://localhost:4000` | `https://authx.s` | GitHub OAuth App（由 Slink2 服务端处理） |

环境/provider 的详细规则见 `docs/oauth.md`。当前扩展实现仍在环境配置中保存 Authx
issuer 与 client ID；统一 broker 完成后，扩展应只按 profile 选择 Slink2 `origin`，
由服务端确定 OAuth provider 与 endpoint。

`https://slink2.s` 使用本地证书。开发机需要信任该证书（如 mkcert 安装的
本地 CA），否则扩展的 fetch 会因证书错误失败。

---

## 4. 总体架构

### 4.1 登录

```text
扩展 background
  │ 1. 生成 verifier / state / nonce，存入 browser.storage.session
  │ 2. browser.identity.launchWebAuthFlow(
  │      {authxIssuer}/oidc/authorize?client_id=…&redirect_uri=…&
  │      response_type=code&scope=openid email&state=…&nonce=…&
  │      code_challenge=S256(verifier)&code_challenge_method=S256)
  ▼
Authx
  │ 3. 登录 + consent，回调 https://<extension-id>.chromiumapp.org/?code=…&state=…
  ▼
扩展 background
  │ 4. 校验回调 origin / path / state
  │ 5. POST {origin}/api/extension/authx
  │      {code, state, nonce, code_verifier, redirect_uri}
  ▼
Slink2
  │ 6. Assent 兑换 code，校验 ID Token（iss/aud/exp/state/nonce）
  │ 7. register_with_authx：按 (authx, sub) 关联/创建本地用户
  │ 8. 创建 ApiKey，返回 {token, key_id, expires_at, user}
  ▼
扩展 background
  │ 9. 凭据写入 storage.local（TRUSTED_CONTEXTS）
```

### 4.2 快捷键收藏

```text
commands.onCommand("collect-link")
  │ 校验收藏开关 / 登录状态 / 当前 tab 是 http(s)
  │ 读取 tab.title / tab.url
  ▼
POST {origin}/api/json/links/collect-url
  Authorization: Bearer slink_…
  │
  ├─ 201       → badge ✓（action: created / collected / already_collected）
  ├─ 401       → 清除凭据，提示重新登录
  ├─ 403       → 无提交资格（链接不存在且未开通提交）
  └─ 400       → 链接不可用 / URL 不合法（按 detail 提示）
```

---

## 5. 后端设计

### 5.1 在 Authx 注册插件客户端

在 `_local/authx/config/dev.exs` 的 `client_apps` 中新增（沿用现有编号规则，
2026-11-25 已通过 `mix dev.oauth` 登记）：

```elixir
%{
  client_id: "00000000-0000-7000-8000-000000000006",
  client_name: "Slink browser extension OIDC client",
  redirect_uris: ["https://oighpghbpdkkfkilbhkmiladpiohklae.chromiumapp.org/"],
  callback_env: "AUTHX_SLINK_EXTENSION_CALLBACK"
}
```

要点：

- Authx 对 `redirect_uri` 精确匹配，扩展 ID 必须稳定。
- 开发版在 `wxt.config.ts` 的 manifest 中固定 `key`（RSA 公钥），使 unpacked
  构建得到固定扩展 ID。**不要复用 eim 的公钥**，否则两个扩展 ID 冲突。
- Chrome 商店版是另一个 ID，需要单独登记；Firefox 使用
  `browser_specific_settings.gecko.id`，回调为
  `https://<id>.extensions.allizom.org/`。
- 生产环境通过 `Authx.Ops.ensure_client/3` 在 remote shell 注册。

### 5.2 Slink2 运行配置

`config/runtime.exs` 增加：

```elixir
config :slink,
  extension_oidc_client_id:
    System.get_env("SLINK_EXTENSION_OIDC_CLIENT_ID", "00000000-0000-7000-8000-000000000006"),
  extension_oidc_redirect_uris:
    System.get_env("SLINK_EXTENSION_OIDC_REDIRECT_URIS", "")
    |> String.split(",", trim: true)
```

`extension_oidc_redirect_uris` 必须显式配置，为空时拒绝所有插件授权请求，
避免开发配置泄漏到生产。

### 5.3 新增 `Slink.Accounts.ExtensionOidc`

移植 `_local/eim/lib/eim/accounts/extension_oidc.ex`：

```elixir
def exchange(code, state, nonce, verifier, redirect_uri) do
  config = [
    client_id: Application.fetch_env!(:slink, :extension_oidc_client_id),
    base_url: Application.fetch_env!(:slink, :oidc_base_url),
    redirect_uri: redirect_uri,
    client_authentication_method: "none",
    code_verifier: true,
    session_params: %{state: state, nonce: nonce, code_verifier: verifier},
    http_adapter:
      Application.get_env(
        :ash_authentication,
        :http_adapter,
        {Assent.HTTPAdapter.Finch, supervisor: AshAuthentication.Finch}
      )
  ]

  case Assent.Strategy.OIDC.callback(config, %{"code" => code, "state" => state}) do
    {:ok, %{user: user_info, token: oauth_tokens}} -> {:ok, user_info, oauth_tokens}
    {:error, reason} -> {:error, :invalid_code}
  end
end
```

`config :ash_authentication, http_adapter:` 已在 `config/config.exs` 配好，
无需改动。

### 5.4 新增 `SlinkWeb.ExtensionAuthController`

移植 eim 的 `ExtensionAuthController`，仅替换资源名：

| 方法 | 路径 | 说明 |
|---|---|---|
| `POST` | `/api/extension/authx` | 兑换授权码、关联用户、签发 API key |
| `GET` | `/api/extension/me` | 返回当前 API key 对应的用户 |
| `DELETE` | `/api/extension/session` | 撤销当前插件持有的 API key |

挂载到 `lib/slink_web/router.ex` 现有 `scope "/api"` 的 `:api` pipeline 下。
该 pipeline 已包含 `load_from_bearer`、`set_actor` 和
`AshAuthentication.Strategy.ApiKey.Plug(required?: false)`，无需新增认证逻辑。

#### 请求 / 响应约定

`POST /api/extension/authx`

```json
{
  "code": "…",
  "state": "…",
  "nonce": "…",
  "code_verifier": "…",
  "redirect_uri": "https://<extension-id>.chromiumapp.org/"
}
```

成功 `200`：

```json
{
  "token": "slink_…",
  "key_id": "uuid",
  "expires_at": "2027-01-01T00:00:00Z",
  "user": { "id": "uuid", "email": "user@example.com" }
}
```

错误：

| 状态 | 场景 |
|---|---|
| `400` | 参数缺失/超长，`redirect_uri` 不在白名单 |
| `401` | code 无效或过期；Authx 邮箱未验证 |
| `500` | 用户创建或 API key 生成失败 |

`GET /api/extension/me` → `{"id": "...", "email": "..."}`；无有效 key 时 `401`。

`DELETE /api/extension/session` 请求体 `{"key_id": "..."}` → `204`；
仅允许删除属于当前用户的 key。

#### 校验与安全

- 参数长度校验与 eim 一致（code ≤ 2048，state/nonce 16–256，verifier 43–128）。
- `user_info` 必须满足 `email_verified == true`、`sub`、`email` 均为字符串。
- `register_with_authx` 以 `authorize?: false` 调用（认证交互，非业务授权）。
- API key 明文只出现在创建响应中，通过
  `Ash.Resource.get_metadata(api_key, :plaintext_api_key)` 读取。
- API key 有效期固定 7 天，在 controller 里用模块属性表达（与 eim 一致的
  `@api_key_lifetime_days 7`），不引入环境变量；Authx 不签发 refresh token，
  过期后只能重新走 OIDC 登录。

### 5.5 暴露 Link 的 JSON API

当前 `lib/slink_web/ash_json_api_router.ex` 的 `domains: []`，业务资源完全
未暴露。需要：

1. `Slink.Links` 域增加 `AshJsonApi.Domain` 扩展（参考 eim 的 `Eim.Vocab`）。
2. `Slink.Links.Link` 的 `extensions` 增加 `AshJsonApi.Resource`：

```elixir
json_api do
  type "link"

  routes do
    base "/links"
    index :read_public
    post :create
    route :post, "/collect", :collect_from_url
  end
end
```

3. `ash_json_api_router.ex` 改为 `domains: [Slink.Links]`。

创建接口示例（插件实际使用 5.6 的 `/links/collect-url`；`/links` 保留给
Web/API 的显式创建场景）：

```http
POST /api/json/links
Accept: application/vnd.api+json
Content-Type: application/vnd.api+json
Authorization: Bearer slink_…

{
  "data": {
    "type": "link",
    "attributes": {
      "url": "https://example.com/a",
      "title": "Example"
    }
  }
}
```

说明：

- `url`、`title`、`desc`、`visibility` 是 `:create` 接受的属性。
- `tag_names` 是 action argument，ash_json_api 会把它并入 `data.attributes`；
  标签归属待定（T1），本期不使用，二期可直接复用该入口。
- `url_key` 不公开，不会出现在响应中。
- 服务端仍执行 `PrepareUrl` 归一化、`CanSubmit` 鉴权和 `SetTags`。

### 5.6 幂等收藏（已确认）

`docs/links-model.md` 的 D3 规定：提交资格只限制「创建链接」，登录用户
收藏已有公开链接不受限制。插件统一调用一个幂等接口，避免「先查再建」的
竞态和重复 URL 报错：

| 情况 | 行为 |
|---|---|
| `url_key` 不存在 | 创建 Link（需要提交资格），随后写入 `UserLink` |
| `url_key` 存在且 public | 复用 Link，按需写入 `UserLink`（已收藏则跳过） |
| 已收藏 | 直接成功返回，`action = already_collected` |
| 存在但 private 且非本人 | 不返回链接内容；`EnsureCollectible` 返回 `"is not available"` |
| 不存在且无提交资格 | `403` |
| URL 非法 | `400 invalid_attribute`，`detail` 说明 URL 不合法 |

接口（通用 action 的请求体直接放在 `data` 下，不使用 `data.attributes`）：

```http
POST /api/json/links/collect-url
Accept: application/vnd.api+json
Content-Type: application/vnd.api+json
Authorization: Bearer slink_…

{
  "data": {
    "url": "https://example.com/a",
    "link": { "title": "Example" }
  }
}
```

成功响应（`201`）：

```json
{
  "link_id": "…",
  "url": "https://example.com/a",
  "title": "Example",
  "action": "created",
  "user_link": {
    "id": "…",
    "title": "Example",
    "personal_note": null,
    "collected_at": "2026-11-28T03:22:56Z"
  }
}
```

- `action`：本次调用的结果，`created`（新建 Link 并收藏）/ `collected`（复用
  已有 Link 并新收藏）/ `already_collected`（之前已收藏）
- 顶层 `title` 是共享标题（`links.title`）；`user_link.title` 是可空的收藏者
  私人标题覆盖（见[收藏功能设计](collect-design.md)第 7 节）；为 `null` 时
  客户端回退使用顶层 `title`
- `already_collected: true` 时 `user_link` 是**已存在的行**；本次会刷新
  `collected_at`，但传入的 title/note 不会覆盖已有值
- `user_link` 为增量字段，当前插件只读取 `link_id/created/already_collected`
- 即使已存在 / 已收藏也返回 2xx，保证重试安全
- 通用 action 路由不渲染 `meta`，因此直接返回扁平 map，而不是标准
  JSON:API envelope

资源侧设计（2026-11-28 起按分层重构，详见
[收藏功能设计](collect-design.md)）：

```elixir
# SlinkWeb.Api.LinksCommands —— 传输层命令资源
json_api do
  routes do
    base "/links"
    route :post, "/collect", :collect
  end
end

action :collect, :map do
  argument :url, :string, allow_nil?: false
  argument :title, :string, allow_nil?: true, constraints: [max_length: 300]
  argument :desc, :string, allow_nil?: true, constraints: [max_length: 5000]
  argument :tag_names, {:array, :string}, allow_nil?: true
  argument :personal_note, :string, allow_nil?: true, constraints: [max_length: 2000]

  run fn input, context ->
    {url, opts} = Map.pop(input.arguments, :url)
    Slink.Links.collect_url(context.actor, url, Map.to_list(opts))
  end
end
```

实现注意：

- 命令资源只声明 DTO 与 `actor_present()` policy；`Slink.Links` 资源不再有
  collect action/route。
- 用例编排、选项校验、字段分流都在 `Slink.Links.collect/3`。
- 创建 Link 与写入 `UserLink` 在 `Slink.Repo.transaction` 内完成；`UserLink`
  写入失败会整体回滚，不留下孤儿 link。
- 判重查询用 `authorize?: false`，只用于决定「创建还是复用」，不返回私有
  link 的任何字段。
- private 冲突复用现有的 `EnsureCollectible`（`link_id: "is not available"`），
  不额外暴露 link 是否存在；`link_change_requests` 落地后再接「提交审核」。
- 并发创建同一 URL 时，后插入会撞唯一约束；实现里在创建失败后重新按
  `url_key` 查询一次，命中则复用。
- `Ash.Changeset.for_create(..., actor: actor)` 与 `Ash.create(..., actor: actor)`
  都要传 actor；只传给 `Ash.create` 时 `SetSubmitter` / `SetLastEditor`
  在 change 里拿不到 actor，会报 `submitter` / `last_editor` required。
- `title` 在「链接已存在」时忽略；创建时为空则由
  `Slink.Links.Url.Title.derive/1` 从 URL 推导。

### 5.7 错误到 UI 的映射

| 后端结果 | 扩展提示 |
|---|---|
| `201` | badge ✓（约 2 秒后清除） |
| `401` | API key 无效或过期：清除本地凭据，提示重新登录 |
| `403` | 未携带凭据，或没有提交权限；有凭据时提示联系管理员 |
| `400` + `detail` 含 `"not available"` | 「该链接暂不可收藏」（已存在但不可见） |
| `400`（URL 不合法） | 「无法收藏此页面（URL 不受支持）」 |
| 网络/超时 | 「服务不可达，请检查环境与网络」 |

---

## 6. 扩展设计

### 6.1 工程与目录

`extension/` 已有 WXT + Svelte 空脚手架。实施时：

- `package.json` 改名为 `slink-collector`，清掉模板的 `Counter.svelte`、
  `content.ts`、`svelte.svg` 等演示文件。
- 删除/忽略模板之外的产物；`node_modules` 与 `.wxt` 不进主仓库。
- 目录沿用 eim 的分层：

```text
extension/
  wxt.config.ts
  package.json
  tsconfig.json
  Taskfile.yml
  src/
    shared/
      environments.ts      # 环境预设
      messages.ts          # 消息类型与校验
      credentials.ts       # 凭据读写
      url.ts               # 页面 URL 校验
    entrypoints/
      background.ts        # 登录、收藏、badge、命令监听
      popup/
        index.html
        main.ts
        App.svelte
        app.css
      collect/             # 二期：收藏表单窗口
        index.html
        main.ts
        App.svelte
  tests/
    background.test.ts
```

### 6.2 manifest、权限与快捷键

`wxt.config.ts`：

```ts
export default defineConfig({
  srcDir: 'src',
  modules: ['@wxt-dev/module-svelte'],
  manifest: {
    permissions: ['storage', 'identity', 'tabs'],
    // 由当前 mode 的环境列表（origin + authxIssuer）自动生成：
    //   development → localhost:4004 / localhost:4000 / slink2.fly.dev / slink2.s
    //   production  → slink2.fly.dev / slink2.s / authx.s
    host_permissions: [...],
    commands: {
      'collect-link': {
        suggested_key: {
          default: 'Alt+Shift+S',
          mac: 'Command+E',
        },
        description: '收藏当前网页',
      },
    },
  },
})
```

说明：

- `tabs` 权限是必须的：background 需要读取任意页面的 `tab.title` / `tab.url`。
- `identity` 用于 `launchWebAuthFlow` 与 `getRedirectURL`。
- 不需要 content script，因此不需要 `<all_urls>`。
- 开发/本地生产构建带固定 `manifest.key`；商店构建不带。
- 固定扩展 ID（由 `extension/wxt.config.ts` 的公钥决定）：

  ```text
  oighpghbpdkkfkilbhkmiladpiohklae
  ```

  回调：`https://oighpghbpdkkfkilbhkmiladpiohklae.chromiumapp.org/`
- unpacked 构建使用 `WXT_UNPACKED=1 bun run build`；普通 `wxt build`/`zip`
  视为商店构建，不写 `key`。
- 默认快捷键：macOS `Command+E`，其他平台 `Alt+Shift+S`。浏览器或其他扩展
  可能占用快捷键；发生冲突时，可在 `chrome://extensions/shortcuts` 修改
  Slink Collector 的快捷键。Popup 的「修改快捷键」按钮会打开该设置页；
  popup 通过 `browser.commands.getAll()` 展示实际绑定。

### 6.3 环境与 API 基准地址

`src/shared/environments.ts`：

```ts
export type Environment = {
  id: string
  label: string
  origin: string
  authxIssuer: string | null
  oidcClientId: string | null
}

export const productionEnvironments: Environment[] = [
  {
    id: 'production',
    label: '正式环境',
    origin: 'https://slink2.fly.dev',
    authxIssuer: null,
    oidcClientId: null,
  },
  {
    id: 'local-production',
    label: '本地生产',
    origin: 'https://slink2.s',
    authxIssuer: 'https://authx.s',
    oidcClientId: '<WXT_LOCAL_PRODUCTION_OIDC_CLIENT_ID>',
  },
]

export const developmentEnvironments: Environment[] = [
  {
    id: 'development',
    label: '本地开发',
    origin: 'http://localhost:4004',
    authxIssuer: 'http://localhost:4000',
    oidcClientId: '00000000-0000-7000-8000-000000000006',
  },
  ...productionEnvironments,
]
```

- 选择保存在 `storage.local`（键 `serviceEnvironment`），无需重新构建。
- 凭据按 `origin` 分环境保存（`credentials:<origin>`），切换环境后
  各自独立登录。
- 已确认只提供预设下拉，不做自由输入：自由输入需要
  `optional_host_permissions` + `permissions.request()`，并且每个新 origin
  都要在 Authx 登记回调。
- 连接检测：`GET {origin}/api/json/open_api`，2xx 即 connected。

### 6.4 登录实现要点

照搬 `_local/eim/extension/src/entrypoints/background.ts` 的流程：

1. `randomToken(32)` 生成 verifier/state/nonce；`crypto.subtle.digest` 生成
   `code_challenge`。
2. 三个值与 `redirect_uri` 写入 `storage.session`（键按 origin 区分），防止
   MV3 service worker 在授权窗口打开期间被回收。
3. `browser.identity.launchWebAuthFlow({ url, interactive: true })`。
4. 回调必须校验：origin、pathname、`state`，以及 session 中保存的值未变化。
5. 调 `POST /api/extension/authx`，成功后写凭据并清理 pending 请求。
6. `GET /api/extension/me` 验证凭据；`401` 时清除并回到未登录态。

### 6.5 快捷键收藏流程

```text
onCommand('collect-link')
  ├─ collectEnabled == false        → badge "off"，结束
  ├─ 未登录                         → 打开 popup 小窗口引导登录
  ├─ tab 不是 http/https            → badge "!"，结束
  ├─ tab.url 长度 > 2048            → badge "!"，结束
  ├─ collectFormEnabled == true     → 打开 collect 窗口（二期）
  └─ POST /api/json/links/collect-url
```

细节：

- URL 规范化（去末尾 `/`、去 utm 等）由服务端 `Slink.Links.Url.parse/1`
  统一负责，插件直接提交 `tab.url`。
- `title` 为空时回退到 `new URL(tab.url).hostname`，截断到 300 字符。
- 拒绝 `chrome://`、`chrome-extension://`、`file://`、`about:` 等非 http(s)
  页面。
- 同一时间只允许一个收藏请求，避免连按重复提交。
- 反馈使用 `browser.action.setBadgeText`：
  - 进行中：`…`
  - 成功：`✓`（约 2 秒后清除；MV3 下可用 `setTimeout`，页面卸载前回收也
    不影响结果）
  - 失败：`!`，具体原因在 popup 中展示
- 收藏结果由响应字段区分，并写入 popup 的「最近一次收藏结果」：
  - `action: created` → 「已创建并收藏」
  - `action: collected` → 「已加入收藏」
  - `action: already_collected` → 「已在收藏中」（仍视为成功）
- 不申请 `notifications` 权限，减少权限面；后续如有需要再加。

### 6.6 popup

保持与 eim 一致的卡片式布局和中文文案：

1. **服务环境**：下拉选择；显示 `origin`；连接状态（checking / connected /
   offline）与「重新检查」。
2. **网址收藏**：总开关 `collectEnabled`，关闭后快捷键不动作。
3. **收藏时弹出表单**：开关 `collectFormEnabled`，MVP 渲染为禁用并标注
   「即将支持」。
4. **账号**：未登录显示「登录连接」；已登录显示邮箱和「退出登录」；离线时
   显示缓存邮箱。
5. **快捷键**：展示当前绑定；「修改快捷键」打开
   `chrome://extensions/shortcuts`（通过 `tabs.create`）。
6. 最近一次收藏结果（创建并收藏 / 已加入收藏 / 已在收藏中 / 失败原因），
   以及设置与登录错误。

popup 不持有 token：账号状态由 background 通过消息返回
`{status, email}`，所有 fetch 由 background 执行。

### 6.7 二期：收藏表单窗口

推荐独立小窗口，而不是 content script 浮层：

- 新增 `entrypoints/collect/index.html`，由 background
  `browser.windows.create({ url: '/collect.html', type: 'popup', width: 420, height: 420 })`。
- 页面上下文（`tabId`、`url`、`title`）由 background 写入
  `storage.session` 或通过消息提供，不放在 URL query 里。
- 表单字段：
  - 标题（预填 `tab.title`，可修改）
  - 标签（TODO：公共/私有归属待定，本期不实现）
  - 备注（→ `desc`）
  - 可见性（public / private，默认 public）
  - 「记住上次选择」
- 提交后关闭窗口并在原 tab 上显示 badge 结果。
- 未来若需要页面内浮层再引入 content script，但网络请求仍必须回到
  background。

### 6.8 存储与安全

| 数据 | 位置 | 说明 |
|---|---|---|
| API key / key_id / email / expires_at | `storage.local`，键 `credentials:<origin>` | `setAccessLevel({accessLevel:'TRUSTED_CONTEXTS'})`；Firefox 不支持时 catch 忽略 |
| pending OIDC 参数 | `storage.session` | MV3 SW 回收后仍可校验 |
| `serviceEnvironment`、开关 | `storage.local` | 非敏感 |
| 最近一次错误 | 内存或 `storage.session` | popup 读取 |

安全要求：

- token 只在 background 和 popup 的消息边界内使用，绝不注入页面。
- 所有请求 `redirect: 'error'` 并设置超时（5 秒）。
- 不记录 token / code / verifier 到 console。
- 退出登录调用 `DELETE /api/extension/session`；失败时保留本地凭据并提示，
  避免出现「本地已退出、服务端 key 仍有效」的误导。

---

## 7. 安全设计

| 风险 | 措施 |
|---|---|
| 公开客户端被冒用 | PKCE S256 + 精确 `redirect_uri` 白名单 + state/nonce |
| 授权码被重放 | code 一次性、短时效；Authx 侧兑换 |
| 插件存储被页面读取 | `TRUSTED_CONTEXTS`；不使用 content script；token 不出 background |
| API key 泄漏 | `slink_` 前缀便于 secret scanning；可撤销；有有效期 |
| 越权 | 业务请求沿用 Ash policies；`CanSubmit`、submitter/admin 规则不变 |
| 授权端点滥用 | 实现限流与失败审计（按 IP / client），记录失败原因但不记录 code |
| 恶意 redirect_uri | 服务端显式白名单，空列表时全部拒绝 |
| 泄露到日志 | 不打印 token、code、verifier；错误信息脱敏 |

---

## 8. 测试与验收

### 8.1 后端

- `test/support/stub_extension_oidc.ex` + 控制器测试，覆盖：
  - 合法请求 → 200，返回 token / key_id / expires_at
  - 参数缺失或超长 → 400
  - `redirect_uri` 不在白名单 → 400
  - OIDC 兑换失败 → 401
  - `email_verified=false` → 401
  - `/me` 无 key → 401；有效 key → 200
  - `DELETE /session` 只能删除自己的 key
- JSON API 测试：API key Bearer 收藏；无 API key → 403（策略拒绝）；无效
  API key → 401；链接不存在且 `allow_submit_at` 为空 → 403；首次收藏返回
  `action=created`，再次收藏返回 `action=already_collected` 且不产生重复
  Link / UserLink；private 冲突 → `400 invalid_attribute`
  （`"is not available"`）。
- 完成后执行 `mix precommit`。

### 8.2 扩展

- `tests/background.test.js`：mock `browser.*` 与 `fetch`，覆盖环境切换、
  设置持久化、PKCE 登录、未配置 Authx、`/me` 401、离线缓存、退出、
  快捷键收藏成功、关闭开关、非 http(s)、无凭据、401/403/400 错误映射。
- `bun run check`、`bun test`（18 passed）、`WXT_UNPACKED=1 bun run build`。

### 8.3 手工验收矩阵

| 场景 | 期望 |
|---|---|
| 首次登录（dev / 本地生产） | 授权窗口 → popup 显示邮箱 |
| 拒绝授权 / 关闭授权窗口 | 返回未登录，显示可重试提示 |
| 快捷键收藏普通网页 | badge ✓；Web 端可见新链接且已进入个人收藏 |
| 重复收藏同一网页 | 仍返回成功，提示「已在收藏中」，不产生重复数据 |
| 关闭收藏开关后按快捷键 | 不发起请求 |
| 非 http(s) 页面 | badge !，不发起请求 |
| 无提交资格账号 | 明确提示联系管理员 |
| 拔掉后端 / 证书不受信任 | 显示服务不可达，不误报为未登录 |
| 退出登录 | 服务端 key 被删除；本地凭据清除 |
| 切换环境 | 状态与凭据互相独立 |

---

## 9. 分期计划

| 阶段 | 内容 |
|---|---|
| P0 后端 | Authx 注册 client；runtime 配置；`ExtensionOidc`；`ExtensionAuthController`；Link 暴露 JSON API；`collect_from_url` 幂等收藏 + UserLink；测试；注册本地 client |
| P1 扩展 MVP | 生成并固定 manifest key；环境预设；登录/退出；收藏开关；快捷键收藏（幂等接口）；badge；background 测试 |
| P2 表单 | collect 窗口（title/desc/visibility，标签 TODO）；`collectFormEnabled`；右键菜单 |
| P3 发布 | 限流/审计；Firefox 构建验证；图标与商店打包；发布检查清单 |

P0 完成即可用 curl 走通全链路：

```sh
# 1. 浏览器/手工完成 Authx 授权，拿到 code
# 2. 兑换
curl -X POST http://localhost:4004/api/extension/authx \
  -H 'Content-Type: application/json' \
  -d '{"code":"…","state":"…","nonce":"…","code_verifier":"…","redirect_uri":"https://<ext-id>.chromiumapp.org/"}'

# 3. 用返回的 token 收藏（不存在则创建），响应含 created / already_collected
curl -X POST http://localhost:4004/api/json/links/collect-url \
  -H 'Authorization: Bearer slink_…' \
  -H 'Content-Type: application/vnd.api+json' \
  -H 'Accept: application/vnd.api+json' \
  -d '{"data":{"url":"https://example.com","title":"Example"}}'
```

---

## 10. 风险与注意事项

1. **扩展 ID 变更**：换 `key`、换商店包、Firefox 构建都会改变回调，必须在
   Authx 重新登记；这是最常见的 `invalid_redirect_uri` 来源。
2. **本地 HTTPS 证书**：`https://slink2.s` 证书不受信任时 fetch 直接失败，
   需要安装本地 CA。
3. **提交资格**：`CanSubmit` 会重新读库，管理员撤销后立即生效；扩展要把 403
   解释清楚，避免用户误以为是登录问题。
4. **重复 URL 与 private 行**：`url_key` 唯一包含 private 行（`links-model`
   D2）。插件对 private 冲突只能提示，不能绕过；等 `link_change_requests`
   落地后再接审核流程。
5. **标签归属（TODO）**：现有 `tag_names` 写的是 Link 的**公共**标签；
   `UserLink` 的私有标签尚未实现。本期不做标签输入，待归属决策后再补。
6. **API key 过期无静默续期**：Authx 不提供 refresh token；过期后必须重新
   授权。建议 popup 在临近过期时提示。
7. **MV3 service worker 回收**：授权参数、进行中的收藏状态都不能只放在内存。
8. **`tab.title` 可能为空或超长**：做兜底与截断，服务端仍是最终校验方。
9. **不要为自定义 origin 申请 `<all_urls>`**：如未来支持自由输入 base URL，
   用 `optional_host_permissions` 并按需请求。
10. **授权端点无需登录即可调用**：生产环境务必加限流与失败审计。

---

## 11. 决策记录

### 已确认（2026-11-25 评审）

| 编号 | 决策 |
|---|---|
| D-1 | 端口：Slink2 `4004`，Authx `4000` |
| D-2 | API 基准地址只提供预设下拉 |
| D-3 | 收藏幂等：不存在则创建，存在则收藏；创建成功同时写 `UserLink` |
| D-4 | API key 固定 7 天，以 controller 模块属性表达，不配置 |
| D-5 | 本期只验收 Chrome（unpacked，开发 + 本地生产） |

### 延后 TODO

| 编号 | 事项 | 当前处理 |
|---|---|---|
| T1 | 标签写公共还是私有 | 待定；本期不提供标签输入 |
| T2 | 收藏表单窗口 | P2 实现 title / desc / visibility，标签随 T1 |
| T3 | private URL 冲突的「提交审核」流程 | 依赖 `link_change_requests`，先返回 `"is not available"` |
| T4 | Firefox / Chrome 商店版 | Chrome unpacked 验收后进入 P3 |
| T5 | API 基准地址自由输入 | 保持下拉；如需自由输入再评估可选 host 权限 |

确认后按 P0 → P1 实施。

---

## 12. 实施进度

> 更新于 2026-11-25。每个步骤完成后更新本表。

### P0 后端（已完成）

| 步骤 | 内容 | 状态 | 结果 |
|---|---|---|---|
| P0-1 | `ExtensionOidc` + runtime 配置 | ✅ | `mix compile --warnings-as-errors` 通过 |
| P0-2 | `ExtensionAuthController` + `/api` 路由 | ✅ | 3 条路由注册 |
| P0-3 | 授权接口测试 | ✅ | 9 passed |
| P0-4 | Link JSON API + `collect_from_url` | ✅ | 3 条 JSON API 路由注册；现有链接测试 30 passed |
| P0-5 | 收藏接口测试 + `mix precommit` | ✅ | 收藏测试 8 passed；`mix precommit` 68 passed |

### P1 扩展（除手工联调外已完成）

| 步骤 | 内容 | 状态 |
|---|---|---|
| P1-6 | 生成固定扩展 key / ID，Authx 登记 client | ✅ | ID `oighpghbpdkkfkilbhkmiladpiohklae`；`...0006` 已登记；`WXT_UNPACKED=1 bun run build` 通过 |
| P1-7 | 扩展工程配置（manifest/权限/快捷键/环境/消息） | ✅ | `bun run check` 0 errors；`WXT_UNPACKED=1 bun run build` 通过；manifest 含 permissions / commands / host_permissions / key |
| P1-8 | background 登录链路 | ✅ | 存储隔离、环境/设置、PKCE 登录、`/me`、退出 |
| P1-9 | background 收藏 + badge + 错误映射 | ✅ | `commands.onCommand`、collect 接口、✓/!/off、最近结果 |
| P1-10 | popup UI | ✅ | 环境、账号、收藏开关、表单占位开关、快捷键、最近结果 |
| P1-11 | 扩展测试 + check/test/build | ✅ | 18 passed；`bun run check` 0 errors；`WXT_UNPACKED=1 bun run build` 通过 |
| P1-12 | 手工联调验收 | ⬜ | 需要本地启动 Authx / Slink2 并导入 unpacked 扩展 |

### 已交付文件

| 文件 | 说明 |
|---|---|
| `lib/slink/accounts/extension_oidc.ex` | Authx OIDC 兑换 |
| `lib/slink_web/controllers/extension_auth_controller.ex` | 插件授权 API |
| `lib/slink_web/router.ex` | `/api/extension/*` 路由 |
| `lib/slink/links.ex` | `AshJsonApi.Domain` |
| `lib/slink/links/link.ex` | `AshJsonApi.Resource`、`:collect_from_url` |
| `lib/slink_web/ash_json_api_router.ex` | 暴露 `Slink.Links` |
| `config/runtime.exs` | 插件 OIDC 配置（dev 默认白名单） |
| `extension/wxt.config.ts` | 固定扩展公钥、权限、快捷键 |
| `extension/src/shared/environments.ts` | 开发 / 本地生产环境 |
| `extension/src/shared/messages.ts` | 消息类型与校验 |
| `extension/src/shared/credentials.ts` | 凭据类型与存储键 |
| `extension/src/shared/url.ts` | URL 校验与标题兜底 |
| `extension/src/entrypoints/background.ts` | 登录、设置、收藏、badge、消息分发 |
| `extension/src/entrypoints/popup/App.svelte` | popup UI |
| `extension/src/entrypoints/popup/app.css` | popup 基础样式 |
| `extension/tests/background.test.js` | background 测试（18） |
| `_local/authx/config/dev.exs` | 插件 OIDC client `...0006` |
| `test/support/stub_extension_oidc.ex` | OIDC stub |
| `test/support/accounts_fixtures.ex` | `api_key_fixture/1` |
| `test/slink_web/controllers/extension_auth_controller_test.exs` | 授权测试（9） |
| `test/slink_web/links/collect_url_test.exs` | 收藏测试（8） |

### 待办与已知问题

- 本地生产环境的 Authx client 尚未登记（`oidcClientId: null`），登录会返回
  `unconfigured`。
- popup 的「收藏时弹出表单」开关当前为禁用占位，表单窗口在 P2 实现。
- P1-12 手工联调尚未执行（需启动 Authx / Slink2 并导入 unpacked 扩展）。
- 标签、收藏表单窗口、Firefox / 商店版按 T1–T4 延后。
