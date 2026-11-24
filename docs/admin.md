# 管理员与 AshAdmin

> 对应 `docs/_overview.md` 的第 2 阶段。实现方式与 `_local/eim` 保持一致。

## 设计要点

- 管理员身份存在独立的 `admins` 表，**不放在 `users.role` 列**：这样任何
  注册 / OIDC upsert 路径都无法顺带授予管理员。
- `admins` 只提供 `:read` 与 `:grant` 两个 action，没有 update / destroy：
  唯一的写入路径是「已登录且已是管理员的人授予别人」。
- 每次授予都在**同一事务**内写一条 `admin.granted` 审计事件；审计写失败则
  授予回滚。
- 管理后台使用 AshAdmin（`/admin`），访问前由 `RequireAdminPlug` 与
  `LiveAdminAuth` 双重校验；LiveView 每次事件/导航都会重新查库，撤权后已
  打开的页面无法继续操作。

## 代码位置

| 文件 | 作用 |
|---|---|
| `lib/slink/admins.ex` | facade：`admin?/2`、`grant_admin/2`、`bootstrap_admin/1`、`master/0` 等 |
| `lib/slink/admins/domain.ex` | `Slink.Admins.Domain` |
| `lib/slink/admins/admin.ex` | `admins` 资源（`:read` + `:grant`） |
| `lib/slink/admins/checks/admin_check.ex` | 策略检查（查库，不信任陈旧 actor） |
| `lib/slink/admins/changes/set_granted_by.ex` | 从 actor 强制写 `granted_by_user_id` |
| `lib/slink/admins/changes/record_admin_event.ex` | 事务内写审计 |
| `lib/slink/audit.ex` / `lib/slink/audit/event.ex` | `audit_events` 资源 |
| `lib/slink/ops.ex` | 受信任的操作入口（IEx / mix task 专用） |
| `lib/mix/tasks/dev.admin.ex` | `mix dev.admin`：授予 `master_email` 管理员 |
| `lib/slink_web/auth/plugs/admin_actor_plug.ex` | AshAdmin actor 注入 |
| `lib/slink_web/auth/plugs/require_admin_plug.ex` | HTTP 层拦截 |
| `lib/slink_web/auth/live_admin_auth.ex` | LiveView on_mount / 事件拦截 |
| `priv/repo/migrations/20261124134610_add_admins.exs` | `admins` + `audit_events` 表 |

## 配置

```elixir
# config/config.exs
config :ash_admin, :actor_plug, SlinkWeb.Auth.AdminActorPlug
config :slink, ash_domains: [Slink.Accounts, Slink.Admins.Domain, Slink.Audit]

# config/dev.exs（test 同样设置）
config :slink, master_email: "admin@l.h"
```

生产通过 `MASTER_EMAIL` 环境变量指定主管理员邮箱。

## 路由与权限

| 路径 | 行为 |
|---|---|
| `/admin` | 未登录 / 非管理员 302 到 `/`；管理员进入 AshAdmin |
| 导航栏 `Admin` 链接 | 仅管理员可见（`#admin-dashboard-link`） |

AshAdmin 的三个数据域：`Slink.Accounts`、`Slink.Admins.Domain`、
`Slink.Audit`。

## 授予管理员

```sh
# 开发环境：把 master_email 对应的本地用户设为管理员（幂等）
mix dev.admin
```

其他用户需要在 IEx 中通过受信任入口授予：

```elixir
Slink.Ops.bootstrap_admin("someone@example.com")
# 或由当前管理员在应用内调用
Slink.Admins.grant_admin(user, admin_user)
```

> 注意：`bootstrap_admin` 绕过策略，只允许在 IEx / mix task 中使用，
> 不要在 Web 代码里调用。

## 测试

```sh
mix test
mix precommit
```

覆盖点：

- bootstrap 幂等且只写一条审计事件；
- 非管理员不能调用 `grant_admin`，Ash 侧无 actor / 非管理员均 Forbidden；
- OIDC 注册即使 claims 里带 `role: admin` 也无法获得管理员；
- 审计写入失败时授予回滚；
- 非法 / 不存在的用户引用下 `admin?/2` 返回 `false` 且不抛异常；
- `/admin` 对游客与非管理员重定向，管理员可进入，导航链接仅管理员可见。
