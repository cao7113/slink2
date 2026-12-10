# Slink2 文档索引

> 本文件是文档入口。`docs/_overview.md` 由人工维护，Agent 不直接修改；
> 其余文档按下方分类维护，新增文档请同时更新本索引。

## 阅读顺序

1. [项目概览](_overview.md) —— 定位、MVP 范围、分阶段目标（人工维护）
2. [首页改版：链接融合页](home.md) —— 当前主工作面实现
3. [网站页面规划](pages.md) —— 首页 / 介绍页的信息架构与重构方案
4. [核心链接模型](links-model.md) —— links / user_links / tags / sites 设计
5. [OAuth 对接](oauth.md) —— Authx OIDC 与 GitHub OAuth
6. [管理员与 AshAdmin](admin.md) —— 管理员授权与后台
7. [浏览器插件](extension-collector.md) —— WXT 采集插件
8. [旧版数据迁移方案](data-migration-plan.md) —— 仅导入旧链接及标签（待确认）

## 按主题

### 产品与规划

| 文档 | 状态 | 内容 |
|---|---|---|
| [_overview.md](_overview.md) | 人工维护 | 项目定位、核心 MVP、阶段计划 |
| [home.md](home.md) | **v3.6 已实现** | 首页融合列表：完整详情、相对/绝对时间、授权标签编辑、备注字数与自动保存状态 |
| [pages.md](pages.md) | 已实现（2026-11-26） | 信息架构：`/pages/*` 介绍页、文档重构（其 H1「双 Tab」已被 home.md 取代） |

### 领域模型

| 文档 | 状态 | 内容 |
|---|---|---|
| [links-model.md](links-model.md) | v0.2 草案（已实现基础模型） | 链接、收藏、标签、站点、URL 规范化 |
| [tag-maintenance.md](tag-maintenance.md) | 已实现，含待批准项 | 标签大小写、首次形式保留、Admin 改名与维护规范 |
| [url-title.md](url-title.md) | 已实现（2026-11-28） | 从 URL 推导默认标题的规则与 Ash 接入方案 |
| [collect-design.md](collect-design.md) | v1.0（2026-11-29，P0–P2 已实现） | 收藏的分层约定、用例编排、接口契约与多入口映射（合并原 collect-architecture / collect-multi-entry / link-use-cases） |
| [links-model-research.md](links-model-research.md) | 调研 | 竞品与模型调研记录 |
| [data-migration-plan.md](data-migration-plan.md) | 待确认 | 旧版链接和标签的轻量导出/导入方案 |

### 认证与权限

| 文档 | 状态 | 内容 |
|---|---|---|
| [oauth.md](oauth.md) | Authx 已实现；GitHub / 统一扩展 broker 待实施 | Authx OIDC、GitHub OAuth 与环境配置 |
| [admin.md](admin.md) | 已实现 | admins 表、审计、AshAdmin |

### 插件

| 文档 | 状态 | 内容 |
|---|---|---|
| [extension-collector.md](extension-collector.md) | 基础收藏已实现 | WXT + Svelte 插件方案、接口、测试 |

### 现状记录

| 文档 | 状态 | 内容 |
|---|---|---|
| [navigation.md](navigation.md) | 现状记录 | 顶部导航（`Layouts.app/1`）元素 id、下拉行为、导航测试 |

`home.md` 旧版（`/` 与导航的现状记录）已重构：导航细节拆到
[navigation.md](navigation.md)，首页部分改写为融合页方案。

## 文档约定

- 每份文档开头标注：文档类型、状态、上游/相关文档。
- 方案类文档写“目标 + 阶段 + 验收”，实现后把状态改为“已实现”并补充代码位置。
- 历史决策不删除，用「已废弃 / 被 xxx 取代」标注。
- 代码位置使用仓库相对路径，跨文档链接使用相对路径。

## 后续待拆分

`extension-collector.md` 已接近 850 行，后续可拆为：

```text
docs/extension/
  overview.md      # 目标、架构、环境
  api.md           # 后端接口与鉴权
  onboarding.md    # 安装、连接、快捷键、FAQ（与 /pages/extension 共用文案）
```

拆分时机：插件进入商店发布或新增划词采集功能时。
