# 首页：融合链接页（现状与布局决策）

> 状态：v3.29（2026-12-02），P0–P5、列表展开体验、右侧 Tags / Sites 及个人置顶已实现。本文描述**当前实现**。
> 未实施项见「未做与后续优化」及「右侧 Tags 决策」。上游：
> [项目概览](_overview.md)、[顶部导航](navigation.md)。
> 相关：[核心链接模型](links-model.md)、[收藏功能设计](collect-design.md)、
> [浏览器插件](extension-collector.md)、[网站页面规划](pages.md)。

## 1. 概述

`/` 是链接列表的默认视图：**一个融合列表**，每行 = 共享 `Link` + 当前用户的
`UserLink`（可能为空）。收藏不是另一个页面，而是列表上的一种状态。

目标：

- 范围、排序、标签、站点、关键词全部用 URL 参数表达，可分享、可后退；
- 收藏/取消、置顶/取消置顶、提交者/管理员删除链接、私人标题/备注、详情面板都在列表内完成；
- 键盘可完成移动、打开、收藏、编辑、搜索；
- 游客看到同一列表（无个人层、无身份筛选），收藏时引导登录。

非目标：多风格/多视图、私人标签与分组、公开个人主页/关注/点赞、全文检索
与排序评分、推荐/热度、编辑请求界面。

术语约定：

- `Collect`：将链接加入个人收录；`Uncollect`：取消个人收录。页面操作、提示与键盘帮助统一使用这两个术语。
- `Favor`（喜欢）与 `Read later`（稍后再读）是未来独立操作，不等同于 `Collect`。

## 2. 模块与路由

| 项 | 位置 |
|---|---|
| 首页 LiveView | `SlinkWeb.Links.DefaultLive`（`lib/slink_web/live/links/default_live.ex`） |
| feed 读取 | `Slink.Links.Queries.Feed.page/3`（`lib/slink/links/queries/feed.ex`） |
| 行类型 | `Slink.Links.Queries.FeedItem`（`feed_item.ex`） |
| 读 action | `Link.read_feed`（`lib/slink/links/link.ex`） |
| 测试 | `test/slink_web/live/links/default_live_test.exs`、`test/slink/links/queries/feed_test.exs` |

`Queries` 与 `Commands` 对称，都是 `Slink.Links` 的**下游**：只读组合依赖
Links/资源，`Links` 不反向依赖 Queries。

路由由编译期配置选择，便于换实现或回滚：

```elixir
# lib/slink_web/router.ex
@link_list_live Application.compile_env(:slink, :link_list_live, SlinkWeb.Links.DefaultLive)

scope "/" do                       # 不加 alias：模块已是全名
  pipe_through :browser
  ash_authentication_live_session :home_routes,
    on_mount: [{SlinkWeb.Auth.LiveUserAuth, :live_user_optional}] do
    live "/", @link_list_live, :index
  end
end
```

## 3. 融合行 FeedItem

| 字段 | 来源 / 含义 |
|---|---|
| `id` | `links.id`，行稳定键；DOM `#link-<id>` |
| `link` | `title` / `url` / `desc` / `visibility` / `inserted_at` / `updated_at`，含 `site`、`tags` |
| `my_user_link_id` | 当前用户的个人关系记录 ID；可存在但尚未收藏 |
| `my_title` | `user_links.title`，私人标题覆盖 |
| `my_note` | `user_links.personal_note` |
| `my_collected_at` | 最近收藏时间；重复 collect 会刷新 |
| `my_pinned_at` | 置顶时间 |
| `collected?` | `my_collected_at != nil` |
| `pinned?` | `my_pinned_at != nil` |
| `mine?` | 服务端算 `link.submitter_id == actor.id`，不下发邮箱 |
| `private?` | `link.visibility == :private`，只会出现在提交者自己的行上 |
| `timestamp` | 按当前 `sort` 取 `updated_at` / `inserted_at` / `my_collected_at` / `my_pinned_at` |
| `display_title` | `my_title \|\| link.title`（展示规则唯一处） |
| `display_note` | `my_note`，没有个人关系记录时为 `nil`；取消收藏后保留已有备注 |

不变式：

| 编号 | 不变式 |
|---|---|
| I1 | 一页内同一 URL 只出现一次（`UserLink` 侧由 `UNIQUE(link_id, user_id)` 保证） |
| I2 | 不展示他人的 `user_links`；由 `UserLink` read 策略保证，不靠 UI 过滤 |
| I3 | 游客 `my_*` 全为 `nil`，且不查询 `user_links` |
| I4 | `private` 只对提交者可见，由 `Link` read 策略保证 |
| I5 | 收藏态以服务端为准；失败用 flash 明示，不留假状态 |
| I6 | 同一数据集下，登录用户的 `all` = `collected` ∪ `uncollected` |

## 4. 查询与筛选

同一出口 `Queries.Feed.page/3`，按 scope 选两种形态：

```text
形态 A（Link 基准）    scope ∈ {all, uncollected, mine}
形态 B（UserLink 基准）scope ∈ {collected, pinned}（分别按 collected_at / pinned_at 排序）
```

- 形态 A 通过受限加载取回「我自己的」`user_links`
  （`load(user_links: Ash.Query.filter(UserLink, user_id == ^actor.id))`），
  策略链仍然生效；游客跳过该加载。
- 形态 B `load(link: [:site, :tags])`，`collected` 只读 `collected_at` 非空记录，
  `pinned` 只读 `pinned_at` 非空记录；tag/site/q 通过 `link` 关系过滤。
- `page(actor, params, opts \\ [])` 返回 `{:ok, items, more?}`；
  `params` 支持 atom/string 键，`opts` 支持 `:page_size`（默认 24）。

### 4.1 范围 `scope`

| 值 | 含义 | 登录 |
|---|---|---|
| `all`（默认） | 我能看到的全部，**含自己提交的 private** | 否；游客即 public |
| `pinned` | 我置顶的链接，可包含未收藏项 | 是 |
| `collected` | 我收藏的（含自己收藏的 private；导航标签为 `Collected`） | 是 |
| `uncollected` | 我能看到但未收藏的（与 collected 互补，I6） | 是 |
| `mine` | 我提交的，含 private | 是 |

游客带身份 scope 时忽略参数、回落 `all`；回落同时在 `Feed.normalize/2` 和
`read_feed` 内有兜底。

### 4.2 排序 `sort`

| 值 | 排序键 | 备注 |
|---|---|---|
| `updated`（默认） | `updated_at` | 所有范围 |
| `submitted` | `inserted_at` | `mine` 的默认 |
| `collected` | `collected_at` | 仅 `collected` 范围；其他范围回落 |
| `pinned` | `pinned_at` | 仅 `pinned` 范围；其他范围回落 |

所有排序默认降序；同一排序值按 `id` 的相同方向稳定排序。工具栏的方向按钮可切换升序，
升序通过 `direction=asc` 保存在 URL 中。

### 4.3 筛选

- `tag`：一个或多个公共标签名；多选时条目必须同时包含全部选中 tag（AND）；
  `tags.name` 是 ci_string，大小写不敏感。单选旧链接 `?tag=Elixir` 继续兼容；
- `site`：host 相等，参数统一小写；
- `q`：对 `title` / `url` / `desc` 做 `ILIKE '%q%'`；先 `trim`、上限 100
  字符、转义 `%` `_` `\`；空串视为无。输入停止 300ms 后实时筛选，并用
  URL replace 更新查询参数；Enter 或放大镜按钮可立即提交；
- 当前搜索框不解析 tag 搜索语法；后续可考虑支持 `#aTag` 或 `tag:xxx`，
  具体语法待定。
- 桌面搜索框宽度固定为 38rem，窄屏按可用宽度适配；高度为 40px。启用的筛选 chips
  以小字号显示在搜索框下方，可分别清除；同时启用多个筛选时显示 `Clear all`。
- 条目和展开详情中的 tag 共享 URL 选中状态：点击切换筛选，再点高亮 tag 可取消；
  后续右侧 tag 列表可复用这一状态。
- 三者可组合，且作用于 link，不影响 scope 的 `exists` 子句。

### 4.4 分页

每页默认 20 条，仅当当前页最后一条滚动到视窗底部时才加载下一页，不提前连续预取；
最多自动加载前 3 页，之后仍可通过「Load more」手动继续。加载时在视窗底部显示明显的
旋转指示和状态提示。切换 scope/sort/筛选时 `reset: true` 重拉。
`page` 只存在于 LiveView 内部，不写入 URL。`offset` 翻页期间插入新行可能重复/跳项，
MVP 接受；keyset 分页未做。每条目显示当前结果顺序编号（`#1` 起），随列表重载重新编号，
不是持久链接 ID。Feed 末尾显示已到底的提示；按 `n` 会将高亮向下移动一个页面，
若目标行尚未加载则先加载下一页，未高亮时选中首条。

## 5. URL 状态

| 参数 | 取值 | 默认 | 非法值 |
|---|---|---|---|
| `scope` | `all` / `pinned` / `collected` / `uncollected` / `mine` | `all` | 回落 `all` |
| `sort` | `updated` / `collected` / `pinned` / `submitted` | 按范围 | 回落范围默认 |
| `direction` | `asc` / `desc` | `desc` | 回落 `desc` |
| `tag` | 字符串或字符串列表 | 无 | 无匹配即空结果 |
| `site` | host 字符串 | 无 | 同上 |
| `q` | 字符串 | 无 | 空白视为无 |
| `link` | uuid | 无 | 非法/不可见 → 不打开面板 |

约定：

- 参数**白名单归一化**，绝不把 query 直接塞进 filter；
- 切换 scope/sort/direction/tag/site/q → 重置分页并重拉；`link` 变化**只更新面板**；
- 一律 `push_patch`，前进/后退可用；scope/sort 切换保留 tag/site/q；
- `?tab=` 一律忽略（F7），旧外链落到默认视图；
- 登录回流依赖 `store_return_to`，`path + query_string` 原样保留。

## 6. 页面与交互

```text
[顶部导航]
[Pin 图标 + 书签工具条：最多 20 项；超出后查看全部]
┌─────────────────────────────────────┬───────────────────────┐
│ ┌ 筛选操作区（滚动时固定）───────┐  │ Tags [Hot] [Latest]    │
│ │ [scope chips] [sort] [?]        │  ├───────────────────────┤
│ │ [搜索框] [筛选 chips]           │  │ Sites [Hot] [Latest]  │
│ └────────────────────────────────┘  │                       │
│ [FeedItem]                           │                       │
│   [详情：URL / 操作 / 原地编辑]       │                       │
│ [FeedItem]                           │                       │
│ [Load more]                          │                       │
└─────────────────────────────────────┴───────────────────────┘
```

- 桌面布局为左侧筛选操作区与链接列表、右侧 Tags 和 Sites 区域；右侧栏滚动时保持在视口内，较窄屏幕改为单栏。
- 首页顶部留白为 12px（窄屏）/16px（较宽屏）；桌面主栏与侧栏间距为 24px，条目间距收紧至 6px，
  卡片使用紧凑内边距与单行标题/摘要，便于一屏浏览约 8 条；侧栏模块间距为 12px。
- 筛选操作区（scope、sort、搜索与当前筛选 chips）在页面滚动时吸附于固定顶部导航下方。
  它仍处于正常文档流中；链接列表继续使用页面原生上下滚动，不创建独立滚动容器。
- 筛选区与列表内容使用相同列宽；高亮行在上移或下移时会避开顶部导航和筛选区，始终滚入可视区域。
- 右侧 Tags 提供 Hot / Latest 两种排序和链接筛选；Sites 的 Hot / Latest 列表待实现。
- 游客：隐藏身份 scope 与 `collected` / `pinned` 排序；全局导航保留登录和 Extension 入口；
  点 Collect 跳登录。
- 行：`#link-<id>`；悬浮时以浅靛蓝边框、微弱底色和柔和阴影提示可交互，不盖过高亮 ring。
  紧凑态标题、备注摘要与描述各限一行（悬停标题或摘要可查看完整内容），按顺序显示
  host / 提交相对时间 / 提交者 ID 前 6 位 / 已收藏时的相对收录时间、标签（以靛蓝色 pill 区分）、
  Personal note 摘要（无备注则省略）；host 与标签可点击筛选。
- 收起列表中的 tag 可点击筛选；提交者或管理员可直接在列表行添加 tag，但移除操作只在展开详情提供。
  `t` 直接聚焦当前可编辑条目的添加标签输入框，不展开详情。
- Copy link 按钮紧邻标题链接；未收藏时书签图标、已收藏时划线书签图标与上下箭头
  统一在标题行右上角，图标按钮保留无障碍名称与悬停提示，展开前后位置不变。
- 登录用户可独立置顶或取消置顶，不要求先收藏；`Pinned` scope 显示自己的置顶项，
  按 `pinned_at desc, id desc` 排序。置顶只影响该 scope，不改变其他 scope 的排序。
  Pin / Unpin 使用图标按钮，并通过友好悬停提示说明操作效果。
- 提交者或管理员可在有权限的链接行使用垃圾桶图标删除链接；悬停显示删除提示，
  按 `d` 也可请求删除当前高亮行，点击或快捷键后都会先确认。删除为不可撤销的硬删除，
  会连带移除收藏和标签关联，但不会删除共享 Tag 本身；提交者不能删除已被其他用户收藏的链接，
  管理员可删除。
- 私人层编辑：已收藏条目展开后显示完整 Personal note 和私人标题自动保存输入框，
  停止输入约 500ms 或离开输入框时保存。展开时不自动聚焦；`i` 聚焦备注并将光标放在末尾。
  私人标题已有值时显示该值；未设置时输入保持空白，以 placeholder 提示可设置自定义标题，不显示额外字段标签。
  保持共享标题不变时不产生私人覆盖，清空标题回退共享标题。
  保存失败保留输入并显示错误；未收藏**无编辑入口**。
- 详情面板：`?link=` 打开后在原卡片内展开，不增加第二层卡片；标题保持原位，展开区按顺序显示
  完整 URL、站点与提交/提交者/收录时间、标签、完整 Personal note 编辑区及私人标题输入。
  不显示提交者邮箱；完整展示名列入后续 TODO。目标不在列表中时，面板提供完整信息。
- 如果目标不在当前已加载的 stream 中，详情会在列表后兜底展示，并提示该条目不在已加载列表中。
- 空状态：按 scope 分支；有筛选但无结果时显示「No matching links」与
  `Clear filters`；查询失败保留工具栏并提供重试。

### Pin bar（Pinned 书签工具条）

- 仅登录用户可见，位于顶部导航下方；游客不显示。
- 左侧 Pin 图标打开 `Pinned` scope，悬浮提示与列表中的 Pin 操作一致。
- 按 `pinned_at desc, id desc` 排列，最多显示 20 项；超过时显示 `View all`，进入完整 Pinned 列表。
  当前不支持手动排序。
- 书签标签使用个人标题覆盖（`UserLink.title`），为空时回退共享标题；标签宽度受限并截断，
  悬浮书签可查看完整标题。
- 有安全的 HTTPS favicon 时显示站点图标；URL 无效或图片加载失败时回退到链接图标。
- 每项提供 Unpin 图标按钮，可直接取消置顶；操作立即生效，不要求先进入 Pinned 列表，
  也不需要确认。取消后该项从工具条移除。
- 没有置顶项时显示提示；读取失败时显示错误状态。工具条只展示快捷链接，不改变收藏状态。

### 列表条目与展开模式

**状态：v3.6 已实现。** 保留单一融合列表，不另设详情页或独立详情侧栏；
详情直接延展原卡片，列表与展开态沿用同一信息顺序和操作区。

#### 收起时的条目

- 内容严格按顺序展示：可点击标题（标题末尾带外链图标）和紧邻标题的 Copy link 按钮；
  host、提交相对时间、提交者 ID 前 6 位、已收藏时的相对收录时间；标签与可用时的标签添加输入框；
  Personal note 摘要。
- 标题默认使用有效标题（共享标题或用户的私人覆盖标题），最多两行；没有私人覆盖时直接使用共享标题。
- Personal note 摘要最多两行；无备注时完全省略。摘要只读，编辑在展开时完成。
- 收藏/取消收藏图标及展开箭头位于标题行右上侧；标题使用剩余宽度并可自然换行。
  标签和站点可点击筛选。

#### 展开时的内容

- 只有选中的一个条目展开。标题仍保留在条目顶部，完整显示且不重复；Copy link 仍紧邻标题。
- 标题下方按顺序显示完整 URL（可点击、带外链图标，Copy link 紧邻 URL）；站点、
  提交时间、提交者、已收藏条目的收录时间；标签；Personal note 编辑框；私人标题输入框。
- 提交时间先显示相对时间，并追加绝对时间；不显示「Site / Submitted / Submitter」字段标签，
  提交者暂时显示 ID 前 6 位，不展示邮箱。
  后续以产品允许公开的提交者展示名替换，见下方 TODO。
- 已收藏条目在站点/提交信息旁显示相对收录时间和完整绝对时间；未收藏条目不显示收录时间。
- Personal note 摘要只在紧凑态显示并使用低对比度样式；展开态只显示完整编辑区，避免重复。
  输入框横向占满可用行宽，显示当前字符数 / 2000 及即时自动保存状态；展开时不自动聚焦，
  按 `i` 聚焦并将光标放在文字末尾。保存失败保留输入并显示错误状态。
- 私人标题输入框位于 Personal note 之后；已有私人标题时显示其内容，未设置时通过 placeholder
  提示可输入自定义标题，不显示额外字段标签；修改后自动保存，清空后回退显示共享标题。
- 有权限的提交者或管理员可在列表行或展开详情添加 tag，但仅在展开详情中移除 tag；
  成功提示会标明操作的 tag 和链接标题；移除不弹二次确认。其他用户只能浏览或按标签筛选。
- 展开详情中的站点与提交时间使用自然句式展示，不显示字段标签；个人收录时间追加在相同信息行中。
  完整链接直接展示，不显示 URL 字段标签。
- Copy link 与标签编辑控件位于各自内容旁；收藏/取消收藏图标和展开箭头统一在标题行右上侧，
  展开前后位置不变。其余详情内容在原卡片内纵向延展，不另建详情卡片。

#### 展开/收起与操作行为

- 每行使用**上下箭头图标**表示展开/收起，不显示「详情」等按钮文字。箭头固定在标题行右上角的操作组中，展开前后不移动；通过方向变化表达状态。
- 箭头是独立的展开按钮，不与打开原链接、收藏或编辑操作共用点击区域；提供明确的无障碍名称、状态及悬停提示。
- 点击卡片空白处会将高亮移到该条目并展开；点击展开箭头也会同步移动高亮。标题外链、复制、收藏和筛选等控件仍执行各自操作。
- 展开仍对应现有 `?link=<id>` URL 状态；点击箭头切换当前条目，浏览器前进/后退可恢复展开状态。展开态点击卡片空白处不收起，只有点击展开箭头或键盘操作才切换状态。
- 移动高亮时会先收起当前展开项；`Esc` 在输入框/备注区等可编辑控件有焦点时仅失焦；无输入焦点时先关闭详情并保留高亮，再按一次清除高亮。
- `i` 聚焦 Personal note 输入框并将光标放在末尾；打开详情不自动聚焦。备注和私人标题均自动保存；清空私人标题后回退显示原始共享标题。
- `t` 聚焦当前可编辑条目的添加标签输入框；无论条目收起或展开，都不改变详情状态。
- 桌面与窄屏采用相同的信息顺序和箭头位置规则；窄屏只允许自然换行，不将展开内容改成另一种详情模式。

#### 待办（TODO）

- TODO：建立或接入允许公开的提交者展示名；完成后将临时显示的 ID 前 6 位替换为展示名。

### 动作矩阵

| 动作 | 游客 | 登录未收藏 | 登录已收藏 | 提交者 |
|---|---|---|---|---|
| 打开原链接 / 详情 | ✅ | ✅ | ✅ | ✅ |
| `Collect` | 引导登录 | ✅ `Links.collect_link/3` | — | ✅ |
| `Uncollect` | ❌ | — | ✅ 清空 `collected_at`，保留其他个人状态 | ✅ |
| `Pin` / `Unpin` | 引导登录 | ✅ `Links.pin_link/2` | ✅ `Links.unpin_link/2` | ✅ |
| 私人标题 / 备注 | ❌ | ❌ | ✅ `Links.update_user_link/3` | ✅ |
| 共享标题/描述/标签 | ❌ | ❌ | ❌ | ✅ `Links.update_link/3` |
| 可见性 / 删除 | ❌ | ❌ | ❌ | ✅（提交者无他人收藏时；管理员可删除任意链接） |

## 7. 键盘

`.FeedKeys` colocated hook 负责行高亮与快捷键；高亮/帮助浮层在客户端完成，
服务端处理 open/collect/uncollect 与个人字段自动保存事件，与鼠标路径共用 handler。
快捷键帮助浮层也按以下功能分类展示。

### 导航与选中

| 键 | 行为 |
|---|---|
| `j` / `k` | `j` 下移、`k` 上移一项 |
| `↓` / `↑` | 下/上移动一项 |
| `←` / `→` | 在 scope 间循环切换；展开编辑器时会提示先收起 |
| `f` | 关闭当前详情（若已展开），并高亮、滚动至首条 Feed |
| `n` | 向下移动一个 Feed 页面；目标尚未加载时自动加载更多，至末尾后显示提示 |
| `Enter` | 打开当前高亮行的详情 |
| `Esc` | 可编辑控件失焦；否则关闭帮助或详情并保留行高亮；没有打开的层时清除高亮 |

首次按 `j` / `k` 或方向键时选中鼠标附近的可见条目；若详情已展开则先收起。

### 链接操作

| 键 | 行为 |
|---|---|
| `o` | 新窗口打开原链接 |
| `c` | 收藏高亮行 |
| `u` | 请求取消收藏高亮行；确认后清空收藏时间，保留其余个人状态 |
| `d` | 请求删除高亮行（仅有删除权限时）；确认后永久删除链接及其关联，不删除共享 Tag |

对已收藏条目再次触发收藏（包括快捷键 `c`）时会刷新 `collected_at`，使其在
Collected 列表中移到顶部，并通过右下角 flash 告知用户最近收藏时间
（`YYYY-MM-DD HH:mm`）。条目重排后高亮选择与可视区如何处理仍待定。

取消收藏会先显示应用内确认对话框；确认后只清空 `collected_at`，保留置顶、私人标题及备注。
`UserLink` 代表用户与链接的个人关系，不再等同于“已收藏”；`collected?` 和 `pinned?`
分别由 `collected_at`、`pinned_at` 是否为空决定。

### 编辑

| 键 | 行为 |
|---|---|
| `i` | 聚焦 Personal note 并将光标放在末尾；条目收起时先展开已收藏条目 |
| `t` | 聚焦当前高亮条目的添加标签输入框（需有编辑权限；不展开详情） |

### 搜索与帮助

| 键 | 行为 |
|---|---|
| `/` | 聚焦搜索框，并将光标移到文字末尾 |
| `h` / `?` | 快捷键帮助浮层 |

约束：焦点不在输入控件内、无 Ctrl/Alt/Meta、IME 组合期间不响应；每个快捷键
都有等价按钮；浮层 `role="dialog"` + 焦点管理。`.CopyLink` 负责复制 URL，
经服务端 flash 反馈。

## 8. 数据读取实现要点

- `read_feed` 用 `prepare fn` + `context.actor` 实现 scope/filter（多分支）；
  **preparation 在 `Ash.Query.for_read/4` 时执行，actor 必须传给 `for_read`**，
  否则会被当作游客。
- `all` 不重复写 policy 条件，`visibility == :public or submitter_id == me`
  由 `Link` 读策略负责。
- 索引：`links(visibility, updated_at desc, id desc)`、
  `links(submitter_id, updated_at desc, id desc)`、
  `user_links(user_id, collected_at desc, id desc)`、
  `user_links(user_id, pinned_at desc, id desc) WHERE pinned_at IS NOT NULL`。
- 相关 action：`Link.read_feed`；门面写入函数 `Links.collect_link/3`、
  `uncollect/2`、`pin_link/2`、`unpin_link/2`、`update_user_link/3`、`update_link/3`。

### 8.1 置顶 Link 技术方案

- **关系模型**：每个 `(user_id, link_id)` 仍由唯一 `UserLink` 表示；它是个人关系记录，
  不是收藏状态本身。`collected_at` 与 `pinned_at` 均可空，分别表示收藏与置顶状态。
- **写入**：`Links.pin_link/2` 在需要时创建 `UserLink`，之后由 `:pin` / `:mark_pinned`
  action 设置 `pinned_at`；`Links.unpin_link/2` 清空该字段。两个操作只允许登录用户对可见、
  可收藏链接执行，并复用 Link 行锁避免与可见性变更竞态。
- **取消收藏**：`Links.uncollect/2` 改为更新 `collected_at: nil`，不删除 `UserLink`，
  因而保留 pin、私人标题和备注。再次收藏会设置新的 `collected_at`，且不覆盖既有私人字段。
- **读取**：`collected` scope 过滤 `collected_at IS NOT NULL`；`uncollected` 是其补集，
  所以仅置顶但未收藏的条目仍属于 `uncollected`。新增登录用户专属 `pinned` scope，
  以 UserLink 为基准，过滤 `pinned_at IS NOT NULL`，按 `pinned_at DESC, id DESC` 分页。
- **排序范围**：`pinned` 是与其他 scope 并列的独立列表；置顶不会自动把条目移到 `all`、
  `collected` 等其他 scope 的顶部。
- **索引**：新增 `user_links(user_id, pinned_at DESC, id DESC)` 部分索引，
  只包含 `pinned_at IS NOT NULL` 的记录。
- **FeedItem/UI**：`collected?` 由 `my_collected_at` 推导，`pinned?` 由 `my_pinned_at`
  推导；Home 行和详情面板提供 Pin/Unpin，成功后重读当前行，Pinned 列表取消置顶时移除该行。
- **书签工具条**：登录用户读取 Pinned scope 的第一页，最多显示 20 项；Pin 图标和存在后续页时的
  `View all` 均链接到完整 Pinned 列表。标题优先使用个人标题并截断；favicon 仅使用 HTTPS URL，
  图片加载失败时显示链接图标。置顶/取消置顶后即时刷新工具条，不新增个人数据字段。
- **后续状态**：Read later、Like/评分/推荐度暂不实现；语义确定后再决定是否扩展 `UserLink`
  状态字段，不预先加入未使用字段。

## 9. 测试

- `test/slink/links/queries/feed_test.exs`：scope/sort 矩阵、Pinned 顺序、`all` 含自己
  private、I6 互补、他人 private/备注不可见、tag/site/q 过滤与组合、
  分页、FeedItem 映射与空值回退。
- `test/slink_web/live/links/default_live_test.exs`：游客/登录视图、scope
  chips、排序、收藏/取消三条路径、备注摘要与展开编辑、标题自动保存、收录时间、详情面板与隐私、搜索与筛选
  chips、右侧 Tags 排序与筛选、空状态、`?tab=` 忽略、数据属性与帮助入口。
- `test/slink/links/queries/tags_test.exs`：标签计数、用户可见范围、最近关联时间排序、
  并列排序与前 20 项限制。
- `test/slink/links/queries/sites_test.exs`：站点计数、用户可见范围、最近提交排序与前 15 项限制。
- JS hooks 不进 ExUnit；以 `mix assets.build` + 手工浏览器验收（高亮、IME、
  焦点）。
- 回归：导航、Admin/Dev、`/pages/*` 测试不受影响。

## 10. 决策与未做

已定：

- 单一融合列表；`all` 含自己 private（F2）；游客退化为 public；
- 个人置顶使用 `UserLink.pinned_at` 和独立 `pinned` scope；不影响其他 scope 的排序；
  Uncollect 清空 `collected_at`，保留其他个人状态；
- 详情在所选 FeedItem 下原地展开，展示与收藏、编辑等操作都在当前条目内完成；
  右侧 Tags 与 Sites 初版已实现；未收藏不可加备注（F5）；
- 详情省略重复标题；备注摘要仅在收起行显示，标题/备注输入在展开状态自动保存；
  `collected_at` 收起时相对显示、展开后绝对显示；`j/k` 移动时收起详情；
- 首页实现可替换、编译期配置（F13）；快捷键最小集默认开启（F4）；
- 不保留 `?tab=` 兼容（F7）；不显示邮箱，昵称字段就绪前只显示 `mine?`（F11）；
- 游客收藏登录回流沿用 collect-design D11（F8）。

未做（按需再评估）：精确计数（F12）、keyset 分页、多风格（F1）、私人标签
（F9）、热度/点击排序（F6）。

后续优化：`DefaultLive` 已约 1400 行，计划把工具栏、行、详情面板、帮助浮层拆成
函数组件（不用 LiveComponent），并把 `.FeedKeys` / `.CopyLink` 移入
`assets/js` 外部 hooks。

后续标签添加可改为独立弹窗：默认聚焦输入框，并提供最近添加、同站点高频及智能推荐标签；
点击推荐即可添加，也保留手动输入。当前收起行与展开态均提供内联添加框；只有展开态提供移除操作。

## 11. 右侧 Tags 决策

**状态：已实现。** 右侧 Tags 提供两个小 tab：`Hot tags`（默认）
和 `Latest tags`。每项显示标签名和关联链接数，每个 tab 最多显示 20 项；桌面端列表可独立滚动，
标题显示当前条目数，内容溢出时显示细窄滚动条。

- **Hot**：按关联链接数降序；数量相同时按标签名排序。
- **Latest**：按标签最近一次关联到链接的时间降序；时间相同时按标签名排序。
- 只显示当前用户可见范围内至少关联一个链接的标签。计数为去重链接数，不随当前
  scope 或 tag/site/q 筛选变化；游客仅统计 public links，登录用户另包含自己可见的
  private links。
- 点击标签复用现有 URL `tag` 筛选，与已有条件组合；再次点击已选标签可取消，
  多标签仍按 AND 匹配。
- `link_tags.inserted_at` 记录关联创建时间；当前是测试阶段，无需回填既有关系的
  历史时间，可清空测试数据。

聚合读取通过 `Link.read_feed` 应用现有可见性策略，并与 Sites 共用按批读取；筛选沿用现有
URL 状态。查询与 LiveView 测试覆盖排序、计数、用户可见范围、筛选切换及空结果。

### 性能 TODO

- 当前每次首页 LiveView 挂载都会分批扫描当前用户可见的所有链接及其 tag associations；
  分批限制单次内存，但整体读取量仍随链接数增长。标签编辑成功后也会重算。
- **短期建议：增加带版本号的聚合缓存。** 缓存必须按可见范围隔离（例如公共汇总 + 当前提交者
  的 private 汇总；管理员还需覆盖其可读的全部 private links），并让版本与相关数据写入保持一致；
  不能只依赖 TTL，否则会有过期计数或不同用户间的 private 数据串用风险。至少覆盖 LinkTag 增删、
  链接可见性变化、链接删除及 Tag 重命名。
- **后续方向：事件驱动的后台汇总。** 可由持久化的 LinkTag 变更事件触发异步重算或增量更新；
  还需处理链接可见性变化、级联删除和标签改名。异步投影天然有短暂延迟，需明确允许的陈旧窗口，
  并保证事件可重放、处理幂等。

## 12. 右侧 Sites

**状态：初版已实现。** 参考 Tags，在右侧增加 `Hot sites`（默认）与 `Latest sites`
两个 tab；每项显示 host 和关联链接数，每个 tab 最多显示 15 项；桌面端列表可独立滚动，
标题显示当前条目数，内容溢出时显示细窄滚动条。

- **Hot**：按当前用户可见范围内的关联链接数降序；数量相同时按 host 排序。
- **Latest**：按该站点最近提交的可见链接的 `links.inserted_at` 降序；时间相同时按
  host 排序。这里建议使用链接提交时间，而不是 `sites.inserted_at`（后者只表示站点首次被创建）。
- 计数为当前用户可见的链接数，不随当前 scope、tag/site/q 筛选变化；游客只统计 public
  links，登录用户另包含自己可见的 private links。没有任何可见链接的站点不显示。
- 点击 host 复用现有 URL `site` 筛选，与 tag、关键词等已有条件组合；再次点击当前已选站点可清除
  site 条件，不影响其他筛选。
- 聚合从遵循 Link 可见性策略的查询计算，不能直接读取全局 `Site.links` 计数，以免泄露
  他人的 private link 信息。

Sites 与 Tags 由同一个按批读取的聚合查询生成，避免对可见链接重复全量读取。

### 性能 TODO

- 当前每次首页 LiveView 挂载仍需扫描当前用户可见的所有 links 及站点关联；批量读取仅限制单批内存，
  总读取量仍随链接数增长。
- 与 Tags 共用带版本号的聚合缓存；按可见范围隔离（公共、用户自己的 private、管理员可见的全部 private），
  并覆盖链接新建/删除、可见性变化和站点归属变化。不能只依赖 TTL，否则计数可能过期或泄露 private 信息。
- 后续可由持久化事件驱动后台投影，需覆盖链接新增/删除、可见性变化、站点归属变更与级联删除，并保证
  事件处理幂等、可重放；异步结果需明确可接受的陈旧窗口。

排序与过滤沿用上述提案口径；查询和 LiveView 测试覆盖计数、可见性、排序及组合筛选。

## 13. 参考

- [项目概览](_overview.md)、[顶部导航](navigation.md)、[网站页面规划](pages.md)
- [核心链接模型](links-model.md)、[收藏功能设计](collect-design.md)、
  [浏览器插件](extension-collector.md)
- 代码：`lib/slink_web/live/links/default_live.ex`、
  `lib/slink/links/queries/feed.ex`、`lib/slink/links/queries/sidebar.ex`、
  `lib/slink/links/queries/tags.ex`、
  `lib/slink/links/queries/feed_item.ex`、
  `lib/slink/links/link.ex`、`lib/slink/links.ex`、`lib/slink_web/router.ex`
- 测试：`test/slink_web/live/links/default_live_test.exs`、
  `test/slink/links/queries/feed_test.exs`、`test/slink/links/queries/tags_test.exs`、
  `test/slink/links/queries/sites_test.exs`、
  `test/support/links_fixtures.ex`

## 14. 修订记录

- v3.34（2026-12-04）：列表 tag 去除 `#` 前缀，文档记录未来考虑支持 `#aTag` 或 `tag:` 搜索。
- v3.33（2026-12-04）：为 Pin bar 增加 HTTPS favicon 与失败回退、直接取消置顶入口，并单独记录其行为。
- v3.32（2026-12-04）：工具条改用可点击的 Pin 图标作为 Pinned 列表入口，并确保书签标题优先显示个人标题且截断。
- v3.31（2026-12-04）：在顶部导航下增加个人 Pinned 书签工具条，最多显示 20 项，
  超出时链接到完整 Pinned 列表。
- v3.30（2026-12-02）：调整 scope 顺序为 All links、Pinned、Collected、Uncollected、
  Submitted；将 My collection 标签改为 Collected，Pin / Unpin 改用图标并增加悬停提示。
- v3.29（2026-12-02）：以 `UserLink.pinned_at` 实现个人置顶和独立 Pinned scope；
  Uncollect 改为清空 `collected_at` 并保留其他个人状态。
- v3.28（2026-12-02）：增加右侧 Hot / Latest Sites 列表，显示可见链接数并复用 site 筛选。
- v3.28（2026-12-02）：增加右侧 Hot / Latest Sites 列表，显示可见链接数并复用 site 筛选。
- v3.27（2026-12-02）：实现右侧 Tags 热门/最新列表、关联链接计数与现有 URL 标签筛选。
- v3.26（2026-12-02）：支持多 tag AND 筛选，条目和详情中的
  tag 可切换筛选并显示选中态。更早的逐项修订记录见 Git 历史。
