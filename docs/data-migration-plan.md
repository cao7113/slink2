# 旧版 Slink 链接与标签迁移方案

> 文档类型：数据迁移方案
> 状态：Mix 导入任务已通过 dry-run；release 命令可用于实际导入。正式导入未执行。
> 范围：只迁移旧链接、链接时间戳、标签名称及链接-标签关系

## 1. 目标

把旧版 Slink 的链接和标签迁入当前 Slink2。导入后所有链接归属于 Slink2 中选定的一个现有用户；不迁移旧用户、个人收藏、用户资料、管理员、访问日志、密码或 token。

旧版链接导出文件：

`_local/slink/_local/dump/flydb/slink-bak-20261203052812.sql`

已恢复的本地旧数据库：`slink_prod_fly_20261203062643`
Slink2 本地目标数据库：`slink2_dev`

此前已获准进行只读预检，确认：

- 旧库有 1,494 条 links、203 个 tags、665 条 link_tags。
- 初次预检时目标库为空，且已执行到当前最新 migration；正式导入前仍需重查。
- 最近一次只读复核发现目标库已有 1 个不可提交的 user、0 个 admin，links、tags、user_links 仍为 0。该记录来源未确认；正式导入前需由用户确认 actor 并再次检查目标库。
- 旧链接均可被 Slink2 的 URL parser 解析。
- 按 Slink2 当前 URL 规范化规则，有 7 组、共 14 条旧链接会碰撞。
- 旧 timestamps 在数据库中是无时区字段；旧版 Ecto schema 使用 `:utc_datetime`。已确认将其按 UTC 解读并原样保留时刻值。

## 2. 推荐流程

采用两个本地 Mix 任务：

1. 旧版项目通过 Mix 导出任务从指定数据库读取链接及关联标签，输出 JSON 文件；任务只在本地运行，不部署或开放线上 API。
2. Slink2 通过 Mix 导入任务读取 JSON，使用指定的 Slink2 用户作为 actor，通过现有领域 API 创建链接和标签。
3. 导入任务预先按 Slink2 URL 规则分组；整组跳过那 14 条冲突链接。只导入剩余 1,480 条链接及其关联标签。
4. 创建链接时由 Slink2 现有 URL 逻辑生成 `url_key` 和 `site_id`。随后在同一数据库事务中把 `links.inserted_at`、`links.updated_at` 还原为导出文件里的旧值。
5. 校验总数、时间戳、标签关系后提交；任何非预期冲突或写入失败都回滚整批。

源库只读，不直接用 `pg_restore` 覆盖 Slink2 数据库。正式执行前重新确认连接的目标数据库名、schema 版本和选定 actor。目标库不要求完全为空，但如果导入链接的规范化 URL 已存在，整批停止，不覆盖、不合并。

## 3. 旧版导出任务

旧版项目已增加 `mix slink.export_legacy`，参数指定数据库和 JSON 输出路径，例如：

```sh
cd _local/slink
mix slink.export_legacy \
  --database slink_prod_fly_20261203062643 \
  --output _local/slink-links.json
```

- 默认读取旧项目 dev Repo 配置的数据库；`--database` 覆盖数据库名。
- JSON 只包含链接 `id`（用于排错）、标题、URL、`inserted_at`、`updated_at` 和标签名。
- 输出文件权限设为仅当前用户可读写；文件保存到本地临时位置，不提交到 Git。
- 默认不覆盖已存在的文件；只有显式加 `--force` 才覆盖。
- 导出及导入日志只记录数量和错误类别，不打印完整链接内容。

导出数据格式固定为 version 1：

```json
{
  "version": 1,
  "links": [
    {
      "legacy_id": 123,
      "title": "Example",
      "url": "https://example.com/",
      "inserted_at": "2025-01-02T03:04:05Z",
      "updated_at": "2025-01-03T04:05:06Z",
      "tags": ["elixir", "phoenix"]
    }
  ]
}
```

时间以 UTC ISO-8601（`Z`）写出；旧数据库无时区 timestamp 按已确认的 UTC 语义编码。

## 4. Slink2 导入行为

Mix 导入任务 `mix slink.import_legacy` 和 release 命令 `bin/import-legacy` 共用同一导入实现。文件路径必须指定；数据库默认使用当前应用 Repo 配置的数据库，也可显式指定。目标用户默认使用配置的 master 管理员，也可通过 email 或 UUID 显式指定。用户必须已存在；任务不会自动创建用户、授予提交资格或修改管理员权限。

默认只做 dry-run，只有加 `--execute` 才会写库：

```sh
mix slink.import_legacy \
  --file _local/slink/_local/slink-links.json

mix slink.import_legacy \
  --file _local/slink/_local/slink-links.json \
  --execute
```

release 命令默认执行导入；追加 `--dry-run` 只预检。它支持 `--user EMAIL_OR_UUID` 和 `--database NAME`，默认仍使用 master 用户及当前应用数据库：

```sh
lp xbin import-legacy _local/slink/_local/slink-links.json --dry-run
lp xbin import-legacy _local/slink/_local/slink-links.json --user admin@authx.s --database slink2_prod
```

两种入口都会拒绝把旧源库名作为目标，并检查实际连接的数据库和 schema 版本。显式指定数据库时，还会核对实际连接的库名是否与参数一致。

每条非冲突数据通过 `Slink.Links.submit_link/3` 以该用户作为 actor 创建，传入旧 `title`、`url` 和 `tag_names`。因此仍遵守新版提交资格、URL 校验、URL 规范化、站点派生和标签处理规则。

该领域 API 会将时间戳设为导入时刻，因此任务在创建后须按新链接 UUID 还原旧的 `inserted_at` / `updated_at`。这一步是内部导入逻辑，不开放为普通 JSON API 参数。新建的 tag 及 link-tag 关联时间按导入时刻记录；本次只要求恢复链接的历史时间戳。

对那 7 组 URL 冲突，必须在创建前识别并跳过整组，而不是让顺序决定哪条被保留。关联策略：

- 冲突链接本身不导入。
- 只关联到被跳过链接的标签不导入。
- 同时被保留链接使用的标签仍导入，并保持与保留链接的关联。
- 不导入未关联到保留链接的孤立标签。

目标数据库中如果已存在任意待导入链接的 `url_key`，dry-run 会报告冲突，正式执行整体中止；不会以“已存在”当作成功，也不会改写其提交者、标题、标签或时间戳。

## 5. 验收

- 导出 JSON 的链接数和标签关联数与只读源库查询一致，且不含旧用户/收藏等数据。
- dry-run 已显示：导出 1,494 条、待导入 1,480 条、跳过 7 组/14 条冲突链接、保留 196 个 tag 名称和 663 条标签关联。
- dry-run 本身不写数据库；dry-run 后立即复核时 users、links、tags、user_links 均为 0。之后的只读复核发现 users 为 1、links/tags/user_links 仍为 0；目前不能确认该 user 的来源。
- 选定 actor 存在且有提交资格；连接的目标库与 `--database` 参数一致，且已执行当前 Slink2 migrations。
- 若目标库已存在相同 `url_key`，正式执行前中止，不覆盖、不静默跳过。
- 导入后每条保留链接的 URL、标题、标签关系和两个历史时间戳正确。
- 跳过冲突组后无重复 `url_key`；链接的 `site_id` 都由 Slink2 URL 规则生成。
- 写入失败时整批回滚；重复执行时若检测到目标已有相同 `url_key`，整批停止。

## 6. 已确认与待确认

已确认：

- 旧版与 Slink2 各增加一个本地 Mix 任务：旧版按数据库参数导出 JSON；Slink2 按 JSON、用户和目标库参数导入。
- Slink2 目标库默认 `slink2_dev`，支持参数覆盖。
- 跳过 7 组、14 条 URL 规范化冲突链接。
- 按 UTC 恢复 links 的 `inserted_at` / `updated_at`；tag 和 link-tag 关联时间用导入时刻。

正式导入前仍需确认：

1. Slink2 中承载导入链接的用户 email 或 UUID。当前库中的 1 个 user 不具备提交资格，且没有 admin；最近提供的 actor 未匹配到现有用户。配置中的 master email 不代表用户已存在或已获授权。需由用户提供可用 actor，或先按正常流程准备一个具备提交权限的用户。此值通过 `--user` 参数传入。
2. 最终 JSON 文件位置。

已确认只导入关联到保留链接的 tag；孤立 tag 不迁移。确认 actor 和 JSON 文件位置后，运行 `--execute` 前还需再次确认正式写入。

## 7. 相关实现位置

- 旧版导出任务：`_local/slink/lib/mix/tasks/slink.export_legacy.ex`
- Slink2 导入任务：`lib/mix/tasks/slink.import_legacy.ex`
- Slink2 JSON 校验与冲突分组：`lib/slink/ops/legacy_import.ex`
- 旧版链接和标签模型：`_local/slink/lib/slink/links/link.ex`、`_local/slink/lib/slink/links/link_tag.ex`
- Slink2 链接提交领域 API：`lib/slink/links.ex`、`lib/slink/links/link.ex`
- Slink2 URL 规范化与标签处理：`lib/slink/links/url/normalizer.ex`、`lib/slink/links/changes/set_tags.ex`
