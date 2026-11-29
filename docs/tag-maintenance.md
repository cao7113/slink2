# Tag 维护规范

> 文档类型：规范 / 维护手册
> 状态：现状已实现（2026-11-28），文末「待批准事项」尚未执行
> 上游：[核心链接模型](links-model.md)
> 相关：[管理员与 AshAdmin](admin.md)、[浏览器插件](extension-collector.md)

本文只讨论公共标签（`Slink.Links.Tag`）。个人私有标签未实现。

## 1. 目标与原则

1. **首次形式即标准**：标签第一次被创建时输入的大小写形式被原样保留，
   之后所有引用、展示都使用这一形式。
2. **大小写不敏感匹配**：`ai`、`AI`、`Ai` 视为同一个标签，不会重复创建行。
3. **管理员兜底**：当首次输入的形式不理想（例如大家都图方便输入 `ai`，
   但规范写法是 `AI`），由管理员在 AshAdmin 中修改；修改应尽量少发生，
   因为一次改名会同步影响所有引用该标签的链接。
4. **改名保留身份**：改名只更新 `tags.name`，`tag.id` 不变，
   `link_tags` 关联与历史数据不受影响。

## 2. 当前行为（已实现）

### 2.1 存储与唯一性

- 表结构：`tags(id uuid pk, name citext not null, inserted_at)`
- 唯一索引：`tags_unique_name_index`，位于 `name` 上
- `citext` 语义：按原样保存大小写，比较时忽略大小写
- 代码位置：[tag.ex](../lib/slink/links/tag.ex)、
  [迁移](../priv/repo/migrations/20261125042129_add_links_model.exs)

### 2.2 创建：保留首次输入形式

- 入口：链接的 `tag_names` 参数 →
  [SetTags](../lib/slink/links/changes/set_tags.ex) →
  `Tag.find_or_create/1`；
  `find_or_create` 为 private action，不对外暴露 create。
- `SetTags` 对输入做：`trim` → 丢弃空串 → 按 `String.downcase/1`
  做一次提交内去重（保留首次出现的形式）→ 单个名称超过 50 字符报错。
- `find_or_create` 通过 `upsert_identity :unique_name`、`upsert_fields []`
  写入：已存在（大小写不敏感命中）就返回已有行，不改写其大小写。

示例（已用测试验证）：

| 场景 | 结果 |
|---|---|
| 先建 `AI`，再提交 `ai` | 同一行，展示 `AI` |
| 先建 `machine learning`，再提交 `Machine Learning` | 同一行，展示 `machine learning` |
| 一次提交 `["AI", "ai", "ML"]` | 产生 `AI`、`ML` 两行 |

### 2.3 管理员改名（含仅改大小写）

- 动作：`Tag.update`，通过 action argument `name` 传值，
  由 [SetTagName](../lib/slink/links/changes/set_tag_name.ex) 写入。
- 为什么需要专用 change：`citext` 下 Ash 的 `Ash.Type.equal?/3` 认为
  `"ai"` 与 `"AI"` 相等，普通的 `accept [:name]` 会把「仅改大小写」当成
  无变化而静默丢弃。`SetTagName` 直接把目标形式写入 changeset，
  保证 `ai -> AI` 真正落库。
- 授权：`policy action(:update)` 仅允许
  `Slink.Admins.Checks.AdminCheck`（当前管理员）；普通用户、匿名调用
  返回 `Ash.Error.Forbidden`。
- 冲突：改成一个已被其他标签占用的名称（`ai -> ML` 且存在 `ml`）会命中
  唯一索引，返回 `Ash.Error.Invalid`（"has already been taken"）。
- Admin 入口：`admin do update_actions [:update] end`。

### 2.4 展示与引用

- 链接详情、列表、Admin 表格均读取 `tags.name` 的原样形式。
- 再次提交相同名称（任意大小写）只会复用已有标签，不会改变展示形式。

## 3. 管理员操作流程

1. 登录管理员账号，进入 `/admin`。
2. 打开 Tags 资源，编辑目标标签的 `name`。
3. 仅调整大小写或整体改名均可；保存后立即对所有引用生效。
4. 若报「has already been taken」，说明目标名称已被占用：
   需要先决定保留哪一个（必要时人工合并引用，见 4.2）。

## 4. 边界与已知限制

1. **长度校验不一致**：`SetTags` 限制 50 字符，但 `Tag.name` 属性本身
   没有 `max_length` 约束；Admin 改名或直接调用 `find_or_create/1`
   可绕过该限制。
2. **不做自动规范化**：不会自动把 `ai` 改成 `AI`，也不维护别名表；
   规范化完全依赖管理员判断。
3. **无删除动作**：`Tag` 没有 destroy action，无法在 Admin 中删除标签。
4. **无审计事件**：标签改名目前不写入 `Slink.Audit.Event`（管理员授权类
   动作有审计，标签维护没有）。
5. **不自动合并**：两个同义但拼写不同的标签（`js` / `javascript`）
   需要管理员先改名再合并引用，系统不提供合并工具。
6. **trim 规则差异**：`SetTags` 会 `trim`，而 `find_or_create/1`
   本身不 `trim`；直接调用者需自行保证输入已清洗。

## 5. 待批准事项

以下改动需要授权后再执行（当前未实施）：

- **P1（建议）**：给 `Tag.name` 属性增加 `constraints: [max_length: 50]`，
  让 Admin 改名与 `SetTags` 使用同一长度规则，并把 `SetTags` 中的
  手工长度判断收敛到属性约束上。
- **P2（可选）**：增加 `destroy :delete`（仅管理员），用于清理无引用的
  标签；需先确认是否允许删除仍被链接引用的标签（建议限制为引用数为 0）。
- **P3（可选）**：标签改名写入审计事件（记录 actor、旧名、新名）。
- **P4（可选）**：后台提供「合并标签」工具（把 A 的 `link_tags` 迁移到 B
  后删除 A），需处理唯一约束冲突与幂等。

## 6. 验证

```bash
mix test test/slink/links/tag_test.exs
mix precommit
```

已覆盖用例：

- 管理员可改名
- 管理员可仅改大小写（`ai -> AI` 并重新读取确认落库）
- 改成已存在名称被拒绝
- 普通用户 / 匿名不可改名

## 7. 变更记录

| 日期 | 变更 |
|---|---|
| 2026-11-28 | 初始版本；补充 AshAdmin 改名（含大小写）现状与限制 |
