# 用户认证（Authx OIDC）

> 对应 `docs/_overview.md` 的第 1 阶段。实现方式与 `_local/eim` 保持一致。

## 目标与边界

- Slink2 不保存密码，认证完全交给 Authx（OIDC Provider）。
- Slink2 本地只保留业务身份：`users.email` 与 `user_identities`。
- Web 登录采用 Authorization Code + S256 PKCE 的公开客户端。
- 插件 / API key、管理员、首页属于后续阶段，本阶段未实现。

## 登录链路

```text
浏览器 GET /auth/user/authx
  → AshAuthentication OIDC strategy 生成 state / nonce / code_verifier
  → 302 到 Authx /oidc/authorize（scope: openid email）
  → Authx 登录与 consent
  → 回调 /auth/user/authx/callback
  → 服务端兑换 code 并校验 ID Token
  → 按 (strategy=authx, sub) 关联或创建本地用户
  → Slink2 会话 Token（tokens 表）写入浏览器会话
```

导航栏 “Sign in with Authx” 直接指向 `/auth/user/authx`；`/sign-in` 是
AshAuthentication 的登录页，也是登录失败时的落点。

## 代码位置

| 文件 | 作用 |
|---|---|
| `lib/slink/accounts/user.ex` | 用户资源，`oidc :authx` strategy、`:register_with_authx` |
| `lib/slink/accounts/user_identity.ex` | `(strategy, uid)` 外部身份 |
| `lib/slink/accounts/token.ex` | 本地会话 Token 资源 |
| `lib/slink/accounts/changes/set_email_from_user_info.ex` | 从 ID Token claims 写入邮箱 |
| `lib/slink/secrets.ex` | OIDC client_id / issuer / redirect_uri 读取 |
| `lib/slink_web/router.ex` | auth routes、`load_from_session`、return_to |
| `lib/slink_web/controllers/auth_controller.ex` | 登录成功/失败、退出、return_to |
| `lib/slink_web/auth/authentication_overrides.ex` | 登录页 UI 覆盖 |
| `lib/slink_web/components/layouts.ex` | 顶部导航的登录/退出入口 |
| `priv/repo/migrations/20261124132847_add_authx_oidc.exs` | `user_identities` 表与 `users.email` |

## 配置

端口分配（本地开发）：

| 应用 | 端口 |
|---|---|
| Authx | 4000 |
| Authx demo / foo | 4001 / 4002 |
| Eim | 4003 |
| Slink2 | 4004 |
| LiveDebugger | 4009（Authx 占用 4007、Eim 占用 4008） |

`config/runtime.exs` 中的环境变量：

| 变量 | 开发默认值 |
|---|---|
| `SLINK_OIDC_CLIENT_ID` | `00000000-0000-7000-8000-000000000005` |
| `SLINK_OIDC_ISSUER` | `http://localhost:4000` |
| `SLINK_OIDC_REDIRECT_URI` | `http://localhost:4004/auth` |
| `SLINK_OIDC_AUTHORIZATION_URL` | `{issuer}/settings/apps` |

生产必须显式设置以上变量、`TOKEN_SIGNING_SECRET`、`SECRET_KEY_BASE`、
`DATABASE_URL`，并把 HTTPS 回调登记到 Authx。

`ash_authentication` 必须使用 Assent 的 Finch 适配器（见
`config/config.exs`），否则会出现 `Finch.request/5 is undefined`。

## Authx 客户端登记

本地开发已加入 `_local/authx/config/dev.exs`，运行
`cd _local/authx && mix dev.oauth` 后自动创建：

| client_id | redirect_uri | scope | auth method |
|---|---|---|---|
| `...0005` | `http://localhost:4004/auth/user/authx/callback` | `openid email` | `none` |

## 本地运行与验证

```sh
# 终端 1：Authx
cd _local/authx && mix phx.server

# 终端 2：Slink2（本仓库根目录）
mix phx.server
```

打开 http://localhost:4004 ：

1. 点击 “Sign in with Authx”，应跳转 Authx 登录页；
2. 登录并 consent 后回到 Slink2，顶部显示邮箱与 “Sign out”；
3. `DELETE /sign-out` 退出并回到首页；
4. Authx 停服时，已登录的 Slink2 会话仍可访问，新登录会回到 `/sign-in`
   并给出错误提示。

快速检查授权跳转（不登录）：

```sh
curl -s -D - -o /dev/null http://localhost:4004/auth/user/authx | grep location
# location 应包含 client_id=...0005、redirect_uri=.../auth/user/authx/callback、
# code_challenge_method=S256、scope=openid+email
```

## 自动化测试

```sh
mix test
mix precommit
```

覆盖点：

- 同一 Authx `sub` 重复登录复用同一本地用户；
- 同邮箱关联已有本地用户；
- 不同 `sub` 使用同一邮箱时拒绝自动合并；
- 首页展示登录入口 / 已登录邮箱；
- return_to 只接受站内路径。
