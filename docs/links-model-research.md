# 链接收藏模型调研：朋友圈式私有内容 vs 社交化书签

> 文档类型：技术调研 / 选型参考（不构成最终实施决策）
> 日期：2026-11-25
> 关联：`docs/_overview.md`、旧项目 `_local/slink`
> 说明：微信朋友圈、Delicious、Pinboard 等外部产品部分基于公开资料与
> 产品行为归纳，并非其官方数据模型；旧 slink 部分直接来自本地代码。

## 1. 调研目的

为 Slink2 的核心 link 模型选型提供参考。核心问题是：

> 收藏条目应该是「每个用户各自拥有的私有对象」，还是「以 URL 为键的公共对象、用户只是收藏它」？

这两种选择会同时影响表结构、URL 去重、隐私边界、读写路径、删除语义和未来社交功能的空间。本调研对两类代表实现做拆解，给出对比与可选路线，不在本文中做最终决定。

## 2. 调研方法

- 阅读旧 slink 的 Ecto schema 与 context（`_local/slink/lib/slink/links/*`、`tags`、`sites`、`user_links.ex`）。
- 阅读 Eim 中与「用户收藏 + 笔记」相关的实施文档（`_local/eim/docs/插件账号收藏与笔记.md`），提取个人收藏资源的实际约束。
- 对微信朋友圈、Delicious、Pinboard 等产品做行为层面的模式归纳。

## 3. 模型 A：微信朋友圈（用户私有内容 + 关系可见性）

朋友圈是「私有内容 + 读取时权限过滤」的典型：不存在任何全局内容对象，社交性全部由关系图和逐条可见性产生。

### 3.1 概念结构

```text
users
friendships(user_a_id, user_b_id, status)          -- 双向好友关系
moments(id, author_id, text, media, created_at)     -- 内容只归属作者
moment_visibility(moment_id, scope, targets)        -- 公开/好友/部分/排除
likes(moment_id, user_id)
comments(id, moment_id, user_id, reply_to_id, text)
```

### 3.2 关键设计

| 方面 | 做法 | 含义 |
|---|---|---|
| 内容归属 | 一条动态只有一个作者 | 不存在跨用户共享行，编辑权无冲突 |
| 可见性 | 逐条设置；支持分组可见、排除名单 | 隐私是数据属性，不是全局默认 |
| 时间限制 | 「三天/半年可见」是读取过滤 | 不删除历史数据，只改变可见窗口 |
| 去重 | 无 | 相同内容由不同人发布就是多条记录 |
| 读取 | 拉模型：取自己 + 好友集合，再按可见性过滤 | 不需写扩散，早期实现简单 |
| 互动 | 点赞/评论挂在动态上 | 互动可见性继承动态的可见范围 |
| 删除 | 作者删除，互动级联清理 | 生命周期自洽 |

### 3.3 带给收藏系统的启示

- **归属唯一**让权限模型退化为「owner + audience」两个判断。
- 可见性适合**逐条、可空、默认最严格**；后补隐私比一开始就设计要困难得多。
- 「去重」不是必须的社交行为；聚合（例如某 URL 被多少人收藏）可以是**派生统计**，而不是主数据。
- 读取侧用拉模型即可，不需要为社交预先做 fan-out 架构。

## 4. 模型 B：社交化书签

### 4.1 Delicious 式：URL 作为聚合键

公开资料中常见的行为模式：

- 用户收藏「URL + 标题 + 标签 + 备注」，默认公开。
- 「被 N 人收藏」「相关标签」「热门站点」都来自按 URL / 标签的聚合查询。
- 标签由用户自由输入，公共页把同名标签聚合展示。
- 隐私通常只提供「整条公开/私有」开关。

它**不一定**要求存在一行全局 link：URL 可以作为分组键参与聚合。这一点常被误解，值得在选型时区分「聚合键」与「共享实体」。

### 4.2 Pinboard 式：私人优先

- 书签按用户隔离，`(user, url)` 唯一。
- 默认私有，公开是可选项。
- 标签属于用户，不共享命名空间。
- 有 follow 等弱社交，但没有强制的公共发现页。

它的模型更接近朋友圈：**条目归个人，社交是可选展示层**。

### 4.3 老 slink：共享实体 + 个人收藏层

旧项目走的是最「重」的路线，在 URL 之上建立共享实体。

代码位置：`_local/slink/lib/slink/links/*`、`lib/slink/tags/tag.ex`、`lib/slink/sites/site.ex`、`lib/slink/user_links.ex`。

```text
links(id, url UNIQUE, title, user_id, site_id)        -- 全局唯一，首个创建者拥有
user_links(id, user_id, link_id, title, note,
           favor_at, pin_at, last_visit_at, total_visit_times)
tags(id, name UNIQUE, desc, "group", user_id)         -- 全局标签命名空间
link_tags(link_id, tag_id, user_id)                   -- 标签关联带 user_id
sites(id, name UNIQUE, url UNIQUE, logo_url, category, intro)
link_logs(event, link_id, user_id)                    -- collected 等事件
```

配套行为：

- `Links.get_or_create_link/2`：先按 URL 找全局 link，没有才创建。
- `UserLinks.collect_user_link/2`：确保 link 存在，再确保 `(user, link)` 的 user_link 存在；重复收藏只累加 `total_visit_times`。
- 标签通过 `input_tags` 字符串解析，`Tags.get_or_create_tag/2` 按名称全局查找/创建。
- `sites` 从 URL 推导域名，用于站点聚合与热门站点统计。
- 首页与导航按 `kind` 查询：`latest` / `pinned` / `favored` / `collected`。

### 4.4 这套模型的代价

| 问题 | 表现 |
|---|---|
| 共享字段编辑权 | link 的 title 属于共享行，修改会影响所有收藏者 |
| 生命周期耦合 | 用户取消收藏不应删除 link；真正无人收藏时缺少清理策略 |
| 隐私默认公开 | 新增私有模式需要额外的过滤与索引改造 |
| 全局标签空间 | 同名标签被跨用户合并，语义冲突难以调和 |
| 写入复杂度 | 收藏 = upsert link + upsert user_link + touch + 写日志，多表事务 |
| 权限判断 | 需要同时判断 link.owner、user_link.owner、标签归属 |
| 删除语义 | link / user_link / link_tag / link_log 的生命周期各不相同 |

## 5. 横向对比

| 维度 | 朋友圈 | Delicious 式 | Pinboard 式 | 老 slink |
|---|---|---|---|---|
| 内容归属 | 作者私有 | 收藏私有，URL 聚合 | 收藏私有 | 共享 link + 私有 user_link |
| 全局实体 | 无 | 无（仅聚合） | 无 | 有 |
| URL 去重 | 无 | 同用户同 URL | 同用户同 URL | 全局 URL 唯一 |
| 默认可见性 | 好友 | 公开 | 私有 | 公开 |
| 社交关系 | 双向好友 + 分组 | follow / 公共页 | follow（可选） | 公共浏览 |
| 互动对象 | 动态 | 无 | 无 | 无 |
| 读取路径 | 拉取 + 权限过滤 | 聚合查询 | 个人查询 | 全局查询 + 个人过滤 |
| 主要风险 | 过滤遗漏 | 隐私默认公开 | 缺少发现能力 | 编辑权与生命周期 |

## 6. 建模要素清单

无论选哪条路线，核心 link 模型都需要明确以下要素。

### 6.1 归属与生命周期

- 条目 owner 是否唯一？是否允许转交？
- 删除是硬删还是归档？删除后是否保留统计？
- 导入/导出如何保持 URL 与原数据。

### 6.2 URL 身份与规范化

如果同用户内需要去重，规范化规则必须显式定义，否则等价 URL 会产生重复条目：

- scheme / host 小写，是否统一 `https`；
- 是否移除 fragment；
- 是否移除跟踪参数（`utm_*`、`fbclid` 等）；
- 路径尾斜杠、大小写、百分号编码；
- 存储 `url`（原始）与 `url_key`（规范化后）两列，唯一约束建在 `url_key` 上。

### 6.3 可见性

- 枚举：`private / unlisted / public`，默认最严格。
- 若只做私人收藏，可以先不建可见性字段；但一旦要分享，逐条可见性比全局开关更有扩展性。
- 公开分享还需要稳定 slug、取消分享、缓存与收录策略。

### 6.4 互动

- 点赞/评论挂在哪：条目 id 还是 URL？
- 互动可见性是否继承条目可见性？
- 删除条目时互动如何清理。

### 6.5 组织维度

- 标签：按用户隔离，还是全局命名空间（老 slink 是后者）。
- 集合/文件夹：单归属还是多归属。
- 收藏/置顶：状态字段还是独立表。
- 收件箱/归档：状态字段。

### 6.6 读取与排序

- 个人列表：按 `updated_at`、`created_at`、访问时间或手动权重。
- 若未来有发现页：聚合统计表可异步重建，避免影响主表写入。

## 7. 对 Slink2 的三条可选路线

### 路线 1：私人优先（朋友圈 / Pinboard 路线）

```text
links(id, owner_id, url, url_key, title, description, note,
      visibility ENUM, created_at, updated_at)
UNIQUE(owner_id, url_key)
```

- 优点：隔离清晰；隐私默认安全；不需要处理共享编辑权；查询简单。
- 缺点：同一 URL 的元数据在多个用户间重复；没有天然的全局热度。
- 适合：当前「个人网址收藏管理平台」定位。

### 路线 2：共享 canonical（老 slink 路线）

```text
links(url UNIQUE, title, ...) + user_links(user_id, link_id, note, status...)
```

- 优点：元数据只存一份；热门 URL、站点统计天然可得。
- 缺点：共享字段编辑权、生命周期、隐私默认公开、标签命名空间冲突。
- 适合：一开始就确定要做公开社区与公共发现。

### 路线 3：私人主数据 + 派生聚合（折中）

- 主表仍按 `(owner_id, url_key)` 私有。
- 另建只读聚合表（如 `url_stats(url_key, save_count, last_saved_at)`），由写入事件异步更新，可随时重建。
- 将来做「热门」或「相关收藏」时使用聚合表，不改变主模型。
- 代价是多一条异步链路和最终一致性，但不引入共享编辑权。

## 8. 待确认问题

供后续需求讨论时逐项拍板：

1. 产品定位：纯私人 / 私人为主可选分享 / 社区公开。
2. 是否允许同一用户对同一 URL 收藏多条（不同标题、笔记或语境）。
3. 组织维度：标签 / 集合 / 收藏置顶 / 收件箱-归档，哪些进入 MVP。
4. URL 规范化规则与去重范围（仅用户内，还是全局）。
5. 扩展采集的元数据范围：仅 URL+标题，还是描述/图标/正文快照。
6. 是否记录访问次数、最近访问时间（用于排序与「常用链接」）。
7. 是否需要导入浏览器书签/旧 slink 数据，以及导出格式。
8. 若做分享：可见性模型、互动权限继承、公开页 SEO 与内容治理。

## 9. 参考资料

- 旧 slink 模型：
  - `_local/slink/lib/slink/links/link.ex`
  - `_local/slink/lib/slink/links/user_link.ex`
  - `_local/slink/lib/slink/links/link_tag.ex`
  - `_local/slink/lib/slink/tags/tag.ex`
  - `_local/slink/lib/slink/sites/site.ex`
  - `_local/slink/lib/slink/links/link_log.ex`
  - `_local/slink/lib/slink/links.ex`
  - `_local/slink/lib/slink/user_links.ex`
- 个人收藏与笔记的约束参考：
  - `_local/eim/docs/插件账号收藏与笔记.md`
- 项目内相关文档：
  - [项目概览](_overview.md)
  - [OAuth 对接](oauth.md)
  - [管理员与 AshAdmin](admin.md)
  - [网站页面规划](pages.md)
  - [首页改版：链接融合页](home.md)
