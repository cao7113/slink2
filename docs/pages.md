# 网站页面规划与重构方案

> 文档类型：方案
> 状态：v0.2 已实现（2026-11-26，P1–P5）；第 3 节的首页口径**已被
> [首页改版：链接融合页](home.md) 取代**（双 Tab → 单一融合列表），
> 本文保留为 `/pages/*` 与迁移过程的历史记录
> 上游：[项目概览](_overview.md)（人工维护，本文不修改它）
> 相关：[核心链接模型](links-model.md)、[浏览器插件](extension-collector.md)、
> [首页改版](home.md)、[顶部导航](navigation.md)

## 1. 背景

目前已经具备：

- **链接基础模型**：`links`、`user_links`、`tags`、`sites`，URL 全局唯一与规范化
  （[links-model.md](links-model.md)）；
- **读取能力**：`Link.read_public`（公开链接流）、`Link.read_owned`、
  `UserLink` 的收藏 / 备注 / 取消收藏 action 与策略；
- **认证**：Authx OIDC 登录、顶部导航按登录态展示；
- **插件基础收藏**：WXT 插件可通过快捷键收藏当前页面，落到 `links` +
  `user_links`。

但网站本身仍然是“[首页与导航](home.md)”里那个营销 landing：`/` 由
`PageController.home/2` 渲染产品介绍，没有链接浏览，也没有插件引导。

本期要做的不是继续打磨 landing，而是**把 `/` 还原成产品首页**：一个真正
展示链接的页面；把营销内容与插件说明移到 `/pages/*`。

### 1.1 MVP 边界

本期包含：

- `/` 首页：未登录看公共链接，已登录默认也看公共链接，可切换到自己的收藏；
- `/pages/landing`：原 landing 内容迁移；
- `/pages/extension`：插件安装与使用引导；
- 导航、登录回流、空状态与测试的同步调整。

本期不包含：

- 链接详情页、提交/编辑表单、搜索与标签筛选、无限滚动；
- 插件商店发布、划词采集；
- 个性化推荐、关注、评论。

## 2. 目标信息架构

```text
/                       首页（链接展示）
  ├─ 未登录               公共链接流（read_public）
  └─ 已登录               默认「公共链接」；可切换「我的收藏」

/pages                  介绍类静态页
  ├─ /pages/landing      产品介绍（当前 / 的内容）
  └─ /pages/extension    插件引导：安装、连接账号、快捷键、FAQ

/admin                  管理后台（已存在）
/auth, /sign-in, ...    Authx 登录（已存在）
```

路由规划：

| 路径 | 处理 | 登录态 | 说明 |
|---|---|---|---|
| `/` | `SlinkWeb.HomeLive` | 可选 | LiveView，按登录态与 `?tab=` 渲染 |
| `/pages/landing` | `PageController.landing/2` | 任意 | 原首页营销内容 |
| `/pages/extension` | `PageController.extension/2` | 任意 | 插件引导页 |
| `/pages` | 重定向 | 任意 | `302 → /pages/landing`，暂不做索引页 |

`/` 不再走 Controller；`PageController.home/2` 与
`page_html/home.html.heex` 在迁移完成后删除。

## 3. 首页 `/`

> **已被取代（2026-11-29）**：本节描述的「公共链接 / 我的收藏」双 Tab 方案
> 将被 [home.md](home.md) 的融合页（单一列表 + 范围筛选）替换。
> 本节保留当时的决策依据与实现口径，不再作为实现依据。

### 3.1 未登录

目标：开屏即列表，让陌生人立刻看到“这里有什么”，而不是先读营销文案。

- **不设 Hero / 介绍区**：顶部导航下直接是工具栏 + 公共链接列表；
- 工具栏一行：页面标题（如「公共链接」）、`#home-sign-in-link`
  「Sign in with Authx」、「安装插件」→ `/pages/extension`；
- **公共链接流**：`Link.read_public`，按 `updated_at desc` 排序、加载更多分页；
- 每个条目展示：标题（外链）、host/站点、描述、公开标签、更新时间；
- 「了解 Slink」放在页脚或工具栏文本链接 → `/pages/landing`；
- 不展示“收藏”按钮；点击收藏先引导登录（登录后回到 `/`）。

### 3.2 已登录

目标：登录后的 `/` 仍是公共列表，个人收藏作为第二个 Tab。

- 默认 Tab：**公共链接**（`?tab=discover`，也是缺省值）；
- 第二个 Tab：**我的收藏**（`?tab=library`）；
- 公共链接 Tab 中，未收藏的条目提供「收藏」按钮，直接调用
  `UserLink.collect`，无需跳转；
- 我的收藏数据：`UserLink`（actor 本人）→ `link`，按 `collected_at desc` 分页；
  条目额外展示个人备注，并提供「取消收藏」（后续可加「编辑备注」）；
- 已登录时首屏不再放登录 CTA；保留「安装插件」入口。

> Tab 只允许 `library` / `discover` 两个值；非法值回落到 `discover`，避免把
> 任意 query 直接映射到查询。

### 3.3 URL 状态与交互

- `?tab=library|discover`、`?page=N` 用 `push_patch` 维护，浏览器前进/后退可用；
- 切换 Tab 时重置分页并重新拉取，不清空滚动位置之外的状态；
- 分页使用**加载更多**：`stream/3` 追加（`at: -1`），切换 Tab 时
  `reset: true`；没有下一页时隐藏按钮。

### 3.4 数据读取

首页是 LiveView（`SlinkWeb.HomeLive`），`on_mount` 使用
`SlinkWeb.Auth.LiveUserAuth, :live_user_optional`，因此：

- 游客 actor 为 `nil`，只能读到 `visibility == :public`；
- 登录用户 actor 为本人，可读自己的 `user_links`。

查询示意（实际实现见 `lib/slink_web/live/home_live.ex`）：

```elixir
# 公共链接：每页多取一行来判断是否还有下一页，未新增分页 DSL
Link
|> Ash.Query.filter(visibility == :public)
|> Ash.Query.load([:site, :tags])
|> Ash.Query.sort(updated_at: :desc)
|> Ash.Query.limit(25)
|> Ash.Query.offset(page * 24)
|> Ash.read(domain: Slink.Links, actor: actor)

# 我的收藏
UserLink
|> Ash.Query.filter(user_id == ^user.id)
|> Ash.Query.load(link: [:site, :tags])
|> Ash.Query.sort(collected_at: :desc)
|> Ash.Query.limit(25)
|> Ash.Query.offset(page * 24)
|> Ash.read(domain: Slink.Links, actor: user)
```

注意：

- 不加载 `submitter`，避免把邮箱带到页面；
- 公共流同时包含“自己提交的 private 链接吗？”——不包含。首页是公共
  发现流，private 只在管理后台/后续“我的提交”里处理；
- `user_links` 只可能指向 public 链接（`EnsureCollectible` 保证），链接转
  private 时也会被 `EnsureVisibilityChange` 阻止，因此收藏 Tab 不会泄露
  他人的 private 链接。

### 3.5 流式渲染与空状态

按项目约定使用 LiveView streams：

- `stream(socket, :links, items, reset: true)` 切换 Tab/刷新；
- `stream(socket, :links, items, at: -1)` 加载更多；
- 模板父元素 `id="home-links"` + `phx-update="stream"`，空状态用
  `hidden only:block`；
- 数量、是否有下一页用独立 assign（streams 不可枚举）。

空状态文案：

| 场景 | 文案 | 操作 |
|---|---|---|
| 游客、无公开链接 | 还没有公开链接 | 登录 / 安装插件 |
| 已登录、收藏为空 | 还没有收藏任何链接 | 去「公共链接」看看 / 安装插件 |
| 已登录、公共流为空 | 暂时没有公开链接 | 安装插件收藏第一条 |

### 3.6 错误与降级

- 查询失败：页面仍渲染导航与标题，列表区域显示「加载失败，请重试」；
- 游客访问 `?tab=library`：忽略该 Tab，回落到公共链接（或引导登录）；
- 分页越界：回落到第一页。

## 4. `/pages` 介绍页

### 4.1 实现方式

静态内容，不需要状态，继续用 Controller + HEEx：

```elixir
scope "/pages", SlinkWeb do
  pipe_through :browser

  get "/", PageController, :pages          # redirect to /pages/landing
  get "/landing", PageController, :landing
  get "/extension", PageController, :extension
end
```

- `landing.html.heex`：把现有 `home.html.heex` 的主体内容整体迁移；
- `extension.html.heex`：新增，见 4.3；
- 两个页面共用 `Layouts.app`，导航与首页一致；
- 页面文案与插件文档共用一份心智模型，避免两处说法不一致。

### 4.2 landing 迁移要点

- 现有 Hero、how-it-works、CTA 内容保留，语言可继续英文；
- CTA 调整：
  - 主按钮「打开 Slink」→ `/`（不再直接登录）；
  - 次按钮「安装插件」→ `/pages/extension`；
  - 保留登录入口，但登录后回到 `/`，不要回到 landing；
- `/` 上的「了解 Slink」指向本页；
- 迁移后删除 `PageController.home/2` 和 `home.html.heex`。

### 4.3 插件引导页 `/pages/extension`

面向普通用户，分三块：

1. **它做什么**：一键收藏当前网页，自动去重，个人收藏在网站可见；
2. **安装与连接**
   - Chrome Web Store（商店发布前显示「即将上线」）；
   - 本地安装：`WXT_UNPACKED=1 bun run build` + 加载
     `.output/chrome-mv3`（标注为开发者方式）；
   - 固定扩展 ID / 回调地址说明折叠到「开发者」区块；
   - 打开 popup → 选择服务环境 → Authx 登录；
3. **使用**
   - 快捷键：macOS `⌘ + E`，其他平台 `Alt + Shift + S`。如有冲突，可在
     `chrome://extensions/shortcuts` 修改，或在 popup 中点击「修改快捷键」；
   - badge 含义：`…` 进行中、`✓` 成功、`!` 失败；
   - 收藏幂等：已存在则直接加入个人收藏；
   - 常见问题：本地证书（`slink2.s`）、生产 Authx 客户端未配置时的提示。

页面中的按钮 id（供测试与后续埋点）：

```text
#extension-install-store   （禁用态占位）
#extension-install-dev
#extension-shortcut
```

## 5. 导航与登录回流

`SlinkWeb.Layouts.app/1` 需要同步：

- 品牌 / Home 链接仍指向 `/`；
- 新增（或放入用户/页脚）：
  - 「插件」→ `/pages/extension`；
  - 「关于」/「产品介绍」→ `/pages/landing`；
- 游客导航不显示「我的收藏」；登录后用户菜单保持不变；
- 登录入口仍为 `/auth/user/authx`。

登录回流（`store_return_to`）当前会把上一页写进 session。需要确认：

- 从 `/pages/landing` 登录 → 现状会回到 landing；建议 landing 的主 CTA
  改为「打开 Slink」，不直接触发登录；
- 从 `/` 的公共链接流登录 → 回到 `/`，符合预期；
- 若后续需要显式指定回流地址，可支持 `?return_to=/`，但不在本期。

## 6. 实施阶段

| 阶段 | 内容 | 状态 |
|---|---|---|
| P1 路由骨架 | `/pages/landing`、`/pages/extension`、`/pages` 重定向；landing 模板迁移；`/` 挂 `HomeLive`；更新导航 | ✅ |
| P2 游客首页 | `HomeLive` 公共链接流、加载更多、空状态、登录/插件 CTA | ✅ |
| P3 登录首页 | 公共/我的收藏 Tab、收藏/取消收藏、个人备注展示 | ✅ |
| P4 介绍页 | `/pages/extension` 内容、landing CTA 调整、导航互链 | ✅ |
| P5 清理 | 删除 `PageController.home/2`、`home.html.heex`、旧测试 | ✅ |

依赖：P2/P3 不变更领域模型；若后续要加「按收藏数/更新时间排序」或搜索，
需要新增 read action，不在本期。

## 7. 测试计划

### LiveView

`test/slink_web/live/home_live_test.exs`：

- 游客：只看到 `visibility: :public` 的链接；private 链接不出现；
- 游客：看不到 Tab 栏；看到登录/插件入口；
- 已登录：默认「公共链接」，可切换到「我的收藏」；
- 已登录：「我的收藏」只包含本人 `user_links`；
- 空状态：无公开链接 / 无收藏时展示对应文案；
- 分页：加载更多后新链接追加，已加载的条目不重复；
- 排序：公共流按 `updated_at desc`；
- 收藏 / 取消收藏：点击后列表与数据库状态一致（P3）；
- `?tab=` 非法值回落。

使用已有的 `Slink.LinksFixtures.link_fixture/2`、`eligible_user_fixture/1`、
`collect_fixture/2`；LiveView 登录用 `AshAuthentication.Plug.Helpers.store_in_session`
+ `init_test_session`（参考 `page_controller_test.exs`）。

### Controller

`test/slink_web/controllers/pages_controller_test.exs`：

- `/pages/landing` 200，包含原 Hero 文案与插件 CTA；
- `/pages/extension` 200，包含快捷键、安装说明、关键 id；
- `/pages` 302 → `/pages/landing`。

### 回归

- 删除/改写 `page_controller_test.exs` 中针对 landing 的断言；
- 顶部导航测试改为在首页与页面页断言登录态菜单；
- 管理员菜单/Dev 菜单测试保持不变。

## 8. 文档重构

### 8.1 当前问题

- 文档平铺，没有入口；`_overview.md` 是人工维护，其他文档缺少状态标注；
- `home.md` 记录的是即将被替换的 landing，容易和真实首页混淆；
- `extension-collector.md` 已 800+ 行，方案、接口、测试、验收混在一起。

### 8.2 本期落地

- 新增 [docs/README.md](README.md)：文档索引、阅读顺序、状态约定；
- 新增本文 `pages.md`：页面方案；
- `home.md` 顶部标注「现状记录，目标见 pages.md」，导航部分继续保留，
  等 P5 清理时再决定是否并入本文或删除；
- `links-model.md`、`links-model-research.md` 的参考列表补充页面文档；
- `_overview.md` **不修改**（人工维护；阶段目标如需更新由人完成）。

### 8.3 后续拆分

- 插件文档拆为 `docs/extension/{overview,api,onboarding}.md`；
- `home.md` 的导航细节在 P5 后并入 `pages.md` 或新建 `docs/navigation.md`；
- 文档目录暂不整体搬移，避免大范围链接失效；新增文档带类型/状态头即可。

## 9. 已确认决策

| 编号 | 决策 |
|---|---|
| H1 | 登录后默认进入「公共链接」，个人收藏为第二个 Tab |
| H2 | 首页不设 Hero，开屏即链接列表 |
| H3 | 分页使用「加载更多」（追加式），不做页码 |
| H4 | 公共流按 `updated_at desc` 排序 |
| H5 | `/pages` 直接重定向到 `/pages/landing`，不做索引页 |

实现口径（如后续要改再调整）：

1. 插件引导页对未发布商店版本显示「即将上线」占位。
2. `/` 的「收藏」按钮在登录态直接就地收藏，不弹确认。

## 10. 实现状态

| 文件 | 作用 |
|---|---|
| `lib/slink_web/live/home_live.ex` | `/`：公共链接流、我的收藏 Tab、收藏/取消收藏、加载更多 |
| `lib/slink_web/controllers/page_controller.ex` | `pages/2` 重定向、`landing/2`、`extension/2` |
| `lib/slink_web/controllers/page_html/landing.html.heex` | 由原 `home.html.heex` 迁移 |
| `lib/slink_web/controllers/page_html/extension.html.heex` | 插件安装、连接、快捷键、FAQ、开发者安装 |
| `lib/slink_web/router.ex` | `home_routes` LiveView、`/pages/*` 路由 |
| `lib/slink_web/components/layouts.ex` | 导航新增 Extension 入口（`#nav-extension-link`） |
| `test/slink_web/live/home_live_test.exs` | 游客/登录、Tab、收藏、加载更多、空状态 |
| `test/slink_web/controllers/pages_controller_test.exs` | 重定向、landing、extension 页面 |

已删除：`PageController.home/2`、`page_html/home.html.heex`、对应的
`page_controller_test.exs`。

验证：`mix test`（79 tests）、`mix precommit` 通过。

## 11. 参考

- [项目概览](_overview.md)
- [核心链接模型](links-model.md)
- [浏览器插件](extension-collector.md)
- [首页改版：链接融合页](home.md)、[顶部导航](navigation.md)
- 代码：`lib/slink/links/link.ex`、`lib/slink/links/user_link.ex`、
  `lib/slink_web/router.ex`、`lib/slink_web/components/layouts.ex`
