# 首页与顶部导航

> 文档类型：现状记录
> 状态：`/` 已改为 `SlinkWeb.HomeLive`（见 [网站页面规划](pages.md)）；
> 原营销 landing 已迁移到 `/pages/landing`。本文保留下方导航表格，
> 首页实现以 `pages.md` 与 `lib/slink_web/live/home_live.ex` 为准。

## 首页

`/` 由 `SlinkWeb.HomeLive` 渲染（`lib/slink_web/live/home_live.ex`）：

- 未登录：公共链接流 + `#home-sign-in-link` + `#home-extension-link`；
- 已登录：默认公共链接流，`#home-tabs` 可切换到「我的收藏」；
- 列表使用 stream + 「加载更多」（`#home-load-more`），空状态 `#home-empty`；
- 收藏 / 取消收藏按钮分别为 `#collect-<link_id>` / `#uncollect-<user_link_id>`。

营销 landing 现在位于 `/pages/landing`
（`lib/slink_web/controllers/page_html/landing.html.heex`），插件引导页位于
`/pages/extension`。

## 顶部导航

`SlinkWeb.Layouts.app/1` 按登录状态和权限组合：

| 元素 | id | 显示条件 |
|---|---|---|
| 品牌 / 首页 | — | 始终 |
| Home 链接 | — | 始终（小屏隐藏） |
| Extension 链接 | `#nav-extension-link` → `/pages/extension` | 始终（小屏隐藏） |
| Dev 菜单 | `#dev-tools` / `#dev-tools-toggle` / `#dev-tools-menu` | `dev_routes` 开启（开发环境） |
| Admin 菜单 | `#admin-tools` / `#admin-tools-toggle` / `#admin-tools-menu` | 当前用户是管理员 |
| Admin 仪表盘链接 | `#admin-dashboard-link` → `/admin` | 管理员菜单内 |
| 用户菜单 | `#user-tools` / `#user-tools-toggle` / `#user-tools-menu` | 已登录 |
| 邮箱 | `#current-user-email` | 已登录 |
| 管理员标记 | `#current-user-admin`（`(admin)`） | 管理员 |
| OIDC Grants | `#oidc-authorization-link` | 已登录（新窗口打开 Authx 授权页） |
| Sign out | `#sign-out-link`（DELETE `/sign-out`） | 已登录 |
| 登录按钮 | `#sign-in-link` → `/auth/user/authx` | 未登录 |
| 主题切换 | `.theme_toggle` | 始终 |

下拉菜单：

- CSS `assets/css/app.css` 的 `.nav-tools` 规则负责 hover / focus 展开；
- `assets/js/app.js` 处理点击切换、点击外部关闭、键盘 focus 与
  `aria-expanded` 同步。

`Dev` 菜单当前包含 Live Dashboard（`/dev/dashboard`）。

## 测试

```sh
mix test
```

`test/slink_web/controllers/page_controller_test.exs` 覆盖游客/已登录两种
导航状态；`test/slink_web/admin_dashboard_test.exs` 覆盖管理员才可见的
Admin 菜单。
