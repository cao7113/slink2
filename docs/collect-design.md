# 收藏功能设计

> 文档类型：设计文档（分层约定 + 用例编排 + 接口契约）
> 状态：v1.2（2026-12-02）。按 URL 收藏与 Web 首页个人层编辑已落地；
> 插件 API 后续阶段仍按本文规划；术语表见 1.1
> 上游：[核心链接模型](links-model.md)、[URL 自动标题](url-title.md)
> 相关：[浏览器插件](extension-collector.md)、[网站页面规划](pages.md)
> 沿革：本文合并了 `collect-architecture.md`、`collect-multi-entry.md`、
> `link-use-cases.md`（三份已删除，旧决策见第 15 节）

---

## 1. 两个用例，一个词

「收藏」在系统里对应两个不同的用例，必须分开命名：

| 用例 | 身份 | 做什么 | 落点 |
|---|---|---|---|
| **按 URL 收录** | `url` | URL 不存在就创建 Link，然后设置 UserLink 的收藏状态 | `Commands.CollectUrl`：跨资源，需要事务 |
| **按链接收藏** | `link_id` | 链接已存在，设置 UserLink 的收藏状态 | `UserLink.collect` action：单资源 |

三个关键词：

- **Link**：一个 URL 的公共记录，全局唯一（`url_key` 唯一约束）。
- **UserLink**：某个用户对某个 Link 的个人关系，包含收藏/置顶状态及私人标题、备注。
- **命名**：按 URL 的用例叫 `CollectUrl`（HTTP 端点为 `/collect-url`），按链接
  收藏的门面函数叫 `collect_link`。不再使用含糊的 `collect`，避免把两个用例
  混成一个入口。

区分它们的原因：二者的身份不同（URL vs link_id），失败原因不同（没有提交
资格 vs 没有收藏权限），正确性要求也不同（前者要事务，后者单行 upsert 就已
原子）。混在一个函数里，就会出现「为了兼容两种身份而写一堆分支」的编排。

### 1.1 术语表

以下用词在代码、UI、文档中统一，不再混用：

| 术语 | 层级 | 含义 | 代码位置 |
|---|---|---|---|
| **submit / 提交** | 平台公共层 | 向平台提交一条 URL，创建或维护公共 `Link`；需要提交资格 | `Link` 的 `:submit` action、`Links.submit_link/3`、`users.allow_submit_at` |
| **collect / 个人收录（收藏亦可）** | 个人层 | 把一条已存在的链接收进自己的链接库，即个人收录；“收藏”也可接受。每次 collect（包括 re-collect）都会刷新最近收录时间 `UserLink.collected_at`，可将其移到 Collected 列表顶部；登录即可 | `UserLink` 的 `:collect` action、`Links.collect_link/3` |
| **pin / 置顶** | 个人层 | 将链接加入个人 Pinned 列表，设置 `UserLink.pinned_at`；不要求该链接已收藏，且只影响 Pinned scope。re-pin 已置顶链接是幂等操作，不刷新时间；unpin 后再 pin 才会产生新的置顶时间 | `UserLink.pin`、`Links.pin_link/2` |
| **collect-url / 按 URL 收录** | 复合用例 | 以 URL 为身份：URL 不存在则先 submit 再 collect，已存在则只 collect | `Commands.CollectUrl`、`POST /api/json/links/collect-url`、CLI `collect-url` |
| **ensure_link_by_url / URL → Link 原语** | 领域原语 | 确保某个 URL 在平台上有 `Link`：规范化一次、按策略查找、必要时 submit、并发冲突复用 | `Links.ensure_link_by_url/3` → `{:ok, link, :created \| :already_existed}` |
| **find_link_by_url / 只读查询** | 领域原语 | 同上但不创建；看不见的行（他人 private）等同于不存在 | `Links.find_link_by_url/2` → `{:ok, link \| nil}` |
| **collected_at / 最近收藏时间** | 个人层字段 | `user_links.collected_at`，每次 collect（包括重复操作）都会刷新，用于收藏列表排序；为空表示未收藏 | `UserLink.collected_at` |
| **pinned_at / 置顶时间** | 个人层字段 | `user_links.pinned_at`，记录当前置顶状态开始时间；已置顶时重复 pin 不刷新，unpin 后再 pin 会写入新的时间；为空表示未置顶 | `UserLink.pinned_at` |

两条不变式：

- `CollectUrl` 的结果永远是「用户拥有了这条 UserLink」；`submit` 只是它在
  URL 尚不存在时可能触发的前置步骤——URL 已存在时不会 submit。
- **所有按 URL 的入口都走 `Links.ensure_link_by_url/3`**（submit / collect /
  CLI / 未来的导入与冲突提交），规范化、可见性、资格、并发只实现一份；
  只做查询用 `Links.find_link_by_url/2`。
- **URL 解析本身只在 `Slink.Links.Url`**：`parse/1` 返回
  `%Url{raw, key, scheme, host, origin}`。只有两个概念：`raw` 是展示并写入
  `links.url` 的原文（仅去首尾空白），`key` 是写入 `links.url_key` 的规范化
  身份。入口层不要自己拼 key。
- 原语的第三个元素描述 **Link 的状态**（`:created` / `:already_existed`），
  用例的 `action` 描述 **这次请求做了什么**（`:created` / `:collected` /
  `:already_collected`）。两者不要混用词表。
- **不再使用 `favor` 一词**（原 `favor_at` 已更名为 `collected_at`），也不要
  用 `save` 指代收藏。
- `collect` 的中文优先使用“个人收录”（简称“收录”），“收藏”也可接受；它表示
  加入用户自己的链接库，不同于平台层的 `submit / 提交`。

---

## 2. 分层

### 2.1 四层职责

```text
SlinkWeb.*                     传输适配器：DTO、HTTP 状态码、错误映射
Slink.Links                    领域门面：对外稳定 API，委托 Command 或 Resource
Slink.Links.Commands.*         应用用例：跨资源编排、事务边界
Link / UserLink / Tag / Site   资源：属性、不变式、policy、change、action
Slink.Links.Queries.*          只读组合（现有 Queries.Feed：首页融合列表）
```

| 层 | 负责 | 不负责 |
|---|---|---|
| 传输适配器 | 协议解析、DTO、错误映射、HTTP 状态码 | 任何业务规则 |
| 领域门面 `Slink.Links` | 对外函数签名、参数形状、委托 | 具体编排细节 |
| Command | 多资源流程、事务边界、跨资源副作用 | 单资源不变式、授权 |
| Resource action | 单资源合法状态转换、policy、change | 跨资源编排 |

**核心原则：**

1. `Slink.Links` 零依赖上层 Command，只封装资源的原子操作。
2. Command 单向依赖并消费 `Slink.Links` 暴露的领域函数，不自己拼 changeset。
3. 不变式留在资源层（`EnsureCollectible`、`SetSubmitter`、`SetLastEditor`、
   `EnsureVisibilityChange` 等），所以 AshAdmin、JSON API、脚本、LiveView 所有
   入口共享同一套规则；Command 只编排，不重新实现授权。
4. Command 调用 Ash 时始终传 actor；内部判重查询用 `authorize?: false` 必须
   写注释说明原因。

**为什么命令端点也走 AshJsonApi**：`/api/json` 的鉴权、请求解析、错误序列化、
OpenAPI 都由 AshJsonApi 统一提供。为一个命令端点引入 Phoenix 控制器会出现两套
HTTP 栈，所以命令放在独立的传输层资源 `SlinkWeb.Api.LinksCommands` 上——既不
污染领域资源，也保留一致性。

对照业界做法：`Slink.Links` 相当于 Phoenix Context / DDD 的 Application
Service 门面，Command 是事务脚本，`SlinkWeb.Api` 是 Hexagonal 里的适配器；
资源只放声明式 DSL，跨资源流程放 domain，这与 Ash 的推荐用法一致。

### 2.2 判断标准（按顺序）

1. **只改一个资源，且不变式属于该资源** → 资源 action（policy + change）。
2. **写多个资源 / 多步骤 / 需要统一事务或副作用** → `Slink.Links.Commands.*`。
3. **只读，跨资源组合** → 先用 Ash read / relationship；确实复杂再建
   `Queries.*`。
4. **仅协议适配** → `SlinkWeb.*`，不写业务判断。

### 2.3 什么时候新增 Command

新增：

- 需要写两个以上资源，或需要跨资源事务；
- 需要统一副作用（通知、审计、事件），且多个入口共享；
- 同一编排被多个入口复用，且不是单资源 action 改名；
- 批量 / 多阶段 / 可补偿流程（导入、编辑请求审批）。

不新增：

- 「收藏已有链接」「取消收藏」「改个人字段」「改共享字段」都是单资源 action；
- 不要因为「多入口」就给每个入口包一层 Command；
- 仅仅为了架构对称。

目前 Command 只有 `CollectUrl` 一个。达到 3 个以上时，再考虑统一的 `run/3`
约定或轻量 behaviour，现在不需要注册表或框架。带补偿、分支、重试的长流程
（未来才可能出现）届时评估 AshReactor。

---

## 3. 当前用例映射

| 用例 | 入口身份 | 层 | 说明 |
|---|---|---|---|
| 按 URL 收录（建 Link + 写 UserLink） | `url` | `Commands.CollectUrl` | 跨资源、需要事务 |
| URL → Link（原语） | `url` | `Links.ensure_link_by_url/3` | 规范化 + 策略内查找 + submit + 并发复用；所有 URL 入口共用 |
| 收藏已有链接 | `link_id` | `UserLink.collect` action | 单行 upsert，`EnsureCollectible` 内含锁 |
| 取消收藏 | `link_id` 或 `user_link_id` | `UserLink.uncollect` action | 清空 `collected_at`，保留关系行，幂等 |
| 置顶 / 取消置顶 | `link_id` | `UserLink.pin` / `UserLink.unpin` action | 分别设置 / 清空 `pinned_at` |
| 改私人标题 / 备注 | `link_id` | `UserLink.update_user_link` action | 单行更新，owner policy |
| 改共享标题 / 描述 | `link_id` | `Link.update_link` action | 单资源，提交者 / 管理员 policy |
| 改公共标签 | `link_id` | `Link.set_tags` action | 单资源 + 标签关系 |
| 改可见性 | `link_id` | `Link.change_visibility` action | 单资源，引用者检查在 change 里 |
| 删除链接 | `link_id` | `Link.delete` action | 单资源 + 级联（硬删除） |
| 个人收藏列表 | — | Ash read + load | 私人标题回退、备注、标签 |
| 公共列表 / 详情 | — | Ash read | 必要时再建 Query 模块 |
| 发起编辑请求（未来） | `link_id` | `Commands.SubmitLinkEdit` | 跨资源、有审批流 |
| 私有 URL 冲突提交（未来） | `url` | `Commands.SubmitConflict` | 跨资源、需识别私有行 |
| 批量导入（未来） | `url[]` | `Commands.ImportLinks` | 批处理、部分失败、事务边界 |

---

## 4. 领域门面 `Slink.Links`

对外只暴露这些原子函数（全部已落地）：

```text
ensure_link_by_url(actor, url, params)  URL → Link：{:ok, link, :created | :already_existed}
find_link_by_url(actor, url)            只读：{:ok, link | nil}，看不见即不存在
submit_link(actor, url, params \\ %{})  底层创建（不查找，URL 已存在会失败；入口请用 ensure）
get_user_link(actor, link_id)           {:ok, user_link | nil}
collect_link(actor, link_id, opts)      收藏已有 Link（身份是 link_id）
uncollect(actor, link_id | user_link_id) 清空 collected_at，保留其他个人状态
pin_link(actor, link_id)                设置 pinned_at，不要求已收藏
unpin_link(actor, link_id)              清空 pinned_at
update_user_link(actor, link_id, attrs)  改私人标题 / 备注
update_link(actor, link_ref, attrs) 改共享标题 / 描述 / 标签（attrs 可含 :tag_names；link_ref 为 %Link{} 或 link_id）
```

**URL 的一半在门面，个人的一半在用例。** `ensure_link_by_url/3` 与
`find_link_by_url/2` 是门面里的 URL 原语（原先散落在 `CollectUrl` 私有的
`find_or_create_link/3` 里，也没有对外入口，导致 `Ops.submit_url` 这类新入口
只能直接落到资源 action 上、行为与 collect 漂移）。传输层仍直接调用
`Commands.CollectUrl.run/3`（见第 6 节），少一层纯转发；等 CLI/导入成为第二个
调用方，再决定是否补一个 `collect_url/3` 瘦门面。

`Link` / `UserLink` 侧：

```elixir
UserLink.collect(actor, link_id, opts)   # 幂等 upsert，accept [:title, :personal_note]
UserLink.fetch(actor, link_id)           # {:ok, user_link | nil}：状态 + 旧行
UserLink.collected?(actor, link_id)      # boolean，便捷判断，UI 提示性质
```

`update_user_link/3` 已被 Web 首页的个人层编辑（home.md P3）调用；
`update_link/3`、`collected?/2` 目前还没有调用方（只有测试），是给插件 API
端点与插件表单预留的门面。

---

## 5. 用例层 `Commands.CollectUrl`

文件：[lib/slink/links/commands/collect_url.ex](../lib/slink/links/commands/collect_url.ex)

```elixir
@spec run(User.t(), String.t(), keyword()) :: {:ok, result()} | {:error, term()}
```

### 5.1 流程

```text
run(actor, url, opts)
  │
  ├─ validate_opts!()        未知 key 抛 ArgumentError
  │
  └─ Repo.transaction
       ├─ Links.ensure_link_by_url(actor, url, link_params)
       │    ├─ normalize_for_changeset(url)    → 同一个 key 用于查找与写入
       │    ├─ 策略内查找                       → 命中则 :already_existed
       │    ├─ submit_link(actor, %Url{})       → :created（需提交资格）
       │    └─ 插入失败 → 无策略回查一次        → 可见则复用；不可见则「不可用」
       │
       └─ collect_user_link(actor, link, created?, params)
            ├─ created? = true → 跳过状态查询，直接收藏
            ├─ Links.get_user_link(actor, link_id)
            │    ├─ 已有 → 刷新 collected_at、保留私人字段，action: :already_collected
            │    └─ nil  → Links.collect_link(actor, link_id, user_link_opts)
            └─ 返回 result()
```

`created?` 短路是确定性优化：本次刚创建的 Link 不可能已被收藏，不用查。

### 5.2 输入

推荐的结构化参数：

```elixir
Commands.CollectUrl.run(actor, url,
  link_params: %{title: "Example", desc: "...", tag_names: ["elixir"]},
  user_link_params: %{title: "我的标题", personal_note: "以后再看"}
)
```

- `link_params`：只在 Link **被新建时**写入（共享标题、描述、公共标签）。
- `user_link_params`：写入收藏者自己的 UserLink（私人标题、私人备注），且只在
  **首次收藏时**写入；重复收藏不覆盖。
- 浏览器快捷键只发 `link.title`（给新建 Link 提供默认标题），不发
  `user_link.title`。

只有 `link_params` / `user_link_params` 两个选项，扁平参数已移除。

### 5.3 输出

```elixir
%{
  link_id: uuid,
  url: string,
  title: string,               # links.title，共享标题
  action: :created | :collected | :already_collected,
  user_link: %{
    id: uuid,
    title: string | nil,       # 私人标题覆盖，nil 时回退到顶层 title
    personal_note: string | nil,
    collected_at: datetime
  }
}
```

- `action` 是本次调用的唯一结果字段：新建 = `:created`，复用已有 Link 并新收藏
  = `:collected`，之前已收藏 = `:already_collected`。
- `:already_collected` 只是 UX 提示：预查询在 Link 行锁之外，并发下可能不准，
  不影响正确性。
- 重复收藏刷新 `collected_at`，使条目在「Collected」列表中回到顶部；本次传入的
  title / note 仍被忽略，不覆盖已有私人字段（如何显式覆盖见第 14 节 D3）。
- 页面内重复收藏导致条目重排后，当前高亮项与可视区的处理方式待定。
- 返回普通 map，不泄漏 changeset；错误保持 Ash 错误类型，由适配器映射成 HTTP
  状态码，Command 里不出现 HTTP 概念。

---

## 6. 传输层 `SlinkWeb.Api.LinksCommands`

文件：[lib/slink_web/api/links_commands.ex](../lib/slink_web/api/links_commands.ex)

一个无持久化、无业务逻辑的命令资源（`domain: SlinkWeb.Api`），只做 DTO 与
转发，不含任何业务判断：

```text
POST /api/json/links/collect-url  →  Commands.CollectUrl.run/3
```

action `:collect_url` 的参数：

| 参数 | 类型 | 说明 |
|---|---|---|
| `url` | string，必填 | 目标 URL |
| `link` | map | 共享字段：`title`、`desc`、`tag_names` |
| `user_link` | map | 私人字段：`title`、`personal_note` |

policy 只有 `actor_present()`。

实现注意：

- `:map` 参数到达时是字符串键，`run` 里用 `String.to_existing_atom/1` 转换，再
  固定映射为 `link_params:` / `user_link_params:`；缺失时传空 map。
- 请求体直接放在 `data` 下（通用 action 不使用 `data.attributes`）。
- 响应是扁平 map（通用 action 不渲染 JSON:API envelope），当前恒为 `201`，
  重复收藏也是 `201`；200/201 的区分留到 P3 评估插件兼容后再做。
- 插件契约不变：同路径、同请求体、同扁平响应字段。

---

## 7. 私人标题 `user_links.title`

- 可空，独立于 `links.title`，为空时展示回退到共享标题。
- 收藏时只有显式传入 `user_link.title` 才写入；不传保持 NULL，不做快照。
- 新建 Link 时传入的 `link.title` 只写 `links.title`，不会自动写私人标题。
- 重复收藏不覆盖；修改或清空走 `update_user_link`，清空 title 即回退共享标题，
  不需要额外机制。
- 展示：个人视图 `user_links.title || links.title`，公共页面只用 `links.title`。

---

## 8. 多入口映射

### 8.1 各入口

| 入口 | 身份 | 落点 | 产品规则 |
|---|---|---|---|
| 插件快捷键 | `url` | `POST /api/json/links/collect-url` → `Commands.CollectUrl` | 只发 `link.title`；已存在 → 收藏；已收藏 → `:already_collected`；他人 private → 400「不可用」；无提交资格且 URL 不存在 → 403 |
| 插件表单（P2） | `url` + 显式字段 | 同上；已收藏则 `update_user_link` | `link_params` 仅创建时生效；非提交者只能填私人字段 |
| Web 广场 Collect | `link_id` | `Links.collect_link/3` | 不创建、不写共享字段、不写私人标题 |
| Web 广场 Pin / Unpin | `link_id` | `Links.pin_link/2` / `Links.unpin_link/2` | 可独立于收藏 |
| Web 广场 Collected / Remove | `user_link_id` | `Links.uncollect/2` | 清空收藏状态，保留私人字段与置顶；幂等 |
| Web 我的收藏编辑 | `link_id` | `Links.update_user_link/3` | 清空 title 即回退共享标题 |
| Web 提交者编辑 | `link_id` | `Links.update_link/3` | 提交者 / 管理员；`last_editor_id` 由 action 维护 |
| CLI | `url` 或 `link_id` | 同一门面 | 子命令显式区分 `collect-url <url>`（按 URL 收录：需要时创建 Link 再收藏）与 `collect <link-id>`（收藏已有链接），与端点 `/collect-url`、`Commands.CollectUrl` 同名 |
| 批量导入（未来） | `url[]` | `Commands.ImportLinks` | 逐条结果 + 汇总，不因单条失败全量回滚 |

关键规则：

- **重复收藏不隐式修改私人字段**：已收藏时刷新 `collected_at`，但 title / note
  仍须通过 `update_user_link` 显式修改。
- **插件快捷键不写私人标题**：浏览器标题只是共享标题的初始建议。
- **非 owner 不提供「改公开字段」**：UI 只展示「我的标题 / 我的备注」，后续可加
  「建议修改」（编辑请求）。

### 8.2 依赖图

```text
插件 API           LiveView (DefaultLive)     CLI / 脚本
   │                     │                       │
   ▼                     ▼                       ▼
        传输适配器（DTO、状态码、flash、认证拦截）
   │                     │                       │
(URL 复合用例)      (已有链接的单资源操作)
   ▼                     ▼
Commands.CollectUrl   直接调用 Slink.Links.*
（事务、防重编排）
   │                     │
   └──────────┬──────────┘
              ▼
      Slink.Links（纯粹领域层）
      ├─ ensure_link_by_url / find_link_by_url   （URL → Link）
      ├─ submit_link
      ├─ collect_link / uncollect
      ├─ update_user_link / update_link
      └─ get_user_link
              ▼
      Link / UserLink（声明式资源）
```

---

## 9. 未登录与错误码

未登录是**入口路由事件**，不是收藏用例的错误分支。原则：

1. 先认证，再判断业务；没有凭据只做登录引导，不查链接、不写任何记录。这同时
   避免了用 400/403 泄漏他人 private 行的存在性。
2. 未认证不产生任何写副作用（不允许匿名创建 Link、UserLink）。
3. 意图尽量保留，但不用 GET 触发写操作——URL 可被构造、可被预取，登录回跳的
   GET 不应直接写库。
4. 登录回来时目标链接可能已删除或不可收藏，恢复的 pending 动作不能假设一定
   成功，按普通错误处理。

各入口行为：

| 入口 | 未登录表现 | 登录之后 |
|---|---|---|
| 插件快捷键 | 不发 collect 请求，badge 提示或打开登录引导 | 从 `storage.session` 恢复 pending collect 并显示结果；恢复失败提示重新按快捷键 |
| 插件表单（P2） | 不打开表单，显示「先登录」CTA | 表单输入暂存 session，登录后由用户确认再提交（不自动提交） |
| Web 广场 / 详情 | 点 Collect / Remove 跳转登录 | 带 `return_to` 回原页面，用户再点一次（增强：一次性确认条，见 D11） |
| CLI | 非 0 退出码，提示 `slink login` | 用户重跑，或 `--login` 自动重试 |
| JSON API | `401 unauthenticated` | 客户端重试（collect / uncollect 幂等，安全） |

状态码约定：

| 场景 | 状态码 | 说明 |
|---|---|---|
| 无凭据 / 凭据无效 | `401` | 客户端据此触发登录流程 |
| 已登录但无提交资格 | `403` | 明确的业务拒绝，提示申请资格 |
| 已登录但链接是他人 private | `400` `"is not available"` | 与「链接不存在」同码，不泄漏存在性 |
| 已登录但无权改共享字段 | `403` | 提示只能改个人字段 |

**现状与缺口（P3 要修）：**

- 资源 action 的 `actor_present()` policy 失败返回 `403 forbidden`；无效 API key
  在管线上层就返回 `401 {"error": "Unauthorized"}`。两者对客户端都是「没凭据」，
  却不同码，插件目前按「403 = 未登录」处理。
- 要做的：核对 AshJsonApi 的错误映射，把「未认证」稳定映射为 401，只在已登录
  但越权时返回 403（不要全局把 Forbidden 改成 401，否则真正越权会被误判成
  「去登录」）。
- Web 侧 `Links.DefaultLive` 对游客的 collect / uncollect 直接
  `redirect(~p"/auth/user/authx")`，丢掉了当前 scope 和要收藏的 `link_id`。
  最小改动是改用 `/auth/sign-in-with-return?return_to=/`（或当前 scope），至少
  回到原列表；是否带「待收藏链接」由 D11 决定。

---

## 10. 事务、幂等与并发

| 操作 | 事务 | 幂等 | 并发安全 |
|---|---|---|---|
| `Commands.CollectUrl` | 需要（建 Link + 写 UserLink 原子；失败整体回滚，不留孤儿 link） | 是：唯一 `url_key` + upsert；撞唯一约束后回查复用 | 已实现 |
| `collect_link` | 不需要（单 action 已原子） | 是：`(link_id, user_id)` 唯一 + `upsert_fields []` | `EnsureCollectible` 先锁 Link 行，与转 private 串行 |
| `uncollect` | 不需要 | 是：行不存在也返回 `:ok` | 与 Link 删除竞争时以数据库外键为准 |
| `update_user_link` | 不需要 | 非严格幂等（同值写入等价） | last-write-wins；需要时加版本号 |
| `update_link` | 不需要 | 非严格幂等 | `EnsureVisibilityChange` 处理可见性；文本冲突后续用 `base_updated_at` |

补充：

- 不要在 `collect_link` 外面再包事务，单 action 已经有原子性。
- 入口重试：collect / uncollect 可安全重试；update 类操作需要客户端避免盲目重试。
- 批量导入的失败语义要单独定义，建议逐条结果 + 汇总（见 D9）。

---

## 11. API 端点

已落地：

```text
POST /api/json/links/collect-url     按 URL 收藏（P1、P2 已完成）
index :read_public / post :submit    Link 资源的 JSON API 读写
```

P3 计划新增（传输资源只做 DTO，全部复用门面与 Command）：

```text
POST   /api/json/links/collect-link  收藏已有链接（link_id）
POST   /api/json/links/uncollect     取消收藏
PATCH  /api/json/links/personal      改私人标题 / 备注
PATCH  /api/json/links/shared        改共享标题 / 描述 / 标签
```

说明：

- 用 `POST /uncollect` 而不是带 body 的 `DELETE`：通用 action 的参数都在请求体
  里，这样插件与 CLI 实现最简单。
- `collect-link` / `uncollect` 幂等，网络超时后客户端可安全重试。
- 可选读接口 `GET /api/json/links/lookup?url=`：返回 `link_id` + 当前用户的收藏
  状态，供插件 popup 展示「已收藏」而不产生写入。有真实需求再加。
- 若以后想要 REST 风格（`/links/:id/collection`），先验证 AshJsonApi 对带路径
  参数的通用路由支持；当前方案不依赖它。

---

## 12. 代码位置与测试

| 文件 | 职责 |
|---|---|
| [lib/slink/links.ex](../lib/slink/links.ex) | 领域门面：`ensure_link_by_url/3`、`find_link_by_url/2`、`submit_link/3`、`collect_link/3` 等 |
| [lib/slink/links/url.ex](../lib/slink/links/url.ex) | URL 值对象：组装 `raw` / `key`，对外唯一入口 |
| [lib/slink/links/url/normalizer.ex](../lib/slink/links/url/normalizer.ex) | 规范化：`key` + site 信息，规则见 links-model 3.6 |
| [lib/slink/links/url/title.ex](../lib/slink/links/url/title.ex) | 从 URL 推导默认标题 |
| [lib/slink/links/commands/collect_url.ex](../lib/slink/links/commands/collect_url.ex) | URL 收藏用例：`ensure_link_by_url` + 写 UserLink + 事务与结果 |
| [lib/slink/links/user_link.ex](../lib/slink/links/user_link.ex) | `collect` / `fetch` / `collected?` / `update_user_link` |
| [lib/slink_web/api/links_commands.ex](../lib/slink_web/api/links_commands.ex) | 传输层命令资源（DTO + 路由） |
| [lib/slink_web/api.ex](../lib/slink_web/api.ex) | `SlinkWeb.Api` 传输层 domain |
| [lib/slink_web/live/links/default_live.ex](../lib/slink_web/live/links/default_live.ex) | 首页收藏 / 取消；写入走 `Slink.Links` 门面，读取走 `Queries.Feed` |
| [lib/slink_web/ash_json_api_router.ex](../lib/slink_web/ash_json_api_router.ex) | 挂载 `SlinkWeb.Api` domain |
| `priv/repo/migrations/*_add_title_to_user_links.exs` | 私人标题可空列 |

测试（`mix test`，共 146 例）：

| 文件 | 覆盖 |
|---|---|
| `test/slink/links/commands/collect_url_test.exs` | 编排、结构化参数、旧参数兼容、`action` 字段 |
| `test/slink/links/ensure_link_by_url_test.exs` | 原语：幂等、规范化、资格只约束新建、他人 private 不泄漏、游客只读 |
| `test/slink/ops_test.exs` | 运维入口：`collect_url`（收录 + 收藏）与 `submit_url`（只建 Link） |
| `test/slink/links/links_facade_test.exs` | 门面函数全量 |
| `test/slink/links/user_link_test.exs` | `fetch/2`、收藏时写私人标题、`update_user_link` |
| `test/slink/links/submission_eligibility_test.exs`、`hard_delete_test.exs` | 提交资格、硬删除级联 |
| `test/slink_web/api/links_commands_test.exs` | 传输资源契约 |
| `test/slink_web/links/collect_url_test.exs` | HTTP 端点端到端：结构化参数、幂等、私有不泄漏、403 / 401、非法 URL |
| `test/slink_web/live/links/default_live_test.exs` | 首页 scope / 收藏 / 取消的元素级断言 |

遗留：插件文档 [extension-collector.md](extension-collector.md) 第 5.6 节的示例
代码仍是旧路由 `/collect`、旧 action `:collect` 与 `Slink.Links.collect_url/3`，
需要按本文第 6 节更新（插件自身行为未变，契约兼容）。

---

## 13. 实施进度

**P0 分层决策（已完成）**：确认用例身份拆分（按 URL 收录 vs 按链接收藏），
确立单向依赖。

**P1 门面补全与架构理顺（已落地，2026-11-29）**

1. `Slink.Links` 补齐领域函数，彻底解除对 Command 的反向依赖；
2. 移除 `Links.collect` 歧义别名：按 URL 的用例统一为 `Commands.CollectUrl`
   （HTTP `/collect-url`），按链接的门面统一为 `collect_link`；
3. `Commands.CollectUrl` 重命名完成，内部改为消费 `Links` 的原子函数；
4. `HomeLive`（P2 后为 `Links.DefaultLive`）只依赖 `Links.collect_link/3`
   与 `Links.uncollect/2`；
5. 传输层落到 `POST /api/json/links/collect-url`，直接调 `Commands.CollectUrl.run/3`。

**P2 统一输入 / 输出契约（已落地，2026-11-29）**

1. 新增结构化 `link_params` / `user_link_params`，保留旧扁平参数兼容映射；
2. 返回新增 `action`，取代 `created` + `already_collected` 双布尔值（旧字段保留）；
3. JSON DTO 对称采用 `link` / `user_link` 顶层键；
4. 全量 129 例测试与 `mix precommit` 通过。

**P2 清理（2026-11-30）**：旧扁平参数与 `created` / `already_collected` 字段已
移除，输入只保留 `link_params` / `user_link_params`，输出只保留 `action`。

**P3 API 扩展（下一步）**

1. 新增 `collect-link` / `uncollect` / `personal` / `shared` 端点；
2. 未认证统一返回 401，同步更新插件与 CLI 的错误映射；
3. OpenAPI 与契约测试；
4. 视需要增加 lookup 读接口。

验收：CLI 用 API key 完成「收录 URL → 查看收藏 → 改备注 → 取消收藏」全链路。

**P4 插件表单与 CLI（规划中）**

1. 插件表单按 `link` / `user_link` 契约提交，非 owner 隐藏共享字段；
2. CLI 子命令 `collect-url` / `collect` / `uncollect` / `note` / `edit`（`import` 可延后）；
3. 手工验收矩阵。

**P5 编辑请求与批量导入（未来）**

- `link_change_requests` 落地后新增 `SubmitLinkEdit` / `SubmitConflict`；
- 需要时新增 `ImportLinks`；
- 届时重新评估 AshReactor。

---

## 14. 待确认的产品决策

| 编号 | 问题 | 建议 |
|---|---|---|
| D1 | 无提交资格用户从插件 / CLI 收录新 URL | 先保持 403，响应给机器可识别的 `reason` 与「申请资格」链接；「允许创建仅自己可见的 Link」涉及 URL 占用与防 squatting，单独决策 |
| D2 | 插件快捷键的 `tab.title` 是否写私人标题 | 不写。私人标题只来自用户显式编辑 |
| D3 | 重复收藏时传了 title / note | 默认不覆盖（现状），显式 `update_existing?: true` 才覆盖，并在响应里加 `ignored: ["user_link.title"]` 让客户端知道哪些输入没被采用 |
| D4 | 插件是否支持取消收藏 | P2 表单再加；快捷键只做收录 |
| D5 | 插件表单的「描述」是共享还是私人 | 两者都提供并标注清楚；非 owner 只能填私人 |
| D6 | 非 owner 修改共享字段 | 现在 403；编辑请求作为独立 Command 后续做 |
| D7 | API 端点风格 | 先用扁平命令端点，插件与 CLI 解析成本最低；后续可加 REST 别名 |
| D8 | 是否记录收藏来源 | 可选（`user_links.source`），用于统计与排障，最后做 |
| D9 | 批量导入的失败语义 | 逐条结果 + 汇总，不因单条失败全量回滚 |
| D10 | 私人标签 | 继续延后，与插件表单一起决策 |
| D11 | Web 登录后是否恢复收藏意图 | 返回后一次性确认再执行；不用 GET 直接写库，也避免自动执行的登录 CSRF 面 |
| D12 | API 未认证状态码 | 401 区分「去登录」，403 仅表示已登录但无权；P3 核对 AshJsonApi 映射后实现 |

---

## 15. 决策记录

- **2026-11-28**：URL 收藏的编排从 `Link` 的 generic action 迁出——`Link` 只描述
  自身数据与行为，跨资源流程归 domain；命令端点保留在 AshJsonApi，用独立的传输
  资源 `SlinkWeb.Api.LinksCommands` 承载（备选方案「Phoenix 控制器」不采纳，原因
  见 2.1）。
- **2026-11-29**：确立分层判断标准；确认 Command 只保留「按 URL 收录」，多入口
  用「门面 + 单资源 action」解决，不给每个入口配 Command。
- **2026-11-29**：输入归属拆为 `link_params` / `user_link_params`，返回用 `action`
  取代双布尔值；先统一契约，再扩 API。
- **2026-11-30**：抽出 URL → Link 原语 `Links.ensure_link_by_url/3`（配套只读
  `find_link_by_url/2`），`Commands.CollectUrl` 与 `Ops.submit_url/3` 都收口到
  它：此前「查找 + 规范化 + 并发复用」只存在于 Command 私有函数里，任何新入口
  都得重写一遍（`Ops.submit_url` 就因此漏掉了查找，非幂等且对他人 private 表现
  不一致）。原语返回 `:created | :already_existed`；他人 private 与不存在同表现。
  同时删除只按 key 查、绕过策略的 `Links.get_link_by_url_key/1`。
- **2026-11-30**：术语定稿（见 1.1）——`submit` 只指向平台提交，`collect` 只指
  个人收藏，`CollectUrl` 是唯一的复合用例；`user_links.favor_at` 更名为
  `collected_at`（迁移保留数据）；`Ops.submit_url/3` 改为真实提交，原按 URL
  收录入口更名为 `Ops.collect_url/3`。
- **2026-11-29**：确认未登录属于入口级登录引导，不进入收藏业务用例；API 以 401
  区分未认证、403 表示已登录但无权限。
- **本次合并**：`collect-architecture.md`（收藏用例分层）、`collect-multi-entry.md`
  （多入口与契约）、`link-use-cases.md`（分层约定）三份内容高度重叠、互相引用成
  环，合并为本文件；三份源文件删除，历史决策压缩进本节。
