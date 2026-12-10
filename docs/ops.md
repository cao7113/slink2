# Ops

## Local prod release

### Authx OIDC 客户端

在 Authx release 的 remote shell 中执行（先将用户授予 developer；替换为实际
Authx 用户和管理员邮箱）：

```sh
bin/authx remote
```

```elixir
Authx.Ops.ensure_client(
  "admin@authx.s",
  "Slink2 local production",
  ["https://slink2.s/auth/user/authx/callback"]
)

{:ok,
 %Authx.Oauth.Resources.Client{
   id: "01a23e89-f0c6-7e17-99df-5c15cb78c0b5",
   client_name: "Slink local production",
   redirect_uris: ["https://slink2.s/auth/user/authx/callback"],
   grant_types: ["authorization_code"],
   response_types: ["code"],
   token_endpoint_auth_method: "none",
   scope: "openid email",
   last_used_at: nil,
   inserted_at: ~U[2026-12-04 00:52:37.190941Z],
   updated_at: ~U[2026-12-04 00:52:37.190941Z],
   developer_id: "fa406cd4-6b67-4d21-8d83-e3f2f3a34b39",
   developer: #Ash.NotLoaded<:relationship, field: :developer>,
   __meta__: #Ecto.Schema.Metadata<:loaded, "oauth_clients">
 }}
```

保存返回的 `client_id`。此客户端是 public client，授权方式为
Authorization Code + PKCE，scope 为 `openid email`。回调地址必须精确匹配。
`ensure_client/3` 不会覆盖已存在但配置不同的客户端；遇到 mismatch 时先核对
客户端配置，不要直接重建。

### Slink2 环境变量

在 `_local/app.yaml` 的 `env` 中配置以下值，其中 `client_id` 使用上一步返回值：

```yaml
  SLINK_OIDC_BASE_URL: https://authx.s
  SLINK_OIDC_CLIENT_ID: 01a23e89-f0c6-7e17-99df-5c15cb78c0b5
  SLINK_OIDC_REDIRECT_URI: https://slink2.s/auth
  SLINK_OIDC_AUTHORIZATION_URL: https://authx.s/settings/apps
```

保留现有的 `DATABASE_URL`、`SECRET_KEY_BASE` 和 `TOKEN_SIGNING_SECRET` 等生产
配置；不要把密钥复制到文档或提交到版本库。修改后重新发布 / 重启 Slink2，并从
`https://slink2.s` 验证登录回调。

### Chrome 插件客户端

如需在本地生产环境使用浏览器扩展，还需在 Authx 为扩展登记 public client，
沿用开发版固定的 Chrome 扩展 ID `oighpghbpdkkfkilbhkmiladpiohklae`，回调 URI
必须精确为：

```text
https://oighpghbpdkkfkilbhkmiladpiohklae.chromiumapp.org/
```

在上面的 Authx remote shell 中，以已获 developer 权限的用户登记客户端：

```elixir
Authx.Ops.ensure_client(
  "admin@authx.s",
  "Slink2 browser extension local production",
  ["https://oighpghbpdkkfkilbhkmiladpiohklae.chromiumapp.org/"]
)

{:ok,
 %Authx.Oauth.Resources.Client{
   id: "01a23eae-66e5-75d2-9251-0118f0199961",
   client_name: "Slink2 browser extension local production",
   redirect_uris: ["https://oighpghbpdkkfkilbhkmiladpiohklae.chromiumapp.org/"],
   grant_types: ["authorization_code"],
   response_types: ["code"],
   token_endpoint_auth_method: "none",
   scope: "openid email",
   last_used_at: nil,
   inserted_at: ~U[2026-12-04 01:32:26.725517Z],
   updated_at: ~U[2026-12-04 01:32:26.725517Z],
   developer_id: "fa406cd4-6b67-4d21-8d83-e3f2f3a34b39",
   developer: #Ash.NotLoaded<:relationship, field: :developer>,
   __meta__: #Ecto.Schema.Metadata<:loaded, "oauth_clients">
 }}
```

保存返回的 `client_id`，在 `_local/app.yaml` 的 `env` 中追加：

```yaml
  SLINK_EXTENSION_OIDC_CLIENT_ID: 01a23eae-66e5-75d2-9251-0118f0199961
  SLINK_EXTENSION_OIDC_REDIRECT_URIS: https://oighpghbpdkkfkilbhkmiladpiohklae.chromiumapp.org/
```

重新发布 / 重启 Slink2。然后在 `extension` 目录构建带固定 ID 的 unpacked 版本，
并在 Chrome 加载：

```sh
WXT_UNPACKED=1 bun run build
```

打开 `chrome://extensions`，启用开发者模式，选择“加载已解压的扩展程序”，选择
`extension/.output/chrome-mv3`；在扩展 popup 中选择“本地生产”环境。不要更改
`extension/wxt.config.ts` 中的固定 key，否则扩展 ID 和 Authx 回调都会改变。
