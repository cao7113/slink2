# 顶部导航（现状记录）

> 文档类型：现状记录
> 状态：与代码同步（2026-12-01 核对 `lib/slink_web/components/layouts.ex`）
> 来源：由 [首页与导航](home.md) 旧版拆出；首页本身正在改版，见 home.md
> 相关：[网站页面规划](pages.md)、[OAuth 对接](oauth.md)、[管理员与 AshAdmin](admin.md)

## 结构

`SlinkWeb.Layouts.app/1` 按登录状态与权限组合出顶部导航：

| 元素 | id / 路径 | 显示条件 |
|---|---|---|
| 品牌（`slink2` + 图标） | `→ /` | 始终 |
| Home | `→ /` | 始终（小屏隐藏） |
| Extension | `#nav-extension-link` → `/pages/extension` | 始终（小屏隐藏） |
| Tools 菜单 | `#tools` / `#tools-toggle` / `#tools-menu` | 始终 |
| ├ API Swagger UI | `/api/json/swaggerui`（新窗口） | 始终 |
| └ Live Dashboard | `/dev/dashboard`（新窗口） | `dev_routes` 开启（开发环境） |
| Admin 菜单 | `#admin-tools` / `#admin-tools-toggle` / `#admin-tools-menu` | 当前用户是管理员 |
| ├ Admin 仪表盘 | `#admin-dashboard-link` → `/admin` | 管理员菜单内 |
| 用户菜单 | `#user-tools` / `#user-tools-toggle` / `#user-tools-menu` | 已登录 |
| ├ 邮箱 | `#current-user-email` | 已登录 |
| ├ 管理员标记 | `#current-user-admin`（`(admin)`） | 管理员 |
| ├ OIDC Grants | `#oidc-authorization-link`（新窗口，Authx 授权页） | 已登录 |
| └ Sign out | `#sign-out-link`（`DELETE /sign-out`） | 已登录 |
| 登录按钮 | `#sign-in-link` → `/auth/user/authx` | 未登录 |
| 主题切换 | `.theme_toggle` | 始终 |
| 滚动行为 | `header.sticky top-0 z-40`（半透明 + backdrop blur） | 始终悬浮，页面滚动时保持不动 |

> 说明：旧版本文档把该菜单记为「Dev 菜单（`#dev-tools`）」，与当前代码
> 不一致；`#tools` 是常驻菜单，Live Dashboard 只是其中的开发环境条目。

## 下拉菜单行为

- `assets/css/app.css` 的 `.nav-tools` / `.nav-tools-menu` 规则负责
  hover / focus-within 展开；
- `assets/js/app.js` 处理点击切换、点击外部关闭、键盘 focus 与
  `aria-expanded` 同步（`aria-controls` 指向对应菜单 id）。

## 与首页改版的关系

- 首页改版（[home.md](home.md)）不改动导航结构：品牌与 Home 仍指向 `/`；
- 首页工具栏（范围/排序/视图/搜索）属于页面内容，不放进导航；
- 若后续首页需要入口（如「我的收藏」直达），优先用 `/?scope=collected`
  的链接，而不是新增导航项。

## 测试

```sh
mix test
```

- `test/slink_web/live/links/default_live_test.exs`：首页上的游客 / 已登录
  导航状态（`#home-sign-in-link`、`#home-extension-link`）；
- `test/slink_web/controllers/pages_controller_test.exs`：`/pages/*` 页面上的
  导航状态；
- `test/slink_web/admin_dashboard_test.exs`：仅管理员可见的 Admin 菜单
  （`#admin-tools`）。

`page_controller_test.exs` 已随旧 landing 首页删除（见 [pages.md](pages.md) 第 10 节）。
