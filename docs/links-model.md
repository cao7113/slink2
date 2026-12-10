# 核心链接模型需求与设计（MVP）

> 文档类型：需求与数据模型设计
> 状态：v0.2 草案，基于 2026-11-25 的讨论
> 上游：`docs/_overview.md`「核心设计 MVP」（人工维护，本文不替代它）
> 调研：`docs/links-model-research.md`

## 1. 定位与范围

Slink2 是个人网址收藏管理平台，同时通过公开链接建立个人影响和品牌。

MVP 要回答两件事：

1. **公共层**：一个 URL 在系统中只有一条公共条目，由提交者创建，提交者和管理员维护。
2. **个人层**：登录用户可以收藏公共条目，并维护自己的备注。

### MVP 包含

- URL 提交与全局唯一
- 提交者 / 管理员编辑（记录 `last_editor_id`）
- public / private 可见性
- 个人收藏（user_links + 个人备注）
- 公共标签
- 站点（由 URL 派生）
- 提交资格（用户级审核，`allow_submit_at`）

### MVP 不包含

- **修改历史**（`link_revisions`）：只记录 `last_editor_id`，后续阶段再补
- **个人私有标签**（`private_tags`）
- **软删除 / 回收站**：删除即硬删除
- **unlisted**（可访问但不公开列出）：可见性只有 `public` / `private` 两态
- 点赞、评论、关注流
- 全文检索、正文快照、离线归档
- 浏览器插件采集（后续阶段）
- 公共发现页的排序/推荐算法
- 举报与完整审核工作流（只保留管理员直接处置）
- 数据导入导出、账号注销流程

> 说明：`_overview.md` 的 MVP 提到“另外写修改历史”，经讨论本期暂不实现，
> 仅保留 `last_editor_id`；修改历史作为后续增量。

## 2. 已确认决策

来自 2026-11-25 讨论：

| 编号 | 决策 |
|---|---|
| D1 | `private` 表示**整条链接不可见**，只有提交者可见；管理员在后台可见并可处置 |
| D2 | 其他用户提交一个已存在且 `private` 的 URL 时，**等待审核**，不自动创建副本（实际发生率预计极低） |
| D3 | 提交资格（`allow_submit_at` 非空）**只限制“创建链接”**；登录用户收藏已有公开链接不受限制 |

### 由 D1–D3 推导出的约束

- **设置 private 前必须没有其他引用者**：整条链接不可见意味着其他用户已收藏的条目会消失。因此 `public → private` 仅在引用者只有提交者本人（或没有引用）时允许。
- **private 链接不允许他人新增收藏**：其他用户看不到它，自然无法收藏；系统请求必须返回“不存在”。**提交者本人可以收藏自己的 private 链接**（与转 private 时引用者统计排除提交者的语义一致）。
- **URL 全局唯一包含 private 行**：private 链接占用该 URL；其他用户的提交进入审核队列（D2）。
- **收藏是登录用户的基本能力**，不需要提交资格。
- **删除是硬删除**，被删除的 URL 可以被重新提交。

### 已知残余风险

`localhost`、内网地址等非公共 URL 用全局唯一建模并不自然：两个用户的
`http://localhost:3000` 是完全不同的内容。按 D2 处理（后提交者等待审核）
在逻辑上可行，但体验较差。建议后续单独决策是否对非公共 host 使用
“私有副本”例外（部分唯一索引）。详见第 10 节。

## 3. 领域模型

```text
users
  └─ 提交资格（allow_submit_at）

links (公共条目，URL 全局唯一)
  ├─ 1:N link_change_requests    编辑请求 / 私有 URL 冲突提交
  ├─ N:M tags                    公共标签
  ├─ N:1 sites                   站点（派生）
  └─ 1:N user_links              个人收藏

user_links (个人引用 + 个人备注)

tags (公共标签命名空间)
sites (站点，由 URL 派生)
```

### 3.1 users（在现有认证用户上扩展）

| 字段 | 类型 | 说明 |
|---|---|---|
| `allow_submit_at` | utc_datetime，可空 | 非空即表示允许创建链接；同时记录开通时间 |

不记录开通人；MVP 通过管理员后台或操作入口直接设置。

### 3.2 links

| 字段 | 类型 | 约束 / 说明 |
|---|---|---|
| `id` | uuid | 主键 |
| `url` | text | 原始 URL，保存时原样记录 |
| `url_key` | text | 规范化后的唯一键，见 3.6 |
| `title` | text | 共享标题，必填 |
| `desc` | text | 共享描述/备注，可空 |
| `visibility` | enum(`public`,`private`) | 默认 `public`，必填；不支持 unlisted |
| `submitter_id` | uuid | 提交者，**不可修改** |
| `last_editor_id` | uuid | 最后修改人 |
| `site_id` | uuid，可空 | 派生站点 |
| `inserted_at` / `updated_at` | utc_datetime | |

唯一约束：

```sql
CREATE UNIQUE INDEX links_url_key_unique ON links (url_key);
```

> 说明：`private` 行同样占用 `url_key`（D2）。硬删除后 URL 可重新提交。

### 3.3 link_change_requests

承载两类请求：

| 字段 | 类型 | 说明 |
|---|---|---|
| `id` | uuid | |
| `kind` | enum(`edit`,`conflict_submission`) | 编辑请求 / 私有 URL 冲突提交 |
| `link_id` | uuid | 必填，外键 `ON DELETE CASCADE`；`conflict_submission` 由服务端填入目标私有链接 id，不向请求者暴露 |
| `requester_id` | uuid | 发起人 |
| `changes` | jsonb | `edit`：待应用的字段值；`conflict_submission`：提交内容（title/desc/tags） |
| `status` | enum(`pending`,`approved`,`rejected`,`expired`) | 默认 `pending` |
| `base_updated_at` | utc_datetime，可空 | `edit` 用于并发冲突检测 |
| `decided_by_id` | uuid，可空 | 审批人 |
| `decided_at` | utc_datetime，可空 | |
| `decision_note` | text，可空 | |
| `inserted_at` | utc_datetime | |

约束：

```sql
-- 同一用户对同一链接、同一类型只能有一条待处理请求
UNIQUE (link_id, requester_id, kind) WHERE status = 'pending';
```

URL 不需要单独存列：`edit` 的 URL 从 `link_id` 关联得到；
`conflict_submission` 的 `link_id` 由服务端在识别到私有链接冲突时填入，
请求者本身看不到该链接。若需要在“我的提交”里展示提交内容，可在
`changes` 中保留 title/desc/tags 快照。

链接被硬删除时，请求行随外键级联删除，不保留历史；`expired` 只用于
超时未处理的情况。

`visibility` **不允许**出现在其他用户的 `edit` 请求中；只有提交者或管理员
可以直接修改可见性。

### 3.4 user_links（用户与链接的个人关系）

| 字段 | 类型 | 说明 |
|---|---|---|
| `id` | uuid | |
| `link_id` | uuid | |
| `user_id` | uuid | |
| `title` | text，可空 | 用户自己的标题覆盖；为空时展示回退到 `links.title` |
| `personal_note` | text，可空 | 个人备注，纯文本，限制长度（建议 2000） |
| `collected_at` | utc_datetime，可空 | 最近收藏时间；每次 collect（包括重复操作）刷新；为空表示未收藏 |
| `pinned_at` | utc_datetime，可空 | 当前置顶状态开始时间；已置顶时重复 pin 不刷新，取消后重新置顶会更新；为空表示未置顶 |
| `inserted_at` / `updated_at` | utc_datetime | |

约束：

```sql
UNIQUE (link_id, user_id);
```

- **私人标题是可空覆盖，不是快照**：`user_links.title` 为空时展示回退到
  `links.title`，因此共享标题变化会反映到没有自定义标题的收藏上。
- 收藏时标题取值：客户端传入 title → 写入 `user_links.title`；未传 → 保持
  NULL。新建 link 时传入的 title 同时用于初始化 `links.title`。
- 重复收藏不覆盖已有的 `title` / `personal_note`；修改或清空走
  `update_user_link`（清空 title 即恢复使用共享标题）。
- 个人私有标签本期不实现，后续可作为独立表或字段加入。
- `UserLink` 行可只记录置顶或保留的私人字段；是否收藏由 `collected_at` 是否为空判断。
- 取消收藏只清空 `collected_at`，保留置顶及私人字段。
- 链接被硬删除时，`user_links` 一并级联删除（见第 4.1 节权限限制）。

### 3.5 tags / link_tags / sites

```text
tags(id, name citext UNIQUE, inserted_at)
link_tags(link_id, tag_id, UNIQUE(link_id, tag_id))
sites(id, host UNIQUE, name, url, favicon_url, inserted_at, updated_at)
```

- 公共标签是全局命名空间，只有提交者/管理员能在编辑链接时新增或关联。
- `sites.host` 为规范化后的 host（小写、去 `www.` 可按需决定）；
  `links.site_id` 在写入时派生维护，站点名可由管理员后续编辑。

### 3.6 URL 规范化（url_key）

必须显式定义，否则“全局唯一”会被等价 URL 绕过：

1. 只接受 `http` / `https`；小写 scheme 与 host。
2. 移除 URL 中的 userinfo（`user:pass@`）。
3. 移除 fragment（`#...`）。
4. 移除默认端口（`:80` / `:443`）。
5. 移除跟踪参数（`utm_*`、`fbclid`、`gclid` 等）——具体白名单/黑名单
   需在实现前确定。
6. 路径尾斜杠策略：统一保留或统一去掉，二选一。
7. 是否处理 `www.` 前缀需要单独决策（涉及站点归并）。
8. 百分号编码按 RFC 3986 规范化。

`url` 保存原始输入（仅去除首尾空白，其余原样保留），`url_key` 只用于唯一约束
和查找。入口：`Slink.Links.Url.parse/1` 返回 `%Url{raw, key, ...}`，`raw` 写入
`links.url`，`key` 写入 `links.url_key`。

## 4. 状态机

### 4.1 链接可见性与删除

```text
(创建) ──默认──> public
public ──提交者/管理员，且无其他引用者（行锁事务）──> private
private ──提交者/管理员──> public
public/private ──提交者（仅自己引用）或管理员──> 硬删除
```

规则：

- `public → private`：事务内 `SELECT ... FOR UPDATE` 锁定 link，统计
  `user_links` 中 `user_id <> submitter_id` 的数量必须为 0。
- 收藏动作也要锁同一 link 行，避免“正在收藏”和“转私有”竞态。
- private 链接对非提交者一律返回 404，不返回 403，避免泄漏存在性。
- 管理员通过后台可以查看和处置所有链接。
- **硬删除**：
  - 提交者只能在没有其他引用者时删除；
  - 管理员可以删除任意链接，删除时级联删除 `user_links`，需要二次确认；
  - 硬删除后 URL 释放，可重新提交；
  - 关联的 `link_change_requests` 由外键 `ON DELETE CASCADE` 一并删除；
    受影响的请求者可以重新提交。

### 4.2 私有 URL 冲突提交（D2）

```text
B 提交 URL（存在 private 链接 A）
  → 创建 kind=conflict_submission, status=pending 的请求
  → B 收到通用提示：“已提交审核”
  → 提交者 A 或管理员可 approve / reject
  → approve：该链接改为 public（B 之后即可收藏）；B 的 title/tags 不合并
  → reject：请求关闭，B 仍不可见该链接
```

补充规则：

- 只有具备提交资格（`allow_submit_at` 非空）的用户才能发起创建，因此
  冲突提交同样要求该资格。
- 请求对 A 会暴露“有人提交了这个 URL”，这是 D2 的已知代价。
- 若 A 在请求待处理期间硬删除了链接，该请求随链接级联删除，B 可以重新
  提交；request 始终依赖一个存在的 `link_id`。
- 建议为 `pending` 设置过期时间（例如 30 天），过期标记 `expired`。

### 4.3 编辑请求

```text
登录用户对 public 链接发起 edit 请求（title/desc/tags）
  → pending
  → 提交者/管理员 approve（校验 base_updated_at，应用变更并更新 last_editor）
  → 或 reject / expired
```

- 提交者自己编辑不需要走请求，直接修改并更新 `last_editor_id`。
- 编辑请求不允许修改 `url`、`visibility`、`submitter_id`。
- 若链接在请求期间被修改，审批时提示冲突，由审批人决定是否覆盖。

## 5. 权限矩阵

| 操作 | 游客 | 登录用户 | 有提交资格 | 提交者 | 管理员 |
|---|---|---|---|---|---|
| 浏览 public 链接 | ✅ | ✅ | ✅ | ✅ | ✅ |
| 浏览 private 链接 | ❌ | ❌ | ❌ | ✅ | ✅ |
| 创建链接 | ❌ | ❌ | ✅ | ✅ | ✅ |
| 收藏 public 链接 | ❌ | ✅ | ✅ | ✅ | ✅ |
| 收藏自己的 private 链接 | ❌ | ❌ | ❌ | ✅ | ❌ |
| 编辑共享字段 | ❌ | ❌ | ❌ | ✅ | ✅ |
| 修改 visibility | ❌ | ❌ | ❌ | ✅* | ✅ |
| 硬删除链接 | ❌ | ❌ | ❌ | ✅* | ✅ |
| 编辑个人备注 | ❌ | ✅（仅自己） | ✅ | ✅ | ✅ |
| 发起编辑请求 | ❌ | ✅ | ✅ | — | — |
| 发起冲突提交 | ❌ | ❌ | ✅ | — | — |
| 审批请求 | ❌ | ❌ | ❌ | ✅（自己的链接） | ✅ |
| 设置 `allow_submit_at` | ❌ | ❌ | ❌ | ❌ | ✅ |

\* 提交者只有在没有其他引用者时才能转 private 或删除；否则需要管理员介入。

实现上，所有 owner 判断必须来自已认证 actor，不接受客户端传入的
`user_id` / `submitter_id`。

## 6. 读取与展示

- 公共首页/列表只展示 `public` 链接；**例外（2026-11-29 评审）**：融合页
  的「全部」范围对提交者本人展示其自己的 private（他人仍不可见），
  见 [首页改版](home.md) 5.1。
- 链接详情对非提交者隐藏 private 行，返回 404。
- 个人收藏页展示自己的 `user_links`，标题优先使用 `user_links.title`，
  为空时回退到 `links.title`；描述/公共标签来自 `links`。
- 排序 MVP：`inserted_at DESC`；后续再加最近访问、热度。
- 公共标签页只统计 public 链接。
- `sites` 页面从 public 链接聚合。

## 7. 服务端操作（Ash 视角）

建议的 action 边界：

**Slink.Links.Link**

- `create`（需 actor，校验 `allow_submit_at` 非空）
- `update_link`（actor 为提交者或管理员）
- `change_visibility`（提交者或管理员，private 方向做引用者检查）
- `delete`（硬删除；权限见 4.1）
- `read_public` / `read_owned`（读取策略区分）

**Slink.Links.UserLink**

- `collect`（登录用户 + 链接 public，幂等 upsert）
- `pin` / `unpin`（仅登录用户；设置或清空 `pinned_at`）
- `update_user_link`（仅 owner，更新私人标题与备注）
- `uncollect`（仅 owner，清空 `collected_at`，保留关系行）

**Slink.Links.ChangeRequest**

- `submit_edit` / `submit_conflict`
- `approve` / `reject`（提交者或管理员）
- `expire`（后台任务或按需查询）

**Slink.Admins / Ops**

- 设置/清除 `allow_submit_at`，写管理员审计事件
- 管理员强制转 private、删除、审批

## 8. 一致性与并发

| 场景 | 处理 |
|---|---|
| 两人同时收藏同一条链接 | `UNIQUE(link_id, user_id)` + upsert |
| 收藏与转 private 竞态 | 两个操作都锁定 link 行，按顺序线性化 |
| 两人同时提交同一新 URL | `url_key` 唯一约束；失败方转为冲突提交或提示重试 |
| 审批请求时链接已变更 | `base_updated_at` 比对，冲突需人工确认 |
| 最后一个引用者取消收藏 | 链接保留（公共条目由提交者/管理员管理），不做自动删除 |
| 管理员硬删除被收藏的链接 | 级联删除 `user_links` 和 `link_change_requests`，操作前二次确认 |
| 提交者账号删除 | 需要策略：保留匿名化提交者、转交管理员，详见第 10 节 |

## 9. 分阶段落地

### 阶段 A（MVP）

- `users.allow_submit_at`
- links（含 url_key、title、desc、visibility、submitter、last_editor）
- user_links（个人备注）
- tags / link_tags / sites
- 权限策略、URL 规范化、public/private 读取规则
- 硬删除规则
- 管理后台可见与管理员处置

### 阶段 B

- link_change_requests（edit + conflict_submission）
- 审批界面、过期处理
- 提交者转 private/删除的引用者检查提示

### 阶段 C

- 修改历史（link_revisions）
- 个人私有标签
- 软删除/回收站（如需要）
- 公共发现页排序、站点页、标签页
- 举报/隐藏、失效链接检测
- 浏览器扩展采集
- 通知（请求审批结果）

## 10. 待确认问题

1. **非公共 host（localhost/内网）**：是否对这类 URL 放宽全局唯一
   （private 按用户独立）？当前设计按 D2 一律占用 URL。
2. **URL 规范化的参数清理名单**：哪些查询参数必须移除，哪些必须保留。
3. **`www.` 前缀**是否归并到同一 `url_key`。
4. **提交者注销**后，`submitter_id` 匿名化还是转交管理员。
5. **编辑请求的资格**：是否任何登录用户都能发起，还是也要求提交资格。
6. **冲突提交的过期时间**与通知方式。
7. 管理员硬删除被他人收藏的公开链接后，收藏者是否需要收到提示。
8. `allow_submit_at` 是否允许管理员清除（撤销提交资格）。

## 11. 参考

- [文档索引](README.md)
- [项目概览](_overview.md)
- [链接模型调研](links-model-research.md)
- [OAuth 对接](oauth.md)
- [管理员与 AshAdmin](admin.md)
- [网站页面规划](pages.md)
- [首页改版：链接融合页](home.md)、[顶部导航](navigation.md)
- 旧项目模型：`_local/slink/lib/slink/links/*`、`_local/slink/lib/slink/user_links.ex`
